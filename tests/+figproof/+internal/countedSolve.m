function [ok, value, id] = countedSolve(fn)
% COUNTEDSOLVE Run FN and turn a non-convergence error into a count.
%   [OK, VALUE, ID] = figproof.internal.countedSolve(FN) returns OK = true,
%   VALUE = FN() and ID = "" when FN returns. When FN raises
%   phasecont:engine:numeric it returns OK = false, VALUE = [] and that
%   identifier, so a sampled draw that does not converge is counted and
%   logged instead of failed. Any other error is rethrown.
try
    value = fn();
    ok = true;
    id = "";
catch err
    if ~strcmp(err.identifier, "phasecont:engine:numeric")
        rethrow(err);
    end
    ok = false;
    value = [];
    id = string(err.identifier);
end
end
