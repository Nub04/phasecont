function why = orbitRefusal(m)
%ORBITREFUSAL Why the closed-orbit checks cannot test the model M.
%   WHY = phasecont.internal.orbitRefusal(M) is "" for an ODE with two
%   variables that does not use t and has no delay terms (docs/SPEC.md,
%   section 8ag), and else the end of a sentence that says why not, such as
%   "it is a map".
if m.IsMap
    why = "it is a map";
elseif m.IsDelay
    why = "it has delay terms";
elseif ~m.Autonomous
    why = "it uses t";
elseif numel(m.Variables) ~= 2
    why = string(sprintf("it has %d variables", numel(m.Variables)));
else
    why = "";
end
end
