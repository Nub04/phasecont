function d = o29_or_condition(t, y, p)
% || in the condition.
x = abs(y(1)); z = abs(y(2)); k = 0;
while (x > 0.5 || z > 0.5) && k < 100
    x = x*0.9; z = z*0.8; k = k + 1;
end
d = [x + z; k];
end
