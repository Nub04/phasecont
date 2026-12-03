function c = linearPointClaims(A, group)
% LINEARPOINTCLAIMS Claims on the Point at the origin of x' = A x.
%   C = figproof.internal.linearPointClaims(A, GROUP) returns "parameters"
%   (P equals [a; b; c; d]), "f = 0 [tol f]", "eigenvalues [tol eig]"
%   (against tau/2 +- sqrt(tau^2/4 - Delta)), "T and D [tol test]", "type"
%   (against linearKind) and, for a stable or unstable type, "stability".
%   A center has no stability claim, since classify leaves Stable empty.
%   These claims replace linearType on a center or a star, where
%   linearType skips the only point and fails.
import figproof.internal.claim
t = figproof.internal.tol();
tau = A(1,1) + A(2,2);
D = A(1,1)*A(2,2) - A(1,2)*A(2,1);
kind = figproof.internal.linearKind(A);
lam = tau/2 + [1; -1]*sqrt(complex(tau^2/4 - D));
c = [ ...
    claim("parameters", group, @(o) o.P(:), reshape(A.', [], 1)), ...
    claim("f = 0 [tol f]", group, @(o) max(abs(A*o.U(:))), t.f, Kind = "bound"), ...
    claim("eigenvalues [tol eig]", group, ...
        @(o) figproof.internal.eigGap(o.Eigenvalues, lam), t.eig, Kind = "bound"), ...
    claim("T and D [tol test]", group, @(o) tdGap(o, tau, D), t.test, Kind = "bound"), ...
    claim("type", group, @(o) string(o.classify().Type), kind)];
if startsWith(kind, "stable")
    c(end + 1) = claim("stability", group, @(o) logical(o.classify().Stable), true);
elseif startsWith(kind, "unstable")
    c(end + 1) = claim("stability", group, @(o) logical(o.classify().Stable), false);
end
end

function g = tdGap(pt, tau, D)
% The larger of |T - tau| and |D - Delta| from classify.
s = pt.classify();
g = max(abs([s.T - tau, s.D - D]), [], "includenan");
end
