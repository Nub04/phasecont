function d = o37_continue_while(t, y, p)
% continue inside a while loop.
k = 0; acc = 0;
while k < 15
    k = k + 1;
    if cos(k*y(1)) > 0.5
        continue
    end
    acc = acc + cos(k*y(1));
end
d = [acc; k];
end
