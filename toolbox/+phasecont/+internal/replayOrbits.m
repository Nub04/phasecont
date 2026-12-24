function [applies, ok, why] = replayOrbits(rec, points, specials, tol)
%REPLAYORBITS Compare a rerun of cycles without their phase. Internal.
%   [APPLIES, OK, WHY] = phasecont.internal.replayOrbits(REC, POINTS,
%   SPECIALS, TOL) compares a stored run REC with a rerun whose shapes,
%   labels and stop reasons already agree. APPLIES is true for a run of
%   cycles or of HOM orbits (Type "LC", "LPC", "PD", "NS" or "HOM"), whose
%   orbits another platform can give with another phase and mesh. Each point
%   and special point is then compared by its parameters (and the saddle X0
%   on a HOM curve) and period, within max(TOL, 1e-3), by its multipliers
%   matched as a set, within max(TOL, 1e-2), and by its orbit: the largest
%   distance of a mesh point of one orbit from the curve of the other,
%   within max(TOL, 1e-3), and by the mean and the root mean square of each
%   state over one period, which also fail a changed orbit of one state.
%   Below 1 the size of a value is that of the largest stored value of the
%   same quantity, so a small quantity is not compared as if it were of size 1.
%   Step lengths, iteration counts and test
%   values are left out. OK says whether all of that holds and WHY what does
%   not. As pc-cli session replay does it (crates/pc-cli/src/session.rs).
%
%   Internal use.

ok = false;
why = "";
status = phasecont.internal.Run.decode(char(rec.Json));
kind = string(status.kind);
applies = any(kind == ["LC" "LPC" "PD" "NS" "HOM"]) && numel(rec.Grid) >= 2;
if ~applies
    return
end
n = rec.N;
ntst = rec.Grid(1);
ncol = rec.Grid(2);
ns = n * (ntst*ncol + 1);
% Mesh: the rows that hold the mesh, none for a uniform one.
at = struct("Params", 1, "Period", ns + 2, "Re", [], "Im", [], "Mesh", []);
rows = cellfun(@(p) size(p, 1), rec.Points);
if numel(rec.Grid) >= 3 || any(rows == ns + 5)
    % A delay cycle: [alpha, u, T, h, iters, mu_re, mu_im, trivial_error,
    % ...]. A run without Floquet stores no number of multipliers; its rows
    % are the only ones this short.
    count = sum(rec.Grid(3:min(3, end)));
    at.Re = ns + 4 + (1:count);
    at.Im = ns + 4 + count + (1:count);
    if numel(rec.Grid) == 4 && rec.Grid(4) == 1
        % An adapted mesh ends the row.
        width = size(rec.Points{1}, 1);
        at.Mesh = width - ntst:width;
    end
else
    switch kind
        case "LC"
            mesh = ns + 3;
        case "NS"
            at.Params = [1, ns + 3, ns + 4];
            mesh = ns + 5;
        case "HOM"
            at.Params = [1, ns + 2 + (1:n), ns + 3 + n];
            mesh = ns + 4 + n;
        otherwise   % LPC and PD
            at.Params = [1, ns + 3];
            mesh = ns + 4;
    end
    at.Re = mesh + ntst + (1:n);
    at.Im = mesh + ntst + n + (1:n);
    at.Mesh = mesh:mesh + ntst;
end
limit = max(tol, [1e-3 1e-2 1e-3]);   % values, multipliers, orbit
% A difference of TOL passes the comparison of the values, so about zero the
% size of a quantity is not taken below TOL over the limit.
least = min(1, tol ./ limit);
% The largest stored size of each parameter and of the period.
v = [at.Params, at.Period];
column = zeros(numel(v), 1);
for b = 1:numel(points)
    stored = [rec.Points{b}, rec.Specials{b}];
    column = max([column, abs(stored(v, :))], [], 2);
end
worst = [0 0 0];
for b = 1:numel(points)
    for pair = {points{b}, rec.Points{b}; specials{b}, rec.Specials{b}}.'
        [new, old] = pair{:};
        for k = 1:size(old, 2)
            x = new(:, k);
            y = old(:, k);
            worst(1) = max([worst(1); relative(x(v), y(v), column, least(1))]);
            worst(2) = max(worst(2), setDistance(complex(x(at.Re), x(at.Im)), ...
                complex(y(at.Re), y(at.Im)), least(2)));
            u = x(1 + (1:ns));
            w = y(1 + (1:ns));
            if isempty(at.Mesh)
                h = linspace(0, 1, ntst + 1).';
                hStored = h;
            else
                h = x(at.Mesh);
                hStored = y(at.Mesh);
            end
            if ~isequaln([u; h], [w; hStored])
                worst(3) = max(worst(3), orbitDifference(reshape(u, n, []), h, ...
                    reshape(w, n, []), hStored, ncol, least(3)));
            end
        end
    end
