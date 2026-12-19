function d = o30_do_while(t, y, p)
% do-while pattern: the body runs once before the test.
x = abs(y(1)) + 5;
while true
    x = x/3;
    if x < 1
        break
    end
end
d = [x; -y(2)];
end
