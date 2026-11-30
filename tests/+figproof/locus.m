function locus(tc, inst, curve, kind, options)
% LOCUS Verify T5 on an equilibrium locus or on its special points.
%   figproof.locus(TC, INST, CURVE, KIND, Group = G) checks the defining
%   equations of KIND ("EP", "LP", "BP", "CP" or "H") on CURVE with the
%   instance's own f and J. When CURVE.Type is KIND it checks every row,
%   at U(i, :) with the parameters from Alpha(i, :); otherwise it checks
%   each point of CURVE.points(KIND) at its own U and P, and fails once
%   when there is none. Every point needs f = 0. LP needs det J = 0. BP
%   needs the smallest singular value of [J, f_p] to vanish, with f_p a
%   central difference in the first free parameter. CP (1D) needs f_x = 0
%   and f_xx = 0, with f_xx a central difference of J. H needs trace J = 0
%   and det J > 0 in 2D, and in 3D p q = s and q > 0 for the
%   characteristic polynomial l^3 + p l^2 + q l + s; a point that carries
%   Data.omega must match sqrt(det J) or sqrt(q). With a nonempty G it
%   ends with figproof.claims(TC, INST, CURVE, G).
arguments
    tc
    inst (1,1) struct
    curve
    kind (1,1) string {mustBeMember(kind, ["EP" "LP" "BP" "CP" "H"])}
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
n = size(inst.box, 1);
if inst.isMap
    error("figproof:badInstance", "Figure %s: locus needs a flow.", inst.figure);
end
if kind == "CP" && n ~= 1
    error("figproof:badInstance", "Figure %s: locus CP needs a 1D flow.", inst.figure);
end
if kind == "H" && ~ismember(n, [2 3])
    error("figproof:badInstance", "Figure %s: locus H needs a 2D or 3D flow.", inst.figure);
end
rowMode = string(curve.Type) == kind;
if kind == "EP" && ~rowMode
    error("figproof:badInstance", "Figure %s: locus EP needs an EP branch.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T5 ";
figproof.internal.fixedParams(tc, inst, curve, Label = name + "parameters");
if rowMode
    what = kind + " rows ";
    m = size(curve.U, 1);
    X = cell(m, 1); P = cell(m, 1); W = nan(m, 1); has = false(m, 1);
    for i = 1:m
        X{i} = curve.U(i, :).';
        P{i} = figproof.internal.rowParams(inst, curve.FreeIndex, curve.Alpha(i, :));
    end
else
    what = kind + " points ";
    pts = curve.points(kind);
    m = numel(pts);
    figproof.internal.check(tc, m >= 1, true, Label = name + what + "found");
    X = cell(m, 1); P = cell(m, 1); W = nan(m, 1); has = false(m, 1);
    for i = 1:m
        X{i} = pts(i).U(:);
        P{i} = pts(i).P(:);
        d = pts(i).Data;
        if isstruct(d) && isfield(d, "omega")
            W(i) = d.omega;
            has(i) = true;
        end
    end
end
if m == 0 && ~rowMode
    % The "found" check above has failed; nothing else to check.
    return
end
figproof.internal.inTieBox(tc, inst, X, P, Label = name + what + "in the tie box");
fGap = zeros(m, 1); g1 = zeros(m, 1); g2 = zeros(m, 1); pos = true(m, 1); w = nan(m, 1);
nz = true(m, 1);
for i = 1:m
    x = X{i};
    p = P{i};
    J = inst.J(x, p);
    fGap(i) = max(abs(inst.f(x, p)), [], "includenan");
    switch kind
        case "LP"
            g1(i) = abs(det(J));
        case "BP"
            e = 1e-6;
            dp = zeros(size(p));
            dp(curve.FreeIndex(1)) = e;
            fp = (inst.f(x, p + dp) - inst.f(x, p - dp))/(2*e);
            g1(i) = min(svd([J, fp]));
        case "CP"
            h = 1e-6;
            g1(i) = abs(J);
            g2(i) = abs((inst.J(x + h, p) - inst.J(x - h, p))/(2*h));
        case "H"
            if n == 2
                g1(i) = abs(trace(J));
                pos(i) = det(J) > 0;
                w(i) = sqrt(max(det(J), 0));
            else
                c1 = -trace(J);
                c2 = J(1,1)*J(2,2) - J(1,2)*J(2,1) + J(1,1)*J(3,3) - J(1,3)*J(3,1) ...
                    + J(2,2)*J(3,3) - J(2,3)*J(3,2);
                c3 = -det(J);
                nz(i) = c1 ~= 0;
                g1(i) = abs(c1*c2 - c3)/(1 + abs(c1*c2) + abs(c3));
                pos(i) = c2 > 0;
                w(i) = sqrt(max(c2, 0));
            end
    end
end
figproof.internal.bound(tc, fGap, t.f, Label = name + what + "f = 0 [tol f]");
switch kind
    case "LP"
        figproof.internal.bound(tc, g1, t.test, Label = name + what + "det J [tol test]");
    case "BP"
        figproof.internal.bound(tc, g1, t.test, Label = name + what + "sigma_min [tol test]");
    case "CP"
        % f_x is bounded under t.test (the same value as t.cusp); spec line 162
        % names t.cusp for this bound, an open question in STATUS. For 3.6.2,
        % J = r - 3 x^2 is quadratic in x, so the central difference is exact.
        figproof.internal.bound(tc, g1, t.test, Label = name + what + "f_x [tol test]");
        figproof.internal.bound(tc, g2, t.cusp, Label = name + what + "f_xx [tol cusp]");
    case "H"
        if n == 2
            figproof.internal.bound(tc, g1, t.test, Label = name + what + "trace [tol test]");
            figproof.internal.check(tc, all(pos), true, Label = name + what + "Delta positive");
        else
            figproof.internal.bound(tc, g1, t.test, Label = name + what + "pq = s [tol test]");
            figproof.internal.check(tc, all(pos), true, Label = name + what + "q positive");
            figproof.internal.check(tc, all(nz), true, Label = name + what + "p nonzero");
        end
        if any(has)
            figproof.internal.bound(tc, abs(W(has) - w(has)), t.eig, ...
                Label = name + what + "omega [tol eig]");
        end
end
if options.Group ~= ""
    figproof.claims(tc, inst, curve, options.Group);
end
end
