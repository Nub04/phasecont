function [x, Jm] = iterateMap(inst, x, p, m)
% ITERATEMAP The M-th iterate of a map instance and its Jacobian.
%   [XM, JM] = figproof.internal.iterateMap(INST, X, P, M) applies INST.f M
%   times from X and returns the product of INST.J along the orbit, by the
%   chain rule DF^m(x0) = DF(x_{m-1}) ... DF(x_1) DF(x_0).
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
for k = 1:m
    Jm = inst.J(x, p)*Jm;
    x = inst.f(x, p);
end
end
