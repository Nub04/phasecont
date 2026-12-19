function linearType(tc, inst, obj, options)
% LINEARTYPE Verify T2: the type of each equilibrium of a 2D flow from tau and Delta.
%   figproof.linearType(TC, INST, OBJ, Group = G) takes an EP branch or a
%   Point. On each row it evaluates J at the row's state and parameters and
%   checks f = 0, the eigenvalues against eig(J), classify's T and D against
%   trace(J) and det(J), and classify's type against the T2 rule: Delta < 0
%   saddle; else stable when tau < 0, unstable when tau > 0, and a node when
%   tau^2 - 4 Delta > 0, a spiral when it is < 0. Rows within a fixed band
%   of 5e-7 of a type boundary (Delta and tau^2 - 4 Delta relative to the
%   squared Frobenius norm s2 of J, tau relative to sqrt(s2)) are not
%   checked for type and are counted on a figproof-skip line. The band is wider than
%   each band of classify (SPEC 8ac, c = 200*eps times a bound of each quantity),
%   so a mismatch can only cause a false fail.
%   A skipped row fails the type check unless AllowSkip = true, and a check
%   with every row skipped fails (ruling 30).
arguments
    tc
    inst (1,1) struct
    obj
    options.Group (1,1) string = ""
    options.AllowSkip (1,1) logical = false
end
figproof.internal.validateInstance(inst);
if inst.isMap || size(inst.box, 1) ~= 2
    error("figproof:badInstance", "Figure %s: linearType needs a 2D flow.", inst.figure);
end
t = figproof.internal.tol();
band = 5e-7;    % fixed, not frozen; no wider than the old 1e-6 on 5.2.8 (ruling 30)
name = inst.figure + " T2 ";
figproof.internal.fixedParams(tc, inst, obj, Label = name + "parameters");
c = obj.classify();
if istable(c)                       % an EP branch
    X = obj.U; n = size(X, 1);
    P = zeros(numel(inst.pbase), n);
    for i = 1:n
        P(:, i) = figproof.internal.rowParams(inst, obj.FreeIndex, obj.Alpha(i, :));
    end
    Ev = obj.Eigenvalues;
else                                % a Point
    X = obj.U(:).'; n = 1; P = inst.pbase; Ev = obj.Eigenvalues(:).';
end
figproof.internal.inTieBox(tc, inst, X.', P, Label = name + "in the tie box");
T = c.T; D = c.D; type = string(c.Type);
fGap = zeros(n, 1); eGap = fGap; tdGap = fGap; skip = false(n, 1); want = strings(n, 1);
for i = 1:n
    x = X(i, :).'; p = P(:, i); J = inst.J(x, p);
    tau = trace(J); del = det(J); disc = tau^2 - 4*del; s2 = norm(J, "fro")^2;
    fGap(i) = max(abs(inst.f(x, p)), [], "includenan");
    eGap(i) = figproof.internal.eigGap(Ev(i, :), eig(J));
    tdGap(i) = max([abs(T(i) - tau)/(1 + abs(tau)), abs(D(i) - del)/(1 + abs(del))], [], "includenan");
    skip(i) = abs(del) <= band*s2 || ...
        (del > 0 && (abs(disc) <= band*s2 || abs(tau) <= band*sqrt(s2)));
    if del < 0
        want(i) = "saddle";
    else
        sgn = "unstable "; if tau < 0, sgn = "stable "; end
        kind = "spiral"; if disc > 0, kind = "node"; end
        want(i) = sgn + kind;
    end
end
fprintf("figproof-skip %s %d of %d rows near a type boundary\n", name + "type", nnz(skip), n);
figproof.internal.bound(tc, fGap, t.f, Label = name + "f = 0 [tol f]");
figproof.internal.bound(tc, eGap, t.eig, Label = name + "eigenvalues [tol eig]");
figproof.internal.bound(tc, tdGap, t.test, Label = name + "T and D [tol test]");
ok = (options.AllowSkip || ~any(skip)) && any(~skip) && all(skip | type(:) == want);
figproof.internal.check(tc, ok, true, Label = name + "type");
if options.Group ~= ""
    figproof.claims(tc, inst, obj, options.Group);
end
end
