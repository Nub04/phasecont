function [text, optsJson, skipped, taken] = importRequest(source, init, params, stateNames, title, capturedAsParams)
%IMPORTREQUEST Text and options JSON for the MATLAB importer.
%   [TEXT, OPTS, SKIPPED, TAKEN] = phasecont.internal.importRequest(SOURCE, INIT,
%   PARAMS, STATENAMES, TITLE, CAPTUREDASPARAMS) prepares one call of
%   pckern("import", "matlab", TEXT, OPTS).
%
%   SOURCE is a function handle or the path of a .m file. For an anonymous
%   handle TEXT is func2str(H) and the numeric variables it captured become
%   constants of the model, or parameters when CAPTUREDASPARAMS asks for it.
%   For a handle to a function in its own .m file, TEXT is that file. For a
%   handle to a local function of a file, TEXT is that file and the request
%   names the function. Built-in, compiled and nested functions have no
%   text to translate and raise phasecont:import:unsupported.
%
%   The functions that the text calls are read as text and sent along: the
%   files of your own functions that MATLAB would find (private folder, then
%   path), and the anonymous and simple function handles the handle
%   captured. Nothing is called. See phasecont.internal.resolveCalls.
%
%   INIT is a numeric vector, one value per state, or empty. PARAMS is a
%   scalar struct of finite real numbers; its field order gives p(1), p(2)
%   and so on. STATENAMES is a string vector or empty. TITLE is a string or
%   "". CAPTUREDASPARAMS is false (the default), true, or a string array of
%   captured variable names; a name that the handle did not capture raises
%   phasecont:model:badOption. Nothing is defaulted: what is missing stays
%   missing and the importer says so.
%
%   The request holds only the keys that differ from the 1.0.0 request, so
%   a plain handle sends the same options as before.
%
%   SKIPPED lists captured variables that could not be passed on (matrices,
%   text, structs, integer and single values, non-finite values), each with
%   its reason, so an `undeclared` error from the importer can name them.
%   TAKEN holds one message for each of them that has the name of a MATLAB
%   function: a model that the importer builds would call that function in
%   its place, so phasecont.internal.importText refuses it.
arguments
    source
    init (:,1) double = zeros(0, 1)
    params (1,1) struct = struct()
    stateNames (:,1) string = strings(0, 1)
    title (1,1) string = ""
    capturedAsParams = false
end

caps = emptyCaptures();
skipped = strings(0, 1);
taken = strings(0, 1);
entry = "";
fns = emptyFunctions();
available = strings(0, 1);
if isa(source, "function_handle")
    [text, ws, folder, entry] = handleText(source);
    [caps, skipped, handles, taken] = sortCaptures(ws);
    available = [string({caps.name}).'; skippedNames(skipped); string({handles.name}).'];
    exclude = [available; handleFormals(text)];
    fns = phasecont.internal.resolveCalls(text, folder, exclude, fns);
    for k = 1:numel(handles)
        [fns, more, bad, hidden] = addHandle(fns, handles(k).name, handles(k).value, folder);
        available = [available; more]; %#ok<AGROW>
        taken = [taken; hidden]; %#ok<AGROW>
        if bad ~= ""
            skipped(end+1, 1) = bad; %#ok<AGROW>
        end
    end
else
    file = string(source);
    if ~isfile(file)
        error("phasecont:import:file", "Cannot find the file %s.", file);
    end
    text = phasecont.internal.readText(file);
    fns = phasecont.internal.resolveCalls(text, string(fileparts(file)), ...
        strings(0, 1), fns);
end
asParams = paramsOption(capturedAsParams, available);

parts = strings(0, 1);
if ~isempty(caps)
    parts(end+1) = """captures"":" + capturesJson(caps);
end
pNames = string(fieldnames(params));
if ~isempty(pNames)
    items = strings(numel(pNames), 1);
    for k = 1:numel(pNames)
        v = params.(pNames(k));
        if ~(isnumeric(v) || islogical(v)) || ~isreal(v) || ~isscalar(v) ...
                || ~isfinite(v)
            error("phasecont:model:badValue", ...
                "Params.%s must be a finite real numeric scalar.", pNames(k));
        end
        items(k) = "{""name"":" + jsonencode(pNames(k)) + ...
            ",""value"":" + phasecont.internal.num2json(double(v)) + "}";
    end
    parts(end+1) = """params"":[" + join(items.', ",") + "]";
