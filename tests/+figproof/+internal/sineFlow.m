function x = sineFlow(t, x0, ~)
% SINEFLOW The solution of x' = sin(x) through X0 at the times T.
%   X = figproof.internal.sineFlow(T, X0, P) uses tan(x/2) = tan(x0/2) e^t,
%   which follows from dx/sin(x) = dt, and adds back the multiple of 2 pi
%   that takes 2 atan(tan(x0/2)) to X0, so the solution stays in the band
%   of X0. A start on an equilibrium at an odd multiple of pi stays there:
%   tan(x0/2) is then huge, 2 atan of it is pi or -pi, and the added
%   multiple of 2 pi takes that back to X0. P is unused.
x = 2*atan(tan(x0/2).*exp(t)) + 2*pi*round((x0 - 2*atan(tan(x0/2)))/(2*pi));
end
