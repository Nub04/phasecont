function d = o10_never_ends(t, y, p)
% Ends only when the growth factor p(1) is positive. Carried: x.
x = abs(y(1)) + 1;
while x < 100
    x = x*(1 + p(1));
end
d = [x; -y(2)];
end
