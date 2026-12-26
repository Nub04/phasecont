function r = ensemble(m, x0, p, tspan, options)
%ENSEMBLE Integrate many trajectories of one model at once.
%   R = phasecont.ensemble(M, X0, P, TSPAN, Precision = "double", ...
%       Rtol = 1e-8, Atol = 1e-10) integrates the model M from every column
%   of X0 and returns a phasecont.EnsembleResult, which plot(R) draws. It runs
%   on the CPU or on a GPU, one thread per trajectory. It does not speed up
%   one trajectory or a continuation; those stay in double precision on the
%   CPU.
%
%   X0 is n-by-M, one start state per column (a single state vector is one
%   member). P holds the parameters: np-by-1 for one set shared by all
%   members, np-by-M for one set per member, a scalar struct that changes
%   the named parameters of the model, or [] for the values in the model.
%   R.P keeps the shape: np-by-1 when the set is shared (np-by-1, a struct,
%   [] or one member), np-by-M for a set per member.
%
%   TSPAN is [t0 t1], or [t0 s1 s2 ... t1] to record the states at the
%   times s1, s2, ... as well. The times must increase; the engine only
%   integrates forward. With two entries, R holds the state at t1 only.
%
%   On a map (M.IsMap), ensemble iterates the map instead, one iterate per
%   unit of time, and t inside the model is the iterate index. TSPAN is then
%   [n0 n1] or [n0 s1 ... n1]: increasing whole numbers of magnitude at most
%   flintmax, with n1 - n0 at most 4294967295. In single precision the engine
%   also needs every entry to be at most 2^24 in magnitude and two
%   neighboring entries to be at most 2^24 apart. Precision is
%   still required, and Backend, Device and Bounds work as for an ODE. Dt,
%   Rtol, Atol, Hmax and MaxSteps do not apply to a map, and each one passed
%   raises phasecont:ensemble:mapOption. A member of a map stops early only
%   with Status "bounds", "notFinite" or "recursionDepth".
%
%   Nothing here has a default for a value that changes a result. These
%   options are required (for a map, only Precision):
%     Precision   "single" or "double". Single precision is for screening
%                 (see EnsembleResult); double is exact to the same level as
%                 phasecont.simulate on the CPU.
%                 Single precision integrates between the times rounded to
%                 single, and R.Times holds them as given; a run where the
%                 rounding moves t0 or an output time by more than 1/1000 of
%                 t1 - t0 is refused; use "double", or, when t0 is not 0, a
%                 time that starts at 0.
%     Rtol, Atol  tolerances of the Dormand-Prince 5(4) method with one step
%                 size per trajectory, or
%     Dt          step length of the fixed-step Runge-Kutta 4 method.
%                 RelTol and AbsTol are the same two, as simulate names
%                 them; one tolerance takes one of its two names in a call.
%                 Give Rtol and Atol, or Dt, not both. Between two output
%                 times it takes the fewest equal steps that are not longer
%                 than Dt.
%   A relative tolerance below what the precision resolves, which is about
%   1.6e-6 in single, 3e-15 in double (13 times 2^-23 and 13 times 2.3e-16),
%   raises phasecont:ensemble:toleranceTooTight. It is never changed for you.
%
%   Other name-value options
%     Backend     "auto" (default), "cpu", "cuda", "opencl" or "metal".
%                 "auto" takes the first of CUDA, OpenCL, Metal and then the
%                 CPU that has a device for the Precision. On macOS the
%                 order is Metal, OpenCL and then the CPU. A GPU that cannot
%                 compile the model is skipped with the warning
%                 phasecont:ensemble:gpuSkipped, and the next device in that
%                 order runs it. Other errors, such as a failed or timed out
%                 launch, stay errors, and so does every error of a named
%                 Backend. R.Label says which one ran.
%                 Without FastMath, a run of a map, or with Dt, whose right-hand
%                 side uses only + - * / is tested to give the CPU's results bit
%                 for bit in the same precision. A run with Rtol and Atol, or a
%                 model with functions such as sin or exp, can differ from the
%                 CPU in the last digits, and with Rtol and Atol in its step
%                 counts too. A chaotic model makes such a difference grow with
%                 time.
%     Device      index of the device within its backend, counting from 0, as
%                 in phasecont.gpuDevices (default 0). Not with "auto".
%     Hmax        largest step length for Rtol/Atol, positive; Inf means no
%                 cap. The default is no cap, and for a model that uses t
%                 (TSPAN(end) - TSPAN(1))/2000, so that a short pulse is not
%                 stepped over, as in phasecont.simulate.
%     MaxSteps    most steps of one trajectory, a positive integer; [] means
%                 100000 (default). A trajectory that needs more stops with
%                 Status "maxSteps". With Dt the number of steps is known
%                 before the run: when it is above 100000 and MaxSteps is not
%                 given, the warning phasecont:ensemble:stepLimit names it.
%                 MaxStep is not an option
%     Bounds      positive; a trajectory stops with Status "bounds" when a
%                 state passes this size in absolute value. Inf turns the test
%                 off (default). A trajectory that starts outside Bounds has
%                 Status "bounds" at t0.
%     FastMath    false (default) or true. true lets the CUDA compiler use
%                 fused multiply-add, which runs double precision faster on
%                 some GPUs. It works only with Backend "cuda" and Precision
%                 "double"; anything else raises
%                 phasecont:ensemble:fastMathBackend, including a Backend
%                 "auto" that picks another device. With FastMath "auto"
%                 skips to CUDA devices only. Every such run warns with
%                 phasecont:ensemble:fastMath, and R.Label.Math is "fma"
%                 instead of "exact". The results are not bit-reproducible:
%                 call refine before they feed continuation.
%     StackLayout "auto" (default), "member" or "warp". Where a GPU kernel
%                 keeps the call frames of a model with recursive
%                 functions. It changes the speed of a run, never its
%                 results: every layout gives the same bits. "member" keeps
%                 the frames of one member together, "warp" interleaves the
%                 frames of 32 members so that the threads of a warp at the
%                 same depth read adjacent memory, and "auto" lets CUDA pick
%                 warp or member for each batch from the call depths the
%                 kernel reports. OpenCL and Metal run "auto" as "member",
%                 and the CPU and a model without calls ignore the option.
%                 R.Label.Stack is the layout asked for and R.Label.StackRan
%                 the one that ran: "member", "warp", or "mixed" when an
%                 "auto" run used both.
%
%   A model whose right-hand side uses a function from a "table" line, erf,
%   erfc, lgamma or a Bessel function cannot run in an ensemble on any
%   backend and raises phasecont:engine:unsupportedModel. A delay model
%   raises phasecont:engine:badArg.
%
%   A trajectory that stops with "stepTooSmall", "maxSteps", "notFinite" or
%   "recursionDepth" is reported with the warning ID
%   phasecont:ensemble:memberStopped. A member ends with "recursionDepth"
%   when a recursive function call in its right-hand side needs more than
%   1,000,000 active frames on the CPU or 4,096 on a GPU backend; the other
%   members go on. The
%   call blocks while the engine runs and polls it, first after 1 ms and then
%   at growing intervals up to 50 ms, so a short run returns within a few
%   milliseconds. Ctrl+C cancels the run; a GPU kernel that is being compiled
%   then finishes in the background, so MATLAB is free at once, but on an
%   NVIDIA GPU another run with the same Backend can wait for the compile.
%
%   See also phasecont.gpuDevices, phasecont.EnsembleResult, phasecont.simulate.
arguments
    m (1,1) phasecont.Model
    x0
    p
    tspan = []
    options.Backend (1,1) string = "auto"
    options.Device = []
    options.Precision (1,1) string = ""
    options.Dt = []
    options.Rtol = []
    options.Atol = []
    options.RelTol = []
    options.AbsTol = []
    options.R = []
    options.A = []
    options.Hmax = []
    options.MaxSteps {mustBeScalarOrEmpty} = []
    options.MaxS {mustBeScalarOrEmpty} = []
    options.MaxSt {mustBeScalarOrEmpty} = []
    options.MaxSte {mustBeScalarOrEmpty} = []
    options.M {mustBeScalarOrEmpty} = []
    options.Ma {mustBeScalarOrEmpty} = []
    options.Max {mustBeScalarOrEmpty} = []
    options.Bounds (1,1) = Inf
    options.FastMath (1,1) logical = false
    options.StackLayout (1,1) string = "auto"
    options.MaxStep = []
