function out = fig_2_8_2(options)
%FIG_2_8_2 Strogatz, 3rd edition, figure 2.8.2, from logistic_time_state.ode.
%   OUT = FIG_2_8_2() opens the PhasePlane app with the direction field of
%   x' = x(1 - x) drawn over the (t, x) plane, where the state s with
%   s' = 1 stands for time; FIG_2_8_2(Plot = false) builds it with
%   Visible = "off". OUT.App is the app.
arguments
    options.Plot (1,1) logical = true
end
v = struct("window", [0 10 0 2]);
m = strogatzModel("logistic_time_state.ode");
visible = "off";
if options.Plot
    visible = "on";
end
app = phasecont.app.PhasePlane(m, Visible = visible);
app.setWindow(v.window);
app.showField(true);
out = struct("Values", v, "Model", m, "App", app);
end
