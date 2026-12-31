function tr = simulate(m, x0, tspan, options)
%SIMULATE Integrate a model, or iterate a map, from an initial state.
%   TR = phasecont.simulate(M, X0, [T0 T1]) integrates the model M from the
%   state X0 at time T0 to time T1 and returns a phasecont.Trajectory. X0 is
%   a state vector or a phasecont.Point. T1 < T0 integrates backward. The
%   call blocks while the engine runs and polls it (first after 1 ms, then at
%   growing intervals up to 50 ms). Ctrl+C cancels the run and returns
%   nothing. simulate is for ODE models and maps: a delay model raises
%   phasecont:engine:badArg.
%
%   The solver is the Dormand-Prince 5(4) pair with step size control. It
%   returns one row per accepted step, so a plot of TR.X is as smooth as the
%   steps are short; Hmax caps the step length. A model that uses the time t
%   is integrated with t running from T0 to T1, and unless Hmax is given no
%   step is longer than |T1-T0|/2000, so that a short pulse is not stepped
%   over.
%
%   TR = phasecont.simulate(M, X0, [0 50], Params = struct("I", 80)) changes
%   the named parameters, or sets them all when Params is a vector.
%
%   Name-value options
%     Params    struct or vector that overrides the parameters of X0 (or of
%               the model when X0 is a vector)
%     RelTol    relative error tolerance, positive (default 1e-8)
%     AbsTol    absolute error tolerance, positive (default 1e-10)
%     Rtol, Atol  the same two, by the names that ensemble and fit use;
%               one tolerance takes one of its two names in a call
%     MaxSteps  most accepted steps, a positive integer (default 100000)
%     Hmax      largest step length, positive; Inf means no cap. The default
%               is no cap, and |T1-T0|/2000 for a model that uses t
%     Thin      tolerance tol with 0 < tol < 1 that keeps fewer rows;
%               empty keeps every row (default). See below.
%
%   MaxStep is not an option: Hmax is the largest step length, MaxSteps the
%   number of steps.
%
%   TR = phasecont.simulate(M, X0, [0 500], Thin = 1e-3) keeps a row only
%   when the rows around it cannot stand in for it: a row is dropped when
%   linear interpolation in t between the kept rows on each side gives
%   every column (each state and each stored aux column) within tol times
%   the span of that column over the run. The first and last rows are
%   kept, and so is a row with a NaN or infinite value together with the
%   rows next to it. Each kept row is the row of the full run, bit for
%   bit, and TR.Thin holds tol. A continuation from a thinned Trajectory
%   runs the integration again without Thin (see phasecont.continuation).
%
%   A map, written x(t+1)=... or with @ meth=discrete (M.IsMap is true), is
%   iterated: TR = phasecont.simulate(M, X0, [N0 N1]) sets x(N0) = X0 and
%   x(k+1) = F(x(k)) for k = N0, ..., N1-1, with t = k inside F. N0 and N1
%   are integers with N0 < N1 and magnitude at most flintmax, and one run
%   makes at most 1000000 iterates. TR.T is (N0:N1)', with one row of TR.X
%   per iterate. RelTol, AbsTol, MaxSteps, Hmax and Thin do not apply to a
%   map, and each one passed raises phasecont:simulate:mapOption.
%
%   simulate reads none of the model's @ options (meth, dt, total, bound
%   and the others), so they do not change the result. The one exception
%   is a meth value that starts with d, such as meth=discrete: it makes the
%   model a map, as in XPPAUT. The first simulate call that runs on a model
%   that sets any other @ option warns with the ID
%   phasecont:simulate:ignoredOption and names them all. While that warning
%   is turned off, the one notice is kept for a later call.
%
%   TR.Stop is "End" when the run reached T1. When it stops for another
%   reason ("MaxSteps", "StepTooSmall" or "Error", for example because the
%   solution blows up), simulate warns with the ID
%   phasecont:simulate:stoppedEarly and TR holds the steps up to then. For
%   "Error" the warning gives the reason, which TR.Warnings holds too. A
%   trial step on which the right-hand side is NaN or infinite is repeated
%   with a shorter step, and the run stops with "Error" when no shorter
%   step avoids it. A map run stops with "Error" at the first iterate that
%   is NaN or infinite and keeps the iterates before it.
%
%   A model file with an only line, such as only x,t,w, gives TR.Output:
%   a table of those columns in that order, where t is TR.T, a state is
%   its column of TR.X and an aux quantity holds its value at each row. A
%   non-finite aux value is kept as computed and does not stop the run.
arguments
    m (1,1) phasecont.Model
    x0
    tspan = []
    options.Params = []
    options.RelTol = []
    options.AbsTol = []
    options.Rtol = []
    options.Atol = []
    options.R = []
    options.A = []
    options.MaxSteps = []
    options.MaxS = []
    options.MaxSt = []
    options.MaxSte = []
    options.M = []
    options.Ma = []
    options.Max = []
    options.Hmax = []
    options.Thin = []
    options.MaxStep = []
