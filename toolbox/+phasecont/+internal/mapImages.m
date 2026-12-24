function V = mapImages(br)
%MAPIMAGES The other points of the cycles of a branch of fixed points of F^K.
%   V = phasecont.internal.mapImages(BR) applies the map of BR.Model once,
%   twice, up to BR.Iterate - 1 times to every row of BR.U and to every
%   special point. V has one struct per image with the fields U, rows by
%   states, and Special, special points by states. V is empty when BR is no
%   such branch, has no model, or would need more than 1e5 evaluations.
%
%   Internal use.

V = struct("U", {}, "Special", {});
if br.Type ~= "EP" || br.Iterate <= 1 || isempty(br.Model) ...
        || ~isvalid(br.Model) || ~br.Model.IsMap
    return
end
points = [br.U; reshape([br.Specials.U], size(br.U, 2), []).'];
free = [br.Alpha; arrayfun(@(s) s.P(br.FreeIndex), br.Specials(:))];
if numel(free) * (br.Iterate - 1) > 1e5
    return
end
p = br.P;
nrows = size(br.U, 1);
for j = 1:br.Iterate - 1
    for i = 1:numel(free)
        p(br.FreeIndex) = free(i);
        points(i, :) = br.Model.rhs(points(i, :).', p, 0).';
    end
    V(j) = struct("U", points(1:nrows, :), "Special", points(nrows+1:end, :));
end
end
