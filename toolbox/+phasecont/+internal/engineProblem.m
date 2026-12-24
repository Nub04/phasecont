function text = engineProblem(probe)
%ENGINEPROBLEM Why the compiled library cannot be used, or "". Internal.
%   TEXT = phasecont.internal.engineProblem() makes one short call into the
%   library. TEXT is the message of its error, or "" when the call works.
%   phasecont.internal.engineProblem(F) makes F the call, so that a test can
%   let it fail; engineProblem([]) takes that back.
persistent stand
if nargin > 0
    stand = probe;
    return
end
call = stand;
if isempty(call)
    call = @() phasecont.internal.gateway("version");
end
text = "";
try
    call();
catch err
    text = string(err.message);
end
end
