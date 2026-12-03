function g = returnGap(traj)
% RETURNGAP The largest distance of a last sample from its first sample.
%   G = figproof.internal.returnGap(TRAJ) takes one trajectory, an array of
%   them or a cell of them and returns the largest max|X(end, :) - X(1, :)|.
%   After one period of a closed orbit it is zero. An empty input gives NaN.
trs = figproof.internal.trajCell(traj);
g = NaN;
if isempty(trs), return, end
g = max(cellfun(@(tr) max(abs(tr.X(end, :) - tr.X(1, :)), [], "includenan"), trs), [], "includenan");
end
