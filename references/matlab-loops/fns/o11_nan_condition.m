function d = o11_nan_condition(t, y, p)
% The condition is a number, NaN for y1 = y2 = 0 (MATLAB raises an error), Inf for y2 = 0 only.
r = y(1)/y(2);
while r
    r = fix(r/2);
end
d = [r; -y(2)];
end