end
import phasecont.internal.num2json

n = numel(m.Variables);
np = numel(m.Parameters);

if ~isempty(options.MaxStep)
    error("phasecont:ensemble:badOption", ...
        "MaxStep is not an option: Hmax is the largest step length, MaxSteps the number of steps.");
end
options = phasecont.internal.maxStepsAlias(options, "phasecont:ensemble:badOption");
[options, said] = phasecont.internal.toleranceAlias(options, ["Rtol" "Atol"], ...
    "phasecont:ensemble:badOption");
if m.IsDelay
    error("phasecont:engine:badArg", "The model has delay terms, and neither " ...
        + "ensemble nor fit runs delay models. For a delay model use " ...
        + "phasecont.continuation with Roots = struct(N = ..., ReMin = ...).");
end
if isempty(tspan)
    error("phasecont:ensemble:badOption", ...
        "TSPAN is missing: ensemble(M, X0, P, TSPAN, ...) takes the parameters " ...
        + "before the time span. Give [] for P to keep the values of the model.");
end

% Required choices first, so a missing one is reported before anything else.
precision = lower(options.Precision);
if strlength(precision) == 0
    error("phasecont:ensemble:missingPrecision", ...
        "Precision is required: ""single"" or ""double"". It has no default.");
end
if ~any(precision == ["single" "double"])
    error("phasecont:ensemble:badOption", ...
        "Precision must be ""single"" or ""double"", got ""%s"".", ...
        options.Precision);
