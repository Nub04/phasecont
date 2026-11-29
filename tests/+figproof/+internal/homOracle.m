function mu = homOracle(hom, v)
% HOMORACLE The homoclinic mu at the rows homRows picks, from the manifolds.
%   MU = figproof.internal.homOracle(HOM, V) returns a column with one entry
%   per row k of homRows(HOM, V): the root in V.bracket of
%   splitDistance(mu, c), c = HOM.Alpha(k, 2), found by fzero. It prints
%   one strogatz-err line per row.
k = figproof.internal.homRows(hom, v);
bracket = reshape(v.bracket, 1, []);
mu = zeros(numel(k), 1);
for j = 1:numel(k)
    c = hom.Alpha(k(j), 2);
    mu(j) = fzero(@(m) figproof.internal.splitDistance(m, c), bracket);
    fprintf("strogatz-err 8.4.3 c %.6g mu %.10g oracle %.10g\n", ...
        c, hom.Alpha(k(j), 1), mu(j));
end
end
