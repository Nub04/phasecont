function warnEnd(runs, inBatch)
%WARNEND Warn about runs that ended early or carry engine warnings. Internal.
%   phasecont.internal.warnEnd(RUNS, INBATCH) takes a cell with the branches
%   of every run and issues at most one warning,
%   phasecont:continuation:checkBranch, for a branch that stopped with
%   StepTooSmall, Singular or an error, or whose Warnings holds a finding of
%   the engine. The start that is not a Hopf point has its own warning and
%   the note about Lyapunov is no finding, so neither counts. With INBATCH
%   true the text names the runs. The entry "the run stopped: <reason>", which
%   the engine adds for Stop = "Error", gives the sentence about the stop its
%   reason and is not counted as a finding. The branches are not changed.
n = numel(runs);
texts = strings(1, n);
for j = 1:n
    texts(j) = finding(runs{j});
end
hit = find(strlength(texts) > 0);
if isempty(hit)
    return
end
text = texts(hit(1));
if inBatch
    list = compose("%d", hit(1:min(end, 8)));
    if numel(hit) > 8
        list(end+1) = "...";
    end
    word = "jobs ";
    if isscalar(hit)
        word = "job ";
    end
    text = sprintf("In %d of %d runs (%s%s). In job %d: %s", numel(hit), n, ...
        word, strjoin(list, ", "), hit(1), text);
end
phasecont.internal.displayWarning("phasecont:continuation:checkBranch", "%s", text);
end

function text = finding(branches)
% The text about the first branch of a run that needs a look, or "".
text = "";
stopped = "the run stopped: ";
for b = 1:numel(branches)
    br = branches(b);
    parts = strings(0, 1);
    switch br.Stop
        case "StepTooSmall"
            parts(end+1) = "The branch stopped early (br.Stop = ""StepTooSmall""): " ...
                + "the step could not be made small enough. Look at its last " ...
                + "points, or run again with a smaller Hmin."; %#ok<AGROW>
        case "Singular"
            parts(end+1) = "The branch stopped early (br.Stop = ""Singular""): " ...
                + "a matrix became singular. Look at its last points, or " ...
                + "start again from a point before them."; %#ok<AGROW>
        case "Error"
            why = br.Warnings(startsWith(br.Warnings, stopped));
            if isempty(why)
                why = stopped + "an error ended it";
            end
            why = regexprep(extractAfter(why(1), stopped), "^bad problem: ", "");
            todo = ". Look at its last points, or run again with a smaller Hmax.";
            if startsWith(why, ["not enough memory" "recursion limit"])
                % Shorter steps need more of both.
                todo = ". Look at its last points.";
            end
            parts(end+1) = "The branch stopped early (br.Stop = ""Error""): " ...
                + why + todo; %#ok<AGROW>
    end
    found = br.Warnings(~startsWith(br.Warnings, ...
        ["the start is not a Hopf point to 1e-6" "Lyapunov is not set" stopped]));
    if isscalar(found)
        parts(end+1) = "br.Warnings holds a finding to read before you use " ...
            + "the points: " + found; %#ok<AGROW>
    elseif ~isempty(found)
        parts(end+1) = sprintf("br.Warnings holds %d findings to read before " ...
            + "you use the points. The first: %s", numel(found), found(1)); %#ok<AGROW>
    end
    if ~isempty(parts)
        text = strjoin(parts, " ");
        if numel(branches) > 1
            text = sprintf("Branch %d of %d. %s", b, numel(branches), text);
        end
        return
    end
end
end
