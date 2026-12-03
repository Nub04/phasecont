function inst = fig_5_1_5(v, k)
% FIG_5_1_5 Proof instance of panel K of figure 5.1.5, from linear2.ode (T2, T4).
%   INST = figproof.inst.fig_5_1_5(V, K) builds the instance of row K of
%   V.abcd (default 1) from the values struct V of the figure script or
%   of its manifest row.
%   The rows of V.abcd are diag(a, -1) for a = -2, -1, -0.5, 0, 1 (T2): a
%   stable node, a stable star, a stable node, a matrix with a zero
%   eigenvalue and a saddle. The star lies on the boundary tau^2 = 4 Delta,
%   where figproof.linearType does not decide the type, so that panel
%   carries the claims of figproof.internal.linearPointClaims instead. At
%   a = 0 every point of the x axis is an equilibrium, so no equilibrium
%   is isolated: the script marks none, and "no equilibrium found" asks
%   the app for one and expects phasecont:engine:numeric.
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
kind = figproof.internal.linearKind(A);
inst = figproof.internal.linearInstance("5.1.5", ["T2" "T4"], abcd, [-8 8; -8 8]);
sol = @(t, x0, p) figproof.internal.linearFlow(A, t, x0);
w = reshape(v.window, 1, []);
n = size(v.points, 1);
if kind == "zero eigenvalue"
    g = v.guess;
    inst.claims = [ ...
        figproof.internal.flowClaims("Trajectories", sol, v.points, v.T), ...
        figproof.internal.linearAppClaims(A, w, n, HasPoint = false), ...
        claim("no equilibrium found", "App", @(o) noPoint(o, g), true)];
elseif endsWith(kind, "star")
    inst.claims = [ ...
        figproof.internal.linearPointClaims(A, "Point"), ...
        figproof.internal.flowClaims("Trajectories", sol, v.points, v.T), ...
        figproof.internal.linearAppClaims(A, w, n)];
else
    inst.claims = [ ...
        claim("parameters", "Point", @(o) o.P(:), reshape(A.', [], 1), AbsTol = 1e-12), ...
        figproof.internal.flowClaims("Trajectories", sol, v.points, v.T), ...
        figproof.internal.linearAppClaims(A, w, n)];
end
inst.move = "window";
end

function ok = noPoint(app, g)
% True when the app finds no equilibrium from G and says so with the
% engine's non-convergence error.
[~, ~, id] = figproof.internal.countedSolve(@() app.findEquilibrium(g(1), g(2)));
ok = id == "phasecont:engine:numeric";
end
