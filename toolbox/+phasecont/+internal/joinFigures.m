function fig = joinFigures(figs, numbers, branches)
%JOINFIGURES The figure data of several branches in one figure.
%   FIG = phasecont.internal.joinFigures(FIGS, NUMBERS, BRANCHES) puts the
%   series and marks of the figure structs FIGS, which
%   phasecont.latex.figureFromBranch made from the branches BRANCHES,
%   numbers NUMBERS of the diagram, into one struct. The branches must be
%   of one free parameter (curves: of one pair of parameters) and show one
%   variable; otherwise phasecont:app:badOption names the branch that
%   differs. A curve with the two parameters in the other order is turned.

fig = figs{1};
first = branches{1};
curve = ~any(first.Type == ["EP" "LC"]);
for k = 2:numel(figs)
    br = branches{k};
    f = figs{k};
    free = strjoin(br.Free, " and ");
    if curve ~= ~any(br.Type == ["EP" "LC"]) || ~isequal(sort(br.Free(:)), sort(first.Free(:)))
        error("phasecont:app:badOption", ...
            "Branch %d (%s in %s) does not go into one figure with branch %d (%s in %s): " ...
            + "give branches of one parameter and one kind.", ...
            numbers(k), br.Type, free, numbers(1), first.Type, strjoin(first.Free, " and "));
    end
    if curve && ~isequal(br.Free, first.Free)
        for j = 1:numel(f.Series)
            [f.Series(j).X, f.Series(j).Y] = deal(f.Series(j).Y, f.Series(j).X);
        end
        for j = 1:numel(f.Marks)
            [f.Marks(j).X, f.Marks(j).Y] = deal(f.Marks(j).Y, f.Marks(j).X);
        end
    elseif ~curve
        mine = erase(f.YLabel, "max, min ");
        theirs = erase(fig.YLabel, "max, min ");
        if mine ~= theirs
            error("phasecont:app:badOption", ...
                "Branch %d shows %s and branch %d shows %s; give Var.", ...
                numbers(k), mine, numbers(1), theirs);
        end
        if f.YLabel ~= fig.YLabel
            fig.YLabel = theirs;
        end
    end
    fig.Series = [fig.Series; f.Series];
    fig.Marks = [fig.Marks; f.Marks];
end
end
