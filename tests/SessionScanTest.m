classdef SessionScanTest < matlab.unittest.TestCase
    % The pre-decode scan of a session text (sessionCodec.checkJsonText)
    % gives the same outcome as the first version of the scan, which built
    % several arrays as long as the text. The first version is kept below as
    % a local function. An outcome is "accept" or the error id and message.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
        end
    end

    methods (Test)
        function theOutcomeMatchesTheFirstVersionOnAGeneratedCorpus(testCase)
            texts = SessionScanTest.corpus();
            testCase.verifyGreaterThanOrEqual(numel(texts), 10000);
            bad = 0;
            nAccept = 0;
            nDepth = 0;
            nStart = 0;
            for k = 1:numel(texts)
                a = SessionScanTest.outcome(@SessionScanTest.oldCheck, texts{k});
                b = SessionScanTest.outcome(@phasecont.internal.sessionCodec.checkJsonText, texts{k});
                if ~strcmp(a, b)
                    bad = bad + 1;
                    if bad <= 5
                        testCase.verifyEqual(b, a, sprintf("text %d: %s", k, ...
                            strrep(texts{k}, newline, "\n")));
                    end
                end
                nAccept = nAccept + strcmp(a, "accept");
                nDepth = nDepth + contains(a, "deeper");
                nStart = nStart + contains(a, "must start");
            end
            testCase.verifyEqual(bad, 0);
            % The corpus reaches every outcome.
            testCase.verifyGreaterThan(nAccept, 500);
            testCase.verifyGreaterThan(nDepth, 500);
            testCase.verifyGreaterThan(nStart, 500);
        end

        function everySessionFixtureGivesTheSameOutcome(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            files = [dir(fullfile(root, "tests", "+fixtures", "*.json")); ...
                dir(fullfile(root, "tests", "+fixtures", "*", "*.json"))];
            testCase.verifyNotEmpty(files);
            for k = 1:numel(files)
                text = fileread(fullfile(files(k).folder, files(k).name), ...
                    Encoding = "UTF-8");
                a = SessionScanTest.outcome(@SessionScanTest.oldCheck, text);
                b = SessionScanTest.outcome(@phasecont.internal.sessionCodec.checkJsonText, text);
                testCase.verifyEqual(b, a, files(k).name);
            end
            % The inline texts of SessionFormatTest.
            depth = 5000;
            inline = {
                "{""a"":" + string(repmat('[', 1, depth)) + string(repmat(']', 1, depth)) + "}"
                "{""a"":" + strjoin(repmat("{""a"":", 1, depth), "") + "1" ...
                    + string(repmat('}', 1, depth)) + "}"
                string(repmat('[', 1, depth)) + string(repmat(']', 1, depth))
                "{""s"":""" + string(repmat('[', 1, 300)) + "\""" ...
                    + string(repmat('[', 1, 300)) + "\\"",""a"":" ...
                    + string(repmat('[', 1, 100)) + string(repmat(']', 1, 100)) + "}"
                ""
                "   "
                "[1]"
                "7"
                """x"""
                "{not json"};
            for k = 1:numel(inline)
                a = SessionScanTest.outcome(@SessionScanTest.oldCheck, inline{k});
                b = SessionScanTest.outcome(@phasecont.internal.sessionCodec.checkJsonText, inline{k});
                testCase.verifyEqual(b, a, sprintf("inline text %d", k));
            end
        end
    end

    methods (Static)
        function s = outcome(f, text)
            try
                f(text, "A session file");
                s = "accept";
            catch err
                s = string(err.identifier) + "|" + string(err.message);
            end
        end

        function texts = corpus()
            % Fixed-seed corpus, no change of the global random stream.
            rs = RandStream("twister", Seed = 20261219);
            maxDepth = phasecont.internal.sessionCodec.MaxDepth;
            texts = cell(1, 0);
            % 1. Token soup with start variants.
            tok = {'{', '}', '[', ']', '"', '\', '\"', '\\', '\\\"', 'a', '1', ',', ':', ' ', ...
                char(10), char(233), char(960), char(55357), char(56832), '"[', ']"', '{"k":'};
            starts = {'{', '{', '{', ' {', sprintf('\t\n{'), '', '[', '  ', ...
                sprintf('\r\n  {'), char(160)};
            for k = 1:5000
                len = randi(rs, 60);
                body = [tok{randi(rs, numel(tok), 1, len)}];
                texts{end+1} = [starts{randi(rs, numel(starts))} body]; %#ok<AGROW>
            end
            % 2. Nesting around MaxDepth, with brackets in strings.
            for k = 1:2500
                d = maxDepth + randi(rs, 5) - 3;      % depth MaxDepth-2 .. MaxDepth+2
                if rs.rand < 0.2
                    d = randi(rs, 2 * maxDepth);
                end
                parts = cell(1, d);
                closes = cell(1, d);
                parts{1} = '{"a":';
                closes{1} = '}';
                for j = 2:d
                    if rs.rand < 0.5
                        parts{j} = '[';
                        closes{j} = ']';
                    else
                        parts{j} = '{"a":';
                        closes{j} = '}';
                    end
                    if rs.rand < 0.1
                        parts{j} = [parts{j} '"[[{\"]]",'];
                    end
                end
                s = [parts{:} '1' closes{end:-1:1}];
                if rs.rand < 0.3
                    s = [s(1:end-1) ',"z":"]]]]"}'];
                end
                texts{end+1} = [starts{randi(rs, 4)} s]; %#ok<AGROW>
            end
            % 3. Backslash runs 0..5 in front of quotes, brackets after.
            for k = 1:2500
                nb = randi(rs, 6) - 1;
                nb2 = randi(rs, 6) - 1;
                nOpen = randi(rs, 4);
                s = ['{"s":"x' repmat('\', 1, nb) '"' repmat('[', 1, nOpen) ...
                    repmat('\', 1, nb2) '"' repmat('{', 1, randi(rs, 3)) '"']; ...
                if rs.rand < 0.5
                    s = [s repmat('\', 1, randi(rs, 6) - 1)]; %#ok<AGROW>
                end
                if rs.rand < 0.5
                    s = [s '"' repmat('[', 1, randi(rs, maxDepth + 3))]; %#ok<AGROW>
                end
                if rs.rand < 0.5
                    s = [s repmat(']', 1, randi(rs, 3))]; %#ok<AGROW>
                end
                texts{end+1} = s; %#ok<AGROW>
            end
            % 4. Fixed cases: empty, unterminated, non-ASCII, only slashes.
            fixed = {'', ' ', '{', '{"', '{"a', '{"a\', '{"a\"', '\', '\\"{', '"{"', ...
                ['{"' char(233) '":[' char(960) ']}'], ['{' repmat('[', 1, 128)], ...
                ['{' repmat('[', 1, 127)], ['{' repmat('[', 1, 129)], ...
                ['{' repmat('{', 1, 127) '}'], ['{' repmat('{', 1, 128)], ...
                ['{"' repmat('[', 1, 500) '"'], ['{"' repmat('\', 1, 3) '"' repmat('[', 1, 500)], ...
                ['{"' repmat('\', 1, 4) '"' repmat('[', 1, 500)], ...
                '{}', '{}}}', '}}}{', '{]]]]]]]]]', sprintf('{"a":\r\n[1,2]}')};
            texts = [texts fixed];
            % Some texts as string scalars and as char row vectors.
            for k = 1:2:200
                texts{k} = string(texts{k});
            end
        end

        function oldCheck(text, what)
            % The first version of checkJsonText, copied as it was.
            import phasecont.internal.sessionCodec
            c = char(text);
            first = find(~isspace(c), 1);
            if isempty(first) || c(first) ~= '{'
                phasecont.internal.displayError("phasecont:session:badFile", "%s must start with a JSON object (""{"").", what);
            end
            n = numel(c);
            pos = 1:n;
            slash = c == '\';
            lastOther = cummax(pos .* ~slash);
            before = [0, pos(1:n-1) - lastOther(1:n-1)];
            quote = (c == '"') & (mod(before, 2) == 0);
            inString = mod(cumsum(quote), 2) == 1;
            open = (c == '[' | c == '{') & ~inString;
            close = (c == ']' | c == '}') & ~inString;
            depth = cumsum(int32(open) - int32(close));
            if max(depth) > sessionCodec.MaxDepth
                phasecont.internal.displayError("phasecont:session:badFile", "%s is nested deeper than %d levels.", ...
                    what, sessionCodec.MaxDepth);
            end
        end
    end
end
