function [x, Jm, S] = iterateMap(inst, x, p, m)
% ITERATEMAP The M-th iterate of a map instance and its Jacobian.
%   [XM, JM] = figproof.internal.iterateMap(INST, X, P, M) applies INST.f M
%   times from X and returns the product of INST.J along the orbit, by the
%   chain rule DF^m(x0) = DF(x_{m-1}) ... DF(x_1) DF(x_0).
%   [XM, JM, S] = ... also returns the n-by-M matrix S of the points
%   X_0 ... X_{M-1} where INST.f and INST.J were evaluated.
arguments
    inst (1,1) struct
    x (:,1) double
    p (:,1) double
    m (1,1) double {mustBeInteger, mustBePositive}
end
if ~inst.isMap
    error("figproof:badInstance", "Figure %s is not a map.", inst.figure);
end
Jm = eye(numel(x));
S = zeros(numel(x), m);
for k = 1:m
    S(:, k) = x;
    Jm = inst.J(x, p)*Jm;
    x = inst.f(x, p);
end
end
