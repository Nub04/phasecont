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
%   limits (the engine call allocates the model, the scan reads the @
%   options the engine recorded and the refusal the engine would give at
%   compile, and frees the model at once). On a
%   typical model it takes about as long as loading it.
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
%     SCAN002 warning  bidirectional control character (U+061C, U+202A to
%                      U+202E, U+2066 to U+2069)
%     SCAN003 warning  zero-width or direction mark (U+200B to U+200F, U+FEFF
%                      anywhere but the first character) that is not on a
%                      plain comment line, or a line separator (U+0085, U+2028,
%                      U+2029) on any line: an editor may show a line there
%                      that the engine does not read as one. One finding: the
%                      count, the distinct code points and the first line
%     SCAN004 info     count of other non-ASCII characters. For a file that
%                      is not valid UTF-8 the row also says so: the bytes
%                      that do not fit are replaced, the model loads and
%                      phasecont.Model warns
%     SCAN005 info     a line of more than 1000 characters
%     SCAN006 warning  #include line; the MATLAB front end refuses includes
%     SCAN007 warning  @ option dll_lib or dll_fun (recorded, not acted on),
%                      from lines that start with @ and from the options
%                      the engine recorded (no line for those, for example
%                      an option on a line joined by a backslash); also a
%                      row with no line when the engine's options cannot
%                      be read
%     SCAN008 info     @ option logfile, output or backimage (recorded, not
%                      acted on), found like SCAN007
%     SCAN009 warning  statement the engine does not support (ODE0028 to
%                      ODE0038), or a count of diagnostics the engine left
%                      out of its list of 1000
%     SCAN010 refused  the engine refused the model: a parse error, a limit
%                      (lines, tokens, tables, table points, inlining work),
%                      text over 16 MiB, a UTF-16 file or an internal
%                      error. The row gives the first error, or the error of
%                      the line or token limit when there is one
%     SCAN011 warning  more than 1000 states
%     SCAN012 info     the zero-width and direction marks of SCAN003, not the line
%                      separators, on a '#' comment line (first non-blank
%                      character '#', not an #include line, before the done
%                      line, previous line without a backslash). One
%                      finding, like SCAN003
%     SCAN013 refused  the engine parses and lowers the model but refuses to
%                      build it with any evaluator: a formula table that
%                      reads a parameter (phasecont:engine:badProblem) or a
%                      delay model that reads t
%                      (phasecont:engine:nonAutonomous). The row gives the
%                      message phasecont.Model raises
%
%   What "ok" covers. It means the text checks found nothing, the engine
%   parses and lowers the model within its limits, and the engine has no
%   refusal for the model itself at compile (SCAN013). It says nothing about
%   the evaluator: the fallback evaluator can still refuse a model whose
%   expanded work is over its limit, which the JIT runs, and the scan says
%   nothing about running the model.
%
%   Errors. Only bad input throws: phasecont:scan:noFile for a file that does
%   not exist, phasecont:scan:badInput for no input or for both a file and
%   Text, and phasecont:session:badFile for a .json file that is not a
%   session. A model the engine refuses is a finding, not an error.
%
%   Example
%     R = phasecont.scanModel(Text = "x'=-x");
%     R.Verdict
%
%   See also phasecont.Model.

% Timing, over 104 typical models on the development machine: a median of
% 9.5 ms, against 6.6 ms for phasecont.Model.
% The limit values are not confirmed by the project owner, except the token
% limit (2000000 tokens, confirmed on 2026-12-04) and the line limit (100000
% lines, confirmed on 2026-12-05).

arguments
    source (1,1) string = ""
    options.Text (1,1) string = missing
end

limits = struct("Tables", 10000, "TablePoints", 4000000, ...
    "InlineWork", 5000000, "TableEvaluations", 750000000, ...
    "TextBytes", 16 * 1024 * 1024);
note = "ok covers parse and lowering within the limits and the engine's " + ...
    "refusals of the model at compile (SCAN013), not the evaluator or running the model.";

% A missing name is no name, as a missing Text is no text.
if ismissing(source)
    source = "";
end
problem = "";
if ~ismissing(options.Text)
    if strlength(source) > 0
        phasecont.internal.displayError("phasecont:scan:badInput", ...
            "Give a file or Text, not both.");
    end
    text = options.Text;
    name = "text";
elseif strlength(source) == 0
    phasecont.internal.displayError("phasecont:scan:badInput", ...
        "Give a file name or Text = model text.");
else
    name = source;
    % The name is resolved as phasecont.Model resolves it.
    full = phasecont.internal.absolutePath(source);
    if ~isfile(full)
        phasecont.internal.displayError("phasecont:scan:noFile", "Cannot read ""%s"": no such file.", ...
            source);
    end
    if endsWith(source, ".json", IgnoreCase = true)
        S = phasecont.internal.sessionCodec.readFile(full);
        text = string(S.Model.Source);
    else
        [text, problem] = phasecont.internal.readModel(full);
    end
