classdef SimulateMaxStepsTest < matlab.unittest.TestCase
    % The warning of a run that used up its steps names MaxSteps, its value
    % and what to do.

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
        function aGivenLimitIsNamed(testCase)
            m = testCase.rotation();
            out = string(evalc( ...
                "tr = phasecont.simulate(m, [1 0], [0 100], MaxSteps = 5);"));
            out = join(split(out), " ");   % the console wraps lines
            testCase.verifySubstring(out, "MaxSteps = 5)");
            testCase.verifySubstring(out, "Give a larger MaxSteps");
        end

        function aGivenToleranceIsNamedToo(testCase)
            % With tolerances of the user a larger MaxSteps may not be the
            % answer: RelTol = 1e-30 takes all steps near t = 0.
            m = testCase.rotation();
            out = string(evalc("tr = phasecont.simulate(m, [1 0], [0 100], " ...
                + "MaxSteps = 5, RelTol = 1e-9);"));
            out = join(split(out), " ");   % the console wraps lines
            testCase.verifySubstring(out, "Give a larger MaxSteps");
            testCase.verifySubstring(out, "loosen the tolerances (RelTol = 1e-09, AbsTol = 1e-10)");
            out = string(evalc( ...
                "tr = phasecont.simulate(m, [1 0], [0 100], MaxSteps = 5);"));
            testCase.verifyFalse(contains(out, "loosen"));
        end

        function theDefaultLimitIsNamed(testCase)
            m = testCase.rotation();
            out = string(evalc("tr = phasecont.simulate(m, [1 0], [0 200], " ...
                + "Hmax = 1e-3, Thin = 0.5);"));
            out = join(split(out), " ");   % the console wraps lines
            testCase.verifySubstring(out, "MaxSteps = 100000)");
        end

        function aLimitBeyondTheCountOfTheEngineIsSaidToBeTooLarge(testCase)
            m = testCase.rotation();
            try
                phasecont.simulate(m, [1 0], [0 1], MaxSteps = 1e20);
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:model:badOption", ...
                    "wrong error for MaxSteps = 1e20: " + string(err.message));
                testCase.verifySubstring(string(err.message), ...
                    "MaxSteps must be at most 1.8e19", ...
                    "the text does not say that 1e20 is too large");
                return
            end
            testCase.verifyFail("MaxSteps = 1e20 was accepted");
        end
    end

    methods
        function m = rotation(testCase)
            m = phasecont.Model.fromSource("init x=1" + newline + ...
                "x'=y" + newline + "y'=-x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
