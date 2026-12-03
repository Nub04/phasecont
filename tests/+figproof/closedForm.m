function closedForm(tc, inst, traj, options)
% CLOSEDFORM Verify the form of T4 solutions and compare them with a closed form.
%   figproof.closedForm(TC, INST, TRAJ, Group = G) takes a trajectory, an
%   array or a cell of them. For each it checks the parameters, that T has
%   at least two strictly increasing entries, that X is numel(T)-by-n,
%   that T and X are finite, that T starts at 0 and that the states lie in
%   the tie box. Then it runs the claims of group G on the original TRAJ.
%   G must hold a claim whose label contains "closed form": T4 says the
%   orbit is unique, so the closed solution through the first sample is
%   the orbit, and that claim compares the two at the solver's own times.
arguments
    tc
    inst (1,1) struct
    traj
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: closedForm needs a flow.", inst.figure);
end
g = options.Group;
figproof.internal.requireClaim(inst, g, "closed form", "closedForm");
name = inst.figure + " T4 ";
trs = figproof.internal.trajCell(traj);
n = size(inst.box, 1);
m = numel(trs);
inc = false(m, 1); sz = inc; fin = inc; t0 = inc;
X = cell(1, m); P = cell(1, m);
for k = 1:m
    tr = trs{k};
    figproof.internal.fixedParams(tc, inst, tr, Label = name + "parameters " + k);
    X{k} = tr.X.';
    P{k} = tr.P(:);
    T = tr.T(:);
    inc(k) = numel(T) >= 2 && all(diff(T) > 0);
    sz(k) = isequal(size(tr.X), [numel(T) n]);
    fin(k) = all(isfinite(T)) && all(isfinite(tr.X), "all");
    t0(k) = ~isempty(T) && T(1) == 0;
end
figproof.internal.check(tc, m >= 1 && all(inc), true, Label = name + "time increases");
figproof.internal.check(tc, m >= 1 && all(sz), true, Label = name + "state size");
figproof.internal.check(tc, m >= 1 && all(fin), true, Label = name + "finite");
figproof.internal.check(tc, m >= 1 && all(t0), true, Label = name + "starts at time 0");
figproof.internal.inTieBox(tc, inst, X, P, Label = name + "in the tie box");
figproof.claims(tc, inst, traj, g);
end
