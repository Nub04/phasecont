function J = cdJacobian(m, u, varargin)
% CDJACOBIAN The Jacobian of m.rhs at U by central differences with step 1e-6.
%   VARARGIN is the parameter argument of m.rhs, left out for a model
%   without parameters. It does not use the engine's symbolic Jacobian, so
%   it is an independent oracle for eigenvalues and for the tie check.
u = u(:);
n = numel(u);
J = zeros(n);
h = 1e-6;
for k = 1:n
    e = zeros(n, 1);
    e(k) = h;
    J(:, k) = (m.rhs(u + e, varargin{:}) - m.rhs(u - e, varargin{:})) / (2*h);
end
end
