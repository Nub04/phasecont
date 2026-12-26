function br = continuation(m, start, extra, options)
%CONTINUATION Follow a branch of equilibria or cycles, or a curve of special points.
%   BR = phasecont.continuation(M, START, Free = "r") continues START along
%   the free parameter. START is a phasecont.Point or a state vector. The
%   call blocks while the engine runs, polls it (first after 1 ms, then at
%   growing intervals up to 50 ms) and returns a phasecont.Branch. Ctrl+C
%   cancels the run and returns nothing.
%
%   BRS = phasecont.continuation(M, START, Free = "r", Switch = "BP1")
%   follows the branch and then the branch that starts at its first branch
%   point. BRS is a 1-by-2 array: the followed branch, then the switched one.
%   START is an ordinary point of the first branch: a run cannot start at
%   the BP itself, with Switch or without it. The switched branch starts at
%   the BP and goes one way only. Direction picks that way: 1 takes the
%   tangent that is positive in the free parameter, or, where the parameter
%   does not change to first order (a pitchfork), positive in the first
%   state that does, and -1 takes the opposite one. Direction also sets the
%   way the first branch goes, so START lies where that Direction reaches
%   the BP. On x' = a*x - x^3, the run on x = 0 with Direction = 1 from
%   a = -1 gives the half x >= 0, and with Direction = -1 from a = 1 the
%   half x <= 0.
%
%   C = phasecont.continuation(M, START, Type = "LP", Free = ["a" "b"])
%   follows the curve of fold points through START, which must be an LP
%   point (or a state vector and Params that are one). Type = "H" does the
%   same for Hopf points. Free names two different parameters [a b]; C.Alpha
%   holds [a b] at each point and the codim-2 points (CP, BT, ZH for "LP";
%   GH, BT, ZH, HH for "H") are in C.Specials. Detect, Switch and Var do not
%   apply to a curve.
%   On a Hopf curve of an ODE the "BT" column of C.Codim2 is kappa, the
%   square of the frequency: past a BT point it is below 0, and there the
%   curve follows neutral saddles, not Hopf points.
%
%   LC = phasecont.continuation(M, START, Type = "LC", Free = "r", NTST = 40,
%   NCOL = 4) follows the limit cycles that start at START, either a Hopf
%   point of an equilibrium branch (or a state vector and Params that are
%   one) or a PD point of an earlier cycle branch, where the run follows the
%   cycles of twice the period. NTST is the number of mesh intervals and NCOL
%   the number of collocation points in each. LC.Period holds the period,
%   LC.Eigenvalues the Floquet multipliers and LC.Specials the LPC, PD and NS
%   points; LC.cycle(i) returns the orbit at point i. Detect and Switch do
%   not apply.
%
%   LC = phasecont.continuation(M, TR, Type = "LC", Free = "r", NTST = 40,
%   NCOL = 4) starts from TR, a phasecont.Trajectory from simulate or a
%   struct with fields t, x and p as for HOM below, whose end lies on or
%   near a cycle. Without Period the period is the time since the latest
%   close return of the orbit to its last point, found where the orbit
%   last crossed the plane through that point normal to f there; a warning
%   names it. Period = T takes the last T time units of the orbit instead.
%   A TR from simulate with Thin holds fewer rows than the run made, so the
%   LC start runs that integration again without Thin, with the warning
%   phasecont:continuation:thinRerun, and starts from every row.
%
%   C = phasecont.continuation(M, PT, Type = "PD", Free = ["a" "b"])
%   follows the curve of period-doubling points of cycles through PT, a PD
%   point of an LC branch, with a the free parameter of that branch. Type =
%   "LPC" does the same for an LPC point and Type = "NS" for an NS point.
%   C.Alpha holds [a b], C.Period the period and C.cycle(i) the orbit at
%   point i; an NS curve also has C.Kappa, the cosine of the angle of its
%   critical multipliers. The codim-2 points (LPPD, LPNS, CPC, R1 for
%   "LPC"; LPPD, PDNS, GPD, R2 for "PD"; R1 to R4, LPNS, PDNS, CH for "NS")
%   are in C.Specials. NTST and NCOL default to the mesh of PT, and other
%   values regrid its orbit.
%   Detect, Switch and Var do not apply.
%
%   C = phasecont.continuation(M, LC, Type = "HOM", Index = I, Free = ["a"
%   "b"]) follows the curve of orbits homoclinic to a saddle that starts
%   from point I of LC, an LC branch of long period. The engine moves the
%   slowest point of that orbit to both ends and takes the period as the
%   fixed truncation time T. NTST and NCOL default to those of LC, and other
%   values regrid the orbit. START can instead be a struct with fields t
%   (times, increasing), x (the states at those times, one row per time)
%   and p (the parameters, a struct or a vector) that holds an orbit close
%   to a homoclinic one; T is then t(end) - t(1), the orbit is resampled
%   with pchip on a uniform mesh, and NTST and NCOL are required. C.Alpha
%   holds [a b], C.X0 the saddle, C.Eigenvalues the eigenvalues of the
%   Jacobian at the saddle and C.cycle(i) the orbit at point i. T stays
%   fixed, and C.Warnings says where it has become too short. The codim-2
%   points (NSA, BLS, BLU, NSF, NDS, NDU, TLS, TLU, ZES, ZEU, OFS, OFU) are
%   in C.Specials. With InclinationFlips = true the engine also solves an
%   adjoint problem at every point and reports the inclination flips IFS and
%   IFU. Their columns of C.Codim2 are NaN otherwise.
%   Detect, Switch and Var do not apply.
%
%   BR = phasecont.continuation(M, X0, Free = "r") on a map (M.IsMap is
%   true) follows a branch of fixed points F(x) = x. BR.Eigenvalues holds
%   the multipliers, the eigenvalues of the Jacobian of F, and BR.Stable is
%   true where every multiplier has modulus below 1. BR.Tests holds [psi_LP
%   psi_BP psi_PD psi_NS], N-by-4, and BR.Specials the LP, BP, PD and NS
%   points with their normal form coefficients in Data.coefficient (and
%   Data.coefficient2 and the angle theta of the critical multipliers in
%   Data.values for NS). Switch = "BP1" works as for an ODE.
%
%   BR = phasecont.continuation(M, X0, Free = "r", Iterate = K) on a map
%   follows the fixed points of F^K, F applied K times: each point is one
%   point of a cycle whose period divides K, BR.Eigenvalues holds the
%   multipliers of F^K and BR.Iterate is K. BRS = phasecont.continuation(M,
%   X0, Free = "r", Switch = "PD1") returns a 1-by-2 array: the branch at
%   iterate K and the branch of period-2K points that leaves its first PD
%   point, at iterate 2K. From a PD special PT of a map branch at iterate K,
%   phasecont.continuation(M, PT, Free = "r") starts that 2K branch at PT,
%   as does Iterate = 2K. Any other Iterate starts an ordinary run at that
%   iterate. Without Iterate, a run from any other Point takes the iterate
%   of the branch the point came from, and a run from a state vector takes 1.
%
%   C = phasecont.continuation(M, PT, Type = "LP", Free = ["a" "b"]) on a
%   map follows the curve of fixed points with a multiplier at 1 through
%   PT, an LP point of a fixed point branch (or a state vector and Params
%   that are one). Type = "PD" does the same for a PD point, a multiplier at
%   -1, and Type = "NS" for an NS point, a pair of multipliers exp(+-i*theta)
%   on the unit circle. C.U holds the fixed point, C.Alpha [a b] and
%   C.Eigenvalues the multipliers; an NS curve also has C.Kappa, which is
%   cos(theta). C.Tests is N-by-0, C.Codim2 holds the codim-2 tests and
%   C.Specials the codim-2 points: LPPD, LPNS, CP and R1 on an LP curve;
%   LPPD, PDNS, GPD and R2 on a PD curve; R1 to R4, LPNS, PDNS, NSNS and CH
%   on an NS curve. Their Data.coefficient is NaN. Detect, Switch, Var,
%   NTST, NCOL and MeshAdapt do not apply. A curve from a special point of a
%   map branch runs at the iterate of that branch, and an Iterate that
%   differs from it raises phasecont:model:badOption; from an EP point or a
%   state vector, Iterate = K follows the curve of fixed points of F^K.
%   C.Iterate holds the iterate. Type = "H", "LC", "LPC" or "HOM" on a map
%   raises phasecont:engine:unsupportedModel.
%
%   BR = phasecont.continuation(M, X0, Free = "r", Roots = struct(N = 30,
%   ReMin = -0.5)) follows the equilibria of a delay model, one whose
%   equations call delay(x, tau). Type is "EP", "H" or "LC" for it. N is the
%   degree of the pseudospectral approximation of the characteristic roots and
%   ReMin the smallest real part to look for; ReMin must be below 0, and
%   neither has a default. BR.RootCount holds the number of roots with
%   positive real part at each point and BR.Stable is true where it is 0. A
%   Hopf point (H) is reported where the count changes by a complex pair, a
%   fold (LP) or a branch point (BP) where it changes by one; the Data of the
%   point holds omega and the counts before and after in Data.values. The
%   branch has no Eigenvalues, Tests or Codim2. START must be a state vector
%   or an EP point. Detect takes "LP" and "BP" only (default both). Switch and
%   MeshAdapt apply to Type = "LC" only, and every Type other than "EP", "H"
%   and "LC" is refused. The engine returns the points when the run ends, so a
%   live Plot draws once and a cancelled run keeps nothing.
%   The root search of one point is not interrupted, so at a large N, such as
%   3000 for one state, Ctrl+C can take more than 10 s to act. Cancelling a
%   limit cycle run of a model with hundreds of states can take as long.
%
%   C = phasecont.continuation(M, START, Type = "H", Free = ["a" "b"], Omega =
%   w) follows the curve of Hopf points of a delay model. START is an H point
%   of a delay equilibrium branch, which supplies the frequency, or a state
%   vector with Params and the Omega of that Hopf point; Omega with a Point
%   start is an error. C.Alpha holds [a b] at each point, C.U the
%   equilibrium and C.Kappa the square of the frequency. C.Codim2 holds the
%   first Lyapunov coefficient l1 and the Hopf-Hopf test hh, named by
%   C.Codim2Labels = ["GH" "HH"]; C.Eigenvalues, C.Tests and C.RootCount are
%   empty. C.Specials holds BT and ZH always, GH with Lyapunov = true and HH
%   with Roots = struct(N = n, ReMin = r), the root search at every point.
%   Lyapunov is a logical scalar, default false; a run that does not pass it
%   adds a notice to C.Warnings saying that GH and l1 are left out. With
%   Coefficients = true
%   the zero-Hopf coefficients of each ZH special and the Hopf-Hopf
%   coefficients of each HH special arrive in Special.Data.values (HH needs
%   Roots too); a special where the engine refuses has none, and the branch
%   gets a warning. Detect, Switch, MeshAdapt and Var are refused. As for
%   equilibria, the curve arrives when the run ends.
%
%   LC = phasecont.continuation(M, START, Type = "LC", Free = "tau", NTST = 20,
%   NCOL = 4, Omega = w, Eps = 0.05, Floquet = struct(NHist = 12, Count = 4))
%   follows the periodic orbits of a delay model that branch off an H point.
%   START is an H point of a delay equilibrium branch, which supplies the
%   frequency, or a state vector with Params and the Omega of that Hopf point;
%   Omega with a Point start is an error. The first orbit is the Hopf orbit of
%   amplitude Eps, corrected by the engine, and Free is one parameter. NTST,
%   NCOL and Eps have no default. With Floquet the engine also computes the
%   leading Count Floquet multipliers of every orbit on a history grid of NHist
%   intervals, and LC.Eigenvalues holds them; without it that array has no
%   columns. LC.Alpha, LC.U (one orbit per row), LC.Period and LC.cycle(i)
%   work as for an ODE cycle, the mesh is uniform, and LC.Specials holds the
%   LPC, PD and NS points the engine finds, with the orbit in Special.Data.
%   Detect = "BPC" also labels the branch points of the discretized cycle
%   problem (default off, and no other Detect entry is accepted). MeshAdapt =
%   k moves the mesh every k steps (k at least 1, default 0, no adaptation);
%   LC.Mesh and Special.Data.mesh then hold the mesh of each point.
%   BRS = phasecont.continuation(M, START, Type = "LC", ..., Detect = "BPC",
%   Switch = "BPC1", SwitchDirection = 1) follows the branch and then the
%   branch that leaves its first BPC along the tangent there (1) or against it
%   (-1); BRS is a 1-by-2 array, as for equilibria. Switch needs Detect = "BPC"
%   and SwitchDirection, which has no default because the two directions give
%   two different branches, and it takes no MeshAdapt above 0. Roots,
%   Lyapunov, Coefficients and Var are refused, and the branch arrives when
%   the run ends.
%
%   Name-value options
%     Type       "EP" (default), "LP", "H", "LC", "LPC", "PD", "NS" or "HOM"
%     Free       free parameter, one of M.Parameters (required); two names
%                for Type "LP", "H", "LPC", "PD", "NS" or "HOM"
%     NTST NCOL  mesh intervals and collocation points per interval,
%                positive integers (required for Type "LC", also of a delay
%                model, and for "HOM" from a struct; for "LPC", "PD", "NS"
%                and "HOM" from an LC branch they default to those of the
%                start)
%     Index      the point of the LC branch a HOM curve starts from
%                (required for Type "HOM" from a Branch)
%     MaxSteps   most steps per branch
%     Direction  1 or -1, which way the run leaves START; -1 is the other
%                way. On an equilibrium branch, and on a cycle branch from
%                a trajectory, 1 starts toward a larger
%                Free. Where Free does not change at first (from an LP point,
%                or on the branch that leaves a PD point of a map), 1 starts
%                toward a larger value of the first state that moves. On an
%                LP or H curve of an ODE and on an LP, PD or NS curve of a
%                map, 1 starts so that the first state (in equation order)
%                that moves increases, which says nothing about the way in
%                the two parameters. On an LPC, PD, NS or HOM curve of an
%                ODE and on the H curve of a delay model, 1 starts toward a
%                larger value of the second name in Free. A cycle branch of
%                an ODE from an H or PD point goes one way only, and -1
%                gets a warning there. A cycle branch of a delay model
%                from a Hopf point also goes one way; -1 gets a warning
%                there only when the branch leaves toward a larger Free.
%     Bounds     [lo hi], the run stops outside them; one side may be -Inf
%                or Inf, which leaves it open; on a curve
%                they bound the second free parameter
%     H0 Hmin Hmax   first, smallest and largest step length; H0 is also
%                the size of the first cycle of a run from an H point of an
%                ODE, in the units of the states.
%                When H0 is not given and no cycle is found, a hundredth of
%                the size of the states is tried
%     TolX TolF  Newton tolerances on the step and the residual. Where
%                rounding error alone keeps a large state above them, a
%                point is accepted within 16*eps times its size.
%     MaxNewton  most Newton iterations per step; the first point of an
%                equilibrium run takes up to 50 unless MaxNewton is given
%     Detect     labels to detect, in any case, a subset of ["LP" "BP" "H"]
%                (default all);
%                Type "EP" only; ["LP" "BP"] only, and the default, for a
%                delay model; a subset of ["LP" "BP" "PD" "NS"] (default
%                all) for a map; "BPC" only, and off by default, for a delay
%                "LC"
%     Switch     special point to switch at, like "BP1"; Type "EP", or "LC" of a
%                delay model (like "BPC1", with SwitchDirection and Detect =
%                "BPC"); "PD1" and so on for a map
%     Iterate    for a map, the iterate K of F whose fixed points the run
%                follows, a whole number from 1 to 1e6 (default: see above);
%                Type "EP", "LP", "PD" or "NS" of a map only
%     SwitchDirection  1 follows the switched branch along the tangent at the
%                special point and -1 against it, required with Switch for a
%                delay "LC" run and refused otherwise
%     Plot       true draws the branch while the run goes and ends with the
%                styled plot of Branch.plot (default false)
%     Var        variable to plot, a name or an index into M.Variables
%                (default the first variable of M); Type "EP" or "LC" (not a
%                delay "LC"). A curve of any other Type is plotted in the
%                plane of its two free parameters
%     Params     struct or vector that overrides the parameters of START
%     InclinationFlips  true adds the inclination flips IFS and IFU to the
%                codim-2 tests of a HOM curve, at the cost of one linear solve
%                per point (logical scalar, default false); Type "HOM" only
%     Period     period of the start orbit of an LC run from a Trajectory or
%                a struct (real scalar above 0, at most the length of the
%                run); found from the orbit when not given
%     MeshAdapt  number of continuation steps between two mesh adaptations of
%                a cycle or homoclinic orbit; 0 keeps the start mesh (integer
%                of at least 0, engine default 3, and 0 for a delay "LC");
%                Type "LC", "LPC", "PD", "NS" or "HOM" only
%     Roots      struct(N = n, ReMin = r) for a delay model (required for
%                Type "EP", optional for "H", refused for "LC" and for an ODE
%                model); see above
%     Omega      frequency of the Hopf point a delay "H" curve or "LC" run
%                starts from, a finite real scalar above 0, and above 1e-8 times the
%                size of the matrices of the linearization (required for a
%                state vector start, an error with a Point); Type "H" or "LC"
%                of a delay model only
%     Eps        amplitude of the first orbit of a delay "LC" run, a finite
%                real scalar above 0 (required); Type "LC" of a delay model
%                only
%     Floquet    struct(NHist = h, Count = c) with integers of at least 1: the
%                history grid and the number of leading Floquet multipliers
%                to report for a delay "LC" run (default none); Type "LC" of a
%                delay model only
%     Lyapunov   true adds the first Lyapunov coefficient and the GH label to
%                a delay "H" curve (logical scalar, default false); Type "H"
%                of a delay model only
%     Coefficients  true adds the zero-Hopf and Hopf-Hopf coefficients to the
%                ZH and HH specials of a delay "H" curve, as the fields of
%                Data.values (logical scalar, default false); Type "H" of a
%                delay model only
%
%   Options that are not given keep the engine defaults, the same for every
%   Type: H0 = 0.01, Hmin = 1e-8, Hmax = 0.1, MaxSteps = 1000, TolX = 1e-10,
%   TolF = 1e-10, MaxNewton = 6 (50 for the first point of an equilibrium
%   run), Direction = 1, no Bounds, and MeshAdapt = 3
%   (0 for a delay "LC"). A run that ends because it took MaxSteps steps
%   gives no warning; BR.Stop is "MaxSteps" then. A cycle run of an ODE
%   from a Hopf point or a PD point leaves that point one way only:
%   Direction is ignored there, and BR.Warnings says so when it is -1.
%
%   START may be a point or branch of M, or of a model with the same text
%   and parameter names, as one that was built or loaded again. A
%   Trajectory must be of M itself. Type may be written in lower case.
%
%   If START is a special point (any label except "EP"), the run does not
%   report that point again at its first step. A map run still tests PD and
%   NS on that step, so a point close to a switch is reported.
%
%   Three warnings say that a run is likely not the one you meant. The Branch is
%   the same with and without them, and phasecont.Run raises none of them.
%     phasecont:continuation:notHopf
%                A cycle run of an ODE model from a Hopf point starts where
%                the closest pair of eigenvalues has a real part larger in
%                size than 1e-6 times max(omega, 1). The branch may belong to
%                another point; start from an H point. BR.Warnings holds the
%                same finding. A delay model has no such warning.
%     phasecont:continuation:startOutsideBounds
%                START lies outside Bounds and the run stopped on them at its
%                first point (for cycles from a Hopf point that is the first
%                orbit), so the branch has one point and BR.Stop is "Bounds".
%                A START inside Bounds or on a bound is not reported, also
%                when its run has one point.
%     phasecont:continuation:checkBranch
%                A branch stopped with StepTooSmall, Singular or an error,
%                or BR.Warnings holds a finding of the engine. It comes once
%                per call and names the first such branch. A run that ends
%                on MaxSteps or Bounds with no finding stays quiet.
%
%   A model file with an only line, such as only x,t,w, names the columns of
%   TR.Output of simulate.
%   continuation ignores it and warns with phasecont:continuation:onlyIgnored.
%
%   The AUTO options of a model file, @ parmin, parmax, nmax, ds, dsmin and
%   dsmax, are not read either. The warning
%   phasecont:continuation:ignoredOption names the ones the model sets, once
%   per model, and the run is the same as without them.
arguments
    m (1,1) phasecont.Model
    start
