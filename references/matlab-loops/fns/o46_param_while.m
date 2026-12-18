function d = o46_param_while(t, y, p)
% while with a parameter in the threshold.
s = 0; n = 0;
while s < p(1)
    s = s + 0.7; n = n + 1;
end
d = [n - y(1); s - y(2)];
end
