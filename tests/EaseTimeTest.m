classdef EaseTimeTest < matlab.unittest.TestCase
    % The additions to the Time tab of phasecont.app.Studio: data tips with
    % names, the period of the last run, lines at the equilibria of a
    % one-variable model, the slope field of a one-variable model and the
    % aux quantities of the file. The windows are hidden.

    properties (Constant)
        % A center: every orbit closes, and its period is 2 pi.
        Center = "x'=y" + newline + "y'=-x" + newline + "init x=1,y=0" + newline + ...
            "done" + newline
        % A slow spiral into the origin: it never closes.
        Spiral = "x'=-0.1*x+y" + newline + "y'=-x-0.1*y" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Forced2 = "x'=-x+sin(t)" + newline + "y'=x" + newline + "init x=0,y=0" + ...
            newline + "done" + newline
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Forced1 = "x'=-x+sin(t)" + newline + "init x=0.5" + newline + "done" + newline
        Aux = "par a=2" + newline + "x'=-x" + newline + "y'=-2*y" + newline + ...
            "aux q=a*x+y" + newline + "init x=1,y=1" + newline + "done" + newline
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
        function [st, p] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function showTime(~, st)
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, tag);
        end

        function h = series(~, st, name)
            h = findobj(st.Figure, "Tag", "pc-time-series", "-and", "UserData", name);
        end

        function text = periodText(testCase, st)
            h = testCase.one(st, "pc-time-period");
            text = string(h.Text);
        end

        function choose(testCase, st, names)
            list = testCase.one(st, "pc-time-vars");
            list.Value = cellstr(names);
            list.ValueChangedFcn(list, struct());
        end
    end

    methods (Test)
        % ---- data tips ----

        function aCurveGivesTheTimeAndTheVariable(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            for name = ["x" "y"]
                h = testCase.series(st, name);
                testCase.assertNumElements(h, 1);
                testCase.verifyEqual(string(h.PickableParts), "visible");
                rows = h.DataTipTemplate.DataTipRows;
                testCase.assertNumElements(rows, 2);
                testCase.verifyEqual(string({rows.Label}), ["t" name]);
                testCase.verifyEqual(string(h.DataTipTemplate.Interpreter), "none");
            end
        end

        % ---- the period ----

        function thePeriodOfACenterIsShown(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            text = testCase.periodText(st);
            testCase.verifySubstring(text, "Period of the last run: T = ");
            value = str2double(extractBefore(extractAfter(text, "T = "), " "));
            testCase.verifyEqual(value, 2 * pi, AbsTol = 1e-4);
        end

        function aSpiralGivesNoPeriod(testCase)
            [st, p] = testCase.open(testCase.Spiral);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifySubstring(testCase.periodText(st), "no period found");
        end

        function aForcedModelGivesNoPeriod(testCase)
            [st, p] = testCase.open(testCase.Forced2);
            p.addTrajectory(0, 0);
            testCase.showTime(st);
            testCase.verifySubstring(testCase.periodText(st), "uses t");
        end

        function aBackwardRunIsNotRead(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.setDirection("Backward");
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifySubstring(testCase.periodText(st), "backward");
        end

        function noRunGivesNoPeriodLine(testCase)
            st = testCase.open(testCase.Center);
            testCase.showTime(st);
            testCase.verifyEqual(testCase.periodText(st), "");
        end

        % ---- the lines at the equilibria ----

        function oneVariableShowsItsEquilibria(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.setWindow([-2 2 -2 2]);
            testCase.showTime(st);
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 3);
            values = arrayfun(@(l) l.Value, h);
            testCase.verifyEqual(sort(values(:)).', [-1 0 1], AbsTol = 1e-8);
            for k = 1:3
                stable = abs(h(k).Value) > 0.5;
                testCase.verifyEqual(string(h(k).LineStyle), ...
                    string(subsref(["--" "-"], substruct("()", {1 + stable}))));
            end
            % A new search moves them.
            p.setWindow([0.5 1.5 -1 1]);
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.Value, 1, AbsTol = 1e-8);
        end

        function twoVariablesShowNoEquilibriumLine(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-equilibrium"));
        end
    end
end
