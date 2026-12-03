classdef StrogatzProofSampleTest < matlab.unittest.TestCase
    % STROGATZPROOFSAMPLETEST The general proofs on random members of each figure's family.
    %   Each test draws from RandStream("twister", Seed = k), where k is
    %   the row number 1 to 15, so every run draws the same 230 sets. On a
    %   Newton row (rows 1, 2, 3, 9 and 10) a solve that fails with
    %   phasecont:engine:numeric is counted as not converged. On the other
    %   rows that error fails the test, and any other engine error fails
    %   the test on every row. Draws refused by the row's reject test are
    %   counted as rejected. Each row needs at least one converged draw
    %   (ruling 17) and prints one figproof-sample-time line. A Newton draw that
    %   does not converge prints one figproof-sample-unconverged line with its
    %   context, and every draw must be counted exactly once. A failure
    %   names the theorem, the model, the seed, the draw and the drawn
    %   values. A failure at book tolerance is recorded and never loosened
    %   (ruling 21).

    properties
        HasEngine (1,1) logical = false
    end

    methods (Static)
        function rows = readRows(name)
            % The rows of books/strogatz/NAME as a cell array of structs.
            root = fileparts(fileparts(mfilename("fullpath")));
            rows = jsondecode(fileread(fullfile(root, "books", "strogatz", name)));
            if isstruct(rows)
                rows = num2cell(rows);
            end
        end
    end

    methods (TestClassSetup)
        function setup(testCase)
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.HasEngine = isfile(fullfile(f.Bin, "pckern." + mexext));
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "books", "strogatz", "figures")));
        end
    end

    methods (Test)
        function fig_2_2_6(testCase)
            % Row 1, T1: one root of x - cos x from x0 in [-1, 2.5].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("cosine_flow.ode");
            v0 = manifestValues("2.2.6");
            rs = RandStream("twister", Seed = 1);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                x0 = -1 + 3.5*rand(rs);
                v = v0; v.x0 = x0;
                inst = figproof.inst.fig_2_2_6(v);
                ctx = context(testCase, "T1", "cosine_flow.ode", 1, j, sprintf("x0 %.17g", x0));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, v.x0), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.equilibrium1d(ctx, inst, pt, Group = "Point");
            end
            finish(testCase, "2.2.6", toc(s), n, draws);
        end

        function fig_5_2_8(testCase)
            % Row 2, T2: the type of the origin for k in [0.1, 10] and c in
            % [-6, 6], away from the three type boundaries.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("damped_oscillator.ode");
            v0 = manifestValues("5.2.8");
            rs = RandStream("twister", Seed = 2);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                k = 10^(-1 + 2*rand(rs));
                c = -6 + 12*rand(rs);
                if abs(c) < 0.05 || abs(c^2 - 4*k) < 0.2*k
                    n(3) = n(3) + 1;
                    continue
                end
                v = v0; v.k = k; v.c0 = c;
                inst = figproof.inst.fig_5_2_8(v);
                ctx = context(testCase, "T2", "damped_oscillator.ode", 2, j, ...
                    sprintf("k %.17g c %.17g", k, c));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, [0; 0], ...
                    Params = struct("k", k, "c", c)), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.linearType(ctx, inst, pt, Group = "Point");
            end
            finish(testCase, "5.2.8", toc(s), n, draws);
        end

        function fig_6_4_7(testCase)
            % Row 3, T3: Newton from a guess within 0.2 of one of the four
            % equilibria, taking them in turn.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("rabbits_sheep.ode");
            v0 = manifestValues("6.4.7");
            rs = RandStream("twister", Seed = 3);
            n = [0 0 0]; tied = false; s = tic;
            E = [0 0; 0 2; 3 0; 1 1];
            draws = 20;
            for j = 1:draws
                i = mod(j - 1, 4) + 1;
                guess = E(i, :).' + 0.4*(rand(rs, 2, 1) - 0.5);
                v = v0;
                inst = figproof.inst.fig_6_4_7(v);
                ctx = context(testCase, "T3", "rabbits_sheep.ode", 3, j, ...
                    sprintf("guess %.17g %.17g", guess(1), guess(2)));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, guess), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.equilibria(ctx, inst, pt, Group = "Point");
            end
            finish(testCase, "6.4.7", toc(s), n, draws);
        end

        function fig_9_3_2(testCase)
            % Row 4, T4: one Lorenz orbit to t = 1 at random parameters
            % and a random start in [-10, 10]^3.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("lorenz.ode");
            v0 = manifestValues("9.3.2");
            rs = RandStream("twister", Seed = 4);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                sigma = 5 + 10*rand(rs);
                r = 5 + 30*rand(rs);
                b = 1 + 3*rand(rs);
                x0 = -10 + 20*rand(rs, 3, 1);
                v = v0; v.sigma = sigma; v.r = r; v.b = b; v.x0 = x0; v.tspan = [0; 1];
                inst = figproof.inst.fig_9_3_2(v);
                ctx = context(testCase, "T4", "lorenz.ode", 4, j, ...
                    sprintf("sigma %.17g r %.17g b %.17g x0 %.17g %.17g %.17g", ...
                    sigma, r, b, x0(1), x0(2), x0(3)));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, tr] = engineCall(ctx, @() phasecont.simulate(m, v.x0, v.tspan, ...
                    Params = struct("sigma", sigma, "r", r, "b", b), ...
                    RelTol = v.relTol, AbsTol = v.absTol), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.trajectory(ctx, inst, tr, Group = "Trajectory");
            end
            finish(testCase, "9.3.2", toc(s), n, draws);
        end

        function fig_3_6_2(testCase)
            % Row 5, T5: the two folds of h + r x - x^3 for r in [0.3, 2].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("imperfect.ode");
            v0 = manifestValues("3.6.2");
            rs = RandStream("twister", Seed = 5);
            n = [0 0 0]; tied = false; s = tic;
            draws = 7;
            for j = 1:draws
                r = 0.3 + 1.7*rand(rs);
                v = v0; v.r0 = r; v.h0 = 0; v.x0 = -sqrt(r);
                v.hBounds = [-1; 1]*(2*(r/3)^1.5 + 0.5);
                inst = figproof.inst.fig_3_6_2(v);
                ctx = context(testCase, "T5", "imperfect.ode", 5, j, sprintf("r %.17g", r));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() phasecont.continuation(m, v.x0, ...
                    Params = struct("h", v.h0, "r", v.r0), Free = "h", Bounds = v.hBounds), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.locus(ctx, inst, br, "LP", Group = "Branch");
            end
            finish(testCase, "3.6.2", toc(s), n, draws);
        end

        function fig_8_3_4(testCase)
            % Row 6, T5: the Hopf point of the chemical oscillator for a in
            % [7, 18], with b running from bH/2 to 3 bH/2.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("chemical_oscillator.ode");
            v0 = manifestValues("8.3.4");
            rs = RandStream("twister", Seed = 6);
            n = [0 0 0]; tied = false; s = tic;
            draws = 7;
            for j = 1:draws
                a = 7 + 11*rand(rs);
                bH = 3*a/5 - 25/a;
                v = v0; v.a0 = a; v.x0 = [a/5; 1 + (a/5)^2];
                v.b0 = 0.5*bH; v.bBounds = [0.5; 1.5]*bH;
                inst = figproof.inst.fig_8_3_4(v);
                ctx = context(testCase, "T5", "chemical_oscillator.ode", 6, j, sprintf("a %.17g", a));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() phasecont.continuation(m, v.x0, ...
                    Params = struct("a", v.a0, "b", v.b0), Free = "b", Bounds = v.bBounds), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.locus(ctx, inst, br, "H", Group = "Branch");
            end
            finish(testCase, "8.3.4", toc(s), n, draws);
        end

        function fig_9_5_1(testCase)
            % Row 7, T5: the Hopf point of the Lorenz C+ branch for sigma in
            % [6, 15] and b in [1, 3], with r running from rH - 4 to rH + 4.
            % On these ranges sigma - b - 1 >= 2, so rH is finite and no
            % draw is rejected.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("lorenz.ode");
            v0 = manifestValues("9.5.1");
            rs = RandStream("twister", Seed = 7);
            n = [0 0 0]; tied = false; s = tic;
            draws = 6;
            for j = 1:draws
                sigma = 6 + 9*rand(rs);
                b = 1 + 2*rand(rs);
                rH = sigma*(sigma + b + 3)/(sigma - b - 1);
                v = v0; v.sigma = sigma; v.b = b; v.r0 = rH - 4;
                v.epBounds = [v.r0; rH + 4];
                q = sqrt(b*(v.r0 - 1));
                v.guess = [q; q; v.r0 - 1];
                inst = figproof.inst.fig_9_5_1(v);
                ctx = context(testCase, "T5", "lorenz.ode", 7, j, ...
                    sprintf("sigma %.17g b %.17g", sigma, b));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() lorenzBranch(m, v), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.locus(ctx, inst, br, "H", Group = "Branch");
            end
            finish(testCase, "9.5.1", toc(s), n, draws);
        end

        function fig_8_4_3(testCase)
            % Row 8, T5 and T6: the Hopf point at mu = -c for c in
            % [0.5, 1.5], then five cycle steps from it. A draw converges
            % when every engine call returns and the branch has an H point. With no H
            % point the H count claim of locus has already failed, so no cycle run follows.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("homoclinic.ode");
            v0 = manifestValues("8.4.3");
            rs = RandStream("twister", Seed = 8);
            n = [0 0 0]; tied = false; s = tic;
            draws = 10;
            for j = 1:draws
                c = 0.5 + rand(rs);
                v = v0; v.c = c; v.mu0 = -c - 0.5; v.epBounds = [-c - 0.5; -c + 0.5];
                v.maxSteps = 5;
                inst = figproof.inst.fig_8_4_3(v);
                ctx = context(testCase, "T6", "homoclinic.ode", 8, j, sprintf("c %.17g", c));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() phasecont.continuation(m, v.x0(:), ...
                    Params = struct("mu", v.mu0, "c", v.c), Free = "mu", Bounds = v.epBounds), false);
                if ok
                    figproof.locus(ctx, inst, br, "H", Group = "Branch");
                    hp = br.points("H");
                    ok = ~isempty(hp);
                    if ~ok
                        fprintf("figproof-sample-unconverged %s no H point\n", ctx.Context);
                    end
                    if ok
                        [ok, lc] = engineCall(ctx, @() phasecont.continuation(m, hp(1), ...
                            Type = "LC", Free = "mu", NTST = v.ntst, NCOL = v.ncol, ...
                            Hmax = v.hmax, MaxNewton = v.maxNewton, MaxSteps = v.maxSteps), false);
                        if ok
                            figproof.cycle(ctx, inst, lc, Group = "Cycles");
                        end
                    end
                end
                n = n + [ok, ~ok, 0];
            end
            finish(testCase, "8.4.3", toc(s), n, draws);
        end

        function fig_10_3_4(testCase)
            % Row 9, T7: fixed points of the logistic map. Draws 1 to 14
            % take r in [0.3, 0.9] or (1.1, 2.9], away from the
            % transcritical point r = 1, and start at x* (odd draws) or at
            % 0 (even draws). Draws 15 to 20 take r in [3.1, 3.4] and start
            % next to the upper 2-cycle point, solving F^2(x) = x.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("logistic_map.ode");
            v0 = manifestValues("10.3.4");
            rs = RandStream("twister", Seed = 9);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                if j <= 14
                    r = 0.3 + 2.4*rand(rs);
                    if r > 0.9
                        r = r + 0.2;
                    end
                    if mod(j, 2) == 1
                        guess = 1 - 1/r + 0.01;
                    else
                        guess = 0.01;
                    end
                    k = 1;
                else
                    r = 3.1 + 0.3*rand(rs);
                    guess = (r + 1 + sqrt((r - 3)*(r + 1)))/(2*r) + 0.01;
                    k = 2;
                end
                v = v0; v.r0 = r;
                inst = figproof.inst.fig_10_3_4(v);
                ctx = context(testCase, "T7", "logistic_map.ode", 9, j, ...
                    sprintf("r %.17g guess %.17g k %d", r, guess, k));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, guess, ...
                    Params = struct("r", r), Iterate = k), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                ctx.verifyTrue(pt.Iterate == k, "Iterate " + pt.Iterate + ", expected " + k);
                figproof.map(ctx, inst, pt, "fixed");
            end
            finish(testCase, "10.3.4", toc(s), n, draws);
        end

        function fig_10_1_3(testCase)
            % Row 10, T7: the fixed point of cos x from a guess in [0.2, 1.4].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("cosine_map.ode");
            v0 = manifestValues("10.1.3");
            rs = RandStream("twister", Seed = 10);
            n = [0 0 0]; tied = false; s = tic;
            draws = 10;
            for j = 1:draws
                guess = 0.2 + 1.2*rand(rs);
                v = v0; v.guess = guess;
                inst = figproof.inst.fig_10_1_3(v);
                ctx = context(testCase, "T7", "cosine_map.ode", 10, j, sprintf("guess %.17g", guess));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, v.guess), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.map(ctx, inst, pt, "fixed", Group = "Point");
            end
            finish(testCase, "10.1.3", toc(s), n, draws);
        end

        function fig_12_2_2(testCase)
            % Row 11, T7: one Henon step of a 10-by-10 grid for a in
            % [0.5, 1.5] and b in [0.1, 0.5].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("henon_map.ode");
            v0 = manifestValues("12.2.2");
            rs = RandStream("twister", Seed = 11);
            n = [0 0 0]; tied = false; s = tic;
            draws = 10;
            for j = 1:draws
                a = 0.5 + rand(rs);
                b = 0.1 + 0.4*rand(rs);
                v = v0; v.a = a; v.b = b; v.n = 10; v.steps = 1;
                inst = figproof.inst.fig_12_2_2(v);
                ctx = context(testCase, "T7", "henon_map.ode", 11, j, ...
                    sprintf("a %.17g b %.17g", a, b));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                box = reshape(v.box, 1, []);
                [X, Y] = meshgrid(linspace(box(1), box(2), v.n), linspace(box(3), box(4), v.n));
                X0 = [X(:)'; Y(:)'];
                [ok, res] = engineCall(ctx, @() phasecont.ensemble(m, X0, [v.a; v.b], ...
                    [0 v.steps], Precision = "double", Backend = "cpu"), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.map(ctx, inst, res, "image", Group = "Result");
            end
            finish(testCase, "12.2.2", toc(s), n, draws);
        end

        function fig_2_1_2(testCase)
            % Row 12, T4: one sine-flow orbit from a random x0 in
            % [0.1, 3.0], against its closed form.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("sine_flow.ode");
            v0 = manifestValues("2.1.2");
            rs = RandStream("twister", Seed = 12);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                x0 = 0.1 + 2.9*rand(rs);
                v = v0; v.x0 = x0;
                inst = figproof.inst.fig_2_1_2(v);
                ctx = context(testCase, "T4", "sine_flow.ode", 12, j, ...
                    sprintf("x0 %.17g", x0));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, tr] = engineCall(ctx, @() phasecont.simulate(m, v.x0, v.tspan, ...
                    RelTol = v.relTol, AbsTol = v.absTol, Hmax = v.hmax), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.closedForm(ctx, inst, tr, Group = "Trajectory");
            end
            finish(testCase, "2.1.2", toc(s), n, draws);
        end

        function fig_2_2_5(testCase)
            % Row 13, T4: one RC charging curve at random v0, rr and cc,
            % run for four time constants.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("rc_circuit.ode");
            v0 = manifestValues("2.2.5");
            rs = RandStream("twister", Seed = 13);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                p = [0.5; 0.5; 0.5] + [2.5; 2.5; 1.5].*rand(rs, 3, 1);
                v = v0; v.v0 = p(1); v.rr = p(2); v.cc = p(3);
                v.tspan = [0; 4*p(2)*p(3)];
                inst = figproof.inst.fig_2_2_5(v);
                ctx = context(testCase, "T4", "rc_circuit.ode", 13, j, ...
                    sprintf("v0 %.17g rr %.17g cc %.17g", p(1), p(2), p(3)));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, tr] = engineCall(ctx, @() phasecont.simulate(m, v.q0, v.tspan, ...
                    Params = struct("v0", v.v0, "rr", v.rr, "cc", v.cc), ...
                    RelTol = v.relTol, AbsTol = v.absTol, Hmax = v.hmax), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.closedForm(ctx, inst, tr, Group = "Trajectory");
            end
            finish(testCase, "2.2.5", toc(s), n, draws);
        end

        function fig_2_3_4(testCase)
            % Row 14, T4: the six logistic orbits of the figure at random r
            % and k. A draw with k within 0.1 of a start is rejected, since
            % that orbit barely moves and "monotone" then tests rounding.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("logistic_growth.ode");
            v0 = manifestValues("2.3.4");
            rs = RandStream("twister", Seed = 14);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                r = 0.2 + 2.8*rand(rs);
                k = 5 + 10*rand(rs);
                if min(abs(k - v0.n0)) < 0.1
                    n(3) = n(3) + 1;
                    continue
                end
                v = v0; v.r = r; v.k = k;
                inst = figproof.inst.fig_2_3_4(v);
                ctx = context(testCase, "T4", "logistic_growth.ode", 14, j, ...
                    sprintf("r %.17g k %.17g", r, k));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                trs = cell(1, numel(v.n0));
                ok = true;
                for q = 1:numel(v.n0)
                    [ok, trs{q}] = engineCall(ctx, @() phasecont.simulate(m, v.n0(q), ...
                        v.tspan, Params = struct("r", r, "k", k), RelTol = v.relTol, ...
                        AbsTol = v.absTol, Hmax = v.hmax), false);
                    if ~ok
                        break
                    end
                end
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.closedForm(ctx, inst, trs, Group = "Trajectories");
            end
            finish(testCase, "2.3.4", toc(s), n, draws);
        end

        function fig_4_3_6(testCase)
            % Row 15, T4: one nonuniform-oscillator orbit to t = 20 at
            % random w and a < w. A draw whose turn count T W/(2 pi) lies
            % within 1e-3 of an integer is rejected, since "full turns"
            % then depends on rounding.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("nonuniform_oscillator.ode");
            v0 = manifestValues("4.3.6");
            rs = RandStream("twister", Seed = 15);
            n = [0 0 0]; tied = false; s = tic;
            draws = 20;
            for j = 1:draws
                w = 1 + 0.5*rand(rs);
                a = 0.1 + 0.89*rand(rs);
                tspan = [0; 20];
                turns = tspan(2)*sqrt(w^2 - a^2)/(2*pi);
                if abs(turns - round(turns)) < 1e-3
                    n(3) = n(3) + 1;
                    continue
                end
                v = v0; v.w = w; v.a = a; v.tspan = tspan;
                inst = figproof.inst.fig_4_3_6(v);
                ctx = context(testCase, "T4", "nonuniform_oscillator.ode", 15, j, ...
                    sprintf("w %.17g a %.17g", w, a));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, tr] = engineCall(ctx, @() phasecont.simulate(m, v.theta0, v.tspan, ...
                    Params = struct("w", w, "a", a), RelTol = v.relTol, ...
                    AbsTol = v.absTol, Hmax = v.hmax), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.closedForm(ctx, inst, tr, Group = "Trajectory");
            end
            finish(testCase, "4.3.6", toc(s), n, draws);
        end

        function notSampled(testCase)
            % The figures this class does not sample, each with its reason,
            % and a check that the sampled and skipped figures together are
            % the manifest's figures.
            rows = StrogatzProofSampleTest.readRows("manifest.json");
            figures = sort(string(cellfun(@(r) r.figure, rows, UniformOutput = false)));
            sampled = ["2.2.6" "5.2.8" "6.4.7" "9.3.2" "3.6.2" "8.3.4" "9.5.1" ...
                "8.4.3" "10.3.4" "10.1.3" "12.2.2" "2.1.2" "2.2.5" "2.3.4" "4.3.6"];
            app = "checked at the manifest values only";
            skipped = [ ...
                "3.4.2" "pitchfork: its family is the book's single parameter, already swept by the branch"
                "8.4.3" "homoclinic curve: one oracle solve per point is too slow for the budget"
                "1.1.1" "same model and verifier as 9.3.2"
                "2.1.3" "same model and closed form as 2.1.2"
                "2.8.2" app
                "2.8.3" app
                "5.1.2" app
                "5.1.3" app
                "5.1.4" "the center needs a + d = 0 and a positive determinant"
                "5.3.1" app
                "5.2.2" app
                "5.3.2" app
                "5.1.5" app];
            testCase.verifyEqual(figures, sort(unique([sampled skipped(:, 1).'])).');
            for k = 1:size(skipped, 1)
                fprintf("figproof-sample-skip %s %s\n", skipped(k, 1), skipped(k, 2));
            end
        end
    end
end

function v = manifestValues(fig)
% The values struct of figure FIG in the manifest.
rows = StrogatzProofSampleTest.readRows("manifest.json");
k = find(cellfun(@(r) string(r.figure) == fig, rows), 1);
v = rows{k}.values;
end

function [ok, value] = engineCall(ctx, fn, newton)
% Run FN. A phasecont:engine:numeric error returns OK false. It fails the
% row unless NEWTON is true; on a Newton row it prints one
% figproof-sample-unconverged line with the draw's context. Any other
% error propagates and fails the test.
[ok, value, id] = figproof.internal.countedSolve(fn);
if ~ok && ~newton
    ctx.verifyTrue(false, "engine error " + id);
elseif ~ok
    fprintf("figproof-sample-unconverged %s %s\n", ctx.Context, id);
end
end

function c = context(testCase, T, model, k, j, values)
% A ContextCase that names the theorem, the model, the seed, the draw and
% the drawn values in every failure.
c = figproof.internal.ContextCase(testCase, "StrogatzProofSampleTest " + T + " " + ...
    model + " seed " + k + " draw " + j + ", " + values);
end

function finish(testCase, row, s, n, draws)
% Print the row's time and counts, require every one of the DRAWS draws to
% be counted once, and require one converged draw.
fprintf("figproof-sample-time %s %.1f s, %d converged, %d not converged, %d rejected\n", ...
    row, s, n(1), n(2), n(3));
testCase.verifyEqual(sum(n), draws, row + ": " + sum(n) + " of " + draws + " draws counted");
testCase.verifyTrue(n(1) > 0, row + ": no draw converged (ruling 17)");
end

function b = lorenzBranch(m, v)
% The C+ equilibrium at r0, then its branch in r over V.epBounds.
pt = phasecont.equilibrium(m, v.guess, Params = struct("sigma", v.sigma, "r", v.r0, "b", v.b));
b = phasecont.continuation(m, pt, Free = "r", Bounds = v.epBounds);
end
