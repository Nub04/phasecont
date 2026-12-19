function d = o19_carry10(t, y, p)
% Ten carried scalars (more than the nine formals of one .ode function).
a1 = 0; a2 = 1; a3 = 2; a4 = 3; a5 = 4; a6 = 5; a7 = 6; a8 = 7; a9 = 0; a10 = 1;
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
    a10 = a10*1.01;
end
d = [a1 + a4 + a6 + a8 + a10; a2 + a3 + a5 + a7 - y(2)];
end
