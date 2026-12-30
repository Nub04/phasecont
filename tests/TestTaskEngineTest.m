classdef TestTaskEngineTest < matlab.unittest.TestCase
    % "buildtool test" fails when pckern is not in the binary folder: every
    % engine test would skip itself and the run would pass.

    methods (Test)
        function theTaskFailsWithoutTheEngine(testCase)
            repo = fileparts(fileparts(mfilename("fullpath")));
            tmp = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            root = tmp.Folder;
            mkdir(fullfile(root, "tests", "+fixtures"));
            mkdir(fullfile(root, "scripts"));
            mkdir(fullfile(root, "empty"));
            copyfile(fullfile(repo, "buildfile.m"), root);
            copyfile(fullfile(repo, "tests", "+fixtures", "binFolder.m"), ...
                fullfile(root, "tests", "+fixtures"));
            writelines(["classdef OneTest < matlab.unittest.TestCase"
                "methods (Test)"
                "function one(testCase)"
                "testCase.verifyTrue(true);"
                "end"
                "end"
                "end"], fullfile(root, "tests", "OneTest.m"));
            old = getenv("PHASECONT_BIN");
            testCase.addTeardown(@() setenv("PHASECONT_BIN", old));
            setenv("PHASECONT_BIN", fullfile(root, "empty"));
            % The build plugins of the GitHub action keep a folder in
            % RUNNER_TEMP and remove it when a run ends. The runs below would
            % remove the one of the build that runs this test.
            temp = getenv("RUNNER_TEMP");
            testCase.addTeardown(@() setenv("RUNNER_TEMP", temp));
            setenv("RUNNER_TEMP", root);
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(root));
            plan = buildfile;
            r = []; %#ok<NASGU>
            out = string(evalc("r = run(plan, ""test"");"));
            out = regexprep(out, "\s+", " ");   % the command window wraps lines
            testCase.verifyTrue(r.Failed);
            testCase.verifySubstring(out, "pckern");
            testCase.verifySubstring(out, "buildtool mex test");
            % With the file the run goes on.
            writelines("stands in", ...
                fullfile(root, "empty", "pckern." + mexext));
            out = string(evalc("r = run(buildfile, ""test"");"));
            testCase.verifyFalse(r.Failed, out);
        end
    end
end
