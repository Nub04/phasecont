function d = o02_bisect(t, y, p)
% Bisection for s^3 + s = c on [-20, 20]. Carried: lo, hi.
c = y(1);
lo = -20; hi = 20;
while hi - lo > 1e-10
    mid = (lo + hi)/2;
    if mid^3 + mid - c > 0
        hi = mid;
    else
        lo = mid;
    end
end
d = [(lo + hi)/2 - y(1); -y(2)];
end
