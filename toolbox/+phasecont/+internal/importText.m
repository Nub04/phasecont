function [ode, warnings] = importText(format, text, optsJson, skipped)
%IMPORTTEXT Run the engine importer and return .ode text.
%   [ODE, W] = phasecont.internal.importText(FORMAT, TEXT, OPTS, SKIPPED)
%   calls pckern("import", FORMAT, TEXT, OPTS) with FORMAT "sbml" or
%   "matlab". The engine reads TEXT and never runs it.
%
%   A refused import raises the importer's own error id,
%   phasecont:import:<kind>, with kind one of syntax, unsupported,
%   undeclared, missingValue, mismatch, nameCollision, tooLarge, noDynamics
%   and xml. The message carries line and column when the importer knows
%   them. SKIPPED names captured variables that were not passed on, each
%   with its reason; an `undeclared` error mentions them, and so does any
%   other error whose message names one of them. Importer warnings are
%   raised as phasecont:import:warning, and returned in W.
arguments
    format (1,1) string {mustBeMember(format, ["sbml" "matlab"])}
    text (1,1) string {mustBeNonmissing}
    optsJson (1,1) string = ""
    skipped (:,1) string = strings(0, 1)
end

if optsJson == ""
    out = phasecont.internal.gateway("import", char(format), char(text));
else
    out = phasecont.internal.gateway("import", char(format), char(text), char(optsJson));
end
r = jsondecode(out);
if ~r.ok
    e = r.error;
    msg = string(e.message);
    where = "";
    if isfield(e, "file") && string(e.file) ~= ""
        where = string(e.file);
    end
    if isfield(e, "line") && isfield(e, "col")
        if where ~= ""
            where = where + ", ";
        end
        where = where + sprintf("line %d, column %d", e.line, e.col);
    end
    if where ~= ""
        msg = msg + " (" + where + ")";
    end
    if ~isempty(skipped) && (string(e.kind) == "undeclared" ...
            || namesSkipped(string(e.message), skipped))
        msg = msg + "; these captured variables could not be translated " + ...
            "because they are not real finite double or logical vectors: " + join(skipped, ", ");
    end
    phasecont.internal.displayError(string(e.id), "%s", msg);
end
ode = string(r.ode);
if isempty(r.warnings)
    warnings = strings(0, 1);
else
    warnings = string(r.warnings(:));
end
for k = 1:numel(warnings)
    phasecont.internal.displayWarning("phasecont:import:warning", "%s", warnings(k));
end
end

function tf = namesSkipped(msg, skipped)
% True when the error message names one of the skipped captured variables.
names = extractBefore(skipped(:) + " ", " ");
tf = false;
for k = 1:numel(names)
    pat = "(?<![A-Za-z0-9_.])" + regexptranslate("escape", names(k)) + "(?![A-Za-z0-9_])";
    if ~isempty(regexp(msg, pat, "once"))
        tf = true;
        return
    end
end
end
