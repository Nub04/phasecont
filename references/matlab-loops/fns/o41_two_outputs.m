function d = o41_two_outputs(t, y, p)
% Both outputs read variables of the same loop.
a = 1; b = 0; k = 0;
while a < 50 + 10*abs(y(1))
    b = b + a; a = a*1.5; k = k + 1;
end
d = [a - y(2); b + k];
end
