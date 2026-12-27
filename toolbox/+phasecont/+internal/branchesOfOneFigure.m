function [in, out] = branchesOfOneFigure(list, anchor)
%BRANCHESOFONEFIGURE The branches that go into one figure with one of them.
%   [IN, OUT] = phasecont.internal.branchesOfOneFigure(LIST, ANCHOR) splits
%   the numbers of the branches LIST into IN, those of the kind and the free
%   parameters of branch ANCHOR (ANCHOR itself included), and OUT, the rest.

a = list{anchor};
curve = ~any(a.Type == ["EP" "LC"]);
same = cellfun(@(b) curve == ~any(b.Type == ["EP" "LC"]) ...
    && isequal(sort(b.Free(:)), sort(a.Free(:))) && ~isempty(b.Alpha), list);
same(anchor) = true;
in = reshape(find(same), 1, []);
out = reshape(find(~same), 1, []);
end
