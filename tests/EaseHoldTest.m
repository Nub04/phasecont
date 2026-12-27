classdef EaseHoldTest < matlab.unittest.TestCase
    % The button Hold: the present curves stay, lighter, to compare values.

    properties (Constant)
        Model = "par c=0.2" + newline + "x'=y" + newline + "y'=-x-c*y" + newline ...
            + "init x=1,y=0" + newline + "done" + newline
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
        function theCurvesStayThroughAParameterChange(testCase)
            [st, p] = testCase.studio();
            p.addTrajectory(1, 0);
            p.showNullclines(true);
            old = findobj(p.Axes, "Tag", "pc-trajectory");
            data = old.XData;
            color = old.Color;
            testCase.press(st, true);
            held = findobj(p.Axes, "Tag", "pc-held-trajectory");
            testCase.assertNumElements(held, 1);
            testCase.verifyEqual(held.XData, data);
            testCase.verifyGreaterThan(sum(held.Color), sum(color), "lighter on a light theme");
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-held-nullcline"));
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-held-auto-equilibrium"));
            testCase.verifySubstring(p.Status, "c = 0.2");
            key = findobj(st.Figure, "Tag", "pc-color-line");
            testCase.verifySubstring(string(key.Text), "held at c = 0.2");
            p.editParameter("c", 0.6);
            p.dragParameter("c", 0.8, true);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-held-trajectory"), 1);
            testCase.verifyEqual(findobj(p.Axes, "Tag", "pc-held-trajectory").XData, data);
            testCase.verifySubstring(string(key.Text), "held at c = 0.2");
            % The theme: the held curves follow the background.
            light = findobj(p.Axes, "Tag", "pc-held-trajectory").Color;
            st.setTheme("dark");
            drawnow;
            testCase.verifyLessThan(sum(findobj(p.Axes, "Tag", "pc-held-trajectory").Color), sum(light));
            testCase.press(st, false);
            testCase.verifyEmpty(findobj(p.Axes, "-regexp", "Tag", "^pc-held-"));
        end

        function itGoesWithClearResetAndOtherAxes(testCase)
            [st, p] = testCase.studio();
            p.addTrajectory(1, 0);
            testCase.press(st, true);
            p.clear();
            testCase.verifyEmpty(findobj(p.Axes, "-regexp", "Tag", "^pc-held-"));
            testCase.verifyFalse(logical(findobj(st.Figure, "Tag", "pc-btn-hold").Value));
            p.addTrajectory(1, 0);
            testCase.press(st, true);
            p.resetPlane();
            testCase.verifyEmpty(findobj(p.Axes, "-regexp", "Tag", "^pc-held-"));
            testCase.press(st, true);
            p.setAxes("y", "x");
            testCase.verifyEmpty(findobj(p.Axes, "-regexp", "Tag", "^pc-held-"));
            testCase.verifyFalse(logical(findobj(st.Figure, "Tag", "pc-btn-hold").Value));
        end

        function nothingToHoldIsSaid(testCase)
            [st, p] = testCase.studio();
            p.clear();
            p.showEquilibria(false);
            p.showNullclines(false);
            testCase.press(st, true);
            testCase.verifySubstring(p.Status, "Nothing to hold");
            testCase.verifyFalse(logical(findobj(st.Figure, "Tag", "pc-btn-hold").Value));
        end

        function aFitAndASessionPayNoAttention(testCase)
            [st, p] = testCase.studio();
            p.setWindow([-20 20 -20 20]);
            p.addTrajectory(15, 0);
            testCase.press(st, true);
            p.editParameter("c", 5);
            p.clickAt(0.5, 0.5);
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig));
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-held-trajectory"));
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            p.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), "held"));
        end
    end

    methods
        function [st, p] = studio(testCase)
            file = string(tempname) + ".ode";
            writelines(testCase.Model, file);
            testCase.addTeardown(@() delete(file));
            m = phasecont.Model(file);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            st.setTheme("light");
            p = st.Plane;
            drawnow;
        end

        function press(testCase, st, on)
            b = findobj(st.Figure, "Tag", "pc-btn-hold");
            testCase.assertNumElements(b, 1);
            b.Value = on;
            b.ValueChangedFcn(b, struct());
        end
    end
end
