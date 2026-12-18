classdef ClassifyTest < matlab.unittest.TestCase
    % Tests Point.classify, Point.Jacobian and Point.Type (SPEC section 8ac,
    % test 3). Every model is written here. The linear models have their
    % equilibrium at the origin, so the Points are built there directly;
    % the map points come from phasecont.equilibrium.

    properties (Constant)
        Hutchinson = "par r=1.3, tau=1" + newline + "init x=0.5" + newline + ...
            "x'=r*x*(1-delay(x,tau))" + newline + "done" + newline
        Timed = "par r=2" + newline + "init x=0.5" + newline + ...
            "x'=r*x*(1-x)+t" + newline + "done" + newline
        Logistic = "par r=2.5" + newline + "init x=0.2" + newline + ...
            "x(t+1)=r*x*(1-x)" + newline + "done" + newline
        Henon = "par a=1.4, b=0.3" + newline + "init x=0, y=0" + newline + ...
            "x(t+1)=1-a*x^2+y" + newline + "y(t+1)=b*x" + newline + ...
            "done" + newline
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

    methods (Access = private)
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
        end

        function m = linear(testCase, rhs, params)
            % A model with x', y', z', w' given by RHS, one line per state.
            if nargin < 3
                params = "";
            end
            states = ["x" "y" "z" "w"];
            text = "";
            if params ~= ""
                text = "par " + params + newline;
            end
            for k = 1:numel(rhs)
                text = text + states(k) + "'=" + rhs(k) + newline;
            end
            m = testCase.model(text + "done" + newline);
        end

        function pt = origin(~, m)
            n = numel(m.Variables);
            pt = phasecont.Point(U = zeros(n, 1), P = m.ParameterValues, ...
                Label = "EP", Model = m);
        end

        function verifyTdExtents(testCase, ax, tbl, isMap, at)
            % The T and D ranges of the reference curves as SPEC section 8ad
            % states them, from the path, the special points, 0 and the
            % triangle.
            sp = findobj(ax, Tag = "pc-special");
            px = zeros(0, 1);
            py = zeros(0, 1);
            for k = 1:numel(sp)
                px = [px; sp(k).XData(:)]; %#ok<AGROW>
                py = [py; sp(k).YData(:)]; %#ok<AGROW>
            end
            tr = [tbl.T; px; 0];
            dr = [tbl.D; py; 0];
            if isMap
                tr = [tr; -2; 2];
                dr = [dr; -1; 1];
            end
            w = max(tr) - min(tr);
            pad = 0.1 * max(w, 1);
            tlo = min(tr) - pad;
            thi = max(tr) + pad;
            tt = linspace(tlo, thi, 201);
            dr = [dr; tt(:).^2/4];
            dpad = 0.1 * max(max(dr) - min(dr), 1);
            dlo = min(dr) - dpad;
            dhi = max(dr) + dpad;
            axs = findobj(ax, Tag = "pc-td-axis");
            testCase.assertSize(axs, [2 1]);
            horiz = axs(arrayfun(@(a) all(a.YData == 0), axs));
            vert = axs(arrayfun(@(a) all(a.XData == 0), axs));
            testCase.assertSize(horiz, [1 1], at);
            testCase.assertSize(vert, [1 1], at);
            testCase.verifyEqual(horiz.XData, [tlo thi], "AbsTol", 1e-12, at);
            testCase.verifyEqual(vert.YData, [dlo dhi], "AbsTol", 1e-12, at);
            par = findobj(ax, Tag = "pc-td-parabola");
            testCase.verifyEqual(par.XData([1 end]), [tlo thi], "AbsTol", 1e-12, at);
            testCase.verifyEqual(par.YData, par.XData.^2/4, "AbsTol", 1e-12, at);
            testCase.verifyTrue(tlo < 0 && thi > 0, at);
        end

        function d = distinctDiagonal(~, rs, n)
            % n real numbers of magnitude 0.1 to 1.1 and random signs, at least
            % 0.1 apart.
            while true
                d = (rand(rs, n, 1) + 0.1) .* sign(randn(rs, n, 1));
                if min(abs(diff(sort(d)))) > 0.1
                    return
                end
            end
        end

        function verifyClass2(testCase, c, type, stable, hyperbolic, counts, borderline)
            testCase.verifyEqual(c.Type, string(type));
            testCase.verifyEqual(c.Stable, stable);
            testCase.verifyEqual(c.Hyperbolic, hyperbolic);
            testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], counts);
            testCase.verifyEqual(c.Borderline, string(borderline));
        end

        function br = henonBranch(testCase)
            % The Henon branch of fixed points in a from a = 0.2 at b = 0.3.
            b = 0.3;
            m = testCase.model(testCase.Henon);
            x = (-(1 - b) + sqrt((1 - b)^2 + 0.8)) / 0.4;
            eq = phasecont.equilibrium(m, [x b*x] + 0.01, ...
                Params = struct(a = 0.2, b = b));
            br = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                Hmax = 0.05, MaxSteps = 1000, Bounds = [-1 0.5]);
        end
    end

    methods (Test)
        function saddle(testCase)
            m = testCase.linear(["x" "-y"]);
            pt = testCase.origin(m);
            c = classify(pt);
            % T = 0 here, so zeroT fires even though D < 0 decides first.
            testCase.verifyClass2(c, "saddle", false, true, [1 1 0], "zeroT");
            testCase.verifyEqual([c.T c.D c.Disc], [0 -1 4]);
            testCase.verifyEmpty(c.Rotation);
            testCase.verifyEqual(c.Jacobian, [1 0; 0 -1]);
            testCase.verifyEqual(pt.Jacobian, [1 0; 0 -1]);
            testCase.verifyEqual(pt.Type, "saddle");
            % The automatic band of a 2D ODE is c = 100 * 2 * eps (SPEC 8ac).
            testCase.verifyEqual(c.Tol, 200*eps);
        end

        function spiralsAndRotation(testCase)
            cases = {
                "-y+a*x", "x+a*y", "-0.1", "stable spiral", true, [2 0 0], "counterclockwise"
                "-y+a*x", "x+a*y", "0.1", "unstable spiral", false, [0 2 0], "counterclockwise"
                "y+a*x", "-x+a*y", "-0.1", "stable spiral", true, [2 0 0], "clockwise"
                "y+a*x", "-x+a*y", "0.1", "unstable spiral", false, [0 2 0], "clockwise"};
            for k = 1:size(cases, 1)
                m = testCase.linear([cases{k, 1} cases{k, 2}], "a=" + cases{k, 3});
                c = classify(testCase.origin(m));
                testCase.verifyClass2(c, cases{k, 4}, cases{k, 5}, true, ...
                    cases{k, 6}, strings(1, 0));
                testCase.verifyEqual(c.Rotation, cases{k, 7});
            end
        end

        function center(testCase)
            m = testCase.linear(["-y" "x"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "center", false(0, 1), false, [0 0 2], "zeroT");
            testCase.verifyEqual(c.Rotation, "counterclockwise");
        end

        function perturbedCenterIsInTheBand(testCase)
            % T = 1e-12 is inside Tol sqrt(D) = 1e-9, and outside Tol 0. (The first
            % call gives Tol = 1e-9 explicitly: the automatic band is 4.4e-14,
            % see defaultPerturbedCenterIsASpiral.) This is the form of the test
            % before 2026-12-18: the trace is one small diagonal entry, with
            % no cancellation, and the band of the trace is c max(|a| + |d|,
            % sqrt(|D|)), see SPEC 8ac.
            m = testCase.linear(["-y+q*x" "x"], "q=1e-12");
            pt = testCase.origin(m);
            c = classify(pt, Tol = 1e-9);
            testCase.verifyClass2(c, "center", false(0, 1), false, [0 0 2], "zeroT");
            c = classify(pt, Tol = 0);
            testCase.verifyClass2(c, "unstable spiral", false, true, [0 2 0], strings(1, 0));
            testCase.verifyEqual(c.Tol, 0);
        end

        function perturbedCancelledCenterIsInTheBand(testCase)
            % J = [1 -3; 3 -1+q], q = 1e-12. The trace 1 + (-1 + q) is a sum that
            % cancels to q, and the bound of that sum is Tol (|a| + |d|) = 2e-9 for
            % Tol = 1e-9, so T is zero within it: a center (Disc = (2 - q)^2 - 36 < 0).
            % Tol = 0 leaves T = q nonzero: an unstable spiral.
            m = testCase.linear(["x-3*y" "3*x-y+q*y"], "q=1e-12");
            pt = testCase.origin(m);
            c = classify(pt, Tol = 1e-9);
            testCase.verifyClass2(c, "center", false(0, 1), false, [0 0 2], "zeroT");
            c = classify(pt, Tol = 0);
            testCase.verifyClass2(c, "unstable spiral", false, true, [0 2 0], strings(1, 0));
            testCase.verifyEqual(c.Tol, 0);
        end

        function starAndDegenerateNode(testCase)
            m = testCase.linear(["-x" "-y"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "stable star", true, true, [2 0 0], "zeroDisc");
            m = testCase.linear(["-x+y" "-y"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "stable degenerate node", true, true, [2 0 0], "zeroDisc");
        end

        function zeroEigenvalue(testCase)
            m = testCase.linear(["x" "0"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "zero eigenvalue", false(0, 1), false, [0 1 1], "zeroD");
            m = testCase.linear(["y" "0"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "zero eigenvalue", false(0, 1), false, [0 0 2], ...
                ["zeroD" "zeroT" "zeroDisc"]);
        end

        function nodes(testCase)
            m = testCase.linear(["-x" "-2*y"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "stable node", true, true, [2 0 0], strings(1, 0));
            m = testCase.linear(["x" "2*y"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "unstable node", false, true, [0 2 0], strings(1, 0));
        end

        function oneDimension(testCase)
            m = testCase.linear("-x");
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "stable", true, true, [1 0 0], strings(1, 0));
            testCase.verifyTrue(isnan(c.T) && isnan(c.D) && isnan(c.Disc));
            m = testCase.linear("x");
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "unstable", false, true, [0 1 0], strings(1, 0));
            m = testCase.linear("0*x");
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "zero eigenvalue", false(0, 1), false, [0 0 1], strings(1, 0));
        end

        function threeDimensions(testCase)
            % Eigenvalues -0.1 +- i and 1.
            m = testCase.linear(["-0.1*x-y" "x-0.1*y" "z"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "saddle-focus (2 stable, 1 unstable)", ...
                false, true, [2 1 0], strings(1, 0));
            m = testCase.linear(["-0.1*x-y" "x-0.1*y" "-z"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "stable focus-node (3 stable, 0 unstable)", ...
                true, true, [3 0 0], strings(1, 0));
            m = testCase.linear(["-x" "-2*y" "3*z"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "saddle (2 stable, 1 unstable)", ...
                false, true, [2 1 0], strings(1, 0));
            m = testCase.linear(["x" "2*y" "3*z"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "unstable node (0 stable, 3 unstable)", ...
                false, true, [0 3 0], strings(1, 0));
            m = testCase.linear(["-y" "x" "-z"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, ...
                "non-hyperbolic (1 stable, 0 unstable, 2 on the imaginary axis)", ...
                false(0, 1), false, [1 0 2], "zeroRe");
            testCase.verifyEmpty(c.Rotation);
        end

        function fourDimensions(testCase)
            m = testCase.linear(["-x" "-2*y" "3*z" "-4*w"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "hyperbolic (3 stable, 1 unstable)", ...
                false, true, [3 1 0], strings(1, 0));
        end

        function logisticMap(testCase)
            m = testCase.model(testCase.Logistic);
            pt = phasecont.equilibrium(m, 0.5);
            c = classify(pt);
            % x = 1 - 1/r with multiplier 2 - r = -0.5.
            testCase.verifyEqual(c.Jacobian, -0.5, AbsTol = 1e-12);
            testCase.verifyClass2(c, "stable (1 inside the unit circle)", ...
                true, true, [1 0 0], strings(1, 0));
            testCase.verifyEmpty(c.Rotation);
            pt = phasecont.equilibrium(m, 0.6, Params = struct(r = 3));
            c = classify(pt);
            testCase.verifyClass2(c, ...
                "non-hyperbolic (0 inside, 0 outside, 1 on the unit circle)", ...
                false(0, 1), false, [0 0 1], "unitCircle");
        end

        function henonMap(testCase)
            m = testCase.model(testCase.Henon);
            a = 1.4;
            b = 0.3;
            x = (-(1 - b) + sqrt((1 - b)^2 + 4*a))/(2*a);
            pt = phasecont.equilibrium(m, [0.6 0.2]);
            testCase.verifyEqual(pt.U, [x; b*x], AbsTol = 1e-10);
            c = classify(pt);
            % Multipliers -a x +- sqrt(a^2 x^2 + b): one inside, one outside.
            testCase.verifyClass2(c, "unstable (1 inside, 1 outside the unit circle)", ...
                false, true, [1 1 0], strings(1, 0));
            testCase.verifyEqual(c.T, -2*a*x, AbsTol = 1e-12);
            testCase.verifyEqual(c.D, -b, AbsTol = 1e-12);
            testCase.verifyEqual(c.Disc, c.T^2 - 4*c.D, AbsTol = 1e-12);
            testCase.verifyEmpty(c.Rotation);
        end

        function logisticPeriodTwo(testCase)
            % At r = 3.2 the 2-cycle has multiplier -r^2 + 2 r + 4 = 0.16.
            m = testCase.model(testCase.Logistic);
            r = 3.2;
            pt = phasecont.equilibrium(m, 0.8, Params = struct(r = r), Iterate = 2);
            testCase.verifyEqual(pt.Iterate, 2);
            x1 = ((r + 1) + sqrt((r + 1)*(r - 3)))/(2*r);
            testCase.verifyEqual(pt.U, x1, AbsTol = 1e-10);
            c = classify(pt);
            testCase.verifyEqual(c.Jacobian, -r^2 + 2*r + 4, AbsTol = 1e-10);
            testCase.verifyClass2(c, "stable (1 inside the unit circle)", ...
                true, true, [1 0 0], strings(1, 0));
        end

        function fallbackEvaluatorAgrees(testCase)
            % model_jacobian runs on every evaluator, so a fallback model
            % gives the same J and Type as the JIT one.
            text = "par k=0.1" + newline + "x'=y" + newline + ...
                "y'=-sin(x)-k*y" + newline + "done" + newline;
            j = testCase.model(text);
            f = phasecont.Model.fromSource(text, Evaluator = "fallback");
            testCase.addTeardown(@() delete(f));
            u = [pi; 0];
            cj = classify(phasecont.Point(U = u, P = j.ParameterValues, Label = "EP", Model = j));
            cf = classify(phasecont.Point(U = u, P = f.ParameterValues, Label = "EP", Model = f));
            testCase.verifyEqual(cf.Jacobian, cj.Jacobian, RelTol = 1e-15, AbsTol = 1e-15);
            testCase.verifyEqual(cf.Type, cj.Type);
            testCase.verifyEqual(cf.Type, "saddle");
        end

        function refusedPointsAreEmpty(testCase)
            m = testCase.linear(["x" "-y"]);
            dm = testCase.model(testCase.Hutchinson);
            tm = testCase.model(testCase.Timed);
            gone = testCase.linear(["x" "-y"]);
            goneP = phasecont.Point(U = [0; 0], Label = "EP", Model = gone);
            delete(gone);
            pts = {
                phasecont.Point(U = [0; 0], Label = "LC", Model = m)
                phasecont.Point(U = [0; 0], Label = "EP")
                phasecont.Point(U = 1, P = dm.ParameterValues, Label = "EP", Model = dm)
                phasecont.Point(U = 0, P = tm.ParameterValues, Label = "EP", Model = tm)
                phasecont.Point(U = [0; 0; 0], Label = "EP", Model = m)
                goneP};
            for k = 1:numel(pts)
                pt = pts{k};
                testCase.verifyEmpty(pt.Jacobian, sprintf("case %d", k));
                testCase.verifyEmpty(pt.Type, sprintf("case %d", k));
                testCase.verifyError(@() classify(pt), "phasecont:point:noJacobian", ...
                    sprintf("case %d", k));
            end
        end

        function badTolIsRefused(testCase)
            pt = testCase.origin(testCase.linear(["x" "-y"]));
            for tol = [-1e-9 1 NaN Inf]
                testCase.verifyError(@() classify(pt, Tol = tol), ...
                    "phasecont:point:badOption", sprintf("Tol %g", tol));
            end
            % Not of class double: refused before it can be converted (SPEC 8ac).
            for tol = {single(1e-9), int32(0)}
                testCase.verifyError(@() classify(pt, Tol = tol{1}), ...
                    "MATLAB:validators:mustBeA", class(tol{1}));
            end
        end

        % The balance and rounding rule of SPEC section 8ac (owner decision
        % 2026-12-17). These call the shared core with an empty TOL, the
        % automatic band c = 100 n eps, on a matrix.

        function balancedRuleTwoDimensions(testCase)
            % Each row: J, type, Stable, Hyperbolic, [NStable NUnstable NCenter],
            % T, D, Disc, Borderline. T, D and Disc are derived by hand.
            e = eps;
            cases = {
                % A1: T = 1 - 1 = 0, D = -1 - 0 = -1, Disc = 0 + 4 = 4; zeroT fires at T = 0.
                [1 1; 0 -1], "saddle", false, true, [1 1 0], 0, -1, 4, "zeroT"
                % A3: T = -4, D = 4 - 1 = 3, Disc = 16 - 12 = 4.
                [-2 1; 1 -2], "stable node", true, true, [2 0 0], -4, 3, 4, strings(1, 0)
                % A4: T = -2, D = 1 + 1 = 2, Disc = 4 - 8 = -4.
                [-1 1; -1 -1], "stable spiral", true, true, [2 0 0], -2, 2, -4, strings(1, 0)
                % A5: T = 0, D = 0 + 1 = 1, Disc = -4.
                [0 -1; 1 0], "center", false(0, 1), false, [0 0 2], 0, 1, -4, "zeroT"
                % A6: T = -4, D = 4, Disc = 16 - 16 = 0, J - (T/2) I = 0.
                [-2 0; 0 -2], "stable star", true, true, [2 0 0], -4, 4, 0, "zeroDisc"
                % A7: same T, D, Disc as A6; J - (T/2) I = [0 1; 0 0] has norm 1 > c (|a| + |d|) = 4.4e-14 * 4.
                [-2 1; 0 -2], "stable degenerate node", true, true, [2 0 0], -4, 4, 0, "zeroDisc"
                % A8: T = -1, D = 0, Disc = 1. One zero eigenvalue and -1.
                [0 0; 0 -1], "zero eigenvalue", false(0, 1), false, [1 0 1], -1, 0, 1, "zeroD"
                % A8: T = 2, D = 1 - 1 = 0, Disc = 4. Eigenvalues 0 and 2.
                [1 1; 1 1], "zero eigenvalue", false(0, 1), false, [0 1 1], 2, 0, 4, "zeroD"
                % Mislabel 1: D = 1 > c |a d| = 4.4e-14 * 1. T = -(1e6 + 1e-6).
                [-1e6 0; 0 -1e-6], "stable node", true, true, [2 0 0], -(1e6 + 1e-6), 1, ...
                (1e6 - 1e-6)^2, strings(1, 0)
                % Mislabel 2: D = 2e12 > c |a d| = 4.4e-14 * 2e12.
                [-1e12 0; 0 -2], "stable node", true, true, [2 0 0], -(1e12 + 2), 2e12, ...
                (1e12 - 2)^2, strings(1, 0)
                % Mislabel 3: balance scales the off-diagonals to about 0.3 each,
                % T = 0, D = 0 + 1e4 * 0.9e-5 = 0.09 > c |b c| = 4.4e-14 * 0.09, Disc = -0.36.
                [0 1e4; -0.9e-5 0], "center", false(0, 1), false, [0 0 2], 0, 0.09, -0.36, "zeroT"
                % Mislabel 4: T = 2e5, D = 1e10, Disc = 4e10 - 4e10 = 0, and
                % ||J - (T/2) I||_F = 1 > c (|a| + |d|) = 4.4e-14 * 2e5.
                [1e5 1; 0 1e5], "unstable degenerate node", false, true, [0 2 0], 2e5, 1e10, 0, "zeroDisc"
                % Stiff triangular: T = -(1e6 + 1e-6), D = 1.
                [-1e6 1; 0 -1e-6], "stable node", true, true, [2 0 0], -(1e6 + 1e-6), 1, ...
                (1e6 - 1e-6)^2, strings(1, 0)
                % Near zero by rounding only: D = (1)(1 + eps) - 1 = eps <= c (|a d| + |b c|) = 4.4e-14 * 2 = 8.9e-14.
                [1 1; 1 1 + e], "zero eigenvalue", false(0, 1), false, [0 1 1], 2 + e, e, 4, "zeroD"
                % A true star with rounding noise: T = -4, D = 4, Disc = 0 in doubles
                % and ||J - (T/2) I||_F = 1e-17 <= c (|a| + |d|) = 4.4e-14 * 4.
                [-2 1e-17; 0 -2], "stable star", true, true, [2 0 0], -4, 4, 0, "zeroDisc"
                };
            for k = 1:size(cases, 1)
                at = sprintf("case %d", k);
                c = phasecont.internal.classifyJacobian(cases{k, 1}, false, []);
                testCase.verifyClass2(c, cases{k, 2}, cases{k, 3}, cases{k, 4}, ...
                    cases{k, 5}, cases{k, 9});
                testCase.verifyEqual([c.T c.D c.Disc], [cases{k, 6:8}], ...
                    "RelTol", 1e-12, "AbsTol", 1e-12, at);
                testCase.verifyEqual(c.Tol, 200*eps, at);
                testCase.verifyEqual(c.Jacobian, cases{k, 1}, at);
            end
        end

        function pointNearZeroByScaleOnlyIsASaddle(testCase)
            % [0 1; 1e-17 0] has eigenvalues +-3.2e-9. Balancing makes both
            % off-diagonals 3.2e-9 (to a power of 2), so b c is about 1e-17 and
            % |D| = 1e-17 is not within its bound c (|a d| + |b c|) = 4.4e-14 *
            % 1e-17: a saddle, with T = 0 so zeroT fires. (Without balancing it
            % was a zero eigenvalue.)
            c = phasecont.internal.classifyJacobian([0 1; 1e-17 0], false, []);
            testCase.verifyClass2(c, "saddle", false, true, [1 1 0], "zeroT");
            testCase.verifyEqual(c.D, -1e-17, RelTol = 1e-12);
        end

        function explicitTolOverridesTheAutomaticBand(testCase)
            % Tol replaces c. [1 1; 1 1+1e-10] has D = 1e-10 and the bound of D is
            % Tol (|a d| + |b c|) = 2e-9 for Tol = 1e-9: a zero eigenvalue (the other
            % one is T = 2, so counts [0 1 1]). With the default c = 200 eps the
            % bound is 8.9e-16 and it is an unstable node.
            J = [1 1; 1 1 + 1e-10];
            c = phasecont.internal.classifyJacobian(J, false, 1e-9);
            testCase.verifyClass2(c, "zero eigenvalue", false(0, 1), false, ...
                [0 1 1], "zeroD");
            testCase.verifyEqual(c.Tol, 1e-9);
            c = phasecont.internal.classifyJacobian(J, false, []);
            testCase.verifyClass2(c, "unstable node", false, true, [0 2 0], strings(1, 0));
            % A stiff diagonal matrix has no cancellation in D, so Tol does not
            % make it a zero eigenvalue (the 1e-9 band of the norm did, before).
            c = phasecont.internal.classifyJacobian(diag([-1e6 -1e-6]), false, 1e-9);
            testCase.verifyClass2(c, "stable node", true, true, [2 0 0], strings(1, 0));
        end

        function oneDimensionIsScaleFree(testCase)
            % |J| <= c |J| only for J == 0, so a tiny rate is a rate.
            c = phasecont.internal.classifyJacobian(1e-20, false, []);
            testCase.verifyClass2(c, "unstable", false, true, [0 1 0], strings(1, 0));
            c = phasecont.internal.classifyJacobian(-1e-300, false, []);
            testCase.verifyClass2(c, "stable", true, true, [1 0 0], strings(1, 0));
            c = phasecont.internal.classifyJacobian(0, false, []);
            testCase.verifyClass2(c, "zero eigenvalue", false(0, 1), false, [0 0 1], strings(1, 0));
            % A Tol below 1 does not change that.
            c = phasecont.internal.classifyJacobian(1e-20, false, 0.5);
            testCase.verifyEqual(c.Type, "unstable");
        end

        function balancedRuleThreeDimensions(testCase)
            % A9: the block [-1 -2; 2 -1] has eigenvalues -1 +- 2i, and 3 is
            % the third. 2 stable, 1 unstable, a complex pair.
            J = [-1 -2 0; 2 -1 0; 0 0 3];
            c = phasecont.internal.classifyJacobian(J, false, []);
            testCase.verifyClass2(c, "saddle-focus (2 stable, 1 unstable)", ...
                false, true, [2 1 0], strings(1, 0));
            % The same matrix under the cyclic permutation Q (orthogonal, entries
            % 0 and 1) has the same eigenvalues: Q J Q' permutes rows and columns.
            Q = [0 0 1; 1 0 0; 0 1 0];
            c = phasecont.internal.classifyJacobian(Q*J*Q', false, []);
            testCase.verifyClass2(c, "saddle-focus (2 stable, 1 unstable)", ...
                false, true, [2 1 0], strings(1, 0));
            % Stiff spread: eigenvalues -1e12, -1e-4 and -2 are all real and the
            % matrix is diagonal, so each state is a 1 by 1 block. The band of -1e-4
            % is c * 1e-4 = 3e-17 (its own diagonal entry), far below 1e-4, so it is
            % a stable node. (The band c ||B||_F = 0.067 of the norm read it as on
            % the axis; plan A10(ii) expected the stable node.)
            c = phasecont.internal.classifyJacobian(diag([-1e12 -1e-4 -2]), false, []);
            testCase.verifyClass2(c, "stable node (3 stable, 0 unstable)", true, true, ...
                [3 0 0], strings(1, 0));
            testCase.verifyEqual(c.Tol, 300*eps);
        end

        function defectiveJordanBlockIsPerturbedByRounding(testCase)
            % KNOWN LIMIT (SPEC 8ac), pinned as the current behaviour. N is the
            % 3-by-3 nilpotent Jordan block, so the exact eigenvalues are 0, 0, 0.
            % After the rotation Q N Q' the entries carry rounding errors of
            % about 1e-17, and the eigenvalues are the cube roots of that
            % perturbation, about 1e-6: one real root and a pair with real part
            % minus half of it. The matrix is one irreducible block, so the band is
            % c ||B||_F = 3e-13 and all three are far
            % outside it: none counts as on the axis and the zero eigenvalue is
            % missed.
            t = pi/7;
            Qz = [cos(t) -sin(t) 0; sin(t) cos(t) 0; 0 0 1];
            Qx = [1 0 0; 0 cos(t) -sin(t); 0 sin(t) cos(t)];
            Q = Qz*Qx;
            J = Q*[0 1 0; 0 0 1; 0 0 0]*Q';
            c = phasecont.internal.classifyJacobian(J, false, []);
            testCase.verifyEqual(c.NCenter, 0, ...
                "the Jordan block is not counted as on the axis (known limit)");
            testCase.verifyTrue(c.Hyperbolic);
            % The exact triangular block is read correctly, as eig returns its
            % diagonal: the limit comes from the rounding of Q N Q', not from eig.
            c = phasecont.internal.classifyJacobian([0 1 0; 0 0 1; 0 0 0], false, []);
            testCase.verifyEqual(c.NCenter, 3);
        end

        function pointStableAgreesWithClassifyOnAStiffNode(testCase)
            % diag(-1e-12, -1): Point.Stable is all(Re < 0) = true and classify
            % now says stable node, where the 1e-9 band said zero eigenvalue.
            m = testCase.linear(["-1e-12*x" "-y"]);
            pt = phasecont.Point(U = [0; 0], P = m.ParameterValues, Label = "EP", ...
                Model = m, Eigenvalues = [-1e-12; -1]);
            c = classify(pt);
            testCase.verifyClass2(c, "stable node", true, true, [2 0 0], strings(1, 0));
            testCase.verifyEqual(pt.Stable, c.Stable);
            testCase.verifyEqual(c.Tol, 200*eps);
        end

        function defaultPerturbedCenterIsASpiral(testCase)
            % x' = q x - y, y' = x. T = q is outside the band c max(|a| + |d|,
            % sqrt(D)) = 4.4e-14 * 1 for q = 1e-12 (a spiral) and inside it for
            % q = 1e-15 (a center), as before 2026-12-18. (The band c (|a| + |d|)
            % of the trace alone made q = 1e-15 a spiral, and with it every
            % Lotka-Volterra center at a computed equilibrium, whose diagonal
            % entries are residues of about 1e-16.)
            m = testCase.linear(["-y+q*x" "x"], "q=1e-12");
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "unstable spiral", false, true, [0 2 0], strings(1, 0));
            m = testCase.linear(["-y+q*x" "x"], "q=1e-15");
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "center", false(0, 1), false, [0 0 2], "zeroT");
            % Entries that cancel exactly are a center: q = 0.
            m = testCase.linear(["-y" "x"]);
            c = classify(testCase.origin(m));
            testCase.verifyClass2(c, "center", false(0, 1), false, [0 0 2], "zeroT");
        end

        % Own rounding bound per quantity (SPEC section 8ac, owner decision
        % 2026-12-18). D, T and Disc are each tested against the first-order
        % rounding bound of their own formula, so a triangular matrix, which
        % balance cannot rescale, keeps its small eigenvalue.

        function triangularStiffTwoDimensions(testCase)
            % Each row: J, type, Stable, Hyperbolic, counts, T, D, Disc, Borderline.
            % The eigenvalues of a triangular matrix are its diagonal, so the
            % exact classes follow from the diagonal alone.
            cases = {
                % -1 double: T = -2, D = 1, Disc = 0; the entry 1e8 is not 0.
                [-1 1e8; 0 -1], "stable degenerate node", true, true, [2 0 0], -2, 1, 0, "zeroDisc"
                % -1 and -2: T = -3, D = 2, Disc = 1.
                [-1 1e7; 0 -2], "stable node", true, true, [2 0 0], -3, 2, 1, strings(1, 0)
                % 0.5 double, lower triangular: T = 1, D = 0.25, Disc = 0.
                [0.5 0; -5e7 0.5], "unstable degenerate node", false, true, [0 2 0], 1, 0.25, 0, "zeroDisc"
                % -1 and 1: T = 0 (zeroT), D = -1, Disc = 4.
                [-1 1e8; 0 1], "saddle", false, true, [1 1 0], 0, -1, 4, "zeroT"
                [-1 0; 1e8 1], "saddle", false, true, [1 1 0], 0, -1, 4, "zeroT"
                % -2 and -1e-3: T = -2.001, D = 2e-3, Disc = (-2 + 1e-3)^2.
                [-2 1e8; 0 -1e-3], "stable node", true, true, [2 0 0], -2.001, 2e-3, 1.999^2, strings(1, 0)
                [-2 0; 1e8 -1e-3], "stable node", true, true, [2 0 0], -2.001, 2e-3, 1.999^2, strings(1, 0)
                % -1e-7 double with a large coupling: D = 1e-14 = a d, no cancellation.
                [-1e-7 1e8; 0 -1e-7], "stable degenerate node", true, true, [2 0 0], -2e-7, 1e-14, 0, "zeroDisc"
                % An exact zero on the diagonal is still a zero eigenvalue: D = 0.
                [0 1e8; 0 -1], "zero eigenvalue", false(0, 1), false, [1 0 1], -1, 0, 1, "zeroD"
                };
            for k = 1:size(cases, 1)
                at = sprintf("case %d", k);
                c = phasecont.internal.classifyJacobian(cases{k, 1}, false, []);
                testCase.verifyClass2(c, cases{k, 2}, cases{k, 3}, cases{k, 4}, ...
                    cases{k, 5}, cases{k, 9});
                testCase.verifyEqual([c.T c.D c.Disc], [cases{k, 6:8}], ...
                    "RelTol", 1e-12, "AbsTol", 1e-12, at);
            end
        end

        function discriminantIsFormedFromTheDifference(testCase)
            % Disc = (a - d)^2 + 4 b c is exact here: a - d = 1, b c = 0. The
            % form T^2 - 4 D rounds, because T^2 = (2e8 + 1)^2 is above 2^53.
            c = phasecont.internal.classifyJacobian(diag([1e8 + 1, 1e8]), false, []);
            testCase.verifyEqual(c.Disc, 1);
            testCase.verifyEqual(c.Type, "unstable node");
        end

        function noiseOffDiagonalsMakeANodeNotAStar(testCase)
            % [-2 1e-17; 1e-17 -2] has the eigenvalues -2 +- 1e-17, which are
            % distinct: Disc = 4e-34 is not within c * 4e-34 of zero, so it is a
            % node. (A triangular [-2 1e-17; 0 -2] has Disc = 0 and is a star.)
            c = phasecont.internal.classifyJacobian([-2 1e-17; 1e-17 -2], false, []);
            testCase.verifyEqual(c.Type, "stable node");
            c = phasecont.internal.classifyJacobian([-2 1e-17; 0 -2], false, []);
            testCase.verifyEqual(c.Type, "stable star");
        end

        function triangularThreeAndFourDimensions(testCase)
            % The eigenvalues of a block-triangular matrix are those of its
            % diagonal blocks, so the exact classes follow from the blocks.
            % -1, -1e-7 and -2 are far from the axis in the componentwise sense.
            c = phasecont.internal.classifyJacobian([-1 1e8 0; 0 -1e-7 0; 0 0 -2], false, []);
            testCase.verifyClass2(c, "stable node (3 stable, 0 unstable)", true, true, ...
                [3 0 0], strings(1, 0));
            % Block [-1 1; -1 -1] has -1 +- i; the coupling 1e8 is outside it.
            c = phasecont.internal.classifyJacobian([-1 1 1e8; -1 -1 0; 0 0 -2], false, []);
            testCase.verifyClass2(c, "stable focus-node (3 stable, 0 unstable)", true, true, ...
                [3 0 0], strings(1, 0));
            % Block [0 1; -1 0] has +-i and the third eigenvalue is -1.
            c = phasecont.internal.classifyJacobian([0 1 1e8; -1 0 0; 0 0 -1], false, []);
            testCase.verifyClass2(c, ...
                "non-hyperbolic (1 stable, 0 unstable, 2 on the imaginary axis)", ...
                false(0, 1), false, [1 0 2], "zeroRe");
            % An exact zero on the diagonal is on the axis: eigenvalues 0, -1, -2.
            c = phasecont.internal.classifyJacobian([0 1e8 0; 0 -1 0; 0 0 -2], false, []);
            testCase.verifyClass2(c, ...
                "non-hyperbolic (2 stable, 0 unstable, 1 on the imaginary axis)", ...
                false(0, 1), false, [2 0 1], "zeroRe");
            % Four dimensions share the rule: -1, -1e-7, -2, -3.
            c = phasecont.internal.classifyJacobian( ...
                [-1 1e8 0 0; 0 -1e-7 0 0; 0 0 -2 0; 0 0 0 -3], false, []);
            testCase.verifyClass2(c, "hyperbolic (4 stable, 0 unstable)", true, true, ...
                [4 0 0], strings(1, 0));
        end

        function scaledTriangularMatricesKeepTheirLabel(testCase)
            % Seeded random triangular and block triangular matrices with a
            % coupling of 10^k, k from -8 to 8. The eigenvalues of a triangular
            % matrix are its diagonal and those of a block triangular matrix are
            % those of its diagonal blocks, so the label follows from the
            % diagonal alone and does not depend on k.
            rs = RandStream("mt19937ar", Seed = 7);
            for k = [-8 -4 0 4 8]
                for r = 1:50
                    at = sprintf("k %d, run %d", k, r);
                    % Two states, upper triangular, a gap of 0.1 or more.
                    d = testCase.distinctDiagonal(rs, 2);
                    c = phasecont.internal.classifyJacobian( ...
                        [d(1) randn(rs)*10^k; 0 d(2)], false, []);
                    if all(d < 0)
                        want = "stable node";
                    elseif all(d > 0)
                        want = "unstable node";
                    else
                        want = "saddle";
                    end
                    testCase.verifyEqual(c.Type, want, at);
                    % Three states, upper triangular.
                    d = testCase.distinctDiagonal(rs, 3);
                    J = triu(randn(rs, 3)*10^k, 1) + diag(d);
                    c = phasecont.internal.classifyJacobian(J, false, []);
                    ns = nnz(d < 0);
                    if ns == 3
                        want = "stable node";
                    elseif ns == 0
                        want = "unstable node";
                    else
                        want = "saddle";
                    end
                    want = sprintf("%s (%d stable, %d unstable)", want, ns, 3 - ns);
                    testCase.verifyEqual(c.Type, want, at);
                    % Block triangular: a focus block -a +- i w, a real rate rho
                    % and a coupling of size 10^k from the third state.
                    a = rand(rs) + 0.1;
                    w = rand(rs) + 0.5;
                    rho = (rand(rs) + 0.1)*sign(randn(rs));
                    J = [-a -w randn(rs)*10^k; w -a 0; 0 0 rho];
                    c = phasecont.internal.classifyJacobian(J, false, []);
                    if rho < 0
                        want = "stable focus-node (3 stable, 0 unstable)";
                    else
                        want = "saddle-focus (2 stable, 1 unstable)";
                    end
                    testCase.verifyEqual(c.Type, want, at);
                end
            end
        end

        % Residues and structural zeros (SPEC section 8ac, change of 2026-12-18,
        % second part). Each case here was classified correctly before
        % 2026-12-18 and was lost when the bands became bounds of cancellation.

        function lotkaVolterraCentersAtAComputedEquilibrium(testCase)
            % x' = x (p - q y), y' = y (r x - s) has the center (s/r, p/q). Newton
            % rounds the point, so a diagonal entry p - q y or r x - s of J is
            % often a residue of 1e-17 to 1e-16 that does not cancel the other
            % one, while the terms it comes from are of size 1. The band of the
            % trace must not be c (|a| + |d|) = 1e-29. On the first eight sets the
            % residue is nonzero at the point Newton returns (checked 2026-12-18);
            % every one is a center, alone and with a decoupled third state
            % z' = -z (then two eigenvalues on the axis and one stable).
            sets = [1.7 0.238 0.772 0.121; 0.091 1.195 0.873 2.02; ...
                0.441 1.679 1.671 1.229; 0.654 0.323 0.685 1.408; ...
                1.282 1.227 1.26 0.76; 0.731 0.64 0.775 1.668; ...
                1.961 1.658 1.362 0.465; 0.754 1.448 0.971 1.519];
            for k = 1:size(sets, 1)
                P = sets(k, :);
                at = sprintf("set %d", k);
                head = sprintf("par p=%g,q=%g,r=%g,s=%g\n", P);
                x0 = [P(4)/P(3)*1.05; P(1)/P(2)*0.95];
                m = testCase.model(head + "x'=x*(p-q*y)" + newline + ...
                    "y'=y*(r*x-s)" + newline + "done" + newline);
                pt = phasecont.equilibrium(m, x0, Tol = 1e-12);
                c = classify(pt);
                testCase.verifyEqual(c.Type, "center", at);
                testCase.verifyEqual(c.NCenter, 2, at);
                testCase.verifyEqual(c.Borderline, "zeroT", at);
                m = testCase.model(head + "x'=x*(p-q*y)" + newline + ...
                    "y'=y*(r*x-s)" + newline + "z'=-z" + newline + "done" + newline);
                pt = phasecont.equilibrium(m, [x0; 0.1], Tol = 1e-12);
                c = classify(pt);
                testCase.verifyEqual(c.Type, ...
                    "non-hyperbolic (1 stable, 0 unstable, 2 on the imaginary axis)", at);
            end
        end

        function centersWhoseDiagonalIsAResidue(testCase)
            % Two more centers at computed equilibria with a diagonal that is a
            % cancellation inside the model: the expanded form x' = p x - q x y,
            % y' = r x y - s y (the same center, written so that J11 = p - q y and
            % J22 = r x - s come from a sum), and x' = x (a - b y^2),
            % y' = y (c x^2 - d) at (sqrt(d/c), sqrt(a/b)). Each has a diagonal
            % residue at the point Newton returns (about 1e-16; checked 2026-12-18).
            m = testCase.model("par p=0.45,q=0.35,r=0.8,s=0.55" + newline + ...
                "x'=p*x-q*x*y" + newline + "y'=r*x*y-s*y" + newline + "done" + newline);
            pt = phasecont.equilibrium(m, [0.7; 1.3], Tol = 1e-10);
            testCase.verifyEqual(classify(pt).Type, "center");
            m = testCase.model("par a=1.3,b=0.9,c=0.7,d=1.1" + newline + ...
                "x'=x*(a-b*y^2)" + newline + "y'=y*(c*x^2-d)" + newline + "done" + newline);
            pt = phasecont.equilibrium(m, [1.3; 1.2], Tol = 1e-10);
            testCase.verifyEqual(classify(pt).Type, "center");
            pt = phasecont.equilibrium(m, [1.3; 1.2], Tol = 1e-14);
            testCase.verifyEqual(classify(pt).Type, "center");
        end

        function lotkaVolterraNeighboursOfTheRoundedEquilibrium(testCase)
            % The same Jacobians at matrix level: the rounded equilibrium
            % (s/r, p/q) and its one-ulp neighbours in each variable, for the four
            % parameter sets. The trace is rounding residue in every one, and every
            % one is a center. A neighbour of 1 ulp is a relative change of 1e-16
            % of the point, far below c.
            sets = [0.3 0.7 1.1 0.9; 2 3 1.7 0.6; 1 0.1 0.075 1.5; 0.5 0.02 0.01 0.4];
            for k = 1:size(sets, 1)
                p = sets(k, 1);
                q = sets(k, 2);
                r = sets(k, 3);
                s = sets(k, 4);
                for i = -1:1
                    for j = -1:1
                        x = s/r;
                        y = p/q;
                        for u = 1:abs(i)
                            x = x + sign(i)*eps(x);
                        end
                        for u = 1:abs(j)
                            y = y + sign(j)*eps(y);
                        end
                        J = [p - q*y, -q*x; r*y, r*x - s];
                        c = phasecont.internal.classifyJacobian(J, false, []);
                        testCase.verifyEqual(c.Type, "center", ...
                            sprintf("set %d, ulps (%d, %d)", k, i, j));
                    end
                end
            end
        end

        function aTraceOfOneSmallEntryIsACenter(testCase)
            % [1e-15 -1; 1 0] has T = 1e-15 from one diagonal entry: inside
            % c sqrt(D) = 4.4e-14, so a center, and the mirror forms too. 1e-12 is
            % outside it.
            for J = {[1e-15 -1; 1 0], [0 -1; 1 1e-15], [-1e-15 1; -1 0], [1e-15 1e8; -1e-8 0]}
                c = phasecont.internal.classifyJacobian(J{1}, false, []);
                testCase.verifyClass2(c, "center", false(0, 1), false, [0 0 2], "zeroT");
            end
            c = phasecont.internal.classifyJacobian([1e-12 -1; 1 0], false, []);
            testCase.verifyClass2(c, "unstable spiral", false, true, [0 2 0], strings(1, 0));
        end

        function structuralZeroEigenvalueOfASparseMatrix(testCase)
            % [0 a 0; b 0 c; 0 d 0] has the eigenvalues 0 and +-sqrt(ab + cd). The
            % zero eigenvalue is structural and eig returns about 1e-17 for it,
            % so it must read as on the axis: a band that shrinks with the
            % first-order sensitivity of the entries (0 for this eigenvalue)
            % called all of them saddles. The matrix is one irreducible block, so
            % the band is c ||B||_F.
            rs = RandStream("mt19937ar", Seed = 11);
            cases = {[0 1 0; 1 0 1; 0 1 0], [0 1 0; 2 0 3; 0 4 0], ...
                [0 1 0; 69 0 9; 0 8 0], [0 .3 0; .7 0 .2; 0 .5 0]};
            for k = 1:6
                v = 0.1 + 4.9*rand(rs, 1, 4);
                cases{end+1} = [0 v(1) 0; v(2) 0 v(3); 0 v(4) 0]; %#ok<AGROW>
            end
            want = "non-hyperbolic (1 stable, 1 unstable, 1 on the imaginary axis)";
            for k = 1:numel(cases)
                c = phasecont.internal.classifyJacobian(cases{k}, false, []);
                testCase.verifyEqual(c.Type, want, sprintf("case %d", k));
                testCase.verifyEqual(c.Borderline, "zeroRe", sprintf("case %d", k));
            end
            % The path graph on five states: 0, +-1, +-sqrt(3).
            J = diag(ones(4, 1), 1) + diag(ones(4, 1), -1);
            c = phasecont.internal.classifyJacobian(J, false, []);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (2 stable, 2 unstable, 1 on the imaginary axis)");
            % [0 1 0; 69 0 9; 0 -8 0] has 0 and +-i sqrt(3): all three on the axis.
            % (-8 makes ab + cd = 69 - 72 < 0.)
            c = phasecont.internal.classifyJacobian([0 1 0; 69 0 9; 0 -8 0], false, []);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (0 stable, 0 unstable, 3 on the imaginary axis)");
            c = phasecont.internal.classifyJacobian([0 .3 0; -.7 0 .2; 0 -.5 0], false, []);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (0 stable, 0 unstable, 3 on the imaginary axis)");
        end

        function blocksOfAReducibleMatrixAreReadSeparately(testCase)
            % A block triangular matrix has the eigenvalues of its diagonal
            % blocks. The sparse zero eigenvalue of the block [0 1 0; 1 0 1; 0 1 0]
            % is on the axis whatever the coupling 1e8 to the fourth state. The
            % fourth state is a 1 by 1 block and its eigenvalue is exact: -1 and
            % -1e-7 are both off the axis (the band of the norm 1e8 c = 7e-6 read
            % -1e-7 as zero).
            Z = [0 1 0; 1 0 1; 0 1 0];
            J = [Z [1e8; 0; 0]; 0 0 0 -1];
            c = phasecont.internal.classifyJacobian(J, false, []);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (2 stable, 1 unstable, 1 on the imaginary axis)");
            J = [Z [1e8; 0; 0]; 0 0 0 -1e-7];
            c = phasecont.internal.classifyJacobian(J, false, []);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (2 stable, 1 unstable, 1 on the imaginary axis)");
            % A block of size 2 or more keeps the norm band of the whole matrix
            % (SPEC 8ac, known limit (b)): the rate -1e-9 of the focus block
            % [-1e-9 1; -1 -1e-9] is on the axis beside the coupling 1e8, as in the
            % first version. Pinned as the current behavior, not as a goal.
            c = phasecont.internal.classifyJacobian([-1e-9 1 1e8; -1 -1e-9 0; 0 0 -1], false, []);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (1 stable, 0 unstable, 2 on the imaginary axis)");
        end

        % Branch.classify and Branch.tdplot (SPEC section 8ad, tests 1 to 4).

        function spiralBranch(testCase)
            m = testCase.model("par r=-1" + newline + ...
                "x'=r*x-y" + newline + "y'=x+r*y" + newline + "done" + newline);
            br = phasecont.continuation(m, [0 0], Free = "r", Direction = 1, ...
                Bounds = [-1 1], Hmax = 0.05, MaxSteps = 200);
            [tbl, J] = classify(br);
            r = br.Alpha;
            npts = numel(r);
            testCase.assertGreaterThan(npts, 10);
            % The branch covers r from -1 to 1.
            testCase.verifyEqual([min(r) max(r)], [-1 1], AbsTol = 1e-9);
            testCase.verifySize(J, [2 2 npts]);
            testCase.verifyEqual(tbl.Alpha, r);
            testCase.verifyEqual(tbl.T, 2*r, AbsTol = 1e-12);
            testCase.verifyEqual(tbl.D, r.^2 + 1, AbsTol = 1e-12);
            off = ~contains(tbl.Borderline, "zeroT");
            testCase.verifyTrue(all(tbl.Type(off & r < 0) == "stable spiral"));
            testCase.verifyTrue(all(tbl.Type(off & r > 0) == "unstable spiral"));
            testCase.verifyTrue(any(r < 0) && any(r > 0));
            testCase.verifyTrue(all(tbl.Rotation == "counterclockwise"));
            for i = 1:npts
                p = br.P;
                p(br.FreeIndex) = r(i);
                pt = phasecont.Point(U = br.U(i, :).', P = p, Label = "EP", ...
                    Model = m);
                c = classify(pt);
                testCase.verifyEqual(tbl.Type(i), c.Type, sprintf("row %d", i));
                testCase.verifyEqual(J(:, :, i), c.Jacobian, sprintf("row %d", i));
                testCase.verifyEqual(tbl.Borderline(i), strjoin(c.Borderline, " "), ...
                    sprintf("row %d", i));
                testCase.verifyEqual([tbl.NStable(i) tbl.NUnstable(i) tbl.NCenter(i)], ...
                    [c.NStable c.NUnstable c.NCenter], sprintf("row %d", i));
            end
        end

        function saddleNodeBranch(testCase)
            m = testCase.model("par r=1" + newline + ...
                "x'=r-x^2" + newline + "y'=-y" + newline + "done" + newline);
            br = phasecont.continuation(m, [1 0], Free = "r", Direction = -1, ...
                Bounds = [-1 1.5], Hmax = 0.05, MaxSteps = 300);
            tbl = classify(br);
            clear0 = ~contains(tbl.Borderline, "zeroD") & ...
                ~contains(tbl.Borderline, "zeroDisc");
            nodes = clear0 & tbl.D > 0;
            saddles = clear0 & tbl.D < 0;
            testCase.verifyTrue(any(nodes) && any(saddles));
            testCase.verifyTrue(all(tbl.Type(nodes) == "stable node"));
            testCase.verifyTrue(all(tbl.Type(saddles) == "saddle"));
            testCase.verifyTrue(all(tbl.Rotation == ""));
        end

        function logisticBranch(testCase)
            m = testCase.model(testCase.Logistic);
            eq = phasecont.equilibrium(m, 0.6);
            br = phasecont.continuation(m, eq, Free = "r", Direction = 1, ...
                Bounds = [1.5 3.5], Hmax = 0.05, MaxSteps = 200);
            tbl = classify(br);
            below = tbl.Alpha < 2.99;
            above = tbl.Alpha > 3.01;
            testCase.verifyTrue(any(below) && any(above));
            testCase.verifyTrue(all(tbl.Type(below) == "stable (1 inside the unit circle)"));
            testCase.verifyTrue(all(tbl.Type(above) == ...
                "unstable (0 inside, 1 outside the unit circle)"));
            testCase.verifyTrue(all(isnan(tbl.T)));
        end

        function henonBranchTraceAndDeterminant(testCase)
            br = testCase.henonBranch();
            tbl = classify(br);
            ev = br.Eigenvalues;
            testCase.verifyEqual(tbl.T, real(sum(ev, 2)), RelTol = 1e-12, AbsTol = 1e-12);
            testCase.verifyEqual(tbl.D, real(prod(ev, 2)), RelTol = 1e-12, AbsTol = 1e-12);
        end

        function branchesWithNoJacobian(testCase)
            % A cycle branch.
            m = testCase.model("par a=1,b=1.2" + newline + ...
                "x'=a-(b+1)*x+x^2*y" + newline + "y'=b*x-x^2*y" + newline + ...
                "done" + newline);
            eq = phasecont.equilibrium(m, [1 1.2]);
            ep = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 4]);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "b", ...
                NTST = 20, NCOL = 4, Bounds = [1.5 3], MaxSteps = 10);
            testCase.verifyError(@() classify(lc), "phasecont:branch:noJacobian");
            % The same EP branch after its model is deleted.
            testCase.verifyClass(classify(ep), "table");
            delete(m);
            testCase.verifyError(@() classify(ep), "phasecont:branch:noJacobian");
            % A delay model.
            md = testCase.model(testCase.Hutchinson);
            bd = phasecont.continuation(md, 1, Free = "r", ...
                Roots = struct(N = 30, ReMin = -0.5), Bounds = [1.2 2.0], ...
                Direction = 1, Hmax = 0.05);
            testCase.verifyEqual(bd.Type, "EP");
            testCase.verifyError(@() classify(bd), "phasecont:branch:noJacobian");
        end

        function branchBadTolIsRefused(testCase)
            br = testCase.henonBranch();
            for tol = [-1e-9 1 NaN Inf]
                testCase.verifyError(@() classify(br, Tol = tol), ...
                    "phasecont:branch:badOption", sprintf("Tol %g", tol));
            end
            % Not of class double, in classify and in tdplot (SPEC 8ad).
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            for tol = {single(1e-9), int32(0)}
                testCase.verifyError(@() classify(br, Tol = tol{1}), ...
                    "MATLAB:validators:mustBeA", class(tol{1}));
                testCase.verifyError(@() tdplot(br, Tol = tol{1}, Parent = axes(f)), ...
                    "MATLAB:validators:mustBeA", "tdplot " + class(tol{1}));
            end
        end

        function tdplotOfTheSpiralBranch(testCase)
            m = testCase.model("par r=-1" + newline + ...
                "x'=r*x-y" + newline + "y'=x+r*y" + newline + "done" + newline);
            br = phasecont.continuation(m, [0 0], Free = "r", Direction = 1, ...
                Bounds = [-1 1], Hmax = 0.05, MaxSteps = 200);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            h = tdplot(br, Parent = ax);
            tbl = classify(br);
            path = findobj(ax, Tag = "pc-td-path");
            testCase.verifySize(path, [1 1]);
            testCase.verifyEqual([path.XData(:) path.YData(:)], [tbl.T tbl.D]);
            testCase.verifySize(findobj(ax, Tag = "pc-td-parabola"), [1 1]);
            testCase.verifySize(findobj(ax, Tag = "pc-td-axis"), [2 1]);
            testCase.verifyEmpty(findobj(ax, Tag = "pc-td-triangle"));
            testCase.verifyEqual(string(ax.XLabel.String), "T (trace)");
            testCase.verifyEqual(string(ax.YLabel.String), "D (determinant)");
            testCase.verifyTrue(all(isgraphics(h)));
            % The Hopf point at r = 0 sits at (0, 1).
            sp = findobj(ax, Tag = "pc-special");
            testCase.verifyNotEmpty(sp);
            xy = [vertcat(sp.XData) vertcat(sp.YData)];
            testCase.verifyLessThan(min(vecnorm(xy - [0 1], 2, 2)), 1e-6);
        end

        function tdplotOfTheHenonBranch(testCase)
            br = testCase.henonBranch();
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            tdplot(br, Parent = ax);
            tri = findobj(ax, Tag = "pc-td-triangle");
            testCase.verifySize(tri, [1 1]);
            corners = unique([tri.XData(:) tri.YData(:)], "rows");
            testCase.verifyEqual(corners, [-2 1; 0 -1; 2 1]);
        end

        function tdplotRefusesThreeStates(testCase)
            m = testCase.model("par r=-1" + newline + "x'=r*x" + newline + ...
                "y'=-y" + newline + "z'=-z" + newline + "done" + newline);
            br = phasecont.continuation(m, [0 0 0], Free = "r", Direction = 1, ...
                Bounds = [-1 -0.5], Hmax = 0.05, MaxSteps = 20);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            testCase.verifyError(@() tdplot(br, Parent = axes(f)), ...
                "phasecont:branch:badOption");
        end

        % Coverage added 2026-11-24 (SPEC section 8ad).

        function saddleNodeRowsEqualPointClassify(testCase)
            m = testCase.model("par r=1" + newline + ...
                "x'=r-x^2" + newline + "y'=-y" + newline + "done" + newline);
            br = phasecont.continuation(m, [1 0], Free = "r", Direction = -1, ...
                Bounds = [-1 1.5], Hmax = 0.05, MaxSteps = 300);
            tbl = classify(br);
            for i = 1:height(tbl)
                p = br.P;
                p(br.FreeIndex) = br.Alpha(i);
                pt = phasecont.Point(U = br.U(i, :).', P = p, Label = "EP", ...
                    Model = m);
                c = classify(pt);
                at = sprintf("row %d", i);
                testCase.verifyEqual(tbl.Type(i), c.Type, at);
                testCase.verifyEqual(tbl.Borderline(i), strjoin(c.Borderline, " "), at);
                testCase.verifyEqual([tbl.T(i) tbl.D(i) tbl.Disc(i)], ...
                    [c.T c.D c.Disc], at);
                testCase.verifyEqual(tbl.Hyperbolic(i), c.Hyperbolic, at);
            end
        end

        function nonDoubleTolFailsTheArgumentsBlock(testCase)
            m = testCase.model("par r=-1" + newline + ...
                "x'=r*x-y" + newline + "y'=x+r*y" + newline + "done" + newline);
            br = phasecont.continuation(m, [0 0], Free = "r", Direction = 1, ...
                Bounds = [-1 -0.5], Hmax = 0.05, MaxSteps = 20);
            pt = testCase.origin(m);
            bad = {[1e-9 1e-9], 1e-9 + 1i};
            for k = 1:numel(bad)
                for target = {pt, br}
                    id = "";
                    try
                        classify(target{1}, Tol = bad{k});
                    catch e
                        id = string(e.identifier);
                    end
                    testCase.verifyTrue(startsWith(id, "MATLAB:"), ...
                        sprintf("case %d, %s: %s", k, class(target{1}), id));
                end
            end
        end

        function tdplotReferenceCurvesSpanThePath(testCase)
            m = testCase.model("par r=-1" + newline + ...
                "x'=r*x-y" + newline + "y'=x+r*y" + newline + "done" + newline);
            % A T width below 1 (pad 0.1) and one above 1 (pad 10 percent).
            for b = [0.2 1]
                br = phasecont.continuation(m, [0 0], Free = "r", Direction = 1, ...
                    Bounds = [-b b], Hmax = 0.05, MaxSteps = 200);
                f = figure(Visible = "off");
                testCase.addTeardown(@() close(f));
                ax = axes(f);
                tdplot(br, Parent = ax);
                testCase.verifyTdExtents(ax, classify(br), false, sprintf("b %g", b));
            end
        end

        function tdplotReferenceCurvesSpanTheTriangle(testCase)
            br = testCase.henonBranch();
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            tdplot(br, Parent = ax);
            testCase.verifyTdExtents(ax, classify(br), true, "henon");
        end
    end
end
