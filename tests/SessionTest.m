classdef SessionTest < matlab.unittest.TestCase
    % Tests phasecont.Session and phasecont.session.replay on the
    % Morris-Lecar diagram of the P7b acceptance test: a branch of
    % equilibria in I, the cycles from its Hopf point, the LPC and H curves
    % in (I, phi), a trajectory and a Newton solve. Every test loads pckern,
    % so the suite needs the MEX binary. The file format itself is tested
    % without it in SessionFormatTest.

    properties (Constant)
        MorrisLecar = "par I=100,phi=0.04" + newline + ...
            "par C=20,gL=2,gK=8,gCa=4.4" + newline + ...
            "par vL=-60,vK=-84,vCa=120" + newline + ...
            "par v1=-1.2,v2=18,v3=2,v4=30" + newline + ...
            "minf=0.5*(1+tanh((v-v1)/v2))" + newline + ...
            "winf=0.5*(1+tanh((v-v3)/v4))" + newline + ...
            "tauw=1/cosh((v-v3)/(2*v4))" + newline + ...
            "v'=(I-gL*(v-vL)-gK*w*(v-vK)-gCa*minf*(v-vCa))/C" + newline + ...
            "w'=phi*(winf-w)/tauw" + newline + ...
            "init v=-20,w=0.1" + newline + "done" + newline
        Decay = "par a=1" + newline + "x'=-a*x" + newline + ...
            "init x=1" + newline + "done" + newline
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
            if nargin < 3
                ev = "jit";
            end
            m = phasecont.Model.fromSource(text, Evaluator = ev);
            testCase.addTeardown(@() delete(m));
        end

        function rec = withChange(~, rec, field, value)
            % A copy of a RunRecord with one field replaced.
            f = struct("Kind", rec.Kind, "Problem", rec.Problem, ...
                "U0", rec.U0, "P", rec.P, "ModelSha", rec.ModelSha, ...
                "Type", rec.Type, "Free", rec.Free, "Grid", rec.Grid, ...
                "N", rec.N, "Json", rec.Json, "Points", {rec.Points}, ...
                "Specials", {rec.Specials}, "Stride", rec.Stride);
            f.(field) = value;
            rec = phasecont.internal.RunRecord(f);
        end

        function file = writeChanged(testCase, m, S, name)
            % Write the records and items of S back out through the codec,
            % for the tests that change a stored run first.
            file = fullfile(testCase.Dir, name);
            header = struct("Created", "2026-11-01T00:00:00Z", ...
                "EngineName", "pckern", "EngineVersion", "x", ...
                "Platform", string(computer("arch")), "Matlab", "2026b");
            model = struct("Name", "model.ode", "Source", m.Source, ...
                "Sha256", m.SourceSha256, "Evaluator", m.Evaluator);
            phasecont.internal.sessionCodec.writeFile(file, header, model, ...
                S.Records, S.Items);
        end

        function [m, items] = diagram(testCase, ev)
            % The Morris-Lecar diagram: Newton solve, EP branch in I, LC
            % branch from the first Hopf point, LPC and H curves in
            % (I, phi) and one trajectory.
            m = testCase.model(testCase.MorrisLecar, ev);
            eq = phasecont.equilibrium(m, [-20 0.1], ...
                Params = struct(I = 80, phi = 0.04));
            rest = phasecont.equilibrium(m, [-60 0], ...
                Params = struct(I = 0, phi = 0.04));
            ep = phasecont.continuation(m, rest, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            h = ep.points("H");
            testCase.assertNotEmpty(h, "the EP branch has no Hopf point");
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "I", ...
                NTST = 40, NCOL = 4, Bounds = [80 120], Hmax = 0.5, ...
                MaxNewton = 15, MaxSteps = 300);
            fold = lc.points("LPC");
            testCase.assertNotEmpty(fold, "the LC branch has no fold of cycles");
            lpc = phasecont.continuation(m, fold(1), Type = "LPC", ...
                Free = ["I" "phi"], Bounds = [0.02 0.06], Hmax = 0.5, ...
                MaxNewton = 15, MaxSteps = 100);
            hopf = phasecont.continuation(m, h(1), Type = "H", ...
                Free = ["I" "phi"], Bounds = [0.02 0.06], Hmax = 0.5, ...
                MaxNewton = 15, MaxSteps = 200);
            tr = phasecont.simulate(m, [-20 0.1], [0 300], ...
                Params = struct(I = 100, phi = 0.04));
            items = {eq, ep, lc, lpc, hopf, tr};
        end

        function file = sessionWithEvaluator(testCase, ev, name)
            % A session file of the decay model whose model block records
            % the evaluator string EV, written without building EV.
            m = testCase.model(testCase.Decay, "jit");
            tr = phasecont.simulate(m, 1, [0 2]);
            file = fullfile(testCase.Dir, name + ".pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            text = string(fileread(file, Encoding = "UTF-8"));
            text = regexprep(text, '"evaluator":\s*"jit"', ...
                '"evaluator": "' + ev + '"', "once");
            fid = fopen(file, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
        end

        function has = haveCompiler(~)
            has = ~isempty(mex.getCompilerConfigurations("C", "Selected"));
        end

        function needCompiler(testCase)
            testCase.assumeTrue(testCase.haveCompiler(), ...
                "no mex C compiler is selected (run mex -setup C)");
        end

        function codegenJit(testCase)
            old = phasecont.config("Codegen");
            testCase.addTeardown(@() phasecont.config("Codegen", old));
            phasecont.config("Codegen", "jit");
        end

        function codegenAot(testCase)
            old = phasecont.config("Codegen");
            testCase.addTeardown(@() phasecont.config("Codegen", old));
            phasecont.config("Codegen", "aot");
        end

        function noAotBuild(testCase)
            % Any AOT build from here on reaches the hook, which throws, so
            % Model.compileAot warns with phasecont:aot:compile. The hook
            % runs before the cache lookup, so a cached library cannot hide
            % a build.
            testCase.addTeardown(@() phasecont.internal.aotHook([]));
            phasecont.internal.aotHook(@(~) error("SessionTest:aotBuild", ...
                "an AOT build started"));
        end

        function verifySameItem(testCase, a, b)
            % The loaded item B has the numbers of the original A.
            testCase.verifyClass(b, class(a));
            switch class(a)
                case "phasecont.Branch"
                    testCase.verifyEqual(b.Type, a.Type);
                    testCase.verifyEqual(b.Free, a.Free);
                    testCase.verifyEqual(b.Stop, a.Stop);
                    testCase.verifyEqual(b.NTST, a.NTST);
                    testCase.verifyEqual(b.NCOL, a.NCOL);
                    for name = ["Alpha" "U" "Eigenvalues" "P" "Period" ...
                            "Mesh" "Tests" "Codim2"]
                        testCase.verifyEqual(b.(name), a.(name), name);
                    end
                    testCase.verifyEqual(b.Stable, a.Stable);
                    testCase.verifyEqual(b.Codim2Labels, a.Codim2Labels);
                    testCase.verifyEqual([b.Specials.Label], [a.Specials.Label]);
                    testCase.verifyEqual([b.Specials.Index], [a.Specials.Index]);
                    for k = 1:numel(a.Specials)
                        testCase.verifyEqual(b.Specials(k).U, a.Specials(k).U);
                    end
                case "phasecont.Trajectory"
                    testCase.verifyEqual(b.T, a.T);
                    testCase.verifyEqual(b.X, a.X);
                    testCase.verifyEqual(b.X0, a.X0);
                    testCase.verifyEqual(b.TSpan, a.TSpan);
                    testCase.verifyEqual(b.P, a.P);
                    testCase.verifyEqual(b.Stop, a.Stop);
                case "phasecont.Point"
                    testCase.verifyEqual(b.U, a.U);
                    testCase.verifyEqual(b.P, a.P);
                    testCase.verifyEqual(b.Eigenvalues, a.Eigenvalues);
                    testCase.verifyEqual(b.Label, a.Label);
            end
        end
    end

    methods (Test)
        function theMorrisLecarDiagramSurvivesARoundTrip(testCase, Evaluator)
            [m, items] = testCase.diagram(Evaluator);
            s = phasecont.Session(m, items);
            file = fullfile(testCase.Dir, "ml_" + Evaluator + ".pcsession.json");
            save(s, file);
            testCase.verifyTrue(isfile(file));

            back = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyEqual(back.Model.SourceSha256, m.SourceSha256);
            testCase.verifyEqual(back.Model.Evaluator, m.Evaluator);
            testCase.verifyNumElements(back.Items, numel(items));
            for k = 1:numel(items)
                testCase.verifySameItem(items{k}, back.Items{k});
            end

            % The loaded items have run records again, so a second save
            % writes the same runs.
            file2 = fullfile(testCase.Dir, "ml_again_" + Evaluator + ".pcsession.json");
            save(back, file2);
            a = phasecont.internal.sessionCodec.readFile(file);
            b = phasecont.internal.sessionCodec.readFile(file2);
            testCase.verifyEqual(numel(b.Records), numel(a.Records));
            testCase.verifyEqual(b.Items, a.Items);
            for k = 1:numel(a.Records)
                testCase.verifyEqual(b.Records{k}.Problem, a.Records{k}.Problem);
                testCase.verifyEqual(b.Records{k}.Json, a.Records{k}.Json);
            end
        end

        function aCompressedSaveKeepsEveryBit(testCase)
            % SPEC 8af-4: Compress=true (the default) writes xor1 blocks
            % and version 2; Compress=false writes f64le and version 1.
            % Both read back to the same bits.
            [m, items] = testCase.diagram("jit");
            s = phasecont.Session(m, items);
            packed = fullfile(testCase.Dir, "ml_xor1.pcsession.json");
            plain = fullfile(testCase.Dir, "ml_f64le.pcsession.json");
            save(s, packed);
            save(s, plain, Compress = false);
            tp = string(fileread(packed));
            tf = string(fileread(plain));
            testCase.verifySubstring(tp, '"xor1"');
            testCase.verifySubstring(tp, '"version": 2');
            testCase.verifyFalse(contains(tf, '"xor1"'));
            testCase.verifySubstring(tf, '"version": 1');
            testCase.verifyLessThan(strlength(tp), strlength(tf));

            a = phasecont.internal.sessionCodec.readFile(packed);
            b = phasecont.internal.sessionCodec.readFile(plain);
            bits = @(x) typecast(x(:), "uint64");
            testCase.verifyEqual(numel(a.Records), numel(b.Records));
            for k = 1:numel(a.Records)
                ra = a.Records{k};
                rb = b.Records{k};
                testCase.verifyEqual(bits(ra.U0), bits(rb.U0));
                testCase.verifyEqual(bits(ra.P), bits(rb.P));
                if ra.Kind == "equilibrium"
                    testCase.verifyEqual(bits(ra.Result.U), bits(rb.Result.U));
                    testCase.verifyEqual(bits(real(ra.Result.Eigenvalues)), ...
                        bits(real(rb.Result.Eigenvalues)));
                    testCase.verifyEqual(bits(imag(ra.Result.Eigenvalues)), ...
                        bits(imag(rb.Result.Eigenvalues)));
                    continue
                end
                for j = 1:numel(rb.Points)
                    testCase.verifyEqual(size(ra.Points{j}), size(rb.Points{j}));
                    testCase.verifyEqual(bits(ra.Points{j}), bits(rb.Points{j}));
                    testCase.verifyEqual(bits(ra.Specials{j}), bits(rb.Specials{j}));
                end
            end

            back = phasecont.Session.load(packed);
            testCase.addTeardown(@() delete(back.Model));
            for k = 1:numel(items)
                testCase.verifySameItem(items{k}, back.Items{k});
            end
        end

        function anXor1BlockInVersion1IsABadFile(testCase)
            m = testCase.model(testCase.Decay, "jit");
            tr = phasecont.simulate(m, 1, [0 2]);
            file = fullfile(testCase.Dir, "xor1_v1.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            text = string(fileread(file, Encoding = "UTF-8"));
            testCase.assertSubstring(text, '"xor1"');
            text = replace(text, '"version": 2', '"version": 1');
            fid = fopen(file, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
            try
                phasecont.internal.sessionCodec.readFile(file);
                testCase.verifyFail("readFile accepted xor1 in version 1");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:session:badFile");
                testCase.verifySubstring(err.message, ...
                    'an "xor1" block needs version 2, and this file is version 1');
            end
        end

        function theSharedXor1FixtureReadsTheSameAsInRust(testCase)
            % tests/+fixtures/xor1_block.json was written by pc-cli; the
            % Rust test the_shared_xor1_fixture_is_what_both_sides_write
            % reads the same file. Distinct columns catch a transposed side.
            root = fileparts(fileparts(mfilename("fullpath")));
            fx = jsondecode(fileread(fullfile(root, "tests", "+fixtures", ...
                "xor1_block.json")));
            want = [1 10 100; 2 20 200];
            got = phasecont.internal.sessionCodec.decode(fx, 2);
            testCase.verifyEqual(typecast(got(:), "uint64"), typecast(want(:), "uint64"));
            testCase.verifySize(got, [2 3]);
            [s, coded] = phasecont.internal.sessionCodec.encode(want, true);
            testCase.verifyTrue(coded);
            testCase.verifyEqual(s.shape, [2 3]);
            testCase.verifyEqual(s.xor1, string(fx.xor1));
            testCase.verifyError(@() phasecont.internal.sessionCodec.decode(fx, 1), ...
                "phasecont:session:badFile");
        end

        function badXor1BytesAreABadFile(testCase)
            % Strict decoding (SPEC 8af-4): trailing bytes, a truncated
            % value and a byte count outside n..9n are refused.
            good = phasecont.internal.sessionCodec.encode([1 2 3; 4 5 6], true);
            bytes = matlab.net.base64decode(char(good.xor1));
            cases = {[bytes uint8(0)], bytes(1:end-1), zeros(1, 5, "uint8"), ...
                zeros(1, 55, "uint8")};
            for k = 1:numel(cases)
                s = struct("shape", [2 3], ...
                    "xor1", string(matlab.net.base64encode(cases{k})));
                testCase.verifyError(@() phasecont.internal.sessionCodec.decode(s, 2), ...
                    "phasecont:session:badFile", sprintf("case %d", k));
            end
            both = good;
            both.f64le = "";
            testCase.verifyError(@() phasecont.internal.sessionCodec.decode(both, 2), ...
                "phasecont:session:badFile");
        end

        function aLibraryWithoutTheCodecIsALoadError(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            fixtures.testGateway(testCase, root, fixtures.binFolder(root));
            % A table that ends before codec, as an older pckern library
            % would have. debug_struct_size makes the gateway see the table
            % that short; it tests the gateway's check, not a real old
            % library. 192 is offsetof(pc_api_v1_t, codec) in pckern.h.
            m = testCase.model(testCase.Decay, "jit");
            tr = phasecont.simulate(m, 1, [0 2]);
            s = phasecont.Session(m, {tr});
            packed = fullfile(testCase.Dir, "old_lib.pcsession.json");
            save(s, packed);
            pckern("debug_struct_size", 192);
            testCase.addTeardown(@() pckern("debug_struct_size", 0));
            testCase.verifyError(@() pckern("codec", "encode", 1), ...
                "phasecont:engine:load");
            testCase.verifyError(@() save(s, fullfile(testCase.Dir, "x.json")), ...
                "phasecont:engine:load");
            testCase.verifyError(@() phasecont.internal.sessionCodec.readFile(packed), ...
                "phasecont:engine:load");
            plain = fullfile(testCase.Dir, "old_lib_plain.pcsession.json");
            save(s, plain, Compress = false);
            S = phasecont.internal.sessionCodec.readFile(plain);
            testCase.verifyNumElements(S.Records, 1);
        end

        function replayReproducesEveryRun(testCase, Evaluator)
            [m, items] = testCase.diagram(Evaluator);
            file = fullfile(testCase.Dir, "replay_" + Evaluator + ".pcsession.json");
            save(phasecont.Session(m, items), file);
            r = phasecont.session.replay(file);
            testCase.verifyNumElements(r, 6);
            testCase.verifyEqual([r.Kind], ...
                ["equilibrium" "continuation" "continuation" ...
                "continuation" "continuation" "simulate"]);
            testCase.verifyEqual([r.Type], ["" "EP" "LC" "LPC" "H" "IVP"]);
            testCase.verifyTrue(all([r.Pass]), "a run did not reproduce");
            testCase.verifyTrue(all([r.LabelsMatch]));
            testCase.verifyTrue(all([r.StopMatch]));
            testCase.verifyLessThanOrEqual(max([r.MaxRelDiff]), 1e-8);
            for k = 1:numel(r)
                testCase.verifyEqual(r(k).Rows.New, r(k).Rows.Stored);
            end
            % The same engine on the same machine repeats bit for bit.
            testCase.verifyTrue(all([r.Identical]), ...
                "a replay on the same machine should be bit-exact");
        end

        function replayReportsAChangedRow(testCase)
            m = testCase.model(testCase.Decay);
            tr = phasecont.simulate(m, 1, [0 2]);
            file = fullfile(testCase.Dir, "decay.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            rec = S.Records{1};
            f = struct("Kind", rec.Kind, "Problem", rec.Problem, ...
                "U0", rec.U0, "P", rec.P, "ModelSha", rec.ModelSha, ...
                "Type", rec.Type, "Free", rec.Free, "Grid", rec.Grid, ...
                "N", rec.N, "Json", rec.Json, "Points", {rec.Points}, ...
                "Specials", {rec.Specials}, "Stride", rec.Stride);
            f.Points{1}(end, end) = f.Points{1}(end, end) + 1e-3;
            S.Records{1} = phasecont.internal.RunRecord(f);

            % Write the changed rows through the codec and replay them.
            changed = fullfile(testCase.Dir, "decay_changed.pcsession.json");
            header = struct("Created", "2026-11-01T00:00:00Z", ...
                "EngineName", "pckern", "EngineVersion", "x", ...
                "Platform", string(computer("arch")), "Matlab", "2026b");
            model = struct("Name", "decay.ode", "Source", m.Source, ...
                "Sha256", m.SourceSha256, "Evaluator", m.Evaluator);
            phasecont.internal.sessionCodec.writeFile(changed, header, model, ...
                S.Records, S.Items);
            r = phasecont.session.replay(changed);
            testCase.verifyFalse(r.Pass);
            testCase.verifyFalse(r.Identical);
            testCase.verifyGreaterThan(r.MaxRelDiff, 1e-6);
            loose = phasecont.session.replay(changed, Tol = 1);
            testCase.verifyTrue(loose.Pass);
            testCase.verifyFalse(loose.Identical);
        end

        function aRunThatCannotBeRerunDoesNotStopTheOthers(testCase)
            m = testCase.model(testCase.Decay);
            tr1 = phasecont.simulate(m, 1, [0 2]);
            tr2 = phasecont.simulate(m, 2, [0 1]);
            file = fullfile(testCase.Dir, "two.pcsession.json");
            save(phasecont.Session(m, {tr1, tr2}), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            S.Records{1} = testCase.withChange(S.Records{1}, ...
                "Problem", regexprep(S.Records{1}.Problem, ...
                '"tspan":\[[^\]]*\]', '"tspan":[0,0]'));
            changed = testCase.writeChanged(m, S, "two_changed.pcsession.json");
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "phasecont:session:runFailed"));
            lastwarn("");
            r = phasecont.session.replay(changed);
            [~, id] = lastwarn;
            testCase.verifyEqual(string(id), "phasecont:session:runFailed");
            testCase.verifySize(r, [1 2]);
            testCase.verifyFalse(r(1).Pass);
            testCase.verifyEqual(r(1).Kind, "simulate");
            testCase.verifyTrue(r(2).Pass);
        end

        function loadRejectsARecordWithNoPoints(testCase)
            m = testCase.model(testCase.Decay);
            tr = phasecont.simulate(m, 1, [0 2]);
            file = fullfile(testCase.Dir, "empty.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            S.Records{1} = testCase.withChange(S.Records{1}, ...
                "Points", {zeros(0, S.Records{1}.Stride)});
            changed = testCase.writeChanged(m, S, "empty_changed.pcsession.json");
            testCase.verifyError(@() phasecont.Session.load(changed), ...
                "phasecont:session:badFile");
        end

        function loadPadsTheRowsOfAVersion1CurveOfCycles(testCase)
            % A v1.0.0-preview LPC record has no CPC and R1 rows. The load pads them
            % with NaN and keeps the numbers of the other tests.
            [m, items] = testCase.diagram("jit");
            file = fullfile(testCase.Dir, "v1.pcsession.json");
            save(phasecont.Session(m, items), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            k = find(cellfun(@(r) r.Type == "LPC", S.Records));
            testCase.assertNumElements(k, 1);
            rec = S.Records{k};
            % The tail of an LPC row is [LPPD LPNS CPC R1 h iters].
            keep = setdiff(1:rec.Stride, rec.Stride - [3 2]);
            narrow = @(c) cellfun(@(x) x(keep, :), c, "UniformOutput", false);
            json = regexprep(string(rec.Json), '"stride":\d+', ...
                """stride"":" + (rec.Stride - 2));
            rec = testCase.withChange(rec, "Points", narrow(rec.Points));
            rec = testCase.withChange(rec, "Specials", narrow(rec.Specials));
            rec = testCase.withChange(rec, "Json", json);
            rec = testCase.withChange(rec, "Stride", rec.Stride - 2);
            S.Records{k} = rec;
            changed = testCase.writeChanged(m, S, "v1_changed.pcsession.json");
            back = phasecont.Session.load(changed);
            old = items{4};
            new = back.Items{4};
            testCase.verifyEqual(new.Type, "LPC");
            testCase.verifyEqual(new.Alpha, old.Alpha);
            testCase.verifyEqual(new.U, old.U);
            testCase.verifyEqual(new.Period, old.Period);
            testCase.verifyEqual(new.Codim2(:, 1:2), old.Codim2(:, 1:2));
            testCase.verifyTrue(all(isnan(new.Codim2(:, 3:4)), "all"));
            testCase.verifyEqual(new.Codim2Labels, old.Codim2Labels);
        end

        function aFreeNameOfAModelWithoutParametersIsRefused(testCase)
            % A file can name anything as the free parameter of a run. The
            % name is shown and written by Copy as script, so it has to be
            % one of the model, also when the model has none.
            m = testCase.model(testCase.Decay);
            eq = phasecont.equilibrium(m, 0);
            br = phasecont.continuation(m, eq, Free = "a", Bounds = [0.5 2], ...
                MaxSteps = 20, Hmax = 0.2);
            file = fullfile(testCase.Dir, "free.pcsession.json");
            save(phasecont.Session(m, {br}), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            none = testCase.model("x'=-x" + newline + "init x=1" + newline + "done" + newline);
            rec = testCase.withChange(S.Records{1}, "Free", "a" + newline + "x=1");
            rec = testCase.withChange(rec, "P", zeros(0, 1));
            S.Records{1} = testCase.withChange(rec, "ModelSha", none.SourceSha256);
            changed = testCase.writeChanged(none, S, "free_changed.pcsession.json");
            testCase.verifyError(@() phasecont.Session.load(changed), ...
                "phasecont:session:badFile");
        end

        function aChangedSourceIsAHashMismatch(testCase)
            m = testCase.model(testCase.Decay);
            eq = phasecont.equilibrium(m, 0.5);
            file = fullfile(testCase.Dir, "hash.pcsession.json");
            save(phasecont.Session(m, {eq}), file);
            text = fileread(file);
            bad = replace(text, "x'=-a*x", "x'=-2*a*x");
            testCase.assertNotEqual(bad, text, "the source text was not found");
            changed = fullfile(testCase.Dir, "hash_changed.pcsession.json");
            fid = fopen(changed, "w", "n", "UTF-8");
            fwrite(fid, char(bad), "char");
            fclose(fid);
            testCase.verifyError(@() phasecont.Session.load(changed), ...
                "phasecont:session:hashMismatch");
            testCase.verifyError(@() phasecont.session.replay(changed), ...
                "phasecont:session:hashMismatch");
        end

        function aStateWithoutAnInitialValueSurvivesASession(testCase)
            m = phasecont.Model.fromEquationsOpen(["x' = -x"; "y' = -2*y"], ...
                Init = struct(x = 1));
            testCase.addTeardown(@() delete(m));
            tr = phasecont.simulate(m, [1 2], [0 1]);
            file = fullfile(testCase.Dir, "open.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            back = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyEqual(back.Model.Init, [1; NaN]);
            testCase.verifyEqual(back.Items{1}.X, tr.X);
            r = phasecont.session.replay(file);
            testCase.verifyTrue(r.Pass);
            % Saving the loaded session keeps the names.
            again = fullfile(testCase.Dir, "open2.pcsession.json");
            save(back, again);
            twice = phasecont.Session.load(again);
            testCase.addTeardown(@() delete(twice.Model));
            testCase.verifyEqual(twice.Model.Init, [1; NaN]);
        end

        function theSettingsOfTheAppAndTheMissingNamesShareOneObject(testCase)
            m = phasecont.Model.fromEquationsOpen(["x' = -x"; "y' = -y"], ...
                Init = struct(x = 1));
            testCase.addTeardown(@() delete(m));
            file = fullfile(testCase.Dir, "both_app.pcsession.json");
            save(phasecont.Session(m, {}), file);
            % What PhasePlane.saveSession does after save.
            phasecont.internal.sessionCodec.appendApp(file, ...
                struct("coordinates", 'polar', "convention", 'math', ...
                "grid", 'none', "window", [-1 1 -2 2]));
            text = string(fileread(file, Encoding = "UTF-8"));
            testCase.verifyEqual(count(text, """app"""), 1);
            app = phasecont.internal.sessionCodec.readApp(file);
            testCase.verifyEqual(string(app.coordinates), "polar");
            testCase.verifyEqual(app.window(:).', [-1 1 -2 2]);
            testCase.verifyEqual(string(app.missing_init), "y");
            back = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyEqual(back.Model.Init, [1; NaN]);
        end

        function aSessionWithEveryInitialValueHasNoAppObject(testCase)
            m = testCase.model(testCase.Decay);
            file = fullfile(testCase.Dir, "full.pcsession.json");
            save(phasecont.Session(m, {}), file);
            text = string(fileread(file, Encoding = "UTF-8"));
            testCase.verifyFalse(contains(text, """app"""));
            testCase.verifyTrue(endsWith(text, "}" + newline));
        end

        function aPointFromABranchHasNoRecord(testCase)
            m = testCase.model(testCase.MorrisLecar);
            rest = phasecont.equilibrium(m, [-60 0], ...
                Params = struct(I = 0, phi = 0.04));
            ep = phasecont.continuation(m, rest, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            testCase.verifyError(@() phasecont.Session(m, {h(1)}), ...
                "phasecont:session:noRecord");
            testCase.verifyError(@() phasecont.Session(m, {42}), ...
                "phasecont:session:badRecord");
            % The branch itself saves.
            s = phasecont.Session(m, {ep});
            testCase.verifyNumElements(s.Items, 1);
        end

        function anItemOfAnotherModelIsRejected(testCase)
            m1 = testCase.model(testCase.MorrisLecar);
            m2 = testCase.model(testCase.Decay);
            eq = phasecont.equilibrium(m2, 0.5);
            testCase.verifyError(@() phasecont.Session(m1, {eq}), ...
                "phasecont:session:modelMismatch");
        end

        function branchesOfOneRunAreStoredOnce(testCase)
            m = testCase.model(testCase.MorrisLecar);
            rest = phasecont.equilibrium(m, [-60 0], ...
                Params = struct(I = 0, phi = 0.04));
            ep = phasecont.continuation(m, rest, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            eq = phasecont.equilibrium(m, [-20 0.1], ...
                Params = struct(I = 80, phi = 0.04));
            % The same item twice is one run with two entries.
            s = phasecont.Session(m, {ep, eq, ep});
            file = fullfile(testCase.Dir, "once.pcsession.json");
            save(s, file);
            S = phasecont.internal.sessionCodec.readFile(file);
            testCase.verifyNumElements(S.Records, 2);
            testCase.verifyEqual(S.Items, [1 1; 2 0; 1 1]);
            back = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyNumElements(back.Items, 3);
        end

        function aLoadedSessionBuildsWithAnotherEvaluator(testCase)
            m = testCase.model(testCase.Decay, "jit");
            tr = phasecont.simulate(m, 1, [0 2]);
            file = fullfile(testCase.Dir, "ev.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            back = phasecont.Session.load(file, Evaluator = "fallback");
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyEqual(back.Model.Evaluator, "fallback");
            testCase.verifyEqual(back.Items{1}.X, tr.X);
            r = phasecont.session.replay(file, Evaluator = "fallback");
            testCase.verifyTrue(r.Pass);
        end
        function aFileThatRecordsAotStartsNoCompiler(testCase)
            % A session file is data, so no value in it may start a C
            % compiler. A file that records "aot" loads and replays on the
            % evaluator phasecont.config("Codegen") names, and the AOT route
            % never runs, so it cannot warn with phasecont:aot:*.
            testCase.codegenJit();
            file = testCase.sessionWithEvaluator("aot", "recorded_aot");
            testCase.noAotBuild();
            back = testCase.verifyWarningFree(@() phasecont.Session.load(file));
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyEqual(back.Model.Evaluator, "jit");
            testCase.verifyEqual(back.Model.AotInfo.Library, "");
            r = testCase.verifyWarningFree(@() phasecont.session.replay(file));
            testCase.verifyTrue(r.Pass);
            % The hook catches a build: a load that asks for AOT warns, with
            % or without a compiler, so the checks above are not empty.
            aot = testCase.verifyWarning( ...
                @() phasecont.Session.load(file, Evaluator = "aot"), ...
                "phasecont:aot:compile");
            testCase.addTeardown(@() delete(aot.Model));
            testCase.verifyEqual(aot.Model.Evaluator, "jit");
        end

        function theRecordedFallbackAndJitAreHonoured(testCase)
            % Codegen "aot" would build a library if the recorded value were
            % ignored, and the hook turns that build into a warning.
            testCase.codegenAot();
            testCase.noAotBuild();
            for ev = ["fallback" "jit"]
                file = testCase.sessionWithEvaluator(ev, "recorded_" + ev);
                back = testCase.verifyWarningFree(@() phasecont.Session.load(file));
                testCase.addTeardown(@() delete(back.Model));
                testCase.verifyEqual(back.Model.Evaluator, ev);
            end
        end

        function anUnknownEvaluatorIsABadFile(testCase)
            for ev = ["evil" "" "AOT" "gpu"]
                file = testCase.sessionWithEvaluator(ev, "bad_" + matlab.lang.makeValidName("e" + ev));
                testCase.verifyError(@() phasecont.Session.load(file), ...
                    "phasecont:session:badFile");
                testCase.verifyError(@() phasecont.session.replay(file), ...
                    "phasecont:session:badFile");
            end
        end

        function anAotSessionReplaysOnTheJit(testCase)
            % The AOT library and the JIT agree within 4 ulp, so a diagram
            % recorded on AOT replays on the JIT at the default Tol. Runs
            % where mex has a compiler, which covers MSVC on Windows.
            testCase.needCompiler();
            testCase.codegenJit();
            [m, items] = testCase.diagram("aot");
            testCase.assertEqual(m.Evaluator, "aot");
            file = fullfile(testCase.Dir, "aot_diagram.pcsession.json");
            save(phasecont.Session(m, items), file);
            % The replay builds no library: the hook would make it warn.
            testCase.noAotBuild();
            r = testCase.verifyWarningFree(@() phasecont.session.replay(file));
            testCase.verifyNumElements(r, 6);
            testCase.verifyTrue(all([r.Pass]), "a run did not reproduce on the JIT");
            testCase.verifyTrue(all([r.LabelsMatch]));
            testCase.verifyTrue(all([r.StopMatch]));
        end

        % Hardening item B5: a hook that throws during the second of three
        % runs. The replay keeps going (phasecont:session:runFailed names the
        % hook's message), frees the failed run and the next replay is whole.
        function aHookErrorInOneRunOfAReplayLeavesTheOthersAndNoLiveRun(testCase)
            m = testCase.model(testCase.Decay, "jit");
            trs = {phasecont.simulate(m, 1, [0 2]), ...
                phasecont.simulate(m, 2, [0 2]), phasecont.simulate(m, 3, [0 2])};
            file = fullfile(testCase.Dir, "hook3.pcsession.json");
            save(phasecont.Session(m, trs), file);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "phasecont:session:runFailed"));
            runs = 0;
            last = "";
            thrown = uint64(0);
            phasecont.internal.pollHook(@hook);
            lastwarn("");
            r = phasecont.session.replay(file);
            [msg, id] = lastwarn;
            phasecont.internal.pollHook([]);
            testCase.verifyEqual(string(id), "phasecont:session:runFailed");
            testCase.verifySubstring(string(msg), "hook boom");
            testCase.verifySize(r, [1 3]);
            testCase.verifyEqual([r.Pass], [true false true]);
            testCase.assertNotEqual(thrown, uint64(0));
            testCase.verifyError(@() pckern("run_poll", thrown), ...
                "phasecont:engine:badHandle");

            again = phasecont.session.replay(file);
            testCase.verifyTrue(all([again.Pass]));
            testCase.verifyTrue(all([again.Identical]));

            function hook(run, st)
                % A new run starts when the last poll did not say running.
                if last ~= "running"
                    runs = runs + 1;
                end
                last = st.state;
                if runs == 2
                    thrown = run.Id;
                    runs = 99;
                    last = "";
                    error("SessionTest:hookBoom", "hook boom");
                end
            end
        end
    end
end
