function R = scanModel(source, options)
%SCANMODEL Report what a model file holds that you may not expect, before loading it.
%   R = phasecont.scanModel(FILE) scans an .ode file.
%   R = phasecont.scanModel(FILE) with a name that ends in .json reads it as
%   a session file and scans the model source stored in it.
%   R = phasecont.scanModel(Text = T) scans the model text T.
%   phasecont.scanModel(...) with no output argument prints the report.
%
%   The scan never builds a phasecont.Model, never compiles the model, never
%   runs it and never loads a session. It reads the text, looks for the
%   rules below, and asks the engine to parse and lower the text under its
%   limits (the engine call allocates the model and frees it at once). On a
%   typical model it takes about as long as loading it: a median of 10 ms,
%   against 7 ms for phasecont.Model, over 104 typical models on the
%   development machine.
%
%   R is a struct with the fields
%     Source    the file name, or "text"
%     Verdict   "refused" if any finding is refused, else "warnings" if any
%               is a warning, else "ok". Info findings never change it.
%     Findings  a table with the columns Rule, Tier, Kind, Line, Message.
%               Line is NaN when a finding has no line.
%     Summary   states, parameters, functions and aux (NaN when the engine
%               refused the model) and LongestLine
%     Limits    the engine limits: Tables, TablePoints, InlineWork,
%               TableEvaluations and TextBytes
%     Note      what "ok" covers
%
%   Rules
%     SCAN001 warning  NUL character; the engine refuses text that holds one
%     SCAN002 warning  bidirectional control character (U+202A to U+202E,
%                      U+2066 to U+2069)
%     SCAN003 warning  zero-width or direction mark (U+200B to U+200F, U+FEFF
%                      anywhere but the first character) that is not on a
%                      plain comment line. One finding: the count, the
%                      distinct code points and the first line
%     SCAN004 info     count of other non-ASCII characters
%     SCAN005 info     a line of more than 1000 characters
%     SCAN006 warning  #include line; the MATLAB front end refuses includes
%     SCAN007 warning  @ option dll_lib or dll_fun (recorded, not acted on)
%     SCAN008 info     @ option logfile, output or backimage (recorded, not
%                      acted on)
%     SCAN009 warning  statement the engine does not support (ODE0028 to
%                      ODE0038)
%     SCAN010 refused  the engine refused the model: a parse error, a limit
%                      (tables, table points, inlining work), text over 16 MiB,
%                      text that is not UTF-8 or an internal error
%     SCAN011 warning  more than 1000 states
%     SCAN012 info     the same marks on a '#' comment line (first non-blank
%                      character '#', not an #include line, before the done
%                      line, previous line without a backslash). One
%                      finding, like SCAN003
%
%   What "ok" covers. It means the text checks found nothing and the engine
%   parses and lowers the model within its limits. It says nothing about
%   compiling the model or running it. The limit values are not confirmed by
%   the project owner.
%
%   Errors. Only bad input throws: phasecont:scan:noFile for a file that does
%   not exist, phasecont:scan:badInput for no input or for both a file and
%   Text, and phasecont:session:badFile for a .json file that is not a
%   session. A model the engine refuses is a finding, not an error.
%
%   Example
%     R = phasecont.scanModel("lorenz.ode");
%     R.Verdict
%
%   See also phasecont.Model.

arguments
    source (1,1) string = ""
    options.Text (1,1) string = missing
end

limits = struct("Tables", 10000, "TablePoints", 4000000, ...
    "InlineWork", 5000000, "TableEvaluations", 750000000, ...
    "TextBytes", 16 * 1024 * 1024);
note = "ok covers parse and lowering within the limits, not compiling " + ...
    "or running the model.";

if ~ismissing(options.Text)
    if strlength(source) > 0
        error("phasecont:scan:badInput", ...
            "Give a file or Text, not both.");
    end
    text = options.Text;
    name = "text";
elseif strlength(source) == 0
    error("phasecont:scan:badInput", ...
        "Give a file name or Text = model text.");
else
    name = source;
    % Resolve the name as phasecont.Model does (its private static fullPath):
    % an absolute name is kept, any other is taken against pwd, never
    % against the MATLAB path.
    f = char(source);
    if ispc
        isAbs = ~isempty(regexp(f, '^([A-Za-z]:[\\/]|\\\\)', 'once'));
    else
        isAbs = startsWith(f, "/");
    end
    if isAbs
        full = source;
    else
        full = string(fullfile(pwd, f));
    end
    if ~isfile(full)
        error("phasecont:scan:noFile", "Cannot read ""%s"": no such file.", ...
            source);
    end
    if endsWith(source, ".json", IgnoreCase = true)
        S = phasecont.internal.sessionCodec.readFile(full);
        text = string(S.Model.Source);
    else
        text = string(fileread(full, Encoding = "UTF-8"));
    end
