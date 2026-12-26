function [options, said] = toleranceAlias(options, names, id)
%TOLERANCEALIAS Take either spelling of the two tolerances.
%   [OPTIONS, SAID] = phasecont.internal.toleranceAlias(OPTIONS, NAMES, ID)
%   takes the options struct of a function that declares Rtol, RelTol, R,
%   Atol, AbsTol and A, and puts the value into the two fields NAMES that
%   the function uses, ["Rtol" "Atol"] or ["RelTol" "AbsTol"]. R and A are
%   declared because each was a beginning of one name before the second
%   spelling came, and would now fit two. SAID holds the spelling that was
%   given, for messages. Both spellings of one tolerance are the error ID.
%
%   Internal use.

said = names;
spellings = {["Rtol" "RelTol" "R"], ["Atol" "AbsTol" "A"]};
for k = 1:2
    all_ = spellings{k};
    given = all_(arrayfun(@(n) ~isempty(options.(n)), all_));
    if numel(given) > 1
        error(id, "%s and %s are both names of the same tolerance. Give only one of them.", ...
            given(1), given(2));
    end
    if isscalar(given)
        options.(names(k)) = options.(given);
        if strlength(given) > 1
            said(k) = given;
        end
    end
end
end
