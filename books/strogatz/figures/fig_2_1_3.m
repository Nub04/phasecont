function out = fig_2_1_3(options)
%FIG_2_1_3 Strogatz, 3rd edition, figure 2.1.3, from sine_flow.ode.
%   OUT = FIG_2_1_3() draws the figure; FIG_2_1_3(Plot = false) draws
%   nothing. OUT.Values holds every value the PhaseCont calls use, and
%   OUT.Trajectories one orbit per start in OUT.Values.x0.
arguments
    options.Plot (1,1) logical = true
end
v = struct("x0", pi*[-1.75 -1.25 -0.75 -0.25 0.25 0.75 1.25 1.75], "tspan", [0 8], ...
    "hmax", 0.02, "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("sine_flow.ode");
trs = cell(1, numel(v.x0));
for k = 1:numel(v.x0)
    trs{k} = phasecont.simulate(m, v.x0(k), v.tspan, RelTol = v.relTol, ...
        AbsTol = v.absTol, Hmax = v.hmax);
end
out = struct("Values", v, "Model", m, "Trajectories", {trs});
if ~options.Plot
    return
end
ax = axes(figure);
hold(ax, "on");
for k = 1:numel(trs)
    trs{k}.plot(Var = "x", Parent = ax);
end
xlabel(ax, "t");
ylabel(ax, "x");
end