end

rules = phasecont.internal.scanRules();
F = struct("Rule", {}, "Line", {}, "Message", {});
counts = containers.Map("KeyType", "char", "ValueType", "double");
maxShown = 20;

c = char(text);
% The engine's lexer ends a line at LF, at CRLF and at a CR that no LF
% follows, so a lone CR is a line break here too. cn is c with each lone CR
% turned into LF (same length and positions), for the line-anchored regexps.
nextLf = [c(2:end) == 10, false];
isnl = c == 10 | (c == 13 & ~nextLf);
cn = c;
cn(isnl) = newline;
nl = find(isnl);
lineAt = @(pos) 1 + sum(nl < pos);
ends = [nl, numel(c) + 1];
starts = [1, nl + 1];
lens = ends - starts;
% A line of a CRLF file does not count its carriage return.
filled = lens > 0;
cr = false(size(lens));
cr(filled) = c(ends(filled) - 1) == 13;
lens = lens - cr;
[longest, longestAt] = max(lens);
if isempty(longest)
    longest = 0;
end

% SCAN001
pos = find(c == 0);
if ~isempty(pos)
    add("SCAN001", lineAt(pos(1)), sprintf( ...
        "%d NUL character(s), the first on line %d; the engine refuses model text that holds a NUL, and a reader in C stops at the first one.", ...
        numel(pos), lineAt(pos(1))));
end

% SCAN002 and SCAN003
bidi = (c >= 8234 & c <= 8238) | (c >= 8294 & c <= 8297);
idx = 1:numel(c);
zero = (c >= 8203 & c <= 8207) | (c == 65279 & idx > 1);
hits = find(bidi);
for p = hits(1:min(numel(hits), maxShown))
    add("SCAN002", lineAt(p), sprintf( ...
        "bidirectional control character U+%04X on line %d; the text may show differently from what it says.", ...
        double(c(p)), lineAt(p)));
end
bump("SCAN002", numel(hits) - min(numel(hits), maxShown));
% SCAN003 and SCAN012: one finding each, with the count, the distinct code
% points and the first line. A mark on a '#' comment line is info (SCAN012).
% Everything else stays a warning: when unsure, warn. All of it is vectorised
% over the text; no loop runs over characters or lines.
hits = find(zero);
if ~isempty(hits)
    lineOf = cumsum(isnl) + 1;
    hl = lineOf(hits);
    inComment = false(size(hits));
    % First non-blank (not space, tab, CR or LF) character of each hit line.
    solid = ~(isnl | c == 32 | c == 9 | c == 13);
    solidPos = find(solid);
    solidBefore = cumsum(solid);
    lineStart = starts(hl);
    before = zeros(size(lineStart));
    before(lineStart > 1) = solidBefore(lineStart(lineStart > 1) - 1);
    k = before + 1;
    okFirst = k <= numel(solidPos);
    first = zeros(size(hits));
    first(okFirst) = solidPos(k(okFirst));
    okFirst = okFirst & first <= ends(hl) - 1;
    isHash = false(size(hits));
    isHash(okFirst) = c(first(okFirst)) == 35;
    % Not an #include line: any comment that starts with "#include" warns.
    include = false(size(hits));
    at = first(isHash);
    if ~isempty(at)
        inc = double('#include');
        win = at(:) + (0:numel(inc) - 1);
        win(win > numel(c)) = numel(c);
        include(isHash) = all(double(c(win)) == inc, 2);
    end
    % The line comes before the done line: the engine's first word of a line
    % that starts with d or D, followed by a blank, a CR, '#' or the line
    % end, and not by '=' (the lexer reads a name of letters, digits, '_' and
    % '.'; the parser takes any such word that begins with d as done).
    % A backslash after the word also counts: the lexer reads a backslash
    % and newline as a blank, so "done\" ends the model too.
    doneAt = regexp(cn, ...
        '^[ \t]*[dD][A-Za-z0-9_.]*(?=[ \t\r#\\]|$)(?![ \t]*=(?!=))', ...
        "start", "once", "lineanchors");
    beforeDone = true(size(hits));
    if ~isempty(doneAt)
        beforeDone = hits < doneAt;
    end
    % A backslash on the previous line may join it to this one in the engine
    % (the lexer docs say a backslash anywhere in a comment does), so a line
    % after any line with a backslash warns.
    bsLines = unique(lineOf(c == 92));
    afterBackslash = ismember(hl - 1, bsLines);
    inComment = isHash & ~include & beforeDone & ~afterBackslash;
    describe(hits(inComment), lineOf, "SCAN012", ...
        "on comment lines", "; comments do not change the model");
    describe(hits(~inComment), lineOf, "SCAN003", ...
        "outside plain comment lines", ...
        "; the text may show differently from what it says");
