function tf = atRest(t, x, period, D)
%ATREST True when the orbit over its last PERIOD hardly moves: it has come to rest
% at an equilibrium and holds no cycle. D is the size of the orbit. Either
% the last period spans almost nothing, or it spans little and half as much
% as the period before it or less (a damped spiral). continuation names it in
% a message; the Time tab of the plane then gives no period.
tf = false;
last = x(t >= t(end) - period, :);
if size(last, 1) < 3
    return
end
span = norm(max(last, [], 1) - min(last, [], 1));
tf = span <= 1e-6*D;
if ~tf && span <= 1e-2*D
    before = x(t >= t(end) - 2*period & t < t(end) - period, :);
    tf = size(before, 1) >= 3 ...
        && norm(max(before, [], 1) - min(before, [], 1)) >= 2*span;
end
end
