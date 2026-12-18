function d = o22_nested_call(t, y, p)
% The loop calls a function that has a loop of its own.
acc = 0; k = 0;
while acc < 5 + abs(y(1))
    acc = acc + inner(k + 1);
    k = k + 1;
end
d = [acc; k - y(2)];
end

function r = inner(n)
r = 0; j = 1;
while j <= n && j < 4
    r = r + 1/j;
    j = j + 1;
end
end
