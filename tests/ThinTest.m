classdef ThinTest < matlab.unittest.TestCase
    % Tests simulate(..., Thin = tol) (SPEC section 8af-2): every dropped row
    % is reproduced within tol times the span of each column by the linear
    % interpolation in t between its kept neighbours, every kept row is an
    % unthinned row bit for bit, the ends and the non-finite rows with their
    % neighbours are kept, the refusals, a session replay and the LC start
    % from a thinned trajectory.

    properties (Constant)
        % The Hopf normal form; its cycle at mu = 1 is the unit circle.
        Normal = "par mu=1" + newline + ...
            "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + ...
            "init x=0.5,y=0" + newline + "done" + newline
        Lorenz = "par s=10,r=28,b=2.6666666666666665" + newline + ...
            "x'=s*(y-x)" + newline + "y'=x*(r-z)-y" + newline + ...
            "z'=x*y-b*z" + newline + "init x=1,y=1,z=1" + newline + ...
            "done" + newline
        % A stiff scalar model: x follows cos(t) on a time scale of 1e-3.
        Stiff = "par k=1000" + newline + "x'=-k*(x-cos(t))" + newline + ...
            "init x=0" + newline + "done" + newline
        % The Hopf normal form with two stored aux columns.
        WithAux = "par mu=1" + newline + ...
            "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + ...
            "aux r2=x^2+y^2" + newline + "aux s=sin(3*t)*x" + newline + ...
            "only x,y,r2,s" + newline + ...
            "init x=0.5,y=0" + newline + "done" + newline
        % An aux column that is NaN after t = 1.
        WithNaN = "par a=1" + newline + "x'=-a*x" + newline + ...
            "aux q=sqrt(1-t)" + newline + "only x,q" + newline + ...
            "init x=1" + newline + "done" + newline
        Map = "par r=3.7" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
            "init x=0.1" + newline + "done" + newline
    end

    properties
        Dir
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
        function m = model(testCase, text)
            f = fullfile(testCase.Dir, "m" + string(randi(1e9)) + ".ode");
            fid = fopen(f, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
            m = phasecont.Model(f, Evaluator = "jit");
        end

        function kept = verifyGuarantee(testCase, full, thin, tol)
            % FULL and THIN are the rows [t x aux] of the same run without
            % and with Thin = tol. Returns how many rows were kept.
            n = size(full, 1);
            [found, loc] = ismember(thin(:, 1), full(:, 1));
            testCase.verifyTrue(all(found), "a kept row is not an unthinned row");
            loc = loc(found);
            testCase.verifyTrue(all(diff(loc) > 0), "the kept rows are out of order");
            testCase.verifyEqual(typecast(reshape(full(loc, :), [], 1), "uint64"), ...
                typecast(reshape(thin(found, :), [], 1), "uint64"), ...
                "a kept row differs from its unthinned row");
            testCase.verifyEqual(loc([1 end]).', [1 n], "an end row was dropped");
            keep = false(n, 1);
            keep(loc) = true;
            bad = find(any(~isfinite(full), 2));
            near = unique(max(1, min(n, [bad - 1; bad; bad + 1])));
            testCase.verifyTrue(all(keep(near)), ...
                "a non-finite row or its neighbour was dropped");
            % The span of each column over its finite values; 1 for a span
            % of 0 or a column with no finite value.
            span = ones(1, size(full, 2) - 1);
            for j = 2:size(full, 2)
                v = full(isfinite(full(:, j)), j);
                if ~isempty(v) && max(v) > min(v)
                    span(j - 1) = max(v) - min(v);
                end
            end
            drop = find(~keep);
            c = cumsum(keep);
            a = loc(c(drop));
            b = loc(c(drop) + 1);
            % The formula of SPEC 8af-2 in its order, one operation a line
            % so nothing is fused.
            w = (full(drop, 1) - full(a, 1)) ./ (full(b, 1) - full(a, 1));
            d = full(b, 2:end) - full(a, 2:end);
            q = w .* d;
            v = full(a, 2:end) + q;
            err = abs(v - full(drop, 2:end));
            testCase.verifyTrue(all(err <= tol .* span, "all"), ...
                sprintf("a dropped row misses the bound at tol %g", tol));
            kept = numel(loc);
        end

        function rows = rowsOf(~, tr)
            rows = [tr.T tr.X tr.AuxStore];
        end

        function f = v100Fixture(~)
            % A session that the real 1.0.0 toolbox saved: a thinned run
            % (Thin = 1e-3) of x' = -k*x, y' = x - 2*y over [0 10]. The
            % rule of 1.0.1 keeps 55 of its 58 rows.
            root = fileparts(fileparts(mfilename("fullpath")));
            f = string(fullfile(root, "tests", "+fixtures", ...
                "v100_thin.pcsession.json"));
        end

        function writeSession(~, file, S)
            header = struct("Created", S.Created, "EngineName", S.EngineName, ...
                "EngineVersion", S.EngineVersion, "Platform", S.Platform, ...
                "Matlab", S.Matlab);
            phasecont.internal.sessionCodec.writeFile(file, header, S.Model, ...
                S.Records, S.Items);
        end

        function file = withProblem(testCase, S, edit)
            % The session S with the problem text of its first run changed
            % by EDIT, written to a new file in the temporary folder.
            rec = S.Records{1};
            f = struct();
            for name = string(properties(rec)).'
                f.(name) = rec.(name);
            end
            f.Problem = edit(rec.Problem);
            S.Records{1} = phasecont.internal.RunRecord(f);
            file = fullfile(testCase.Dir, "edit" + string(randi(1e9)) ...
                + ".pcsession.json");
            testCase.writeSession(file, S);
        end
    end

    methods (Test)
        function theGuaranteeHoldsOnThreeModels(testCase)
            cases = {
                testCase.Normal, [0.5 0], [0 40], {}
                testCase.Lorenz, [1 1 1], [0 20], {"RelTol", 1e-9, "AbsTol", 1e-12}
                testCase.Stiff, 0, [0 6], {}
                };
            for k = 1:size(cases, 1)
                m = testCase.model(cases{k, 1});
                opts = cases{k, 4};
                full = phasecont.simulate(m, cases{k, 2}, cases{k, 3}, opts{:});
                testCase.verifyEqual(full.Thin, []);
                for tol = [1e-2 1e-3 1e-6]
                    tr = phasecont.simulate(m, cases{k, 2}, cases{k, 3}, ...
                        opts{:}, Thin = tol);
                    testCase.verifyEqual(tr.Thin, tol);
                    kept = testCase.verifyGuarantee(testCase.rowsOf(full), ...
                        testCase.rowsOf(tr), tol);
                    testCase.verifyLessThanOrEqual(kept, numel(full.T));
                end
                % A coarse tolerance drops rows on every model.
                tr = phasecont.simulate(m, cases{k, 2}, cases{k, 3}, ...
                    opts{:}, Thin = 1e-2);
                testCase.verifyLessThan(numel(tr.T), numel(full.T));
            end
        end

        function theAuxColumnsMeetTheBoundToo(testCase)
            m = testCase.model(testCase.WithAux);
            full = phasecont.simulate(m, [0.5 0], [0 30]);
            testCase.verifySize(full.AuxStore, [numel(full.T) 2]);
            for tol = [1e-2 1e-3 1e-6]
                tr = phasecont.simulate(m, [0.5 0], [0 30], Thin = tol);
                testCase.verifySize(tr.AuxStore, [numel(tr.T) 2]);
                testCase.verifyGuarantee(testCase.rowsOf(full), ...
                    testCase.rowsOf(tr), tol);
            end
        end

        function nonFiniteRowsAndTheirNeighboursAreKept(testCase)
            m = testCase.model(testCase.WithNaN);
            full = phasecont.simulate(m, 1, [0 2]);
            testCase.assumeTrue(any(isnan(full.AuxStore)), "no NaN row");
            tr = phasecont.simulate(m, 1, [0 2], Thin = 1e-2);
            testCase.verifyGuarantee(testCase.rowsOf(full), testCase.rowsOf(tr), 1e-2);
            testCase.verifyEqual(nnz(isnan(tr.AuxStore)), nnz(isnan(full.AuxStore)));
        end

        function aMapRefusesThin(testCase)
            m = testCase.model(testCase.Map);
            for value = {0.5, -1}
                testCase.verifyError(@() phasecont.simulate(m, 0.1, [0 10], ...
                    Thin = value{1}), "phasecont:simulate:mapOption");
            end
        end

        function badValuesAreRefused(testCase)
            m = testCase.model(testCase.Normal);
            for value = {0, 1, -1, NaN, Inf, [1e-3 1e-3], "x", 1e-3i}
                testCase.verifyError(@() phasecont.simulate(m, [0.5 0], [0 1], ...
                    Thin = value{1}), "phasecont:model:badOption");
            end
        end

        function aSessionWithAThinnedRunReplays(testCase)
            m = testCase.model(testCase.Normal);
            tr = phasecont.simulate(m, [0.5 0], [0 20], Thin = 1e-3);
            file = fullfile(testCase.Dir, "thin.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            r = phasecont.session.replay(file);
            testCase.verifyTrue(all([r.Pass]), "the thinned run did not reproduce");
            back = phasecont.Session.load(file);
            testCase.verifyEqual(back.Items{1}.Thin, 1e-3);
            testCase.verifyEqual(back.Items{1}.T, tr.T);
            testCase.verifyEqual(back.Items{1}.X, tr.X);
        end

        function anLCStartFromAThinnedRunRunsItAgain(testCase)
            m = testCase.model(testCase.Normal);
            args = {[0.5 0], [0 60], "RelTol", 1e-10, "AbsTol", 1e-12};
            full = phasecont.simulate(m, args{:});
            tr = phasecont.simulate(m, args{:}, Thin = 1e-3);
            testCase.verifyLessThan(numel(tr.T), numel(full.T));
            lc = @(s) phasecont.continuation(m, s, "Type", "LC", "Free", "mu", ...
                "NTST", 20, "NCOL", 4, "MaxSteps", 2, "Period", 2*pi);
            want = lc(full);
            got = testCase.verifyWarning(@() lc(tr), ...
                "phasecont:continuation:thinRerun");
            testCase.verifyEqual(got.U(1, :), want.U(1, :));
        end

        function aThinnedTrajectoryWithoutARecordIsRefused(testCase)
            m = testCase.model(testCase.Normal);
            tr = phasecont.Trajectory(struct("T", (0:0.1:10).', ...
                "X", [cos(0:0.1:10); sin(0:0.1:10)].', "P", 1, ...
                "Model", m, "Thin", 1e-3));
            testCase.verifyError(@() phasecont.continuation(m, tr, "Type", "LC", ...
                "Free", "mu", "NTST", 20, "NCOL", 4, "Period", 2*pi), "phasecont:model:badStart");
            try
                phasecont.continuation(m, tr, "Type", "LC", "Free", "mu", ...
                    "NTST", 20, "NCOL", 4, "Period", 2*pi);
                testCase.verifyFail("the run was not refused");
            catch err
                testCase.verifySubstring(err.message, "Thin");
            end
        end

        function aRecordWithMarkupInItsProblemIsRefusedBeforeTheEngine(testCase)
            % A Trajectory from a MAT file can hold any text as the problem
            % of its run. The engine quotes a key it does not know when it
            % refuses, so the text must not reach it, and the refusal here
            % quotes nothing of the record.
            m = testCase.model(testCase.Normal);
            tr = phasecont.simulate(m, [0.5 0], [0 20], Thin = 1e-3);
            rec = tr.Record;
            f = struct();
            for name = string(properties(rec)).'
                f.(name) = rec.(name);
            end
            key = phasecont.internal.thinKey(tr.Thin);
            f.Problem = replace(rec.Problem, key, ...
                ",""<a href=matlab:disp(1)>x</a>"":1" + key);
            tr.attachRecord(phasecont.internal.RunRecord(f));
            try
                phasecont.continuation(m, tr, "Type", "LC", "Free", "mu", ...
                    "NTST", 20, "NCOL", 4, "Period", 2*pi);
                testCase.verifyFail("the run was not refused");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:model:badStart");
                testCase.verifySubstring(err.message, "characters");
                testCase.verifyFalse(contains(err.message, "matlab:") ...
                    || contains(err.message, "<a "));
            end
        end

        function aThinnedSessionFromVersion100Replays(testCase)
            % SPEC 8af-2, thin_rule: the file was saved by the real 1.0.0
            % toolbox, whose problem text has the thin key and no thin_rule
            % key. 1.0.1 thins with another split rule, so replay sends
            % thin_rule 1 for it.
            file = testCase.v100Fixture();
            text = string(fileread(file, Encoding = "UTF-8"));
            testCase.verifySubstring(text, '\"thin\":0.001}');
            testCase.verifyFalse(contains(text, "thin_rule"));
            r = phasecont.session.replay(file);
            testCase.verifyTrue(r.Pass, "the thinned run of 1.0.0 did not reproduce");
            testCase.verifyEqual(r.Rows.Stored, 58);
            testCase.verifyEqual(r.Rows.New, 58);
            testCase.verifyEqual(r.MaxRelDiff, 0);
            testCase.verifyTrue(r.Identical);
            % The stored record keeps its text.
            S = phasecont.internal.sessionCodec.readFile(file);
            testCase.verifyFalse(contains(S.Records{1}.Problem, "thin_rule"));
        end

        function theFixtureSeparatesTheTwoRules(testCase)
            % With thin_rule 2 written into the stored problem, the same
            % file replays 55 rows against the 58 stored, so the test above
            % is not passing because both rules keep the same rows.
            S = phasecont.internal.sessionCodec.readFile(testCase.v100Fixture());
            file = testCase.withProblem(S, @(p) replace(p, ...
                ",""thin"":0.001", ",""thin"":0.001,""thin_rule"":2"));
            r = phasecont.session.replay(file);
            testCase.verifyFalse(r.Pass);
            testCase.verifyEqual(r.Rows.Stored, 58);
            testCase.verifyEqual(r.Rows.New, 55);
            % thin_rule 1 written into it is the rule of 1.0.0.
            file = testCase.withProblem(S, @(p) replace(p, ...
                ",""thin"":0.001", ",""thin"":0.001,""thin_rule"":1"));
            r = phasecont.session.replay(file);
            testCase.verifyTrue(r.Pass);
            testCase.verifyTrue(r.Identical);
        end

        function aSessionSavedNowNamesTheRuleAndReplays(testCase)
            m = testCase.model(testCase.Normal);
            tr = phasecont.simulate(m, [0.5 0], [0 20], Thin = 1e-3);
            testCase.verifySubstring(tr.Record.Problem, ...
                ',"thin":0.001,"thin_rule":2}');
            file = fullfile(testCase.Dir, "rule2.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            r = phasecont.session.replay(file);
            testCase.verifyTrue(r.Pass);
            testCase.verifyTrue(r.Identical);
            back = phasecont.Session.load(file);
            testCase.verifyEqual(back.Items{1}.Thin, 1e-3);
            testCase.verifyEqual(back.Items{1}.T, tr.T);
            testCase.verifyEqual(back.Items{1}.X, tr.X);
            % An unthinned run has neither key.
            full = phasecont.simulate(m, [0.5 0], [0 20]);
            testCase.verifyFalse(contains(full.Record.Problem, "thin"));
        end

        function aLoadedSessionOfVersion100StartsAnLCFromTheFullRun(testCase)
            % A thinned run saved with the problem text of 1.0.0 (the
            % thin_rule entry cut out of a file that 1.0.1 wrote) loads as
            % a thinned Trajectory, and an LC start from it runs the
            % integration again without Thin, as for a run of 1.0.1.
            m = testCase.model(testCase.Normal);
            args = {[0.5 0], [0 60], "RelTol", 1e-10, "AbsTol", 1e-12};
            full = phasecont.simulate(m, args{:});
            tr = phasecont.simulate(m, args{:}, Thin = 1e-3);
            file = fullfile(testCase.Dir, "new.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            old = testCase.withProblem(S, @(p) replace(p, ...
                ",""thin_rule"":2", ""));
            testCase.verifyFalse(contains(fileread(old), "thin_rule"));
            back = phasecont.Session.load(old);
            loaded = back.Items{1};
            testCase.verifyEqual(loaded.Thin, 1e-3);
            % The loaded session has its own Model object.
            lc = @(mm, s) phasecont.continuation(mm, s, "Type", "LC", ...
                "Free", "mu", "NTST", 20, "NCOL", 4, "MaxSteps", 2, ...
                "Period", 2*pi);
            want = lc(m, full);
            got = testCase.verifyWarning(@() lc(back.Model, loaded), ...
                "phasecont:continuation:thinRerun");
            testCase.verifyEqual(got.U(1, :), want.U(1, :));
        end

        function aThinRuleOtherThanOneOrTwoIsRefusedByTheEngine(testCase)
            m = testCase.model(testCase.Normal);
            base = "{""type"":""IVP"",""tspan"":[0,5],""options"":{}";
            for bad = ["3", "0", "1.5", """1"""]
                problem = base + ",""thin"":0.001,""thin_rule"":" + bad + "}";
                testCase.verifyError(@() phasecont.internal.runLoop(m, ...
                    problem, [0.5; 0], 1), "phasecont:engine:badProblem", ...
                    "thin_rule " + bad);
            end
            % The rule means nothing without thin.
            testCase.verifyError(@() phasecont.internal.runLoop(m, ...
                base + ",""thin_rule"":1}", [0.5; 0], 1), ...
                "phasecont:engine:badProblem");
            % Both rules and no rule are accepted.
            for good = ["", ",""thin_rule"":1", ",""thin_rule"":2"]
                out = phasecont.internal.runLoop(m, base + ",""thin"":0.001" ...
                    + good + "}", [0.5; 0], 1);
                testCase.verifyEqual(out.Status.state, "done");
            end
            % In a session file the same refusal shows as a failed run.
            S = phasecont.internal.sessionCodec.readFile(testCase.v100Fixture());
            file = testCase.withProblem(S, @(p) replace(p, ...
                ",""thin"":0.001", ",""thin"":0.001,""thin_rule"":3"));
            r = testCase.verifyWarning(@() phasecont.session.replay(file), ...
                "phasecont:session:runFailed");
            testCase.verifyFalse(r.Pass);
        end

        function replayProblemAddsRuleOneOnlyToAThinnedProblemWithoutARule(testCase)
            f = @phasecont.internal.replayProblem;
            old = "{""type"":""IVP"",""tspan"":[0,10],""options"":{},""thin"":0.001}";
            testCase.verifyEqual(f(old), ...
                "{""type"":""IVP"",""tspan"":[0,10],""options"":{},""thin"":0.001,""thin_rule"":1}");
            testCase.verifyEqual(f(old + newline), ...
                extractBefore(old, strlength(old)) + ",""thin_rule"":1}" + newline);
            for same = [ ...
                    "{""type"":""IVP"",""tspan"":[0,10],""thin"":0.001,""thin_rule"":2}", ...
                    "{""type"":""IVP"",""tspan"":[0,10],""thin"":0.001,""thin_rule"":1}", ...
                    "{""type"":""IVP"",""tspan"":[0,10],""options"":{}}", ...
                    "{""type"":""EP"",""free"":""a""}", ...
                    "{""max_newton"":50}", "[1,2]", "not json", ""]
                testCase.verifyEqual(f(same), same);
            end
        end
    end
end
