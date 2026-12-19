function d = o26_for_descending(t, y, p)
% Descending range with a state dependent start.
acc = 1;
for k = round(abs(y(1))) + 2:-1:1
    acc = acc*0.5 + k;
end
d = [acc; -y(2)];
end
