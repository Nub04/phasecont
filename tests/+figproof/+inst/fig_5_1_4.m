function inst = fig_5_1_4(v)
% FIG_5_1_4 Proof instance of figure 5.1.4, from linear2.ode (T2, T4).
%   INST = figproof.inst.fig_5_1_4(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   At V.abcd = [0 1 -4 0] the origin is a center with eigenvalues +-2i
%   (T2), so every orbit is closed with period 2 pi/2 = pi. The field is
%   linear, so the solution from V.x0 is unique (T4) and equals
%   expm(A t) x0 (figproof.internal.linearFlow). Solution k ends at
%   V.fractions(k) periods, so its last sample is the k-th marked point.
%   E = 4x^2 + y^2 is conserved, and the full period returns to V.x0.
import figproof.internal.claim
A = reshape(v.abcd, 2, 2).';
period = 2*pi/sqrt(det(A));
tEnd = reshape(v.fractions, [], 1)*period;
x0 = reshape(v.x0, 1, []);
n = numel(tEnd);
inst = figproof.internal.linearInstance("5.1.4", ["T2" "T4"], v.abcd, [-3 3; -5 5]);
sol = @(t, u0, p) figproof.internal.linearFlow(A, t, u0);
inst.claims = [ ...
    figproof.internal.flowClaims("Trajectories", sol, repmat(x0, n, 1), tEnd), ...
    claim("marked points", "Trajectories", @lastRows, ...
        figproof.internal.linearFlow(A, tEnd, x0), AbsTol = 1e-6), ...
    claim("energy", "Trajectories", @(o) figproof.internal.energyDrift(o, A), 1e-6, ...
        Kind = "bound"), ...
    claim("returns to the start", "Trajectories", @lastReturn, 0, AbsTol = 1e-6)];
inst.move = "end time";
end

function r = lastRows(traj)
% The last sample of each trajectory, one row each.
trs = figproof.internal.trajCell(traj);
r = cell2mat(cellfun(@(tr) tr.X(end, :), trs(:), UniformOutput = false));
end

function g = lastReturn(traj)
% returnGap of the last trajectory, the full period.
trs = figproof.internal.trajCell(traj);
g = figproof.internal.returnGap(trs{end});
end
