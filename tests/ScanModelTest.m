classdef ScanModelTest < matlab.unittest.TestCase
    % Tests phasecont.scanModel, the opt-in safety report of a model file.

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

        function rows = rule(~, R, id)
            rows = R.Findings(R.Findings.Rule == id, :);
        end

        function s = wideTree(~, n)
            % Fixed quantities c0_1..c0_n = sin(t+k), summed in pairs up to
            % one root c<L>_0, with n a power of 2: about 4*n nodes.
            s = "";
            for k = 1:n
                s = s + sprintf("c0_%d=sin(t+%d)\n", k - 1, k);
            end
            level = 0;
            while n > 1
                for k = 0:n/2 - 1
                    s = s + sprintf("c%d_%d=c%d_%d+c%d_%d\n", level + 1, k, ...
                        level, 2*k, level, 2*k + 1);
                end
                level = level + 1;
                n = n / 2;
            end
        end
    end

    methods (Test)
        function displayTextKeepsComparisonAndBreaksAnchor(testCase)
            text = ["x<a/2", "<A href='section'>details</A>"];
            shown = phasecont.internal.displayText(text);
            testCase.verifyEqual(shown(1), text(1));
            testCase.verifyFalse(contains(shown(2), "<A"));
        end

        function displayTextTable(testCase)
            % The documented rule (see displayText.m): a '<' is broken when
            % 'a' or 'A' follows it and then one whitespace character, and
            % for a closing tag '</a'. Ordinary math with '<' stays unchanged.
            brk = string(char(8249));     % U+2039, what the rule puts in place of '<'
            tab = string(char(9));
            nbsp = string(char(160));
            ideo = string(char(12288));
            cases = {
                % must break: every opening tag form with attributes
                "<a href=x>go</a>", brk + "a href=x>go" + brk + "/a>"
                "<a href=""matlab:disp(1)"">x</a>", brk + "a href=""matlab:disp(1)"">x" + brk + "/a>"
                "<a href='matlab:disp(1)'>x", brk + "a href='matlab:disp(1)'>x"
                "<A HREF=matlab:disp(1)>x", brk + "A HREF=matlab:disp(1)>x"
                "<a" + tab + "href=x>", brk + "a" + tab + "href=x>"
                "<a" + newline + "href=x>", brk + "a" + newline + "href=x>"
                "<a" + string(char(13)) + "href=x>", brk + "a" + string(char(13)) + "href=x>"
                "<a" + nbsp + "href=x>", brk + "a" + nbsp + "href=x>"
                "<a" + ideo + "href=x>", brk + "a" + ideo + "href=x>"
                "<a  href = x >", brk + "a  href = x >"
                "<a href", brk + "a href"
                "<a class=c href=x>", brk + "a class=c href=x>"
                "x<a href=y>", "x" + brk + "a href=y>"
                "<a href=x><a href=y>", brk + "a href=x>" + brk + "a href=y>"
                "<a/href=""matlab:disp(1)"">x</a>", brk + "a/href=""matlab:disp(1)"">x" + brk + "/a>"
                "<A/HREF = x>", brk + "A/HREF = x>"
                "<a/ href=x>", brk + "a/ href=x>"
                "<a" + string(char(1)) + "href=x>", brk + "a" + string(char(1)) + "href=x>"
                "<a" + string(char(127)) + "href=x>", brk + "a" + string(char(127)) + "href=x>"
                % must break: closing tags
                "x</a>", "x" + brk + "/a>"
                "</A>", brk + "/A>"
                "</a", brk + "/a"
                % must stay: math and ordinary text
                "x<a+1", "x<a+1"
                "x<a*b", "x<a*b"
                "p<a-1", "p<a-1"
                "x<a)/2", "x<a)/2"
                "x<a/2", "x<a/2"
                "x<a/b", "x<a/b"
                "x<a/b+1", "x<a/b+1"
                "x < a", "x < a"
                "x < a + 1", "x < a + 1"
                "a<b", "a<b"
                "x<ab", "x<ab"
                "x<a1", "x<a1"
                "x<A", "x<A"
                "<a", "<a"
                "<a>", "<a>"
                "<a/>", "<a/>"
                "end<", "end<"
                "<", "<"
                "x < y", "x < y"
                "x<y", "x<y"
                "a</b", "a</b"
                "a</", "a</"
                "</ab", "</ab"
                };
            for k = 1:size(cases, 1)
                testCase.verifyEqual(phasecont.internal.displayText(cases{k, 1}), ...
                    cases{k, 2}, sprintf("case %d: %s", k, cases{k, 1}));
            end
        end

        function theReturnedResultKeepsMarkupAndThePrintedReportDoesNot(testCase)
            % R is exact data. Only the printed report breaks live markup.
            text = "#include <a href=matlab:disp(1)>x</a>" + newline + ...
                "x'=-x" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN006");
            testCase.assertEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "<a href=matlab:disp(1)>");
            printed = evalc("phasecont.scanModel(Text = text);");
            testCase.verifyNotEmpty(printed);
            testCase.verifyFalse(contains(printed, "<a "));
        end

        function theSourceIsTheRealFileNameAndThePrintedReportBreaksMarkup(testCase)
            testCase.assumeTrue(isunix, "a file name cannot hold < or > on Windows");
            f = testCase.write("<a href=matlab:disp(1)>.ode", testCase.Lorenz);
            R = phasecont.scanModel(f);
            testCase.verifyEqual(R.Source, string(f));
            printed = evalc("phasecont.scanModel(f);");
            testCase.verifyFalse(contains(printed, "<a "));
            testCase.verifySubstring(printed, "Safety report for");
        end

        function aCleanModelIsOkWithItsCounts(testCase)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            R = phasecont.scanModel(f);
            testCase.verifyEqual(R.Verdict, "ok");
            testCase.verifyEqual(R.Source, string(f));
            testCase.verifyEmpty(R.Findings);
            testCase.verifyEqual(R.Summary.states, 3);
            testCase.verifyEqual(R.Summary.parameters, 3);
            testCase.verifyEqual(R.Summary.functions, 0);
            testCase.verifyEqual(R.Summary.aux, 0);
            testCase.verifyEqual(string(R.Findings.Properties.VariableNames), ...
                ["Rule" "Tier" "Kind" "Line" "Message"]);
            testCase.verifySubstring(R.Note, "parse and lowering");
            testCase.verifySubstring(R.Note, "not");
        end

        function textInputGivesTheSameVerdict(testCase)
            R = phasecont.scanModel(Text = testCase.Lorenz);
            testCase.verifyEqual(R.Verdict, "ok");
            testCase.verifyEqual(R.Source, "text");
            testCase.verifyEqual(R.Summary.states, 3);
        end

        function tablesOverTheLimitAreRefusedWithoutThrowing(testCase)
            text = "table t[1..10001] % 2 0 1 x" + newline + ...
                "x'=-x" + newline + "done" + newline;
            tic
            R = phasecont.scanModel(Text = text);
            t = toc;
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Tier, "refused");
            testCase.verifySubstring(row.Message, "the limits are");
            testCase.verifyLessThan(t, 5);
        end

        function manyTablesOverAWideTreeAreRefusedWithoutThrowing(testCase)
            % 1000 tables that each read a fixed tree of 1024 leaves: every
            % table lowers the tree in its own scratch DAG, so the call reuse
            % cannot help and the inlining work budget refuses it.
            s = testCase.wideTree(1024) + ...
                "table tb[1..1000] % 2 0 1 c10_0" + newline + ...
                "x'=-x" + newline + "done" + newline;
            tic
            R = phasecont.scanModel(Text = s);
            t = toc;
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "steps of inlining work");
            testCase.verifyLessThan(t, 10);
        end

        function aSameArgumentDoublingChainIsOk(testCase)
            % Every level calls the one below twice with the same argument:
            % the engine reuses the first expansion, so this is cheap.
            s = "f0(u)=u+1" + newline;
            for k = 1:30
                s = s + sprintf("f%d(u)=f%d(u)+f%d(u)\n", k, k - 1, k - 1);
            end
            s = s + "x'=-f30(x)" + newline + "done" + newline;
            tic
            R = phasecont.scanModel(Text = s);
            t = toc;
            testCase.verifyEqual(R.Verdict, "ok");
            testCase.verifyLessThan(t, 5);
        end

        function aModelWithManyCheapTablesIsOk(testCase)
            % 200 tables of 61 points, as in a benign chemistry model; the
            % table count limit was 64 before the tables became a cost limit.
            text = "table t[1..200] % 61 200 320 exp(-2000/t)" + newline + ...
                "x'=-x+t1(x)" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(R.Verdict, "ok");
        end

        function aTableOfTooManyNodeEvaluationsIsRefusedQuickly(testCase)
            % One table of 1000000 points whose formula has about 1000
            % nodes: over the table evaluation limit, refused before the
            % table is filled.
            text = testCase.wideTree(256) + ...
                "table big % 1000000 0 1 c8_0" + newline + ...
                "x'=-x+big(x)" + newline + "done" + newline;
            tic
            R = phasecont.scanModel(Text = text);
            t = toc;
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifySubstring(row.Message, "node evaluations");
            testCase.verifyLessThan(t, 5);
        end

        function limitsMatchTheEngineMessages(testCase)
            R = phasecont.scanModel(Text = "x'=-x" + newline + "done" + newline);
            tbl = "table t[1..10001] % 2 0 1 x" + newline + ...
                "x'=-x" + newline + "done" + newline;
            m = testCase.rule(phasecont.scanModel(Text = tbl), "SCAN010").Message;
            tok = regexp(m, "the limits are (\d+) tables and (\d+) points", ...
                "tokens", "once");
            testCase.verifyNotEmpty(tok);
            testCase.verifyEqual(R.Limits.Tables, str2double(tok(1)));
            testCase.verifyEqual(R.Limits.TablePoints, str2double(tok(2)));
            chain = testCase.wideTree(1024) + ...
                "table tb[1..1000] % 2 0 1 c10_0" + newline + ...
                "x'=-x" + newline + "done" + newline;
            m = testCase.rule(phasecont.scanModel(Text = chain), "SCAN010").Message;
            tok = regexp(m, "more than (\d+) steps of inlining work", ...
                "tokens", "once");
            testCase.verifyNotEmpty(tok);
            testCase.verifyEqual(R.Limits.InlineWork, str2double(tok(1)));
            big = testCase.wideTree(256) + ...
                "table big % 1000000 0 1 c8_0" + newline + ...
                "x'=-x+big(x)" + newline + "done" + newline;
            m = testCase.rule(phasecont.scanModel(Text = big), "SCAN010").Message;
            tok = regexp(m, "more than (\d+) node evaluations", "tokens", "once");
            testCase.verifyNotEmpty(tok);
            testCase.verifyEqual(R.Limits.TableEvaluations, str2double(tok(1)));
            testCase.verifyEqual(R.Limits.Tables, 10000);
            testCase.verifyEqual(R.Limits.TablePoints, 4000000);
            testCase.verifyEqual(R.Limits.InlineWork, 5000000);
            testCase.verifyEqual(R.Limits.TableEvaluations, 750000000);
        end

        function aBidiCharacterInACommentIsFlaggedWithItsLine(testCase)
            text = "# first" + newline + "# a" + char(8238) + "b" + newline + ...
                testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN002");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 2);
            testCase.verifyEqual(row.Tier, "warning");
            testCase.verifySubstring(row.Message, "U+202E");
            testCase.verifyEqual(R.Verdict, "warnings");
        end

        function isolatesAndZeroWidthCharactersAreFlagged(testCase)
            text = testCase.Lorenz + "# x" + char(8294) + newline + ...
                "# y" + char(8203) + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(testCase.rule(R, "SCAN002").Line, 7);
            testCase.verifyEqual(testCase.rule(R, "SCAN003").Line, 8);
        end

        function aLeadingByteOrderMarkIsNotFlagged(testCase)
            R = phasecont.scanModel(Text = char(65279) + testCase.Lorenz);
            testCase.verifyEmpty(testCase.rule(R, "SCAN003"));
            R = phasecont.scanModel(Text = testCase.Lorenz + char(65279));
            testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1);
        end

        function aNulIsFlaggedWithItsLine(testCase)
            text = testCase.Lorenz + "# one" + newline + "# two" + char(0) + ...
                "three" + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN001");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 8);
            testCase.verifySubstring(row.Message, "refuses model text");
            % The gateway refuses text with a NUL, so the engine check agrees.
            testCase.verifyEqual(R.Verdict, "refused");
            testCase.verifyEqual(height(testCase.rule(R, "SCAN010")), 1);
        end

        function anIncludeLineIsFlagged(testCase)
            text = "#include ../other.ode" + newline + testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN006");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 1);
            testCase.verifySubstring(row.Message, "other.ode");
            testCase.verifySubstring(row.Message, "..");
            absolute = phasecont.scanModel( ...
                Text = "#include /etc/other.ode" + newline + testCase.Lorenz);
            testCase.verifySubstring( ...
                testCase.rule(absolute, "SCAN006").Message, "absolute");
        end

        function aLibraryOptionIsFlaggedWithItsLine(testCase)
            text = testCase.Lorenz + "@ dll_lib=x" + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN007");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 7);
            testCase.verifyEqual(row.Tier, "warning");
            testCase.verifySubstring(row.Message, "dll_lib");
            testCase.verifyEqual(R.Verdict, "warnings");
        end

        function anUnsupportedStatementIsFlaggedWithItsLine(testCase)
            text = "par a=1" + newline + "x'=-a*x" + newline + ...
                "bndry x-y" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN009");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 3);
            testCase.verifySubstring(row.Message, "not supported");
            % A boundary condition adds no term to the equations: the
            % model runs without the line.
            testCase.verifyEqual(R.Verdict, "warnings");
            testCase.verifyEqual(row.Tier, "warning");
        end

        function infoFindingsDoNotChangeAnOkVerdict(testCase)
            text = testCase.Lorenz + "# caf" + char(233) + newline + ...
                "@ logfile=out.dat" + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(R.Verdict, "ok");
            row = testCase.rule(R, "SCAN004");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Tier, "info");
            testCase.verifySubstring(row.Message, "1");
            row = testCase.rule(R, "SCAN008");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Tier, "info");
            testCase.verifyEqual(row.Line, 8);
            testCase.verifyEqual(R.Summary.LongestLine, 36);
        end

        function aVeryLongLineIsAnInfoFinding(testCase)
            text = testCase.Lorenz + "# " + string(repmat('a', 1, 5000)) + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN005");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Tier, "info");
            testCase.verifyEqual(row.Line, 7);
            testCase.verifyEqual(R.Verdict, "ok");
        end

        function moreThanAThousandStatesIsAWarning(testCase)
            lines = compose("x%d'=-x%d", (1:1001)', (1:1001)');
            text = strjoin(lines, newline) + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(R.Summary.states, 1001);
            row = testCase.rule(R, "SCAN011");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(R.Verdict, "warnings");
        end

        function aModelTheEngineRefusesIsAFindingNotAnError(testCase)
            R = phasecont.scanModel(Text = "x'=" + newline + "done" + newline);
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 1);
            testCase.verifyTrue(isnan(R.Summary.states));
            testCase.verifyEqual(R.Summary.LongestLine, 4);
        end

        function aModelTheEngineRefusesAtCompileIsRefused(testCase)
            % Owner item 4 of 2026-12-05: the scan reports the refusal
            % phasecont.Model raises at compile for the model itself, with
            % the same message and id, and no line.
            nl = newline;
            texts = [
                "par a=1" + nl + "table h % 11 0 1 a*t" + nl + "x'=-x+h(x)" + nl + "done" + nl
                "par a=1" + nl + "!d=2*a" + nl + "g(u)=u+d" + nl + "table h % 11 0 1 g(t)" + nl + "x'=-x+h(x)" + nl + "done" + nl
                "par a=1" + nl + "!d=2*a" + nl + "table h % 11 0 1 d*t" + nl + "x'=-x+h(x)" + nl + "done" + nl
                "par a=1" + nl + "table g % 11 0 1 a*t" + nl + "table h % 11 0 1 g(t)" + nl + "x'=-x+h(x)" + nl + "done" + nl
                "par tau=0.5" + nl + "x'=x-0.1*delay(x,tau)" + nl + "y'=max(x,t)" + nl + "done" + nl
                ];
            ids = ["phasecont:engine:badProblem", "phasecont:engine:badProblem", ...
                "phasecont:engine:badProblem", "phasecont:engine:badProblem", ...
                "phasecont:engine:nonAutonomous"];
            for k = 1:numel(texts)
                f = testCase.write(sprintf("refused%d.ode", k), texts(k));
                R = phasecont.scanModel(f);
                testCase.verifyEqual(R.Verdict, "refused", texts(k));
                row = testCase.rule(R, "SCAN013");
                testCase.verifyEqual(height(row), 1, texts(k));
                testCase.verifyEqual(row.Tier, "refused");
                testCase.verifyEqual(row.Kind, "compile-refused");
                testCase.verifyTrue(isnan(row.Line));
                testCase.verifyEmpty(testCase.rule(R, "SCAN010"));
                err = [];
                try
                    phasecont.Model(f);
                catch err
                end
                testCase.verifyNotEmpty(err, texts(k));
                testCase.verifyEqual(string(err.identifier), ids(k));
                testCase.verifyEqual(row.Message, ...
                    string(err.message) + " (" + ids(k) + ")");
            end
            m = testCase.rule(phasecont.scanModel(Text = texts(end)), "SCAN013").Message;
            testCase.verifySubstring(m, "delay(");
        end

        function aModelThatCompilesHasNoCompileRefusal(testCase)
            % A table that reads only t or a constant, an ODE model that
            % reads t and a delay model that does not: no SCAN013 row.
            nl = newline;
            texts = [
                "par a=1" + nl + "table h % 11 0 1 t^2" + nl + "x'=-a*x+h(x)" + nl + "done" + nl
                "par a=1" + nl + "!c=2" + nl + "table h % 11 0 1 c*t" + nl + "x'=-a*x+h(x)" + nl + "done" + nl
                "par a=1,u=3" + nl + "g(u)=u*u" + nl + "table h % 11 0 1 g(t)" + nl + "x'=-a*x+h(x)" + nl + "done" + nl
                "x'=-x+sin(t)" + nl + "done" + nl
                "par r=1.3, tau=1" + nl + "x'=r*x*(1-delay(x,tau))" + nl + "done" + nl
                ];
            for k = 1:numel(texts)
                R = phasecont.scanModel(Text = texts(k));
                testCase.verifyEmpty(testCase.rule(R, "SCAN013"), texts(k));
                testCase.verifyNotEqual(R.Verdict, "refused", texts(k));
            end
        end

        function aFileOverTheLineCapIsRefused(testCase)
            % The engine reads at most 100000 lines that hold a token and
            % refuses a longer file (ODE0079) without parsing the rest.
            text = string(repmat(['#' newline], 1, 100000)) + testCase.Lorenz;
            tic
            R = phasecont.scanModel(Text = text);
            t = toc;
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 100001);
            testCase.verifySubstring(row.Message, "100000 lines");
            testCase.verifyLessThan(t, 5);
            R = phasecont.scanModel(Text = string(repmat(['#' newline], 1, 99990)) + ...
                testCase.Lorenz);
            testCase.verifyEqual(R.Verdict, "ok");
        end

        function aFileOverTheTokenLimitIsRefused(testCase)
            % The engine reads at most 2000000 tokens in one load and
            % refuses a longer file (ODE0080) without reading the rest.
            line = ['special' repmat(' 1', 1, 999) newline];
            text = string(repmat(line, 1, 2000)) + testCase.Lorenz;
            tic
            R = phasecont.scanModel(Text = text);
            t = toc;
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 2001);
            testCase.verifySubstring(row.Message, "2000000 tokens");
            testCase.verifySubstring(row.Message, "ODE0080");
            testCase.verifyLessThan(t, 10);
            % Just under: 1990 lines of 1000 tokens leave 10000 for the
            % model. `special` lines are refused when the model is lowered,
            % so these are `@` lines, which load.
            line = ['@ ' repmat('total=10,', 1, 249) 'total=10' newline];
            R = phasecont.scanModel(Text = string(repmat(line, 1, 1990)) + ...
                testCase.Lorenz);
            testCase.verifyNotEqual(R.Verdict, "refused");
            testCase.verifyEmpty(testCase.rule(R, "SCAN010"));
        end

        function theLimitErrorIsReportedBeforeAnEarlierError(testCase)
            % Owner decision 6 (2026-12-04): a refused file says why. Each
            % `par a=(` line is a syntax error, which a refused file still
            % reports, before the line limit.
            text = string(repmat(['par a=(' newline], 1, 100000)) + testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 100001);
            testCase.verifySubstring(row.Message, "ODE0079");
        end

        function textThatIsNotWorthParsingStillGivesAReport(testCase)
            R = phasecont.scanModel(Text = "");
            testCase.verifyEqual(R.Verdict, "refused");
        end

        function aSessionFileIsScannedFromItsStoredSource(testCase)
            file = fullfile(fileparts(which("fixtures.binFolder")), ...
                "ml_small.pcsession.json");
            S = phasecont.internal.sessionCodec.readFile(file);
            R = phasecont.scanModel(file);
            testCase.verifyEqual(R.Source, string(file));
            testCase.verifyEqual(R.Verdict, "ok");
            Rt = phasecont.scanModel(Text = S.Model.Source);
            testCase.verifyEqual(R.Summary, Rt.Summary);
            testCase.verifyGreaterThan(R.Summary.states, 0);
        end

        function aSessionFileWithAnUnsafeSourceIsFlagged(testCase)
            file = fullfile(fileparts(which("fixtures.binFolder")), ...
                "ml_small.pcsession.json");
            raw = string(fileread(file));
            key = """source"": """;
            testCase.assertEqual(count(raw, key), 1);
            raw = replace(raw, key, key + "@ dll_lib=x\n");
            f = testCase.write("unsafe.pcsession.json", raw);
            R = phasecont.scanModel(f);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN007")), 1);
        end

        function aJsonFileThatIsNotASessionThrows(testCase)
            f = testCase.write("other.json", "{""a"": 1}");
            testCase.verifyError(@() phasecont.scanModel(f), ...
                "phasecont:session:badFile");
        end

        function aMissingFileThrows(testCase)
            testCase.verifyError(@() phasecont.scanModel( ...
                fullfile(testCase.Dir, "none.ode")), "phasecont:scan:noFile");
            testCase.verifyError(@() phasecont.scanModel( ...
                fullfile(testCase.Dir, "none.json")), "phasecont:scan:noFile");
        end

        function noOutputArgumentPrintsTheReport(testCase)
            f = testCase.write("lorenz.ode", testCase.Lorenz);
            out = evalc("phasecont.scanModel(f)");
            testCase.verifySubstring(out, "ok");
            testCase.verifySubstring(out, "parse and lowering");
            out = evalc("phasecont.scanModel(Text = ""@ dll_lib=x"" + newline + ""x'=-x"" + newline)");
            testCase.verifySubstring(out, "SCAN007");
        end

        function theRuleTableHoldsEveryTier(testCase)
            T = phasecont.internal.scanRules();
            testCase.verifyEqual(T.Id', "SCAN0" + compose("%02d", 1:13));
            testCase.verifyEqual(string(T.Properties.VariableNames), ...
                ["Id" "Tier" "Kind" "Text"]);
            tier = containers.Map(cellstr(T.Id), cellstr(T.Tier));
            testCase.verifyEqual(tier("SCAN010"), 'refused');
            testCase.verifyEqual(tier("SCAN013"), 'refused');
            for id = ["SCAN004" "SCAN005" "SCAN008" "SCAN012"]
                testCase.verifyEqual(tier(char(id)), 'info');
            end
            for id = ["SCAN001" "SCAN002" "SCAN003" "SCAN006" "SCAN007" ...
                    "SCAN009" "SCAN011"]
                testCase.verifyEqual(tier(char(id)), 'warning');
            end
        end

        function marksOnCommentLinesAreOneInfoFinding(testCase)
            fa = char([1605 1740 8204 1582 1608 1575 1607 1605]);
            he = ['# ' char([1513 1500 1493 1501]) ' ' char(8207) 'abc' char(8206) ...
                ' ' char([1506 1493 1500 1501])];
            zwj = char([55357 56424 8205 55357 56489]);
            text = ["# " + string(fa), he, "# family " + string(zwj), ...
                "#  tail" + char(8207) + char(13)];
            text = strjoin(text, newline) + newline + testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(R.Verdict, "ok");
            testCase.verifyEmpty(testCase.rule(R, "SCAN003"));
            row = testCase.rule(R, "SCAN012");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Tier, "info");
            testCase.verifyEqual(row.Kind, "comment-mark");
            testCase.verifyEqual(row.Line, 1);
            testCase.verifySubstring(row.Message, "5 ");
            testCase.verifySubstring(row.Message, "U+200C");
            testCase.verifySubstring(row.Message, "U+200D");
            testCase.verifySubstring(row.Message, "U+200E");
            testCase.verifySubstring(row.Message, "U+200F");
            testCase.verifySubstring(row.Message, "line 1");
        end

        function aMarkOnALaterCommentLineGivesItsFirstLine(testCase)
            text = "# a" + newline + "  # b" + char(8204) + newline + ...
                "# c" + char(8205) + newline + testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN012");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyEqual(row.Line, 2);
            testCase.verifySubstring(row.Message, "2 ");
        end

        function marksThatAreNotPlainCommentsStayWarnings(testCase)
            z = char(8203);
            cases = {
                "@ total=10," + z + "dt=0.1" + newline + testCase.Lorenz
                """ note" + z + newline + testCase.Lorenz
                testCase.Lorenz + "# after" + z + newline
                "# a \" + newline + "# b" + z + newline + testCase.Lorenz
                "#include a.ode" + z + newline + testCase.Lorenz
                };
            for k = 1:numel(cases)
                R = phasecont.scanModel(Text = cases{k});
                testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1, ...
                    "case " + k);
                testCase.verifyEmpty(testCase.rule(R, "SCAN012"), "case " + k);
                testCase.verifyNotEqual(R.Verdict, "ok", "case " + k);
            end
        end

        function aMarkInCodeIsAWarningAndTheEngineRefuses(testCase)
            text = "x" + char(8203) + "'=-x" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1);
            testCase.verifyEqual(testCase.rule(R, "SCAN003").Tier, "warning");
            testCase.verifyEqual(height(testCase.rule(R, "SCAN010")), 1);
            testCase.verifyEqual(R.Verdict, "refused");
        end

        function aDoneLikeWordEndsTheCommentRegion(testCase)
            z = char(8203);
            % "dx = 1" is a formula, so the comment after it is still read.
            R = phasecont.scanModel(Text = "dx = 1" + newline + "# a" + z + ...
                newline + "x'=-x" + newline + "done" + newline);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN012")), 1);
            % Any word that starts with d, alone or before a blank, is done.
            R = phasecont.scanModel(Text = "x'=-x" + newline + "Done now" + ...
                newline + "# a" + z + newline);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1);
            testCase.verifyEmpty(testCase.rule(R, "SCAN012"));
        end

        function loneCarriageReturnsAreLineBreaks(testCase)
            z = char(8203);
            cr = char(13);
            cases = {
                "# note" + cr + "@ total=10," + z + "dt=0.1" + cr + "x'=-x" + cr + "done" + cr
                "x'=-x" + cr + "done" + cr + "# x" + z + cr
                "x'=-x" + cr + "done" + cr + "x" + z + cr
                };
            for k = 1:numel(cases)
                R = phasecont.scanModel(Text = cases{k});
                testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1, ...
                    "case " + k);
                testCase.verifyEmpty(testCase.rule(R, "SCAN012"), "case " + k);
                testCase.verifyNotEqual(R.Verdict, "ok", "case " + k);
            end
            % A comment line between CR breaks is still a comment.
            R = phasecont.scanModel(Text = "x'=-x" + cr + "# a" + z + cr + ...
                "done" + cr);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN012")), 1);
            testCase.verifyEqual(testCase.rule(R, "SCAN012").Line, 2);
            testCase.verifyEmpty(testCase.rule(R, "SCAN003"));
        end

        function aBackslashJoinedDoneLineStillEndsTheModel(testCase)
            text = "x'=-x" + newline + "done\" + newline + "# c" + newline + ...
                "# a" + char(8203) + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1);
            testCase.verifyEmpty(testCase.rule(R, "SCAN012"));
        end

        function anyBackslashOnThePreviousLineWarns(testCase)
            z = char(8203);
            prev = ["x=1 \ note", "# a \  ", "# a \"];
            for k = 1:numel(prev)
                R = phasecont.scanModel(Text = prev(k) + newline + "# b" + z + ...
                    newline + testCase.Lorenz);
                testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1, ...
                    "case " + k);
                testCase.verifyEmpty(testCase.rule(R, "SCAN012"), "case " + k);
            end
        end

        function lowercaseDoneWithBlanksAndAMarkOnTheDoneLine(testCase)
            z = char(8203);
            R = phasecont.scanModel(Text = "x'=-x" + newline + "  done" + ...
                newline + "# a" + z + newline);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1);
            testCase.verifyEmpty(testCase.rule(R, "SCAN012"));
            R = phasecont.scanModel(Text = "x'=-x" + newline + "done # a" + ...
                z + newline);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN003")), 1);
            testCase.verifyEmpty(testCase.rule(R, "SCAN012"));
        end

        function allSixDistinctMarksAreListedWithoutAnEllipsis(testCase)
            % The set holds only six code points, so the cap of 8 never shows.
            text = "# a" + string(char([8203:8207 65279])) + newline + testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN012");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "6 ");
            testCase.verifySubstring(row.Message, "U+FEFF");
            testCase.verifyFalse(contains(row.Message, "..."));
        end

        function aByteOrderMarkInsideACommentReadFromDisk(testCase)
            testCase.write("bom.ode", "# a" + char(65279) + newline + testCase.Lorenz);
            R = phasecont.scanModel(fullfile(testCase.Dir, "bom.ode"));
            row = testCase.rule(R, "SCAN012");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "U+FEFF");
        end

        function manyCommentMarksAreOneFindingAndFast(testCase)
            % Under the engine's cap of 100000 lines that hold a token.
            n = 99000;
            block = repmat(['# a' char(8203) newline], 1, n);
            text = string(block) + testCase.Lorenz;
            tic
            R = phasecont.scanModel(Text = text);
            t = toc;
            fprintf("SCANTIME %.3f s for %d comment lines\n", t, n);
            row = testCase.rule(R, "SCAN012");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "99000");
            testCase.verifyEqual(row.Line, 1);
            testCase.verifyEmpty(testCase.rule(R, "SCAN003"));
            testCase.verifyEqual(R.Verdict, "ok");
            testCase.verifyLessThan(t, 10);
            % Past the engine's line cap the text pass still gives one
            % finding; the engine refuses the file.
            n = 200000;
            text = string(repmat(['# a' char(8203) newline], 1, n)) + testCase.Lorenz;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN012");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "200000");
            testCase.verifyEmpty(testCase.rule(R, "SCAN003"));
            testCase.verifyEqual(R.Verdict, "refused");
        end

        function aRelativeNameResolvesAgainstPwdLikeModel(testCase)
            testCase.write("rel.ode", testCase.Lorenz);
            sub = fullfile(testCase.Dir, "elsewhere");
            mkdir(sub);
            fid = fopen(fullfile(sub, "other.ode"), "w");
            fwrite(fid, char(testCase.Lorenz), "char");
            fclose(fid);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(sub));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(testCase.Dir));
            R = phasecont.scanModel("rel.ode");
            testCase.verifyEqual(R.Verdict, "ok");
            testCase.verifyError(@() phasecont.scanModel("other.ode"), ...
                "phasecont:scan:noFile");
        end

        function everyFindingTakesItsTierFromTheTable(testCase)
            T = phasecont.internal.scanRules();
            text = "#include a.ode" + newline + "# a" + char(8238) + newline + ...
                "@ dll_lib=x" + newline + "# caf" + char(233) + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyNotEmpty(R.Findings);
            for k = 1:height(R.Findings)
                id = R.Findings.Rule(k);
                testCase.verifyEqual(R.Findings.Tier(k), T.Tier(T.Id == id));
                testCase.verifyEqual(R.Findings.Kind(k), T.Kind(T.Id == id));
            end
        end
    end

    methods (Test)
        % What the engine records, the report lists (review of 2026-12-03).

        function everyOptionTheEngineRecordsIsReported(testCase)
            % For each shape: when phasecont.Model loads the file and its
            % Options hold one of the five keys, the scan of the file and of
            % the text both list that key; when it does not load, the scan
            % refuses it.
            keys = ["dll_lib" "dll_fun" "logfile" "output" "backimage"];
            lf = string(newline);
            cr = string(char(13));
            bom = string(char(65279));
            body = "par s=10" + lf + "init x=1" + lf + "x'=s*(1-x)" + lf;
            joined = body + "@ total=10 \" + lf + "dll_lib=a" + lf + "done" + lf;
            shapes = {
                "cont-lf",     joined
                "cont-crlf",   replace(joined, lf, cr + lf)
                "cont-cr",     replace(joined, lf, cr)
                "cont-blank",  body + "@ total=10 \  " + char(9) + lf + "dll_fun=f" + lf + "done" + lf
                "cont-twice",  body + "@ total=10 \" + lf + "maxstor=100 \" + lf + "dll_fun=f" + lf + "done" + lf
                "cont-text",   body + "@ total=10 \ junk" + lf + "logfile=l.txt" + lf + "done" + lf
                "cont-indent", body + "@ total=10, \" + lf + "   dll_lib=a" + lf + "done" + lf
                "line1",       "@ dll_lib=a" + lf + body + "done" + lf
                "bom-line1",   bom + "@ dll_lib=a" + lf + body + "done" + lf
                "bom-cont",    bom + "@ total=10 \" + lf + "output=o.dat" + lf + body + "done" + lf
                "no-blank",    body + "@dll_lib=a" + lf + "done" + lf
                "upper",       body + "@ DLL_LIB=a" + lf + "done" + lf
                "comment1",    "# c \" + lf + "@ backimage=b.png" + lf + body + "done" + lf
                "ff",          body + char(12) + "@ dll_lib=a" + lf + "done" + lf
                "vt",          body + char(11) + "@ dll_lib=a" + lf + "done" + lf
                "nbsp",        body + char(160) + "@ dll_lib=a" + lf + "done" + lf
                };
            recorded = 0;
            for k = 1:size(shapes, 1)
                label = shapes{k, 1};
                text = shapes{k, 2};
                file = testCase.write("opt-" + label + ".ode", text);
                Rf = phasecont.scanModel(file);
                Rt = phasecont.scanModel(Text = text);
                ws = warning("off", "all");
                try
                    M = phasecont.Model(file);
                    have = intersect(lower(string(fieldnames(M.Options)))', keys);
                    loaded = true;
                catch
                    have = strings(1, 0);
                    loaded = false;
                end
                warning(ws);
                fprintf("OPTSHAPE %-11s loaded %d keys %s\n", label, loaded, strjoin(have, ","));
                recorded = recorded + ~isempty(have);
                for R = [Rf Rt]
                    if ~loaded
                        testCase.verifyEqual(R.Verdict, "refused", label);
                        continue
                    end
                    for key = have
                        if startsWith(key, "dll")
                            rid = "SCAN007";
                        else
                            rid = "SCAN008";
                        end
                        rows = testCase.rule(R, rid);
                        testCase.verifyTrue( ...
                            any(contains(rows.Message, key + "=", IgnoreCase = true)), ...
                            label + ": the engine records " + key + ", the scan does not list it");
                    end
                end
            end
            % The shapes are not vacuous: most of them load with a key.
            testCase.verifyGreaterThanOrEqual(recorded, 10);
        end

        function anOptionOnAJoinedLineIsListedOnceWithNoLine(testCase)
            text = "par s=10" + newline + "x'=-s*x" + newline + ...
                "@ total=10 \" + newline + "dll_lib=a" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN007");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyTrue(isnan(row.Line));
            testCase.verifySubstring(row.Message, "dll_lib=a");
            testCase.verifyEqual(R.Verdict, "warnings");
        end

        function optionsTheEngineSkipsAreStillListedFromTheText(testCase)
            body = "par s=10" + newline + "x'=-s*x" + newline;
            % A spaced '=' is not recorded by the engine.
            R = phasecont.scanModel(Text = body + "@ dll_lib = a" + newline + ...
                "done" + newline);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN007")), 1);
            % Nothing after done is read by the engine.
            R = phasecont.scanModel(Text = body + "done" + newline + ...
                "@ dll_lib=a" + newline);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN007")), 1);
        end

        function diagnosticsTheEngineLeavesOutGiveAWarning(testCase)
            % The engine passes at most 1000 diagnostics; an unsupported
            % statement after 1100 warnings is not among them.
            opts = compose("@ foo%d=1", (1:1100)');
            text = "par s=10" + newline + "x'=-s*x" + newline + ...
                strjoin(opts, newline) + newline + """an active comment" + ...
                newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            row = testCase.rule(R, "SCAN009");
            testCase.verifyEqual(height(row), 1);
            testCase.verifyTrue(isnan(row.Line));
            testCase.verifySubstring(row.Message, "left out");
            testCase.verifyEqual(R.Verdict, "warnings");
        end

        function aLineSeparatorIsFlaggedInCodeAndInComments(testCase)
            % An editor shows what follows U+0085, U+2028 or U+2029 as a line
            % of its own; the engine reads it as part of the line before.
            for sep = [133 8232 8233]
                inComment = "# a" + char(sep) + "par a=5" + newline + ...
                    testCase.Lorenz;
                R = phasecont.scanModel(Text = inComment);
                row = testCase.rule(R, "SCAN003");
                testCase.assertEqual(height(row), 1, "U+" + dec2hex(sep, 4));
                testCase.verifyEqual(row.Line, 1);
                testCase.verifyEqual(row.Tier, "warning");
                testCase.verifySubstring(row.Message, sprintf("U+%04X", sep));
                testCase.verifySubstring(row.Message, "line of its own");
                testCase.verifyEmpty(testCase.rule(R, "SCAN012"));
                testCase.verifyEmpty(testCase.rule(R, "SCAN004"));
                testCase.verifyEqual(R.Verdict, "warnings");
                R = phasecont.scanModel(Text = "# b" + char(8203) + newline + ...
                    testCase.Lorenz + "z" + char(sep) + newline);
                testCase.verifySubstring(testCase.rule(R, "SCAN003").Message, ...
                    sprintf("U+%04X", sep));
                testCase.verifySubstring(testCase.rule(R, "SCAN012").Message, "U+200B");
            end
        end

        function theArabicLetterMarkIsABidiControl(testCase)
            R = phasecont.scanModel(Text = "# a" + char(1564) + newline + ...
                testCase.Lorenz);
            row = testCase.rule(R, "SCAN002");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "U+061C");
            testCase.verifyEmpty(testCase.rule(R, "SCAN004"));
            testCase.verifyEqual(R.Verdict, "warnings");
        end

        function manyOptionLinesAreCountedAndFast(testCase)
            for shape = ["@ logfile=x" "@ dll_lib=x" "@"]
                ln = char(shape + newline);
                n = floor(2 * 2^20 / numel(ln));
                text = string(repmat(ln, 1, n)) + testCase.Lorenz;
                tic
                R = phasecont.scanModel(Text = text);
                t = toc;
                fprintf("SCANTIME %.3f s for %d lines of '%s'\n", t, n, shape);
                if shape == "@"
                    % Most of this time is the engine call, which refuses
                    % the text, so only the verdict is checked.
                    testCase.verifyEqual(R.Verdict, "refused");
                    continue
                end
                testCase.verifyLessThan(t, 6, shape);
                if shape == "@ logfile=x"
                    rows = testCase.rule(R, "SCAN008");
                    testCase.verifyEqual(height(rows), 21);
                    testCase.verifySubstring(rows.Message(end), sprintf("%d more", n - 20));
                elseif shape == "@ dll_lib=x"
                    rows = testCase.rule(R, "SCAN007");
                    testCase.verifyEqual(height(rows), 21);
                    testCase.verifySubstring(rows.Message(end), sprintf("%d more", n - 20));
                    testCase.verifyEqual(rows.Line(1:3), (1:3)');
                end
            end
        end

        function aValueBeforeABackslashIsListedOnce(testCase)
            % The text pass keeps the backslash in the value; the engine
            % stops the value there. One option, one row.
            text = "par s=10" + newline + "x'=-s*x" + newline + ...
                "@ dll_lib=a\" + newline + "total=10" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(height(testCase.rule(R, "SCAN007")), 1);
        end

        function aJoinedValueInOtherCaseIsListed(testCase)
            % The engine keeps the last value, A; the text shows only a.
            text = "par s=10" + newline + "x'=-s*x" + newline + ...
                "@ dll_lib=a" + newline + "@ total=10 \" + newline + ...
                "dll_lib=A" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            rows = testCase.rule(R, "SCAN007");
            testCase.verifyEqual(height(rows), 2);
            testCase.verifyTrue(any(contains(rows.Message, "dll_lib=A")));
            testCase.verifyTrue(any(contains(rows.Message, "dll_lib=a")));
        end

        function manyIncludeLinesAreCounted(testCase)
            lines = compose("#include m%d.ode", (1:25)');
            R = phasecont.scanModel(Text = strjoin(lines, newline) + newline + ...
                testCase.Lorenz);
            rows = testCase.rule(R, "SCAN006");
            testCase.verifyEqual(height(rows), 21);
            testCase.verifyEqual(rows.Line(1:20), (1:20)');
            testCase.verifySubstring(rows.Message(1), "m1.ode");
            testCase.verifySubstring(rows.Message(20), "m20.ode");
            testCase.verifySubstring(rows.Message(end), "5 more");
        end
    end
end
