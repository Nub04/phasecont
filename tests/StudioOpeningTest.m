classdef StudioOpeningTest < matlab.unittest.TestCase
    % Tests what the phase plane in phasecont.app.Studio shows when a model
    % comes from the model editor (the opening picture), what an edit of the
    % model keeps and computes again, and the buttons Fill and Reset
    % (docs/SPEC.md, section 8ao). The windows are hidden. Controls are
    % driven through their tags and callbacks.

    properties (Constant)
        Damped = ["x' = y"; "y' = -sin(x) - c*y"]
        Henon = ["x(t+1) = 1 - a*x^2 + y"; "y(t+1) = 0.3*x"]
        % The same damped pendulum as a script builds it.
        Scripted = "par c=0.25" + newline + "x'=y" + newline + "y'=-sin(x)-c*y" + ...
            newline + "init x=1,y=0" + newline + "done" + newline
        % x(t) = x0 exp(a t), y(t) = y0 exp(b t).
        Two = ["x' = a*x"; "y' = b*y"]
        Three = ["x' = -x"; "y' = -2*y"; "z' = -3*z"]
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
            % After the toolbox paths, so that the test hook comes first.
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function st = window(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
        end

        function [st, p] = typed(testCase, equations, parameters, initial)
            st = testCase.window();
            p = testCase.edit(st, equations, parameters, initial);
        end

        function p = edit(testCase, st, equations, parameters, initial)
            st.Editor.setEquations(equations);
            st.Editor.setParameters(parameters);
            st.Editor.setInitial(initial);
            testCase.assertTrue(st.Editor.check(), st.Status);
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

        function f = startField(testCase, st, name)
            f = findobj(st.Figure, "Tag", "pc-init-value", "-and", "Visible", "on");
            f = f(arrayfun(@(h) string(h.UserData) == name, f));
            testCase.assertNumElements(f, 1, "one start field for " + name);
        end

        function typeStart(testCase, st, name, value)
            f = testCase.startField(st, name);
            f.Value = value;
            f.ValueChangedFcn(f, struct());
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function fillOnce(testCase, st, p)
            p.RerunHook = [];
            testCase.push(st, "pc-btn-fill");
        end

        function changeTheModel(testCase, st)
            st.Editor.setEquations(["x' = y"; "y' = -x - c*y"]);
            testCase.verifyTrue(st.Editor.check(), st.Status);
        end

        function duringTheNextSolve(testCase, st, action)
            % Run ACTION once, from the first polling pass of a solve that
            % has a plane to belong to.
            done = false;
            function act()
                if done || isempty(st.Plane) || ~isvalid(st.Plane)
                    return
                end
                done = true;
                action();
            end
            phasecont.internal.pollHook(@(~, ~) act());
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
        end

        function n = count(~, p, tag)
            n = numel(findobj(p.Axes, "Tag", tag));
        end

        function once(~, p, action)
            p.RerunHook = [];
            action();
        end
    end

    methods (Test)
        % ---- the opening picture ----

        function aTypedModelOpensWithArrowsNullclinesPointsAndOneRun(testCase)
            [st, p] = testCase.typed(testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 1);
            testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 2);
            testCase.verifyNotEmpty(p.AutoEquilibria);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [1; 0]);
            testCase.verifyEqual(tr{1}.T(end), 20, AbsTol = 1e-9);
            testCase.verifyTrue(logical(testCase.one(st, "pc-btn-arrows").Value));
            testCase.verifyTrue(logical(testCase.one(st, "pc-btn-nullclines").Value));
            testCase.verifyEmpty(p.T, "the default T is still marked");
            testCase.verifySubstring(st.Status, "Integrated from (1, 0)");
        end

        function aScriptOpensThePlaneAsBefore(testCase)
            m = phasecont.Model.fromSource(testCase.Scripted);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            for k = 1:2
                p = st.Plane;
                testCase.verifyEmpty(p.Items);
                testCase.verifyEqual(testCase.count(p, "pc-field"), 0);
                testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 0);
                st.openModel(m);
            end
            file = fullfile(testCase.Temp, "plain.pcsession.json");
            st.saveSession(file);
            st.openSession(file);
            testCase.verifyEmpty(st.Plane.Items);
            testCase.verifyEqual(testCase.count(st.Plane, "pc-field"), 0);
        end

        function aMissingStartValueIsAskedForByName(testCase)
            [st, p] = testCase.typed(testCase.Damped, "c = 0.25", "x = 1");
            testCase.verifyEmpty(testCase.runs(p));
            testCase.verifySubstring(st.Status, "Enter an initial value for y first.");
            testCase.verifyTrue(isnan(p.Slice(2)));
            testCase.verifyEmpty(testCase.startField(st, "y").Value);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 1);
            testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 2);
        end

        function aMissingValueOffThePlaneHasItsFieldInTheStartRow(testCase)
            [st, p] = testCase.typed(testCase.Three, "", ["x = 1"; "y = 1"]);
            testCase.verifyEmpty(testCase.runs(p));
            testCase.verifySubstring(st.Status, "Enter an initial value for z first.");
            testCase.verifyEmpty(testCase.startField(st, "z").Value);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 0);
            testCase.verifySubstring(st.Status, ...
                "No arrows, nullclines or equilibria until z has a value.");
            testCase.verifyFalse(contains(st.Status, "Click in the plot"), ...
                "a click needs z too");
            line = testCase.one(st, "pc-color-line");
            testCase.verifyFalse(contains(line.Text, "x' = 0"), "no nullcline is drawn");
            testCase.verifyFalse(contains(line.Text, "stable"), "no point is marked");
            testCase.verifyFalse(contains(line.Text, "click to start a run"));
            testCase.verifySubstring(line.Text, "a click needs a value for z");
            testCase.typeStart(st, "z", 0.5);
            testCase.verifySubstring(line.Text, "x' = 0");
            testCase.verifySubstring(line.Text, "click to start a run");
            testCase.verifyEqual(testCase.startField(st, "z").Value, 0.5);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 1, "the arrows follow the value");
            testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 2);
            testCase.push(st, "pc-run-initial");
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [1; 1; 0.5]);
        end

        function aClickInThreeDimensionsNeedsTheZValueToo(testCase)
            [st, ~] = testCase.typed(testCase.Three, "", ["x = 1"; "y = 1"]);
            tabs = testCase.one(st, "pc-plane-tabs");
            from = tabs.SelectedTab;
            tabs.SelectedTab = tabs.Children(2);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(2), "OldValue", from));
            line = testCase.one(st, "pc-color-line");
            testCase.verifySubstring(line.Text, "a click needs a value for z");
            testCase.verifyFalse(contains(line.Text, "click to start a run"));
            testCase.verifySubstring(line.Text, "stable", "the search runs in the box");
            testCase.typeStart(st, "z", 0.5);
            testCase.verifySubstring(line.Text, "click to start a run");
        end

        function aTypedMapRunsWithTheNThatTheWindowShows(testCase)
            [st, p] = testCase.typed(testCase.Henon, "a = 1.4", ["x = 0.1"; "y = 0.1"]);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.T(end), 100);
            testCase.verifyEqual(testCase.one(st, "pc-t-field").Value, '100');
            testCase.verifyEqual(string(testCase.one(st, "pc-t-default").Visible), "on");
            testCase.verifySubstring(st.Status, "100 steps");
            testCase.verifySubstring(st.Status, "no arrows");
            testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 2);
            testCase.verifyNotEmpty(p.AutoEquilibria);
        end

        function aMapWithTotalRunsAndSoDoesACobweb(testCase)
            st = testCase.window();
            st.Editor.setSource("par r=2.5" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
                "init x=0.1" + newline + "@ total=30" + newline + "done" + newline);
            st.Editor.selectTab("Source");
            testCase.assertTrue(st.Editor.check(), st.Status);
            tr = testCase.runs(st.Plane);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.T(end), 30);
        end

        function aOneVariableModelRunsAndShowsTime(testCase)
            [st, p] = testCase.typed("x' = a - x", "a = 1", "x = 0.5");
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, 0.5);
            tabs = testCase.one(st, "pc-plane-tabs");
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "Time");
            testCase.verifySubstring(st.Status, "no direction field or nullclines");
        end

        function aDelayModelOpensAndSaysWhatIsNotDrawn(testCase)
            [st, p] = testCase.typed(["x' = y"; "y' = -delay(x,1)"], "", ["x = 1"; "y = 0"]);
            testCase.verifyEmpty(p.Items);
            testCase.verifySubstring(st.Status, "A delay model");
            testCase.verifySubstring(st.Status, "Run tab");
            testCase.verifyEqual(testCase.count(p, "pc-field"), 0);
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-arrows").Value));
            line = testCase.one(st, "pc-color-line");
            testCase.verifyFalse(contains(line.Text, "stable"), "no point is marked");
        end

        function aModelThatUsesTimeRunsWithoutAField(testCase)
            [st, p] = testCase.typed(["x' = -x + sin(t)"; "y' = x"], "", ["x = 0"; "y = 0"]);
            testCase.verifyNumElements(testCase.runs(p), 1);
            testCase.verifySubstring(st.Status, "uses t");
            testCase.verifyEqual(testCase.count(p, "pc-field"), 0);
        end

        function anOpenedFileGetsTheOpeningPicture(testCase)
            st = testCase.window();
            f = fullfile(testCase.Temp, "pendulum.ode");
            writelines(testCase.Scripted, f);
            st.Editor.openFile(f);
            testCase.verifyNumElements(testCase.runs(st.Plane), 1);
            testCase.verifyEqual(testCase.count(st.Plane, "pc-nullcline"), 2);
            % Another file with the same variables is another model.
            p = st.Plane;
            p.setWindow([-5 5 -5 5]);
            p.clickAt(2, 2);
            st.Editor.openFile(f);
            testCase.verifySubstring(st.Status, "Removed 1 run");
            testCase.verifyNumElements(testCase.runs(st.Plane), 1);
            testCase.verifyNotEqual(st.Plane.Window, [-5 5 -5 5]);
        end

        function theOpeningRunIsNotCountedAsRemoved(testCase)
            st = testCase.typed(testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            p = testCase.edit(st, ["u' = v"; "v' = -u"], "", ["u = 1"; "v = 0"]);
            testCase.verifyFalse(contains(st.Status, "Removed"), st.Status);
            testCase.verifyNumElements(testCase.runs(p), 1);
            p.clickAt(0.5, 0.5);
            testCase.edit(st, testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            testCase.verifySubstring(st.Status, "Removed 1 run");
        end

        % ---- an edit of the model ----

        function anEditWithTheSameVariablesComputesTheRunsAgain(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.setT(2);
            p.clickAt(0.5, 0.25);
            p.setDirection("Backward");
            p.clickAt(0.1, 0.1);
            p.findEquilibrium(0.1, 0.1);
            p.setWindow([-3 3 -2 2]);
            first = p;
            p = testCase.edit(st, testCase.Two, "a = -0.5, b = -2", ["x = 1"; "y = 1"]);
            testCase.verifyFalse(isvalid(first));
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 3);
            testCase.verifyEqual(cellfun(@(c) c.T(end), tr), [20 2 -2], AbsTol = 1e-9);
            testCase.verifyEqual(tr{1}.P(:), [-0.5; -2]);
            testCase.verifyEqual(tr{2}.X0, [0.5; 0.25]);
            testCase.verifyEqual(tr{2}.X(end, 1), 0.5 * exp(-1), AbsTol = 1e-7);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 3);
            testCase.verifyEqual(testCase.count(p, "pc-equilibrium-stable"), 1);
            testCase.verifyEqual(p.Window, [-3 3 -2 2]);
            testCase.verifyEqual(p.T, 2);
            testCase.verifyEqual(p.Direction, "Backward");
            testCase.verifySubstring(st.Status, "Computed 3 trajectories again.");
            testCase.verifySubstring(st.Status, "Solved 1 equilibrium again.");
            testCase.verifyFalse(contains(st.Status, "Removed"), st.Status);
        end

        function whatTheEditChangedWins(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.setParameter("a", -5);
            p.setStart("x", 3);
            p = testCase.edit(st, testCase.Two, "a = -1, b = -4", ["x = 1"; "y = 2"]);
            testCase.verifyEqual(p.Params, [-5; -4]);
            testCase.verifyEqual(p.Slice, [3; 2]);
            p = testCase.edit(st, testCase.Two, "a = -7, b = -4", ["x = 8"; "y = 2"]);
            testCase.verifyEqual(p.Params, [-7; -4]);
            testCase.verifyEqual(p.Slice, [8; 2]);
        end

        function whatIsShownStaysAcrossAnEdit(testCase)
            [st, p] = testCase.typed(testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            p.setAxes("y", "x");
            p.setWindow([-4 4 -5 5]);
            p.showNullclines(false);
            p.setClickMode("Equilibrium");
            more = testCase.one(st, "pc-more");
            more.Value = true;
            more.ValueChangedFcn(more, struct());
            testCase.push(st, "pc-slider-add");
            list = testCase.one(st, "pc-slider-target-2");
            list.Value = 's:y';
            list.ValueChangedFcn(list, struct());
            tabs = testCase.one(st, "pc-plane-tabs");
            tabs.SelectedTab = tabs.Children(3);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(3), ...
                "OldValue", tabs.Children(1)));
            testCase.push(st, "pc-case-add");
            p = testCase.edit(st, testCase.Damped, "c = 0.5", ["x = 1"; "y = 0"]);
            testCase.verifyEqual([p.XIndex p.YIndex], [2 1]);
            testCase.verifyEqual(p.Window, [-4 4 -5 5]);
            testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 0);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 1);
            testCase.verifyEqual(p.ClickMode, "Equilibrium");
            testCase.verifyTrue(logical(testCase.one(st, "pc-more").Value));
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-2").Value), "s:y");
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Value), "p:c");
            tabs = testCase.one(st, "pc-plane-tabs");
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "Time");
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-case"), 1);
            testCase.verifyEqual(p.Params, 0.5);
        end

        function reorderedVariablesKeepEachRunAtItsPoint(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.setT(1);
            p.clickAt(0.5, 0.25);
            p = testCase.edit(st, ["y' = b*y"; "x' = a*x"], "a = -1, b = -2", ["x = 1"; "y = 1"]);
            testCase.assertEqual(p.Model.Variables(:).', ["y" "x"]);
            testCase.verifyEqual(p.Model.Variables([p.XIndex p.YIndex]).', ["x"; "y"]);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{2}.X0, [0.25; 0.5]);
        end

        function anotherKindRemovesTheRuns(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.clickAt(0.5, 0.25);
            testCase.edit(st, ["x(t+1) = a*x"; "y(t+1) = b*y"], "a = -1, b = -2", ["x = 1"; "y = 1"]);
            testCase.verifySubstring(st.Status, "Removed 1 run");
            % The map gets N = 100 in the window, so it opens with a run of
            % its own from its initial values, as an ODE does.
            testCase.assertNumElements(st.Plane.Items, 1);
            testCase.verifyEqual(st.Plane.Items{1}.X0, [1; 1]);
        end

        function theOpeningRunHappensOnceItsValuesAreGiven(testCase)
            st = testCase.typed(testCase.Damped, "c = 0.25", "x = 1");
            p = testCase.edit(st, testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            testCase.verifyNumElements(testCase.runs(p), 1);
            testCase.verifyEqual(p.Items{1}.X0, [1; 0]);
            % A cleared plane stays cleared.
            testCase.push(st, "pc-btn-clear");
            p = testCase.edit(st, testCase.Damped, "c = 0.5", ["x = 1"; "y = 0"]);
            testCase.verifyEmpty(p.Items);
        end

        function aSecondCheckDuringTheRecomputeEndsWithoutAnError(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.clickAt(0.5, 0.25);
            p.RerunHook = @() testCase.once(st.Plane, ...
                @() testCase.edit(st, testCase.Two, "a = -3, b = -2", ["x = 1"; "y = 1"]));
            st.Editor.setParameters("a = -2, b = -2");
            testCase.verifyTrue(st.Editor.check());
            p = st.Plane;
            testCase.verifyEqual(p.Params, [-3; -2]);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 2);
            testCase.verifyEqual(tr{1}.P(:), [-3; -2]);
            testCase.verifyEqual(tr{2}.P(:), [-3; -2]);
        end

        function deletingTheWindowDuringTheRecomputeEndsWithoutAnError(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.RerunHook = @() testCase.once(st.Plane, @() delete(st));
            st.Editor.setParameters("a = -2, b = -2");
            st.Editor.check();
            testCase.verifyFalse(isvalid(st));
        end

        % ---- Fill ----

        function fillStartsSixteenRunsFromAGridInTheWindow(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            testCase.push(st, "pc-btn-clear");
            p.setWindow([-4 4 -2 2]);
            p.setT(0.5);
            testCase.push(st, "pc-btn-fill");
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 16);
            X0 = cell2mat(cellfun(@(c) c.X0.', tr, "UniformOutput", false).');
            [X, Y] = ndgrid([-3 -1 1 3], [-1.5 -0.5 0.5 1.5]);
            testCase.verifyEqual(sortrows(X0), sortrows([X(:) Y(:)]), AbsTol = 1e-12);
            testCase.verifyEqual(cellfun(@(c) c.T(end), tr), 0.5 * ones(1, 16), AbsTol = 1e-12);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 16);
            testCase.verifySubstring(p.Status, "16 starts");
            testCase.push(st, "pc-btn-clear");
            p.setDirection("Both");
            testCase.push(st, "pc-btn-fill");
            testCase.verifyNumElements(testCase.runs(p), 32);
        end

        function fillTakesTheOtherStatesFromTheStartValues(testCase)
            [st, p] = testCase.typed(testCase.Three, "", ["x = 1"; "y = 1"]);
            p.setT(0.5);
            testCase.push(st, "pc-btn-fill");
            testCase.verifyEmpty(p.Items);
            testCase.verifySubstring(p.Status, "Enter an initial value for z first.");
            testCase.typeStart(st, "z", 0.25);
            testCase.push(st, "pc-btn-fill");
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 16);
            testCase.verifyEqual(cellfun(@(c) c.X0(3), tr), 0.25 * ones(1, 16));
        end

        function fillIsOffOutsideAnOdePlane(testCase)
            off = @(st) ~logical(testCase.one(st, "pc-btn-fill").Enable);
            why = @(st) string(testCase.one(st, "pc-btn-fill").Tooltip);
            st = testCase.typed(testCase.Henon, "a = 1.4", ["x = 0.1"; "y = 0.1"]);
            testCase.verifyTrue(off(st));
            testCase.verifySubstring(why(st), "ODE");
            testCase.verifyError(@() st.Plane.fillPlane(), "phasecont:app:noFill");
            st = testCase.typed("x' = -x", "", "x = 1");
            testCase.verifyTrue(off(st));
            testCase.verifySubstring(why(st), "two variables");
            [st, p] = testCase.typed(testCase.Three, "", ["x = 1"; "y = 1"; "z = 1"]);
            testCase.verifyFalse(off(st));
            p.setZAxis("z");
            testCase.verifyTrue(off(st));
            testCase.verifySubstring(why(st), "2D");
            st = testCase.typed(["x' = y"; "y' = -delay(x,1)"], "", ["x = 1"; "y = 0"]);
            testCase.verifyTrue(off(st));
            testCase.verifySubstring(why(st), "delay");
        end

        function aClearDuringFillLeavesNothing(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            p.RerunHook = @() testCase.once(p, @() p.clear());
            testCase.push(st, "pc-btn-fill");
            testCase.verifyEmpty(p.Items);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 0);
            p.RerunHook = @() testCase.once(p, @() delete(st));
            testCase.push(st, "pc-btn-fill");
            testCase.verifyFalse(isvalid(st));
        end

        % ---- Reset ----

        function resetGivesTheModelAsItOpened(testCase)
            [st, p] = testCase.typed(testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            window = p.Window;
            p.setParameter("c", 2);
            p.setStart("x", -1);
            p.setT(3);
            p.setDirection("Both");
            p.setWindow([-9 9 -9 9]);
            p.clickAt(0.5, 0.5);
            testCase.push(st, "pc-btn-reset");
            testCase.verifyEqual(p.Params, 0.25);
            testCase.verifyEqual(p.Slice, [1; 0]);
            testCase.verifyEmpty(p.T);
            testCase.verifyEqual(p.Direction, "Forward");
            testCase.verifyEqual(p.Window, window);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [1; 0]);
            testCase.verifyEqual(tr{1}.P(:), 0.25);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 1);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 1);
            testCase.verifyEqual(testCase.count(p, "pc-nullcline"), 2);
            testCase.verifySubstring(p.Status, "Removed 2 runs");
        end

        function resetAlsoPaintsTheOpeningPictureOfAScriptedModel(testCase)
            m = phasecont.Model.fromSource(testCase.Scripted);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            testCase.push(st, "pc-btn-reset");
            testCase.verifyNumElements(testCase.runs(st.Plane), 1);
            testCase.verifyEqual(testCase.count(st.Plane, "pc-nullcline"), 2);
            testCase.verifySubstring(st.Plane.Status, "Removed 0 runs");
        end

        function resetKeepsTheDiagramBranches(testCase)
            [st, p] = testCase.typed(["x' = r - x"; "y' = -y"], "r = 1", ["x = 1"; "y = 0"]);
            br = phasecont.continuation(p.Model, phasecont.equilibrium(p.Model, [1; 0]), ...
                Free = "r", Bounds = [0 2]);
            st.Runner.loadBranches({br});
            testCase.push(st, "pc-btn-reset");
            testCase.verifyNumElements(st.Runner.Branches, 1);
        end

        % ---- callbacks that come during a solve ----

        function aFillDuringARerunKeepsEveryRunAtTheNewValue(testCase)
            [st, p] = testCase.typed(testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            p.clickAt(0.5, 0.5);
            once = @() testCase.fillOnce(st, p);
            p.RerunHook = once;
            p.editParameter("c", 1);
            tr = testCase.runs(p);
            testCase.verifyNumElements(tr, 18);
            testCase.verifyEqual(cellfun(@(c) c.P(1), tr), ones(1, numel(tr)));
        end

        function aModelEditDuringTheOpeningRunRunsItInTheNewPlane(testCase)
            st = testCase.window();
            testCase.duringTheNextSolve(st, @() testCase.changeTheModel(st));
            testCase.edit(st, testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            phasecont.internal.pollHook([]);
            p = st.Plane;
            testCase.verifyEqual(p.Model.Variables(:).', ["x" "y"]);
            testCase.verifyNumElements(testCase.runs(p), 1);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 1);
            testCase.verifyFalse(contains(st.Status, "deleted"), st.Status);
        end

        function aModelOpenedDuringTheOpeningRunKeepsItsStatus(testCase)
            st = testCase.window();
            m = phasecont.Model.fromSource("x'=y" + newline + "y'=-x" + newline ...
                + "init x=1,y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            testCase.duringTheNextSolve(st, @() st.openModel(m));
            testCase.edit(st, testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            phasecont.internal.pollHook([]);
            testCase.verifyTrue(st.Plane.Model == m);
            testCase.verifyFalse(contains(st.Status, "deleted"), st.Status);
        end

        function aResetWithAModelEditDuringItRunsTheNewPlane(testCase)
            [st, p] = testCase.typed(testCase.Damped, "c = 0.25", ["x = 1"; "y = 0"]);
            testCase.duringTheNextSolve(st, @() testCase.changeTheModel(st));
            testCase.push(st, "pc-btn-reset");
            phasecont.internal.pollHook([]);
            testCase.verifyFalse(isvalid(p));
            testCase.verifyNumElements(testCase.runs(st.Plane), 1);
            testCase.verifyFalse(contains(st.Status, "deleted"), st.Status);
        end

        function anEditToADelayModelReportsNoSearchFailure(testCase)
            [st, p] = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            testCase.assertNotEmpty(p.AutoEquilibria);
            p = testCase.edit(st, ["x' = a*delay(x, 1)"; "y' = b*y"], "a = -1, b = -2", ["x = 1"; "y = 1"]);
            testCase.verifyEmpty(p.AutoEquilibria);
            testCase.verifyFalse(contains(st.Status, "search failed"), st.Status);
        end

        function aSliderOnADelayModelReportsNoSearchFailure(testCase)
            [st, p] = testCase.typed(["x' = y"; "y' = -delay(x,1) - a*y"], "a = 0.5", ["x = 1"; "y = 0"]);
            f = testCase.one(st, "pc-slider-value-1");
            f.Value = 0.7;
            f.ValueChangedFcn(f, struct());
            testCase.verifyEqual(p.Params, 0.7);
            testCase.verifyFalse(contains(st.Status, "search failed"), st.Status);
            % A search that is asked for still says why it cannot run.
            p.showEquilibria(true);
            testCase.verifySubstring(st.Status, "delay terms");
        end

        function fillAndResetAreOffWhileAJobRuns(testCase)
            st = testCase.typed(testCase.Two, "a = -1, b = -2", ["x = 1"; "y = 1"]);
            st.claimBusy("replay");
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-fill").Enable));
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-reset").Enable));
            testCase.verifyError(@() st.Plane.fillPlane(), "phasecont:app:busy");
            testCase.verifyError(@() st.Plane.resetPlane(), "phasecont:app:busy");
            st.releaseBusy("replay");
            testCase.verifyTrue(logical(testCase.one(st, "pc-btn-fill").Enable));
        end
    end
end
