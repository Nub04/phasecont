classdef EaseRepairsTest < matlab.unittest.TestCase
    % Small defects of the plane, the Time tab and the slider rows.

    properties (Constant)
        Damped = "x'=y" + newline + "y'=-x-0.2*y" + newline + "init x=1,y=0" ...
            + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function aDeletedModelIsSaidAgain(testCase)
            [st, p, m] = testCase.studio(testCase.Damped);
            p.addTrajectory(1, 0);
            delete(m);
            testCase.push(st, "pc-btn-clear");
            testCase.verifySubstring(st.Status, "was deleted");
            st.setStatus("Something else.");
            testCase.push(st, "pc-btn-clear");
            testCase.verifySubstring(st.Status, "was deleted");
        end

        function aZAxisChosenInTheListHoldsTheRun(testCase)
            st = phasecont.app.Studio(Visible="off");
            testCase.addTeardown(@() delete(st));
            m = phasecont.Model.fromSource("x'=10*(y-x)" + newline + "y'=x*(28-z)-y" + newline ...
                + "z'=x*y-8/3*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            p = st.openEdited(m, true);
            box = findobj(st.Figure, "Tag", "pc-z-axis");
            box.Value = "z";
            fcn = box.ValueChangedFcn;
            fcn(box, struct("Value", "z", "PreviousValue", "(none)"));
            runs = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
            testCase.assertNotEmpty(runs);
            testCase.verifyGreaterThanOrEqual(p.ZWindow(2), max(runs{1}.X(:, 3)));
            % A script keeps the start value +/- max(1, |value|).
            p.setZAxis("(none)");
            p.setZAxis("z");
            testCase.verifyEqual(p.ZWindow, [0 2]);
        end

        function aPointKeepsItsNameAfterAStartValueChanged(testCase)
            [~, p] = testCase.studio("x'=x-x^3" + newline + "y'=-y" + newline ...
                + "init x=-0.5,y=0" + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 3);
            p.setWindow([0.5 1.5 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            p.setSlice("x", 0.3);
            p.setWindow([-0.5 1.5 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 2);
            names = sort(string(get(findobj(p.Axes, "Tag", "pc-point-name"), "String")));
            testCase.verifyEqual(names, ["P2"; "P3"]);
        end
    end

    methods
        function [st, p, m] = studio(testCase, source)
            m = phasecont.Model.fromSource(source);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible="off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            p = st.Plane;
        end

        function push(testCase, st, tag)
            b = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(b, 1);
            fcn = b.ButtonPushedFcn;
            fcn(b, []);
        end

        function enter(testCase, st, tag, value)
            box = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(box, 1);
            box.Value = value;
            fcn = box.ValueChangedFcn;
            fcn(box, []);
        end
    end
end
