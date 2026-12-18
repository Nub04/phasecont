function d = o01_newton_sqrt(t, y, p)
% Newton iteration for sqrt(a) to a relative tolerance. One carried scalar.
a = 1 + y(1)^2;
x = a;
while abs(x*x - a) > 1e-12*a
    x = (x + a/x)/2;
end
d = [-x*y(1); -y(2)];
end
