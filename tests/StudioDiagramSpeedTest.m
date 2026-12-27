classdef StudioDiagramSpeedTest < matlab.unittest.TestCase
    % One press of the button Diagram with many runs: what is drawn while
    % it goes and at its end, closed loops, a failure in the timer step and
    % the cap on branch points. The windows are hidden.

    properties (Constant)
        Brusselator = "par a=1, b=1.5" + newline + "x'=a-(b+1)*x+x^2*y" + newline ...
            + "y'=b*x-x^2*y" + newline + "init x=1, y=1.5" + newline + "done" + newline
        % The branch point at r = 0 and the side branches x = +-sqrt(r).
        Pitchfork = "par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function st = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function range(testCase, st, lo, hi)
            names = ["pc-slider-from-1" "pc-slider-to-1"];
            values = [lo hi];
            % The end that grows is typed first, so the box stays in order.
            if values(2) < testCase.one(st, names(1)).Value
                order = [1 2];
            else
                order = [2 1];
            end
            for k = order
                f = testCase.one(st, names(k));
                f.Value = values(k);
                f.ValueChangedFcn(f, struct());
            end
        end

        function longRuns(~, st)
            % Runs that are still going when the test acts on them.
            st.Runner.setSteps(100000);
            st.Runner.setMore("Hmax = 1e-5, H0 = 1e-5");
        end
    end

    methods (Test)
        function aFailureWhileAFailureIsHandledLeavesTheRunTabReacting(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Brusselator);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("b");
            r.setBounds([0.5 3]);
            testCase.longRuns(st);
            r.start();
            testCase.assertTrue(r.Busy);
            % The step of the timer writes the count of points there, and so
            % does what it does after a failure: both throw.
            delete(testCase.one(st, "pc-run-progress"));
            r.tick();
            testCase.verifyFalse(r.inTick(), "the next step of the timer would do nothing");
            testCase.verifyFalse(r.Busy);
            testCase.verifyEmpty(r.engineIds());
            testCase.verifyEmpty(timerfindall("Tag", "pc-run-timer"));
            testCase.verifySubstring(st.Status, "The run failed");
        end

        function aFailureInAPressOfDiagramEndsThePress(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            testCase.longRuns(st);
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            r = st.Runner;
            testCase.assertTrue(r.Busy);
            delete(testCase.one(st, "pc-run-progress"));
            r.tick();
            testCase.verifyFalse(r.inTick());
            testCase.verifyFalse(r.Busy);
            testCase.verifyEmpty(r.engineIds());
            testCase.verifyEmpty(timerfindall("Tag", "pc-run-timer"));
            testCase.verifySubstring(st.Status, "The run failed");
        end
    end
end
