function fns = resolveCalls(text, folder, exclude, fns)
%RESOLVECALLS Find the function files that a MATLAB text calls, as text.
%   FNS = phasecont.internal.resolveCalls(TEXT, FOLDER, EXCLUDE) scans TEXT
%   for names that are called, name(...) or @name, and finds the .m file of
%   each one: the private folder next to FOLDER first, then the MATLAB path.
%   FNS is a struct array with the fields name, kind ("file"), file, text,
%   captures and target, in the shape of the "functions" list of the import
%   request. A file in a private folder also finds the other files of that
%   folder, as MATLAB does. The files are read as text. Nothing is called,
%   and nothing under matlabroot is read: a toolbox function is one of
%   MATLAB's own.
%
%   FOLDER is the folder of the file that holds TEXT, or "". EXCLUDE names
%   that cannot be functions here, such as captured variables. FNS may hold
%   an earlier result; its names are not read again, which ends a cycle
%   between two files. The scan follows the files it reads, each one with
%   its own folder. Scripts, class methods, package functions, P-files,
%   built-ins and files over the size caps are not read. A scan that finds
%   more than 32 functions, a file over 1 MiB or more than 4 MiB of text in
%   all raises phasecont:import:tooLarge.
arguments
    text (1,1) string
    folder (1,1) string = ""
    exclude (:,1) string = strings(0, 1)
    fns (:,1) struct = emptyFunctions()
end

maxFunctions = 32;
maxEach = 2^20;
maxTotal = 4*2^20;

queue = struct("text", text, "folder", folder, "exclude", {exclude});
while ~isempty(queue)
    item = queue(1);
    queue(1) = [];
    code = stripComments(item.text);
    skip = [item.exclude; string(iskeyword()); declaredNames(code); localFunctions(code)];
    for name = candidateNames(code).'
        if any(name == skip) || any(name == string({fns.name}))
            continue
        end
        file = locate(name, item.folder);
        if file == ""
            continue
        end
        d = dir(file);
        if isempty(d) || numel(d) ~= 1
            continue
        end
        if d.bytes > maxEach
            phasecont.internal.displayError("phasecont:import:tooLarge", ...
                "The function file %s is larger than 1 MiB.", file);
        end
        if numel(fns) + 1 > maxFunctions
            phasecont.internal.displayError("phasecont:import:tooLarge", ...
                "The function calls reach more than %d files of your own.", ...
                maxFunctions);
        end
        total = d.bytes;
        for k = 1:numel(fns)
            total = total + strlength(fns(k).text);
        end
        if total > maxTotal
            phasecont.internal.displayError("phasecont:import:tooLarge", ...
                "The function files add up to more than 4 MiB.");
        end
        body = string(fileread(file, "Encoding", "UTF-8"));
        if ~startsWith(strtrim(firstCodeLine(body)), "function")
            continue % a script
        end
        fns(end+1, 1) = functionEntry(name, file, body); %#ok<AGROW>
        queue(end+1) = struct("text", body, "folder", ...
            string(fileparts(file)), "exclude", strings(0, 1)); %#ok<AGROW>
    end
end
end

function c = emptyCaptures()
c = struct("name", {}, "value", {}, "orient", {}, "class", {});
end

function s = emptyFunctions()
s = repmat(functionEntry("", "", ""), 0, 1);
end

function e = functionEntry(name, file, body)
[~, stem, ext] = fileparts(file);
e = struct("name", name, "kind", "file", "file", string(stem) + string(ext), ...
    "text", body, "captures", emptyCaptures(), "target", "");
end

function code = stripComments(text)
% The text without % comments and block comments. A % inside a string
% stays a comment here, which only drops names that the importer refuses.
lines = splitlines(text);
keep = true(size(lines));
depth = 0;
for k = 1:numel(lines)
    t = strtrim(lines(k));
    if t == "%{"
        depth = depth + 1;
        keep(k) = false;
    elseif t == "%}" && depth > 0
        depth = depth - 1;
        keep(k) = false;
    elseif depth > 0
        keep(k) = false;
    else
        lines(k) = regexprep(lines(k), "%.*$", "");
    end
end
code = join(lines(keep), newline);
if isempty(code)
    code = "";
end
end

function line = firstCodeLine(text)
code = splitlines(stripComments(text));
code = code(strlength(strtrim(code)) > 0);
if isempty(code)
    line = "";
else
    line = code(1);
end
end

function names = candidateNames(code)
% Names that are called as name( or taken as @name, not field accesses.
a = regexp(code, "(?<![\w.])([A-Za-z]\w*)\s*\(", "tokens");
b = regexp(code, "@\s*([A-Za-z]\w*)", "tokens");
names = unique(string([[a{:}], [b{:}]]), "stable");
names = names(:);
end

function names = localFunctions(code)
t = regexp(code, "(?m)^\s*function\s+(?:\[?[^=\n(]*\]?\s*=\s*)?([A-Za-z]\w*)", "tokens");
names = string([t{:}]).';
end

function names = declaredNames(code)
% Names that are variables or formals in the text: they hide functions.
out = strings(0, 1);
for pat = ["\b([A-Za-z]\w*)\s*(?:\([^()=]*\))?\s*=(?!=)", ...
        "\[([^\]=]*)\]\s*=(?!=)", ...
        "function\s+(?:\[?[^=\n(]*\]?\s*=\s*)?[A-Za-z]\w*\s*\(([^)]*)\)", ...
        "@\s*\(([^)]*)\)"]
    t = regexp(code, pat, "tokens");
    for k = 1:numel(t)
        out = [out; string(regexp(t{k}{1}, "[A-Za-z]\w*", "match")).']; %#ok<AGROW>
    end
end
names = unique(out);
end

function file = locate(name, folder)
% The .m file that name calls, or "" when there is none to read.
file = "";
if folder ~= ""
    % The private folder next to the calling file, and, when the calling
    % file is itself in a private folder, the other files of that folder.
    homes = fullfile(folder, "private");
    [~, leaf] = fileparts(folder);
    if leaf == "private"
        homes = [homes; folder];
    end
    for home = homes.'
        p = fullfile(home, name + ".m");
        if isfile(p)
            file = string(p);
            return
        end
    end
end
if exist(name, "file") ~= 2
    return
end
w = string(which(name));
if w == "" || startsWith(w, "built-in") || ~endsWith(w, ".m")
    return
end
if startsWith(w, string(matlabroot)) || contains(w, filesep + "@") ...
        || contains(w, filesep + "+") || isfile(regexprep(w, "\.m$", ".p"))
    return
end
file = w;
end