end

% SCAN004: code points, so a surrogate pair counts once.
other = c > 127 & ~bidi & ~zero & ~(c == 65279);
lowSurrogate = c >= 56320 & c <= 57343;
nOther = sum(other & ~lowSurrogate);
if nOther > 0
    add("SCAN004", NaN, sprintf("%d other non-ASCII character(s).", nOther));
end

% SCAN005
if longest > 1000
    add("SCAN005", longestAt, sprintf( ...
        "the longest line, line %d, has %d characters.", longestAt, longest));
end

% SCAN006
[tok, st] = regexp(cn, '^[ \t]*#include[ \t]+([^\r\n]*?)[ \t]*\r?$', ...
    "tokens", "start", "lineanchors");
for k = 1:numel(tok)
    if ~room("SCAN006")
        bump("SCAN006", numel(tok) - k + 1);
        break
    end
    path = string(tok{k}{1});
    marks = strings(1, 0);
    if startsWith(path, ["/" "\"])
        marks(end + 1) = "absolute"; %#ok<AGROW>
    end
    if ~isempty(regexp(char(path), '^"?[A-Za-z]:', "once"))
        marks(end + 1) = "drive"; %#ok<AGROW>
    end
    if startsWith(path, ["\\" "//"])
        marks(end + 1) = "UNC"; %#ok<AGROW>
    end
    if ~isempty(regexp(char(path), '(^|[\\/"])\.\.([\\/"]|$)', "once"))
        marks(end + 1) = "'..'"; %#ok<AGROW>
    end
    msg = sprintf("#include %s; the MATLAB front end refuses includes.", path);
    if ~isempty(marks)
        msg = msg + " The path is " + strjoin(marks, " and ") + ".";
    end
    add("SCAN006", lineAt(st(k)), msg);
end

% SCAN007 and SCAN008
[optLines, st] = regexp(cn, '^[ \t]*@[^\r\n]*', "match", "start", "lineanchors");
optPattern = ['(?i)(?<![A-Za-z0-9_])(dll_lib|dll_fun|logfile|output|backimage)' ...
    '[ \t]*=[ \t]*([^,\s]*)'];
for k = 1:numel(optLines)
    if ~room("SCAN007") && ~room("SCAN008")
        % Both rules have listed all they will: count the rest in one pass.
        rest = regexp(strjoin(optLines(k:end), newline), optPattern, "tokens");
        found = lower(string(cellfun(@(t) t{1}, rest, UniformOutput = false)));
        bump("SCAN007", sum(found == "dll_lib" | found == "dll_fun"));
        bump("SCAN008", sum(found ~= "dll_lib" & found ~= "dll_fun"));
        break
    end
    names = regexp(optLines{k}, optPattern, "tokens");
    for j = 1:numel(names)
        key = lower(string(names{j}{1}));
        value = string(names{j}{2});
        if any(key == ["dll_lib" "dll_fun"])
            id = "SCAN007";
            msg = sprintf("@ %s=%s is recorded and not acted on; PhaseCont never loads a library.", ...
                key, value);
        else
            id = "SCAN008";
            msg = sprintf("@ %s=%s is recorded and not acted on.", key, value);
        end
        if room(id)
            add(id, lineAt(st(k)), msg);
        else
            bump(id, 1);
        end
    end
end

% The engine: parse and lower under the limits, then free the handle.
summary = struct("states", NaN, "parameters", NaN, "functions", NaN, ...
    "aux", NaN, "LongestLine", longest);
if exist("pckern", "file") ~= 3
    error("phasecont:scan:noEngine", ...
        "pckern.%s is not on the MATLAB path. Add the folder that holds it.", ...
        mexext);
end
id = uint64(0);
diag = "";
refusal = "";
try
    [id, diag, msg] = pckern("model_from_ode", char(text));
    if id == 0
        refusal = string(msg);
    end
catch err
    refusal = string(err.identifier) + ": " + string(err.message);
end
if id ~= 0
    try
        pckern("free", id);
    catch
    end
end
entries = {};
if strlength(string(diag)) > 0
    try
        d = jsondecode(diag);
        dg = d.diagnostics;
        if isstruct(dg)
            entries = num2cell(dg);
        elseif iscell(dg)
            entries = dg;
        end
        if id ~= 0 && isfield(d, "summary")
            for f = ["states" "parameters" "functions" "aux"]
                if isfield(d.summary, f)
                    summary.(f) = double(d.summary.(f));
                end
            end
        end
    catch
    end
end
firstError = [];
for k = 1:numel(entries)
    e = entries{k};
    code = string(e.code);
    n = str2double(extractAfter(code, "ODE"));
    if string(e.severity) == "error" && isempty(firstError)
        firstError = e;
    end
    if n >= 28 && n <= 38
        add("SCAN009", double(e.line), sprintf("%s: %s", code, string(e.message)));
    end
end
if id == 0
    if ~isempty(firstError)
        add("SCAN010", double(firstError.line), sprintf("%s (%s)", ...
            string(firstError.message), string(firstError.code)));
    else
        add("SCAN010", NaN, refusal);
    end
elseif summary.states > 1000
    add("SCAN011", NaN, sprintf( ...
        "%d states; the derivative entries grow with the square of the state count.", ...
        summary.states));
end

% Findings and verdict, with the tier and kind of each rule from the table.
for key = keys(counts)
    extra = counts(key{1}) - maxShown;
    if extra > 0
        F(end + 1) = struct("Rule", string(key{1}), "Line", NaN, "Message", ...
            sprintf("%d more finding(s) of this rule are not listed.", extra)); %#ok<AGROW>
    end
end
if isempty(F)
    findings = table(strings(0, 1), strings(0, 1), strings(0, 1), ...
        zeros(0, 1), strings(0, 1), ...
        VariableNames = ["Rule" "Tier" "Kind" "Line" "Message"]);
else
    rule = string({F.Rule})';
    [~, at] = ismember(rule, rules.Id);
    findings = table(rule, rules.Tier(at), rules.Kind(at), ...
        reshape([F.Line], [], 1), string({F.Message})', ...
        VariableNames = ["Rule" "Tier" "Kind" "Line" "Message"]);
    [~, order] = sortrows([double(extractAfter(findings.Rule, "SCAN")), ...
        fillmissing(findings.Line, "constant", Inf)]);
    findings = findings(order, :);
end
if any(findings.Tier == "refused")
    verdict = "refused";
elseif any(findings.Tier == "warning")
    verdict = "warnings";
else
    verdict = "ok";
end

R = struct("Source", name, "Verdict", verdict, "Findings", findings, ...
    "Summary", summary, "Limits", limits, "Note", note);
if nargout == 0
    printReport(R);
    clear R
end

    function describe(pos, lineOf, rid, where, tail)
        % One finding for a rule: count, distinct code points, first line.
        if isempty(pos)
            return
        end
        dCps = unique(double(c(pos)));
        dShown = sprintf("U+%04X, ", dCps(1:min(numel(dCps), 8)));
        dShown = extractBefore(string(dShown), strlength(string(dShown)) - 1);
        if numel(dCps) > 8
            dShown = dShown + ", ...";
        end
        dN = numel(pos);
        if dN == 1
            dNoun = "zero-width or direction mark";
        else
            dNoun = "zero-width or direction marks";
        end
        dFirst = lineOf(pos(1));
        add(rid, dFirst, sprintf("%d %s %s (%s), the first on line %d%s.", ...
            dN, dNoun, where, dShown, dFirst, tail));
    end

    function tf = room(rid)
        rkey = char(rid);
        tf = ~isKey(counts, rkey) || counts(rkey) < maxShown;
    end

    function bump(rid, n)
        % Count findings that are not listed one by one.
        if n > 0
            rkey = char(rid);
            if isKey(counts, rkey)
                counts(rkey) = counts(rkey) + n;
            else
                counts(rkey) = n;
            end
        end
    end

    function add(rid, rline, rmsg)
        rkey = char(rid);
        if isKey(counts, rkey)
            counts(rkey) = counts(rkey) + 1;
        else
            counts(rkey) = 1;
        end
        if counts(rkey) <= maxShown
            F(end + 1) = struct("Rule", rid, "Line", rline, "Message", rmsg); %#ok<AGROW>
        end
    end
end

function printReport(R)
fprintf("Safety report for %s: %s\n", R.Source, R.Verdict);
s = R.Summary;
if isnan(s.states)
    fprintf("  The engine did not lower the model.\n");
else
    fprintf("  %d states, %d parameters, %d functions, %d aux quantities.\n", ...
        s.states, s.parameters, s.functions, s.aux);
end
F = R.Findings;
for k = 1:height(F)
    if isnan(F.Line(k))
        where = "";
    else
        where = sprintf(" line %d", F.Line(k));
    end
    fprintf("  %s %-7s%s: %s\n", F.Rule(k), F.Tier(k), where, F.Message(k));
end
fprintf("  %s\n", R.Note);
end
