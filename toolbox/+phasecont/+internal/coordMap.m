classdef coordMap
    % The coordinate systems of the phase-plane app (1.0.2): the maps
    % between model coordinates Q and display (Cartesian) coordinates P,
    % their inverses and the Jacobians of the forward maps.
    %
    %   P = phasecont.internal.coordMap.forward(sys, conv, Q)
    %   Q = phasecont.internal.coordMap.inverse(sys, conv, P)
    %   J = phasecont.internal.coordMap.jacobian(sys, conv, Q)
    %
    % SYS is "euclidean", "polar", "cylindrical" or "spherical". CONV is
    % "math" or "iso" and is read only for "spherical". Q and P have one
    % row per point and one column per coordinate (2 for polar, 3 for the
    % others). The columns of Q are
    %   polar        r, theta                      x = r cos(theta), y = r sin(theta)
    %   cylindrical  r, theta, z                   (r cos(theta), r sin(theta), z)
    %   spherical, "math"  rho, theta, phi         theta azimuth, phi polar:
    %                x = rho sin(phi) cos(theta), y = rho sin(phi) sin(theta), z = rho cos(phi)
    %   spherical, "iso"   r, theta, phi           ISO 80000-2, theta polar, phi azimuth:
    %                x = r sin(theta) cos(phi), y = r sin(theta) sin(phi), z = r cos(theta)
    % Angles are in radians. J(i, j, k) is the derivative of display
    % coordinate i with respect to model coordinate j at point k.
    %
    % The inverse returns r >= 0, an azimuth in (-pi, pi] and a polar angle
    % in [0, pi]. On the singular set (r = 0, rho = 0, and for the
    % spherical systems the polar axis) the angle that is not determined
    % is returned as 0.
    %
    % Internal use.

    methods (Static)
        function d = dimension(sys)
            % The number of coordinates of the system.
            if sys == "polar"
                d = 2;
            else
                d = 3;
            end
        end

        function names = roles(sys, conv)
            % The name of each model coordinate, in order.
            switch sys
                case "polar"
                    names = ["r" "theta"];
                case "cylindrical"
                    names = ["r" "theta" "z"];
                case "spherical"
                    if conv == "iso"
                        names = ["r" "theta (polar)" "phi (azimuth)"];
                    else
                        names = ["rho" "theta (azimuth)" "phi (polar)"];
                    end
                otherwise
                    names = ["x" "y" "z"];
            end
        end

        function s = labels(sys, conv, vars)
            % The axis labels of the display coordinates, where VARS are
            % the names of the model variables in role order. A display
            % coordinate is x, y or z; it is X, Y or Z when the model has a
            % variable of that name, so no letter stands for two things.
            vars = string(vars);
            x = "x = ";
            y = "y = ";
            z = "z = ";
            if any(vars == "x" | vars == "y")
                x = "X = ";
                y = "Y = ";
            end
            switch sys
                case "polar"
                    s = [x + vars(1) + " cos(" + vars(2) + ")", ...
                        y + vars(1) + " sin(" + vars(2) + ")"];
                case "cylindrical"
                    % z = z says one thing; z = w beside a variable z, two.
                    if vars(3) ~= "z" && any(vars == "z")
                        z = "Z = ";
                    end
                    s = [x + vars(1) + " cos(" + vars(2) + ")", ...
                        y + vars(1) + " sin(" + vars(2) + ")", ...
                        z + vars(3)];
                case "spherical"
                    if conv == "iso"
                        pol = vars(2);
                        az = vars(3);
                    else
                        pol = vars(3);
                        az = vars(2);
                    end
                    if any(vars == "x" | vars == "y" | vars == "z")
                        x = "X = ";
                        y = "Y = ";
                        z = "Z = ";
                    end
                    s = [x + vars(1) + " sin(" + pol + ") cos(" + az + ")", ...
                        y + vars(1) + " sin(" + pol + ") sin(" + az + ")", ...
                        z + vars(1) + " cos(" + pol + ")"];
                otherwise
                    s = vars;
            end
        end

        function P = forward(sys, conv, Q)
            % Display coordinates of the model points Q.
            switch sys
                case "polar"
                    P = [Q(:, 1) .* cos(Q(:, 2)), Q(:, 1) .* sin(Q(:, 2))];
                case "cylindrical"
                    P = [Q(:, 1) .* cos(Q(:, 2)), Q(:, 1) .* sin(Q(:, 2)), Q(:, 3)];
                case "spherical"
                    M = Q;
                    if conv == "iso"
                        M = Q(:, [1 3 2]);
                    end
                    rho = M(:, 1);
                    th = M(:, 2);
                    ph = M(:, 3);
                    P = [rho .* sin(ph) .* cos(th), rho .* sin(ph) .* sin(th), ...
                        rho .* cos(ph)];
                otherwise
                    P = Q;
            end
        end

        function Q = inverse(sys, conv, P)
            % Model coordinates of the display points P, with r >= 0, the
            % azimuth in (-pi, pi] and the polar angle in [0, pi].
            switch sys
                case "polar"
                    Q = [hypot(P(:, 1), P(:, 2)), ...
                        phasecont.internal.coordMap.azimuth(P(:, 1), P(:, 2))];
                case "cylindrical"
                    Q = [hypot(P(:, 1), P(:, 2)), ...
                        phasecont.internal.coordMap.azimuth(P(:, 1), P(:, 2)), P(:, 3)];
                case "spherical"
                    s = hypot(P(:, 1), P(:, 2));
                    rho = hypot(s, P(:, 3));
                    az = phasecont.internal.coordMap.azimuth(P(:, 1), P(:, 2));
                    pol = atan2(s, P(:, 3));
                    if conv == "iso"
                        Q = [rho, pol, az];
                    else
                        Q = [rho, az, pol];
                    end
                otherwise
                    Q = P;
            end
        end

        function J = jacobian(sys, conv, Q)
            % The Jacobian of the forward map at every row of Q.
            K = size(Q, 1);
            d = size(Q, 2);
            J = zeros(d, d, K);
            switch sys
                case "polar"
                    r = Q(:, 1).';
                    c = cos(Q(:, 2)).';
                    s = sin(Q(:, 2)).';
                    J(1, 1, :) = c;
                    J(1, 2, :) = -r .* s;
                    J(2, 1, :) = s;
                    J(2, 2, :) = r .* c;
                case "cylindrical"
                    r = Q(:, 1).';
                    c = cos(Q(:, 2)).';
                    s = sin(Q(:, 2)).';
                    J(1, 1, :) = c;
                    J(1, 2, :) = -r .* s;
                    J(2, 1, :) = s;
                    J(2, 2, :) = r .* c;
                    J(3, 3, :) = 1;
                case "spherical"
                    perm = 1:3;
                    if conv == "iso"
                        perm = [1 3 2];
                    end
                    M = Q(:, perm);
                    rho = M(:, 1).';
                    ct = cos(M(:, 2)).';
                    st = sin(M(:, 2)).';
                    cp = cos(M(:, 3)).';
                    sp = sin(M(:, 3)).';
                    Jm = zeros(3, 3, K);
                    Jm(1, 1, :) = sp .* ct;
                    Jm(1, 2, :) = -rho .* sp .* st;
                    Jm(1, 3, :) = rho .* cp .* ct;
                    Jm(2, 1, :) = sp .* st;
                    Jm(2, 2, :) = rho .* sp .* ct;
                    Jm(2, 3, :) = rho .* cp .* st;
                    Jm(3, 1, :) = cp;
                    Jm(3, 3, :) = -rho .* sp;
                    % The ISO map is the math map with the two angles swapped.
                    J(:, perm, :) = Jm;
                otherwise
                    for j = 1:d
                        J(j, j, :) = 1;
                    end
            end
        end

        function G = pushForward(sys, conv, Q, F)
            % The display vectors J(Q) F for the model vectors F (one row
            % per point, columns in the order of Q).
            if sys == "euclidean"
                G = F;
                return
            end
            J = phasecont.internal.coordMap.jacobian(sys, conv, Q);
            d = size(Q, 2);
            G = zeros(size(F));
            for i = 1:d
                for j = 1:d
                    G(:, i) = G(:, i) + squeeze(J(i, j, :)) .* F(:, j);
                end
            end
        end

        function tf = singular(sys, conv, Q, tol)
            % True where the coordinates are singular within TOL (a length
            % in display units): the distance from the point to the polar
            % axis (r of polar and cylindrical; r sin(polar angle) of
            % spherical) is at most TOL, and for spherical also rho <= TOL.
            % The non-finite points are singular as well.
            switch sys
                case "polar"
                    tf = Q(:, 1) <= tol;
                case "cylindrical"
                    tf = Q(:, 1) <= tol;
                case "spherical"
                    if conv == "iso"
                        pol = Q(:, 2);
                    else
                        pol = Q(:, 3);
                    end
                    tf = Q(:, 1) .* abs(sin(pol)) <= tol;
                otherwise
                    tf = false(size(Q, 1), 1);
            end
            tf = tf | ~all(isfinite(Q), 2);
        end

        function az = azimuth(x, y)
            % atan2(y, x) in (-pi, pi]. Adding 0 turns -0 into +0, so the
            % point (-1, -0) has azimuth pi, not -pi.
            az = atan2(y + 0, x);
            az(az <= -pi) = pi;
        end

        function Q = canonical(sys, conv, Q)
            % Q with its angles in the range of the inverse: r >= 0 is not
            % enforced, the azimuth is wrapped into (-pi, pi]. Polar angles
            % are left alone.
            switch sys
                case {"polar", "cylindrical"}
                    Q(:, 2) = phasecont.internal.coordMap.wrap(Q(:, 2));
                case "spherical"
                    k = 2;
                    if conv == "iso"
                        k = 3;
                    end
                    Q(:, k) = phasecont.internal.coordMap.wrap(Q(:, k));
            end
        end

        function a = wrap(a)
            % An angle in (-pi, pi].
            a = a - 2 * pi * ceil((a - pi) / (2 * pi));
        end
    end
end
