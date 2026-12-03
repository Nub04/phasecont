function out = fig_4_3_6(options)
%FIG_4_3_6 Strogatz, 3rd edition, figure 4.3.6, from nonuniform_oscillator.ode.
%   OUT = FIG_4_3_6() draws the figure; FIG_4_3_6(Plot = false) draws
%   nothing. OUT.Values holds every value the PhaseCont calls use, and
%   OUT.Trajectory the angle.
arguments
    options.Plot (1,1) logical = true
end
v = struct("w", 1, "a", 0.99, "theta0", 0, "tspan", [0 150], "hmax", 0.05, ...
    "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("nonuniform_oscillator.ode");
tr = phasecont.simulate(m, v.theta0, v.tspan, Params = struct("w", v.w, "a", v.a), ...
    RelTol = v.relTol, AbsTol = v.absTol, Hmax = v.hmax);
out = struct("Values", v, "Model", m, "Trajectory", tr);
if ~options.Plot
    return
end
ax = axes(figure);
tr.plot(Var = "theta", Parent = ax);
xlabel(ax, "t");
ylabel(ax, "theta");
end
