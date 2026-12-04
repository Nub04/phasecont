function inst = fig_5_2_8(v)
% FIG_5_2_8 Proof instance of figure 5.2.8, from damped_oscillator.ode (T2).
%   INST = figproof.inst.fig_5_2_8(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   x' = y, y' = -k x - c y has J = [0 1; -k -c], so T = -c and D = k (T2).
%   With s = 2 sqrt(k), T^2 - 4D = c^2 - s^2: c < -s unstable node,
%   -s < c < 0 unstable spiral, 0 < c < s stable spiral, c > s stable node.
%   Rows in linearType's skip band around c = -s, 0, s (under 7.5e-7 at
%   k = 1, inside the old 1e-6) are not checked for type; the book call
%   passes AllowSkip = true (ruling 30). tdplot must draw one path at
%   (T, D), one parabola D = T^2/4 and two axis lines.
%   Only the sampled test reads the Point group: the origin at k = V.k and
%   c = V.c0, which the test draws away from the three boundaries.
import figproof.internal.claim
hidden = @figproof.internal.hidden;
inst = struct("figure", "5.2.8", "theorems", "T2", ...
    "f", @(x, p) [x(2); -p(1)*x(1) - p(2)*x(2)], "J", @(x, p) [0 1; -p(1) -p(2)], ...
    "pbase", [v.k; v.c0], "pnames", {["k" "c"]}, "box", [-2 2; -2 2], ...
    "pbox", [0.1 10; -6 6], "isMap", false, "claims", [], "move", "T");
inst.claims = [ ...
    claim("T", "Branch", @(o) classifyColumn(o, "T"), @(o) -classifyColumn(o, "Alpha"), ...
        AbsTol = 1e-8), ...
    claim("D", "Branch", @(o) classifyColumn(o, "D"), ...
        @(o) v.k*ones(size(classifyColumn(o, "Alpha"))), AbsTol = 1e-8), ...
    claim("types by region", "Branch", @(o) typesByRegion(o, v.k), true(1, 8)), ...
    claim("tdplot", "Branch", @(o) hidden(@(ax) tdOn(ax, o)), [1 1 2 0 0 0], ...
        AbsTol = 1e-12), ...
    claim("point T", "Point", @(o) pointField(o, "T"), -v.c0, AbsTol = 1e-8), ...
    claim("point D", "Point", @(o) pointField(o, "D"), v.k, AbsTol = 1e-8), ...
    claim("point type", "Point", @(o) string(pointField(o, "Type")), regionType(v.k, v.c0))];
end

function c = classifyColumn(br, name)
tbl = br.classify();
c = tbl.(name);
end

function ok = typesByRegion(br, k)
% For each of the four regions of c, whether it holds a row (odd entries)
% and whether every row in it has the expected type (even entries).
tbl = br.classify();
c = tbl.Alpha;
type = string(tbl.Type);
s = 2*sqrt(k);
region = {c < -s - 1e-6, abs(c + s/2) < s/2 - 1e-6, abs(c - s/2) < s/2 - 1e-6, ...
    c > s + 1e-6};
names = ["unstable node" "unstable spiral" "stable spiral" "stable node"];
ok = false(1, 8);
for j = 1:4
    ok(2*j - 1) = any(region{j});
    ok(2*j) = all(type(region{j}) == names(j));
end
end

function r = tdOn(ax, br)
% Draw tdplot on AX. R = [paths parabolas axes dT dD dP]: the counts of the
% three tags, then the largest gaps of the path from (T, D) and of the
% parabola from D = T^2/4. A gap is NaN when its count is not 1, or when
% the path does not have one point per row of classify.
br.tdplot(Parent = ax);
tbl = br.classify();
path = findall(ax, "Tag", "pc-td-path");
parabola = findall(ax, "Tag", "pc-td-parabola");
r = [numel(path) numel(parabola) numel(findall(ax, "Tag", "pc-td-axis")) NaN NaN NaN];
if isscalar(path) && numel(path.XData) == height(tbl) && numel(path.YData) == height(tbl)
    r(4) = max(abs(path.XData(:) - tbl.T), [], "includenan");
    r(5) = max(abs(path.YData(:) - tbl.D), [], "includenan");
end
if isscalar(parabola)
    r(6) = max(abs(parabola.YData - parabola.XData.^2/4), [], "includenan");
end
end

function x = pointField(pt, name)
% One field of PT.classify().
s = pt.classify();
x = s.(name);
end

function t = regionType(k, c)
% The type of the origin at K and C, by the region of C.
s = 2*sqrt(k);
names = ["unstable node" "unstable spiral" "stable spiral" "stable node"];
t = names(1 + (c > -s) + (c > 0) + (c > s));
end
