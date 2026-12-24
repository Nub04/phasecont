classdef EquilibriaBlocksTest < matlab.unittest.TestCase
    % equilibria on a map with Iterate above 1 sends the starts to the engine
    % in blocks, so that Ctrl+C acts between two of them. The blocks give the
    % bytes of one call.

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
        function blocksGiveTheBytesOfOneCall(testCase)
            m = phasecont.Model.fromSource("par r=3.9" + newline + ...
                "init x=0.3" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
                "@ meth=discrete" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            k = 100000;
            X0 = linspace(-0.2, 1.2, 250);
            opts = "{""max_newton"":50,""tol_x"":" + ...
                phasecont.internal.num2json(1e-10) + ",""tol_f"":" + ...
                phasecont.internal.num2json(1e-10) + ",""iterate"":" + k + "}";
            [U, E, res, status] = phasecont.internal.gateway( ...
                "model_equilibrium_many", m.Id, X0, m.ParameterValues, char(opts));
            [~, raw] = phasecont.equilibria(m, X0, Iterate = k);
            testCase.verifyEqual(size(raw.U), [1 250]);
            testCase.verifyTrue(isequaln(raw.U, U));
            testCase.verifyTrue(isequaln(raw.Eigenvalues, E));
            testCase.verifyEqual(isreal(raw.Eigenvalues), isreal(E));
            testCase.verifyTrue(isequaln(raw.Residual, res));
            testCase.verifyEqual(raw.Converged, status == 0);
        end
    end
end
