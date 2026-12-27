classdef StudioStartTest < matlab.unittest.TestCase
    % Tests the start row of the phase plane (start values, Run, Fit), the
    % default T and its half and double buttons, the rerun of the runs on
    % screen after an edit, and the phase line of a one-variable ODE
    % (docs/SPEC.md, section 8ao). The windows are hidden. Controls are
    % driven through their tags and callbacks, as a user's click does.

    properties (Constant)
        % x(t) = x0 exp(a t), y(t) = y0 exp(-t).
        Linear = "par a=-1" + newline + "x'=a*x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Forever = "@ total=4" + newline + "x'=-x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        % An equilibrium at x = -sqrt(-r) that is gone for r > 0.
        Fold = "par r=-1" + newline + "x'=r+x^2" + newline + "y'=-y" + newline + ...
            "init x=-1,y=0" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
        Blow = "x'=x^2" + newline + "y'=-y" + newline + ...
            "init x=0.5,y=0.5" + newline + "done" + newline
        Polar = "r'=r*(1-r^2)" + newline + "theta'=1" + newline + ...
            "init r=0.5,theta=0" + newline + "done" + newline
        Henon = "x(t+1)=1-1.4*x^2+y" + newline + "y(t+1)=0.3*x" + newline + ...
            "init x=0.1,y=0.1" + newline + "done" + newline
        Logistic = "par r=2.5" + newline + "init x=0.1" + newline + ...
            "x(t+1)=r*x*(1-x)" + newline + "done" + newline
        Square = "x'=x^2" + newline + "init x=1" + newline + "done" + newline
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Forced = "x'=-x+sin(t)" + newline + "init x=0" + newline + "done" + newline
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

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function typeT(testCase, st, text)
            f = testCase.one(st, "pc-t-field");
            f.Value = char(text);
            f.ValueChangedFcn(f, struct());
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

        function editParam(testCase, st, row, value)
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            tbl.CellEditCallback(tbl, struct("Indices", [row 2], "NewData", value));
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function e = points(~, p)
            e = p.Items(cellfun(@(c) isa(c, "phasecont.Point"), p.Items));
        end

        function n = count(~, p, tag)
            n = numel(findobj(p.Axes, "Tag", tag));
        end

        function hookOnce(~, p, action)
            p.RerunHook = [];
            action();
        end
    end

    methods (Test)
        % ---- start values and Run ----

        function theRunButtonStartsFromTheStartFields(testCase)
            [st, p] = testCase.open(testCase.Forever);
            testCase.verifyEqual(testCase.startField(st, "x").Value, 1);
            testCase.typeStart(st, "x", 2);
            testCase.typeStart(st, "y", -3);
            testCase.push(st, "pc-run-initial");
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [2; -3]);
            testCase.verifyEqual(tr{1}.T(end), 4, AbsTol = 1e-12);
            testCase.verifyEqual(tr{1}.X(end, :), [2 -3] * exp(-4), AbsTol = 1e-7);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 1);
        end

        function aClickDoesNotChangeTheStartValues(testCase)
            [st, p] = testCase.open(testCase.Forever);
            p.clickAt(0.25, 0.75);
            testCase.verifyEqual(testCase.startField(st, "x").Value, 1);
            testCase.verifyEqual(testCase.startField(st, "y").Value, 1);
        end

        function anEmptyStartFieldIsAskedForByName(testCase)
            [st, p] = testCase.open(testCase.Forever);
            testCase.typeStart(st, "x", []);
            testCase.verifyEmpty(testCase.startField(st, "x").Value);
            testCase.verifyTrue(isnan(p.Slice(1)));
            testCase.push(st, "pc-run-initial");
            testCase.verifyEmpty(p.Items);
            testCase.verifySubstring(p.Status, "Enter an initial value for x first.");
            testCase.verifyError(@() p.runInitial(), "phasecont:app:missingInitial");
            % A click gives x, so it still runs.
            tr = p.clickAt(0.5, 0.5);
            testCase.verifyEqual(tr.X0, [0.5; 0.5]);
        end

        function aMissingValueOffThePlaneIsNeverZero(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setT(2);
            p.setStart("z", []);
            testCase.verifyError(@() p.clickAt(0.5, 0.5), "phasecont:app:missingInitial");
            testCase.verifyError(@() p.findEquilibrium(0.5, 0.5), "phasecont:app:missingInitial");
            testCase.verifyError(@() p.showField(true), "phasecont:app:missingInitial");
            testCase.verifyError(@() p.showNullclines(true), "phasecont:app:missingInitial");
            testCase.verifyEmpty(p.Items);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 0);
            % The search says which value it lacks and marks nothing.
            p.setWindow([-2 2 -2 2]);
            testCase.verifyEmpty(p.AutoEquilibria);
            testCase.verifySubstring(p.Status, "Enter an initial value for z first.");
            testCase.push(st, "pc-run-initial");
            testCase.verifySubstring(p.Status, "Enter an initial value for z first.");
            p.setSlice("z", 0.25);
            tr = p.clickAt(0.5, 0.5);
            testCase.verifyEqual(tr.X0, [0.5; 0.5; 0.25]);
            testCase.verifyNotEmpty(p.AutoEquilibria);
        end

        function aMissingPlottedValueCentersTheWindowAtZeroAndTheSearchStillRuns(testCase)
            [~, p] = testCase.open(testCase.Forever);
            p.setStart("x", []);
            p.setAxes("y", "x");
            testCase.verifyEqual(p.Window, [0 2 -1 1]);
            testCase.verifyNumElements(p.AutoEquilibria, 1);
            testCase.verifyEqual(p.AutoEquilibria.U, [0; 0], AbsTol = 1e-10);
        end

        function aFieldOnWhenAValueGoesMissingDrawsNothingAndSaysSo(testCase)
            [~, p] = testCase.open(testCase.Three);
            p.showField(true);
            p.showEquilibria(false);
            p.setStart("x", []);
            p.setAxes("y", "z");
            testCase.verifyEqual(testCase.count(p, "pc-field"), 0);
            testCase.verifySubstring(p.Status, "Enter an initial value for x first.");
            p.setSlice("x", 0);
            testCase.verifyEqual(testCase.count(p, "pc-field"), 1);
        end

        function theOtherPanelsAskForAMissingValue(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setStart("z", []);
            testCase.verifyError(@() st.Fitter.useSlice(), "phasecont:app:missingInitial");
            e = st.Ensembler;
            e.setGrid("3");
            e.setT("1");
            testCase.verifyError(@() e.start(), "phasecont:app:missingInitial");
            testCase.verifyFalse(st.Busy);
        end

        % ---- T ----

        function tStartsAtTwentyAndIsMarkedAsTheDefault(testCase)
            [st, p] = testCase.open(testCase.Linear);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "20");
            mark = testCase.one(st, "pc-t-default");
            testCase.verifyTrue(logical(mark.Visible));
            testCase.verifySubstring(string(mark.Text), "default");
            testCase.verifySubstring(string(mark.Tooltip), "@ total");
            tr = p.clickAt(1, 1);
            testCase.verifyEqual(tr.T(end), 20, AbsTol = 1e-9);
            testCase.verifyEmpty(p.T, "no value was given by the model or the user");
            p.setT(5);
            testCase.verifyFalse(logical(mark.Visible));
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "5");
            testCase.typeT(st, "");
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "20");
            testCase.verifyTrue(logical(mark.Visible));
        end

        function aModelTotalIsNotMarkedAsADefault(testCase)
            st = testCase.open(testCase.Forever);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "4");
            testCase.verifyFalse(logical(testCase.one(st, "pc-t-default").Visible));
        end

        function halfAndDoubleRedrawTheRunsFromTheirOwnStarts(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.clickAt(1, 1);
            p.setDirection("Backward");
            p.clickAt(0.5, 0.25);
            testCase.push(st, "pc-t-half");
            testCase.verifyEqual(p.T, 10);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 2);
            testCase.verifyEqual([tr{1}.T(end) tr{2}.T(end)], [10 -10], AbsTol = 1e-9);
            testCase.verifyEqual([tr{1}.X0 tr{2}.X0], [1 0.5; 1 0.25]);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 2);
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.verifyEqual(min(arrayfun(@(l) min(l.XData), h)), exp(-10), AbsTol = 1e-6);
            testCase.push(st, "pc-t-double");
            testCase.push(st, "pc-t-double");
            testCase.verifyEqual(p.T, 40);
            tr = testCase.runs(p);
            testCase.verifyEqual([tr{1}.T(end) tr{2}.T(end)], [40 -40], AbsTol = 1e-9);
        end

        function aNewTInTheBoxRedrawsTheRuns(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.clickAt(2, 1);
            testCase.typeT(st, "3");
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T(end), 3, AbsTol = 1e-12);
            testCase.verifyEqual(tr{1}.X(end, 1), 2 * exp(-3), AbsTol = 1e-7);
            % The method alone leaves the runs as they are.
            p.setT(7);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T(end), 3, AbsTol = 1e-12);
        end

        function badTextInTheTBoxSaysWhatToEnter(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(8);
            for text = ["abc" "-2" "0" "0,5" "1,000" "Inf"]
                testCase.typeT(st, text);
                testCase.verifyEqual(p.T, 8, text);
                testCase.verifySubstring(p.Status, "Type a positive number", text);
                testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "8", text);
            end
        end

        function aMapKeepsAnEmptyNAndRedrawsOnAChange(testCase)
            [st, p] = testCase.open(testCase.Henon);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "");
            testCase.verifyFalse(logical(testCase.one(st, "pc-t-default").Visible));
            testCase.verifyFalse(logical(testCase.one(st, "pc-t-half").Enable));
            testCase.verifyFalse(logical(testCase.one(st, "pc-t-double").Enable));
            testCase.verifyError(@() p.runInitial(), "phasecont:app:missingTime");
            testCase.typeT(st, "7");
            testCase.push(st, "pc-run-initial");
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T(end), 7);
            testCase.verifyEqual(tr{1}.X0, [0.1; 0.1]);
            testCase.push(st, "pc-t-half");
            testCase.verifyEqual(p.T, 3);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T, (0:3).');
            testCase.push(st, "pc-t-double");
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T, (0:6).');
            testCase.typeT(st, "2.5");
            testCase.verifyEqual(p.T, 6);
            testCase.verifySubstring(p.Status, "Type a whole number");
        end

        % ---- rerun after an edit ----

        function aParameterEditRedrawsTheRunsAndSolvesTheEquilibriaAgain(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.clickAt(1, 1);
            p.findEquilibrium(0.1, 0.1);
            testCase.editParam(st, 1, -0.5);
            testCase.verifyEqual(p.Params, -0.5);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X(end, 1), exp(-1), AbsTol = 1e-7);
            testCase.verifyEqual(tr{1}.P, -0.5);
            e = testCase.points(p);
            testCase.assertNumElements(e, 1);
            testCase.verifyEqual(sort(real(e{1}.Eigenvalues)), [-1; -0.5], AbsTol = 1e-10);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 1);
            testCase.verifyEqual(testCase.count(p, "pc-equilibrium-stable"), 1);
            % The method keeps removing the runs.
            p.setParameter("a", -1);
            testCase.verifyEmpty(p.Items);
        end

        function aParameterEditKeepsTheTimeSpanOfEachRun(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(7);
            p.clickAt(1, 1);
            p.setT(3);
            p.setDirection("Backward");
            p.clickAt(0.5, 0.25);
            testCase.editParam(st, 1, -0.5);
            tr = testCase.runs(p);
            testCase.verifyEqual([tr{1}.T(end) tr{2}.T(end)], [7 -3], AbsTol = 1e-12);
            testCase.verifyEqual(tr{1}.X(end, 1), exp(-3.5), AbsTol = 1e-7);
            for release = [false true]
                p.dragParameter("a", -0.25, release);
                tr = testCase.runs(p);
                testCase.verifyEqual([tr{1}.T(end) tr{2}.T(end)], [7 -3], AbsTol = 1e-12);
            end
            % A new T is for all of them.
            testCase.typeT(st, "4");
            tr = testCase.runs(p);
            testCase.verifyEqual([tr{1}.T(end) tr{2}.T(end)], [4 -4], AbsTol = 1e-12);
        end

        function aRunOfASessionKeepsItsTimeSpanAfterAParameterEdit(testCase)
            [st, p] = testCase.open(testCase.Linear);
            testCase.typeT(st, "7");
            p.clickAt(1, 1);
            file = fullfile(testCase.Temp, "span.pcs.json");
            st.saveSession(file);
            st.openSession(file);
            p = st.Plane;
            testCase.editParam(st, 1, -0.5);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.T(end), 7, AbsTol = 1e-12);
        end

        function anEquilibriumThatIsGoneIsDroppedWithACount(testCase)
            [st, p] = testCase.open(testCase.Fold);
            p.setT(0.5);
            p.findEquilibrium(-1.1, 0.1);
            p.clickAt(0.2, 0.2);
            testCase.editParam(st, 1, 1);
            testCase.verifyEmpty(testCase.points(p));
            testCase.verifyNumElements(testCase.runs(p), 1);
            testCase.verifySubstring(p.Status, "Dropped 1 equilibrium that Newton");
            testCase.verifyEqual(testCase.count(p, "pc-equilibrium-stable") ...
                + testCase.count(p, "pc-equilibrium-unstable"), 0);
        end

        function aClearDuringARerunLeavesNothing(testCase)
            [st, p] = testCase.threeRuns();
            p.RerunHook = @() testCase.hookOnce(p, @() p.clear());
            testCase.editParam(st, 1, -0.5);
            testCase.verifyEmpty(p.Items);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 0);
            testCase.verifySubstring(p.Status, "Cleared");
        end

        function aSecondEditDuringARerunWins(testCase)
            [st, p] = testCase.threeRuns();
            p.RerunHook = @() testCase.hookOnce(p, @() testCase.editParam(st, 1, -2));
            testCase.editParam(st, 1, -0.5);
            testCase.verifyEqual(p.Params, -2);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 3);
            for k = 1:3
                testCase.verifyEqual(tr{k}.P, -2);
                testCase.verifyEqual(tr{k}.X(end, 1), k * exp(-4), AbsTol = 1e-7);
            end
        end

        function aWindowDeleteDuringARerunEndsWithoutAnError(testCase)
            [st, p] = testCase.threeRuns();
            p.RerunHook = @() testCase.hookOnce(p, @() delete(st));
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            tbl.CellEditCallback(tbl, struct("Indices", [1 2], "NewData", -0.5));
            testCase.verifyFalse(isvalid(st));
            testCase.verifyFalse(isvalid(p));
        end

        function aNewModelDuringARerunEndsWithoutAnError(testCase)
            [st, p] = testCase.threeRuns();
            m2 = phasecont.Model.fromSource(testCase.Forever);
            testCase.addTeardown(@() delete(m2));
            p.RerunHook = @() testCase.hookOnce(p, @() st.openModel(m2));
            testCase.editParam(st, 1, -0.5);
            testCase.verifyFalse(isvalid(p));
            testCase.verifySameHandle(st.Plane.Model, m2);
            testCase.verifyEmpty(st.Plane.Items);
        end

        function anOpenSessionDuringARerunKeepsTheSession(testCase)
            [st, p] = testCase.threeRuns();
            file = fullfile(testCase.Temp, "one.pcsession.json");
            other = phasecont.Model.fromSource(testCase.Linear);
            testCase.addTeardown(@() delete(other));
            tr = phasecont.simulate(other, [7 7], [0 1]);
            save(phasecont.Session(other, {tr}), file);
            p.RerunHook = @() testCase.hookOnce(p, @() st.openSession(file));
            testCase.editParam(st, 1, -0.5);
            testCase.verifyNumElements(p.Items, 1);
            testCase.verifyEqual(p.Items{1}.X0, [7; 7]);
            testCase.verifyEqual(p.Params, -1);
        end

        function aRunThatStartsDuringARerunDropsTheRunsNotYetRedrawn(testCase)
            [st, p] = testCase.threeRuns();
            r = st.Runner;
            r.setSeed(phasecont.equilibrium(p.Model, [0 0]));
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            testCase.addTeardown(@() r.cancel());
            p.RerunHook = @() testCase.hookOnce(p, @() r.start());
            testCase.editParam(st, 1, -0.5);
            testCase.verifyTrue(st.Busy, "the run that came in still goes");
            testCase.verifyEmpty(testCase.runs(p));
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 0);
            r.cancel();
            testCase.verifyTrue(r.waitRun(60));
        end

        % ---- Fit ----

        function fitShowsTheRunsWithAMargin(testCase)
            [st, p] = testCase.open(testCase.Forever);
            p.setWindow([10 20 10 20]);
            tr = p.clickAt(3, 4);
            testCase.push(st, "pc-fit-window");
            lo = min(tr.X);
            hi = max(tr.X);
            d = 0.05 * (hi - lo);
            testCase.verifyEqual(p.Window, [lo(1) - d(1), hi(1) + d(1), lo(2) - d(2), hi(2) + d(2)], AbsTol = 1e-12);
            testCase.verifyEqual(p.Axes.XLim, p.Window(1:2));
            testCase.verifyEqual(p.Axes.YLim, p.Window(3:4));
        end

        function fitKeepsABlowUpInsideTenWindows(testCase)
            [~, p] = testCase.open(testCase.Blow);
            p.setWindow([-1 1 -1 1]);
            p.setT(5);
            tr = p.clickAt(1, 0.5);
            testCase.assertNotEqual(tr.Stop, "End");
            testCase.assertGreaterThan(max(tr.X(:, 1)), 100);
            p.fitWindow();
            testCase.verifyLessThanOrEqual(p.Window(2), 11);
            testCase.verifyGreaterThanOrEqual(p.Window(2), 5);
        end

        function fitOfOnePointHasARangeAndFitOfNothingSaysSo(testCase)
            [~, p] = testCase.open(testCase.Forever);
            p.showEquilibria(false);
            w = p.Window;
            p.fitWindow();
            testCase.verifyEqual(p.Window, w);
            testCase.verifySubstring(p.Status, "Nothing to fit");
            p.findEquilibrium(0.5, 0.5);
            p.fitWindow();
            testCase.verifyEqual(p.Window, [-1 1 -1 1], AbsTol = 1e-9);
        end

        function fitSetsTheZRangeOfA3DView(testCase)
            [~, p] = testCase.open(testCase.Three);
            p.showEquilibria(false);
            p.setT(3);
            p.setZAxis("z");
            p.setZWindow([50 60]);
            tr = p.clickAt3(1, 2, 3);
            p.fitWindow();
            lo = min(tr.X(:, 3));
            d = 0.05 * (3 - lo);
            testCase.verifyEqual(p.ZWindow, [lo - d, 3 + d], AbsTol = 1e-12);
            testCase.verifyEqual(p.Axes.ZLim, p.ZWindow);
        end

        function fitUsesPlotCoordinatesAndMapIterates(testCase)
            [~, p] = testCase.open(testCase.Polar);
            p.setCoordinates("polar");
            p.showEquilibria(false);
            p.setT(8);
            tr = p.clickAt(0.5, 0);
            p.fitWindow();
            X = tr.X(:, 1) .* cos(tr.X(:, 2));
            testCase.verifyEqual(p.Window(1), min(X) - 0.05 * (max(X) - min(X)), AbsTol = 1e-12);
            testCase.verifyEqual(p.Window(2), max(X) + 0.05 * (max(X) - min(X)), AbsTol = 1e-12);

            [~, q] = testCase.open(testCase.Logistic);
            q.setT(30);
            tr = q.clickAt(0.1, 0);
            q.fitWindow();
            d = 0.05 * (max(tr.X) - min(tr.X));
            want = [min(tr.X) - d, max(tr.X) + d];
            testCase.verifyEqual(q.Window, [want want], AbsTol = 1e-12);
        end

        % ---- one variable ----

        function aOneVariableOdeOpensAsAPhaseLine(testCase)
            [st, p] = testCase.open(testCase.Square);
            testCase.verifyEqual(string(p.Axes.XLabel.String), "x");
            testCase.verifyEqual(string(p.Axes.YLabel.String), "x'");
            % Upright: turned, the prime reads as a minus sign.
            testCase.verifyEqual(p.Axes.YLabel.Rotation, 0);
            g = findobj(p.Axes, "Tag", "pc-line-graph");
            testCase.assertNumElements(g, 1);
            testCase.verifyEqual(g.YData, g.XData.^2, AbsTol = 1e-12);
            testCase.verifyEqual(testCase.count(p, "pc-line-zero"), 1);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "20");
            testCase.verifyFalse(logical(findobj(st.Figure, "Type", "uicheckbox", "-and", "Text", "Direction field").Enable));
            testCase.verifyError(@() p.showField(true), "phasecont:app:needTwoStates");
            testCase.verifyError(@() p.showNullclines(true), "phasecont:app:needTwoStates");
            testCase.verifyError(@() p.setCoordinates("polar"), "phasecont:app:coordinates");
            testCase.verifyError(@() p.setGrid("polar"), "phasecont:app:needTwoStates");
            % A click starts at its x; the height of the click is not used.
            p.setT(0.5);
            tr = p.clickAt(0.5, 123);
            testCase.verifyEqual(tr.X0, 0.5);
            testCase.verifyEqual(tr.X(end), 0.5 / (1 - 0.5 * 0.5), AbsTol = 1e-6);
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual([min(h.XData) max(h.XData)], [0.5 tr.X(end)], AbsTol = 1e-12);
            testCase.verifyEqual(h.YData, zeros(size(h.YData)));
            s = findobj(p.Axes, "Tag", "pc-start");
            testCase.verifyEqual([s.XData s.YData], [0.5 0]);
            testCase.typeStart(st, "x", -1);
            testCase.push(st, "pc-run-initial");
            testCase.verifyEqual(p.Items{end}.X0, -1);
            testCase.verifyEqual(p.Items{end}.X(end), -1 / 1.5, AbsTol = 1e-6);
            % Both ways, as in the plane.
            p.setDirection("Both");
            testCase.verifyNumElements(p.clickAt(0.25, 0), 2);
        end

        function theEquilibriaOfAPhaseLineHaveTheirTypes(testCase)
            [~, p] = testCase.open(testCase.Cubic);
            p.setWindow([-2 2 -2 2]);
            U = sort([p.AutoEquilibria.U]);
            testCase.verifyEqual(U, [-1 0 1], AbsTol = 1e-10);
            m = findobj(p.Axes, "Tag", "pc-auto-equilibrium");
            testCase.assertNumElements(m, 3);
            for k = 1:3
                testCase.verifyEqual(m(k).YData, 0);
                filled = ~isequal(m(k).MarkerFaceColor, 'none');
                testCase.verifyEqual(filled, abs(m(k).XData) > 0.5, sprintf("x = %g", m(k).XData));
            end
            p.setClickMode("Equilibrium");
            p.clickAt(0.9, 0);
            testCase.verifyEqual(testCase.count(p, "pc-equilibrium-stable"), 1);
            testCase.verifySubstring(p.Status, "stable");
            p.clickAt(0.05, 0);
            testCase.verifyEqual(testCase.count(p, "pc-equilibrium-unstable"), 1);
            testCase.verifyEqual(findobj(p.Axes, "Tag", "pc-equilibrium-unstable").YData, 0);
        end

        function aForcedOneVariableModelRuns(testCase)
            [st, p] = testCase.open(testCase.Forced);
            testCase.verifyEqual(testCase.count(p, "pc-line-graph"), 0);
            testCase.verifyEqual(testCase.count(p, "pc-line-zero"), 1);
            p.setT(2);
            testCase.push(st, "pc-run-initial");
            tr = testCase.runs(p);
            exact = (sin(2) - cos(2) + exp(-2)) / 2;
            testCase.verifyEqual(tr{1}.X(end), exact, AbsTol = 1e-7);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 1);
            p.clickAt(0.5, 0);
            testCase.verifyEqual(testCase.count(p, "pc-trajectory"), 2);
            p.fitWindow();
            testCase.verifyLessThanOrEqual(p.Window(1), 0);
            testCase.verifyGreaterThanOrEqual(p.Window(2), max(tr{1}.X));
        end

        function aPhaseLineLabelNearTheRightEdgeStaysInside(testCase)
            % The axes clip their text, and Fit puts the outermost
            % equilibrium 5% from the edge.
            [~, p] = testCase.open(testCase.Cubic);
            p.showEquilibria(true);
            p.setWindow([-2 1.05 -1 1]);
            h = findobj(p.Axes, "Tag", "pc-auto-label");
            testCase.assertNumElements(h, 3);
            for k = 1:3
                at = h(k).UserData(1);
                if at > 0.5
                    testCase.verifyEqual(string(h(k).HorizontalAlignment), "right");
                    testCase.verifyLessThan(h(k).Position(1), at);
                else
                    testCase.verifyEqual(string(h(k).HorizontalAlignment), "left");
                    testCase.verifyGreaterThan(h(k).Position(1), at);
                end
            end
        end

        function aPoppedOutPhaseLineKeepsItsUprightLabel(testCase)
            [~, p] = testCase.open(testCase.Square);
            f = p.popOut();
            testCase.addTeardown(@() delete(f));
            ax = findobj(f, "Type", "axes");
            testCase.verifyEqual(string(ax.YLabel.String), "x'");
            testCase.verifyEqual(ax.YLabel.Rotation, 0);
        end

        function fitOfAPhaseLineKeepsTheGraphInView(testCase)
            [~, p] = testCase.open(testCase.Cubic);
            p.setWindow([20 30 20 30]);
            p.setT(5);
            tr = p.clickAt(2, 0);
            p.fitWindow();
            % The equilibrium at 0 counts too, as it does from the window the
            % model opens with: Fit gives the same window from every zoom.
            d = 0.05 * max(tr.X);
            testCase.verifyEqual(p.Window(1:2), [-d, max(tr.X) + d], AbsTol = 1e-12);
            g = findobj(p.Axes, "Tag", "pc-line-graph");
            testCase.verifyLessThanOrEqual(p.Window(3), min(g.YData));
            testCase.verifyGreaterThanOrEqual(p.Window(4), max(0, max(g.YData)));
        end

        function aPhaseLineSavesOpensAndCopiesAsAScript(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.setT(3);
            p.clickAt(0.2, 0);
            p.findEquilibrium(0.9, 0);
            file = fullfile(testCase.Temp, "line.pcsession.json");
            st.saveSession(file);
            st2 = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st2));
            st2.openSession(file);
            testCase.verifyNumElements(st2.Plane.Items, 2);
            testCase.verifyEqual(st2.Plane.Items{1}.X, p.Items{1}.X);
            testCase.verifyEqual(testCase.count(st2.Plane, "pc-line-graph"), 1);
            testCase.verifyEqual(testCase.count(st2.Plane, "pc-trajectory"), 1);
            testCase.applyFixture(fixtures.HiddenFigures);
            out = evalScript(st.scriptText());
            testCase.verifyEqual(out.trajectories{1}.X, p.Items{1}.X);
            testCase.verifyEqual(out.equilibria{1}.U, 1, AbsTol = 1e-10);
        end

        function aPhaseLineContinuesAnEquilibrium(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.setWindow([0.5 1.5 -1 1]);
            p.selectPoint(1);
            r = st.Runner;
            r.setBounds([0.25 2]);
            r.setMore("Hmax = 0.1");
            r.setSteps(200);
            r.start();
            testCase.verifyTrue(r.waitRun(60));
            br = r.Branches{1};
            testCase.verifyEqual(br.U(:, 1), sqrt(br.Alpha(:, 1)), AbsTol = 1e-6);
            testCase.verifyGreaterThan(max(br.Alpha(:, 1)), 1.5);
            % A click on the diagram moves the line: the mark sits on zero
            % and the graph is that of the new parameter.
            r.clickDiagram(br.Alpha(end, 1), br.U(end, 1));
            mark = findobj(p.Axes, "Tag", "pc-moved-state");
            testCase.verifyEqual([mark.XData mark.YData], [br.U(end, 1) 0], AbsTol = 1e-12);
            g = findobj(p.Axes, "Tag", "pc-line-graph");
            testCase.verifyEqual(g.YData, p.Params * g.XData - g.XData.^3, AbsTol = 1e-12);
        end

        function ensembleEndStatesSitOnTheZeroLine(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.setWindow([0.5 2 -1 1]);
            e = st.Ensembler;
            e.setGrid("3");
            e.setT("10");
            e.setBackend("cpu");
            e.setPrecision("double");
            e.setRtol("1e-8");
            e.setAtol("1e-10");
            e.start();
            testCase.verifyTrue(e.waitRun(60));
            h = findobj(p.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.YData, [0 0 0]);
            testCase.verifyEqual(h.XData, [1 1 1], AbsTol = 1e-3);
        end

        % ---- where the row sits ----

        function theStartRowIsUnderThePlotAndGoesWithThePlane(testCase)
            [st, p] = testCase.open(testCase.Three);
            b = testCase.one(st, "pc-run-initial");
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            strip = findobj(st.Figure, "Tag", "pc-plane-strip");
            testCase.assertNumElements(strip, 1);
            testCase.verifySameHandle(strip.Parent, tabs.Parent);
            testCase.verifyEqual(strip.Layout.Column, tabs.Layout.Column);
            testCase.verifyGreaterThan(strip.Layout.Row, tabs.Layout.Row);
            testCase.verifyTrue(isvalid(p.stripGrid()));
            % One field per plotted variable; the z axis adds one.
            shown = @() numel(findobj(st.Figure, "Tag", "pc-init-value", "-and", "Visible", "on"));
            testCase.verifyEqual(shown(), 2);
            p.setZAxis("z");
            testCase.verifyEqual(shown(), 3);
            testCase.verifyEqual(testCase.startField(st, "z").Value, 1);
            % A new model replaces the row; there is never a second one.
            m2 = phasecont.Model.fromSource(testCase.Forever);
            testCase.addTeardown(@() delete(m2));
            st.openModel(m2);
            testCase.verifyFalse(isvalid(b));
            testCase.one(st, "pc-run-initial");
            testCase.one(st, "pc-z-axis");
            testCase.verifyEqual(shown(), 2);
            delete(st.Plane);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-run-initial"));
        end

        function theStartRowIsOffWhileAJobRuns(testCase)
            st = testCase.open(testCase.Linear);
            tags = ["pc-run-initial" "pc-fit-window" "pc-t-half" "pc-t-double"];
            st.claimBusy("replay");
            for tag = tags
                testCase.verifyFalse(logical(testCase.one(st, tag).Enable), tag);
            end
            testCase.verifyFalse(logical(testCase.startField(st, "x").Enable));
            st.releaseBusy("replay");
            for tag = tags
                testCase.verifyTrue(logical(testCase.one(st, tag).Enable), tag);
            end
        end
    end

    methods
        function [st, p] = threeRuns(testCase)
            % Runs from x = 1, 2, 3 of the linear model with T = 2.
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.showEquilibria(false);
            for k = 1:3
                p.clickAt(k, 1);
            end
        end
    end
end

function out = evalScript(txt)
% Runs the script of Copy as script and returns what it made. eval is safe
% here: the text is what Studio wrote for a model of this file.
eval(txt);
out = struct("trajectories", {trajectories}, "equilibria", {equilibria});
end
