function k = linearKind(A)
% LINEARKIND The T2 type of the origin of x' = A x, with exact comparisons.
%   K = figproof.internal.linearKind(A) returns "zero eigenvalue" when
%   Delta = 0, "saddle" when Delta < 0, "center" when tau = 0, and
%   otherwise "stable " or "unstable " by the sign of tau followed by
%   "node" (tau^2 - 4 Delta > 0), "spiral" (< 0), "star" (= 0 with
%   b = c = 0) or "degenerate node" (= 0 otherwise). These are the type
%   names of Point.classify.
tau = A(1,1) + A(2,2);
D = A(1,1)*A(2,2) - A(1,2)*A(2,1);
disc = tau^2 - 4*D;
if D == 0
    k = "zero eigenvalue";
elseif D < 0
    k = "saddle";
elseif tau == 0
    k = "center";
else
    k = "unstable ";
    if tau < 0, k = "stable "; end
    if disc > 0
        k = k + "node";
    elseif disc < 0
        k = k + "spiral";
    elseif A(1,2) == 0 && A(2,1) == 0
        k = k + "star";
    else
        k = k + "degenerate node";
    end
end
end
