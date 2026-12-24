classdef EnsembleSingleRangeTest < matlab.unittest.TestCase
    % A start value or parameter too large for single precision is refused
    % with a short text that counts the members from 1.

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
        function theStartStateIsNamed(testCase)
            m = testCase.decay();
            text = testCase.refusal(@() phasecont.ensemble(m, [1 -1e308], ...
                [], [0 1], Backend = "cpu", Precision = "single", Dt = 0.1));
            testCase.verifySubstring(text, "x of member 2");
            testCase.verifySubstring(text, "-1e+308");
            testCase.verifyLessThan(strlength(text), 200);
        end

        function theParameterIsNamed(testCase)
            m = testCase.decay();
            text = testCase.refusal(@() phasecont.ensemble(m, [1 1], ...
                [1 1e300], [0 1], Backend = "cpu", Precision = "single", ...
                Dt = 0.1));
            testCase.verifySubstring(text, "a of member 2");
            testCase.verifySubstring(text, "1e+300");
            shared = testCase.refusal(@() phasecont.ensemble(m, 1, 1e300, ...
                [0 1], Backend = "cpu", Precision = "single", Dt = 0.1));
            testCase.verifySubstring(shared, "Parameter a");
            testCase.verifyFalse(contains(shared, "member"));
        end

        function doubleTakesTheSameValues(testCase)
            m = testCase.decay();
            r = phasecont.ensemble(m, [1 -1e308], [], [0 1], ...
                Backend = "cpu", Precision = "double", Dt = 0.1);
            testCase.verifyEqual(r.Members, 2);
            % The largest single number is still taken.
            r = phasecont.ensemble(m, double(realmax("single")), 0, [0 1], ...
                Backend = "cpu", Precision = "single", Dt = 0.5);
            testCase.verifyEqual(r.Status, "ok");
        end
    end

    methods
        function text = refusal(testCase, f)
            text = "";
            try
                f();
                testCase.verifyFail("the value was accepted");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:engine:badProblem");
                text = string(err.message);
            end
        end

        function m = decay(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=-a*x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
