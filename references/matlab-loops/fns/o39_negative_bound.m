function d = o39_negative_bound(t, y, p)
% The bound is negative for half of the states: zero trips.
acc = 0; k = 0;
for k = 1:floor(y(1))
    acc = acc + k;
end
d = [acc; k];
end
