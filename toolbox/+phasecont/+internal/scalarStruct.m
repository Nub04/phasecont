function s = scalarStruct(v, name)
%SCALARSTRUCT Check that the argument NAME holds one struct. Internal.
%   S = phasecont.internal.scalarStruct(V, NAME) returns V. A table, a list
%   of numbers or a struct array raises phasecont:model:badValue. A declared
%   struct type would convert a table to its private fields first.
if ~(isstruct(v) && isscalar(v))
    phasecont.internal.displayError("phasecont:model:badValue", ...
        "%s must be a struct with one field per name, such as struct(k = 1). " + ...
        "For a table use phasecont.Model.fromTable.", name);
end
s = v;
end
