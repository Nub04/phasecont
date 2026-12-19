function d = o42_large_trip(t, y, p)
% About 10^4 trips: recursion depth of the translated function.
x = 0; n = 0;
while x < 1e4
    x = x + 1 + 0.5*abs(sin(y(1)));
    n = n + 1;
end
d = [n; -y(2)];
end
