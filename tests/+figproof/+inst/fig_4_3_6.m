function inst = fig_4_3_6(v)
% FIG_4_3_6 Proof instance of figure 4.3.6, from nonuniform_oscillator.ode (T4).
%   INST = figproof.inst.fig_4_3_6(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   theta' = w - a sin(theta) is Lipschitz with constant a, so the orbit
%   is unique (T4). With u = tan(theta/2) it becomes the Riccati equation
%   2u' = w u^2 - 2 a u + w, solved by u = (a + W tan(psi))/w with
%   W = sqrt(w^2 - a^2) and psi = W t/2 + c. For a < w, theta' >= w - a > 0,
%   so theta increases, and each full turn takes 2 pi/W, so the orbit
%   makes floor(T W/(2 pi)) full turns by time T.
import figproof.internal.claim
inst = struct("figure", "4.3.6", "theorems", "T4", ...
    "f", @(x, p) p(1) - p(2)*sin(x), "J", @(x, p) -p(2)*cos(x), ...
    "pbase", [v.w; v.a], "pnames", {["w" "a"]}, "box", [-4 240], ...
    "pbox", [1 1.5; 0.1 0.99], "isMap", false, "claims", [], "move", "end time");
tspan = reshape(v.tspan, 1, []);
turns = floor(tspan(2)*sqrt(v.w^2 - v.a^2)/(2*pi));
inst.claims = [ ...
    figproof.internal.flowClaims("Trajectory", @oscillator, v.theta0, tspan(2)), ...
    claim("increasing", "Trajectory", @(o) all(diff(o.X) > 0), true), ...
    claim("full turns", "Trajectory", @(o) floor((o.X(end) - o.X(1))/(2*pi)), turns)];
end

function theta = oscillator(t, theta0, p)
% The closed solution through THETA0 in (-pi, pi) at the times T. The
% angle of (cos psi, (a cos psi + W sin psi)/w) is theta/2 up to a
% multiple of pi; adding its angle to (cos psi, sin psi) to psi unwraps it.
% That angle is continuous, since the two vectors are never opposite.
w = p(1); a = p(2);
W = sqrt(w^2 - a^2);
psi = W*t/2 + atan((w*tan(theta0/2) - a)/W);
x = cos(psi);
y = a/w*cos(psi) + W/w*sin(psi);
theta = 2*(psi + atan2(y.*cos(psi) - x.*sin(psi), x.*cos(psi) + y.*sin(psi)));
end
