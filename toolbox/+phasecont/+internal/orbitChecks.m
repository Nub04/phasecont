function [r, s] = orbitChecks(m, options)
%ORBITCHECKS The checks of phasecont.closedOrbitChecks, with every sample.
%   [R, S] = phasecont.internal.orbitChecks(M, OPTIONS) is the computation
%   behind phasecont.closedOrbitChecks (docs/SPEC.md, section 8ag). OPTIONS
%   is a struct with every name-value option of that function: Region, Grid,
%   Params, Gradient, Lyapunov, Dulac, Trapping and Tol. R is the result of
%   the public function. S holds what was tested at each sample, for a
%   picture:
%
%     X, F    the samples and f there, 2-by-K, in sample order
%     Grid    [NX NY]; sample I + (J-1)*NX is at x number I and y number J
%     Bits    the bits of State: Positive, Negative, Zero and Fixed
%     Gradient, Lyapunov, Dulac   [] for a check that did not run, else q
%             (1-by-K, the tested quantity) and State (1-by-K uint8): one of
%             Positive, Negative and Zero, with Fixed added at a fixed-point
%             sample of the Lyapunov check
%     Trapping  [] when it did not run, else q and State as above, and X, F,
%             Side (1 left, 2 right, 3 bottom, 4 top) and Normal (the
%             outward normal) of the 2*(NX+NY) boundary values, side by side
%             in that order, so a corner appears once for each of its sides
%
%   Errors are those of phasecont.closedOrbitChecks.
checkModel(m);
[x0, x1, y0, y1] = regionOption(options.Region);
[nx, ny] = gridOption(options.Grid);
doGradient = flagOption(options.Gradient, "Gradient");
doTrapping = flagOption(options.Trapping, "Trapping");
lyapunov = expressionOption(options.Lyapunov, "Lyapunov");
dulac = expressionOption(options.Dulac, "Dulac");
tol = options.Tol;
if ~(isnumeric(tol) && isreal(tol) && isscalar(tol) && isfinite(tol) ...
        && tol >= 0 && tol < 1)
    error("phasecont:model:badOption", ...
        "Tol must be a finite real number with 0 <= Tol < 1.");
end
tol = double(tol);
if ~(doGradient || doTrapping || lyapunov ~= "" || dulac ~= "")
    error("phasecont:model:badOption", ...
        "Ask for at least one check: Gradient = true, Lyapunov = V, " + ...
        "Dulac = G or Trapping = true.");
end
if isempty(options.Params) && ~isstruct(options.Params)
    p = m.ParameterValues;
else
    p = m.paramVector(options.Params);
end
p = p(:);

[XX, YY] = ndgrid(linspace(x0, x1, nx), linspace(y0, y1, ny));
X = [XX(:)'; YY(:)'];
K = size(X, 2);
F = phasecont.internal.rhsGaps(m, X, p);   % NaN where the engine refuses
mustBeFiniteAt(F, X, "the vector field f");

s = struct("X", X, "F", F, "Grid", [nx ny], "Bits", bits(), ...
    "Gradient", [], "Lyapunov", [], "Dulac", [], "Trapping", []);

r = struct("Region", [x0 x1 y0 y1], "Grid", [nx ny], "P", p, "Tol", tol, ...
    "Samples", K, "Gradient", notRun(), "Lyapunov", lyapunovNotRun(), ...
    "Dulac", dulacNotRun(), "Trapping", trappingNotRun());

J = [];
if doGradient || dulac ~= ""
    J = jacobians(m.Id, X, p, "the Jacobian of f");
end
if doGradient
    [r.Gradient, s.Gradient] = gradientCheck(J, X, tol);
end
pair = [];
if lyapunov ~= "" && dulac ~= ""
    % One auxiliary model for both expressions; [] when it cannot be used,
    % and then each expression is built and checked on its own, which gives
    % the errors in the order and wording of a single-expression call.
    pair = pairValues(m, lyapunov, dulac, p, X);
