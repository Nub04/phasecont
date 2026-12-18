function c = classifyJacobian(J, isMap, tol)
%CLASSIFYJACOBIAN The type of a fixed point from its Jacobian.
%   C = phasecont.internal.classifyJacobian(J, ISMAP, TOL) classifies the
%   equilibrium (ISMAP false) or the fixed point of a map (ISMAP true) whose
%   Jacobian is the n-by-n matrix J, with the rules of SPEC section 8ac.
%   C has the fields of Point.classify. Point.classify and Branch.classify
%   both call it.
%
%   TOL is empty or a relative tolerance. Empty selects the automatic band:
%   for an ODE, c = 100 n eps (balance J first; then each tested quantity is
%   compared with c times its own first-order rounding bound, see the
%   comments below and SPEC 8ac); for a map, 1e-9 on the moduli of the
%   multipliers. A TOL given replaces c (or the 1e-9 band of a map). C.Tol
%   holds the value used. TOL is checked by the callers.
arguments
    J (:,:) double
    isMap (1,1) logical
    tol double {mustBeScalarOrEmpty}
end
n = size(J, 1);
if isempty(tol)
    if isMap
        tol = 1e-9;
    else
        tol = 100*n*eps;
    end
end
% One bit per tolerance test; Borderline is read back from it.
names = ["zeroD" "zeroT" "zeroDisc" "zeroRe" "unitCircle"];
bits = uint8([1 2 4 8 16]);
flags = uint8(0);
c = struct("Type", "", "Stable", false(0, 1), "Hyperbolic", true, ...
    "T", NaN, "D", NaN, "Disc", NaN, "Rotation", string.empty, ...
    "NStable", 0, "NUnstable", 0, "NCenter", 0, ...
    "Borderline", strings(1, 0), "Tol", tol, "Jacobian", J);
if isMap
    lam = eig(J);
    if n == 2
        c.T = J(1,1) + J(2,2);
        c.D = J(1,1)*J(2,2) - J(1,2)*J(2,1);
        c.Disc = c.T^2 - 4*c.D;
    end
    r = abs(lam);
    on = abs(r - 1) <= tol;
    if any(on)
        flags = bitor(flags, bits(5));
    end
    c.NStable = nnz(r < 1 & ~on);
    c.NUnstable = nnz(r > 1 & ~on);
    c.NCenter = nnz(on);
    if c.NStable == n
        c.Type = sprintf("stable (%d inside the unit circle)", c.NStable);
        c.Stable = true;
    elseif c.NCenter == 0
        c.Type = sprintf("unstable (%d inside, %d outside the unit circle)", ...
            c.NStable, c.NUnstable);
        c.Stable = false;
    else
        c.Type = sprintf("non-hyperbolic (%d inside, %d outside, %d on the unit circle)", ...
            c.NStable, c.NUnstable, c.NCenter);
        c.Hyperbolic = false;
    end
elseif n == 1
    % |J| <= c |J| holds only for J == 0, so there is no band.
    if J < 0
        c.Type = "stable";
        c.Stable = true;
        c.NStable = 1;
    elseif J > 0
        c.Type = "unstable";
        c.Stable = false;
        c.NUnstable = 1;
    else
        c.Type = "zero eigenvalue";
        c.Hyperbolic = false;
        c.NCenter = 1;
    end
