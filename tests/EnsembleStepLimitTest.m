classdef EnsembleStepLimitTest < matlab.unittest.TestCase
    % A Runge-Kutta 4 run that needs more steps than the default MaxSteps
    % says so before it starts to wait, with the count of steps.

    properties (Constant)
        Id = "phasecont:ensemble:stepLimit"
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

    methods (TestMethodSetup)
        function hideStoppedMembers(testCase)
            old = warning("off", "phasecont:ensemble:memberStopped");
            testCase.addTeardown(@() warning(old));
        end
    end

    methods (Test)
        function moreStepsThanTheDefaultAreNamed(testCase)
            m = testCase.decay();
            r = []; %#ok<NASGU>
            out = string(evalc("r = phasecont.ensemble(m, 1, [], [0 20], " ...
                + "Backend = ""cpu"", Precision = ""double"", Dt = 1e-4);"));
            out = join(split(out), " ");   % the console wraps lines
            testCase.verifySubstring(out, "200000 steps");
            testCase.verifySubstring(out, "MaxSteps = 200000");
            testCase.verifyEqual(r.Status, "maxSteps");
        end

        function theCountIsTheOneOfTheEngine(testCase)
            m = testCase.decay();
            run = @(t) phasecont.ensemble(m, 1, [], t, ...
                Backend = "cpu", Precision = "double", Dt = 1e-4);
            r = testCase.verifyWarningFree(@() run([0 10]));
            testCase.verifyEqual(r.Status, "ok");
            r = testCase.verifyWarning(@() run([0 10.0001]), testCase.Id);
            testCase.verifyEqual(r.Status, "maxSteps");
            % Each interval between two output times rounds up by itself.
            out = string(evalc("run([0 5.00005 10.0001]);"));
            out = join(split(out), " ");   % the console wraps lines
            testCase.verifySubstring(out, "100002 steps");
        end

        function aMemberThatStopsEarlierIsNotPromisedMaxSteps(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=a-x^2" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            r = []; %#ok<NASGU>
            out = string(evalc("r = phasecont.ensemble(m, -5, [], [0 20], " ...
                + "Backend = ""cpu"", Precision = ""double"", Dt = 1e-4, " ...
                + "Bounds = 10);"));
            out = join(split(out), " ");   % the console wraps lines
            testCase.verifyEqual(r.Status, "bounds");
            testCase.verifySubstring(out, "200000 steps");
            testCase.verifyFalse(contains(out, "every member will stop"));
        end

        function aGivenMaxStepsStaysQuiet(testCase)
            m = testCase.decay();
            for most = [100 300000]
                testCase.verifyWarningFree(@() testCase.check(m, most));
            end
        end
    end

    methods
        function check(~, m, most)
            phasecont.ensemble(m, 1, [], [0 20], Backend = "cpu", ...
                Precision = "double", Dt = 1e-4, MaxSteps = most);
        end

        function m = decay(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=-a*x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
