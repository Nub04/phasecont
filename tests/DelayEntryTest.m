classdef DelayEntryTest < matlab.unittest.TestCase
    % equilibrium, equilibria and simulate refuse a delay model and name
    % phasecont.continuation.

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
        function theTextNamesContinuation(testCase)
            m = phasecont.Model.fromSource("par r=1" + newline + ...
                "init x=0.5" + newline + "x'=r*x*(1-delay(x,1))" + newline + ...
                "done" + newline);
            testCase.addTeardown(@() delete(m));
            calls = {@() phasecont.equilibrium(m, 1), ...
                @() phasecont.equilibria(m, [0 1]), ...
                @() phasecont.equilibria(m, Window = [-1 2]), ...
                @() phasecont.simulate(m, 1, [0 1])};
            names = ["equilibrium" "equilibria" "equilibria" "simulate"];
            for k = 1:numel(calls)
                try
                    calls{k}();
                    testCase.verifyFail(names(k) + " accepted a delay model");
                catch err
                    testCase.verifyEqual(string(err.identifier), ...
                        "phasecont:engine:badArg");
                    text = string(err.message);
                    testCase.verifySubstring(text, "delay terms");
                    testCase.verifySubstring(text, "phasecont.continuation");
                    testCase.verifySubstring(text, names(k));
                end
            end
        end
    end
end
