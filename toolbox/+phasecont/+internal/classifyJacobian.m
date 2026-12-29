function c = classifyJacobian(J, isMap, tol, J2)
%CLASSIFYJACOBIAN The type of a fixed point from its Jacobian.
%   C = phasecont.internal.classifyJacobian(J, ISMAP, TOL) classifies the
%   equilibrium (ISMAP false) or the fixed point of a map (ISMAP true) whose
%   Jacobian is the n-by-n matrix J, with the rules of SPEC section 8ac.
%   C has the fields of Point.classify. Point.classify and Branch.classify
%   both call it.
%
%   TOL is empty or a relative tolerance. Empty selects the automatic band:
%   for an ODE, c = 100 n eps (balance J first; then each tested quantity is
%   compared with c times a band of its own: see the comments below and
%   SPEC 8ac); for a map, 1e-9 on the moduli of the multipliers. A TOL given
%   replaces c (or the 1e-9 band of a map). C.Tol holds the value used. TOL
%   is checked by the callers.
%
%   C = phasecont.internal.classifyJacobian(J, ISMAP, TOL, J2) with a J2 that
%   is not empty adds the look-ahead of SPEC 8ac for an ODE: J2 is the
%   Jacobian one Newton step from the point of J (see lookaheadJacobian),
%   and a real eigenvalue of J is read as zero when that step moves it by at
%   least a quarter of its size, |lambda| <= kappa |dlambda| with kappa = 4.
%   For n = 2 a complex pair is read as two zero eigenvalues when the step
%   moves the pair by at least a quarter of its modulus and leaves the matrix
%   in place (a Bogdanov-Takens or a cusp point).
%   An empty J2, a J2 equal to J and a map give the matrix rule alone.
arguments
    J (:,:) double
    isMap (1,1) logical
    tol double {mustBeScalarOrEmpty}
    J2 (:,:) double = []
end
n = size(J, 1);
% The look-ahead needs a J2 of the size of J with finite entries and an ODE.
% The constant kappa is a choice without a reference (SPEC 8ac).
kappa = 4;
if isMap || ~isequal(size(J2), size(J)) || ~all(isfinite(J2), "all")
    J2 = zeros(0, 0);
end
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
% A copy of one struct: struct() with all fields costs as much as the rest of
% the classification of a 2-by-2 matrix.
persistent blank
if isempty(blank)
    blank = struct("Type", "", "Stable", false(0, 1), "Hyperbolic", true, ...
        "T", NaN, "D", NaN, "Disc", NaN, "Rotation", string.empty, ...
        "NStable", 0, "NUnstable", 0, "NCenter", 0, ...
        "Borderline", strings(1, 0), "Tol", [], "Jacobian", []);
