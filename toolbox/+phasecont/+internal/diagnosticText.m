function text = diagnosticText(e)
%DIAGNOSTICTEXT The message of a diagnostic of the engine with its notes.
%   TEXT = phasecont.internal.diagnosticText(E) is E.message, then
%   "; note: ..." for each note of E. A note about another line than E says
%   which one.
text = string(e.message);
notes = [];
if isfield(e, "notes")
    notes = e.notes;
end
if iscell(notes)
    notes = [notes{:}];
end
for k = 1:numel(notes)
    text = text + "; note: " + string(notes(k).message);
    if notes(k).line ~= e.line
        text = text + sprintf(" (line %d)", notes(k).line);
    end
end
end
