function equilibrium1d(tc, inst, pt, options)
% EQUILIBRIUM1D Verify T1 on an equilibrium of a 1D flow.
%   figproof.equilibrium1d(TC, INST, PT, Group = G) checks at x = PT.U and
%   INST.pbase that f(x) = 0, that f'(x) is nonzero, that PT.Stable is
%   f'(x) < 0 and that PT.Eigenvalues is f'(x). With a nonempty G it then
%   runs the claims of group G on PT.
arguments
    tc
    inst (1,1) struct
    pt
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap || size(inst.box, 1) ~= 1
    error("figproof:badInstance", "Figure %s: equilibrium1d needs a 1D flow.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T1 ";
figproof.internal.fixedParams(tc, inst, pt, Label = name + "parameters");
x = pt.U;
figproof.internal.inTieBox(tc, inst, x, inst.pbase, Label = name + "in the tie box");
J = inst.J(x, inst.pbase);
figproof.internal.bound(tc, abs(inst.f(x, inst.pbase)), t.f, Label = name + "f = 0 [tol f]");
figproof.internal.check(tc, abs(J) > t.test, true, Label = name + "f' nonzero [tol test]");
figproof.internal.check(tc, logical(pt.Stable), J < 0, Label = name + "stability");
figproof.internal.bound(tc, figproof.internal.eigGap(pt.Eigenvalues, J), t.eig, ...
    Label = name + "eigenvalue [tol eig]");
if options.Group ~= ""
    figproof.claims(tc, inst, pt, options.Group);
end
end
