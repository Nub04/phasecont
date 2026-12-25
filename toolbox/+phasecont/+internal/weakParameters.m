function [weak, ratio] = weakParameters(J)
% WEAKPARAMETERS Which parameters of a fit the data cannot tell apart.
%
%   WEAK = phasecont.internal.weakParameters(J) takes the Jacobian of a fit,
%   one column per fitted parameter, and returns a logical column, true for
%   the parameters that only act together: the columns are scaled to length
%   1, and a singular value below 1e-6 of the largest marks a combination
%   that the residual does not depend on. A parameter is in it when its
%   weight is at least a tenth of the largest one. All false when J is
%   empty, has one column, a zero column or a value that is not finite.
%
%   [WEAK, RATIO] = ... also returns the smallest singular value over the
%   largest, NaN in those cases.
%
%   Internal use.

nf = size(J, 2);
weak = false(nf, 1);
ratio = NaN;
if nf < 2 || isempty(J) || ~all(isfinite(J), "all") || any(vecnorm(J) == 0)
    return
end
A = J ./ vecnorm(J);
if size(A, 1) >= nf
    % The thin form. The full one builds a square matrix with one row per data
    % value, which long data do not fit in memory.
    [~, s, V] = svd(A, "econ", "vector");
else
    % Fewer rows than columns leave directions with no singular value.
    [~, s, V] = svd(A, "vector");
    s(end+1:nf, 1) = 0;
end
ratio = s(end) / s(1);
for k = find(s < 1e-6 * s(1)).'
    weak = weak | abs(V(:, k)) >= 0.1 * max(abs(V(:, k)));
end
end