end

rules = phasecont.internal.scanRules();
F = struct("Rule", {}, "Line", {}, "Message", {});
counts = containers.Map("KeyType", "char", "ValueType", "double");
maxShown = 20;

c = char(text);
% One uint8 of flags per character, set with bitor and read with bitand, in
% place of one logical array per class: 1 byte a character for all of them.
NL = uint8(1);      % a line break
BIDI = uint8(2);    % a bidirectional control (SCAN002)
ZERO = uint8(4);    % a zero-width or direction mark (SCAN003, SCAN012)
SEP = uint8(8);     % U+0085, U+2028 or U+2029 (SCAN003)
% The engine's lexer ends a line at LF, at CRLF and at a CR that no LF
% follows, so a lone CR is a line break here too.
lf = c == 10;
flags = uint8(lf | (c == 13 & ~[lf(2:end), false]));
lf = [];
flags = bitor(flags, bitshift(uint8(c == 1564 | (c >= 8234 & c <= 8238) | ...
    (c >= 8294 & c <= 8297)), 1));
flags = bitor(flags, bitshift(uint8((c >= 8203 & c <= 8207) | c == 65279), 2));
flags = bitor(flags, bitshift(uint8(c == 133 | c == 8232 | c == 8233), 3));
% The lexer skips a U+FEFF at the very start of the text, so the patterns
% that look at the start of a line see a blank there, and it is no mark.
bomAtStart = ~isempty(c) && c(1) == 65279;
if bomAtStart
    flags(1) = bitand(flags(1), bitcmp(ZERO));
end
% cn is c with each lone CR turned into LF (same length and positions), for
% the line-anchored regexps.
cn = c;
cn(bitand(flags, NL) ~= 0) = newline;
if bomAtStart
    cn(1) = ' ';
end
% Line breaks as uint32 positions; a line number is found by binary search
% over them (linesOf), not from a running count over the whole text.
nl = uint32(find(bitand(flags, NL)));
lineAt = @(pos) linesOf(nl, pos);
% Line lengths: the gaps between line breaks. A line of a CRLF file does
% not count its carriage return.
lens = diff([uint32(0), nl, uint32(numel(c) + 1)]) - 1;
ends = [nl, uint32(numel(c) + 1)];
filled = lens > 0;
cr = false(size(lens));
cr(filled) = c(ends(filled) - 1) == 13;
ends = []; filled = [];
lens = lens - uint32(cr);
cr = [];
[longest, longestAt] = max(lens);
longest = double(longest);
lens = [];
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
hits = find(bitand(flags, BIDI));
for p = hits(1:min(numel(hits), maxShown))
    add("SCAN002", lineAt(p), sprintf( ...
        "bidirectional control character U+%04X on line %d; the text may show differently from what it says.", ...
        double(c(p)), lineAt(p)));
end
bump("SCAN002", numel(hits) - min(numel(hits), maxShown));
% SCAN003 and SCAN012: one finding each, with the count, the distinct code
% points and the first line. A mark on a '#' comment line is info (SCAN012).
% A line separator always warns: the text after it may look like a line.
% Everything else stays a warning: when unsure, warn. All of it is vectorised
% over the text; no loop runs over characters or lines.
hits = find(bitand(flags, bitor(ZERO, SEP)));
if ~isempty(hits)
    hl = linesOf(nl, hits);
    % A '#' line: the first character that is not a blank (space, tab, CR;
    % cn has a blank for a BOM at the start) is '#'. Not an #include line:
    % any comment that starts with "#include" warns.
    isHash = ismember(hl, linesOf(nl, ...
        regexp(cn, '^[ \t\r]*#', "end", "lineanchors")));
    include = ismember(hl, linesOf(nl, ...
        regexp(cn, '^[ \t\r]*#include', "end", "lineanchors")));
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
    bsLines = unique(linesOf(nl, find(c == 92)));
    afterBackslash = ismember(hl - 1, bsLines);
    inComment = isHash & ~include & beforeDone & ~afterBackslash & ...
        bitand(flags(hits), SEP) == 0;
    describe(hits(inComment), "SCAN012", ...
        "on comment lines", "; comments do not change the model");
    describe(hits(~inComment), "SCAN003", ...
        "outside plain comment lines", ...
        "; the text may show differently from what it says");
end

% SCAN004: code points, so a surrogate pair counts once.
nOther = nnz(c > 127 & bitand(flags, bitor(bitor(BIDI, ZERO), SEP)) == 0 & ...
    c ~= 65279 & ...
    ~(c >= 56320 & c <= 57343));
