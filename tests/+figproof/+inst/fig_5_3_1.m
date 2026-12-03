function inst = fig_5_3_1(v)
% FIG_5_3_1 Proof instance of figure 5.3.1, from linear2.ode (T2, T4).
%   INST = figproof.inst.fig_5_3_1(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   At V.abcd = [0 1 -2 0], tau = 0 and Delta = 2 > 0, so the origin is a
%   center with eigenvalues +-sqrt(2) i (T2). The field is linear, so each
%   solution is unique (T4) and equals expm(A t) x0
%   (figproof.internal.linearFlow). E = 2x^2 + y^2 has dE/dt = 0, and
%   after one period 2 pi/sqrt(2) each solution is back at its start.
%   V.T is that period, so "returns to the start" also checks V.T. The
%   Point claims are those of figproof.internal.linearPointClaims and the
%   App claims those of figproof.internal.linearAppClaims.
import figproof.internal.claim
A = reshape(v.abcd, 2, 2).';
inst = figproof.internal.linearInstance("5.3.1", ["T2" "T4"], v.abcd, [-3 3; -3 3]);
sol = @(t, x0, p) figproof.internal.linearFlow(A, t, x0);
inst.claims = [ ...
    figproof.internal.linearPointClaims(A, "Point"), ...
    figproof.internal.flowClaims("Trajectories", sol, v.points, v.T), ...
    claim("energy", "Trajectories", @(o) figproof.internal.energyDrift(o, A), 1e-6, ...
        Kind = "bound"), ...
    claim("returns to the start", "Trajectories", @figproof.internal.returnGap, 0, ...
        AbsTol = 1e-6), ...
    figproof.internal.linearAppClaims(A, reshape(v.window, 1, []), size(v.points, 1))];
inst.move = "window";
end
