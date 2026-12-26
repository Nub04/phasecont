function [names, notes] = tableNames(names, taken)
%TABLENAMES Column names of toTable that a table takes and that stay apart.
%   [NAMES, NOTES] = phasecont.internal.tableNames(NAMES, TAKEN) gives each
%   name of NAMES that equals one of TAKEN, an earlier one of NAMES or a
%   name that a table reserves a suffix, and cuts a name that is too long.
%   NOTES says for each changed column what it holds.
%
%   Internal use.
asked = names;
names = matlab.lang.makeUniqueStrings(names, ...
    [taken "Properties" "Row" "Variables" ":"], namelengthmax);
notes = strings(1, 0);
for k = find(names ~= asked)
    notes(end+1) = "Column " + names(k) + " holds " + asked(k) + "."; %#ok<AGROW>
end
end
