function args = toleranceMore(args, strict)
%TOLERANCEMORE Write the tolerances of a More box as Rtol and Atol.
%   ARGS = phasecont.internal.toleranceMore(ARGS) takes the Name, Value
%   cell of an options box of Studio and renames every beginning of Rtol or
%   RelTol to "Rtol", and of Atol or AbsTol to "Atol", any case, as the
%   functions take them. The panels look for Rtol and Atol, and a box of the
%   panel gives way to them. ARGS = toleranceMore(ARGS, true) refuses a text
%   that holds both spellings of one tolerance.
%
%   Internal use.
if nargin < 2
    strict = false;
end
pairs = ["Rtol" "RelTol"; "Atol" "AbsTol"];
typed = strings(2, 2);
for k = 1:2:numel(args)
    name = string(args{k});
    for t = 1:2
        % "R" and "A" fit both spellings and name neither.
        fits = startsWith(pairs(t, :), name, IgnoreCase = true);
        if ~any(fits)
            continue
        end
        if nnz(fits) == 1
            typed(t, fits) = name;
        end
        args{k} = char(pairs(t, 1));
    end
end
both = find(all(typed ~= "", 2), 1);
if strict && ~isempty(both)
    error("phasecont:app:badOption", ...
        "%s and %s are both names of the same tolerance. Give only one of them.", ...
        typed(both, 1), typed(both, 2));
end
end
