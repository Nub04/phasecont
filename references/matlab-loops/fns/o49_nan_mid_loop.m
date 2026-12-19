function d = o49_nan_mid_loop(t, y, p)
% A NaN is produced inside the loop (0/0) and reaches the condition.
x = y(1); k = 0;
while x
    x = (x - 1)/(x - 1)*0 + (x - 1);
    k = k + 1;
    if k > 40
        break
    end
end
d = [x; k];
end
