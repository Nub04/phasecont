function d = o34_agm(t, y, p)
% Arithmetic-geometric mean until the two agree. Carried: a, b, n.
a = abs(y(1)) + 1; b = abs(y(2)) + 0.5; n = 0;
while abs(a - b) > 1e-14*a && n < 100
    an = (a + b)/2; bn = sqrt(a*b);
    a = an; b = bn; n = n + 1;
end
d = [a; n];
end
