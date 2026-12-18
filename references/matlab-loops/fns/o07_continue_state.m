function d = o07_continue_state(t, y, p)
% continue on a state condition. Carried: acc, cnt.
acc = 0; cnt = 0;
for k = 1:20
    s = sin(k*y(1));
    if s < 0
        continue
    end
    acc = acc + s;
    cnt = cnt + 1;
end
d = [acc; cnt - y(2)];
end
