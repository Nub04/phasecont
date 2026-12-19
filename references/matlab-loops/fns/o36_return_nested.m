function d = o36_return_nested(t, y, p)
% return from the inner of two loops.
for i = 1:round(abs(y(1))) + 1
    for j = 1:5
        if i*j > 6 + abs(y(2))
            d = [i; j];
            return
        end
    end
end
d = [0; 0];
end
