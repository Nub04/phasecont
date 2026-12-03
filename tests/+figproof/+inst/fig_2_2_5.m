function inst = fig_2_2_5(v)
% FIG_2_2_5 Proof instance of figure 2.2.5, from rc_circuit.ode (T4).
%   INST = figproof.inst.fig_2_2_5(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   Q' = V0/R - Q/(R C) is linear, so the solution is unique (T4) and
%   equals C V0 + (Q0 - C V0) e^(-t/(R C)). From Q0 < C V0 it increases and
%   stays below C V0.
import figproof.internal.claim
f = @(x, p) p(1)/p(2) - x/(p(2)*p(3));
J = @(x, p) -1/(p(2)*p(3));
inst = struct("figure", "2.2.5", "theorems", "T4", "f", f, "J", J, ...
    "pbase", [v.v0; v.rr; v.cc], "pnames", {["v0" "rr" "cc"]}, ...
    "box", [-1 7], "pbox", [0.5 3; 0.5 3; 0.5 2], "isMap", false, ...
    "claims", [], "move", "end time");
tspan = reshape(v.tspan, 1, []);
sol = @(t, q0, p) p(3)*p(1) + (q0 - p(3)*p(1)).*exp(-t/(p(2)*p(3)));
limit = v.cc*v.v0;
inst.claims = [ ...
    figproof.internal.flowClaims("Trajectory", sol, v.q0, tspan(2)), ...
    claim("increasing", "Trajectory", @(o) all(diff(o.X) > 0), true), ...
    claim("below the limit", "Trajectory", @(o) max(o.X) < limit, true)];
end
