function out = fig_5_1_2(options)
%FIG_5_1_2 Strogatz, 3rd edition, figure 5.1.2, from linear2.ode.
%   OUT = FIG_5_1_2() opens the PhasePlane app with the direction field of
%   x' = a x + b y, y' = c x + d y at the matrix Values.abcd;
%   FIG_5_1_2(Plot = false) builds it with Visible = "off". OUT.App is the
%   app.
arguments
    options.Plot (1,1) logical = true
end
v = struct("abcd", [0 1 -4 0], "window", [-2 2 -4 4]);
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
app.showField(true);
out = struct("Values", v, "Model", m, "App", app);
end
