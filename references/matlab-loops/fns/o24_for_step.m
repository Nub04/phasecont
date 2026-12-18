function d = o24_for_step(t, y, p)
% for with a step and a state dependent end.
acc = 0;
for k = 1:2:round(abs(y(1)))*2 + 1
    acc = acc + k*y(2);
end
d = [acc; -y(1)];
end
