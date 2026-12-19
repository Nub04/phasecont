function d = o20_vector_carry(t, y, p)
% A vector (length 2) carried through a while loop.
v = [y(1) + 1, y(2)];
n = 0;
while v(1)^2 + v(2)^2 < 9 && n < 200
    v = [v(1) - 0.1*v(2), v(2) + 0.1*v(1)]*1.05;
    n = n + 1;
end
d = [v(1); v(2) - n*1e-2];
end
