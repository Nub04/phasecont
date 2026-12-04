function equilibria(tc, inst, pts, options)
% EQUILIBRIA Verify T3 on equilibria of a flow: f = 0, eigenvalues, stability.
%   figproof.equilibria(TC, INST, PTS, Group = G) takes a cell or an array
%   of points. For each it checks the parameters, f = 0 at INST.pbase, the
%   eigenvalues against eig(J) up to order, and PT.Stable against "every
%   eigenvalue has negative real part". A point with an eigenvalue whose
%   real part is within t.test of 0 (relative to 1 + max |lambda|) fails
%   the stability check, because today's 6.4.7 check excludes no point
%   (ruling 30); the count still goes on a figproof-skip line. G's claims
%   get the original PTS (ruling 29).
arguments
    tc
    inst (1,1) struct
    pts
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: equilibria needs a flow.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T3 ";
obj = pts;
if ~iscell(pts)
    pts = arrayfun(@(p) p, pts, UniformOutput = false);
end
n = numel(pts);
fGap = zeros(n, 1); eGap = fGap; skip = false(n, 1); stOk = false(n, 1);
X = cell(1, n);
for k = 1:n
    pt = pts{k};
    figproof.internal.fixedParams(tc, inst, pt, Label = name + "parameters " + k);
    x = pt.U(:);
    X{k} = x;
    J = inst.J(x, inst.pbase);
    lam = eig(J);
    fGap(k) = max(abs(inst.f(x, inst.pbase)), [], "includenan");
    eGap(k) = figproof.internal.eigGap(pt.Eigenvalues, lam);
    skip(k) = min(abs(real(lam))) <= t.test*(1 + max(abs(lam)));
    stOk(k) = isequal(logical(pt.Stable), all(real(lam) < 0));
end
figproof.internal.inTieBox(tc, inst, X, inst.pbase, Label = name + "in the tie box");
figproof.internal.bound(tc, fGap, t.f, Label = name + "f = 0 [tol f]");
figproof.internal.bound(tc, eGap, t.eig, Label = name + "eigenvalues [tol eig]");
fprintf("figproof-skip %s %d of %d rows near a type boundary\n", name + "stability", nnz(skip), n);
figproof.internal.check(tc, ~any(skip) && all(stOk), true, Label = name + "stability");
if options.Group ~= ""
    figproof.claims(tc, inst, obj, options.Group);
end
end
