function [t, x, cut] = sectionPoints(m, p, T, X, section)
%SECTIONPOINTS The points of a Poincare section of one run. Internal.
%   [t, x] = phasecont.internal.sectionPoints(M, P, T, X, SECTION) takes the
%   rows T and X of a run of the model M with the parameters P. SECTION has
%   the fields Variable (the index of a variable), Value and Direction (bit 1
%   counts crossings on which the variable grows with t, bit 2 those on which
%   it falls), or the field Period, with which the points are the states at
%   t = 0, Period, 2*Period and so on. t is the times of the points and x has
%   one row per point. With the field Turn (2 pi for a variable drawn as an
%   angle) the variable is cut at Value + k Turn for every whole k. With
%   Period or Turn a run gives at most 100000 points; CUT is true when there
%   were more.
%
%   Between two rows the state is the cubic with the states and right-hand
%   sides of both ends (cubic Hermite interpolation: Wikipedia, "Cubic
%   Hermite spline", interpolation on an arbitrary interval).
cut = false;
most = 100000;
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
    first = ceil((T(1) - slack) / P);
    last = floor((T(end) + slack) / P);
    % A tiny period would make more points than fit in memory.
    cut = last - first >= most;
    t = (first:min(last, first + most - 1)).' * P;
    t = min(max(t, T(1)), T(end));
    if numel(T) < 2 || isempty(t)
        t = zeros(0, 1);
        x = zeros(0, n);
        return
    end
    % The row before each time.
    at = discretize(t, T);
elseif isfield(section, "Turn")
    % The levels Value + k Turn that each step passes, one crossing each.
    c = (X(:, section.Variable) - section.Value) / section.Turn;
    up = floor(c(2:end)) - floor(c(1:end-1));
    down = ceil(c(1:end-1)) - ceil(c(2:end));
    up(~(up > 0) | bitand(section.Direction, 1) == 0) = 0;
    down(~(down > 0) | bitand(section.Direction, 2) == 0) = 0;
    n1 = up + down;
    total = cumsum(n1);
    cut = ~isempty(total) && total(end) > most;
    n1 = max(0, n1 - max(0, total - most));
    at = repelem((1:numel(n1)).', n1);
    nth = (1:numel(at)).' - repelem(cumsum(n1) - n1, n1);
    rising = up(at) > 0;
    k = ceil(c(at)) - nth;
    k(rising) = floor(c(at(rising))) + nth(rising);
    level = section.Value + k * section.Turn;
else
    g = X(:, section.Variable) - section.Value;
    up = bitand(section.Direction, 1) > 0 & g(1:end-1) < 0 & g(2:end) >= 0;
    down = bitand(section.Direction, 2) > 0 & g(1:end-1) > 0 & g(2:end) <= 0;
    at = find(up | down);
    level = repmat(section.Value, numel(at), 1);
end
if isempty(at)
    t = zeros(0, 1);
    x = zeros(0, n);
    return
end
h = T(at + 1) - T(at);
x0 = X(at, :);
x1 = X(at + 1, :);
% Each row once, however many points its step holds.
[rows, ~, where] = unique([at; at + 1]);
f = rates(m, p, T(rows), X(rows, :));
f0 = f(where(1:numel(at)), :);
f1 = f(where(numel(at)+1:end), :);
% A step with an end where the model has no finite value is a straight line.
bare = any(~isfinite(f0) | ~isfinite(f1), 2);
% h(bare, 1), since h(false) of one step is 0-by-0.
f0(bare, :) = (x1(bare, :) - x0(bare, :)) ./ h(bare, 1);
f1(bare, :) = f0(bare, :);
if isfield(section, "Period")
    s = (t - T(at)) ./ h;
else
    % Bisection on each step: the ends lie on both sides of the value.
    k = section.Variable;
    lo = zeros(numel(at), 1);
    hi = ones(numel(at), 1);
    below = x0(:, k) < level;
    for it = 1:53
        s = (lo + hi) / 2;
        u = cubic(s, h, x0(:, k), x1(:, k), f0(:, k), f1(:, k));
        same = (u < level) == below;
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
% The right-hand side at the rows of x, at the times t; NaN where it is not
% finite.
if m.Autonomous
    f = phasecont.internal.rhsGaps(m, x.', p).';
    return
end
f = zeros(size(x));
% One call for each row, since rhs takes one time.
for k = 1:numel(t)
    f(k, :) = phasecont.internal.rhsGaps(m, x(k, :).', p, t(k)).';
end
end
