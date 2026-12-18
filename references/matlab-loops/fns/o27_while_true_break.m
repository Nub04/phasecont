function d = o27_while_true_break(t, y, p)
% while true with a break on a state condition.
x = y(1); n = 0;
while true
    x = x*0.7 + 0.1;
    n = n + 1;
    if abs(x - 1/3) < 1e-6
        break
    end
end
d = [x; n];
end
