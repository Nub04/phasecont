function k = homRows(hom, v)
% HOMROWS Rows of a HOM curve that the manifold-splitting oracle can check.
%   K = figproof.internal.homRows(HOM, V) returns, as a column, row 1 and
%   the last row whose mu is at least V.bracket(1) + 1e-4. The bracket in
%   V holds a sign change of splitDistance only for rows whose mu is inside
%   it, and the margin 1e-4 (the AbsTol of the claim) keeps the oracle root
%   off the bracket edge.
kLast = find(hom.Alpha(:, 1) >= v.bracket(1) + 1e-4, 1, "last");
k = unique([1; kLast]);
end
