function inst = fig_5_1_2(v)
% FIG_5_1_2 Proof instance of figure 5.1.2, from linear2.ode (T2, T4).
%   INST = figproof.inst.fig_5_1_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   At V.abcd = [0 1 -4 0], tau = 0 and Delta = 4 > 0, so the origin is a
%   center (T2). The field is linear, so each solution is unique (T4).
%   With f = (y, -4x), x f_2 - y f_1 = -(4x^2 + y^2) < 0 away from the
%   origin, so every arrow turns clockwise about it. The app scales each
%   component by a positive factor, which keeps that sign, and
%   figproof.tieField checks each arrow against f.
import figproof.internal.claim
q = @figproof.internal.quiverData;
inst = figproof.internal.linearInstance("5.1.2", ["T2" "T4"], v.abcd, [-3 3; -5 5]);
inst.claims = [ ...
    claim("window", "App", @(o) o.Window, reshape(v.window, 1, []), AbsTol = 1e-12), ...
    claim("markers", "App", @(o) figproof.internal.tagCounts(o, ["pc-field" ...
        "pc-trajectory" "pc-equilibrium-stable" "pc-equilibrium-unstable"]), [1 0 0 0]), ...
    claim("clockwise", "App", ...
        @(o) all(q(o, "X").*q(o, "V") - q(o, "Y").*q(o, "U") < 0, "all"), true)];
inst.move = "window";
end
