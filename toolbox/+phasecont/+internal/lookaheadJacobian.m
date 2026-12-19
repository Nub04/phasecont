function J2 = lookaheadJacobian(m, u, p, J)
%LOOKAHEADJACOBIAN The Jacobian one Newton step from an equilibrium.
%   J2 = phasecont.internal.lookaheadJacobian(M, U, P, J) takes the
%   Newton step S = -J \ F(U) of the ODE model M at the state U and the
%   parameter vector P with the parameters fixed, where J is the Jacobian
%   at U, and returns the Jacobian at U + S. Point.classify passes it to
%   classifyJacobian, which reads an eigenvalue as zero when that step would
%   move it by at least a quarter of its size (SPEC section 8ac, "Look-ahead
%   at a degenerate stop point").
%
%   J2 is empty, and the matrix alone decides, for a map, a delay model, a
%   model that uses t, a Jacobian with NaN or Inf entries or a zero pivot (a
%   singular J has no finite step), an F that is not finite, a step S with an
%   entry above STEPMAX times max(1, max|U|), an F that is exactly zero (the
%   step is 0, so J2 would be J), and a Jacobian at U + S that has no value.
%   A Point that is not an equilibrium of its model, such as one built by hand
%   away from the solution, has a large step and is left to the matrix rule.
%   The call uses model_rhs and model_jacobian, which Model.rhs and
%   Point.classify use already.
stepMax = 1e-3;
J2 = zeros(0, 0);
if m.IsMap || m.IsDelay || ~m.Autonomous || isempty(J) ...
        || ~all(isfinite(J), "all")
    return
end
try
    F = phasecont.internal.gateway("model_rhs", m.Id, double(u(:)), double(p(:)));
catch err
    if ~startsWith(err.identifier, "phasecont:engine:")
        rethrow(err);
    end
    return
end
F = F(:);
if numel(F) ~= size(J, 1) || ~all(isfinite(F)) || ~any(F)
    return
end
% J(pv, :) = L U. A zero pivot is the only singular case that U \ y would warn
% about, and it has no finite step.
[L, U, pv] = lu(J, "vector");
if any(diag(U) == 0)
    return
end
s = -(U \ (L \ F(pv)));
if ~all(isfinite(s)) || max(abs(s)) > stepMax*max(1, max(abs(u)))
    return
end
J2 = phasecont.internal.modelJacobian(m, u(:) + s, p, 1);
end
