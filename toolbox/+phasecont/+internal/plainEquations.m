function lines = plainEquations(lines)
%PLAINEQUATIONS Rewrite common spellings of equations to .ode text. Internal.
%   LINES = phasecont.internal.plainEquations(LINES) takes the lines of the
%   Equations box. It changes only spellings with one meaning:
%     a % comment (not the marks of an array block, %[ ... %, and not the
%       % of a table line, table NAME % ...)
%     semicolons at the end of a line
%     x'(t) = ... and dx(t)/dt = ... on the left
%     x(t) on the right, for a state x (one with x', dx/dt or x(t+1))
%     .^ .* ./
%     the minus, middle dot, times sign and the raised 2 and 3 characters
%       (a raised digit with a digit after it, a power before it or (t...)
%       after it has no single reading and is left for the parser to refuse)
%   A dropped part is left as blanks where it can be, so the columns of the
%   messages still match the box. Lines are not added or removed, and the .ode
%   parser is not changed.
arguments
    lines (:,1) string
end
block = any(startsWith(strtrim(lines), "%["));
for k = 1:numel(lines)
    lines(k) = tidy(lines(k), block);
end

% The states, to read x(t) on the right as x.
states = strings(0, 1);
left = ["^\s*([a-z_]\w*)'\s*=", "^\s*d([a-z_]\w*)\s*/\s*dt\s*=", ...
    "^\s*([a-z_]\w*)\s*\(\s*t\s*\+\s*1\s*\)\s*="];
for k = 1:numel(lines)
    for p = left
        tok = regexpi(lines(k), p, "tokens", "once");
        if ~isempty(tok)
            states(end+1, 1) = lower(tok(1)); %#ok<AGROW>
        end
    end
end
states = unique(states);
for k = 1:numel(lines)
    at = strfind(lines(k), "=");
    if isempty(at) || startsWith(strtrim(lines(k)), "#")
        continue
    end
    head = extractBefore(lines(k), at(1) + 1);
    rest = extractAfter(lines(k), at(1));
    for s = reshape(states, 1, [])
        [from, to] = regexpi(rest, "(?<![A-Za-z0-9_])" + s + "\s*\(\s*t\s*\)", ...
            "start", "end");
        text = char(rest);
        for j = 1:numel(from)
            word = regexp(text(from(j):to(j)), '^\w+', "match", "once");
            text(from(j):to(j)) = pad(word, to(j) - from(j) + 1);
        end
        rest = string(text);
    end
    lines(k) = head + rest;
end
end

function line = tidy(line, block)
% The rewrites of one line.
trimmed = strtrim(line);
if ~(block && (startsWith(trimmed, "%[") || trimmed == "%"))
    % The first % of a table line is part of the statement; the word may
    % be shortened to its first letter, as XPP reads it.
    keep = regexp(line, "^\s*t[A-Za-z_]*\s+[A-Za-z_]\w*\s*%", ...
        "match", "once", "ignorecase");
    if ismissing(keep)
        keep = "";
    end
    line = keep + regexprep(extractAfter(line, strlength(keep)), "%.*$", "");
end
code = char(line);
note = '';
hash = find(code == '#', 1);
if ~isempty(hash)
    note = code(hash:end);
    code = code(1:hash-1);
end
code(code == char(8722)) = '-';
code(code == char(183) | code == char(215)) = '*';
code = powers(code);
code = regexprep(code, '\.([\^*/])', ' $1');
code = regexprep(code, '(;\s*)+$', '');
% x'(t) = and dx(t)/dt = on the left.
[from, to] = regexp(code, '(?<=^\s*[A-Za-z_]\w*'')\s*\(\s*t\s*\)(?=\s*=)', ...
    "start", "end", "once");
if ~isempty(from)
    code(from:to) = ' ';
end
[tok, from, to] = regexp(code, ...
    '^\s*(d[A-Za-z_]\w*)\s*\(\s*t\s*\)\s*/\s*dt(?=\s*=)', ...
    "tokens", "start", "end", "once");
if ~isempty(from)
    left = [char(tok{1}) '/dt'];
    code(from:to) = pad(left, to - from + 1);
end
line = string([code note]);
end

function code = powers(code)
% x with a raised 2 or 3 is x^2 or x^3. One that follows an exponent, such as
% a^b and then a raised 2, one in front of a digit and one in front of (t),
% such as x2(t-1) for a delay, have two readings and are left alone. A name or
% a ( right after it is a factor, so a * goes between them: without it the
% letters e1 would read as a part of the number.
for k = fliplr(find(code == char(178) | code == char(179)))
    before = code(1:k-1);
    after = code(k+1:end);
    if isempty(regexp(before, '[A-Za-z0-9_)]$', 'once')) ...
            || ~isempty(regexp(before, '(\^|\*\*)\s*([A-Za-z0-9_.]*|\([^()]*\))$', 'once')) ...
            || ~isempty(regexp(after, '^([0-9.]|\s*\(\s*t\s*[-+)])', 'once'))
        continue
    end
    times = '';
    if ~isempty(regexp(after, '^[A-Za-z_(]', 'once'))
        times = '*';
    end
    code = [before '^' char('2' + (code(k) == char(179))) times after];
end
end
