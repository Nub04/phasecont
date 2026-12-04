function g = eigGap(a, b)
% EIGGAP Distance between two eigenvalue lists up to order.
%   G = figproof.internal.eigGap(A, B) is the minimum over the orderings of
%   A of the largest |A(perm) - B|. Different lengths or an empty list give
%   Inf; a NaN gives NaN, which bound fails. Used for n <= 3.
a = a(:); b = b(:);
if numel(a) ~= numel(b) || isempty(a)
    g = Inf; return
end
P = perms(1:numel(a));
g = min(max(abs(a(P) - b.'), [], 2, "includenan"), [], 1, "includenan");
end
