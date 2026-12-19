function d = o17_halving(t, y, p)
% The halving loop of the design. One carried scalar plus a counter.
z = abs(y(1)) + 1; k = 0;
while z > 1.5
    z = z/2;
    k = k + 1;
end
d = [z; k];
end
