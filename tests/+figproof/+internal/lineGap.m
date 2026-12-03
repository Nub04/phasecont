function g = lineGap(U, V)
% LINEGAP Distance between two pairs of line directions up to sign and order.
%   G = figproof.internal.lineGap(U, V) takes two 2-by-2 matrices with one
%   direction per row and returns the smallest, over the two orders of the
%   rows of U, of the largest row distance, where each row distance is
%   min(norm(u - v), norm(u + v)). Any other size gives Inf. U is not
%   normalized, so a direction of the wrong length is caught.
if ~isequal(size(U), [2 2]) || ~isequal(size(V), [2 2])
    g = Inf; return
end
d = @(u, v) min(norm(u - v), norm(u + v));
g = min(max(d(U(1,:), V(1,:)), d(U(2,:), V(2,:))), ...
    max(d(U(1,:), V(2,:)), d(U(2,:), V(1,:))));
end
