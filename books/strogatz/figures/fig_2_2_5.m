function out = fig_2_2_5(options)
%FIG_2_2_5 Strogatz, 3rd edition, figure 2.2.5, from rc_circuit.ode.
%   OUT = FIG_2_2_5() draws the figure; FIG_2_2_5(Plot = false) draws
%   nothing. OUT.Values holds every value the PhaseCont calls use, and
%   OUT.Trajectory the charge.
arguments
    options.Plot (1,1) logical = true
end
v = struct("v0", 2, "rr", 2, "cc", 1.5, "q0", 0, "tspan", [0 12], "hmax", 0.05, ...
    "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("rc_circuit.ode");
tr = phasecont.simulate(m, v.q0, v.tspan, ...
    Params = struct("v0", v.v0, "rr", v.rr, "cc", v.cc), ...
    RelTol = v.relTol, AbsTol = v.absTol, Hmax = v.hmax);
out = struct("Values", v, "Model", m, "Trajectory", tr);
if ~options.Plot
    return
end
ax = axes(figure);
tr.plot(Var = "q", Parent = ax);
xlabel(ax, "t");
ylabel(ax, "q");
end
