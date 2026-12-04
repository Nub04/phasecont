function homoclinic(tc, inst, hom, options)
% HOMOCLINIC Verify T6 on a branch of homoclinic orbits of a flow.
%   figproof.homoclinic(TC, INST, HOM, Group = G) checks the structure of
%   the HOM branch: its type, at least one row, finite Alpha, one saddle
%   X0 per row, and at each row f = 0 at X0 with eigenvalues of J whose
%   real parts have both signs, at that row's parameters. The parameter
%   itself is checked against the manifold-splitting oracle by the claims
%   of group G, which must hold a claim whose label names the oracle
%   (ruling 36). It ends with figproof.claims(TC, INST, HOM, G).
arguments
    tc
    inst (1,1) struct
    hom
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: homoclinic needs a flow.", inst.figure);
end
figproof.internal.requireClaim(inst, options.Group, "oracle", "homoclinic");
t = figproof.internal.tol();
name = inst.figure + " T6 ";
figproof.internal.fixedParams(tc, inst, hom, Label = name + "parameters");
figproof.internal.check(tc, string(hom.Type) == "HOM", true, Label = name + "type HOM");
m = size(hom.Alpha, 1);
figproof.internal.check(tc, m > 0, true, Label = name + "rows found");
if m == 0
    return
end
figproof.internal.check(tc, all(isfinite(hom.Alpha), "all"), true, Label = name + "Alpha finite");
ok = size(hom.X0, 1) == m;
figproof.internal.check(tc, ok, true, Label = name + "saddles per row");
if ok
    fGap = zeros(1, m); saddle = false(1, m); tz = false(1, m);
    P = zeros(numel(inst.pbase), m);
    for i = 1:m
        x = hom.X0(i, :).';
        p = figproof.internal.rowParams(inst, hom.FreeIndex, hom.Alpha(i, :));
        P(:, i) = p;
        fGap(i) = max(abs(inst.f(x, p)), [], "includenan");
        re = real(eig(inst.J(x, p)));
        saddle(i) = any(re > 0) && any(re < 0);
        tz(i) = trace(inst.J(x, p)) ~= 0;
    end
    figproof.internal.inTieBox(tc, inst, hom.X0.', P, Label = name + "in the tie box");
    figproof.internal.bound(tc, max(fGap, [], "includenan"), t.f, ...
        Label = name + "saddle f = 0 [tol f]");
    figproof.internal.check(tc, all(saddle), true, Label = name + "saddle eigenvalues");
    figproof.internal.check(tc, all(tz), true, Label = name + "saddle trace nonzero");
end
figproof.claims(tc, inst, hom, options.Group);
end
