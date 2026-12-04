function problems = proofProblems(rows, proofs, lean)
% PROOFPROBLEMS The problems with the proof fields of the manifest rows.
%   P = figproof.internal.proofProblems(ROWS, PROOFS, LEAN) checks the proof
%   field of each row of ROWS (a cell array of manifest.json structs) against
%   PROOFS, the text of books/strogatz/PROOFS.md, and LEAN, a struct with the
%   string columns paths (relative to books/strogatz/lean, forward slashes)
%   and texts. P is a string column, one line per problem, empty when every
%   row passes. A done row must have proof; a blocked row may omit it.
arguments
    rows cell
    proofs (1,1) string
    lean (1,1) struct
end
problems = strings(0, 1);
tok = regexp(char(proofs), '^## (T\d+):', 'tokens', 'lineanchors');
known = string(cellfun(@(c) c{1}, tok, UniformOutput = false));
audit = lean.texts(lean.paths == "StrogatzProofs/Audit.lean");
for k = 1:numel(rows)
    r = rows{k};
    id = "manifest row " + k + " (figure " + string(r.figure) + "): ";
    if ~isfield(r, "proof")
        if string(r.state) == "done"
            problems(end + 1, 1) = id + "done row has no proof field"; %#ok<AGROW>
        end
        continue
    end
    p = r.proof;
    if ~isstruct(p) || ~isscalar(p) || ...
            ~isequal(sort(string(fieldnames(p)))', ["labels" "lean" "theorems"])
        problems(end + 1, 1) = id + "proof must have exactly the fields theorems, lean and labels"; %#ok<AGROW>
        continue
    end
    [theorems, ok1] = asStrings(p.theorems);
    [labels, ok2] = asStrings(p.labels);
    [names, ok3] = asStrings(p.lean);
    if ~(ok1 && ok2 && ok3)
        problems(end + 1, 1) = id + "theorems, lean and labels must be lists of strings"; %#ok<AGROW>
        continue
    end
    if isempty(theorems)
        problems(end + 1, 1) = id + "theorems is empty"; %#ok<AGROW>
    end
    for t = reshape(setdiff(theorems, known, "stable"), 1, [])
        problems(end + 1, 1) = id + "unknown theorem " + t; %#ok<AGROW>
    end
    for t = reshape(duplicates(theorems), 1, [])
        problems(end + 1, 1) = id + "duplicate theorem " + t; %#ok<AGROW>
    end
    if isempty(labels)
        problems(end + 1, 1) = id + "labels is empty"; %#ok<AGROW>
    end
    for b = reshape(setdiff(labels, ["L" "H" "C" "N"], "stable"), 1, [])
        problems(end + 1, 1) = id + "bad label " + b; %#ok<AGROW>
    end
    for b = reshape(duplicates(labels), 1, [])
        problems(end + 1, 1) = id + "duplicate label " + b; %#ok<AGROW>
    end
    hasL = any(labels == "L");
    if hasL && isempty(names)
        problems(end + 1, 1) = id + "label L needs a Lean theorem"; %#ok<AGROW>
    elseif ~hasL && ~isempty(names)
        problems(end + 1, 1) = id + "a Lean theorem needs the label L"; %#ok<AGROW>
    end
    for n = names'
        problems = [problems; leanProblems(id, n, lean, audit)]; %#ok<AGROW>
    end
end
end

function problems = leanProblems(id, name, lean, audit)
% The problems with one Lean name: its form, its file, its theorem and its
% line in Audit.lean.
problems = strings(0, 1);
tok = regexp(char(name), '^StrogatzProofs\.(F\d+_\d+_\d+)\.([A-Za-z_][\w'']*)$', 'tokens', 'once');
if isempty(tok)
    problems(end + 1, 1) = id + "Lean name " + name + " is not StrogatzProofs.F<a>_<b>_<c>.<theorem>";
    return
end
path = "StrogatzProofs/Figures/" + tok{1} + ".lean";
short = string(tok{2});
file = lean.texts(lean.paths == path);
if isempty(file)
    problems(end + 1, 1) = id + "Lean file " + path + " is missing";
else
    pattern = "(?<![\w.'])theorem\s+(" + regexptranslate("escape", short) + "|" + ...
        regexptranslate("escape", name) + ")(?![\w.'])";
    if isempty(regexp(char(file), char(pattern), "once"))
        problems(end + 1, 1) = id + "no theorem " + short + " in " + path;
    end
end
pattern = "(?<![\w.'])" + regexptranslate("escape", name) + "(?![\w.'])";
if isempty(audit) || isempty(regexp(char(audit), char(pattern), "once"))
    problems(end + 1, 1) = id + name + " is not in StrogatzProofs/Audit.lean";
end
end

function [s, ok] = asStrings(x)
% X as a string column when it is a JSON list of strings. An empty list
% decodes as [], a list as a cell array; a JSON string decodes as char and
% is not a list.
ok = true;
if isnumeric(x) && isempty(x)
    s = strings(0, 1);
elseif iscellstr(x) || isstring(x)
    s = reshape(string(x), [], 1);
else
    s = strings(0, 1);
    ok = false;
end
end

function d = duplicates(s)
% The entries of S that appear more than once, each once, in first-seen order.
d = strings(0, 1);
for k = 1:numel(s)
    if sum(s == s(k)) > 1 && ~any(d == s(k))
        d(end + 1, 1) = s(k); %#ok<AGROW>
    end
end
end
