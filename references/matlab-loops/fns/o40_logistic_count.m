function d = o40_logistic_count(t, y, p)
% Logistic map iterated until it leaves a band. Carried: x, n.
x = 0.1 + 0.8*abs(sin(y(1))); n = 0;
while x > 0.05 && x < 0.95 && n < 200
    x = 3.7*x*(1 - x);
    n = n + 1;
end
d = [x; n - y(2)];
end
