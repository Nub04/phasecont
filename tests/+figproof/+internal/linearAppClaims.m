function c = linearAppClaims(A, window, nTraj, options)
% LINEARAPPCLAIMS Claims on a PhasePlane of x' = A x.
%   C = figproof.internal.linearAppClaims(A, WINDOW, NTRAJ) returns, in
%   group App, "window" (the move claim of the app rows, AbsTol 1e-12),
%   "markers" (counts of the tags pc-equilibrium-stable,
%   pc-equilibrium-unstable, pc-equilibrium-unknown, pc-eigenvector and
%   pc-trajectory) and, for a saddle, "eigenvector lines" (lineGap of the
%   directions of the drawn lines, from their XData and YData, against
%   eigLines, bound 1e-9). PhasePlane marks a point with the stable tag
%   when every eigenvalue has a negative real part and with the unstable
%   tag otherwise, and draws two eigenvector lines at a saddle only. The
%   computed eigenvalues of a center have real parts at rounding level of
%   either sign, so for a center "markers" counts the two equilibrium tags
%   together: [1 0 0 NTRAJ] for stable + unstable, unknown, eigenvector
%   and trajectory.
%   HasPoint = false is for an app with no equilibrium marked: markers
%   [0 0 0 0 NTRAJ] and no line claim.
arguments
    A (2,2) double
    window (1,4) double
    nTraj (1,1) double
    options.HasPoint (1,1) logical = true
end
import figproof.internal.claim
tags = ["pc-equilibrium-stable" "pc-equilibrium-unstable" "pc-equilibrium-unknown" ...
    "pc-eigenvector" "pc-trajectory"];
kind = figproof.internal.linearKind(A);
if ~options.HasPoint
    want = [0 0 0 0 nTraj];
elseif kind == "saddle"
    want = [0 1 0 2 nTraj];
elseif startsWith(kind, "stable")
    want = [1 0 0 0 nTraj];
elseif startsWith(kind, "unstable")
    want = [0 1 0 0 nTraj];
elseif kind == "center"
    want = [1 0 0 nTraj];
else
    error("figproof:badInstance", "linearAppClaims: no marker rule for a %s.", kind);
end
c = [ ...
    claim("window", "App", @(o) o.Window, window, AbsTol = 1e-12), ...
    claim("markers", "App", @(o) markerCounts(o, tags, kind, options.HasPoint), want)];
if options.HasPoint && kind == "saddle"
    c(end + 1) = claim("eigenvector lines", "App", ...
        @(o) figproof.internal.lineGap(drawnLines(o), figproof.internal.eigLines(A)), ...
        1e-9, Kind = "bound");
end
end

function U = drawnLines(app)
% The direction of each eigenvector line as drawn, from its first point to
% its last, made unit length, one row each. A line of zero length gives a
% NaN row, and lineGap returns Inf for it.
h = findall(app.Axes, "Tag", "pc-eigenvector");
U = zeros(0, 2);
for k = 1:numel(h)
    d = [h(k).XData(end) - h(k).XData(1), h(k).YData(end) - h(k).YData(1)];
    U = [U; d/norm(d)]; %#ok<AGROW>
end
end

function c = markerCounts(app, tags, kind, hasPoint)
% tagCounts, with the two equilibrium tags summed for a center.
c = figproof.internal.tagCounts(app, tags);
if hasPoint && kind == "center"
    c = [c(1) + c(2), c(3:end)];
end
end
