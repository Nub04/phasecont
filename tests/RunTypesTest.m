classdef RunTypesTest < matlab.unittest.TestCase
    % Tests phasecont.Run for every Type of phasecont.continuation: an LP, H,
    % LPC, PD, NS and HOM curve, a branch switched at a BP, a map branch and
    % its LP, PD and NS curves, a map branch switched at a PD, and the delay
    % runs (EP with Roots, a Hopf curve, a cycle run and a cycle switched at
    % a BPC). Each result equals the blocking phasecont.continuation with the
    % same arguments, every property bit for bit, and the rows of
    % Run.curve are the columns of Branch.Alpha. The models and the
    % arguments are those of CurveTest, CycleCurveTest, HomCurveTest,
    % MapCurveTest, MapPeriodTest, ContinuationTest and DelayBranchTest, read
    % from their public constants; their expected values are not repeated
    % here, apart from the few that tie the start of a run to its reference.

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

    methods (TestMethodTeardown)
        function clearHook(~)
            phasecont.internal.prepareOnly(false);
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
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
                testCase.verifyEqual(numel(a(k).Specials), numel(b(k).Specials));
                for j = 1:numel(a(k).Specials)
                    sa = a(k).Specials(j);
                    sb = b(k).Specials(j);
                    testCase.verifyEqual(sa.Label, sb.Label);
                    testCase.verifyTrue(isequaln(sa.U, sb.U) && isequaln(sa.P, sb.P) ...
                        && isequaln(sa.Index, sb.Index) && isequaln(sa.Data, sb.Data), ...
                        "special " + j);
                end
                testCase.verifyEqual(a(k).Record.Json, b(k).Record.Json);
            end
        end

        function br = viaRun(testCase, m, start, args, isCurve)
            % The Branch of phasecont.Run.continuation, and the blocking
            % call must equal it. For a curve the rows of curve(r) are the
            % columns of Alpha.
            solo = phasecont.continuation(m, start, args{:});
            r = phasecont.Run.continuation(m, start, args{:});
            testCase.addTeardown(@() delete(r));
            br = r.result();
            testCase.sameBranch(br, solo);
            testCase.verifyEqual(r.State, "done");
            if isCurve
                c = r.curve();
                testCase.verifyEqual(numel(c), numel(br));
                for k = 1:numel(br)
                    testCase.verifyEqual(c(k).X, br(k).Alpha(:, 1));
                    testCase.verifyEqual(c(k).Y, br(k).Alpha(:, 2));
                end
            end
        end

        function [m, lp] = btFold(testCase)
            m = testCase.model(CurveTest.Bt);
            eq = phasecont.equilibrium(m, [-1 0], ...
                Params = struct(b1 = -1, b2 = 0.5, s = 1));
            ep = phasecont.continuation(m, eq, Free = "b1", Bounds = [-1 1]);
            lp = ep.points("LP");
            testCase.assertNotEmpty(lp);
        end

        function [m, lpc] = bautinFold(testCase)
            m = testCase.model(CycleCurveTest.Bautin);
            eq = phasecont.equilibrium(m, [0 0]);
            ep = phasecont.continuation(m, eq, Free = "b1", Bounds = [-1 1]);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "b1", ...
                NTST = 40, NCOL = 4, Bounds = [-0.3 0.1], MaxSteps = 400);
            lpc = lc.points("LPC");
            testCase.assertNumElements(lpc, 1);
        end

        function [m, flip] = rosslerFlip(testCase)
            m = testCase.model(CycleCurveTest.Rossler);
            eq = phasecont.equilibrium(m, [0 -0.08 0.08], ...
                Params = struct(a = 0.01, b = 0.2, c = 2.5));
            ep = phasecont.continuation(m, eq, Free = "a", Bounds = [0 0.4]);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "a", ...
                NTST = 40, NCOL = 4, Bounds = [0.02 0.4], MaxSteps = 400);
            flip = lc.points("PD");
            testCase.assertNumElements(flip, 1);
        end

        function [m, lp, pd] = henonSpecials(testCase)
            b = 0.3;
            m = testCase.model(MapCurveTest.Henon);
            x = (-(1 - b) + sqrt((1 - b)^2 + 0.8)) / 0.4;
            eq = phasecont.equilibrium(m, [x b*x] + 0.01, ...
                Params = struct(a = 0.2, b = b));
            up = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                Hmax = 0.05, MaxSteps = 1000, Bounds = [-1 0.5]);
            down = phasecont.continuation(m, eq, Free = "a", Direction = -1, ...
                Hmax = 0.05, MaxSteps = 100);
            pd = up.points("PD");
            lp = down.points("LP");
            testCase.assertSize(pd, [1 1]);
            testCase.assertSize(lp, [1 1]);
        end

        function start = sandstedeOrbit(~, a, period)
            f = @(~, w) (1 - w.^2) .* (1 - a*w) / 2;
            o = odeset(RelTol = 1e-12, AbsTol = 1e-14);
            ts = linspace(0, period/2, 2001).';
            [~, wp] = ode45(f, ts, 0, o);
            [~, wm] = ode45(f, -ts, 0, o);
            t = [-flipud(ts(2:end)); ts];
            w = [flipud(wm(2:end)); wp];
            x = [1 - w.^2, -w.*(1 - w.^2), zeros(size(w))];
            start = struct(t = t, x = x, p = struct(a = a, b = 1, c = -2));
        end
    end

    methods (Test)
        function lpCurveOfTheBtModel(testCase)
            [m, lp] = testCase.btFold();
            args = {"Type", "LP", "Free", ["b1" "b2"], "Direction", -1, ...
                "Bounds", [-0.5 1]};
            br = testCase.viaRun(m, lp(1), args, true);
            testCase.verifyEqual(br.Type, "LP");
            bt = br.points("BT");
            testCase.assertSize(bt, [1 1]);
            testCase.verifyEqual(bt.Data.coefficient, 1, AbsTol = 1e-8);
            testCase.verifyEqual(bt.Data.coefficient2, 1, AbsTol = 1e-8);
        end

        function hopfCurveOfTheBrusselator(testCase)
            m = testCase.model(CurveTest.Brusselator);
            eq = phasecont.equilibrium(m, [1 1.2], Params = struct(a = 1, b = 1.2));
            ep = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 4]);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            args = {"Type", "H", "Free", ["a" "b"], "Bounds", [1.5 5]};
            br = testCase.viaRun(m, h(1), args, true);
            testCase.verifyEqual(br.Alpha(:, 2), 1 + br.Alpha(:, 1).^2, AbsTol = 1e-8);
        end

        function lpcCurveOfTheBautinModel(testCase)
            [m, lpc] = testCase.bautinFold();
            args = {"Type", "LPC", "Free", ["b1" "b2"], "Bounds", [0.5 1.5], ...
                "Hmax", 0.05, "MaxNewton", 15};
            br = testCase.viaRun(m, lpc, args, true);
            testCase.verifyEqual(br.Stop, "Bounds");
            b2 = br.Alpha(:, 2);
            testCase.verifyLessThan(max(abs(br.Alpha(:, 1) + b2.^2/4)), 1e-8);
        end

        function pdCurveOfTheRosslerSystem(testCase)
            [m, flip] = testCase.rosslerFlip();
            a = 0.25;
            a0 = flip.P(1);
            args = {"Type", "PD", "Free", ["c" "a"], ...
                "Bounds", sort([a, 2*a0 - a]), "Direction", sign(a - a0), ...
                "MaxNewton", 15, "Hmax", 0.05};
            br = testCase.viaRun(m, flip, args, true);
            testCase.verifyEqual(br.Alpha(end, 1), 2.2814357594, AbsTol = 1e-6);
        end

        function homCurveFromAnOrbitStruct(testCase)
            m = testCase.model(HomCurveTest.Sandstede);
            args = {"Type", "HOM", "Free", ["mut" "a"], "NTST", 160, "NCOL", 4, ...
                "Bounds", [-0.26 0.26], "Hmax", 0.05, "MaxNewton", 15};
            br = testCase.viaRun(m, testCase.sandstedeOrbit(-0.25, 20), args, true);
            testCase.verifyEqual(br.Type, "HOM");
            testCase.verifyEqual(br.Stop, "Bounds");
        end

        function aSwitchAtABpGivesTwoBranches(testCase)
            m = testCase.model(ContinuationTest.Lorenz);
            eq = phasecont.equilibrium(m, [0 0 0], ...
                Params = struct(s = 10, r = 0.5, b = 8/3));
            args = {"Free", "r", "Direction", 1, "Hmax", 0.5, "MaxSteps", 1000, ...
                "Bounds", [0 30], "Switch", "BP1"};
            brs = testCase.viaRun(m, eq, args, false);
            testCase.assertSize(brs, [1 2]);
            testCase.verifyEqual(brs(2).Stop, "Bounds");
        end

        function mapLpPdAndNsCurves(testCase)
            [m, lp, pd] = testCase.henonSpecials();
            free = ["a" "b"];
            br = testCase.viaRun(m, lp, {"Type", "LP", "Free", free, "Bounds", [0.1 0.6]}, true);
            testCase.verifyEqual(br.Alpha(:, 1), -(1 - br.Alpha(:, 2)).^2/4, AbsTol = 1e-8);
            br = testCase.viaRun(m, pd, {"Type", "PD", "Free", free, "Bounds", [0.1 0.6]}, true);
            testCase.verifyEqual(br.Alpha(:, 1), 3*(1 - br.Alpha(:, 2)).^2/4, AbsTol = 1e-8);

            mn = testCase.model(MapCurveTest.HenonAuto);
            y = (-1.5 + sqrt(1.5^2 + 4*0.69)) / 2;
            eq = phasecont.equilibrium(mn, [y y] + 0.01);
            ep = phasecont.continuation(mn, eq, Free = "b", Direction = 1, ...
                Hmax = 0.05, MaxSteps = 1000, Bounds = [0 1.5]);
            ns = ep.points("NS");
            testCase.assertSize(ns, [1 1]);
            br = testCase.viaRun(mn, ns, {"Type", "NS", "Free", ["b" "a"], ...
                "Bounds", [-0.5 2.5]}, true);
            testCase.verifyEqual(br.Alpha(:, 1), ones(size(br.Alpha, 1), 1), AbsTol = 1e-8);
        end

        function aMapBranchSwitchedAtAPd(testCase)
            b = 0.3;
            m = testCase.model(MapCurveTest.Henon);
            x = (-(1 - b) + sqrt((1 - b)^2 + 0.8)) / 0.4;
            eq = phasecont.equilibrium(m, [x b*x], Params = struct(a = 0.2, b = b));
            args = {"Free", "a", "Direction", 1, "Hmax", 0.05, "MaxSteps", 1000, ...
                "Bounds", [0.2 1.2], "Switch", "PD1"};
            brs = testCase.viaRun(m, eq, args, false);
            testCase.assertSize(brs, [1 2]);
            testCase.verifyEqual(brs(2).Iterate, 2);
        end

        function aDelayEquilibriumBranchWithRoots(testCase)
            m = testCase.model(DelayBranchTest.Hutch);
            args = {"Free", "r", "Roots", DelayBranchTest.Roots, "Bounds", [1.2 2.0], ...
                "Direction", 1, "Hmax", 0.05};
            br = testCase.viaRun(m, 1, args, false);
            testCase.assertNumElements(br.points("H"), 1);
        end

        function aDelayHopfCurve(testCase)
            m = testCase.model(DelayBranchTest.Coupled);
            args = {"Type", "H", "Free", ["a" "b"], "Params", struct(a = 1.46, ...
                b = 0.8, c = 1, d = 0.1), "Omega", 1.54, "Bounds", [0.5 1.4], ...
                "Hmax", 0.05, "Direction", 1, "TolX", 1e-12, "TolF", 1e-12, ...
                "MaxNewton", 20};
            br = testCase.viaRun(m, [0.001 0.001], args, true);
            testCase.verifyEqual(br.Type, "H");
        end

        function aDelayCycleRunAndItsBpcSwitch(testCase)
            m = testCase.model(DelayBranchTest.Oscz);
            base = {"Type", "LC", "Free", "tau", "Params", struct(mu = 0.3, ...
                tau = DelayBranchTest.OscTauH, m0 = DelayBranchTest.OsczM0), ...
                "Omega", DelayBranchTest.OscOmegaH, "NTST", 20, "NCOL", 4, ...
                "Eps", 0.05, "MaxNewton", 30, "Hmax", 0.05, "MaxSteps", 400, ...
                "Direction", 1, "Bounds", [1 pi/2]};
            plain = testCase.viaRun(m, [0 0], [base, {"Detect", "BPC"}], false);
            testCase.assertNumElements(plain.points("BPC"), 1);
            brs = testCase.viaRun(m, [0 0], [base, {"Detect", "BPC", ...
                "Switch", "BPC1", "SwitchDirection", 1}], false);
            testCase.assertSize(brs, [1 2]);
        end
    end
end
