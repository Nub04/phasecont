function d = splitDistance(mu, c)
% SPLITDISTANCE Signed split of the saddle manifolds on y = 0, x > 1.
%   D = figproof.internal.splitDistance(MU, C) is the signed distance on
%   y = 0, x > 1, between the unstable and the stable manifold of the saddle
%   at the origin of x' = y, y' = mu y + x - x^2 + c x y. The Jacobian there
%   is [0 1; 1 mu], with eigenvalues (mu +- sqrt(mu^2 + 4))/2 and
%   eigenvectors (1, lambda). The unstable branch leaves into x > 0, y > 0,
%   passes above the focus at (1, 0) (the flow turns clockwise there, since
%   x' = y) and first meets y = 0 going down. The stable branch, followed
%   backward in time from (1, lambda_s) eps, meets y = 0 going up. The two
%   crossings coincide at a homoclinic orbit, so D changes sign at mu_c.
f = @(t, u) [u(2); mu*u(2) + u(1) - u(1)^2 + c*u(1)*u(2)];
lu = (mu + sqrt(mu^2 + 4))/2;
ls = (mu - sqrt(mu^2 + 4))/2;
e = 1e-6;
down = odeset(RelTol = 1e-12, AbsTol = 1e-14, ...
    Events = @(t, u) figproof.internal.yZero(u, -1));
up = odeset(RelTol = 1e-12, AbsTol = 1e-14, ...
    Events = @(t, u) figproof.internal.yZero(u, 1));
[~, ~, ~, uu] = ode45(f, [0 200], e*[1; lu], down);
[~, ~, ~, us] = ode45(@(t, u) -f(t, u), [0 200], e*[1; ls], up);
d = uu(1, 1) - us(1, 1);
end
