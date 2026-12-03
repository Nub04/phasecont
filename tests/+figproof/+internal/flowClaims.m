function c = flowClaims(group, sol, starts, tEnd)
% FLOWCLAIMS The three claims every closedForm group carries.
%   C = figproof.internal.flowClaims(GROUP, SOL, STARTS, TEND) returns the
%   claims "closed form [tol closed]" (a bound on closedGap with SOL),
%   "starts" (the first sample of each trajectory against the rows of
%   STARTS, AbsTol 1e-12) and "end time" (the last time of each
%   trajectory against TEND, a scalar or one entry per row of STARTS,
%   AbsTol 1e-12). The closed form is taken through each trajectory's own
%   first sample, so a trajectory scaled as a whole passes "closed form"
%   and fails "starts".
import figproof.internal.claim
t = figproof.internal.tol();
m = size(starts, 1);
c = [ ...
    claim("closed form [tol closed]", group, ...
        @(o) figproof.internal.closedGap(o, sol), t.closed, Kind = "bound"), ...
    claim("starts", group, @(o) firstRows(o), starts, AbsTol = 1e-12), ...
    claim("end time", group, @(o) lastTimes(o), tEnd(:).*ones(m, 1), AbsTol = 1e-12)];
end

function r = firstRows(traj)
% The first sample of each trajectory, one row each.
trs = figproof.internal.trajCell(traj);
r = cell2mat(cellfun(@(tr) tr.X(1, :), trs(:), UniformOutput = false));
end

function t = lastTimes(traj)
% The last time of each trajectory, as a column.
trs = figproof.internal.trajCell(traj);
t = cellfun(@(tr) tr.T(end), trs(:));
end