end
isMap = m.IsMap;
if isMap
    method = "iter";
    mapOptions(options, said);
else
    method = chooseMethod(options, said);
end

[x0, members] = startStates(m, x0, n);
[pm, shared] = parameterSets(m, p, members, np);
if precision == "single"
    checkSingleRange(m, x0, pm, shared);
end

spanOk = isnumeric(tspan) && isreal(tspan) && isvector(tspan) ...
    && numel(tspan) >= 2 && all(isfinite(tspan)) ...
    && issorted(tspan, "strictascend");
if isMap
    mapOk = spanOk;
    if mapOk
        t = double(tspan);
        mapOk = all(t == fix(t)) && all(abs(t) <= flintmax) ...
            && t(end) - t(1) <= double(intmax("uint32"));
    end
    if ~mapOk
        error("phasecont:ensemble:badOption", ...
            "For a map, TSPAN must be [n0 n1] or [n0 s1 ... n1]: increasing " ...
            + "whole numbers of magnitude at most flintmax, with n1 - n0 at " ...
            + "most %d.", intmax("uint32"));
    end
elseif ~spanOk
    error("phasecont:ensemble:badOption", ...
        "TSPAN must be [t0 t1] or [t0 s1 ... t1]: finite, real and increasing.");
end
tspan = double(tspan(:)).';
if method == "dp5" && isempty(options.Hmax) && ~m.Autonomous
    % The solver steps over a pulse that lies between two of its stages.
    % The same cap as simulate, so that a member still equals its run.
    h = (tspan(end) - tspan(1)) / 2000;
    if h > 0 && isfinite(h)
        options.Hmax = h;
    end
end

if isMap
    % One iterate per unit of time, so the cap never stops a map run.
    maxSteps = tspan(end) - tspan(1);
elseif isempty(options.MaxSteps)
    maxSteps = 100000;
