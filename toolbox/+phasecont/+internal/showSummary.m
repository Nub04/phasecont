function showSummary(head, rows, class_)
%SHOWSUMMARY Print the short display of an object.
%   phasecont.internal.showSummary(HEAD, ROWS, CLASS) prints HEAD, one line
%   per row of ROWS (a label and its value) and where the properties are
%   listed. Text from a model or a file cannot make a link.
%
%   Internal use.
lines = "  " + head;
for k = 1:size(rows, 1)
    lines(end+1) = "    " + pad(rows(k, 1), 12) + " " + rows(k, 2); %#ok<AGROW>
end
lines(end+1) = "    (properties(" + class_ + ") lists all properties)";
lines = regexprep(lines, "[\r\n]+", " ");
fprintf("%s\n\n", phasecont.internal.displayText(strjoin(lines, newline)));
end
