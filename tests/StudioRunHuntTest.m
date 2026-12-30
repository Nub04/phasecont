classdef StudioRunHuntTest < matlab.unittest.TestCase
    % Faults of the Run tab and the diagram that testers found before the
    % release: the next switch at a branch point of a switched branch, the
    % Switch box after a click, Dir, curves, a delay cycle point, clicks
    % while an ensemble, a fit or a replay goes, and neutral cycles. The
    % windows are hidden.

    properties (Constant)
        % Prey only until r = 1, then the two species together.
        Prey = ["x'=x*(r-x)-x*y/(1+x)"; "y'=y*(x/(1+x)-d)"; "par r=-1,d=0.5"]
        % x = +-sqrt(r) from r = 0, then y = +-sqrt(r-0.5) from r = 0.5.
        Cascade = ["x'=r*x-x^3"; "y'=(x^2-0.5)*y-y^3"; "par r=-1"]
        % One more step: z from r = 0.8.
        Cascade3 = ["x'=r*x-x^3"; "y'=(x^2-0.5)*y-y^3"; "z'=(y^2-0.3)*z-z^3"; "par r=-1"]
        Hopf = ["par mu=-0.5"; "x'=mu*x-y-x*(x^2+y^2)"; "y'=x+mu*y-y*(x^2+y^2)"; "init x=0.1,y=0"]
        Cusp = ["par a=0,b=1"; "x'=a+b*x-x^3"; "init x=-1"]
        Delay = ["par r=1, k=1"; "x'=r*x*(1-delay(x,1))"; "y'=k*x-y"; "init x=1,y=1"]
        DelayCascade = ["x'=r*delay(x,0.1)-x^3"; "y'=(x^2-0.5)*delay(y,0.1)-y^3"; "par r=-1"]
        VdP = ["par mu=-0.5"; "x'=y"; "y'=mu*(1-x^2)*y-x"; "init x=0,y=0"]
        Pendulum = ["par b=-0.1"; "x'=y"; "y'=-sin(x)-b*y"; "init x=0,y=0"]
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
        function [st, r] = open(testCase, lines)
            m = phasecont.Model.fromSource(strjoin([string(lines(:)); "done"], newline));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            r = st.Runner;
        end

        function runIt(testCase, r)
            r.start();
            testCase.assertTrue(r.waitRun(90));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function type(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        % The first run: the branch of x = 0 (or y = 0) from the zero state.
        function [st, r] = firstBranch(testCase, lines, state, bounds)
            [st, r] = testCase.open(lines);
            r.setState(state);
            r.setFree("r");
            r.setBounds(bounds);
            testCase.runIt(r);
        end

        % Click the BP of branch B that lies at r = AT and press Start.
        function switchAt(testCase, r, b, at)
            testCase.clickBp(r, b, at);
            testCase.runIt(r);
        end

        function clickBp(testCase, r, b, at, within)
            if nargin < 5
                within = 1e-6;
            end
            sp = r.Branches{b}.Specials;
            k = find(string({sp.Label}) == "BP" & abs(arrayfun(@(s) s.P(1), sp).' - at) < within, 1);
            testCase.assertNotEmpty(k, sprintf("no BP at r = %g on branch %d", at, b));
            r.pickSpecial(b, k);
        end

        function v = option(~, args, name)
            v = [];
            for k = 3:2:numel(args)
                if strcmpi(string(args{k}), name)
                    v = args{k+1};
                end
            end
        end
    end

    methods (Static)
        % txt is the script that Studio itself wrote for this test.
        function out = evalScript(txt) %#ok<INUSD>
            eval(txt);
            out = struct("branches", {branches});
        end
    end

    methods (Test)
        % ---- the next switch of a cascade ----

        function aBpOfASwitchedBranchReachesTheNextBranch(testCase)
            [st, r] = testCase.firstBranch(testCase.Prey, [0 0], [-1 3]);
            testCase.switchAt(r, 1, 0);
            testCase.assertNumElements(r.Branches, 3, st.Status);
            testCase.clickBp(r, 3, 1);
            testCase.verifySubstring(st.Status, "switches at this BP");
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 5, st.Status);
            br = r.Branches{5};
            testCase.verifyGreaterThan(max(abs(br.U(:, 2))), 0.1, st.Status);
            testCase.verifyEqual(br.Alpha(1), 1, AbsTol = 1e-8);
            testCase.verifyEqual(br.U(1, :), [1 0], AbsTol = 1e-8);
            call = r.BranchCalls{5};
            testCase.verifyClass(call{2}, "phasecont.Point");
            testCase.verifyEqual(string(testCase.option(call, "Switch")), "BP1");
            testCase.verifyEmpty(testCase.option(call, "Params"));
        end

        function theScriptAndTheSessionHoldTheCallThatRan(testCase)
            [st, r] = testCase.firstBranch(testCase.Cascade, [0 0], [-1 2]);
            testCase.switchAt(r, 1, 0);
            testCase.switchAt(r, 3, 0.5);
            testCase.assertNumElements(r.Branches, 5, st.Status);
            testCase.verifyGreaterThan(max(abs(r.Branches{5}.U(:, 2))), 0.5, st.Status);
            txt = phasecont.app.StudioScript.text(st);
            testCase.applyFixture(fixtures.HiddenFigures);
            out = StudioRunHuntTest.evalScript(char(txt));
            for k = 1:5
                testCase.verifyTrue(isequaln(out.branches{k}.Alpha, r.Branches{k}.Alpha) ...
                    && isequaln(out.branches{k}.U, r.Branches{k}.U), "branch " + k);
            end
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(string(t.Folder), "cascade.pcsession");
            st.saveSession(file);
            res = phasecont.session.replay(file);
            testCase.verifyTrue(all([res.Pass]));
            % A branch of a session file keeps no run to repeat.
            st2 = testCase.open(testCase.Cascade);
            st2.openSession(file);
            % The session brings its own runner.
            r2 = st2.Runner;
            testCase.assertNumElements(r2.Branches, 5, st2.Status);
            testCase.clickBp(r2, 3, 0.5);
            testCase.verifySubstring(st2.Status, "a session file does not keep how this");
        end

        function aThreeStepCascadeIsReachedByClicking(testCase)
            [st, r] = testCase.firstBranch(testCase.Cascade3, [0 0 0], [-1 2]);
            testCase.switchAt(r, 1, 0);
            testCase.switchAt(r, 3, 0.5);
            testCase.switchAt(r, 5, 0.8);
            testCase.assertNumElements(r.Branches, 7, st.Status);
            testCase.verifyGreaterThan(max(abs(r.Branches{7}.U(:, 3))), 0.5, st.Status);
            testCase.verifyEqual(r.Branches{7}.Alpha(1), 0.8, AbsTol = 1e-8);
        end

        function aBpOnTheOtherHalfOfASwitchedBranch(testCase)
            [st, r] = testCase.open(testCase.Cascade);
            r.setState([0 0]);
            r.setFree("r");
            r.setBounds([-1 2]);
            r.setDirection(-1);
            st.Plane.setParameter("r", 1.5);
            r.setState([0 0]);
            testCase.runIt(r);
            testCase.switchAt(r, 1, 0);
            testCase.assertLessThan(min(r.Branches{3}.U(:, 1)), -0.5, st.Status);
            testCase.switchAt(r, 3, 0.5);
            testCase.assertNumElements(r.Branches, 5, st.Status);
            testCase.verifyGreaterThan(max(abs(r.Branches{5}.U(:, 2))), 0.5, st.Status);
            testCase.verifyEqual(r.Branches{5}.U(1, :), [-sqrt(0.5) 0], AbsTol = 1e-8);
        end

        function aBpThatTheRunDoesNotReachIsSaidAndNothingIsKept(testCase)
            [st, r] = testCase.firstBranch(testCase.Prey, [0 0], [-1 3]);
            testCase.switchAt(r, 1, 0);
            testCase.clickBp(r, 3, 1);
            r.setBounds([-1 0.9]);
            testCase.runIt(r);
            testCase.verifyNumElements(r.Branches, 3);
            testCase.verifySubstring(st.Status, "cannot be reached this way");
            % To was changed after the click: the advice is to take it back.
            testCase.verifySubstring(st.Status, "click the BP again");
            testCase.verifyTrue(startsWith(st.Status, "This branch point cannot"), st.Status);
        end

        function aSwitchAtAnotherPointKeepsNoBranch(testCase)
            [st, r] = testCase.firstBranch(testCase.Cascade, [0 0], [-1 2]);
            testCase.switchAt(r, 1, 0);
            testCase.clickBp(r, 3, 0.5);
            % Turned round, the run meets the branch point at r = 0 first.
            r.setDirection(-1);
            testCase.runIt(r);
            testCase.verifyNumElements(r.Branches, 3, st.Status);
            testCase.verifySubstring(st.Status, "did not switch at it");
            testCase.verifySubstring(st.Status, "click the BP again");
            % The click writes the settings of the run once more.
            testCase.switchAt(r, 3, 0.5);
            testCase.verifyNumElements(r.Branches, 5, st.Status);
        end

        function aBpWithTheParameterInSmallUnits(testCase)
            % The cascade with r counted in units of 1e-9, on the arm x < 0.
            [st, r] = testCase.open(["x'=(r/1e-9)*x-x^3"; "y'=(x^2-0.5)*y-y^3"; "par r=2e-9"]);
            r.setState([0 0]);
            r.setFree("r");
            r.setBounds([-1e-9 2e-9]);
            r.setDirection(-1);
            testCase.runIt(r);
            testCase.clickBp(r, 1, 0, 1e-15);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 3, st.Status);
            testCase.assertLessThan(min(r.Branches{3}.U(:, 1)), -1, st.Status);
            testCase.clickBp(r, 3, 0.5e-9, 1e-15);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 5, st.Status);
            testCase.verifyEqual(r.Branches{5}.Alpha(1), 0.5e-9, RelTol = 1e-6);
            testCase.verifyEqual(r.Branches{5}.U(1, :), [-sqrt(0.5) 0], AbsTol = 1e-6);
        end

        function aBpOfADelayEquilibriumBranchOffersNoSwitch(testCase)
            [st, r] = testCase.open(testCase.DelayCascade);
            r.setState([0 0]);
            r.setFree("r");
            r.setBounds([-1 2]);
            r.setRoots(20, -0.5);
            testCase.runIt(r);
            testCase.clickBp(r, 1, 0);
            testCase.verifySubstring(st.Status, "BP point: a delay model has no switch here.");
            testCase.verifyFalse(contains(st.Status, "switches at"), st.Status);
            testCase.verifyEmpty(testCase.one(st, "pc-run-switch").Value);
            seed = testCase.one(st, "pc-run-seed");
            testCase.verifyFalse(contains(string(seed.Text), "switch"), string(seed.Text));
            % At the value of the point itself no run starts, so the
            % advice says to leave it, and following it gives the branch.
            testCase.verifySubstring(st.Status, "set r a little above or below");
            st.Plane.setParameter("r", 0.3);
            r.setState([0.5 0]);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 2, st.Status);
            testCase.verifyEqual(r.Branches{2}.U(1, :), [sqrt(0.3) 0], AbsTol = 1e-8);
        end

        % ---- the Switch box after a click ----

        function anEditOfTheSwitchBoxIsUsed(testCase)
            [st, r] = testCase.firstBranch(testCase.Cascade, [0 0], [-1 2]);
            testCase.clickBp(r, 1, 0);
            testCase.type(st, "pc-run-switch", "BP9");
            seed = testCase.one(st, "pc-run-seed");
            testCase.verifySubstring(string(seed.Text), "switch at BP9");
            testCase.runIt(r);
            testCase.verifyNumElements(r.Branches, 1);
            testCase.verifySubstring(st.Status, "BP9");
            testCase.type(st, "pc-run-switch", "");
            testCase.verifySubstring(string(seed.Text), "no switch");
            testCase.runIt(r);
            testCase.verifyNumElements(r.Branches, 2);
            testCase.verifyEmpty(testCase.option(r.LastCall, "Switch"));
        end

        function aSwitchTypedForAnotherTypeIsNotSent(testCase)
            [st, r] = testCase.open(testCase.Hopf);
            r.setState([0 0]);
            r.setFree("mu");
            r.setBounds([-1 0.5]);
            testCase.runIt(r);
            r.setSwitch("BP1");
            sp = r.Branches{1}.Specials;
            r.pickSpecial(1, find(string({sp.Label}) == "H", 1));
            testCase.assertEqual(r.Type, "LC");
            r.setMore("");
            r.setSteps(5);
            testCase.runIt(r);
            testCase.verifyNumElements(r.Branches, 2, st.Status);
            testCase.verifyEmpty(testCase.option(r.LastCall, "Switch"));
            testCase.verifyEqual(string(testCase.one(st, "pc-run-switch").Value), "BP1");
        end

        function aSwitchTypedForADelayCycleIsNotSentToItsEquilibria(testCase)
            [st, r] = testCase.open(testCase.DelayCascade);
            r.setState([0 0]);
            r.setFree("r");
            r.setBounds([-1 2]);
            r.setRoots(20, -0.5);
            r.setSwitch("BPC1");
            testCase.verifyEqual(r.Type, "EP");
            testCase.verifyEqual(string(testCase.one(st, "pc-run-switch").Enable), "off");
            testCase.runIt(r);
            testCase.verifyNumElements(r.Branches, 1, st.Status);
            testCase.verifyEmpty(testCase.option(r.LastCall, "Switch"));
        end

        % ---- curves ----

        function aFailedCurveRunBringsTheViewBack(testCase)
            [st, r] = testCase.lpOfTheCusp();
            drawn = numel(findobj(st.Figure, "Tag", "pc-diagram-stable"));
            testCase.assertGreaterThan(drawn, 0);
            r.setMore("TolF = 1e-300, TolX = 1e-300, MaxNewton = 1");
            r.start();
            testCase.assertTrue(r.waitRun(60));
            testCase.assertSubstring(st.Status, "The run failed");
            testCase.verifyEqual(r.View, "branches");
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-diagram-stable"), drawn);
        end

        function aCurveWithItsStartOutsideFromAndToDoesNotRun(testCase)
            [st, r] = testCase.lpOfTheCusp(2.5);
            testCase.verifyError(@() r.start(), "phasecont:app:badOption");
            testCase.verifyFalse(r.Busy);
            testCase.verifyNumElements(r.Branches, 1);
            b = testCase.one(st, "pc-run-start");
            b.ButtonPushedFcn(b, struct());
            testCase.verifySubstring(st.Status, ...
                "The start b = 2.5 lies outside From and To (-2 to 2). Change From or To");
        end

        function aCurveThatStopsAtBoundsNamesTheParameter(testCase)
            [st, r] = testCase.lpOfTheCusp(1.5);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 2, st.Status);
            testCase.assertEqual(r.Branches{2}.Stop, "Bounds", st.Status);
            testCase.verifySubstring(st.Status, "stop Bounds (b reached To = 2)");
        end

        % ---- delay ----

        function aDelayCyclePointSaysToClickTheHopfPoint(testCase)
            [st, r] = testCase.open(testCase.Delay);
            r.setState([1 1]);
            r.setFree("r");
            r.setBounds([0.5 3]);
            r.setRoots(30, -0.5);
            testCase.runIt(r);
            sp = r.Branches{1}.Specials;
            h = find(string({sp.Label}) == "H", 1);
            testCase.assertNotEmpty(h, st.Status);
            r.pickSpecial(1, h);
            r.setType("LC");
            r.setMore("Eps = 0.1");
            r.setSteps(4);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 2, st.Status);
            r.pickPoint(2, 3);
            b = testCase.one(st, "pc-run-start");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyFalse(r.Busy);
            testCase.verifySubstring(st.Status, "click the H point in the diagram");
        end

        % ---- curve names ----

        function theNameOfACurveStandsClearOfIt(testCase)
            [st, r] = testCase.lpOfTheCusp(1.5);
            st.Figure.Position = [10 10 1400 850];
            st.applyLayout();
            testCase.runIt(r);
            drawnow;
            r.setView(r.View);
            names = findobj(st.Figure, "Tag", "pc-diagram-name");
            testCase.assertNumElements(names, 1);
            % The new text reads [0 0 1 1] until it is measured.
            drawnow;
            clock = tic;
            while isequal(names.Extent, [0 0 1 1]) && toc(clock) < 30
                pause(0.1);
                drawnow;
            end
            curve = findobj(st.Figure, "Tag", "pc-diagram-curve");
            x = [];
            y = [];
            for c = curve.'
                px = c.XData(:);
                py = c.YData(:);
                for k = 1:numel(px) - 1
                    w = linspace(0, 1, 50).';
                    x = [x; px(k) + w * (px(k+1) - px(k))]; %#ok<AGROW>
                    y = [y; py(k) + w * (py(k+1) - py(k))]; %#ok<AGROW>
                end
            end
            e = names.Extent;
            inside = x > e(1) + 0.02 * e(3) & x < e(1) + 0.98 * e(3) ...
                & y > e(2) + 0.05 * e(4) & y < e(2) + 0.95 * e(4);
            testCase.verifyEqual(nnz(inside), 0, "points of the curve in its name");
        end

        % ---- clicks while another job goes ----

        function aClickWhileAnotherJobGoesOnlySaysSo(testCase)
            [st, r] = testCase.open(testCase.Hopf);
            r.setState([0 0]);
            r.setFree("mu");
            r.setBounds([-1 0.5]);
            testCase.runIt(r);
            br = r.Branches{1};
            clear_ = testCase.one(st, "pc-diagram-clear");
            start = testCase.one(st, "pc-run-start");
            jobs = ["ensemble" "An ensemble is going. Cancel it or wait for it to end."
                "fit" "A fit is going. Wait for it to end."
                "replay" "A replay is going. Wait for it to end."];
            for k = 1:size(jobs, 1)
                st.claimBusy(jobs(k, 1));
                testCase.addTeardown(@() st.releaseBusy(jobs(k, 1)));
                testCase.verifyEqual(string(clear_.Enable), "off", jobs(k, 1));
                p = st.Plane.Params;
                r.clickDiagram(br.Alpha(3), br.U(3, 1));
                testCase.verifyEqual(st.Status, jobs(k, 2));
                testCase.verifyEqual(st.Plane.Params, p);
                testCase.verifyEqual(r.PickedBranch, 0);
                testCase.verifyEqual(string(start.Enable), "off");
                st.releaseBusy(jobs(k, 1));
                testCase.verifyEqual(string(clear_.Enable), "on", jobs(k, 1));
            end
        end

        function closingTheWindowDuringAFitPrintsNothing(testCase)
            root = fileparts(mfilename("fullpath"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "hook-fixtures")));
            [st, ~] = testCase.open(["x'=-a*x"; "y'=-c*y"; "par a=1,c=1"; "init x=1,y=1"]);
            t = (0.5:0.5:3).';
            D = [t exp(-0.5 * t) exp(-2 * t)];
            assignin("base", "pcHuntData", D);
            testCase.addTeardown(@() evalin("base", "clear pcHuntData"));
            f = st.Fitter;
            f.setData("pcHuntData");
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setX0([1 1]);
            b = testCase.one(st, "pc-fit-run");
            fig = st.Figure;
            closed = false;
            phasecont.internal.pollHook(@closeOnce);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            lastwarn("");
            out = evalc("b.ButtonPushedFcn(b, struct());");
            testCase.assertTrue(closed, "the hook did not run");
            testCase.verifyFalse(isvalid(fig));
            testCase.verifyFalse(contains(out, "onCleanup"), out);
            testCase.verifyFalse(contains(lastwarn(), "onCleanup"), lastwarn());

            function closeOnce(varargin)
                if ~closed
                    closed = true;
                    delete(st);
                end
            end
        end

        % ---- a cycle of a one-parameter model, Dir, neutral cycles ----

        function aCyclePointOfAOneParameterModelOffersNoHom(testCase)
            [st, r] = testCase.cycleBranch(testCase.Hopf, "mu", [-1 0.5], 20);
            r.pickPoint(numel(r.Branches), 8);
            testCase.verifyFalse(contains(st.Status, "Free 2"), st.Status);
            testCase.verifyFalse(contains(st.Status, "HOM"), st.Status);
            testCase.verifySubstring(st.Status, "Period 6.28");
            testCase.verifyEqual(r.Type, "LC");
        end

        function dirGoesBackWhenTheSwitchIsDroppedOrHasRun(testCase)
            [st, r] = testCase.open(["x'=r*x-x^3"; "par r=1"]);
            r.setState(0);
            r.setFree("r");
            r.setBounds([-1 2]);
            r.setDirection(-1);
            testCase.runIt(r);
            r.setDirection(1);
            dir = testCase.one(st, "pc-run-direction");
            testCase.clickBp(r, 1, 0);
            testCase.assertEqual(string(dir.Value), "-1");
            r.setState(0.1);
            testCase.verifyEqual(string(dir.Value), "+1");
            % Once the switch has run, Start again repeats that run, so Dir
            % keeps showing its direction until the switch is dropped.
            r.setState("");
            testCase.clickBp(r, 1, 0);
            testCase.runIt(r);
            testCase.verifyEqual(string(dir.Value), "-1");
            testCase.runIt(r);
            testCase.verifyEqual(testCase.option(r.LastCall, "Direction"), -1);
            % A direction picked now is the one that runs.
            r.setDirection(1);
            testCase.runIt(r);
            testCase.verifyEqual(testCase.option(r.LastCall, "Direction"), 1);
            % Another click drops the switch: the box goes back to the value
            % from before the click on the BP.
            testCase.clickBp(r, 1, 0);
            testCase.assertEqual(string(dir.Value), "-1");
            r.pickPoint(1, 2);
            testCase.verifyEqual(string(dir.Value), "+1");
        end

        function aNeutralCycleIsNotCalledStableOrUnstable(testCase)
            said = "neutral to rounding: a second multiplier is at 1, " ...
                + "so stable or unstable cannot be told.";
            [st, r] = testCase.cycleBranch(testCase.VdP, "mu", [-0.5 0.5], 30);
            for i = [2 10 25]
                r.pickPoint(numel(r.Branches), i);
                testCase.verifySubstring(st.Status, said, "van der Pol point " + i);
                testCase.verifyFalse(contains(st.Status, ", stable."), st.Status);
                testCase.verifyFalse(contains(st.Status, ", unstable."), st.Status);
            end
            [st, r] = testCase.cycleBranch(testCase.Pendulum, "b", [-0.2 0.2], 20);
            for i = [3 10 20]
                r.pickPoint(numel(r.Branches), i);
                testCase.verifySubstring(st.Status, said, "pendulum point " + i);
            end
        end

        function aNeutralToRoundingCycleIsNotCalledOneOfAFamily(testCase)
            % The first cycles of a very flat Hopf point: each one is stable
            % and alone, with a multiplier that rounding cannot tell from 1.
            [st, r] = testCase.cycleBranch(["par mu=-0.5"; "x'=mu*x-y-x*(x^2+y^2)^3"; ...
                "y'=x+mu*y-y*(x^2+y^2)^3"], "mu", [-0.5 0.5], 10);
            r.pickPoint(numel(r.Branches), 2);
            testCase.verifySubstring(st.Status, "cannot be told");
            testCase.verifyFalse(contains(st.Status, "family"), st.Status);
        end

        function aWeaklyStableCycleKeepsItsWord(testCase)
            % A small first cycle: multipliers close to 0.9999.
            [st, r] = testCase.cycleBranch(testCase.Hopf, "mu", [-1 0.5], 20, "H0 = 0.003");
            br = r.Branches{end};
            other = arrayfun(@(k) min(abs(br.Eigenvalues(k, :))), 1:numel(br.Alpha));
            % Points whose other multiplier is close below 1.
            weak = find(other > 0.999 & other < 0.99999 & br.Stable(:).');
            testCase.assertNotEmpty(weak);
            for i = weak
                r.pickPoint(numel(r.Branches), i);
                testCase.verifySubstring(st.Status, ", stable.", "multiplier " + other(i));
            end
        end
    end

    methods
        % The LP point of the cusp as the seed of an LP curve in (a, b).
        function [st, r] = lpOfTheCusp(testCase, b)
            if nargin < 2
                b = 1;
            end
            [st, r] = testCase.open(testCase.Cusp);
            st.Plane.setParameter("b", b);
            r.setState(-sqrt(b));
            r.setFree("a");
            r.setBounds([-2 2]);
            testCase.runIt(r);
            sp = r.Branches{1}.Specials;
            r.pickSpecial(1, find(string({sp.Label}) == "LP", 1));
            r.setType("LP");
            r.setFree2("b");
        end

        % A branch of cycles from the Hopf point of the zero state.
        function [st, r] = cycleBranch(testCase, lines, free, bounds, steps, more)
            [st, r] = testCase.open(lines);
            r.setState(zeros(1, 1 + ~isscalar(st.Model.Variables)));
            r.setFree(free);
            r.setBounds(bounds);
            testCase.runIt(r);
            sp = r.Branches{1}.Specials;
            h = find(string({sp.Label}) == "H", 1);
            testCase.assertNotEmpty(h, st.Status);
            r.pickSpecial(1, h);
            r.setType("LC");
            r.setSteps(steps);
            r.setMesh(20, 4);
            if nargin > 5
                r.setMore(more);
            end
            testCase.runIt(r);
            testCase.assertGreaterThan(numel(r.Branches{end}.Alpha), 10, st.Status);
        end
    end
end