else
    maxSteps = options.MaxSteps;
    if ~isnumeric(maxSteps)
        error("phasecont:ensemble:badOption", ...
            "MaxSteps must be an integer from 1 to %d.", intmax("uint32"));
    end
    maxSteps = double(maxSteps);
    if ~(isreal(maxSteps) && maxSteps >= 1 && maxSteps == fix(maxSteps) ...
            && maxSteps <= double(intmax("uint32")))
        error("phasecont:ensemble:badOption", ...
            "MaxSteps must be an integer from 1 to %d.", intmax("uint32"));
    end
end
if ~(isnumeric(options.Bounds) && isreal(options.Bounds) && options.Bounds > 0)
    error("phasecont:ensemble:badOption", ...
        "Bounds must be positive; Inf turns the test off.");
end
options.Bounds = double(options.Bounds);
stack = options.StackLayout;
if ~any(stack == ["member" "warp" "auto"])
    error("phasecont:ensemble:badOption", ...
        "StackLayout must be ""member"", ""warp"" or ""auto"", got ""%s"".", stack);
end

cands = deviceOrder(options, precision);
math = "exact";
if options.FastMath
    if cands(1).backend ~= "cuda" || precision ~= "double"
        error("phasecont:ensemble:fastMathBackend", ...
            "FastMath runs only with Backend ""cuda"" and Precision ""double"", not " ...
            + "on %s in %s precision. Set FastMath = false.", cands(1).backend, precision);
    end
    math = "fma";
    % A device that cannot compile is replaced by a CUDA device or nothing.
    cands = cands([cands.backend] == "cuda");
end

% The job text. Numbers go through num2json so they read back exactly.
if method == "iter"
    methodJson = "{""type"":""iter""}";
elseif method == "rk4"
    methodJson = "{""type"":""rk4"",""dt"":" + num2json(double(options.Dt)) + "}";
else
    hmax = "null";
    if isfinite(options.Hmax)
        hmax = num2json(double(options.Hmax));
    end
    methodJson = "{""type"":""dp5"",""rtol"":" + num2json(double(options.Rtol)) ...
        + ",""atol"":" + num2json(double(options.Atol)) + ",""hmax"":" + hmax + "}";
end
if numel(tspan) == 2
    outputJson = """final""";
else
    % num2json is this format; compose writes them all in one call.
    samples = compose("%.17g", tspan(2:end));
    outputJson = "{""samples"":[" + strjoin(samples, ",") + "]}";
end
boundsJson = "null";
if isfinite(options.Bounds)
    boundsJson = num2json(options.Bounds);
end
params = "per_member";
pvec = pm(:);
if shared
    params = "shared";
    pvec = pm(:, 1);
