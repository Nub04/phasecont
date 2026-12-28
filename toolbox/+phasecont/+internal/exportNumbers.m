function said = exportNumbers(studio, parts, id, where, name)
%EXPORTNUMBERS Write the tables of branches or runs to a file or the workspace.
%   SAID = phasecont.internal.exportNumbers(STUDIO, PARTS, ID) is what the
%   button Export numbers of the Studio window STUDIO does. PARTS is a cell
%   of the tables that toTable gives, one per branch or run, and ID, "branch"
%   or "run", names the column that says which one a row is of. It asks for
%   a CSV file or the workspace. exportNumbers(..., WHERE, NAME) takes the
%   answer: WHERE "file" with the file NAME, or "workspace" with the name of
%   the variable; an empty NAME is asked for. A variable that is there is
%   replaced after a question only. SAID is the sentence for the status line,
%   "" after Cancel.
%
%   Internal use.
if nargin < 4
    where = "";
end
if nargin < 5
    name = "";
end
said = "";
many = struct(branch = "branches", run = "runs");
tbl = stacked(parts, id);
if where == ""
    studio.comeToFront();
    where = uiconfirm(studio.Figure, ...
        "Write the numbers of the " + many.(id) + " to a CSV file, or put them into the workspace?", ...
        "Export numbers", Options = ["CSV file" "Workspace" "Cancel"], ...
        DefaultOption = "CSV file", CancelOption = "Cancel", Icon = "question");
    if where == "Cancel"
        return
    end
    where = extractBefore(lower(string(where)) + " ", " ");
    if where == "csv"
        where = "file";
    end
end
name = string(name);
rows = height(tbl) + " rows";
if height(tbl) == 1
    rows = "1 row";
end
what = rows + " of " + numel(parts) + " " + many.(id);
if numel(parts) == 1
    what = rows + " of 1 " + id;
end
if where == "file"
    if name == ""
        [f, d] = studio.PutFile("*.csv", "Export numbers", char(many.(id) + ".csv"));
        figure(studio.Figure);
        if isequal(f, 0)
            return
        end
        name = string(fullfile(d, f));
    end
    try
        writetable(tbl, name, FileType = "text", Delimiter = ",");
    catch err
        error("phasecont:app:saveFailed", "Cannot write %s: %s", name, err.message);
    end
    said = "Wrote " + what + " to " + name + ".";
else
    if name == ""
        answer = inputdlg("Name of the workspace variable", "Export numbers", ...
            [1 40], {char(many.(id))});
        figure(studio.Figure);
        if isempty(answer)
            return
        end
        name = strtrim(string(answer{1}));
    end
    if ~isvarname(name)
        error("phasecont:app:badOption", ...
            """%s"" is no MATLAB name: use letters, digits and _, starting with a letter.", name);
    end
    if evalin("base", "exist('" + name + "', 'var')") && ~replaces(studio, name)
        said = "The workspace has a variable " + name + " already: nothing was written.";
        return
    end
    assignin("base", name, tbl);
    said = "Put " + what + " into the workspace variable " + name + ".";
end
% A file keeps no description: what toTable says of the numbers is said here.
if tbl.Properties.Description ~= ""
    said = said + " " + tbl.Properties.Description;
end
end

function tf = replaces(studio, name)
% Whether the variable NAME of the workspace may be replaced.
message = "The workspace has a variable " + name + ". Replace it?";
if ~isempty(studio.Confirm)
    tf = studio.Confirm(studio.Figure, message);
elseif batchStartupOptionUsed
    tf = false;
else
    studio.comeToFront();
    tf = strcmp(uiconfirm(studio.Figure, message, "Export numbers", ...
        Options = ["Replace" "Cancel"], DefaultOption = "Cancel", ...
        CancelOption = "Cancel", Icon = "warning"), "Replace");
end
end

function tbl = stacked(parts, id)
% One table of the tables PARTS, the column ID first: a column that a part
% has not is NaN, or "" for text, on its rows.
names = strings(1, 0);
for k = 1:numel(parts)
    names = [names setdiff(string(parts{k}.Properties.VariableNames), names, "stable")]; %#ok<AGROW>
end
heights = cellfun(@height, parts);
columns = cell(1, numel(names));
for j = 1:numel(names)
    pieces = cell(numel(parts), 1);
    text = false;
    for k = 1:numel(parts)
        if any(string(parts{k}.Properties.VariableNames) == names(j))
            pieces{k} = parts{k}.(names(j));
            text = text || isstring(pieces{k});
        end
    end
    for k = find(cellfun(@isempty, pieces)).'
        if text
            pieces{k} = strings(heights(k), 1);
        else
            pieces{k} = NaN(heights(k), 1);
        end
    end
    columns{j} = vertcat(pieces{:});
end
% With one part repelem has a scalar and gives a row.
which = repelem((1:numel(parts)).', heights(:));
which = which(:);
first = matlab.lang.makeUniqueStrings(id, names, namelengthmax);
tbl = table(which, columns{:}, VariableNames = cellstr([first names]));
notes = strings(1, 0);
for k = 1:numel(parts)
    text = string(parts{k}.Properties.Description);
    if text ~= ""
        notes(end+1) = upper(extractBefore(id, 2)) + extractAfter(id, 1) + " " + k + ": " + text; %#ok<AGROW>
    end
end
tbl.Properties.Description = char(strjoin(notes, " "));
end
