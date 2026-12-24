function pieces = stabilityPieces(x, y, stable, specials, mx, my)
%STABILITYPIECES The solid and dashed pieces of a branch, with their vertices.
%   PIECES = phasecont.internal.stabilityPieces(X, Y, STABLE, SPECIALS, MX, MY)
%   splits the drawn points (X, Y), one per row of a branch, into runs of
%   equal STABLE. SPECIALS are the branch's special points and (MX, MY)
%   where each one is drawn. Where the stability changes between two rows
%   and a special point of a kind that changes it lies there, that point is
%   the last vertex of the one run and the first of the next, so a solid
%   line ends at its H, LP, BP or PD mark. Without one the two runs share
%   the next row. PIECES is a struct array with the fields X, Y, Stable and
%   Rows, the row of each vertex (NaN for a special point between rows).
%   Used by Branch.plot and phasecont.latex.figureFromBranch.
%
%   Internal use.

n = numel(x);
change = find(diff(stable(:)) ~= 0);
first = [1; change + 1];
last = [change; n];
pieces = struct("X", {}, "Y", {}, "Stable", {}, "Rows", {});

% The special points that can change stability, and the row each follows.
turning = false(numel(specials), 1);
at = zeros(numel(specials), 1);
for k = 1:numel(specials)
    turning(k) = any(specials(k).Label == ["H" "LP" "BP" "PD" "NS" "LPC" "BPC"]);
    at(k) = specials(k).Index;
end

lead = zeros(0, 3);   % the vertex a run starts with, as [x y row]
for r = 1:numel(first)
    rows = (first(r):last(r)).';
    v = [lead; x(rows), y(rows), rows];
    lead = zeros(0, 3);
    if r < numel(first)
        i = last(r);
        [j, k] = turningPoint(i, stable(i));
        if k > 0
            v(end+1, :) = [mx(k), my(k), NaN]; %#ok<AGROW>
            lead = v(end, :);
        elseif j == i
            lead = v(end, :);
        else
            v(end+1, :) = [x(i+1), y(i+1), i+1]; %#ok<AGROW>
        end
    end
    pieces(r) = struct("X", v(:, 1), "Y", v(:, 2), ...
        "Stable", stable(first(r)), "Rows", v(:, 3));
end
pieces = pieces(:);

    function [j, k] = turningPoint(i, stableHere)
        % The special point where the stability changes after row i: k its
        % number when it lies between rows i and i+1, or j the row it is on.
        % With several, the one nearest the stable side. Both 0 or j = i+1
        % when there is none.
        j = 0;
        k = 0;
        found = find(turning & at >= i & at <= i + 2).';
        if ~stableHere
            found = fliplr(found);
        end
        for c = found
            if mx(c) == x(i) && my(c) == y(i)
                j = i;
            elseif mx(c) == x(i+1) && my(c) == y(i+1)
                j = i + 1;
            elseif at(c) == i + 1
                k = c;
            else
                continue
            end
            return
        end
    end
end
