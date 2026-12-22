classdef GatewayOutputsTest < matlab.unittest.TestCase
    % A gateway command with several outputs writes only the ones it was
    % asked for. Every test loads pckern.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function equilibriumManyWithFewerOutputs(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=a-x*x" + newline + "done");
            testCase.addTeardown(@() delete(m));
            for X0 = {[1 2 -2], zeros(1, 0)}
                x = X0{1};
                [U, ev, res, st] = phasecont.internal.gateway( ...
                    "model_equilibrium_many", m.Id, x, 1, '');
                testCase.verifySize(st, size(x));
                for k = 1:100
                    U1 = phasecont.internal.gateway("model_equilibrium_many", m.Id, x, 1, '');
                    [U2, ev2] = phasecont.internal.gateway( ...
                        "model_equilibrium_many", m.Id, x, 1, '');
                    [U3, ev3, res3] = phasecont.internal.gateway( ...
                        "model_equilibrium_many", m.Id, x, 1, '');
                end
                testCase.verifyTrue(isequaln(U1, U) && isequaln(U2, U) && isequaln(U3, U));
                testCase.verifyTrue(isequaln(ev2, ev) && isequaln(ev3, ev) && isequaln(res3, res));
            end
        end
    end
end
