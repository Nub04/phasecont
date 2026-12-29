classdef AotTempNameTest < matlab.unittest.TestCase
    % A failed AOT build under a TEMP path with characters outside ASCII
    % names that path as the likely reason.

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
        function theWarningNamesTheTempPath(testCase)
            folder = string(tempname) + char([228 246 252]);
            testCase.setTemp(folder);
            phasecont.internal.aotHook(@(text) text + newline + ...
                "#error broken " + string(java.util.UUID.randomUUID()));
            out = string(evalc("m = testCase.model();"));
            out = regexprep(out, "\s+", " ");   % the command window wraps the warning
            testCase.verifyEqual(m.Evaluator, "jit");
            testCase.verifySubstring(out, "mex exited with status");
            testCase.verifySubstring(out, "TEMP");
            testCase.verifySubstring(out, "ASCII");
            testCase.verifySubstring(out, folder);
        end

        function anAsciiPathIsNotBlamed(testCase)
            phasecont.internal.aotHook(@(text) text + newline + ...
                "#error broken " + string(java.util.UUID.randomUUID()));
            testCase.assumeTrue(all(double(char(tempdir)) < 128));
            out = string(evalc("m = testCase.model();"));
            out = regexprep(out, "\s+", " ");   % the command window wraps the warning
            testCase.verifySubstring(out, "mex exited with status");
            testCase.verifyFalse(contains(out, "ASCII"));
        end
    end

    methods
        function setTemp(testCase, folder)
            % TEMP and TMP of this MATLAB for one test. The folder is made
            % below the real one and removed at the end as far as Windows
            % lets it: a library that was loaded stays.
            old = [string(getenv("TEMP")) string(getenv("TMP"))];
            mkdir(folder);
            testCase.addTeardown(@() testCase.restore(old, folder));
            setenv("TEMP", folder);
            setenv("TMP", folder);
            clear("tempdir")   % MATLAB keeps the first value
            testCase.assertEqual( ...
                lower(strip(string(tempdir), "right", filesep)), ...
                lower(string(folder)));
        end

        function restore(~, old, folder)
            setenv("TEMP", old(1));
            setenv("TMP", old(2));
            clear("tempdir")   % MATLAB keeps the first value
            [~, ~] = rmdir(folder, "s");
        end

        function m = model(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=-a*x" + newline + "done" + newline, ...
                Evaluator = "aot");
            testCase.addTeardown(@() delete(m));
        end
    end
end
