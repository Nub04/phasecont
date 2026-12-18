function d = o31_if_chain_in_loop(t, y, p)
% if / elseif / else on the state inside the loop.
x = y(1); k = 0;
while k < 12
    if x > 1
        x = x - 0.7;
    elseif x < -1
        x = x + 0.9;
    else
        x = x*1.3 + 0.05;
    end
    k = k + 1;
end
d = [x; k];
end