end
tail = ",""precision"":""" + precision + """" ...
    + ",""math"":""" + math + """" ...
    + ",""stack"":""" + stack + """" ...
    + ",""t0"":" + num2json(tspan(1)) + ",""t1"":" + num2json(tspan(end)) ...
    + ",""method"":" + methodJson + ",""output"":" + outputJson ...
    + ",""bounds"":" + boundsJson ...
    + ",""max_steps"":" + sprintf("%d", maxSteps) ...
    + ",""params"":""" + params + """}";

seam = phasecont.internal.ensembleHook();
if isempty(seam)
    engine = @(job) phasecont.internal.Ens(m, job, x0(:), pvec);
else
    engine = @(job) seam.Start(m, job, x0(:), pvec);
end
start = @(c) engine("{""backend"":""" + c.backend + """,""device"":" ...
    + sprintf("%d", c.device) + tail);
finish = @(ens, st) finishEnsemble(ens, st, m, x0, pm, tspan, method, ...
    options, maxSteps, math, stack, isMap, members, n);

[ens, k] = startFrom(1, cands, start);
if method == "rk4" && isempty(options.MaxSteps)
    warnStepLimit(tspan, double(options.Dt), maxSteps);
end
if math == "fma"
    warning("phasecont:ensemble:fastMath", "%s", ...
        "FastMath is on: this run uses fused multiply-add on CUDA. Results are " ...
        + "not bit-reproducible against the default, or against another backend. " ...
        + "For chaotic models they can differ from the default run by more than " ...
        + "rounding, and step counts and Status can differ too. Do not use these " ...
        + "states as input to continuation, a normal form or Floquet multipliers; " ...
        + "call refine first.");
end
if phasecont.internal.prepareEnsemble()
    % phasecont.Run.ensemble: hand the started run to the caller, who
    % polls it, calls Finish with the status of the finished run and asks
    % Next for another device after an error.
    r = runningJob(ens, k, cands, start, finish);
    return
end
cleanup = onCleanup(@() delete(ens));
polls = 0;
while true
    try
        st = ens.poll();
    catch err
        if ~anotherDevice(err, k, cands)
            rethrow(err);
        end
        warnSkipped(cands(k), err);
        delete(cleanup);
        [ens, k] = startFrom(k + 1, cands, start);
        cleanup = onCleanup(@() delete(ens));
        polls = 0;
        continue
    end
    hook = phasecont.internal.pollHook();
    if ~isempty(hook)
        hook(ens, st);
    end
    if st.state ~= "running"
        break
    end
    polls = polls + 1;
    pause(phasecont.internal.pollDelay(polls));
end
if st.state ~= "done"
    error("phasecont:ensemble:cancelled", "The ensemble run was cancelled.");
end

r = finish(ens, st);
end

function warnStepLimit(tspan, dt, maxSteps)
% The steps of fixed step RK4 are known before the run. The count is the one
% of the engine (rk4_steps): each interval between two output times is cut
% into the fewest equal steps that are not longer than Dt, and a span that is
% a whole number of steps up to rounding gets that number.
q = diff(tspan) / dt;
slack = min(4 * eps * (max(abs(tspan([1 end]))) / dt + q), 1 / 1024);
steps = sum(max(1, ceil(q - slack)));
if steps <= maxSteps
    return
end
way = "Give a larger Dt.";
if steps <= double(intmax("uint32"))
    way = "Give MaxSteps = " + sprintf("%d", steps) + " or a larger Dt.";
end
warning("phasecont:ensemble:stepLimit", ...
    "Dt = %g needs %d steps for each member, more than the default MaxSteps = %d, " ...
    + "so no member can reach t = %.6g (Status ""maxSteps""). %s", ...
    dt, steps, maxSteps, tspan(end), way);
end

function tf = anotherDevice(err, k, cands)
% Only a kernel that does not compile moves a run on, and only when a device
% is left. Every other error of the engine is the answer.
tf = err.identifier == "phasecont:engine:gpuCompile" && k < numel(cands);
end

function warnSkipped(c, err)
reason = splitlines(string(err.message));
phasecont.internal.displayWarning("phasecont:ensemble:gpuSkipped", ...
    "Skipped %s device %d (%s): %s", c.backend, c.device, c.name, reason(1));
end

function [ens, k] = startFrom(k, cands, start)
% Starts the run on candidate K, or on the first one after it that compiles
% the model.
while true
    try
        ens = start(cands(k));
        return
    catch err
        if ~anotherDevice(err, k, cands)
            throw(mapError(err));
        end
        warnSkipped(cands(k), err);
        k = k + 1;
    end
end
end

function job = runningJob(ens, k, cands, start, finish)
% What phasecont.Run.ensemble needs of a started run.
job = struct("Ens", ens, "RunError", @(~) [], "Finish", @(st) finish(ens, st), ...
    "Next", @(err) nextJob(err, k, cands, start, finish));
end

function job = nextJob(err, k, cands, start, finish)
% The run on the next device after the error ERR of candidate K, or [] when
% ERR is the answer.
job = [];
if anotherDevice(err, k, cands)
    warnSkipped(cands(k), err);
    [ens, k] = startFrom(k + 1, cands, start);
    job = runningJob(ens, k, cands, start, finish);
end
end

function r = finishEnsemble(ens, st, m, x0, pm, tspan, method, options, ...
    maxSteps, math, stack, isMap, members, n)
% The EnsembleResult of a finished run: copies the arrays out of the engine
% run ENS, whose last status is ST. phasecont.Run.ensemble calls it too.
S = st.samples;
if st.members ~= members || st.n ~= n
    error("phasecont:engine:internal", ...
        "The engine returned %d members of %d states, expected %d of %d.", ...
        st.members, st.n, members, n);
end
states = reshape(ens.copy(phasecont.internal.Ens.States, members * S * n), n, S, members);
times = ens.copy(phasecont.internal.Ens.Times, S);
code = ens.copy(phasecont.internal.Ens.Status, members);
reached = ens.copy(phasecont.internal.Ens.TReached, members);
accepted = ens.copy(phasecont.internal.Ens.Accepted, members);
rejected = ens.copy(phasecont.internal.Ens.Rejected, members);

% Code 5 means a member still running, which a finished run never returns.
names = ["ok" "bounds" "stepTooSmall" "maxSteps" "notFinite" "running" "recursionDepth"];
label = struct("Backend", string(st.label.backend), ...
    "Device", string(st.label.device), ...
    "Driver", string(st.label.driver), ...
    "Precision", string(st.label.precision), ...
    "SinglePrecision", logical(st.label.single_precision), ...
    "Math", string(st.label.math), ...
    "Stack", string(st.label.stack), ...
    "StackRan", string(st.label.stack_ran));
jobInfo = struct("TSpan", tspan, "Method", method, "Dt", double(options.Dt), ...
    "Rtol", double(options.Rtol), "Atol", double(options.Atol), ...
    "Hmax", Inf, "MaxSteps", maxSteps, "Bounds", options.Bounds, ...
    "FastMath", math == "fma", "StackLayout", stack);
if method == "iter"
    jobInfo.Hmax = [];
elseif method == "dp5" && ~isempty(options.Hmax)
    jobInfo.Hmax = double(options.Hmax);
end
r = phasecont.EnsembleResult(struct( ...
    "Model", m, "X0", x0, "P", pm, "Times", times, "States", states, ...
    "Status", reshape(names(code + 1), [], 1), ...
    "StatusCode", uint8(code), "TReached", reached, ...
    "Accepted", accepted, "Rejected", rejected, ...
    "Label", label, "Job", jobInfo));

% Bit c of stopMask is set when status code c means the member stopped early,
% so one bitget per member replaces a string match over every member.
stopMask = uint8(sum(bitshift(1, find(ismember(names, ...
    ["stepTooSmall" "maxSteps" "notFinite" "recursionDepth"])) - 1)));
failed = bitget(stopMask, r.StatusCode + 1) == 1;
if any(failed)
    why = strjoin(unique(r.Status(failed), "stable"), ", ");
    if isMap
        warning("phasecont:ensemble:memberStopped", ...
            "%d of %d members stopped before n = %d (%s). See Status.", ...
            nnz(failed), members, tspan(end), why);
    else
        warning("phasecont:ensemble:memberStopped", ...
            "%d of %d members stopped before t = %.6g (%s). See Status.", ...
            nnz(failed), members, tspan(end), why);
    end
end
end

function method = chooseMethod(options, said)
% "rk4" when Dt is given, "dp5" when Rtol and Atol are. Never a default.
haveDt = ~isempty(options.Dt);
haveTol = ~isempty(options.Rtol) || ~isempty(options.Atol);
if haveDt && haveTol
    error("phasecont:ensemble:ambiguousMethod", ...
        "Give Dt (Runge-Kutta 4) or Rtol and Atol (Dormand-Prince 5(4)), not both.");
end
if haveDt
    method = "rk4";
    positive(options.Dt, "Dt");
    if ~isempty(options.Hmax)
        error("phasecont:ensemble:badOption", "Hmax applies only with Rtol and Atol.");
    end
elseif haveTol
    method = "dp5";
    if isempty(options.Rtol) || isempty(options.Atol)
        error("phasecont:ensemble:missingTolerance", ...
            "Rtol and Atol are both required. They have no default.");
    end
    positive(options.Rtol, said(1));
    positive(options.Atol, said(2));
    if ~isempty(options.Hmax) && ~(isnumeric(options.Hmax) ...
            && isreal(options.Hmax) && isscalar(options.Hmax) && options.Hmax > 0)
        error("phasecont:ensemble:badOption", "Hmax must be positive or Inf.");
    end
else
    error("phasecont:ensemble:missingMethod", ...
        "Give Rtol and Atol, or Dt. The step control has no default.");
end
end

function mapOptions(options, said)
% A map is iterated, so no option of a step method applies. Each one passed is
% an error, checked in a fixed order.
for name = ["Dt" "Rtol" "Atol" "Hmax" "MaxSteps"]
    if ~isempty(options.(name))
        shown = name;
        if name == "Rtol"
            shown = said(1);
        elseif name == "Atol"
            shown = said(2);
        end
        error("phasecont:ensemble:mapOption", ...
            "%s does not apply to a map: ensemble iterates a map from n0 to n1.", shown);
    end
end
end

function positive(v, name)
if ~(isnumeric(v) && isreal(v) && isscalar(v) && isfinite(v) && v > 0)
    error("phasecont:ensemble:badOption", ...
        "%s must be a positive finite number.", name);
end
end

function [x0, members] = startStates(m, x0, n)
% The start states as an n-by-M matrix.
if ~(isnumeric(x0) && isreal(x0) && ismatrix(x0) && ~isempty(x0))
    error("phasecont:model:badStart", ...
        "X0 must be a nonempty real n-by-M matrix, one start state per column, " ...
        + "the rows in the order %s.", strjoin(m.Variables, ", "));
end
if size(x0, 1) ~= n
    if isvector(x0) && numel(x0) == n
        x0 = x0(:);
    else
        error("phasecont:model:badStart", ...
            "X0 needs %d rows, one per state in the order %s, but has %d.", ...
            n, strjoin(m.Variables, ", "), size(x0, 1));
    end
end
if ~all(isfinite(x0), "all")
    error("phasecont:model:badStart", "X0 must be finite.");
end
x0 = double(x0);
members = size(x0, 2);
end

function [pm, shared] = parameterSets(m, p, members, np)
% The parameters, and whether every member has the same set. A shared set is
% np-by-1 and a set per member is np-by-M; the engine takes the shared form
% as it is, so no copy per member is made.
shared = true;
if isstruct(p) && (~isscalar(p) || any(structfun(@(v) numel(v) ~= 1, p)))
    error("phasecont:model:badParameter", ...
        "A struct P holds one value per name, for all members. For a set per " ...
        + "member, give P as a %d-by-M matrix, one column per member, the rows " ...
        + "in the order %s.", np, strjoin(m.Parameters, ", "));
end
if isstruct(p) || (isnumeric(p) && isempty(p) && np > 0)
    % A struct changes named values; [] keeps the values of the model.
    if isempty(p) && ~isstruct(p)
        v = m.ParameterValues(:);
    else
        v = m.paramVector(p);
    end
    pm = v(:);
    return
end
if ~(isnumeric(p) && isreal(p) && ismatrix(p) && all(isfinite(p), "all"))
    error("phasecont:model:badParameter", ...
        "P must be a struct, [] or a finite real np-by-1 or np-by-M matrix, " ...
        + "one row per parameter in the order %s.", strjoin(m.Parameters, ", "));
end
if np == 0
    if ~isempty(p)
        error("phasecont:model:badParameter", ...
            "The model has no parameters, so P must be empty.");
    end
    pm = zeros(0, 1);
    return
end
if members == 1 && size(p, 1) == np && size(p, 2) > 1
    error("phasecont:model:badParameter", ...
        "P has %d parameter sets, one per member, but X0 has one column. " + ...
        "Repeat X0 once per parameter set, for example repmat(X0(:), 1, %d).", ...
        size(p, 2), size(p, 2));
end
if members == 1 && (size(p, 1) ~= np || size(p, 2) ~= 1)
    error("phasecont:model:badParameter", ...
        "P must be %d-by-1, since X0 has one column, got %d-by-%d. For M " + ...
        "parameter sets, give P as %d-by-M, one set per column, and X0 " + ...
        "with M columns, for example repmat(X0(:), 1, M).", ...
        np, size(p, 1), size(p, 2), np);
end
if size(p, 1) ~= np || ~any(size(p, 2) == [1 members])
    error("phasecont:model:badParameter", ...
        "P must be %d-by-1 or %d-by-%d (np-by-1 or np-by-M), got %d-by-%d.", ...
        np, np, members, size(p, 1), size(p, 2));
end
shared = size(p, 2) == 1;
pm = double(p);
end

function checkSingleRange(m, x0, pm, shared)
% A value that single precision cannot hold. The engine refuses it too, but
% it prints every digit and names a state or a parameter by its index.
[i, k] = find(isinf(single(x0)), 1);
if ~isempty(i)
    error("phasecont:engine:badProblem", ...
        "%s of member %d is %g, too large for single precision (largest size %.2g). Use Precision = ""double"".", ...
        m.Variables(i), k, x0(i, k), realmax("single"));
end
[i, k] = find(isinf(single(pm)), 1);
if ~isempty(i)
    of = "";
    if ~shared
        of = " of member " + k;
    end
    error("phasecont:engine:badProblem", ...
        "Parameter %s%s is %g, too large for single precision (largest size %.2g). Use Precision = ""double"".", ...
        m.Parameters(i), of, pm(i, k), realmax("single"));
end
end

function cands = deviceOrder(options, precision)
% The devices the job may run on, in the order they are tried: the one that
% is named, or for "auto" every device that runs the precision, in the order
% of autoBackendOrder with the CPU once. Each has backend, device (the index
% within the backend) and name.
backend = lower(options.Backend);
if ~any(backend == ["auto" "cpu" "cuda" "opencl" "metal"])
    error("phasecont:ensemble:badOption", ...
        "Backend must be ""auto"", ""cpu"", ""cuda"", ""opencl"" or ""metal"", got ""%s"".", ...
        options.Backend);
end
dev = options.Device;
if ~isempty(dev) && ~(isnumeric(dev) && isreal(dev) && isscalar(dev) ...
        && dev >= 0 && dev == fix(dev))
    error("phasecont:ensemble:badOption", ...
        "Device must be a non-negative integer, counting from 0.");
end
if backend ~= "auto"
    device = 0;
    if ~isempty(dev)
        device = double(dev);
    end
    cands = struct("backend", backend, "device", device, "name", "");
    return
end
if ~isempty(dev)
    error("phasecont:ensemble:badOption", ...
        "Device cannot be used with Backend = ""auto"". Name the backend.");
end
seam = phasecont.internal.ensembleHook();
if isempty(seam)
    list = phasecont.gpuDevices();
    order = phasecont.internal.autoBackendOrder();
else
    list = seam.Devices;
    order = seam.Order;
end
if precision == "single"
    list = list(list.Fp32, :);
else
    list = list(list.Fp64, :);
end
cands = struct("backend", {}, "device", {}, "name", {});
for b = order
    hit = list(list.Backend == b, :);
    if b == "cpu"
        hit = hit(1:min(end, 1), :);
    end
    for i = 1:height(hit)
        cands(end+1) = struct("backend", b, "device", hit.Index(i), ...
            "name", hit.Name(i)); %#ok<AGROW>
    end
end
if isempty(cands)
    error("phasecont:engine:gpuUnavailable", ...
        "No device runs %s precision.", precision);
end
end

function err = mapError(err)
% The engine reports a tolerance below the precision as a bad problem. Give
% it its own ID so a caller can catch it.
if err.identifier == "phasecont:engine:badProblem" ...
        && contains(err.message, "tolerance too tight")
    err = MException("phasecont:ensemble:toleranceTooTight", "%s", err.message);
end
end
