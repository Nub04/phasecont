function r = closedOrbitChecks(m, options)
%CLOSEDORBITCHECKS Test closed-orbit hypotheses on a grid over a rectangle.
%   R = phasecont.closedOrbitChecks(M, Region = [X0 X1 Y0 Y1], Grid = [NX NY],
%   Gradient = true, Lyapunov = V, Dulac = G, Trapping = true) evaluates
%   the hypotheses of the closed-orbit tests of Strogatz, 3rd ed., Sections
%   7.2 and 7.3, at NX*NY samples of the rectangle of a planar ODE M:
%
%     Gradient  J12 = J21 at every sample (a gradient system, Theorem 7.2.3)
%     Lyapunov  Vdot = grad(V).f has one strict sign away from fixed points
%     Dulac     div(G*f) = G*tr(J) + grad(G).f has one strict sign
%               (G = "1" is Bendixson's criterion)
%     Trapping  f.n <= 0 on the boundary, n the outward normal of each side
%
%   What the result does not claim. A check that holds says that its
%   hypothesis holds at every sample, not on the whole rectangle. No result
%   says that closed orbits are absent or present. The trapping check tests
%   the boundary only and says nothing about fixed points inside it, which
%   the Poincare-Bendixson theorem also needs.
%
%   Every derivative is exact: the Jacobian of M and the gradient of V and G
%   come from the engine's symbolic derivatives, not finite differences. V
%   and G are .ode expressions in the state names, the parameter names and
%   the built-in functions; a fixed quantity, a user function or a table of
%   M is not visible in them.
%
%   Name-value options
%     Region    [X0 X1 Y0 Y1], finite, X0 < X1 and Y0 < Y1, in the order of
%               M.Variables (required)
%     Grid      [NX NY], whole numbers of at least 2; the samples are
%               linspace(X0, X1, NX) by linspace(Y0, Y1, NY), corners
%               included (required)
%     Params    struct or numeric vector of parameter values; a struct
%               changes only the fields it names (default M.ParameterValues)
%     Gradient  true to run the gradient check (default false)
%     Lyapunov  expression V to run the Lyapunov check (default none)
%     Dulac     expression G to run the Dulac check (default none)
%     Trapping  true to run the trapping check (default false)
%     Tol       relative tolerance, 0 <= Tol < 1 (default 1e-9): a value q
%               is zero when |q| <= Tol*S, with S the scale of the check
%
%   At least one check must be asked for.
%
%   R is a struct with the fields Region, Grid, P (the parameters used), Tol,
%   Samples (NX*NY) and one struct per check: Gradient, Lyapunov, Dulac and
%   Trapping. Each has
%     Verdict   "holds on samples", "fails", "inconclusive" or "not run"
%     Reason    one sentence
%     Min, Max  the extremes of the tested quantity
%     MinAt, MaxAt  the (x, y) of each, the first in sample order on a tie
%     Samples   how many samples the check tested
%     Scale     the magnitude S the tolerance is relative to
%   A check that did not run has NaN extremes, [NaN NaN] locations and
%   Samples 0. The tested quantities and the extra fields are:
%     Gradient  q = J12 - J21, S = max norm(J, "fro")
%     Lyapunov  q = Vdot, S = max(|V_x f1| + |V_y f2|); a sample with
%               norm(f) <= Tol*max norm(f) is a fixed-point sample and
%               does not count against the check; extra fields Sign,
%               FixedPointSamples, VMin, VMinAt, VMax, VMaxAt (the range of
%               V) and Expression. V is not tested for positivity.
%     Dulac     q = div(G*f), S = max(|G J11| + |G J22| + |G_x f1| + |G_y f2|);
%               extra fields Sign, ZeroSamples and Expression
%     Trapping  q = f.n on each side, a corner tested against both of its
%               sides; S = max norm(f) on the boundary; Samples is the
%               number of boundary samples, 2*(NX+NY)-4; extra fields Worst
%               (the side of the largest value) and TangentSamples (values
%               that are zero)
%
%   Errors
%     phasecont:orbit:badModel       a map, a delay model, a model that
%                                    uses t, or a model without exactly two
%                                    variables
%     phasecont:model:badOption      a bad or missing option
%     phasecont:orbit:badExpression  V or G does not parse or uses t
%     phasecont:orbit:nonfinite      NaN or Inf in f, J, V, grad V, G or
%                                    grad G at a sample; the message names
%                                    the sample and the quantity. Engine
%                                    derivatives give 0 where a zero tangent
%                                    meets a pole (SPEC section 2), so the
%                                    gradient of sqrt(x^2+y^2) at the origin
%                                    is 0 and raises no error
%
%   Example (Strogatz, Example 7.2.4)
%     m = phasecont.Model.fromEquations(["x' = x*(2-x-y)" ...
%         "y' = y*(4*x-x^2-3)"], Init = struct("x", 1, "y", 1));
%     r = phasecont.closedOrbitChecks(m, Region = [0.1 5 0.1 5], ...
%         Grid = [21 21], Dulac = "1/(x*y)");
%     r.Dulac.Verdict   % "holds on samples", Sign "negative"
%
%   See also phasecont.equilibrium, phasecont.Point.
arguments
    m (1,1) phasecont.Model
    options.Region = []
    options.Grid = []
    options.Params = []
    options.Gradient = false
    options.Lyapunov = []
    options.Dulac = []
    options.Trapping = false
    options.Tol = 1e-9
end

r = phasecont.internal.orbitChecks(m, options);
end
