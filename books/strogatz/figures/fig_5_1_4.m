function out = fig_5_1_4(options)
%FIG_5_1_4 Strogatz, 3rd edition, figure 5.1.4, from linear2.ode.
%   OUT = FIG_5_1_4() draws the orbit of x' = a x + b y, y' = c x + d y
%   from Values.x0 at the center Values.abcd and marks the state after
%   each fraction of the period in Values.fractions; FIG_5_1_4(Plot =
%   false) draws nothing. The period is 2 pi/sqrt(a d - b c).
%   OUT.Trajectories holds one solution per fraction, each from Values.x0
%   over [0, fraction*period], so its last sample is the marked point.
arguments
    options.Plot (1,1) logical = true
end
v = struct("abcd", [0 1 -4 0], "x0", [1 0], "fractions", [0.25 0.5 0.75 1], ...
    "hmax", 0.01, "relTol", 1e-10, "absTol", 1e-12);
m = strogatzModel("linear2.ode");
p = struct("a", v.abcd(1), "b", v.abcd(2), "c", v.abcd(3), "d", v.abcd(4));
period = 2*pi/sqrt(v.abcd(1)*v.abcd(4) - v.abcd(2)*v.abcd(3));
n = numel(v.fractions);
trajectories = cell(1, n);
for k = 1:n
    trajectories{k} = phasecont.simulate(m, v.x0, [0 v.fractions(k)*period], ...
        Params = p, Hmax = v.hmax, RelTol = v.relTol, AbsTol = v.absTol);
end
out = struct("Values", v, "Model", m);
out.Trajectories = trajectories;
if ~options.Plot
    return
end
ax = axes(figure);
hold(ax, "on");
trajectories{end}.plot(Var = ["x" "y"], Parent = ax);
points = cell2mat(cellfun(@(tr) tr.X(end, :), trajectories(:), UniformOutput = false));
plot(ax, points(:, 1), points(:, 2), "ko", MarkerFaceColor = "w");
xlabel(ax, "x");
ylabel(ax, "y");
end
