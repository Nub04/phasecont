function d = o47_two_params(t, y, p)
% Two parameters: rate and tolerance.
x = abs(y(1)) + 1; n = 0;
while x > p(2) && n < 500
    x = x*p(1); n = n + 1;
end
d = [x; n - y(2)];
end
