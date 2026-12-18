function d = o44_overflow(t, y, p)
% Squaring until the value is huge: Inf in the condition is fine, NaN is not.
x = 1.5 + abs(y(1)); n = 0;
while x < 1e300
    x = x*x; n = n + 1;
end
d = [n; -y(2)];
end
