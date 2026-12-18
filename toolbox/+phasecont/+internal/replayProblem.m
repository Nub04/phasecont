function text = replayProblem(problem)
%REPLAYPROBLEM The text of a stored problem as replay sends it. Internal.
%   TEXT = phasecont.internal.replayProblem(PROBLEM) is PROBLEM, with
%   ,"thin_rule":1 added before the closing brace when PROBLEM has a thin
%   entry and no thin_rule entry. A session saved by 1.0.0 thinned its run
%   with the split rule that 1.0.1 calls rule 1 and did not write the
%   entry, and the engine keeps other rows with the rule of 1.0.1, so the
%   stored run would not replay. The stored record is not changed, and
%   the rest of the text reaches the engine byte for byte. A text that is
%   not a JSON object comes back as it is (SPEC section 8af-2).
arguments
    problem (1,1) string
end
text = problem;
try
    v = jsondecode(char(problem));
catch
    return
end
if ~isstruct(v) || ~isscalar(v) || ~isfield(v, "thin") || isfield(v, "thin_rule")
    return
end
chars = char(problem);
last = find(chars == '}', 1, "last");
if isempty(last)
    return
end
text = string(chars(1:last-1)) + ",""thin_rule"":1" + string(chars(last:end));
end
