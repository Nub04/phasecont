classdef EaseNoiseTest < matlab.unittest.TestCase
    % A model with noise is refused with a sentence that says PhaseCont has
    % no noise terms yet. Needs the MEX binary.

    properties (TestParameter)
        Noisy = struct( ...
            "wiener", "wiener w" + newline + "x'=-x+w", ...
            "ran", "x'=-x+ran(1)", ...
            "normal", "x'=-x+normal(0,1)", ...
            "poisson", "x'=-x+poisson(1)", ...
            "markov", "x'=-x+z" + newline + "markov z 2" + newline + ...
                "{0} {1}" + newline + "{1} {0}")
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
        function theRefusalSaysThereAreNoNoiseTerms(testCase, Noisy)
            said = testCase.refusal(Noisy);
            testCase.verifySubstring(said, "for simulation only");
            testCase.verifySubstring(said, ...
                "PhaseCont has no noise terms yet (XPPAUT runs them).");
            testCase.verifyFalse(contains(said, ".."), said);
        end

        function scanModelSaysItToo(testCase, Noisy)
            R = phasecont.scanModel(Text = Noisy);
            said = join(R.Findings.Message(R.Findings.Tier == "refused"), newline);
            testCase.verifyEqual(R.Verdict, "refused");
            testCase.verifySubstring(said, "for simulation only");
            testCase.verifySubstring(said, ...
                "PhaseCont has no noise terms yet (XPPAUT runs them).");
        end

        function noiseBesideAGlobalEventSaysBoth(testCase)
            for model = ["wiener w" + newline + "x'=-x+w" + newline + "global 1 x-1 {x=0}", ...
                    "x'=-x+z" + newline + "markov z 2" + newline + "{0} {1}" + ...
                    newline + "{1} {0}" + newline + "global 1 x-1 {x=0}"]
                scan = phasecont.scanModel(Text = model);
                for said = [testCase.refusal(model), ...
                        join(scan.Findings.Message(scan.Findings.Tier == "refused"), newline)]
                    testCase.verifySubstring(said, "global events");
                    testCase.verifySubstring(said, ...
                        "PhaseCont has no noise terms yet (XPPAUT runs them).");
                    testCase.verifyFalse(contains(said, ".."), said);
                end
            end
        end

        function scanModelSaysNothingAboutNoiseForAGlobalEvent(testCase)
            R = phasecont.scanModel(Text = "x'=1" + newline + "global 1 x-1 {x=0}");
            testCase.verifyFalse(any(contains(R.Findings.Message, "noise")));
        end

        function aGlobalEventSaysNothingAboutNoise(testCase)
            said = testCase.refusal("x'=1" + newline + "global 1 x-1 {x=0}");
            testCase.verifySubstring(said, "global events");
            testCase.verifyFalse(contains(said, "noise"), said);
        end
    end

    methods
        function said = refusal(testCase, text)
            said = "";
            try
                phasecont.Model.fromSource(text);
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:model");
                said = string(err.message);
            end
        end
    end
end
