function d = o05_nested(t, y, p)
% Two nested loops, both with state dependent bounds. Carried: acc.
acc = 0;
for i = 1:floor(abs(y(1))) + 1
    for j = 1:i
        acc = acc + j*y(2)/i;
    end
end
d = [acc; -y(1)];
end
