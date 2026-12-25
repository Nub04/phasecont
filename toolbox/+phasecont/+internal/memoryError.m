function err = memoryError(err)
%MEMORYERROR An error of a row copy, in words that help when memory ran out. Internal.
%   ERR = phasecont.internal.memoryError(ERR) turns MATLAB's out-of-memory
%   error, and the error of an engine file that could not allocate, into
%   phasecont:run:memory, with ERR as its cause. Every other error is given
%   back unchanged.
lost = any(err.identifier == ["MATLAB:nomem" "MATLAB:array:SizeLimitExceeded"]) ...
    || (err.identifier == "MATLAB:unexpectedCPPexception" ...
    && contains(err.message, "bad allocation"));
if lost
    said = MException("phasecont:run:memory", "%s", ...
        "The rows of the run do not fit into memory. Lower MaxSteps. " ...
        + "For simulate, you can also lower the end time or use Thin.");
    err = addCause(said, err);
end
end
