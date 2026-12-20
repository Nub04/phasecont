function [out, axisLine, rough] = coordSingular(sys, conv, Gfun, window, zwindow, scale)
%COORDSINGULAR Equilibria on the singular set of a coordinate system.
%   OUT = phasecont.internal.coordSingular(SYS, CONV, GFUN, WINDOW, ZWINDOW, SCALE)
%   looks for the points where a model written in polar, cylindrical or
%   spherical coordinates has a vanishing field in display space although
%   its model equations are not defined there as an equilibrium: the origin
%   (polar and spherical) and the polar axis (cylindrical and spherical).
%   Such a point cannot be found by Newton's method on the model, since
%   theta' is not the speed of anything at r = 0. Example: r' = r (1 - r^2),
%   theta' = 1 has the display field x' = x (1 - r^2) - y, y' = y (1 - r^2) + x,
%   which is zero at the origin.
%
%   GFUN(P) is the display field (one row per point of P, one column per
%   display coordinate), NaN where the coordinates are singular. WINDOW is
%   [xlo xhi ylo yhi], ZWINDOW [zlo zhi] (3D systems), SCALE the largest
%   field length found on the plotted grid.
%
%   A candidate must have a field of length at most 1e-2 SCALE at every
%   point of a ring (a circle of 16 points in 2D, 26 directions in 3D) of
%   radius eps = 1e-4 R around it, where R is half the larger side of the
%   window. The axis is scanned at 41 heights; a root of the mean axial
%   component over a ring of 8 points is refined with fzero. The Jacobian of
%   the display field is fitted on rings of radius eps and eps/10 (central
%   differences with that step, the mean over the ring along the axis) and
%   extrapolated to radius 0 by J0 = J2 + (J2 - J1) / 9, since the fit on one
%   ring has an error linear in the radius; entries of at most 1e-6 SCALE / R
%   are read as zero. A field of degree 2 or more (r' = -r^2) has J0 = 0.
%
%   OUT is a struct array with the fields Display (1-by-d) and Jacobian
%   (d-by-d). AXISLINE is true when the display field vanishes along the
%   whole polar axis (at 5 or more of the 41 heights): the axis is then a line
%   of equilibria, no point of it is returned, and the caller says so.
%
%   A candidate is kept only when the field goes to zero with the radius (at
%   a tenth of the radius it is at most half as long, or zero to rounding:
%   a small constant push is no equilibrium) and when it is differentiable there (the
%   deviation of the field from J0 times the point, divided by the radius, is
%   at most half as large at a tenth of the radius, apart from 1e-6 SCALE / R). A candidate that fails the second test, such as the origin of
%   r' = r (1 - r), theta' = sin(theta), has a field that is zero but has no
%   linearization; its display point is a row of ROUGH (N-by-3, z = 0 in 2D)
%   and the caller says so. It is neither marked nor classified.
%   Internal use.
arguments
    sys (1,1) string
    conv (1,1) string
    Gfun (1,1) function_handle
    window (1,4) double
    zwindow (1,2) double
    scale (1,1) double
end
out = struct("Display", {}, "Jacobian", {});
axisLine = false;
rough = zeros(0, 3);
if ~(isfinite(scale) && scale > 0) || sys == "euclidean"
    return
end
d = phasecont.internal.coordMap.dimension(sys);
R = max(window(2) - window(1), window(4) - window(3)) / 2;
e = 1e-4 * R;
thr = 1e-2 * scale;
jTol = 1e-6 * scale / R;
inX = window(1) <= 0 && window(2) >= 0 && window(3) <= 0 && window(4) >= 0;
if ~inX
    return
end
if (sys == "polar" || sys == "spherical") && (d == 2 || (zwindow(1) <= 0 && zwindow(2) >= 0))
    D = unitDirections(d);
    G = Gfun(e * D);
    % The directions along the polar axis are masked in spherical coordinates:
    % they are left out (at most two, the poles).
    ok = all(isfinite(G), 2);
    if nnz(ok) >= size(D, 1) - 2
        D = D(ok, :);
        G = G(ok, :);
    end
    if all(isfinite(G), "all") && max(vecnorm(G, 2, 2)) <= thr && tendsToZero(Gfun, e * D, G, scale)
        Jat = @(rad) originJacobian(Gfun, rad * D, d, rad);
        resAt = @(rad, J) originResidual(Gfun, rad * D, J, rad);
        [J, ok, isRough] = limitJacobian(Jat, resAt, e, jTol);
        if ok && ~isRough
            out(end+1) = struct("Display", zeros(1, d), "Jacobian", J);
        elseif ok
            rough(end+1, 1:3) = zeros(1, 3);
        end
    end
end
if d == 3
    ang = 2 * pi * (0:7).' / 8;
    ringAt = @(z, rad) [rad * cos(ang), rad * sin(ang), z * ones(8, 1)];
    ring = @(z) ringAt(z, e);
    meanG = @(z) mean(Gfun(ring(z)), 1);
    mz = @(z) axial(meanG(z));
    zs = linspace(zwindow(1), zwindow(2), 41);
    vals = arrayfun(mz, zs);
    still = arrayfun(@(z) all(isfinite(Gfun(ring(z))), "all") ...
        && max(vecnorm(Gfun(ring(z)), 2, 2)) <= thr, zs);
    if nnz(still) >= 5
        axisLine = true;
        vals(:) = NaN;
    end
    roots = zeros(1, 0);
    for k = 1:numel(zs) - 1
        if ~all(isfinite(vals(k:k+1)))
            continue
        end
        if vals(k) == 0
            roots(end+1) = zs(k); %#ok<AGROW>
        elseif vals(k) * vals(k + 1) < 0
            try
                roots(end+1) = fzero(mz, [zs(k) zs(k + 1)]); %#ok<AGROW>
            catch
            end
        end
    end
    if numel(zs) > 1 && isfinite(vals(end)) && vals(end) == 0
        roots(end+1) = zs(end);
    end
    for z = roots
        G = Gfun(ring(z));
        if ~(all(isfinite(G), "all") && max(vecnorm(G, 2, 2)) <= thr)
            continue
        end
        known = [reshape([out.Display], 3, []).'; rough];
        if ~isempty(known) && any(vecnorm(known - [0 0 z], 2, 2) <= 10 * e)
            continue
        end
        if ~tendsToZero(Gfun, ringAt(z, e), G, scale, ringAt(z, e / 10))
            continue
        end
        Jat = @(rad) axisJacobian(Gfun, z, rad, ang);
        resAt = @(rad, J) axisResidual(Gfun, z, rad, ang, J);
        [J, ok, isRough] = limitJacobian(Jat, resAt, e, jTol);
        if ~ok
            continue
        end
        if ~isRough
            out(end+1) = struct("Display", [0 0 z], "Jacobian", J); %#ok<AGROW>
        else
            rough(end+1, :) = [0 0 z]; %#ok<AGROW>
        end
    end
    if axisLine
        % The origin lies on the line of equilibria: it is part of it.
        out = out([]);
        rough = zeros(0, 3);
    end
end
end

function [J, ok, isRough] = limitJacobian(Jat, resAt, e, jTol)
% The Jacobian at a point where the display field vanishes, as the limit of
% the fit on a ring of radius rad when rad goes to zero. A fit on one ring
% carries an error that is linear in rad (the next term of the field, of
% degree 2 in the point, divided by rad), so the fits J1 on radius e and J2
% on e/10 give the limit J0 = J2 + (J2 - J1) / 9. Entries of at most jTol
% are read as zero. The point has no Jacobian (ISROUGH) when the deviation of
% the field from J0 times the point, divided by the radius, does not shrink
% by at least a half from e to e/10 (it is of order rad for a differentiable
% field), apart from jTol.
J1 = Jat(e);
J2 = Jat(e / 10);
ok = all(isfinite(J1), "all") && all(isfinite(J2), "all");
isRough = false;
J = J2;
if ~ok
    return
end
J = J2 + (J2 - J1) / 9;
J(abs(J) <= jTol) = 0;
r1 = resAt(e, J);
r2 = resAt(e / 10, J);
isRough = ~(isfinite(r1) && isfinite(r2) && r2 <= 0.5 * r1 + jTol);
end

function J = originJacobian(Gfun, P, d, rad)
% Least squares on the ring P, then the columns that central differences of
% step rad give (the columns along a masked axis come from the fit).
G = Gfun(P);
J = (P \ G).';
for j = 1:d
    step = zeros(1, d);
    step(j) = rad;
    Jj = ((Gfun(step) - Gfun(-step)) / (2 * rad)).';
    if all(isfinite(Jj))
        J(:, j) = Jj;
    end
end
end

function r = originResidual(Gfun, P, J, rad)
G = Gfun(P);
r = max(vecnorm(G - P * J.', 2, 2)) / rad;
end

function J = axisJacobian(Gfun, z, rad, ang)
% The Jacobian at (0, 0, z): the two horizontal columns by central
% differences of step rad, the axial one from the mean of the field over a
% ring of radius rad at z +- rad.
ringAt = @(h) [rad * cos(ang), rad * sin(ang), h * ones(numel(ang), 1)];
meanG = @(h) mean(Gfun(ringAt(h)), 1);
J = zeros(3);
for j = 1:2
    step = zeros(1, 3);
    step(j) = rad;
    J(:, j) = ((Gfun([0 0 z] + step) - Gfun([0 0 z] - step)) / (2 * rad)).';
end
J(:, 3) = ((meanG(z + rad) - meanG(z - rad)) / (2 * rad)).';
end

function r = axisResidual(Gfun, z, rad, ang, J)
G = Gfun([rad * cos(ang), rad * sin(ang), z * ones(numel(ang), 1)]);
miss = G - mean(G, 1) - rad * [cos(ang), sin(ang)] * J(:, 1:2).';
r = max(vecnorm(miss, 2, 2)) / rad;
end

function ok = tendsToZero(Gfun, P, G, scale, P2)
% True when the field shrinks with the distance: at a tenth of the radius it
% is at most half as long, or it is zero to rounding. A constant push (a field
% that is small but does not vanish) fails.
if nargin < 5
    P2 = P / 10;
end
G2 = Gfun(P2);
ok = all(isfinite(G2), "all") && (max(vecnorm(G2, 2, 2)) <= 0.5 * max(vecnorm(G, 2, 2)) ...
    || max(vecnorm(G, 2, 2)) <= 1e-9 * scale);
end

function v = axial(m)
v = m(3);
end

function D = unitDirections(d)
% The points of a ring: 16 angles in 2D, the 26 directions of {-1,0,1}^3 in 3D.
if d == 2
    a = 2 * pi * (0:15).' / 16;
    D = [cos(a), sin(a)];
else
    [a, b, c] = ndgrid(-1:1);
    D = [a(:), b(:), c(:)];
    D(all(D == 0, 2), :) = [];
    D = D ./ vecnorm(D, 2, 2);
end
end
