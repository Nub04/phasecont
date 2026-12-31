function s = numberOption(key, value, name, isCount)
%NUMBEROPTION One "key":value entry of an options object.
%   S = phasecont.internal.numberOption(KEY, VALUE, NAME) returns the entry,
%   or "" when VALUE is empty. VALUE must be a positive finite number; NAME
%   is what the error text calls it. With a fourth argument ISCOUNT true it
%   must also be an integer below 2^64.
if nargin < 4
    isCount = false;
end
s = "";
if isempty(value)
    return
end
if ~(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) ...
        && value > 0)
    error("phasecont:model:badOption", ...
        "%s must be a positive finite number.", name);
end
if isCount && value ~= round(value)
    hint = "";
    if name == "MaxSteps"
        hint = " MaxSteps is the number of steps; Hmax is the longest step.";
    end
    error("phasecont:model:badOption", "%s must be an integer.%s", name, hint);
end
% The engine counts in 64 bits.
if isCount && value >= 2^64
    error("phasecont:model:badOption", "%s must be at most 1.8e19.", name);
end
s = """" + key + """:" + phasecont.internal.num2json(double(value));
end
