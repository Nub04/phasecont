function [key, value] = totalOption(o)
%TOTALOPTION The @ option of the struct O that gives total, and its value.
%   [KEY, VALUE] = phasecont.internal.totalOption(O) returns "" for both
%   when no option does. XPPAUT reads every name that starts with total as
%   total, and the last one wins.
key = "";
value = "";
names = fieldnames(o);
at = find(startsWith(names, "total"), 1, "last");
if ~isempty(at)
    key = string(names{at});
    value = o.(names{at});
end
end
