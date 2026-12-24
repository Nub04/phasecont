function init = initVector(v)
%INITVECTOR The Init of a MATLAB function model as numbers. Internal.
%   INIT = phasecont.internal.initVector(V) converts V with double. Text
%   given as char raises phasecont:model:badValue: double would read its
%   character codes, so Init = '12' would be two states. A string such as
%   "12" holds one number and keeps working.
if ischar(v) || iscellstr(v) %#ok<ISCLSTR>
    phasecont.internal.displayError("phasecont:model:badValue", ...
        "Init must be numbers, not text. Write it without quotes, as in " + ...
        "Init = 12 or Init = [1 2].");
end
try
    init = double(v);
catch
    phasecont.internal.displayError("phasecont:model:badValue", ...
        "Init must hold finite real numbers, one per state, as in Init = [1 2].");
end
end
