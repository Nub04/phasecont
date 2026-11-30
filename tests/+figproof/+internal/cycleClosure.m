function d = cycleClosure(inst, lc, i)
% CYCLECLOSURE Closure and midpoint gaps of one cycle under ode45.
%   D = figproof.internal.cycleClosure(INST, LC, I) integrates INST.f with
%   ode45 (RelTol = AbsTol = 1e-12) from the first mesh point of cycle I of
%   the LC branch over one period, at the parameters of that row. D(1) is
%   the gap between the end state and the start, D(2) the gap at the middle
%   base point of the mesh, at its mesh time, both divided by the norm of
%   the start. A cycle of the flow gives D near 0.
arguments
    inst (1,1) struct
    lc
    i (1,1) double {mustBeInteger, mustBePositive}
end
[t, x] = lc.cycle(i);
p = figproof.internal.rowParams(inst, lc.FreeIndex, lc.Alpha(i, :));
mid = ceil(numel(t)/2);
[~, U] = ode45(@(s, u) inst.f(u, p), [0 t(mid) t(end)], x(1, :)', ...
    odeset(RelTol = 1e-12, AbsTol = 1e-12));
d = [norm(U(end, :) - x(1, :)) norm(U(2, :) - x(mid, :))]/norm(x(1, :));
end
