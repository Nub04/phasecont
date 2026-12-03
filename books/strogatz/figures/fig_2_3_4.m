function out = fig_2_3_4(options)
%FIG_2_3_4 Strogatz, 3rd edition, figure 2.3.4, from logistic_growth.ode.
%   OUT = FIG_2_3_4() draws the figure; FIG_2_3_4(Plot = false) draws
%   nothing. OUT.Values holds every value the PhaseCont calls use, and
%   OUT.Trajectories one orbit per start in OUT.Values.n0.
arguments
    options.Plot (1,1) logical = true
end
v = struct("r", 1, "k", 10, "n0", [0.5 2 6 8 12 15], "tspan", [0 8], "hmax", 0.05, ...
    "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("logistic_growth.ode");
trs = cell(1, numel(v.n0));
for k = 1:numel(v.n0)
    trs{k} = phasecont.simulate(m, v.n0(k), v.tspan, ...
        Params = struct("r", v.r, "k", v.k), RelTol = v.relTol, ...
        AbsTol = v.absTol, Hmax = v.hmax);
end
out = struct("Values", v, "Model", m, "Trajectories", {trs});
if ~options.Plot
    return
end
ax = axes(figure);
hold(ax, "on");
for k = 1:numel(trs)
    trs{k}.plot(Var = "n", Parent = ax);
end
xlabel(ax, "t");
ylabel(ax, "n");
end
