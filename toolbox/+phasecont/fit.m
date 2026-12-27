function r = fit(m, x0, P, t, Y, options)
%FIT Fit model parameters to trajectory data (Levenberg-Marquardt).
%   R = phasecont.fit(M, X0, P, T, Y, Fit = "a", Observe = "x", T0 = 0, ...
%       Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, GradTol = 1e-8, ...
%       StepTol = 1e-8, MaxIter = 200) changes the parameters named in Fit
%   until the model, started from X0 at time T0, matches the data Y at the
%   times T. It returns a phasecont.FitResult.
%
%   X0 is one start state, n-by-1; it is not fitted. P is an np-by-1
%   vector, a scalar struct that changes named parameters, or [] for the
%   values in the model. It holds the start values of the fit and the fixed
%   values of the parameters that are not in Fit. T is a vector of S times
%   that increase and are all greater than T0. Y is S-by-K, and column k
%   holds the data of the variable Observe(k).
%
%   The fit minimizes F = 1/2 * sum of (model - data).^2 with Algorithm 3.16
%   of Madsen, Nielsen and Tingleff, Methods for Non-Linear Least Squares
%   Problems, 2nd ed., 2004. The Jacobian is a forward difference. Each
%   iteration is one phasecont.ensemble call on the CPU in double precision.
%   The residuals are not weighted and there are no bounds.
%
%   Nothing here has a default. These options are required:
%     Fit        string array of parameter names to fit
%     Observe    string array of variable names the data belongs to
%     T0         time of the start state
%     Dt         step of Runge-Kutta 4, or
%     Rtol, Atol tolerances of Dormand-Prince 5(4), as in phasecont.ensemble,
%                which also takes them as RelTol and AbsTol.
%     FdStep     relative step of the forward difference: column j of the
%                Jacobian uses FdStep*max(abs(q_j), s_j). Nielsen et al. use
%                1e-7 in their examples.
%     FdScale    s_j, the size of parameter j below which the step stops
%                shrinking, as TypicalX does in the MathWorks optimizers. A
%                positive finite scalar, or one value per fitted parameter in
%                the order of Fit. Choose a value near the smallest size of
%                the parameter that the model can tell apart.
%     Tau       start damping, mu = Tau*max(diag(J'*J)). They give 1e-6 for
%                a good start and 1e-3 or 1 otherwise.
%     GradTol    stop when max(abs(J'*f)) <= GradTol
%     StepTol    stop when norm(h) <= StepTol*(norm(q) + StepTol)
%     MaxIter    most trial steps
%   Reaching MaxIter is not an error; R.Converged is false then, and also
%   when the final cost is not finite. FdStep and
%   FdScale must be large enough to move every fitted parameter: a step that
%   leaves q_j unchanged in double precision raises phasecont:fit:badOption.
%
%   Two options are optional:
%     MaxSteps   most steps of one member, passed to phasecont.ensemble,
%                whose limit is 100000 when MaxSteps is not given or is
%                empty, as for Dt, Rtol and Atol
%     Starts     |Fit|-by-K matrix of start values, one column per start,
%                rows in the order of Fit. They replace the fitted values
%                in P, which still gives the other parameters. The K fits
%                run in lockstep, one ensemble call per iteration for all
%                starts still running, and each start gives the same bits
%                as a fit from that start alone. R is the start with the
%                lowest Cost (a tie keeps the lower index); R.Starts holds
%                every start and R.BestStart the index of R. A start that
%                would raise startFailed, jacobianFailed, unidentifiable or
%                the badOption of FdStep has Stop "failed" and its error in
%                Error, and the fit warns phasecont:fit:someStartsFailed.
%                When every start fails, the error of the first is raised
%                with "In start k:" before its message. An empty Starts of
%                any size is the same as none. A Starts that is not a
%                finite real |Fit|-by-K matrix raises phasecont:fit:badStarts.
%
%   A trial point that does not finish is a rejected step. A start point
%   that does not finish raises phasecont:fit:startFailed, and so does a
%   start that needs more steps than MaxSteps allows. A
%   perturbed point that does not finish, at the start or at an accepted
%   trial point, raises phasecont:fit:jacobianFailed. Both messages name
%   MaxSteps when the member stopped at the step limit. A parameter whose
%   Jacobian column is exactly zero raises phasecont:fit:unidentifiable; this
%   is reliable with Dt and is not guaranteed with Rtol and Atol. The warning
%   phasecont:ensemble:memberStopped is off while the fit runs, and so is
%   phasecont:ensemble:stepLimit. Ctrl+C
%   cancels the run. A map (M.IsMap) is refused with phasecont:fit:mapModel.
%   A model whose right-hand side uses a function from a "table" line, erf,
%   erfc, lgamma or a Bessel function cannot be fitted, though simulate runs
%   it: the fit runs phasecont.ensemble, which raises
%   phasecont:engine:unsupportedModel. A delay model cannot be fitted either.
%
%   Parameters that act only together, such as a and b in x' = -(a+b)*x,
%   are estimated, but their values are arbitrary: when the Jacobian, with
%   columns of length 1, has a singular value below 1e-6 of its largest, the
%   fit warns phasecont:fit:notIdentifiable and names them.
%   With FdScale far above abs(q_j) the forward difference bends column j and
%   can hide this. So where the ratio of those singular values is below
%   100*FdStep*s_j/abs(q_j) for such a parameter, the columns are taken once
%   more with steps of FdStep*abs(q_j), one more ensemble call, and tested by
%   the same limit. R.Jacobian and the estimates are those of the fit.
%
%   A parameter without effect on the data raises
%   phasecont:fit:unidentifiable where its Jacobian column is zero (above).
%   With Rtol and Atol the column can be noise of the solver instead. A
%   parameter with a column below 1e-3 of the data is then moved by a
%   hundredth and run with Runge-Kutta 4 at 4000 steps; when the observed
%   values keep every bit, the fit warns phasecont:fit:notIdentifiable and
%   says that the data do not depend on it. It says so only where those
%   fixed steps give the curve of the fit within 100 times Rtol and Atol,
%   since they can step over a short event.
%
%   A stop on the step test can leave a parameter unmoved when the observed
%   variables differ very much in size, such as 1e7 to 1, or when a parameter
%   is very small or very large, such as 1e-9. A stop on the
%   gradient test can do so too: GradTol is compared with J'*f as it is, so it
%   is met early by data of small size, such as 1e-6. Then the fit warns
%   phasecont:fit:stoppedShort and names the parameter; the estimates are as
%   they are. A smaller StepTol or GradTol can let the fit go on. Where the
%   warning stays, rescale the model and the data so that the observed
%   variables and the fitted parameters are near 1.
%
%   With Rtol and Atol a model that uses t takes steps of at most
%   (T(end) - T0)/2000, as phasecont.ensemble does. MaxStep is not an
%   option: MaxSteps is the number of steps. A shorter pulse can be stepped
%   over; with Dt well below its length it is not.
%
%   The solver can be far off on a short pulse, or on another switch in t,
%   without a sign of it. So with Rtol and Atol a model that uses t and has a
%   switch or a corner (heav, sign, if, mod, flr, ceil, abs, max, min or a
%   comparison) is solved once more at the estimates with tighter tolerances,
%   one more ensemble call. When that solution moves a parameter by more than
%   a hundredth and the fit's own solution does not, the fit warns
%   phasecont:fit:inaccurate and gives the Rtol and Atol to fit again with.
%   That solution can step over a short event too. So before it warns, and
%   where it does not depend on a parameter at all, one more call takes steps
%   of at most (T(end) - T0)/20000. Where this moves such a parameter or does
%   not see it either, the fit gives the same warning and says to use Dt. A
%   smooth pulse, such as a narrow Gauss curve, is not checked. A run with Dt
%   is not checked either: a jump inside a step leaves an error in proportion
%   to Dt, so compare with a fit at a smaller Dt.
%
%   See also phasecont.ensemble, phasecont.FitResult, phasecont.simulate.
arguments
    m (1,1) phasecont.Model
    x0
    P
    t
    Y
    options.Fit = []
    options.Observe = []
    options.T0 = []
    options.Dt = []
    options.Rtol = []
    options.Atol = []
    options.RelTol = []
    options.AbsTol = []
    options.R = []
    options.A = []
    options.FdStep = []
    options.FdScale = []
    options.Tau = []
    options.GradTol = []
    options.StepTol = []
    options.MaxIter = []
    options.MaxSteps = []
    options.MaxS = []
    options.MaxSt = []
    options.MaxSte = []
    options.Starts = []
    options.MaxStep = []
end

% Declared so that MaxStep is not read as a shortened MaxSteps.
if ~isempty(options.MaxStep)
    error("phasecont:fit:badOption", ...
        "MaxStep is not an option: MaxSteps is the number of steps. The largest step length, Hmax in simulate and ensemble, cannot be set in a fit.");
end
options = phasecont.internal.maxStepsAlias(options, "phasecont:fit:badOption");
[options, said] = phasecont.internal.toleranceAlias(options, ["Rtol" "Atol"], ...
    "phasecont:fit:badOption");
if m.IsMap
    error("phasecont:fit:mapModel", ...
        "fit fits ODE models, and this model is a map (x(t+1)=... or @ meth=discrete). Fitting a map is not supported.");
end

% A missing required option is reported first, then a bad value. Dt, Rtol and
% Atol are checked by ensemble on the first call.
required = ["Fit" "Observe" "T0" "FdStep" "FdScale" "Tau" "GradTol" "StepTol" ...
    "MaxIter"];
ids = ["missingFit" "missingObserve" "missingTime" "missingFdStep" ...
    "missingFdScale" "missingTau" "missingGradTol" "missingStepTol" ...
    "missingMaxIter"];
for k = 1:numel(required)
    if isempty(options.(required(k)))
        error("phasecont:fit:" + ids(k), ...
            "%s is required. It has no default.", required(k));
    end
end
t0 = options.T0;
if ~(isnumeric(t0) && isreal(t0) && isscalar(t0) && isfinite(t0))
    error("phasecont:fit:badOption", "T0 must be a finite real number.");
end
for name = ["FdStep" "Tau" "GradTol" "StepTol"]
    v = options.(name);
    if ~(isnumeric(v) && isreal(v) && isscalar(v) && isfinite(v) && v > 0)
        error("phasecont:fit:badOption", ...
            "%s must be a positive finite number.", name);
    end
end
maxIter = options.MaxIter;
if ~(isnumeric(maxIter) && isreal(maxIter) && isscalar(maxIter) ...
        && isfinite(maxIter) && maxIter >= 1 && maxIter == fix(maxIter))
    error("phasecont:fit:badOption", "MaxIter must be a positive integer.");
end
t0 = double(t0);
fdStep = double(options.FdStep);
tau = double(options.Tau);
gradTol = double(options.GradTol);
stepTol = double(options.StepTol);
maxIter = double(maxIter);

n = numel(m.Variables);
fitNames = nameList(options.Fit, "badFit", "Fit");
obsNames = nameList(options.Observe, "badObserve", "Observe");
[found, fitIdx] = ismember(fitNames, m.Parameters);
if ~all(found)
    error("phasecont:model:unknownParameter", ...
        "The model has no parameter named ""%s"".", fitNames(find(~found, 1)));
end
[found, obsIdx] = ismember(obsNames, m.Variables);
if ~all(found)
    error("phasecont:fit:unknownVariable", ...
        "The model has no variable named ""%s"".", obsNames(find(~found, 1)));
end
fitIdx = fitIdx(:);
obsIdx = obsIdx(:);
nf = numel(fitIdx);
nObs = numel(obsIdx);
fdScale = options.FdScale;
if ~(isnumeric(fdScale) && isreal(fdScale) && isvector(fdScale) ...
        && (isscalar(fdScale) || numel(fdScale) == nf) ...
        && all(isfinite(fdScale)) && all(fdScale > 0))
    error("phasecont:fit:badOption", ...
        "FdScale must be a positive finite number or a vector of %d of them, one per name in Fit.", ...
        nf);
end
fdScale = double(fdScale(:)) .* ones(nf, 1);

if ~(isnumeric(x0) && isreal(x0) && isvector(x0) && numel(x0) == n && all(isfinite(x0)))
    how = "";
    if isnumeric(x0) && ~isempty(x0) && ~isvector(x0)
        how = " Write it as one row or one column, not as a matrix.";
    end
    error("phasecont:model:badStart", "%s", ...
        sprintf("X0 must be one finite real start state with %d values.", n) + how);
end
x0 = double(x0(:));
if isnumeric(P) && isempty(P)
    p0 = m.ParameterValues(:);
else
    p0 = m.paramVector(P);
end
starts = options.Starts;
given = ~(isnumeric(starts) && isempty(starts));
if given
    if ~(isnumeric(starts) && isreal(starts) && ismatrix(starts) ...
            && size(starts, 1) == nf && size(starts, 2) >= 1 ...
            && all(isfinite(starts), "all"))
        error("phasecont:fit:badStarts", ...
            "Starts must be a finite real %d-by-K matrix: one row per name in Fit, one column per start.", ...
            nf);
    end
    Q0 = double(starts);
else
    Q0 = p0(fitIdx);
end

if isnumeric(t) && isempty(t)
    error("phasecont:fit:badTime", "T holds no times: give at least one data time after T0.");
end
if ~(isnumeric(t) && isreal(t) && isvector(t) && all(isfinite(t)))
    error("phasecont:fit:badTime", "T must be a vector of finite real times.");
end
t = double(t(:));
if ~issorted(t, "strictascend") || t(1) <= t0
    hint = "";
    if t(1) == t0
        hint = " Remove the row at T0; X0 is the state there.";
    end
    error("phasecont:fit:badTime", ...
        "The data times must increase and all be greater than T0 = %.6g.%s", t0, hint);
end
nTimes = numel(t);
if ~(isnumeric(Y) && isreal(Y) && ismatrix(Y) && isequal(size(Y), [nTimes nObs]))
    error("phasecont:fit:badData", ...
        "Y must be a finite real %d-by-%d matrix: one row per time, one column per observed variable. Y is %s.", ...
        nTimes, nObs, strjoin(string(size(Y)), "-by-"));
end
bad = find(~all(isfinite(Y), 2), 1);
if ~isempty(bad)
    error("phasecont:fit:badData", ...
        "Y has a value that is not a finite number in row %d, the data at t = %.6g. Fill that value in or remove that time.", bad, t(bad));
end
Y = double(Y);

ctx = struct("m", m, "x0", x0, "p0", p0, "fitIdx", fitIdx, "obsIdx", obsIdx, ...
    "fdStep", fdStep, "fdScale", fdScale, "tspan", [t0; t].', "nTimes", nTimes, "Y", Y, ...
    "method", {methodArgs(options)}, "fitNames", fitNames);
% The spellings of the two tolerances as the caller wrote them.
ctx.said = said;
% A run with Rtol and Atol of a model that uses t takes capped steps, and a
% switch in such a model needs more care than a smooth right-hand side.
ctx.capped = isempty(options.Dt) && ~m.Autonomous;
ctx.switched = ctx.capped && hasSwitch(m);
ctx.fixed = ~isempty(options.Dt) && ~m.Autonomous;

% The warning for members that stop is expected here: a trial point may
% leave the region where the model has a solution. Restore it on any exit.
warnId = "phasecont:ensemble:memberStopped";
saved = warning("query", warnId);
warning("off", warnId);
restore = onCleanup(@() warning(saved)); %#ok<NASGU>
% A start that needs more steps than MaxSteps allows is refused with its own
% error, so the warning of ensemble about the count is off too.
stepId = "phasecont:ensemble:stepLimit";
savedSteps = warning("query", stepId);
warning("off", stepId);
restoreSteps = onCleanup(@() warning(savedSteps)); %#ok<NASGU>

cfg = struct("tau", tau, "gradTol", gradTol, "stepTol", stepTol, ...
    "maxIter", maxIter, "nf", nf);
K = size(Q0, 2);
S = cell(1, K);
for k = 1:K
    S{k} = newStart(Q0(:, k), maxIter);
end
% Each pass makes one ensemble call for the points of every start that is
% still running: its start point or its trial point. A fit without Starts
% is the case K = 1.
while true
    live = find(cellfun(@(s) s.phase ~= "end", S));
    if isempty(live)
        break
    end
    blocks = cell(1, numel(live));
    etas = cell(1, numel(live));
    keep = false(1, numel(live));
    for i = 1:numel(live)
        k = live(i);
        try
            [blocks{i}, etas{i}] = perturb(ctx, S{k}.point);
            keep(i) = true;
        catch err
            S{k} = failStart(S{k}, err);
        end
    end
    live = live(keep);
    if isempty(live)
        continue
    end
    blocks = blocks(keep);
    etas = etas(keep);
    pm = [blocks{:}];
    res = phasecont.ensemble(ctx.m, repmat(ctx.x0, 1, size(pm, 2)), pm, ...
        ctx.tspan, "Backend", "cpu", "Precision", "double", ctx.method{:});
    for i = 1:numel(live)
        k = live(i);
        ev = unpack(ctx, res, (i - 1) * (nf + 1), etas{i});
        try
            S{k} = advance(S{k}, ev, ctx, cfg);
        catch err
            S{k} = failStart(S{k}, err);
        end
    end
end

results = cell(1, K);
ids = cell(1, K);
for k = 1:K
    results{k} = resultFields(S{k}, ctx, obsNames, t, nObs);
end
[dead, weak] = dataChecks(ctx, results);
[coarse, finer, unseen] = coarseEstimates(ctx, results, dead, weak);
judged = judgingJacobians(ctx, results, finer, stepTol);
for k = 1:K
    [results{k}.Warnings, ids{k}] = fitWarnings(results{k}, judged{k}, dead{k}, weak{k}, ...
        coarse{k}, unseen{k}, ctx, stepTol);
end
failed = cellfun(@(s) s.stop == "failed", S);
if ~given
    if failed
        rethrow(S{1}.err);
    end
    v = results{1};
    v.Starts = phasecont.FitResult.empty(1, 0);
    r = phasecont.FitResult(v);
    warnResult(v.Warnings, ids{1});
    return
end
if all(failed)
    err = S{1}.err;
    throw(MException(err.identifier, "%s", "In start 1: " + string(err.message)));
end
each = phasecont.FitResult.empty(1, 0);
for k = 1:K
    each(k) = phasecont.FitResult(results{k});
end
costs = cellfun(@(v) v.Cost, results);
costs(failed) = NaN;
[~, best] = min(costs);        % min skips NaN and keeps the first of a tie
v = results{best};
v.Starts = each;
v.BestStart = best;
r = phasecont.FitResult(v);
if any(failed)
    warning("phasecont:fit:someStartsFailed", ...
        "%d of %d starts failed. Their entries in R.Starts have Stop ""failed"" and hold the error in Error.", ...
        nnz(failed), K);
end
warnResult(v.Warnings, ids{best});
end

function warnResult(texts, ids)
% Raises the warnings TEXTS of a result, each with its id.
for k = 1:numel(texts)
    warning(ids(k), "%s", texts(k));
end
end

function [texts, ids] = fitWarnings(v, J, dead, weak, coarse, unseen, ctx, stepTol)
% What to warn about the result fields V: the parameters DEAD that the data
% do not depend on and WEAK that they cannot tell apart, or else the
% parameters COARSE that a more accurate solution moves or UNSEEN that a
% solution with these tolerances can step over, and a parameter that a stop
% on the step or the gradient test left far from where the data point, which
% stoppedShort judges with the Jacobian J.
texts = strings(0, 1);
ids = strings(0, 1);
if any(dead)
    one = ["estimate is" "it"];
    if nnz(dead) > 1
        one = ["estimates are" "them"];
    end
    texts = "The data do not depend on " + strjoin(v.Fit(dead), ", ") + " here, so the " ...
        + one(1) + " arbitrary. Leave " + one(2) + " out of Fit and fit again." + stepOverHint(ctx);
end
if any(weak)
    texts(end+1, 1) = "The data cannot tell " + strjoin(v.Fit(weak), ", ") + " apart here: only a " ...
        + "combination of them is fixed, so each estimate is arbitrary. Leave one of them " ...
        + "out of Fit and fit again.";
end
if ~isempty(texts)
    ids = repmat("phasecont:fit:notIdentifiable", size(texts));
    return
end
if any(unseen)
    texts = "The estimates may be far from the best ones for " + strjoin(v.Fit(unseen), ", ") ...
        + ". Give Dt instead, a small part of the length of the shortest event, and fit " ...
        + "again: a short pulse or another short event in t can be stepped over with these " ...
        + "tolerances.";
    ids = "phasecont:fit:inaccurate";
elseif any(coarse)
    [rtol, atol] = checkTolerances(ctx);
    texts = sprintf("The estimates may be far from the best ones for %s. Set %s = %g and " ...
        + "%s = %g, start from these estimates and fit again, until this warning is gone. " ...
        + "A solution computed with these tolerances still moves them: a switch or a short " ...
        + "pulse in t needs tighter tolerances than a smooth model.", ...
        strjoin(v.Fit(coarse), ", "), ctx.said(1), rtol, ctx.said(2), atol);
    ids = "phasecont:fit:inaccurate";
end
late = stoppedShort(J, v, ctx, stepTol);
% A step stop with estimates that a more accurate solution moves is the noise
% of the step sizes in J, which the warning above has named, and not observed
% variables of different size.
if any(late) && ~(v.Stop == "step" && any(coarse | unseen) && ~sizesApart(ctx))
    moved = "The fit stopped on its " + v.Stop + " test, but the data still move " ...
        + strjoin(v.Fit(late), ", ");
    if v.Stop == "step"
        said = moved + ". Set a smaller StepTol, such as 1e-14, and fit again. If the " ...
            + "warning stays, rescale the model and the data so that the observed " ...
            + "variables and the fitted parameters are near 1. The estimate may be far " ...
            + "from the best one: sizes far from 1 or far apart can do this.";
    else
        % What to do comes first: the status line of Studio shows the start.
        said = moved + ". Set a much smaller GradTol, such as 1e-30, or rescale the model " ...
            + "and the data so that the observed variables and the fitted parameters are " ...
            + "near 1, and fit again. The estimate may be far from the best one: " ...
            + "GradTol is compared with the gradient as it is, so data of small size " ...
            + "meet it early.";
    end
    texts = [said; texts];
    ids = ["phasecont:fit:stoppedShort"; ids];
end
end

function J = judgingJacobians(ctx, results, finer, stepTol)
% The Jacobian of every start that stoppedShort reads: that of the result, or
% the one of FINER where coarseEstimates took it. With Rtol and Atol a change
% of any parameter changes the steps, so a column can be noise. It can hide a
% parameter, as where observed variables differ much in size and the noise of
% one covers another, and it can show a move that is not there. In the first
% case, and before a parameter is named, the Jacobian is taken with fixed
% steps, one ensemble call for all starts, where those give the curve of the
% fit.
steps = 4000;     % of Runge-Kutta 4 from T0 to the last time
margin = 100;     % times the tolerances, between the two curves
K = numel(results);
J = finer;
for k = 1:K
    if isempty(J{k})
        J{k} = results{k}.Jacobian;
    end
end
if any(strcmp(ctx.method(1:2:end), 'Dt'))
    return
end
differ = sizesApart(ctx);
use = false(1, K);
blocks = cell(1, K);
etas = cell(1, K);
for k = 1:K
    v = results{k};
    if any(v.Stop == ["step" "gradient"]) && ~isempty(v.Jacobian) ...
            && (differ || any(stoppedShort(J{k}, v, ctx, stepTol)))
        [blocks{k}, etas{k}] = perturb(ctx, v.Estimate);
        use(k) = true;
    end
end
if ~any(use)
    return
end
pm = [blocks{use}];
res = phasecont.ensemble(ctx.m, repmat(ctx.x0, 1, size(pm, 2)), pm, ctx.tspan, ...
    "Backend", "cpu", "Precision", "double", ...
    "Dt", (ctx.tspan(end) - ctx.tspan(1)) / steps);
at = 0;           % members of the starts before this one
for k = find(use)
    ev = unpack(ctx, res, at, etas{k});
    at = at + numel(etas{k}) + 1;
    if ev.ok0 && all(ev.okJ) && sameCurve(ctx, ev.model, results{k}.Fitted, margin)
        J{k} = ev.J;
    end
end
end

function yes = sameCurve(ctx, model, fitted, margin)
% Whether the curve MODEL is within MARGIN times Rtol and Atol of FITTED in
% every observed variable.
yes = all(max(abs(model - fitted), [], 1) <= margin ...
    * (tolerance(ctx, "Rtol") * max(abs(fitted), [], 1) + tolerance(ctx, "Atol")));
end

function late = stoppedShort(J, v, ctx, stepTol)
% The parameters that a stop on the step or the gradient test left far from
% where the data point, judged by the undamped Gauss-Newton move from the
% estimate. At a minimum it is about zero. The damping, sized by the largest
% column, can keep a step short, and GradTol is compared with J'*f as it is,
% which is small for data of small size.
largeMove = 0.01;   % of abs(q) + StepTol
late = false(numel(v.Estimate), 1);
f = v.Residual(:);
if ~any(v.Stop == ["step" "gradient"]) || isempty(J) || ~all(isfinite(J), "all") ...
        || ~all(isfinite(f))
    return
end
move = gaussNewton(J, f);
if isempty(move)
    return
end
% An estimate near 0 is no size to compare with, so the move must also be a
% part of the size FdScale that the step test and double precision can see.
late = abs(move) > largeMove * (abs(v.Estimate) + stepTol) ...
    & abs(move) > max(stepTol, sqrt(eps)) * ctx.fdScale;
end

function yes = sizesApart(ctx)
% Whether the observed variables differ much in size.
apart = 1e3;    % the largest over the smallest size of an observed variable
sizes = max(abs(ctx.Y), [], 1);
sizes = sizes(sizes > 0);      % data that are all zero have no size
yes = any(sizes > apart * min(sizes));
end

function move = gaussNewton(J, f)
% The undamped Gauss-Newton move, the least squares solution of J*d = -f with
% the columns of J at length 1; empty when a column is zero.
d = vecnorm(J);
move = [];
if all(d > 0)
    move = ((J ./ d) \ (-f)) ./ d.';
end
end

function [coarse, finer, unseen] = coarseEstimates(ctx, results, dead, weak)
% The parameters of every start that are not at a best fit of a more accurate
% solution, that of checkTolerances. The solver sees a jump in t at
% single stages of a step, so a short pulse can be wrong by far more than the
% tolerances, and the forward difference of the fit can be noise of its step
% sizes; both can end a fit away from the best estimates, with a small cost.
% So the solution and the Jacobian are taken once more, one ensemble call for
% all starts, only for a model with a switch in t. COARSE are the parameters
% that the check moves and the solution of the fit does not: a move that the
% fit's own solution shows as well is an early stop, not the solver. FINER
% holds the Jacobian of that solution for each start that was checked.
% The check can step over a short pulse as the fit can, and then a column of
% it is zero or noise. So a start where it moves a parameter, or where a
% column is exactly zero, is checked again with steps of at most
% (T(end) - T0)/20000. A moved parameter stays in COARSE when this run moves
% it too, or does not depend on a parameter itself. UNSEEN are the parameters
% of a start with a zero column that this run moves, or on which it does not
% depend either.
difference = 1e-3;    % step of the check's difference, as a part of the parameter
part = 0.01;          % of abs(q): a larger move is reported
least = 1e-4;         % of FdScale: an estimate near 0 is no size
shortSteps = 20000;   % of the second run, from T0 to the last time
nf = numel(ctx.fitNames);
K = numel(results);
coarse = repmat({false(nf, 1)}, 1, K);
unseen = coarse;
finer = cell(1, K);
if ~ctx.switched
    return
end
[tight, tightAtol] = checkTolerances(ctx);
if ~(tight < tolerance(ctx, "Rtol"))
    return
end
own = ctx;
own.fdStep = max(difference, ctx.fdStep);
use = false(1, K);
blocks = cell(1, K);
etas = cell(1, K);
for k = 1:K
    v = results{k};
    if v.Stop ~= "failed" && ~isempty(v.Jacobian) && ~any(dead{k}) && ~any(weak{k})
        % As in sameEffect, a parameter far below FdScale moves by a part of
        % its own size: a difference of FdScale's size is no derivative there.
        each = own;
        small = abs(v.Estimate) < ctx.fdScale & abs(v.Estimate) > sqrt(eps) * ctx.fdScale;
        each.fdScale(small) = abs(v.Estimate(small));
        [blocks{k}, etas{k}] = perturb(each, v.Estimate);
        use(k) = true;
    end
end
if ~any(use)
    return
end
pm = [blocks{use}];
method = ctx.method;
names = method(1:2:end);
method{2 * find(strcmp(names, 'Rtol'))} = tight;
method{2 * find(strcmp(names, 'Atol'))} = tightAtol;
limit = 100000;      % of ensemble when MaxSteps is not given
at = find(strcmp(names, 'MaxSteps'));
if ~isempty(at)
    limit = double(method{2 * at});
    method(2 * at + [-1 0]) = [];
end
method = [method, {'MaxSteps', min(10 * limit, double(intmax("uint32")))}];
res = phasecont.ensemble(ctx.m, repmat(ctx.x0, 1, size(pm, 2)), pm, ctx.tspan, ...
    "Backend", "cpu", "Precision", "double", method{:});
big = @(k) max(part * abs(results{k}.Estimate), least * ctx.fdScale);
again = false(1, K);
at = 0;           % members of the starts before this one
for k = find(use)
    ev = unpack(own, res, at, etas{k});
    at = at + nf + 1;
    if ~(ev.ok0 && all(ev.okJ) && all(isfinite(ev.J), "all"))
        continue
    end
    finer{k} = ev.J;
    move = gaussNewton(ev.J, ev.resid);
    if ~isempty(move)
        coarse{k} = movedMore(move, results{k}, big(k));
    end
    again(k) = ~all(any(ev.J, 1)) || any(coarse{k});
end
if ~any(again)
    return
end
pm = [blocks{again}];
res = phasecont.ensemble(ctx.m, repmat(ctx.x0, 1, size(pm, 2)), pm, ctx.tspan, ...
    "Backend", "cpu", "Precision", "double", method{:}, ...
    "Hmax", (ctx.tspan(end) - ctx.tspan(1)) / shortSteps);
at = 0;
for k = find(again)
    ev = unpack(own, res, at, etas{k});
    at = at + nf + 1;
    blind = ~any(finer{k}, 1).';
    unseen{k} = blind;
    if ev.ok0 && all(ev.okJ) && all(isfinite(ev.J), "all")
        move = gaussNewton(ev.J, ev.resid);
        if ~isempty(move) && any(blind)
            unseen{k} = abs(move) > big(k);
        elseif ~isempty(move)
            coarse{k} = coarse{k} & movedMore(move, results{k}, big(k));
            finer{k} = ev.J;
        end
    end
end
end

function yes = movedMore(move, v, big)
% The parameters that the move MOVE of a check takes further than BIG, and
% that the Jacobian of the fit's own result V does not move there too.
mine = gaussNewton(v.Jacobian, v.Residual(:));
if isempty(mine)
    mine = 0;
end
yes = abs(move) > big & abs(move - mine) > big;
end

function yes = hasSwitch(m)
% Whether the model text has a function or a comparison that can make the
% right-hand side jump or bend sharply. Comment lines do not count.
lines = splitlines(lower(m.Source));
lines = lines(~startsWith(strip(lines), ["#" """"]));
yes = any(~cellfun(@isempty, regexp(cellstr(lines), ...
    '(?<![a-z0-9_])(heav|sign|if|mod|flr|ceil|abs|max|min)\s*\(|[<>&|]|==|!=', 'once')));
end

function [rtol, atol] = checkTolerances(ctx)
% The tolerances of the more accurate solution of coarseEstimates, and of the
% fit that the warning asks for: a thousandth of those of the fit and at most
% 1e-7, with Atol in the same ratio. A loose Rtol needs the second rule, since
% the capped steps of a model that uses t decide the run there.
finer = 1000;
most = 1e-7;
least = 3e-15;    % the least Rtol of double precision
given = tolerance(ctx, "Rtol");
rtol = max(min(given / finer, most), least);
atol = tolerance(ctx, "Atol") * rtol / given;
end

function value = tolerance(ctx, name)
% Rtol or Atol as given; ensemble has accepted it.
value = double(ctx.method{2 * find(strcmp(ctx.method(1:2:end), name))});
end

function hint = stepOverHint(ctx)
% Added where the data seem not to depend on a parameter although a short
% event of the model may lie between the stages of every step.
hint = "";
if ctx.capped
    hint = " With Rtol and Atol a model that uses t takes steps of at most " ...
        + "(T(end) - T0)/2000, and a shorter pulse can be stepped over: then give " ...
        + "Dt instead, a small part of the length of the pulse.";
elseif ctx.fixed
    hint = " A pulse shorter than Dt can be stepped over: then give a smaller Dt, a " ...
        + "small part of the length of the pulse.";
end
end

function [dead, weak] = dataChecks(ctx, results)
% The parameters of every start that the data do not depend on, and those
% they cannot tell apart. The runs that the two checks need are one ensemble
% call each for all starts, so that many starts cost little more than one.
dead = deadParameters(ctx, results);
weak = sameEffect(ctx, results, dead);
end

function dead = deadParameters(ctx, results)
% Parameters without effect on the data. With Dt their column is exactly zero,
% which is an error. With Rtol and Atol it can be solver noise, since a change
% of any parameter changes the steps. A parameter with a small column is moved
% and run with fixed steps: without effect, the observed values keep every bit.
% Fixed steps can step over a short event, so the run at the estimate must also
% give the curve of the fit.
small = 1e-3;     % of the data: a larger column is left as it is
move = 0.01;      % of max(abs(q), FdScale)
steps = 4000;     % of Runge-Kutta 4 from T0 to the last time
margin = 100;     % times the tolerances, between the two curves
nf = numel(ctx.fitNames);
K = numel(results);
dead = repmat({false(nf, 1)}, 1, K);
if any(strcmp(ctx.method(1:2:end), 'Dt'))
    return
end
low = cell(1, K);
blocks = cell(1, K);
for k = 1:K
    v = results{k};
    if v.Stop == "failed" || isempty(v.Jacobian)
        continue
    end
    sizes = max(abs(v.Estimate), ctx.fdScale);
    low{k} = find(vecnorm(v.Jacobian).' .* sizes <= small * norm(v.Fitted(:)));
    if isempty(low{k})
        continue
    end
    blocks{k} = repmat(v.P, 1, numel(low{k}) + 1);
    for i = 1:numel(low{k})
        j = low{k}(i);
        blocks{k}(ctx.fitIdx(j), i + 1) = v.Estimate(j) + move * sizes(j);
    end
end
pm = [blocks{:}];
if isempty(pm)
    return
end
res = phasecont.ensemble(ctx.m, repmat(ctx.x0, 1, size(pm, 2)), pm, ctx.tspan, ...
    "Backend", "cpu", "Precision", "double", ...
    "Dt", (ctx.tspan(end) - ctx.tspan(1)) / steps);
tol = cell2struct(ctx.method(2:2:end), ctx.method(1:2:end), 2);
nObs = numel(ctx.obsIdx);
at = 0;           % members of the starts before this one
for k = find(~cellfun(@isempty, blocks))
    offset = at;
    at = at + size(blocks{k}, 2);
    if res.Status(offset + 1) ~= "ok"
        continue
    end
    base = observed(res, offset + 1, ctx.obsIdx, ctx.nTimes, nObs);
    fitted = results{k}.Fitted;
    if ~all(max(abs(base - fitted), [], 1) ...
            <= margin * (double(tol.Rtol) * max(abs(fitted), [], 1) + double(tol.Atol)))
        continue
    end
    for i = 1:numel(low{k})
        dead{k}(low{k}(i)) = res.Status(offset + i + 1) == "ok" ...
            && isequal(observed(res, offset + i + 1, ctx.obsIdx, ctx.nTimes, nObs), base);
    end
end
end

function weak = sameEffect(ctx, results, dead)
% The test of weakParameters for every start, without the dead columns, which
% are only noise. The step of the fit is FdStep*max(abs(q), FdScale): for a
% parameter far below FdScale it is long, and the curve in that column hides
% that two columns are one. There the columns are taken once more with a step
% of each parameter's own size.
margin = 100;     % times FdStep*FdScale/abs(q), the error that the step can give
K = numel(results);
nf = numel(ctx.fitNames);
weak = repmat({false(nf, 1)}, 1, K);
again = false(1, K);
blocks = cell(1, K);
etas = cell(1, K);
for k = 1:K
    v = results{k};
    used = ~dead{k};
    if isempty(v.Jacobian)
        continue
    end
    [weak{k}(used), ratio] = phasecont.internal.weakParameters(v.Jacobian(:, used));
    q = v.Estimate;
    long = used & abs(q) < ctx.fdScale & q + ctx.fdStep * abs(q) ~= q;
    if any(weak{k}) || v.Stop == "failed" || nnz(used) < 2 || ~any(long) ...
            || ~(ratio < margin * ctx.fdStep * max(ctx.fdScale(long) ./ abs(q(long))))
        continue
    end
    own = ctx;
    own.fdScale(long) = abs(q(long));
    [blocks{k}, etas{k}] = perturb(own, q);
    again(k) = true;
end
if ~any(again)
    return
end
pm = [blocks{again}];
res = phasecont.ensemble(ctx.m, repmat(ctx.x0, 1, size(pm, 2)), pm, ctx.tspan, ...
    "Backend", "cpu", "Precision", "double", ctx.method{:});
at = 0;           % members of the starts before this one
for k = find(again)
    ev = unpack(ctx, res, at, etas{k});
    at = at + nf + 1;
    used = ~dead{k};
    if ev.ok0 && all(ev.okJ)
        weak{k}(used) = phasecont.internal.weakParameters(ev.J(:, used));
    end
end
end

function s = newStart(q, maxIter)
% The state of one start before its first ensemble call.
cap = min(maxIter, 64);   % History rows grow by doubling, up to MaxIter
s = struct("phase", "start", "point", q, "q", q, "f", [], "model", [], ...
    "J", [], "cost", NaN, "g", [], "mu", NaN, "nu", 2, "gradNorm", NaN, ...
    "done", false, "stop", "", "iter", 0, "rows", 0, "cap", cap, ...
    "hist", nan(cap, 7), "h", [], "stepNorm", NaN, "err", []);
end

function s = advance(s, ev, ctx, cfg)
% One step of Algorithm 3.16 for one start, given the ensemble result of
% its point. Errors are those of a fit from this start alone.
if s.phase == "start"
    if ~ev.ok0
        error("phasecont:fit:startFailed", ...
            "The model did not reach the last data time from the start values (status ""%s"").%s", ...
            ev.status(1), stepsHint(ev.status(1)));
    end
    requireJacobian(ctx, ev);
    s.f = ev.resid;
    s.model = ev.model;
    s.J = ev.J;
    s.cost = 0.5 * (s.f' * s.f);
    s.g = s.J' * s.f;
    s.mu = cfg.tau * max(sum(s.J .^ 2, 1));
    s.nu = 2;
    s.gradNorm = norm(s.g, Inf);
    s.done = s.gradNorm <= cfg.gradTol;
    if s.done
        s.stop = "gradient";
    end
else
    h = s.h;
    rho = NaN;
    accept = false;
    if ev.ok0
        fNew = ev.resid;
        costNew = 0.5 * (fNew' * fNew);
        rho = (s.cost - costNew) / (0.5 * (h' * (s.mu * h - s.g)));
        accept = rho > 0;
    end
    muUsed = s.mu;
    if accept
        requireJacobian(ctx, ev);
        s.q = s.point;
        s.f = fNew;
        s.model = ev.model;
        s.J = ev.J;
        s.cost = costNew;
        s.g = s.J' * s.f;
        s.gradNorm = norm(s.g, Inf);
        s.mu = s.mu * max(1/3, 1 - (2 * rho - 1)^3);
        s.nu = 2;
        if s.gradNorm <= cfg.gradTol
            s.done = true;
            s.stop = "gradient";
        end
    else
        s.mu = s.mu * s.nu;
        s.nu = 2 * s.nu;
    end
    if s.iter > s.cap
        s.cap = min(cfg.maxIter, 2 * s.cap);
        s.hist(s.cap, 1) = NaN;
    end
    s.hist(s.iter, :) = [s.iter s.cost s.gradNorm s.stepNorm muUsed rho accept];
    s.rows = s.iter;
end
s = nextStep(s, cfg);
end

function s = nextStep(s, cfg)
% The next trial point, or the end of this start.
if ~s.done && s.iter < cfg.maxIter
    h = [s.J; sqrt(s.mu) * eye(cfg.nf)] \ [-s.f; zeros(cfg.nf, 1)];
    stepNorm = norm(h);
    if stepNorm <= cfg.stepTol * (norm(s.q) + cfg.stepTol)
        s.done = true;
        s.stop = "step";
        s.phase = "end";
        return
    end
    s.iter = s.iter + 1;
    s.h = h;
    s.stepNorm = stepNorm;
    s.point = s.q + h;
    s.phase = "trial";
    return
end
if ~s.done
    s.stop = "maxIter";
end
s.phase = "end";
end

function s = failStart(s, err)
% Record an error of this start. Only the errors that a fit raises from a
% point are recorded; any other error ends the call.
if ~ismember(string(err.identifier), ["phasecont:fit:startFailed" ...
        "phasecont:fit:jacobianFailed" "phasecont:fit:unidentifiable" ...
        "phasecont:fit:badOption"])
    rethrow(err);
end
s.err = err;
s.stop = "failed";
s.phase = "end";
end

function v = resultFields(s, ctx, obsNames, t, nObs)
% The FitResult fields of one start.
nf = numel(s.q);
hist = s.hist(1:s.rows, :);
history = table(hist(:, 1), hist(:, 2), hist(:, 3), hist(:, 4), hist(:, 5), ...
    hist(:, 6), logical(hist(:, 7)), VariableNames = ...
    ["Iter" "Cost" "GradNorm" "StepNorm" "Mu" "Rho" "Accepted"]);
pAll = ctx.p0;
pAll(ctx.fitIdx) = s.q;
params = struct();
for k = 1:nf
    params.(ctx.fitNames(k)) = s.q(k);
end
residual = zeros(0, 0);
model = zeros(0, 0);
J = zeros(0, 0);
if ~isempty(s.f)
    residual = reshape(s.f, ctx.nTimes, nObs);
    model = s.model;
    J = s.J;
end
err = MException.empty;
if s.stop == "failed"
    err = s.err;
end
v = struct("Fit", ctx.fitNames, "Observe", obsNames, ...
    "Times", t, "Estimate", s.q, "P", pAll, "Parameters", params, ...
    "Fitted", model, "Residual", residual, ...
    "Cost", s.cost, "GradNorm", s.gradNorm, "Jacobian", J, ...
    "Iterations", s.rows, "Converged", s.stop ~= "maxIter" && s.stop ~= "failed" && isfinite(s.cost), ...
    "Stop", s.stop, "History", history, "BestStart", [], "Error", err);
end

function names = nameList(v, id, label)
% A nonempty row of distinct, nonempty names.
if ischar(v) || iscellstr(v) %#ok<ISCLSTR>
    v = string(v);
end
if ~(isstring(v) && ~isempty(v) && isvector(v) ...
        && ~any(ismissing(v)) && all(strlength(v) > 0))
    error("phasecont:fit:" + id, ...
        "%s must be a string array of names, for example [""a"" ""b""].", label);
end
names = v(:).';
if numel(unique(names)) ~= numel(names)
    error("phasecont:fit:" + id, "%s names the same entry twice.", label);
end
end

function c = methodArgs(options)
% The step method options of ensemble, as given. Their rules are checked
% by ensemble.
c = {};
for name = ["Dt" "Rtol" "Atol" "MaxSteps"]
    if ~isempty(options.(name))
        c = [c, {char(name), options.(name)}]; %#ok<AGROW>
    end
end
end

function [pm, eta] = perturb(ctx, q)
% The parameter columns of one point: column 1 is the point q, column j+1
% is q with fitted parameter j moved by a forward-difference step. eta holds
% the steps that were actually taken.
nf = numel(q);
eta = ctx.fdStep * max(abs(q), ctx.fdScale);
pq = ctx.p0;
pq(ctx.fitIdx) = q;
pm = repmat(pq, 1, nf + 1);
for j = 1:nf
    moved = q(j) + eta(j);
    eta(j) = moved - q(j);            % the step that was actually taken
    if ~(isfinite(eta(j)) && eta(j) ~= 0)
        error("phasecont:fit:badOption", ...
            "FdStep = %g does not move parameter ""%s"" (value %g). Use a larger FdStep or FdScale.", ...
            ctx.fdStep, ctx.fitNames(j), q(j));
    end
    pm(ctx.fitIdx(j), j + 1) = moved;
end
end

function ev = unpack(ctx, res, offset, eta)
% The residual at one point and, when every member finished, the Jacobian.
% The members of the point are offset + 1 to offset + nf + 1 of res.
nf = numel(eta);
status = res.Status(offset + (1:nf + 1));
ev = struct("status", status, "ok0", status(1) == "ok", ...
    "okJ", status(2:end) == "ok", "resid", [], "model", [], "J", []);
if ~ev.ok0
    return
end
nTimes = ctx.nTimes;
nObs = numel(ctx.obsIdx);
model0 = observed(res, offset + 1, ctx.obsIdx, nTimes, nObs);
ev.model = model0;
ev.resid = reshape(model0 - ctx.Y, [], 1);
J = zeros(numel(model0), nf);
for j = 1:nf
    if ev.okJ(j)
        mj = observed(res, offset + j + 1, ctx.obsIdx, nTimes, nObs);
        J(:, j) = (mj(:) - model0(:)) / eta(j);
    end
end
ev.J = J;
end

function v = observed(res, member, obsIdx, nTimes, nObs)
% States of the observed variables of one member, S-by-K.
v = reshape(res.States(obsIdx, :, member), nObs, nTimes).';
end

function requireJacobian(ctx, ev)
% A Jacobian needs every perturbed point to have finished, and every
% column to depend on its parameter.
bad = find(~ev.okJ, 1);
if ~isempty(bad)
    error("phasecont:fit:jacobianFailed", ...
        "The perturbed point of parameter ""%s"" did not finish (status ""%s""), so the Jacobian is not defined here.%s", ...
        ctx.fitNames(bad), ev.status(bad + 1), stepsHint(ev.status(bad + 1)));
end
flat = find(~any(ev.J, 1), 1);
if ~isempty(flat)
    error("phasecont:fit:unidentifiable", "%s", sprintf( ...
        "The observed data does not depend on parameter ""%s"": its Jacobian column is exactly zero.", ...
        ctx.fitNames(flat)) + stepOverHint(ctx));
end
end

function hint = stepsHint(status)
% Added to the message of a member that stopped at the step limit.
hint = "";
if status == "maxSteps"
    hint = " Raise MaxSteps if the model needs more steps.";
end
end
