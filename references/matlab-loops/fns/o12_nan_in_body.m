function d = o12_nan_in_body(t, y, p)
% A NaN reaches an if inside the loop.
x = y(1); k = 0;
while k < 5
    g = x/y(2);
    if g
        x = x - 1;
    else
        x = x + 1;
    end
    k = k + 1;
end
d = [x; k];
end
