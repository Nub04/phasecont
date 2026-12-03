function inst = fig_5_3_2(v, k)
% FIG_5_3_2 Proof instance of panel K of figure 5.3.2, from linear2.ode (T2, T4).
%   INST = figproof.inst.fig_5_3_2(V, K) builds the instance of row K of
%   V.abcd (default 1) from the values struct V of the figure script or
%   of its manifest row.
%   Row 1 of V.abcd, [-2 1 1 -2], has eigenvalues -1 and -3, a stable
%   node; row 2, [-1 2 2 -1], has eigenvalues 1 and -3, a saddle (T2).
%   figproof.linearType checks those types, so the Point group holds only
%   the parameters.
%   The field is linear, so each solution is unique (T4) and equals
%   expm(A t) x0 (figproof.internal.linearFlow). The App claims are those
%   of figproof.internal.linearAppClaims, which for a saddle also compare
%   the two drawn eigenvector lines with eig(A).
arguments
    v (1,1) struct
    k (1,1) double {mustBeInteger, mustBePositive} = 1
end
import figproof.internal.claim
abcd = v.abcd(k, :);
A = reshape(abcd, 2, 2).';
inst = figproof.internal.linearInstance("5.3.2", ["T2" "T4"], abcd, [-4 4; -4 4]);
sol = @(t, x0, p) figproof.internal.linearFlow(A, t, x0);
w = reshape(v.window, 1, []);
n = size(v.points, 1);
inst.claims = [ ...
    claim("parameters", "Point", @(o) o.P(:), reshape(A.', [], 1), AbsTol = 1e-12), ...
    figproof.internal.flowClaims("Trajectories", sol, v.points, v.T), ...
    figproof.internal.linearAppClaims(A, w, n)];
inst.move = "window";
end
