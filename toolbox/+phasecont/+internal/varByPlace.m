function var = varByPlace(extra, var, call, two)
%VARBYPLACE The variable given to plot by its place.
%   VAR = phasecont.internal.varByPlace(EXTRA, VAR, CALL, TWO) takes the
%   arguments EXTRA that plot got by their place and its Var option, and
%   returns the variable to plot. CALL is how the message writes the object,
%   such as "br". TWO is true where Var takes two variables.
%
%   Internal use.
if isempty(extra)
    return
end
if any(cellfun(@(x) isa(x, "phasecont.Branch") || isa(x, "phasecont.Trajectory"), extra))
    error("phasecont:model:badOption", ...
        "To plot several together, give them as one array: plot([a b]).");
end
if numel(extra) > 1
    text = "plot takes one variable by its place, as in plot(%s, ""x""). " ...
        + "Write the rest as Var = and Parent =.";
    if two
        text = text + " For two variables write Var = [""x"" ""y""].";
    end
    error("phasecont:model:badOption", text, call);
end
if ~isempty(var)
    error("phasecont:model:badOption", ...
        "Give the variable once: plot(%s, ""x"") or plot(%s, Var = ""x"").", call, call);
end
var = extra{1};
end
