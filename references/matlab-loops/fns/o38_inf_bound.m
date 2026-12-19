function d = o38_inf_bound(t, y, p)
% The bound is a ratio that is Inf for y2 = 0.
acc = 0;
for k = 1:abs(y(1)/y(2))
    acc = acc + 1/k;
end
d = [acc; -y(2)];
end