end
if lyapunov ~= ""
    if isempty(pair)
        [V, dV] = expressionValues(m, lyapunov, "Lyapunov", "V", p, X);
    else
        V = pair.V;
        dV = pair.dV;
    end
    [r.Lyapunov, s.Lyapunov] = lyapunovCheck(V, dV, F, X, tol, lyapunov);
end
if dulac ~= ""
    if isempty(pair)
        [G, dG] = expressionValues(m, dulac, "Dulac", "g", p, X);
    else
        G = pair.G;
        dG = pair.dG;
    end
    [r.Dulac, s.Dulac] = dulacCheck(G, dG, J, F, X, tol, dulac);
end
if doTrapping
    [r.Trapping, s.Trapping] = trappingCheck(F, X, nx, ny, tol);
end
end

% ---- options ---------------------------------------------------------------

function checkModel(m)
why = phasecont.internal.orbitRefusal(m);
if why == ""
    return
end
error("phasecont:orbit:badModel", ...
    "closedOrbitChecks needs an ODE with two variables that does not " + ...
    "use t and has no delay terms, and this model cannot be checked " + ...
    "because %s.", why);
end

function [x0, x1, y0, y1] = regionOption(v)
if ~(isnumeric(v) && isreal(v) && numel(v) == 4 && all(isfinite(v)))
    error("phasecont:model:badOption", ...
        "Region must be four finite real numbers [x0 x1 y0 y1].");
