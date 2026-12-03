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
    end

    methods (Test)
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
            text = "table t[1..70] % 10 0 1 x" + newline + ...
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

        function aDoublingChainIsRefusedWithoutThrowing(testCase)
            s = "f0(u)=u+1" + newline;
            for k = 1:30
                s = s + sprintf("f%d(u)=f%d(u)+f%d(u)\n", k, k - 1, k - 1);
            end
            s = s + "x'=-f30(x)" + newline + "done" + newline;
            tic
            R = phasecont.scanModel(Text = s);
            t = toc;
            testCase.verifyEqual(R.Verdict, "refused");
            row = testCase.rule(R, "SCAN010");
            testCase.verifyEqual(height(row), 1);
            testCase.verifySubstring(row.Message, "steps of inlining work");
            testCase.verifyLessThan(t, 5);
        end

        function aModelJustUnderTheTableLimitIsOk(testCase)
            text = "table t[1..64] % 10 0 1 x" + newline + ...
                "x'=-x" + newline + "done" + newline;
            R = phasecont.scanModel(Text = text);
            testCase.verifyEqual(R.Verdict, "ok");
        end

        function limitsMatchTheEngineMessages(testCase)
            R = phasecont.scanModel(Text = "x'=-x" + newline + "done" + newline);
            tbl = "table t[1..70] % 10 0 1 x" + newline + ...
                "x'=-x" + newline + "done" + newline;
            m = testCase.rule(phasecont.scanModel(Text = tbl), "SCAN010").Message;
            tok = regexp(m, "the limits are (\d+) tables and (\d+) points", ...
                "tokens", "once");
            testCase.verifyNotEmpty(tok);
            testCase.verifyEqual(R.Limits.Tables, str2double(tok(1)));
            testCase.verifyEqual(R.Limits.TablePoints, str2double(tok(2)));
            chain = "f0(u)=u+1" + newline;
            for k = 1:30
                chain = chain + sprintf("f%d(u)=f%d(u)+f%d(u)\n", k, k - 1, k - 1);
            end
            chain = chain + "x'=-f30(x)" + newline + "done" + newline;
            m = testCase.rule(phasecont.scanModel(Text = chain), "SCAN010").Message;
            tok = regexp(m, "more than (\d+) steps of inlining work", ...
                "tokens", "once");
            testCase.verifyNotEmpty(tok);
            testCase.verifyEqual(R.Limits.InlineWork, str2double(tok(1)));
            testCase.verifyEqual(R.Limits.Tables, 64);
            testCase.verifyEqual(R.Limits.TablePoints, 4000000);
            testCase.verifyEqual(R.Limits.InlineWork, 5000000);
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
            % The engine does not lower a model with such a statement.
            testCase.verifyEqual(R.Verdict, "refused");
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
            testCase.verifyEqual(T.Id', "SCAN0" + compose("%02d", 1:11));
            testCase.verifyEqual(string(T.Properties.VariableNames), ...
                ["Id" "Tier" "Kind" "Text"]);
            tier = containers.Map(cellstr(T.Id), cellstr(T.Tier));
            testCase.verifyEqual(tier("SCAN010"), 'refused');
            for id = ["SCAN004" "SCAN005" "SCAN008"]
                testCase.verifyEqual(tier(char(id)), 'info');
            end
            for id = ["SCAN001" "SCAN002" "SCAN003" "SCAN006" "SCAN007" ...
                    "SCAN009" "SCAN011"]
                testCase.verifyEqual(tier(char(id)), 'warning');
            end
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
end
