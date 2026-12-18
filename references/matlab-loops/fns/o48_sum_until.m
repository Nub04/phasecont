function d = o48_sum_until(t, y, p)
% Harmonic-like series until the term is below a state dependent tolerance.
tol = 1e-3*(1 + y(1)^2);
k = 1; s = 0;
while 1/k^2 > tol
    s = s + 1/k^2;
    k = k + 1;
end
d = [s; k - y(2)];
end
