function g = energyDrift(traj, A)
% ENERGYDRIFT Relative drift of the conserved quantity of a linear center.
%   G = figproof.internal.energyDrift(TRAJ, A) takes one trajectory, an
%   array of them or a cell of them, of x' = A x with a + d = 0 and
%   Delta > 0, and returns the largest max|E - E(1)|/|E(1)| over them, with
%   E = -c x^2 + b y^2 + 2 a x y. Along the flow dE/dt = 0 when d = -a.
%   An empty input gives NaN, which a bound fails.
trs = figproof.internal.trajCell(traj);
g = NaN;
if isempty(trs), return, end
a = A(1,1); b = A(1,2); c = A(2,1);
g = 0;
for k = 1:numel(trs)
    X = trs{k}.X;
    E = -c*X(:, 1).^2 + b*X(:, 2).^2 + 2*a*X(:, 1).*X(:, 2);
    g = max(g, max(abs(E - E(1)), [], "includenan")/abs(E(1)), "includenan");
end
end
