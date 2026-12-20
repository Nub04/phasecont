function [out, axisLine, rough, unevaluated] = coordSingular(sys, conv, Gfun, window, zwindow, scale, Ffun)
%COORDSINGULAR Equilibria on the singular set of a coordinate system.
%   OUT = phasecont.internal.coordSingular(SYS, CONV, GFUN, WINDOW, ZWINDOW, SCALE, FFUN)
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
%   display coordinate), NaN where the coordinates are singular. FFUN(Q) is
%   the model field at the model points Q (one row per point, the columns in
%   the order of the roles of the system), not masked: the model is evaluated
%   at the singular point itself. WINDOW is [xlo xhi ylo yhi], ZWINDOW
%   [zlo zhi] (3D systems), SCALE the largest field length found on the
%   plotted grid. R is half the larger side of WINDOW, S is SCALE,
%   e = 1e-3 R, and eps is the double precision unit.
%
%   Existence (exact evaluation). The model is evaluated at the singular
%   point itself, at the azimuths 2 pi k / 8 and 1 + 2 pi k / 8 (k = 0 to 7;
%   the second set keeps a field such as sin(4 theta), zero at the first,
%   from passing), at the polar angles 0, 0.6, pi/2, 2.3 and pi where the
%   point is the spherical origin, and pushed forward with the map at that
%   point (polar: (r' cos(theta) - r theta' sin(theta), r' sin(theta) +
%   r theta' cos(theta)) at r = 0 is (r' cos(theta), r' sin(theta)) when
%   theta' is finite). A singular point is an equilibrium when the display
%   field is at most tiny = 1e3 eps S in length at every sample. A sample
%   whose model field or display field is NaN or Inf (r sin(1/r), theta' = 1/r)
%   makes the point not evaluable: it is not marked and is returned in
%   UNEVALUATED (N-by-3, z = 0 in 2D; for the polar axis the first height
%   that failed).
%
%   Linear limit (R1). The Jacobian is fitted on three rings (central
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
%   zero: r1 <= rnd, or r2 <= r1 + rnd and r3 <= r2 + rnd and (r3 <= rnd or
%   r3 <= 0.1 r1) on the radii e, e/10, e/100. On the polar axis the
%   deviation is read on rings at the heights z, z + rad and z - rad, and the
%   axial derivative of the model field on the axis itself, taken at each of
%   the 16 azimuths, must agree across the azimuths (their largest spread
%   tends to zero in the same sense): a field such as z' = z sin(theta) has
%   no axial derivative. A point that fails any of these (r' = r^1.5,
%   r^1.1, r^0.3; the direction-dependent r' = r (1 - r), theta' = sin(theta))
%   is still an equilibrium, listed as not classified (Classified false,
%   Jacobian NaN) and also returned in ROUGH.
%
%   Axis (3D). The display field on the axis at a height z is read at the 16
%   azimuths (r' = 0 and z' = 0 in cylindrical coordinates, for all of them):
%   when it is at most tiny at 5 or more consecutive heights of the 41
%   sampled over the z range, the axis is a line of equilibria over those
%   heights (AXISLINE), nothing in the height range of such a run (plus one
%   sample step on each side) is returned, and the caller says so. Elsewhere
%   the axial component at each azimuth is tested at the 41 heights: each sign
%   change is refined with fzero, and the local minima of the largest field
%   length (a double root such as z' = (z - 0.5)^2 has no sign change) with
%   fminbnd on its square root, TolX 1e-12. A candidate is kept only when the
%   field at the refined height is at most tiny at every azimuth, and is
%   classified with R1; a root that came from a minimum has the further
%   allowance 1e2 sqrt(eps) S / R in the zero test of J0.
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
    Ffun (1,1) function_handle
end
cm = phasecont.internal.coordMap;
out = struct("Display", {}, "Jacobian", {}, "Classified", {});
axisLine = false;
rough = zeros(0, 3);
unevaluated = zeros(0, 3);
if ~(isfinite(scale) && scale > 0) || sys == "euclidean"
    return
end
d = cm.dimension(sys);
R = max(window(2) - window(1), window(4) - window(3)) / 2;
e = 1e-3 * R;
inX = window(1) <= 0 && window(2) >= 0 && window(3) <= 0 && window(4) >= 0;
if ~inX
    return
end
tiny = 1e3 * eps * scale;
az = cm.wrap([2 * pi * (0:7), 2 * pi * (0:7) + 8].' / 8);
pols = [0 0.6 pi/2 2.3 pi];
nAz = numel(az);
% The field at the model points Q: pushed forward, and whether both it and
% the model field are finite.
field = @(Q) pushed(cm, sys, conv, Ffun, Q);
if (sys == "polar" || sys == "spherical") && (d == 2 || (zwindow(1) <= 0 && zwindow(2) >= 0))
    [G, fin] = field(originPoints(sys, conv, az, pols));
    if ~all(fin)
        unevaluated(end+1, :) = zeros(1, 3);
    elseif max(vecnorm(G, 2, 2)) <= tiny
        D = unitDirections(d);
        Gr = Gfun(e * D);
        % The directions along the polar axis are masked in spherical
        % coordinates: they are left out (at most two, the poles).
        okD = all(isfinite(Gr), 2);
        if nnz(okD) >= size(D, 1) - 2
            D = D(okD, :);
        end
        Jat = @(rad) originJacobian(Gfun, rad * D, d, rad);
        resAt = @(rad, J) originResidual(Gfun, rad * D, J, rad);
        [J, classified] = limitJacobian(Jat, resAt, [], e, scale, R, 0);
        [out, rough] = addPoint(out, rough, zeros(1, d), J, classified);
    end
end
if d == 3
    ang = 2 * pi * (0:7).' / 8;
    zs = linspace(zwindow(1), zwindow(2), 41);
    h = zs(2) - zs(1);
    % The field on the axis itself, at every azimuth (and, at the spherical
    % origin, every sampled polar angle). The first nAz rows are the
    % azimuths at the polar angle of the height.
    axisAt = @(z) field(axisPoint(sys, conv, z, az, pols));
    A = NaN(size(zs));
    sg = NaN(numel(zs), nAz);
    for k = 1:numel(zs)
        [G, fin] = axisAt(zs(k));
        if all(fin)
            A(k) = max(vecnorm(G, 2, 2));
            sg(k, :) = G(1:nAz, 3).';
        end
    end
    bad = find(isnan(A), 1);
    if ~isempty(bad)
        unevaluated(end+1, :) = [0 0 zs(bad)];
    end
    runs = runsOfAtLeast(A <= tiny, 5);
    axisLine = ~isempty(runs);
    inLine = @(z) any(z >= zs(runs(:, 1)) - h & z <= zs(runs(:, 2)) + h);
    sgAt = @(z, j) axialAt(axisAt, z, j);
    Aat = @(z) maxAt(axisAt, z);
    cand = zeros(0, 2);
    for k = 1:numel(zs) - 1
        if ~all(isfinite(sg(k:k+1, :)), "all")
            continue
        end
        if any(sg(k, :) == 0)
            cand(end+1, :) = [zs(k) 0]; %#ok<AGROW>
        end
        j = find(sg(k, :) .* sg(k + 1, :) < 0, 1);
        if ~isempty(j)
            try
                cand(end+1, :) = [fzero(@(z) sgAt(z, j), [zs(k) zs(k + 1)]) 0]; %#ok<AGROW>
            catch
            end
        end
    end
    if all(isfinite(sg(end, :))) && any(sg(end, :) == 0)
        cand(end+1, :) = [zs(end) 0];
    end
    for k = 1:numel(zs)
        lo = max(k - 1, 1);
        hi = min(k + 1, numel(zs));
        if ~isfinite(A(k)) || A(k) == 0 || ~all(isfinite(A([lo hi]))) ...
                || A(k) > A(lo) || A(k) > A(hi)
            continue
        end
        try
            zm = fminbnd(@(z) sqrt(Aat(z)), zs(lo), zs(hi), optimset("TolX", 1e-12));
            if isfinite(zm)
                cand(end+1, :) = [zm 1]; %#ok<AGROW>
            end
        catch
        end
    end
    ringAt = @(z, rad) [rad * cos(ang), rad * sin(ang), z * ones(numel(ang), 1)];
    for c = 1:size(cand, 1)
        z = cand(c, 1);
        if inLine(z)
            continue
        end
        known = [reshape([out.Display], 3, []).'; rough];
        if ~isempty(known) && any(vecnorm(known - [0 0 z], 2, 2) <= e)
            continue
        end
        [G, fin] = axisAt(z);
        if ~all(fin) || max(vecnorm(G, 2, 2)) > tiny
            continue
        end
        Jat = @(rad) axisJacobian(Gfun, z, rad, ang);
        resAt = @(rad, J) axisResidual(Gfun, z, rad, ang, J);
        spreadAt = @(rad) axisSpread(axisAt, z, rad, nAz);
        extra = cand(c, 2) * 1e2 * sqrt(eps) * scale / R;
        [J, classified] = limitJacobian(Jat, resAt, spreadAt, e, scale, R, extra);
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
    unevaluated = unique(unevaluated, "rows", "stable");
end
end

function [G, fin] = pushed(cm, sys, conv, Ffun, Q)
% The display field at the model points Q, and whether the model field and
% the display field are finite there.
F = Ffun(Q);
G = cm.pushForward(sys, conv, Q, F);
fin = all(isfinite(F), 2) & all(isfinite(G), 2);
end

function Q = originPoints(sys, conv, az, pols)
% Model points at the origin: every azimuth (polar), every azimuth and polar
% angle (spherical).
if sys == "polar"
    Q = [zeros(numel(az), 1), az];
    return
end
[a, p] = ndgrid(az, pols);
Q = spherePoints(conv, zeros(numel(a), 1), a(:), p(:));
end

function Q = spherePoints(conv, rho, az, pol)
if conv == "iso"
    Q = [rho, pol, az];
else
    Q = [rho, az, pol];
end
end

function Q = axisPoint(sys, conv, z, az, pols)
% Model points on the polar axis at the height z, one per azimuth (the first
% numel(az) rows, at the polar angle of the height); at the spherical origin
% the other polar angles follow.
n = numel(az);
if sys == "cylindrical"
    Q = [zeros(n, 1), az, z * ones(n, 1)];
    return
end
Q = spherePoints(conv, abs(z) * ones(n, 1), az, (z < 0) * pi * ones(n, 1));
if z == 0
    Q = [Q; originPoints(sys, conv, az, pols)];
end
end

function v = axialAt(axisAt, z, j)
% The axial component of the display field on the axis at azimuth number J.
[G, fin] = axisAt(z);
v = G(j, 3);
if ~fin(j)
    v = NaN;
end
end

function v = maxAt(axisAt, z)
% The longest display field vector on the axis at the height z (Inf where the
% model cannot be evaluated).
[G, fin] = axisAt(z);
if all(fin)
    v = max(vecnorm(G, 2, 2));
else
    v = Inf;
end
end

function s = axisSpread(axisAt, z, rad, nAz)
% The largest difference between the axial derivatives of the field on the
% axis (central differences of step rad) at the azimuths.
[Gp, f1] = axisAt(z + rad);
[Gm, f2] = axisAt(z - rad);
if ~all(f1) || ~all(f2)
    s = NaN;
    return
end
Dk = (Gp(1:nAz, :) - Gm(1:nAz, :)) / (2 * rad);
s = max(abs(Dk - mean(Dk, 1)), [], "all");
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

function ok = tendsToZero(r, rnd)
% A quantity R measured on the radii e, e/10, e/100 goes to zero: it is at
% rounding level at e, or it does not grow and falls by a factor of 10 over
% the two steps (or ends at rounding level).
ok = all(isfinite(r)) && (r(1) <= rnd || (r(2) <= r(1) + rnd && r(3) <= r(2) + rnd ...
    && (r(3) <= 0.1 * r(1) || r(3) <= rnd)));
end

function [J0, classified] = limitJacobian(Jat, resAt, spreadAt, e, scale, R, extra)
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
classified = tendsToZero(r, rnd);
if classified && ~isempty(spreadAt)
    % On the axis the axial derivative must not depend on the azimuth.
    classified = tendsToZero([spreadAt(e), spreadAt(e / 10), spreadAt(e / 100)], rnd);
end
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
% The deviation of the field from the linear part on rings of radius rad at
% the heights z, z + rad and z - rad, with the mean over each ring removed
% (the part that depends on the height only), over the radius.
r = 0;
for dz = [0 rad -rad]
    G = Gfun([rad * cos(ang), rad * sin(ang), (z + dz) * ones(numel(ang), 1)]);
    miss = G - mean(G, 1) - rad * [cos(ang), sin(ang)] * J(:, 1:2).';
    r = max(r, max(vecnorm(miss, 2, 2)) / rad);
end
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
