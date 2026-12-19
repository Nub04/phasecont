classdef ClassifyLookaheadTest < matlab.unittest.TestCase
    % Tests the Newton look-ahead of Point.classify (SPEC section 8ac,
    % "Look-ahead at a degenerate stop point"). Newton's method converges
    % linearly at a singular equilibrium (x -> x/2 for x' = x^2), so the point
    % that phasecont.equilibrium returns has a Jacobian entry of about 1e-10
    % that the matrix alone cannot tell from a genuine slow rate. Point.classify
    % takes one Newton step from the point and reads a real eigenvalue as zero
    % when that step would move it by at least a quarter of its size. Every
    % model is written here.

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

    methods (Access = private)
        function m = ode(testCase, rhs, params)
            % A model with x', y', z' given by RHS, one line per state.
            if nargin < 3
                params = "";
            end
            states = ["x" "y" "z" "w"];
            text = "";
            if params ~= ""
                text = "par " + params + newline;
            end
            for k = 1:numel(rhs)
                text = text + states(k) + "'=" + rhs(k) + newline;
            end
            m = phasecont.Model.fromSource(text + "done" + newline, ...
                Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
        end

        function verifyMatrixRule(testCase, pt)
            % The label of the Point is the one of the matrix alone.
            c = pt.classify();
            d = phasecont.internal.classifyJacobian(c.Jacobian, false, []);
            testCase.verifyEqual(c, d);
        end
    end

    methods (Test)
        function squareWithContractionReadsZeroEigenvalue(testCase)
            % Owner item b. x' = x^2, y' = -y has J = diag(0, -1) at the
            % origin. Newton stops at x of about 7e-11 with J = diag(1.4e-10,
            % -1), a saddle by the matrix rule.
            m = testCase.ode(["x^2" "-y"]);
            for x0 = {[0.01 0.5], [0.3 -1], [-0.02 2]}
                pt = phasecont.equilibrium(m, x0{1});
                c = pt.classify();
                testCase.verifyEqual(c.Type, "zero eigenvalue", ...
                    "start " + mat2str(x0{1}) + " stopped at " + ...
                    mat2str(pt.U, 6));
                testCase.verifyFalse(c.Hyperbolic);
                testCase.verifyEqual(c.Stable, false(0, 1));
                testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [1 0 1]);
                testCase.verifyEqual(c.Borderline, "zeroD");
                testCase.verifyEqual(pt.Type, "zero eigenvalue");
            end
        end

        function squareWithTwoContractionsIsNonHyperbolic(testCase)
            m = testCase.ode(["x^2" "-y" "-2*z"]);
            for x0 = {[0.01 0.5 0.1], [-0.3 1 -1]}
                pt = phasecont.equilibrium(m, x0{1});
                c = pt.classify();
                testCase.verifyEqual(c.Type, ...
                    "non-hyperbolic (2 stable, 0 unstable, 1 on the imaginary axis)");
                testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [2 0 1]);
                testCase.verifyEqual(c.Borderline, "zeroRe");
            end
        end

        function genuineSlowRateBesideTheZeroIsKept(testCase)
            % x' = x^2, y' = -1e-10 y: the x direction is zero and the y rate
            % stays a rate, counted stable. The stop point has J = diag(1.2e-10
            % to 1.5e-10, -1e-10), whose trace is positive.
            m = testCase.ode(["x^2" "-1e-10*y"]);
            pt = phasecont.equilibrium(m, [0.01 0.5]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [1 0 1]);
            m3 = testCase.ode(["x^2" "-1e-10*y" "-2*z"]);
            pt = phasecont.equilibrium(m3, [0.01 0.5 0.1]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (2 stable, 0 unstable, 1 on the imaginary axis)");
        end

        function coupledSquareReadsZeroEigenvalue(testCase)
            % x' = x y - x^2, y' = -y: J = [y-2x x; 0 -1] is triangular and
            % the first rate is -2x.
            m = testCase.ode(["x*y-x^2" "-y"]);
            pt = phasecont.equilibrium(m, [0.01 0.5]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [1 0 1]);
        end

        function cubeAtTolOneEMinusEightReadsZeroEigenvalue(testCase)
            % At Tol 1e-8. The default Tol is the next test.
            m = testCase.ode(["x^3" "-y"]);
            pt = phasecont.equilibrium(m, [0.01 0.5], Tol = 1e-8);
            c = pt.classify();
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            m3 = testCase.ode(["x^3" "-y" "-2*z"]);
            pt = phasecont.equilibrium(m3, [0.01 0.5 0.1], Tol = 1e-8);
            c = pt.classify();
            testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [2 0 1]);
        end

        function cubeAtTheDefaultTolReadsZeroEigenvalue(testCase)
            % With the degenerate accept of the equilibrium solve (SPEC "A
            % singular Jacobian") x' = x^3, y' = -y is returned at the
            % default Tol, at x of about 1e-8 with J = diag(3.2e-16, -1).
            % The matrix rule reads that diagonal entry as the residue of a
            % zero eigenvalue (ClassifyTest, residueOfAZeroEigenvalue...).
            m = testCase.ode(["x^3" "-y"]);
            pt = phasecont.equilibrium(m, [0.01 0.5]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [1 0 1]);
            testCase.verifyEqual(c.Hyperbolic, false);
        end

        function twoSquaresAreBothZero(testCase)
            % x' = x^2, y' = y^2: both rates are 2 x of the stop point.
            m = testCase.ode(["x^2" "y^2"]);
            pt = phasecont.equilibrium(m, [0.01 0.02]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            testCase.verifyEqual([c.NStable c.NUnstable c.NCenter], [0 0 2]);
        end

        function coupledThreeStateBlockReadsZeroEigenvalue(testCase)
            % The three states are linked in a ring through the tiny y, so the
            % Jacobian is one irreducible block and the eigenvalue near zero
            % is found by eig, not read from a diagonal entry.
            m = testCase.ode(["x^2+0.5*y" "-y+0.2*z" "-2*z+0.1*x*y"]);
            pt = phasecont.equilibrium(m, [0.01 0.01 0.01]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (2 stable, 0 unstable, 1 on the imaginary axis)");
        end

        function oneDimensionalSquareReadsZeroEigenvalue(testCase)
            m = testCase.ode("x^2");
            pt = phasecont.equilibrium(m, 0.01);
            testCase.verifyEqual(pt.classify().Type, "zero eigenvalue");
        end

        function regularFoldPointsKeepTheirLabels(testCase)
            % x' = x^2 - mu is regular for mu > 0: the roots are +-sqrt(mu).
            for mu = [1e-2 1e-6]
                m = testCase.ode(["x^2-mu" "-y"], "mu=" + sprintf("%.17g", mu));
                pt = phasecont.equilibrium(m, [2*sqrt(mu) 0.5]);
                testCase.verifyEqual(pt.classify().Type, "saddle", ...
                    "mu " + string(mu));
                testCase.verifyMatrixRule(pt);
                pt = phasecont.equilibrium(m, [-2*sqrt(mu) 0.5]);
                testCase.verifyEqual(pt.classify().Type, ...
                    "stable node", "mu " + string(mu));
                testCase.verifyMatrixRule(pt);
            end
        end

        function linearModelIsUnchanged(testCase)
            % A linear model has the same Jacobian after any step, so the
            % look-ahead moves no eigenvalue and the matrix rule decides.
            m = testCase.ode(["-x" "-1e-10*y" "-2*z"]);
            pt = phasecont.equilibrium(m, [0.3 0.2 0.1]);
            c = pt.classify();
            testCase.verifyEqual(c.Type, "stable node (3 stable, 0 unstable)");
            testCase.verifyEqual(c.Borderline, strings(1, 0));
            testCase.verifyMatrixRule(pt);
        end

        function classicalModelsAreUnchanged(testCase)
            nl = newline;
            models = { ...
                "par a=0.7,b=0.3,s=0.9,r=1.1" + nl + "x'=a*x-b*x*y" + nl + ...
                    "y'=r*x*y-s*y" + nl + "done" + nl, [0.8 2.3]; ...
                "par d=0" + nl + "x'=y" + nl + "y'=-sin(x)-d*y" + nl + ...
                    "done" + nl, [0.01 0.01]; ...
                "par d=0.1" + nl + "x'=y" + nl + "y'=-sin(x)-d*y" + nl + ...
                    "done" + nl, [3.1 0.01]; ...
                "par d=0" + nl + "x'=y" + nl + "y'=x-x^3-d*y" + nl + ...
                    "done" + nl, [1.1 0.1]; ...
                "par mu=1" + nl + "x'=y" + nl + "y'=mu*(1-x^2)*y-x" + nl + ...
                    "done" + nl, [0.01 0.01]; ...
                "par sg=10,rho=28,be=2.6666666666666665" + nl + ...
                    "x'=sg*(y-x)" + nl + "y'=rho*x-y-x*z" + nl + ...
                    "z'=x*y-be*z" + nl + "done" + nl, [0.01 0.01 0.01]; ...
                "par sg=10,rho=28,be=2.6666666666666665" + nl + ...
                    "x'=sg*(y-x)" + nl + "y'=rho*x-y-x*z" + nl + ...
                    "z'=x*y-be*z" + nl + "done" + nl, [8 8 27]};
            for k = 1:size(models, 1)
                m = phasecont.Model.fromSource(models{k, 1}, Evaluator = "jit");
                testCase.addTeardown(@() delete(m));
                pt = phasecont.equilibrium(m, models{k, 2});
                testCase.verifyMatrixRule(pt);
            end
        end

        function pointThatIsNotAnEquilibriumKeepsTheMatrixRule(testCase)
            % A Point built by hand away from an equilibrium has a large
            % Newton step. The look-ahead does not apply to it.
            m = testCase.ode(["y" "-sin(x)"]);
            pt = phasecont.Point(U = [1; 0.5], P = zeros(0, 1), Label = "EP", ...
                Model = m);
            testCase.verifyMatrixRule(pt);
        end

        function singularJacobianKeepsTheMatrixRule(testCase)
            % At the exact origin of x' = x^2 the Jacobian is 0 and the step is
            % not finite: the matrix band decides, with no warning.
            m = testCase.ode(["x^2" "-y"]);
            pt = phasecont.Point(U = [0; 0], P = zeros(0, 1), Label = "EP", ...
                Model = m);
            testCase.verifyWarningFree(@() pt.classify());
            testCase.verifyEqual(pt.classify().Type, "zero eigenvalue");
            testCase.verifyMatrixRule(pt);
        end

        function matrixCallersAreUnchanged(testCase)
            % classifyJacobian with no look-ahead matrix is the matrix rule,
            % and so is Branch.classify (tested in ClassifyTest).
            c = phasecont.internal.classifyJacobian(diag([1.4e-10 -1]), false, []);
            testCase.verifyEqual(c.Type, "saddle");
            c = phasecont.internal.classifyJacobian( ...
                diag([-1 -1e-10 -2]), false, []);
            testCase.verifyEqual(c.Type, "stable node (3 stable, 0 unstable)");
            c = phasecont.internal.classifyJacobian(diag([-1e12 -1e-4]), false, []);
            testCase.verifyEqual(c.Type, "zero eigenvalue");
        end

        function lookaheadMatrixDecidesOnRealEigenvalues(testCase)
            J = diag([1.4e-10 -1]);
            % The step that halves the first entry moves it by half of itself.
            J2 = diag([0.7e-10 -1]);
            c = phasecont.internal.classifyJacobian(J, false, [], J2);
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            testCase.verifyEqual(c.Jacobian, J);
            testCase.verifyEqual(c.Tol, 200*eps);
            % The same matrix as its own look-ahead: no eigenvalue moves.
            c = phasecont.internal.classifyJacobian(J, false, [], J);
            testCase.verifyEqual(c.Type, "saddle");
            % A change of 1 part in 100 is far below the quarter.
            c = phasecont.internal.classifyJacobian(J, false, [], ...
                diag([1.39e-10 -1]));
            testCase.verifyEqual(c.Type, "saddle");
            % Three states, one of them in the middle of a block triangular
            % matrix with a large coupling.
            B = [-1 1e8 0; 0 2e-9 0; 0 0 -2];
            c = phasecont.internal.classifyJacobian(B, false, [], ...
                [-1 1e8 0; 0 1e-9 0; 0 0 -2]);
            testCase.verifyEqual(c.Type, ...
                "non-hyperbolic (2 stable, 0 unstable, 1 on the imaginary axis)");
            c = phasecont.internal.classifyJacobian(B, false, []);
            testCase.verifyEqual(c.Type, ...
                "saddle (2 stable, 1 unstable)");
            % One dimension.
            c = phasecont.internal.classifyJacobian(2e-10, false, [], 1e-10);
            testCase.verifyEqual(c.Type, "zero eigenvalue");
            c = phasecont.internal.classifyJacobian(2e-10, false, []);
            testCase.verifyEqual(c.Type, "unstable");
        end

        function lookaheadIgnoresRoundingOnADefectiveEigenvalue(testCase)
            % [-1 1; 0 -1] has the double eigenvalue -1 and one eigenvector,
            % so w'v is about eps and the first-order formula gives a change
            % of order 1 for a change of 1e-16 in an entry, where the
            % eigenvalues move by 1e-8. The paired change is the true one.
            for e = [1e-16 1e-15 1e-12]
                for J = {[-1 1; 0 -1], blkdiag([-1 1; 0 -1], -2), ...
                        [-1e-6 1; 0 -1e-6]}
                    J = J{1}; %#ok<FXSET>
                    J2 = J;
                    J2(2, 1) = e;
                    if J(1, 1) == -1e-6 && e > 1e-15
                        continue    % sqrt(e) is then the size of the rate
                    end
                    c0 = phasecont.internal.classifyJacobian(J, false, []);
                    c = phasecont.internal.classifyJacobian(J, false, [], J2);
                    testCase.verifyEqual(c, c0, "n " + size(J, 1) + ", e " + e);
                end
            end
        end

        function lookaheadDoesNotWidenAComplexPair(testCase)
            J = 1e-10*[0 -1; 1 0] + diag([1e-10 1e-10]);
            c0 = phasecont.internal.classifyJacobian(J, false, []);
            c = phasecont.internal.classifyJacobian(J, false, [], 0.5*J);
            testCase.verifyEqual(c, c0);
        end

        function lookaheadDoesNotChangeAMap(testCase)
            c0 = phasecont.internal.classifyJacobian(diag([0.5 2]), true, []);
            c = phasecont.internal.classifyJacobian(diag([0.5 2]), true, [], ...
                diag([0.25 2]));
            testCase.verifyEqual(c, c0);
        end
    end
end
