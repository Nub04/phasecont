classdef EquilibriaTest < matlab.unittest.TestCase
    % Tests phasecont.equilibria (SPEC 8ai-2).

    properties (Constant)
        Bistable = "init x=0.5, y=0.5" + newline + "x'=x-x^3" + newline + ...
            "y'=-y" + newline + "done" + newline
        Logistic = "par r=3.2" + newline + "init x=0.3" + newline + ...
            "x(t+1)=r*x*(1-x)" + newline + "done" + newline
        NoEq = "par a=1" + newline + "init x=0" + newline + ...
            "x'=x^2+a" + newline + "done" + newline
    end

    properties
        Dir
    end

    properties (TestParameter)
        Evaluator = {"jit", "fallback"}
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
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods
        function m = model(testCase, text, ev)
            f = fullfile(testCase.Dir, "m" + string(randi(1e9)) + ".ode");
            fid = fopen(f, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
            m = phasecont.Model(f, Evaluator = ev);
        end

        function verifyGroups(testCase, pts, raw, X0, varargin)
            % Each group's point is phasecont.equilibrium from its first
            % converging start, and every start in a group is close to it.
            testCase.verifyEqual(raw.Converged, raw.Group > 0);
            for g = 1:numel(pts)
                rep = find(raw.Group == g, 1);
                testCase.verifyEqual(find(raw.Converged & raw.Group >= g, 1), rep);
                one = phasecont.equilibrium(pts(g).Model, X0(:, rep), varargin{:});
                testCase.verifyTrue(isequaln(pts(g), one));
                testCase.verifyEqual(pts(g).Label, "EP");
                testCase.verifyEqual(pts(g).Record.Kind, "equilibrium");
                testCase.verifyEqual(pts(g).Record.U0, X0(:, rep));
                testCase.verifyEqual(raw.U(:, rep), one.U);
                testCase.verifyTrue(isequal(raw.Eigenvalues(:, rep), one.Eigenvalues));
            end
            testCase.verifyTrue(all(isnan(raw.U(:, ~raw.Converged)), "all"));
        end
    end

    methods (Test)
        function threeEquilibriaFromTheirClosedForm(testCase, Evaluator)
            % x' = x^3 - x, y' = -y has equilibria (-1, 0), (0, 0) and (1, 0).
            % J = diag(3 x^2 - 1, -1). At x = +-1, 3 x^2 - 1 = 2, so the
            % eigenvalues are 2 and -1 (a saddle: T = 1, D = -2). At x = 0,
            % 3 x^2 - 1 = -1, so both are -1 (J = -I: T = -2, D = 1, Disc = 0, a
            % stable star). Newton from -2 goes to -1 (the first step gives
            % -2 + 6/11 = -1.4545), from 2 to 1, and from 0.3 to 0 (the first
            % step gives -0.074, then 8e-4, then quadratic). The groups are made
            % in start order. Tolerance 1e-9: Newton stops at 1e-10.
            txt = "init x=0.5, y=0.5" + newline + "x'=x^3-x" + newline + ...
                "y'=-y" + newline + "done" + newline;
            m = testCase.model(txt, Evaluator);
            X0 = [-2 0.3 2; 0 0 0];
            [pts, raw] = phasecont.equilibria(m, X0);
            testCase.assertNumElements(pts, 3);
            want = [-1 0 1];
            for g = 1:3
                testCase.verifyEqual(pts(g).U, [want(g); 0], AbsTol = 1e-9);
                ev = sort(real(pts(g).Eigenvalues), "descend");
                if want(g) == 0
                    testCase.verifyEqual(ev, [-1; -1], AbsTol = 1e-9);
                    testCase.verifyEqual(pts(g).Type, "stable star");
                else
                    testCase.verifyEqual(ev, [2; -1], AbsTol = 1e-9);
                    testCase.verifyEqual(pts(g).Type, "saddle");
                end
            end
            testCase.verifyEqual(raw.Group, [1 2 3]);
            testCase.verifyEqual(raw.Converged, true(1, 3));
        end

        function gridOfStartsOnABistableModel(testCase, Evaluator)
            m = testCase.model(testCase.Bistable, Evaluator);
            [X, Y] = meshgrid(linspace(-1.5, 1.5, 5));
            X0 = [X(:)'; Y(:)'];
            [pts, raw] = phasecont.equilibria(m, X0);
            testCase.verifyClass(pts, "phasecont.Point");
            testCase.verifySize(pts, [1 3]);
            testCase.verifyEqual(arrayfun(@(q) q.U(1), pts), [-1 0 1], AbsTol = 1e-12);
            testCase.verifyEqual(arrayfun(@(q) q.U(2), pts), [0 0 0], AbsTol = 1e-12);
            testCase.verifySize(raw.U, [2 25]);
            testCase.verifySize(raw.Eigenvalues, [2 25]);
            testCase.verifySize(raw.Residual, [1 25]);
            testCase.verifyClass(raw.Converged, "logical");
            testCase.verifyTrue(all(raw.Converged));
            testCase.verifyLessThanOrEqual(raw.Residual, 1e-10);
            testCase.verifyGroups(pts, raw, X0);
            testCase.verifyEqual([pts.Stable], [true false true]);
        end

        function cyclePointsOfTheLogisticMap(testCase, Evaluator)
            m = testCase.model(testCase.Logistic, Evaluator);
            X0 = linspace(-0.1, 1.1, 25);
            [pts, raw] = phasecont.equilibria(m, X0, Iterate = 2);
            r = 3.2;
            s = sqrt((r - 3) * (r + 1));
            want = sort([0, 1 - 1/r, (r + 1 - s)/(2*r), (r + 1 + s)/(2*r)]);
            testCase.verifySize(pts, [1 4]);
            testCase.verifyEqual(sort(arrayfun(@(q) q.U, pts)), want, AbsTol = 1e-12);
            testCase.verifyEqual(unique([pts.Iterate]), 2);
            testCase.verifyGroups(pts, raw, X0, Iterate = 2);
        end

        function aBoxWithNoEquilibriumGivesNoPoints(testCase)
            m = testCase.model(testCase.NoEq, "jit");
            [pts, raw] = phasecont.equilibria(m, [-1 0 1]);
            testCase.verifyClass(pts, "phasecont.Point");
            testCase.verifySize(pts, [0 0]);
            testCase.verifyEqual(raw.Converged, false(1, 3));
            testCase.verifyEqual(raw.Group, zeros(1, 3));
            testCase.verifyTrue(all(isnan(raw.U)));
        end

        function zeroStartsGiveNoPoints(testCase)
            m = testCase.model(testCase.Bistable, "jit");
            [pts, raw] = phasecont.equilibria(m, zeros(2, 0));
            testCase.verifySize(pts, [0 0]);
            testCase.verifySize(raw.U, [2 0]);
            testCase.verifySize(raw.Group, [1 0]);
        end

        function theGatewayReturnsEmptyOutputsForZeroStarts(testCase)
            m = testCase.model(testCase.Bistable, "jit");
            [U, E, res, status] = pckern("model_equilibrium_many", m.Id, ...
                zeros(2, 0), zeros(0, 1), '');
            testCase.verifySize(U, [2 0]);
            testCase.verifySize(E, [2 0]);
            testCase.verifySize(res, [1 0]);
            testCase.verifySize(status, [1 0]);
            testCase.verifyClass(status, "int32");
        end

        function badOptionsAreRefused(testCase)
            m = testCase.model(testCase.Bistable, "jit");
            X0 = [0.5; 0.5];
            for mt = {0, -1, Inf, NaN, "a", [1 2], 1i}
                testCase.verifyError(@() phasecont.equilibria(m, X0, MergeTol = mt{1}), ...
                    "phasecont:model:badOption");
            end
            testCase.verifyError(@() phasecont.equilibria(m, [0.5; 0.5; 0.5]), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() phasecont.equilibria(m, [0.5 + 1i; 0.5]), ...
                "MATLAB:validators:mustBeReal");
            testCase.verifyError(@() phasecont.equilibria(m, X0, Iterate = 2), ...
                "phasecont:model:badOption");
        end

        % ---- Window= seeding (SPEC 8ai-2) ----

        function windowGridEqualsTheStartsItBuilds(testCase, Evaluator)
            % Grid = 5 over [-2 2] x [-1 1]: the starts are the ndgrid of
            % linspace(lo, hi, 5) with the first free variable fastest, so
            % the same call with that X0 gives the same points and groups.
            m = testCase.model(testCase.Bistable, Evaluator);
            [A, B] = ndgrid(linspace(-2, 2, 5), linspace(-1, 1, 5));
            X0 = [A(:)'; B(:)'];
            [want, wantRaw] = phasecont.equilibria(m, X0);
            [pts, raw] = phasecont.equilibria(m, Window = [-2 2 -1 1], Grid = 5);
            testCase.verifySize(pts, [1 3]);
            testCase.verifyTrue(isequaln(pts, want));
            testCase.verifyTrue(isequaln(raw, wantRaw));
            testCase.verifyEqual(arrayfun(@(q) q.U(1), pts), [-1 0 1], AbsTol = 1e-12);
        end

        function windowKeepsOnlyThePointsInsideTheBox(testCase, Evaluator)
            m = testCase.model(testCase.Bistable, Evaluator);
            [pts, raw] = phasecont.equilibria(m, Window = [0.5 2 -1 1], Grid = 7);
            testCase.verifySize(pts, [1 1]);
            testCase.verifyEqual(pts.U, [1; 0], AbsTol = 1e-12);
            testCase.verifyTrue(all(raw.Converged));
            testCase.verifyEqual(max(raw.Group), 1);
            testCase.verifyGreaterThan(nnz(raw.Group == 0), 0);
            % A point on the edge of the box is inside.
            pts = phasecont.equilibria(m, Window = [0 1 -1 1], Grid = 5);
            testCase.verifyEqual(sort(arrayfun(@(q) q.U(1), pts)), [0 1], AbsTol = 1e-12);
            % A box without an equilibrium gives no points.
            pts = phasecont.equilibria(m, Window = [3 4 3 4], Grid = 4);
            testCase.verifySize(pts, [0 0]);
        end

        function windowAcceptsAStructAndNamedVariables(testCase)
            m = testCase.model(testCase.Bistable, "jit");
            a = phasecont.equilibria(m, Window = [-2 2 -1 1], Grid = 5);
            b = phasecont.equilibria(m, Window = struct("x", [-2 2], "y", [-1 1]), Grid = 5);
            c = phasecont.equilibria(m, Window = [-2 2; -1 1], Variables = ["x" "y"], Grid = 5);
            d = phasecont.equilibria(m, Window = [-1 1 -2 2], Variables = ["y" "x"], Grid = 5);
            testCase.verifyTrue(isequaln(a, b));
            testCase.verifyTrue(isequaln(a, c));
            testCase.verifyEqual(sort(arrayfun(@(q) q.U(1), d)), [-1 0 1], AbsTol = 1e-12);
        end

        function windowOverOneVariableUsesAtForTheOthers(testCase, Evaluator)
            % y' = y^2 - 1: Newton from y = 3 goes to 1 and from y = -3 to -1.
            txt = "init x=0.5, y=-3" + newline + "x'=x-x^3" + newline + ...
                "y'=y^2-1" + newline + "done" + newline;
            m = testCase.model(txt, Evaluator);
            % Default: the model's initial value of y.
            pts = phasecont.equilibria(m, Window = [-2 2], Grid = 5);
            testCase.verifySize(pts, [1 3]);
            testCase.verifyEqual([pts.U], [-1 0 1; -1 -1 -1], AbsTol = 1e-9);
            pts = phasecont.equilibria(m, Window = [-2 2], Grid = 5, At = [0; 3]);
            testCase.verifyEqual([pts.U], [-1 0 1; 1 1 1], AbsTol = 1e-9);
            % Free variable y with x given.
            pts = phasecont.equilibria(m, Window = [-4 4], Variables = "y", Grid = 5, At = [-1; 0]);
            testCase.verifyEqual(sort(arrayfun(@(q) q.U(2), pts)), [-1 1], AbsTol = 1e-9);
            testCase.verifyEqual(unique(arrayfun(@(q) q.U(1), pts)), -1, AbsTol = 1e-9);
        end

        function aStateWithoutAnInitialValueIsNeverReadAsZero(testCase)
            m = phasecont.Model.fromEquationsOpen(["x' = x - x^3"; "y' = y^2 - 1"], ...
                Init = struct(x = 0.5));
            testCase.addTeardown(@() delete(m));
            % y is free: its entry is not used.
            pts = phasecont.equilibria(m, Window = [-2 2 -2 2], Grid = 5);
            testCase.verifySize(pts, [1 6]);
            % y is fixed and has no value: the error names it.
            fcn = @() phasecont.equilibria(m, Window = [-2 2], Grid = 5);
            testCase.verifyError(fcn, "phasecont:model:missingInit");
            try
                fcn();
            catch err
                testCase.verifySubstring(string(err.message), "for y.");
            end
            pts = phasecont.equilibria(m, Window = [-2 2], Grid = 5, At = [0; 1]);
            testCase.verifyEqual([pts.U], [-1 0 1; 1 1 1], AbsTol = 1e-9);
        end

        function windowOverThreeFreeVariables(testCase, Evaluator)
            txt = "init x=0.5, y=0.5, z=0.5" + newline + "x'=x-x^3" + newline + ...
                "y'=-y" + newline + "z'=z-z^3" + newline + "done" + newline;
            m = testCase.model(txt, Evaluator);
            [pts, raw] = phasecont.equilibria(m, Window = [-2 2; -1 1; -2 2], Grid = 5);
            testCase.verifySize(pts, [1 9]);
            testCase.verifySize(raw.U, [3 125]);
            U = [pts.U];
            testCase.verifyEqual(sort(unique(round(U(1, :)))), [-1 0 1]);
            testCase.verifyEqual(U(2, :), zeros(1, 9), AbsTol = 1e-9);
            % x and z free, y at its given value: the same nine points.
            pts2 = phasecont.equilibria(m, Window = [-2 2 -2 2], Variables = ["x" "z"], ...
                Grid = [5 5], At = [0; 0.7; 0]);
            testCase.verifySize(pts2, [1 9]);
            testCase.verifyEqual([pts2.U], U, AbsTol = 1e-9);
        end

        function windowGridDefaultRule(testCase)
            % 25 per axis for 1 or 2 free variables, 9 for 3, 5 for 4,
            % 4 for 5 or 6, then 3 and 2 so that the starts stay within 4096.
            ns = [1 2 3 4 5 6 7 8 12];
            want = [25 625 729 625 1024 4096 2187 256 4096];
            for j = 1:numel(ns)
                n = ns(j);
                names = "x" + (1:n);
                eqs = strjoin(names + "'=-" + names, newline);
                txt = "init " + strjoin(names + "=0", ",") + newline + eqs + newline + "done" + newline;
                m = testCase.model(txt, "jit");
                w = repmat([-1 1], n, 1);
                [~, raw] = phasecont.equilibria(m, Window = w);
                testCase.verifySize(raw.U, [n want(j)], "n = " + n);
            end
        end

        function windowOnAMap(testCase)
            m = testCase.model(testCase.Logistic, "jit");
            pts = phasecont.equilibria(m, Window = [-0.1 1.1], Grid = 25, Iterate = 2);
            testCase.verifySize(pts, [1 4]);
            testCase.verifyEqual(unique([pts.Iterate]), 2);
        end

        function windowOptionsAreRefused(testCase)
            m = testCase.model(testCase.Bistable, "jit");
            bad = "phasecont:model:badOption";
            testCase.verifyError(@() phasecont.equilibria(m), bad);
            testCase.verifyError(@() phasecont.equilibria(m, [0; 0], Window = [-1 1 -1 1]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [1 -1 -1 1]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [0 0 -1 1]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 Inf -1 1]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1; -1 1; -1 1]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1 1], Variables = ["x" "q"]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1 1], Variables = ["x" "x"]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1 1], Variables = "x"), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = struct("q", [-1 1])), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1 1], At = [0; 0; 0]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1 1], At = [0; NaN]), bad);
            for g = {1, 0, 2.5, [3 3 3], -4, NaN, 2000}
                testCase.verifyError(@() phasecont.equilibria(m, Window = [-1 1 -1 1], Grid = g{1}), bad);
            end
            testCase.verifyError(@() phasecont.equilibria(m, Grid = 5), bad);
            testCase.verifyError(@() phasecont.equilibria(m, [0; 0], Grid = 5), bad);
            testCase.verifyError(@() phasecont.equilibria(m, [0; 0], At = [0; 0]), bad);
            testCase.verifyError(@() phasecont.equilibria(m, [0; 0], Variables = "x"), bad);
        end
    end
end
