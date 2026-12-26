function text = planeErrorText(warnings)
% What the phase plane says after "(Error)" for a run that ended early.
%
%   TEXT = phasecont.internal.planeErrorText(WARNINGS) names the reason of
%   the engine that WARNINGS, the warnings of the run, hold. Without one, and
%   for a value of the model that is not finite, it says that the model could
%   not be evaluated there.
text = ": the model could not be evaluated there (NaN or infinity, for example).";
why = warnings(startsWith(warnings, "the run stopped: ") ...
    | contains(warnings, "not enough memory"));
if ~isempty(why)
    why = regexprep(why(1), "^(the run stopped: )?(bad problem: )?", "");
    if ~startsWith(why, "NaN or infinity in ") || contains(why, "fallback evaluator")
        text = ": " + why + ".";
    end
end
end
