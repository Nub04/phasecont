function d = o21_two_loops(t, y, p)
% Two loops one after the other; the second uses the result of the first.
x = abs(y(1)) + 1; n = 0;
while x > 1.1
    x = sqrt(x); n = n + 1;
end
m = 0; s = 0;
while s < x*3
    s = s + 0.25; m = m + 1;
end
d = [x + m*0.01; n - y(2)];
end
