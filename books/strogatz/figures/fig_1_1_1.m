function out = fig_1_1_1(options)
%FIG_1_1_1 Strogatz, 3rd edition, figure 1.1.1, from lorenz.ode.
%   OUT = FIG_1_1_1() draws the figure; FIG_1_1_1(Plot = false) draws
%   nothing. OUT.Values holds every value the PhaseCont calls use, and
%   OUT.Trajectory the orbit.
arguments
    options.Plot (1,1) logical = true
end
v = struct("sigma", 10, "r", 28, "b", 8/3, "x0", [1 1 1], "tspan", [0 60], ...
    "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("lorenz.ode");
tr = phasecont.simulate(m, v.x0, v.tspan, ...
    Params = struct("sigma", v.sigma, "r", v.r, "b", v.b), ...
    RelTol = v.relTol, AbsTol = v.absTol);
out = struct("Values", v, "Model", m, "Trajectory", tr);
if ~options.Plot
    return
end
ax = axes(figure);
tr.plot(Var = ["x" "z"], Parent = ax);
xlabel(ax, "x");
ylabel(ax, "z");
end
