function d = o18_carry9(t, y, p)
% Nine carried scalars (the most the emitter allows as formals).
a1 = 0; a2 = 1; a3 = 2; a4 = 3; a5 = 4; a6 = 5; a7 = 6; a8 = 7; a9 = 0;
while a9 < abs(y(1)) + 1
    a1 = a1 + a2*0.1;
    a2 = a2 - a1*0.1;
    a3 = a3 + 0.01;
    a4 = a4 + a3*0.001;
    a5 = a5*0.99;
    a6 = a6 + a5*0.01;
    a7 = a7 + 0.02;
    a8 = a8 - a7*0.001;
    a9 = a9 + 1;
end
d = [a1 + a4 + a6 + a8; a2 + a3 + a5 + a7 - y(2)];
end