end
import phasecont.internal.num2json

% Declared so that MaxStep is not read as a shortened MaxSteps.
if ~isempty(options.MaxStep)
    error("phasecont:model:badOption", ...
        "MaxStep is not an option: Hmax is the largest step length, MaxSteps the number of steps.");
end
options = phasecont.internal.maxStepsAlias(options, "phasecont:model:badOption");
[options, said] = phasecont.internal.toleranceAlias(options, ["RelTol" "AbsTol"], ...
    "phasecont:model:badOption");

if m.IsDelay
    error("phasecont:engine:badArg", "The model has delay terms, and simulate is for " ...
        + "ODE models and maps. For a delay model use phasecont.continuation " ...
        + "with Roots = struct(N = ..., ReMin = ...).");
end

if m.IsMap
    % SPEC 8u: TSPAN first, then the options that do not apply to a map.
    tspan = mapSpan(tspan);
    refuseMapOptions(options, said);
    [u0, p] = startValues(m, x0, options.Params);
    type = "ITER";
    thin = [];
    problem = "{""type"":""ITER"",""tspan"":[" + num2json(tspan(1)) + "," ...
        + num2json(tspan(2)) + "]" + auxKey(m) + "}";
else
    if ~(isnumeric(tspan) && isreal(tspan) && numel(tspan) == 2 ...
            && all(isfinite(tspan)) && tspan(1) ~= tspan(2))
        error("phasecont:model:badOption", ...
            "TSPAN must be [t0 t1], two different finite real numbers.");
    end
    tspan = double(tspan(:)).';
    [u0, p] = startValues(m, x0, options.Params);
    type = "IVP";
    thin = thinOption(options.Thin);
    problem = ivpProblem(tspan, options, said, auxKey(m), thin, ~m.Autonomous);
end

n = numel(m.Variables);
out = phasecont.internal.runLoop(m, problem, u0, p);
% After the run, so that a run the engine refuses gets no warning that the
% options were ignored.
warnIgnoredOptions(m);
st = out.Status;
rows = out.Points{1};
record = phasecont.internal.RunRecord(struct( ...
    "Kind", "simulate", "Problem", problem, "U0", u0(:), "P", p(:), ...
    "ModelSha", m.SourceSha256, "Type", type, "N", n, "Json", out.Json, ...
    "Points", {out.Points}, "Specials", {out.Specials}, "Stride", out.Stride));
stop = "";
if isfield(st.branches, "stop") && ~isempty(st.branches(1).stop)
    stop = string(st.branches(1).stop);
end
warn = strings(0, 1);
if isfield(st.branches, "warnings") && ~isempty(st.branches(1).warnings)
    warn = string(st.branches(1).warnings);
end
tr = phasecont.Trajectory(struct( ...
    "T", rows(1, :).', "X", rows(2:n+1, :).', "X0", u0(:), "TSpan", tspan, ...
    "P", p(:), "Stop", stop, "Warnings", warn(:), "Model", m, ...
    "Map", m.IsMap, "Thin", thin));
tr.attachAux(rows(n+2:end, :));
tr.attachRecord(record);
if stop ~= "End"
    why = reasonOf(warn);
    if isempty(tr.T)
        warning("phasecont:simulate:stoppedEarly", ...
            "The run stopped with reason ""%s"" before it wrote any row.%s", stop, why);
    elseif m.IsMap
        warning("phasecont:simulate:stoppedEarly", ...
            "The run stopped at n = %d with reason ""%s"" before n = %d.%s", ...
            tr.T(end), stop, tspan(2), why);
    else
        warning("phasecont:simulate:stoppedEarly", ...
            "The run stopped at t = %.6g with reason ""%s"" before t = %.6g.%s", ...
            tr.T(end), stop, tspan(2), why + tooTight(stop, options) + usedUp(stop, options));
    end
