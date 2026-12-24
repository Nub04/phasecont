function warnStart(first, bounds, inBatch)
%WARNSTART Warn about the start of continuation runs. Internal.
%   phasecont.internal.warnStart(FIRST, BOUNDS, INBATCH) takes the first
%   branch of every run and the Bounds option of every run, two cells of the
%   same size. It warns about two things:
%     phasecont:continuation:notHopf             the engine said that the
%                                                start of a cycle run is not
%                                                a Hopf point
%     phasecont:continuation:startOutsideBounds  the start lies outside
%                                                Bounds and the run stopped
%                                                on them at its first point
%   With INBATCH true each kind is warned once, for all runs that have it,
%   and the text names those runs. The branches are not changed.
ids = ["phasecont:continuation:notHopf" "phasecont:continuation:startOutsideBounds"];
n = numel(first);
kinds = zeros(1, n, "uint8");   % bit k-1 is set when run j has kind k
texts = strings(numel(ids), n);   % "" where a run does not have the kind
for j = 1:n
    if isempty(first{j})
        continue
    end
    texts(:, j) = [notHopf(first{j}); outside(first{j}, bounds{j})];
    for k = 1:numel(ids)
        if strlength(texts(k, j)) > 0
            kinds(j) = bitset(kinds(j), k);
        end
    end
end
for k = 1:numel(ids)
    runs = find(bitget(kinds, k));
    if isempty(runs)
        continue
    end
    text = texts(k, runs(1));
    if inBatch
        list = compose("%d", runs(1:min(end, 8)));
        if numel(runs) > 8
            list(end+1) = "...";
        end
        word = "jobs ";
        if isscalar(runs)
            word = "job ";
        end
        text = sprintf("In %d of %d runs (%s%s). In job %d: %s", numel(runs), n, ...
            word, strjoin(list, ", "), runs(1), text);
    end
    phasecont.internal.displayWarning(ids(k), "%s", text);
end
end

function text = notHopf(br)
% The engine puts this warning on a branch of cycles whose start is not a
% Hopf point (crates/pc-engine/src/cycle/continuation.rs). Its wording is
% read here and nowhere else.
text = "";
hit = regexp(br.Warnings, ...
    "^the start is not a Hopf point to 1e-6: the closest pair is (\S+) \+- (\S+) i$", ...
    "tokens", "once");
if ~iscell(hit)
    hit = {hit};
end
hit = hit(~cellfun(@isempty, hit));
if isempty(hit)
    return
end
pair = str2double(string(hit{1}));
text = sprintf("The start is not a Hopf point: its closest pair of eigenvalues " ...
    + "is %g +- %g i, and at a Hopf point the real part is 0. The branch of " ...
    + "cycles may belong to another point. Start from an H point of an " ...
    + "equilibrium branch, one of br.points(""H"").", pair(1), pair(2));
end

function text = outside(br, bounds)
% A run whose first point lies outside Bounds keeps that point and stops.
% The engine adds no warning. A start inside Bounds or on a bound can also
% give one point (it leaves at once, or the first orbit of a cycle run lands
% outside), and it is not reported.
text = "";
if isempty(bounds) || br.Stop ~= "Bounds" || size(br.Alpha, 1) ~= 1
    return
end
bounds = double(bounds);   % beside int32 bounds the start would be rounded
% A curve has its bounds on the second free parameter.
value = br.Alpha(1, end);
given = br.P(br.FreeIndex(end));
if (value >= bounds(1) && value <= bounds(2)) ...
        || (given >= bounds(1) && given <= bounds(2))
    return
end
shown = compose("%.15g", [value bounds(1) bounds(2)]);
if any(shown(2:3) == shown(1))
    % A rounding step past a bound: print as many digits as tell them apart.
    shown = arrayfun(@exact, [value bounds(1) bounds(2)]);
end
text = sprintf("The start lies outside Bounds: the first point has %s = %s, outside " ...
    + "[%s %s], so the branch has one point. Change Bounds or the start.", ...
    br.Free(end), shown);
end

function s = exact(v)
% The shortest of 15 to 17 digits that reads back as V.
for digits = 15:17
    s = string(sprintf("%.*g", digits, v));
    if str2double(s) == v
        return
    end
end
end
