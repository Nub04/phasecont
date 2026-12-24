function pt = equilibrium(m, x0, options)
%EQUILIBRIUM Find an equilibrium of a model by Newton's method.
%   PT = phasecont.equilibrium(M, X0) solves f(x, p) = 0 from the guess X0
%   at the parameter values of the model and returns a phasecont.Point with
%   Label "EP", its eigenvalues and the parameters used. PT.Stable is true
%   when every eigenvalue has negative real part.
%
%   A delay model (M.IsDelay is true) is refused with
%   phasecont:engine:badArg: phasecont.continuation follows its equilibria.
%
%   On a map (M.IsMap is true) it solves F(x, p) = x for a fixed point, and
%   PT.Eigenvalues holds the multipliers, the eigenvalues of the Jacobian of
%   F. PT.Stable is true when every multiplier has modulus below 1.
%
%   PT = phasecont.equilibrium(M, X0, Iterate = K) on a map solves
%   F^K(x, p) = x, where F^K is F applied K times, for one point of a cycle
%   whose period divides K. PT.Eigenvalues then holds the multipliers of
%   F^K, and PT.Stable is true when they all have modulus below 1.
%
%   Name-value options
%     Params   struct or numeric vector of parameter values; a struct changes
%              only the fields it names (default M.ParameterValues)
%     MaxIter  most Newton iterations (default 50)
%     Tol      tolerance on the step and the residual (default 1e-10),
%              both absolute: for states far below 1 give a smaller Tol
%     Iterate  for a map, the iterate K of F to solve for, a whole number
%              from 1 to 1e6 (default 1); an ODE or delay model refuses it
%              with phasecont:model:badOption
%
%   equilibrium is for ODE models and maps: a delay model raises
%   phasecont:engine:badArg. Use phasecont.continuation with Roots for it.
%
%   If Newton's method does not converge, the call raises the engine error
%   phasecont:engine:numeric.
arguments
    m (1,1) phasecont.Model
    x0 {mustBeNumeric, mustBeReal, mustBeVector}
    options.Params = []
    options.MaxIter (1,1) {mustBeNumeric, mustBeInteger, mustBePositive} = 50
    options.Tol (1,1) {mustBeNumeric, mustBeReal} = 1e-10
    options.Iterate = []
end
if ~(isfinite(options.Tol) && options.Tol > 0)
    error("phasecont:model:badOption", "Tol must be a positive finite number.");
end
% Iterate on a delay model keeps its own refusal below.
if m.IsDelay && isempty(options.Iterate)
    error("phasecont:engine:badArg", "The model has delay terms, and equilibrium is for " ...
        + "ODE models and maps. For a delay model use phasecont.continuation " ...
        + "with Roots = struct(N = ..., ReMin = ...).");
end
n = numel(m.Variables);
if numel(x0) ~= n
    error("phasecont:engine:badArg", "The start vector needs %d states, got %d.", ...
        n, numel(x0));
end
if ~all(isfinite(x0))
    error("phasecont:engine:numeric", "The start vector must be finite.");
end
if isempty(options.Params) && ~isstruct(options.Params)
    p = m.ParameterValues;
else
    p = m.paramVector(options.Params);
end
k = phasecont.internal.iterateOption(m, options.Iterate);
opts = "{""max_newton"":" + phasecont.internal.num2json(options.MaxIter) + ...
    ",""tol_x"":" + phasecont.internal.num2json(options.Tol) + ...
    ",""tol_f"":" + phasecont.internal.num2json(options.Tol);
if isempty(k)
    k = 1;
else
    opts = opts + ",""iterate"":" + phasecont.internal.num2json(k);
end
opts = opts + "}";
[u, ev] = phasecont.internal.gateway("model_equilibrium", m.Id, double(x0(:)), p, char(opts));
record = phasecont.internal.RunRecord(struct( ...
    "Kind", "equilibrium", "Problem", opts, "U0", double(x0(:)), "P", p(:), ...
    "ModelSha", m.SourceSha256, "N", numel(m.Variables), ...
    "Result", struct("U", u(:), "Eigenvalues", ev(:))));
pt = phasecont.Point(U = u, P = p, Eigenvalues = ev, Label = "EP", Model = m, ...
    Record = record, Iterate = k);
end