end
arguments (Repeating)
    extra
end
arguments
    options.Type = "EP"
    options.Free = []
    options.NTST = []
    options.NCOL = []
    options.Index = []
    options.MaxSteps = []
    options.MaxS = []
    options.MaxSt = []
    options.MaxSte = []
    options.MaxStep = []   % refused with a hint
    options.Direction = []
    options.Bounds = []
    options.H0 = []
    options.Hmin = []
    options.Hmax = []
    options.TolX = []
    options.TolF = []
    options.MaxNewton = []
    options.Detect = missing
    options.Switch = []
    options.SwitchDirection = []
    options.Plot (1,1) logical = false
    options.Var = []
    options.Params = []
    options.InclinationFlips = []
    options.MeshAdapt = []
    options.Period = []
    options.Roots = []
    options.Omega = missing
    options.Lyapunov = missing
    options.Coefficients = missing
    options.Eps = missing
    options.Floquet = missing
    options.Iterate = []
end
import phasecont.internal.num2json

if ~isempty(extra)
    refuseByPlace(m, extra, string(fieldnames(options)));
end

% continuationBatch calls continuation in a prepare-only mode: the options
% are checked and the problem is built as for a solo call, and the job comes
% back unrun.
prepareOnly = phasecont.internal.prepareOnly();
if prepareOnly && options.Plot
    error("phasecont:model:badOption", ...
        "Plot cannot be used in continuationBatch. Plot each branch " + ...
        "after the batch returns.");
