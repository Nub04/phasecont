function [out, axisLine, rough] = coordSingular(sys, conv, Gfun, window, zwindow, scale, GfunRaw)
%COORDSINGULAR Equilibria on the singular set of a coordinate system.
%   OUT = phasecont.internal.coordSingular(SYS, CONV, GFUN, WINDOW, ZWINDOW, SCALE, GFUNRAW)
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
%   display coordinate), NaN where the coordinates are singular. GFUNRAW(P, AZ)
%   is the same field without that mask: the model field at the point, pushed
%   forward, with the azimuth AZ on the polar axis, so that it can be read on
%   the axis itself (omitted: GFUN).
%   WINDOW is [xlo xhi ylo yhi], ZWINDOW [zlo zhi] (3D systems), SCALE the
%   largest field length found on the plotted grid. R is half the larger side
%   of WINDOW, S is SCALE, e = 1e-3 R, and eps is the double precision unit.
%
%   Three rules decide what is reported; every number is listed in the owner
%   items of the SPEC.
%
%   Field tends to zero (R2). The longest field vector on a ring (16 angles
%   in 2D, the 26 directions of {-1,0,1}^3 in 3D, 8 angles around the axis) of
%   radius e, e/10 and e/100 gives n1, n2, n3. The point is an equilibrium of
%   the display field when n1 is at most 1e3 eps S, or when n3 <= n2 <= n1 (the
%   monotone steps may be off by 1e3 eps S) and either n3 is at most 1e3 eps S
%   or the sizes fall like a power: p1 = log10(n1 / n2) and p2 = log10(n2 / n3)
%   are both at least 0.1 and agree within a factor 2 (r' = r^q, theta' = 1
%   gives p1 = p2 = q; the smallest exponent detected is 0.1). A small
%   constant push (r' = 0.002 + r (1 - r)) keeps p2 near 0 and is no
%   equilibrium.
%
%   Linear limit (R1). The Jacobian is fitted on the three rings (central
%   differences of step rad along each display axis, the mean over the ring
%   along the polar axis, a least-squares fit for the columns along a masked
%   axis): J(e), J(e/10), J(e/100). With D1 = J(e) - J(e/10) and
%   D2 = J(e/10) - J(e/100), a Jacobian exists as a limit when D2 is at
%   rounding level (rnd = max(1e7 eps S / R, 1e3 eps max|J|)), or when
%   ||D1|| / ||D2|| is at least 7, the least a first-order error gives (a
%   first-order error gives 10, a second-order one 100, as for
%   r' = r (1 - r^2)). The limit is J0 = J(e/100) - D2 / (10^p - 1), p the
%   order round(log10(||D1|| / ||D2||)) from 1 to 3 (Richardson). An entry of
%   J0 is set to 0 only when it is at most ||D2|| + rnd (the error estimate).
%   The field must also be differentiable there: the largest deviation of
%   the field from J0 times the point, divided by the radius, must tend to
%   zero in the sense of the previous paragraph. A point that fails either
%   (r' = r^1.5, r^1.1, r sqrt(r); the direction-dependent r' = r (1 - r),
%   theta' = sin(theta)) is still an equilibrium, listed as not classified
%   (Classified false, Jacobian NaN) and also returned in ROUGH.
%
%   Axis (R3). On the polar axis of the 3D systems, the field at the axis
%   itself (GFUNRAW, at the azimuths 0, pi/2, pi and 3 pi/2) at the 41 sampled
%   heights is at most 1e3 eps S at all four azimuths at 5 or
%   more consecutive heights: the axis is a line of equilibria (AXISLINE),
%   nothing in the height range of such a run is returned, and the caller says
%   so. Elsewhere the axial component of the mean field over a ring of
%   radius e/100 is tested: sign changes are refined with fzero, and the local
%   minima of its modulus (a double root such as z' = (z - 0.5)^2 has no sign
%   change) with fminbnd on the square root of the modulus, TolX 1e-12. A
%   candidate is kept when R2 holds there and is classified with R1; a root
%   that came from a minimum has the further allowance 1e2 sqrt(eps) S / R
%   in the zero test of J0.
%
%   OUT is a struct array with the fields Display (1-by-d), Jacobian (d-by-d,
%   NaN when not classified) and Classified. ROUGH holds the display
%   positions of the unclassified points (N-by-3, z = 0 in 2D).
%   Internal use.
arguments
    sys (1,1) string
    conv (1,1) string
    Gfun (1,1) function_handle
    window (1,4) double
    zwindow (1,2) double
    scale (1,1) double
    GfunRaw = []
end
if isempty(GfunRaw)
    GfunRaw = @(P, ~) Gfun(P);
end
out = struct("Display", {}, "Jacobian", {}, "Classified", {});
axisLine = false;
rough = zeros(0, 3);
if ~(isfinite(scale) && scale > 0) || sys == "euclidean"
    return
end
d = phasecont.internal.coordMap.dimension(sys);
R = max(window(2) - window(1), window(4) - window(3)) / 2;
e = 1e-3 * R;
inX = window(1) <= 0 && window(2) >= 0 && window(3) <= 0 && window(4) >= 0;
if ~inX
    return
end
tiny = 1e3 * eps * scale;
if (sys == "polar" || sys == "spherical") && (d == 2 || (zwindow(1) <= 0 && zwindow(2) >= 0))
    D = unitDirections(d);
    G = Gfun(e * D);
    % The directions along the polar axis are masked in spherical coordinates:
    % they are left out (at most two, the poles).
    ok = all(isfinite(G), 2);
    if nnz(ok) >= size(D, 1) - 2
        D = D(ok, :);
    end
    ringAt = @(rad) rad * D;
    if tendsToZero(Gfun, ringAt, e, tiny)
        Jat = @(rad) originJacobian(Gfun, rad * D, d, rad);
        resAt = @(rad, J) originResidual(Gfun, rad * D, J, rad);
        [J, classified] = limitJacobian(Jat, resAt, e, scale, R, tiny, 0);
        [out, rough] = addPoint(out, rough, zeros(1, d), J, classified);
    end
end
if d == 3
    ang = 2 * pi * (0:7).' / 8;
    ringAt = @(z, rad) [rad * cos(ang), rad * sin(ang), z * ones(8, 1)];
    zs = linspace(zwindow(1), zwindow(2), 41);
    h = zs(2) - zs(1);
    % The line test reads the field on the axis itself.
    % It is read at four azimuths: a field that depends on the direction
    % (r' = sin(theta)) is zero on the axis only where it is zero at all four.
    zeroAt = true(numel(zs), 1);
    for az = [0 pi/2 pi 3*pi/2]
        Graw = GfunRaw([zeros(numel(zs), 2), zs(:)], az);
        zeroAt = zeroAt & all(isfinite(Graw), 2) & max(abs(Graw), [], 2) <= tiny;
    end
    runs = runsOfAtLeast(zeroAt, 5);
    axisLine = ~isempty(runs);
    inLine = @(z) any(z >= zs(runs(:, 1)) - h & z <= zs(runs(:, 2)) + h);
    % The axial component of the mean field over a ring of radius e/100.
    rA = e / 100;
    mz = @(z) axialMean(Gfun, ringAt(z, rA));
    vals = zeros(size(zs));
    for k = 1:numel(zs)
        vals(k) = mz(zs(k));
    end
    cand = zeros(0, 2);
    for k = 1:numel(zs) - 1
        if ~all(isfinite(vals(k:k+1)))
            continue
        end
        if vals(k) == 0
            cand(end+1, :) = [zs(k) 0]; %#ok<AGROW>
        elseif vals(k) * vals(k + 1) < 0
            try
                cand(end+1, :) = [fzero(mz, [zs(k) zs(k + 1)]) 0]; %#ok<AGROW>
            catch
            end
        end
    end
    if isfinite(vals(end)) && vals(end) == 0
        cand(end+1, :) = [zs(end) 0];
    end
    g = abs(vals);
    for k = 1:numel(zs)
        lo = max(k - 1, 1);
        hi = min(k + 1, numel(zs));
        if ~isfinite(g(k)) || g(k) == 0 || ~all(isfinite(g([lo hi]))) ...
                || g(k) > g(lo) || g(k) > g(hi)
            continue
        end
        try
            zm = fminbnd(@(z) sqrt(abs(mz(z))), zs(lo), zs(hi), optimset("TolX", 1e-12));
            if isfinite(zm)
                cand(end+1, :) = [zm 1]; %#ok<AGROW>
            end
        catch
        end
    end
    for c = 1:size(cand, 1)
        z = cand(c, 1);
        if inLine(z)
            continue
        end
        known = [reshape([out.Display], 3, []).'; rough];
        if ~isempty(known) && any(vecnorm(known - [0 0 z], 2, 2) <= e)
            continue
        end
        if ~tendsToZero(Gfun, @(rad) ringAt(z, rad), e, tiny)
            continue
        end
        Jat = @(rad) axisJacobian(Gfun, z, rad, ang);
        resAt = @(rad, J) axisResidual(Gfun, z, rad, ang, J);
        extra = cand(c, 2) * 1e2 * sqrt(eps) * scale / R;
        [J, classified] = limitJacobian(Jat, resAt, e, scale, R, tiny, extra);
        [out, rough] = addPoint(out, rough, [0 0 z], J, classified);
    end
    if axisLine
        % Nothing on the line is marked, the origin included.
        keep = true(1, numel(out));
        for k = 1:numel(out)
            keep(k) = ~inLine(out(k).Display(3));
        end
        out = out(keep);
        keepR = true(size(rough, 1), 1);
        for k = 1:size(rough, 1)
            keepR(k) = ~inLine(rough(k, 3));
        end
        rough = rough(keepR, :);
    end
end
end

function [out, rough] = addPoint(out, rough, P, J, classified)
% Add the point P, with its Jacobian or as an unclassified one.
d = numel(P);
if classified
    out(end+1) = struct("Display", P, "Jacobian", J, "Classified", true);
else
    out(end+1) = struct("Display", P, "Jacobian", NaN(d), "Classified", false);
    rough(end+1, 1:3) = [P zeros(1, 3 - d)];
end
end

function runs = runsOfAtLeast(flags, n)
% The first and last index of each run of at least N consecutive true values.
runs = zeros(0, 2);
k = 1;
while k <= numel(flags)
    if flags(k)
        j = k;
        while j < numel(flags) && flags(j + 1)
            j = j + 1;
        end
        if j - k + 1 >= n
            runs(end+1, :) = [k j]; %#ok<AGROW>
        end
        k = j + 1;
    else
        k = k + 1;
    end
end
end

function ok = tendsToZero(Gfun, ringAt, e, tiny)
% R2: the longest field vector on the rings of radius e, e/10 and e/100
% shrinks like a power of the radius (or ends at rounding level).
n = zeros(1, 3);
for k = 1:3
    G = Gfun(ringAt(e / 10^(k - 1)));
    if ~all(isfinite(G), "all")
        ok = false;
        return
    end
    n(k) = max(vecnorm(G, 2, 2));
end
ok = n(1) <= tiny || (n(2) <= n(1) + tiny && n(3) <= n(2) + tiny ...
    && (n(3) <= tiny || powerDecay(n)));
end

function [J0, classified] = limitJacobian(Jat, resAt, e, scale, R, tiny, extra)
% R1: the Jacobian as the limit of the ring fits on radii e, e/10, e/100.
J1 = Jat(e);
J2 = Jat(e / 10);
J3 = Jat(e / 100);
J0 = J3;
classified = false;
if ~all(isfinite([J1(:); J2(:); J3(:)]))
    return
end
rnd = max(1e7 * eps * scale / R, 1e3 * eps * max(abs([J1(:); J2(:); J3(:)])));
D1 = J1 - J2;
D2 = J2 - J3;
n1 = max(abs(D1(:)));
n2 = max(abs(D2(:)));
if n2 <= rnd
    J0 = J3;
elseif n1 >= 7 * n2
    p = min(3, max(1, round(log10(n1 / n2))));
    J0 = J3 - D2 / (10^p - 1);
else
    return
end
J0(abs(J0) <= n2 + rnd + extra) = 0;
% Differentiable: the deviation from J0 times the point, over the radius,
% goes to zero with the radius.
r = [resAt(e, J0), resAt(e / 10, J0), resAt(e / 100, J0)];
if ~all(isfinite(r))
    return
end
classified = r(1) <= rnd || (r(2) <= r(1) + rnd && r(3) <= r(2) + rnd ...
    && (r(3) <= 0.1 * r(1) || r(3) <= rnd));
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
ringAt = @(hgt) [rad * cos(ang), rad * sin(ang), hgt * ones(numel(ang), 1)];
meanG = @(hgt) mean(Gfun(ringAt(hgt)), 1);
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

function v = axialMean(Gfun, P)
% The axial component of the mean field over the ring P.
m = mean(Gfun(P), 1);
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

function ok = powerDecay(n)
% The sizes N at the radii e, e/10, e/100 fall like a power: with
% p1 = log10(n1 / n2) and p2 = log10(n2 / n3), both are at least 0.1 (the
% smallest exponent detected) and agree within a factor 2.
p1 = log10(n(1) / n(2));
p2 = log10(n(2) / n(3));
ok = p1 >= 0.1 && p2 >= 0.1 && max(p1, p2) <= 2 * min(p1, p2);
end
