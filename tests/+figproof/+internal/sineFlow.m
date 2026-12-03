function x = sineFlow(t, x0, ~)
% SINEFLOW The solution of x' = sin(x) through X0 at the times T.
%   X = figproof.internal.sineFlow(T, X0, P) uses tan(x/2) = tan(x0/2) e^t,
%   which follows from dx/sin(x) = dt, and adds back the multiple of 2 pi
%   nearest X0, so the solution stays in the band of X0. P is unused.
x = 2*atan(tan(x0/2).*exp(t)) + 2*pi*round(x0/(2*pi));
end
