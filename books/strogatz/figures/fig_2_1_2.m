function out = fig_2_1_2(options)
%FIG_2_1_2 Strogatz, 3rd edition, figure 2.1.2, from sine_flow.ode.
%   OUT = FIG_2_1_2() draws the figure; FIG_2_1_2(Plot = false) draws
%   nothing. OUT.Values holds every value the PhaseCont calls use, and
%   OUT.Trajectory the orbit.
arguments
    options.Plot (1,1) logical = true
end
v = struct("x0", pi/4, "tspan", [0 8], "hmax", 0.02, "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("sine_flow.ode");
tr = phasecont.simulate(m, v.x0, v.tspan, RelTol = v.relTol, AbsTol = v.absTol, ...
    Hmax = v.hmax);
out = struct("Values", v, "Model", m, "Trajectory", tr);
if ~options.Plot
    return
end
ax = axes(figure);
tr.plot(Var = "x", Parent = ax);
xlabel(ax, "t");
ylabel(ax, "x");
end
