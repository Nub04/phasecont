function d = o25_for_fractional(t, y, p)
% for over a range with a fractional step: the trip count follows MATLAB's rounding rule.
acc = 0; n = 0;
for x = 0:0.1:abs(y(1))
    acc = acc + x;
    n = n + 1;
end
d = [acc; n];
end
