function [names, values, lineOf] = readAssignments(lines, label, atZero, numbers)
%READASSIGNMENTS Read `name = value` entries of a value box. Internal.
%   [NAMES, VALUES, LINEOF] = phasecont.internal.readAssignments(LINES,
%   LABEL, ATZERO) reads the string column LINES. LINEOF holds the line of
%   each entry. A line holds entries separated by blanks, commas or
%   semicolons, and # and % start a comment. With ATZERO true an entry may
%   be written name(0) = value. NUMBERS holds the line numbers that the
%   messages give, 1 to numel(LINES) when it is left out.
%
%   A value is constant arithmetic: numbers in the form the .ode lexer
%   reads, pi, + - * / ^, parentheses and a minus sign. It gives the double
%   that MATLAB gives for the same text, so ^ is left to right and binds
%   tighter than a minus sign in front of it. A value may not start with
%   "+". Nothing is evaluated by MATLAB itself.
%
%   Raises phasecont:app:badAssignment with LABEL, the line and an example.
arguments
    lines (:,1) string
    label (1,1) string
    atZero (1,1) logical
    numbers (:,1) double = (1:numel(lines)).'
end
names = strings(0, 1);
values = zeros(0, 1);
lineOf = zeros(0, 1);
for k = 1:numel(lines)
    text = char(regexprep(lines(k), '[%#].*$', ''));
    [tok, from, to] = regexp(text, ...
        '(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?|[A-Za-z_][A-Za-z0-9_]*|\S', ...
        'match', 'start', 'end');
    n = numel(tok);
    at = 1;
    first = 1;
    while at <= n
        first = at;
        if any(strcmp(tok{at}, {',', ';'}))
            fail("an entry between two separators is empty");
        end
        if isempty(regexp(tok{at}, '^[A-Za-z_]', 'once'))
            if at > 1 && strcmp(tok{at - 1}, ',') ...
                    && ~isempty(regexp(tok{at}, '^\.?\d', 'once'))
                fail("a decimal takes a point, as in 1.5");
            end
            if isstrprop(tok{at}(1), 'alpha')
                fail("a name takes only a to z, digits and _: spell a " + ...
                    "Greek letter, as in lambda");
            end
            fail("a name is expected");
        end
        name = string(tok{at});
        at = at + 1;
        if startsWith(name, "_")
            fail("a name starts with a letter");
        end
        if peek("(")
            if ~atZero
                fail("name(0) is for initial values only");
            end
            at = at + 1;
            take("0", "only name(0) can be written with parentheses");
            take(")", "only name(0) can be written with parentheses");
        end
        take("=", "expected name = value");
        if at > n
            fail("the value is missing");
        end
        if strcmp(tok{at}, '+')
            fail("write the value without the leading +");
        end
        v = sumOf(0);
        if ~isreal(v) || ~isfinite(v)
            fail("the value is not a finite number");
        end
        names(end+1, 1) = name; %#ok<AGROW>
        values(end+1, 1) = v; %#ok<AGROW>
        lineOf(end+1, 1) = numbers(k); %#ok<AGROW>
        if peek("pi") && (at == n || ~strcmp(tok{at + 1}, '='))
            fail("write * before pi, as in 2*pi");
        end
        if peek(",") || peek(";")
            at = at + 1;
        elseif at <= n && (from(at) == to(at - 1) + 1 ...
                || isempty(regexp(tok{at}, '^[A-Za-z_]', 'once')))
            fail("the value ends before """ + tok{at} + """");
        end
    end
end

    function tf = peek(word)
        tf = at <= n && strcmp(tok{at}, word);
    end

    function take(word, reason)
        if ~peek(word)
            fail(reason);
        end
        at = at + 1;
    end

    function v = sumOf(depth)
        v = termOf(depth);
        while peek("+") || peek("-")
            minus = peek("-");
            at = at + 1;
            if minus
                v = v - termOf(depth);
            else
                v = v + termOf(depth);
            end
        end
    end

    function v = termOf(depth)
        v = signedOf(depth);
        while peek("*") || peek("/")
            over = peek("/");
            at = at + 1;
            if over
                v = v / signedOf(depth);
            else
                v = v * signedOf(depth);
            end
        end
    end

    function v = signedOf(depth)
        % A sign binds looser than ^, and ^ is applied left to right.
        sgn = signs();
        v = primaryOf(depth);
        while peek("^")
            at = at + 1;
            of = signs();
            v = v ^ (of * primaryOf(depth));
            if ~isreal(v)
                fail("the value is not a real number");
            end
        end
        v = sgn * v;
    end

    function s = signs()
        s = 1;
        while peek("+") || peek("-")
            if peek("-")
                s = -s;
            end
            at = at + 1;
        end
    end

    function v = primaryOf(depth)
        if at > n
            fail("the value is not complete");
        end
        word = tok{at};
        at = at + 1;
        if strcmp(word, '(')
            if depth >= 100
                fail("too many parentheses");
            end
            v = sumOf(depth + 1);
            take(")", "a ( is not closed");
        elseif strcmp(word, 'pi')
            v = pi;
        elseif ~isempty(regexp(word, '^\.?\d', 'once'))
            v = str2double(word);
        elseif ~isempty(regexp(word, '^[A-Za-z_]', 'once'))
            if numel(word) > 20
                word = [word(1:17) '...'];
            end
            fail("""" + word + """ is not a number; only pi is known here");
        elseif strcmp(word, char(8722))
            fail("type a plain - for a minus");
        else
            fail("""" + word + """ is not expected");
        end
    end

    function fail(reason)
        % The entry that could not be read, up to the next separator.
        entry = "";
        if first <= n
            rest = text(from(first):end);
            entry = strtrim(string(regexp(rest, '^[^,;]*', 'match', 'once')));
        end
        % A character that a paste brings along looks like the one to type.
        if any(ismember(text, char(8208:8213)))
            reason = "that is a dash: type a plain - for a minus";
        elseif any(ismember(text, char([215 183 8727 8901])))
            reason = "type * for times";
        elseif any(ismember(text, char([160 8192:8203 8239 65279])))
            reason = "an invisible space came with the paste: type a plain blank";
        end
        if strlength(entry) > 60
            entry = extractBefore(entry, 58) + "...";
        end
        if entry ~= ""
            reason = "cannot read """ + entry + """: " + reason;
        end
        phasecont.internal.displayError("phasecont:app:badAssignment", ...
            "%s", sprintf("%s, line %d: %s. " + ...
            "Write numbers, + - * / ^, parentheses and pi, " + ...
            "for example a = 2*pi/3.", label, numbers(k), reason));
    end
end
