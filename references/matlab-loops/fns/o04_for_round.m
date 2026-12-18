function d = o04_for_round(t, y, p)
% for loop with round(...) trips. Carried: acc.
acc = 0;
for k = 1:round(abs(y(1))*3)
    acc = acc + sin(k*y(2))/k;
end
d = [acc - y(1); -y(2)];
end
