classdef AotLongTempTest < matlab.unittest.TestCase
    % The AOT build works with a TEMP path of 150 characters: the compiler
    % gets the source under a short name.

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
        function aTempPathOf150CharactersBuilds(testCase)
            folder = string(tempname) + "_";
            folder = folder + join(repmat("p", 1, 150 - strlength(folder)), "");
            testCase.assertEqual(strlength(folder), 150);
            testCase.setTemp(folder);
            % A text of its own, so that no cached library is taken.
            phasecont.internal.aotHook([]);
            m = phasecont.Model.fromSource("par a=" + ...
                sprintf("%.17g", 1 + rand) + newline + "init x=1" + newline + ...
                "x'=-a*x*(1+" + sprintf("%.17g", rand) + ")" + newline + ...
                "done" + newline, Evaluator = "aot");
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(m.Evaluator, "aot");
            testCase.verifyLessThan(m.rhs(1), 0);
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

    end
end