flags = [];
if nOther > 0
    replaced = "";
    if problem == "notUtf8"
        replaced = " The file is not valid UTF-8: the bytes that do not fit were replaced.";
    end
    add("SCAN004", NaN, sprintf("%d other non-ASCII character(s).%s", nOther, replaced));
end

% SCAN005
if longest > 1000
    add("SCAN005", longestAt, sprintf( ...
        "the longest line, line %d, has %d characters.", longestAt, longest));
end

% SCAN006: the starts and ends of every #include line, and the path of the
% first 20 only.
incPattern = '^[ \t]*#include[ \t]+([^\r\n]*?)[ \t]*\r?$';
[st, en] = regexp(cn, incPattern, "start", "end", "lineanchors");
for k = 1:min(numel(st), maxShown)
    tok = regexp(cn(st(k):en(k)), incPattern, "tokens", "once");
    path = string(tok{1});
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
bump("SCAN006", numel(st) - min(numel(st), maxShown));

% SCAN007 and SCAN008, from the text: the options on lines that start with
% '@'. The work is two regexps and does not grow with the number of
% findings: the '@' lines are taken out of the text, each with the line
% break after it so that no match runs from one line into the next, one
% pattern finds every option on them, and only the first 20 of each rule
% are read for their names and values. optAt maps a position in optText
% back to the text.
optPattern = ['(?i)(?<![A-Za-z0-9_])(dll_lib|dll_fun|logfile|output|backimage)' ...
    '[ \t]*=[ \t]*([^,\s]*)'];
[os, oe] = regexp(cn, '^[ \t]*@[^\r\n]*', "start", "end", "lineanchors");
optAt = zeros(1, 0);
if ~isempty(os)
    % +1 where an '@' line starts and -1 after it ends; the running sum is
    % 1 on the line. The lines do not overlap, so int8 holds the sum.
    edge = zeros(1, numel(cn) + 1, "int8");
    edge(os) = 1;
    edge(oe + 1) = edge(oe + 1) - 1;
    keep = cumsum(edge(1:end - 1)) > 0;
    edge = [];
    % The character after each line is a line break, CR or LF.
    keep(oe(oe < numel(cn)) + 1) = true;
    optAt = find(keep);
    keep = [];
end
optText = cn(optAt);
[ms, me] = regexp(optText, optPattern, "start", "end");
isDll = optText(ms) == 'd' | optText(ms) == 'D';
for rid = ["SCAN007" "SCAN008"]
    if rid == "SCAN007"
        sel = find(isDll);
    else
        sel = find(~isDll);
    end
    for q = sel(1:min(numel(sel), maxShown))
        p = ms(q);
        tokens = regexp(optText(p:me(q)), optPattern, "tokens", "once");
        key = lower(string(tokens{1}));
        value = string(tokens{2});
        if rid == "SCAN007"
            msg = sprintf("@ %s=%s is recorded and not acted on; PhaseCont never loads a library.", ...
                key, value);
        else
            msg = sprintf("@ %s=%s is recorded and not acted on.", key, value);
        end
        add(rid, lineAt(optAt(p)), msg);
    end
    bump(rid, numel(sel) - min(numel(sel), maxShown));
end

% The engine: parse and lower under the limits, then free the handle.
summary = struct("states", NaN, "parameters", NaN, "functions", NaN, ...
    "aux", NaN, "LongestLine", longest);
if ~phasecont.internal.hasGateway()
    phasecont.internal.displayError("phasecont:scan:noEngine", ...
        "The PhaseCont engine (pckern.%s) was not found. Reinstall the toolbox.", ...
        mexext);
end
id = uint64(0);
diag = "";
refusal = "";
engineOptions = struct("name", {}, "value", {});
infoError = "";
compileRefusal = [];
try
    [id, diag, msg] = phasecont.internal.gateway("model_from_ode", char(text));
    % Frees id when this function ends early, by an error or by Ctrl+C, which a
    % try block does not catch.
    guard = onCleanup(@() freeScanned(id));
    if id == 0
        refusal = string(msg);
    end
catch err
    refusal = string(err.identifier) + ": " + string(err.message);
end
if id ~= 0
    % The @ options the engine recorded, which the text pass can miss: an
    % option on a line that a backslash joins to an '@' line, for example.
    try
        info = jsondecode(phasecont.internal.gateway("model_info", id));
        if isfield(info, "options") && ~isempty(info.options)
            opts = info.options;
            if iscell(opts)
                opts = [opts{:}];
            end
            engineOptions = struct("name", {opts.name}, "value", {opts.value});
        end
        % The refusal model_compile gives for this model whatever the
        % evaluator, which the engine decides with the check it compiles with.
        if isfield(info, "compile_refusal") && ~isempty(info.compile_refusal)
            compileRefusal = info.compile_refusal;
        end
    catch err
        infoError = string(err.message);
    end
    delete(guard);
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
        if isfield(d, "omitted") && double(d.omitted) > 0
            add("SCAN009", NaN, sprintf( ...
                "the engine passed on %d diagnostics and left out %d more; a statement it does not support may be among those left out.", ...
                numel(entries), double(d.omitted)));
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
    % The first error, or the error of a cap that stopped the lexer
    % (ODE0079, ODE0080), which says why the model is refused.
    if string(e.severity) == "error" && (isempty(firstError) || ...
            (any(code == ["ODE0079" "ODE0080"]) && ...
            ~any(string(firstError.code) == ["ODE0079" "ODE0080"])))
        firstError = e;
    end
    if n >= 28 && n <= 38
        add("SCAN009", double(e.line), sprintf("%s: %s", code, ...
            phasecont.internal.diagnosticText(e)));
    end
