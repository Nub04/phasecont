function d = o35_newton_cubic(t, y, p)
% Newton for x^3 - y1*x - y2 = 0 from x = 2 with an iteration cap and break.
x = 2;
for it = 1:50
    f = x^3 - y(1)*x - y(2);
    if abs(f) < 1e-12
        break
    end
    x = x - f/(3*x^2 - y(1));
end
d = [x; it];
end
