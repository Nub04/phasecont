function d = o14_fixed_point(t, y, p)
% x = cos(x) iterated until the change is small. Carried: x, dx, n.
x = y(1); dx = 1; n = 0;
while abs(dx) > 1e-12 && n < 1000
    xn = cos(x);
    dx = xn - x;
    x = xn;
    n = n + 1;
end
d = [x - y(1); n*1e-3 - y(2)];
end
