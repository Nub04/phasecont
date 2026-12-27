function [t, x] = sectionPoints(m, p, T, X, section)
%SECTIONPOINTS The points of a Poincare section of one run. Internal.
%   [t, x] = phasecont.internal.sectionPoints(M, P, T, X, SECTION) takes the
%   rows T and X of a run of the model M with the parameters P. SECTION has
%   the fields Variable (the index of a variable), Value and Direction (bit 1
%   counts crossings on which the variable grows with t, bit 2 those on which
%   it falls), or the field Period, with which the points are the states at
%   t = 0, Period, 2*Period and so on. t is the times of the points and x has
%   one row per point.
%
%   Between two rows the state is the cubic with the states and right-hand
%   sides of both ends (cubic Hermite interpolation: Wikipedia, "Cubic
%   Hermite spline", interpolation on an arbitrary interval).
T = T(:);
if numel(T) > 1 && T(end) < T(1)
    T = flipud(T);
    X = flipud(X);
end
n = size(X, 2);
if isfield(section, "Period")
    % The multiples of the period inside the run; rounding can put the last
    % one a few ulps past the last time.
    P = section.Period;
    slack = 8 * eps(max(abs(T([1 end]))));
    t = (ceil((T(1) - slack) / P):floor((T(end) + slack) / P)).' * P;
    t = min(max(t, T(1)), T(end));
    if numel(T) < 2 || isempty(t)
        t = zeros(0, 1);
        x = zeros(0, n);
        return
    end
    % The row before each time.
    at = discretize(t, T);
else
    g = X(:, section.Variable) - section.Value;
    up = bitand(section.Direction, 1) > 0 & g(1:end-1) < 0 & g(2:end) >= 0;
    down = bitand(section.Direction, 2) > 0 & g(1:end-1) > 0 & g(2:end) <= 0;
    at = find(up | down);
end
if isempty(at)
    t = zeros(0, 1);
    x = zeros(0, n);
    return
end
h = T(at + 1) - T(at);
x0 = X(at, :);
x1 = X(at + 1, :);
f0 = rates(m, p, T(at), x0);
f1 = rates(m, p, T(at + 1), x1);
if isfield(section, "Period")
    s = (t - T(at)) ./ h;
else
    % Bisection on each step: the ends lie on both sides of the value.
    k = section.Variable;
    lo = zeros(numel(at), 1);
    hi = ones(numel(at), 1);
    below = x0(:, k) < section.Value;
    for it = 1:53
        s = (lo + hi) / 2;
        u = cubic(s, h, x0(:, k), x1(:, k), f0(:, k), f1(:, k));
        same = (u < section.Value) == below;
        lo(same) = s(same);
        hi(~same) = s(~same);
    end
    s = (lo + hi) / 2;
    t = T(at) + s .* h;
end
x = cubic(s, h, x0, x1, f0, f1);
end

function u = cubic(s, h, x0, x1, f0, f1)
% The cubic Hermite interpolant at the fraction S of each step of length H.
u = (2*s.^3 - 3*s.^2 + 1) .* x0 + (s.^3 - 2*s.^2 + s) .* h .* f0 ...
    + (-2*s.^3 + 3*s.^2) .* x1 + (s.^3 - s.^2) .* h .* f1;
end

function f = rates(m, p, t, x)
% The right-hand side at the rows of x, at the times t.
n = size(x, 2);
if m.Autonomous
    f = reshape(m.rhs(x.', p), n, []).';
    return
end
f = zeros(size(x));
% One call for each row, since rhs takes one time.
for k = 1:numel(t)
    f(k, :) = reshape(m.rhs(x(k, :).', p, t(k)), 1, []);
end
end
