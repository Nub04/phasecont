function [A, why] = auxColumns(m, tr)
%AUXCOLUMNS The aux quantities of a model at the rows of a run. Internal.
%   [A, WHY] = phasecont.internal.auxColumns(M, TR) has one row per row of
%   TR and one column per name of M.AuxNames. A run stores these columns
%   only when the only line of the file names one, so else it is computed
%   again from its record with the columns, and its times and states must
%   come out as they are in TR. A is empty when they cannot be had, and WHY
%   then says why. TR is not changed.
A = [];
why = "";
rec = tr.Record;
n = numel(m.Variables);
na = numel(m.AuxNames);
if isempty(rec) || ~any(rec.Type == ["IVP" "ITER"])
    why = "the run has no record to compute it from";
    return
end
rows = rec.Points{1};
if size(rows, 1) ~= n + 1 + na || size(rows, 2) < numel(tr.T)
    problem = rec.Problem;
    if ~phasecont.internal.plainProblem(problem)
        why = "the record of the run holds characters that simulate never writes";
        return
    end
    % Thinning looks at the aux columns too, so every row is computed.
    if ~isempty(tr.Thin)
        problem = replace(problem, phasecont.internal.thinKey(tr.Thin), "");
        problem = regexprep(problem, ",""thin_rule"":\d+", "");
    end
    if ~contains(problem, """aux"":true")
        problem = extractBefore(problem, strlength(problem)) + ",""aux"":true}";
    end
    try
        out = phasecont.internal.runLoop(m, problem, rec.U0, rec.P);
    catch err
        why = string(err.message);
        return
    end
    rows = out.Points{1};
end
[found, at] = ismember(tr.T, rows(1, :).');
if size(rows, 1) ~= n + 1 + na || ~all(found) || ~isequaln(rows(2:n+1, at).', tr.X)
    why = "the run gives other rows when it is computed again";
    return
end
A = rows(n+2:end, at).';
end
