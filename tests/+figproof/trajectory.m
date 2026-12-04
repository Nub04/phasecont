function trajectory(tc, inst, traj, options)
% TRAJECTORY Verify the form of T4 solutions and run the group's ode45 claim.
%   figproof.trajectory(TC, INST, TRAJ, Group = G) takes a trajectory, an
%   array or a cell of them. For each it checks the parameters, that T has
%   at least two strictly increasing entries, that X is numel(T)-by-n and
%   that T and X are finite. Then it runs the claims of group G on the
%   original TRAJ. G must hold a claim whose label contains "ode45": T4
%   says the orbit is unique, and that claim is what compares it with an
%   independent solver (ruling 25).
arguments
    tc
    inst (1,1) struct
    traj
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: trajectory needs a flow.", inst.figure);
end
g = options.Group;
cs = inst.claims;
if g == "" || ~any([cs.Group] == g & contains([cs.Label], "ode45"))
    error("figproof:badInstance", ...
        "Figure %s: trajectory needs a group with an ode45 claim.", inst.figure);
end
name = inst.figure + " T4 ";
obj = traj;
if ~iscell(traj)
    traj = arrayfun(@(s) s, traj, UniformOutput = false);
end
n = size(inst.box, 1);
m = numel(traj);
inc = false(m, 1); sz = inc; fin = inc; t0 = inc;
X = cell(1, m); P = cell(1, m);
for k = 1:m
    tr = traj{k};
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
figproof.claims(tc, inst, obj, g);
end
