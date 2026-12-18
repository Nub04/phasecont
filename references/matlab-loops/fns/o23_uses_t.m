function d = o23_uses_t(t, y, p)
% The trip count depends on t. Carried: s, n.
s = 0; n = 0;
while s < abs(t) + 1
    s = s + 0.3 + 0.1*abs(y(1));
    n = n + 1;
end
d = [n - y(1); s - y(2)];
end
