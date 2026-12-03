function tieField(tc, inst, app, options)
% TIEFIELD Check the direction field a phase-plane app draws against INST.f.
%   figproof.tieField(TC, INST, APP, Group = G) takes a
%   phasecont.app.PhasePlane (or any object with its Axes, Params, XIndex,
%   YIndex and Window). It checks that APP uses the parameters
%   INST.pbase and plots state 1 against state 2, that the axes hold one
%   quiver tagged pc-field whose grid is the even grid of APP.Window
%   (the meshgrid of two linspace vectors), that the grid lies
%   in the tie box, and that every arrow equals the one the app's rule
%   gives for INST.f: the field scaled by the window, made unit length and
%   drawn 0.8 grid steps long, or zero where the field is zero or not
%   finite. It prints how many grid points have a zero field and needs at
%   least one nonzero arrow. Then it runs the claims of group G on APP.
arguments
    tc
    inst (1,1) struct
    app
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap || size(inst.box, 1) ~= 2
    error("figproof:badInstance", "Figure %s: tieField needs a planar flow.", inst.figure);
end
import figproof.internal.check
t = figproof.internal.tol();
name = inst.figure + " field ";
check(tc, isequal(app.Params(:), inst.pbase(:)), true, Label = name + "parameters");
check(tc, [app.XIndex app.YIndex], [1 2], Label = name + "axes are the two states");
h = findall(app.Axes, "Tag", "pc-field");
check(tc, numel(h), 1, Label = name + "one quiver");
if numel(h) ~= 1
    return
end
X = h.XData; Y = h.YData; U = h.UData; V = h.VData;
w = app.Window;
ok = isequal(size(X), size(Y), size(U), size(V)) && all(size(X) >= 2) && ...
    all(X == X(1, :), "all") && all(Y == Y(:, 1), "all") && ...
    all(diff(X(1, :)) > 0) && all(diff(Y(:, 1)) > 0) && ...
    isequal([X(1, 1) X(1, end) Y(1, 1) Y(end, 1)], w(:).') && ...
    isequal(X(1, :), linspace(w(1), w(2), size(X, 2))) && ...
    isequal(Y(:, 1).', linspace(w(3), w(4), size(Y, 1)));
check(tc, ok, true, Label = name + "grid spans the window");
if ~ok
    return
end
S = [X(:).'; Y(:).'];
figproof.internal.inTieBox(tc, inst, S, inst.pbase, Label = name + "grid in the tie box");
n = size(S, 2);
F = zeros(2, n);
for k = 1:n
    F(:, k) = inst.f(S(:, k), inst.pbase);
end
sx = F(1, :)/(w(2) - w(1));
sy = F(2, :)/(w(4) - w(3));
len = hypot(sx, sy);
good = isfinite(len) & len > 0;
dx = 0.8*(w(2) - w(1))/(size(X, 2) - 1);
dy = 0.8*(w(4) - w(3))/(size(X, 1) - 1);
ue = zeros(1, n); ve = ue;
ue(good) = sx(good)./len(good)*dx;
ve(good) = sy(good)./len(good)*dy;
u = U(:).'; v = V(:).';
fprintf("figproof-field %s %d of %d grid points have a zero field\n", ...
    inst.figure, nnz(~good), n);
check(tc, all(u(~good) == 0 & v(~good) == 0), true, ...
    Label = name + "zero arrows where the field is zero");
check(tc, any(good), true, Label = name + "some nonzero arrows");
% "includenan" keeps a NaN arrow at a nonzero-field point, which max
% would otherwise drop, so the bound fails on it.
gap = max([abs(u(good) - ue(good))/dx, abs(v(good) - ve(good))/dy, 0], [], "includenan");
figproof.internal.bound(tc, gap, t.field, ...
    Label = name + "arrows [tol field]");
figproof.claims(tc, inst, app, options.Group);
end
