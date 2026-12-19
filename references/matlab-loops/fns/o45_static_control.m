function d = o45_static_control(t, y, p)
% Control: a loop whose bounds are known at translation time (unrolled by 1.0.1).
acc = 0;
for k = 1:6
    acc = acc + y(1)*k;
end
n = 0;
while n < 3
    n = n + 1; acc = acc + n;
end
d = [acc; -y(2)];
end
