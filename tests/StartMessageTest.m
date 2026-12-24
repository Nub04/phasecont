classdef StartMessageTest < matlab.unittest.TestCase
    % The messages of start and option mistakes of continuation, equilibrium
    % and equilibria name what was given and what to do.

    properties (Constant)
        Brus = ["x' = a - (b + 1)*x + x^2*y" "y' = b*x - x^2*y"]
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

    methods
        function m = model(testCase, eqs, varargin)
            m = phasecont.Model.fromEquations(eqs, varargin{:});
            testCase.addTeardown(@() delete(m));
        end

        function m = fold(testCase)
            m = testCase.model("x' = a + x^2", Params = struct(a = -1), ...
                Init = struct(x = -1));
        end

        function [m, eq] = brus(testCase)
            m = testCase.model(testCase.Brus, Params = struct(a = 1, b = 1.5), ...
                Init = struct(x = 1, y = 1.5));
            eq = phasecont.equilibrium(m, [1 1.5]);
        end

        function verifyMessage(testCase, f, id, parts)
            msg = "no error";
            got = "";
            try
                f();
            catch err
                msg = string(err.message);
                got = string(err.identifier);
            end
            testCase.verifyEqual(got, string(id), msg);
            for p = string(parts)
                testCase.verifySubstring(msg, p);
            end
        end
    end

    methods (Test)
    end
end
