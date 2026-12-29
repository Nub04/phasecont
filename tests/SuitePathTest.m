classdef SuitePathTest < matlab.unittest.TestCase
    % "buildtool test" runs every suite with only the path that the suite sets
    % itself. A suite that names the toolbox or calls the engine has to put
    % them on the path, or it passes only where something else did it first.
    % The suites are read as text.

    properties (Constant)
        % Suites that run toolbox code which never loads the engine. A new
        % suite does not belong here: it applies fixtures.BinFixture.
        ToolboxOnly = ["AotCacheRootTest" "AotEvictTest" "CoordMapTest" ...
            "DrawThinTest" "EeModeTest" "EnsembleHelperTest" "FindProgramTest" ...
            "ModelInputHelperTest" "PollDelayTest" "ProcessTempTest" ...
            "RunBoundedTest" "RunRecordTest" "SessionScanTest" "VariableIndexTest"]
    end

    methods (Test)
        function everySuiteSetsItsOwnPath(testCase)
            files = dir(fullfile(fileparts(mfilename("fullpath")), "*Test.m"));
            testCase.assertGreaterThan(numel(files), 100);
            found = strings(0, 1);
            for f = files.'
                [~, name] = fileparts(f.name);
                text = string(fileread(fullfile(f.folder, f.name)));
                engine = ~any(testCase.ToolboxOnly == name);
                for missing = testCase.unset(text, engine)
                    found(end + 1, 1) = name + " does not add " + missing; %#ok<AGROW>
                end
            end
            testCase.verifyEmpty(found, strjoin(found, newline));
        end

        function theNamedSuitesExist(testCase)
            here = fileparts(mfilename("fullpath"));
            for name = testCase.ToolboxOnly
                testCase.verifyTrue(isfile(fullfile(here, name + ".m")), name);
            end
        end

        function theCheckSeesAMissingPath(testCase)
            use = "m = " + "phasecont" + ".Model.fromSource(text);";
            toolbox = "testCase.applyFixture(PathFixture( ..." + newline + ...
                "    fullfile(root, ""toolbox"")));";
            engine = "bin = fixtures.binFolder(root);" + newline + ...
                "testCase.applyFixture(PathFixture(char(bin)));";
            both = "testCase.applyFixture(fixtures.BinFixture);";
            testCase.verifyEqual(testCase.unset(use, true), ["the toolbox" "the engine"]);
            testCase.verifyEqual(testCase.unset("% " + both + newline + use, true), ...
                ["the toolbox" "the engine"], "a comment sets no path");
            % A temporary folder on the path is neither of the two.
            testCase.verifyEqual(testCase.unset( ...
                "testCase.applyFixture(PathFixture(dir));" + newline + use, true), ...
                ["the toolbox" "the engine"]);
            testCase.verifyEqual(testCase.unset(toolbox + newline + use, true), "the engine");
            testCase.verifyEmpty(testCase.unset(toolbox + newline + use, false));
            testCase.verifyEmpty(testCase.unset(toolbox + newline + engine + newline + use, true));
            testCase.verifyEmpty(testCase.unset(both + newline + use, true));
            testCase.verifyEqual(testCase.unset("v = pckern(""version"");", true), "the engine");
            testCase.verifyEmpty(testCase.unset("x = 1;", true));
        end
    end

    methods (Static)
        function missing = unset(text, needsEngine)
            % What the suite in TEXT uses and does not put on the path.
            code = splitlines(string(text));
            code = code(~startsWith(strip(code), "%"));
            code = regexprep(strjoin(code, newline), "\.\.\.[^\n]*\n\s*", " ");
            toolbox = matches("phasecont\.[A-Za-z]");
            engine = toolbox || matches("\<pckern\(");
            both = matches("applyFixture\(\s*fixtures\.BinFixture");
            missing = strings(1, 0);
            if toolbox && ~both && ~matches("(PathFixture|addpath)\([^\n]*[""']toolbox[""']")
                missing(end + 1) = "the toolbox";
            end
            if engine && needsEngine && ~both && ...
                    ~(matches("binFolder\(") && matches("(PathFixture|addpath)\([^\n]*\<[Bb]in\>"))
                missing(end + 1) = "the engine";
            end

            function tf = matches(pattern)
                tf = ~isempty(regexp(code, pattern, "once"));
            end
        end
    end
end
