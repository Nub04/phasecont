function d = o16_euclid(t, y, p)
% Euclid's algorithm on integers built from the state. Carried: a, b, tmp.
a = floor(abs(y(1))*10) + 1; b = floor(abs(y(2))*10) + 1;
while b > 0
    tmp = b;
    b = a - b*floor(a/b);
    a = tmp;
end
d = [a; -y(1)];
end
