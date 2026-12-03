function X = linearFlow(A, t, x0)
% LINEARFLOW Closed-form solution of x' = A x for a real 2-by-2 matrix A.
%   X = figproof.internal.linearFlow(A, T, X0) returns one row per entry of
%   T, the solution from X0 at time T. With tau = trace(A), Delta = det(A),
%   s = tau^2/4 - Delta and B = A - tau/2 I, B^2 = s I by Cayley-Hamilton,
%   so expm(A t) = e^(tau t/2) (C(t) I + S(t) B) with C = cosh(r t),
%   S = sinh(r t)/r for s = r^2 > 0, C = cos(r t), S = sin(r t)/r for
%   s = -r^2 < 0, and C = 1, S = t for s = 0.
t = t(:); x0 = x0(:);
tau = A(1,1) + A(2,2);
s = tau^2/4 - (A(1,1)*A(2,2) - A(1,2)*A(2,1));
B = A - tau/2*eye(2);
if s > 0
    r = sqrt(s); C = cosh(r*t); S = sinh(r*t)/r;
elseif s < 0
    r = sqrt(-s); C = cos(r*t); S = sin(r*t)/r;
else
    C = ones(size(t)); S = t;
end
X = exp(tau*t/2).*(C*x0.' + S*(B*x0).');
end
