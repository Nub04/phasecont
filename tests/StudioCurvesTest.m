classdef StudioCurvesTest < matlab.unittest.TestCase
    % Tests the curve types of the Studio Run panel (phasecont.app.RunPanel,
    % SPEC section 8ao, M5): an LP, H, LPC, PD, NS and HOM curve, a branch
    % switched at a BP, the types a labeled point offers, the parameter
    % plane of the diagram with its codim-2 labels, the map types (an LP, PD
    % and NS curve and the period-doubled branch of a PD) and the delay
    % options (Roots, a state start, a Hopf curve and a cycle switched at a
    % BPC). Each run of the panel equals the blocking phasecont.continuation
    % called with the arguments of the reference test of that type
    % (CurveTest, CycleCurveTest, HomCurveTest, MapCurveTest,
    % ContinuationTest, DelayBranchTest), every property bit for bit. The
    % models are the public constants of those tests, and no expected value
    % is repeated apart from the few that tie a start to its reference. The
    % windows are hidden.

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
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
        end

        function [st, r] = studio(testCase, m)
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            r = st.Runner;
        end

        function sameBranch(testCase, a, b)
            testCase.verifyEqual(numel(a), numel(b));
            for k = 1:numel(a)
                for name = string(properties(a(k)))'
                    if any(name == ["Model" "Specials"])
                        continue
                    end
                    testCase.verifyTrue(isequaln(a(k).(name), b(k).(name)), ...
                        "property " + name + " of branch " + k);
                end
                testCase.verifyEqual(string({a(k).Specials.Label}), string({b(k).Specials.Label}));
                for j = 1:numel(a(k).Specials)
                    sa = a(k).Specials(j);
                    sb = b(k).Specials(j);
                    testCase.verifyTrue(isequaln(sa.U, sb.U) && isequaln(sa.P, sb.P) ...
                        && isequaln(sa.Data, sb.Data), "special " + j);
                end
            end
        end

        function k = special(testCase, r, branch, label, n)
            % The index of the N-th special point with LABEL of a branch.
            if nargin < 5
                n = 1;
            end
            labels = string({r.Branches{branch}.Specials.Label});
            idx = find(labels == label);
            testCase.assertGreaterThanOrEqual(numel(idx), n, "no " + label + " point on branch " + branch);
            k = idx(n);
        end

        function runIt(testCase, r, seconds)
            if nargin < 3
                seconds = 300;
            end
            r.start();
            testCase.assertTrue(r.waitRun(seconds), "the run did not stop");
        end

        function verifyCurveDrawn(testCase, st, br)
            % The parameter plane of the diagram holds the curve of BR.
            line = findobj(st.Figure, "Tag", "pc-diagram-curve");
            testCase.assertNotEmpty(line);
            hit = false;
            for h = line(:).'
                hit = hit || (isequal(h.XData(:), br.Alpha(:, 1)) && isequal(h.YData(:), br.Alpha(:, 2)));
            end
            testCase.verifyTrue(hit, "no line holds the curve in the parameter plane");
        end

        function labels = diagramLabels(~, st)
            t = findobj(st.Figure, "Tag", "pc-diagram-label");
            labels = string(get(t, "String"));
            labels = labels(:).';
        end
    end

    methods (Test)
        function theTypesOfAModelAndOfALabeledPoint(testCase)
            ode = testCase.model(CurveTest.Bt);
            map = testCase.model(MapCurveTest.Henon);
            delay = testCase.model(DelayBranchTest.Coupled);
            f = @phasecont.app.RunPanel.typesOf;
            testCase.verifyEqual(f(ode), ["EP" "LC" "LP" "H" "LPC" "PD" "NS" "HOM"]);
            testCase.verifyEqual(f(map), ["EP" "LP" "PD" "NS"]);
            testCase.verifyEqual(f(delay), ["EP" "H" "LC"]);
            g = @phasecont.app.RunPanel.typesFor;
            testCase.verifyEqual(g(ode, "EP", ""), "EP");
            testCase.verifyEqual(g(ode, "EP", "LP"), "LP");
            testCase.verifyEqual(g(ode, "EP", "H"), ["LC" "H"]);
            testCase.verifyEqual(g(ode, "EP", "BP"), "EP");
            testCase.verifyEqual(g(ode, "LC", "LPC"), "LPC");
            testCase.verifyEqual(g(ode, "LC", "PD"), ["PD" "LC"]);
            testCase.verifyEqual(g(ode, "LC", "NS"), "NS");
            testCase.verifyEqual(g(ode, "LC", ""), "HOM");
            % The codim-2 points of a curve start nothing.
            for type = ["LP" "H" "LPC" "PD" "NS" "HOM"]
                for label = ["BT" "CP" "ZH" "GH" "HH" "R1" "LPPD" "CPC"]
                    testCase.verifyEmpty(g(ode, type, label), type + " " + label);
                end
                testCase.verifyEmpty(g(ode, type, ""));
            end
            testCase.verifyEqual(g(map, "EP", "LP"), "LP");
            testCase.verifyEqual(g(map, "EP", "PD"), ["PD" "EP"]);
            testCase.verifyEqual(g(map, "EP", "NS"), "NS");
            testCase.verifyEmpty(g(map, "EP", "H"));
            testCase.verifyEmpty(g(map, "LP", "R1"));
            testCase.verifyEqual(g(delay, "EP", "H"), ["H" "LC"]);
            testCase.verifyEqual(g(delay, "EP", "LP"), "EP");
            testCase.verifyEqual(g(delay, "LC", "BPC"), "LC");
            testCase.verifyEmpty(g(delay, "LC", "LPC"));
            testCase.verifyEmpty(g(delay, "LC", ""));
        end

        function moveToTakesTheValuesOfTwoParameters(testCase)
            m = testCase.model(CurveTest.Bt);
            [st, ~] = testCase.studio(m);
            pp = st.Plane;
            pp.moveTo(["b1" "b2"], [0.25 -0.5], [0.1; 0.2]);
            testCase.verifyEqual(pp.Params(1:2), [0.25; -0.5]);
            testCase.verifyError(@() pp.moveTo(["b1" "b2"], 1, [0; 0]), "phasecont:app:badValue");
            testCase.verifyError(@() pp.moveTo(["b1" "zz"], [1 2], [0; 0]), "phasecont:app:unknownParameter");
        end

        function lpCurveFromTheLpLabelOfTheBtModel(testCase)
            m = testCase.model(CurveTest.Bt);
            [st, r] = testCase.studio(m);
            eq = phasecont.equilibrium(m, [-1 0], Params = struct(b1 = -1, b2 = 0.5, s = 1));
            r.setSeed(eq);
            r.setFree("b1");
            r.setBounds([-1 1]);
            testCase.runIt(r);
            ep = r.Branches{1};
            k = testCase.special(r, 1, "LP");
            r.pickSpecial(1, k);
            testCase.verifyEqual(r.Seed.Label, "LP");
            testCase.verifyEqual(r.Type, "LP");
            testCase.verifyEqual(r.Offered, "LP");
            testCase.verifyEqual(r.Free, "b1");
            % A curve needs its second parameter, which has no default.
            testCase.verifyError(@() r.start(), "phasecont:app:badOption");
            r.setFree2("b2");
            r.setDirection(-1);
            r.setBounds([-0.5 1]);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 2);
            lp = ep.points("LP");
            ref = phasecont.continuation(m, lp(1), Type = "LP", Free = ["b1" "b2"], ...
                Direction = -1, Bounds = [-0.5 1]);
            testCase.sameBranch(r.Branches{2}, ref);
            testCase.sameBranch(r.Branches{2}, phasecont.continuation(r.LastCall{:}));
            bt = r.Branches{2}.points("BT");
            testCase.assertSize(bt, [1 1]);
            testCase.verifyEqual(bt.U, [0; 0], AbsTol = 1e-8);
            testCase.verifyEqual(bt.Data.coefficient, 1, AbsTol = 1e-8);
            testCase.verifyEqual(bt.Data.coefficient2, 1, AbsTol = 1e-8);
            % The diagram shows the curve in the (b1, b2) plane with BT.
            testCase.verifyEqual(r.View, "b1|b2");
            testCase.verifyEqual(r.views(), ["branches" "b1|b2"]);
            testCase.verifyCurveDrawn(st, r.Branches{2});
            testCase.verifyTrue(any(testCase.diagramLabels(st) == "BT"));
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-diagram-view").Value), "b1|b2");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-diagram-view").Enable), "on");
            % The codim-2 point starts nothing; the plane moves to it.
            kb = testCase.special(r, 2, "BT");
            seed = r.Seed;
            r.pickSpecial(2, kb);
            testCase.verifyEqual(r.Seed, seed);
            testCase.verifySubstring(st.Status, "no run starts from it");
            testCase.verifyEqual(st.Plane.Params(1:2), [0; 0], AbsTol = 1e-8);
            % The view box switches between the two views.
            r.setView("branches");
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-diagram-stable"));
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-diagram-curve"));
            testCase.verifyError(@() r.setView("b2|s"), "phasecont:app:badOption");
            r.setView("b1|b2");
            testCase.verifyCurveDrawn(st, r.Branches{2});
        end


        function seedRingFollowsTheViewOfTheBtModel(testCase)
            m = testCase.model(CurveTest.Bt);
            [st, r] = testCase.studio(m);
            eq = phasecont.equilibrium(m, [-1 0], Params = struct(b1 = -1, b2 = 0.5, s = 1));
            r.setSeed(eq);
            r.setFree("b1");
            r.setBounds([-1 1]);
            testCase.runIt(r);
            k = testCase.special(r, 1, "LP");
            sp = r.Branches{1}.Specials(k);
            r.pickSpecial(1, k);
            r.setFree2("b2");
            r.setDirection(-1);
            r.setBounds([-0.5 1]);
            testCase.runIt(r);
            names = string(m.Parameters(:).');
            ib1 = find(names == "b1", 1);
            ib2 = find(names == "b2", 1);
            % In the plane the ring is at the seed's (b1, b2), not at (b1, x).
            r.setView("b1|b2");
            ring = findobj(st.Figure, "Tag", "pc-diagram-seed");
            testCase.assertNumElements(ring, 1);
            testCase.verifyEqual([ring.XData ring.YData], reshape(sp.P([ib1 ib2]), 1, 2), AbsTol = 1e-12);
            testCase.verifyGreaterThan(abs(ring.YData - sp.U(1)), 1e-3);
            % Back in the branch view it is at the seed's point of that view.
            r.setView("branches");
            ring = findobj(st.Figure, "Tag", "pc-diagram-seed");
            testCase.assertNumElements(ring, 1);
            testCase.verifyEqual(ring.XData, sp.P(ib1), AbsTol = 1e-12);
        end
        function hopfCurveFromTheHLabelOfTheBrusselator(testCase)
            m = testCase.model(CurveTest.Brusselator);
            [~, r] = testCase.studio(m);
            eq = phasecont.equilibrium(m, [1 1.2], Params = struct(a = 1, b = 1.2));
            r.setSeed(eq);
            r.setFree("b");
            r.setBounds([0.5 4]);
            testCase.runIt(r);
            k = testCase.special(r, 1, "H");
            r.pickSpecial(1, k);
            testCase.verifyEqual(r.Offered, ["LC" "H"]);
            testCase.verifyEqual(r.Type, "LC");
            r.setType("H");
            r.setFree("a");
            r.setFree2("b");
            r.setBounds([1.5 5]);
            testCase.runIt(r);
            h = r.Branches{1}.points("H");
            ref = phasecont.continuation(m, h(1), Type = "H", Free = ["a" "b"], Bounds = [1.5 5]);
            testCase.sameBranch(r.Branches{2}, ref);
            br = r.Branches{2};
            testCase.verifyEqual(br.Alpha(:, 2), 1 + br.Alpha(:, 1).^2, AbsTol = 1e-8);
            testCase.verifyEqual(br.Codim2Labels, ["GH" "BT" "ZH" "HH"]);
        end

        function lpcCurveFromTheLpcLabelOfTheBautinModel(testCase)
            m = testCase.model(CycleCurveTest.Bautin);
            [st, r] = testCase.studio(m);
            r.setSeed(phasecont.equilibrium(m, [0 0]));
            r.setFree("b1");
            r.setBounds([-1 1]);
            testCase.runIt(r);
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            testCase.verifyEqual(r.Type, "LC");
            r.setMesh(40, 4);
            r.setBounds([-0.3 0.1]);
            r.setSteps(400);
            testCase.runIt(r);
            lc = r.Branches{2};
            testCase.verifyEqual(lc.Type, "LC");
            r.pickSpecial(2, testCase.special(r, 2, "LPC"));
            testCase.verifyEqual(r.Offered, "LPC");
            testCase.verifyEqual(r.Type, "LPC");
            r.setFree2("b2");
            r.setBounds([0.5 1.5]);
            r.setSteps([]);
            r.setMore("Hmax = 0.05, MaxNewton = 15");
            testCase.runIt(r);
            lpc = lc.points("LPC");
            ref = phasecont.continuation(m, lpc, Type = "LPC", Free = ["b1" "b2"], ...
                Bounds = [0.5 1.5], Hmax = 0.05, MaxNewton = 15);
            testCase.sameBranch(r.Branches{3}, ref);
            c = r.Branches{3};
            testCase.verifyEqual(c.Stop, "Bounds");
            testCase.verifyLessThan(max(abs(c.Alpha(:, 1) + c.Alpha(:, 2).^2/4)), 1e-8);
            testCase.verifyEqual(r.View, "b1|b2");
            testCase.verifyCurveDrawn(st, c);
        end

        function nsCurveFromTheNsLabelOfACycleBranch(testCase)
            % A Hopf normal form in (x, y) with the circle r^2 = al of period
            % 2 pi and a (z1, z2) block that turns at rate w2 + e r^2 and
            % grows at rate be + c r^2 (the model of
            % crates/pc-engine/tests/models/ns4.ode, written out here). On
            % the cycle the multipliers are 1, exp(-4 pi al) and
            % exp(2 pi (be + c al)) exp(+-i 2 pi (w2 + e al)), so the NS
            % curve is be = -c al.
            text = "par al=0.2,be=-0.15,c=0.5,w2=0.2,e=0.5" + newline + ...
                "r2=x^2+y^2" + newline + "g=be+c*r2" + newline + "w=w2+e*r2" + newline + ...
                "x'=al*x-y-x*r2" + newline + "y'=x+al*y-y*r2" + newline + ...
                "z1'=g*z1-w*z2" + newline + "z2'=w*z1+g*z2" + newline + ...
                "init x=0.4472135954999579,y=0,z1=0,z2=0" + newline + "done" + newline;
            m = testCase.model(text);
            [~, r] = testCase.studio(m);
            r.setSeed(phasecont.equilibrium(m, [0 0 0 0], Params = struct(al = -0.2, ...
                be = -0.15, c = 0.5, w2 = 0.2, e = 0.5)));
            r.setFree("al");
            r.setBounds([-0.2 0.5]);
            testCase.runIt(r);
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            r.setMesh(40, 4);
            r.setBounds([-0.1 0.5]);
            testCase.runIt(r);
            lc = r.Branches{2};
            r.pickSpecial(2, testCase.special(r, 2, "NS"));
            testCase.verifyEqual(r.Offered, "NS");
            testCase.verifyEqual(r.Type, "NS");
            ns = lc.points("NS");
            testCase.verifyEqual(ns.P(1), 0.3, AbsTol = 1e-3);
            r.setFree("be");
            r.setFree2("al");
            r.setBounds([0.1 0.5]);
            testCase.runIt(r);
            ref = phasecont.continuation(m, ns, Type = "NS", Free = ["be" "al"], ...
                Bounds = [0.1 0.5], Direction = 1);
            testCase.sameBranch(r.Branches{3}, ref);
            c = r.Branches{3};
            testCase.verifyEqual(c.Type, "NS");
            testCase.verifyEqual(c.Alpha(:, 1), -0.5 * c.Alpha(:, 2), AbsTol = 1e-6);
        end

        function pdCurveFromThePdLabelOfTheRosslerSystem(testCase)
            m = testCase.model(CycleCurveTest.Rossler);
            [~, r] = testCase.studio(m);
            eq = phasecont.equilibrium(m, [0 -0.08 0.08], ...
                Params = struct(a = 0.01, b = 0.2, c = 2.5));
            r.setSeed(eq);
            r.setFree("a");
            r.setBounds([0 0.4]);
            testCase.runIt(r);
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            r.setMesh(40, 4);
            r.setBounds([0.02 0.4]);
            r.setSteps(400);
            testCase.runIt(r);
            lc = r.Branches{2};
            r.pickSpecial(2, testCase.special(r, 2, "PD"));
            testCase.verifyEqual(r.Offered, ["PD" "LC"]);
            testCase.verifyEqual(r.Type, "PD");
            flip = lc.points("PD");
            a = 0.25;
            a0 = flip.P(1);
            r.setFree("c");
            r.setFree2("a");
            r.setBounds(sort([a, 2*a0 - a]));
            r.setDirection(sign(a - a0));
            r.setSteps([]);
            r.setMore("MaxNewton = 15, Hmax = 0.05");
            testCase.runIt(r);
            ref = phasecont.continuation(m, flip, Type = "PD", Free = ["c" "a"], ...
                Bounds = sort([a, 2*a0 - a]), Direction = sign(a - a0), ...
                MaxNewton = 15, Hmax = 0.05);
            testCase.sameBranch(r.Branches{3}, ref);
            testCase.verifyEqual(r.Branches{3}.Alpha(end, 1), 2.2814357594, AbsTol = 1e-6);
        end

        function homCurveFromAPointOfACycleBranch(testCase)
            m = testCase.model(HomCurveTest.BT);
            [~, r] = testCase.studio(m);
            r.setSeed(phasecont.equilibrium(m, [0.0113 0]));
            r.setFree("b1");
            r.setBounds([-0.01 0.01]);
            r.setDirection(-1);
            testCase.runIt(r);
            r.pickSpecial(1, testCase.special(r, 1, "H"));
            r.setMesh(80, 4);
            r.setBounds([-0.01 0.01]);
            r.setDirection(1);
            r.setSteps(1700);
            r.setMore("Hmax = 0.05, MaxNewton = 15");
            testCase.runIt(r, 900);
            lc = r.Branches{2};
            i = find(lc.Period > 100, 1);
            testCase.assertNotEmpty(i, "the LC branch never passed period 100");
            r.pickPoint(2, i);
            testCase.verifyEqual(r.Offered, "HOM");
            testCase.verifyEqual(r.Type, "HOM");
            testCase.verifyEqual(string(findobj(r.Studio.Figure, "Tag", "pc-run-index").Value), string(i));
            r.setFree2("b2");
            r.setBounds([-0.1 -0.05]);
            r.setSteps([]);
            r.setMore("Hmax = 0.01, MaxNewton = 15");
            testCase.runIt(r, 900);
            ref = phasecont.continuation(m, lc, Type = "HOM", Index = i, ...
                Free = ["b1" "b2"], Bounds = [-0.1 -0.05], Hmax = 0.01, MaxNewton = 15);
            testCase.sameBranch(r.Branches{3}, ref);
            testCase.verifyEqual(r.Branches{3}.Alpha(1, 1), -0.0023714546120554, AbsTol = 1e-8);
            testCase.verifyEqual(r.Branches{3}.Type, "HOM");
        end

        function aHomRunNeedsAPointOfACycleBranch(testCase)
            m = testCase.model(HomCurveTest.BT);
            [~, r] = testCase.studio(m);
            r.setType("HOM");
            r.setFree2("b2");
            testCase.verifyError(@() r.start(), "phasecont:app:noSeed");
        end

        function switchAtABpRepeatsTheRunOfTheBranch(testCase)
            m = testCase.model(ContinuationTest.Lorenz);
            [st, r] = testCase.studio(m);
            eq = phasecont.equilibrium(m, [0 0 0], Params = struct(s = 10, r = 0.5, b = 8/3));
            r.setSeed(eq);
            r.setFree("r");
            r.setBounds([0 30]);
            r.setSteps(1000);
            r.setMore("Hmax = 0.5");
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 1);
            r.pickSpecial(1, testCase.special(r, 1, "BP"));
            testCase.verifyEqual(r.Offered, "EP");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-switch").Value), "BP1");
            testCase.verifySubstring(st.Status, "switches at BP1");
            testCase.verifySubstring(string(findobj(st.Figure, "Tag", "pc-run-seed").Text), "switch at BP1");
            testCase.runIt(r);
            brs = phasecont.continuation(m, eq, Free = "r", Direction = 1, Hmax = 0.5, ...
                MaxSteps = 1000, Bounds = [0 30], Switch = "BP1");
            testCase.assertNumElements(r.Branches, 3);
            testCase.sameBranch([r.Branches{2} r.Branches{3}], brs);
            testCase.verifyNumElements(r.BranchCalls, 3);
            % A different seed forgets the switch.
            r.setSeed(eq);
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-switch").Value), "");
        end

        function mapLpPdAndEpTypesOnTheHenonMap(testCase)
            b = 0.3;
            m = testCase.model(MapCurveTest.Henon);
            [~, r] = testCase.studio(m);
            testCase.verifyEqual(string(findobj(r.Studio.Figure, "Tag", "pc-run-type").Items), ...
                ["EP" "LP" "PD" "NS"]);
            x = (-(1 - b) + sqrt((1 - b)^2 + 0.8)) / 0.4;
            eq = phasecont.equilibrium(m, [x b*x] + 0.01, Params = struct(a = 0.2, b = b));
            r.setSeed(eq);
            r.setFree("a");
            r.setBounds([-1 0.5]);
            r.setSteps(1000);
            r.setMore("Hmax = 0.05");
            testCase.runIt(r);
            r.setBounds([]);
            r.setDirection(-1);
            r.setSteps(100);
            testCase.runIt(r);
            testCase.assertNumElements(r.Branches, 2);
            up = r.Branches{1};
            down = r.Branches{2};
            lp = down.points("LP");
            pd = up.points("PD");
            testCase.assertSize(lp, [1 1]);
            testCase.assertSize(pd, [1 1]);
            % The LP point offers the LP curve.
            r.pickSpecial(2, testCase.special(r, 2, "LP"));
            testCase.verifyEqual(r.Offered, "LP");
            r.setFree2("b");
            r.setDirection(1);
            r.setBounds([0.1 0.6]);
            r.setSteps([]);
            r.setMore("");
            testCase.runIt(r);
            ref = phasecont.continuation(m, lp, Type = "LP", Free = ["a" "b"], Bounds = [0.1 0.6]);
            testCase.sameBranch(r.Branches{3}, ref);
            testCase.verifyEqual(r.Branches{3}.Alpha(:, 1), -(1 - r.Branches{3}.Alpha(:, 2)).^2/4, AbsTol = 1e-8);
            % The PD point offers the PD curve and the branch of period 2.
            r.pickSpecial(1, testCase.special(r, 1, "PD"));
            testCase.verifyEqual(r.Offered, ["PD" "EP"]);
            testCase.verifyEqual(r.Type, "PD");
            testCase.verifyEqual(r.Free, "a");
            testCase.runIt(r);
            ref = phasecont.continuation(m, pd, Type = "PD", Free = ["a" "b"], Bounds = [0.1 0.6]);
            testCase.sameBranch(r.Branches{4}, ref);
            testCase.verifyEqual(r.Branches{4}.Alpha(:, 1), 3*(1 - r.Branches{4}.Alpha(:, 2)).^2/4, AbsTol = 1e-8);
            testCase.verifyEqual(r.views(), ["branches" "a|b"]);
            r.setType("EP");
            r.setBounds([0.2 1.2]);
            r.setDirection(1);
            r.setMore("Hmax = 0.05");
            r.setSteps(1000);
            testCase.runIt(r);
            ref = phasecont.continuation(m, pd, Free = "a", Direction = 1, Bounds = [0.2 1.2], ...
                Hmax = 0.05, MaxSteps = 1000);
            testCase.sameBranch(r.Branches{5}, ref);
            testCase.verifyEqual(r.Branches{5}.Iterate, 2);
        end

        function nsCurveOfTheAutoHenonMap(testCase)
            m = testCase.model(MapCurveTest.HenonAuto);
            [~, r] = testCase.studio(m);
            y = (-1.5 + sqrt(1.5^2 + 4*0.69)) / 2;
            r.setSeed(phasecont.equilibrium(m, [y y] + 0.01));
            r.setFree("b");
            r.setBounds([0 1.5]);
            r.setSteps(1000);
            r.setMore("Hmax = 0.05");
            testCase.runIt(r);
            r.pickSpecial(1, testCase.special(r, 1, "NS"));
            testCase.verifyEqual(r.Offered, "NS");
            ns = r.Branches{1}.points("NS");
            r.setFree2("a");
            r.setBounds([-0.5 2.5]);
            r.setSteps([]);
            r.setMore("");
            testCase.runIt(r);
            ref = phasecont.continuation(m, ns, Type = "NS", Free = ["b" "a"], Bounds = [-0.5 2.5]);
            testCase.sameBranch(r.Branches{2}, ref);
            testCase.verifyEqual(r.Branches{2}.Alpha(:, 1), ones(size(r.Branches{2}.Alpha, 1), 1), AbsTol = 1e-8);
            testCase.verifyEqual(r.View, "b|a");
        end

        function aDelayHopfCurveFromAStateWithRoots(testCase)
            m = testCase.model(DelayBranchTest.Coupled);
            [st, r] = testCase.studio(m);
            testCase.verifyEqual(r.Offered, ["EP" "H" "LC"]);
            for p = ["a" "b" "c" "d"]
                st.Plane.setParameter(p, struct(a = 1.46, b = 0.8, c = 1, d = 0.1).(p));
            end
            r.setState([0.001 0.001]);
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-seed").Text), "the State below");
            r.setType("H");
            r.setFree("a");
            r.setFree2("b");
            r.setBounds([0.5 1.4]);
            r.setMore("Omega = 1.54, Hmax = 0.05, TolX = 1e-12, TolF = 1e-12, MaxNewton = 20");
            testCase.runIt(r);
            ref = phasecont.continuation(m, [0.001 0.001], Type = "H", Free = ["a" "b"], ...
                Params = struct(a = 1.46, b = 0.8, c = 1, d = 0.1), Omega = 1.54, ...
                Bounds = [0.5 1.4], Hmax = 0.05, Direction = 1, TolX = 1e-12, TolF = 1e-12, ...
                MaxNewton = 20);
            testCase.sameBranch(r.Branches{1}, ref);
            testCase.verifyEqual(r.View, "a|b");
        end

        function aDelayEquilibriumBranchNeedsBothRootsFields(testCase)
            m = testCase.model(DelayBranchTest.Coupled);
            [~, r] = testCase.studio(m);
            r.setState([0.001 0.001]);
            r.setFree("a");
            r.setRoots(30, []);
            testCase.verifyError(@() r.options(), "phasecont:app:badOption");
            r.setRoots(30, -0.5);
            args = r.options();
            k = find(string(args(1:2:end)) == "Roots");
            testCase.assertNotEmpty(k);
            testCase.verifyEqual(args{2*k}, struct(N = 30, ReMin = -0.5));
            % Without Roots the engine's own message reaches the status line.
            r.setRoots([]);
            args = r.options();
            testCase.verifyEmpty(find(string(args(1:2:end)) == "Roots", 1));
        end

        function aDelayCycleSwitchedAtABpc(testCase)
            m = testCase.model(DelayBranchTest.Oscz);
            [st, r] = testCase.studio(m);
            st.Plane.setParameter("mu", 0.3);
            st.Plane.setParameter("tau", DelayBranchTest.OscTauH);
            st.Plane.setParameter("m0", DelayBranchTest.OsczM0);
            r.setState([0 0]);
            r.setType("LC");
            r.setFree("tau");
            r.setBounds([1 pi/2]);
            r.setSteps(400);
            r.setMesh(20, 4);
            r.setMore(sprintf("Omega = %.17g, Eps = 0.05, MaxNewton = 30, Hmax = 0.05, Detect = BPC", ...
                DelayBranchTest.OscOmegaH));
            testCase.runIt(r);
            plain = phasecont.continuation(m, [0 0], Type = "LC", Free = "tau", ...
                Params = struct(mu = 0.3, tau = DelayBranchTest.OscTauH, m0 = DelayBranchTest.OsczM0), ...
                Omega = DelayBranchTest.OscOmegaH, NTST = 20, NCOL = 4, Eps = 0.05, ...
                MaxNewton = 30, Hmax = 0.05, MaxSteps = 400, Direction = 1, ...
                Bounds = [1 pi/2], Detect = "BPC");
            testCase.sameBranch(r.Branches{1}, plain);
            k = testCase.special(r, 1, "BPC");
            r.pickSpecial(1, k);
            testCase.verifyEqual(r.Offered, "LC");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-switch").Value), "BPC1");
            testCase.verifySubstring(st.Status, "SwitchDirection");
            % The switch has no default direction: the engine says so.
            testCase.verifyError(@() r.start(), "phasecont:model:badOption");
            r.setMore("SwitchDirection = 1");
            testCase.runIt(r);
            brs = phasecont.continuation(m, [0 0], Type = "LC", Free = "tau", ...
                Params = struct(mu = 0.3, tau = DelayBranchTest.OscTauH, m0 = DelayBranchTest.OsczM0), ...
                Omega = DelayBranchTest.OscOmegaH, NTST = 20, NCOL = 4, Eps = 0.05, ...
                MaxNewton = 30, Hmax = 0.05, MaxSteps = 400, Direction = 1, ...
                Bounds = [1 pi/2], Detect = "BPC", Switch = "BPC1", SwitchDirection = 1);
            testCase.assertNumElements(r.Branches, 3);
            testCase.sameBranch([r.Branches{2} r.Branches{3}], brs);
        end

        function aSeedThatDoesNotFitTheTypeIsRefused(testCase)
            m = testCase.model(CurveTest.Brusselator);
            [~, r] = testCase.studio(m);
            eq = phasecont.equilibrium(m, [1 1.2], Params = struct(a = 1, b = 1.2));
            r.setSeed(eq);
            for type = ["LP" "H" "LPC" "PD" "NS" "LC"]
                r.setType(type);
                r.setFree2("b");
                testCase.verifyError(@() r.start(), "phasecont:app:badSeed", type);
            end
            testCase.verifyError(@() r.setType("XX"), "phasecont:app:badOption");
            r.setFree2("");
            r.setType("EP");
            testCase.verifyEqual(r.Offered, ["EP" "LC" "LP" "H" "LPC" "PD" "NS" "HOM"]);
        end

        function aStateIsNumbers(testCase)
            f = @phasecont.app.RunPanel.parseState;
            testCase.verifyEqual(f("0.1 0.2"), [0.1 0.2]);
            testCase.verifyEqual(f("[0.1, 0.2]"), [0.1 0.2]);
            testCase.verifyEqual(f("1;2;3"), [1 2 3]);
            testCase.verifyError(@() f("a b"), "phasecont:app:badOption");
            testCase.verifyError(@() f(""), "phasecont:app:badOption");
            testCase.verifyError(@() f("1 x"), "phasecont:app:badOption");
            t = @phasecont.app.RunPanel.numText;
            testCase.verifyEqual(str2double(t(pi/2)), pi/2);
            testCase.verifyEqual(t(0.5), '0.5');
        end

        function mergePairsReplacesAndAdds(testCase)
            f = @phasecont.app.RunPanel.mergePairs;
            a = f({"Free", "r", "Switch", "BP1"}, {"switch", "BP2", "SwitchDirection", 1});
            testCase.verifyEqual(a, {"Free", "r", "Switch", "BP2", "SwitchDirection", 1});
        end
    end
end
