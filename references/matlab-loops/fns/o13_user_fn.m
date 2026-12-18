function d = o13_user_fn(t, y, p)
% The loop calls a local function in its condition and in its body.
x = abs(y(1)) + 2;
while resid(x, y(2)) > 1e-10
    x = step(x, y(2));
end
d = [x; -y(2)];
end

function r = resid(x, c)
r = abs(x*x - c*c - 2);
end

function x = step(x, c)
x = x - (x*x - c*c - 2)/(2*x);
end
