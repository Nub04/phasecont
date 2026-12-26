function items = namedValues(names, values)
%NAMEDVALUES The strings "x = 1" for names and values, for a display.
%   ITEMS = phasecont.internal.namedValues(NAMES, VALUES) takes one name per
%   value; with another number of names the items are numbered. NaN reads
%   "not given". Only the first 9 values are written.
%
%   Internal use.
values = reshape(values, 1, []);
n = numel(values);
if numel(names) ~= n
    names = "u" + (1:n);
end
items = strings(1, n);
for k = 1:min(n, 9)
    text = sprintf("%.6g", values(k));
    if isnan(values(k))
        text = "not given";
    end
    items(k) = names(k) + " = " + text;
end
end
