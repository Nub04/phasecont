function trs = trajCell(traj)
% TRAJCELL A trajectory, an array or a cell of them, as a 1-by-m cell.
if iscell(traj)
    trs = reshape(traj, 1, []);
else
    trs = arrayfun(@(s) s, reshape(traj, 1, []), UniformOutput = false);
end
end
