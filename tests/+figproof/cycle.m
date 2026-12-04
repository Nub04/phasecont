function cycle(tc, inst, lc, options)
% CYCLE Verify T6 on a branch of limit cycles of a flow.
%   figproof.cycle(TC, INST, LC, Group = G) checks the structure of the LC
%   branch: its type, at least one cycle, a finite positive period per row,
%   finite Alpha, the fixed parameters at pbase, and f not zero at tolerance
%   f at the first mesh point of every cycle, so that point is not an
%   equilibrium and an orbit that closes through it is not constant. The
%   orbit itself (ode45 closure and midpoint from the first mesh point, and
%   the first period against 2 pi/omega) is checked by the claims of group
%   G, which must hold a claim whose label names the closure (ruling 36).
%   It ends with figproof.claims(TC, INST, LC, G).
arguments
    tc
    inst (1,1) struct
    lc
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: cycle needs a flow.", inst.figure);
end
figproof.internal.requireClaim(inst, options.Group, "closure", "cycle");
name = inst.figure + " T6 ";
t = figproof.internal.tol();
figproof.internal.fixedParams(tc, inst, lc, Label = name + "parameters");
figproof.internal.check(tc, string(lc.Type) == "LC", true, Label = name + "type LC");
m = size(lc.Alpha, 1);
figproof.internal.check(tc, m > 0, true, Label = name + "cycles found");
if m == 0
    return
end
T = lc.Period(:);
figproof.internal.check(tc, numel(T) == m && all(isfinite(T)) && all(T > 0), true, ...
    Label = name + "periods positive");
figproof.internal.check(tc, all(isfinite(lc.Alpha), "all"), true, Label = name + "Alpha finite");
X = cell(1, m); P = cell(1, m); g = zeros(1, m);
for i = 1:m
    [~, x] = lc.cycle(i);
    X{i} = x.';
    P{i} = figproof.internal.rowParams(inst, lc.FreeIndex, lc.Alpha(i, :));
    g(i) = max(abs(inst.f(X{i}(:, 1), P{i})), [], "includenan");
end
figproof.internal.inTieBox(tc, inst, X, P, Label = name + "in the tie box");
% The closure claim starts ode45 at the first mesh point. Where f is not
% zero at tolerance f that point is not an equilibrium (the EP verifiers
% count |f| <= f as zero), so a closed orbit through it is not constant.
low = min(g, [], "includenan");
fprintf("figproof-info %s smallest max|f| at the first mesh point %.3g, floor %.3g\n", ...
    name, low, t.f);
figproof.internal.check(tc, low > t.f, true, Label = name + "first point not an equilibrium [tol f]");
figproof.claims(tc, inst, lc, options.Group);
end
