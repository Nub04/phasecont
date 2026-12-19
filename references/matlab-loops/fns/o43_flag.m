function d = o43_flag(t, y, p)
% A logical flag carried through the loop.
done = false; x = y(1); n = 0;
while ~done
    x = x*0.5 + 0.3;
    n = n + 1;
    done = abs(x - 0.6) < 1e-5;
end
d = [x; n];
end
