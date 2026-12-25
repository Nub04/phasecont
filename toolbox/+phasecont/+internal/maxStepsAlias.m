function options = maxStepsAlias(options, id)
% MAXSTEPSALIAS Take a short name of MaxSteps as MaxSteps.
%
%   OPTIONS = phasecont.internal.maxStepsAlias(OPTIONS, ID) takes the
%   options struct of a function that declares MaxSteps, MaxS, MaxSt and
%   MaxSte, and puts the value of a short name into MaxSteps. MaxStep is
%   declared too, to refuse it with a hint, so MATLAB would not read the
%   short names by itself. Two of the four names are the error ID.
%
%   Internal use.

names = ["MaxSteps" "MaxS" "MaxSt" "MaxSte"];
given = names(arrayfun(@(n) ~isempty(options.(n)), names));
if numel(given) > 1
    error(id, "%s and %s are both names of MaxSteps. Give only one of them.", ...
        given(1), given(2));
end
if isscalar(given)
    options.MaxSteps = options.(given);
end
end
