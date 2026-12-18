function d = o08_early_return(t, y, p)
% return from inside a while loop on a state condition.
x = abs(y(1)) + 1;
n = 0;
while n < 60
    x = x*0.9 + 0.05;
    n = n + 1;
    if x < 0.3
        d = [x; n];
        return
    end
end
d = [-x; -n];
end