end
end

function text = reasonOf(warnings)
% The engine's reason of an "Error" stop, as a sentence for the warning, or "".
stopped = "the run stopped: ";
why = warnings(startsWith(warnings, stopped));
text = "";
if ~isempty(why)
    text = " The reason: " + erase(extractAfter(why(1), stopped), "bad problem: ") + ".";
end
end

function key = auxKey(m)
% The aux key of the problem: rows carry the aux columns only when the only
% list names an aux quantity (SPEC section 10).
key = "";
if any(ismember(lower(m.Only), lower(m.AuxNames)))
    key = ",""aux"":true";
end
end

function text = tooTight(stop, options)
% What a run that could not go on says about its tolerances.
text = "";
if stop ~= "StepTooSmall"
    return
end
tol = {options.RelTol, options.AbsTol};
if isempty(tol{1})
    tol{1} = 1e-8;
end
if isempty(tol{2})
    tol{2} = 1e-10;
end
text = sprintf(" If the solution does not blow up there, loosen the tolerances " ...
    + "(RelTol = %g, AbsTol = %g).", tol{:});
end

function text = usedUp(stop, options)
% What a run that took all its steps says about MaxSteps.
text = "";
if stop ~= "MaxSteps"
    return
end
most = options.MaxSteps;
if isempty(most)
    most = 100000;
end
text = sprintf(" The run took all its steps (MaxSteps = %d). Give a larger MaxSteps to go on", ...
    double(most));
if ~isempty(options.RelTol) || ~isempty(options.AbsTol)
    % Tolerances of the user can be what takes the steps.
    tol = {options.RelTol, options.AbsTol};
    if isempty(tol{1})
        tol{1} = 1e-8;
    end
    if isempty(tol{2})
        tol{2} = 1e-10;
    end
    text = text + sprintf(", or loosen the tolerances (RelTol = %g, AbsTol = %g)", tol{:});
end
text = text + ".";
end

function problem = ivpProblem(tspan, options, said, aux, thin, forced)
% The IVP problem JSON, with an options entry for each option given. A model
% that uses t (FORCED) and no Hmax gets the step cap |t1 - t0|/2000. The
% thin key comes last, as ,"thin":<tol>,"thin_rule":2, so that continuation
% can take it out again by an exact match (thinKey, thinRuleKey).
import phasecont.internal.num2json
parts = strings(1, 0);
parts(end+1) = numberOption("rtol", options.RelTol, said(1), false);
parts(end+1) = numberOption("atol", options.AbsTol, said(2), false);
parts(end+1) = numberOption("max_steps", options.MaxSteps, "MaxSteps", true);
if isempty(options.Hmax)
    % The solver steps over a pulse that lies between two of its stages.
    h = abs(tspan(2) - tspan(1)) / 2000;
    if forced && h > 0 && isfinite(h)
        parts(end+1) = """hmax"":" + num2json(h);
    end
else
    h = options.Hmax;
    if ~(isnumeric(h) && isreal(h) && isscalar(h) && h > 0 && ~isnan(h))
        error("phasecont:model:badOption", "Hmax must be positive or Inf.");
    end
    % The engine default is no cap, so Inf adds no key.
    if isfinite(h)
        parts(end+1) = """hmax"":" + num2json(double(h));
    end
end
parts = parts(strlength(parts) > 0);
problem = "{""type"":""IVP"",""tspan"":[" + num2json(tspan(1)) + "," ...
    + num2json(tspan(2)) + "],""options"":{" + strjoin(parts, ",") + "}" ...
    + aux + phasecont.internal.thinKey(thin) ...
    + phasecont.internal.thinRuleKey(thin) + "}";
end

function tol = thinOption(value)
% The Thin option as a double, [] when it is not set.
tol = [];
if isempty(value) && isnumeric(value)
    return
end
if ~(isnumeric(value) && isreal(value) && isscalar(value) ...
        && isfinite(value) && value > 0 && value < 1)
    error("phasecont:model:badOption", ...
        "Thin must be a finite number greater than 0 and less than 1.");
end
tol = double(value);
end

