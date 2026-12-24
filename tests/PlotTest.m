classdef PlotTest < matlab.unittest.TestCase
    % Tests Branch.plot: stability line styles, labeled special points,
    % hold behavior, Var selection, arrays and the end of continuation(Plot=true).

    properties (Constant)
        Lorenz = "par s=10, r=28, b=2.6666666666666665" + newline + ...
            "init x=1,y=1,z=1" + newline + ...
            "x'=s*(y-x)" + newline + ...
            "y'=r*x-y-x*z" + newline + ...
            "z'=x*y-b*z" + newline + "done" + newline
        Fold = "par a=-1" + newline + "x'=a+x^2" + newline + ...
            "init x=1" + newline + "done" + newline
        Bautin = "par b1=-0.25,b2=1,g=0.5" + newline + ...
            "x'=(b1+b2*(x^2+y^2)-(x^2+y^2)^2)*x-(1+g*(x^2+y^2))*y" + newline + ...
            "y'=(1+g*(x^2+y^2))*x+(b1+b2*(x^2+y^2)-(x^2+y^2)^2)*y" + newline + ...
            "init x=0.7,y=0" + newline + "done" + newline
        Rossler = "par a=0.2,b=0.2,c=2.5" + newline + ...
            "x'=-y-z" + newline + "y'=x+a*y" + newline + ...
            "z'=b+z*(x-c)" + newline + "init x=0,y=0,z=0" + newline + ...
            "done" + newline
        Sandstede = "par a=-0.25,b=1,c=-2,mu=0,mut=0,alpha=0,beta=0,gamma=0" + newline + ...
            "x'=a*x+b*y-a*x^2+(mut-alpha*z)*x*(2-3*x)" + newline + ...
            "y'=b*x+a*y-1.5*b*x^2-1.5*a*x*y-2*y*(mut-alpha*z)" + newline + ...
            "z'=c*z+mu*x+gamma*x*z+alpha*beta*(x^2*(1-x)-y^2)" + newline + ...
            "init x=0,y=0,z=0" + newline + "done" + newline
        Hutch = "par r=1.3,tau=1" + newline + ...
            "x'=r*x*(1-delay(x,tau))" + newline + "done" + newline
        Osc = "par mu=0.3, tau=1.3272372818926783" + newline + ...
            "x'=-delay(x,tau)+mu*x*(1-x^2-delay(x,tau)^2)" + newline + ...
            "done" + newline
        OscTauH = 1.3272372818926783
        OscOmegaH = 0.9539392014169457
        Henon = "par a=1.4, b=0.3" + newline + "init x=0, y=0" + newline + ...
            "x(t+1)=1-a*x^2+y" + newline + "y(t+1)=b*x" + newline + ...
            "done" + newline
        HenonAuto = "par a=0.69, b=0.5" + newline + "init x=0.3, y=0.3" + newline + ...
            "x(t+1)=y" + newline + "y(t+1)=a-b*x-y^2" + newline + ...
            "done" + newline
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
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests", "hook-fixtures")));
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

        function br = foldBranch(testCase, ev)
            m = testCase.model(testCase.Fold, ev);
            eq = phasecont.equilibrium(m, -1);
            br = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                MaxSteps = 100, Bounds = [-5 5]);
        end

        function brs = lorenzBranches(testCase, ev)
            m = testCase.model(testCase.Lorenz, ev);
            eq = phasecont.equilibrium(m, [0 0 0], ...
                Params = struct(s = 10, r = 0.5, b = 8/3));
            brs = phasecont.continuation(m, eq, Free = "r", Direction = 1, ...
                Hmax = 0.5, MaxSteps = 1000, Bounds = [0 30], Switch = "BP1");
        end

        function ax = newAxes(testCase)
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig, "force"));
            ax = axes(fig);
        end

        function m = modelFromSource(testCase, text)
            m = phasecont.Model.fromSource(text, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
        end

        function ln = verifyCurveLine(testCase, br, type)
            % The branch plots as one solid "pc-curve" line whose data are
            % the two columns of Alpha, with the free names as axis labels.
            testCase.verifyEqual(br.Type, type);
            testCase.assertSize(br.Alpha, [size(br.Alpha, 1) 2]);
            testCase.assertGreaterThan(size(br.Alpha, 1), 5);
            testCase.assertLessThan(size(br.Alpha, 1), 1000);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            ln = findobj(ax, "Tag", "pc-curve");
            testCase.assertNumElements(ln, 1);
            testCase.verifyEqual(ln.XData(:), br.Alpha(:, 1));
            testCase.verifyEqual(ln.YData(:), br.Alpha(:, 2));
            testCase.verifyEqual(string(ln.LineStyle), "-");
            testCase.verifyEqual(string(ax.XLabel.String), br.Free(1));
            testCase.verifyEqual(string(ax.YLabel.String), br.Free(2));
        end

        function verifyRunsCover(testCase, ax, alpha, y)
            % Every vertex of the stability lines is a row (alpha, y) or the
            % mark of a special point, where solid turns dashed, and
            % every row is on some line. Runs meet at a mark or share a row.
            ln = [findobj(ax, "Tag", "pc-stable"); findobj(ax, "Tag", "pc-unstable")];
            testCase.assertNotEmpty(ln);
            pts = zeros(0, 2);
            for k = 1:numel(ln)
                pts = [pts; ln(k).XData(:) ln(k).YData(:)]; %#ok<AGROW>
            end
            rows = [alpha(:) y(:)];
            marks = zeros(0, 2);
            for m = findobj(ax, "Tag", "pc-special").'
                marks(end+1, :) = [m.XData m.YData]; %#ok<AGROW>
            end
            testCase.verifyTrue(all(ismember(pts, [rows; marks], "rows")));
            testCase.verifyTrue(all(ismember(rows, pts, "rows")));
        end
    end

    methods (Test)
        function test1LineStyles(testCase, Evaluator)
            br = testCase.foldBranch(Evaluator);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            st = findobj(ax, "Tag", "pc-stable");
            un = findobj(ax, "Tag", "pc-unstable");
            testCase.assertNotEmpty(st);
            testCase.assertNotEmpty(un);
            covered = false(numel(br.Alpha), 1);
            for kind = ["stable" "unstable"]
                if kind == "stable"
                    lns = st;
                    style = "-";
                    want = true;
                else
                    lns = un;
                    style = "--";
                    want = false;
                end
                for ln = lns'
                    testCase.verifyEqual(string(ln.LineStyle), style);
                    for j = 1:numel(ln.XData)
                        hit = find(br.Alpha == ln.XData(j) ...
                            & br.U(:, 1) == ln.YData(j));
                        % Where solid turns dashed, a vertex may be the
                        % located special point between two rows.
                        mark = arrayfun(@(s) s.P(br.FreeIndex) == ln.XData(j) ...
                            && s.U(1) == ln.YData(j), br.Specials);
                        testCase.assertTrue(~isempty(hit) || any(mark));
                        % The last point of a run can be shared with the next.
                        if j < numel(ln.XData) && ~isempty(hit)
                            testCase.verifyTrue(any(br.Stable(hit) == want));
                        end
                        covered(hit) = true;
                    end
                end
            end
            testCase.verifyTrue(all(covered));
            colors = vertcat(st.Color, un.Color);
            testCase.verifyEqual(size(unique(colors, "rows"), 1), 1);
        end

        function test2Specials(testCase, Evaluator)
            br = testCase.foldBranch(Evaluator);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            sp = br.Specials;
            testCase.assertNotEmpty(sp);
            mk = flipud(findobj(ax, "Tag", "pc-special"));
            tx = flipud(findobj(ax, "Tag", "pc-label"));
            testCase.assertSize(mk, [numel(sp) 1]);
            testCase.assertSize(tx, [numel(sp) 1]);
            for k = 1:numel(sp)
                testCase.verifyEqual(string(tx(k).String), sp(k).Label);
                testCase.verifyEqual(mk(k).XData, sp(k).P(br.FreeIndex));
                testCase.verifyEqual(mk(k).YData, sp(k).U(1));
            end
        end

        function test3HoldOnIsRespected(testCase)
            br = testCase.foldBranch("jit");
            ax = testCase.newAxes();
            old = line(ax, [0 1], [0 1]);
            hold(ax, "on");
            plot(br, Parent = ax);
            testCase.verifyTrue(isvalid(old));
            testCase.verifyTrue(any(ax.Children == old));

            fig = ancestor(ax, "figure");
            clf(fig);
            plot(br);
            ax2 = gca;
            sentinel = line(ax2, [0 1], [0 1]);
            plot(br);
            testCase.verifyFalse(isvalid(sentinel));
            hold(ax2, "on");
            keep = line(ax2, [0 1], [0 1]);
            plot(br);
            testCase.verifyTrue(isvalid(keep));
        end

        function test4VarSelection(testCase)
            brs = testCase.lorenzBranches("jit");
            br = brs(1);
            for v = {"y", 2}
                ax = testCase.newAxes();
                h = plot(br, Var = v{1}, Parent = ax);
                testCase.verifyNotEmpty(h);
                ln = [findobj(ax, "Tag", "pc-stable"); ...
                    findobj(ax, "Tag", "pc-unstable")];
                y = [];
                for k = 1:numel(ln)
                    y = [y, ln(k).YData]; %#ok<AGROW>
                end
                testCase.verifyEqual(sort(unique(y)), sort(unique(br.U(:, 2)'))); %#ok<TRSRT>
                testCase.verifyEqual(string(ax.YLabel.String), "y");
                testCase.verifyEqual(string(ax.XLabel.String), "r");
            end
            ax = testCase.newAxes();
            testCase.verifyError(@() plot(br, Var = "q", Parent = ax), ...
                "phasecont:model:unknownVariable");
            testCase.verifyError(@() plot(br, Var = 0, Parent = ax), ...
                "phasecont:model:unknownVariable");
            testCase.verifyError(@() plot(br, Var = 4, Parent = ax), ...
                "phasecont:model:unknownVariable");
            bare = phasecont.Branch();
            testCase.verifyError(@() plot(bare, Var = "x", Parent = ax), ...
                "phasecont:model:unknownVariable");
        end

        function test5Array(testCase, Evaluator)
            brs = testCase.lorenzBranches(Evaluator);
            testCase.assertSize(brs, [1 2]);
            ax = testCase.newAxes();
            plot(brs, Parent = ax);
            cols = zeros(0, 3);
            for ln = findobj(ax, "Type", "line")'
                if ismember(string(ln.Tag), ["pc-stable" "pc-unstable"])
                    cols(end+1, :) = ln.Color; %#ok<AGROW>
                end
            end
            testCase.verifyEqual(size(unique(cols, "rows"), 1), 2);
        end

        function test6ContinuationPlotEndsStyled(testCase, Evaluator)
            m = testCase.model(testCase.Fold, Evaluator);
            eq = phasecont.equilibrium(m, -1);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig, "force"));
            br = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                MaxSteps = 100, Bounds = [-5 5], Plot = true);
            ax = gca;
            lines = findobj(ax, "Type", "line");
            tags = string({lines.Tag});
            testCase.verifyTrue(all(ismember(tags, ...
                ["pc-stable" "pc-unstable" "pc-special"])));
            testCase.verifyTrue(any(tags == "pc-stable"));
            testCase.verifyTrue(any(tags == "pc-unstable"));
            testCase.verifyEqual(nnz(tags == "pc-special"), numel(br.Specials));
        end

        function test6bLiveLineKeepsTheFirstColor(testCase, Evaluator)
            % The live line must not use up a color of the color order, so
            % the final plot starts with the first one.
            m = testCase.model(testCase.Fold, Evaluator);
            eq = phasecont.equilibrium(m, -1);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig, "force"));
            phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                MaxSteps = 100, Bounds = [-5 5], Plot = true);
            ax = gca;
            st = findobj(ax, "Tag", "pc-stable");
            testCase.assertNotEmpty(st);
            testCase.verifyEqual(st(1).Color, ax.ColorOrder(1, :));
            testCase.verifyEqual(ax.ColorOrderIndex, 2);
        end

        function test2bSpecialMarkersFollowTheAxesColors(testCase, Evaluator)
            % A dark axes must not get a black marker edge.
            br = testCase.foldBranch(Evaluator);
            ax = testCase.newAxes();
            ax.Color = [0.1 0.1 0.12];
            ax.XColor = [0.9 0.9 0.85];
            plot(br, Parent = ax);
            mk = findobj(ax, "Tag", "pc-special");
            testCase.assertNotEmpty(mk);
            for k = 1:numel(mk)
                testCase.verifyEqual(mk(k).MarkerEdgeColor, ax.XColor);
                testCase.verifyEqual(mk(k).MarkerFaceColor, ax.Color);
            end
        end

        function test6cPlotsAfterTheModelIsDeleted(testCase, Evaluator)
            % A deleted Model leaves the Branch with its numbers; the plot
            % labels the variables u1, u2, ... as for a Branch with no Model.
            m = testCase.model(testCase.Lorenz, Evaluator);
            eq = phasecont.equilibrium(m, [0 0 0], ...
                Params = struct(s = 10, r = 0.5, b = 8/3));
            br = phasecont.continuation(m, eq, Free = "r", Direction = 1, ...
                MaxSteps = 20, Bounds = [0 2]);
            delete(m);
            ax = testCase.newAxes();
            plot(br(1), Var = 2, Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "u2");
            testCase.verifyError(@() plot(br(1), Var = 4, Parent = ax), ...
                "phasecont:model:unknownVariable");
        end

        function test6dClosingTheFigureDoesNotStopTheRun(testCase, Evaluator)
            % The figure is closed while the run polls. The drawing stops,
            % the run finishes and the Branch comes back.
            m = testCase.model(testCase.Fold, Evaluator);
            eq = phasecont.equilibrium(m, -1);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            ref = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                MaxSteps = 100, Bounds = [-5 5]);
            phasecont.internal.pollHook(@(~, ~) delete(fig(isvalid(fig))));
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            br = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                MaxSteps = 100, Bounds = [-5 5], Plot = true);
            testCase.verifyFalse(isvalid(fig));
            testCase.verifyClass(br, "phasecont.Branch");
            testCase.verifyEqual(br.Alpha, ref.Alpha);
        end

        function test7EmptyBranch(testCase)
            ax = testCase.newAxes();
            h = plot(phasecont.Branch(), Parent = ax);
            testCase.verifyEmpty(h);
            testCase.verifyEmpty(ax.Children);
        end

        % One test per branch type (hardening item B1). The reference of a
        % curve is a closed form or a value from a pc-cli run kept in the
        % older tests; the line data must equal the branch columns.

        function plotLpcCurveOfTheBautinModel(testCase)
            m = testCase.modelFromSource(testCase.Bautin);
            eq = phasecont.equilibrium(m, [0 0]);
            ep = phasecont.continuation(m, eq, Free = "b1", Bounds = [-1 1]);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "b1", ...
                NTST = 40, NCOL = 4, Bounds = [-0.3 0.1], MaxSteps = 400);
            lpc = lc.points("LPC");
            testCase.assertNumElements(lpc, 1);
            c = phasecont.continuation(m, lpc, Type = "LPC", Free = ["b1" "b2"], ...
                Bounds = [0.5 1.5], Hmax = 0.05, MaxNewton = 15);
            ln = testCase.verifyCurveLine(c, "LPC");
            % The LPC curve of the Bautin model is b1 = -b2^2/4.
            testCase.verifyLessThan(max(abs(ln.XData(:) + ln.YData(:).^2/4)), 1e-8);
        end

        function plotPdCurveOfTheRosslerSystem(testCase)
            m = testCase.modelFromSource(testCase.Rossler);
            eq = phasecont.equilibrium(m, [0 -0.08 0.08], ...
                Params = struct(a = 0.01, b = 0.2, c = 2.5));
            ep = phasecont.continuation(m, eq, Free = "a", Bounds = [0 0.4]);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "a", ...
                NTST = 40, NCOL = 4, Bounds = [0.02 0.4], MaxSteps = 400);
            flip = lc.points("PD");
            testCase.assertNumElements(flip, 1);
            pd = phasecont.continuation(m, flip, Type = "PD", Free = ["c" "a"], ...
                Bounds = sort([0.25, 2*flip.P(1) - 0.25]), ...
                Direction = sign(0.25 - flip.P(1)), MaxNewton = 15, Hmax = 0.05);
            ln = testCase.verifyCurveLine(pd, "PD");
            % The pc-cli value of the curve at a = 0.25 is c = 2.2814357594.
            testCase.verifyEqual(ln.YData(end), 0.25, AbsTol = 1e-10);
            testCase.verifyEqual(ln.XData(end), 2.2814357594, AbsTol = 1e-6);
        end

        function plotNsCurveOfTheAutoHenonMap(testCase)
            m = testCase.modelFromSource(testCase.HenonAuto);
            y = (-1.5 + sqrt(1.5^2 + 4*0.69)) / 2;
            eq = phasecont.equilibrium(m, [y y] + 0.01);
            br = phasecont.continuation(m, eq, Free = "b", Direction = 1, ...
                Hmax = 0.05, MaxSteps = 1000, Bounds = [0 1.5]);
            ns = br.points("NS");
            testCase.assertNumElements(ns, 1);
            c = phasecont.continuation(m, ns, Type = "NS", Free = ["b" "a"], ...
                Bounds = [-0.5 2.5]);
            ln = testCase.verifyCurveLine(c, "NS");
            % The NS curve of x(t+1) = y, y(t+1) = a - b x - y^2 is b = 1.
            testCase.verifyEqual(ln.XData(:), ones(numel(ln.XData), 1), AbsTol = 1e-8);
        end

        function plotHomCurveOfSandstedesModel(testCase)
            m = testCase.modelFromSource(testCase.Sandstede);
            % The orbit homoclinic to the origin at b = 1, mu = mut = alpha = 0:
            % x = 1 - w^2, y = -w (1 - w^2), w' = (1 - w^2)(1 - a w)/2.
            a = -0.25;
            f = @(~, w) (1 - w.^2) .* (1 - a*w) / 2;
            o = odeset(RelTol = 1e-12, AbsTol = 1e-14);
            ts = linspace(0, 10, 2001).';
            [~, wp] = ode45(f, ts, 0, o);
            [~, wm] = ode45(f, -ts, 0, o);
            t = [-flipud(ts(2:end)); ts];
            w = [flipud(wm(2:end)); wp];
            start = struct(t = t, x = [1 - w.^2, -w.*(1 - w.^2), zeros(size(w))], ...
                p = struct(a = a, b = 1, c = -2));
            hom = phasecont.continuation(m, start, Type = "HOM", ...
                Free = ["mut" "a"], NTST = 160, NCOL = 4, ...
                Bounds = [-0.26 0.26], Hmax = 0.05, MaxNewton = 15);
            ln = testCase.verifyCurveLine(hom, "HOM");
            % Along the curve mut stays at 0 (the model's own symmetry), and
            % a runs to the bound 0.26.
            testCase.verifyLessThan(max(abs(ln.XData)), 1e-6);
            testCase.verifyEqual(abs(ln.YData(end)), 0.26, AbsTol = 1e-8);
        end

        function plotDelayEquilibriumBranch(testCase)
            m = testCase.modelFromSource(testCase.Hutch);
            br = phasecont.continuation(m, 1, Free = "r", ...
                Roots = struct(N = 30, ReMin = -0.5), Bounds = [1.2 2.0], ...
                Direction = 1, Hmax = 0.05);
            testCase.assertEqual(br.Type, "EP");
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            % The equilibrium of x' = r x (1 - x(t-1)) is x = 1 for every r.
            testCase.verifyRunsCover(ax, br.Alpha, br.U(:, 1));
            ln = [findobj(ax, "Tag", "pc-stable"); findobj(ax, "Tag", "pc-unstable")];
            for k = 1:numel(ln)
                testCase.verifyEqual(ln(k).YData, ones(size(ln(k).YData)), AbsTol = 1e-10);
            end
            % The Hopf point is r = pi/2, marked at (pi/2, 1).
            mk = findobj(ax, "Tag", "pc-special");
            tx = findobj(ax, "Tag", "pc-label");
            testCase.assertNumElements(mk, 1);
            testCase.verifyEqual(mk.XData, pi/2, AbsTol = 1e-9);
            testCase.verifyEqual(mk.YData, 1, AbsTol = 1e-10);
            testCase.verifyEqual(string(tx.String), br.Specials.Label);
            testCase.verifyEqual(string(ax.XLabel.String), "r");
            % Stable below the Hopf value and unstable above it. A run ends on
            % the first point of the next run, at most one step (Hmax = 0.05) off.
            st = findobj(ax, "Tag", "pc-stable");
            un = findobj(ax, "Tag", "pc-unstable");
            testCase.assertNotEmpty(st);
            testCase.assertNotEmpty(un);
            testCase.verifyLessThanOrEqual(max([st.XData]), pi/2 + 0.05);
            testCase.verifyGreaterThanOrEqual(min([un.XData]), pi/2 - 0.05);
        end

        function plotDelayCycleBranch(testCase)
            m = testCase.modelFromSource(testCase.Osc);
            br = phasecont.continuation(m, 0, Type = "LC", Free = "tau", ...
                Params = struct(mu = 0.3, tau = testCase.OscTauH), ...
                Omega = testCase.OscOmegaH, NTST = 20, NCOL = 4, Eps = 0.05, ...
                MaxNewton = 30, Hmax = 0.5, MaxSteps = 500, Direction = 1, ...
                Bounds = [1 pi/2]);
            testCase.assertEqual(br.Type, "LC");
            testCase.assertGreaterThan(numel(br.Alpha), 3);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            % One state: the max and the min of the orbit are those of U.
            ln = [findobj(ax, "Tag", "pc-stable"); findobj(ax, "Tag", "pc-unstable")];
            testCase.assertNotEmpty(ln);
            pts = zeros(0, 2);
            for k = 1:numel(ln)
                pts = [pts; ln(k).XData(:) ln(k).YData(:)]; %#ok<AGROW>
            end
            testCase.verifyTrue(all(ismember( ...
                [br.Alpha max(br.U, [], 2)], pts, "rows")));
            testCase.verifyTrue(all(ismember( ...
                [br.Alpha min(br.U, [], 2)], pts, "rows")));
            testCase.verifyTrue(all(ismember(pts, [ ...
                [br.Alpha max(br.U, [], 2)]; [br.Alpha min(br.U, [], 2)]], "rows")));
            % At tau = pi/2 the cycle is x = cos t, with max 1 and min -1.
            testCase.verifyEqual(br.Alpha(end), pi/2, AbsTol = 1e-8);
            testCase.verifyEqual(max(br.U(end, :)), 1, AbsTol = 1e-4);
            testCase.verifyEqual(min(br.U(end, :)), -1, AbsTol = 1e-4);
            testCase.verifyEqual(string(ax.XLabel.String), "tau");
        end

        function plotDelayHopfCurve(testCase)
            m = testCase.modelFromSource(testCase.Hutch);
            eq = phasecont.continuation(m, 1, Free = "r", ...
                Roots = struct(N = 30, ReMin = -0.5), Bounds = [1.2 2.0], ...
                Direction = 1, Hmax = 0.05);
            c = phasecont.continuation(m, eq.points("H"), Type = "H", ...
                Free = ["r" "tau"], Bounds = [0.5 3], Hmax = 0.05, Direction = 1);
            ln = testCase.verifyCurveLine(c, "H");
            % The Hopf curve of x' = r x (1 - x(t - tau)) is r tau = pi/2.
            testCase.verifyEqual(ln.XData(:) .* ln.YData(:), ...
                (pi/2) * ones(numel(ln.XData), 1), AbsTol = 1e-8);
        end

        function plotMapEquilibriumBranch(testCase)
            m = testCase.modelFromSource(testCase.Henon);
            b = 0.3;
            x0 = (-(1 - b) + sqrt((1 - b)^2 + 0.8)) / 0.4;
            eq = phasecont.equilibrium(m, [x0 b*x0] + 0.01, ...
                Params = struct(a = 0.2, b = b));
            br = phasecont.continuation(m, eq, Free = "a", Direction = 1, ...
                Hmax = 0.05, MaxSteps = 1000, Bounds = [-1 0.5]);
            testCase.assertEqual(br.Type, "EP");
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            % The fixed point solves a x^2 + (1 - b) x - 1 = 0.
            a = br.Alpha;
            x = (-(1 - b) + sqrt((1 - b)^2 + 4*a)) ./ (2*a);
            testCase.verifyEqual(br.U(:, 1), x, AbsTol = 1e-8);
            testCase.verifyRunsCover(ax, a, br.U(:, 1));
            mk = findobj(ax, "Tag", "pc-special");
            testCase.assertNumElements(mk, numel(br.Specials));
        end

        function plotMapLpCurve(testCase)
            m = testCase.modelFromSource(testCase.Henon);
            b = 0.3;
            x0 = (-(1 - b) + sqrt((1 - b)^2 + 0.8)) / 0.4;
            eq = phasecont.equilibrium(m, [x0 b*x0] + 0.01, ...
                Params = struct(a = 0.2, b = b));
            down = phasecont.continuation(m, eq, Free = "a", Direction = -1, ...
                Hmax = 0.05, MaxSteps = 100);
            lp = down.points("LP");
            testCase.assertSize(lp, [1 1]);
            c = phasecont.continuation(m, lp, Type = "LP", Free = ["a" "b"], ...
                Bounds = [0.1 0.6]);
            ln = testCase.verifyCurveLine(c, "LP");
            % The fold curve of the Henon map is a = -(1 - b)^2/4.
            testCase.verifyEqual(ln.XData(:), -(1 - ln.YData(:)).^2/4, AbsTol = 1e-8);
        end
    end
end
