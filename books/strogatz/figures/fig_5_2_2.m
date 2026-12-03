function out = fig_5_2_2(options)
%FIG_5_2_2 Strogatz, 3rd edition, figure 5.2.2, from linear2.ode.
%   OUT = FIG_5_2_2() opens the PhasePlane app at the matrix Values.abcd,
%   marks the equilibrium found from Values.guess and draws one forward
%   solution of length Values.T from each row of Values.points;
%   FIG_5_2_2(Plot = false) builds it with Visible = "off". OUT.App is
%   the app, OUT.Point the equilibrium and OUT.Trajectories the solutions,
%   in the order of the rows of Values.points.
arguments
    options.Plot (1,1) logical = true
end
v = struct("abcd", [1 1 4 -2], "points", [0.3 0; -0.3 0; 0 0.3; 0 -0.3; 0.2 0.2; 0.2 -0.8], ...
    "guess", [0.1 0.1], "T", 1.2, "window", [-3 3 -3 3]);
m = strogatzModel("linear2.ode");
visible = "off";
if options.Plot
    visible = "on";
end
app = phasecont.app.PhasePlane(m, Visible = visible);
names = ["a" "b" "c" "d"];
for k = 1:4
    app.setParameter(names(k), v.abcd(k));
end
app.setWindow(v.window);
app.setT(v.T);
pt = app.findEquilibrium(v.guess(1), v.guess(2));
n = size(v.points, 1);
trajectories = cell(1, n);
for k = 1:n
    trajectories{k} = app.addTrajectory(v.points(k, 1), v.points(k, 2));
end
out = struct("Values", v, "Model", m, "App", app, "Point", pt);
out.Trajectories = trajectories;
end
