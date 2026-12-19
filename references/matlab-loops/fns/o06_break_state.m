function d = o06_break_state(t, y, p)
% break on a state condition. Carried: acc, last.
acc = 0; last = 0;
for k = 1:100
    if acc > y(1)
        break
    end
    acc = acc + k*0.1;
    last = k;
end
d = [acc - y(1); last - y(2)];
end
