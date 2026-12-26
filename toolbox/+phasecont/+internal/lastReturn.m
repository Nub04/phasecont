function [ic, tc, r] = lastReturn(m, t, x, p)
%LASTRETURN The latest close return of an orbit to its last point. Internal.
% continuation starts an LC run with it, and the Time tab of the plane reads
% the period of a run with it.
% The latest close return of the orbit (t, x) to its last point xe. A
% crossing is an interval [t(i), t(i+1)], i+1 < k, where g = (x - xe)*fe
% goes from below 0 to at least 0, with fe = f(xe): the orbit passes the
% plane through xe normal to fe in the direction it has at the end. The
% crossing times come from bisection on the pchip interpolant. Of the
% crossings within max(2*dmin, 1e-3*D) of xe, where dmin is the closest
% and D the largest distance of a row from xe, the latest is taken, so a
% settled orbit gives one period and not a multiple of it. R has the
% fields Period, Time, Distance and Size (D) of the pick, Shorter, the
% latest crossing after the pick (a shorter period that was rejected), and
% Closest, the crossing at dmin when it is not the pick, as structs with
% Period and Distance, or [] when there is none. Floor is true when only
% 1e-3*D, not 2*dmin, admitted the pick.
k = numel(t);
xe = x(k, :);
fe = m.rhs(xe.', p).';
if ~all(isfinite(fe)) || ~any(fe)
    error("phasecont:model:badStart", ...
        "f is zero or not finite at the last point of the orbit, so it " + ...
        "does not end on a cycle. Pass Period or simulate from another state.");
end
% Blocks of rows keep the temporaries small for a long orbit.
block = 16384;
g = zeros(k, 1);
D = 0;
for a = 1:block:k
    b = min(k, a + block - 1);
    dx = x(a:b, :) - xe;
    g(a:b) = dx*fe.';
    D = max(D, sqrt(max(sum(dx.^2, 2))));
end
cand = find(g(1:k-2) < 0 & g(2:k-1) >= 0);
if isempty(cand)
    error("phasecont:model:badStart", ...
        "The orbit never comes back to the plane through its last point. " + ...
        "Simulate longer, or pass Period.");
end
nc = numel(cand);
tcs = zeros(nc, 1);
ds = zeros(nc, 1);
j = 1;
while j <= nc
    % The crossings whose rows fit in one block share one pchip, built on
    % one row past each end. A pchip slope at an interior node depends only
    % on its two neighbors, so this equals the pchip of the whole orbit.
    last = find(cand <= cand(j) + block, 1, "last");
    sel = j:last;
    a = max(1, cand(j) - 1);
    b = min(k, cand(last) + 2);
    pp = pchip(t(a:b), x(a:b, :).');
    lo = t(cand(sel)).';
    hi = t(cand(sel) + 1).';
    for it = 1:60
        mid = (lo + hi)/2;
        up = fe*(ppval(pp, mid) - xe.') >= 0;
        hi(up) = mid(up);
        lo(~up) = mid(~up);
    end
    tcs(sel) = hi;
    ds(sel) = sqrt(sum((ppval(pp, hi) - xe.').^2, 1));
    j = last + 1;
end
[dmin, imin] = min(ds);
pick = find(ds <= max(2*dmin, 1e-3*D), 1, "last");
ic = cand(pick);
tc = tcs(pick);
r = struct("Period", t(k) - tc, "Time", tc, "Distance", ds(pick), ...
    "Size", D, "Shorter", [], "Closest", [], "Floor", ds(pick) > 2*dmin);
if pick < nc
    r.Shorter = struct("Period", t(k) - tcs(nc), "Distance", ds(nc));
end
if imin ~= pick
    r.Closest = struct("Period", t(k) - tcs(imin), "Distance", dmin);
end
end
