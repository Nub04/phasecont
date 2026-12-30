classdef EaseCheckTest < matlab.unittest.TestCase
    % Faults found when the diagram, Run, Ensemble and Fit features of 1.1.1
    % were checked a second time. The windows are hidden.

    properties (Constant)
        Pitchfork = "par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
        Brusselator = "par a=1, b=1.5" + newline + "x'=a-(b+1)*x+x^2*y" + newline ...
            + "y'=b*x-x^2*y" + newline + "init x=1, y=1.5" + newline + "done" + newline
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

        function ax = diagramAxes(testCase, st)
            ax = findobj(st.Panels.Diagram, "Type", "axes");
            testCase.assertNumElements(ax, 1);
        end

        function range(testCase, st, lo, hi)
            a = testCase.one(st, "pc-slider-from-1");
            b = testCase.one(st, "pc-slider-to-1");
            boxes = {a, b};
            values = [lo hi];
            order = [1 2];
            if values(2) >= a.Value
                order = [2 1];
            end
            for k = order
                boxes{k}.Value = values(k);
                boxes{k}.ValueChangedFcn(boxes{k}, struct());
            end
        end
    end

    methods (Test)
        function aParameterInSmallUnitsKeepsItsAxis(testCase)
            % A parameter of 1e-13 whose value of now is 0: the axis is as
            % wide as the branch, not one unit.
            st = testCase.open("par p=0" + newline + "x'=1e13*p-x" + newline + "y'=-y" ...
                + newline + "init x=0, y=0" + newline + "done" + newline);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setSeed(st.Plane.SelectedPoint);
            r.setFree("p");
            r.setBounds([-1e-13 1e-13]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNotEmpty(r.Branches);
            width = diff(testCase.diagramAxes(st).XLim);
            testCase.verifyLessThan(width, 1e-12);
        end

        function cancelSaysThatBranchPointsWereNotFollowed(testCase)
            st = testCase.open(EaseCheckTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            % No step of the timer: on a fast computer it would end the run
            % before the test acts.
            st.Runner.FirstTick = 1000;
            st.Runner.setSteps(100000);
            st.Runner.setMore("Hmax = 1e-5, H0 = 1e-5");
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.Busy, "the press ended before Cancel");
            st.Runner.cancel();
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifySubstring(st.Status, "branch points were not");
        end

        function noRingIsDrawnAtAStateOnThePeriodAxis(testCase)
            st = testCase.open(EaseCheckTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setSeed(st.Plane.SelectedPoint);
            r.setFree("b");
            r.setBounds([1 2.4]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{end};
            h = find(string({br.Specials.Label}) == "H", 1);
            testCase.assertNotEmpty(h);
            r.pickSpecial(numel(r.Branches), h);
            ax = testCase.diagramAxes(st);
            testCase.assertNotEmpty(findobj(ax, "Tag", "pc-diagram-seed"));
            r.setSteps(30);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, h);
            r.setYAxis("period");
            % The ring was set at a value of x; it is no period.
            testCase.verifyEmpty(findobj(ax, "Tag", "pc-diagram-seed"));
            key = testCase.one(st, "pc-diagram-key");
            testCase.verifyFalse(contains(string(key.Text), "ring"));
            r.setYAxis("x");
            testCase.verifyNotEmpty(findobj(ax, "Tag", "pc-diagram-seed"));
        end

        function theKeyNamesTheMarks(testCase)
            st = testCase.open(EaseCheckTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setSeed(st.Plane.SelectedPoint);
            r.setFree("b");
            r.setBounds([1 2.4]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            key = testCase.one(st, "pc-diagram-key");
            testCase.verifyFalse(contains(string(key.Text), "diamonds"));
            r.setMarks("1.5");
            testCase.verifySubstring(string(key.Text), "diamonds: Marks");
            r.setMarks("");
            testCase.verifyFalse(contains(string(key.Text), "diamonds"));
        end

        function aPressFromTheEndOfTheRangeFollowsEveryEquilibrium(testCase)
            % The value of now is From, so one direction of every start gives
            % a branch of one point.
            st = testCase.open(EaseCheckTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, 1, 2);
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifySubstring(st.Status, "followed 3 equilibria");
            testCase.verifyFalse(contains(st.Status, "Cancel stops"));
            long = cellfun(@(br) numel(br.Alpha) > 1, st.Runner.Branches);
            testCase.verifyEqual(nnz(long), 3);
            % A branch of one point passes no value, and no Newton run fails.
            st.Runner.setMarks("1.5");
            testCase.verifyFalse(contains(st.Status, "Newton"), st.Status);
            marks = findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-mark");
            testCase.verifyNumElements(marks, 3);
        end

        function fromRunIsGreyForAModelWithOneVariable(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x" + newline + "init x=0" ...
                + newline + "done" + newline);
            b = testCase.one(st, "pc-run-from-run");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(b.Tooltip, "two or more variables");
        end

        function aPeriodThatWasNotFoundNamesTheBoxMore(testCase)
            err = MException("phasecont:model:badStart", "The orbit never comes back " ...
                + "to the plane through its last point. Simulate longer, or pass Period.");
            text = phasecont.app.RunPanel.plainError(err, true, "LC");
            testCase.verifySubstring(text, "type Period = T under More");
        end

        function aWrongAxisNameListsThePeriodToo(testCase)
            st = testCase.open(EaseCheckTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setSeed(st.Plane.SelectedPoint);
            r.setFree("b");
            r.setBounds([1 2.4]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{end};
            h = find(string({br.Specials.Label}) == "H", 1);
            r.pickSpecial(1, h);
            r.setSteps(20);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            try
                r.setYAxis("zz");
                testCase.verifyFail("a wrong name was taken");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:model:unknownVariable");
                testCase.verifySubstring(string(err.message), "period, frequency");
            end
        end
    end
end
