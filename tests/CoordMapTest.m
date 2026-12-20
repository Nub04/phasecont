classdef CoordMapTest < matlab.unittest.TestCase
    % Tests phasecont.internal.coordMap: the forward map, the inverse, the
    % Jacobian and the pushed-forward vector of polar, cylindrical and the
    % two spherical conventions. Every expected value is computed by hand
    % from the formulas in the help of cm. No engine is needed.

    properties (Constant)
        S3 = sqrt(3)
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
        end
    end

    methods (Test)
        function polarForwardAtKnownPoint(testCase)
            % r = 2, theta = pi/3: x = 2 cos(pi/3) = 1, y = 2 sin(pi/3) = sqrt(3).
            P = phasecont.internal.coordMap.forward("polar", "math", [2 pi/3]);
            testCase.verifyEqual(P, [1 testCase.S3], AbsTol = 1e-15);
        end

        function cylindricalForwardAtKnownPoint(testCase)
            % r = 2, theta = pi/2, z = 5 gives (0, 2, 5).
            P = phasecont.internal.coordMap.forward("cylindrical", "math", [2 pi/2 5]);
            testCase.verifyEqual(P, [0 2 5], AbsTol = 1e-15);
        end

        function sphericalConventionsGiveTheSamePoint(testCase)
            % Math (rho, azimuth, polar) = (2, pi/2, pi/3): x = 2 sin(pi/3) cos(pi/2) = 0,
            % y = 2 sin(pi/3) sin(pi/2) = sqrt(3), z = 2 cos(pi/3) = 1.
            Pm = phasecont.internal.coordMap.forward("spherical", "math", [2 pi/2 pi/3]);
            testCase.verifyEqual(Pm, [0 testCase.S3 1], AbsTol = 1e-15);
            % ISO (r, polar, azimuth) = (2, pi/3, pi/2) is the same point.
            Pi = phasecont.internal.coordMap.forward("spherical", "iso", [2 pi/3 pi/2]);
            testCase.verifyEqual(Pi, [0 testCase.S3 1], AbsTol = 1e-15);
        end

        function inverseOfForwardOnTheCanonicalDomain(testCase)
            cm = phasecont.internal.coordMap;
            rng(7);
            K = 50;
            r = 0.1 + 3 * rand(K, 1);
            az = -pi + 2 * pi * rand(K, 1) * 0.999 + 1e-3;     % inside (-pi, pi)
            pol = 0.05 + (pi - 0.1) * rand(K, 1);             % inside (0, pi)
            z = randn(K, 1);
            cases = {"polar", "math", [r az]; ...
                "cylindrical", "math", [r az z]; ...
                "spherical", "math", [r az pol]; ...
                "spherical", "iso", [r pol az]};
            for k = 1:size(cases, 1)
                [sys, conv, Q] = cases{k, :};
                P = cm.forward(sys, conv, Q);
                testCase.verifyEqual(cm.inverse(sys, conv, P), Q, AbsTol = 1e-12);
                % The other way round holds for every display point.
                P2 = randn(K, size(P, 2));
                testCase.verifyEqual(cm.forward(sys, conv, cm.inverse(sys, conv, P2)), P2, ...
                    AbsTol = 1e-12);
            end
        end

        function inverseKeepsTheAnglesInTheirRanges(testCase)
            cm = phasecont.internal.coordMap;
            % (-1, 0) and (-1, -0) both have azimuth pi, never -pi.
            Q = cm.inverse("polar", "math", [-1 0; -1 -0; 1 0; 0 -1; 0 0]);
            testCase.verifyEqual(Q(:, 2), [pi; pi; 0; -pi/2; 0]);
            testCase.verifyEqual(Q(:, 1), [1; 1; 1; 1; 0]);
            % Polar angle in [0, pi] and azimuth in (-pi, pi] for spherical.
            Qm = cm.inverse("spherical", "math", [0 0 -2; 0 0 3; -1 -0 0; 0 0 0]);
            testCase.verifyEqual(Qm(:, 3), [pi; 0; pi/2; 0]);
            testCase.verifyEqual(Qm(:, 2), [0; 0; pi; 0]);
            testCase.verifyEqual(Qm(:, 1), [2; 3; 1; 0]);
            Qi = cm.inverse("spherical", "iso", [0 0 -2; -1 -0 0]);
            testCase.verifyEqual(Qi(:, 2), [pi; pi/2]);
            testCase.verifyEqual(Qi(:, 3), [0; pi]);
        end

        function wrapKeepsTheHalfOpenRange(testCase)
            w = phasecont.internal.coordMap.wrap([-pi pi 3*pi -3*pi 0.5 -0.5 7]);
            testCase.verifyEqual(w, [pi pi pi pi 0.5 -0.5 7 - 2*pi], AbsTol = 1e-15);
        end

        function polarJacobianMatchesTheFormula(testCase)
            % At (r, theta) = (2, pi/3): [cos -r sin; sin r cos] = [1/2 -sqrt(3); sqrt(3)/2 1].
            J = phasecont.internal.coordMap.jacobian("polar", "math", [2 pi/3]);
            testCase.verifyEqual(J(:, :, 1), [0.5 -testCase.S3; testCase.S3/2 1], AbsTol = 1e-15);
        end

        function cylindricalJacobianMatchesTheFormula(testCase)
            J = phasecont.internal.coordMap.jacobian("cylindrical", "math", [2 pi/3 9]);
            testCase.verifyEqual(J(:, :, 1), [0.5 -testCase.S3 0; testCase.S3/2 1 0; 0 0 1], ...
                AbsTol = 1e-15);
        end

        function sphericalJacobiansMatchTheFormulas(testCase)
            % Math, (rho, theta, phi) = (2, pi/2, pi/3): sin(phi) = sqrt(3)/2, cos(phi) = 1/2,
            % cos(theta) = 0, sin(theta) = 1. The entries are
            % [sp ct, -rho sp st, rho cp ct; sp st, rho sp ct, rho cp st; cp, 0, -rho sp].
            Jm = phasecont.internal.coordMap.jacobian("spherical", "math", [2 pi/2 pi/3]);
            hand = [0 -testCase.S3 0; testCase.S3/2 0 1; 0.5 0 -testCase.S3];
            testCase.verifyEqual(Jm(:, :, 1), hand, AbsTol = 1e-15);
            % ISO, (r, polar, azimuth) = (2, pi/3, pi/2): the columns for the two angles trade places.
            Ji = phasecont.internal.coordMap.jacobian("spherical", "iso", [2 pi/3 pi/2]);
            testCase.verifyEqual(Ji(:, :, 1), hand(:, [1 3 2]), AbsTol = 1e-15);
        end

        function jacobiansMatchCentralDifferences(testCase)
            cm = phasecont.internal.coordMap;
            rng(3);
            cases = {"polar", "math", [1.3 0.4]; "cylindrical", "math", [1.3 0.4 0.7]; ...
                "spherical", "math", [1.3 0.4 1.1]; "spherical", "iso", [1.3 1.1 0.4]};
            h = 1e-6;
            for k = 1:size(cases, 1)
                [sys, conv, q] = cases{k, :};
                d = numel(q);
                J = cm.jacobian(sys, conv, q);
                num = zeros(d);
                for j = 1:d
                    e = zeros(1, d);
                    e(j) = h;
                    num(:, j) = ((cm.forward(sys, conv, q + e) - cm.forward(sys, conv, q - e)) / (2 * h)).';
                end
                testCase.verifyEqual(J(:, :, 1), num, AbsTol = 1e-8);
            end
        end

        function pushForwardOfAPolarRotation(testCase)
            % r' = 0, theta' = 1 at (r, theta) = (2, 0): the display vector is
            % r theta' (-sin theta, cos theta) = (0, 2).
            G = phasecont.internal.coordMap.pushForward("polar", "math", [2 0], [0 1]);
            testCase.verifyEqual(G, [0 2], AbsTol = 1e-15);
            % r' = 1, theta' = 0 at theta = pi/2 points along +y.
            G = phasecont.internal.coordMap.pushForward("polar", "math", [2 pi/2], [1 0]);
            testCase.verifyEqual(G, [0 1], AbsTol = 1e-15);
        end

        function pushForwardOfSphericalRotationOfBothConventions(testCase)
            % The azimuth rate 1 at colatitude pi/3 and radius 2 moves the point
            % along (-y, x, 0): the speed is 2 sin(pi/3) = sqrt(3). At azimuth 0 the
            % point is (sqrt(3), 0, 1) and the velocity is (0, sqrt(3), 0).
            cm = phasecont.internal.coordMap;
            Gm = cm.pushForward("spherical", "math", [2 0 pi/3], [0 1 0]);
            testCase.verifyEqual(Gm, [0 testCase.S3 0], AbsTol = 1e-15);
            Gi = cm.pushForward("spherical", "iso", [2 pi/3 0], [0 0 1]);
            testCase.verifyEqual(Gi, [0 testCase.S3 0], AbsTol = 1e-15);
        end

        function singularSetsAreMarked(testCase)
            cm = phasecont.internal.coordMap;
            testCase.verifyEqual(cm.singular("polar", "math", [0 1; 1e-12 1; 0.5 1; NaN 1], 1e-9).', ...
                [true true false true]);
            testCase.verifyEqual(cm.singular("cylindrical", "math", [0 1 3; 2 1 3], 1e-9).', [true false]);
            % Spherical: rho = 0, and the polar axis (sin(polar) = 0).
            testCase.verifyEqual(cm.singular("spherical", "math", [0 1 1; 2 1 0; 2 1 pi; 2 1 pi/2], 1e-9).', ...
                [true true true false]);
            testCase.verifyEqual(cm.singular("spherical", "iso", [2 0 1; 2 pi/2 1], 1e-9).', [true false]);
            testCase.verifyEqual(cm.singular("euclidean", "math", [0 0], 1e-9), false);
        end

        function labelsNameTheDisplayQuantities(testCase)
            cm = phasecont.internal.coordMap;
            testCase.verifyEqual(cm.labels("polar", "math", ["r" "th"]), ["x = r cos(th)" "y = r sin(th)"]);
            s = cm.labels("spherical", "math", ["rho" "az" "pol"]);
            testCase.verifyEqual(s(3), "z = rho cos(pol)");
            s = cm.labels("spherical", "iso", ["r" "pol" "az"]);
            testCase.verifyEqual(s(1), "x = r sin(pol) cos(az)");
        end
    end
end
