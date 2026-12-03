classdef StrogatzFigureTest < matlab.unittest.TestCase
    % Runs each done row of books/strogatz/manifest.json: the figure script
    % with Plot = false, then the row's check against an independent oracle.
    % Also checks the schema of manifest.json and gaps.json. The row tests
    % skip when pckern is not built; the schema tests always run.

    properties (TestParameter)
        Row
    end

    properties
        HasEngine (1,1) logical = false
    end

    methods (TestParameterDefinition, Static)
        function Row = initializeRow()
            Row = StrogatzFigureTest.rowsFrom(StrogatzFigureTest.readRows("manifest.json"));
        end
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

        function rows = rowsFrom(list)
            % The done rows of LIST as a struct with one field per row,
            % "f" plus the figure number with dots as underscores. With no
            % done row it returns one placeholder row, so the class still
            % loads and the row test reports it as incomplete.
            rows = struct();
            for k = 1:numel(list)
                r = list{k};
                if string(r.state) == "done"
                    rows.("f" + strrep(string(r.figure), ".", "_")) = r;
                end
            end
            if isempty(fieldnames(rows))
                rows.none = struct("figure", "none", "script", "", "state", "none");
            end
        end

        function [out, seconds] = runScript(name, plot)
            % Runs the figure script NAME. When the script errors, the
            % figures it opened are closed before the error goes on.
            before = findall(groot, "Type", "figure");
            clock = tic;
            try
                out = feval(char(name), "Plot", plot);
            catch err
                delete(StrogatzFigureTest.newFigures(before));
                rethrow(err);
            end
            seconds = toc(clock);
        end

        function problems = leanHeaderProblems(rows, lean, models)
            % The problems with the "-- ode: " lines of each Lean figure
            % file in LEAN (see figproof.internal.leanSources). A file
            % StrogatzProofs/Figures/F<a>_<b>_<c>.lean needs a manifest row
            % for figure a.b.c, and its "-- ode: " lines, in order, must equal
            % the equation lines of that row's model in the folder MODELS:
            % the lines outside comments that contain '= or (t+1)=.
            problems = strings(0, 1);
            figures = string(cellfun(@(r) r.figure, rows, UniformOutput = false));
            for k = 1:numel(lean.paths)
                tok = regexp(char(lean.paths(k)), '^StrogatzProofs/Figures/F(\d+)_(\d+)_(\d+)\.lean$', ...
                    'tokens', 'once');
                if isempty(tok)
                    continue
                end
                fig = strjoin(string(tok), ".");
                row = find(figures == fig, 1);
                if isempty(row)
                    problems(end + 1, 1) = lean.paths(k) + ": no manifest row for figure " + fig; %#ok<AGROW>
                    continue
                end
                lines = strtrim(splitlines(string(fileread(fullfile(models, rows{row}.model)))));
                want = lines(~startsWith(lines, "#") & ...
                    (contains(lines, "'=") | contains(lines, "(t+1)=")));
                text = strtrim(splitlines(lean.texts(k)));
                got = extractAfter(text(startsWith(text, "-- ode: ")), "-- ode: ");
                if ~isequal(reshape(got, [], 1), reshape(want, [], 1))
                    problems(end + 1, 1) = lean.paths(k) + ": -- ode: lines [" + ...
                        strjoin(cellstr(got), " | ") + "] do not match " + rows{row}.model + ...
                        " [" + strjoin(cellstr(want), " | ") + "]"; %#ok<AGROW>
                end
            end
        end

        function f = newFigures(before)
            % The figures that are open now and were not open in BEFORE,
            % found by comparing the handles one at a time with ==.
            figs = findall(groot, "Type", "figure");
            keep = true(size(figs));
            for k = 1:numel(figs)
                keep(k) = ~any(before == figs(k));
            end
            f = figs(keep);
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
        function figureMatchesItsOracle(testCase, Row)
            testCase.assumeNotEqual(string(Row.state), "none", "The manifest has no done row");
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            before = findall(groot, "Type", "figure");
            testCase.addTeardown(@() delete(StrogatzFigureTest.newFigures(before)));
            [out, seconds] = StrogatzFigureTest.runScript(Row.script, false);
            fprintf("strogatz-time %s %.3f\n", Row.figure, seconds);
            if isfield(out, "App")
                testCase.addTeardown(@() delete(out.App));
            end
            opened = StrogatzFigureTest.newFigures(before);
            if isfield(out, "App")
                testCase.verifyNotEmpty(opened, "Plot = false must still build the app window");
                testCase.verifyTrue(all(arrayfun(@(f) f.Visible == "off", opened)), ...
                    "Plot = false must leave the app window hidden");
            else
                testCase.verifyEmpty(opened, "Plot = false must draw nothing");
            end
            testCase.verifyEqual(orderfields(jsondecode(jsonencode(out.Values))), ...
                orderfields(Row.values), ...
                "out.Values must equal the values in the manifest", RelTol = 1e-14);
            inst = testCase.("check_" + string(Row.script))(out);
            testCase.verifyNotEmpty(inst, "Figure " + Row.figure + " has no proof instance");
            if isempty(inst)
                return
            end
            if isfield(Row, "proof")
                testCase.verifyEqual(unique(reshape(string(Row.proof.theorems), 1, [])), ...
                    unique(reshape(string(inst.theorems), 1, [])), ...
                    "The manifest proof.theorems must equal the instance theorems");
            end
            % Move the instance's chosen claim and run it alone: it must
            % fail exactly once, on its value, which shows the claim can see a
            % wrong answer (spec, moved-claim harness).
            g = inst.claims([inst.claims.Label] == inst.move).Group;
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, figproof.internal.moveClaim(inst, inst.move), out.(g), g, ...
                Only = inst.move);
            testCase.verifyEqual(numel(rec.Failures), 1, ...
                "The moved claim " + inst.move + " must fail exactly once");
            threw = any(contains(rec.Failures, " threw "));
            testCase.verifyFalse(threw, ...
                "The moved claim " + inst.move + " must fail on its value, not throw");
            word = "missed";
            if numel(rec.Failures) == 1 && ~threw
                word = "caught";
            end
            fprintf("figproof-moved %s %s %s\n", inst.figure, inst.move, word);
        end

        function plotTrueDraws(testCase, Row)
            testCase.assumeNotEqual(string(Row.state), "none", "The manifest has no done row");
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            testCase.assumeFalse(any(contains(string(Row.api), "PhasePlane")), ...
                "An app row with Plot = true opens a visible window");
            old = get(groot, "DefaultFigureVisible");
            testCase.addTeardown(@() set(groot, "DefaultFigureVisible", old));
            set(groot, "DefaultFigureVisible", "off");
            before = findall(groot, "Type", "figure");
            testCase.addTeardown(@() delete(StrogatzFigureTest.newFigures(before)));
            [~, seconds] = StrogatzFigureTest.runScript(Row.script, true);
            fprintf("strogatz-plot-time %s %.3f\n", Row.figure, seconds);
            opened = StrogatzFigureTest.newFigures(before);
            testCase.verifyNotEmpty(opened, "Plot = true must draw a figure");
            ax = findall(opened, "Type", "axes");
            testCase.verifyTrue(any(arrayfun(@(a) ~isempty(a.Children), ax)), ...
                "The figure must hold a non-empty axes");
        end

        function manifestRowsFollowTheSchema(testCase)
            rows = StrogatzFigureTest.readRows("manifest.json");
            testCase.verifyNotEmpty(rows);
            fields = ["figure" "edition" "model" "script" "api" "values" "source" "check" "state"];
            names = string({metaclass(testCase).MethodList.Name});
            root = fileparts(fileparts(mfilename("fullpath")));
            figures = strings(1, numel(rows));
            for k = 1:numel(rows)
                r = rows{k};
                id = "manifest row " + k;
                testCase.verifyEqual(sort(setdiff(string(fieldnames(r)), "proof"))', sort(fields), id);
                figures(k) = string(r.figure);
                testCase.verifyMatches(figures(k), "^\d+\.\d+\.\d+$", id);
                testCase.verifyEqual(r.edition, 3, id);
                testCase.verifyEqual(string(r.script), "fig_" + strrep(figures(k), ".", "_"), id);
                testCase.verifyTrue(iscellstr(r.api) || ischar(r.api), id);
                testCase.verifyNotEmpty(r.api, id);
                testCase.verifyClass(r.values, "struct", id);
                testCase.verifyClass(r.source, "struct", id);
                testCase.verifyEqual(sort(string(fieldnames(r.source))), ...
                    sort(string(fieldnames(r.values))), id);
                kinds = string(struct2cell(r.source));
                testCase.verifyTrue(all(ismember(kinds, ["stated" "chosen"])), id);
                testCase.verifyNotEmpty(r.check, id);
                testCase.verifyLessThanOrEqual(strlength(string(r.check)), 200, id);
                state = string(r.state);
                testCase.verifyTrue(state == "done" || startsWith(state, "blocked: "), id);
                if state == "done"
                    testCase.verifyTrue(isfile(fullfile(root, "books", "strogatz", "models", r.model)), id);
                    testCase.verifyTrue(isfile(fullfile(root, "books", "strogatz", "figures", ...
                        string(r.script) + ".m")), id);
                    testCase.verifyTrue(ismember("check_" + string(r.script), names), id);
                end
            end
            problems = figproof.internal.proofProblems(rows, ...
                string(fileread(fullfile(root, "books", "strogatz", "PROOFS.md"))), ...
                figproof.internal.leanSources(fullfile(root, "books", "strogatz", "lean")));
            testCase.verifyEmpty(problems, join([problems; ""], newline));
            testCase.verifyEqual(numel(unique(figures)), numel(figures), "Figures must be unique");
        end

        function leanHeadersMatchTheOdeFiles(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            book = fullfile(root, "books", "strogatz");
            problems = StrogatzFigureTest.leanHeaderProblems( ...
                StrogatzFigureTest.readRows("manifest.json"), ...
                figproof.internal.leanSources(fullfile(book, "lean")), fullfile(book, "models"));
            testCase.verifyEmpty(problems, join([problems; ""], newline));
        end

        function leanHeaderProblemsFindsAMismatch(testCase)
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            fid = fopen(fullfile(folder, "m.ode"), "w");
            fprintf(fid, "# x' = a\nx'=a-x\ny'=x\ndone\n");
            fclose(fid);
            rows = {struct("figure", "1.2.3", "model", "m.ode")};
            lean = struct("paths", "StrogatzProofs/Figures/F1_2_3.lean", ...
                "texts", "-- ode: x'=a-x" + newline + "-- ode: y'=x" + newline);
            testCase.verifyEmpty(StrogatzFigureTest.leanHeaderProblems(rows, lean, folder));
            lean.texts = "-- ode: x'=a-x" + newline;
            testCase.verifyNotEmpty(StrogatzFigureTest.leanHeaderProblems(rows, lean, folder));
            lean.texts = "-- ode: y'=x" + newline + "-- ode: x'=a-x" + newline;
            testCase.verifyNotEmpty(StrogatzFigureTest.leanHeaderProblems(rows, lean, folder));
            lean.paths = "StrogatzProofs/Figures/F9_9_9.lean";
            testCase.verifyNotEmpty(StrogatzFigureTest.leanHeaderProblems(rows, lean, folder));
        end

        function gapRowsFollowTheSchema(testCase)
            rows = StrogatzFigureTest.readRows("gaps.json");
            figures = strings(1, numel(rows));
            states = strings(1, numel(rows));
            for k = 1:numel(rows)
                r = rows{k};
                id = "gaps row " + k;
                testCase.verifyEqual(sort(string(fieldnames(r)))', ["figure" "reason" "state"], id);
                figures(k) = string(r.figure);
                states(k) = string(r.state);
                testCase.verifyMatches(figures(k), "^\d+\.\d+\.\d+$", id);
                testCase.verifyTrue(ismember(states(k), ["gap" "n/a"]), id);
                testCase.verifyNotEmpty(r.reason, id);
                testCase.verifyLessThanOrEqual(strlength(string(r.reason)), 120, id);
            end
            na = ["3.5.7" "4.2.1" "4.5.2" "6.7.6" "9.2.3" "9.6.2" "10.7.2" "10.7.3" ...
                "11.5.4" "12.2.1" "13.2.5" "13.5.3"];   % decision D3
            testCase.verifyEqual(sort(figures(states == "n/a")), sort(na));
            testCase.verifyGreaterThanOrEqual(nnz(states == "gap"), 64);
            testCase.verifyEqual(numel(unique(figures)), numel(figures), "Figures must be unique");
            manifest = string(cellfun(@(r) r.figure, ...
                StrogatzFigureTest.readRows("manifest.json"), UniformOutput = false));
            testCase.verifyEmpty(intersect(figures, manifest), ...
                "A figure is either covered or a gap, not both");
        end

        function noDoneRowsGivesAPlaceholder(testCase)
            rows = StrogatzFigureTest.rowsFrom({});
            testCase.verifyEqual(string(fieldnames(rows)), "none");
            rows = StrogatzFigureTest.rowsFrom({struct("figure", "1.1.1", "state", "blocked: x")});
            testCase.verifyEqual(string(fieldnames(rows)), "none");
        end

        function aFailingScriptLeavesNoFigure(testCase)
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            fid = fopen(fullfile(folder, "fig_fail_probe.m"), "w");
            fprintf(fid, "function out = fig_fail_probe(options)\n");
            fprintf(fid, "arguments\n    options.Plot (1,1) logical = true\nend\n");
            fprintf(fid, "figure(Visible = ""off"");\n");
            fprintf(fid, "error(""strogatz:probe:fail"", ""probe"");\nend\n");
            fclose(fid);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder));
            before = findall(groot, "Type", "figure");
            testCase.verifyError(@() StrogatzFigureTest.runScript("fig_fail_probe", false), ...
                "strogatz:probe:fail");
            testCase.verifyEmpty(StrogatzFigureTest.newFigures(before));
        end
    end

    methods (Access = protected)
        function inst = check_fig_2_2_6(testCase, out)
            % f(x) = x - cos x has f'(x) = 1 + sin x >= 0, zero only at
            % isolated points, so f is strictly increasing and has one root.
            % Oracle: fzero. The eigenvalue is f'(x*) = 1 + sin x* > 0, so
            % the point is unstable.
            inst = figproof.inst.fig_2_2_6(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.equilibrium1d(testCase, inst, out.Point, Group = "Point");
        end

        function inst = check_fig_9_3_2(testCase, out)
            % Oracle: ode45 on the same equations with RelTol = AbsTol =
            % 1e-12, up to the first output time at or after t = 1. The
            % horizon is short because the flow is chaotic: nearby orbits
            % separate, so a long comparison would measure the separation,
            % not the solver.
            inst = figproof.inst.fig_9_3_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.trajectory(testCase, inst, out.Trajectory, Group = "Trajectory");
        end

        function inst = check_fig_6_4_7(testCase, out)
            % x' = x(3 - x - 2y), y' = y(2 - x - y). Equilibria: x = 0 or x = 3 - 2y,
            % and y = 0 or y = 2 - x, which gives (0,0), (0,2), (3,0) and (1,1).
            % J = [3 - 2x - 2y, -2x; -y, 2 - x - 2y]:
            %   (0,0): diag(3, 2), eigenvalues 3 and 2, unstable node;
            %   (0,2): [-1 0; -2 -2], eigenvalues -1 and -2, stable node;
            %   (3,0): [-3 -6; 0 -1], eigenvalues -3 and -1, stable node;
            %   (1,1): [-1 -2; -1 -1], eigenvalues -1 +- sqrt(2), a saddle.
            % The guesses in Values.points are listed in that order. The eigenvalues
            % are also checked against eig of the analytic J.
            inst = figproof.inst.fig_6_4_7(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.equilibria(testCase, inst, out.Points, Group = "Points");
            figproof.claims(testCase, inst, out.App, "App");
            figproof.trajectory(testCase, inst, out.Trajectories, Group = "Trajectories");
        end

        function inst = check_fig_3_4_2(testCase, out)
            % f(x, r) = r x - x^3, f_x = r - 3x^2, f_r = x. On x = 0, f_x = r and
            % f_r = 0, so both vanish at (0, 0): a branch point at r = 0. The other
            % branch through it is r = x^2, where f_x = r - 3r = -2r.
            inst = figproof.inst.fig_3_4_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branches(1), "BP");
            for k = 1:numel(out.Branches)
                figproof.locus(testCase, inst, out.Branches(k), "EP");
            end
            figproof.claims(testCase, inst, out.Branches, "Branches");
        end

        function inst = check_fig_3_6_2(testCase, out)
            % f(x) = h + r x - x^3. A fold has f = 0 and f_x = r - 3x^2 = 0, so
            % r = 3x^2 and h = -r x + x^3 = -2x^3. Then 27 h^2 = 108 x^6 = 4 r^3.
            % At r = 1 the folds of the h branch sit at x = -+1/sqrt(3), so
            % h = +-2/(3 sqrt(3)). The cusp has f_xx = -6x = 0 as well: x = 0, so
            % (h, r) = (0, 0).
            % The checks on the special points read the refined points (Point.P), since
            % Point.Index is the neighbouring grid row.
            inst = figproof.inst.fig_3_6_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "LP", Group = "Branch");
            figproof.locus(testCase, inst, out.Curve, "LP");
            figproof.locus(testCase, inst, out.Curve, "CP", Group = "Curve");
        end

        function inst = check_fig_8_3_4(testCase, out)
            % f = a - x - 4xy/u, g = b x (1 - y/u), u = 1 + x^2. g = 0 with x > 0
            % gives y = u; then f = a - 5x = 0, so x* = a/5 and y* = 1 + a^2/25.
            % At the equilibrium:
            %   f_x = -1 - 4y(1 - x^2)/u^2 = (3x^2 - 5)/u,   f_y = -4x/u,
            %   g_x = b - b y (1 - x^2)/u^2 = 2b x^2/u,      g_y = -b x/u,
            % so tau = (3x^2 - 5 - b x)/u and Delta = 5 b x/u > 0. Hopf has tau = 0:
            % b = 3x - 5/x = 3a/5 - 25/a. At a = 10: x = 2, u = 5, b = 3.5 and
            % omega^2 = Delta = 7.
            % The checks on the special points read the refined points (Point.P), since
            % Point.Index is the neighbouring grid row.
            % b = 0.5 and b = 10 bound the curve: 3a^2/5 - b a - 25 = 0 gives
            % a = (5b + sqrt(25b^2 + 1500))/6, so a runs from 6.885 to 18.87.
            inst = figproof.inst.fig_8_3_4(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            for k = 1:numel(out.Curves)
                figproof.locus(testCase, inst, out.Curves(k), "H");
            end
            figproof.claims(testCase, inst, out.Curves, "Curves");
        end

        function inst = check_fig_9_5_1(testCase, out)
            % At C+- = (+-sqrt(b(r-1)), +-sqrt(b(r-1)), r-1) the Jacobian of the
            % Lorenz equations has the characteristic polynomial
            %   lambda^3 + (sigma + b + 1) lambda^2 + b(sigma + r) lambda + 2 b sigma (r - 1).
            % A cubic l^3 + p l^2 + q l + s has roots +-i omega when p q = s, with
            % omega^2 = q. Here p q = s reads (sigma + b + 1)(sigma + r) = 2 sigma (r - 1),
            % so r_H = sigma (sigma + b + 3)/(sigma - b - 1). With sigma = 10 and
            % b = 8/3: r_H = 470/19, omega^2 = b (sigma + r_H) = 1760/19 and the third
            % root is -p = -41/3. The first cycles have period near 2 pi/omega.
            % Cycle oracle: ode45 from the first mesh point over one period must close
            % the orbit and pass the mesh midpoint.
            inst = figproof.inst.fig_9_5_1(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            figproof.cycle(testCase, inst, out.Cycles, Group = "Cycles");
        end

        function inst = check_fig_8_4_3(testCase, out)
            % Equilibria: y = 0 and x - x^2 = 0, so (0, 0) and (1, 0). At (1, 0) the
            % Jacobian is [0 1; -1 mu + c]; with c = 1, tau = mu + 1 and Delta = 1, so
            % the Hopf point is at mu = -1 with omega = 1. The cycles grow from there
            % until they meet the saddle at the origin at mu_c. Oracle for mu_c: fzero
            % of figproof.internal.splitDistance over the bracket in Values.
            % The checks on the H point read the refined point (Point.P), since
            % Point.Index is the neighbouring grid row.
            % The bracket in Values holds a sign change only for rows whose mu is
            % inside it. The last HOM point (c = 1.1, mu about -0.95268) is outside,
            % so the oracle claim takes the first row and the last row whose mu is at
            % least bracket(1) + 1e-4, the asserted AbsTol, so the oracle root cannot
            % sit at the bracket edge (figproof.internal.homRows).
            inst = figproof.inst.fig_8_4_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            figproof.homoclinic(testCase, inst, out.Homoclinic, Group = "Homoclinic");
            hom = out.Homoclinic;
            fprintf("strogatz-info 8.4.3 HOM points %d, last c %.6g mu %.6g, LC index %d\n", ...
                size(hom.Alpha, 1), hom.Alpha(end, 2), hom.Alpha(end, 1), out.Index);
        end

        function inst = check_fig_10_1_3(testCase, out)
            % The map is x(n+1) = cos x(n). Each returned iterate must be the cosine of
            % the one before. A fixed point solves x = cos x (oracle: fzero), and its
            % multiplier is the derivative -sin x*. cobweb must return the same
            % iterates as simulate over [0 N] and draw its four tagged parts.
            inst = figproof.inst.fig_10_1_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.map(testCase, inst, out.Trajectory, "orbit", Group = "Trajectory");
            figproof.map(testCase, inst, out.Point, "fixed", Group = "Point");
        end

        function inst = check_fig_10_3_4(testCase, out)
            % F(x) = r x (1 - x), F'(x) = r (1 - 2x). Fixed points: x = 0 with
            % multiplier r, and x* = 1 - 1/r with multiplier r (1 - 2 + 2/r) = 2 - r.
            % So the branch point (multiplier 1 on both) is at r = 1, and x* has a
            % multiplier of -1 at r = 3, where x* = 2/3.
            % A 2-cycle {p, q} solves F(F(x)) = x without F(x) = x; dividing out the
            % fixed points leaves r^2 x^2 - r (r + 1) x + (r + 1) = 0, so
            % p + q = (r + 1)/r and p q = (r + 1)/r^2. Its multiplier is
            % F'(p) F'(q) = r^2 (1 - 2(p + q) + 4 p q) = -r^2 + 2r + 4, which is -1 at
            % r^2 - 2r - 5 = 0, r = 1 + sqrt(6).
            % The claims read the refined parameters (Point.P), since Point.Index is
            % the grid row next to the point.
            inst = figproof.inst.fig_10_3_4(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            t = out.Transcritical;
            d = out.Doubling;
            figproof.map(testCase, inst, t(1), "BP");
            for k = 1:numel(t)
                figproof.map(testCase, inst, t(k), "fixed");
            end
            figproof.map(testCase, inst, d(1), "PD");
            figproof.map(testCase, inst, d(2), "PD");
            for k = 1:numel(d)
                figproof.map(testCase, inst, d(k), "fixed");
            end
            figproof.claims(testCase, inst, t, "Transcritical");
            figproof.claims(testCase, inst, d, "Doubling");
        end

        function inst = check_fig_12_2_2(testCase, out)
            % One step of the Henon map x' = 1 - a x^2 + y, y' = b x, applied to every
            % start point as array arithmetic, is the oracle for the ensemble image.
            inst = figproof.inst.fig_12_2_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.map(testCase, inst, out.Result, "image", Group = "Result");
        end

        function inst = check_fig_5_2_8(testCase, out)
            % x' = y, y' = -k x - c y has J = [0 1; -k -c], so tau = -c and
            % Delta = k = 1. The type follows from tau^2 - 4 Delta = c^2 - 4 and the
            % sign of tau: c < -2 unstable node, -2 < c < 0 unstable spiral,
            % 0 < c < 2 stable spiral, c > 2 stable node. Rows in linearType's
            % skip band (under 7.5e-7 of c = -2, 0, 2) are not checked for type,
            % which AllowSkip = true allows (ruling 30).
            % tdplot must draw the path at (tau, Delta), the parabola Delta = tau^2/4
            % and the two axis lines.
            inst = figproof.inst.fig_5_2_8(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.linearType(testCase, inst, out.Branch, Group = "Branch", AllowSkip = true);
        end

        function inst = check_fig_2_1_2(testCase, out)
            % x' = sin x has the closed solution x(t) = 2 atan(tan(x0/2) e^t) for
            % x0 in (-pi, pi), checked by differentiation: with u = tan(x/2),
            % u' = u, so u = u0 e^t. Oracle: that closed form through the first
            % sample, at the solver's own times.
            inst = figproof.inst.fig_2_1_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.closedForm(testCase, inst, out.Trajectory, Group = "Trajectory");
        end

        function inst = check_fig_2_1_3(testCase, out)
            % The closed form of 2.1.2, shifted by the multiple of 2 pi nearest x0
            % (figproof.internal.sineFlow), for each start.
            inst = figproof.inst.fig_2_1_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
        end

        function inst = check_fig_2_2_5(testCase, out)
            % Q' = V0/R - Q/(R C) is linear with constant coefficients, so
            % Q(t) = C V0 + (Q0 - C V0) e^(-t/(R C)).
            inst = figproof.inst.fig_2_2_5(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.closedForm(testCase, inst, out.Trajectory, Group = "Trajectory");
        end

        function inst = check_fig_2_3_4(testCase, out)
            % N' = r N (1 - N/K) is a Bernoulli equation: with u = 1/N,
            % u' = -r u + r/K, so N(t) = K/(1 + (K/N0 - 1) e^(-r t)).
            inst = figproof.inst.fig_2_3_4(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
        end

        function inst = check_fig_4_3_6(testCase, out)
            % theta' = w - a sin theta with a < w. With u = tan(theta/2),
            % 2u' = w u^2 - 2 a u + w, solved by u = (a + W tan psi)/w with
            % W = sqrt(w^2 - a^2) and psi = W t/2 + c. The instance unwraps
            % theta = 2 atan u across the poles of tan psi (see its local
            % function), so the closed form is continuous over many turns.
            inst = figproof.inst.fig_4_3_6(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.closedForm(testCase, inst, out.Trajectory, Group = "Trajectory");
        end

        function inst = check_fig_1_1_1(testCase, out)
            % As for 9.3.2: ode45 on the same equations with RelTol = AbsTol =
            % 1e-12 up to the first output time at or after t = 1. The horizon is
            % short because the flow is chaotic.
            inst = figproof.inst.fig_1_1_1(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.trajectory(testCase, inst, out.Trajectory, Group = "Trajectory");
        end

        function inst = check_fig_2_8_2(testCase, out)
            % s' = 1, x' = x(1 - x): the field drawn over (s, x) is the slope
            % field of the logistic equation. figproof.tieField recomputes
            % every arrow from the field with the app's own rule.
            inst = figproof.inst.fig_2_8_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.tieField(testCase, inst, out.App, Group = "App");
        end

        function inst = check_fig_2_8_3(testCase, out)
            % As for 2.8.2, plus the solutions s = s0 + t,
            % x = 1/(1 + (1/x0 - 1) e^(-t)) through each start (T4).
            inst = figproof.inst.fig_2_8_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.tieField(testCase, inst, out.App, Group = "App");
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
        end

        function inst = check_fig_5_1_2(testCase, out)
            % x' = y, y' = -4x: a center (T2). figproof.tieField recomputes
            % every arrow from the field with the app's own rule.
            inst = figproof.inst.fig_5_1_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.tieField(testCase, inst, out.App, Group = "App");
        end

        function inst = check_fig_5_1_3(testCase, out)
            % The center at the origin, its closed orbits against
            % expm(A t) x0, and the markers the app draws (T2, T4).
            inst = figproof.inst.fig_5_1_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.claims(testCase, inst, out.Point, "Point");
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
            figproof.claims(testCase, inst, out.App, "App");
        end

        function inst = check_fig_5_1_4(testCase, out)
            % One orbit of the center and the points it reaches at each
            % fraction of a period, against expm(A t) x0 (T2, T4).
            inst = figproof.inst.fig_5_1_4(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
        end

        function inst = check_fig_5_3_1(testCase, out)
            % As for 5.1.3 with c = -2: a center with eigenvalues
            % +-sqrt(2) i (T2, T4).
            inst = figproof.inst.fig_5_3_1(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.claims(testCase, inst, out.Point, "Point");
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
            figproof.claims(testCase, inst, out.App, "App");
        end

        function inst = check_fig_5_2_2(testCase, out)
            % A saddle with eigenvalues 2 and -3 (T2): its type, its orbits
            % against expm(A t) x0 (T4) and the two eigenvector lines the
            % app draws.
            inst = figproof.inst.fig_5_2_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.linearType(testCase, inst, out.Point, Group = "Point");
            figproof.closedForm(testCase, inst, out.Trajectories, Group = "Trajectories");
            figproof.claims(testCase, inst, out.App, "App");
        end

        function inst = check_fig_5_3_2(testCase, out)
            % One app per panel: a stable node, then a saddle (T2, T4).
            % Each failure names its panel. The harness checks the moved
            % claim on panel 1, the instance this returns.
            testCase.addTeardown(@() cellfun(@delete, out.Apps(2:end)));
            inst = figproof.inst.fig_5_3_2(out.Values, 1);
            figproof.tieRhs(testCase, inst, out.Model);
            for k = size(out.Values.abcd, 1):-1:1
                inst = figproof.inst.fig_5_3_2(out.Values, k);
                ctx = figproof.internal.ContextCase(testCase, "panel " + k);
                figproof.linearType(ctx, inst, out.Points{k}, Group = "Point");
                figproof.closedForm(ctx, inst, out.Trajectories{k}, Group = "Trajectories");
                figproof.claims(ctx, inst, out.Apps{k}, "App");
            end
        end

        function inst = check_fig_5_1_5(testCase, out)
            % One app per panel, A = diag(a, -1) for a = -2, -1, -0.5, 0, 1
            % (T2, T4). The star is checked with its own Point claims, the
            % zero-eigenvalue panel has no Point and asks the app for none.
            testCase.addTeardown(@() cellfun(@delete, out.Apps(2:end)));
            inst = figproof.inst.fig_5_1_5(out.Values, 1);
            figproof.tieRhs(testCase, inst, out.Model);
            for k = size(out.Values.abcd, 1):-1:1
                inst = figproof.inst.fig_5_1_5(out.Values, k);
                ctx = figproof.internal.ContextCase(testCase, "panel " + k);
                A = reshape(out.Values.abcd(k, :), 2, 2).';
                kind = figproof.internal.linearKind(A);
                if endsWith(kind, "star")
                    figproof.claims(ctx, inst, out.Points{k}, "Point");
                elseif kind ~= "zero eigenvalue"
                    figproof.linearType(ctx, inst, out.Points{k}, Group = "Point");
                end
                figproof.closedForm(ctx, inst, out.Trajectories{k}, Group = "Trajectories");
                figproof.claims(ctx, inst, out.Apps{k}, "App");
            end
        end

    end
end
