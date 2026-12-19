function d = o03_series_exp(t, y, p)
% exp(y1) by its series, summed until the term is small. Carried: s, term, k.
s = 1; term = 1; k = 0;
while abs(term) > 1e-14
    k = k + 1;
    term = term*y(1)/k;
    s = s + term;
end
d = [s - y(1); k*0.01 - y(2)];
end