end
if ~isempty(stateNames)
    quoted = strings(numel(stateNames), 1);
    for k = 1:numel(stateNames)
        quoted(k) = jsonencode(stateNames(k));
    end
    parts(end+1) = """state_names"":[" + join(quoted.', ",") + "]";
end
if ~isempty(init)
    if ~isreal(init) || ~all(isfinite(init))
        error("phasecont:model:badValue", ...
            "Init must hold finite real numbers.");
    end
    parts(end+1) = """init"":" + numberList(init, true);
end
if title ~= ""
    parts(end+1) = """title"":" + jsonencode(title);
end
if entry ~= ""
    parts(end+1) = """entry"":" + jsonencode(entry);
end
if asParams ~= ""
    parts(end+1) = """captured_as_params"":" + asParams;
end
if ~isempty(fns)
    parts(end+1) = """functions"":" + functionsJson(fns);
end
if isempty(parts)
    optsJson = "{}";
else
    optsJson = "{" + join(parts.', ",") + "}";
end
checkSize(optsJson, caps, fns);
end

function n = maxOptionsBytes()
% The longest options text the engine takes (pc-ffi MAX_OPTIONS). Past it
% the engine answers phasecont:engine:badArg after the text has been built.
n = 8*2^20;
end

function checkSize(optsJson, caps, fns)
% Raise phasecont:import:tooLarge, naming the biggest captured variable,
% when the options text is longer than the engine takes.
limit = maxOptionsBytes();
bytes = numel(unicode2native(char(optsJson), "UTF-8"));
if bytes <= limit
    return
end
name = "";
size_ = 0;
all = caps;
for k = 1:numel(fns)
    all = [all, fns(k).captures]; %#ok<AGROW>
end
for k = 1:numel(all)
    if strlength(all(k).value) > size_
        size_ = strlength(all(k).value);
        name = all(k).name;
    end
end
if name ~= ""
    phasecont.internal.displayError("phasecont:import:tooLarge", ...
        "The captured variable %s is the largest part of an import request " + ...
        "of %d bytes; the limit is %d bytes. Pass fewer values.", ...
        name, bytes, limit);
end
phasecont.internal.displayError("phasecont:import:tooLarge", ...
    "The import request is %d bytes; the limit is %d bytes.", bytes, limit);
end

function [text, ws, folder, entry] = handleText(h)
% The source text of a handle, the variables an anonymous one captured, the
% folder of the file that holds the text, and the entry function when the
% handle points to a local function of that file.
info = functions(h);
ws = struct();
folder = "";
entry = "";
switch string(info.type)
    case "anonymous"
        text = string(func2str(h));
        for k = 1:numel(info.workspace)
            w = info.workspace{k};
            for f = fieldnames(w).'
                ws.(f{1}) = w.(f{1});
            end
        end
        if isfield(info, "file") && string(info.file) ~= ""
            folder = string(fileparts(info.file));
        end
    case {"simple", "classsimple", "scopedfunction"}
        file = string(info.file);
        if file == "" && contains(func2str(h), ".")
            phasecont.internal.displayError("phasecont:import:unsupported", ...
                "%s cannot be read: Package functions and static methods are " + ...
                "not translated. Copy the code into a plain .m function file " + ...
                "or write an anonymous function.", func2str(h));
        end
        if file == "" || ~endsWith(file, ".m", IgnoreCase = true) ...
                || ~isfile(file)
            error("phasecont:import:unsupported", ...
                "The function %s has no .m file to translate. Built-in, " + ...
                "compiled and encrypted functions cannot be imported.", ...
                func2str(h));
        end
        text = phasecont.internal.readText(file);
        folder = string(fileparts(file));
        if string(info.type) == "scopedfunction" && ~startsWithFunction(text)
            % The importer would read the statements of the script.
            phasecont.internal.displayError("phasecont:import:unsupported", ...
                "%s is a local function of a script, which cannot be read. " + ...
                "Put it in its own .m file.", func2str(h));
        end
        if string(info.type) == "scopedfunction"
            entry = string(extractAfter(string(info.function), ">"));
            if ismissing(entry) || entry == ""
                entry = string(info.function);
            end
        end
    otherwise
        error("phasecont:import:unsupported", ...
            "Nested functions cannot be translated. Put the function in " + ...
            "its own .m file or write an anonymous function.");
end
end

function tf = startsWithFunction(text)
% True when the first line of TEXT that is no comment starts with function
% or classdef: a function or class file, and no script.
lines = strtrim(splitlines(text));
depth = 0;
tf = false;
for k = 1:numel(lines)
    if lines(k) == "%{"
        depth = depth + 1;
    elseif lines(k) == "%}" && depth > 0
        depth = depth - 1;
    elseif depth == 0 && lines(k) ~= "" && ~startsWith(lines(k), "%")
        tf = startsWith(lines(k), ["function" "classdef"]);
        return
    end
end
end

function names = handleFormals(text)
% Formal names of an anonymous function text, @(t,x) ..., which hide functions.
t = regexp(text, "^\s*@\s*\(([^)]*)\)", "tokens", "once");
if isempty(t)
    names = strings(0, 1);
else
    names = string(regexp(t{1}, "[A-Za-z]\w*", "match")).';
end
end

function [caps, skipped, handles, taken] = sortCaptures(ws)
% Split a captured workspace into the values the importer can take, the
% ones it cannot (with the reason) and the function handles.
caps = emptyCaptures();
skipped = strings(0, 1);
taken = strings(0, 1);
handles = struct("name", {}, "value", {});
for nm = string(fieldnames(ws)).'
    v = ws.(nm);
    if isa(v, "function_handle")
        handles(end+1) = struct("name", nm, "value", {v}); %#ok<AGROW>
        continue
    end
    reason = "";
    if isa(v, "double") || islogical(v)
        if ~isreal(v)
            reason = "complex";
        elseif isempty(v)
            reason = "empty";
        elseif ~isvector(v)
            reason = sprintf("a %s matrix", strjoin(string(size(v)), "x"));
        elseif ~all(isfinite(v))
            reason = "not finite";
        end
    elseif isnumeric(v)
        reason = class(v);
    elseif isstruct(v)
        reason = "a struct; fields such as " + nm + ".k are not translated";
    elseif ischar(v) || isstring(v)
        reason = "text";
    else
        reason = class(v);
    end
    if reason ~= ""
        taken = [taken; matlabName(nm, reason)]; %#ok<AGROW>
        skipped(end+1, 1) = nm + " (" + reason + ")"; %#ok<AGROW>
        continue
    end
    if 2*numel(v) > maxOptionsBytes()
        % Every number takes at least one digit and a separator.
        phasecont.internal.displayError("phasecont:import:tooLarge", ...
            "The captured variable %s has %d values; their text alone is longer " + ...
            "than the %d bytes the import request may hold.", ...
            nm, numel(v), maxOptionsBytes());
    end
    orient = "";
    if isrow(v) && numel(v) > 1
        orient = "row";
    end
    cls = "";
    if islogical(v)
        cls = "logical";
    end
    caps(end+1) = struct("name", nm, "value", numberList(double(v)), ...
        "orient", orient, "class", cls); %#ok<AGROW>
end
end

function [fns, available, bad, taken] = addHandle(fns, name, h, folder)
% Add a captured function handle: an anonymous one with its own captures,
% or a simple one as an alias to the function file it points to.
available = strings(0, 1);
bad = "";
taken = strings(0, 1);
if any(name == string({fns.name}))
    error("phasecont:import:unsupported", ...
        "Two of your functions are called %s; rename one.", name);
end
info = functions(h);
switch string(info.type)
    case "anonymous"
        ws = struct();
        for k = 1:numel(info.workspace)
            w = info.workspace{k};
            for f = fieldnames(w).'
                ws.(f{1}) = w.(f{1});
            end
        end
        [caps, skipped, handles, taken] = sortCaptures(ws);
        own = [string({caps.name}).'; skippedNames(skipped); string({handles.name}).'];
        available = name + "_" + own;
        text = string(func2str(h));
        fns(end+1, 1) = functionEntry(name, "anonymous", ...
            "(captured handle " + name + ")", text, caps, "");
        fns = phasecont.internal.resolveCalls(text, folder, ...
            [own; handleFormals(text)], fns);
        for k = 1:numel(handles)
            [fns, more, ~, hidden] = addHandle(fns, handles(k).name, handles(k).value, folder);
            available = [available; more]; %#ok<AGROW>
            taken = [taken; hidden]; %#ok<AGROW>
        end
    case {"simple", "classsimple"}
        target = string(func2str(h));
        fns(end+1, 1) = functionEntry(name, "alias", "", "", emptyCaptures(), target);
        fns = phasecont.internal.resolveCalls("@" + target, folder, ...
            strings(0, 1), fns);
    otherwise
        taken = matlabName(name, "a handle to a " + string(info.type) + " function");
        bad = name + " (a handle to a " + string(info.type) + " function)";
end
end

function text = matlabName(name, what)
% The refusal of a value that is not passed on and has the name of a MATLAB
% function, which a model that is built would call in its place; else empty.
text = strings(0, 1);
file = which(name);
if exist(name, "builtin") == 5 || startsWith(file, matlabroot)
    text = "The captured variable " + name + " (" + what + ") cannot be passed on, " ...
        + "and " + name + " is also the name of a MATLAB function, which the model " ...
        + "would use instead. Rename the variable.";
end
end

function n = skippedNames(skipped)
n = extractBefore(skipped(:) + " ", " ");
end

function c = emptyCaptures()
c = struct("name", {}, "value", {}, "orient", {}, "class", {});
end

function s = emptyFunctions()
s = repmat(functionEntry("", "file", "", "", emptyCaptures(), ""), 0, 1);
end

function e = functionEntry(name, kind, file, text, caps, target)
e = struct("name", name, "kind", kind, "file", file, "text", text, ...
    "captures", caps, "target", target);
end

function s = paramsOption(opt, available)
% JSON for the captured_as_params key, or "" when it is off.
bad = "CapturedAsParams must be true, false or a string array of captured " + ...
    "variable names.";
if islogical(opt) && isscalar(opt)
    if opt
        s = "true";
    else
        s = "";
    end
    return
end
if ischar(opt) && isrow(opt)
    opt = string(opt);
elseif iscellstr(opt) %#ok<ISCLSTR>
    opt = string(opt);
end
if ~isstring(opt) || any(ismissing(opt))
    phasecont.internal.displayError("phasecont:model:badOption", "%s", bad);
end
opt = opt(:);
if isempty(opt)
    s = "";
    return
end
for k = 1:numel(opt)
    if isempty(available)
        phasecont.internal.displayError("phasecont:model:badOption", ...
            "CapturedAsParams names %s, but the handle captured no variables. " + ...
            "Leave CapturedAsParams out.", opt(k));
    end
    if ~any(opt(k) == available)
        phasecont.internal.displayError("phasecont:model:badOption", ...
            "CapturedAsParams names %s, which the handle did not capture. " + ...
            "The captured variables are: %s.", opt(k), ...
            join(available, ", ") + "");
    end
end
quoted = strings(numel(opt), 1);
for k = 1:numel(opt)
    quoted(k) = string(jsonencode(opt(k)));
end
s = "[" + join(quoted.', ",") + "]";
end

function s = capturesJson(caps)
items = strings(numel(caps), 1);
for k = 1:numel(caps)
    one = "{""name"":" + jsonencode(caps(k).name) + ",""value"":" + caps(k).value;
    if caps(k).orient ~= ""
        one = one + ",""orient"":" + jsonencode(caps(k).orient);
    end
    if caps(k).class ~= ""
        one = one + ",""class"":" + jsonencode(caps(k).class);
    end
    items(k) = one + "}";
end
s = "[" + join(items.', ",") + "]";
end

function s = functionsJson(fns)
items = strings(numel(fns), 1);
for k = 1:numel(fns)
    f = fns(k);
    one = "{""name"":" + jsonencode(f.name) + ",""kind"":" + jsonencode(f.kind);
    if f.file ~= ""
        one = one + ",""file"":" + jsonencode(f.file);
    end
    if f.text ~= ""
        one = one + ",""text"":" + jsonencode(f.text);
    end
    if ~isempty(f.captures)
        one = one + ",""captures"":" + capturesJson(f.captures);
    end
    if f.target ~= ""
        one = one + ",""target"":" + jsonencode(f.target);
    end
    items(k) = one + "}";
end
s = "[" + join(items.', ",") + "]";
end

function s = numberList(v, forceList)
% JSON for a numeric vector: a bare number for one value, else a list.
if nargin < 2
    forceList = false;
end
if isempty(v)
    s = "[]";
    return
end
if isscalar(v)
    items = phasecont.internal.num2json(v);
    if forceList
        s = "[" + items + "]";
    else
        s = items;
    end
    return
end
% One sprintf for the whole vector gives the same text as num2json for each
% element ("%.17g"), without a loop over a long vector.
if ~all(isfinite(v), "all")
    phasecont.internal.num2json(v(find(~isfinite(v), 1)));
end
s = string(sprintf("%.17g,", v(:)));
s = "[" + extractBefore(s, strlength(s)) + "]";
end
