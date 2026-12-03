function inst = fig_2_1_3(v)
% FIG_2_1_3 Proof instance of figure 2.1.3, from sine_flow.ode (T4).
%   INST = figproof.inst.fig_2_1_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   sin is Lipschitz with constant 1, so each orbit is unique (T4) and
%   equals the closed form of figproof.internal.sineFlow. The equilibria
%   are the multiples of pi, and no orbit crosses one, so each orbit stays
%   in the band between two of them and moves in the direction of
%   sin(x0). V.x0 holds one start per entry.
import figproof.internal.claim
inst = struct("figure", "2.1.3", "theorems", "T4", "f", @(x, p) sin(x), ...
    "J", @(x, p) cos(x), "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, ...
    "box", [-7 7], "pbox", zeros(0, 2), "isMap", false, "claims", [], ...
    "move", "end time");
tspan = reshape(v.tspan, 1, []);
inst.claims = [ ...
    figproof.internal.flowClaims("Trajectories", @figproof.internal.sineFlow, ...
        reshape(v.x0, [], 1), tspan(2)), ...
    claim("monotone", "Trajectories", @(o) all(cellfun(@monotone, o)), true), ...
    claim("stays in its band", "Trajectories", @(o) all(cellfun(@inBand, o)), true)];
end

function ok = monotone(tr)
% Every step moves in the direction of sin at the start.
ok = all(sign(diff(tr.X)) == sign(sin(tr.X(1))));
end

function ok = inBand(tr)
% Every sample lies between the same two multiples of pi as the start.
ok = all(floor(tr.X/pi) == floor(tr.X(1)/pi));
end
