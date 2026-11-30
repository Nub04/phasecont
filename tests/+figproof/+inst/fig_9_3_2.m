function inst = fig_9_3_2(v)
% FIG_9_3_2 Proof instance of figure 9.3.2, from lorenz.ode (T4).
%   INST = figproof.inst.fig_9_3_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The Lorenz field is polynomial, so it is locally Lipschitz and the
%   solution from x0 is unique (T4). Oracle: ode45 at RelTol and AbsTol
%   1e-12 up to the first sample at or after t = 1, where the relative gap
%   must stay below 1e-6.
import figproof.internal.claim
J = @(x, p) [-p(1) p(1) 0; p(2) - x(3) -1 -x(1); x(2) x(1) -p(3)];
inst = struct("figure", "9.3.2", "theorems", "T4", "f", @lorenz, "J", J, ...
    "pbase", [v.sigma; v.r; v.b], "pnames", {["sigma" "r" "b"]}, ...
    "box", [-30 30; -40 40; -15 70], "pbox", [5 15; 5 35; 1 4], ...
    "isMap", false, "claims", [], "move", "end time");
base = inst;
tspan = reshape(v.tspan, 1, []);
inst.claims = [ ...
    claim("end time", "Trajectory", @(o) o.T(end), tspan(2), AbsTol = 1e-12), ...
    claim("ode45 at t = 1", "Trajectory", @(o) odeGap(base, v, o), 1e-6, Kind = "bound")];
end

function f = lorenz(x, p)
f = [p(1)*(x(2) - x(1)); p(2)*x(1) - x(2) - x(1)*x(3); x(1)*x(2) - p(3)*x(3)];
end

function err = odeGap(inst, v, tr)
% The relative gap between the trajectory and ode45 at the first sample at
% or after t = 1.
k = find(tr.T >= 1, 1);
[~, U] = ode45(@(t, u) inst.f(u, inst.pbase), [0 tr.T(k)], reshape(v.x0, [], 1), ...
    odeset(RelTol = 1e-12, AbsTol = 1e-12));
err = norm(tr.X(k, :) - U(end, :))/norm(U(end, :));
fprintf("strogatz-err 9.3.2 %.3g\n", err);
end
