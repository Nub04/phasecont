function inst = fig_10_1_3(v)
% FIG_10_1_3 Proof instance of figure 10.1.3, from cosine_map.ode (T7).
%   INST = figproof.inst.fig_10_1_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   x(n+1) = cos x(n). Each iterate of OUT.Trajectory must be cos of the one
%   before. The fixed point solves x = cos x (oracle: fzero from V.guess)
%   and its multiplier is f'(x*) = -sin x*, of modulus below 1, so the
%   point is stable (T7), and pt.Stable must say so. The cobweb claim draws the same orbit with
%   phasecont.cobweb on a hidden axes and checks the orbit and its four
%   tagged parts.
import figproof.internal.claim
hidden = @figproof.internal.hidden;
t = figproof.internal.tol();
xs = fzero(@(x) x - cos(x), v.guess);
inst = struct("figure", "10.1.3", "theorems", "T7", ...
    "f", @(x, p) cos(x), "J", @(x, p) -sin(x), ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-1.5 1.5], ...
    "pbox", zeros(0, 2), "isMap", true, "claims", [], "move", "fixed point");
inst.claims = [ ...
    claim("iterate count", "Trajectory", @(o) numel(o.X(:, 1)), v.N + 1), ...
    claim("iterates [tol iterate]", "Trajectory", @(o) o.X(2:end, 1), ...
        @(o) cos(o.X(1:end-1, 1)), RelTol = t.iterate), ...
    claim("cobweb", "Trajectory", @(o) hidden(@(ax) cobwebOn(ax, o, v)), true(1, 5)), ...
    claim("fixed point", "Point", @(o) o.U, xs, AbsTol = 1e-12), ...
    claim("multiplier", "Point", @(o) o.Eigenvalues, -sin(xs), AbsTol = 1e-12), ...
    claim("stable", "Point", @(o) o.Stable, true)];
end

function r = cobwebOn(ax, tr, v)
% Draw the cobweb of the figure on AX and report, as a logical row, whether
% its orbit equals TR.X and whether each of the four tags is present.
m = strogatzModel("cosine_map.ode");
[~, tc] = phasecont.cobweb(m, v.x0, v.N, Parent = ax);
tags = ["pc-cobweb-graph" "pc-cobweb-diagonal" "pc-cobweb" "pc-start"];
r = [isequal(tc.X, tr.X), arrayfun(@(tag) ~isempty(findall(ax, "Tag", tag)), tags)];
end
