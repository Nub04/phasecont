classdef EquilibriaScaleTest < matlab.unittest.TestCase
    % Counts of equilibria for states far from size 1 and for decaying rate
    % terms. The true points are roots in closed form.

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
        function threeRootsOfACubicAtThreeSizes(testCase)
            % x' = x (s - x)(x + s) has the roots -s, 0 and s.
            for s = [1e-3 1 1e3]
                m = testCase.model("x*(s-x)*(x+s)/(s*s)", s);
                p = phasecont.equilibria(m, linspace(-2*s, 2*s, 41), ...
                    Tol = 1e-12*s, MergeTol = 1e-6*s);
                testCase.verifyEqual(sort([p.U]), [-s 0 s], AbsTol = 1e-8*s);
            end
        end

        function decayingRateTerms(testCase)
            % x' = exp(-x) - s has the one root -log(s).
            for s = [1e-4 1 1e4]
                m = testCase.model("exp(-x)-s", s);
                p = phasecont.equilibria(m, -log(s) + linspace(-1, 1, 11));
                testCase.verifyEqual([p.U], -log(s), AbsTol = 1e-8);
            end
        end

        function statesOfSizeAMillion(testCase)
            % The logistic model with K = s has the roots 0 and s.
            s = 1e6;
            m = testCase.model("x*(1-x/s)", s);
            p = phasecont.equilibria(m, Window = [-0.5*s 1.5*s]);
            testCase.verifyEqual(sort([p.U]), [0 s], AbsTol = 1e-6*s);
        end
    end

    methods
        function m = model(testCase, f, s)
            m = phasecont.Model.fromSource("par s=" + ...
                phasecont.internal.num2json(s) + newline + "init x=1" + ...
                newline + "x'=" + f + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