end
c = blank;
c.Tol = tol;
c.Jacobian = J;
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
    % |J| <= c |J| holds only for J == 0, so there is no band. The look-ahead
    % reads a J that one Newton step would move by a quarter of itself as
    % zero (x' = x^2 stops at J = 1e-10 and the step halves it).
    if ~isempty(J2) && J ~= 0 && abs(J) <= kappa*abs(J2 - J)
        c.Type = "zero eigenvalue";
        c.Hyperbolic = false;
        c.NCenter = 1;
        flags = bitor(flags, bits(1));
    elseif J < 0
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
    [Tb, B] = balance(J);
    % Look-ahead (see the help text): ev are the eigenvalues of B and zl is
    % true for a real one that the Newton step moves by at least |ev|/kappa.
    % B2 is J2 in the coordinates of B, so the same similarity moves both.
    % With no J2, or a J2 equal to J, zl is empty and nothing below changes.
    ev = zeros(0, 1);
    zl = false(0, 1);
    if ~isempty(J2)
        [ev, zl] = lookaheadZero(B, Tb\J2*Tb, kappa);
        if n == 2 && mergingPair(J, J2, B, Tb\J2*Tb, kappa)
            ev = eig(B);
            zl = true(2, 1);
        end
    end
    if n == 2
        % B = [p q; r t]. Each quantity is tested against a band built from
        % its own formula, with c as the factor. A triangular B cannot be
        % rescaled by balance (an exact zero off-diagonal isolates the
        % eigenvalues), so a norm of B would be set by the large off-diagonal
        % alone; the bands below use the norm only where a center needs it.
        % - zeroD: |D| <= c (dmax (|p| + |t|) + |q r|), dmax = max(|p|, |t|).
        %   D = p t - q r is the inner product of [p -q] and [t r]; its
        %   rounding is bounded by gamma_2 (|p t| + |q r|), gamma_n = n u / (1 -
        %   n u) (Higham, Accuracy and Stability of Numerical Algorithms, 2nd
        %   ed., SIAM 2002, section 3.1, eq. (3.5)), and dmax (|p| + |t|) is at
        %   least |p t| (twice it for |p| = |t|), so the rounding is inside the
        %   band. The band is wider than the rounding on purpose. A diagonal
        %   entry of J is often the residue of a cancellation inside the model
        %   (x' = x^3 stops at x = 1e-8 with J = diag(3e-16, -1); a
        %   transcritical point has J22 = r x - s of about 1e-16), and its
        %   error is c times the size of the terms it comes from, which the
        %   matrix shows only through the largest diagonal entry. So each
        %   diagonal entry carries an absolute error c dmax and not c |entry|,
        %   and the off-diagonal product keeps its entry-wise band. This is a
        %   choice, not a derived bound, and no reference was checked. The cost:
        %   a diagonal rate more than 1/c (2.3e13) smaller than the largest one
        %   reads as zero (diag(-1e12, -1e-4) is a zero eigenvalue), because
        %   the matrix cannot tell such a rate from the residue of x' = x^3.
        %   The same holds with coupling: a matrix whose smaller eigenvalue
        %   is below about c dmax reads as zero, as in the first version.
        % - zeroDisc: |Disc| <= c ((p - t)^2 + 4 |q r|). The difference, the
        %   square, the product and the sum each round once, so the relative
        %   error of the first summand is at most 4 u and of the second 2 u
        %   (same analysis, with section 4.2 for the sum): a bound of 4 u
        %   times the sum of the absolute summands.
        % - zeroT: |T| <= c max(|p| + |t|, w), with w = ||B||_F for q r < 0
        %   and w = sqrt|D| for q r >= 0. The first term is an entry-wise data
        %   band, not the rounding of the sum (that is u (|p| + |t|), Higham
        %   section 4.2 eq. (4.4), far smaller): each diagonal entry carries a
        %   relative error c, so T carries c (|p| + |t|). The second term is a
        %   chosen scale, not derived, and no reference was checked. At an
        %   equilibrium that Newton's method computed, a diagonal entry of J is
        %   often the residue of a cancellation inside the model
        %   (x' = x (a - b y) at y = a/b has p = a - b y of about 1e-16 where its
        %   terms are of size 1). The error of such an entry is about c times
        %   the size of its terms, a size that p and t do not show, so
        %   c (|p| + |t|) can be 1e-29 where T is 1e-16 and a center would read
        %   as a spiral. zeroT changes the Type and the counts only in the
        %   center test (zeroT and Disc < 0) and in NCenter of a zero
        %   eigenvalue; it is in Borderline wherever it fires.
        %   (q r < 0) Disc < 0 needs q r < 0. If T cancels, p and t have
        %   opposite signs, and Disc < 0 gives (p - t)^2 < 4 |q r|, so
        %   ||B||_F^2 >= p^2 + t^2 + 2 |q r| > p^2 + t^2 + (p - t)^2/2
        %   = (|p| + |t|)^2 + (|p| - |t|)^2/2, and the maximum is ||B||_F. For
        %   p and t of one sign, |T| = |p| + |t|, so the first term cannot fire
        %   (it would need |T| <= c |T|) unless T = 0, and neither term reaches
        %   |T| if |p| + |t| > ||B||_F; the test is again |T| <= c ||B||_F. So
        %   the decision is |T| <= c ||B||_F, the band of 715b4e1d, kept on
        %   purpose (c sqrt|D| is up to sqrt(2) narrower and read 774 of 30741
        %   Lotka-Volterra centers of rate ratio p/s from 1e2 up as spirals).
        %   The center or spiral decision then differs from 715b4e1d's only
        %   through the zeroD test that runs first and the rounding of Disc
        %   near 0.
        %   (q r >= 0) D > 0 needs p t > q r >= 0, so sqrt(D) < sqrt(p t) <=
        %   (|p| + |t|)/2 and the band is the entry-wise one; D < 0 is a
        %   saddle whatever zeroT says; a zero D has p t about q r >= 0 and
        %   the same bound. For a triangular B (q r = 0) the maximum is the
        %   first term.
        % The bounds of D and Disc are below c = 200 eps, the default
        % (gamma_2 and 4 u with u = eps/2).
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
        dmax = max(abs(p), abs(t));
        if q*r < 0
            w = norm(B, "fro");
        else
            w = sqrt(abs(D));
        end
        if abs(D) <= tol*(dmax*(abs(p) + abs(t)) + abs(q*r))
            flags = bitor(flags, bits(1));
        end
        if abs(T) <= tol*max(abs(p) + abs(t), w)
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
        elseif any(zl)
            % The matrix alone does not see a zero eigenvalue, but a Newton
            % step would move a real one by a quarter of its size or more
            % (x' = x^2, y' = -y at the point Newton stops at), or move a
            % complex pair that merges at zero (x' = y, y' = x^2). Its test is
            % zeroD. The eigenvalue that stays is counted by its own sign: T
            % is not that eigenvalue, because the one read as zero is not
            % zero (1.4e-10 beside a rate of -1e-10).
            flags = bitor(flags, bits(1));
            c.Type = "zero eigenvalue";
            c.Hyperbolic = false;
            c.NCenter = nnz(zl);
            rest = real(ev(~zl));
            c.NStable = nnz(rest < 0);
            c.NUnstable = nnz(rest > 0);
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
        % The nonzero pattern of B (an entry that is exactly 0 is
        % structural) is cut into its strongly connected components, the
        % irreducible diagonal blocks. By a permutation B is block
        % triangular with these blocks on the diagonal, so det(B - lam I)
        % factors and the eigenvalues of B are those of the blocks. Each
        % block gets its own eigenvalues and its own band w, and an
        % eigenvalue is on the axis when |Re lam| <= c w (test zeroRe).
        %  - A block of size 1 is a diagonal entry b, and its eigenvalue is b
        %    itself, with no eig call. A perturbation that keeps the zero
        %    pattern and has |E| <= c |B| entrywise moves it by c |b|. This is
        %    derived from the first order change of a simple eigenvalue,
        %    dlam = y' E x / (y' x) (from (B + E)(x + dx) = (lam + dlam)(x +
        %    dx), drop second order terms and multiply by y' from the left,
        %    which cancels (B - lam I) dx); for such a block
        %    c |y|' |B| |x| / |y' x| = c |b|. The formula was not checked
        %    against a reference (Wilkinson 1965, ch. 2, was not opened). The
        %    band used is wider: w = dmax = max_i |B_ii|, so that b is on the
        %    axis when |b| <= c dmax. A diagonal entry that is the residue of a
        %    cancellation inside the model (the equilibrium x = 1e-8 of
        %    x' = x^3, y' = -y, z' = -2 z has J = diag(3e-16, -1, -2)) carries
        %    an error of c times the size of its terms, which the matrix shows
        %    only through its diagonal. This is a choice, not a derived bound,
        %    with the cost of the same rule in two dimensions: a diagonal rate
        %    more than 1/c times smaller than the largest diagonal entry
        %    reads as on the axis (diag(-1e12, -1e-4, -2)). An entry of 0 is on
        %    the axis, as before.
        %  - A block of size 2 or more keeps the band of the first version,
        %    w = ||B||_F of the whole balanced matrix, and this is a choice,
        %    not a derived bound. eig on a block has a backward error that is
        %    small in the norm of the block and not entrywise, so an exact
        %    zero eigenvalue of a sparse block (the path graph
        %    [0 1 0; 1 0 1; 0 1 0]) comes out as 1e-17 and needs a band of that
        %    size, and the error of an eigenvalue of a non-normal block is
        %    larger by the condition number of the eigenvalue. The norm of the
        %    block alone did not cover it: 4 of 1000 and 18 of 8000 seeded
        %    fuzz matrices (a triangular matrix with a zero eigenvalue, moved by
        %    integer shears) that 715b4e1d read correctly were read as
        %    hyperbolic or miscounted, and the norm of the whole matrix has
        %    none (SPEC 8ac). The cost is that a small rate inside a block of
        %    size 2 or more, next to a large coupling outside it, is still
        %    read as on the axis (a limit of the first version).
        % The complex-pair band of three states uses the norm of the block,
        % |Im lam| > (sqrt(c)/2) ||B_k||_F, so that the focus block of
        % [-1 1 1e8; -1 -1 0; 0 0 -2] is not read as real by the coupling
        % 1e8 (an implementer's choice, as before with the whole norm).
        lam = zeros(n, 1);
        w = zeros(n, 1);
        wc = zeros(n, 1);
        s = norm(B, "fro");
        dmax = max(abs(diag(B)));
        blocks = irreducibleBlocks(B);
        pos = 0;
        for k = 1:numel(blocks)
            idx = blocks{k};
            m = numel(idx);
            if m == 1
                lam(pos+1) = B(idx, idx);
                w(pos+1) = dmax;
                wc(pos+1) = abs(lam(pos+1));
            else
                Bk = B(idx, idx);
                lam(pos+1:pos+m) = eig(Bk);
                w(pos+1:pos+m) = s;
                wc(pos+1:pos+m) = norm(Bk, "fro");
            end
            pos = pos + m;
        end
        on = abs(real(lam)) <= tol*w;
        if any(zl)
            % lam holds the eigenvalues of B by block, ev the same set from
            % eig(B) in another order: pair each with its nearest.
            on = on | zl(nearestPairs(lam, ev));
        end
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
                % (sqrt(c)/2) wc, the norm of its block (see above).
                focus = any(abs(imag(lam)) > (sqrt(tol)/2)*wc);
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

function blocks = irreducibleBlocks(B)
%IRREDUCIBLEBLOCKS Index sets of the strongly connected components of B.
%   BLOCKS is a cell row of index vectors. i and j are in one set when a path
%   of nonzero entries leads from i to j and back (B(i,j) ~= 0 is an edge
%   from i to j; a state is connected to itself). The reachability matrix
%   is found by squaring, so about log2(n) products of logical-valued
%   matrices.
n = size(B, 1);
R = double(B ~= 0 | eye(n) ~= 0);
for k = 1:ceil(log2(max(n, 2)))
    R = double(R*R > 0);
end
S = R > 0 & R' > 0;
blocks = cell(1, 0);
todo = true(1, n);
for i = 1:n
    if todo(i)
        idx = find(S(i, :));
        blocks{end+1} = idx; %#ok<AGROW>
        todo(idx) = false;
    end
end
end

function [ev, z] = lookaheadZero(B, B2, kappa)
%LOOKAHEADZERO The real eigenvalues of B that a step to B2 moves by 1/kappa.
%   EV = eig(B). For each eigenvalue lambda_i with right and left
%   eigenvectors v_i and w_i, the first order change under B -> B2 is
%       dlambda_i = (w_i' (B2 - B) v_i) / (w_i' v_i)
%   (Golub and Van Loan, Matrix Computations, 4th ed., section 7.2.2; the
%   same formula is in Wilkinson, The Algebraic Eigenvalue Problem, 1965,
%   ch. 2). Z(i) is true when lambda_i is real, dlambda_i is finite and
%   |lambda_i| <= kappa |dlambda_i|, and the change over the whole step
%   agrees: |lambda_i| <= kappa |lambda_i - mu_i|, with mu_i the eigenvalue of
%   B2 matched to it in order of real part and then imaginary part (not the
%   nearest one: a step that halves two eigenvalues of 2e-10 and 4e-10 moves
%   the first onto the second, and a prediction lambda_i + dlambda_i that is
%   wrong can land on a third eigenvalue). A complex lambda_i is never
%   widened. When B2 equals B, dlambda is 0 and EV and Z are empty, so the
%   caller keeps its result, with no eig call.
%   The formula has no rounding noise of its own (pairing eig(B) with eig(B2)
%   alone differs by about eps ||B|| per eigenvalue even where B2 is B plus
%   1e-300), but it is not valid for an eigenvalue that is defective or nearly
%   so: w_i' v_i is about eps there, and a change of 1e-16 in an entry gives
%   dlambda of order 1 where the eigenvalue moves by 1e-8 ([-1 1; 0 -1] with
%   the (2,1) entry 1e-16). The paired change is the true one and is not
%   noisy where the formula is, so the eigenvalue needs both.
dB = B2 - B;
if ~any(dB, "all")
    ev = zeros(0, 1);
    z = false(0, 1);
    return
end
[V, D, W] = eig(B);
ev = diag(D);
den = sum(conj(W).*V, 1).';
dl = sum(conj(W).*(dB*V), 1).' ./ den;
z = imag(ev) == 0 & isfinite(dl) & abs(ev) <= kappa*abs(dl);
if any(z)
    ev2 = eig(B2);
    % The eigenvalues of B and B2 are matched in order of (real part, imaginary
    % part), which for real values is the matching of least total distance.
    [~, o1] = sortrows([real(ev) imag(ev)]);
    [~, o2] = sortrows([real(ev2) imag(ev2)]);
    mu = zeros(size(ev));
    mu(o1) = ev2(o2);
    z = z & abs(ev) <= kappa*abs(ev - mu);
end
end

function tf = mergingPair(J, J2, B, B2, kappa)
%MERGINGPAIR True when a step from J to J2 reads a complex pair as zero.
%   J is 2-by-2, B its balanced form and B2 = J2 in the coordinates of B. At
%   a Bogdanov-Takens or a cusp point J tends to a nilpotent matrix that is
%   not zero and the pair is the square root of det J. So the matrix stays,
%   ||J2 - J|| <= ||J||/KAPPA, and the pair lambda moves: |lambda| <=
%   KAPPA |lambda - mu|, with mu the eigenvalue of B2 nearest to lambda
%   (SPEC section 8ac, "A complex pair at a double zero eigenvalue"). J is
%   compared as it is: balancing turns both off-diagonal entries of such a
%   point into ones that halve.
tf = false;
if norm(J2 - J, "fro") > norm(J, "fro")/kappa
    return
end
lam = eig(B);
if imag(lam(1)) == 0
    return
end
tf = abs(lam(1)) <= kappa*min(abs(eig(B2) - lam(1)));
end

function idx = nearestPairs(a, b)
%NEARESTPAIRS A one-to-one pairing of the entries of a with those of b.
%   IDX(k) is the index in b that a(k) is paired with: the closest pair of
%   all is taken first, then the closest of the rest, and so on. a and b hold
%   the same eigenvalues up to rounding, so a pair is a match.
n = numel(a);
[~, order] = sort(reshape(abs(a(:) - b(:).'), [], 1));
idx = zeros(n, 1);
usedB = false(n, 1);
left = n;
for e = order.'
    i = mod(e - 1, n) + 1;
    j = (e - i)/n + 1;
    if idx(i) == 0 && ~usedB(j)
        idx(i) = j;
        usedB(j) = true;
        left = left - 1;
        if left == 0
            break
        end
    end
end
end
