classdef EquilibriumTest < matlab.unittest.TestCase
    % Tests phasecont.equilibrium.

    properties (Constant)
        Lorenz = "par s=10, r=28, b=2.6666666666666665" + newline + ...
            "init x=1,y=1,z=1" + newline + ...
            "x'=s*(y-x)" + newline + ...
            "y'=x*(r-z)-y" + newline + ...
            "z'=x*y-b*z" + newline + "done" + newline
        NoEq = "par a=1" + newline + "init x=0" + newline + ...
            "x'=x^2+a" + newline + "done" + newline
    end

    properties
        Dir
    end

    properties (TestParameter)
        Evaluator = {"jit", "fallback"}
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
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods
        function m = model(testCase, text, ev)
            f = fullfile(testCase.Dir, "m" + string(randi(1e9)) + ".ode");
            fid = fopen(f, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
            m = phasecont.Model(f, Evaluator = ev);
        end
    end

    methods (Test)
        function lorenzOrigin(testCase, Evaluator)
            m = testCase.model(testCase.Lorenz, Evaluator);
            pt = phasecont.equilibrium(m, [0.1 0.1 0.1]);
            testCase.verifyClass(pt, "phasecont.Point");
            testCase.verifyEqual(pt.U, zeros(3, 1), AbsTol = 1e-12);
            s = 10; r = 28; b = 8/3;
            J = [-s s 0; r -1 0; 0 0 -b];
            testCase.verifyEqual(sort(real(pt.Eigenvalues)), sort(eig(J)), ...
                RelTol = 1e-10);
            testCase.verifyEqual(pt.Label, "EP");
            testCase.verifyEqual(pt.P, [10; 28; 8/3]);
            testCase.verifyTrue(pt.Model == m);
        end

        function lorenzNontrivial(testCase, Evaluator)
            m = testCase.model(testCase.Lorenz, Evaluator);
            pt = phasecont.equilibrium(m, [8; 8; 27]);
            b = 8/3; r = 28;
            c = sqrt(b * (r - 1));
            testCase.verifyEqual(pt.U, [c; c; r - 1], AbsTol = 1e-10);
            testCase.verifySize(pt.Eigenvalues, [3 1]);
        end

        function stableFromTheEigenvalues(testCase, Evaluator)
            % The origin of the Lorenz model has the eigenvalues -b and the
            % roots of l^2 + (s + 1) l + s (1 - r): one is positive at r = 28
            % and all are negative at r = 0.5 (SPEC 8v, test 11).
            m = testCase.model(testCase.Lorenz, Evaluator);
            pt = phasecont.equilibrium(m, [0.1 0.1 0.1]);
            testCase.verifyEqual(pt.Stable, false);
            pt = phasecont.equilibrium(m, [0.1 0.1 0.1], Params = struct(r = 0.5));
            testCase.verifyTrue(all(real(pt.Eigenvalues) < 0));
            testCase.verifyEqual(pt.Stable, true);
        end

        function paramsChangeOnlyTheNamedOne(testCase)
            m = testCase.model(testCase.Lorenz, "jit");
            pt = phasecont.equilibrium(m, [0.1 0.1 0.1], Params = struct(b = 2));
            testCase.verifyEqual(pt.P, [10; 28; 2]);
            pt = phasecont.equilibrium(m, [0.1 0.1 0.1], Params = [1 2 3]);
            testCase.verifyEqual(pt.P, [1; 2; 3]);
        end

        function noEquilibriumIsNumericError(testCase, Evaluator)
            m = testCase.model(testCase.NoEq, Evaluator);
            testCase.verifyError(@() phasecont.equilibrium(m, 0.3), ...
                "phasecont:engine:numeric");
        end

        function aCubicOriginIsAcceptedOnlyAsTheFinalRulePromises(testCase, Evaluator)
            % SPEC "A singular Jacobian": a point with a singular Jacobian is
            % returned when F is exactly 0 there, or after at least two
            % shrinking Newton steps with |F| <= tol_f. x' = x^3 is accepted
            % about 1e-8 from the origin. The test asserts the size of that
            % distance and the eigenvalues, nothing about which start is
            % accepted other than the ones the rule names.
            m1 = testCase.model("init x=0" + newline + "x'=x^3" + newline + ...
                "done" + newline, Evaluator);
            pt = phasecont.equilibrium(m1, 0);
            testCase.verifyEqual(pt.U, 0);
            m2 = testCase.model("init x=0.01,y=0.5" + newline + "x'=x^3" + ...
                newline + "y'=-y" + newline + "done" + newline, Evaluator);
            pt = phasecont.equilibrium(m2, [0 0]);
            testCase.verifyEqual(pt.U, [0; 0]);
            pt = phasecont.equilibrium(m2, [0.01 0.5]);
            testCase.verifyEqual(pt.Label, "EP");
            testCase.verifyLessThanOrEqual(abs(pt.U(1)), 1e-7);
            testCase.verifyEqual(pt.U(2), 0, AbsTol = 1e-12);
            ev = sort(real(pt.Eigenvalues));
            testCase.verifyEqual(ev(1), -1, AbsTol = 1e-9);
            testCase.verifyLessThanOrEqual(abs(ev(2)), 1e-7);
        end

        function aBadlyScaledStartWithASmallResidualIsNotAnEquilibrium(testCase, Evaluator)
            % x' = 1e-11 (1 - x), y' = -1e8 (y - 1) has the only equilibrium
            % (1, 1). From (0, 1) the residual is 1e-11 and the pivots of
            % the Jacobian differ by 1e-19, so a solve that accepted a
            % singular Jacobian by the residual alone returned (0, 1). The
            % rule refuses it, as 1.0.0 did.
            txt = "par k=1e-11, g=1e8" + newline + "init x=0,y=1" + newline + ...
                "x'=k*(1-x)" + newline + "y'=-g*(y-1)" + newline + ...
                "done" + newline;
            m = testCase.model(txt, Evaluator);
            testCase.verifyError(@() phasecont.equilibrium(m, [0 1]), ...
                "phasecont:engine:numeric");
            % With g = 1 the Jacobian is not singular and (1, 1) is found.
            pt = phasecont.equilibrium(m, [0 1], Params = struct(g = 1));
            testCase.verifyEqual(pt.U, [1; 1], AbsTol = 1e-8);
        end

        function aSlowXModelIsRefusedFromFarStarts(testCase, Evaluator)
            % x' = 1e-11 (1 - x) y, y' = -1e8 (y - 1), only equilibrium
            % (1, 1). After the first step y = 1, the pivots then differ by
            % 1e-19 with |F| = 1e-11, and x is still 1 away from the
            % equilibrium. The rule asks for two shrinking steps and refuses
            % these starts (an earlier rule returned x = 1e-4 from (0, 1e4)).
            txt = "init x=0,y=1" + newline + "x'=1e-11*(1-x)*y" + newline + ...
                "y'=-1e8*(y-1)" + newline + "done" + newline;
            m = testCase.model(txt, Evaluator);
            for y0 = [1e4 5e3 1e5 1e3]
                testCase.verifyError(@() phasecont.equilibrium(m, [0 y0]), ...
                    "phasecont:engine:numeric", "start (0, " + y0 + ")");
            end
        end

        function badLengthIsEngineBadArg(testCase)
            m = testCase.model(testCase.Lorenz, "jit");
            testCase.verifyError(@() phasecont.equilibrium(m, [1 2]), ...
                "phasecont:engine:badArg");
        end

        function badOptions(testCase)
            m = testCase.model(testCase.Lorenz, "jit");
            testCase.verifyError( ...
                @() phasecont.equilibrium(m, [1 1 1], MaxIter = 0), ...
                "MATLAB:validators:mustBePositive");
            testCase.verifyError( ...
                @() phasecont.equilibrium(m, [1 1 1], Tol = Inf), ...
                "phasecont:model:badOption");
        end
    end
end