end
v = double(v(:)');
[x0, x1, y0, y1] = deal(v(1), v(2), v(3), v(4));
if ~(x0 < x1 && y0 < y1)
    error("phasecont:model:badOption", ...
        "Region [x0 x1 y0 y1] needs x0 < x1 and y0 < y1.");
end
end

function [nx, ny] = gridOption(v)
if ~(isnumeric(v) && isreal(v) && numel(v) == 2 && all(isfinite(v)) ...
        && all(v == round(v)) && all(v >= 2))
    error("phasecont:model:badOption", ...
        "Grid must be two whole numbers [nx ny], each at least 2.");
end
nx = double(v(1));
ny = double(v(2));
end

function tf = flagOption(v, name)
if ~((islogical(v) || isnumeric(v)) && isscalar(v) && isreal(v) ...
        && (v == 0 || v == 1))
    error("phasecont:model:badOption", "%s must be true or false.", name);
end
tf = logical(v);
end

function e = expressionOption(v, name)
if isempty(v) && isnumeric(v)
    e = "";
    return
end
if ~((isstring(v) && isscalar(v) && ~ismissing(v)) || ...
        (ischar(v) && (isrow(v) || isempty(v))))
    error("phasecont:model:badOption", ...
        "%s must be a string expression.", name);
end
e = strtrim(string(v));
if e == ""
    error("phasecont:model:badOption", "%s must not be empty.", name);
end
if contains(e, [newline sprintf("\r")])
    error("phasecont:model:badOption", ...
        "%s must be one expression on one line.", name);
end
end

% ---- evaluation ------------------------------------------------------------

function J = jacobians(id, X, p, what)
% J is 4-by-K: rows J11, J21, J12, J22 (the columns of each 2-by-2 J).
% One model_jacobian_batch call (SPEC 8ai-1); bad is the 1-based column the
% engine refused as not finite, or 0.
K = size(X, 2);
[J, bad] = phasecont.internal.gateway("model_jacobian_batch", id, X, p, '');
J = reshape(J, 4, K);
first = find(~all(isfinite(J), 1), 1);
if bad > 0 && (isempty(first) || bad <= first)
    nonfinite(X(:, bad), what);
end
if ~isempty(first)
    nonfinite(X(:, first), what);
end
end

function [E, dE] = expressionValues(m, e, option, symbol, p, X)
% E (1-by-K) and its gradient dE (2-by-K) from an auxiliary model.
names = m.Variables;
params = struct();
for k = 1:numel(m.Parameters)
    params.(m.Parameters(k)) = p(k);
end
init = struct(names(1), 0, names(2), 0);
lines = [names(1) + "' = " + e; names(2) + "' = 0"];
try
    aux = phasecont.Model.fromEquations(lines, Params = params, Init = init, ...
        Name = option + ".ode");
catch err
    if startsWith(err.identifier, "phasecont:engine:") || ...
            startsWith(err.identifier, "phasecont:model:")
        % The place is in a file that the user never sees.
        reason = strip(regexprep(string(err.message), "\S+\.ode:\d+:\d+:\s*", ""));
        if ~endsWith(reason, ".")
            reason = reason + ".";
        end
        cause = MException("phasecont:orbit:badExpression", ...
            "%s = ""%s"" is not an expression this model can evaluate: %s " ...
            + "V and g may use only the variables, parameters and built-in " ...
            + "functions.", option, e, reason);
        cause = addCause(cause, err);
        throw(cause);
    end
    rethrow(err);
end
cleanup = onCleanup(@() delete(aux));
if ~aux.Autonomous || aux.IsDelay || aux.IsMap
    error("phasecont:orbit:badExpression", ...
        "%s = ""%s"" must not use t or delay terms.", option, e);
end
if ~isequal(aux.Variables(:), names(:))
    error("phasecont:orbit:badExpression", ...
        "%s = ""%s"" changed the state names of the model.", option, e);
end
pa = aux.ParameterValues;
full = phasecont.internal.rhsGaps(aux, X, pa);
E = full(1, :);
mustBeFiniteAt(E, X, sprintf("the %s function %s", option, symbol));
dJ = jacobians(aux.Id, X, pa, sprintf("the gradient of %s", symbol));
dE = dJ([1 3], :);   % row 1 of each Jacobian: (d e/dx, d e/dy)
clear cleanup
end

function pair = pairValues(m, v, g, p, X)
% V, G (1-by-K) and their gradients (2-by-K) from one auxiliary model with
% x' = V and y' = G: row 1 of its Jacobian is the gradient of V and row 2
% the gradient of G. The engine differentiates each entry on its own, so the
% values are the ones two single-expression models give. Returns [] on any
% refusal (bad expression, t, non-finite value), so the caller redoes the
% work expression by expression and reports the error as before.
pair = [];
names = m.Variables;
params = struct();
for k = 1:numel(m.Parameters)
    params.(m.Parameters(k)) = p(k);
end
init = struct(names(1), 0, names(2), 0);
lines = [names(1) + "' = " + v; names(2) + "' = " + g];
try
    aux = phasecont.Model.fromEquations(lines, Params = params, Init = init, ...
        Name = "Lyapunov+Dulac.ode");
catch
    return
end
cleanup = onCleanup(@() delete(aux));
if ~aux.Autonomous || aux.IsDelay || aux.IsMap ...
        || ~isequal(aux.Variables(:), names(:))
    return
end
try
    pa = aux.ParameterValues;
    full = phasecont.internal.rhsGaps(aux, X, pa);
    if ~all(isfinite(full), "all")
        return
    end
    K = size(X, 2);
    [J, bad] = phasecont.internal.gateway("model_jacobian_batch", aux.Id, ...
        X, pa, '');
    J = reshape(J, 4, K);
catch
    return
end
if bad > 0 || ~all(isfinite(J), "all")
    return
end
pair = struct("V", full(1, :), "G", full(2, :), "dV", J([1 3], :), ...
    "dG", J([2 4], :));
clear cleanup
end

function mustBeFiniteAt(A, X, what)
bad = find(~all(isfinite(A), 1), 1);
if ~isempty(bad)
    nonfinite(X(:, bad), what);
end
end

function nonfinite(x, what)
error("phasecont:orbit:nonfinite", "%s is NaN or Inf at the sample (%s, %s).", ...
    what, sprintf("%.15g", x(1)), sprintf("%.15g", x(2)));
end

% ---- checks ----------------------------------------------------------------

function [c, v] = gradientCheck(J, X, tol)
q = J(3, :) - J(2, :);
s = max(sqrt(sum(J.^2, 1)));
c = extremes(notRun(), q, X, s);
v = struct("q", q, "State", stateOf(q > tol * s, q < -tol * s));
if all(abs(q) <= tol * s)
    c.Verdict = "holds on samples";
    c.Reason = "J12 = J21 within the tolerance at every sample, the " + ...
        "condition for a gradient system (Strogatz, Theorem 7.2.3), " + ...
        "tested at the samples only.";
else
    c.Verdict = "fails";
    c.Reason = sprintf("J12 - J21 is %.6g at (%.6g, %.6g), so J is " + ...
        "not symmetric there and the field is not a gradient field.", ...
        worstValue(c), worstAt(c));
end
end

function [c, v] = lyapunovCheck(V, dV, F, X, tol, e)
terms = dV .* F;
q = sum(terms, 1);
s = max(sum(abs(terms), 1));
normF = sqrt(sum(F.^2, 1));
fixed = normF <= tol * max(normF);
c = extremes(lyapunovNotRun(), q, X, s);
c.Expression = e;
c.FixedPointSamples = nnz(fixed);
[c.VMin, i] = min(V);
c.VMinAt = X(:, i)';
[c.VMax, i] = max(V);
c.VMaxAt = X(:, i)';
pos = q > tol * s;
neg = q < -tol * s;
away = ~fixed;
v = struct("q", q, "State", stateOf(pos, neg));
v.State(fixed) = bitor(v.State(fixed), bits().Fixed);
if any(pos) && any(neg)
    c.Verdict = "fails";
    c.Sign = "";
    c.Reason = sprintf("Vdot takes both signs on the samples, from %.6g " + ...
        "at (%.6g, %.6g) to %.6g at (%.6g, %.6g).", c.Min, c.MinAt, ...
        c.Max, c.MaxAt);
elseif any(away) && all(neg(away))
    c.Verdict = "holds on samples";
    c.Sign = "negative";
    c.Reason = "Vdot < 0 at every sample that is not a fixed-point " + ...
        "sample, tested at the samples only; V was not tested for " + ...
        "positivity.";
elseif any(away) && all(pos(away))
    c.Verdict = "holds on samples";
    c.Sign = "positive";
    c.Reason = "Vdot > 0 at every sample that is not a fixed-point " + ...
        "sample, tested at the samples only; V was not tested for " + ...
        "positivity.";
elseif ~any(away)
    c.Verdict = "inconclusive";
    c.Sign = "";
    c.Reason = "f is zero within the tolerance at every sample, so no " + ...
        "sample tests the sign of Vdot.";
else
    c.Verdict = "inconclusive";
    c.Sign = "";
    c.Reason = sprintf("Vdot is zero within the tolerance at %d " + ...
        "samples where f is not.", nnz(away & ~pos & ~neg));
end
end

function [c, v] = dulacCheck(G, dG, J, F, X, tol, e)
trJ = J(1, :) + J(4, :);
terms = [G .* trJ; dG .* F];
q = sum(terms, 1);
% The two terms of tr J are apart in the scale: where they cancel, what is
% left is rounding, not a sign.
s = max(sum(abs([G .* J(1, :); G .* J(4, :); dG .* F]), 1));
c = extremes(dulacNotRun(), q, X, s);
c.Expression = e;
pos = q > tol * s;
neg = q < -tol * s;
c.ZeroSamples = nnz(~pos & ~neg);
v = struct("q", q, "State", stateOf(pos, neg));
if any(pos) && any(neg)
    c.Verdict = "fails";
    c.Sign = "";
    c.Reason = sprintf("div(g f) takes both signs on the samples, from " + ...
        "%.6g at (%.6g, %.6g) to %.6g at (%.6g, %.6g).", c.Min, c.MinAt, ...
        c.Max, c.MaxAt);
elseif all(neg)
    c.Verdict = "holds on samples";
    c.Sign = "negative";
    c.Reason = "div(g f) < 0 at every sample, tested at the samples only.";
elseif all(pos)
    c.Verdict = "holds on samples";
    c.Sign = "positive";
    c.Reason = "div(g f) > 0 at every sample, tested at the samples only.";
else
    c.Verdict = "inconclusive";
    c.Sign = "";
    c.Reason = sprintf("div(g f) is zero within the tolerance at %d of " + ...
        "%d samples.", c.ZeroSamples, numel(q));
end
end

function [c, v] = trappingCheck(F, X, nx, ny, tol)
idx = reshape(1:nx*ny, nx, ny);
sides = ["left" "right" "bottom" "top"];
at = {idx(1, :), idx(nx, :), idx(:, 1)', idx(:, ny)'};
q = [-F(1, at{1}), F(1, at{2}), -F(2, at{3}), F(2, at{4})];
cols = [at{:}];
side = repelem(1:4, [ny ny nx nx]);
boundary = unique(cols);
s = max(sqrt(sum(F(:, boundary).^2, 1)));
c = trappingNotRun();
c.Samples = numel(boundary);
c.Scale = s;
[c.Min, i] = min(q);
c.MinAt = X(:, cols(i))';
[c.Max, i] = max(q);
c.MaxAt = X(:, cols(i))';
c.Worst = sides(side(i));
pos = q > tol * s;
c.TangentSamples = nnz(abs(q) <= tol * s);
normals = [-1 1 0 0; 0 0 -1 1];
v = struct("q", q, "State", stateOf(pos, q < -tol * s), "X", X(:, cols), ...
    "F", F(:, cols), "Side", uint8(side), "Normal", normals(:, side));
if s == 0
    c.Verdict = "holds on samples";
    c.Reason = "f is zero at every boundary sample, so no value " + ...
        "points outward.";
elseif any(pos)
    c.Verdict = "fails";
    c.Reason = sprintf("f points outward on the %s side at (%.6g, %.6g), " + ...
        "where f.n = %.6g.", c.Worst, c.MaxAt, c.Max);
else
    c.Verdict = "holds on samples";
    c.Reason = "f.n <= 0 at every boundary sample, tested at the " + ...
        "samples only; the check says nothing about fixed points inside.";
end
end

function b = bits()
b = struct("Positive", uint8(1), "Negative", uint8(2), "Zero", uint8(4), ...
    "Fixed", uint8(8));
end

function state = stateOf(pos, neg)
% One bit per sample: Positive, Negative or Zero.
b = bits();
state = repmat(b.Zero, size(pos));
state(pos) = b.Positive;
state(neg) = b.Negative;
end

function c = extremes(c, q, X, s)
c.Samples = numel(q);
c.Scale = s;
[c.Min, i] = min(q);
c.MinAt = X(:, i)';
[c.Max, i] = max(q);
c.MaxAt = X(:, i)';
end

function v = worstValue(c)
if abs(c.Min) >= abs(c.Max)
    v = c.Min;
else
    v = c.Max;
end
end

function xy = worstAt(c)
if abs(c.Min) >= abs(c.Max)
    xy = c.MinAt;
else
    xy = c.MaxAt;
end
end

% ---- results of checks that did not run -------------------------------------

function c = notRun()
c = struct("Verdict", "not run", "Reason", "The check was not asked for.", ...
    "Min", NaN, "MinAt", [NaN NaN], "Max", NaN, "MaxAt", [NaN NaN], ...
    "Samples", 0, "Scale", NaN);
end

function c = lyapunovNotRun()
c = notRun();
c.Sign = "";
c.FixedPointSamples = 0;
c.VMin = NaN;
c.VMinAt = [NaN NaN];
c.VMax = NaN;
c.VMaxAt = [NaN NaN];
c.Expression = "";
end

function c = dulacNotRun()
c = notRun();
c.Sign = "";
c.ZeroSamples = 0;
c.Expression = "";
end

function c = trappingNotRun()
c = notRun();
c.Worst = "";
c.TangentSamples = 0;
end
