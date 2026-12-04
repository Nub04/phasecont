function [value, isterminal, direction] = yZero(u, dir)
% YZERO Event function for ode45: stop when u(2) crosses 0 in direction DIR.
value = u(2);
isterminal = 1;
direction = dir;
end
