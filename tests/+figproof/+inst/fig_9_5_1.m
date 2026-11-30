function inst = fig_9_5_1(v)
% FIG_9_5_1 Proof instance of figure 9.5.1, from lorenz.ode (T5, T6).
%   INST = figproof.inst.fig_9_5_1(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria C+- = (+-s, +-s, r - 1), s = sqrt(b(r - 1)), have a
%   pair of eigenvalues +-i omega at r_H = sigma(sigma + b + 3)/(sigma - b - 1)
%   with omega^2 = b(sigma + r_H) (T5): at the book values r_H = 470/19 and
%   omega^2 = 1760/19. The LC branch from that point starts with period near
%   2 pi/omega, and every cycle of the branch below r_H - 1 must close under
%   ode45 (T6).
import figproof.internal.claim
specials = @figproof.internal.specials;
J = @(x, p) [-p(1) p(1) 0; p(2) - x(3) -1 -x(1); x(2) x(1) -p(3)];
inst = struct("figure", "9.5.1", "theorems", {["T5" "T6"]}, "f", @lorenz, "J", J, ...
    "pbase", [v.sigma; v.r0; v.b], "pnames", {["sigma" "r" "b"]}, ...
    "box", [-20 20; -25 25; 0 50], "pbox", [5 15; 5 40; 1 4], ...
    "isMap", false, "claims", [], "move", "H r");
base = inst;
rH = v.sigma*(v.sigma + v.b + 3)/(v.sigma - v.b - 1);
omega = sqrt(v.b*(v.sigma + rH));
inst.claims = [ ...
    claim("H count", "Branch", @(o) numel(o.points("H")), 1), ...
    claim("H r", "Branch", @(o) specials(o, "H", "P"), rH, AbsTol = 1e-6), ...
    claim("H omega", "Branch", @(o) specials(o, "H", "omega"), omega, AbsTol = 1e-6), ...
    claim("first period", "Cycles", @(o) o.Period(1), 2*pi/omega, RelTol = 1e-3), ...
    claim("below rH - 1", "Cycles", @(o) any(o.Alpha < rH - 1), true), ...
    claim("closure and midpoint", "Cycles", @(o) closureGap(base, o, rH), 1e-5, ...
        Kind = "bound")];
end

function f = lorenz(x, p)
f = [p(1)*(x(2) - x(1)); p(2)*x(1) - x(2) - x(1)*x(3); x(1)*x(2) - p(3)*x(3)];
end

function g = closureGap(inst, lc, rH)
% The largest closure or midpoint gap over every cycle below rH - 1, NaN
% when there is none. It prints the info line of the old check.
fprintf("strogatz-info 9.5.1 lowest r %.6g, largest period %.6g\n", ...
    min(lc.Alpha), max(lc.Period));
rows = find(lc.Alpha < rH - 1);
g = NaN;
if isempty(rows)
    return
end
d = zeros(numel(rows), 2);
for k = 1:numel(rows)
    d(k, :) = figproof.internal.cycleClosure(inst, lc, rows(k));
end
g = max(d, [], "all", "includenan");
end