end
names = ["parameters and periods" "multipliers" "orbits"];
bad = ~(worst <= limit);
ok = ~any(bad);
if ~ok
    why = strjoin(compose("the %s differ by %.3g, at most %.3g", ...
        names(bad).', worst(bad).', limit(bad).'), "; ");
end
end

function d = relative(a, b, column, least)
% |a - b| over the size of the stored value b, 0 where both are the same value
% or both NaN, and Inf where one of them is not finite. Below 1 the size is
% that of COLUMN, the largest value of the same quantity, and never below LEAST.
d = abs(a - b) ./ max(max(abs(b), min(column, 1)), least);
d(isnan(d)) = Inf;   % max would pass over it
d(a == b | (isnan(a) & isnan(b))) = 0;
end

function worst = setDistance(a, b, least)
% The largest relative distance of the multipliers B from those of A, each
% taken once. Rows of the same NaN pattern (not computed) count as equal.
% The eigenvalues of a saddle have the unit of 1 over time, so below 1 the
% size is that of the largest one. A cycle holds the multiplier 1.
a = a(~isnan(a));
b = b(~isnan(b));
if numel(a) ~= numel(b)
    worst = Inf;
    return
end
worst = 0;
largest = max([0; abs(b)]);
for k = 1:numel(b)
    d = abs(a - b(k)) / max([abs(b(k)), min(largest, 1), least]);
    d(isnan(d)) = Inf;
    d(a == b(k)) = 0;
    [d, i] = min(d);
    worst = max(worst, d);
    a(i) = [];
end
end

function d = orbitDifference(x, h, y, hStored, ncol, least)
% The largest difference between two orbits (n by points) with the meshes H and
% HSTORED: the distance of a mesh point of one from the curve of the other, both
% ways, and the differences of the mean and the root mean square of each
% state. Each state is scaled by its largest size in Y, at least LEAST. An
% orbit with a value that is not finite differs from every other one.
if ~all(isfinite([x(:); h(:); y(:); hStored(:)]))
    d = Inf;
    return
end
s = max(least, max(abs(y), [], 2));
x = x ./ s;
y = y ./ s;
fx = curve(x, ncol);
fy = curve(y, ncol);
d = max([toCurve(x, fy); toCurve(y, fx); abs(moments(fx, h) - moments(fy, hStored))]);
end

function v = moments(f, mesh)
% The mean and the root mean square of each state over one period, by
% Simpson's rule on the points of CURVE and the interval widths of MESH.
m = (size(f, 2) - 1) / (numel(mesh) - 1);   % an even number
weights = [1, repmat([4 2], 1, m/2 - 1), 4, 1].' / (3*m);
at = (0:numel(mesh) - 2) * m + (1:m + 1).';
w = weights * diff(mesh(:)).';
f = f(:, at(:));
v = [f * w(:); sqrt(max(0, f.^2 * w(:)))];
end

function f = curve(u, ncol)
% The collocation polynomials of an orbit, four points per mesh point.
sub = 4;
t = (0:sub*ncol-1) / sub;
L = ones(ncol + 1, numel(t));
for i = 0:ncol
    for j = [0:i-1, i+1:ncol]
        L(i+1, :) = L(i+1, :) .* (t - j) / (i - j);
    end
end
n = size(u, 1);
idx = (0:(size(u, 2) - 1)/ncol - 1) * ncol + (1:ncol+1).';
z = reshape(u(:, idx), n, ncol + 1, []);
f = [reshape(pagemtimes(z, L), n, []), u(:, end)];
end

function d = toCurve(p, f)
% The largest distance of a point of P from the polyline F. The work arrays
% have a row per point and a column per piece of F, so the points are taken
% 256 at a time: all points of an orbit on 1000 intervals need 512 MB an array.
a = f(:, 1:end-1);
e = f(:, 2:end) - a;
ee = sum(e.^2, 1);
d = 0;
for first = 1:256:size(p, 2)
    pa = 0;
    pe = 0;
    for c = 1:size(p, 1)
        q = p(c, first:min(first + 255, end)).' - a(c, :);
        pa = pa + q.^2;
        pe = pe + q .* e(c, :);
    end
    s = min(max(pe ./ ee, 0), 1);
    s(:, ee == 0) = 0;
    d = max(d, max(min(pa - 2*s.*pe + s.^2 .* ee, [], 2)));
end
d = sqrt(d);
end
