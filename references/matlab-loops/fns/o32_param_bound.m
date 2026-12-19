function d = o32_param_bound(t, y, p)
% The bound is a parameter.
acc = 0;
for k = 1:round(p(1))
    acc = acc + y(1)/k;
end
d = [acc; -y(2)];
end