function span = mapSpan(tspan)
% [n0 n1] of a map run as doubles, or the badOption error. An integer
% class value that does not survive the trip through double is refused.
ok = isnumeric(tspan) && isreal(tspan) && numel(tspan) == 2;
if ok
    span = double(tspan(:)).';
    ok = all(isfinite(span)) && all(span == round(span)) ...
        && all(abs(span) <= flintmax) && span(1) < span(2) ...
        && isequal(cast(span, class(tspan)), reshape(tspan, 1, 2));
end
if ~ok
    error("phasecont:model:badOption", ...
        "For a map, TSPAN must be [n0 n1], two integers with n0 < n1.");
end
end

function refuseMapOptions(options, said)
% The solver options of an ODE run do not apply to a map.
for name = ["RelTol" "AbsTol" "MaxSteps" "Hmax" "Thin"]
    if ~isempty(options.(name))
        shown = name;
        if name == "RelTol"
            shown = said(1);
        elseif name == "AbsTol"
            shown = said(2);
        end
        error("phasecont:simulate:mapOption", ...
            "%s does not apply to a map: simulate iterates a map from n0 to n1.", ...
            shown);
    end
end
end

function warnIgnoredOptions(m)
% Name the @ options of the model, once per model. A warning that is turned
% off does not use up the notice. On a map the meth entry whose value starts
% with d is left out, since it is what makes the file a map.
id = "phasecont:simulate:ignoredOption";
names = string(fieldnames(m.Options)).';
if m.IsMap
    keep = true(size(names));
    for k = 1:numel(names)
        keep(k) = ~(startsWith(names(k), "meth", IgnoreCase = true) ...
            && startsWith(m.Options.(names(k)), ["d" "D"]));
    end
    names = names(keep);
end
if isempty(names)
    return
end
s = warning("query", id);
if string(s.state) == "off" || ~m.firstNotice(id)
    return
end
if m.IsMap
    text = "The model sets @ %s. simulate reads no @ options of a map: " + ...
        "it iterates the map from n0 to n1 of TSPAN. This warning comes " + ...
        "once per model.";
else
    text = "The model sets @ %s. simulate reads no @ options: it " + ...
        "integrates over TSPAN with Dormand-Prince 5(4), set only by " + ...
        "RelTol, AbsTol, MaxSteps and Hmax. This warning comes once per model.";
end
warning(id, text, strjoin(names, ", "));
end

function [u0, p] = startValues(m, start, params)
% Start state and parameters from a Point or a state vector.
n = numel(m.Variables);
np = numel(m.Parameters);
if isa(start, "phasecont.Point")
    if ~isscalar(start)
        error("phasecont:model:badStart", "X0 must be one Point.");
    end
    if phasecont.internal.otherModelObject(start.Model, m)
        error("phasecont:model:badStart", ...
            "The start point belongs to a different model.");
    end
    u0 = start.U(:);
    p = start.P(:);
    if numel(u0) ~= n || numel(p) ~= np
        error("phasecont:model:badStart", ...
            "The start point needs %d states and %d parameters.", n, np);
    end
    if isstruct(params)
        v = m.paramVector(params);
        idx = find(ismember(m.Parameters, string(fieldnames(params))));
        p(idx) = v(idx);
    elseif ~isempty(params)
        p = m.paramVector(params);
    end
elseif isnumeric(start) && isreal(start) && isvector(start)
    if numel(start) ~= n
        error("phasecont:model:badStart", ...
            "The start vector needs %d states, got %d.", n, numel(start));
    end
    if ~all(isfinite(start))
        error("phasecont:model:badStart", "The start vector must be finite.");
    end
    u0 = double(start(:));
    if isempty(params) && ~isstruct(params)
        p = m.ParameterValues;
    else
        p = m.paramVector(params);
    end
else
    error("phasecont:model:badStart", ...
        "X0 must be a phasecont.Point or a real state vector, one number per variable in the order %s.", ...
        strjoin(m.Variables, ", "));
end
end

function s = numberOption(key, value, name, isCount)
% One "key":value entry, or "" when the option is not set.
s = "";
if isempty(value)
    return
end
if ~(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) ...
        && value > 0)
    error("phasecont:model:badOption", ...
        "%s must be a positive finite number.", name);
end
if isCount && value ~= round(value)
    error("phasecont:model:badOption", "%s must be an integer.", name);
end
s = """" + key + """:" + phasecont.internal.num2json(double(value));
end
