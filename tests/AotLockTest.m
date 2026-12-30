classdef AotLockTest < matlab.unittest.TestCase
    % When the lock of the AOT cache cannot be taken, one sentence names the
    % folder, in place of the text of a Java exception.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            testCase.assumeTrue(ispc, "the fault is in the Windows compiler tools");
            testCase.assumeNotEmpty( ...
                mex.getCompilerConfigurations("C", "Selected"), ...
                "no mex C compiler is selected (run mex -setup C)");
        end
    end

    methods (TestMethodSetup)
        function resetState(testCase)
            clear aotCompileBudget
            testCase.addTeardown(@() clear("aotCompileBudget"));
            testCase.addTeardown(@() phasecont.internal.aotHook([]));
            phasecont.internal.aotHook([]);
        end
    end

    methods (Test)
        function theWarningNamesTheCacheFolder(testCase)
            root = phasecont.internal.aotCacheRoot();
            % A second lock of the same file by this process throws.
            file = java.io.RandomAccessFile( ...
                char(fullfile(root, "publish.lock")), "rw");
            testCase.addTeardown(@() file.close());
            held = file.getChannel().lock(); %#ok<NASGU>
            phasecont.internal.aotHook(@(text) text + newline + "/* " ...
                + string(java.util.UUID.randomUUID()) + " */" + newline);
            out = string(evalc("m = testCase.model();"));
            out = regexprep(out, "\s+", " ");   % the command window wraps the warning
            testCase.verifyEqual(m.Evaluator, "jit");
            testCase.verifySubstring(out, "cannot be locked");
            testCase.verifySubstring(out, root);
            testCase.verifyFalse(contains(out, "java."));
        end
    end

    methods
        function m = model(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=-a*x" + newline + "done" + newline, ...
                Evaluator = "aot");
            testCase.addTeardown(@() delete(m));
        end
    end
end
