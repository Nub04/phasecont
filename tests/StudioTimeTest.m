classdef StudioTimeTest < matlab.unittest.TestCase
    % Tests the Time tab of the phase plane: the chosen variables of the
    % runs on screen against t, or against n on a map (docs/SPEC.md,
    % section 8ao). The windows are hidden. The tab is chosen as a user's
    % click does, with the callback of the tab group.

    properties (Constant)
        % x(t) = x0 exp(a t), y(t) = y0 exp(-t).
        Linear = "par a=-1" + newline + "x'=a*x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Five = "a'=-a" + newline + "b'=-2*b" + newline + "c'=-3*c" + newline + ...
            "d'=-4*d" + newline + "e'=-5*e" + newline + ...
            "init a=1,b=2,c=3,d=4,e=5" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
        Blow = "x'=x^2" + newline + "y'=-y" + newline + ...
            "init x=0.5,y=0.5" + newline + "done" + newline
        Henon = "x(t+1)=1-1.4*x^2+y" + newline + "y(t+1)=0.3*x" + newline + ...
            "init x=0.1,y=0.1" + newline + "done" + newline
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Forced = "x'=-x+sin(t)" + newline + "y'=x" + newline + "init x=0,y=0" + newline + ...
            "done" + newline
    end

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, p, m] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function tabs = planeTabs(testCase, st)
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            testCase.assertEqual(string({tabs.Children.Title}), ["2D" "3D" "Time"]);
        end

        function choose(testCase, st, title)
            tabs = testCase.planeTabs(st);
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function t = selected(testCase, st)
            t = string(testCase.planeTabs(st).SelectedTab.Title);
        end

        function h = series(~, st, name)
            h = findobj(st.Figure, "Tag", "pc-time-series");
            if nargin > 2
                h = h(arrayfun(@(l) string(l.UserData) == name, h));
            end
        end

        function push(testCase, st, tag)
            b = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(b, 1, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function pick(testCase, st, names)
            box = findobj(st.Figure, "Tag", "pc-time-vars");
            testCase.assertNumElements(box, 1);
            box.Value = cellstr(names);
            box.ValueChangedFcn(box, struct());
        end

        function text = emptyText(~, st)
            h = findobj(st.Figure, "Tag", "pc-time-empty", "-and", "Visible", "on");
            text = "";
            if ~isempty(h)
                text = string(h.String);
            end
        end
    end

    methods (Test)
        function theTimeAxesAreMadeOnlyWhenTheTabIsShown(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.clickAt(1, 1);
            % The axes of the T-D view in the side column are not counted:
            % they are there with the points, on every tab of the plane.
            made = @() findall(st.Figure, "Type", "axes", "-not", "Tag", "pc-td-axes");
            testCase.verifyNumElements(made(), 2);
            testCase.verifyEmpty(testCase.series(st));
            testCase.choose(st, "Time");
            testCase.verifyNumElements(made(), 3);
            testCase.verifyNumElements(testCase.series(st), 2);
        end

        function eachVariableIsDrawnAgainstT(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(3);
            tr = p.clickAt(2, -1);
            testCase.choose(st, "Time");
            x = testCase.series(st, "x");
            y = testCase.series(st, "y");
            testCase.assertNumElements(x, 1);
            testCase.assertNumElements(y, 1);
            testCase.verifyEqual(x.XData(:), tr.T);
            testCase.verifyEqual(x.YData(:), tr.X(:, 1));
            testCase.verifyEqual(y.YData(:), tr.X(:, 2));
            testCase.verifyNotEqual(x.Color, y.Color);
            testCase.verifyEqual(string(x.Parent.XLabel.String), "t");
            testCase.verifyEqual(string(x.Parent.Legend.String), ["x" "y"]);
            testCase.verifyEqual(testCase.emptyText(st), "");
            % A second run is added while the tab is shown: each run then
            % takes its color of the plane.
            p.clickAt(1, 1);
            x = testCase.series(st, "x");
            testCase.assertNumElements(x, 2);
            testCase.verifyNotEqual(x(1).Color, x(2).Color);
            testCase.verifyEqual(string(x(1).Parent.Legend.String), ["x" "y"]);
        end

        function theTimeSeriesFollowsTAndTheParameters(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.clickAt(1, 1);
            testCase.choose(st, "Time");
            testCase.push(st, "pc-t-double");
            x = testCase.series(st, "x");
            testCase.verifyEqual(x.XData(end), 4, AbsTol = 1e-12);
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            tbl.CellEditCallback(tbl, struct("Indices", [1 2], "NewData", -0.5));
            x = testCase.series(st, "x");
            testCase.verifyEqual(x.YData(end), exp(-2), AbsTol = 1e-7);
            testCase.verifyEqual(testCase.selected(st), "Time", "an edit keeps the tab");
            p.setWindow([-3 3 -3 3]);
            testCase.verifyEqual(testCase.selected(st), "Time");
        end

        function aZoomedAxesShowsTheWholeOfANewRun(testCase)
            % A zoom sets fixed limits; left in place they would cut a
            % longer run off.
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.clickAt(1, 1);
            testCase.choose(st, "Time");
            ax = findobj(st.Figure, "Tag", "pc-time-axes");
            ax.XLim = [0 0.5];
            ax.YLim = [0 0.1];
            testCase.push(st, "pc-t-double");
            % The new limits are worked out when the window next draws, so
            % the modes are what can be read at once.
            testCase.verifyEqual(string(ax.XLimMode), "auto");
            testCase.verifyEqual(string(ax.YLimMode), "auto");
        end

        function theLegendAndTheToolbarStayOffTheRuns(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.clickAt(1, 1);
            testCase.choose(st, "Time");
            ax = findobj(st.Figure, "Tag", "pc-time-axes");
            testCase.verifyEqual(string(ax.Legend.Location), "northoutside");
            testCase.verifyEqual(string(ax.Toolbar.Visible), "off");
        end

        function anEmptyTimeTabSaysHowToStart(testCase)
            [st, p] = testCase.open(testCase.Linear);
            testCase.choose(st, "Time");
            testCase.verifyEqual(testCase.emptyText(st), "Press Run, or click in the 2D tab");
            testCase.push(st, "pc-run-initial");
            testCase.verifyEqual(testCase.emptyText(st), "");
            testCase.verifyNumElements(testCase.series(st), 2);
            p.clear();
            testCase.verifyEmpty(testCase.series(st));
            testCase.verifyEqual(testCase.emptyText(st), "Press Run, or click in the 2D tab");
        end

        function anEmptyTimeTabNamesTheMissingStart(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations("x' = r + x^2");
            st.Editor.setParameters("r=-1");
            testCase.assertTrue(st.Editor.check());
            testCase.verifyEqual(testCase.selected(st), "Time");
            testCase.verifyEqual(testCase.emptyText(st), ...
                "Give a start value for x and press Run, or click in the 2D tab");
        end

        function theListChoosesTheVariables(testCase)
            [st, p] = testCase.open(testCase.Five);
            p.setT(1);
            testCase.push(st, "pc-run-initial");
            testCase.choose(st, "Time");
            box = findobj(st.Figure, "Tag", "pc-time-vars");
            testCase.verifyEqual(string(box.Items), ["a" "b" "c" "d" "e"]);
            testCase.verifyEqual(string(box.Value), ["a" "b" "c" "d"]);
            testCase.verifyNumElements(testCase.series(st), 4);
            testCase.pick(st, "e");
            h = testCase.series(st);
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.YData(1), 5);
            testCase.verifyEqual(string(h.Parent.Legend.String), "e");
            testCase.pick(st, strings(1, 0));
            testCase.verifyEmpty(testCase.series(st));
            testCase.verifySubstring(testCase.emptyText(st), "Choose a variable");
        end

        function aOneVariableOdeOpensOnTheTimeTab(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            testCase.verifyEqual(testCase.selected(st), "Time");
            testCase.verifyEqual(testCase.emptyText(st), "Press Run, or click in the 2D tab");
            p.setT(2);
            testCase.push(st, "pc-run-initial");
            tr = p.Items{end};
            x = testCase.series(st, "x");
            testCase.assertNumElements(x, 1);
            testCase.verifyEqual(x.YData(:), tr.X);
            testCase.verifyEqual(testCase.selected(st), "Time");
            testCase.choose(st, "2D");
            testCase.verifyEqual(testCase.selected(st), "2D");
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-trajectory"), 1);
        end

        function aSessionOfOneVariableOpensOnTheTimeTabWithItsRuns(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.setT(1);
            testCase.push(st, "pc-run-initial");
            file = fullfile(testCase.Temp, "line.pcsession.json");
            st.saveSession(file);
            [st2, q] = testCase.open(testCase.Linear);
            testCase.choose(st2, "Time");
            st2.openSession(file);
            testCase.verifyEqual(testCase.selected(st2), "Time");
            x = testCase.series(st2, "x");
            testCase.assertNumElements(x, 1);
            testCase.verifyEqual(x.YData(:), q.Items{1}.X);
            testCase.verifyEmpty(testCase.series(st2, "y"));
            box = findobj(st2.Figure, "Tag", "pc-time-vars");
            testCase.verifyEqual(string(box.Items), "x");
        end

        function mapIteratesAreDotsAgainstN(testCase)
            [st, p] = testCase.open(testCase.Henon);
            p.setT(5);
            testCase.push(st, "pc-run-initial");
            testCase.choose(st, "Time");
            x = testCase.series(st, "x");
            testCase.assertNumElements(x, 1);
            testCase.verifyEqual(x.XData(:), (0:5).');
            testCase.verifyEqual(x.YData(:), p.Items{1}.X(:, 1));
            testCase.verifyEqual(string(x.LineStyle), "none");
            testCase.verifyEqual(string(x.Marker), ".");
            testCase.verifyEqual(string(x.Parent.XLabel.String), "n");
        end

        function aBackwardRunAndARunThatStoppedEarlyAreShown(testCase)
            [st, p] = testCase.open(testCase.Blow);
            testCase.choose(st, "Time");
            p.setT(5);
            tr = p.clickAt(1, 0.5);
            testCase.assertNotEqual(tr.Stop, "End");
            x = testCase.series(st, "x");
            testCase.verifyEqual(x.XData(end), tr.T(end));
            s = findobj(st.Figure, "Tag", "pc-time-stop");
            testCase.assertNumElements(s, 2, "one mark per variable at the end of the run");
            testCase.verifyEqual(s(1).XData, tr.T(end));
            testCase.verifySubstring(string(x.Parent.Title.String), "1 run stopped early");
            p.clear();
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-stop"));
            p.setDirection("Backward");
            tr = p.clickAt(0.5, 0.5);
            x = testCase.series(st, "x");
            testCase.verifyEqual(x.XData(end), tr.T(end));
            testCase.verifyLessThan(x.XData(end), 0);
        end

        function aForcedModelRunsOnTheTimeTab(testCase)
            [st, p] = testCase.open(testCase.Forced);
            p.setT(2);
            testCase.push(st, "pc-run-initial");
            testCase.choose(st, "Time");
            y = testCase.series(st, "y");
            testCase.verifyEqual(y.YData(:), p.Items{1}.X(:, 2));
        end

        function theTimeTabLeavesTheZAxisAlone(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setZAxis("z");
            testCase.verifyEqual(testCase.selected(st), "3D");
            testCase.choose(st, "Time");
            testCase.verifyEqual(p.ZIndex, 3);
            testCase.verifyEqual(testCase.selected(st), "Time");
            p.setT(2);
            testCase.verifyEqual(testCase.selected(st), "Time");
            testCase.choose(st, "3D");
            testCase.verifyEqual(p.ZIndex, 3);
            testCase.choose(st, "Time");
            testCase.choose(st, "2D");
            testCase.verifyEqual(p.ZIndex, 0);
            % A new z axis shows the 3D view.
            testCase.choose(st, "Time");
            p.setZAxis("z");
            testCase.verifyEqual(testCase.selected(st), "3D");
        end

        function aNewModelBuildsANewTimeTab(testCase)
            st = testCase.open(testCase.Three);
            testCase.choose(st, "Time");
            m2 = phasecont.Model.fromSource(testCase.Linear);
            testCase.addTeardown(@() delete(m2));
            st.openModel(m2);
            testCase.choose(st, "Time");
            box = findobj(st.Figure, "Tag", "pc-time-vars");
            testCase.assertNumElements(box, 1);
            testCase.verifyEqual(string(box.Items), ["x" "y"]);
            delete(st.Plane);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-vars"));
            testCase.verifyNumElements(findall(st.Figure, "Type", "axes"), 3);
        end
    end
end
