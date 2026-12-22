function [curves, range] = tdCurves(T, D, isMap, range)
%TDCURVES The reference curves of the trace-determinant plane.
%   [CURVES, RANGE] = phasecont.internal.tdCurves(T, D, ISMAP) returns the
%   axes T = 0 and D = 0, the parabola D = T^2/4 and, when ISMAP is true,
%   the triangle |D| < 1, |T| < 1 + D, on a range that holds the points
%   (T, D) (column vectors). The range is that of SPEC section 8ad: T spans
%   the points, 0 and, on a map, the triangle, widened on each side by 10
%   percent of its width, or by 0.1 when the width is below 1; D is set the
%   same way from the points, 0, the triangle and the parabola over the T
%   range. RANGE is [Tlo Thi Dlo Dhi].
%
%   CURVES = phasecont.internal.tdCurves([], [], ISMAP, RANGE) returns the
%   curves over the given RANGE.
%
%   CURVES is a struct array in drawing order with the fields X and Y (row
%   vectors), LineStyle, Tag and Color. Branch.tdplot and the trace
%   determinant view of the Studio draw them.
arguments
    T (:,1) double
    D (:,1) double
    isMap (1,1) logical
    range (1,:) double = zeros(1, 0)
end
if isempty(range)
    tr = [T; 0];
    dr = [D; 0];
    if isMap
        tr = [tr; -2; 2];
        dr = [dr; -1; 1];
    end
    tlo = min(tr);
    thi = max(tr);
    pad = 0.1 * max(thi - tlo, 1);
    tlo = tlo - pad;
    thi = thi + pad;
    tt = linspace(tlo, thi, 201);
    dr = [dr; tt(:).^2/4];
    dlo = min(dr);
    dhi = max(dr);
    dpad = 0.1 * max(dhi - dlo, 1);
    range = [tlo thi dlo - dpad dhi + dpad];
else
    tt = linspace(range(1), range(2), 201);
end
gray = [0.5 0.5 0.5];
curves = struct("X", {range(1:2), [0 0], tt}, ...
    "Y", {[0 0], range(3:4), tt.^2/4}, ...
    "LineStyle", {"-", "-", ":"}, ...
    "Tag", {"pc-td-axis", "pc-td-axis", "pc-td-parabola"}, ...
    "Color", gray);
if isMap
    curves(4) = struct("X", [-2 2 0 -2], "Y", [1 1 -1 1], ...
        "LineStyle", "--", "Tag", "pc-td-triangle", "Color", gray);
end
end
