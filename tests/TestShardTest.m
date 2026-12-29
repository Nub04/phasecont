classdef TestShardTest < matlab.unittest.TestCase
    % PC_TEST_SHARD "k/n" gives each of n CI jobs its part of the suites. Every
    % suite must be in exactly one part, or a CI run passes without it.

    properties (Access = private)
        Repo
    end

    methods (TestMethodSetup)
        function startInTheRepo(testCase)
            testCase.Repo = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(testCase.Repo));
            old = getenv("PC_TEST_SHARD");
            testCase.addTeardown(@() setenv("PC_TEST_SHARD", old));
            setenv("PC_TEST_SHARD", "");
        end
    end

    methods (Test)
        function everySuiteIsInOnePart(testCase)
            all = testCase.suites();
            testCase.assertGreaterThan(numel(all), 200);
            for n = [1 3 4 5]
                seen = strings(1, 0);
                for k = 1:n
                    files = testCase.part(k + "/" + n);
                    testCase.verifyNotEmpty(files);
                    seen = [seen files]; %#ok<AGROW>
                end
                testCase.verifyEqual(sort(seen), sort(all), "n = " + n);
            end
        end

        function thePartsAreAboutEqual(testCase)
            total = zeros(1, 5);
            for k = 1:5
                for f = testCase.part(k + "/5")
                    total(k) = total(k) + dir(fullfile(testCase.Repo, "tests", f)).bytes;
                end
            end
            testCase.verifyLessThan(max(total), 1.1*min(total));
        end

        function withoutTheVariableTheWholeFolderRuns(testCase)
            testCase.verifyTrue(any(endsWith(testCase.taskTests(), "tests")));
        end

        function badValuesAreRefused(testCase)
            for bad = ["0/3" "4/3" "2" "a/b" "1/0" "1/3x"]
                setenv("PC_TEST_SHARD", bad);
                testCase.verifyError(@() buildfile, "phasecont:build:shard", bad);
            end
        end

        function everySuiteLoadsWithoutTheToolboxOnThePath(testCase)
            % MATLAB resolves an import when it loads the class, before the
            % suite puts the toolbox on the path. A run of the folder leaves
            % such a suite out with a warning, and nobody sees it.
            for f = testCase.suites()
                text = string(fileread(fullfile(testCase.Repo, "tests", f)));
                testCase.verifyEmpty(regexp(text, ...
                    "^\s*import\s+phasecont\.", "match", "lineanchors"), f);
            end
        end

        function everyTestClassEndsWithTest(testCase)
            % The parts are made from the files tests/*Test.m.
            d = dir(fullfile(testCase.Repo, "tests", "**", "*.m"));
            files = string(fullfile({d.folder}, {d.name}));
            missed = strings(1, 0);
            for f = files(~contains(files, filesep + ["+" "@"]))
                head = extractBefore(string(fileread(f)) + newline, newline);
                if startsWith(head, "classdef") && contains(head, "matlab.unittest.TestCase") ...
                        && (~endsWith(f, "Test.m") || fileparts(f) ~= fullfile(testCase.Repo, "tests"))
                    missed(end+1) = f; %#ok<AGROW>
                end
            end
            testCase.verifyEmpty(missed, strjoin(missed, newline));
        end
    end

    methods (Access = private)
        function names = suites(testCase)
            names = string({dir(fullfile(testCase.Repo, "tests", "*Test.m")).name});
        end

        function files = taskTests(~)
            plan = buildfile;
            files = plan("test").Tests;
            if ~isstring(files)
                files = files.paths;
            end
            files = reshape(files, 1, []);
        end

        function names = part(testCase, shard)
            setenv("PC_TEST_SHARD", shard);
            [~, stem, ext] = fileparts(testCase.taskTests());
            names = stem + ext;
        end
    end
end
