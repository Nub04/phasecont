classdef StudioPlaneRepairTest < matlab.unittest.TestCase
    % Repairs of the phase plane of phasecont.app.Studio: the Points table,
    % the tab of a new model, a run that is computed while the model
    % changes, the Closed orbits panel over an edit, the slider ranges after
    % Reset, the pop-out windows and some texts. The windows are hidden.

    properties (Constant)
        Competition = "x'=x*(1-x/100-0.005*y)" + newline + "y'=0.5*y*(1-y/80-0.004*x)" ...
            + newline + "init x=5,y=5" + newline + "done" + newline
        Decay = "par a=1" + newline + "x'=-a*x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Sinks = "x'=-x" + newline + "y'=-2*y" + newline + "init x=1,y=1" + newline + "done" + newline
        Steeper = "x'=-x" + newline + "y'=-3*y" + newline + "init x=1,y=1" + newline + "done" + newline
        Other = "u'=-u" + newline + "v'=-v" + newline + "init u=1,v=1" + newline + "done" + newline
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + "done" + newline
        Spread = "x'=-(x-0.000012345)" + newline + "y'=-(y+123456)" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-y" + newline + "z'=3-z" + newline + ...
            "init x=0.5,y=0.5,z=0" + newline + "done" + newline
        Henon = "x(t+1)=1-1.4*x^2+y" + newline + "y(t+1)=0.3*x" + newline + ...
            "init x=0.1,y=0.1" + newline + "done" + newline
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
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function [st, p] = open(testCase, text)
            m = testCase.model(text);
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function enter(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        function editParam(testCase, st, row, value)
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            tbl.CellEditCallback(tbl, struct("Indices", [row 2], "NewData", value));
        end

        function choose(testCase, st, title)
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function t = selected(testCase, st)
            t = string(testCase.one(st, "pc-plane-tabs").SelectedTab.Title);
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function duringRun(~, p, action)
            p.ClickHook = [];
            action();
        end

        function t = orbitText(testCase, st)
            t = strjoin(string(testCase.one(st, "pc-orbit-result").Value), newline);
        end

        function r = region(testCase, st)
            r = zeros(1, 4);
            tags = "pc-orbit-" + ["x0" "x1" "y0" "y1"];
            for k = 1:4
                r(k) = testCase.one(st, tags(k)).Value;
            end
        end

        function f = windowBox(testCase, st, name, side)
            % The box "NAME from" (SIDE 1) or "to" (SIDE 2) under More.
            % The Closed orbits panel has labels with the same words, and
            % its boxes have tags; the plane's label and its two boxes,
            % which have none, share one row grid.
            boxes = gobjects(0, 1);
            for label = findall(st.Figure, "Type", "uilabel", "Text", char(name + " from")).'
                boxes = [boxes; findall(label.Parent, "Type", "uinumericeditfield", "Tag", "")]; %#ok<AGROW>
            end
            testCase.assertNumElements(boxes, 2);
            columns = arrayfun(@(b) b.Layout.Column, boxes);
            [~, order] = sort(columns);
            f = boxes(order(side));
        end

        function typeBox(~, f, value)
            f.Value = value;
            f.ValueChangedFcn(f, struct());
        end

        function toggle(testCase, st, tag, value)
            b = testCase.one(st, tag);
            b.Value = value;
            b.ValueChangedFcn(b, struct());
        end
    end

    methods (Test)
        % ---- the Points table ----

        function thePointsTableShowsRoundingNoiseAsZero(testCase)
            [st, p] = testCase.open(testCase.Competition);
            p.setWindow([-1 120 -1 100]);
            tbl = testCase.one(st, "pc-auto-table");
            testCase.assertGreaterThan(size(tbl.Data, 1), 2);
            v = [tbl.Data{:, 1:2}];
            testCase.verifyTrue(all(v == 0 | abs(v) > 1e-9), mat2str(v));
            % The points themselves are not changed.
            u = [p.AutoEquilibria.U];
            testCase.verifyEqual(sort(v(:)), sort(u(:)), AbsTol = 1e-9);
        end

        function theNumbersOfThePointsAreShownWhole(testCase)
            [st, p] = testCase.open(testCase.Spread);
            p.setWindow([-1 1 -200000 0]);
            tbl = testCase.one(st, "pc-auto-table");
            testCase.assertSize(tbl.Data, [1 3]);
            testCase.verifyEqual(string(tbl.ColumnFormat(1:2)), ["short g" "short g"]);
            % "1.2345e-05" and "-1.2346e+05" need more than 50 pixels.
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{1}, 75);
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{2}, 75);
        end

        function theTooltipOfThePointsHasTheWholeTypes(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setWindow([-1 1 -1 1]);
            tbl = testCase.one(st, "pc-auto-table");
            tip = strjoin(string(tbl.Tooltip), newline);
            testCase.verifySubstring(tip, "inside the window");
            testCase.verifySubstring(tip, "P1: " + string(tbl.Data{1, 3}));
        end

        function theOpeningPictureSaysThatTheWindowWasSearched(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(testCase.model(testCase.Competition), true);
            testCase.verifySubstring(st.Plane.Status, "Points lists the equilibria inside the window.");
            st.openEdited(testCase.model(testCase.Henon), true);
            testCase.verifySubstring(st.Plane.Status, "Points lists the fixed points inside the window.");
        end

        % ---- the tab of a new model ----

        function aNewPlaneModelLeavesTheTimeTabThatTheAppChose(testCase)
            st = testCase.open(testCase.Cubic);
            testCase.verifyEqual(testCase.selected(st), "Time");
            st.openModel(testCase.model(testCase.Sinks));
            testCase.verifyEqual(testCase.selected(st), "2D");
        end

        function aSessionLeavesTheTimeTabThatTheAppChose(testCase)
            file = fullfile(testCase.Temp, "two.pcsession.json");
            save(phasecont.Session(testCase.model(testCase.Sinks), {}), file);
            st = testCase.open(testCase.Cubic);
            testCase.verifyEqual(testCase.selected(st), "Time");
            st.openSession(file);
            testCase.verifyEqual(testCase.selected(st), "2D");
        end

        function theTimeTabThatTheUserChoseStays(testCase)
            st = testCase.open(testCase.Sinks);
            testCase.choose(st, "Time");
            st.openModel(testCase.model(testCase.Decay));
            testCase.verifyEqual(testCase.selected(st), "Time");
        end

        function anEditKeepsTheTimeTab(testCase)
            st = testCase.open(testCase.Cubic);
            st.openEdited(testCase.model(testCase.Cubic), false);
            testCase.verifyEqual(testCase.selected(st), "Time");
            st.openModel(testCase.model(testCase.Sinks));
            testCase.verifyEqual(testCase.selected(st), "2D");
        end

        % ---- a run that is computed while the plane changes ----

        function aParameterEditDuringAClickRunLeavesNoOldRun(testCase)
            [st, p] = testCase.open(testCase.Decay);
            p.clickAt(1, 1);
            p.ClickHook = @() testCase.duringRun(p, @() testCase.editParam(st, 1, -2));
            tr = p.clickAt(0.5, 0.5);
            testCase.verifyEmpty(tr);
            testCase.verifyEqual(p.Params, -2);
            r = testCase.runs(p);
            testCase.verifyNumElements(r, 1);
            testCase.verifyTrue(all(cellfun(@(c) c.P == -2, r)));
            testCase.verifySubstring(p.Status, "was not drawn");
        end

        function aClearDuringAClickRunLeavesThePlaneEmpty(testCase)
            [~, p] = testCase.open(testCase.Decay);
            p.ClickHook = @() testCase.duringRun(p, @() p.clear());
            p.clickAt(0.5, 0.5);
            testCase.verifyEmpty(p.Items);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-trajectory"));
            testCase.verifySubstring(p.Status, "Cleared");
        end

        function aSessionOpenedDuringAClickRunKeepsOnlyItsRuns(testCase)
            file = fullfile(testCase.Temp, "one.pcsession.json");
            other = testCase.model(testCase.Sinks);
            save(phasecont.Session(other, {phasecont.simulate(other, [7 7], [0 1])}), file);
            [st, p] = testCase.open(testCase.Decay);
            p.ClickHook = @() testCase.duringRun(p, @() st.openSession(file));
            p.clickAt(0.5, 0.5);
            testCase.assertNumElements(p.Items, 1);
            testCase.verifyEqual(p.Items{1}.X0, [7; 7]);
        end

        % ---- the Closed orbits panel over an edit ----

        function anEditKeepsTheInputsOfTheClosedOrbitsPanel(testCase)
            st = testCase.open(testCase.Sinks);
            testCase.enter(st, "pc-orbit-test", 'Lyapunov');
            testCase.enter(st, "pc-orbit-expr", 'x^2 + 3*y^2');
            testCase.enter(st, "pc-orbit-x0", 0);
            testCase.enter(st, "pc-orbit-x1", 2);
            testCase.enter(st, "pc-orbit-y0", -1);
            testCase.enter(st, "pc-orbit-y1", 1);
            testCase.one(st, "pc-orbit-nx").Value = 11;
            testCase.push(st, "pc-orbit-check");
            testCase.assertFalse(startsWith(testCase.orbitText(st), "Press Check"), testCase.orbitText(st));
            st.openEdited(testCase.model(testCase.Steeper), false);
            testCase.verifyEqual(string(testCase.one(st, "pc-orbit-test").Value), "Lyapunov");
            testCase.verifyEqual(string(testCase.one(st, "pc-orbit-expr").Value), "x^2 + 3*y^2");
            testCase.verifyEqual(testCase.region(st), [0 2 -1 1]);
            testCase.verifyEqual(testCase.one(st, "pc-orbit-nx").Value, 11);
            testCase.verifyTrue(startsWith(testCase.orbitText(st), "Out of date"), testCase.orbitText(st));
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-orbit-mark"));
            % Check works on what was kept.
            testCase.push(st, "pc-orbit-check");
            testCase.verifyFalse(startsWith(testCase.orbitText(st), "Out of date"), testCase.orbitText(st));
            % Other variables start afresh.
            st.openModel(testCase.model(testCase.Other));
            testCase.verifyEqual(string(testCase.one(st, "pc-orbit-test").Value), "Gradient");
        end

        function theRegionThatThePanelFilledFollowsTheWindow(testCase)
            [st, p] = testCase.open(testCase.Sinks);
            p.setWindow([0 2 0 2.4]);
            testCase.verifyEqual(testCase.region(st), [0 2 0 2.4]);
            testCase.enter(st, "pc-orbit-x0", -0.5);
            p.setWindow([0 5 0 6]);
            testCase.verifyEqual(testCase.region(st), [-0.5 5 0 6]);
        end

        function aFastCheckOfTheWholeWindowFollowsTheWindow(testCase)
            fig = uifigure(Visible = "off");
            testCase.addTeardown(@() delete(fig));
            setappdata(fig, "window", [-1 1 -1 1]);
            m = testCase.model(testCase.Sinks);
            panel = phasecont.app.OrbitPanel(uipanel(fig), Model = @() m, ...
                Params = @() m.ParameterValues, Window = @() getappdata(fig, "window"), ...
                Axes = @() [], Status = @(~) []);
            panel.FastSeconds = Inf;
            b = findobj(fig, "Tag", "pc-orbit-check");
            b.ButtonPushedFcn(b, struct());
            setappdata(fig, "window", [0 5 0 6]);
            panel.followWindow();
            panel.refresh();
            testCase.verifyFalse(panel.OutOfDate);
            testCase.verifyEqual(panel.Result.Region(:).', [0 5 0 6]);
        end

        function theMessageForANamedQuantitySaysWhatVMayUse(testCase)
            st = testCase.open("x'=-x" + newline + "y'=-y" + newline + "En=x^2+y^2" ...
                + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.enter(st, "pc-orbit-test", 'Lyapunov');
            testCase.enter(st, "pc-orbit-expr", 'En');
            testCase.push(st, "pc-orbit-check");
            text = testCase.orbitText(st);
            testCase.verifySubstring(text, "variables, parameters and built-in functions");
            testCase.verifyFalse(contains(text, ".ode:"), text);
        end

        % ---- sliders, cases, pop-outs and texts ----

        function resetBringsBackTheSliderRanges(testCase)
            st = testCase.open(testCase.Decay);
            testCase.enter(st, "pc-slider-value-1", 1e6);
            testCase.enter(st, "pc-slider-value-1", 1);
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Limits, [0 1e6]);
            testCase.push(st, "pc-btn-reset");
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Limits, [0 2]);
            testCase.verifyEqual(testCase.one(st, "pc-slider-to-1").Value, 2);
        end

        function theTooltipOfACaseSaysWhatARightClickDoes(testCase)
            st = testCase.open(testCase.Decay);
            testCase.push(st, "pc-case-add");
            tip = strjoin(string(testCase.one(st, "pc-case").Tooltip), newline);
            testCase.verifyTrue(endsWith(tip, "Right click: rename, replace, delete"), tip);
        end

        function aMapWithoutNSaysToGiveNFirst(testCase)
            [st, p] = testCase.open(testCase.Henon);
            testCase.verifyTrue(startsWith(p.Status, "Give N, then click in the plot."), p.Status);
            testCase.choose(st, "Time");
            h = testCase.one(st, "pc-time-empty");
            testCase.verifyEqual(string(h.String), "Press Run, or click in the 2D tab");
        end

        function thePopOutsAreNotDocked(testCase)
            old = get(groot, "DefaultFigureWindowStyle");
            testCase.addTeardown(@() set(groot, "DefaultFigureWindowStyle", old));
            [st, p] = testCase.open(testCase.Decay);
            p.clickAt(1, 1);
            set(groot, "DefaultFigureWindowStyle", "docked");
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig));
            testCase.verifyEqual(string(fig.WindowStyle), "normal");
            testCase.choose(st, "Time");
            before = findall(groot, "Type", "figure", "Tag", "pc-pop-out-figure");
            testCase.push(st, "pc-pop-out-view");
            new = setdiff(findall(groot, "Type", "figure", "Tag", "pc-pop-out-figure"), before);
            testCase.assertNumElements(new, 1);
            testCase.addTeardown(@() delete(new));
            testCase.verifyEqual(string(new.WindowStyle), "normal");
        end

        % ---- the window boxes and the status line ----

        function aWindowEndThatDoesNotFitYetStaysInItsBox(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setWindow([-1 3 -1 1]);
            testCase.typeBox(testCase.windowBox(st, "x", 1), 5);
            testCase.verifySubstring(p.Status, "x from must be smaller than x to");
            testCase.verifyEqual(testCase.windowBox(st, "x", 1).Value, 5);
            testCase.verifyEqual(p.Window, [-1 3 -1 1]);
            testCase.typeBox(testCase.windowBox(st, "x", 2), 10);
            testCase.verifyEqual(p.Window, [5 10 -1 1]);
            testCase.typeBox(testCase.windowBox(st, "y", 2), -4);
            testCase.verifySubstring(p.Status, "y from must be smaller than y to");
            testCase.typeBox(testCase.windowBox(st, "y", 1), -6);
            testCase.verifyEqual(p.Window, [5 10 -6 -4]);
            p.setZAxis("z");
            p.setZWindow([0 2]);
            testCase.typeBox(testCase.one(st, "pc-z-from"), 4);
            testCase.verifySubstring(p.Status, "z from must be smaller than z to");
            testCase.typeBox(testCase.one(st, "pc-z-to"), 8);
            testCase.verifyEqual(p.ZWindow, [4 8]);
        end

        function theStatusSaysWhatAWindowEditOrAButtonDid(testCase)
            [st, p] = testCase.open(testCase.Sinks);
            p.setWindow([-1 3 -1 1]);
            testCase.typeBox(testCase.windowBox(st, "x", 2), 4);
            testCase.verifyTrue(startsWith(p.Status, "Window: x -1 to 4, y -1 to 1."), p.Status);
            testCase.toggle(st, "pc-btn-arrows", true);
            testCase.verifyEqual(p.Status, "Arrows on.");
            testCase.toggle(st, "pc-btn-arrows", false);
            testCase.verifyEqual(p.Status, "Arrows off.");
            testCase.toggle(st, "pc-btn-nullclines", true);
            testCase.verifyEqual(p.Status, "Nullclines on: x' = 0 (orange) and y' = 0 (blue).");
            testCase.toggle(st, "pc-btn-nullclines", false);
            testCase.verifyEqual(p.Status, "Nullclines off.");
            testCase.toggle(st, "pc-btn-backward", true);
            testCase.verifyEqual(p.Status, "Direction: runs go forward and backward in time.");
            testCase.toggle(st, "pc-btn-backward", false);
            testCase.verifyEqual(p.Status, "Direction: runs go forward in time.");
        end

        function aMapRunThatBlowsUpSaysWhy(testCase)
            [~, p] = testCase.open(testCase.Henon);
            p.setT(100);
            p.clickAt(3, 3);
            testCase.verifySubstring(p.Status, "The values became infinite or NaN.");
            testCase.verifyTrue(endsWith(p.Status, "(Error)."), p.Status);
        end

        function aRunThatNeverStartsIsNotCalledARun(testCase)
            [~, p] = testCase.open("x'=sqrt(x)-y" + newline + "y'=log(x)+1-y" + newline + ...
                "init x=1,y=0.5" + newline + "done" + newline);
            p.setDirection("Both");
            p.clickAt(-0.5, 0.5);
            testCase.verifyTrue(startsWith(p.Status, "No run from (-0.5, 0.5)."), p.Status);
            testCase.verifyEqual(count(p.Status, "(Error): the model could not be evaluated"), 1, p.Status);
            p.clickAt(1, 0.5);
            testCase.verifyTrue(startsWith(p.Status, "Integrated from (1, 0.5)"), p.Status);
        end

        function aPickedPointShowsItsEigenvalues(testCase)
            [~, p] = testCase.open("x'=y" + newline + "y'=-x-0.3*y" + newline + "done" + newline);
            p.selectPoint(1);
            testCase.verifySubstring(p.Status, "Eigenvalues: ");
            testCase.verifySubstring(p.Status, "-0.15+0.9887i");
            testCase.verifySubstring(p.Status, "-0.15-0.9887i");
            [~, p] = testCase.open(testCase.Henon);
            p.selectPoint(1);
            testCase.verifySubstring(p.Status, "Multipliers: ");
        end

        function theStatusSaysWhenTheNumberOfEquilibriaChanges(testCase)
            [st, p] = testCase.open("par a=0" + newline + "x'=x-x^3+a" + newline + "y'=-y" ...
                + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 3);
            testCase.editParam(st, 1, 0.5);
            testCase.verifyTrue(endsWith(p.Status, "Equilibria in the window: 3 before, 1 now."), p.Status);
            testCase.editParam(st, 1, 0.6);
            testCase.verifyFalse(contains(p.Status, "before"), p.Status);
            % A drag says it when the slider is let go, not on the way.
            p.dragParameter("a", 0.1, false);
            testCase.verifyFalse(contains(p.Status, "before"), p.Status);
            p.dragParameter("a", 0, false);
            p.dragParameter("a", 0, true);
            testCase.verifyTrue(endsWith(p.Status, "Equilibria in the window: 1 before, 3 now."), p.Status);
        end

        % ---- the T-D view ----

        function aClickInTheTraceDeterminantViewPicksThePoint(testCase)
            [st, p] = testCase.open("x'=x-x^3" + newline + "y'=-y" + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 3);
            marks = findobj(st.Figure, "Tag", "pc-td-point", "-and", "Visible", "on");
            testCase.assertNumElements(marks, 3);
            h = marks([marks.UserData] == 2);
            testCase.verifyEqual(string(h.HitTest), "on");
            testCase.verifyNotEqual(string(h.PickableParts), "none");
            testCase.assertNotEmpty(h.ButtonDownFcn);
            h.ButtonDownFcn(h, struct());
            testCase.verifyEqual(p.SelectedIndex, 2);
            testCase.verifySubstring(p.Status, "Point P2");
            tbl = testCase.one(st, "pc-td-table");
            testCase.assertNotEmpty(tbl.CellSelectionCallback);
            tbl.CellSelectionCallback(tbl, struct("Indices", [3 2]));
            testCase.verifyEqual(p.SelectedIndex, 3);
        end

        function aStateMovedOutOfTheWindowIsSaidAndFitted(testCase)
            [st, p] = testCase.open(testCase.Decay);
            p.moveTo("a", 2, [0.5; 0.5]);
            testCase.verifyFalse(contains(p.Status, "outside the window"), p.Status);
            p.moveTo("a", 2, [50; 60]);
            testCase.verifySubstring(p.Status, "The point is outside the window: press Fit.");
            note = @() p.outsideNote();
            testCase.push(st, "pc-fit-window");
            testCase.verifyTrue(p.Window(1) < 50 && p.Window(2) > 50, mat2str(p.Window));
            testCase.verifyTrue(p.Window(3) < 60 && p.Window(4) > 60, mat2str(p.Window));
            % What RunPanel adds to its own status after a diagram click.
            testCase.verifyEqual(note(), "");
            p.setWindow([-1 1 -1 1]);
            testCase.verifyEqual(note(), " The point is outside the window: press Fit.");
        end

        % ---- the 3D view ----

        function the3DViewComesBackAfterAVisitToThe2DTab(testCase)
            text = "x'=-x" + newline + "y'=-y" + newline + "z'=3-z" + newline + "w'=-w" + newline ...
                + "init x=0.5,y=0.5,z=0,w=0.2" + newline + "done" + newline;
            [st, p] = testCase.open(text);
            p.setZAxis("w");
            p.setZWindow([-5 9]);
            p.Axes.View = [30 10];
            testCase.choose(st, "2D");
            testCase.assertEqual(p.ZIndex, 0);
            testCase.choose(st, "3D");
            testCase.verifyEqual(p.ZIndex, 4);
            testCase.verifyEqual(p.ZWindow, [-5 9]);
            testCase.verifyEqual(p.Axes.View, [30 10]);
            % Also over an edit that is made in the 2D tab.
            testCase.choose(st, "2D");
            st.openEdited(testCase.model(replace(text, "3-z", "2-z")), false);
            p = st.Plane;
            testCase.choose(st, "3D");
            testCase.verifyEqual(p.ZIndex, 4);
            testCase.verifyEqual(p.ZWindow, [-5 9]);
            testCase.verifyEqual(p.Axes.View, [30 10]);
        end

        function theMarkedOriginIsInTheTraceDeterminantView(testCase)
            % r' = r (1 - r^2), theta' = 1: at 0 the Jacobian is [1 -1; 1 1],
            % so T = 2 and D = 2.
            [st, p] = testCase.open("r'=r*(1-r^2)" + newline + "theta'=1" + newline + ...
                "init r=0.5,theta=0" + newline + "done" + newline);
            p.setCoordinates("polar");
            testCase.assertNumElements(p.AutoSingular, 1);
            tbl = testCase.one(st, "pc-td-table");
            testCase.verifySize(tbl.Data, [1 4]);
            testCase.verifyEqual(str2double(string(tbl.Data(1, 2:3))), [2 2], AbsTol = 1e-6);
            % Its row and mark give no start, as the row of the Points list.
            tbl.CellSelectionCallback(tbl, struct("Indices", [1 1]));
            testCase.verifySubstring(p.Status, "on the coordinate singular set");
        end

        % ---- nullclines, pop-outs and the Time tab ----

        function theKeyNamesOnlyTheNullclinesThatAreDrawn(testCase)
            [st, p] = testCase.open("x'=x-5" + newline + "y'=-y" + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            p.showNullclines(true);
            key = testCase.one(st, "pc-color-line");
            testCase.verifyFalse(contains(key.Text, "x' = 0"), key.Text);
            testCase.verifySubstring(key.Text, "y' = 0");
            p.setWindow([0 10 -1 1]);
            testCase.verifySubstring(key.Text, "x' = 0");
            [st, p] = testCase.open("r'=r*(1-r^2)" + newline + "theta'=1" + newline + ...
                "init r=0.5,theta=0" + newline + "done" + newline);
            p.setCoordinates("polar");
            p.showNullclines(true);
            key = testCase.one(st, "pc-color-line");
            testCase.verifyFalse(contains(key.Text, "theta' = 0"), key.Text);
            testCase.verifySubstring(p.Status, "r' = 0 (orange).");
            testCase.verifyFalse(contains(p.Status, "theta' = 0"), p.Status);
        end

        function aPopOutKeepsTheNullclineLegend(testCase)
            [~, p] = testCase.open(testCase.Sinks);
            f = p.popOut();
            testCase.addTeardown(@() delete(f));
            testCase.verifyEmpty(findall(f, "Type", "legend"));
            p.showNullclines(true);
            f = p.popOut();
            testCase.addTeardown(@() delete(f));
            lg = findall(f, "Type", "legend");
            testCase.assertNumElements(lg, 1);
            testCase.verifyEqual(string(lg.String), ["x' = 0" "y' = 0"]);
            testCase.verifyEqual(string(lg.Interpreter), "none");
        end

        function aPopOutKeepsTheGridOfTheWindow(testCase)
            [~, p] = testCase.open(testCase.Three);
            p.setZAxis("z");
            p.setGrid("cylindrical");
            f = p.popOut();
            testCase.addTeardown(@() delete(f));
            ax = findall(f, "Type", "axes");
            testCase.verifyEqual([ax.XGrid ax.YGrid ax.ZGrid], [p.Axes.XGrid p.Axes.YGrid p.Axes.ZGrid]);
            testCase.verifyEqual(string(ax.XGrid), "off");
        end

        function theTimePlotStaysReadableAfterABlowUp(testCase)
            [st, p] = testCase.open("x'=x^2" + newline + "y'=-y" + newline + "done" + newline);
            p.clickAt(0.5, 0.5);
            p.clickAt(-0.5, -0.5);
            testCase.choose(st, "Time");
            ax = testCase.one(st, "pc-time-axes");
            testCase.verifyGreaterThan(ax.YLim(1), -100);
            testCase.verifyLessThan(ax.YLim(2), 100);
            testCase.verifyLessThan(ax.YLim(1), -0.5);
            testCase.verifyGreaterThan(ax.YLim(2), 0.5);
            st = testCase.open("x'=x^2" + newline + "init x=0.5" + newline + "done" + newline);
            ax = testCase.one(st, "pc-time-axes");
            testCase.verifyLessThan(ax.YLim(2), 100);
        end

        function theChosenVariablesOfTheTimeTabSurviveAnEdit(testCase)
            text = "a'=-a" + newline + "b'=-b" + newline + "c'=-c" + newline + "d'=-d" + newline ...
                + "e'=-e" + newline + "done" + newline;
            st = testCase.open(text);
            testCase.choose(st, "Time");
            list = testCase.one(st, "pc-time-vars");
            list.Value = {'c', 'e'};
            list.ValueChangedFcn(list, struct());
            st.openEdited(testCase.model(replace(text, "e'=-e", "e'=-2*e")), false);
            list = testCase.one(st, "pc-time-vars");
            testCase.verifyEqual(reshape(string(list.Value), 1, []), ["c" "e"]);
            % Also when the tab was not shown between two edits.
            testCase.choose(st, "2D");
            st.openEdited(testCase.model(text), false);
            st.openEdited(testCase.model(replace(text, "e'=-e", "e'=-3*e")), false);
            testCase.choose(st, "Time");
            list = testCase.one(st, "pc-time-vars");
            testCase.verifyEqual(reshape(string(list.Value), 1, []), ["c" "e"]);
        end

        function the3DRotationSurvivesAnEdit(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setZAxis("z");
            p.Axes.View = [10 20];
            st.openEdited(testCase.model(replace(testCase.Three, "3-z", "2-z")), false);
            testCase.verifyEqual(st.Plane.Axes.View, [10 20]);
        end

        function theTimeTabOfADelayModelDoesNotAskForARun(testCase)
            st = testCase.open("x'=y" + newline + "y'=-delay(x,1)" + newline + "init x=1,y=0" ...
                + newline + "done" + newline);
            testCase.choose(st, "Time");
            h = testCase.one(st, "pc-time-empty");
            testCase.verifyEqual(string(h.String), "The plane has no time plot for a delay model.");
        end

        function aGridThatNeedsThreeVariablesSaysSo(testCase)
            [~, p] = testCase.open(testCase.Sinks);
            for grid_ = ["cylindrical" "spherical"]
                try
                    p.setGrid(grid_);
                    testCase.verifyFail("no refusal");
                catch err
                    testCase.verifyEqual(string(err.identifier), "phasecont:app:coordinates");
                    testCase.verifySubstring(string(err.message), "needs a model with three variables");
                end
            end
        end

        function theTimeLegendFollowsTheTheme(testCase)
            [st, p] = testCase.open(testCase.Decay);
            st.setTheme("light");
            p.clickAt(1, 1);
            testCase.choose(st, "Time");
            st.setTheme("dark");
            ax = testCase.one(st, "pc-time-axes");
            for name = ["x" "y"]
                key = findobj(ax, "Tag", "pc-time-key", "-and", "DisplayName", char(name));
                series = findobj(ax, "Tag", "pc-time-series", "-and", "UserData", name);
                testCase.assertNotEmpty(series);
                testCase.verifyEqual(key.Color, series(1).Color, name);
            end
        end

        function theLabelsFitTheSizeTheAxesGetInTheEnd(testCase)
            % The layout sets the size of the axes after the points are
            % drawn. A new layout by hand then has nothing to move.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Figure.Position(3:4) = [1400 850];
            st.applyLayout();
            st.Editor.setEquations(["x' = y"; "y' = x - x^3 - c*y"]);
            st.Editor.setParameters("c=0.25");
            st.Editor.setInitial("x=1.5, y=0");
            testCase.assertTrue(st.Editor.check());
            ax = st.Plane.Axes;
            fixtures.waitForPlaced(ax);
            % Until the axes are wide and two looks agree.
            last = [];
            clock = tic;
            while toc(clock) < 60
                drawnow
                pause(0.05)
                inner = ax.InnerPosition;
                if inner(3) > 600 && isequal(inner, last)
                    break
                end
                last = inner;
            end
            testCase.assertGreaterThan(ax.InnerPosition(3), 600);
            pause(0.3)
            drawnow
            found = [spots("pc-auto-label"); spots("pc-point-name")];
            st.applyLayout();
            wanted = [spots("pc-auto-label"); spots("pc-point-name")];
            testCase.assertSize(found, [6 2]);
            testCase.verifyEqual(found, wanted, "AbsTol", 0.5);

            function P = spots(tag)
                % The places of the labels in pixels of the axes.
                h = findobj(ax, "Tag", tag);
                P = zeros(numel(h), 2);
                for q = 1:numel(h)
                    P(q, :) = h(q).Position(1:2) ./ [diff(ax.XLim) diff(ax.YLim)] ...
                        .* ax.InnerPosition(3:4);
                end
            end
        end

        function theKeyOfThe3DViewSaysWhereAClickStarts(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setZAxis("z");
            key = testCase.one(st, "pc-color-line");
            testCase.verifySubstring(key.Text, "click to start a run on z = 0");
            p.setSlice("z", 1.5);
            testCase.verifySubstring(key.Text, "click to start a run on z = 1.5");
        end

        % ---- notes and session files ----

        function theNoteNamesEveryIgnoredOption(testCase)
            [~, p] = testCase.open("x'=-x+t" + newline + "init x=1" + newline + ...
                "@ t0=5,total=2,meth=rk4,dt=.01,trans=0,njmp=2" + newline + "done" + newline);
            testCase.verifySubstring(strjoin(p.Notes, newline), ...
                "The model sets @ dt, meth, njmp, t0, trans.");
        end

        function aSessionSettingThatIsNotTextIsLeftOut(testCase)
            file = fullfile(testCase.Temp, "odd.pcsession.json");
            save(phasecont.Session(testCase.model(testCase.Sinks), {}), file);
            plain = string(fileread(file));
            for bad = ["{""coordinates"":{""a"":1}}" "{""coordinates"":[""a"",""b""]}" ...
                    "{""grid"":{""a"":1},""convention"":7}"]
                f = fopen(file, "w");
                fwrite(f, char(regexprep(plain, "^\s*\{", "{""app"":" + bad + ",", "once")));
                fclose(f);
                st = testCase.open(testCase.Decay);
                st.openSession(file);
                testCase.verifyEqual(st.Plane.Model.Variables(:).', ["x" "y"]);
                testCase.verifyEqual(st.Plane.Coordinates, "euclidean");
                testCase.verifySubstring(strjoin(st.Plane.Notes, newline), "is not text", bad);
                testCase.verifyNotEmpty(st.Plane.AutoEquilibria);
            end
        end
    end

    methods (Test)
        % ---- a session opened over another model ----

        function resetAfterASessionDoesNotTakeTheZRangeOfTheLastModel(testCase)
            file = fullfile(testCase.Temp, "cylinder.pcsession.json");
            [st, p] = testCase.open(testCase.Three);
            p.setCoordinates("cylindrical");
            testCase.assertEqual(p.ZIndex, 3, "the session has z on the z axis");
            st.saveSession(file);
            % What Reset gives in a window that showed no other 3D view.
            fresh = testCase.open(testCase.Sinks);
            fresh.openSession(file);
            testCase.assertEqual(fresh.Plane.ZIndex, 3, "the session opens in 3D");
            testCase.push(fresh, "pc-btn-reset");
            want = fresh.Plane.ZWindow;
            % A model whose z runs far from the z range of the session. The
            % first click on its 3D tab notes the range that holds the run.
            tall = testCase.model("x'=-x" + newline + "y'=-y" + newline + "z'=40-z" + newline ...
                + "init x=0.5,y=0.5,z=0" + newline + "done" + newline);
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(tall, true);
            testCase.choose(st, "3D");
            testCase.assertEqual(st.Plane.ZIndex, 3, "the first model has z on the z axis");
            testCase.assertNotEqual(st.Plane.ZWindow, want, "the two z ranges differ");
            st.openSession(file);
            testCase.assertEqual(st.Plane.ZIndex, 3, "the session opens in 3D");
            testCase.push(st, "pc-btn-reset");
            testCase.verifyEqual(st.Plane.ZWindow, want, ...
                "Reset takes the z range of the model that was open before the session");
            testCase.verifyEqual(st.Plane.Axes.ZLim, want, ...
                "the z axis shows the range of the model that was open before the session");
        end

        function anEditAfterASessionStartsNoRunThatTheLastModelWaitedFor(testCase)
            file = fullfile(testCase.Temp, "noruns.pcsession.json");
            sinks = testCase.model("@ total=4" + newline + testCase.Sinks);
            save(phasecont.Session(sinks, {}), file);
            % A model typed in the window with no initial value for y: its
            % opening run waits for that value.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x' = -x"; "y' = -y"]);
            st.Editor.setParameters("");
            st.Editor.setInitial("x = 1");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.assertSubstring(st.Status, "Enter an initial value for y first.", ...
                "the opening run of the first model waits");
            testCase.assertEmpty(testCase.runs(st.Plane), "the first model has no run");
            st.openSession(file);
            testCase.assertEmpty(st.Plane.Items, "the session holds no runs");
            st.openEdited(testCase.model("@ total=4" + newline + testCase.Steeper), false);
            testCase.verifyEmpty(testCase.runs(st.Plane), ...
                "the edit starts a run that the session never had");
        end
    end
end
