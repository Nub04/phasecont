function d = o50_linspace_free(t, y, p)
% Accumulate over a dynamic range and read the index after the loop.
acc = 0;
for k = 1:round(abs(y(1)))
    acc = acc + k^2;
end
d = [acc; k];
end
