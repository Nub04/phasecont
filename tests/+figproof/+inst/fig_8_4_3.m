function inst = fig_8_4_3(v)
% FIG_8_4_3 Proof instance of figure 8.4.3, from homoclinic.ode (T5, T6).
%   INST = figproof.inst.fig_8_4_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria are (0, 0), a saddle (det J = -1), and (1, 0), where
%   J = [0 1; -1, mu + c] has trace mu + c and determinant 1: a Hopf point
%   at mu = -c with omega = 1 (T5). The cycles from it grow until they
%   meet the saddle at the homoclinic mu_c. Oracle for mu_c: fzero on the
%   ode45 manifold-splitting distance in V.bracket, at row 1 and the last
%   row whose mu is inside the bracket (T6).
import figproof.internal.claim
specials = @figproof.internal.specials;
homRows = @figproof.internal.homRows;
homOracle = @figproof.internal.homOracle;
f = @(x, p) [x(2); p(1)*x(2) + x(1) - x(1)^2 + p(2)*x(1)*x(2)];
J = @(x, p) [0 1; 1 - 2*x(1) + p(2)*x(2), p(1) + p(2)*x(1)];
inst = struct("figure", "8.4.3", "theorems", {["T5" "T6"]}, "f", f, "J", J, ...
    "pbase", [v.mu0; v.c], "pnames", {["mu" "c"]}, "box", [-1 2; -1.5 1.5], ...
    "pbox", [-1.5 -0.5; 0.5 1.5], "isMap", false, "claims", [], "move", "H mu");
inst.claims = [ ...
    claim("H count", "Branch", @(o) numel(o.points("H")), 1), ...
    claim("H mu", "Branch", @(o) specials(o, "H", "P"), -v.c, AbsTol = 1e-6), ...
    claim("H omega", "Branch", @(o) specials(o, "H", "omega"), 1, AbsTol = 1e-6), ...
    claim("c at start", "Homoclinic", @(o) o.Alpha(1, 2), v.c, AbsTol = 1e-8), ...
    claim("mu against the oracle", "Homoclinic", @(o) o.Alpha(homRows(o, v), 1), ...
        @(o) homOracle(o, v), AbsTol = 1e-4)];
end
