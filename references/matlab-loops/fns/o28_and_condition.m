function d = o28_and_condition(t, y, p)
% Short-circuit && in the condition.
x = abs(y(1)) + 1; k = 0;
while k < 20 && x > 0.1
    x = x*0.8; k = k + 1;
end
d = [x; k];
end
