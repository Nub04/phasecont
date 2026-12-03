function out = fig_5_1_5(options)
%FIG_5_1_5 Strogatz, 3rd edition, figure 5.1.5, from linear2.ode.
%   OUT = FIG_5_1_5() opens one PhasePlane app per row of Values.abcd. In
%   each it sets that matrix, marks the equilibrium found from
%   Values.guess when the matrix is invertible, and draws one forward
%   solution of length Values.T from each row of Values.points;
%   FIG_5_1_5(Plot = false) builds them with Visible = "off". OUT.Apps,
%   OUT.Points and OUT.Trajectories hold the apps, the equilibria ([] for
%   a singular matrix) and the solutions, one cell per row of Values.abcd.
%   OUT.App is the first app.
arguments
    options.Plot (1,1) logical = true
end
v = struct("abcd", [-2 0 0 -1; -1 0 0 -1; -0.5 0 0 -1; 0 0 0 -1; 1 0 0 -1], ...
    "points", [1 1; 1 -1; -1 1; -1 -1], "guess", [0.1 0.1], "T", 2, "window", [-2 2 -2 2]);
m = strogatzModel("linear2.ode");
visible = "off";
if options.Plot
    visible = "on";
end
names = ["a" "b" "c" "d"];
K = size(v.abcd, 1);
n = size(v.points, 1);
apps = cell(1, K);
points = cell(1, K);
trajectories = cell(1, K);
for j = 1:K
    app = phasecont.app.PhasePlane(m, Visible = visible);
    apps{j} = app;
    for k = 1:4
        app.setParameter(names(k), v.abcd(j, k));
    end
    app.setWindow(v.window);
    app.setT(v.T);
    A = reshape(v.abcd(j, :), 2, 2).';
    if det(A) ~= 0
        points{j} = app.findEquilibrium(v.guess(1), v.guess(2));
    end
    trs = cell(1, n);
    for k = 1:n
        trs{k} = app.addTrajectory(v.points(k, 1), v.points(k, 2));
    end
    trajectories{j} = trs;
end
out = struct("Values", v, "Model", m, "App", apps{1});
out.Apps = apps;
out.Points = points;
out.Trajectories = trajectories;
end
