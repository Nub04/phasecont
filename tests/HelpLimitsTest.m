classdef HelpLimitsTest < matlab.unittest.TestCase
    % Limits that a help text states.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "tests")));
        end
    end

    methods (Test)
        function singlePrecisionSaysWhichTimesItUses(testCase)
            testCase.says("phasecont.ensemble", ...
                "integrates between the times rounded to single");
        end

        function fitSaysWhichModelsItRefuses(testCase)
            testCase.says("phasecont.fit", ...
                "erf, erfc, lgamma or a Bessel function cannot be fitted");
        end

        function fitRefusesWhatItsHelpSays(testCase)
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            m = testCase.model("x'=-erf(a*x)");
            tr = phasecont.simulate(m, 0.5, [0 1]);
            testCase.verifyEqual(tr.T(end), 1);
            testCase.verifyError(@() testCase.fitOf(m), ...
                "phasecont:engine:unsupportedModel");
            d = testCase.model("x'=-a*delay(x,1)");
            testCase.verifyError(@() testCase.fitOf(d), ...
                "phasecont:engine:badArg");
        end

        function rootsSayThatOneSearchIsNotInterrupted(testCase)
            testCase.says("phasecont.continuation", ...
                "The root search of one point is not interrupted");
        end

        function ensembleSaysThatACompileIsNotStopped(testCase)
            testCase.says("phasecont.ensemble", ...
                "started to compile is finished first");
        end

        function largeCycleRunsSayThatCancelTakesTime(testCase)
            testCase.says("phasecont.continuation", ...
                "limit cycle run of a model with hundreds of states");
        end

        function theBoxSearchSaysThatItCanMissPoints(testCase)
            testCase.says("phasecont.equilibria", "can miss equilibria");
        end
    end

    methods
        function m = model(testCase, f)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=0.5" + newline + f + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function fitOf(~, m)
            phasecont.fit(m, 0.5, [], [0.5; 1], [0.4; 0.3], Fit = "a", ...
                Observe = "x", T0 = 0, Dt = 0.01, FdStep = 1e-7, ...
                FdScale = 1, Tau = 1e-3, GradTol = 1e-8, StepTol = 1e-8, ...
                MaxIter = 5);
        end

        function says(testCase, name, sentence)
            text = join(split(strtrim(string(help(name)))), " ");
            testCase.verifySubstring(text, sentence);
        end
    end
end
