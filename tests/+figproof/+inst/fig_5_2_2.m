function inst = fig_5_2_2(v)
% FIG_5_2_2 Proof instance of figure 5.2.2, from linear2.ode (T2, T4).
%   INST = figproof.inst.fig_5_2_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   At V.abcd = [1 1 4 -2], tau = -1 and Delta = -6 < 0, so the origin is
%   a saddle (T2) with eigenvalues 2 and -3 and eigenvectors [1 1] and
%   [1 -4]. figproof.linearType checks the type, so the Point group holds
%   only the parameters. The field is linear, so each solution is unique
%   (T4) and equals expm(A t) x0 (figproof.internal.linearFlow). The App
%   claims are those of figproof.internal.linearAppClaims, which for a
%   saddle also compare the two drawn eigenvector lines with eig(A).
import figproof.internal.claim
A = reshape(v.abcd, 2, 2).';
inst = figproof.internal.linearInstance("5.2.2", ["T2" "T4"], v.abcd, [-4 4; -4 4]);
sol = @(t, x0, p) figproof.internal.linearFlow(A, t, x0);
inst.claims = [ ...
    claim("parameters", "Point", @(o) o.P(:), reshape(A.', [], 1), AbsTol = 1e-12), ...
    figproof.internal.flowClaims("Trajectories", sol, v.points, v.T), ...
    figproof.internal.linearAppClaims(A, reshape(v.window, 1, []), size(v.points, 1))];
inst.move = "window";
end