else
    % A diagonal similarity: the eigenvalues, the trace and the
    % determinant are those of J, and the norm is not inflated by a bad
    % scale of the variables.
    [~, B] = balance(J);
    if n == 2
        % B = [p q; r t]. Each quantity is tested against the first-order
        % bound of the rounding in its own formula, with c as the factor,
        % so the test is one of cancellation and no matrix norm enters. A
        % triangular B cannot be rescaled by balance (an exact zero
        % off-diagonal isolates the eigenvalues), and a norm of B would then
        % be set by the large off-diagonal alone. Sources: Higham, Accuracy
        % and Stability of Numerical Algorithms, 2nd ed., SIAM 2002, section
        % 4.2 eq. (4.4) for a sum (|E| <= (n-1) u sum |x_i| + O(u^2); n = 2
        % gives u (|p| + |t|)) and section 3.1 eq. (3.5) for an inner
        % product (|fl(x'y) - x'y| <= gamma_n |x|' |y|; p t - q r is the
        % inner product of [p -q] and [t r], bound gamma_2 (|p t| + |q r|)).
        % The discriminant (p - t)^2 + 4 q r has the same bound with the
        % summands (p - t)^2 and 4 |q r| (one rounding in the difference, one
        % in each square or product, one in the sum, all at most 3 u).
        % gamma_2 and the factor 3 are below c = 200 eps, the default.
        p = B(1,1);
        q = B(1,2);
        r = B(2,1);
        t = B(2,2);
        T = p + t;
        D = p*t - q*r;
        Disc = (p - t)^2 + 4*q*r;
        c.T = T;
        c.D = D;
        c.Disc = Disc;
        if abs(D) <= tol*(abs(p*t) + abs(q*r))
            flags = bitor(flags, bits(1));
        end
        if abs(T) <= tol*(abs(p) + abs(t))
            flags = bitor(flags, bits(2));
        end
        if abs(Disc) <= tol*((p - t)^2 + 4*abs(q*r))
            flags = bitor(flags, bits(3));
        end
        if T < 0
            sgn = "stable ";
        else
            sgn = "unstable ";
        end
        if bitand(flags, bits(1))
            c.Type = "zero eigenvalue";
            c.Hyperbolic = false;
            % One eigenvalue is zero within the band; the other is T.
            if bitand(flags, bits(2))
                c.NCenter = 2;
            else
                c.NCenter = 1;
                c.NStable = double(T < 0);
                c.NUnstable = double(T > 0);
            end
        elseif D < 0
            c.Type = "saddle";
            c.Stable = false;
            c.NStable = 1;
            c.NUnstable = 1;
        elseif bitand(flags, bits(2)) && Disc < 0
            c.Type = "center";
            c.Hyperbolic = false;
            c.NCenter = 2;
        else
            if bitand(flags, bits(3))
                % A star has J = (T/2) I. The off-diagonals and J - (T/2) I
                % are data, with no rounding bound of their own, so they are
                % read against the size of the diagonal, c (|p| + |t|), the
                % bound of T. This is a choice, not a derived bound. It
                % uses J, not B: balance would shrink a one-sided entry.
                off = [J(1,1) - T/2, J(1,2); J(2,1), J(2,2) - T/2];
                if norm(off, "fro") <= tol*(abs(p) + abs(t))
                    c.Type = sgn + "star";
                else
                    c.Type = sgn + "degenerate node";
                end
            elseif Disc > 0
                c.Type = sgn + "node";
            else
                c.Type = sgn + "spiral";
            end
            c.Stable = T < 0;
            c.NStable = 2*double(T < 0);
            c.NUnstable = 2*double(T > 0);
        end
        if c.Type == "center" || endsWith(c.Type, "spiral")
            if J(2,1) > 0
                c.Rotation = "counterclockwise";
            elseif J(2,1) < 0
                c.Rotation = "clockwise";
            end
        end
    else
        % A band for each eigenvalue lam_i of B, from its own first-order
        % sensitivity. With right and left eigenvectors x, y (B x = lam x,
        % y' B = lam y') and a perturbation E with |E| <= c |B| entrywise,
        % the first order change of a simple eigenvalue is
        % dlam = y' E x / (y' x): from (B + E)(x + dx) = (lam + dlam)(x + dx),
        % drop second order terms and multiply by y' from the left, which
        % cancels B dx - lam dx. So |dlam| <= c |y|' |B| |x| / |y' x| = c kap.
        % Both factors are invariant under a diagonal similarity. This is
        % the componentwise version of the usual condition number 1/|y' x|
        % (Wilkinson, The Algebraic Eigenvalue Problem, 1965, ch. 2); the
        % derivation above is the confirmation used here. For an eigenvalue
        % that is defective or nearly so, y' x is about 0, there is no first
        % order bound, and the band falls back to the norm s = ||B||_F, as
        % before: w = min(s, kap). An eigenvalue is on the axis when
        % |Re lam| <= c w.
        s = norm(B, "fro");
        [V, L, W] = eig(B);
        lam = diag(L);
        w = zeros(n, 1);
        for i = 1:n
            den = abs(W(:,i)'*V(:,i));
            num = abs(W(:,i))'*abs(B)*abs(V(:,i));
            if den > 0
                w(i) = min(s, num/den);
            else
                w(i) = s;
            end
        end
        on = abs(real(lam)) <= tol*w;
        if any(on)
            flags = bitor(flags, bits(4));
        end
        c.NStable = nnz(real(lam) < 0 & ~on);
        c.NUnstable = nnz(real(lam) > 0 & ~on);
        c.NCenter = nnz(on);
        counts = sprintf("%d stable, %d unstable", c.NStable, c.NUnstable);
        if c.NCenter > 0
            c.Type = sprintf("non-hyperbolic (%s, %d on the imaginary axis)", ...
                counts, c.NCenter);
            c.Hyperbolic = false;
        else
            c.Stable = c.NStable == n;
            if n == 3
                % An eigenvalue is complex when |Im lam| is above
                % (sqrt(c)/2) w, the same local scale (an implementer's
                % choice, as before with s).
                focus = any(abs(imag(lam)) > (sqrt(tol)/2)*w);
                if c.NStable == 3 || c.NUnstable == 3
                    if c.NStable == 3
                        name = "stable ";
                    else
                        name = "unstable ";
                    end
                    if focus
                        name = name + "focus-node";
                    else
                        name = name + "node";
                    end
                elseif focus
                    name = "saddle-focus";
                else
                    name = "saddle";
                end
            else
                name = "hyperbolic";
            end
            c.Type = sprintf("%s (%s)", name, counts);
        end
    end
end
c.Type = string(c.Type);
c.Borderline = names(bitand(flags, bits) ~= 0);
end
