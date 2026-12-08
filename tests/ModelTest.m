classdef ModelTest < matlab.unittest.TestCase
    % Tests phasecont.Model: loading, rhs, errors, save and load.

    properties (Constant)
        Lorenz = "par s=10, r=28, b=2.6666666666666665" + newline + ...
            "init x=1,y=1,z=1" + newline + ...
            "x'=s*(y-x)" + newline + ...
            "y'=x*(r-z)-y" + newline + ...
            "z'=x*y-b*z" + newline + "done" + newline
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
        function f = write(testCase, name, text)
            f = fullfile(testCase.Dir, name);
            fid = fopen(f, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
        end

        function verifyLimitError(testCase, f, where, what)
            % Loading f raises phasecont:engine:model with the error of a
            % lexer limit: the file, then `where`, and a message with `what`.
            try
                phasecont.Model(f);
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:model");
                testCase.verifyTrue(startsWith(string(err.message), string(f) + where), ...
                    err.message);
                testCase.verifySubstring(string(err.message), what);
            end
        end
    end

    methods (Test)
        function lorenzProperties(testCase, Evaluator)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f, Evaluator = Evaluator);
            testCase.verifyEqual(m.Variables, ["x" "y" "z"]);
            testCase.verifyEqual(m.Parameters, ["s" "r" "b"]);
            testCase.verifyEqual(m.ParameterValues, [10; 28; 2.6666666666666665]);
            testCase.verifyEqual(m.Init, [1; 1; 1]);
            testCase.verifyEqual(m.File, string(f));
            testCase.verifyEqual(m.Source, testCase.Lorenz);
            testCase.verifyEqual(m.Evaluator, string(Evaluator));
            testCase.verifyNotEqual(m.Id, uint64(0));
            testCase.verifySize(m.Diagnostics, [0 1]);
            testCase.verifyEqual(string(fieldnames(m.Diagnostics))', ...
                ["code" "severity" "file" "line" "col" "end_line" ...
                 "end_col" "message" "fix_it" "notes"]);
        end

        function paramVectorChecks(testCase)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f);
            bad = "phasecont:model:badParameter";
            testCase.verifyError(@() m.paramVector(struct(r = NaN)), bad);
            testCase.verifyError(@() m.paramVector(struct(r = Inf)), bad);
            testCase.verifyError(@() m.paramVector([1 2]), bad);
            testCase.verifyError(@() m.paramVector([]), bad);
            testCase.verifyError(@() m.paramVector([1 2 NaN]), bad);
            testCase.verifyError(@() m.paramVector([1 2 Inf]), bad);
            testCase.verifyError(@() m.paramVector([1 2 3i]), bad);
            testCase.verifyError(@() m.paramVector(ones(3)), bad);
            testCase.verifyError(@() m.paramVector("abc"), bad);
            p = m.paramVector([1 2 3]);
            testCase.verifyEqual(p, [1; 2; 3]);
            testCase.verifyEqual(m.paramVector(int8([1 2 3])), [1; 2; 3]);
            testCase.verifyEqual(m.paramVector(struct(r = 5)), [10; 5; 8/3]);
        end

        function relativeFileIsResolved(testCase)
            testCase.write("rel.ode", testCase.Lorenz);
            old = cd(testCase.Dir);
            restore = onCleanup(@() cd(old));
            m = phasecont.Model("rel.ode");
            clear restore
            testCase.verifyTrue(endsWith(m.File, "rel.ode"));
            testCase.verifyTrue(strlength(m.File) > strlength("rel.ode"));
        end

        function tablesOverTheLimitAreRefused(testCase)
            % 5 tables of 1000000 points are 5000000 points in all, over the
            % engine limit of 4000000 (SPEC 8aj).
            text = "table t[1..5] % 1000000 0 1 x" + newline + ...
                "x'=-x" + newline + "done" + newline;
            f = testCase.write("bigtables.ode", text);
            err = [];
            try
                phasecont.Model(f);
            catch err
            end
            testCase.verifyNotEmpty(err, "the model loaded");
            if ~isempty(err)
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:engine:model");
                testCase.verifySubstring(string(err.message), "the limits are");
            end
        end

        function rhsMatchesFormula(testCase, Evaluator)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f, Evaluator = Evaluator);
            s = 10; r = 28; b = 2.6666666666666665;
            x = [1 2 3];
            expected = [s*(x(2)-x(1)); x(1)*(r-x(3))-x(2); x(1)*x(2)-b*x(3)];
            testCase.verifyEqual(m.rhs(x), expected);
            testCase.verifyEqual(m.rhs(x(:)), expected);
            testCase.verifySize(m.rhs(x), [3 1]);
            p = [5 20 1];
            e2 = [p(1)*(x(2)-x(1)); x(1)*(p(2)-x(3))-x(2); x(1)*x(2)-p(3)*x(3)];
            testCase.verifyEqual(m.rhs(x, p), e2);
            r2 = 20;
            e3 = [s*(x(2)-x(1)); x(1)*(r2-x(3))-x(2); x(1)*x(2)-b*x(3)];
            testCase.verifyEqual(m.rhs(x, struct(r = 20)), e3);
        end

        function rhsBatchTakesOnePointPerColumn(testCase, Evaluator)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f, Evaluator = Evaluator);
            X = [1 2 3 -1; 2 0 1 5; 3 4 -2 0.5];
            F = m.rhs(X);
            testCase.verifySize(F, [3 4]);
            for k = 1:4
                testCase.verifyEqual(F(:, k), m.rhs(X(:, k)), AbsTol = 0);
            end
            p = [5 20 1];
            F2 = m.rhs(X, p);
            for k = 1:4
                testCase.verifyEqual(F2(:, k), m.rhs(X(:, k), p), AbsTol = 0);
            end
            % One column is still a column, and a vector is still one point.
            testCase.verifySize(m.rhs(X(:, 1)), [3 1]);
            testCase.verifySize(m.rhs(X(:, [1 2])), [3 2]);
            testCase.verifyError(@() m.rhs(ones(2, 4)), "phasecont:model:badState");
            testCase.verifyError(@() m.rhs(ones(3, 3, 2)), "phasecont:model:badState");
        end

        function rhsBatchOfNoPointsIsEmpty(testCase)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f);
            testCase.verifySize(m.rhs(zeros(3, 0)), [3 0]);
            testCase.verifySize(m.rhs(zeros(3, 0), [5 20 1]), [3 0]);
        end

        function rhsBatchForOneVariableTakesARow(testCase)
            m = phasecont.Model.fromSource("par a=2" + newline + "x'=-a*x" + ...
                newline + "done" + newline);
            testCase.verifyEqual(m.rhs([1 2 3]), [-2 -4 -6]);
            testCase.verifyEqual(m.rhs(2), -4);
        end

        function rhsBatchNeedsTimeForANonAutonomousModel(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=-a*x+sin(t)" + ...
                newline + "done" + newline);
            testCase.verifyError(@() m.rhs([0.5 1]), "phasecont:model:missingTime");
            testCase.verifyEqual(m.rhs([0.5 1], 1, 1.3), [-0.5 -1] + sin(1.3), ...
                AbsTol = 1e-15);
        end

        function sourceHashIsOfTheExactText(testCase)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f);
            testCase.verifyEqual(m.SourceSha256, ...
                "47e45e95194ef01e743344e6395d3729eba964a2982044775674d5cd3d1bb06e");
            crlf = phasecont.Model.fromSource(replace(testCase.Lorenz, newline, ...
                char([13 10])));
            testCase.verifyNotEqual(crlf.SourceSha256, m.SourceSha256);
        end

        function optionsAreAStructOfStrings(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=-a*x" + ...
                newline + "@ total=100, XP=x" + newline + "@ total=200" + ...
                newline + "done" + newline);
            testCase.verifyEqual(m.Options, struct(total = "200", xp = "x"));
            plain = phasecont.Model.fromSource("x'=-x" + newline + "done" + newline);
            testCase.verifyEqual(m.Parameters, "a");
            testCase.verifyEqual(plain.Options, struct());
        end

        function fromSourceKeepsTheName(testCase)
            m = phasecont.Model.fromSource(testCase.Lorenz, Name = "lorenz.ode", ...
                Evaluator = "fallback");
            testCase.verifyEqual(m.File, "lorenz.ode");
            testCase.verifyEqual(m.Source, testCase.Lorenz);
            testCase.verifyEqual(m.Evaluator, "fallback");
            testCase.verifyEqual(m.rhs([1 2 3]), ...
                [10*(2-1); 1*(28-3)-2; 1*2-2.6666666666666665*3]);
            bad = "x'=-x" + newline + "foo(" + newline + "done";
            try
                phasecont.Model.fromSource(bad, Name = "bad.ode");
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:model");
                testCase.verifyTrue(startsWith(string(err.message), "bad.ode:"));
            end
        end

        function argumentErrors(testCase)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f);
            testCase.verifyError(@() m.rhs([1 2]), "phasecont:engine:badArg");
            testCase.verifyError(@() m.rhs([1 2 3], [1 2]), ...
                "phasecont:model:badParameter");
            testCase.verifyError(@() m.rhs([1 2 3], struct(q = 1)), ...
                "phasecont:model:unknownParameter");
            testCase.verifyError(@() m.rhs([1 2 3], struct(r = "a")), ...
                "phasecont:model:badParameter");
        end

        function syntaxErrorNamesTheFile(testCase)
            f = testCase.write("bad.ode", "x'=-x" + newline + "foo(" + newline + "done");
            try
                phasecont.Model(f);
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:model");
                testCase.verifyTrue(startsWith(string(err.message), string(f) + ":2:"));
                testCase.verifyFalse(contains(err.message, "model.ode"));
            end
        end

        function aLimitErrorIsRaisedBeforeAnEarlierError(testCase)
            % Owner decision 6 (2026-12-04): a refused file says why. Each
            % `par a=(` line is a syntax error, which a refused file still
            % reports, before the line limit and before the token limit.
            bad = string(repmat(['par a=(' newline], 1, 100000));
            f = testCase.write("lines.ode", bad + "x'=-x" + newline);
            testCase.verifyLimitError(f, ":100001:1: ", "100000 lines");
            line = ['special' repmat(' 1', 1, 999) newline];
            text = "par a=(" + newline + "par b=(" + newline + ...
                string(repmat(line, 1, 2000)) + "x'=-x" + newline;
            f = testCase.write("tokens.ode", text);
            testCase.verifyLimitError(f, ":2002:", "2000000 tokens");
        end

        function loweringErrorKeepsTheLibraryMessage(testCase)
            f = testCase.write("noeq.ode", "par a=1" + newline + "done" + newline);
            try
                phasecont.Model(f);
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:model");
                testCase.verifyTrue(startsWith(string(err.message), string(f) + ": "));
                testCase.verifyGreaterThan(strlength(err.message), strlength(f) + 3);
            end
        end

        function percentInPathIsNotAFormat(testCase)
            d = fullfile(testCase.Dir, "p%d");
            mkdir(d);
            f = fullfile(d, "bad.ode");
            fid = fopen(f, "w");
            fprintf(fid, "x'=-x\nfoo(\ndone\n");
            fclose(fid);
            try
                phasecont.Model(f);
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifySubstring(err.message, "p%d");
            end
        end

        function missingFile(testCase)
            f = fullfile(testCase.Dir, "nope.ode");
            testCase.verifyError(@() phasecont.Model(f), ...
                "phasecont:model:fileNotFound");
        end

        function parseWarningIsIssued(testCase)
            f = testCase.write("warn.ode", "@ nosuchoption=1" + newline + ...
                "init x=1" + newline + "x'=-x" + newline + "done" + newline);
            testCase.verifyWarning(@() phasecont.Model(f), ...
                "phasecont:model:parseWarning");
            w = warning("off", "phasecont:model:parseWarning");
            restore = onCleanup(@() warning(w));
            m = phasecont.Model(f);
            clear restore
            testCase.verifyGreaterThanOrEqual(numel(m.Diagnostics), 1);
            testCase.verifyEqual(string(m.Diagnostics(1).severity), "warning");
        end

        function recursiveFunctionWarns(testCase)
            % F-4 (SPEC 8af-5): a recursive function is ODE0047, a warning that
            % names the function and the depth cap. The JIT and the fallback
            % evaluator run it (stage 2); the AOT path still refuses.
            f = testCase.write("recursive.ode", "par k=3" + newline + ...
                "pw(x,n)=if(n<1)then(1)else(x*pw(x,n-1))" + newline + ...
                "init x=1.5" + newline + "x'=pw(x,k)" + newline + "done" + newline);
            testCase.verifyWarning(@() phasecont.Model(f, Evaluator = "fallback"), ...
                "phasecont:model:parseWarning");
            w = warning("off", "phasecont:model:parseWarning");
            restore = onCleanup(@() warning(w));
            m = phasecont.Model(f, Evaluator = "fallback");
            testCase.verifyEqual(string({m.Diagnostics.code}), "ODE0047");
            testCase.verifyEqual(string(m.Diagnostics(1).severity), "warning");
            testCase.verifySubstring(string(m.Diagnostics(1).message), "`pw`");
            testCase.verifySubstring(string(m.Diagnostics(1).message), "1,000,000");
            testCase.verifyEqual(m.rhs(1.5), 3.375);
            mj = phasecont.Model(f, Evaluator = "jit");
            testCase.verifyEqual(mj.rhs(1.5), 3.375);
            % With no Evaluator the session option decides, "jit" by default,
            % so the default evaluator runs the model too.
            testCase.assumeEqual(phasecont.config("Codegen"), "jit");
            md = phasecont.Model(f);
            testCase.verifyEqual(md.rhs(1.5), 3.375);
            clear restore
        end

        function recursionCapRaisesNumeric(testCase)
            % SPEC 8af-5, Depth cap: the 1,000,001st active call stops the run
            % with engine:numeric, on the JIT and on the fallback evaluator, in
            % a direct evaluation and in simulate (not a stop reason).
            f = testCase.write("cap.ode", "par k=1000000" + newline + ...
                "s(n)=if(n<1)then(0)else(n+s(n-1))" + newline + ...
                "init x=1" + newline + "x'=-x+0*s(k)" + newline + "done" + newline);
            w = warning("off", "phasecont:model:parseWarning");
            restore = onCleanup(@() warning(w));
            for ev = ["jit" "fallback"]
                m = phasecont.Model(f, Evaluator = ev);
                testCase.verifyError(@() m.rhs(1), "phasecont:engine:numeric", ev);
                testCase.verifyError(@() phasecont.simulate(m, 1, [0 1]), ...
                    "phasecont:engine:numeric", ev);
            end
            clear restore
        end

        function backslashWarningsAreIssued(testCase)
            % XPPAUT 8.2.2 drops text after a backslash and joins the next
            % line, and a backslash in a comment swallows the next line
            % (probes backslash-text and backslash-comment). The model loads
            % as XPPAUT reads it and each case raises parseWarning.
            fText = testCase.write("bs_text.ode", "par a=1" + newline + ...
                "x'=-a*x+\5" + newline + "1" + newline + ...
                "init x=1" + newline + "done" + newline);
            fComment = testCase.write("bs_comment.ode", "par a=1" + newline + ...
                "x'=-a*x" + newline + "# a note \" + newline + "x'=2" + ...
                newline + "init x=1" + newline + "done" + newline);
            for f = [fText fComment]
                testCase.verifyWarning(@() phasecont.Model(f), ...
                    "phasecont:model:parseWarning");
            end
            w = warning("off", "phasecont:model:parseWarning");
            restore = onCleanup(@() warning(w));
            mText = phasecont.Model(fText);
            mComment = phasecont.Model(fComment);
            clear restore
            testCase.verifyEqual(string({mText.Diagnostics.code}), "ODE0075");
            testCase.verifySubstring(string(mText.Diagnostics(1).message), ...
                "drops the text `5`");
            testCase.verifyEqual(string({mComment.Diagnostics.code}), "ODE0076");
            testCase.verifySubstring(string(mComment.Diagnostics(1).message), ...
                "`x'=2`");
            % The text after the backslash is gone, and so is the line after
            % the comment: x' = -a*x + 1 and x' = -a*x.
            testCase.verifyEqual(mText.rhs(2, struct(a = 1)), -1, AbsTol = 4*eps);
            testCase.verifyEqual(mComment.rhs(2, struct(a = 1)), -2, AbsTol = 4*eps);
        end

        function anEmptyParameterVectorMeansTheDefaults(testCase, Evaluator)
            % [] holds the p slot of rhs(x, p, t), so a model that uses t
            % can be called with the default parameters.
            f = testCase.write("na.ode", "par a=2" + newline + "init x=1" + ...
                newline + "x'=-a*x+sin(t)" + newline + "done" + newline);
            m = phasecont.Model(f, Evaluator = Evaluator);
            testCase.verifyEqual(m.rhs(0.5, [], 1.3), m.rhs(0.5, 2, 1.3), AbsTol = 0);
            testCase.verifyEqual(m.rhs(0.5, [], 1.3), -1 + sin(1.3), AbsTol = 4*eps);
            % Autonomous models take it too, and a wrong count still fails.
            g = testCase.write("lorenz.ode", testCase.Lorenz);
            ml = phasecont.Model(g, Evaluator = Evaluator);
            testCase.verifyEqual(ml.rhs([1 2 3], []), ml.rhs([1 2 3]), AbsTol = 0);
            testCase.verifyError(@() ml.rhs([1 2 3], [1 2]), ...
                "phasecont:model:badParameter");
        end

        function nonAutonomousModel(testCase, Evaluator)
            f = testCase.write("na.ode", "par a=1" + newline + "init x=1" + ...
                newline + "x'=-a*x+sin(t)" + newline + "done" + newline);
            m = phasecont.Model(f, Evaluator = Evaluator);
            testCase.verifyFalse(m.Autonomous);
            testCase.verifyClass(m.Autonomous, "logical");
            missing = "phasecont:model:missingTime";
            testCase.verifyError(@() m.rhs(0.5), missing);
            testCase.verifyError(@() m.rhs(0.5, 1), missing);
            try
                m.rhs(0.5);
            catch err
                testCase.verifyEqual(string(err.message), ...
                    m.File + " uses t; call rhs(x, p, t)");
            end
            testCase.verifyEqual(m.rhs(0.5, 1, 1.3), -0.5 + sin(1.3), ...
                AbsTol = 4*eps);
            testCase.verifyEqual(m.rhs(0.5, struct(a = 2), 0), -1);
            bad = "phasecont:model:badTime";
            testCase.verifyError(@() m.rhs(0.5, 1, NaN), bad);
            testCase.verifyError(@() m.rhs(0.5, 1, Inf), bad);
            testCase.verifyError(@() m.rhs(0.5, 1, [1 2]), bad);
            testCase.verifyError(@() m.rhs(0.5, 1, 1i), bad);
            testCase.verifyError(@() m.rhs(0.5, 1, "1"), bad);
            testCase.verifyError(@() m.rhs(0.5, 1, []), bad);
            % Continuation and equilibrium still need an autonomous model.
            testCase.verifyError(@() phasecont.equilibrium(m, 0.5), ...
                "phasecont:engine:nonAutonomous");
            testCase.verifyError(@() phasecont.continuation(m, 0.5, Free = "a"), ...
                "phasecont:engine:nonAutonomous");
        end

        function autonomousModelIgnoresT(testCase, Evaluator)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            m = phasecont.Model(f, Evaluator = Evaluator);
            testCase.verifyTrue(m.Autonomous);
            x = [1 2 3];
            p = [9 25 3];
            testCase.verifyEqual(m.rhs(x, p, 7), m.rhs(x, p));
            testCase.verifyEqual(m.rhs(x, p, -2.5), m.rhs(x, p));
            testCase.verifyError(@() m.rhs(x, p, NaN), ...
                "phasecont:model:badTime");
        end

        function largeFrameJitMatchesFallback(testCase)
            n = 1500; chunk = 100;
            t = "";
            for i = 1:n
                t = t + sprintf("par c%d=%s\n", i, num2str(0.001*i, 17));
            end
            t = t + "init x=0.5" + newline;
            for i = 1:n
                t = t + sprintf("p%d=x*c%d\n", i, i);
            end
            fwd = chunks(1:n, "s");
            rev = chunks(n:-1:1, "r");
            t = t + "x'=x+(" + strjoin(fwd, "+") + ")-(" + strjoin(rev, "+") + ")" + ...
                newline + "done" + newline;
            f = testCase.write("big.ode", t);
            mj = phasecont.Model(f, Evaluator = "jit");
            mf = phasecont.Model(f, Evaluator = "fallback");
            info = engineInfo(mj);
            testCase.verifyGreaterThan(info.jit_max_frame, 4096);
            a = mj.rhs(0.5);
            b = mf.rhs(0.5);
            testCase.verifyTrue(isfinite(a));
            testCase.verifyLessThanOrEqual(abs(a - b), 1e-12 * max(abs(b), 1));

            function names = chunks(idx, tag)
                names = strings(1, 0);
                k = 0;
                for s = 1:chunk:numel(idx)
                    ch = idx(s:min(s+chunk-1, numel(idx)));
                    name = tag + k;
                    t = t + name + "=" + strjoin("p" + ch, "+") + newline;
                    names(end+1) = name; %#ok<AGROW>
                    k = k + 1;
                end
            end
        end

        function saveAndLoad(testCase)
            f = testCase.write("sl.ode", testCase.Lorenz);
            m = phasecont.Model(f);
            holder = struct(model = m); %#ok<NASGU>
            a = fullfile(testCase.Dir, "a.mat");
            b = fullfile(testCase.Dir, "b.mat");
            save(a, "m");
            save(b, "m");
            s = fullfile(testCase.Dir, "s.mat");
            save(s, "holder");
            delete(f);
            la = load(a);
            lb = load(b);
            ls = load(s);
            for loaded = {la.m, lb.m, ls.holder.model}
                n = loaded{1};
                testCase.verifyNotEqual(n.Id, uint64(0));
                testCase.verifyNotEqual(n.Id, m.Id);
                testCase.verifyEqual(n.Variables, m.Variables);
                testCase.verifyEqual(n.Parameters, m.Parameters);
                testCase.verifyEqual(n.ParameterValues, m.ParameterValues);
                testCase.verifyEqual(n.Init, m.Init);
                testCase.verifyEqual(n.File, m.File);
                testCase.verifyEqual(n.Source, m.Source);
                testCase.verifyEqual(n.Evaluator, m.Evaluator);
                testCase.verifyEqual(n.Autonomous, m.Autonomous);
                testCase.verifyTrue(n.Autonomous);
                testCase.verifyEqual(n.rhs([1 2 3]), m.rhs([1 2 3]));
            end
            testCase.verifyNotEqual(la.m.Id, lb.m.Id);
        end

        function saveAndLoadKeepsAutonomousFalse(testCase)
            f = testCase.write("nasl.ode", "par a=1" + newline + "init x=1" + ...
                newline + "x'=-a*x+sin(t)" + newline + "done" + newline);
            m = phasecont.Model(f); %#ok<NASGU>
            file = fullfile(testCase.Dir, "nasl.mat");
            save(file, "m");
            l = load(file);
            testCase.verifyFalse(l.m.Autonomous);
            testCase.verifyEqual(l.m.rhs(0.5, 1, 1.3), -0.5 + sin(1.3), ...
                AbsTol = 4*eps);
        end
    end
end
