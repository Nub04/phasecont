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
%   within max(TOL, 1e-3). Step lengths, iteration counts, meshes and test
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
at = struct("Params", 1, "Period", ns + 2, "Re", [], "Im", []);
if numel(rec.Grid) >= 3
    % A delay cycle: [alpha, u, T, h, iters, mu_re, mu_im, ...].
    count = rec.Grid(3);
    at.Re = ns + 4 + (1:count);
    at.Im = ns + 4 + count + (1:count);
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
end
limit = max(tol, [1e-3 1e-2 1e-3]);   % values, multipliers, orbit
worst = [0 0 0];
for b = 1:numel(points)
    for pair = {points{b}, rec.Points{b}; specials{b}, rec.Specials{b}}.'
        [new, old] = pair{:};
        for k = 1:size(old, 2)
            x = new(:, k);
            y = old(:, k);
            v = [at.Params, at.Period];
            worst(1) = max([worst(1); relative(x(v), y(v))]);
            worst(2) = max(worst(2), setDistance(complex(x(at.Re), x(at.Im)), ...
                complex(y(at.Re), y(at.Im))));
            u = x(1 + (1:ns));
            w = y(1 + (1:ns));
            if ~isequaln(u, w)
                worst(3) = max(worst(3), orbitDistance(reshape(u, n, []), ...
                    reshape(w, n, []), ncol));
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

function d = relative(a, b)
% |a - b| / max(1, |b|), 0 where both are the same value or both NaN.
d = abs(a - b) ./ max(1, abs(b));
d(a == b | (isnan(a) & isnan(b))) = 0;
end

function worst = setDistance(a, b)
% The largest relative distance of the multipliers B from those of A, each
% taken once. Rows of the same NaN pattern (not computed) count as equal.
a = a(~isnan(a));
b = b(~isnan(b));
if numel(a) ~= numel(b)
    worst = Inf;
    return
end
worst = 0;
for k = 1:numel(b)
    [d, i] = min(abs(a - b(k)) / max(1, abs(b(k))));
    worst = max(worst, d);
    a(i) = [];
end
end

function d = orbitDistance(x, y, ncol)
% The largest distance of a mesh point of one orbit (n by points) from the
% curve of the other, both ways, each state scaled by its largest size in Y.
s = max(1, max(abs(y), [], 2));
x = x ./ s;
y = y ./ s;
d = max(toCurve(x, curve(y, ncol)), toCurve(y, curve(x, ncol)));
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
% The largest distance of a point of P from the polyline F.
a = f(:, 1:end-1);
e = f(:, 2:end) - a;
ee = sum(e.^2, 1);
pa = 0;
pe = 0;
for c = 1:size(p, 1)
    q = p(c, :).' - a(c, :);
    pa = pa + q.^2;
    pe = pe + q .* e(c, :);
end
s = min(max(pe ./ ee, 0), 1);
s(:, ee == 0) = 0;
d = sqrt(max(0, max(min(pa - 2*s.*pe + s.^2 .* ee, [], 2))));
end