end
engineKeys = ["dll_lib" "dll_fun" "logfile" "output" "backimage"];
if ~isempty(engineOptions)
    engineNames = lower(string({engineOptions.name}));
    engineOptions = engineOptions(ismember(engineNames, engineKeys));
end
for k = 1:numel(engineOptions)
    key = lower(string(engineOptions(k).name));
    value = string(engineOptions(k).value);
    % Listed already when the text pass found the same pair: the key in any
    % case, the value in its own case, followed by what ends a value in the
    % text pass or by the backslash where the engine ends it.
    pairPattern = ['(?i)(?<![A-Za-z0-9_])' regexptranslate("escape", char(key)) ...
        '[ \t]*=[ \t]*(?-i)' regexptranslate("escape", char(value)) '(?=[,\s\\]|$)'];
    if ~isempty(regexp(optText, pairPattern, "once"))
        continue
    end
    if startsWith(key, "dll")
        rid = "SCAN007";
        msg = sprintf("@ %s=%s is recorded and not acted on; PhaseCont never loads a library. The engine reads it in an @ statement that the text checks do not see, such as one joined over lines by a backslash.", ...
            key, value);
    else
        rid = "SCAN008";
        msg = sprintf("@ %s=%s is recorded and not acted on. The engine reads it in an @ statement that the text checks do not see, such as one joined over lines by a backslash.", ...
            key, value);
    end
    add(rid, NaN, msg);
end
if strlength(infoError) > 0
    add("SCAN007", NaN, "the @ options the engine recorded could not be read (" + ...
        infoError + "); an option in a statement joined over lines may be missing from this report.");
end
if id == 0
    if problem == "utf16"
        add("SCAN010", NaN, "the file is UTF-16 text; save it as UTF-8.");
    elseif ~isempty(firstError)
        add("SCAN010", double(firstError.line), sprintf("%s (%s)", ...
            phasecont.internal.diagnosticText(firstError), string(firstError.code)));
    else
        add("SCAN010", NaN, phasecont.internal.noiseNote(refusal));
    end
elseif summary.states > 1000
    add("SCAN011", NaN, sprintf( ...
        "%d states; the derivative entries grow with the square of the state count.", ...
        summary.states));
end
if ~isempty(compileRefusal)
    switch double(compileRefusal.code)
        case 6
            refusalId = "phasecont:engine:badProblem";
        case 7
            refusalId = "phasecont:engine:nonAutonomous";
        otherwise
            refusalId = sprintf("code %d", double(compileRefusal.code));
    end
    add("SCAN013", NaN, sprintf("%s (%s)", string(compileRefusal.message), refusalId));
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

    function describe(pos, rid, where, tail)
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
        nSep = nnz(bitand(flags(pos), SEP));
        if nSep > 0
            if nSep < dN
                dNoun = "marks and line separators";
            elseif dN == 1
                dNoun = "line separator";
            else
                dNoun = "line separators";
            end
            tail = "; an editor may show what follows a line separator as " + ...
                "a line of its own, but the engine does not end a line there";
        end
        dFirst = lineAt(pos(1));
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

function freeScanned(id)
% Frees the engine model id of a scan; 0 is a refused model.
if id ~= 0
    try
        phasecont.internal.gateway("free", id);
    catch
    end
end
end

function L = linesOf(nl, pos)
% LINESOF The line of each position in pos: one more than the number of line
% breaks nl (sorted positions) before it. A binary search, so no array the
% length of the text is made.
if isempty(nl)
    L = ones(size(pos));
else
    L = discretize(double(pos), [-Inf, double(nl) + 0.5, Inf]);
end
end

function printReport(R)
% The returned R stays exact. Only the printed text is neutralised, since
% fprintf shows <a href> markup as a live link in the Command Window.
fprintf("Safety report for %s: %s\n", phasecont.internal.displayText(R.Source), R.Verdict);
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
    fprintf("  %s %-7s%s: %s\n", F.Rule(k), F.Tier(k), where, ...
        phasecont.internal.displayText(F.Message(k)));
end
fprintf("  %s\n", R.Note);
end
