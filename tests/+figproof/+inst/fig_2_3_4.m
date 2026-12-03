function inst = fig_2_3_4(v)
% FIG_2_3_4 Proof instance of figure 2.3.4, from logistic_growth.ode (T4).
%   INST = figproof.inst.fig_2_3_4(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   N' = r N (1 - N/K) is polynomial, so each orbit is unique (T4) and
%   equals K/(1 + (K/N0 - 1) e^(-r t)). An orbit from N0 > 0 moves toward
%   K, in the direction of K - N0, and stays between N0 and K. V.n0 holds
%   one start per entry.
import figproof.internal.claim
inst = struct("figure", "2.3.4", "theorems", "T4", ...
    "f", @(x, p) p(1)*x*(1 - x/p(2)), "J", @(x, p) p(1)*(1 - 2*x/p(2)), ...
    "pbase", [v.r; v.k], "pnames", {["r" "k"]}, "box", [-1 20], ...
    "pbox", [0.2 3; 5 15], "isMap", false, "claims", [], "move", "end time");
tspan = reshape(v.tspan, 1, []);
k = v.k;
sol = @(t, n0, p) p(2)./(1 + (p(2)/n0 - 1)*exp(-p(1)*t));
inst.claims = [ ...
    figproof.internal.flowClaims("Trajectories", sol, reshape(v.n0, [], 1), tspan(2)), ...
    claim("monotone", "Trajectories", @(o) all(cellfun(@(tr) monotone(tr, k), o)), true), ...
    claim("between start and k", "Trajectories", ...
        @(o) all(cellfun(@(tr) between(tr, k), o)), true)];
end

function ok = monotone(tr, k)
% Every step moves in the direction of K - N0.
ok = all(sign(diff(tr.X)) == sign(k - tr.X(1)));
end

function ok = between(tr, k)
% Every sample lies between the start and K.
ok = all(tr.X >= min(tr.X(1), k) & tr.X <= max(tr.X(1), k));
end
