function d = o09_never_runs(t, y, p)
% The loop condition is false for every state in the sampled range.
x = y(1);
while x > 1e6
    x = x/2;
end
d = [x; -y(2)];
end
