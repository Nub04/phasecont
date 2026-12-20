classdef CoordinatesSingularTest < matlab.unittest.TestCase
    % The singular set of the coordinate systems of phasecont.app.PhasePlane
    % (1.0.2, third pass): the linear-limit test of the Jacobian, the
    % exact evaluation of the model on the singular set, the axis line against isolated axis
    % equilibria, the removal of regular points on the singular set, and the
    % equal aspect of the guide grids. Each expected value follows from the
    % closed form stated in the test.

    properties (Constant)
        NotClassified = "equilibrium, not classified (coordinate singularity)"
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function app = makeApp(testCase, body, init, varargin)
            m = phasecont.Model.fromSource("@ total=3" + newline + body + newline + ...
                "init " + init + newline + "done" + newline, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, "Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(app));
        end

        function app = polarApp(testCase, rbody, tbody)
            app = testCase.makeApp("r'=" + rbody + newline + "theta'=" + tbody, ...
                "r=0.5,theta=1", Coordinates = "polar");
            app.showEquilibria(true);
        end

        function app = cylApp(testCase, zbody, zw)
            app = testCase.makeApp("r'=-r" + newline + "theta'=1" + newline + "z'=" + zbody, ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.setZWindow(zw);
            app.showEquilibria(true);
        end
    end

    methods (Test)
        % ---- R1: linear limit ----

        function aNonIntegerPowerIsAnEquilibriumWithoutAType(testCase)
            % x' = r^1.5 (cos, sin) and r^1.1 and r sqrt(r) with theta' = 1
            % have a field that goes to zero but a fit J(rad) that moves
            % like rad^0.5 or rad^0.1: the Jacobian limit is not shown to
            % exist, so the origin is marked and not classified.
            cases = ["r^1.5" "0"; "r^1.1" "0"; "r*sqrt(r)" "1"];
            for k = 1:size(cases, 1)
                label = cases(k, 1) + ", " + cases(k, 2);
                app = testCase.polarApp(cases(k, 1), cases(k, 2));
                testCase.assertNumElements(app.AutoSingular, 1, label);
                s = app.AutoSingular;
                testCase.verifyEqual(s.Type, testCase.NotClassified, label);
                testCase.verifyTrue(all(isnan(s.Jacobian), "all"), label);
                testCase.verifyEmpty(s.Eigenvalues, label);
                testCase.verifyFalse(s.Stable, label);
                testCase.verifyEqual(s.Display, [0 0], AbsTol = 1e-12);
                testCase.verifyEmpty(app.AutoEquilibria, label);
                testCase.verifyTrue(contains(app.Status, "Found 1 "), app.Status);
            end
        end

        function aWeakRealPartIsNotErased(testCase)
            % r' = 1e-3 r, theta' = 1000: x' = 1e-3 x - 1000 y,
            % y' = 1000 x + 1e-3 y, an unstable spiral with J = [1e-3 -1000; 1000 1e-3].
            app = testCase.polarApp("1e-3*r", "1000");
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Jacobian, [1e-3 -1000; 1000 1e-3], AbsTol = 1e-7);
            testCase.verifyEqual(app.AutoSingular.Type, "unstable spiral");
            testCase.verifyFalse(app.AutoSingular.Stable);
        end

        function aFieldOfDegreeTwoHasAZeroJacobianAndRotation(testCase)
            % r' = -r^2, theta' = 1: the degree-2 part of x' drops out, the
            % linear part is the rotation [0 -1; 1 0], a center.
            app = testCase.polarApp("-r^2", "1");
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Jacobian, [0 -1; 1 0], AbsTol = 1e-9);
            testCase.verifyEqual(app.AutoSingular.Display, [0 0], AbsTol = 1e-12);
        end

        function aDirectionDependentFieldOfDegreeOneHasNoType(testCase)
            % r' = r^2 sin(theta), theta' = 0: x' = r^2 sin(theta) cos(theta) and
            % so on is of degree 2, so J = 0 (non-hyperbolic); and
            % r' = r (1 - r), theta' = sin(theta) is of degree 1 and depends
            % on the direction: marked, not classified.
            app = testCase.polarApp("r^2*sin(theta)", "0");
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Jacobian, zeros(2), AbsTol = 1e-9);
            app = testCase.polarApp("r*(1-r)", "sin(theta)");
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Type, testCase.NotClassified);
            testCase.verifyEqual(app.RoughPoints, [0 0 0]);
        end

        function aSlowlyVanishingFieldIsAnEquilibriumWithoutAType(testCase)
            % r' = r^q, theta' = 1: at r = 0 the model gives r' = 0 (q > 0), so
            % the display field is zero at the origin and the origin is an
            % equilibrium. J(rad) grows like rad^(q-1), so the Jacobian limit
            % does not exist: marked, not classified.
            for q = ["0.3" "0.2"]
                label = "r' = r^" + q;
                app = testCase.polarApp("r^" + q, "1");
                testCase.assertNumElements(app.AutoSingular, 1, label);
                s = app.AutoSingular;
                testCase.verifyEqual(s.Type, testCase.NotClassified, label);
                testCase.verifyEqual(s.Display, [0 0], AbsTol = 1e-12);
                testCase.verifyEqual(app.RoughPoints, [0 0 0], label);
                testCase.verifyTrue(contains(app.Status, "Found 1 "), app.Status);
            end
        end

        function aConstantPushIsNoEquilibriumInPolarCoordinates(testCase)
            % r' = c + r (1 - r), theta' = 1: at r = 0 the model gives r' = c, so
            % the display field is c (cos(theta), sin(theta)) there, not zero:
            % no equilibrium.
            for c = ["0.002" "0.02" "0.0005"]
                app = testCase.polarApp(c + "+r*(1-r)", "1");
                testCase.verifyEmpty(app.AutoSingular, c);
                testCase.verifyEmpty(app.RoughPoints, c);
            end
        end

        % ---- R3: isolated equilibria on the polar axis ----

        function aCylindricalAxisPointOfDegreeTwoIsIsolated(testCase)
            % r' = -r, theta' = 1, z' = -z^2: x' = -x - y, y' = x - y, z' = -z^2
            % vanish only at the origin, where J = [-1 -1 0; 1 -1 0; 0 0 0].
            % The root z = 0 is a sample height of [-3 3] and a double root.
            testCase.checkAxis("-z^2", [-3 3], 0, [-1 -1 0; 1 -1 0; 0 0 0]);
            % The window [-1.1 2.3] has no sample at 0.
            testCase.checkAxis("-z^2", [-1.1 2.3], 0, [-1 -1 0; 1 -1 0; 0 0 0]);
        end

        function aCylindricalAxisPointOfDegreeThreeIsIsolated(testCase)
            testCase.checkAxis("-z^3", [-3 3], 0, [-1 -1 0; 1 -1 0; 0 0 0]);
            testCase.checkAxis("-z^3", [-1.1 2.3], 0, [-1 -1 0; 1 -1 0; 0 0 0]);
        end

        function aDoubleRootOffTheSamplesIsFound(testCase)
            % z' = (z - 0.5)^2 never changes sign. The minimum of the axial
            % field is refined with fminbnd; the height is found to about
            % sqrt(eps) of its scale, 1e-6 is the tolerance here.
            testCase.checkAxis("(z-0.5)^2", [-3 3], 0.5, [-1 -1 0; 1 -1 0; 0 0 0]);
        end

        function aSimpleAxisRootStaysClassified(testCase)
            % z' = -(z - 1): z = 1 is a stable node in z, a focus in x, y.
            testCase.checkAxis("-(z-1)", [-3 3], 1, [-1 -1 0; 1 -1 0; 0 0 -1]);
        end

        function aSphericalAxisPointOfDegreeTwoOrThreeIsIsolated(testCase)
            % rho' = -rho^k, theta' = 1, phi' = 0 (math) and the ISO model
            % r' = -r^k, theta' = 0, phi' = 1: the field is the rotation
            % about the z axis plus a term of degree k in the point, so
            % J = [0 -1 0; 1 0 0; 0 0 0] at the origin and nothing else vanishes.
            J = [0 -1 0; 1 0 0; 0 0 0];
            for k = ["2" "3"]
                a = testCase.makeApp("rho'=-rho^" + k + newline + "theta'=1" + newline + "phi'=0", ...
                    "rho=0.5,theta=1,phi=1", Coordinates = "spherical");
                a.showEquilibria(true);
                testCase.verifyIsolatedOrigin(a, J, "math " + k);
                b = testCase.makeApp("r'=-r^" + k + newline + "theta'=0" + newline + "phi'=1", ...
                    "r=0.5,theta=1,phi=1", Coordinates = "spherical", Convention = "iso");
                b.showEquilibria(true);
                testCase.verifyIsolatedOrigin(b, J, "iso " + k);
            end
        end

        function aLineOfEquilibriaIsNotMarkedAndCountsAgree(testCase)
            % r' = r (1 - r^2), theta' = sin(theta), z' = r (z - 1): the field
            % is zero on the whole axis. Only (1, 0, 1) and (-1, 0, 1) are
            % isolated equilibria: two points, the status counts two, the
            % note says the axis is a line, and nothing lies on the axis.
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=sin(theta)" + newline + "z'=r*(z-1)", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.showEquilibria(true);
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyNumElements(app.AutoEquilibria, 2);
            testCase.verifyTrue(contains(app.Status, "Found 2 "), app.Status);
            testCase.verifyTrue(any(contains(app.Notes, "line of equilibria")));
            marks = findobj(app.Axes, "Tag", "pc-auto-equilibrium");
            testCase.verifyNumElements(marks, 2);
            U = [app.AutoEquilibria.U];
            P = phasecont.internal.coordMap.forward("cylindrical", "math", U(1:3, :).');
            testCase.verifyGreaterThan(min(hypot(P(:, 1), P(:, 2))), 0.5);
        end

        function aSphericalAxisLineIsNotMarked(testCase)
            app = testCase.makeApp("rho'=0" + newline + "theta'=1" + newline + "phi'=0", ...
                "rho=1,theta=0,phi=1", Coordinates = "spherical");
            app.showEquilibria(true);
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyEmpty(app.AutoEquilibria);
            testCase.verifyTrue(any(contains(app.Notes, "line of equilibria")));
            testCase.verifyTrue(contains(app.Status, "Found 0 "), app.Status);
        end

        function aDirectionDependentAxisFieldIsNoLineOfEquilibria(testCase)
            % r' = sin(theta), theta' = 0, z' = 0: on the axis the field is
            % sin(theta) (cos(theta), sin(theta), 0), zero at theta = 0 and
            % pi but not at theta = pi/2 (length 1). And r' = 0, theta' = 0,
            % z' = sin(theta): zero at theta = 0, length 1 at pi/2. Neither
            % axis is a line of equilibria and no point of it is a root.
            bodies = ["r'=sin(theta)" + newline + "theta'=0" + newline + "z'=0"; ...
                "r'=0" + newline + "theta'=0" + newline + "z'=sin(theta)"];
            for k = 1:2
                app = testCase.makeApp(bodies(k), "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
                app.setZWindow([-3 3]);
                app.showEquilibria(true);
                label = "case " + k;
                testCase.verifyEmpty(app.AutoSingular, label);
                testCase.verifyEmpty(app.RoughPoints, label);
                testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")), label);
            end
        end

        function aSmallPushOnTheAxisIsNoEquilibriumAtZeroHeight(testCase)
            % r' = 0.002 + r (1 - r^2), z' = -z: the axis field is the push
            % 0.002 at every height and does not go to zero with the radius.
            app = testCase.makeApp("r'=0.002+r*(1-r^2)" + newline + "theta'=1" + newline + "z'=-z", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.showEquilibria(true);
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyEmpty(app.RoughPoints);
        end

        % ---- exact evaluation on the singular set (fifth pass) ----

        function theOriginIsReadFromTheModelAtR0(testCase)
            % r' = r (1 - r^2), theta' = 1: at r = 0 the model gives r' = 0
            % at every azimuth and the display field is zero; x' = x (1 - r^2) - y,
            % y' = y (1 - r^2) + x gives J = [1 -1; 1 1], eigenvalues 1 +- i.
            app = testCase.polarApp("r*(1-r^2)", "1");
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Jacobian, [1 -1; 1 1], AbsTol = 1e-6);
            testCase.verifyEqual(app.AutoSingular.Type, "unstable spiral");
            testCase.verifyEmpty(app.RoughPoints);
            testCase.verifyFalse(any(contains(app.Notes, "cannot be evaluated")));
        end

        function aPushOnASlowPowerIsNoEquilibrium(testCase)
            % r' = r^q + c, theta' = 1: at r = 0 the model gives r' = c,
            % which is not zero (the display field is c in every direction at
            % the origin), so there is no equilibrium however slowly r^q
            % falls. Each c is far above 1e3 eps S.
            cases = ["r^0.3+0.05" "r^0.3+0.01" "r^0.5+1e-3" "r^0.3+1e-6" "r*(1-r)+0.002"];
            for k = 1:numel(cases)
                app = testCase.polarApp(cases(k), "1");
                testCase.verifyEmpty(app.AutoSingular, cases(k));
                testCase.verifyEmpty(app.RoughPoints, cases(k));
                testCase.verifyFalse(any(contains(app.Notes, "cannot be evaluated")), cases(k));
            end
        end

        function aModelThatCannotBeEvaluatedAtTheOriginIsNotMarked(testCase)
            % r' = r sin(1/r) is bounded by r, but at r = 0 the model gives
            % sin(1/0) = NaN, and theta' = 1/r gives Inf there. The point is
            % not marked; a note says the model cannot be evaluated at (0, 0).
            cases = ["r*sin(1/r)" "0"; "r*sin(1/r)" "1"; "r*cos(1/r)" "0"; "r*(1-r^2)" "1/r"];
            for k = 1:size(cases, 1)
                label = "r' = " + cases(k, 1) + ", theta' = " + cases(k, 2);
                app = testCase.polarApp(cases(k, 1), cases(k, 2));
                testCase.verifyEmpty(app.AutoSingular, label);
                testCase.verifyEmpty(app.RoughPoints, label);
                testCase.verifyEqual(nnz(contains(app.Notes, "The model cannot be evaluated at (0, 0); check it by hand.")), 1, label);
            end
        end

        function aSlowPowerAloneStaysAnEquilibriumWithoutAType(testCase)
            % r' = r^0.3, theta' = 1 is evaluated exactly at r = 0 (zero), so
            % the origin is an equilibrium; the Jacobian limit does not exist.
            app = testCase.polarApp("r^0.3", "1");
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Type, testCase.NotClassified);
            testCase.verifyEqual(app.RoughPoints, [0 0 0]);
        end

        function aCylindricalAxisWithAConstantAxialRateHasNoEquilibrium(testCase)
            % r' = r^0.3, theta' = 1, z' = 0.01: on the axis z' = 0.01 is
            % not zero at any height, so no point of the axis is an equilibrium.
            app = testCase.makeApp("r'=r^0.3" + newline + "theta'=1" + newline + "z'=0.01", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.setZWindow([-3 3]);
            app.showEquilibria(true);
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyEmpty(app.RoughPoints);
            testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")));
        end

        function aCylindricalModelThatCannotBeEvaluatedOnTheAxisGivesOneNote(testCase)
            % theta' = 1/r is Inf on the whole axis: one note for the axis, no point.
            app = testCase.makeApp("r'=-r" + newline + "theta'=1/r" + newline + "z'=-z", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.setZWindow([-3 3]);
            app.showEquilibria(true);
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyEqual(nnz(contains(app.Notes, "cannot be evaluated")), 1);
        end

        function anAxialDerivativeThatDependsOnTheAzimuthIsNotClassified(testCase)
            % r' = -r, theta' = 1 and z' = z sin(theta): on the axis the
            % field is z (0, 0, sin(theta)), zero only at z = 0, where it
            % vanishes at every azimuth. The axial derivative is sin(theta),
            % which depends on the azimuth: the point is marked, not classified.
            app = testCase.cylApp("z*sin(theta)", [-2 2]);
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Type, testCase.NotClassified);
            testCase.verifyEqual(app.AutoSingular.Display, [0 0 0], AbsTol = 1e-9);
            testCase.verifyEqual(app.RoughPoints, [0 0 0]);
            % z' = z (1 - z) (1 + sin(theta) / 2): roots z = 0 and z = 1, and
            % the axial derivative there is (1 + sin(theta)/2) and -(1 + sin(theta)/2).
            app = testCase.cylApp("z*(1-z)*(1+0.5*sin(theta))", [-1 2]);
            testCase.assertNumElements(app.AutoSingular, 2);
            testCase.verifyEqual([app.AutoSingular.Type], [testCase.NotClassified testCase.NotClassified]);
            testCase.verifyEqual(sortrows(app.RoughPoints), [0 0 0; 0 0 1], AbsTol = 1e-9);
        end

        function aFieldThatIsZeroAtEightEquallySpacedAzimuthsIsNoLine(testCase)
            % z' = sin(4 theta) is zero at the eight azimuths k pi/4 and has
            % length 1 at theta = pi/8, so the axis is no line of equilibria;
            % z' = sin(2 theta) is zero at the four azimuths k pi/2.
            for body = ["sin(4*theta)" "sin(2*theta)"]
                app = testCase.makeApp("r'=0" + newline + "theta'=0" + newline + "z'=" + body, ...
                    "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
                app.setZWindow([-3 3]);
                app.showEquilibria(true);
                testCase.verifyEmpty(app.AutoSingular, body);
                testCase.verifyEmpty(app.RoughPoints, body);
                testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")), body);
            end
        end

        function aSphericalOriginAndPolesAreReadFromTheModel(testCase)
            % rho' = rho (1 - rho), theta' = 1, phi' = 0 (math) and the ISO
            % model r' = r (1 - r), theta' = 0, phi' = 1: x' = (1 - rho) x - y,
            % y' = (1 - rho) y + x, z' = (1 - rho) z. The origin has
            % J = [1 -1 0; 1 1 0; 0 0 1]. At the poles (0, 0, +-1), rho = 1,
            % the radial rate is 0, the rotation gives [0 -1; 1 0] and z' = (1 - rho) z
            % has the derivative -1 in z (d/dz of z (1 - |z|) at 1): J = [0 -1 0; 1 0 0; 0 0 -1].
            Jo = [1 -1 0; 1 1 0; 0 0 1];
            Jp = [0 -1 0; 1 0 0; 0 0 -1];
            a = testCase.makeApp("rho'=rho*(1-rho)" + newline + "theta'=1" + newline + "phi'=0", ...
                "rho=0.5,theta=1,phi=1", Coordinates = "spherical");
            b = testCase.makeApp("r'=r*(1-r)" + newline + "theta'=0" + newline + "phi'=1", ...
                "r=0.5,theta=1,phi=1", Coordinates = "spherical", Convention = "iso");
            for app = {a, b}
                app = app{1}; %#ok<FXSET>
                app.setWindow([-2 2 -2 2]);
                app.setZWindow([-2 2]);
                app.showEquilibria(true);
                testCase.assertNumElements(app.AutoSingular, 3);
                D = reshape([app.AutoSingular.Display], 3, []).';
                for k = 1:3
                    if norm(D(k, :)) < 1e-6
                        testCase.verifyEqual(app.AutoSingular(k).Jacobian, Jo, AbsTol = 1e-6);
                    else
                        testCase.verifyEqual(abs(D(k, :)), [0 0 1], AbsTol = 1e-9);
                        testCase.verifyEqual(app.AutoSingular(k).Jacobian, Jp, AbsTol = 1e-6);
                    end
                end
                testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")));
            end
        end

        function aRotationInThePolarAngleHasOnlyAnUnclassifiedOrigin(testCase)
            % Math rho' = 0, theta' = 0, phi' = 1 and ISO r' = 0, theta' = 1,
            % phi' = 0: the field is rho times the unit vector of increasing
            % polar angle, which is rho (cos(phi) cos(theta), cos(phi) sin(theta), -sin(phi)).
            % It is zero at rho = 0 only: at a pole (0, 0, z) it is z
            % (cos(theta), sin(theta), 0), not zero at any azimuth. The origin is
            % an equilibrium without a linearization, and there is no line.
            a = testCase.makeApp("rho'=0" + newline + "theta'=0" + newline + "phi'=1", ...
                "rho=0.5,theta=1,phi=1", Coordinates = "spherical");
            b = testCase.makeApp("r'=0" + newline + "theta'=1" + newline + "phi'=0", ...
                "r=0.5,theta=1,phi=1", Coordinates = "spherical", Convention = "iso");
            for app = {a, b}
                app = app{1}; %#ok<FXSET>
                app.setWindow([-2 2 -2 2]);
                app.setZWindow([-2 2]);
                app.showEquilibria(true);
                testCase.assertNumElements(app.AutoSingular, 1);
                testCase.verifyEqual(app.AutoSingular.Type, testCase.NotClassified);
                testCase.verifyEqual(app.AutoSingular.Display, [0 0 0], AbsTol = 1e-9);
                testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")));
            end
        end

        function aSphericalRadialRateThatDependsOnTheAzimuthMarksNothing(testCase)
            % rho' = sin(theta), theta' = 0, phi' = 0 (math): at rho = 0 and
            % at the poles the display field is sin(theta) times the radial
            % unit vector, not zero at theta = 1 (azimuth sample), so neither
            % the origin nor a pole is an equilibrium and the axis is no line.
            a = testCase.makeApp("rho'=sin(theta)" + newline + "theta'=0" + newline + "phi'=0", ...
                "rho=0.5,theta=1,phi=1", Coordinates = "spherical");
            a.setWindow([-2 2 -2 2]);
            a.setZWindow([-2 2]);
            a.showEquilibria(true);
            testCase.verifyEmpty(a.AutoSingular);
            testCase.verifyEmpty(a.RoughPoints);
            testCase.verifyFalse(any(contains(a.Notes, "line of equilibria")));
        end

        function theNullclineLegendListsOnlyTheDrawnCurves(testCase)
            % r' = r (1 - r^2), theta' = 1: theta' = 0 has no curve, so the
            % legend names r' = 0 only. With r' = 1 and theta' = 1 no curve
            % is drawn and there is no legend.
            app = testCase.polarApp("r*(1-r^2)", "1");
            app.showNullclines(true);
            lg = findall(app.Figure, "Tag", "pc-coord-legend");
            testCase.assertNumElements(lg, 1);
            testCase.verifyEqual(string(lg.String), "r' = 0");
            app = testCase.polarApp("1", "1");
            app.showNullclines(true);
            testCase.verifyEmpty(findall(app.Figure, "Tag", "pc-coord-legend"));
            testCase.verifyNumElements(findobj(app.Axes, "Tag", "pc-nullcline"), 2);
        end

        % ---- R4: regular points on the singular set ----

        function aRegularPointOnTheSingularSetIsDropped(testCase)
            % r' = r (1 - r^2), theta' = 1: the solver reaches r = 0, which
            % the singular analysis reports as one point; the unit circle
            % is a cycle and no equilibrium. One point, status "Found 1".
            app = testCase.polarApp("r*(1-r^2)", "1");
            testCase.verifyNumElements(app.AutoSingular, 1);
            testCase.verifyEmpty(app.AutoEquilibria);
            testCase.verifyTrue(contains(app.Status, "Found 1 "), app.Status);
            testCase.verifyNumElements(findobj(app.Axes, "Tag", "pc-auto-equilibrium"), 1);
        end

        % ---- E: equal aspect ----

        function polarCoordinatesAndThePolarGridHaveRoundCircles(testCase)
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=1", "r=0.5,theta=0", Coordinates = "polar");
            testCase.verifyEqual(app.Axes.DataAspectRatio, [1 1 1]);
            testCase.verifyEqual(string(app.Axes.DataAspectRatioMode), "manual");
            app.setCoordinates("euclidean");
            testCase.verifyEqual(string(app.Axes.DataAspectRatioMode), "auto");
            app.setGrid("polar");
            testCase.verifyEqual(app.Axes.DataAspectRatio, [1 1 1]);
            app.setGrid("none");
            testCase.verifyEqual(string(app.Axes.DataAspectRatioMode), "auto");
        end

        function aEuclideanPlaneWithoutAGuideKeepsAutoAspect(testCase)
            app = testCase.makeApp("x'=y" + newline + "y'=-x", "x=1,y=0");
            testCase.verifyEqual(string(app.Axes.DataAspectRatioMode), "auto");
            testCase.verifyEqual(string(app.Axes.PlotBoxAspectRatioMode), "auto");
        end

        function cylindricalAndSphericalHaveEqualHorizontalScales(testCase)
            app = testCase.makeApp("r'=0" + newline + "theta'=1" + newline + "z'=0", "r=1,theta=0,z=0", ...
                Coordinates = "cylindrical");
            d = app.Axes.DataAspectRatio;
            testCase.verifyEqual(d(1), d(2));
            testCase.verifyEqual(string(app.Axes.DataAspectRatioMode), "manual");
            app.setCoordinates("spherical");
            d = app.Axes.DataAspectRatio;
            testCase.verifyEqual(d, [1 1 1]);
            app.setCoordinates("euclidean");
            testCase.verifyEqual(string(app.Axes.DataAspectRatioMode), "auto");
            testCase.verifyEqual(app.Axes.PlotBoxAspectRatio, [1 1 1]);
        end

        function theAxesLimitsStayTheWindowInThe3DEqualAspectView(testCase)
            app = testCase.makeApp("r'=0" + newline + "theta'=1" + newline + "z'=0", "r=1,theta=0,z=0", ...
                Coordinates = "cylindrical");
            app.setZWindow([-1 3]);
            drawnow;
            pause(0.6);
            drawnow;
            testCase.verifyEqual([app.Axes.XLim app.Axes.YLim], app.Window);
            testCase.verifyEqual(app.Axes.ZLim, app.ZWindow);
            testCase.verifyEqual(app.ZWindow, [-1 3]);
        end
    end

    methods
        function checkAxis(testCase, zbody, zw, z0, J)
            % The cylindrical model r' = -r, theta' = 1, z' = ZBODY has one
            % singular-set equilibrium, at (0, 0, Z0), with Jacobian J.
            app = testCase.cylApp(zbody, zw);
            label = "z' = " + zbody + " on [" + join(string(zw), " ") + "]";
            testCase.assertNumElements(app.AutoSingular, 1, label);
            testCase.verifyEqual(app.AutoSingular.Display, [0 0 z0], label, AbsTol = 1e-6);
            testCase.verifyEqual(app.AutoSingular.Jacobian, J, label, AbsTol = 1e-5);
            testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")), label);
            testCase.verifyEmpty(app.AutoEquilibria, label);
            testCase.verifyTrue(contains(app.Status, "Found 1 "), app.Status);
        end

        function verifyIsolatedOrigin(testCase, app, J, label)
            testCase.assertNumElements(app.AutoSingular, 1, label);
            testCase.verifyEqual(app.AutoSingular.Display, [0 0 0], label, AbsTol = 1e-9);
            testCase.verifyEqual(app.AutoSingular.Jacobian, J, label, AbsTol = 1e-6);
            testCase.verifyFalse(any(contains(app.Notes, "line of equilibria")), label);
            testCase.verifyEmpty(app.AutoEquilibria, label);
        end
    end
end
