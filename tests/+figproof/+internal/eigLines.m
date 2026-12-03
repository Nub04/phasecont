function V = eigLines(A)
% EIGLINES Unit eigenvectors of a real 2-by-2 matrix with real eigenvalues.
%   V = figproof.internal.eigLines(A) returns one row per eigenvalue, in
%   the order of eig(A). For an eigenvalue lam, (A - lam I) v = 0 gives
%   v = [b, lam - a] when b ~= 0 and v = [lam - d, c] when c ~= 0. When
%   b = c = 0 the eigenvectors are the axes: [1 0] when lam is nearer a,
%   else [0 1].
a = A(1,1); b = A(1,2); c = A(2,1); d = A(2,2);
lam = eig(A);
V = zeros(2, 2);
for k = 1:2
    if b ~= 0
        v = [b, lam(k) - a];
    elseif c ~= 0
        v = [lam(k) - d, c];
    elseif abs(lam(k) - a) <= abs(lam(k) - d)
        v = [1 0];
    else
        v = [0 1];
    end
    V(k, :) = v/norm(v);
end
end
