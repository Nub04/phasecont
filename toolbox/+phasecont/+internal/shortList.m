function text = shortList(items)
%SHORTLIST The first items of a list, and how many more there are.
%   TEXT = phasecont.internal.shortList(ITEMS) joins the strings of ITEMS
%   with commas, at most 8 of them and about 70 characters, for the display
%   of an object.
%
%   Internal use.
items = reshape(items, 1, []);
n = numel(items);
keep = min(n, 8);
while keep > 1 && sum(strlength(items(1:keep))) + 2*keep > 70
    keep = keep - 1;
end
text = strjoin(items(1:keep), ", ");
if strlength(text) > 70
    text = extractBefore(text, 68) + "...";
end
if keep < n
    text = text + ", and " + (n - keep) + " more";
end
end
