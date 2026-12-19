function d = o33_dynamic_power(t, y, p)
% Power with the loop index in the exponent, bound from a parameter.
acc = 0;
for k = 1:round(abs(p(1)))
    acc = acc + (y(1)*0.3)^k/k;
end
d = [acc; -y(2)];
end
