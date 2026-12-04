function inst = fig_12_2_2(v)
% FIG_12_2_2 Proof instance of figure 12.2.2, from henon_map.ode (T7).
%   INST = figproof.inst.fig_12_2_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   One step of the Henon map (x, y) -> (1 - a x^2 + y, b x) applied to the
%   V.n-by-V.n start grid over V.box must equal OUT.Result.Final. The grid
%   is rebuilt from V the way the figure script builds it, so the claim does
%   not read OUT.Start.
import figproof.internal.claim
t = figproof.internal.tol();
box = reshape(v.box, 1, []);
[X, Y] = meshgrid(linspace(box(1), box(2), v.n), linspace(box(3), box(4), v.n));
X0 = [X(:)'; Y(:)'];
F = [1 - v.a*X0(1, :).^2 + X0(2, :); v.b*X0(1, :)];
inst = struct("figure", "12.2.2", "theorems", "T7", ...
    "f", @(x, p) [1 - p(1)*x(1)^2 + x(2); p(2)*x(1)], ...
    "J", @(x, p) [-2*p(1)*x(1) 1; p(2) 0], ...
    "pbase", [v.a; v.b], "pnames", {["a" "b"]}, "box", reshape(box, 2, []).', ...
    "pbox", [0.5 1.5; 0.1 0.5], "isMap", true, "claims", [], ...
    "move", "image [tol image]");
inst.claims = [ ...
    claim("final size", "Result", @(o) size(o.Final), [2 v.n^2]), ...
    claim("image [tol image]", "Result", @(o) o.Final, F, AbsTol = t.image)];
end