end

if ~isempty(m.Only)
    warning("phasecont:continuation:onlyIgnored", ...
        "The only list of the model applies to simulate; continuation ignores it.");
end

if ~isempty(options.MaxStep)
    error("phasecont:model:badOption", ...
        "MaxStep is not an option of continuation. Hmax is the largest " + ...
        "step length and MaxSteps the number of steps.");
end
options = phasecont.internal.maxStepsAlias(options, "phasecont:model:badOption");
type = upper(string(options.Type));
if ~isscalar(type) || ~ismember(type, ["EP" "LP" "H" "LC" "LPC" "PD" "NS" "HOM"])
    error("phasecont:model:badOption", ...
        "Type must be ""EP"", ""LP"", ""H"", ""LC"", ""LPC"", ""PD"", ""NS"" or ""HOM"".");
end
isMap = m.IsMap;
if isMap && ismember(type, ["H" "LC" "LPC" "HOM"])
    % The engine refuses these on a map (SPEC 8w). The minimal problem goes
    % to run_start so that the refusal and its text come from the engine.
    refuseOnMap(m, type);
end
% On a map, "LP", "PD" and "NS" are curves of fixed points (SPEC 8w).
isMapCurve = isMap && ismember(type, ["LP" "PD" "NS"]);
% The Iterate option, [] when it is not given (SPEC 8y).
iterate = phasecont.internal.iterateOption(m, options.Iterate);
pdStart = false;
isDelay = m.IsDelay;
if isDelay && type ~= "EP" && type ~= "H" && type ~= "LC"
    error("phasecont:model:badOption", ...
        "Type must be ""EP"", ""H"" or ""LC"" for a delay model, got ""%s"".", type);
end
isDelayHopf = isDelay && type == "H";
isDelayCycle = isDelay && type == "LC";
if isDelayCycle && ~(isempty(options.Roots) && ~isstruct(options.Roots))
    error("phasecont:model:badOption", ...
        "Roots does not apply to Type = ""LC"" of a delay model.");
end
roots = delayRoots(options.Roots, isDelay, isDelayHopf || isDelayCycle);
for name = ["Lyapunov" "Coefficients"]
    if ~isDelayHopf && ~isa(options.(name), "missing")
        error("phasecont:model:badOption", ...
            "%s applies to Type = ""H"" of a delay model only.", name);
    end
end
if ~(isDelayHopf || isDelayCycle) && ~isa(options.Omega, "missing")
    error("phasecont:model:badOption", ...
        "Omega applies to Type = ""H"" or ""LC"" of a delay model only.");
end
for name = ["Eps" "Floquet"]
    if ~isDelayCycle && ~isa(options.(name), "missing")
        error("phasecont:model:badOption", ...
            "%s applies to Type = ""LC"" of a delay model only.", name);
    end
end
if isDelay
    % The engine's delay entry follows equilibria, the Hopf curve through one
    % of their Hopf points and the cycles that start at one. A Hopf point
    % comes from the root count, and the other cycle options do not exist.
    if ~isDelayCycle && ~isempty(options.MeshAdapt)
        error("phasecont:model:badOption", ...
            "MeshAdapt applies to Type = ""LC"" of a delay model only.");
    end
    if ~isDelayCycle && ~isempty(options.Switch)
        error("phasecont:model:badOption", ...
            "Switch applies to Type = ""LC"" of a delay model only.");
    end
    if isDelayCycle && ~isempty(options.Var)
        error("phasecont:model:badOption", ...
            "Var does not apply to Type = ""LC"" of a delay model.");
    end
    if type == "EP" && ~isa(options.Detect, "missing") ...
            && ~all(ismember(upper(string(options.Detect)), ["LP" "BP"]))
        error("phasecont:model:badOption", ...
            "Detect for a delay model takes ""LP"" and ""BP"" only; a Hopf " + ...
            "point comes from the root count.");
    end
end
lyapunov = false;
lyapunovGiven = ~isa(options.Lyapunov, "missing");
coefficients = false;
omega = [];
if isDelayHopf
    if ~isa(options.Coefficients, "missing")
        coefficients = options.Coefficients;
        if ~(islogical(coefficients) && isscalar(coefficients))
            error("phasecont:model:badOption", ...
                "Coefficients must be a logical scalar.");
        end
    end
    if ~isa(options.Lyapunov, "missing")
        lyapunov = options.Lyapunov;
        if ~(islogical(lyapunov) && isscalar(lyapunov))
            error("phasecont:model:badOption", ...
                "Lyapunov must be a logical scalar.");
        end
    end
end
if (isDelayHopf || isDelayCycle) && ~isa(options.Omega, "missing")
    omega = options.Omega;
    if ~(isnumeric(omega) && isreal(omega) && isscalar(omega) && isfinite(omega))
        error("phasecont:model:badOption", ...
            "Omega must be a finite real scalar.");
    end
    omega = double(omega);
end
eps0 = [];
floquet = [];
if isDelayCycle
    eps0 = delayCycleEps(options.Eps);
    if ~isa(options.Floquet, "missing")
        floquet = delayCycleFloquet(options.Floquet);
    end
end
isCycle = type == "LC";
if ~isempty(options.Period) && (~isCycle || isDelayCycle)
    error("phasecont:model:badOption", ...
        "Period applies to Type = ""LC"" from a Trajectory or a struct only.");
end
detected = [];
% A curve of cycles has two free parameters like an LP or H curve.
isCycleCurve = ~isMapCurve && (type == "LPC" || type == "PD" || type == "NS");
isHom = type == "HOM";
isCurve = type == "LP" || type == "H" || isCycleCurve || isHom || isMapCurve;
flips = false;
if ~isempty(options.InclinationFlips)
    if ~isHom
        error("phasecont:model:badOption", ...
            "InclinationFlips applies to Type = ""HOM"" only.");
    end
    flips = options.InclinationFlips;
    if ~(islogical(flips) && isscalar(flips))
        error("phasecont:model:badOption", ...
            "InclinationFlips must be a logical scalar.");
    end
end
meshAdapt = options.MeshAdapt;
if ~isempty(meshAdapt)
    if isMapCurve
        error("phasecont:model:badOption", ...
            "MeshAdapt does not apply to a curve of fixed points of a map.");
    end
    if ~(isCycle || isCycleCurve || isHom)
        error("phasecont:model:badOption", ...
            "MeshAdapt applies to Type = ""LC"", ""LPC"", ""PD"", ""NS"" or ""HOM"" only.");
    end
    if ~(isnumeric(meshAdapt) && isreal(meshAdapt) && isscalar(meshAdapt) ...
            && isfinite(meshAdapt) && meshAdapt >= 0 && meshAdapt == round(meshAdapt))
        error("phasecont:model:badOption", ...
            "MeshAdapt must be an integer of at least 0.");
    end
end
if ~isDelayCycle && ~isempty(options.SwitchDirection)
    error("phasecont:model:badOption", ...
        "SwitchDirection applies to Type = ""LC"" of a delay model only.");
end
detectBpc = false;
switchDirection = [];
if isDelayCycle
    [detectBpc, switchDirection] = delayCycleSwitch(options, meshAdapt);
end
grid = [];
if isCycle
    if ~isDelayCycle && (~isa(options.Detect, "missing") || ~isempty(options.Switch))
        error("phasecont:model:badOption", ...
            "Detect and Switch do not apply to Type = ""LC"".");
    end
    grid = [countOption(options.NTST, "NTST", type), ...
        countOption(options.NCOL, "NCOL", type)];
elseif isMapCurve && (~isempty(options.NTST) || ~isempty(options.NCOL))
    error("phasecont:model:badOption", ...
        "NTST and NCOL do not apply to a curve of fixed points of a map.");
elseif ~isCycleCurve && ~isHom && (~isempty(options.NTST) || ~isempty(options.NCOL))
    error("phasecont:model:badOption", ...
        "NTST and NCOL apply to Type = ""LC"", ""LPC"", ""PD"", ""NS"" and ""HOM"" only.");
end
if ~isHom && ~isempty(options.Index)
    error("phasecont:model:badOption", "Index applies to Type = ""HOM"" only.");
end
if isempty(options.Free)
    error("phasecont:model:badOption", "The Free option is required.");
