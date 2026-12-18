function map(tc, inst, obj, kind, options)
% MAP Verify T7 on an orbit, image, fixed points or special points of a map.
%   figproof.map(TC, INST, OBJ, KIND, Group = G) checks OBJ against the
%   instance's own map INST.f and Jacobian INST.J:
%     "orbit"  OBJ is a Trajectory: each row of X is f of the row before.
%     "image"  OBJ is an EnsembleResult: Final is F^s of X0, s the steps.
%     "fixed"  OBJ is an EP branch or an EP Point: F^k(x) = x on every row,
%              the multipliers equal eig of DF^k, k = OBJ.Iterate, and with
%              k > 1 F^j(x) is not x for any proper divisor j of k, except
%              on rows at a period doubling of the period k/2 orbit.
%     "LP", "BP", "PD"  each special point of that label on an EP branch:
%              F^k(x) = x, and det(DF^k - I), the smallest singular value
%              of [DF^k - I, dF^k/dp] or det(DF^k + I) is zero.
%   The fixed parameters must equal pbase. With a nonempty G it ends with
%   figproof.claims(TC, INST, OBJ, G).
arguments
    tc
    inst (1,1) struct
    obj
    kind (1,1) string {mustBeMember(kind, ["orbit" "image" "fixed" "LP" "BP" "PD"])}
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if ~inst.isMap
    error("figproof:badInstance", "Figure %s: map needs a map.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T7 ";
switch kind
    case "orbit"
        ok = orbitOf(tc, inst, obj, t, name);
    case "image"
        ok = imageOf(tc, inst, obj, t, name);
    case "fixed"
        ok = fixedOf(tc, inst, obj, t, name);
    otherwise
        ok = specialOf(tc, inst, obj, t, name, kind);
end
if ok && options.Group ~= ""
    figproof.claims(tc, inst, obj, options.Group);
end
end

function ok = orbitOf(tc, inst, tr, t, name)
ok = false;
figproof.internal.fixedParams(tc, inst, tr, Label = name + "parameters");
X = tr.X;
m = size(X, 1);
figproof.internal.check(tc, m >= 2, true, Label = name + "orbit steps");
if m < 2
    return
end
figproof.internal.check(tc, all(isfinite(X), "all"), true, Label = name + "orbit finite");
figproof.internal.inTieBox(tc, inst, X(1:m - 1, :).', tr.P(:), Label = name + "orbit in the tie box");
F = zeros(m - 1, size(X, 2));
for i = 1:m - 1
    F(i, :) = reshape(inst.f(X(i, :).', tr.P(:)), 1, []);
end
figproof.internal.check(tc, X(2:end, :), F, RelTol = t.iterate, ...
    Label = name + "orbit iterates [tol iterate]");
ok = true;
end

function ok = imageOf(tc, inst, ens, t, name)
ok = false;
s = ens.Job.TSpan(2) - ens.Job.TSpan(1);
whole = s >= 1 && s == round(s);
figproof.internal.check(tc, whole, true, Label = name + "image steps");
if ~whole
    return
end
figproof.internal.fixedParams(tc, inst, struct("P", ens.P(:, 1)), Label = name + "parameters");
figproof.internal.check(tc, all(ens.P == ens.P(:, 1), "all"), true, ...
    Label = name + "parameters shared");
same = isequal(size(ens.Final), size(ens.X0));
figproof.internal.check(tc, same, true, Label = name + "image size");
if ~same
    return
end
gap = zeros(1, size(ens.X0, 2)); S = cell(1, size(ens.X0, 2));
% A shared set is stored np-by-1 (F37); the checks below want one column per member.
epar = repmat(ens.P, 1, size(ens.X0, 2) / size(ens.P, 2));
for j = 1:size(ens.X0, 2)
    [y, ~, S{j}] = figproof.internal.iterateMap(inst, ens.X0(:, j), epar(:, j), s);
    gap(j) = max(abs(y - ens.Final(:, j)), [], "includenan");
end
figproof.internal.inTieBox(tc, inst, S, epar, Label = name + "image in the tie box");
figproof.internal.bound(tc, max(gap, [], "includenan"), t.image, ...
    Label = name + "image [tol image]");
ok = true;
end

function ok = fixedOf(tc, inst, obj, t, name)
ok = false;
if has(obj, "Alpha") && has(obj, "Type") && string(obj.Type) == "EP"
    m = size(obj.U, 1);
    X = cell(1, m); P = cell(1, m);
    for i = 1:m
        X{i} = obj.U(i, :).';
        P{i} = figproof.internal.rowParams(inst, obj.FreeIndex, obj.Alpha(i, :));
    end
    Ev = obj.Eigenvalues;
elseif has(obj, "Label") && string(obj.Label) == "EP"
    m = 1;
    X = {obj.U(:)};
    P = {obj.P(:)};
    Ev = reshape(obj.Eigenvalues, 1, []);
else
    error("figproof:badInstance", "Figure %s: map fixed needs an EP branch or an EP point.", ...
        inst.figure);
end
k = iterateOf(obj);
figproof.internal.fixedParams(tc, inst, obj, Label = name + "parameters");
figproof.internal.check(tc, m > 0, true, Label = name + "fixed rows found");
if m == 0
    return
end
evOk = size(Ev, 1) == m;
figproof.internal.check(tc, evOk, true, Label = name + "fixed multiplier rows");
fGap = zeros(1, m); eGap = zeros(1, m); S = cell(1, m);
for i = 1:m
    [y, Jm, S{i}] = figproof.internal.iterateMap(inst, X{i}, P{i}, k);
    fGap(i) = max(abs(y - X{i}), [], "includenan");
    if evOk
        eGap(i) = figproof.internal.eigGap(eig(Jm), Ev(i, :));
    end
end
figproof.internal.inTieBox(tc, inst, S, P, Label = name + "fixed in the tie box");
figproof.internal.bound(tc, max(fGap, [], "includenan"), t.f, ...
    Label = name + "fixed F^k(x) = x [tol f]");
if evOk
    figproof.internal.bound(tc, max(eGap, [], "includenan"), t.eig, ...
        Label = name + "fixed multipliers [tol eig]");
end
% With k > 1 every row must have minimal period k: for each proper divisor
% j of k, F^j(x) differs from x by more than tolerance f, the level at which
% the step above counts F^k(x) - x as zero. F^j evaluates f only at points
% of the orbit that the tie-box check above already covers.
% One kind of row is exempt: with k even, a row where F^(k/2)(x) = x at
% tolerance f and det(DF^(k/2) + I) is zero at tolerance test, the test of
% the "PD" step. That row is a period doubling of the period k/2 orbit,
% where the period k orbit is born and meets it, as at the start of a
% branch that switched at a PD point. At least one row must not be exempt.
if k > 1
    n = numel(X{1});
    sep = inf(1, m);
    born = false(1, m);
    for i = 1:m
        for j = find(mod(k, 1:k - 1) == 0)
            [y, Jj] = figproof.internal.iterateMap(inst, X{i}, P{i}, j);
            g = max(abs(y - X{i}), [], "includenan");
            sep(i) = min(sep(i), g, "includenan");
            if 2*j == k && g <= t.f && abs(det(Jj + eye(n))) <= t.test
                born(i) = true;
            end
        end
    end
    rest = sep(~born);
    low = min(rest, [], "includenan");
    if isempty(low)
        low = NaN;
    end
    fprintf("figproof-info %s smallest max|F^j(x) - x| over proper divisors j of k = %d: %.3g on %d of %d rows (%d exempt at period doubling of the k/2 orbit), floor %.3g\n", ...
        name, k, low, numel(rest), m, m - numel(rest), t.f);
    figproof.internal.check(tc, ~isempty(rest) && low > t.f, true, ...
        Label = name + "fixed minimal period k [tol f]");
end
ok = true;
end

function ok = specialOf(tc, inst, br, t, name, kind)
ok = false;
if ~(has(br, "Type") && string(br.Type) == "EP")
    error("figproof:badInstance", "Figure %s: map %s needs an EP branch.", inst.figure, kind);
end
figproof.internal.fixedParams(tc, inst, br, Label = name + "parameters");
what = kind + " points ";
pts = br.points(kind);
figproof.internal.check(tc, numel(pts) > 0, true, Label = name + what + "found");
if isempty(pts)
    return
end
fGap = zeros(1, numel(pts)); g = zeros(1, numel(pts));
S = cell(1, numel(pts)); Q = cell(1, numel(pts));
for i = 1:numel(pts)
    x = pts(i).U(:); p = pts(i).P(:); k = iterateOf(pts(i)); n = numel(x);
    [y, Jm, S{i}] = figproof.internal.iterateMap(inst, x, p, k);
    Q{i} = p;
    fGap(i) = max(abs(y - x), [], "includenan");
    switch kind
        case "LP"
            g(i) = abs(det(Jm - eye(n)));
        case "PD"
            g(i) = abs(det(Jm + eye(n)));
        otherwise
            e = 1e-6; dp = zeros(size(p)); dp(br.FreeIndex(1)) = e;
            gp = (figproof.internal.iterateMap(inst, x, p + dp, k) - ...
                figproof.internal.iterateMap(inst, x, p - dp, k))/(2*e);
            g(i) = min(svd([Jm - eye(n), gp]));
    end
end
figproof.internal.inTieBox(tc, inst, S, Q, Label = name + what + "in the tie box");
figproof.internal.bound(tc, max(fGap, [], "includenan"), t.f, ...
    Label = name + what + "F^k(x) = x [tol f]");
test = struct("LP", "det(DF^k - I)", "BP", "sigma_min", "PD", "det(DF^k + I)");
figproof.internal.bound(tc, max(g, [], "includenan"), t.test, ...
    Label = name + what + test.(kind) + " [tol test]");
ok = true;
end

function tf = has(o, f)
% True when O has the property or struct field F.
tf = isprop(o, f) || (isstruct(o) && isfield(o, f));
end

function k = iterateOf(o)
% The iterate k of a map branch or point; 1 when O has none.
try
    k = o.Iterate;
catch
    k = 1;
end
end
