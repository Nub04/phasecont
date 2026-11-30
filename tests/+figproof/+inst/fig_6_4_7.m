function inst = fig_6_4_7(v)
% FIG_6_4_7 Proof instance of figure 6.4.7, from rabbits_sheep.ode (T3, T4).
%   INST = figproof.inst.fig_6_4_7(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria solve x(3 - x - 2y) = 0 and y(2 - x - y) = 0: (0,0),
%   (0,2), (3,0) and (1,1). J = [3 - 2x - 2y, -2x; -y, 2 - x - 2y] has
%   the eigenvalues 3, 2 at (0,0); -1, -2 at (0,2); -3, -1 at (3,0); and
%   -1 +- sqrt(2) at (1,1). So (0,2) and (3,0) are stable, (0,0) and the
%   saddle (1,1) are not (T3). The field is polynomial, so each orbit is
%   unique (T4). Oracle: ode45 at RelTol 1e-12 and AbsTol 1e-14.
%   V.points is 4-by-2 from both sources, one start per row.
%   Only the sampled test reads the Point group: one point from Newton,
%   checked against the nearest of the four equilibria.
import figproof.internal.claim
t = figproof.internal.tol();
f = @(x, p) [x(1)*(3 - x(1) - 2*x(2)); x(2)*(2 - x(1) - x(2))];
J = @(x, p) [3 - 2*x(1) - 2*x(2), -2*x(1); -x(2), 2 - x(1) - 2*x(2)];
inst = struct("figure", "6.4.7", "theorems", {["T3" "T4"]}, "f", f, "J", J, ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-0.1 3.5; -0.1 2.5], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "equilibria");
base = inst;
starts = v.points;
T = v.T;
E = [0 0; 0 2; 3 0; 1 1]; S = [false; true; true; false];
inst.claims = [ ...
    claim("equilibria", "Points", @(o) pointRows(o, "U"), [0 0; 0 2; 3 0; 1 1], ...
        AbsTol = 1e-9), ...
    claim("imaginary parts", "Points", @(o) pointRows(o, "imag"), zeros(4, 2), ...
        AbsTol = 1e-9), ...
    claim("eigenvalues [tol eig]", "Points", @(o) pointRows(o, "real"), ...
        [2 3; -2 -1; -3 -1; -1 - sqrt(2) -1 + sqrt(2)], AbsTol = t.eig), ...
    claim("stability", "Points", @(o) cellfun(@(p) p.Stable, o(:)), ...
        [false; true; true; false]), ...
    claim("markers", "App", @markers, [2 2 2 4]), ...
    claim("starts", "Trajectories", @(o) trajRows(o, "start"), starts, AbsTol = 1e-12), ...
    claim("starts positive", "Trajectories", @(o) all(trajRows(o, "start") > 0, "all"), true), ...
    claim("end time", "Trajectories", @(o) cellfun(@(tr) tr.T(end), o(:)), ...
        T*ones(size(starts, 1), 1), AbsTol = 1e-12), ...
    claim("ends against ode45", "Trajectories", @(o) trajRows(o, "end"), ...
        @(o) odeEnds(base, starts, T), AbsTol = 1e-3), ...
    claim("nearest equilibrium", "Point", @(o) min(vecnorm(E - o.U(:).', 2, 2)), 0, ...
        AbsTol = 1e-9), ...
    claim("nearest stability", "Point", @(o) logical(o.Stable), @(o) S(nearest(E, o.U)))];
end

function r = pointRows(pts, field)
% One row per point of the cell PTS: U', the sorted real parts or the
% imaginary parts of the eigenvalues.
r = zeros(numel(pts), 2);
for k = 1:numel(pts)
    p = pts{k};
    switch field
        case "U"
            r(k, :) = p.U';
        case "real"
            r(k, :) = sort(real(p.Eigenvalues))';
        case "imag"
            r(k, :) = imag(p.Eigenvalues)';
    end
end
end

function n = markers(app)
% Counts of stable and unstable equilibrium markers, nullclines and orbits.
tags = ["pc-equilibrium-stable" "pc-equilibrium-unstable" "pc-nullcline" "pc-trajectory"];
n = arrayfun(@(tag) numel(findall(app.Axes, "Tag", tag)), tags);
end

function r = trajRows(trs, which)
% One row per trajectory of the cell TRS: its first or its last state.
r = zeros(numel(trs), 2);
for k = 1:numel(trs)
    X = trs{k}.X;
    if which == "start"
        r(k, :) = X(1, :);
    else
        r(k, :) = X(end, :);
    end
end
end

function e = odeEnds(inst, starts, T)
% The ode45 state at time T from each row of STARTS.
e = zeros(size(starts));
for k = 1:size(starts, 1)
    [~, U] = ode45(@(t, u) inst.f(u, inst.pbase), [0 T], starts(k, :).', ...
        odeset(RelTol = 1e-12, AbsTol = 1e-14));
    e(k, :) = U(end, :);
end
end

function i = nearest(E, u)
% The row of E nearest to the point U.
[~, i] = min(vecnorm(E - u(:).', 2, 2));
end
