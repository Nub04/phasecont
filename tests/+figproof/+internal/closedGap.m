function g = closedGap(traj, sol)
% CLOSEDGAP The largest scaled gap between trajectories and a closed form.
%   G = figproof.internal.closedGap(TRAJ, SOL) takes a trajectory, an array
%   or a cell of them, and a handle SOL(T, X0, P) that returns the closed
%   solution through X0 at the column of times T, one row per time. G is
%   the largest |X - Xc| ./ (1 + |Xc|) over every sample of every
%   trajectory, where X0 is the trajectory's first sample. G is NaN for no
%   trajectory, a nonfinite sample, a size mismatch or a SOL of the wrong
%   size, so the claim that reads it fails.
trs = figproof.internal.trajCell(traj);
g = NaN;
if isempty(trs)
    return
end
worst = 0;
for k = 1:numel(trs)
    tr = trs{k};
    T = tr.T(:);
    X = tr.X;
    if isempty(T) || size(X, 1) ~= numel(T)
        return
    end
    Xc = sol(T, X(1, :).', tr.P(:));
    if ~isequal(size(Xc), size(X)) || ~all(isfinite(Xc), "all") || ~all(isfinite(X), "all")
        return
    end
    worst = max(worst, max(abs(X - Xc)./(1 + abs(Xc)), [], "all"));
end
g = worst;
end
