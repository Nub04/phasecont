function v = specials(br, label, field)
% SPECIALS One row per special point of one label on a branch.
%   V = figproof.internal.specials(BR, LABEL, FIELD) returns, for each
%   point of BR.points(LABEL), one row of V: the free parameters
%   P(BR.FreeIndex) for FIELD "P", the state U for "U", and Data.omega for
%   "omega". The refined point is read, not the grid row next to it. With
%   no such point V is empty, which a claim reports as a failure.
arguments
    br
    label (1,1) string
    field (1,1) string {mustBeMember(field, ["P" "U" "omega"])}
end
pts = br.points(label);
rows = cell(numel(pts), 1);
for k = 1:numel(pts)
    switch field
        case "P"
            rows{k} = reshape(pts(k).P(br.FreeIndex), 1, []);
        case "U"
            rows{k} = reshape(pts(k).U, 1, []);
        case "omega"
            rows{k} = pts(k).Data.omega;
    end
end
v = vertcat(rows{:});
end
