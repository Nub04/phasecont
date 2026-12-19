function d = o15_collatz(t, y, p)
% Collatz steps with floor instead of mod. Carried: n, steps.
n = floor(abs(y(1))*10) + 1; steps = 0;
while n > 1
    if n - 2*floor(n/2) == 0
        n = n/2;
    else
        n = 3*n + 1;
    end
    steps = steps + 1;
end
d = [steps; -y(2)];
end
