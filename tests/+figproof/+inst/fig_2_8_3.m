function inst = fig_2_8_3(v)
% FIG_2_8_3 Proof instance of figure 2.8.3, from logistic_time_state.ode (T4).
%   INST = figproof.inst.fig_2_8_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The model is s' = 1, x' = x(1 - x). The field is polynomial, so each
%   solution is unique (T4), and it is s = s0 + t with
%   x = 1/(1 + (1/x0 - 1) e^(-t)), as for 2.3.4 with r = k = 1. The App
%   claims and figproof.tieField check the drawn field as for 2.8.2.
import figproof.internal.claim
x0 = reshape(v.x0, [], 1);
inst = struct("figure", "2.8.3", "theorems", "T4", ...
    "f", @(x, p) [1; x(2)*(1 - x(2))], "J", @(x, p) [0 0; 0 1 - 2*x(2)], ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-1 11; -1 3], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "window");
sol = @(t, u0, p) [u0(1) + t, 1./(1 + (1./u0(2) - 1).*exp(-t))];
inst.claims = [ ...
    claim("window", "App", @(o) o.Window, reshape(v.window, 1, []), AbsTol = 1e-12), ...
    claim("markers", "App", ...
        @(o) figproof.internal.tagCounts(o, ["pc-field" "pc-trajectory"]), [1 numel(x0)]), ...
    figproof.internal.flowClaims("Trajectories", sol, [v.s0*ones(size(x0)) x0], v.T), ...
    claim("time axis", "Trajectories", @timeAxis, 0, AbsTol = 1e-10)];
end

function g = timeAxis(trs)
% The largest |s - s0 - t| over every sample of every solution.
trs = figproof.internal.trajCell(trs);
g = max(cellfun(@(tr) max(abs(tr.X(:, 1) - tr.X(1, 1) - tr.T(:))), trs));
end
