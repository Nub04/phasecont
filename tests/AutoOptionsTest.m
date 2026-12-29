classdef AutoOptionsTest < matlab.unittest.TestCase
    % continuation says once that it does not read the AUTO options of a
    % model file.

    properties (Constant)
        Id = "phasecont:continuation:ignoredOption"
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
        end
    end

    methods (Test)
        function theAutoOptionsAreNamedOnce(testCase)
            m = testCase.model("@ nmax=3,PARMIN=-1,parmax=-0.9" + newline ...
                + "@ ds=0.1,dsmin=0.01,dsmax=0.5,total=30" + newline);
            out = string(evalc("br = phasecont.continuation(m, [1], " ...
                + "Free = ""a"", MaxSteps = 3);"));
            out = regexprep(out, "\s+", " ");   % the command window wraps the warning
            testCase.verifySubstring(out, "continuation does not read");
            for name = ["nmax" "parmin" "parmax" "ds" "dsmin" "dsmax"]
                testCase.verifySubstring(lower(out), name);
            end
            testCase.verifyFalse(contains(out, "total"));
            testCase.verifyWarningFree(@() testCase.runOnce(m));
        end

        function theWarningHasItsId(testCase)
            m = testCase.model("@ nmax=3" + newline);
            testCase.verifyWarning(@() testCase.runOnce(m), testCase.Id);
        end

        function anotherOptionStaysQuiet(testCase)
            m = testCase.model("@ total=30,dt=0.1,ntst=20" + newline);
            testCase.verifyWarningFree(@() testCase.runOnce(m));
        end
    end

    methods
        function runOnce(~, m)
            phasecont.continuation(m, 1, Free = "a", MaxSteps = 3);
        end

        function m = model(testCase, extra)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=a-x" + newline + extra + ...
                "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