end
free = string(options.Free);
if isCurve
    if numel(free) ~= 2 || free(1) == free(2)
        error("phasecont:model:badOption", ...
            "Free must name two different parameters for Type = ""%s"".", type);
    end
    free = reshape(free, 1, 2);
    requireParameters(m);
    if isscalar(m.Parameters)
        error("phasecont:model:unknownParameter", ...
            "Type = ""%s"" follows two parameters, but the model has 1 " + ...
            "parameter (%s). Add a second one to the model.", type, m.Parameters);
    end
    if ~all(ismember(free, m.Parameters))
        error("phasecont:model:unknownParameter", ...
            "Free must be two of: %s.", strjoin(m.Parameters, ", "));
    end
    if ~isa(options.Detect, "missing") || ~isempty(options.Switch) ...
            || ~isempty(options.Var)
        error("phasecont:model:badOption", ...
            "Detect, Switch and Var do not apply to Type = ""%s"".", type);
    end
elseif ~isscalar(free) || ~any(m.Parameters == free)
    requireParameters(m);
    if numel(free) > 1
        error("phasecont:model:unknownParameter", ...
            "Type ""%s"" takes one parameter in Free, got %d. For a " + ...
            "curve in two parameters give a curve Type such as ""LP"" or " + ...
            """H"" (on a map ""LP"", ""PD"" or ""NS"") and a special " + ...
            "point to start from.", type, numel(free));
    end
    error("phasecont:model:unknownParameter", ...
        "Free must be one of: %s.", strjoin(m.Parameters, ", "));
end
if isDelayCycle
    [u0, p, ~] = startValues(m, start, options.Params);
    omega = delayHopfOmega(start, omega, "LC");
    % The third grid value is the number of Floquet multipliers per row, so
    % rows2branch checks the row width against it and does not infer it.
    grid(3) = 0;
    if ~isempty(floquet)
        grid(3) = floquet.Count;
    end
    % A fourth value of 1 says the rows end with the adapted mesh.
    if ~isempty(meshAdapt) && meshAdapt > 0
        grid(4) = 1;
    end
    from = "";
    mesh = [];
elseif isCycle
    [u0, p, from, mesh, detected] = cycleStart(m, start, options, grid);
elseif isCycleCurve
    [u0, p, mesh, grid] = curveCycleStart(m, start, options.Params, type);
    if ~isempty(options.NTST)
        grid(1) = countOption(options.NTST, "NTST", type);
    end
    if ~isempty(options.NCOL)
        grid(2) = countOption(options.NCOL, "NCOL", type);
    end
elseif isHom
    [u0, p, from, mesh, grid] = homStart(m, start, options);
else
    [u0, p, special] = startValues(m, start, options.Params);
    if isMap
        [iterate, pdStart] = mapIterate(start, iterate, type);
    end
    if isDelayHopf
        omega = delayHopfOmega(start, omega, "H");
    elseif isDelay && special
        phasecont.internal.displayError("phasecont:model:badStart", ...
            "A delay run starts from an equilibrium (label ""EP""), not from ""%s"".", ...
            start.Label);
    end
end

parts = strings(1, 0);
parts(end+1) = numberOption("h0", options.H0, "H0");
parts(end+1) = numberOption("hmin", options.Hmin, "Hmin");
parts(end+1) = numberOption("hmax", options.Hmax, "Hmax");
parts(end+1) = numberOption("max_steps", options.MaxSteps, "MaxSteps", true);
parts(end+1) = numberOption("tol_x", options.TolX, "TolX");
parts(end+1) = numberOption("tol_f", options.TolF, "TolF");
parts(end+1) = numberOption("max_newton", options.MaxNewton, "MaxNewton", true);
if ~isempty(meshAdapt)
    parts(end+1) = """mesh_adapt"":" + num2json(double(meshAdapt));
end
if ~isempty(options.Direction)
    d = options.Direction;
    if ~(isnumeric(d) && isscalar(d) && (d == 1 || d == -1))
        error("phasecont:model:badOption", "Direction must be 1 or -1.");
    end
    parts(end+1) = """direction"":" + num2json(d);
end
if ~isempty(options.Bounds)
    b = options.Bounds;
    if ~(isnumeric(b) && isreal(b) && numel(b) == 2 && ~any(isnan(b)) ...
            && b(1) < b(2))
        error("phasecont:model:badOption", ...
            "Bounds must be [lo hi] with lo < hi. One side may be -Inf or " + ...
            "Inf, which leaves that side open.");
    end
    b = double(b);
    if any(isfinite(b))
        % The engine takes two numbers; 1e308 stands for an open side.
        b = max(min(b, 1e308), -1e308);
        parts(end+1) = """bounds"":[" + num2json(b(1)) + "," + num2json(b(2)) + "]";
    end
end
if type == "EP" && isDelay
    if isa(options.Detect, "missing")
        detect = ["LP" "BP"];
    else
        detect = upper(string(options.Detect));
    end
    parts(end+1) = """detect"":{""lp"":" + lower(string(any(detect == "LP"))) + ...
        ",""bp"":" + lower(string(any(detect == "BP"))) + "}";
elseif type == "EP" && m.IsMap
    % A map has PD and NS tests in place of the H test (SPEC 8v), so "H"
    % is refused here like any other entry outside the four.
    if isa(options.Detect, "missing")
        detect = ["LP" "BP" "PD" "NS"];
    else
        detect = upper(string(options.Detect));
    end
    if ~all(ismember(detect, ["LP" "BP" "PD" "NS"]))
        error("phasecont:model:badOption", ...
            "Detect entries for a map must be among ""LP"", ""BP"", ""PD"" and ""NS"".");
    end
    parts(end+1) = """detect"":{""lp"":" + lower(string(any(detect == "LP"))) + ...
        ",""bp"":" + lower(string(any(detect == "BP"))) + ...
        ",""pd"":" + lower(string(any(detect == "PD"))) + ...
        ",""ns"":" + lower(string(any(detect == "NS"))) + "}";
elseif type == "EP"
    if isa(options.Detect, "missing")
        detect = ["LP" "BP" "H"];
    else
        detect = upper(string(options.Detect));
    end
    if ~all(ismember(detect, ["LP" "BP" "H"]))
        error("phasecont:model:badOption", ...
            "Detect entries must be among ""LP"", ""BP"" and ""H"".");
    end
    parts(end+1) = """detect"":{""lp"":" + lower(string(any(detect == "LP"))) + ...
        ",""bp"":" + lower(string(any(detect == "BP"))) + ...
        ",""h"":" + lower(string(any(detect == "H"))) + "}";
end
parts = parts(strlength(parts) > 0);

if isHom
    problem = "{""type"":""HOM"",""free"":" + jsonencode(free) + ...
        ",""ntst"":" + num2json(grid(1)) + ",""ncol"":" + num2json(grid(2)) + ...
        ",""start"":""" + from + """";
    if from == "cycle"
        problem = problem + ",""mesh"":[" + ...
            strjoin(arrayfun(@num2json, mesh), ",") + "]";
    end
    if flips
        problem = problem + ",""inclination_flips"":true";
    end
    problem = problem + ",""options"":{" + strjoin(parts, ",") + "}";
elseif isCycleCurve
    problem = "{""type"":""" + type + """,""free"":" + jsonencode(free) + ...
        ",""ntst"":" + num2json(grid(1)) + ",""ncol"":" + num2json(grid(2)) + ...
        ",""mesh"":[" + strjoin(arrayfun(@num2json, mesh), ",") + "]" + ...
        ",""options"":{" + strjoin(parts, ",") + "}";
elseif isDelayCycle
    problem = "{""type"":""LC"",""free"":" + jsonencode(free) + ...
        ",""ntst"":" + num2json(grid(1)) + ",""ncol"":" + num2json(grid(2)) + ...
        ",""omega"":" + num2json(omega) + ",""eps"":" + num2json(eps0);
    if ~isempty(floquet)
        problem = problem + ",""floquet"":{""nhist"":" + num2json(floquet.NHist) + ...
            ",""count"":" + num2json(floquet.Count) + "}";
    end
    if detectBpc
        problem = problem + ",""bpc"":true";
    end
    if ~isempty(switchDirection)
        problem = problem + ",""switch_direction"":" + num2json(switchDirection);
    end
    problem = problem + ",""options"":{" + strjoin(parts, ",") + "}";
elseif isDelayHopf
    problem = "{""type"":""H"",""free"":" + jsonencode(free) + ...
        ",""omega"":" + num2json(omega) + ...
        ",""lyapunov"":" + lower(string(lyapunov)) + ...
        ",""coefficients"":" + lower(string(coefficients));
    if roots.N > 0
        problem = problem + ",""roots"":{""n"":" + num2json(roots.N) + ...
            ",""re_min"":" + num2json(roots.ReMin) + "}";
    end
    problem = problem + ",""options"":{" + strjoin(parts, ",") + "}";
elseif isCurve
    problem = "{""type"":""" + type + """,""free"":" + jsonencode(free);
    if isMapCurve && iterate > 1
        problem = problem + ",""iterate"":" + num2json(iterate);
    end
    problem = problem + ",""options"":{" + strjoin(parts, ",") + "}";
elseif isCycle
    problem = "{""type"":""LC"",""free"":" + jsonencode(free) + ...
        ",""ntst"":" + num2json(grid(1)) + ",""ncol"":" + num2json(grid(2)) + ...
        ",""start"":""" + from + """";
    if from == "pd"
        problem = problem + ",""mesh"":[" + ...
            strjoin(arrayfun(@num2json, mesh), ",") + "]";
    end
    problem = problem + ",""options"":{" + strjoin(parts, ",") + "}";
elseif isDelay
    problem = "{""type"":""EP"",""free"":" + jsonencode(free) + ...
        ",""roots"":{""n"":" + num2json(roots.N) + ",""re_min"":" + ...
        num2json(roots.ReMin) + "},""options"":{" + strjoin(parts, ",") + "}";
else
    problem = "{""type"":""EP"",""free"":" + jsonencode(free) + ...
        ",""start_is_special"":" + lower(string(special));
    if isMap && iterate > 1
        % The key is left out at 1, so these problems read as before.
        problem = problem + ",""iterate"":" + num2json(iterate);
    end
    if pdStart
        problem = problem + ",""start"":""pd""";
    end
    problem = problem + ",""options"":{" + strjoin(parts, ",") + "}";
end
hasSwitch = ~isempty(options.Switch);
if hasSwitch
    sw = string(options.Switch);
    if ~isscalar(sw)
        error("phasecont:model:badOption", "Switch must be one string.");
    end
    problem = problem + ",""switch"":" + jsonencode(sw);
end
problem = problem + "}";

varIdx = 0;
if ~isCurve && (options.Plot || ~isempty(options.Var))
    varIdx = phasecont.internal.variableIndex(options.Var, numel(m.Variables), ...
        m.Variables);
end
% The axes are taken when the first point is drawn, so a run that fails at
% its start leaves the current plot as it was.
ax = [];
liveIndex = 1;

n = numel(m.Variables);
% Live plot rows: a curve draws a2 against a1, which sits after the n states,
% after the orbit and the period on a curve of cycles, or after the orbit,
% T and the saddle on a HOM curve; a cycle draws the maximum of the
% variable over its base points.
xrow = 1;
yrow = 1 + varIdx;
if isHom
    xrow = 3 + n*(grid(1)*grid(2) + 1) + n;
    yrow = 1;
elseif isCycleCurve
    xrow = 3 + n*(grid(1)*grid(2) + 1);
    yrow = 1;
elseif isCurve
    xrow = n + 2;
    yrow = 1;
elseif isCycle
    yrow = 1 + varIdx + n*(0:grid(1)*grid(2));
end
% What finish reads of the model: phasecont.Run lets the caller delete the
% model while the run goes.
facts = struct("Model", m, "SourceSha256", m.SourceSha256, "IsDelay", isDelay, ...
    "IsMap", isMap, "Parameters", m.Parameters, "Variables", m.Variables);
lines = gobjects(1, 0);
warnAutoOptions(m);
if prepareOnly
    br = struct("Model", m, "Problem", problem, "U0", u0, "P", p, ...
        "Bounds", options.Bounds, "Finish", @finish, "RunError", @runError);
    return
end
try
    if options.Plot
        out = phasecont.internal.runLoop(m, problem, u0, p, @drawLive);
    else
        out = phasecont.internal.runLoop(m, problem, u0, p);
    end
catch err
    runError(err);
end
br = finish(out);
% Here and not in finish: continuationBatch warns once for all its jobs, and
% phasecont.Run leaves the warnings on the Branch.
phasecont.internal.warnStart({br(1:min(end, 1))}, {options.Bounds}, false);
phasecont.internal.warnEnd({br}, false);

    function runError(err)
        % Rethrows an error of the run. An engine error after a detected
        % period says which period the start used.
        if hasSwitch && contains(err.message, "not a BP")
            error(err.identifier, "%s\nSwitch = ""%s"" does not name a " + ...
                "branch point (BP). Branch switching starts at a BP, " + ...
                "for example Switch = ""BP1"".", err.message, sw);
        end
        if isCycle && from == "hopf" && err.identifier == "phasecont:engine:numeric" ...
                && contains(err.message, "bordered matrix")
            error(err.identifier, "%s\n%s", err.message, hopfStartHint(start, free));
        end
        if isDelayCycle && err.identifier == "phasecont:engine:numeric" ...
                && contains(err.message, "Newton failed")
            error(err.identifier, "%s\nThe first cycle at the Hopf point " + ...
                "did not converge: try a smaller Eps.", err.message);
        end
        % The engine refuses a start by its residual, not by its label.
        if isCurve && isa(start, "phasecont.Point") && isscalar(start) ...
                && start.Label ~= type && err.identifier == "phasecont:engine:badProblem" ...
                && contains(err.message, "the start")
            error(err.identifier, "%s\nSTART is %s point; a Type = ""%s"" " + ...
                "curve starts near %s point, for example br.points(""%s"").", ...
                err.message, withArticle(start.Label), type, withArticle(type), type);
        end
        if isempty(detected) || ~startsWith(err.identifier, "phasecont:engine:")
            rethrow(err);
        end
        if detected.AtRest
            error(err.identifier, "%s\nThe orbit ends at rest at an " + ...
                "equilibrium and holds no cycle, so the detected period " + ...
                "T = %.6g is not one. Start from an orbit that " + ...
                "oscillates, or from a Hopf point.", err.message, detected.Period);
        end
        error(err.identifier, "%s\nThe start used the detected period T = %.6g. " + ...
            "Pass Period to give the period, or simulate longer so the orbit " + ...
            "settles onto the cycle.", err.message, detected.Period);
    end

    function res = finish(out)
        % The branches of a finished run, with the run record attached, and
        % the styled plot when Plot is on.
        st = out.Status;
        nb = numel(st.branches);
        res = phasecont.Branch.empty(1, 0);
        record = phasecont.internal.RunRecord(struct( ...
            "Kind", "continuation", "Problem", problem, "U0", u0(:), "P", p(:), ...
            "ModelSha", facts.SourceSha256, "Type", type, "Free", free, ...
            "Grid", reshape(grid, 1, []), "N", n, "Json", out.Json, ...
            "Points", {out.Points}, "Specials", {out.Specials}, ...
            "Stride", out.Stride));
        for b = 1:nb
            status = st.branches(b);
            if isDelayHopf && ~lyapunovGiven
                % The default leaves out GH and l1 (SPEC 8s), so say so.
                status = addWarning(status, lyapunovNotice());
            end
            one = phasecont.internal.rows2branch(facts, free, p, n, out.Points{b}, ...
                out.Specials{b}, status, type, grid);
            one.attachRecord(record, b);
            res(1, b) = one;
        end
        if options.Plot && isempty(ax)
            startPlot();
        end
        if options.Plot && isgraphics(ax)
            % Replace the live lines with the styled plot. A closed figure
            % ends the drawing and not the run.
            delete(lines(isgraphics(lines)));
            ax.ColorOrderIndex = liveIndex;
            for b = 1:nb
                if isCurve
                    plot(res(b), Parent = ax);
                else
                    plot(res(b), Var = varIdx, Parent = ax);
                end
            end
            drawnow
        end
    end

    function startPlot()
        ax = newplot;
        % The live lines use up colors of the color order, so the index is put
        % back before the styled plot, which then starts with the same color.
        liveIndex = ax.ColorOrderIndex;
        if isCurve
            xlabel(ax, free(1));
            ylabel(ax, free(2));
        else
            xlabel(ax, free);
            ylabel(ax, m.Variables(varIdx));
        end
    end

    function drawLive(pts, ~)
        % Draws the rows copied so far, one line per branch. The run goes on
        % when the figure has been closed.
        if isempty(ax)
            if all(cellfun(@(q) size(q, 2), pts) == 0)
                return
            end
            startPlot();
        end
        if ~isgraphics(ax)
            return
        end
        for k = 1:numel(pts)
            if k > numel(lines)
                lines(k) = line(ax, NaN, NaN);
            end
            set(lines(k), XData = pts{k}(xrow, :), ...
                YData = max(pts{k}(yrow, :), [], 1));
        end
        drawnow limitrate
    end
end

function warnAutoOptions(m)
% Name the AUTO options of the model, once per model. A warning that is
% turned off does not use up the notice.
names = string(fieldnames(m.Options)).';
names = names(ismember(lower(names), ...
    ["parmin" "parmax" "nmax" "ds" "dsmin" "dsmax"]));
id = "phasecont:continuation:ignoredOption";
if isempty(names)
    return
end
s = warning("query", id);
if string(s.state) == "off" || ~m.firstNotice("continuationOptions")
    return
end
warning(id, "The model sets @ %s. continuation does not read them: give MaxSteps " ...
    + "for nmax, Bounds for parmin and parmax, and H0, Hmin and Hmax for ds, " ...
    + "dsmin and dsmax. This warning comes once per model.", ...
    strjoin(names, ", "));
end

function [detectBpc, direction] = delayCycleSwitch(options, meshAdapt)
% The Detect, Switch and SwitchDirection options of a delay "LC" run. Detect
% takes "BPC" only and is off by default. A switch names a BPC, so it needs
% Detect = "BPC", and it needs a direction, 1 or -1, which has no default
% because the two directions follow two different branches. The engine takes
% no adapted mesh for a switch.
detectBpc = false;
if ~isa(options.Detect, "missing")
    detect = upper(string(options.Detect));
    if ~all(detect == "BPC")
        error("phasecont:model:badOption", ...
            "Detect for Type = ""LC"" of a delay model takes ""BPC"" only.");
    end
    detectBpc = ~isempty(detect);
end
direction = [];
hasSwitch = ~isempty(options.Switch);
d = options.SwitchDirection;
if ~hasSwitch
    if ~isempty(d)
        error("phasecont:model:badOption", ...
            "SwitchDirection needs the Switch option.");
    end
    return
end
if isempty(d)
    error("phasecont:model:badOption", ...
        "Switch needs SwitchDirection, 1 or -1: the two directions follow two different branches.");
end
if ~(isnumeric(d) && isreal(d) && isscalar(d) && (d == 1 || d == -1))
    error("phasecont:model:badOption", "SwitchDirection must be 1 or -1.");
end
if ~detectBpc
    error("phasecont:model:badOption", ...
        "Switch for a delay ""LC"" run needs Detect = ""BPC"", the label it names.");
end
if ~isempty(meshAdapt) && meshAdapt > 0
    error("phasecont:model:badOption", ...
        "Switch takes no MeshAdapt above 0 for a delay ""LC"" run.");
end
direction = double(d);
end

function roots = delayRoots(value, isDelay, optional)
% The Roots option as a struct with N and ReMin. A delay model needs it, except
% for a Hopf curve where it only switches the Hopf-Hopf label on (N = 0 then
% means not given), and an ODE model must not have it. N is the degree of the pseudospectral
% interpolation that finds the characteristic roots, and the search keeps the
% roots with real part of at least ReMin, which must be negative so that every
% root in the right half plane is in range. Neither has a default.
roots = struct("N", 0, "ReMin", 0);
if isempty(value) && ~isstruct(value)
    if isDelay && ~optional
        error("phasecont:model:badOption", ...
            "A delay model needs the Roots option, for example Roots = struct(N = 30, ReMin = -0.5).");
    end
    return
end
if ~isDelay
    error("phasecont:model:badOption", ...
        "Roots applies to a delay model only.");
end
ok = isstruct(value) && isscalar(value) ...
    && isequal(sort(string(fieldnames(value))), ["N"; "ReMin"]);
if ok
    n = value.N;
    r = value.ReMin;
    ok = isnumeric(n) && isreal(n) && isscalar(n) && isfinite(n) ...
        && n >= 1 && n == round(n) ...
        && isnumeric(r) && isreal(r) && isscalar(r) && isfinite(r) && r < 0;
end
if ~ok
    error("phasecont:model:badOption", ...
        "Roots must be struct(N = n, ReMin = r) with an integer N of at least 1 and a ReMin below 0.");
end
roots = struct("N", double(value.N), "ReMin", double(value.ReMin));
end

function omega = delayHopfOmega(start, omega, kind)
% The frequency of a delay Hopf curve or of the cycles that start at a Hopf
% point. A Point start must carry an H label and supplies it in Data.omega, so
% Omega is then an error; a state vector needs it.
if isa(start, "phasecont.Point")
    if start.Label ~= "H"
        phasecont.internal.displayError("phasecont:model:badStart", ...
            "A delay ""%s"" run starts from an H point, not from ""%s"".", ...
            kind, start.Label);
    end
    if ~isempty(omega)
        error("phasecont:model:badOption", ...
            "Omega is taken from the H point; do not give it with a Point start.");
    end
    if ~(isstruct(start.Data) && isfield(start.Data, "omega") ...
            && isnumeric(start.Data.omega) && isscalar(start.Data.omega))
        error("phasecont:model:badStart", ...
            "The H point has no frequency in Data.omega.");
    end
    omega = double(start.Data.omega);
elseif isempty(omega)
    error("phasecont:model:badOption", ...
        "A state vector start needs the Omega option, the frequency of the Hopf point.");
end
end

function eps0 = delayCycleEps(value)
% The amplitude of the first orbit of a delay cycle run. It has no default.
if isa(value, "missing")
    error("phasecont:model:badOption", ...
        "The Eps option is required for Type = ""LC"" of a delay model.");
end
if ~(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) ...
        && value > 0)
    error("phasecont:model:badOption", ...
        "Eps must be a finite real scalar above 0.");
end
eps0 = double(value);
end

function fl = delayCycleFloquet(value)
% The Floquet option of a delay cycle run: struct(NHist = h, Count = c).
ok = isstruct(value) && isscalar(value) ...
    && isequal(sort(string(fieldnames(value))), ["Count"; "NHist"]);
if ok
    h = value.NHist;
    c = value.Count;
    ok = isnumeric(h) && isreal(h) && isscalar(h) && isfinite(h) ...
        && h >= 1 && h == round(h) ...
        && isnumeric(c) && isreal(c) && isscalar(c) && isfinite(c) ...
        && c >= 1 && c == round(c);
end
if ~ok
    error("phasecont:model:badOption", ...
        "Floquet must be struct(NHist = h, Count = c) with integers h and c of at least 1.");
end
fl = struct("NHist", double(value.NHist), "Count", double(value.Count));
end

function [k, pdStart] = mapIterate(start, k, type)
% The iterate of a map run and whether an EP run starts the period-doubled
% branch at a PD point (SPEC 8y). K is the Iterate option, [] when it is not
% given. A Point carries the iterate of its branch; a state vector has 1.
pdStart = false;
from = 1;
label = "EP";
if isa(start, "phasecont.Point")
    from = start.Iterate;
    label = start.Label;
end
if type == "EP"
    if label == "PD" && (isempty(k) || k == 2*from)
        k = 2*from;
        pdStart = true;
    elseif isempty(k)
        k = from;
    end
elseif label ~= "EP"
    if ~isempty(k) && k ~= from
        phasecont.internal.displayError("phasecont:model:badOption", ...
            "Iterate must be %d, the iterate of the %s point, for Type = ""%s"", got %d.", ...
            from, label, type, k);
    end
    k = from;
elseif isempty(k)
    k = from;
end
end

function [u0, p, special] = startValues(m, start, params)
% Start state, parameters and whether the start is a special point.
n = numel(m.Variables);
np = numel(m.Parameters);
if isa(start, "phasecont.Point")
    if ~isscalar(start)
        startCountError(start);
    end
    if otherModelObject(start.Model, m)
        otherModel("point", otherPoint());
    end
    u0 = start.U;
    p = start.P;
    special = start.Label ~= "EP";
    if numel(u0) ~= n && isstruct(start.Data) && isfield(start.Data, "period")
        cyclePointError(start.Label);
    end
    if numel(u0) ~= n || numel(p) ~= np
        error("phasecont:model:badStart", ...
            "The start point needs %d states and %d parameters.", n, np);
    end
    p = overrideParams(m, p, params);
elseif isnumeric(start) && isreal(start) && isvector(start)
    if numel(start) ~= n
        error("phasecont:model:badStart", ...
            "The start vector needs %d states, got %d.", n, numel(start));
    end
    if ~all(isfinite(start))
        error("phasecont:engine:numeric", "The start vector must be finite.");
    end
    u0 = double(start(:));
    special = false;
    if isempty(params) && ~isstruct(params)
        p = m.ParameterValues;
    else
        p = m.paramVector(params);
    end
else
    how = "";
    if isnumeric(start) && ~isempty(start) && ~isvector(start)
        how = " Write the state as one row or one column with " + n ...
            + " numbers, not as a matrix.";
    end
    error("phasecont:model:badStart", "%s", ...
        "START must be a phasecont.Point or a real state vector." + how);
end
end

function requireParameters(m)
% A model without parameters has nothing that Free could name.
if isempty(m.Parameters)
    error("phasecont:model:unknownParameter", ...
        "The model has no parameters, so there is nothing to follow. " + ...
        "Write the value to vary as a parameter: a line par a=1 in an " + ...
        ".ode file, or Params = struct(a = 1) in Model.fromEquations.");
end
end

function words = withArticle(label)
% "an LPC", "an NS", "a PD": the label with the article as it is read aloud.
words = "a " + label;
if any(extractBefore(label + " ", 2) == ["A" "E" "F" "H" "L" "M" "N" "R" "S"])
    words = "an " + label;
end
end

function text = capitalized(text)
text = upper(extractBefore(text, 2)) + extractAfter(text, 1);
end

function hint = hopfStartHint(start, free)
% What to do when the first cycle at START has a singular matrix.
if isa(start, "phasecont.Point") && isscalar(start) && start.Label == "H"
    hint = "START is a Hopf point, and Free = """ + free(1) + """ may not " + ...
        "move it: take a parameter that does, such as the one of its branch.";
else
    hint = "A cycle run starts from a Hopf point: take START from " + ...
        "br.points(""H"") of a branch in Free = """ + free(1) + """.";
end
end

function cyclePointError(label)
% The error of a point of a cycle branch given where a state is needed.
advice = "Only LPC, PD and NS points of it start a curve, and a PD " + ...
    "point starts a branch of orbits with Type = ""LC"".";
if any(label == ["LPC" "PD" "NS"])
    advice = "Pass Type = """ + label + """ for the curve of these points.";
end
phasecont.internal.displayError("phasecont:model:badStart", ...
    "The start point is %s point of a cycle branch: its U holds a " + ...
    "whole orbit, not a state. %s", withArticle(label), advice);
end

function tf = otherModelObject(a, m)
% True when A, the model of a start point or branch, does not go with M: a
% deleted model, another model text or other parameter names. A model built
% or loaded again from the same text goes with M.
tf = ~isempty(a) && a ~= m && ~(isvalid(a) && a.SourceSha256 == m.SourceSha256 ...
    && isequal(a.Parameters, m.Parameters));
end

function otherModel(what, advice)
% The error of a start WHAT that belongs to another model, with what to
% pass instead.
why = "Its model has another text or other parameter names, or was deleted.";
if what == "trajectory"
    why = "A model that was built or loaded again is a new object, also " ...
        + "from the same text.";
end
phasecont.internal.displayError("phasecont:model:badStart", ...
    "The start %s belongs to a different model. %s Pass %s", ...
    what, why, advice);
end

function advice = otherPoint()
advice = "br.Model of the point's branch (or p.Model) as the model, or " + ...
    "start from the state p.U with Params = p.P.";
end

function startCountError(start)
% The error of a START that holds no Point or more than one.
if isempty(start)
    phasecont.internal.displayError("phasecont:model:badStart", ...
        "START must be one Point, got 0. BR.points(LABEL) is empty when " + ...
        "the branch has no point with that label (labels are case " + ...
        "sensitive, and [BR.Specials.Label] lists those of branch BR), " + ...
        "and phasecont.equilibria gives an empty list when it finds no " + ...
        "equilibrium.");
end
labels = strings(1, 0);
for i = 1:min(numel(start), 8)
    labels(i) = start(i).Label;
end
if numel(start) > 8
    labels(end+1) = "...";
end
phasecont.internal.displayError("phasecont:model:badStart", ...
    "START must be one Point, got %d (%s). Pick one of them, for example PTS(1).", ...
    numel(start), join(labels, ", "));
end

function [u0, p, from, mesh, detected] = cycleStart(m, start, options, grid)
% Start values of an LC run. A point of a cycle branch (its Data has the
% period) must be a PD point. A Trajectory or a struct with fields t, x and
% p is an orbit (orbitStart). Anything else goes to startValues and is
% taken as a Hopf point, which the engine checks. DETECTED is empty unless
% the period was found from the orbit.
params = options.Params;
mesh = [];
detected = [];
isOrbit = isa(start, "phasecont.Trajectory") || (isstruct(start) ...
    && isscalar(start) && all(isfield(start, ["t" "x" "p"])));
if ~isOrbit && ~isempty(options.Period)
    error("phasecont:model:badOption", ...
        "Period applies to Type = ""LC"" from a Trajectory or a struct only.");
end
if isOrbit
    [u0, p, detected] = orbitStart(m, start, options, grid);
    from = "orbit";
    return
end
if isa(start, "phasecont.Point") && isscalar(start) && isstruct(start.Data) ...
        && isfield(start.Data, "period")
    if start.Label ~= "PD"
        phasecont.internal.displayError("phasecont:model:badStart", ...
            "An LC run starts from a Hopf point or a PD point, not from ""%s"".", ...
            start.Label);
    end
    if otherModelObject(start.Model, m)
        otherModel("point", otherPoint());
    end
    if numel(start.P) ~= numel(m.Parameters)
        error("phasecont:model:badStart", ...
            "The start point needs %d parameters.", numel(m.Parameters));
    end
    u0 = [start.U(:); start.Data.period];
    p = overrideParams(m, start.P, params);
    mesh = double(start.Data.mesh(:)).';
    from = "pd";
else
    [u0, p] = startValues(m, start, params);
    from = "hopf";
end
end

function [u0, p, mesh, grid] = curveCycleStart(m, start, params, type)
% Start values of an LPC, PD or NS curve: a special point with the label
% TYPE on an LC branch, whose Data holds the period, the mesh, NTST and NCOL.
if isa(start, "phasecont.Point") && ~isscalar(start)
    startCountError(start);
end
if ~(isa(start, "phasecont.Point") && isscalar(start) && isstruct(start.Data) ...
        && all(isfield(start.Data, ["period" "mesh" "ntst" "ncol"])) ...
        && start.Label == type)
    given = "";
    if isa(start, "phasecont.Point") && start.Label ~= type
        given = ", not from " + withArticle(start.Label) + " point";
    end
    phasecont.internal.displayError("phasecont:model:badStart", ...
        "%s curve starts from %s point of an LC branch%s.", ...
        capitalized(withArticle(type)), withArticle(type), given);
end
if otherModelObject(start.Model, m)
    otherModel("point", otherPoint());
end
if numel(start.P) ~= numel(m.Parameters)
    error("phasecont:model:badStart", ...
        "The start point needs %d parameters.", numel(m.Parameters));
end
u0 = [start.U(:); start.Data.period];
p = overrideParams(m, start.P, params);
mesh = double(start.Data.mesh(:)).';
grid = double([start.Data.ntst start.Data.ncol]);
end

function [u0, p, from, mesh, grid] = homStart(m, start, options)
% Start values of a HOM curve: point Index of an LC branch ("cycle"), or a
% struct with an orbit t, x and parameters p ("orbit").
n = numel(m.Variables);
if isa(start, "phasecont.Branch")
    if ~isscalar(start) || start.Type ~= "LC"
        error("phasecont:model:badStart", ...
            "A HOM curve starts from one LC Branch or from a struct with fields t, x and p.");
    end
    if otherModelObject(start.Model, m)
        otherModel("branch", "br.Model of the branch as the model.");
    end
    i = options.Index;
    npts = numel(start.Period);
    if isempty(i)
        error("phasecont:model:badOption", ...
            "The Index option is required for Type = ""HOM"" from an LC branch.");
    end
    if ~(isnumeric(i) && isscalar(i) && isreal(i) && i == round(i) ...
            && i >= 1 && i <= npts)
        error("phasecont:model:badOption", ...
            "Index must be an integer from 1 to %d.", npts);
    end
    if numel(start.P) ~= numel(m.Parameters)
        error("phasecont:model:badStart", ...
            "The start branch needs %d parameters.", numel(m.Parameters));
    end
    u0 = [start.U(i, :).'; start.Period(i)];
    p = start.P;
    p(start.FreeIndex) = start.Alpha(i);
    p = overrideParams(m, p, options.Params);
    mesh = start.Mesh(i, :);
    grid = [start.NTST start.NCOL];
    if ~isempty(options.NTST)
        grid(1) = countOption(options.NTST, "NTST", "HOM");
    end
    if ~isempty(options.NCOL)
        grid(2) = countOption(options.NCOL, "NCOL", "HOM");
    end
    from = "cycle";
elseif isstruct(start) && isscalar(start) && all(isfield(start, ["t" "x" "p"]))
    if ~isempty(options.Index)
        error("phasecont:model:badOption", ...
            "Index applies to a HOM curve that starts from an LC branch.");
    end
    t = start.t;
    x = start.x;
    if ~(isnumeric(t) && isreal(t) && isvector(t) && numel(t) >= 2 ...
            && all(isfinite(t)) && all(diff(t(:)) > 0))
        error("phasecont:model:badStart", ...
            "The field t must hold at least two finite, increasing times.");
    end
    t = double(t(:));
    if ~(isnumeric(x) && isreal(x) && isequal(size(x), [numel(t) n]) ...
            && all(isfinite(x), "all"))
        error("phasecont:model:badStart", ...
            "The field x must be %d-by-%d, one row of finite states per time.", ...
            numel(t), n);
    end
    if isempty(start.p) && ~isstruct(start.p)
        error("phasecont:model:badStart", "The field p must hold the parameters.");
    end
    p = overrideParams(m, m.paramVector(start.p), options.Params);
    grid = [countOption(options.NTST, "NTST", "HOM from a struct"), ...
        countOption(options.NCOL, "NCOL", "HOM from a struct")];
    period = t(end) - t(1);
    u0 = [resampleOrbit(t, x, 1, t(1), period, grid); period];
    mesh = [];
    from = "orbit";
else
    error("phasecont:model:badStart", ...
        "A HOM curve starts from one LC Branch or from a struct with fields t, x and p.");
end
end

function [u0, p, detected] = orbitStart(m, start, options, grid)
% Start values of an LC run from a simulated orbit: a Trajectory, or a
% struct with fields t, x and p. The start is the last period of the orbit
% on a uniform mesh, followed by the period. The period is options.Period
% or, when that is empty, the time since the latest close return of the
% orbit to its last point (lastReturn). DETECTED is the struct of
% lastReturn, and is empty with Period.
n = numel(m.Variables);
if isa(start, "phasecont.Trajectory")
    if ~isscalar(start)
        error("phasecont:model:badStart", "An LC run starts from one Trajectory.");
    end
    if ~isempty(start.Model) && start.Model ~= m
        otherModel("trajectory", "tr.Model of the trajectory as the model.");
    end
    if start.Map
        error("phasecont:model:badStart", ...
            "An LC run does not start from the iterates of a map.");
    end
    t = start.T;
    x = start.X;
    p0 = start.P;
    if numel(p0) ~= numel(m.Parameters)
        error("phasecont:model:badStart", ...
            "The start trajectory needs %d parameters.", numel(m.Parameters));
    end
    if ~isempty(start.Thin)
        [t, x] = unthinnedOrbit(m, start);
    end
else
    t = start.t;
    x = start.x;
    p0 = [];
end
if ~(isnumeric(t) && isreal(t) && isvector(t) && numel(t) >= 2 ...
        && all(isfinite(t)) && all(diff(t(:)) > 0))
    error("phasecont:model:badStart", ...
        "The orbit needs at least two finite, increasing times.");
end
t = double(t(:));
k = numel(t);
if ~(isnumeric(x) && isreal(x) && isequal(size(x), [k n]) ...
        && all(isfinite(x), "all"))
    error("phasecont:model:badStart", ...
        "The orbit states must be %d-by-%d, one row of finite states per time.", ...
        k, n);
end
if ~isa(x, "double")
    x = double(x);
end
if isempty(p0)
    if isempty(start.p) && ~isstruct(start.p)
        error("phasecont:model:badStart", "The field p must hold the parameters.");
    end
    p0 = m.paramVector(start.p);
end
if ~m.Autonomous
    error("phasecont:model:badStart", ...
        "An LC run from an orbit needs a model that does not use t.");
end
period = options.Period;
detected = [];
if isempty(period)
    [i, tc, detected] = lastReturn(m, t, x, p0);
    period = detected.Period;
    D = detected.Size;
    detected.AtRest = atRest(t, x, period, D);
    if ~isempty(detected.Shorter)
        % A later return was rejected as too far, so the detected T may be
        % a multiple of the period. One orbit cannot tell which, so the run
        % stops and names both candidates (owner decision 2026-11-19).
        error("phasecont:model:badStart", "The period of the orbit is " + ...
            "not clear. It came back to within %.3g (%.2g of its size) " + ...
            "of its last point after T = %.6g, and to within %.3g (%.2g " + ...
            "of its size) after T = %.6g, which is too far to be taken " + ...
            "as a return. The orbit may not have settled, or its cycle " + ...
            "may go round more than once. Pass Period = %.6g or " + ...
            "Period = %.6g.", detected.Distance, detected.Distance/D, ...
            period, detected.Shorter.Distance, detected.Shorter.Distance/D, ...
            detected.Shorter.Period, detected.Shorter.Period, period);
    end
    msg = sprintf("The LC start uses the detected period T = %.6g: the " + ...
        "orbit came back to within %.3g (%.2g of its size) of its last " + ...
        "point at t = %.6g.", period, detected.Distance, ...
        detected.Distance/D, tc);
    if ~isempty(detected.Closest)
        msg = msg + sprintf(" The closest return was at T = %.6g, " + ...
            "%.3g (%.2g of its size) away.", detected.Closest.Period, ...
            detected.Closest.Distance, detected.Closest.Distance/D);
    end
    warning("phasecont:continuation:detectedPeriod", "%s Pass Period " + ...
        "to set the period.", msg);
else
    if ~(isnumeric(period) && isreal(period) && isscalar(period) ...
            && isfinite(period) && period > 0 && period <= t(k) - t(1))
        error("phasecont:model:badOption", ...
            "Period must be a real scalar above 0 and at most %.6g, the " + ...
            "length of the orbit.", t(k) - t(1));
    end
    period = double(period);
    % Rounding can put t(k) - period a few ulps below t(1) when Period is
    % the whole orbit, so tc stops at the first time.
    tc = max(t(k) - period, t(1));
    i = min(k - 1, max(1, find(t <= tc, 1, "last")));
end
u0 = [resampleOrbit(t, x, i, tc, period, grid); period];
p = overrideParams(m, p0, options.Params);
end

function [t, x] = unthinnedOrbit(m, tr)
% The rows of a thinned Trajectory as the run gave them before thinning
% (SPEC section 8af-2, F-1). The stored problem is run again without its
% thin entry, which gives the full rows bit for bit, through the same poll
% loop and Ctrl+C path as simulate.
rec = tr.Record;
key = phasecont.internal.thinKey(tr.Thin);
if isempty(rec) || count(rec.Problem, key) ~= 1
    error("phasecont:model:badStart", "The start trajectory was " + ...
        "thinned (Thin = %.6g) and has no record of its run, so its " + ...
        "full rows cannot be computed again. Run simulate without Thin " + ...
        "and start from that Trajectory.", tr.Thin);
end
% The record can come from a MAT file, so its text is checked before the
% engine gets it: the engine's refusal of a key quotes that key, and the
% message here quotes nothing of the record.
if ~phasecont.internal.plainProblem(rec.Problem)
    error("phasecont:model:badStart", "The start trajectory was " + ...
        "thinned (Thin = %.6g) and the record of its run holds characters " + ...
        "that simulate never writes, so its full rows cannot be computed " + ...
        "again. Run simulate without Thin and start from that Trajectory.", ...
        tr.Thin);
end
warning("phasecont:continuation:thinRerun", "The start trajectory was " + ...
    "thinned (Thin = %.6g). The LC start runs the integration again " + ...
    "without Thin to get every row.", tr.Thin);
% A problem of 1.0.0 has the thin entry alone; one of 1.0.1 has the thin_rule
% entry after it, and both go.
problem = replace(rec.Problem, key, "");
problem = regexprep(problem, ",""thin_rule"":\d+", "");
out = phasecont.internal.runLoop(m, problem, rec.U0, rec.P);
rows = out.Points{1};
n = numel(m.Variables);
t = rows(1, :).';
x = rows(2:n+1, :).';
end

function tf = atRest(t, x, period, D)
% True when the orbit over its last PERIOD hardly moves: it has come to rest
% at an equilibrium and holds no cycle. D is the size of the orbit. Either
% the last period spans almost nothing, or it spans little and half as much
% as the period before it or less (a damped spiral). Used for a message only.
tf = false;
last = x(t >= t(end) - period, :);
if size(last, 1) < 3
    return
end
span = norm(max(last, [], 1) - min(last, [], 1));
tf = span <= 1e-6*D;
if ~tf && span <= 1e-2*D
    before = x(t >= t(end) - 2*period & t < t(end) - period, :);
    tf = size(before, 1) >= 3 ...
        && norm(max(before, [], 1) - min(before, [], 1)) >= 2*span;
end
end

function [ic, tc, r] = lastReturn(m, t, x, p)
% The latest close return of the orbit (t, x) to its last point xe. A
% crossing is an interval [t(i), t(i+1)], i+1 < k, where g = (x - xe)*fe
% goes from below 0 to at least 0, with fe = f(xe): the orbit passes the
% plane through xe normal to fe in the direction it has at the end. The
% crossing times come from bisection on the pchip interpolant. Of the
% crossings within max(2*dmin, 1e-3*D) of xe, where dmin is the closest
% and D the largest distance of a row from xe, the latest is taken, so a
% settled orbit gives one period and not a multiple of it. R has the
% fields Period, Time, Distance and Size (D) of the pick, Shorter, the
% latest crossing after the pick (a shorter period that was rejected), and
% Closest, the crossing at dmin when it is not the pick, as structs with
% Period and Distance, or [] when there is none. Floor is true when only
% 1e-3*D, not 2*dmin, admitted the pick.
k = numel(t);
xe = x(k, :);
fe = m.rhs(xe.', p).';
if ~all(isfinite(fe)) || ~any(fe)
    error("phasecont:model:badStart", ...
        "f is zero or not finite at the last point of the orbit, so it " + ...
        "does not end on a cycle. Pass Period or simulate from another state.");
end
% Blocks of rows keep the temporaries small for a long orbit.
block = 16384;
g = zeros(k, 1);
D = 0;
for a = 1:block:k
    b = min(k, a + block - 1);
    dx = x(a:b, :) - xe;
    g(a:b) = dx*fe.';
    D = max(D, sqrt(max(sum(dx.^2, 2))));
end
cand = find(g(1:k-2) < 0 & g(2:k-1) >= 0);
if isempty(cand)
    error("phasecont:model:badStart", ...
        "The orbit never comes back to the plane through its last point. " + ...
        "Simulate longer, or pass Period.");
end
nc = numel(cand);
tcs = zeros(nc, 1);
ds = zeros(nc, 1);
j = 1;
while j <= nc
    % The crossings whose rows fit in one block share one pchip, built on
    % one row past each end. A pchip slope at an interior node depends only
    % on its two neighbors, so this equals the pchip of the whole orbit.
    last = find(cand <= cand(j) + block, 1, "last");
    sel = j:last;
    a = max(1, cand(j) - 1);
    b = min(k, cand(last) + 2);
    pp = pchip(t(a:b), x(a:b, :).');
    lo = t(cand(sel)).';
    hi = t(cand(sel) + 1).';
    for it = 1:60
        mid = (lo + hi)/2;
        up = fe*(ppval(pp, mid) - xe.') >= 0;
        hi(up) = mid(up);
        lo(~up) = mid(~up);
    end
    tcs(sel) = hi;
    ds(sel) = sqrt(sum((ppval(pp, hi) - xe.').^2, 1));
    j = last + 1;
end
[dmin, imin] = min(ds);
pick = find(ds <= max(2*dmin, 1e-3*D), 1, "last");
ic = cand(pick);
tc = tcs(pick);
r = struct("Period", t(k) - tc, "Time", tc, "Distance", ds(pick), ...
    "Size", D, "Shorter", [], "Closest", [], "Floor", ds(pick) > 2*dmin);
if pick < nc
    r.Shorter = struct("Period", t(k) - tcs(nc), "Distance", ds(nc));
end
if imin ~= pick
    r.Closest = struct("Period", t(k) - tcs(imin), "Distance", dmin);
end
end

function u = resampleOrbit(t, x, i, tc, period, grid)
% The orbit from tc, which lies in [t(i), t(i+1)], to tc + period = t(end)
% at the NTST*NCOL+1 equally spaced base points of a uniform mesh, by pchip,
% point-major. Only the rows from i-1 on are used, which gives the same
% values as the pchip of the whole orbit. The last time is t(end) exactly.
M = grid(1)*grid(2);
a = max(1, i - 1);
q = tc + (0:M).'/M*period;
q(end) = t(end);
q = min(q, t(end));
xs = interp1(t(a:end), x(a:end, :), q, "pchip");
u = reshape(xs.', [], 1);
end

function p = overrideParams(m, p, params)
% P with the entries that PARAMS names replaced, or PARAMS as a whole vector.
if isstruct(params)
    v = m.paramVector(params);
    idx = find(ismember(m.Parameters, string(fieldnames(params))));
    p(idx) = v(idx);
elseif ~isempty(params)
    p = m.paramVector(params);
end
end

function v = countOption(value, name, type)
% A required positive integer option.
if isempty(value)
    error("phasecont:model:badOption", ...
        "The %s option is required for Type = ""%s"".", name, type);
end
if ~(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) ...
        && value >= 1 && value == round(value))
    error("phasecont:model:badOption", "%s must be a positive integer.", name);
end
v = double(value);
end

function s = numberOption(key, value, name, isCount)
% One "key":value entry, or "" when the option is not set.
if nargin < 4
    isCount = false;
end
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
    hint = "";
    if name == "MaxSteps"
        hint = " MaxSteps is the number of steps; Hmax is the longest step.";
    end
    error("phasecont:model:badOption", "%s must be an integer.%s", name, hint);
end
% The engine counts in 64 bits.
if isCount && value >= 2^64
    error("phasecont:model:badOption", "%s must be at most 1.8e19.", name);
end
s = """" + key + """:" + phasecont.internal.num2json(double(value));
end

function s = lyapunovNotice()
s = "Lyapunov is not set, so this Hopf curve has no GH points and the l1 " + ...
    "column of Codim2 is NaN. Pass Lyapunov=true to compute them.";
end

function status = addWarning(status, text)
% Appends TEXT to the warnings of one branch status, which rows2branch reads.
old = strings(0, 1);
if isfield(status, "warnings") && ~isempty(status.warnings)
    old = string(status.warnings);
    old = old(:);
end
status.warnings = [old; text];
end

function refuseOnMap(m, type)
% Sends the problem {"type": TYPE} on the map M to the engine, which refuses
% it with phasecont:engine:unsupportedModel before it reads any other key.
problem = "{""type"":""" + type + """}";
phasecont.internal.runLoop(m, problem, zeros(numel(m.Variables), 1), ...
    m.ParameterValues);
% Not reached while the engine refuses the type.
error("phasecont:model:badOption", ...
    "Type ""%s"" does not apply to a map.", type);
end

function refuseByPlace(m, extra, known)
% The arguments EXTRA that came by their place after the start, or as a
% name that is no option. KNOWN are the option names. Says what to write.
id = "phasecont:model:badOption";
isText = cellfun(@(x) (ischar(x) && isrow(x)) || isstring(x), extra);
if all(isText)
    words = strings(1, 0);
    for k = 1:numel(extra)
        words = [words reshape(string(extra{k}), 1, [])]; %#ok<AGROW>
    end
    if ~isempty(words) && all(ismember(words, m.Parameters))
        if isscalar(words)
            error(id, "continuation takes the free parameter by its name: " ...
                + "write Free=""%s"".", words);
        end
        error(id, "continuation takes the free parameters by their name: " ...
            + "write Free=[%s].", strjoin("""" + words + """", " "));
    end
    if isscalar(words) && any(upper(words) == ["EP" "LP" "H" "LC" "LPC" "PD" "NS" "HOM"])
        error(id, "continuation takes the type by its name: write Type=""%s"".", ...
            upper(words));
    end
end
example = "Free=""a""";
if ~isempty(m.Parameters)
    example = "Free=""" + m.Parameters(1) + """";
end
for k = 1:2:numel(extra)
    if ~isText(k) || ~isscalar(string(extra{k}))
        break
    end
    word = string(extra{k});
    if ~any(startsWith(known, word, IgnoreCase = true))
        error(id, """%s"" is not an option or a parameter. After the start, " ...
            + "continuation takes Name = value pairs, such as %s.", word, example);
    end
    if k == numel(extra)
        error(id, "%s has no value: write %s = value.", word, word);
    end
end
error(id, "After the start, continuation takes Name = value pairs, such as %s.", example);
end
