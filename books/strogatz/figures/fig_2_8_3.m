function out = fig_2_8_3(options)
%FIG_2_8_3 Strogatz, 3rd edition, figure 2.8.3, from logistic_time_state.ode.
%   OUT = FIG_2_8_3() opens the PhasePlane app with the direction field of
%   x' = x(1 - x) over the (t, x) plane and one solution from each start
%   (s0, x0(k)); FIG_2_8_3(Plot = false) builds it with Visible = "off".
%   OUT.App is the app and OUT.Trajectories the solutions, in the order of
%   OUT.Values.x0.
arguments
    options.Plot (1,1) logical = true
end
v = struct("window", [0 10 0 2], "x0", [0.1 0.3 1.5 1.9], "s0", 0, "T", 10);
m = strogatzModel("logistic_time_state.ode");
visible = "off";
if options.Plot
    visible = "on";
end
app = phasecont.app.PhasePlane(m, Visible = visible);
app.setWindow(v.window);
app.showField(true);
app.setT(v.T);
n = numel(v.x0);
trajectories = cell(1, n);
for k = 1:n
    trajectories{k} = app.addTrajectory(v.s0, v.x0(k));
end
out = struct("Values", v, "Model", m, "App", app);
out.Trajectories = trajectories;
end
