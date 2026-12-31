classdef RunPanel < handle
    % The Run panel and the bifurcation diagram of phasecont.app.Studio.
    %
    % Studio builds one RunPanel for the plane that is live in its window.
    % Every button maps to one call of the public API: Start calls
    % phasecont.Run.continuation(model, start, Type = ..., Free = ..., ...),
    % a timer polls that run a few times a second and draws the rows that
    % arrived, and the finished phasecont.Branch objects are kept in Branches
    % and drawn with their special points. The panel holds no numerics.
    %
    % Run panel (the Run tab)
    %   Seed        the point the run starts from: a row of the Points list
    %               (the panel follows the pick), "Use pick" for the pick or
    %               the last equilibrium found by a click, or a labeled point
    %               or a point of a cycle branch of the diagram
    %   State       a start state typed as numbers, [x y] or x y. When it is
    %               not empty the run starts from it (with the parameter
    %               values of the plane as Params) and not from the seed.
    %               Picking a seed empties it. A delay model has no Points
    %               list: its State shows the initial values while no seed
    %               is picked, and they can be edited
    %   Type        the kind of run, from the model: EP (branch of
    %               equilibria, or fixed points of a map), LC (cycles from an
    %               H point), LP, H (curves of fold and Hopf points), LPC, PD,
    %               NS (curves of cycles, or of fixed points of a map for LP,
    %               PD and NS) and HOM (curve of homoclinic orbits from a
    %               point of a cycle branch). A map offers EP, LP, PD, NS and
    %               a delay model EP, H and LC. Clicking a labeled point of
    %               the diagram offers the types that start there
    %   Free, Free 2  the free parameter, and for the curve types (LP, H,
    %               LPC, PD, NS, HOM) the second one. Free 2 has no default
    %   Dir         the first direction (+1 or -1)
    %   From, To    bounds of the parameter, both or neither. On a curve they
    %               bound the second parameter
    %   Steps       MaxSteps; empty keeps the engine default
    %   NTST, NCOL  the mesh of an LC run (40 and 4 are the values the panel
    %               starts with; the engine has no default). LPC, PD, NS and
    %               HOM take the mesh of their start unless More names NTST
    %               and NCOL
    %   Switch      Switch of the run, like BP1 (a map: PD1). A click on a BP
    %               or BPC label fills it and repeats the run of that branch
    %               with the switch (see below). SwitchDirection, which a
    %               cycle switch needs and has no default, goes in More
    %   Index       the point of the cycle branch a HOM run starts from; a
    %               click on a point of a cycle branch fills it
    %   Roots N, ReMin   Roots = struct(N, ReMin) of a delay model (EP, and H
    %               when both are given); neither has a default
    %   More        further options as Name = value pairs separated by
    %               commas, for example Hmax = 0.5, MaxNewton = 15,
    %               Detect = [LP BP], Omega = 1.54, Eps = 0.05,
    %               Lyapunov = true; numbers, [a b] vectors, true, false
    %               and words are understood
    %   Start, Cancel   one run goes at a time. While it goes the other
    %               controls of the window are disabled (Studio.Busy) and
    %               Cancel keeps the points computed so far as a branch with
    %               Stop = "Cancelled"
    %   Warnings    the warnings of the branches of the diagram, one line for
    %               the warnings that differ only in a point or a value; the
    %               button shows the full list
    %
    % Diagram (the panel above the Run tab)
    %   The branch is drawn while the run goes (a line, updated about ten
    %   times a second, with at most LiveCap points; the Branch keeps every
    %   point) and then as the stability runs of Branch.plot: solid where
    %   stable, dashed where not (the located special point ends the solid
    %   part), dotted for the cycles of a delay model, whose stability is not
    %   computed, and a ring and the label (LP, BP, H, LPC, ...) at every
    %   special point. A key under the axes names the line styles. Both
    %   halves of one press of Diagram have one color, and a branch of fixed
    %   points of F^K draws all K points. The y axis is a variable or "norm" (for a
    %   cycle, the maximum and the minimum over the orbit). The view box
    %   next to it switches between the branches of one parameter and the
    %   parameter plane of a pair of free parameters, where the curves LP,
    %   H, LPC, PD, NS and HOM are drawn with the codim-2 labels the engine
    %   reports (BT, CP, ZH, GH, HH, LPPD, R1 to R4, and so on) and the
    %   special points of the other branches appear as marks. A run that
    %   ends shows its own view.
    %   Only a plain left click picks, and a click on a label is a click on
    %   its point. The wheel zooms the diagram about the pointer while the 2D
    %   plot shows beside it and in the narrow layout (not in the wide layout
    %   with the Time or 3D tab). A drag with the right or middle button
    %   moves the diagram, and a double click shows all of it.
    %   After a run with From and To empty that goes past the range of the
    %   slider of its parameter, the diagram shows that range and the status
    %   says so.
    %   Clicking a point sets every parameter in the plane to its values at
    %   that point (the free ones and the others of the branch; the status
    %   names the others that changed), sets the slice to its state, marks
    %   the state in the plane (a cycle is drawn) and computes the runs and
    %   points of the plane again. Clicking a labeled point
    %   also makes it the seed of the next run, says in words what it is and
    %   offers the types that start there (LP: LP; H: LC and H;
    %   LPC: LPC; PD: PD and LC; NS: NS; a map PD: PD and EP; where two points
    %   lie at one place, a second click takes the other). A BP or a BPC
    %   is not a start: the run that made the branch is loaded and repeated
    %   with the Switch. On the switched branch of such a run the new run
    %   starts at a point of that branch before the BP instead, goes towards
    %   it and switches there; a run that switches elsewhere is not kept and
    %   the status says so. A BP of a delay model offers no switch. A point
    %   of a cycle branch offers HOM.
    %   The codim-2 labels of a curve start nothing.
    %   A dotted line marks the present value of the parameter on the x axis,
    %   a marker the present values of both parameters in a parameter plane
    %   (Tag pc-diagram-now). The button Diagram of a slider row under the
    %   plane runs both directions of an equilibrium branch here, from the
    %   equilibrium picked in the Points list. With none picked it follows
    %   all of the window's equilibria and then the branches from the branch
    %   points that it finds, at most 20 of each; two states count as the
    %   same within 1e-6 relative, and the status says what was followed and
    %   what was left out. Cancel stops the whole press. Each run takes at
    %   most 5000 steps when Steps is empty; a second press for the same
    %   parameter replaces the branches of the last one when nothing was
    %   started from them and none is in a saved session. The button takes
    %   the options of More that a run of equilibria takes (Hmax, H0 and so
    %   on) and the status line names them; From, To and Steps of their own
    %   boxes win, and the options of other run types are left out. The
    %   button Clear asks when a branch is not saved; clearDiagram does not
    %   ask. Delete branch in the Run tab removes the branch of the last
    %   click; it is greyed until a branch is clicked.
    %
    %   The box Marks in the Run tab takes parameter values; each branch gets a
    %   diamond where it passes them, and a click on one moves the plane there.
    %   With a branch of cycles the y axis also offers its period and
    %   frequency.
    %
    % The seed and a change of the parameters
    %   When a parameter of the plane changes (table, box, slider, case,
    %   Reset, setParameter), a seed that is an equilibrium (label EP) is
    %   solved again at the new values, and cleared when Newton's method
    %   finds none. A labeled point of the diagram, a switch run and a HOM
    %   start are cleared. The status says what was done. A diagram click
    %   that starts no run leaves the seed as it is.
    %
    % Methods (what a click does)
    %   setSeed, useSelection, setState, setType, setFree, setFree2,
    %   setDirection, setBounds, setSteps, setMesh, setSwitch, setIndex,
    %   setRoots, setMore, setYAxis, setView, start, cancel, waitRun,
    %   clickDiagram, pickPoint, pickSpecial, clearDiagram, options, views
    %
    % Properties (read only)
    %   Seed, Type, Free, Free2, Busy, Branches, BranchCalls, LastCall,
    %   Progress, YAxis, View, Offered
    %
    % Errors: phasecont:app:busy (Start while a run goes),
    % phasecont:app:noSeed, phasecont:app:badSeed, phasecont:app:badOption
    % (a field that does not parse or a missing second parameter), and the
    % identifiers of phasecont.Run.continuation for the options it refuses.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    % The window is of its session: it is not saved with the object.
    properties (SetAccess = private, Transient)
        Studio
    end

    properties (Access = private, Transient)
        % What drawAll drew the branches from, for redrawSeed; [] while it
        % draws.
        DrawnAs = []
        % The view, the parameter and the y axis that drawAll drew last: a run of
        % a press of Diagram only adds to a drawing of the same ones.
        DrawnFor = strings(1, 0)
    end

    properties (SetAccess = private)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        % The point the next run starts from, or empty.
        Seed {mustBeA(Seed, "phasecont.Point"), mustBeScalarOrEmpty} = phasecont.Point.empty
        Type (1,1) string = "EP"
        Free (1,1) string = ""
        % The second free parameter of a curve type, "" for none.
        Free2 (1,1) string = ""
        % True while a run goes.
        Busy (1,1) logical = false
        % The finished branches, in the order they ended (a cancelled run
        % keeps its points).
        Branches (1,:) cell = cell(1, 0)
        % The Run.continuation call of each branch, {m, start, Name, Value,
        % ...}, in the order of Branches (a switched pair shares one call).
        BranchCalls (1,:) cell = cell(1, 0)
        % The run each branch came from (a number, 0 for a branch loaded from a
        % session file), in the order of Branches. A switched pair has one.
        BranchRuns (1,:) double = zeros(1, 0)
        % The branch the diagram picked last, or 0.
        PickedBranch (1,1) double = 0
        % The arguments of the last Run.continuation call, {m, seed, Name,
        % Value, ...}. phasecont.continuation(LastCall{:}) gives the same
        % branch bit for bit.
        LastCall (1,:) cell = cell(1, 0)
        % Points copied from the run that goes, or from the last run.
        Progress (1,1) double = 0
        % The y axis of the diagram: a variable name or "norm".
        YAxis (1,1) string = ""
        % The diagram view: "branches" (the parameter of the last
        % EP or LC run against a variable) or "p|q", the parameter plane of
        % the curves with the free parameters p and q.
        View (1,1) string = "branches"
        % The types the Type box offers (all of the model's, or those that
        % start at the labeled point that was clicked).
        Offered (1,:) string = string.empty(1, 0)
    end

    properties (SetAccess = private, Hidden)
        % Live drawing of the run that goes or went last: how many times
        % its rows were drawn, and the most points one live line held. A
        % run can end within one tick of the timer, and that tick draws
        % the rows and then removes the live lines, so tests read these
        % counts instead of looking for a live line.
        LiveDraws (1,1) double = 0
        LiveMost (1,1) double = 0
        % The rows of the run that each live drawing put together.
        LiveRows (1,:) double = double.empty(1, 0)
        % Timing of the timer ticks of the run that goes or went last: how
        % many ran, the longest in seconds, and the duration of each. A
        % tick that holds MATLAB for long delays a click on Cancel, so a
        % test reads the longest one.
        TickCount (1,1) double = 0
        TickMost (1,1) double = 0
        TickLog (1,:) double = double.empty(1, 0)
        % The session file the loaded branches came from, or "".
        SourceFile (1,1) string = ""
        % The branches of that file as they were loaded, for Copy as script.
        LoadedList (1,:) cell = cell(1, 0)
        % The parameter values of the box Marks, what they mark on each
        % branch (cached), and the marks drawn now.
        Marks (1,:) double = zeros(1, 0)
        MarkCache (1,:) cell = cell(1, 0)
        Marked (1,:) cell = cell(1, 0)
        % How often the other points of a branch of F^K were computed.
        ImagesComputed (1,1) double = 0
    end

    properties (Access = private, Transient)
        Ui (1,1) struct = struct()
        Current = []
        Timer = []
        InTick (1,1) logical = false
        % The parameter the diagram shows, and the branches drawn on it.
        DiagramFree (1,1) string = ""
        Drawn struct = struct("Index", {}, "X", {}, "Y", {}, "Lo", {}, ...
            "SX", {}, "SY", {}, "SK", {})
        % The other points of the cycles of each drawn branch of F^K, a
        % struct with Branch and Points (of phasecont.internal.mapImages).
        Images struct = struct("Branch", {}, "Points", {})
        % [x y] of the diagram point that is the seed, or empty.
        SeedAt (1,:) double = double.empty(1, 0)
        % The free parameter of the branch that SeedAt belongs to, or "".
        SeedAtFree (1,1) string = ""
        % The y axis that the ring of a diagram point was set on.
        SeedAtAxis (1,1) string = ""
        % All parameter values of the seed point, for the parameter plane view.
        SeedP (1,:) double = double.empty(1, 0)
        Live = gobjects(0, 1)
        % The text that goes with the seed in the Run tab.
        Origin (1,1) string = ""
        % A run of a cycle branch is the start of a HOM run: the index of
        % the branch in Branches and of the point in it, or 0.
        SeedBranch (1,1) double = 0
        SeedIndex (1,1) double = 0
        % The run to repeat with a Switch, a struct with Call (the cell of a
        % branch of BranchCalls), Switch and Branch, or [].
        Pending = []
        % The View and DiagramFree from before the curve run that goes, or
        % [] for another run.
        Before = []
        % The branch point that the run that goes has to switch at, when it
        % does not start where the run of the clicked branch did (see
        % switchCall), or [].
        Reach = []
        % The parameter values of the plane when the seed was last set or
        % looked at: a change from these is what clears or solves it.
        SeedParams (:,1) double = zeros(0, 1)
        % Bits StaleBit (a step of a slider drag moved the parameters and
        % the seed waits), PickBit (a diagram click moves the plane),
        % UnsavedBit (the diagram has a branch that is in no session file),
        % ShowAllBit and FramedBit (the view of the diagram).
        Flags (1,1) uint8 = 0
        % What Start said it took by itself, in front of the status of its
        % run.
        Took (1,1) string = ""
        % The direction of the run that follows the one that goes (follow),
        % or empty, and the summary of the run before it.
        Queue = []
        Earlier (1,1) string = ""
        RunCount (1,1) double = 0
        % The limits [XLim YLim] that the last drawing set, so that a zoom or
        % pan of the user can be told from them.
        Padded = []
        % The last press of the button Diagram: its parameter, the run
        % numbers of its branches, and whether a run was started from one.
        LastPress (1,1) struct = struct("Free", "", "Runs", zeros(1, 0), "Used", false)
        % The press of the button Diagram that goes: its parameter, the run
        % numbers it made, those of the last press that its branches
        % replace, whether it took DiagramSteps, and what it takes of More;
        % or [].
        Pressing = []
        % The options of More of that press, while start reads them.
        RowMore (1,:) cell = cell(1, 0)
        % The run number of the diagram branch the seed was picked from, or 0.
        SeedRun (1,1) double = 0
        % Why Start refuses after a pick that no run starts from, or "": a
        % curve point of a model with one parameter.
        Refused (1,1) string = ""
        % The run of the plane that a cycle run starts from (From run), or [].
        FromRun = []
        % The call {m, start, Name, Value, ...} that the next start takes in
        % place of the controls: a run of a press of Diagram, or [].
        Prepared = []
        % A left button press on the diagram, the data point and the pointer
        % position in pixels, or [].
        Click = []
        % The special point picked last, as [branch, point], or [] after a
        % plain point and after a change of the branches: the next click at
        % its place takes the other point there. AlsoHere is the label of the
        % point that the next click takes.
        LastPick (1,:) double = double.empty(1, 0)
        AlsoHere (1,1) string = ""
        % The window that lists the warnings of the branches, or empty.
        WarningFigure = []
    end

    properties (Hidden)
        % Seconds before the first step of the timer of a run. A test that
        % makes the steps itself sets it to a long time.
        FirstTick (1,1) double = 0
    end

    properties (Constant, Hidden)
        Ticks = 0.1
        % Most points a live line holds. A longer run is drawn with every
        % k-th point (and the last); the Branch keeps every point.
        LiveCap = 4000
        % Most seconds one tick spends copying rows from the engine.
        % A fast run makes hundreds of thousands of points a second; a tick
        % that copied all of them (and joined them with the earlier ones)
        % would hold MATLAB for seconds. A run that is ahead of the copy is caught
        % up in the next ticks; the Branch keeps every point.
        PullBudget = 0.04
        SpecialPixels = 16
        NearPixels = 80
        StaleBit = uint8(1)
        PickBit = uint8(2)
        UnsavedBit = uint8(4)
        % A double click asked for the whole diagram.
        ShowAllBit = uint8(8)
        % The diagram shows the range of the slider, and the branch goes on.
        FramedBit = uint8(16)
        % A pick has moved the plane and its runs are not computed yet.
        OwedBit = uint8(32)
        % Branches that a run of a press of Diagram added are drawn, and their
        % labels have no places yet: the redraw at the end of the press does that.
        PartBit = uint8(64)
        % MaxSteps of a run of the button Diagram while Steps is empty
        % (owner, 2026-12-23).
        DiagramSteps = 5000
        % Most equilibria, and most branch points, that one press of Diagram
        % follows (owner, 2026-12-26).
        DiagramStarts = 20
        DiagramBranchPoints = 20
        % Two points of branches are the same when they differ by no more
        % than this, relative to their size or their axis (owner, 2026-12-26).
        SameBranch = 1e-6
        % The largest step of continuation when More names no Hmax.
        DefaultHmax = 0.1
        % A run whose last steps move the parameter at less than this part
        % of the rate of the run as a whole has stalled, and a larger step
        % is no help to it.
        StallRatio = 0.5
        % The first step of a run without H0 (phasecont.continuation).
        FirstStep = 0.01
        % A branch runs off to a finite value of the parameter when its slope
        % da/ds falls faster than 1/s^PoleExponent, with s the distance of the
        % state from the start: 1/k gives 2, a^3 gives 2/3 and exp(a) gives 1.
        PoleExponent = 1.1
    end

    methods
        function obj = RunPanel(studio)
            arguments
                studio (1,1) phasecont.app.Studio
            end
            obj.Mark = phasecont.internal.sessionMark();
            obj.Studio = studio;
            obj.Model = studio.Model;
            m = obj.Model;
            if ~isempty(m.Parameters)
                obj.Free = m.Parameters(1);
            end
            obj.YAxis = m.Variables(1);
            host = studio.runHost();
            obj.buildRunTab(host.Tab);
            obj.buildDiagram(host);
            obj.refreshViews();
            obj.refreshControls();
            obj.fillState();
            obj.showSeed();
        end

        % ---- the seed ----

        function setSeed(obj, pt)
            % setSeed(obj, PT) makes the phasecont.Point PT the seed of the
            % next run.
            arguments
                obj (1,1) phasecont.app.RunPanel
                pt (1,1) phasecont.Point
            end
            obj.clearStart();
            obj.Seed = pt;
            obj.noteParams();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.Origin = "";
            obj.offerTypes(phasecont.app.RunPanel.typesFor(obj.Model, "", pt.Label));
            obj.showSeed();
            obj.redrawSeed();
        end

        function setState(obj, x)
            % setState(obj, X) starts the next run from the state X (a
            % vector with one value per variable, or text such as "0 0" or
            % "[0.001, 0.001]") with the parameter values of the plane; []
            % or "" takes the state back. It empties the seed.
            obj.requireIdle();
            if isstring(x) || ischar(x)
                text = char(string(x));
            else
                text = strjoin(arrayfun(@phasecont.app.RunPanel.numText, x(:).', UniformOutput = false), ' ');
            end
            obj.Ui.State.Value = strtrim(text);
            obj.stateEdited();
        end

        function pt = useSelection(obj)
            % PT = useSelection(obj) takes the equilibrium picked in the
            % Points list as the seed, or else the last equilibrium that a
            % click in the plane found. phasecont:app:noSeed when there is
            % none.
            arguments
                obj (1,1) phasecont.app.RunPanel
            end
            pt = phasecont.Point.empty;
            plane = obj.Studio.Plane;
            if ~isempty(plane) && isvalid(plane)
                pt = plane.SelectedPoint;
                if isempty(pt)
                    for k = numel(plane.Items):-1:1
                        it = plane.Items{k};
                        if isa(it, "phasecont.Point") && it.Label == "EP"
                            pt = it;
                            break
                        end
                    end
                end
            end
            if isempty(pt)
                if obj.Model.IsDelay
                    error("phasecont:app:noSeed", "%s", obj.noSeedText());
                end
                error("phasecont:app:noSeed", ...
                    "There is no equilibrium to use. Pick a row of the Points list, " ...
                    + "or set Click to Equilibrium under More, click near one and press Use pick.");
            end
            obj.setSeed(pt);
        end

        % ---- the options ----

        function setType(obj, type)
            % setType(obj, TYPE) chooses the kind of run. TYPE is one of
            % the types of the model (EP, LC, LP, H, LPC, PD, NS, HOM for
            % an ODE; EP, LP, PD, NS for a map; EP, H, LC for a delay
            % model). The box offers all of them again when TYPE is not in
            % the types that the last labeled point offered.
            arguments
                obj (1,1) phasecont.app.RunPanel
                type (1,1) string
            end
            obj.requireIdle();
            all = phasecont.app.RunPanel.typesOf(obj.Model);
            if ~any(type == all)
                error("phasecont:app:badOption", ...
                    "Type must be one of: %s.", strjoin(all, ", "));
            end
            if ~any(type == obj.Offered)
                obj.offerTypes(all);
            end
            obj.Type = type;
            obj.Ui.Type.Value = char(type);
            if type ~= "LC" && ~isempty(obj.FromRun)
                obj.FromRun = [];
                obj.showSeed();
            end
            obj.refreshControls();
        end

        function setFree(obj, name)
            % setFree(obj, NAME) sets Free, the parameter a run changes.
            arguments
                obj (1,1) phasecont.app.RunPanel
                name (1,1) string
            end
            obj.requireIdle();
            if ~any(obj.Model.Parameters == name)
                error("phasecont:model:unknownParameter", ...
                    "Free must be one of: %s.", strjoin(obj.Model.Parameters, ", "));
            end
            obj.Free = name;
            obj.Ui.Free.Value = char(name);
            obj.freeChanged();
        end

        function setFree2(obj, name)
            % setFree2(obj, NAME) sets the second free parameter of a curve
            % type; "" takes it back.
            arguments
                obj (1,1) phasecont.app.RunPanel
                name (1,1) string
            end
            obj.requireIdle();
            if name == "" || name == "-"
                obj.Free2 = "";
                obj.Ui.Free2.Value = '-';
                return
            end
            if ~any(obj.Model.Parameters == name)
                error("phasecont:model:unknownParameter", ...
                    "Free 2 must be one of: %s.", strjoin(obj.Model.Parameters, ", "));
            end
            obj.Free2 = name;
            obj.Ui.Free2.Value = char(name);
        end

        function setSwitch(obj, text)
            % setSwitch(obj, "BP1") sets the Switch option; "" takes it back.
            obj.requireIdle();
            obj.Ui.Switch.Value = char(string(text));
            obj.showSeed();
        end

        function setIndex(obj, k)
            % setIndex(obj, K) sets the point of the cycle branch a HOM run
            % starts from; [] takes it back.
            obj.requireIdle();
            if isempty(k)
                obj.Ui.Index.Value = '';
            else
                obj.Ui.Index.Value = sprintf('%d', k);
            end
        end

        function setRoots(obj, n, remin)
            % setRoots(obj, N, REMIN) sets Roots = struct(N = N, ReMin =
            % REMIN) of a delay model; setRoots(obj, []) takes it back.
            obj.requireIdle();
            if nargin < 3 || isempty(n)
                obj.Ui.RootsN.Value = '';
                obj.Ui.ReMin.Value = '';
            else
                obj.Ui.RootsN.Value = sprintf('%d', n);
                obj.Ui.ReMin.Value = phasecont.app.RunPanel.numText(remin);
            end
        end

        function setDirection(obj, d)
            % setDirection(obj, D) sets Dir, +1 or -1: the first way of a run.
            arguments
                obj (1,1) phasecont.app.RunPanel
                d (1,1) double {mustBeMember(d, [-1 1])}
            end
            obj.requireIdle();
            if d > 0
                obj.Ui.Direction.Value = '+1';
            else
                obj.Ui.Direction.Value = '-1';
            end
        end

        function setBounds(obj, b)
            % setBounds(obj, [LO HI]) or setBounds(obj, []) for none.
            obj.requireIdle();
            if isempty(b)
                obj.Ui.From.Value = '';
                obj.Ui.To.Value = '';
            else
                obj.Ui.From.Value = phasecont.app.RunPanel.numText(b(1));
                obj.Ui.To.Value = phasecont.app.RunPanel.numText(b(2));
            end
        end

        function setSteps(obj, n)
            % setSteps(obj, N) sets MaxSteps; [] keeps the engine default.
            obj.requireIdle();
            if isempty(n)
                obj.Ui.Steps.Value = '';
            else
                obj.Ui.Steps.Value = sprintf('%d', n);
            end
        end

        function setMesh(obj, ntst, ncol)
            % setMesh(obj, NTST, NCOL) sets the mesh of a run of cycles.
            obj.requireIdle();
            obj.Ui.Ntst.Value = sprintf('%d', ntst);
            obj.Ui.Ncol.Value = sprintf('%d', ncol);
        end

        function setMore(obj, text)
            % setMore(obj, "Hmax = 0.5, MaxNewton = 15")
            obj.requireIdle();
            obj.Ui.More.Value = char(text);
        end

        function setYAxis(obj, name)
            % setYAxis(obj, NAME) draws variable NAME, or "norm", against
            % the free parameter. With a branch of cycles in the diagram NAME
            % can be "period" or "frequency" (1 over the period) as well, and
            % then only branches of cycles are drawn. A variable of that name
            % comes first; the choice is then "orbit period" or "orbit
            % frequency". The diagram is drawn again. With a Studio ST whose
            % diagram holds a branch of cycles:
            %
            %   st.Runner.setYAxis("period")
            arguments
                obj (1,1) phasecont.app.RunPanel
                name (1,1) string
            end
            if ~any(name == obj.axisChoices())
                [per, freq] = obj.periodKeys();
                if any(name == [per freq])
                    error("phasecont:app:badOption", "The diagram has no branch of " ...
                        + "cycles, so there is no %s to draw. Click an H point and run " ...
                        + "Type LC first.", name);
                end
                error("phasecont:model:unknownVariable", ...
                    "The y axis must be one of: %s.", ...
                    strjoin(obj.axisChoices(), ", "));
            end
            held = obj.holdTicks(); %#ok<NASGU>
            obj.YAxis = name;
            obj.Ui.YBox.Value = char(name);
            obj.drawAll();
            way = obj.cycleAxis();
            if way ~= "" && any(cellfun(@(b) b.Type == "EP" && isscalar(b.Free) ...
                    && b.Free == obj.DiagramFree, obj.Branches))
                obj.setStatus("Only branches of cycles have a " + way + ", so the " ...
                    + "equilibrium branches are not drawn here. Choose a variable to see them.");
            end
        end

        function args = options(obj)
            % ARGS = options(obj) is the cell {"Type", ..., "Free", ...} of
            % name-value arguments that Start passes to
            % phasecont.Run.continuation, read from the controls. Free is
            % one name, or for a curve type the pair [Free Free2] (Free 2
            % has no default and an empty one is phasecont:app:badOption).
            % The mesh goes with the LC type only, Roots with EP and H of a
            % delay model when N and ReMin are both given, Index with HOM and
            % Switch, when it is not empty, with EP, or with LC of a delay
            % model.
            type = obj.Type;
            curve = phasecont.app.RunPanel.isCurveType(type);
            args = {"Type", char(type)};
            if curve
                if isscalar(obj.Model.Parameters)
                    error("phasecont:app:badOption", ...
                        "%s %s curve needs two parameters, and this model has one.", ...
                        article(type), type);
                end
                if obj.Free2 == ""
                    error("phasecont:app:badOption", ...
                        "%s %s curve needs two free parameters. Pick the second one in Free 2.", ...
                        article(type), type);
                end
                if obj.Free2 == obj.Free
                    error("phasecont:app:badOption", "Free and Free 2 must be different parameters.");
                end
                args = [args, {"Free", [obj.Free obj.Free2]}];
            else
                args = [args, {"Free", char(obj.Free)}];
            end
            args = [args, {"Direction", obj.directionValue()}];
            bounds = obj.boundsTyped();
            if ~isempty(bounds)
                args = [args, {"Bounds", bounds}];
            end
            steps = strtrim(string(obj.Ui.Steps.Value));
            if steps ~= ""
                args = [args, {"MaxSteps", obj.number(steps, "Steps")}];
            end
            if type == "LC"
                args = [args, {"NTST", obj.number(obj.Ui.Ntst.Value, "NTST"), ...
                    "NCOL", obj.number(obj.Ui.Ncol.Value, "NCOL")}];
            end
            if obj.Model.IsDelay && any(type == ["EP" "H"])
                n = strtrim(string(obj.Ui.RootsN.Value));
                r = strtrim(string(obj.Ui.ReMin.Value));
                if n ~= "" || r ~= ""
                    if n == "" || r == ""
                        error("phasecont:app:badOption", ...
                            "Enter both N and ReMin of Roots, or neither.");
                    end
                    args = [args, {"Roots", struct(N = obj.number(n, "Roots N"), ...
                        ReMin = obj.number(r, "ReMin"))}];
                end
            end
            index = strtrim(string(obj.Ui.Index.Value));
            if type == "HOM" && index ~= ""
                args = [args, {"Index", obj.number(index, "Index")}];
            end
            sw = strtrim(string(obj.Ui.Switch.Value));
            % The box keeps its text for another type, which is not sent it.
            if sw ~= "" && takesSwitch(obj.Model, type)
                args = [args, {"Switch", char(sw)}];
            end
            args = [args, phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value)), obj.RowMore];
        end

        % ---- runs ----

        function start(obj)
            % start(obj) starts the run with the seed and the options of
            % the panel and returns at once; a timer follows the run. A
            % second Start while a run goes is phasecont:app:busy. The start
            % is, in this order: the run to repeat with a Switch (after a
            % click on a BP or BPC label), the State box, the cycle branch of
            % a HOM run, or the seed.
            if obj.Busy
                error("phasecont:app:busy", ...
                    "A run is going. Cancel it or wait for it to end.");
            end
            obj.Studio.requireIdle("run");
            origin = obj.startOrigin();
            [m, startArg, args] = obj.startCall();
            if isempty(obj.Pending) && phasecont.app.RunPanel.isCurveType(obj.Type)
                checkCurveStart(m, startArg, args, obj.Free2);
            end
            if m.IsDelay && isempty(obj.Pending)
                % Said here with the names of the boxes; the function names
                % its options.
                names = string(args(1:2:end));
                if obj.Type == "EP" && ~any(names == "Roots")
                    error("phasecont:model:badOption", "A delay model needs Roots: " ...
                        + "fill the boxes Roots N and ReMin, for example 30 and -0.5.");
                end
                if obj.Type == "LC" && ~any(strcmpi(names, "Eps"))
                    error("phasecont:model:badOption", "A cycle run of a delay model " ...
                        + "needs the size of its first cycle. Type Eps = 0.1 in More, " ...
                        + "or another size.");
                end
                if obj.Type == "LC" && isnumeric(startArg) && ~any(strcmpi(names, "Omega"))
                    error("phasecont:model:badOption", "A cycle run of a delay model " ...
                        + "starts at a Hopf point: click the H point in the diagram, then " ...
                        + "press Start. To start from a typed state, type Omega, the " ...
                        + "frequency of the Hopf point, in More.");
                end
            end
            reach = [];
            if ~isempty(obj.Pending) && ~isempty(obj.Pending.Reach) ...
                    && strtrim(string(obj.Ui.Switch.Value)) == obj.Pending.Switch
                reach = obj.Pending.Reach;
                reach.Changed = any(obj.boxTexts() ~= obj.Pending.Boxes) ...
                    || string(obj.Ui.More.Value) ~= obj.Pending.More;
            end
            [oldText, oldId] = lastwarn;
            lastwarn("");
            % The status says the period read from a run, so the warning of
            % it is not printed; lastwarn still keeps its text.
            was = warning("off", "phasecont:continuation:detectedPeriod");
            quiet = onCleanup(@() warning(was));
            run = phasecont.Run.continuation(m, startArg, args{:});
            clear quiet
            [said, id] = lastwarn;
            if isempty(said)
                lastwarn(oldText, oldId);
            end
            if isa(startArg, "phasecont.Trajectory")
                obj.Took = fromRunText(startArg, said, id);
            end
            obj.Reach = reach;
            if any(obj.LastPress.Runs == origin)
                % Something was started from the last Diagram: it stays.
                obj.LastPress.Used = true;
            end
            run.PullBudget = obj.PullBudget;
            obj.Current = run;
            % A failure from here on leaves no run that no timer would end.
            undo = onCleanup(@() obj.dropStarting(run));
            obj.LastCall = run.Call;
            obj.Progress = 0;
            obj.Before = [];
            if phasecont.app.RunPanel.isCurveType(obj.Type)
                obj.Before = struct("View", obj.View, "Free", obj.DiagramFree);
                obj.View = obj.viewKeyFor([obj.Free obj.Free2]);
                obj.drawAll();
            else
                if obj.Type ~= "LC" && obj.cycleAxis() ~= ""
                    obj.YAxis = obj.Model.Variables(1);
                end
                obj.View = "branches";
                obj.DiagramFree = obj.Free;
                obj.refreshViews();
                if ~obj.drawnInPart()
                    obj.drawAll();
                end
            end
            obj.Busy = true;
            obj.Studio.setBusy(true);
            obj.refreshControls();
            obj.prepareLive();
            obj.setStatus(obj.runText(0));
            obj.startTimer();
        end

        function cancel(obj)
            % cancel(obj) stops the run that goes. The points computed so
            % far become a branch with Stop = "Cancelled" once the engine
            % stops, which the next ticks see.
            held = obj.holdTicks(); %#ok<NASGU>
            % No step of the timer ends the run from here on, so the status
            % of its end comes last.
            if ~obj.Busy || isempty(obj.Current)
                return
            end
            obj.Queue = [];
            if ~isempty(obj.Pressing)
                % A cancelled press replaces nothing and runs nothing again.
                obj.Pressing.Stopped = true;
                p = obj.Pressing;
                % Whether the press still had branch points to follow.
                obj.Pressing.Count.Unswitched = p.All && ~obj.Model.IsDelay ...
                    && (p.Kind ~= "eq" || ~p.Listed || ~isempty(p.Points));
                obj.Pressing.Count.Skipped = numel(obj.Pressing.Starts);
                obj.Pressing.Starts = phasecont.Point.empty;
                obj.Pressing.Back = [];
                obj.Pressing.Points = cell(1, 0);
                obj.Pressing.Listed = true;
            end
            run = obj.Current;
            obj.setStatus("Cancelling the run.");
            obj.Ui.Cancel.Enable = "off";
            if isvalid(run)
                run.cancel();
            end
        end

        function tf = waitRun(obj, seconds)
            % TF = waitRun(obj, SECONDS) drives the same step the timer
            % runs until the run stops or SECONDS pass (default 60). TF is
            % true when no run goes. For tests and scripts.
            arguments
                obj (1,1) phasecont.app.RunPanel
                seconds (1,1) double = 60
            end
            t0 = tic;
            while obj.Busy && toc(t0) < seconds
                obj.tick();
                pause(0.01);
            end
            tf = ~obj.Busy;
        end

        function setView(obj, key)
            % setView(obj, KEY) chooses what the diagram shows: "branches"
            % (the branches of one parameter against a variable) or "p|q",
            % the parameter plane of the curves whose free parameters are p
            % and q (p on the x axis). The keys that exist are in the view
            % box of the diagram; a run that ends shows its own.
            arguments
                obj (1,1) phasecont.app.RunPanel
                key (1,1) string
            end
            held = obj.holdTicks(); %#ok<NASGU>
            keys = obj.viewKeys();
            if key ~= "branches" && ~any(key == keys)
                error("phasecont:app:badOption", ...
                    "No curve has the free parameters ""%s"". The views are: %s.", ...
                    key, strjoin(["branches" keys], ", "));
            end
            obj.View = key;
            obj.refreshViews();
            obj.drawAll();
        end

        function keys = views(obj)
            % KEYS = views(obj) are the views the diagram can show now:
            % "branches" and one "p|q" for each pair of free parameters of
            % the curves in Branches.
            keys = ["branches" obj.viewKeys()];
        end

        % ---- the diagram ----

        function hit = clickDiagram(obj, x, y)
            % HIT = clickDiagram(obj, X, Y) is a click at the data point
            % (X, Y) of the diagram. It finds the nearest drawn point and
            % moves the plane there. A labeled point also becomes the seed
            % (an H point sets Type to "LC", on a delay model to "H", with
            % "LC" offered beside it). HIT is a struct with Branch
            % (index into Branches), Index (point of the branch) and Special
            % (index into its Specials, 0 for an ordinary point), or empty
            % when no point is near.
            arguments
                obj (1,1) phasecont.app.RunPanel
                x (1,1) double
                y (1,1) double
            end
            hit = [];
            held = obj.holdTicks();
            if obj.Busy
                obj.setStatus("A run is going. Cancel it or wait before clicking the diagram.");
                return
            end
            clear held
            try
                obj.Studio.requireIdle("run");
            catch err
                % An ensemble, a fit or a replay goes: the click changes
                % nothing.
                obj.setStatus(err.message);
                return
            end
            hit = obj.nearest(x, y);
            if isempty(hit)
                obj.setStatus("No point of a branch is near that click.");
                return
            end
            obj.applyPick(hit);
            if isfield(hit, "Mark")
                hit = rmfield(hit, "Mark");
            end
        end

        function pickPoint(obj, branch, index)
            % pickPoint(obj, K, I) does what a click on point I of the K-th
            % branch of Branches does: moves the plane there and, on a
            % cycle branch, makes the point the start of a HOM run.
            arguments
                obj (1,1) phasecont.app.RunPanel
                branch (1,1) double {mustBeInteger, mustBePositive}
                index (1,1) double {mustBeInteger, mustBePositive}
            end
            obj.requireIdle();
            obj.checkBranch(branch);
            if index > numel(obj.Branches{branch}.Alpha(:, 1))
                word = "points";
                if size(obj.Branches{branch}.Alpha, 1) == 1
                    word = "point";
                end
                error("phasecont:app:badPoint", ...
                    "Branch %d has %d %s, not %d.", branch, ...
                    size(obj.Branches{branch}.Alpha, 1), word, index);
            end
            obj.applyPick(struct("Branch", branch, "Index", index, "Special", 0, "Label", ""));
        end

        function pickSpecial(obj, branch, k)
            % pickSpecial(obj, K, J) does what a click on the J-th special
            % point (label) of the K-th branch of Branches does.
            arguments
                obj (1,1) phasecont.app.RunPanel
                branch (1,1) double {mustBeInteger, mustBePositive}
                k (1,1) double {mustBeInteger, mustBePositive}
            end
            obj.requireIdle();
            obj.checkBranch(branch);
            sp = obj.Branches{branch}.Specials;
            if k > numel(sp)
                word = "points";
                if isscalar(sp)
                    word = "point";
                end
                error("phasecont:app:badPoint", ...
                    "Branch %d has %d special %s, not %d.", branch, numel(sp), word, k);
            end
            obj.applyPick(struct("Branch", branch, "Index", sp(k).Index, "Special", k, ...
                "Label", sp(k).Label));
        end

        function loadBranches(obj, list)
            % loadBranches(obj, LIST) replaces the branches of the diagram
            % with LIST, a cell array of phasecont.Branch objects of the
            % model (the branches of a session file). They have no stored
            % call, so a click on a BP or BPC label starts no switch. The
            % diagram shows what the last run would have shown: the curves
            % of the last branch when it is a curve, else the branches of its
            % free parameter. Nothing runs.
            arguments
                obj (1,1) phasecont.app.RunPanel
                list (1,:) cell
            end
            obj.requireIdle();
            obj.Images = obj.Images([]);
            obj.Branches = list;
            obj.LoadedList = list;
            obj.LastPick = double.empty(1, 0);
            obj.BranchCalls = repmat({cell(1, 0)}, 1, numel(list));
            obj.BranchRuns = zeros(1, numel(list));
            obj.markSaved();
            obj.SourceFile = "";
            obj.PickedBranch = 0;
            obj.SeedBranch = 0;
            obj.SeedIndex = 0;
            obj.dropPending();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.SeedRun = 0;
            obj.Refused = "";
            obj.View = "branches";
            obj.DiagramFree = "";
            if ~isempty(list)
                last = list{end};
                if phasecont.app.RunPanel.isCurveType(last.Type) && numel(last.Free) == 2
                    obj.View = obj.viewKeyFor(last.Free);
                end
                for k = numel(list):-1:1
                    b = list{k};
                    if isscalar(b.Free) && any(b.Type == ["EP" "LC"])
                        obj.DiagramFree = b.Free;
                        break
                    end
                end
            end
            obj.refreshViews();
            obj.Studio.diagramChanged();
            obj.fillState();
            obj.showSeed();
            obj.refreshControls();
            obj.drawAll();
            if isempty(list)
                obj.setStatus("The diagram is empty.");
            elseif isscalar(list)
                obj.setStatus("Loaded 1 branch into the diagram.");
            else
                obj.setStatus(sprintf("Loaded %d branches into the diagram.", numel(list)));
            end
        end

        function clearDiagram(obj)
            % clearDiagram(obj) removes the branches from the diagram and
            % from Branches.
            if obj.Busy
                return
            end
            obj.Images = obj.Images([]);
            obj.Branches = cell(1, 0);
            obj.LoadedList = cell(1, 0);
            obj.LastPick = double.empty(1, 0);
            obj.BranchCalls = cell(1, 0);
            obj.BranchRuns = zeros(1, 0);
            obj.markSaved();
            obj.SourceFile = "";
            obj.PickedBranch = 0;
            obj.View = "branches";
            obj.SeedBranch = 0;
            obj.SeedIndex = 0;
            obj.dropPending();
            obj.DiagramFree = "";
            obj.SeedRun = 0;
            obj.Refused = "";
            obj.refreshViews();
            obj.Studio.diagramChanged();
            obj.fillState();
            obj.showSeed();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.refreshControls();
            obj.drawAll();
            obj.setStatus("The diagram is empty.");
        end

        function refreshTheme(obj)
            % Draw again with the colors of the theme the figure shows; a
            % zoom or pan of the diagram stays.
            if isscalar(obj.Model) && ~isvalid(obj.Model)
                return
            end
            held = obj.holdTicks(); %#ok<NASGU>
            obj.drawAll(obj.userLimits());
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Cancel a run that goes, free the engine run and the timer, and
            % give the panels back to the window.
            obj.stopTimer();
            obj.closeWarnings();
            run = obj.Current;
            obj.Current = [];
            if isa(run, "phasecont.Run") && isvalid(run)
                delete(run);
            end
            obj.Busy = false;
            st = obj.Studio;
            obj.Studio = [];
            if ~isempty(st) && isvalid(st)
                st.runnerGone();
            end
        end
    end

    methods (Hidden)
        function setMarks(obj, value)
            % setMarks(OBJ, V) marks the values V of the parameter on the x
            % axis on every branch of the diagram (the box Marks); V is a
            % vector or text such as "0.5 1 1.5", and [] or "" takes the
            % marks back. A click on a mark moves the plane there.
            obj.requireIdle();
            [values, wrong] = readMarks(value);
            if wrong ~= ""
                obj.Ui.Marks.Value = char(strjoin(compose("%.15g", obj.Marks), " "));
                error("phasecont:app:badOption", "Marks takes numbers, such as " ...
                    + "0.5 1 1.5, and ""%s"" is not one.", wrong);
            end
            if isnumeric(value)
                obj.Ui.Marks.Value = char(strjoin(compose("%.15g", values), " "));
            else
                obj.Ui.Marks.Value = char(value);
            end
            obj.takeMarks(values);
            obj.drawAll();
            obj.setStatus(obj.marksText());
        end

        function deleteBranch(obj, k)
            % deleteBranch(OBJ, K) removes branch K of the diagram (the
            % button Delete branch). A branch that the run of another one
            % started from stays until that one is deleted.
            obj.requireIdle();
            n = numel(obj.Branches);
            if ~(isnumeric(k) && isscalar(k) && k == round(k) && k >= 1 && k <= n)
                error("phasecont:app:badPoint", "The diagram has %s, so give a " ...
                    + "whole number from 1 to %d, as in deleteBranch(1).", ...
                    counted(n, "branch", "branches"), n);
            end
            br = obj.Branches{k};
            for j = [1:k-1, k+1:n]
                call = obj.BranchCalls{j};
                if ~isempty(call) && isa(call{2}, "phasecont.Branch") && call{2} == br
                    error("phasecont:app:badPoint", "Branch %d was started from " ...
                        + "branch %d. Delete branch %d first.", j, k, j);
                end
            end
            % A start that a click on this branch picked goes with it.
            clicked = k == obj.PickedBranch && obj.SeedRun == obj.BranchRuns(k) ...
                && obj.SeedRun > 0;
            way = obj.cycleAxis();
            obj.Refused = "";
            obj.Images = obj.Images([]);
            obj.LastPick = double.empty(1, 0);
            obj.Branches(k) = [];
            obj.BranchCalls(k) = [];
            obj.BranchRuns(k) = [];
            obj.PickedBranch = 0;
            if ~isempty(obj.Pending) && obj.Pending.Branch == k
                obj.dropPending();
            elseif ~isempty(obj.Pending) && obj.Pending.Branch > k
                obj.Pending.Branch = obj.Pending.Branch - 1;
                if ~isempty(obj.Pending.Reach)
                    obj.Pending.Reach.Branch = obj.Pending.Branch;
                end
            end
            if obj.SeedBranch == k || clicked
                obj.clearStart();
                obj.SeedAt = double.empty(1, 0);
                obj.SeedP = double.empty(1, 0);
                obj.offerTypes([]);
                obj.fillState();
            elseif obj.SeedBranch > k
                obj.SeedBranch = obj.SeedBranch - 1;
            end
            if isempty(obj.Branches)
                obj.markSaved();
                obj.SourceFile = "";
                obj.LoadedList = cell(1, 0);
            end
            names = obj.branchParameters();
            if ~any(names == obj.DiagramFree)
                obj.DiagramFree = "";
                if ~isempty(names)
                    obj.DiagramFree = names(end);
                end
            end
            obj.refreshViews();
            obj.Studio.diagramChanged();
            obj.showSeed();
            obj.refreshControls();
            obj.drawAll();
            left = numel(obj.Branches);
            text = sprintf("Deleted branch %d (%s in %s, %s).", k, br.Type, ...
                strjoin(br.Free, ", "), counted(size(br.Alpha, 1), "point", "points"));
            if left == 0
                text = text + " The diagram is empty.";
            else
                text = text + " " + counted(left, "branch is", "branches are") + " left.";
            end
            if way ~= "" && obj.cycleAxis() == ""
                text = text + " The y axis shows " + obj.YAxis ...
                    + " again, since no branch of cycles is left.";
            end
            obj.setStatus(text);
        end

        function note = seedChanged(obj)
            % NOTE = seedChanged(obj) is called when the parameter values of
            % the plane changed. A Run seed that is an equilibrium (label EP)
            % is solved again from where it was, at the new values; anything
            % else that was picked (a labeled point of the diagram, the run
            % to repeat with a switch, the start of a HOM run) is cleared.
            % NOTE says what was done, or is "". The click in the diagram
            % that moves the plane leaves the seed as it is.
            note = "";
            obj.Flags = bitand(obj.Flags, bitcmp(obj.StaleBit));
            if bitand(obj.Flags, obj.PickBit) ~= 0 || obj.Busy || isempty(obj.Studio) ...
                    || ~isvalid(obj.Studio)
                return
            end
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane) || ~isvalid(obj.Model) || plane.Model ~= obj.Model
                return
            end
            p = plane.Params(:);
            if isequal(p, obj.SeedParams)
                return
            end
            obj.SeedParams = p;
            % A refusal was about the point picked at the old values.
            obj.Refused = "";
            if ~isempty(obj.Pending)
                note = "Cleared the switch run picked in the diagram: it belongs to the old values.";
            elseif obj.SeedBranch > 0
                note = "Cleared the start of the HOM run: it was picked at the old values.";
            elseif ~isempty(obj.FromRun)
                if isequal(obj.FromRun.P(:), p)
                    return
                end
                note = "Cleared the start from the last run: that run was made with other parameter values.";
            elseif isempty(obj.Seed) || isequal(obj.Seed.P(:), p)
                return
            elseif obj.Seed.Label == "EP" && ~obj.Model.IsDelay && obj.Model.Autonomous
                args = {"Params", p};
                if obj.Model.IsMap && obj.Seed.Iterate > 1
                    args = [args, {"Iterate", obj.Seed.Iterate}];
                end
                try
                    pt = phasecont.equilibrium(obj.Model, obj.Seed.U, args{:});
                    obj.Seed = pt;
                    obj.SeedAt = double.empty(1, 0);
                    obj.SeedP = double.empty(1, 0);
                    note = "Solved the Run seed again at the new values: " ...
                        + strjoin(obj.Model.Variables(:).' + " = " ...
                        + compose("%.4g", pt.U(:).'), ", ") + ".";
                    obj.showSeed();
                    obj.drawAll();
                    return
                catch
                    note = "Cleared the Run seed: Newton's method found no equilibrium near it at the new values.";
                end
            else
                note = "Cleared the Run seed: the " + obj.Seed.Label ...
                    + " point belongs to its own parameter values.";
            end
            obj.clearStart();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.offerTypes([]);
            obj.fillState();
            obj.showSeed();
            obj.drawAll();
        end

        function s = fieldsToSave(obj)
            % The texts of the boxes of the Run tab that a session keeps,
            % From, To, Steps, More, Roots N and ReMin, each only when it
            % differs from the empty box of a new model, and Dir, NTST and
            % NCOL when they differ from +1, 40 and 4.
            s = struct();
            for f = ["From" "To" "Steps" "More" "RootsN" "ReMin" "Marks"]
                text = char(obj.Ui.(f).Value);
                if ~isempty(text)
                    s.(f) = text;
                end
            end
            kept = keptBoxes();
            for k = 1:size(kept, 1)
                text = char(obj.Ui.(kept{k, 2}).Value);
                if ~strcmp(text, kept{k, 3})
                    s.(kept{k, 1}) = text;
                end
            end
        end

        function note = loadFields(obj, s)
            % NOTE = loadFields(obj, S) puts the texts of fieldsToSave into
            % the boxes; a box that S does not name gets what the tab
            % opens with. NOTE is "" or says that something of S was not
            % read.
            obj.requireIdle();
            note = "";
            bad = "Some Run settings of the session were not read. Check the boxes of the Run tab.";
            names = ["From" "To" "Steps" "More" "RootsN" "ReMin" "Marks"];
            for f = names
                obj.Ui.(f).Value = '';
            end
            kept = keptBoxes();
            for k = 1:size(kept, 1)
                obj.Ui.(kept{k, 2}).Value = kept{k, 3};
            end
            obj.takeMarks(zeros(1, 0));
            if ~isstruct(s) || ~isscalar(s)
                note = bad;
                return
            end
            for f = names(isfield(s, cellstr(names)))
                v = s.(f);
                if isTextValue(v)
                    obj.Ui.(f).Value = char(v);
                else
                    note = bad;
                end
            end
            for k = 1:size(kept, 1)
                if ~isfield(s, kept{k, 1})
                    continue
                end
                v = s.(kept{k, 1});
                box = obj.Ui.(kept{k, 2});
                text = isTextValue(v);
                if text && (~isprop(box, "Items") || any(strcmp(char(v), box.Items)))
                    box.Value = char(v);
                else
                    note = bad;
                end
            end
            [values, wrong] = readMarks(obj.Ui.Marks.Value);
            if wrong ~= ""
                note = bad;
                obj.Ui.Marks.Value = '';
                values = zeros(1, 0);
            end
            if ~isempty(values)
                obj.takeMarks(values);
                obj.drawAll();
            end
        end

        function releaseDiagram(obj, pixel)
            % The release after a left press on the diagram: a click when
            % the pointer stayed within 4 pixels, else nothing.
            fig = ancestor(obj.Ui.Axes, "figure");
            fig.WindowButtonUpFcn = [];
            c = obj.Click;
            obj.Click = [];
            if isempty(c)
                return
            end
            if nargin < 2
                pixel = pointerPixel(fig);
            end
            if norm(pixel - c.Pixel) <= 4
                held = obj.holdTicks();
                at = obj.labelAnchor(c.Point);
                clear held
                obj.clickDiagram(at(1), at(2));
            end
        end

        function text = runGoing(obj)
            % The name of the continuation run that goes, as "The EP run in
            % mu", or "".
            text = "";
            held = obj.holdTicks(); %#ok<NASGU>
            if ~obj.Busy || isempty(obj.Current)
                return
            end
            call = obj.Current.Call;
            type = lastValue(call(3:end), "Type");
            if isempty(type)
                type = "EP";
            end
            free = lastValue(call(3:end), "Free");
            if isempty(free)
                free = obj.Free;
            end
            text = "The " + string(type) + " run in " + strjoin(string(free), " and ");
        end

        function why = noStart(obj)
            % Why no run can start on this model, or "": the text of the
            % Start button's tooltip and of the status line.
            why = "";
            if isempty(obj.Model.Parameters)
                why = "A bifurcation run needs a parameter, and this model has none.";
            elseif ~obj.Model.Autonomous
                why = "A bifurcation run needs a model that does not use t, and this model uses t.";
            end
        end

        function pressStart(obj)
            % The Start button. With no seed, no State and Type EP, the only
            % equilibrium of the Points list is the seed, and the status
            % names it. start(obj) takes no seed by itself.
            plane = obj.Studio.Plane;
            obj.Took = "";
            if ~obj.Busy && obj.Type == "EP" && isempty(obj.Seed) && isempty(obj.Pending) ...
                    && obj.Refused == "" && obj.SeedBranch == 0 ...
                    && strtrim(string(obj.Ui.State.Value)) == "" ...
                    && obj.noStart() == "" && ~isempty(plane) && isvalid(plane) ...
                    && isscalar(plane.AutoEquilibria) && isempty(plane.AutoSingular)
                obj.requireIdle();
                pt = plane.AutoEquilibria;
                obj.setSeed(pt);
                obj.Took = "Started from the only equilibrium in the Points list, " ...
                    + strjoin(obj.Model.Variables(:).' + " = " + compose("%.4g", pt.U(:).'), ", ") + ".";
            end
            try
                obj.start();
            catch err
                obj.Took = "";
                rethrow(err);
            end
        end

        function showParameter(obj, name)
            % Show the branches whose free parameter is NAME.
            obj.requireIdle();
            obj.DiagramFree = name;
            obj.View = "branches";
            obj.refreshViews();
            obj.drawAll();
        end

        function tf = unsaved(obj)
            % True when the diagram has a branch that a run made and that is
            % in no session file.
            tf = bitand(obj.Flags, obj.UnsavedBit) ~= 0;
        end

        function markSaved(obj)
            obj.Flags = bitand(obj.Flags, bitcmp(obj.UnsavedBit));
            % Saved branches are not replaced by the next Diagram.
            obj.LastPress.Runs = zeros(1, 0);
        end

        function noteSource(obj, file)
            % The loaded branches of the diagram came from the session FILE.
            obj.SourceFile = file;
        end

        function seedStale(obj)
            % A step of a slider drag: the seed is solved again when the
            % slider is let go, or by a Start that comes before.
            obj.Flags = bitor(obj.Flags, obj.StaleBit);
        end

        function followPick(obj)
            % The plane picked a row of the Points list: it is the seed,
            % unless a run goes.
            if obj.Busy
                return
            end
            pt = obj.Studio.SelectedPoint;
            if ~isempty(pt)
                obj.setSeed(pt);
                why = obj.noStart();
                if why ~= ""
                    obj.setStatus(strip(obj.Studio.Plane.Status + " " + why));
                end
            end
        end

        function fromRun(obj)
            % The button From run: the last forward run of the plane is the
            % start of the next run, which is a cycle run (Type LC).
            obj.requireIdle();
            why = obj.noFromRun();
            if why ~= ""
                error("phasecont:app:badSeed", "%s", why);
            end
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                error("phasecont:app:noPlane", "There is no phase plane.");
            end
            runs = plane.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), plane.Items));
            if isempty(runs)
                error("phasecont:app:noSeed", ...
                    "There is no run yet: click in the plot of the plane first, then press From run.");
            end
            forward = cellfun(@(t) numel(t.T) > 1 && t.T(end) > t.T(1), runs);
            if ~any(forward)
                error("phasecont:app:noSeed", "A cycle branch starts from a forward run: " ...
                    + "set Direction to Forward, click in the plot, then press From run.");
            end
            tr = runs{find(forward, 1, "last")};
            if isempty(tr.Model) || tr.Model ~= obj.Model
                error("phasecont:app:noSeed", ...
                    "The last run is of an earlier model: click in the plot again, then press From run.");
            end
            if ~isequal(tr.P(:), plane.Params(:))
                error("phasecont:app:noSeed", "The last run was made with other parameter " ...
                    + "values: click in the plot again, then press From run.");
            end
            obj.clearStart();
            obj.noteParams();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.Origin = "";
            obj.offerTypes([]);
            obj.setType("LC");
            obj.FromRun = tr;
            obj.showSeed();
            obj.redrawSeed();
            obj.setStatus(sprintf("The seed is the last forward run, t from %.6g to %.6g. " ...
                + "Choose Free and press Start: the period is read from the run.", ...
                tr.T(1), tr.T(end)));
        end

        function exportNumbers(obj, varargin)
            % The button Export numbers of the Run tab: every branch of the
            % diagram, or what phasecont.internal.exportNumbers is told.
            obj.requireIdle();
            if isempty(obj.Branches)
                error("phasecont:app:badOption", ...
                    "There is no branch in the diagram yet: press Start or Diagram first.");
            end
            parts = cellfun(@toTable, obj.Branches, UniformOutput = false);
            said = phasecont.internal.exportNumbers(obj.Studio, parts, "branch", varargin{:});
            if said ~= ""
                obj.setStatus(said);
            end
        end

        function follow(obj, pt, name, bounds, all)
            % follow(OBJ, PT, NAME, [LO HI]) runs the equilibrium branch
            % from the Point PT in the parameter NAME between the bounds,
            % with Direction +1 and then -1 (the button Diagram of a slider
            % row). The Run tab shows the type and the free parameter of
            % what runs. From, To, Direction, Steps and More keep what they
            % held: the button passes its own bounds and direction to its two
            % runs, and a number typed in Steps holds for both; without one each
            % run takes up to DiagramSteps steps. The options of More that a
            % run of equilibria takes go into both runs (diagramMore), and the
            % status says which. Switch is emptied. cancel ends both runs.
            % A second press for the same parameter replaces the branches of
            % the last one when both its runs end and nothing was started
            % from them and none of them is saved in a session.
            % follow(OBJ, PTS, NAME, [LO HI], true) is the press with nothing
            % picked: it follows from each Point of PTS that does not lie on
            % a branch of this press yet, at most DiagramStarts of them, and
            % then the branches from the branch points it found, at most
            % DiagramBranchPoints of them.
            if nargin < 5
                all = false;
            end
            obj.requireIdle();
            % Read before anything changes: an unreadable More stops here.
            [more, said] = diagramMore(string(obj.Ui.More.Value), ...
                strtrim(string(obj.Ui.Steps.Value)) ~= "");
            starts = pt(2:end);
            pt = pt(1);
            obj.setSeed(pt);
            obj.setType("EP");
            obj.setFree(name);
            obj.setSwitch("");
            obj.Earlier = "";
            % Before start: a short run can end inside it, when the timer
            % gets its first tick there.
            obj.Queue = [-1; bounds(:)];
            old = zeros(1, 0);
            if obj.LastPress.Free == name && ~obj.LastPress.Used
                old = obj.LastPress.Runs;
            end
            obj.Pressing = struct("Free", name, "Runs", zeros(1, 0), "Old", old, ...
                "Default", strtrim(string(obj.Ui.Steps.Value)) == "" ...
                    && ~any(strcmp(more(1:2:end), 'MaxSteps')), "Halves", uint8(0), ...
                "Held", [], "Stopped", false, "More", {more}, "Said", said);
            obj.Pressing.All = all;
            % Whether the starts are the equilibria of the window: nothing
            % was picked, and the search had not to look further out.
            obj.Pressing.InWindow = all && ~isempty(obj.Studio.Plane.AutoEquilibria);
            obj.Pressing.Given = 1 + numel(starts);
            obj.Pressing.Starts = starts;
            obj.Pressing.Bounds = bounds(:).';
            obj.Pressing.Value = obj.Studio.Plane.Params(obj.Model.Parameters == name);
            obj.Pressing.Kind = "eq";
            obj.Pressing.Note = "";
            obj.Pressing.Reach = [];
            obj.Pressing.Back = [];
            obj.Pressing.Other = cell(1, 0);
            obj.Pressing.Points = cell(1, 0);
            obj.Pressing.Listed = false;
            % Followed, Same and Over count equilibria; Switched, Alone, Half
            % and OverPoints count branch points.
            obj.Pressing.Count = struct("Followed", 1, "Same", 0, "Over", 0, ...
                "Switched", 0, "Alone", 0, "OverPoints", 0, "Again", 0, "Drawn", 0, "Skipped", 0, ...
                "Half", 0, ...
                "Unswitched", false);
            obj.Pressing.First = pt;
            obj.Pressing.Point = pt;
            % Whether the press started beside a bifurcation value.
            obj.Pressing.Moved = false;
            obj.Pressing.Prior = cell(1, 0);
            if obj.Pressing.Given > 1
                word = "equilibrium";
                if obj.Model.IsMap
                    word = "fixed point";
                end
                obj.Pressing.Note = word + " 1 of " + obj.Pressing.Given;
            end
            obj.Pressing.Failed = strings(1, 0);
            % The whole text of each failed switch, for the tooltip, and
            % whether a branch of a line of equilibria was left unfollowed.
            obj.Pressing.Whole = strings(1, 0);
            obj.Pressing.OnLine = false;
            try
                obj.startWith(1, bounds);
            catch err
                [done, err] = obj.startBeside(err);
                if done
                    return
                end
                obj.Queue = [];
                obj.Pressing = [];
                throw(err);
            end
        end

        function [done, err] = startBeside(obj, err)
            % A run of Diagram failed with ERR. When its start has a zero
            % eigenvalue, the parameter is at a bifurcation value: the press
            % goes on from a value moved into the range by the first step of
            % the run (without H0 at most a hundredth of the range), with the
            % equilibrium solved there. The slider stays.
            % DONE is true when that run started. Where it cannot, or failed
            % as well, ERR says so and what to do.
            done = false;
            press = obj.Pressing;
            if isempty(press) || press.Kind ~= "eq" || ~isempty(press.Runs) ...
                    || err.identifier ~= "phasecont:engine:numeric" ...
                    || ~startsWith(err.message, "singular matrix") ...
                    || (~press.Moved && ~obj.zeroEigenvalue(press.Point))
                return
            end
            name = press.Free;
            said = MException("phasecont:app:bifurcationValue", "%s", sprintf( ...
                "%s = %.6g is a bifurcation value: move the %s slider off it and " ...
                + "press Diagram again.", name, press.Value, name));
            if press.Moved
                err = said;
                return
            end
            step = lastValue(press.More, "H0");
            if isempty(step)
                step = min(obj.FirstStep, 0.01 * diff(press.Bounds));
            end
            p = obj.Studio.Plane.Params;
            at = find(obj.Model.Parameters == name, 1);
            args = cell(1, 0);
            if obj.Model.IsMap && press.Point.Iterate > 1
                args = {"Iterate", press.Point.Iterate};
            end
            for value = press.Value + [step -step]
                if value < press.Bounds(1) || value > press.Bounds(2)
                    continue
                end
                p(at) = value;
                try
                    pt = phasecont.equilibrium(obj.Model, press.Point.U, "Params", p, args{:});
                catch
                    continue
                end
                obj.Pressing.Moved = true;
                obj.Pressing.First = pt;
                obj.Pressing.Said = strip(press.Said + " " + sprintf("%s = %.6g is a " ...
                    + "bifurcation value: the branch was started at %s = %.6g.", ...
                    name, press.Value, name, value));
                try
                    obj.launch(struct("Kind", "eq", "Note", press.Note, "Point", pt, ...
                        "Call", {{}}, "Reach", []));
                    done = true;
                catch
                    obj.Pressing.Said = press.Said;
                    err = said;
                end
                return
            end
            err = said;
        end

        function tf = zeroEigenvalue(obj, pt)
            % Whether the Jacobian at the point PT has a zero eigenvalue, or
            % a map a multiplier on the unit circle.
            quiet = warning("off", "MATLAB:nearlySingularMatrix");
            back = onCleanup(@() warning(quiet));
            try
                c = pt.classify();
                tf = ~c.Hyperbolic && (obj.Model.IsMap || contains(c.Type, "zero eigenvalue"));
            catch
                tf = false;
            end
        end

        function markNow(obj)
            % A line at the present value of the parameter on the x axis of
            % the diagram, when the diagram has something drawn.
            if isempty(obj.Ui) || ~isfield(obj.Ui, "Axes") || ~isgraphics(obj.Ui.Axes) ...
                    || isempty(obj.Studio) || ~isvalid(obj.Studio)
                return
            end
            ax = obj.Ui.Axes;
            % In a name of its own: the hold ends when the name is used again.
            held = obj.holdTicks(); %#ok<NASGU>
            delete(findobj(ax, "Tag", "pc-diagram-now"));
            plane = obj.Studio.Plane;
            % While a session opens, this panel is still the one of the old
            % model; the plane builds a new one after that.
            if isempty(plane) || ~isvalid(plane) || ~isvalid(obj.Model) || plane.Model ~= obj.Model
                return
            end
            name = obj.DiagramFree;
            drawn = ~isempty(obj.Drawn);
            if obj.View ~= "branches"
                parts = split(obj.View, "|");
                name = parts(1);
                drawn = ~isempty(findobj(ax, "-regexp", "Tag", "^pc-diagram-(curve|special)$"));
            end
            k = find(obj.Model.Parameters == name, 1);
            if isempty(k) || ~drawn
                return
            end
            color = [0.80 0.20 0.65];
            if obj.View ~= "branches"
                % One mark at both parameters of the plane, under the curves.
                j = find(obj.Model.Parameters == parts(2), 1);
                h = line(ax, plane.Params(k), plane.Params(j), LineStyle = "none", ...
                    Marker = "d", MarkerSize = 11, Color = color, MarkerFaceColor = color, ...
                    Tag = "pc-diagram-now", PickableParts = "none", HitTest = "off");
                try
                    uistack(h, "bottom");
                catch err
                    % A callback drew the diagram while uistack reordered the
                    % axes: the mark stays on top of the curves, or is gone
                    % with them and the new draw has its own.
                    if ~any(string(err.identifier) == ["MATLAB:hg:BadChildrenPermutation" ...
                            "MATLAB:uistack:PassedInvalidHandles"])
                        rethrow(err);
                    end
                end
                return
            end
            xline(ax, plane.Params(k), ":", Color = color, LineWidth = 1.5, ...
                Tag = "pc-diagram-now", PickableParts = "none", HitTest = "off");
        end

        function id = engineIds(obj)
            % The id of the engine run that goes, or empty.
            id = uint64.empty;
            if ~isempty(obj.Current) && isvalid(obj.Current)
                id = obj.Current.EngineId;
            end
        end

        function tick(obj)
            % One step of the timer: poll the run, draw the rows that
            % arrived and, when it has stopped, keep its branch. A failure
            % ends the run and goes to the status line, since an error in a
            % timer callback would only print.
            if ~isvalid(obj) || obj.InTick
                return
            end
            obj.InTick = true;
            % A step of the timer can run between any two lines, so also
            % between the two above, and can end the run. What follows is
            % read when no other step can.
            if ~obj.Busy || isempty(obj.Current)
                obj.InTick = false;
                return
            end
            % However this step ends, the next one must not take it for one
            % that is still going.
            t0 = tic;
            left = onCleanup(@() obj.leaveTick(t0));
            try
                st = obj.Current.poll();
                obj.Progress = st.Points;
                obj.drawLive();
                if st.State ~= "running"
                    obj.finishRun();
                else
                    obj.Ui.Progress.Text = char(counted(st.Points, "point", "points"));
                    obj.setStatus(obj.runText(st.Points));
                end
            catch err
                if isvalid(obj)
                    try
                        obj.failRun(err);
                    catch
                        % What failed once failed again while it was handled.
                        obj.abandonRun(err);
                    end
                end
            end
        end

        function tf = inTick(obj)
            % Whether a step of the timer is going or kept out.
            tf = obj.InTick;
        end

        function done = holdTicks(obj)
            % Keep steps of the timer out until DONE is cleared. A step can
            % come between any two lines, so code that reads the state of a
            % run and acts on it while the run goes holds them first.
            was = obj.InTick;
            obj.InTick = true;
            done = onCleanup(@() obj.letTicks(was));
        end
    end

    methods (Static, Hidden)
        function text = plainError(err, inRunTab, type)
            % The message of the MException ERR in plain words, with the
            % engine's own text after it, for the failures of the engine that
            % say nothing to act on; any other message is left as it is. With
            % INRUNTAB true the advice names the boxes of the Run tab. TYPE is
            % the Type of the run; without it the start is that of an
            % equilibrium.
            what = "";
            if nargin > 2 && type == "LC"
                what = "cycle";
            elseif nargin > 2 && phasecont.app.RunPanel.isCurveType(type)
                what = "curve";
            end
            said = string(err.message);
            text = "";
            option = regexp(said, "^Invalid argument name '(\w+)'", "tokens", "once");
            if isempty(option)
                % continuation's own words for a name that it has not.
                option = regexp(said, '^"(\w+)" is not an option', "tokens", "once");
            end
            if ~isempty(option)
                % MATLAB lists every option of the function after this.
                text = "More has no option named " + option(1) ...
                    + ". Check the name; H0, Hmax, MaxNewton and TolF are some of them.";
                return
            elseif (contains(said, "Pass Period") || contains(said, "pass Period")) ...
                    && nargin > 1 && inRunTab
                % A cycle run from a run of the plane: More takes the period.
                text = replace(said, "Pass Period = ", "Under More type Period = ");
                text = replace(text, "Pass Period", "Under More type Period = T");
                text = replace(text, "pass Period.", "type Period = T under More.");
                return
            elseif contains(said, "delay time, so bounds")
                text = "The free parameter is a delay time: set From to a number above 0, " ...
                    + "and To above From.";
                return
            end
            switch string(err.identifier)
                case "phasecont:engine:numeric"
                    if nargin > 1 && inRunTab && contains(said, "if the states are far from 1 in size")
                        % No first orbit next to a Hopf point: the engine
                        % names H0, which the Run tab takes under More.
                        text = "No first orbit of the cycle was found next to the Hopf point. " ...
                            + "If the states are far from 1 in size, set H0 under More to " ...
                            + "about 0.01 of their size, or rescale the model.";
                        if contains(said, "may not move it")
                            % The Free parameter is as likely the cause.
                            text = "No first orbit of the cycle was found next to the " ...
                                + "Hopf point. First check that Free moves the Hopf " ...
                                + "point: the parameter of its branch does. If it does " ...
                                + "and the states are far from 1 in size, set H0 under " ...
                                + "More to about 0.01 of their size, or rescale the model.";
                        end
                        said = regexprep(said, "(; the first orbit next to the Hopf point " ...
                            + "was not found: |; )if the states are far from 1 in size[^\n]*", "");
                    elseif contains(said, "likely causes") || contains(said, newline)
                        % The engine or continuation names the cause itself.
                    elseif contains(said, "singular matrix") && what ~= ""
                        text = "No " + what + " was found from this start: Newton's method met a " ...
                            + "singular matrix. Try another start point or other free parameters.";
                    elseif contains(said, "Newton failed") && what ~= ""
                        text = "Newton's method did not converge from this start: no " + what ...
                            + " was found near it. Try another start, or raise MaxNewton " ...
                            + "under More.";
                    elseif contains(said, "singular matrix")
                        % The engine gave no cause, so none is named here.
                        text = "No equilibrium was found from this start: Newton's method met a " ...
                            + "singular matrix. Try another start, or remove one state if a sum " ...
                            + "of states stays constant.";
                    elseif contains(said, "Newton failed")
                        text = "Newton's method did not converge from this start: there may be no " ...
                            + "equilibrium near it. Try another start.";
                        if nargin > 1 && inRunTab
                            text = "Newton's method did not converge from this start: there may be " ...
                                + "no equilibrium near it. Try another start, or raise MaxNewton " ...
                                + "under More.";
                        end
                    elseif contains(said, "NaN or infinity")
                        text = "The model gives NaN or infinity here: try another start or other values.";
                    end
                case "phasecont:engine:nonAutonomous"
                    text = "This needs a model that does not use t, and this model uses t.";
                case "phasecont:engine:badArg"
                    if contains(said, "delay terms")
                        % The sentence says what to do in Studio; the
                        % engine's text names a function to call.
                        text = "The model has delay terms, so the plane runs nothing for it: start runs in the Run tab.";
                        return
                    end
            end
            if text == ""
                text = said;
            else
                text = text + " (Engine: " + said + ")";
            end
        end

        function types = typesOf(m)
            % TYPES = typesOf(M) are the Types of run that the panel offers
            % for the model M: EP, LC, LP, H, LPC, PD, NS and HOM for an ODE,
            % EP, LP, PD and NS for a map, EP, H and LC for a delay model.
            if m.IsMap
                types = ["EP" "LP" "PD" "NS"];
            elseif m.IsDelay
                types = ["EP" "H" "LC"];
            else
                types = ["EP" "LC" "LP" "H" "LPC" "PD" "NS" "HOM"];
            end
        end

        function tf = isCurveType(type)
            % True for the Types that follow a curve in two parameters.
            tf = any(string(type) == ["LP" "H" "LPC" "PD" "NS" "HOM"]);
        end

        function types = typesFor(m, branchType, label)
            % TYPES = typesFor(M, BRANCHTYPE, LABEL) are the Types of run
            % that start at a point of a branch of type BRANCHTYPE ("" when
            % the point is one of the Points list) that has the label LABEL
            % ("" for a point without one). The list is what the API starts
            % from, no more: an LP point starts an LP curve, an H point
            % cycles or an H curve, an LPC, PD or NS point of a cycle branch
            % its curve (a PD point also the cycles of twice the period), an
            % ordinary point of a cycle branch a HOM curve, and a BP or BPC
            % point repeats the run of its branch with a Switch (type EP or
            % LC; a BP of a delay model has none). The codim-2 points of a
            % curve start nothing, and neither
            % do points the engine of that kind of model has no run for.
            m = m(1);
            branchType = string(branchType);
            label = string(label);
            types = strings(1, 0);
            if phasecont.app.RunPanel.isCurveType(branchType)
                return
            end
            switch label
                case {"", "EP"}
                    if branchType == "LC"
                        if ~m.IsDelay && ~m.IsMap
                            types = "HOM";
                        end
                    else
                        types = "EP";
                    end
                case "LP"
                    if m.IsDelay
                        types = "EP";
                    else
                        types = "LP";
                    end
                case "H"
                    if m.IsDelay
                        types = ["H" "LC"];
                    elseif ~m.IsMap
                        types = ["LC" "H"];
                    end
                case "BP"
                    % A delay equilibrium run takes no Switch.
                    if ~m.IsDelay
                        types = "EP";
                    end
                case "BPC"
                    types = "LC";
                case "LPC"
                    if ~m.IsDelay && ~m.IsMap
                        types = "LPC";
                    end
                case "PD"
                    if m.IsMap
                        types = ["PD" "EP"];
                    elseif ~m.IsDelay
                        types = ["PD" "LC"];
                    end
                case "NS"
                    if ~m.IsDelay
                        types = "NS";
                    end
            end
            types = canGo(m, types);
        end

        function out = groupWarnings(list)
            % OUT = groupWarnings(LIST) are the warnings of the branches as
            % the status says them: those that differ only in their points
            % are one line with a count, and the advice about the mesh comes
            % first.
            list = unique(phasecont.app.RunPanel.windowWords(list(:)), "stable");
            where = "\s*(between points \d+ and \d+|from point \d+ to point \d+" ...
                + "|near point \d+|\(first: point \d+[^)]*\)|at alpha = [^:;,]+" ...
                + "|at [A-Za-z]\w* = [-+]?[0-9.]+(e[-+]?\d+)?)";
            keys = regexprep(list, where, " #");
            out = strings(0, 1);
            for key = unique(keys, "stable").'
                same = find(keys == key);
                text = list(same(1));
                if numel(same) > 1
                    text = regexprep(text, where, "") + sprintf(" (%d places)", numel(same));
                end
                out(end+1, 1) = text; %#ok<AGROW>
            end
            % Not where the engine says that a finer mesh may not help.
            advice = contains(out, "increase NTST or NCOL") & ~contains(out, "may not help");
            out(advice) = regexprep(out(advice), ...
                "^(.*); the mesh is too coarse, increase NTST or NCOL(.*)$", ...
                "Increase NTST or NCOL, the mesh is too coarse: $1$2");
            out = [out(advice); out(~advice)];
        end

        function list = windowWords(list)
            % The warnings of a branch as the window says them: where the
            % function names one of its options, the window names the box.
            list = replace(string(list), "Pass Lyapunov=true to compute them.", ...
                "To compute them, type Lyapunov = true under More and press Start.");
        end

        function args = mergePairs(args, extra)
            % ARGS = mergePairs(ARGS, EXTRA) sets the Name, Value pairs of
            % EXTRA in the cell ARGS: a name that is there (any case) gets
            % the new value, the others are added.
            for k = 1:2:numel(extra)
                names = string(args(1:2:end));
                j = find(strcmpi(names, string(extra{k})), 1);
                if isempty(j)
                    args = [args, extra(k:k+1)]; %#ok<AGROW>
                else
                    args{2*j} = extra{k+1};
                end
            end
        end

        function x = parseState(text)
            % X = parseState(TEXT) reads the numbers of "0.1 0.2", "[0.1, 0.2]"
            % or "0.1; 0.2" as a row vector. phasecont:app:badOption when the
            % text holds anything else.
            [x, isNumber] = readNumbers(text);
            if isempty(x) || ~all(isNumber) || any(~isfinite(x))
                error("phasecont:app:badOption", ...
                    "State must be numbers, like [0.1 0.2], not ""%s"".", string(text));
            end
        end

        function text = pairText(name, v)
            % TEXT = pairText(NAME, V) is "Name = value" for a number, a
            % row of numbers, a logical or a string that the More box can
            % read back, and "" for anything else.
            text = "";
            if (isnumeric(v) || islogical(v)) && isrow(v) && ~isempty(v)
                if islogical(v)
                    s = lower(string(v(1)));
                    if ~isscalar(v)
                        return
                    end
                elseif isscalar(v)
                    s = string(sprintf('%.17g', v));
                else
                    s = "[" + strjoin(compose("%.17g", v), " ") + "]";
                end
                text = name + " = " + s;
            elseif isstruct(v) && isscalar(v) && numel(fieldnames(v)) == 2 ...
                    && all(isfield(v, ["NHist" "Count"]))
                text = name + " = " + sprintf("struct(NHist = %d, Count = %d)", v.NHist, v.Count);
            elseif (isstring(v) || ischar(v)) && isscalar(string(v))
                text = name + " = " + string(v);
            elseif isstring(v) && isrow(v) && ~isempty(v)
                text = name + " = [" + strjoin(v, " ") + "]";
            end
        end

        function s = numText(v)
            % S = numText(V) is V as the shortest text that str2double reads
            % back to exactly V (15 digits, else 17).
            s = sprintf('%.15g', v);
            if str2double(s) ~= v
                s = sprintf('%.17g', v);
            end
        end

        function idx = strideIndex(n, cap)
            % IDX = strideIndex(N, CAP) are the rows of a line of N points
            % that a display of at most about CAP points draws: all of them
            % when N <= CAP, else every k-th row with k = ceil(N / CAP), and
            % the last row. A column vector.
            if n <= cap
                idx = (1:n).';
                return
            end
            k = ceil(n / cap);
            idx = (1:k:n).';
            if idx(end) ~= n
                idx(end+1, 1) = n;
            end
        end
    end

    methods (Static)
        function args = parseMore(text)
            % ARGS = parseMore(TEXT) reads "Name = value, Name = [a b]" as
            % the cell {"Name", value, ...}. Values are numbers, [a b ...]
            % vectors, true or false, and anything else is a string (quotes
            % are optional). Floquet of a delay cycle is written
            % struct(NHist = 12, Count = 4), with both numbers.
            text = strtrim(string(text));
            args = cell(1, 0);
            if text == ""
                return
            end
            parts = strings(1, 0);
            depth = 0;
            from = 1;
            chars = char(text);
            for k = 1:numel(chars)
                if chars(k) == '[' || chars(k) == '('
                    depth = depth + 1;
                elseif chars(k) == ']' || chars(k) == ')'
                    depth = depth - 1;
                elseif chars(k) == ',' && depth == 0
                    parts(end+1) = string(chars(from:k-1)); %#ok<AGROW>
                    from = k + 1;
                end
            end
            parts(end+1) = string(chars(from:end));
            for p = parts
                kv = split(strtrim(p), "=");
                if numel(kv) > 2 && startsWith(strtrim(kv(2)), "struct(")
                    kv = [kv(1); join(kv(2:end), "=")];
                end
                if numel(kv) ~= 2 || isempty(regexp(strtrim(kv(1)), "^[A-Za-z]\w*$", "once")) ...
                        || strtrim(kv(2)) == ""
                    error("phasecont:app:badOption", ...
                        "More takes Name = value pairs separated by commas, not ""%s"".", strtrim(p));
                end
                name = strtrim(kv(1));
                v = strtrim(kv(2));
                if strcmpi(name, "Floquet") || startsWith(v, "struct(")
                    v = readFloquet(name, v);
                elseif startsWith(v, "[") && endsWith(v, "]")
                    [nums, isNumber] = readNumbers(extractBetween(v, 2, strlength(v) - 1));
                    if any(isNumber) && ~all(isNumber)
                        error("phasecont:app:badOption", ...
                            "More takes numbers or names between [ and ], not ""%s"".", v);
                    end
                    if isempty(nums) || ~any(isNumber)
                        v = extractBetween(v, 2, strlength(v) - 1);
                        v = strtrim(split(regexprep(v, "[,;]", " "), " ")).';
                        v = v(v ~= "");
                    else
                        v = nums;
                    end
                elseif any(lower(v) == ["true" "false"])
                    v = lower(v) == "true";
                elseif ~isnan(str2double(v))
                    v = str2double(v);
                else
                    v = string(regexprep(char(v), '^["''](.*)["'']$', '$1'));
                end
                args = [args, {char(name), v}]; %#ok<AGROW>
            end
        end
    end

    methods (Access = private)
        function why = noFromRun(obj)
            % Why From run cannot work on this model, or "".
            why = "";
            if obj.Model.IsMap
                why = "From run starts a cycle branch of an ODE, and this model is a map.";
            elseif obj.Model.IsDelay
                why = "From run starts a cycle branch of an ODE. A delay model starts its " ...
                    + "cycles at an H point of the diagram.";
            elseif isscalar(obj.Model.Variables)
                why = "From run starts a cycle branch, which needs a model with two or more variables.";
            elseif obj.noStart() ~= ""
                why = obj.noStart();
            end
        end

        function noteParams(obj)
            % Remember the parameter values the plane has now.
            if ~isempty(obj.Studio) && isvalid(obj.Studio) && ~isempty(obj.Studio.Plane) ...
                    && isvalid(obj.Studio.Plane)
                obj.SeedParams = obj.Studio.Plane.Params(:);
            end
        end

        function pickDone(obj)
            obj.Flags = bitand(obj.Flags, bitcmp(obj.PickBit));
        end

        function payOwed(obj)
            % A pick ended before the runs of the plane were computed with
            % its values: an error is on its way, so they are computed now.
            if ~isvalid(obj) || bitand(obj.Flags, obj.OwedBit) == 0
                return
            end
            obj.Flags = bitand(obj.Flags, bitcmp(obj.OwedBit));
            st = obj.Studio;
            if ~isempty(st) && isvalid(st) && ~isempty(st.Plane) && isvalid(st.Plane)
                st.Plane.computeAgain();
            end
        end

        function clearStart(obj)
            % Forget what the next run starts from: the seed, the cycle
            % branch of a HOM run, the run to repeat with a switch and the
            % State box.
            obj.Seed = phasecont.Point.empty;
            obj.SeedBranch = 0;
            obj.SeedIndex = 0;
            obj.FromRun = [];
            obj.SeedRun = 0;
            obj.Refused = "";
            obj.dropPending();
            obj.Ui.State.Value = '';
            obj.Ui.Index.Value = '';
        end

        function dropPending(obj)
            % Forget the run to repeat with a switch. The Switch box that
            % the click filled is emptied with it; a Switch typed with no
            % such run stays.
            if ~isempty(obj.Pending)
                obj.dirBack();
                obj.Ui.Switch.Value = '';
                obj.Pending = [];
            end
        end

        function dirBack(obj)
            % A click on a BP wrote the direction of its run into Dir. When
            % the switch is dropped, the box gets its value from before the
            % click back, unless it was changed since. While Start still
            % repeats the switch, Dir shows the direction that it takes.
            if string(obj.Ui.Direction.Value) == obj.Pending.DirSet
                obj.Ui.Direction.Value = char(obj.Pending.DirWas);
            end
        end

        function freeChanged(obj)
            % A switch label counts the points of the run that was clicked,
            % so another Free takes the switch back.
            if isempty(obj.Pending) || obj.Pending.Free == obj.Free
                return
            end
            label = obj.Pending.Switch;
            obj.dropPending();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.showSeed();
            obj.drawAll();
            obj.setStatus("Free changed, so the switch at " + label + " was dropped: " ...
                + "it belongs to the run of the point you clicked. Click that point again to switch there.");
        end

        function stateEdited(obj)
            % The State box changed: a typed state replaces the seed.
            if strtrim(string(obj.Ui.State.Value)) == ""
                return
            end
            obj.Seed = phasecont.Point.empty;
            obj.SeedBranch = 0;
            obj.SeedIndex = 0;
            obj.FromRun = [];
            obj.Refused = "";
            obj.dropPending();
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            obj.offerTypes([]);
            obj.showSeed();
            obj.redrawSeed();
        end

        function offerTypes(obj, types)
            % Offer TYPES in the Type box (all the types of the model when
            % TYPES is empty). The current type stays when it is among them.
            if isempty(types)
                types = defaultTypes(obj.Model);
            end
            obj.Offered = types(:).';
            obj.Ui.Type.Items = cellstr(obj.Offered);
            if ~any(obj.Type == obj.Offered)
                obj.Type = obj.Offered(1);
            end
            obj.Ui.Type.Value = char(obj.Type);
            obj.refreshControls();
        end

        function [m, startArg, args] = startCall(obj)
            % The model, the start and the name-value arguments of the run
            % that Start makes.
            if ~isempty(obj.Prepared)
                m = obj.Prepared{1};
                startArg = obj.Prepared{2};
                args = obj.Prepared(3:end);
                return
            end
            m = obj.Model;
            if bitand(obj.Flags, obj.StaleBit) ~= 0
                obj.seedChanged();
            end
            if ~isempty(obj.Pending)
                call = obj.Pending.Call;
                m = call{1};
                startArg = call{2};
                more = phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value));
                % From, To, Direction and Steps show the values of the call;
                % what was typed there since then goes into it. The Switch
                % box counts as it is now; empty, the run switches nowhere.
                args = call(3:end);
                sw = strtrim(string(obj.Ui.Switch.Value));
                if sw == ""
                    args = dropPair(dropPair(args, "Switch"), "SwitchDirection");
                    extra = dropPair(more, "SwitchDirection");
                else
                    extra = [{"Switch", char(sw)}, more];
                end
                now = obj.boxTexts();
                was = obj.Pending.Boxes;
                if any(now(1:2) ~= was(1:2))
                    args = dropPair(args, "Bounds");
                    bounds = obj.boundsTyped();
                    if ~isempty(bounds)
                        args = [args, {"Bounds", bounds}];
                    end
                end
                if now(3) ~= was(3)
                    args = phasecont.app.RunPanel.mergePairs(args, ...
                        {"Direction", obj.directionValue()});
                end
                if now(4) ~= was(4)
                    args = dropPair(args, "MaxSteps");
                    if now(4) ~= ""
                        args = [args, {"MaxSteps", obj.number(now(4), "Steps")}];
                    end
                end
                if string(obj.Ui.More.Value) ~= obj.Pending.More
                    % A box that was emptied, or that still holds one of the
                    % options the click wrote, was edited: what is gone from it
                    % is left out of the run. A box with only other options,
                    % such as SwitchDirection, adds them to those of the run.
                    old = phasecont.app.RunPanel.parseMore(obj.Pending.More);
                    names = lower(string(more(1:2:end)));
                    had = lower(string(old(1:2:end)));
                    if isempty(names) || any(ismember(setdiff(had, "switchdirection"), names))
                        for k = 1:2:numel(old)
                            args = dropPair(args, old{k});
                        end
                    end
                end
                args = phasecont.app.RunPanel.mergePairs(args, extra);
                return
            end
            args = obj.options();
            text = strtrim(string(obj.Ui.State.Value));
            if text ~= ""
                startArg = phasecont.app.RunPanel.parseState(text);
                p = obj.Studio.Plane.Params(:);
                args = [args, {"Params", cell2struct(num2cell(p), ...
                    cellstr(obj.Model.Parameters(:)), 1)}];
                return
            end
            if obj.Type == "HOM"
                if obj.SeedBranch < 1 || obj.SeedBranch > numel(obj.Branches)
                    error("phasecont:app:noSeed", ...
                        "A HOM run starts at a point of a cycle branch. Click one in the diagram.");
                end
                startArg = obj.Branches{obj.SeedBranch};
                return
            end
            if obj.Type == "LC" && ~isempty(obj.FromRun)
                startArg = obj.FromRun;
                return
            end
            if isempty(obj.Seed)
                error("phasecont:app:noSeed", "%s", obj.noSeedText());
            end
            obj.checkSeed();
            startArg = obj.Seed;
        end

        function text = noSeedText(obj)
            % What to do about a Start with no seed, by the kind of model.
            m = obj.Model;
            plane = obj.Studio.Plane;
            % A cobweb that the window opened lists the fixed points; one that
            % a script made does not.
            listed = ~isempty(plane) && isvalid(plane) && plane.listsPoints();
            why = obj.noStart();
            if why ~= ""
                text = why;
            elseif obj.Refused ~= ""
                text = obj.Refused;
            elseif m.IsDelay
                text = "There is no seed. A delay model has no Points list: type a State, " ...
                    + "or click a labeled point of the diagram.";
            elseif m.IsMap && numel(m.Variables) == 1 && ~listed
                text = "There is no seed. A cobweb has no Points list: set Click to Equilibrium " ...
                    + "under More, click near a fixed point and press Use pick, or type a State.";
            elseif ~isempty(plane) && isvalid(plane) && ~plane.EquilibriaOn
                box = "Find equilibria";
                if m.IsMap
                    box = "Find fixed points";
                end
                text = "There is no seed. " + box + " is off, so the Points list is empty: " ...
                    + "turn it on under More, or type a State.";
            elseif ~isempty(plane) && isvalid(plane) && isempty(plane.AutoEquilibria)
                text = "There is no seed. The Points list is empty: widen the window or press Fit " ...
                    + "until it has a point, or type a State.";
            else
                text = "There is no seed. Pick a row of the Points list or a labeled point of the diagram, or type a State.";
            end
        end

        function bounds = boundsTyped(obj)
            % [From To] of the boxes, or empty when both are empty.
            bounds = [];
            lo = strtrim(string(obj.Ui.From.Value));
            hi = strtrim(string(obj.Ui.To.Value));
            if lo == "" && hi == ""
                return
            end
            if lo == "" || hi == ""
                error("phasecont:app:badOption", ...
                    "Enter both bounds, From and To, or neither.");
            end
            bounds = [obj.number(lo, "From") obj.number(hi, "To")];
            if bounds(1) >= bounds(2)
                error("phasecont:model:badOption", ...
                    "From must be smaller than To, but From is %.15g and To is %.15g.", ...
                    bounds(1), bounds(2));
            end
        end

        function texts = boxTexts(obj)
            % From, To, Direction and Steps as the boxes hold them.
            texts = strtrim([string(obj.Ui.From.Value), string(obj.Ui.To.Value), ...
                string(obj.Ui.Direction.Value), string(obj.Ui.Steps.Value)]);
        end

        function k = startOrigin(obj)
            % The run number of the diagram branch that the next run starts
            % from, or 0.
            k = 0;
            if ~isempty(obj.Pending)
                k = obj.Pending.Run;
            elseif obj.SeedBranch > 0 && obj.SeedBranch <= numel(obj.BranchRuns)
                k = obj.BranchRuns(obj.SeedBranch);
            elseif strtrim(string(obj.Ui.State.Value)) == "" && ~isempty(obj.Seed)
                k = obj.SeedRun;
            end
            if k == 0
                k = NaN;
            end
        end

        function note = endPress(obj, cancelled)
            % A press of the button Diagram ended: the branches of the last
            % press for the same parameter go, when nothing was started from
            % them. NOTE says so, or is "". A press that was cancelled, also
            % one whose run ended just before that, replaces nothing.
            note = "";
            press = obj.Pressing;
            obj.Pressing = [];
            cancelled = cancelled || press.Stopped;
            if isempty(press.Runs)
                return
            end
            gone = ismember(obj.BranchRuns, press.Old);
            n = nnz(gone);
            if ~cancelled && n > 0
                obj.Images = obj.Images([]);
                obj.Branches(gone) = [];
                obj.LastPick = double.empty(1, 0);
                obj.BranchCalls(gone) = [];
                obj.BranchRuns(gone) = [];
                note = sprintf("Replaced the %d branches of the last Diagram press.", n);
                if n == 1
                    note = "Replaced the branch of the last Diagram press.";
                end
            end
            runs = press.Runs;
            if cancelled
                % The older branches stay too, so the next press replaces
                % them all, as after a run that failed.
                runs = [press.Old, press.Runs];
            end
            obj.LastPress = struct("Free", press.Free, "Runs", runs, "Used", false);
        end

        % ---- one press of the button Diagram that follows several runs ----

        function tf = pressIsLong(obj)
            % More than the two halves from one start, so the status says
            % what the whole press did.
            p = obj.Pressing;
            tf = p.Given > 1 || p.Count.Switched + p.Count.Alone + p.Count.OverPoints > 0 ...
                || ~isempty(p.Failed);
        end

        function job = pressNext(obj)
            % The next run of the press, or [] when it has nothing left: the
            % second half of a switched branch, then an equilibrium that is
            % not on a branch of this press, then a branch point.
            job = [];
            if obj.Pressing.Stopped
                return
            end
            if ~isempty(obj.Pressing.Back)
                job = obj.Pressing.Back;
                obj.Pressing.Back = [];
                return
            end
            while ~isempty(obj.Pressing.Starts)
                pt = obj.Pressing.Starts(1);
                obj.Pressing.Starts(1) = [];
                if obj.onDrawn(pt.U, obj.Pressing.Value)
                    obj.Pressing.Count.Same = obj.Pressing.Count.Same + 1;
                elseif obj.Pressing.Count.Followed >= obj.DiagramStarts
                    obj.Pressing.Count.Over = obj.Pressing.Count.Over + 1;
                else
                    obj.Pressing.Count.Followed = obj.Pressing.Count.Followed + 1;
                    word = "equilibrium";
                    if obj.Model.IsMap
                        word = "fixed point";
                    end
                    note = sprintf("%s %d of %d", word, ...
                        obj.Pressing.Given - numel(obj.Pressing.Starts), obj.Pressing.Given);
                    job = struct("Kind", "eq", "Note", note, "Point", pt, "Call", {{}}, "Reach", []);
                    return
                end
            end
            if obj.Pressing.All && ~obj.Pressing.Listed
                obj.Pressing.Points = obj.branchPoints();
                obj.Pressing.Listed = true;
            end
            while ~isempty(obj.Pressing.Points)
                bp = obj.Pressing.Points{1};
                obj.Pressing.Points(1) = [];
                if obj.Pressing.Count.Switched >= obj.DiagramBranchPoints
                    obj.Pressing.Count.OverPoints = obj.Pressing.Count.OverPoints + 1;
                    continue
                end
                job = obj.switchJob(bp);
                if isempty(job)
                    obj.Pressing.Count.Alone = obj.Pressing.Count.Alone + 1;
                else
                    obj.Pressing.Count.Switched = obj.Pressing.Count.Switched + 1;
                    return
                end
            end
        end

        function goOn(obj, job)
            % Start the run JOB of the press. One that cannot start is noted
            % and the one after it is tried; with none left the press ends.
            while ~isempty(job)
                try
                    obj.launch(job);
                    return
                catch err
                    obj.Queue = [];
                    obj.noteFailed(err);
                    job = obj.pressNext();
                end
            end
            obj.Studio.setBusy(false);
            press = obj.Pressing;
            replaced = obj.endPress(false);
            obj.Studio.diagramChanged();
            obj.refreshViews();
            obj.refreshControls();
            obj.drawAll();
            obj.sayPress(press, "done", replaced);
        end

        function launch(obj, job)
            free = obj.Pressing.Free;
            bounds = obj.Pressing.Bounds;
            obj.Pressing.Note = job.Note;
            obj.Pressing.Kind = job.Kind;
            obj.Pressing.Point = job.Point;
            obj.Pressing.Reach = job.Reach;
            obj.Pressing.Halves = uint8(0);
            if job.Kind == "eq"
                obj.setSeed(job.Point);
                obj.setType("EP");
                obj.setFree(free);
                obj.setSwitch("");
                obj.Queue = [-1; bounds(:)];
                obj.startWith(1, bounds);
            else
                obj.clearStart();
                obj.setType("EP");
                obj.setFree(free);
                obj.showSeed();
                obj.Prepared = job.Call;
                done = onCleanup(@() obj.dropPrepared());
                obj.start();
            end
        end

        function dropPrepared(obj)
            obj.Prepared = [];
        end

        function noteFailed(obj, err)
            what = obj.Pressing.Note;
            if what == ""
                what = "the first run";
            end
            obj.Pressing.Held = [];
            whole = phasecont.app.RunPanel.plainError(err, true, "EP");
            said = whole;
            if any(obj.Pressing.Kind == ["switch" "back"])
                obj.Pressing.Whole(end+1) = what + ": " + whole;
                said = shortReason(whole);
            end
            obj.Pressing.Failed(end+1) = what + ": " + said;
        end

        function br = keepSwitched(obj, br, state)
            % Of the run from near a branch point that switched at it, only
            % the switched branch stays, since the followed one is drawn. It
            % goes one way, so a run back through the branch point is queued.
            % A branch that the press has drawn already is dropped.
            reach = obj.Pressing.Reach;
            if numel(br) ~= 2 || ~startsAt(br(2), reach)
                if state ~= "cancelled"
                    obj.Pressing.Count.Alone = obj.Pressing.Count.Alone + 1;
                    obj.Pressing.Count.Switched = obj.Pressing.Count.Switched - 1;
                end
                br = br([]);
                return
            end
            br = br(2);
            if state == "cancelled"
                return
            end
            n = size(br.Alpha, 1);
            drawn = true;
            % Row 1 is the branch point itself, which both branches hold.
            for i = max(min(n, 2), round(n * [1 2] / 3))
                drawn = drawn && obj.onDrawn(br.U(i, :).', br.Alpha(i));
            end
            if drawn
                obj.Pressing.Count.Drawn = obj.Pressing.Count.Drawn + 1;
                br = br([]);
                return
            end
            if obj.endless(br, obj.Pressing.Prior) == "line"
                % The way back would start on the line.
                obj.Pressing.OnLine = true;
                return
            end
            i = min(n, 5);
            way = reach.Alpha - br.Alpha(i);
            % The width of From and To bounds the measure, as in switchAt, so
            % that a small unit of the parameter does not read as standing still.
            width = Inf;
            bounds = lastValue(obj.Pressing.Prior(3:end), "Bounds");
            if numel(bounds) == 2 && bounds(2) > bounds(1)
                width = bounds(2) - bounds(1);
            end
            if abs(way) <= 1e-8 * min(max(1, abs(reach.Alpha)), width)
                du = reach.U - br.U(i, :).';
                way = du(find(abs(du) > 1e-8 * max(1, max(abs(reach.U))), 1));
            end
            extra = {};
            held = obj.Pressing.Held;
            if ~isempty(held) && n > 2 && br.Alpha(n - 2) ~= br.Alpha(n - 1)
                % The switch ran again with a longer step, so its rows at the
                % branch point are small beside the range. A way back from
                % those rows can turn onto the branch it came from. It starts
                % one row before the far end, takes the same step and runs
                % the rows again.
                i = n - 1;
                way = br.Alpha(i - 1) - br.Alpha(i);
                extra = {"Hmax", str2double(sprintf("%.2g", held.Hmax))};
            end
            % Of two rows the second is the far end, which can lie on a bound.
            if n < 3 || isempty(way)
                return
            end
            call = obj.pointCall(br, obj.Pressing.Prior, i, [{"Direction", sign(way)}, extra]);
            obj.Pressing.Back = struct("Kind", "back", "Note", obj.Pressing.Note, ...
                "Point", [], "Call", {call}, "Reach", []);
            % From the first rows of the switched branch the way back can turn
            % onto the branch it came from; it then runs once more from one
            % row before the far end.
            obj.Pressing.Other = cell(1, 0);
            if i < n - 1 && br.Alpha(n - 2) ~= br.Alpha(n - 1)
                obj.Pressing.Other = obj.pointCall(br, obj.Pressing.Prior, n - 1, ...
                    {"Direction", sign(br.Alpha(n - 2) - br.Alpha(n - 1))});
            end
        end

        function tf = repeats(obj, br)
            % Whether the run back BR lies on branches of this press: a third,
            % two thirds and nearly all the way along it.
            tf = isscalar(br) && size(br.Alpha, 1) >= 3;
            if tf
                n = size(br.Alpha, 1);
                for i = max(2, [round(n * [1 2] / 3), n - 1])
                    tf = tf && obj.onDrawn(br.U(i, :).', br.Alpha(i));
                end
            end
        end

        function tf = comesBack(~, br)
            % Whether the switched branch BR, which starts at its branch
            % point, passes that point once more, running the same way, after
            % its parameter turned back twice or more. It has then drawn what
            % lies before the point, which a run back would follow, even when
            % it leaves along the other branch from there.
            tf = false;
            if br.Type ~= "EP" || size(br.U, 1) < 4
                return
            end
            X = [br.U, br.Alpha(:, 1)];
            long = max(X, [], 1) - min(X, [], 1);
            long(~(long > 0)) = 1;
            far = vecnorm((X - X(1, :)) ./ long, 2, 2);
            step = [0; vecnorm(diff(X) ./ long, 2, 2)];
            % The rows that are within one step of the start.
            for i = reshape(find(far(3:end) <= step(3:end)), 1, []) + 2
                if turnsBack(br.Alpha(1:i, 1)) >= 2 && sameWay(br, 1, i)
                    tf = true;
                    return
                end
            end
        end

        function tf = backAgain(obj, call)
            % Start the run back with CALL; TF is false when it cannot start.
            obj.Busy = false;
            try
                obj.launch(struct("Kind", "back", "Note", obj.Pressing.Note, ...
                    "Point", [], "Call", {call}, "Reach", []));
                tf = true;
            catch
                tf = false;
            end
        end

        function call = pointCall(obj, br, call, i, extra)
            % The call CALL of the branch BR, started at its row I with the
            % options EXTRA and without a switch.
            p = br.P;
            p(br.FreeIndex) = br.Alpha(i);
            start = phasecont.Point("U", br.U(i, :).', "P", p, "Label", "EP", ...
                "Iterate", br.Iterate, "Model", obj.Model);
            args = call(3:end);
            for name = ["Params" "Iterate" "Switch"]
                args = dropPair(args, name);
            end
            args = phasecont.app.RunPanel.mergePairs(args, extra);
            call = [{call{1}, start}, args];
        end

        function [call, reach] = switchAt(obj, br, sp, call, i)
            % The call that starts at row I of the branch BR, goes towards
            % its special point SP and switches at the first BP it meets, and
            % in REACH the point that it has to switch at. CALL is empty when
            % the run has no way to go from there.
            reach = [];
            value = sp.P(br.FreeIndex);
            way = value - br.Alpha(i);
            % The width of From and To bounds the measure, so that a small
            % unit of the parameter does not read as standing still.
            width = Inf;
            bounds = lastValue(call(3:end), "Bounds");
            if numel(bounds) == 2 && bounds(2) > bounds(1)
                width = bounds(2) - bounds(1);
            end
            if abs(way) <= 1e-8 * min(max(1, abs(value)), width)
                % The parameter stands still: Direction goes by the first
                % state that moves.
                du = sp.U(:) - br.U(i, :).';
                way = du(find(abs(du) > 1e-8 * max(1, max(abs(sp.U))), 1));
                if isempty(way)
                    call = cell(1, 0);
                    return
                end
            end
            call = obj.pointCall(br, call, i, {"Direction", sign(way), "Switch", 'BP1'});
            reach = struct("Alpha", value, "U", sp.U(:));
        end

        function points = branchPoints(obj)
            % The branch points on the equilibrium branches that this press
            % followed, each place once.
            points = cell(1, 0);
            seen = cell(1, 0);
            for k = find(ismember(obj.BranchRuns, obj.Pressing.Runs))
                br = obj.Branches{k};
                if br.Type ~= "EP" || br.RunBranch == 2
                    continue
                end
                if obj.endless(br, obj.BranchCalls{k}) == "line"
                    % At each of its points the Jacobian is singular, so
                    % nothing can be started from it.
                    obj.Pressing.OnLine = true;
                    continue
                end
                for j = 1:numel(br.Specials)
                    sp = br.Specials(j);
                    if sp.Label ~= "BP"
                        continue
                    end
                    value = sp.P(br.FreeIndex);
                    new = true;
                    for s = 1:numel(seen)
                        new = new && ~(abs(seen{s}(1) - value) <= obj.SameBranch * max(1, abs(value)) ...
                            && obj.sameState(sp.U(:), seen{s}(2:end)));
                    end
                    if new
                        seen{end+1} = [value; sp.U(:)]; %#ok<AGROW>
                        points{end+1} = struct("Branch", k, "Special", j); %#ok<AGROW>
                    end
                end
            end
        end

        function job = switchJob(obj, bp)
            % The run that leaves the branch point BP, from a point of its
            % branch half way to the special point before it or after it;
            % [] when the branch has no such point.
            job = [];
            br = obj.Branches{bp.Branch};
            sp = br.Specials(bp.Special);
            at = [br.Specials.Index];
            from = max([1, at(at < sp.Index)]);
            to = min([size(br.U, 1), at(at > sp.Index)]);
            for i = [round((from + sp.Index) / 2), round((sp.Index + to) / 2)]
                if abs(i - sp.Index) < 2
                    continue
                end
                [call, reach] = obj.switchAt(br, sp, obj.BranchCalls{bp.Branch}, i);
                if ~isempty(call)
                    obj.Pressing.Prior = call;
                    note = sprintf("the branch from the branch point at %s = %.6g", ...
                        obj.Pressing.Free, reach.Alpha);
                    job = struct("Kind", "switch", "Note", note, "Point", [], ...
                        "Call", {call}, "Reach", reach);
                    return
                end
            end
            % Too few rows for a start half way, as when one step covers the
            % range of a parameter in small units: the run of the branch is
            % repeated with a Switch, as after a click on the branch point.
            call = obj.BranchCalls{bp.Branch};
            if all(abs([round((from + sp.Index) / 2), round((sp.Index + to) / 2)] - sp.Index) < 2) ...
                    && ~any(strcmpi("Switch", string(call(3:2:end))))
                count = sum(string({br.Specials(1:bp.Special).Label}) == "BP");
                call = [call, {"Switch", char("BP" + count)}];
                reach = struct("Alpha", sp.P(br.FreeIndex), "U", sp.U(:));
                obj.Pressing.Prior = call;
                note = sprintf("the branch from the branch point at %s = %.6g", ...
                    obj.Pressing.Free, reach.Alpha);
                job = struct("Kind", "switch", "Note", note, "Point", [], ...
                    "Call", {call}, "Reach", reach);
            end
        end

        function tf = onDrawn(obj, u, value)
            % Whether an equilibrium branch of this press passes through the
            % state U at VALUE of its parameter.
            tf = false;
            u = u(:);
            for k = find(ismember(obj.BranchRuns, obj.Pressing.Runs))
                br = obj.Branches{k};
                if br.Type ~= "EP"
                    continue
                end
                d = br.Alpha(:, 1) - value;
                p = br.P;
                p(br.FreeIndex) = value;
                more = cell(1, 0);
                if obj.Model.IsMap && br.Iterate > 1
                    more = {"Iterate", br.Iterate};
                end
                % A branch of one point has no step: find then gives a column,
                % over which for would run once, with an empty i.
                for i = reshape(find(d(1:end-1) .* d(2:end) <= 0), 1, [])
                    t = 0;
                    if d(i + 1) ~= d(i)
                        t = d(i) / (d(i) - d(i + 1));
                    end
                    step = br.U(i + 1, :).' - br.U(i, :).';
                    x = br.U(i, :).' + t * step;
                    % A state farther from the line than its two rows are
                    % from each other is not the one between them.
                    if norm(x - u) > norm(step) && ~obj.sameState(x, u)
                        continue
                    end
                    try
                        found = phasecont.equilibrium(obj.Model, x, "Params", p, more{:});
                        x = found.U(:);
                    catch
                    end
                    if obj.sameState(x, u)
                        tf = true;
                        return
                    end
                end
            end
        end

        function first = firstVisits(obj, br)
            % For each special point of the equilibrium branch BR the number
            % of the first one of its name at its place, within SameBranch:
            % its own number, but for a branch that passes a point again.
            sp = br.Specials;
            first = (1:numel(sp)).';
            if br.Type ~= "EP" || numel(sp) < 2
                return
            end
            label = reshape(string({sp.Label}), [], 1);
            % Read at once: a property read per point through arrayfun takes
            % most of the time on a closed loop with hundreds of points.
            p = [sp.P];
            p = reshape(p(br.FreeIndex, :), [], 1);
            U = reshape([sp.U], [], numel(sp)).';
            long = 1;
            plane = obj.Studio.Plane;
            if ~isempty(plane) && isvalid(plane)
                long = arrayfun(@(v) 1e12 * plane.roundingOf(v), reshape(obj.Model.Variables, 1, []));
            end
            for k = 2:numel(sp)
                j = find(first(1:k-1) == (1:k-1).' & label(1:k-1) == label(k) ...
                    & abs(p(1:k-1) - p(k)) <= obj.SameBranch * max(1, abs(p(k))));
                near = abs(U(j, :) - U(k, :)) ...
                    <= obj.SameBranch * max(max(abs(U(j, :)), abs(U(k, :))), long);
                hit = find(all(near, 2), 1);
                if ~isempty(hit)
                    first(k) = j(hit);
                end
            end
        end

        function tf = closedLoop(obj, br)
            % Whether the equilibrium branch BR went round a closed curve:
            % it passed a special point of its own, or its start, again, after
            % its parameter turned back twice or more in between.
            tf = false;
            N = size(br.U, 1);
            if br.Type ~= "EP" || N < 4
                return
            end
            a = br.Alpha(:, 1);
            sp = br.Specials;
            first = obj.firstVisits(br);
            for k = find(first ~= (1:numel(first)).').'
                i = min(max(sp(first(k)).Index, 1), N);
                j = min(max(sp(k).Index, 1), N);
                % Two branches cross at a BP: there the direction must be
                % the same as well.
                if turnsBack(a(i:j)) >= 2 && (sp(k).Label ~= "BP" || sameWay(br, i, j))
                    tf = true;
                    return
                end
            end
            % A curve with no special point, as with Detect = [] under More.
            tf = obj.backAtStart(br) > 0;
        end

        function row = backAtStart(obj, br)
            % The row of the equilibrium branch BR at which it is back at its
            % start, running the same way, after its parameter turned back
            % twice or more; 0 when it never is.
            row = 0;
            N = size(br.U, 1);
            if br.Type ~= "EP" || N < 4
                return
            end
            a = br.Alpha(:, 1);
            d = a - a(1);
            u0 = br.U(1, :).';
            p = br.P;
            p(br.FreeIndex) = a(1);
            more = cell(1, 0);
            if obj.Model.IsMap && br.Iterate > 1
                more = {"Iterate", br.Iterate};
            end
            for i = reshape(find(d(2:end-1) .* d(3:end) <= 0), 1, []) + 1
                if turnsBack(a(1:i)) < 2 || d(i + 1) == d(i)
                    continue
                end
                step = br.U(i + 1, :).' - br.U(i, :).';
                x = br.U(i, :).' + d(i) / (d(i) - d(i + 1)) * step;
                % The chord between two rows misses the curve by less than
                % their distance in the state and the parameter together.
                if norm(x - u0) > norm([step; d(i + 1) - d(i)]) && ~obj.sameState(x, u0)
                    continue
                end
                try
                    found = phasecont.equilibrium(obj.Model, x, "Params", p, more{:});
                    x = found.U(:);
                catch
                end
                if obj.sameState(x, u0) && sameWay(br, 1, i)
                    row = i + 1;
                    return
                end
            end
        end

        function tf = sameState(obj, x, u)
            % Equal within SameBranch of the larger of the two values and of
            % the length of the axis of the variable.
            tf = true;
            names = obj.Model.Variables;
            for k = 1:numel(names)
                long = 1e12 * obj.Studio.Plane.roundingOf(names(k));
                tf = tf && abs(x(k) - u(k)) <= obj.SameBranch * max([abs(x(k)), abs(u(k)), long]);
            end
        end

        function sayPress(obj, press, state, replaced)
            % The status of a press that ran more than the two halves from
            % one start. The seed is its first equilibrium again, as after a
            % press from that one alone.
            obj.Earlier = "";
            obj.Took = "";
            obj.setSeed(press.First);
            c = press.Count;
            mine = find(ismember(obj.BranchRuns, press.Runs));
            one = "equilibrium";
            many = "equilibria";
            if obj.Model.IsMap
                one = "fixed point";
                many = "fixed points";
            end
            labels = strings(1, 0);
            advice = strings(1, 0);
            warnings = strings(0, 1);
            limit = 0;
            loops = 0;
            points = 0;
            away = strings(1, 0);
            for k = mine
                br = obj.Branches{k};
                if ~isempty(br.Specials)
                    labels = [labels, string({br.Specials.Label})]; %#ok<AGROW>
                end
                [advice(end+1), held] = stopAdvice(br); %#ok<AGROW>
                warnings = [warnings; br.Warnings(~ismember(br.Warnings(:), held))]; %#ok<AGROW>
                if br.Stop == "MaxSteps"
                    [kind, value] = obj.endless(br, obj.BranchCalls{k});
                    if kind ~= ""
                        away(end+1) = kind + " " + value; %#ok<AGROW>
                    elseif obj.closedLoop(br)
                        loops = loops + 1;
                    else
                        limit = limit + 1;
                    end
                end
                points = points + size(br.Alpha, 1);
            end
            where = "";
            if press.InWindow
                where = " of the window";
            end
            text = "Diagram: followed " + counted(c.Followed, one, many) + where + " in " + press.Free;
            if c.Switched > 0
                text = text + " and " + counted(c.Switched, "branch point", "branch points");
            end
            if isempty(mine)
                text = text + ", no branch";
            else
                spec = "no special points on them";
                if ~isempty(labels)
                    spec = strjoin(unique(labels, "stable"), " ");
                end
                text = text + ", " + counted(numel(mine), "branch", "branches") + " with " + spec;
            end
            text = text + ".";
            if state == "cancelled" || press.Stopped
                text = "Cancelled. " + text;
            end
            % In front: the line is cut where the window ends.
            for said = unique(away, "stable")
                part = split(said, " ");
                if part(1) == "line"
                    if press.OnLine
                        % Short, so that the line still shows it at 1100
                        % pixels.
                        text = text + " " + press.Free + " = " + part(2) + " is a line of " ...
                            + many + ": it has no end, and Diagram starts nothing more from it.";
                    else
                        text = text + " " + obj.lineSentence(press.Free, part(2)) + ".";
                    end
                else
                    n = nnz(away == said);
                    text = text + " " + counted(n, "branch runs", "branches run") ...
                        + " off without bound (" + press.Free + " = " + part(2) + " at " ...
                        + plural(n) + " end)" ...
                        + ", so more Steps would not end " + pronoun(n) + ".";
                end
            end
            if ~isempty(away)
                text = text + " Double click the diagram to see all of it.";
            end
            if c.Skipped > 0
                text = text + " " + counted(c.Skipped, one + " was", many + " were") + " not followed.";
            end
            if c.Unswitched
                text = text + " Branches from branch points were not all followed.";
            end
            text = strip(text + " " + replaced);
            if ~isempty(mine) && bitand(obj.Flags, obj.FramedBit) ~= 0
                text = text + " Branches go on past the slider range of " + press.Free ...
                    + "; double click the diagram to see all.";
            end
            if c.Same > 0
                text = text + " " + counted(c.Same, one, many) ...
                    + " found on a branch already drawn (the same within 1e-6), not run again.";
            end
            if c.Drawn > 0
                text = text + " The other branch of " + counted(c.Drawn, "branch point", "branch points") ...
                    + " is drawn already.";
            end
            if c.Half > 0
                text = text + " The run back from " ...
                    + counted(c.Half, "branch point", "branch points") + " turned onto a drawn " ...
                    + "branch, so one side of the new branch may be missing.";
            end
            if c.Over > 0
                text = text + sprintf(" At most %d %s are followed in one press, and %s left " ...
                    + "out: pick one in the Points list, press Use pick in the Run tab, then " ...
                    + "Start.", obj.DiagramStarts, many, counted(c.Over, "more was", "more were"));
            end
            if c.OverPoints > 0
                text = text + sprintf(" At most %d branch points are followed in one press, and " ...
                    + "%s left out: click one in the diagram, then press Start.", ...
                    obj.DiagramBranchPoints, counted(c.OverPoints, "more was", "more were"));
            end
            if c.Alone > 0
                text = text + " The other branch of " + counted(c.Alone, "branch point", "branch points") ...
                    + " could not be followed from there: click that BP in the diagram, then press Start.";
            end
            if ~isempty(press.Failed)
                text = text + " A run failed, " + strjoin(alike(press.Failed), "; ");
                % What comes after starts a sentence of its own.
                if ~endsWith(text, ".")
                    text = text + ".";
                end
            end
            if loops > 0
                text = text + " " + counted(loops, "branch is a closed loop and is complete", ...
                    "branches are closed loops and are complete") + ".";
            end
            if limit > 0
                text = text + " " + counted(limit, "branch", "branches") ...
                    + " stopped at the step limit: raise Steps and press Diagram again.";
            end
            if c.Again > 0
                text = text + " A run that stayed near its start ran again with a larger Hmax.";
            end
            advice = unique(advice(advice ~= ""), "stable");
            text = strjoin([text, reshape(advice, 1, [])], " ");
            for w = phasecont.app.RunPanel.groupWarnings(warnings).'
                said = "Warning: " + w;
                if ~endsWith(w, ".")
                    said = said + ".";
                end
                text = text + " " + said;
            end
            obj.Progress = points;
            obj.setStatus(strip(press.Said + " " + text));
            obj.addToTooltip(press.Whole);
        end

        function addToTooltip(obj, whole)
            % The status line's tooltip is its text; a failed switch adds
            % WHOLE, what the line leaves out.
            if isempty(whole)
                return
            end
            line = findall(obj.Studio.Figure, "Tag", "pc-status");
            if isscalar(line)
                line.Tooltip = char(strjoin([obj.Studio.Status, whole], newline));
            end
        end

        function fillState(obj)
            % A delay model has no Points list: without a seed the State box
            % shows the Initial values, where they can be changed.
            m = obj.Model;
            if ~m.IsDelay || ~isempty(obj.Seed) || ~isempty(obj.Pending) || obj.SeedBranch > 0 ...
                    || strtrim(string(obj.Ui.State.Value)) ~= "" || ~all(isfinite(m.Init))
                return
            end
            obj.Ui.State.Value = char(strjoin(arrayfun(@phasecont.app.RunPanel.numText, ...
                m.Init(:).', UniformOutput = false), ' '));
        end

        function at = labelAnchor(obj, at)
            % The point of the label of a special point that holds AT, else
            % AT: a click on a label is a click on its point. A label in axes
            % that are not laid out yet seems to cover the whole range, and so
            % can a label that is not drawn yet, which reads [0 0 1 1] or else
            % large: neither that nor three times the size that placeLabels
            % counts for it is believed.
            [wide, laidOut] = obj.plotSize();
            if ~laidOut
                return
            end
            px = wide ./ [diff(obj.Ui.Axes.XLim), diff(obj.Ui.Axes.YLim)];
            for t = findobj(obj.Ui.Axes, "Tag", "pc-diagram-label").'
                e = t.Extent;
                fits = ~isequal(e, [0 0 1 1]) ...
                    && all(e(3:4) .* px <= 3 * [8 * strlength(string(t.String)) + 2, 16]);
                if fits && at(1) >= e(1) && at(1) <= e(1) + e(3) && at(2) >= e(2) && at(2) <= e(2) + e(4)
                    at = t.UserData(1:2);
                    return
                end
            end
        end

        function askClear(obj)
            % The Clear button: it asks when a branch is in no session file.
            if obj.Studio.mayDiscard("The diagram has branches that are not in a saved session. " ...
                    + "Clear the diagram and discard them?") && isvalid(obj)
                obj.clearDiagram();
            end
        end

        function [keys, labels] = axisChoices(obj)
            % The y axes the diagram offers: each variable, the norm and, with
            % a branch of cycles in view, their period and frequency.
            keys = [obj.Model.Variables(:); "norm"].';
            labels = keys;
            lc = cellfun(@(b) b.Type == "LC" && isscalar(b.Free) && b.Free == obj.DiagramFree, ...
                obj.Branches);
            if any(lc)
                [per, freq] = obj.periodKeys();
                keys = [keys per freq];
                labels = [labels per, freq + " (1/T)"];
            end
        end

        function [per, freq] = periodKeys(obj)
            per = "period";
            freq = "frequency";
            if any(obj.Model.Variables == per)
                per = "orbit period";
            end
            if any(obj.Model.Variables == freq)
                freq = "orbit frequency";
            end
        end

        function way = cycleAxis(obj)
            % "period" or "frequency" when the y axis shows that, else "".
            [per, freq] = obj.periodKeys();
            way = "";
            if obj.YAxis == per
                way = "period";
            elseif obj.YAxis == freq
                way = "frequency";
            end
        end

        function offerAxes(obj)
            % The box over the diagram lists what can be drawn now.
            [keys, labels] = obj.axisChoices();
            if obj.cycleAxis() ~= "" && ~any(keys == obj.YAxis)
                obj.YAxis = obj.Model.Variables(1);
            end
            box = obj.Ui.YBox;
            box.ItemsData = [];
            box.Items = cellstr(labels);
            if ~isequal(keys, labels)
                box.ItemsData = cellstr(keys);
            end
            box.Value = char(obj.YAxis);
        end

        function T = periodAt(~, br, sp)
            % The period at the special point SP of a branch of cycles.
            if isfield(sp.Data, "period") && ~isempty(sp.Data.period)
                T = sp.Data.period;
            else
                T = br.Period(sp.Index);
            end
        end

        function takeMarks(obj, values)
            obj.Marks = values;
            obj.MarkCache = cell(1, 0);
        end

        function found = marksOf(obj, br)
            % Where the branch BR passes the values of Marks: FOUND has the
            % points in At and the values at which Newton's method failed in
            % Failed. An equilibrium is solved at the value, a delay model
            % interpolated, and a cycle is its nearest computed point.
            for k = 1:numel(obj.MarkCache)
                if obj.MarkCache{k}.Br == br
                    found = obj.MarkCache{k};
                    return
                end
            end
            at = cell(1, 0);
            failed = zeros(1, 0);
            a = br.Alpha(:, 1);
            cycle = br.Type == "LC";
            for v = obj.Marks
                d = a - v;
                i = find(d(1:end-1) .* d(2:end) < 0 | d(2:end) == 0);
                if ~isempty(d) && d(1) == 0
                    i = [1; i]; %#ok<AGROW>
                end
                % Steps that pass the value one after another are one mark.
                if ~isempty(i)
                    i = i([true; diff(i) > 1]);
                end
                for j = reshape(i(1:numel(i) * (numel(a) > 1)), 1, [])
                    t = 0;
                    if d(j + 1) ~= d(j)
                        t = d(j) / (d(j) - d(j + 1));
                    end
                    row = j + (t > 0.5);
                    m = struct("Value", v, "Row", row, "X", a(row), "State", br.U(row, :), ...
                        "Point", [], "Cycle", cycle);
                    if ~cycle
                        step = br.U(j + 1, :) - br.U(j, :);
                        x = br.U(j, :) + t * step;
                        m.X = v;
                        m.State = x;
                        if ~obj.Model.IsDelay
                            p = br.P;
                            p(br.FreeIndex) = v;
                            more = cell(1, 0);
                            if obj.Model.IsMap && br.Iterate > 1
                                more = {"Iterate", br.Iterate};
                            end
                            try
                                m.Point = phasecont.equilibrium(obj.Model, x.', "Params", p, more{:});
                                m.State = m.Point.U(:).';
                            catch
                                failed(end+1) = v; %#ok<AGROW>
                                continue
                            end
                            % Newton may run off to another equilibrium.
                            if norm(m.State - x) > norm(step) && ~obj.sameState(x, m.State)
                                failed(end+1) = v; %#ok<AGROW>
                                continue
                            end
                        end
                    end
                    at{end+1} = m; %#ok<AGROW>
                end
            end
            found = struct("Br", br, "At", {at}, "Failed", failed);
            obj.MarkCache{end+1} = found;
        end

        function drawMarks(obj, k, br, color)
            found = obj.marksOf(br);
            way = obj.cycleAxis();
            for j = 1:numel(found.At)
                m = found.At{j};
                if way == ""
                    [y, low] = obj.reduce(br, m.State);
                else
                    y = br.Period(m.Row);
                    if way == "frequency"
                        y = 1 / y;
                    end
                    low = NaN;
                end
                for v = [y low(~isnan(low))]
                    line(obj.Ui.Axes, m.X, v, Marker = "d", MarkerSize = 9, LineStyle = "none", ...
                        LineWidth = 1.5, Color = color, Tag = "pc-diagram-mark", ...
                        PickableParts = "none", HitTest = "off");
                    obj.Marked{end+1} = struct("Branch", k, "X", m.X, "Y", v, "Mark", m);
                end
            end
        end

        function text = marksText(obj)
            % What the box Marks did, for the status line.
            if isempty(obj.Marks)
                text = "Marks taken off the diagram.";
                return
            end
            name = obj.DiagramFree;
            mine = obj.Branches(cellfun(@(b) ~isempty(b.Alpha) && isscalar(b.Free) ...
                && b.Free == name && any(b.Type == ["EP" "LC"]), obj.Branches));
            if obj.View ~= "branches"
                text = "Marks show in the view of the branches, not in a parameter plane.";
                return
            elseif isempty(mine)
                text = "The marks show when a branch is in the diagram.";
                return
            end
            passed = zeros(1, 0);
            failed = zeros(1, 0);
            near = strings(1, 0);
            for k = 1:numel(mine)
                found = obj.marksOf(mine{k});
                failed = [failed found.Failed]; %#ok<AGROW>
                for j = 1:numel(found.At)
                    m = found.At{j};
                    passed(end+1) = m.Value; %#ok<AGROW>
                    if m.Cycle && m.X ~= m.Value
                        near(end+1) = sprintf("%.6g for %.6g", m.X, m.Value); %#ok<AGROW>
                    end
                end
            end
            listed = @(v) strjoin(compose("%.6g", v), ", ");
            text = "";
            marked = obj.Marks(ismember(obj.Marks, passed));
            if ~isempty(marked)
                text = "Marked " + name + " = " + listed(marked) + "; click a mark to move the plane there.";
            end
            missed = obj.Marks(~ismember(obj.Marks, [passed failed]));
            if ~isempty(missed)
                text = text + " No branch passes " + name + " = " + listed(missed) + ".";
            end
            if ~isempty(failed)
                text = text + " Newton's method failed on a branch at " + name + " = " ...
                    + listed(unique(failed)) + ", so it has no mark there.";
            end
            if ~isempty(near)
                text = text + " On a branch of cycles a mark is its nearest computed point (" ...
                    + name + " = " + strjoin(near, ", ") + ").";
            end
            if obj.Model.IsDelay && ~isempty(marked)
                text = text + " The marks of a delay model are interpolated between computed points.";
            end
            text = strip(text);
        end

        function askDelete(obj)
            % The Delete branch button: it takes the branch of the last click
            % and asks when that would lose an unsaved branch.
            k = obj.PickedBranch;
            if k < 1 || k > numel(obj.Branches)
                obj.setStatus("Click a point of a branch in the diagram first, then press Delete branch.");
                return
            end
            if obj.Studio.mayDiscard(sprintf("Branch %d is not in a saved session. " ...
                    + "Delete it?", k)) && isvalid(obj)
                obj.deleteBranch(k);
            end
        end

        function showWarnings(obj)
            % The button Warnings: every warning of the branches in the
            % diagram, in a window of its own.
            obj.closeWarnings();
            lines = strings(0, 1);
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if ~isempty(br.Warnings)
                    lines = [lines; sprintf("Branch %d (%s in %s):", k, br.Type, ...
                        strjoin(br.Free, ", ")); ...
                        phasecont.app.RunPanel.windowWords(br.Warnings(:)); ""]; %#ok<AGROW>
                end
            end
            fig = obj.Studio.Figure;
            at = fig.Position;
            f = uifigure(Name = "Warnings of the diagram", Tag = "pc-run-warnings-window", ...
                Position = [at(1) + 40, at(2) + 40, 640, 360], Visible = fig.Visible, ...
                WindowStyle = "normal");
            if isprop(f, "Theme") && ~isempty(fig.Theme)
                f.Theme = fig.Theme;
            end
            g = uigridlayout(f, [1 1]);
            uitextarea(g, Value = cellstr(lines), Editable = "off", ...
                Tag = "pc-run-warnings-list");
            obj.WarningFigure = f;
            obj.Studio.adoptFigure(f);
        end

        function closeWarnings(obj)
            f = obj.WarningFigure;
            obj.WarningFigure = [];
            if ~isempty(f) && isvalid(f)
                delete(f);
            end
        end

        function points = imagesOf(obj, br)
            % mapImages of BR, computed once: it calls the model at every
            % row, and the diagram is drawn again at every click.
            for k = 1:numel(obj.Images)
                if obj.Images(k).Branch == br
                    points = obj.Images(k).Points;
                    return
                end
            end
            points = phasecont.internal.mapImages(br);
            if ~isempty(points)
                obj.ImagesComputed = obj.ImagesComputed + 1;
                obj.Images(end+1) = struct("Branch", br, "Points", points);
            end
        end

        function checkSeed(obj)
            label = obj.Seed.Label;
            switch obj.Type
                case "LC"
                    need = ["H" "PD"];
                    what = "A cycle run starts at an H point (or a PD point of a cycle branch)";
                    hint = "an H label";
                case {"LP", "H", "LPC", "PD", "NS"}
                    need = obj.Type;
                    what = sprintf("%s %s curve starts at %s %s point", article(obj.Type), ...
                        obj.Type, lower(article(obj.Type)), obj.Type);
                    hint = lower(article(obj.Type)) + " " + obj.Type + " label";
                otherwise
                    return
            end
            if ~any(label == need)
                error("phasecont:app:badSeed", ...
                    "%s, and the seed is %s. Click %s in the diagram.", what, label, hint);
            end
        end

        function keys = viewKeys(obj)
            % The "p|q" keys of the curves in Branches, one for each pair of
            % free parameters, in the order they first appear.
            keys = strings(1, 0);
            sets = strings(0, 2);
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if phasecont.app.RunPanel.isCurveType(br.Type) && numel(br.Free) == 2
                    s = sort(br.Free(:).');
                    if isempty(sets) || ~any(all(sets == s, 2))
                        sets(end+1, :) = s; %#ok<AGROW>
                        keys(end+1) = br.Free(1) + "|" + br.Free(2); %#ok<AGROW>
                    end
                end
            end
        end

        function key = viewKeyFor(obj, free)
            % The view key for the free parameters FREE: the existing one
            % with the same two parameters, else FREE(1)|FREE(2).
            key = free(1) + "|" + free(2);
            for k = obj.viewKeys()
                parts = split(k, "|");
                if all(sort(parts(:)) == sort(free(:)))
                    key = k;
                    return
                end
            end
        end

        function names = branchParameters(obj)
            % The free parameters of the equilibrium and cycle branches, in
            % the order they first appear.
            names = strings(1, 0);
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if ~isempty(br.Alpha) && isscalar(br.Free) && any(br.Type == ["EP" "LC"]) ...
                        && ~any(names == br.Free)
                    names(end+1) = br.Free; %#ok<AGROW>
                end
            end
        end

        function chooseView(obj, key)
            % The view box: a parameter of the branches, or setView.
            if startsWith(key, "par:")
                obj.showParameter(extractAfter(key, "par:"));
            else
                obj.setView(key);
            end
        end

        function refreshViews(obj)
            % The items of the view box: Branches (one entry for each free
            % parameter when the branches have more than one) and one entry
            % for each pair of free parameters of the curves.
            held = obj.holdTicks(); %#ok<NASGU>
            obj.offerAxes();
            keys = obj.viewKeys();
            if ~any(obj.View == ["branches" keys])
                obj.View = "branches";
            end
            box = obj.Ui.ViewBox;
            items = {'Branches'};
            data = {'branches'};
            names = obj.branchParameters();
            if numel(names) > 1
                items = cell(1, 0);
                data = cell(1, 0);
                if ~any(names == obj.DiagramFree)
                    items = {'Branches'};
                    data = {'branches'};
                end
                for name = names
                    items{end+1} = char("Branches in " + name); %#ok<AGROW>
                    if name == obj.DiagramFree
                        data{end+1} = 'branches'; %#ok<AGROW>
                    else
                        data{end+1} = char("par:" + name); %#ok<AGROW>
                    end
                end
            end
            for k = keys
                parts = split(k, "|");
                items{end+1} = char("(" + parts(1) + ", " + parts(2) + ")"); %#ok<AGROW>
                data{end+1} = char(k); %#ok<AGROW>
            end
            box.Items = items;
            box.ItemsData = data;
            box.Value = char(obj.View);
            if ~obj.Busy
                box.Enable = matlab.lang.OnOffSwitchState(~isempty(keys) || numel(names) > 1);
            end
            % The y axis of a parameter plane is a parameter.
            obj.Ui.YBox.Enable = matlab.lang.OnOffSwitchState(obj.View == "branches");
        end

        function checkBranch(obj, k)
            if k > numel(obj.Branches)
                have = sprintf("are %d branches", numel(obj.Branches));
                if isscalar(obj.Branches)
                    have = "is 1 branch";
                end
                error("phasecont:app:badPoint", "There %s, not %d.", have, k);
            end
        end

        function requireIdle(obj)
            if obj.Busy
                error("phasecont:app:busy", ...
                    "A run is going. Cancel it or wait for it to end.");
            end
            if ~isempty(obj.Studio) && isvalid(obj.Studio)
                obj.Studio.requireIdle("run");
            end
        end

        function d = directionValue(obj)
            d = 1;
            if string(obj.Ui.Direction.Value) == "-1"
                d = -1;
            end
        end

        function v = number(~, text, name)
            % str2double reads "0,5" as 5.
            if contains(string(text), ",")
                error("phasecont:app:badOption", ...
                    "%s takes a point for decimals, not a comma: ""%s"".", name, string(text));
            end
            v = str2double(string(text));
            if ~isfinite(v)
                error("phasecont:app:badOption", "%s must be a finite number, not ""%s"".", name, string(text));
            end
        end

        function setStatus(obj, text)
            obj.Studio.setStatus(text);
        end

        % ---- building ----

        function buildRunTab(obj, tab)
            delete(tab.Children);
            g = uigridlayout(tab, [9 8]);
            g.Padding = [6 3 6 3];
            g.RowSpacing = 2;
            g.ColumnSpacing = 4;
            g.RowHeight = repmat({22}, 1, 9);
            g.ColumnWidth = {0, 0, 44, "1x", 44, "1x", 44, "1x"};
            ui = struct();
            % Cells are placed in columns 1 to 6 and moved two columns right
            % at the end, behind two empty columns. The plane controls sit in
            % a grid of their own and the older tests look for a control by
            % (row, column) over the whole window, so these positions must not
            % read as theirs.
            lbl(g, 1, 1, "Seed");
            ui.Seed = uilabel(g, Text = 'none', Tag = "pc-run-seed", WordWrap = "off");
            ui.Seed.Layout.Row = 1;
            ui.Seed.Layout.Column = [2 4];
            ui.Use = uibutton(g, Text = "Use pick", Tag = "pc-run-use", ...
                Tooltip = "Take the equilibrium picked in the Points list as the seed", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.useSelection()));
            ui.Use.Layout.Row = 1;
            ui.Use.Layout.Column = [5 6];
            lbl(g, 2, 1, "Type");
            types = cellstr(defaultTypes(obj.Model));
            ui.Type = uidropdown(g, Items = types, Value = 'EP', Tag = "pc-run-type", ...
                Tooltip = "EP: branch of equilibria. LC: cycles from an H point. LP, H, LPC, PD, NS, HOM: curves in two parameters", ...
                ValueChangedFcn = @(s, ~) obj.guard(@() obj.setType(string(s.Value))));
            ui.Type.Layout.Row = 2;
            ui.Type.Layout.Column = 2;
            lbl(g, 2, 3, "Free");
            params = cellstr(obj.Model.Parameters(:)');
            if isempty(params)
                params = {'-'};
            end
            ui.Free = uidropdown(g, Items = params, Value = params{1}, Tag = "pc-run-free", ...
                ValueChangedFcn = @(s, ~) obj.guard(@() obj.setFree(string(s.Value))));
            ui.Free.Layout.Row = 2;
            ui.Free.Layout.Column = 4;
            lbl(g, 2, 5, "Dir");
            ui.Direction = uidropdown(g, Items = {'+1', '-1'}, Value = '+1', Tag = "pc-run-direction");
            ui.Direction.Layout.Row = 2;
            ui.Direction.Layout.Column = 6;
            lbl(g, 3, 1, "Free 2");
            ui.Free2 = uidropdown(g, Items = [{'-'}, params], Value = '-', Tag = "pc-run-free2", ...
                Tooltip = "The second free parameter of a curve type (no default)", ...
                ValueChangedFcn = @(s, ~) obj.guard(@() obj.setFree2(string(s.Value))));
            ui.Free2.Layout.Row = 3;
            ui.Free2.Layout.Column = 2;
            lbl(g, 3, 3, "From");
            ui.From = uieditfield(g, "text", Tag = "pc-run-from", Placeholder = "none", ...
                Tooltip = "Lower bound of the parameter (of the second one on a curve)");
            ui.From.Layout.Row = 3;
            ui.From.Layout.Column = 4;
            lbl(g, 3, 5, "To");
            ui.To = uieditfield(g, "text", Tag = "pc-run-to", Placeholder = "none", ...
                Tooltip = "Upper bound of the parameter (of the second one on a curve)");
            ui.To.Layout.Row = 3;
            ui.To.Layout.Column = 6;
            lbl(g, 4, 1, "Steps");
            ui.Steps = uieditfield(g, "text", Tag = "pc-run-steps", Placeholder = "default", ...
                Tooltip = sprintf("MaxSteps: most steps per branch. The button Diagram " ...
                + "takes up to %d when this box is empty.", obj.DiagramSteps));
            ui.Steps.Layout.Row = 4;
            ui.Steps.Layout.Column = 2;
            lbl(g, 4, 3, "NTST");
            ui.Ntst = uieditfield(g, "text", Value = '40', Tag = "pc-run-ntst", ...
                Tooltip = "Mesh intervals of a cycle run (Type LC)");
            ui.Ntst.Layout.Row = 4;
            ui.Ntst.Layout.Column = 4;
            lbl(g, 4, 5, "NCOL");
            ui.Ncol = uieditfield(g, "text", Value = '4', Tag = "pc-run-ncol", ...
                Tooltip = "Collocation points per interval of a cycle run (Type LC)");
            ui.Ncol.Layout.Row = 4;
            ui.Ncol.Layout.Column = 6;
            lbl(g, 5, 1, "Switch");
            ui.Switch = uieditfield(g, "text", Tag = "pc-run-switch", Placeholder = "BP1", ...
                Tooltip = "Switch at a special point, like BP1 (a map PD1, a delay cycle BPC1)", ...
                ValueChangedFcn = @(~, ~) obj.guard(@() obj.showSeed()));
            ui.Switch.Layout.Row = 5;
            ui.Switch.Layout.Column = 2;
            lbl(g, 5, 3, "Index");
            ui.Index = uieditfield(g, "text", Tag = "pc-run-index", Placeholder = "HOM", ...
                Tooltip = "Point of the cycle branch a HOM run starts from");
            ui.Index.Layout.Row = 5;
            ui.Index.Layout.Column = 4;
            lbl(g, 5, 5, "State");
            ui.State = uieditfield(g, "text", Tag = "pc-run-state", ...
                Placeholder = char(strjoin(obj.Model.Variables, " ")), ...
                Tooltip = "Start from this state instead of the seed (a delay model starts here)", ...
                ValueChangedFcn = @(~, ~) obj.guard(@() obj.stateEdited()));
            ui.State.Layout.Row = 5;
            ui.State.Layout.Column = 6;
            lbl(g, 6, 1, "Roots N");
            ui.RootsN = uieditfield(g, "text", Tag = "pc-run-rootsn", Placeholder = "delay", ...
                Tooltip = "Delay model: the degree of the approximation that finds the characteristic roots, for example 30");
            ui.RootsN.Layout.Row = 6;
            ui.RootsN.Layout.Column = 2;
            lbl(g, 6, 3, "ReMin");
            ui.ReMin = uieditfield(g, "text", Tag = "pc-run-remin", Placeholder = "delay", ...
                Tooltip = "Delay model: the smallest real part of the characteristic roots to look for, below 0");
            ui.ReMin.Layout.Row = 6;
            ui.ReMin.Layout.Column = 4;
            lbl(g, 7, 1, "More");
            ui.More = uieditfield(g, "text", Tag = "pc-run-more", ...
                Placeholder = "Hmax = 0.5, MaxNewton = 15", ...
                Tooltip = "Further options of phasecont.continuation as Name = value pairs; " ...
                + "a delay cycle takes Floquet = struct(NHist = 12, Count = 4)");
            ui.More.Layout.Row = 7;
            ui.More.Layout.Column = [2 4];
            lbl(g, 7, 5, "Marks");
            ui.Marks = uieditfield(g, "text", Tag = "pc-run-marks", Placeholder = "values", ...
                Tooltip = "Parameter values to mark on each branch, like 0.5 1 1.5; a click on a mark moves the plane there.", ...
                ValueChangedFcn = @(s, ~) obj.guard(@() obj.setMarks(string(s.Value))));
            ui.Marks.Layout.Row = 7;
            ui.Marks.Layout.Column = 6;
            ui.Start = uibutton(g, Text = "Start", Tag = "pc-run-start", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.pressStart()));
            ui.Start.Layout.Row = 8;
            ui.Start.Layout.Column = [1 2];
            ui.Cancel = uibutton(g, Text = "Cancel", Tag = "pc-run-cancel", Enable = "off", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.cancel()));
            ui.Cancel.Layout.Row = 8;
            ui.Cancel.Layout.Column = [3 4];
            ui.Progress = uilabel(g, Text = '', Tag = "pc-run-progress");
            ui.Progress.Layout.Row = 8;
            ui.Progress.Layout.Column = [5 6];
            % In the same place: the count of the run that goes, and after
            % it the warnings of the branches.
            ui.Warn = uibutton(g, Text = "Warnings", Tag = "pc-run-warnings", Visible = "off", ...
                Tooltip = "All warnings of the branches in the diagram", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.showWarnings()));
            ui.Warn.Layout.Row = 8;
            ui.Warn.Layout.Column = [5 6];
            ui.Delete = uibutton(g, Text = "Delete branch", Tag = "pc-diagram-delete", ...
                Enable = "off", Tooltip = "Click a point of a branch in the diagram first", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.askDelete()));
            ui.Delete.Layout.Row = 6;
            ui.Delete.Layout.Column = [5 6];
            ui.FromRun = uibutton(g, Text = "From run", Tag = "pc-run-from-run", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.fromRun()));
            ui.FromRun.Layout.Row = 9;
            ui.FromRun.Layout.Column = [1 2];
            ui.Export = uibutton(g, Text = "Export numbers", Tag = "pc-diagram-export", ...
                Tooltip = "The branches of the diagram as numbers, to a CSV file or the workspace", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.exportNumbers()));
            ui.Export.Layout.Row = 9;
            ui.Export.Layout.Column = [3 4];
            for h = g.Children.'
                h.Layout.Column = h.Layout.Column + 2;
            end
            obj.Ui = ui;
            obj.Offered = defaultTypes(obj.Model);

            function lbl(parent, row, col, text)
                l = uilabel(parent, Text = char(text), HorizontalAlignment = "right");
                l.Layout.Row = row;
                l.Layout.Column = col;
            end
        end

        function buildDiagram(obj, host)
            ui = obj.Ui;
            ui.Axes = host.Axes;
            ui.YBox = host.VarBox;
            ui.Clear = host.ClearButton;
            ui.Hint = host.Hint;
            ui.ViewBox = host.ViewBox;
            ui.Key = host.Key;
            ui.Grid = host.Grid;
            cla(ui.Axes);
            names = cellstr([obj.Model.Variables(:); "norm"]');
            % The box may hold the keys of a cycle branch of another model.
            ui.YBox.ItemsData = [];
            ui.YBox.Items = names;
            ui.YBox.Value = names{1};
            ui.YBox.ValueChangedFcn = @(s, ~) obj.guard(@() obj.setYAxis(string(s.Value)));
            ui.Clear.ButtonPushedFcn = @(~, ~) obj.guard(@() obj.askClear());
            ui.ViewBox.ValueChangedFcn = @(s, ~) obj.guard(@() obj.chooseView(string(s.Value)));
            ui.Hint.Text = 'Click a point';
            ui.Hint.Tooltip = 'Click a point to move the plane there.';
            ui.Axes.ButtonDownFcn = @(~, ev) obj.guard(@() obj.onAxesClick(ev));
            ui.Axes.HitTest = "on";
            % No tool of MATLAB here: one left on takes the clicks away.
            ui.Axes.Toolbar.Visible = "off";
            xlabel(ui.Axes, obj.Free, Interpreter = "none");
            ylabel(ui.Axes, obj.Model.Variables(1), Interpreter = "none");
            title(ui.Axes, "Bifurcation diagram");
            obj.Ui = ui;
        end

        function refreshControls(obj)
            if isscalar(obj.Model) && ~isvalid(obj.Model)
                return
            end
            held = obj.holdTicks(); %#ok<NASGU>
            ui = obj.Ui;
            idle = ~obj.Busy;
            on = matlab.lang.OnOffSwitchState(idle);
            for name = ["Use" "Type" "Free" "Direction" "From" "To" "Steps" "More" "State" "Marks"]
                ui.(name).Enable = on;
            end
            type = obj.Type;
            m = obj.Model;
            flag = @(tf) matlab.lang.OnOffSwitchState(idle && tf);
            ui.Ntst.Enable = flag(type == "LC");
            ui.Ncol.Enable = flag(type == "LC");
            ui.Free2.Enable = flag(phasecont.app.RunPanel.isCurveType(type));
            ui.Index.Enable = flag(type == "HOM");
            ui.Switch.Enable = flag(takesSwitch(m, type));
            ui.RootsN.Enable = flag(m.IsDelay && any(type == ["EP" "H"]));
            ui.ReMin.Enable = flag(m.IsDelay && any(type == ["EP" "H"]));
            why = obj.noStart();
            ui.Start.Enable = matlab.lang.OnOffSwitchState(idle && why == "");
            ui.Start.Tooltip = char(why);
            ui.Cancel.Enable = matlab.lang.OnOffSwitchState(obj.Busy);
            ui.YBox.Enable = matlab.lang.OnOffSwitchState(obj.View == "branches");
            ui.Clear.Enable = on;
            why = obj.noFromRun();
            ui.FromRun.Enable = flag(why == "");
            if why == ""
                why = "Start a cycle branch from the last forward run of the plane, " ...
                    + "once the run has settled on the cycle.";
            end
            ui.FromRun.Tooltip = char(why);
            ui.Export.Enable = flag(~isempty(obj.Branches));
            if isempty(obj.Branches)
                ui.Export.Tooltip = 'There is no branch yet: press Start or Diagram first';
            else
                ui.Export.Tooltip = 'The branches of the diagram as numbers, to a CSV file or the workspace';
            end
            picked = obj.PickedBranch >= 1 && obj.PickedBranch <= numel(obj.Branches);
            ui.Delete.Enable = flag(picked);
            tip = "Click a point of a branch in the diagram first";
            if picked
                tip = sprintf("Delete branch %d, the one of the last click", obj.PickedBranch);
            end
            if picked && obj.Busy
                tip = "Not while a run goes: press Cancel to stop it";
            end
            ui.Delete.Tooltip = char(tip);
            n = sum(cellfun(@(b) numel(b.Warnings), obj.Branches));
            ui.Warn.Visible = matlab.lang.OnOffSwitchState(idle && n > 0);
            ui.Warn.Text = sprintf('Warnings (%d)', n);
            if ~obj.Busy
                ui.Progress.Text = '';
            end
        end

        function showSeed(obj)
            pt = obj.Seed;
            n = numel(obj.Model.Variables);
            if ~isempty(obj.Pending)
                call = obj.Pending.Call;
                from = "the start state";
                if isa(call{2}, "phasecont.Point")
                    from = "the " + call{2}.Label + " point";
                end
                sw = strtrim(string(obj.Ui.Switch.Value));
                if sw == ""
                    at = "no switch";
                else
                    at = "switch at " + sw;
                end
                if isempty(obj.Pending.Reach)
                    text = char("repeat the run from " + from + ", " + at);
                else
                    text = char(sprintf("run from a point of branch %d before the BP, ", ...
                        obj.Pending.Reach.Branch) + at);
                end
            elseif obj.SeedBranch > 0
                text = sprintf('point %d of cycle branch %d', obj.SeedIndex, obj.SeedBranch);
            elseif ~isempty(obj.FromRun)
                text = sprintf('the last run, t from %.6g to %.6g', obj.FromRun.T(1), obj.FromRun.T(end));
            elseif strtrim(string(obj.Ui.State.Value)) ~= ""
                text = 'the State below';
            elseif isempty(pt)
                text = 'none';
                why = obj.noStart();
                if why ~= ""
                    text = char("none. " + why);
                end
            else
                u = pt.U(:).';
                if numel(u) > n
                    u = u(1:n);
                end
                text = char(pt.Label + ": " + strjoin(obj.Model.Variables(:).' + "=" ...
                    + compose("%.4g", u), ", ") + obj.typeSuffix(pt));
            end
            obj.Ui.Seed.Text = text;
            obj.Ui.Seed.Tooltip = text;
        end

        function s = typeSuffix(~, pt)
            s = "";
            if pt.Label == "EP"
                % At a bifurcation value the Jacobian is singular, and the
                % type says so: MATLAB need not.
                quiet = warning("off", "MATLAB:nearlySingularMatrix");
                back = onCleanup(@() warning(quiet));
                try
                    t = pt.Type;
                    if ~isempty(t) && strlength(string(t)) > 0
                        s = " (" + string(t) + ")";
                    end
                catch
                    s = "";
                end
            end
        end

        function guard(obj, action)
            % Run a callback body; a failure goes to the status line.
            if isscalar(obj.Model) && ~isvalid(obj.Model)
                obj.setStatus("The model of this window was deleted. Open a model to go on.");
                return
            end
            try
                action();
            catch err
                if isvalid(obj) && ~isempty(obj.Studio) && isvalid(obj.Studio)
                    obj.setStatus(phasecont.app.RunPanel.plainError(err, true, obj.Type));
                    obj.refreshControls();
                end
            end
        end

        % ---- the run ----

        function startTimer(obj)
            obj.stopTimer();
            obj.Timer = timer(ExecutionMode = "fixedSpacing", Period = obj.Ticks, ...
                StartDelay = obj.FirstTick, BusyMode = "drop", Tag = "pc-run-timer", ...
                TimerFcn = @(~, ~) obj.tick(), ErrorFcn = @(~, ~) []);
            start(obj.Timer);
        end

        function stopTimer(obj)
            t = obj.Timer;
            obj.Timer = [];
            if isa(t, "timer") && isvalid(t)
                stop(t);
                delete(t);
            end
        end

        function finishRun(obj)
            run = obj.Current;
            state = run.State;
            call = run.Call;
            br = run.result();
            % A run that was cancelled before its first point (a delay run
            % can be) has nothing to draw, save or export.
            br = br(arrayfun(@(b) ~isempty(b.Alpha), br));
            kind = "eq";
            if ~isempty(obj.Pressing)
                kind = obj.Pressing.Kind;
            end
            if kind == "switch"
                br = obj.keepSwitched(br, state);
                if ~isempty(obj.Pressing.Held)
                    % The first try of this switch was counted.
                    obj.Pressing.Count = obj.Pressing.Held.Count;
                end
            end
            missed = "";
            reach = obj.Reach;
            obj.Reach = [];
            if ~isempty(reach) && state ~= "cancelled" ...
                    && ~(numel(br) == 2 && startsAt(br(2), reach))
                % The run switched somewhere else: neither branch is kept.
                br = br([]);
                missed = unreached(reach);
            end
            obj.stopTimer();
            obj.Current = [];
            delete(run);
            delete(obj.Live(isgraphics(obj.Live)));
            obj.Live = gobjects(0, 1);
            again = "";
            if ~isempty(obj.Pressing)
                held = obj.Pressing.Held;
                if ~isempty(held)
                    % A half of Diagram that ran again: the longer branch
                    % of the two is the one that stays.
                    obj.Pressing.Held = [];
                    if isempty(br) || reachOf(br) <= reachOf(held.Br)
                        br = held.Br;
                        call = held.Call;
                    else
                        again = sprintf("Ran again with Hmax = %.2g, as the first try " ...
                            + "stayed near its start.", held.Hmax);
                    end
                elseif state ~= "cancelled" && ~obj.Pressing.Stopped ...
                        && obj.runAgain(br, call)
                    return
                end
            end
            if kind == "back" && state ~= "cancelled" && ~obj.Pressing.Stopped && obj.repeats(br)
                other = obj.Pressing.Other;
                obj.Pressing.Other = cell(1, 0);
                % The switched half can be the whole of a closed loop, or go
                % once round one and come to the branch point from the other
                % side. No side is missing then, and another try would lie on
                % it as well.
                whole = obj.closedLoop(obj.Branches{end}) || obj.comesBack(obj.Branches{end});
                if ~whole && ~isempty(other) && obj.backAgain(other)
                    return
                end
                br = br([]);
                obj.Pressing.Count.Half = obj.Pressing.Count.Half + ~whole;
            end
            if again ~= ""
                obj.Pressing.Count.Again = obj.Pressing.Count.Again + 1;
            end
            obj.keepRun(br, call);
            obj.PickedBranch = 0;
            % The two halves of one press of the button Diagram: the first
            % has the other direction still queued.
            press = obj.Pressing;
            first = ~isempty(press) && ~isempty(obj.Queue) && state ~= "cancelled";
            replaced = "";
            % The next run of the press, and the press when it is over and was
            % more than the two halves from one start.
            after = [];
            long = [];
            if ~isempty(obj.Pressing) && (isempty(obj.Queue) || state == "cancelled")
                if state ~= "cancelled"
                    after = obj.pressNext();
                end
                if isempty(after)
                    if obj.pressIsLong()
                        long = obj.Pressing;
                    end
                    replaced = obj.endPress(state == "cancelled");
                end
            end
            if ~isempty(br) && phasecont.app.RunPanel.isCurveType(br(1).Type)
                obj.View = obj.viewKeyFor(br(1).Free);
            else
                obj.View = "branches";
            end
            obj.Busy = false;
            if isempty(after) && (isempty(obj.Queue) || state == "cancelled")
                % A press that goes on keeps the window busy: the next run
                % starts in this step, and to give every control back and
                % take it again costs more than a short run. So what runs
                % between two runs of a press must not call requireIdle
                % without the owner "run", nor set Enable on a control that
                % disableForBusy takes: the release at the end of the press
                % puts back the values from before its first run.
                obj.Studio.setBusy(false);
            end
            obj.Studio.diagramChanged();
            if isempty(br)
                obj.viewBack();
            end
            obj.Before = [];
            % Without a new branch the diagram goes back to one that it has.
            names = obj.branchParameters();
            if isempty(br) && ~isempty(names) && ~any(names == obj.DiagramFree)
                obj.DiagramFree = names(end);
            end
            obj.refreshViews();
            obj.refreshControls();
            if ~isempty(obj.Pressing) && state ~= "cancelled" ...
                    && (~isempty(after) || ~isempty(obj.Queue))
                % The press goes on: only the new branches are drawn.
                obj.drawNew(numel(obj.Branches) - numel(br) + 1);
            else
                obj.drawAll();
            end
            if ~isempty(after)
                obj.Queue = [];
                obj.Earlier = "";
                obj.goOn(after);
                return
            elseif ~isempty(long)
                obj.Queue = [];
                obj.Earlier = "";
                obj.sayPress(long, state, replaced);
                return
            end
            if missed == ""
                said = obj.summary(br, state, call);
            else
                said = missed;
                obj.Progress = 0;
            end
            if ~isempty(press)
                said = obj.halfToSay(said, br, call, press.Halves, first);
            elseif state ~= "cancelled" && missed == ""
                said = strip(said + " " + obj.leftBehind(br, call));
            end
            said = strip(said + " " + again);
            halves = [obj.Earlier, said];
            if ~isempty(br) && any(arrayfun(@(b) obj.endless(b, call) ~= "", br))
                % The half without an end first: the line is cut where the
                % window ends.
                halves = [said, obj.Earlier];
            end
            text = strip(strip(obj.Took + " " + halves(1)) + " " + halves(2));
            text = strip(text + " " + replaced);
            if ~isempty(br) && bitand(obj.Flags, obj.FramedBit) ~= 0
                % In front: the line is cut where the window ends.
                text = strip("The branch goes on past the slider range of " + obj.DiagramFree ...
                    + "; double click the diagram to see all. " + text);
            end
            if ~isempty(press) && ~first
                if press.Count.Unswitched
                    text = text + " Branches from branch points were not followed.";
                end
                if press.InWindow && state ~= "cancelled"
                    one = "equilibrium";
                    if obj.Model.IsMap
                        one = "fixed point";
                    end
                    text = "Diagram: followed 1 " + one + " of the window in " ...
                        + press.Free + ". " + text;
                end
                % In front: the line is cut where the window ends.
                text = strip(press.Said + " " + text);
            end
            obj.Earlier = "";
            obj.Took = "";
            obj.setStatus(text);
            next = obj.Queue;
            obj.Queue = [];
            if ~isempty(next) && state ~= "cancelled"
                % The other direction. A failure here reaches failRun
                % through the tick.
                obj.Earlier = text;
                obj.startWith(next(1), next(2:3));
            end
        end

        function keepRun(obj, br, call)
            % The branches BR of one run, made by CALL, go into the diagram.
            obj.RunCount = obj.RunCount + 1;
            obj.LastPick = double.empty(1, 0);
            for k = 1:numel(br)
                obj.Branches{end+1} = br(k);
                obj.BranchCalls{end+1} = call;
                obj.BranchRuns(end+1) = obj.RunCount;
            end
            if ~isempty(br)
                obj.Flags = bitor(obj.Flags, obj.UnsavedBit);
                % A new run opens its own view again.
                obj.Flags = bitand(obj.Flags, bitcmp(obj.ShowAllBit));
                if ~isempty(obj.Pressing)
                    obj.Pressing.Runs(end+1) = obj.RunCount;
                end
            end
        end

        function h = longerStep(obj, br, call)
            % The Hmax with which a run that used up its steps would cross
            % the rest of From to To in 500 steps, two digits; else 0. It is
            % given for one branch that covered less than a tenth of the way
            % from its start to the bound ahead, with no Hmax of the user,
            % and only when it is larger than the steps the run was taking
            % and than the default Hmax. The slope of the free parameter
            % along the branch comes from its last steps. A run that stalled,
            % as near a homoclinic orbit or an asymptote, gets none: its last
            % steps move the parameter far more slowly than the run did before.
            h = 0;
            names = lower(string(call(3:2:end)));
            at = find(names == "bounds", 1);
            if ~isscalar(br) || br.Stop ~= "MaxSteps" || isempty(at) ...
                    || any(startsWith("hmax", names)) || size(br.Alpha, 1) < 2
                return
            end
            bounds = call{2 * at + 2};
            % A curve has From and To on its second free parameter.
            a = br.Alpha(:, end);
            n = numel(a);
            k = min(10, n - 1);
            way = sign(a(n) - a(n - k));
            if way == 0
                return
            end
            to = bounds(1 + (way > 0));
            asked = way * (to - a(1));
            if asked <= 0 || way * (a(n) - a(1)) >= asked / 10
                return
            end
            steps = br.StepSize(n - k + 1:n);
            [stalled, slope] = obj.stalledAtEnd(br, a);
            if stalled
                return
            end
            v = round(way * (to - a(n)) / slope / 500, 2, "significant");
            if isfinite(v) && v > max([steps; obj.DefaultHmax])
                h = v;
            end
        end

        function [stalled, slope] = stalledAtEnd(obj, br, a)
            % Whether the last steps of BR move the parameter values A far
            % more slowly than the run did before, and SLOPE, how fast.
            n = numel(a);
            k = min(10, n - 1);
            slope = sum(abs(diff(a(n - k:n)))) / sum(br.StepSize(n - k + 1:n));
            whole = sum(abs(diff(a))) / sum(br.StepSize(2:n));
            stalled = ~(slope >= obj.StallRatio * whole);
        end

        function [kind, value] = endless(obj, br, call)
            % Why an equilibrium branch that used up its steps has no end, so
            % that more steps cannot help: KIND "line" for a branch whose
            % parameter stays constant, "runs" for one whose states run off
            % while the parameter stalls, "" otherwise. VALUE is the text of
            % the parameter value there.
            kind = "";
            value = "";
            n = size(br.Alpha, 1);
            if br.Type ~= "EP" || br.Stop ~= "MaxSteps" || n < 3 || size(br.Alpha, 2) ~= 1
                return
            end
            if obj.constantParameter(br, call)
                kind = "line";
                value = compose("%.6g", obj.oneValue(br, call));
                return
            end
            % The parameter goes one way over the last half and nears a value,
            % while the state grows until it is outside the window.
            a = br.Alpha;
            half = ceil(n / 2);
            k = min(10, n - 1);
            size_ = vecnorm(br.U([half, n - k, n], :), 2, 2);
            if turnsBack(a(half:n)) == 0 && size_(3) > size_(2) && size_(2) > size_(1) ...
                    && obj.outsideWindow(br.U(n, :)) && obj.stalledAtEnd(br, a) ...
                    && obj.nearsAValue(br) && ~obj.closedLoop(br)
                kind = "runs";
                value = compose("%.3g", a(n));
            end
        end

        function tf = nearsAValue(obj, br)
            % Whether the parameter of BR, whose state grows, tends to a finite
            % value: its slope da/ds over the state, taken halfway and at the end,
            % falls faster than 1/s^PoleExponent, so that its integral over all s
            % is finite. A branch that reaches every value of the parameter if
            % followed for long enough, such as u = a^3, has a smaller exponent.
            % s is the distance of the state from the start of the branch.
            n = size(br.Alpha, 1);
            half = ceil(n / 2);
            k = min(10, n - half);
            at = [half, half + k; n - k, n];
            slope = abs(br.Alpha(at(:, 2)) - br.Alpha(at(:, 1))) ...
                ./ vecnorm(br.U(at(:, 2), :) - br.U(at(:, 1), :), 2, 2);
            s = vecnorm((br.U(at(:, 1), :) + br.U(at(:, 2), :)) / 2 - br.U(1, :), 2, 2);
            tf = s(2) > s(1) && log(slope(1) / slope(2)) > obj.PoleExponent * log(s(2) / s(1));
        end

        function tf = tallCycles(obj, br, call)
            % Whether BR is a branch of cycles that used up its steps at one
            % value of its parameter and reaches past the window of the
            % plane, on a y axis that the window bounds. Such a branch has no
            % end, and its full height would flatten the other branches.
            tf = false;
            plane = obj.Studio.Plane;
            n = numel(obj.Model.Variables);
            if br.Type ~= "LC" || br.Stop ~= "MaxSteps" || size(br.Alpha, 2) ~= 1 ...
                    || obj.cycleAxis() ~= "" || isempty(plane) || ~isvalid(plane) ...
                    || plane.Coordinates ~= "euclidean" || mod(size(br.U, 2), n) ~= 0 ...
                    || ~any(find(obj.Model.Variables == obj.YAxis, 1) == [plane.XIndex plane.YIndex]) ...
                    || ~obj.constantParameter(br, call)
                return
            end
            % U holds each cycle point after point.
            x = reshape(br.U.', n, []);
            tf = obj.outsideWindow(max(x, [], 2)) || obj.outsideWindow(min(x, [], 2));
        end

        function tf = outsideWindow(obj, u)
            % Whether the state U lies outside the window of the plane; a
            % variable that is on no axis counts against its largest end.
            plane = obj.Studio.Plane;
            tf = false;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            wide = max(abs(plane.Window));
            for v = 1:numel(u)
                lim = [-wide wide];
                if plane.Coordinates == "euclidean"
                    if v == plane.XIndex
                        lim = plane.Window(1:2);
                    elseif v == plane.YIndex
                        lim = plane.Window(3:4);
                    elseif v == plane.ZIndex
                        lim = plane.ZWindow;
                    end
                end
                tf = tf || u(v) < lim(1) || u(v) > lim(2);
            end
        end

        function text = lineSentence(obj, name, value)
            % What a branch of one parameter value is: each of its points rests.
            many = "equilibria";
            if obj.Model.IsMap
                many = "fixed points";
            end
            text = name + " = " + value + " is a line of " + many ...
                + ": every point of it rests, so its branch has no end and more Steps " ...
                + "would not help";
        end

        function call = callOf(obj, k)
            % The call that made branch K, or none for one of a session file.
            call = cell(1, 0);
            if k <= numel(obj.BranchCalls)
                call = obj.BranchCalls{k};
            end
        end

        function [Y, Lo] = limitValues(obj)
            % The y values of each drawn branch that count for the limits. Of
            % a branch that has no end, only those within the values of the
            % other branches and the window count, until a double click.
            Y = {obj.Drawn.Y};
            Lo = {obj.Drawn.Lo};
            % In a view of two parameters the y axis is a parameter, and a
            % branch can be there with its special points alone.
            if bitand(obj.Flags, obj.ShowAllBit) ~= 0 || isempty(obj.Drawn) ...
                    || obj.View ~= "branches"
                return
            end
            away = false(size(Y));
            for i = 1:numel(Y)
                k = obj.Drawn(i).Index;
                away(i) = obj.endless(obj.Branches{k}, obj.callOf(k)) ~= "" ...
                    || obj.tallCycles(obj.Branches{k}, obj.callOf(k));
            end
            if ~any(away)
                return
            end
            frame = zeros(0, 1);
            plane = obj.Studio.Plane;
            v = find(obj.Model.Variables == obj.YAxis, 1);
            if ~isempty(v) && ~isempty(plane) && isvalid(plane) && obj.cycleAxis() == "" ...
                    && plane.Coordinates == "euclidean"
                if v == plane.XIndex
                    frame = plane.Window(1:2).';
                elseif v == plane.YIndex
                    frame = plane.Window(3:4).';
                end
            end
            first = cellfun(@(y) y(1), [Y(away), Lo(away)]);
            frame = [frame; vertcat(Y{~away}, Lo{~away}); first(:); vertcat(obj.Drawn.SY)];
            lo = min(frame);
            hi = max(frame);
            for i = find(away)
                Y{i}(Y{i} < lo | Y{i} > hi) = NaN;
                Lo{i}(Lo{i} < lo | Lo{i} > hi) = NaN;
            end
        end

        function tf = runAgain(obj, br, call)
            % A half of Diagram that covered little of its range runs once
            % more with the larger step, in place of BR. TF is true when
            % that run started; BR waits in Pressing.Held until it ends.
            tf = false;
            h = obj.longerStep(br, call);
            kind = obj.Pressing.Kind;
            % A branch from a branch point can be a line or run off, which
            % no step ends.
            if h == 0 || (kind ~= "eq" && obj.endless(br, call) ~= "")
                return
            end
            names = lower(string(call(3:2:end)));
            direction = call{2 * find(names == "direction", 1) + 2};
            bounds = call{2 * find(names == "bounds", 1) + 2};
            obj.Pressing.Held = struct("Br", br, "Call", {call}, "Hmax", h, ...
                "Count", obj.Pressing.Count);
            obj.Busy = false;
            try
                if kind == "eq"
                    obj.startWith(direction, bounds, sprintf("Hmax = %.2g", h));
                else
                    % The call of the switch again, with the step of the
                    % status line.
                    longer = [call(1:2), phasecont.app.RunPanel.mergePairs(call(3:end), ...
                        {"Hmax", str2double(sprintf("%.2g", h))})];
                    obj.launch(struct("Kind", kind, "Note", obj.Pressing.Note, ...
                        "Point", obj.Pressing.Point, "Call", {longer}, "Reach", obj.Pressing.Reach));
                end
                tf = true;
            catch
                % It could not start: the short branch stays.
                obj.Pressing.Held = [];
            end
        end

        function startWith(obj, direction, bounds, more)
            % One run of the button Diagram. Its direction, bounds and, with
            % Steps empty, DiagramSteps are in the boxes, More holds only MORE
            % and RowMore what the press takes of More, only while start reads
            % them.
            if nargin < 4
                more = "";
            end
            boxes = {obj.Ui.From, obj.Ui.To, obj.Ui.Direction, obj.Ui.Steps, obj.Ui.More};
            kept = cellfun(@(h) h.Value, boxes, UniformOutput = false);
            back = onCleanup(@() putBack(boxes, kept));
            obj.RowMore = obj.Pressing.More;
            read = onCleanup(@() obj.dropRowMore());
            obj.setMore(more);
            obj.setDirection(direction);
            obj.setBounds(bounds);
            if strtrim(string(obj.Ui.Steps.Value)) == "" && ~any(strcmp(obj.RowMore(1:2:end), 'MaxSteps'))
                obj.setSteps(obj.DiagramSteps);
            end
            obj.start();
        end

        function dropRowMore(obj)
            obj.RowMore = cell(1, 0);
        end

        function failRun(obj, err)
            obj.stopTimer();
            run = obj.Current;
            obj.Current = [];
            if ~isempty(run) && isvalid(run)
                delete(run);
            end
            if ~isempty(obj.Live)
                delete(obj.Live(isgraphics(obj.Live)));
            end
            obj.Live = gobjects(0, 1);
            obj.Busy = false;
            obj.Queue = [];
            obj.Earlier = "";
            obj.Took = "";
            if ~isempty(obj.Pressing) && ~isempty(obj.Pressing.Held) ...
                    && ~isempty(obj.Studio) && isvalid(obj.Studio)
                % The second try failed: the short branch stays.
                held = obj.Pressing.Held;
                obj.Pressing.Held = [];
                obj.keepRun(held.Br, held.Call);
                obj.Studio.diagramChanged();
                obj.refreshViews();
                obj.drawAll();
            end
            if ~isempty(obj.Pressing) && ~obj.Pressing.Stopped ...
                    && ~isempty(obj.Studio) && isvalid(obj.Studio)
                obj.Studio.setBusy(false);
                [done, err] = obj.startBeside(err);
                if done
                    return
                end
            end
            if ~isempty(obj.Pressing) && obj.pressIsLong() && ~obj.Pressing.Stopped ...
                    && ~isempty(obj.Studio) && isvalid(obj.Studio)
                % The branches made stay, and the press goes on.
                obj.noteFailed(err);
                obj.Studio.setBusy(false);
                obj.Reach = [];
                obj.Before = [];
                obj.refreshControls();
                obj.goOn(obj.pressNext());
                return
            end
            if ~isempty(obj.Pressing)
                % The branches that stand stay; the next press replaces them.
                obj.LastPress = struct("Free", obj.Pressing.Free, ...
                    "Runs", [obj.Pressing.Old, obj.Pressing.Runs], "Used", false);
                obj.Pressing = [];
            end
            if ~isempty(obj.Studio) && isvalid(obj.Studio)
                obj.Studio.setBusy(false);
                if ~isempty(obj.Before)
                    obj.viewBack();
                    obj.refreshViews();
                    obj.drawAll();
                elseif bitand(obj.Flags, obj.PartBit) ~= 0
                    obj.drawAll();
                end
                obj.refreshControls();
                text = "The run failed: " + phasecont.app.RunPanel.plainError(err, true, obj.Type);
                if err.identifier == "phasecont:app:bifurcationValue"
                    text = string(err.message);
                end
                % A switch that a click on a BP asked for is said short, as
                % a failed switch of a press is, when the reason is known. A
                % typed Switch keeps the whole text, which can name the point
                % that is not there.
                whole = strings(1, 0);
                if startsWith(err.identifier, "phasecont:engine:") && ~isempty(obj.Pending) ...
                        && isequal(string(lastValue(obj.LastCall(3:end), "Switch")), ...
                        string(obj.Pending.Switch))
                    cause = extractAfter(text, "The run failed: ");
                    [said, known] = shortReason(cause);
                    if contains(cause, "no special point")
                        % This advice names boxes that Start reads; a press of
                        % Diagram does not say it.
                        said = "no branch point was reached: check From, To, Dir " ...
                            + "and Steps (hold the pointer on this line for more)";
                        known = true;
                    end
                    if known
                        whole = text;
                        text = "The run failed: " + said + ".";
                    end
                end
                if ~isempty(obj.Reach)
                    % In front: the line is cut where the window ends.
                    text = unreached(obj.Reach) + " " + text;
                end
                obj.setStatus(text);
                obj.addToTooltip(whole);
            end
            obj.Reach = [];
            obj.Before = [];
        end

        function dropStarting(obj, run)
            % The end of start: a run that no timer follows, as start failed
            % after the engine had it, is freed, so that the next one starts.
            if ~isvalid(obj) || isempty(obj.Current) || obj.Current ~= run ...
                    || (~isempty(obj.Timer) && isvalid(obj.Timer) && obj.Timer.Running == "on")
                return
            end
            obj.stopTimer();
            obj.Current = [];
            delete(run);
            obj.Busy = false;
            steps = {@() delete(obj.Live(isgraphics(obj.Live))), ...
                @() obj.Studio.setBusy(false), @() obj.viewBack(), @() obj.refreshControls()};
            for k = 1:numel(steps)
                try
                    steps{k}();
                catch
                end
            end
            obj.Before = [];
        end

        function letTicks(obj, was)
            % The end of a holdTicks, back to the state WAS before it.
            if isvalid(obj)
                obj.InTick = was;
            end
        end

        function leaveTick(obj, t0)
            % The end of a step of the timer that began at T0.
            if isvalid(obj)
                dt = toc(t0);
                obj.TickCount = obj.TickCount + 1;
                obj.TickMost = max(obj.TickMost, dt);
                obj.TickLog(end+1) = dt;
                obj.InTick = false;
            end
        end

        function abandonRun(obj, err)
            % End the run and the press of Diagram after a failure that could
            % not be handled: the branches drawn so far stay. Each step is
            % tried by itself, as what failed may fail again.
            try
                obj.stopTimer();
                run = obj.Current;
                obj.Current = [];
                if ~isempty(run) && isvalid(run)
                    delete(run);
                end
                delete(obj.Live(isgraphics(obj.Live)));
            catch
            end
            obj.Current = [];
            obj.Live = gobjects(0, 1);
            obj.Busy = false;
            obj.Queue = [];
            obj.Earlier = "";
            obj.Took = "";
            obj.Reach = [];
            obj.Before = [];
            text = "The run failed: " + phasecont.app.RunPanel.plainError(err, true, obj.Type);
            if ~isempty(obj.Pressing)
                obj.LastPress = struct("Free", obj.Pressing.Free, ...
                    "Runs", [obj.Pressing.Old, obj.Pressing.Runs], "Used", false);
                obj.Pressing = [];
                text = text + " Diagram stopped. The branches drawn so far stay: " ...
                    + "press Diagram again.";
            end
            steps = {@() obj.Studio.setBusy(false), @() obj.refreshViews(), ...
                @() obj.refreshControls(), @() obj.drawAll(), ...
                @() obj.Studio.diagramChanged(), @() obj.setStatus(text)};
            for k = 1:numel(steps)
                try
                    steps{k}();
                catch
                end
            end
        end

        function viewBack(obj)
            % The view from before a curve run that brought no point.
            if ~isempty(obj.Before)
                obj.View = obj.Before.View;
                obj.DiagramFree = obj.Before.Free;
            end
        end

        function names = freeNames(obj)
            % The free parameters of the run that the controls describe.
            names = string(obj.Free);
            if phasecont.app.RunPanel.isCurveType(obj.Type) && obj.Free2 ~= ""
                names = [names obj.Free2];
            end
        end

        function text = runText(obj, points)
            % The status line while a run goes: what runs and how many
            % points have arrived.
            if ~isempty(obj.Pressing) && obj.Pressing.Note ~= ""
                text = sprintf("Diagram, %s: %s. Cancel stops the whole Diagram.", ...
                    obj.Pressing.Note, counted(points, "point", "points"));
                return
            end
            if ~isempty(obj.FromRun)
                from = "the last run";
            elseif isempty(obj.Seed)
                from = "the start state";
            elseif obj.Seed.Label == "EP"
                from = "the picked equilibrium";
            else
                from = "the " + obj.Seed.Label + " point";
            end
            text = sprintf("%s run in %s from %s: %s. Cancel stops it.", ...
                obj.Type, strjoin(obj.freeNames(), ", "), from, counted(points, "point", "points"));
            if ~isempty(obj.Pressing) && obj.Pressing.Default
                text = text + sprintf(" Diagram takes up to %d steps each way.", obj.DiagramSteps);
            end
            text = strip(obj.Took + " " + text);
        end

        function text = summary(obj, br, state, call)
            % The status of a run that ended: each branch with its points,
            % special points and stop, and the engine's warnings.
            if isempty(br) && state == "cancelled"
                text = "Cancelled before the first point, so no branch was added.";
                obj.Progress = 0;
                return
            end
            parts = strings(1, 0);
            warnings = strings(0, 1);
            advice = strings(1, 0);
            bounded = any(strcmpi("Bounds", string(call(3:2:end))));
            % The branches without an end are said first: the line is cut
            % where the window ends.
            ahead = false(1, 0);
            for k = 1:numel(br)
                labels = string({br(k).Specials.Label});
                if isempty(labels)
                    spec = "no special points on it";
                else
                    spec = strjoin(labels, " ");
                end
                kind = " branch in ";
                if phasecont.app.RunPanel.isCurveType(br(k).Type)
                    kind = " curve in ";
                end
                what = br(k).Type + kind + strjoin(br(k).Free, ", ");
                [end_, value] = obj.endless(br(k), call);
                ahead(end+1) = end_ ~= ""; %#ok<AGROW>
                if end_ ~= ""
                    why = obj.lineSentence(br(k).Free(1), value);
                    if end_ == "runs"
                        why = "it runs off without bound (" + br(k).Free(1) + " = " ...
                            + value + " at its end), so more Steps would not end it";
                    end
                    parts(end+1) = sprintf("%s: %s, %s, stopped after %s; %s", what, ...
                        counted(size(br(k).Alpha, 1), "point", "points"), spec, ...
                        counted(size(br(k).Alpha, 1) - 1, "step", "steps"), why); %#ok<AGROW>
                elseif br(k).Stop == "MaxSteps" && obj.closedLoop(br(k))
                    once = obj.firstVisits(br(k)) == (1:numel(br(k).Specials)).';
                    if ~isempty(labels)
                        spec = strjoin(labels(once), " ");
                    end
                    parts(end+1) = sprintf("%s: %s, %s, a closed loop that came back " ...
                        + "to its start, so it is complete", what, ...
                        counted(size(br(k).Alpha, 1), "point", "points"), spec); %#ok<AGROW>
                elseif br(k).Stop == "MaxSteps" && br(k).Type == "LC" ...
                        && obj.constantParameter(br(k), call)
                    % A vertical branch: no number of steps moves the
                    % parameter, so no advice about them.
                    parts(end+1) = sprintf("%s: %s, %s, stopped after %s", what, ...
                        counted(size(br(k).Alpha, 1), "point", "points"), spec, ...
                        counted(size(br(k).Alpha, 1) - 1, "step", "steps")); %#ok<AGROW>
                elseif br(k).Stop == "MaxSteps"
                    hint = "set From and To to limit the range, or raise Steps to go further";
                    if bounded
                        hint = "raise Steps to go further";
                        % A run of the button Diagram: the boxes do not
                        % hold its bounds, so Start would not repeat it.
                        if ~isempty(obj.Queue) || obj.Earlier ~= ""
                            hint = "raise Steps and press Diagram again";
                        end
                    end
                    h = obj.longerStep(br(k), call);
                    if h > 0 && isempty(obj.Queue) && obj.Earlier == "" ...
                            && obj.stoodStill(br(k), call) == ""
                        hint = sprintf("its steps are small beside the states of this " ...
                            + "model: type Hmax = %.2g under More and click Start", h);
                    end
                    a = br(k).Alpha(end, 1:numel(br(k).Free));
                    hint = hint + ". It reached " ...
                        + strjoin(br(k).Free(:).' + " = " + compose("%.6g", a(:).'), ", ");
                    parts(end+1) = sprintf("%s: %s, %s, stopped after %s; %s", what, ...
                        counted(size(br(k).Alpha, 1), "point", "points"), spec, ...
                        counted(size(br(k).Alpha, 1) - 1, "step", "steps"), hint); %#ok<AGROW>
                else
                    stop = br(k).Stop;
                    if phasecont.app.RunPanel.isCurveType(br(k).Type)
                        stop = stop + boundMet(br(k), call);
                    end
                    parts(end+1) = sprintf("%s: %s, stop %s, %s", what, ...
                        counted(size(br(k).Alpha, 1), "point", "points"), stop, spec); %#ok<AGROW>
                end
                [advice(end+1), held] = stopAdvice(br(k)); %#ok<AGROW>
                warnings = [warnings; br(k).Warnings(~ismember(br(k).Warnings(:), held))]; %#ok<AGROW>
            end
            parts = [parts(ahead), parts(~ahead)];
            if state == "cancelled"
                text = "Cancelled. " + strjoin(parts, "; ") + ".";
            else
                text = strjoin(parts, "; ") + ".";
            end
            if any(ahead)
                text = text + " Double click the diagram to see all of it.";
            end
            advice = unique(advice(advice ~= ""), "stable");
            text = strjoin([text, reshape(advice, 1, [])], " ");
            for w = phasecont.app.RunPanel.groupWarnings(warnings).'
                said = "Warning: " + w;
                if ~endsWith(w, ".")
                    said = said + ".";
                end
                if startsWith(w, "Increase ")
                    % In front: the line is cut where the window ends.
                    text = said + " " + text;
                else
                    text = text + " " + said;
                end
            end
            why = strings(1, 0);
            for k = 1:numel(br)
                why(end+1) = obj.onePoint(br(k), call); %#ok<AGROW>
            end
            why = unique(why(why ~= ""), "stable");
            if state ~= "cancelled" && ~isempty(why)
                text = text + " " + strjoin(why, " ");
            end
            stills = strings(1, 0);
            for k = 1:numel(br)
                stills(end+1) = obj.stoodStill(br(k), call); %#ok<AGROW>
            end
            stills = unique(stills(stills ~= ""), "stable");
            % The engine's warning stands for the sentence of stoodStill.
            if isempty(stills) && ~any(ahead) ...
                    && any(arrayfun(@(b) obj.tallCycles(b, call), br))
                text = text + " Double click the diagram to see all of it.";
            end
            if ~isempty(stills)
                % In front: the line is cut where the window ends.
                text = strjoin(stills, " ") + " " + text;
            end
            obj.Progress = sum(arrayfun(@(b) size(b.Alpha, 1), br));
        end

        function said = halfToSay(obj, said, br, call, halves, first)
            % A press of the button Diagram that starts on From or To has
            % one half that ends at once with one point. Where the other
            % half drew a branch, the empty one is not spoken of. HALVES has
            % bit 1 when the first half drew a branch and bit 2 when it
            % ended at once; with FIRST they are noted for the second.
            long = any(arrayfun(@(b) size(b.Alpha, 1) > 1, br));
            empty = false;
            names = string(call(3:2:end));
            at = find(strcmpi("Bounds", names), 1);
            if ~isempty(at) && isscalar(br) && br.Stop == "Bounds" && size(br.Alpha, 1) == 1
                bounds = call{2 * at + 2};
                slack = 1e-6 * (bounds(2) - bounds(1));
                empty = any(abs(br.P(br.FreeIndex(end)) - bounds) <= slack);
            end
            if first
                obj.Pressing.Halves = bitor(uint8(long), bitshift(uint8(empty), 1));
            elseif long && bitand(halves, 2)
                obj.Earlier = "";
            elseif empty && bitand(halves, 1)
                said = "";
            end
        end

        function text = leftBehind(~, br, call)
            % Which part of From to To a run of Start did not follow because
            % it goes one way from a start inside the range, or "". Only for a
            % branch of equilibria or fixed points: there Dir says which way the
            % parameter goes first. Not from an LP, PD or BP point, where both
            % ways can lie on one side of the start.
            text = "";
            names = string(call(3:2:end));
            bounds = lastValue(call(3:end), "Bounds");
            if ~isscalar(br) || br.Type ~= "EP" || size(br.Alpha, 1) < 2 || numel(bounds) ~= 2 ...
                    || ~all(isfinite(bounds)) || any(strcmpi("Switch", names)) ...
                    || (isa(call{2}, "phasecont.Point") && isscalar(call{2}) ...
                    && any(call{2}.Label == ["LP" "PD" "BP"]))
                return
            end
            a = br.Alpha(:, end);
            slack = 1e-6 * (bounds(2) - bounds(1));
            if a(1) <= bounds(1) + slack || a(1) >= bounds(2) - slack
                return
            end
            if all(a >= a(1) - slack)
                left = [bounds(1) a(1)];
            elseif all(a <= a(1) + slack)
                left = [a(1) bounds(2)];
            else
                return
            end
            dirs = ["-1" "+1"];
            way = lastValue(call(3:end), "Direction");
            if isempty(way)
                way = 1;
            end
            text = sprintf("%s from %.6g to %.6g was not followed: Dir %s goes one way " ...
                + "from the start. Set Dir to %s and press Start for that part.", ...
                br.Free(end), left, dirs(1 + (way > 0)), dirs(1 + (way < 0)));
        end

        function text = stoodStill(obj, br, call)
            % What it means that a branch of cycles kept its parameter, or "".
            % The engine's own warning of a vertical branch says it too.
            text = "";
            if br.Type ~= "LC" || ~obj.constantParameter(br, call) ...
                    || any(contains(br.Warnings, "the parameter does not change"))
                return
            end
            name = br.Free(1);
            % In front: the line is cut where the window ends.
            more = "";
            if obj.tallCycles(br, call)
                more = " (double click the diagram to see all of it)";
            end
            text = sprintf("%s stayed at %.6g along the whole branch%s: all these cycles " ...
                + "exist at that one value of %s (a conservative model, or a Hopf point " ...
                + "with first Lyapunov coefficient 0), and their size and period change " ...
                + "along it. For another %s, set it and start an orbit in the plane.", ...
                name, obj.oneValue(br, call), more, name, name);
        end

        function tf = constantParameter(obj, br, call)
            % Whether the one free parameter of BR stays the same along the
            % whole branch, by the measure of the engine's warning of a
            % vertical branch (SPEC, the Run panel): 10 TolX (1 + |value|). That
            % floor is absolute, so the change must also be at most a millionth
            % of the range that the run was asked to cover: a parameter in units
            % of 1e-9 moves by less than 1e-9 along a branch that is not flat.
            a = br.Alpha;
            tf = size(a, 1) >= 3 && size(a, 2) == 1;
            if tf
                tf = max(a) - min(a) <= 10 * lastTolX(call) * (1 + abs(a(1)));
            end
            if tf
                tf = max(a) - min(a) <= 1e-6 * obj.rangeWidth(br, call);
            end
        end

        function w = rangeWidth(obj, br, call)
            % The width of the range that the run of BR was asked to cover in its
            % first free parameter: its From and To, else its slider; Inf
            % without one.
            w = Inf;
            range = lastValue(call(3:end), "Bounds");
            if isempty(range)
                range = obj.sliderRange(br.Free(1));
            end
            if numel(range) == 2 && all(isfinite(range))
                w = abs(range(2) - range(1));
            end
        end

        function value = oneValue(obj, br, call)
            % The value of a branch whose parameter stays constant, with 0
            % for a value that is rounding residue.
            a = br.Alpha(1);
            value = round(a, 6, "significant");
            if abs(value) <= min(10 * lastTolX(call) * (1 + abs(a)), ...
                    1e-6 * obj.rangeWidth(br, call))
                value = 0;
            end
        end

        function text = onePoint(obj, br, call)
            % Why a run with From and To ended with one point, or "", and
            % what to do: a run of the button Diagram and a run that
            % switched at a branch point do not read the two boxes. On a
            % curve From and To bound the second free parameter.
            text = "";
            names = string(call(3:2:end));
            at = find(strcmpi("Bounds", names), 1);
            if isempty(at) || br.Stop ~= "Bounds" || size(br.Alpha, 1) ~= 1
                return
            end
            bounds = call{2 * at + 2};
            start = br.P(br.FreeIndex(end));
            slack = 1e-6 * (bounds(2) - bounds(1));
            if start < bounds(1) - slack || start > bounds(2) + slack
                text = sprintf("The start %s = %.6g lies outside From and To (%.6g to %.6g). " ...
                    + "Change From or To, then click Start.", br.Free(end), start, bounds);
                return
            end
            who = "The branch";
            todo = "run it again with a wider range";
            sw = find(strcmpi("Switch", names), 1);
            if ~isempty(sw)
                who = "The new branch";
                point = regexprep(string(call{2 * sw + 2}), "\d+$", "");
                todo = "run the first branch again with a wider range, then click its " ...
                    + point + " point again";
            elseif ~isempty(obj.Queue) || obj.Earlier ~= ""
                todo = "widen the slider range and press Diagram again";
            end
            text = sprintf("%s leaves From and To (%.6g to %.6g) at its start: %s.", ...
                who, bounds, todo);
        end

        % ---- drawing ----

        function ax = axesHandle(obj)
            ax = obj.Ui.Axes;
        end

        function panAnew(obj)
            if ~isvalid(obj) || isempty(obj.Studio) || ~isvalid(obj.Studio)
                return
            end
            plane = obj.Studio.Plane;
            if ~isempty(plane) && isvalid(plane)
                plane.restartPan(obj.Ui.Axes);
            end
        end

        function color = colorOf(obj, k)
            order = obj.Ui.Axes.ColorOrder;
            color = order(mod(k - 1, size(order, 1)) + 1, :);
        end

        function c = branchColors(obj)
            % The color number of each branch. Branches that start at the
            % same first point, like the two halves of one press of the
            % button Diagram, have one color.
            c = zeros(1, numel(obj.Branches));
            n = 0;
            for k = 1:numel(c)
                if k > 1 && sameStart(obj.Branches{k-1}, obj.Branches{k})
                    c(k) = c(k-1);
                else
                    n = n + 1;
                    c(k) = n;
                end
            end
        end

        function prepareLive(obj)
            % The axes labels of the run that starts and an empty line for
            % each branch the run may make.
            ax = obj.axesHandle();
            if phasecont.app.RunPanel.isCurveType(obj.Type)
                parts = split(obj.View, "|");
                xlabel(ax, parts(1), Interpreter = "none");
                ylabel(ax, parts(2), Interpreter = "none");
            else
                xlabel(ax, obj.Free, Interpreter = "none");
                % The cycles that the diagram holds stay during the run.
                ylabel(ax, obj.yLabel(obj.Type == "LC" || obj.holdsCycles()), ...
                    Interpreter = "none");
            end
            delete(obj.Live(isgraphics(obj.Live)));
            obj.Live = gobjects(0, 1);
            obj.LiveDraws = 0;
            obj.LiveMost = 0;
            obj.LiveRows = double.empty(1, 0);
            obj.TickCount = 0;
            obj.TickMost = 0;
            obj.TickLog = double.empty(1, 0);
            ax.XLimMode = "auto";
            ax.YLimMode = "auto";
        end

        function drawLive(obj)
            % The rows copied so far, one line per branch. A curve is
            % drawn in the parameter plane of the view; when the view has
            % the two parameters the other way round, the lines are swapped.
            run = obj.Current;
            if isempty(run) || (~phasecont.app.RunPanel.isCurveType(obj.Type) && obj.cycleAxis() ~= "")
                return
            end
            before = run.assembledRows();
            ax = obj.axesHandle();
            curve = phasecont.app.RunPanel.isCurveType(obj.Type);
            if curve
                c = run.liveCurve([], @(n) phasecont.app.RunPanel.strideIndex(n, obj.LiveCap));
                parts = split(obj.View, "|");
                swap = isscalar(parts) || ~isequal(parts(:), [obj.Free; obj.Free2]);
            else
                c = run.liveCurve(obj.YAxis, @(n) phasecont.app.RunPanel.strideIndex(n, obj.LiveCap));
                swap = false;
            end
            obj.LiveRows(end+1) = run.assembledRows() - before;
            for b = 1:numel(c)
                if b > numel(obj.Live) || ~isgraphics(obj.Live(b))
                    used = obj.branchColors();
                    if ~isempty(obj.Pressing) && ~isempty(obj.Pressing.Runs) && ~isempty(used)
                        % The second half of a press has the color of the first.
                        color = obj.colorOf(used(end) + b - 1);
                    else
                        color = obj.colorOf(max([0 used]) + b);
                    end
                    obj.Live(b) = line(ax, NaN, NaN, Color = color, LineWidth = 1.5, ...
                        Tag = "pc-diagram-live", PickableParts = "none");
                end
                x = c(b).X;
                y = c(b).Y;
                if swap
                    [x, y] = deal(y, x);
                end
                set(obj.Live(b), XData = x, YData = y);
                obj.LiveMost = max(obj.LiveMost, numel(x));
            end
            obj.LiveDraws = obj.LiveDraws + 1;
        end

        function text = yLabel(obj, cycle)
            way = obj.cycleAxis();
            if way ~= ""
                text = 'period T';
                if way == "frequency"
                    text = 'frequency (1/T)';
                end
                return
            end
            if obj.YAxis == "norm"
                text = "norm of the state";
            else
                text = obj.YAxis;
            end
            if cycle
                text = "max, min of " + text;
            end
            text = char(text);
        end

        function [hi, lo] = reduce(obj, br, U)
            % The y values of the rows U of branch BR: the state or its norm,
            % and for cycles the maximum (hi) and minimum (lo) over the orbit.
            n = numel(obj.Model.Variables);
            N = size(U, 1);
            v = find(obj.Model.Variables == obj.YAxis, 1);
            if br.Type == "LC"
                orbit = reshape(U.', n, [], N);
                if obj.YAxis == "norm"
                    w = reshape(sqrt(sum(orbit .^ 2, 1)), [], N);
                else
                    w = reshape(orbit(v, :, :), [], N);
                end
                hi = max(w, [], 1).';
                lo = min(w, [], 1).';
            else
                if obj.YAxis == "norm"
                    hi = sqrt(sum(U .^ 2, 2));
                else
                    hi = U(:, v);
                end
                lo = nan(size(hi));
            end
        end

        function drawAll(obj, kept)
            % Draw the diagram again: the branches of the diagram parameter,
            % or the parameter plane of the view. KEPT, when given and not
            % empty, is the [XLim YLim] that stays.
            if nargin < 2
                kept = [];
            end
            if isempty(obj.Ui) || ~isfield(obj.Ui, "Axes") || ~isgraphics(obj.Ui.Axes)
                return
            end
            ax = obj.Ui.Axes;
            % A drag of the diagram that is under way goes on from the view that
            % is drawn now, not from the one it started at.
            panned = onCleanup(@() obj.panAnew());
            steps = obj.holdTicks(); %#ok<NASGU>
            obj.DrawnAs = [];
            obj.Flags = bitand(obj.Flags, bitcmp(obj.PartBit));
            obj.DrawnFor = [obj.View, obj.DiagramFree, obj.YAxis];
            delete(findobj(ax, "-regexp", "Tag", "^pc-diagram-"));
            obj.Marked = cell(1, 0);
            obj.Drawn = obj.Drawn([]);
            ax.ColorOrderIndex = 1;
            colors = obj.branchColors();
            if obj.View ~= "branches"
                obj.drawPlane(kept, colors);
                obj.markNow();
                obj.showKey();
                return
            end
            drawn = 0;
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if obj.onDiagram(br)
                    obj.drawBranch(k, obj.colorOf(colors(k)));
                    drawn = drawn + 1;
                end
            end
            obj.drawSeedMark();
            if drawn > 0
                xlabel(ax, obj.DiagramFree, Interpreter = "none");
                ylabel(ax, obj.yLabel(obj.holdsCycles()), Interpreter = "none");
                obj.padLimits();
                obj.keepLimits(kept);
                % The size that the labels are placed for.
                as = obj.drawnAs();
                obj.placeLabels();
            else
                ax.XLimMode = "auto";
                ax.YLimMode = "auto";
                as = obj.drawnAs();
            end
            obj.DrawnAs = as;
            obj.markNow();
            obj.showKey();
        end

        function tf = holdsCycles(obj)
            % Whether the diagram parameter has a branch of cycles.
            tf = any(cellfun(@(b) b.Type == "LC" && isscalar(b.Free) ...
                && b.Free == obj.DiagramFree, obj.Branches));
        end

        function tf = onDiagram(obj, br)
            % Whether the branch BR is drawn on the branches of the diagram
            % parameter.
            tf = ~isempty(br.Alpha) && isscalar(br.Free) && br.Free == obj.DiagramFree ...
                && any(br.Type == ["EP" "LC"]);
        end

        function tf = drawnInPart(obj)
            % Whether a press of Diagram goes on whose branches are drawn
            % one run after the other (drawNew).
            tf = ~isempty(obj.Pressing) && obj.drawnForBranches() ...
                && bitand(obj.Flags, obj.PartBit) ~= 0;
        end

        function tf = drawnForBranches(obj)
            % Whether drawAll drew the branches that are chosen now. The view
            % and the y axis can be chosen while a run goes.
            tf = obj.View == "branches" ...
                && isequal(obj.DrawnFor, [obj.View, obj.DiagramFree, obj.YAxis]);
        end

        function drawNew(obj, first)
            % A run of a press of Diagram ended and another follows: its
            % branches, from number FIRST of Branches on, are added to what is
            % drawn. drawAll at the end of the press draws the whole diagram
            % again and gives the labels their places. A redraw of everything
            % after each run costs more than the runs of a long press.
            if isempty(obj.Ui) || ~isfield(obj.Ui, "Axes") || ~isgraphics(obj.Ui.Axes) ...
                    || ~obj.drawnForBranches() || isempty(obj.Drawn)
                obj.drawAll();
                return
            end
            ax = obj.Ui.Axes;
            panned = onCleanup(@() obj.panAnew());
            steps = obj.holdTicks(); %#ok<NASGU>
            obj.DrawnAs = [];
            obj.Flags = bitor(obj.Flags, obj.PartBit);
            delete(findobj(ax, "Tag", "pc-diagram-seed"));
            colors = obj.branchColors();
            for k = first:numel(obj.Branches)
                if obj.onDiagram(obj.Branches{k})
                    obj.drawBranch(k, obj.colorOf(colors(k)));
                end
            end
            obj.drawSeedMark();
            obj.padLimits();
            % Labels at one place are written once, joined, while the press
            % goes too; the redraw at its end gives them their places.
            [sx, sy] = obj.pixelScale();
            oneLabelAPlace(flipud(findobj(ax, "Tag", "pc-diagram-label")), sx, sy);
            obj.markNow();
            obj.showKey();
        end

        function as = drawnAs(obj)
            % What drawAll draws the branches from, besides their rows: the
            % view, the axes (limits, size in pixels, colors), the branches
            % by identity and the seed that the labels keep clear of.
            ax = obj.Ui.Axes;
            [sx, sy] = obj.pixelScale();
            as = struct("View", obj.View, "Free", obj.DiagramFree, "YAxis", obj.YAxis, ...
                "Limits", [ax.XLim ax.YLim], "Scale", [sx sy], "Ink", ax.XColor, ...
                "Face", {ax.Color}, "SeedAt", obj.SeedAt, "Branches", {obj.Branches});
        end

        function redrawSeed(obj, kept)
            % The redraw after a change of the seed: drawAll(KEPT), or only
            % the line at the present value and the key when drawAll would
            % draw what is there. That is so when nothing the branches are
            % drawn from changed, the seed had no ring and gets none, and
            % the limits would stay.
            if nargin < 2
                kept = [];
            end
            if isempty(obj.Ui) || ~isfield(obj.Ui, "Axes") || ~isgraphics(obj.Ui.Axes)
                return
            end
            ax = obj.Ui.Axes;
            if obj.drawnInPart() && isempty(obj.SeedAt)
                % The next run of a press: its start has no ring, and the branches
                % are drawn as they are.
                delete(findobj(ax, "Tag", "pc-diagram-seed"));
                ax.ColorOrderIndex = 1;
                obj.markNow();
                obj.showKey();
                return
            end
            was = obj.DrawnAs;
            same = ~isempty(was) && obj.View == "branches" && isempty(obj.SeedAt) ...
                && isempty(was.SeedAt) && sameDrawing(was, obj.drawnAs()) ...
                && isempty(findobj(ax, "Tag", "pc-diagram-live"));
            if same
                if isempty(kept)
                    % A redraw without KEPT takes a zoom of the user back.
                    same = isempty(obj.userLimits());
                else
                    same = isequal(kept, [ax.XLim ax.YLim]);
                end
            end
            if ~same
                obj.drawAll(kept);
                return
            end
            ax.ColorOrderIndex = 1;
            obj.markNow();
            obj.showKey();
        end

        function showKey(obj)
            % The line under the diagram that says what the line styles of
            % the drawn branches mean.
            ax = obj.Ui.Axes;
            text = "";
            drawn = findobj(ax, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            if obj.View == "branches" && ~isempty(drawn)
                % A center is not unstable, so the dashes say less.
                text = "solid stable, dashed not stable";
                if ~isempty(findobj(drawn, "LineStyle", ":"))
                    text = text + ", dotted: stability not computed";
                end
                if ~isempty(findobj(ax, "Tag", "pc-diagram-seed"))
                    text = text + ", ring: next start";
                end
                if ~isempty(findobj(ax, "Tag", "pc-diagram-mark"))
                    text = text + ", diamonds: Marks";
                end
                if ~isempty(findobj(ax, "Tag", "pc-diagram-now"))
                    text = text + ", pink: " + obj.DiagramFree + " now";
                end
            end
            if obj.View ~= "branches"
                text = obj.planeKey();
            end
            obj.Ui.Key.Text = char(text);
            obj.Ui.Key.Tooltip = char(text);
            obj.Ui.Key.Visible = matlab.lang.OnOffSwitchState(text ~= "");
            obj.Ui.Grid.RowHeight{3} = 16 * (text ~= "");
        end

        function text = planeKey(obj)
            % The line under a parameter plane: the line style of each curve type
            % drawn, what the rings are and what the pink mark is.
            ax = obj.Ui.Axes;
            pair = split(obj.View, "|");
            drawn = strings(1, 0);
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if phasecont.app.RunPanel.isCurveType(br.Type) && ~isempty(br.Alpha) ...
                        && numel(br.Free) == 2 && all(sort(br.Free(:)) == sort(pair(:)))
                    drawn(end+1) = br.Type; %#ok<AGROW>
                end
            end
            parts = strings(1, 0);
            styles = ["-" "--" "-." ":"];
            words = ["solid" "dashed" "dash-dot" "dotted"];
            for s = 1:numel(styles)
                here = unique(drawn(arrayfun(@(t) string(curveStyle(t)) == styles(s), drawn)), "stable");
                if ~isempty(here)
                    parts(end+1) = words(s) + ": " + strjoin(here, ", "); %#ok<AGROW>
                end
            end
            if ~isempty(findobj(ax, "Tag", "pc-diagram-special"))
                parts(end+1) = "rings: special points";
            end
            if ~isempty(findobj(ax, "Tag", "pc-diagram-now"))
                parts(end+1) = "pink: values now";
            end
            text = "";
            if ~isempty(parts)
                text = strjoin(parts, "; ");
            end
        end

        function drawSeedMark(obj)
            % The ring around the diagram point that is the seed. In the
            % parameter plane it sits at the seed's two parameter values.
            at = obj.SeedAt;
            if obj.View == "branches" && obj.SeedAtFree ~= "" && obj.SeedAtFree ~= obj.DiagramFree
                at = double.empty(1, 0);
            end
            % A value of a variable is no period, and the other way round: the
            % ring of the branch view shows only on the kind of axis it was
            % set on. An equilibrium has no period, so it has no ring there.
            [per, freq] = obj.periodKeys();
            timed = [per freq];
            if obj.View == "branches" && ~isempty(at) && (any(isnan(at)) ...
                    || (obj.SeedAtAxis ~= obj.YAxis && any(ismember([obj.SeedAtAxis obj.YAxis], timed))))
                at = double.empty(1, 0);
            end
            if obj.View ~= "branches" && ~isempty(obj.SeedP)
                parts = split(obj.View, "|");
                names = obj.Model.Parameters(:).';
                at = [obj.SeedP(find(names == parts(1), 1)), obj.SeedP(find(names == parts(2), 1))];
            end
            if ~isempty(at)
                line(obj.Ui.Axes, at(1), at(2), Marker = "o", MarkerSize = 15, ...
                    LineWidth = 2.5, LineStyle = "none", Color = [0.93 0.55 0.05], ...
                    MarkerFaceColor = "none", Tag = "pc-diagram-seed", ...
                    PickableParts = "none", HitTest = "off");
            end
        end

        function drawPlane(obj, kept, colors)
            % The parameter plane of the view "p|q": the curves whose free
            % parameters are p and q as lines, each with a line style of its
            % type and its name, and each special point (the codim-2 labels
            % of a curve, the LP, H, BP, ... of the branches of one
            % parameter) as a ring with its label at its values of p and q.
            ax = obj.Ui.Axes;
            parts = split(obj.View, "|");
            [pname, qname] = deal(parts(1), parts(2));
            names = obj.Model.Parameters(:).';
            ip = find(names == pname, 1);
            iq = find(names == qname, 1);
            xlabel(ax, pname, Interpreter = "none");
            ylabel(ax, qname, Interpreter = "none");
            drawn = 0;
            curves = struct("X", {}, "Y", {}, "Type", {}, "Color", {});
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if isempty(br.Alpha)
                    continue
                end
                x = zeros(0, 1);
                y = zeros(0, 1);
                onPlane = phasecont.app.RunPanel.isCurveType(br.Type) && numel(br.Free) == 2 ...
                    && all(sort(br.Free(:)) == sort([pname; qname]));
                if onPlane
                    col = find(br.Free == pname, 1);
                    x = br.Alpha(:, col);
                    y = br.Alpha(:, 3 - col);
                    color = obj.colorOf(colors(k));
                    h = line(ax, x, y, Color = color, LineWidth = 1.5, ...
                        LineStyle = curveStyle(br.Type), ...
                        Tag = "pc-diagram-curve", PickableParts = "none");
                    phasecont.internal.drawThin(h, x, y, (1:numel(x)).');
                    curves(end+1) = struct("X", x, "Y", y, "Type", br.Type, "Color", color); %#ok<AGROW>
                    drawn = drawn + 1;
                end
                sp = br.Specials;
                if ~onPlane && isempty(sp)
                    continue
                end
                sx = zeros(numel(sp), 1);
                sy = sx;
                for j = 1:numel(sp)
                    sx(j) = sp(j).P(ip);
                    sy(j) = sp(j).P(iq);
                end
                obj.Drawn(end+1) = struct("Index", k, "X", x, "Y", y, "Lo", nan(size(y)), ...
                    "SX", sx, "SY", sy, "SK", (1:numel(sp)).');
                drawn = drawn + double(~onPlane && ~isempty(sp));
            end
            allx = [obj.drawnValues("X"); obj.drawnValues("SX")];
            ally = [obj.drawnValues("Y"); obj.drawnValues("SY")];
            rx = max([max(allx) - min(allx), 0]);
            ry = max([max(ally) - min(ally), 0]);
            if rx <= 0
                rx = 1;
            end
            if ry <= 0
                ry = 1;
            end
            for d = obj.Drawn
                br = obj.Branches{d.Index};
                once = obj.firstVisits(br) == (1:numel(br.Specials)).';
                obj.drawSpecials(br.Specials(once), d.SX(once), d.SY(once), rx, ry);
            end
            obj.drawSeedMark();
            if drawn > 0
                obj.padLimits();
                obj.keepLimits(kept);
                obj.placeLabels();
                obj.nameCurves(curves);
            else
                ax.XLimMode = "auto";
                ax.YLimMode = "auto";
            end
        end

        function nameCurves(obj, curves)
            % The name of each curve beside it, clear of its own line: the
            % text starts 6 pixels along the normal of the curve there and
            % reaches into the quarter that the line does not enter. Of some
            % places along the curve and both sides it takes one whose text
            % meets no part of the curve and lies in the axes, and then the
            % one farthest from the labels of the special points and from the
            % other names.
            ax = obj.Ui.Axes;
            [sx, sy] = obj.pixelScale();
            taken = zeros(0, 2);
            for t = findobj(ax, "Tag", "pc-diagram-label").'
                taken(end+1, :) = t.UserData(1:2) .* [sx sy]; %#ok<AGROW>
            end
            low = [ax.XLim(1) * sx, ax.YLim(1) * sy];
            high = [ax.XLim(2) * sx, ax.YLim(2) * sy];
            for c = curves
                p = [c.X(:) * sx, c.Y(:) * sy];
                along = [0; cumsum(hypot(diff(p(:, 1)), diff(p(:, 2))))];
                along(~isfinite(along)) = 0;
                along = cummax(along);
                % The line at every few pixels.
                line = p;
                [s, first] = unique(along);
                if numel(s) > 1
                    line = interp1(s, p(first, :), linspace(0, s(end), ...
                        min(20000, ceil(s(end) / 3) + 1)).');
                end
                word = c.Type + " curve";
                extent = [7 * strlength(word), 16];
                best = [-1 -1 -1];
                at = p(1, :);
                corner = [1 1];
                for f = [0.5 0.3 0.7 0.15 0.85]
                    i = find(along >= f * max(along), 1);
                    if isempty(i)
                        continue
                    end
                    t = p(min(i + 1, end), :) - p(max(i - 1, 1), :);
                    if ~all(isfinite(t)) || ~any(t)
                        t = [1 0];
                    end
                    d = Inf;
                    if ~isempty(taken)
                        d = min(hypot(taken(:, 1) - p(i, 1), taken(:, 2) - p(i, 2)));
                    end
                    for side = [1 -1]
                        n = side * [-t(2), t(1)] / norm(t);
                        q = 2 * (n >= 0) - 1;
                        from = p(i, :) + 6 * n;
                        lo = min(from, from + q .* extent);
                        hi = lo + extent;
                        score = [~any(all(line >= lo - 1 & line <= hi + 1, 2)), ...
                            all(lo >= low & hi <= high), min(d, 60)];
                        k = find(score ~= best, 1);
                        if ~isempty(k) && score(k) > best(k)
                            best = score;
                            at = from;
                            corner = q;
                            anchor = p(i, :);
                        end
                    end
                end
                if best(1) < 0
                    continue
                end
                taken(end+1, :) = anchor; %#ok<AGROW>
                horizontal = "left";
                if corner(1) < 0
                    horizontal = "right";
                end
                vertical = "bottom";
                if corner(2) < 0
                    vertical = "top";
                end
                text(ax, at(1) / sx, at(2) / sy, word, Color = c.Color, ...
                    HorizontalAlignment = horizontal, VerticalAlignment = vertical, ...
                    Tag = "pc-diagram-name", PickableParts = "none", HitTest = "off");
            end
        end

        function v = drawnValues(obj, field)
            % All the values of one field of the Drawn entries, as a column.
            v = zeros(0, 1);
            for d = obj.Drawn
                v = [v; d.(field)(:)]; %#ok<AGROW>
            end
            v = v(isfinite(v));
        end

        function drawSpecials(obj, sp, px, py, rx, ry)
            % A ring and the label at each special point SP, drawn at
            % (PX, PY); RX and RY are the ranges of the axes that place the
            % label up and to the right of its ring.
            ax = obj.Ui.Axes;
            edge = ax.XColor;
            face = ax.Color;
            if ~isnumeric(face)
                face = ancestor(ax, "figure").Color;
            end
            for j = 1:numel(sp)
                line(ax, px(j), py(j), LineStyle = "none", Marker = "o", MarkerSize = 7, ...
                    MarkerEdgeColor = edge, MarkerFaceColor = face, ...
                    Tag = "pc-diagram-special", PickableParts = "none");
                text(ax, px(j) + 0.015 * rx, py(j) + 0.015 * ry, sp(j).Label, ...
                    Color = edge, FontWeight = "bold", ...
                    HorizontalAlignment = "left", VerticalAlignment = "bottom", ...
                    UserData = [px(j) py(j) 0.015 * rx 0.015 * ry], ...
                    Tag = "pc-diagram-label", PickableParts = "none", HitTest = "off", Clipping = "on");
            end
        end

        function placeLabels(obj)
            % Labels of points at one place are written once, joined. A label
            % that would lie on an earlier one goes to another side
            % of its point (lower right, upper left, lower left), and then
            % higher up. A label that a curve crosses takes the side that
            % the curves cross least. The sizes are estimated in pixels of
            % the axes.
            labels = flipud(findobj(obj.Ui.Axes, "Tag", "pc-diagram-label"));
            [sx, sy] = obj.pixelScale();
            labels = oneLabelAPlace(labels, sx, sy);
            obj.nameZeroHopf(labels, sx);
            curve = obj.curvePixels(sx, sy);
            frame = [obj.Ui.Axes.XLim * sx, obj.Ui.Axes.YLim * sy];
            placed = zeros(0, 4);
            for k = 1:numel(labels)
                t = labels(k);
                at = t.UserData;
                wide = 8 * strlength(string(t.String)) + 2;
                tall = 16;
                % Columns: x side (1 right, -1 left), y side (1 up, -1
                % down), steps of one label height further up.
                tries = [1 1 0; 1 -1 0; -1 1 0; -1 -1 0; ones(8, 2) (1:8).'];
                seeded = ~isempty(obj.SeedAt) ...
                    && all(abs((at(1:2) - obj.SeedAt) .* [sx sy]) < 1);
                pick = [];
                for j = 1:size(tries, 1)
                    c = tries(j, :).';
                    off = [at(3) * sx, at(4) * sy];
                    if (seeded || ~isequal(c, [1; 1; 0])) && sx ~= 1
                        % A moved label, and the label of the seed, stay
                        % clear of the ring of the seed.
                        off = max(off, [9 12]);
                    end
                    x0 = at(1) * sx + c(1) * off(1);
                    y0 = at(2) * sy + c(2) * off(2) + c(3) * tall;
                    box = [x0 - wide * (c(1) < 0), x0 + wide * (c(1) > 0), ...
                        y0 - tall * (c(2) < 0), y0 + tall * (c(2) > 0)];
                    free = isempty(placed) || all(box(2) <= placed(:, 1) | box(1) >= placed(:, 2) ...
                        | box(4) <= placed(:, 3) | box(3) >= placed(:, 4));
                    if ~free
                        continue
                    end
                    crossed = nnz(curve(:, 1) > box(1) & curve(:, 1) < box(2) ...
                        & curve(:, 2) > box(3) & curve(:, 2) < box(4));
                    inside = box(1) >= frame(1) && box(2) <= frame(2) ...
                        && box(3) >= frame(3) && box(4) <= frame(4);
                    if isempty(pick) || (j <= 4 && inside && crossed < pick.Crossed)
                        pick = struct("C", c, "X", x0, "Y", y0, "Box", box, "Crossed", crossed);
                    end
                    if pick.Crossed == 0 || j >= 4
                        break
                    end
                end
                if ~isempty(pick)
                    [c, x0, y0, box] = deal(pick.C, pick.X, pick.Y, pick.Box);
                end
                placed(end+1, :) = box; %#ok<AGROW>
                if seeded || ~isequal(c, [1; 1; 0])
                    sides = ["right" "left"];
                    ends = ["top" "bottom"];
                    t.HorizontalAlignment = sides((c(1) > 0) + 1);
                    t.VerticalAlignment = ends((c(2) > 0) + 1);
                    t.Position = [x0 / sx, y0 / sy, 0];
                end
            end
        end

        function nameZeroHopf(obj, labels, sx)
            % A fold and a Hopf point at one place that the engine calls a
            % zero-Hopf point are labeled "LP H (ZH)". The stored labels stay.
            if obj.View ~= "branches"
                return
            end
            at = zeros(1, 0);
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                w = br.Warnings(contains(br.Warnings, "zero-Hopf point"));
                if isscalar(br.Free) && br.Free == obj.DiagramFree && ~isempty(w)
                    sp = br.Specials;
                    hopf = sp(string({sp.Label}) == "H");
                    for j = 1:numel(w)
                        % A warning names the value of the point, or its row.
                        v = regexp(w(j), "^H point at \S+ = ([^:]+):", "tokens", "once");
                        if ~isempty(v)
                            at(end+1) = str2double(v(1)); %#ok<AGROW>
                        end
                        v = regexp(w(j), "of the H point near point (\d+):", "tokens", "once");
                        if ~isempty(v)
                            near = hopf([hopf.Index] == str2double(v(1)));
                            at = [at arrayfun(@(s) s.P(br.FreeIndex), near(:).')]; %#ok<AGROW>
                        end
                    end
                end
            end
            for t = labels(:).'
                parts = split(string(t.String), ", ");
                % The warning gives six digits of the value.
                here = any(abs(at - t.UserData(1)) <= max(6 / sx, 1e-5 * abs(t.UserData(1))));
                if here && any(parts == "LP") && any(parts == "H")
                    rest = parts(parts ~= "LP" & parts ~= "H");
                    t.String = char(strjoin(["LP H (ZH)"; rest], ", "));
                end
            end
        end

        function points = curvePixels(obj, sx, sy)
            % Points along the drawn curves in pixels, at most 3 apart; none
            % while the size of the axes is not known. A segment is cut to
            % the axes and a margin of 200 pixels first, so that a deep zoom
            % of the user does not make points without end.
            points = zeros(0, 2);
            if sx == 1 && sy == 1
                return
            end
            low = [obj.Ui.Axes.XLim(1) * sx, obj.Ui.Axes.YLim(1) * sy] - 200;
            high = [obj.Ui.Axes.XLim(2) * sx, obj.Ui.Axes.YLim(2) * sy] + 200;
            for d = obj.Drawn
                for y = [{d.Y}, {d.Lo}]
                    if numel(d.X) < 2
                        continue
                    end
                    p = [d.X(:) * sx, y{1}(:) * sy];
                    d1 = diff(p);
                    p = p(1:end-1, :);
                    % The part t0 <= t <= t1 of each segment that lies inside.
                    ta = (low - p) ./ d1;
                    tb = (high - p) ./ d1;
                    enter = min(ta, tb);
                    leave = max(ta, tb);
                    flat = d1 == 0;
                    out = flat & (p < low | p > high);
                    enter(flat) = -Inf;
                    leave(flat) = Inf;
                    leave(out) = -Inf;
                    t0 = max(0, max(enter, [], 2));
                    t1 = min(1, min(leave, [], 2));
                    in = t1 >= t0 & all(isfinite(p), 2) & all(isfinite(d1), 2);
                    p = p(in, :) + t0(in, 1) .* d1(in, :);
                    d1 = (t1(in, 1) - t0(in, 1)) .* d1(in, :);
                    n = ceil(hypot(d1(:, 1), d1(:, 2)) / 3);
                    % Columns also when one segment is left.
                    at = reshape(repelem((1:numel(n)).', n), [], 1);
                    first = cumsum(n) - n;
                    t = ((1:numel(at)).' - reshape(first(at), [], 1)) ./ reshape(n(at), [], 1);
                    points = [points; p(at, :) + t .* d1(at, :)]; %#ok<AGROW>
                end
            end
        end

        function padLimits(obj)
            % Room around the drawn branches for the labels of the special
            % points: a label sits up and to the right of its point, so the
            % limits leave 14 % of the y range above the data and 10 % of
            % the x range to the right of it.
            ax = obj.Ui.Axes;
            x = zeros(0, 1);
            y = zeros(0, 1);
            [Y, Lo] = obj.limitValues();
            for i = 1:numel(obj.Drawn)
                d = obj.Drawn(i);
                x = [x; d.X(:); d.SX(:)]; %#ok<AGROW>
                y = [y; Y{i}(:); Lo{i}(:); d.SY(:)]; %#ok<AGROW>
            end
            x = x(isfinite(x));
            y = y(isfinite(y));
            if isempty(x) || isempty(y)
                return
            end
            [tx, ty] = obj.residueLevels(x, y);
            ax.XLim = padRange(min(x), max(x), 0.04, 0.10, tx);
            ax.YLim = padRange(min(y), max(y), 0.06, 0.14, ty);
            obj.frameOnSlider();
            obj.Padded = [ax.XLim ax.YLim];
        end

        function [tx, ty] = residueLevels(obj, x, y)
            % What is no more than rounding residue on the x and on the y
            % axis of the diagram, whose data are X and Y. A state has the
            % rounding level of its axis in the plane (PhasePlane.roundingOf).
            % A parameter, a period and a frequency have no axis there:
            % for them it is 1e-12 of the largest size of their data, of
            % the parameter's value of now and of the From to To of the runs,
            % so that no unit of theirs is assumed.
            tx = 0;
            ty = 0;
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            largest = @(v) max([abs(v(isfinite(v))); 0]);
            wide = 0;
            for k = 1:numel(obj.BranchCalls)
                call = obj.BranchCalls{k};
                if ~isempty(call) && isscalar(obj.Branches{k}.Free) ...
                        && obj.Branches{k}.Free == obj.DiagramFree
                    b = lastValue(call(3:end), "Bounds");
                    if numel(b) == 2 && all(isfinite(b))
                        wide = max(wide, abs(diff(b)));
                    end
                end
            end
            level = @(name, v) 1e-12 * max([largest(v), wide, ...
                largest(plane.Params(obj.Model.Parameters == name))]);
            if obj.View == "branches"
                tx = level(obj.DiagramFree, x);
                if obj.cycleAxis() == ""
                    ty = plane.roundingOf(obj.YAxis);
                else
                    ty = 1e-12 * largest(y);
                end
            else
                parts = split(obj.View, "|");
                tx = level(parts(1), x);
                ty = level(parts(2), y);
            end
        end

        function frameOnSlider(obj)
            % A run with empty From and To goes far past the range the user
            % works in: the diagram then shows the range of the slider of its
            % parameter. A double click shows all, and so does a branch whose
            % own From and To reach outside that range.
            obj.Flags = bitand(obj.Flags, bitcmp(obj.FramedBit));
            if obj.View ~= "branches" || bitand(obj.Flags, obj.ShowAllBit) ~= 0
                return
            end
            r = obj.sliderRange(obj.DiagramFree);
            if isempty(r)
                return
            end
            open = false;
            beyond = false;
            y = zeros(0, 1);
            [Y, Lo] = obj.limitValues();
            for i = 1:numel(obj.Drawn)
                d = obj.Drawn(i);
                if d.Index > numel(obj.BranchCalls) || isempty(obj.BranchCalls{d.Index})
                    return   % a branch of a session file: its bounds are not known
                end
                call = obj.BranchCalls{d.Index};
                % A value that is rounding residue beside an end of the
                % range is on it, not past it.
                tx = obj.residueLevels(d.X, d.Y);
                out = any(d.X < r(1) - tx | d.X > r(2) + tx);
                if any(strcmpi("Bounds", string(call(3:2:end))))
                    if out
                        return
                    end
                else
                    open = true;
                end
                beyond = beyond || out;
                in = d.X >= r(1) - tx & d.X <= r(2) + tx;
                at = d.SX >= r(1) - tx & d.SX <= r(2) + tx;
                y = [y; Y{i}(in); Lo{i}(in); d.SY(at)]; %#ok<AGROW>
            end
            y = y(isfinite(y));
            if ~open || ~beyond || isempty(y)
                return
            end
            obj.Ui.Axes.XLim = r;
            [~, ty] = obj.residueLevels(r(:), y);
            obj.Ui.Axes.YLim = padRange(min(y), max(y), 0.06, 0.14, ty);
            % The labels were set a step of the whole branch from their rings.
            for t = reshape(findobj(obj.Ui.Axes, "Tag", "pc-diagram-label"), 1, [])
                t.UserData(3:4) = 0.015 * [diff(r), diff(obj.Ui.Axes.YLim)];
                t.Position(1:2) = t.UserData(1:2) + t.UserData(3:4);
            end
            obj.Flags = bitor(obj.Flags, obj.FramedBit);
        end

        function r = sliderRange(obj, name)
            % [From To] of the first slider of parameter NAME, or [] when no
            % slider moves it. The rows are asked, not found in the window:
            % every redraw of the diagram comes here.
            r = [];
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            s = plane.sliderRows();
            k = find(s.Codes == "p:" + name & s.Ranges(:, 1).' < s.Ranges(:, 2).', 1);
            if ~isempty(k)
                r = s.Ranges(k, :);
            end
        end

        function kept = userLimits(obj)
            % [XLim YLim] when the user has zoomed or moved the diagram since
            % it was drawn, else [].
            ax = obj.Ui.Axes;
            kept = [];
            if ~isempty(obj.Padded) && isgraphics(ax) && ~isequal([ax.XLim ax.YLim], obj.Padded)
                kept = [ax.XLim ax.YLim];
            end
        end

        function keepLimits(obj, kept)
            if ~isempty(kept)
                obj.Ui.Axes.XLim = kept(1:2);
                obj.Ui.Axes.YLim = kept(3:4);
            end
        end

        function drawBranch(obj, k, color)
            ax = obj.Ui.Axes;
            br = obj.Branches{k};
            x = br.Alpha(:, 1);
            way = obj.cycleAxis();
            if way == ""
                [hi, lo] = obj.reduce(br, br.U);
            elseif br.Type == "LC"
                hi = br.Period(:);
                if way == "frequency"
                    hi = 1 ./ hi;
                end
                lo = nan(size(hi));
            else
                % An equilibrium has no period.
                return
            end
            stable = br.Stable(:);
            if numel(stable) ~= numel(x)
                stable = false(size(x));
            end
            sp = br.Specials;
            px = zeros(numel(sp), 1);
            py = px;
            low = px;
            for j = 1:numel(sp)
                px(j) = sp(j).P(br.FreeIndex);
                if way == ""
                    [h, l] = obj.reduce(br, sp(j).U(:).');
                else
                    h = obj.specialY(br, sp(j));
                    l = NaN;
                end
                py(j) = h;
                low(j) = l;
            end
            % The stability of the cycles of a delay model is not computed.
            unknown = br.Type == "LC" && size(br.Tests, 2) == 0;
            % A closed loop is drawn over one lap: over many, the dashes of
            % the laps fill each other's gaps. Its rows all stay for the
            % clicks and the limits.
            rows = (1:numel(x)).';
            drawnSp = sp;
            % The two halves of a press can go round the same loop: the
            % second draws no lines over the first.
            twin = false;
            at = (1:numel(sp)).';
            if br.Stop == "MaxSteps" && br.Type == "EP" ...
                    && ~obj.constantParameter(br, obj.callOf(k))
                lap = obj.backAtStart(br);
                if lap > 0
                    twin = obj.loopDrawn(br, lap);
                    rows = (1:lap).';
                    at = find(reshape([sp.Index], [], 1) <= lap);
                    drawnSp = sp(at);
                end
            end
            % The way back from near the far end of a new branch follows that
            % branch again down to its branch point. Those rows are drawn
            % already: a second set of lines over them would fill the gaps of
            % the dashes, and its points would be marked twice.
            [from, other] = obj.retraced(br);
            if from > 1
                rows = rows(rows >= from);
                index = reshape([sp.Index], [], 1);
                at = at(index(at) >= from);
                % The lines count their rows from FROM on.
                drawnSp = struct("Label", {sp(at).Label}, "Index", ...
                    num2cell(reshape([sp(at).Index], 1, []) - from + 1));
            end
            if ~twin
                alpha = x;
                value = hi;
                if from > 1
                    % Row FROM is drawn at the branch point itself, so that
                    % the lines leave no gap there.
                    alpha(from) = other.Alpha(1, 1);
                    value(from) = obj.reduce(br, other.U(1, :));
                end
                stabilityRuns(ax, alpha(rows), value(rows), stable(rows), color, drawnSp, ...
                    px(at), py(at), unknown);
            end
            if br.Type == "LC" && way == ""
                stabilityRuns(ax, x, lo, stable, color, sp, px, low, unknown);
            end
            rx = max(x) - min(x);
            ry = max([hi; lo(~isnan(lo))]) - min([hi; lo(~isnan(lo))]);
            % A point that a closed loop passes again has one ring.
            once = obj.firstVisits(br) == (1:numel(sp)).';
            if from > 1
                for j = find(once & reshape([sp.Index], [], 1) < from - 1).'
                    once(j) = ~obj.hasPoint(other, sp(j));
                end
            end
            obj.drawSpecials(sp(once), px(once), py(once), rx, ry);
            if ~isempty(obj.Marks)
                obj.drawMarks(k, br, color);
            end
            entry = struct("Index", k, "X", x, "Y", hi, "Lo", lo, ...
                "SX", px, "SY", py, "SK", (1:numel(sp)).');
            obj.Drawn(end+1) = entry;
            % A branch of fixed points of F^K of a map: the other points of
            % each cycle. A click there is a click on the stored row.
            none = zeros(0, 1);
            for other = obj.imagesOf(br)
                [oh, ~] = obj.reduce(br, other.U);
                [os, ~] = obj.reduce(br, other.Special);
                if ~twin
                    stabilityRuns(ax, x(rows), oh(rows), stable(rows), color, drawnSp, ...
                        px(at), os(at), false);
                end
                obj.Drawn(end+1) = struct("Index", k, "X", x, "Y", oh, ...
                    "Lo", nan(size(oh)), "SX", none, "SY", none, "SK", none);
            end
        end

        function [row, other] = retraced(obj, br)
            % ROW is the row of the equilibrium branch BR down to which it
            % follows again the rows of the earlier drawn branch OTHER, or 1
            % when it does not. OTHER starts at a branch point, and BR starts
            % at a row in the far half of OTHER and goes back to that point.
            row = 1;
            other = [];
            if br.Type ~= "EP" || size(br.U, 1) < 3
                return
            end
            for k = [obj.Drawn.Index]
                drawn = obj.Branches{k};
                if drawn.Type ~= "EP" || ~isequal(drawn.FreeIndex, br.FreeIndex) ...
                        || ~isequal(drawn.P([1:drawn.FreeIndex-1, drawn.FreeIndex+1:end]), ...
                        br.P([1:br.FreeIndex-1, br.FreeIndex+1:end]))
                    continue
                end
                % A run that starts at a row of a branch has that row first.
                i = find(all(drawn.U == br.U(1, :), 2), 1);
                if isempty(i) || i <= size(drawn.U, 1) / 2 || drawn.Alpha(i, 1) ~= br.Alpha(1, 1) ...
                        || ~obj.startsAtPoint(drawn)
                    continue
                end
                X = [br.U, br.Alpha(:, 1)];
                Z = [drawn.U(1:i, :), drawn.Alpha(1:i, 1)];
                long = max(Z, [], 1) - min(Z, [], 1);
                long(~(long > 0)) = 1;
                X = X ./ long;
                Z = Z ./ long;
                [far, last] = min(vecnorm(X - Z(1, :), 2, 2));
                near = diff(X(max(last - 1, 1):min(last + 1, size(X, 1)), :), 1, 1);
                if last < 2 || far > max(vecnorm(near, 2, 2))
                    continue
                end
                along = diff(Z, 1, 1);
                chord = vecnorm(along, 2, 2);
                on = true;
                for j = max(2, round(last * [1 2 3] / 4))
                    t = min(max(sum((X(j, :) - Z(1:end-1, :)) .* along, 2) ...
                        ./ max(chord.^2, realmin), 0), 1);
                    off = vecnorm(X(j, :) - Z(1:end-1, :) - t .* along, 2, 2);
                    % A chord misses its curve by less than its length.
                    on = on && any(off <= chord);
                end
                if on
                    % The row beside the point on the side of the drawn rows.
                    row = last - (sum((X(last, :) - Z(1, :)) .* along(1, :)) < 0);
                    other = drawn;
                    return
                end
            end
        end

        function tf = startsAtPoint(obj, br)
            % Whether BR starts at a branch point of a drawn branch.
            tf = false;
            point = struct("Label", "BP", "U", br.U(1, :).', "P", br.P);
            point.P(br.FreeIndex) = br.Alpha(1, 1);
            for k = reshape(unique([obj.Drawn.Index]), 1, [])
                tf = tf || obj.hasPoint(obj.Branches{k}, point);
            end
        end

        function tf = hasPoint(obj, br, point)
            % Whether BR has a special point with the label of POINT at its
            % place, within SameBranch.
            tf = false;
            sp = br.Specials;
            for j = 1:numel(sp)
                if sp(j).Label == point.Label ...
                        && abs(sp(j).P(br.FreeIndex) - point.P(br.FreeIndex)) ...
                        <= obj.SameBranch * max(1, abs(point.P(br.FreeIndex))) ...
                        && obj.sameState(sp(j).U(:), point.U(:))
                    tf = true;
                    return
                end
            end
        end

        function tf = loopDrawn(obj, br, lap)
            % Whether an earlier drawn branch goes round the closed loop of
            % the equilibrium branch BR, whose first lap ends at row LAP: it
            % has the same start and the same parameters, and three rows of
            % the lap of BR lie on it.
            tf = false;
            for k = reshape(unique([obj.Drawn.Index]), 1, [])
                other = obj.Branches{k};
                if other.Type ~= "EP" || other.Stop ~= "MaxSteps" ...
                        || ~isequal(other.FreeIndex, br.FreeIndex) ...
                        || ~isequal(other.P([1:other.FreeIndex-1, other.FreeIndex+1:end]), ...
                        br.P([1:br.FreeIndex-1, br.FreeIndex+1:end])) ...
                        || abs(other.Alpha(1) - br.Alpha(1)) ...
                        > obj.SameBranch * max(1, abs(br.Alpha(1))) ...
                        || ~obj.sameState(other.U(1, :).', br.U(1, :).')
                    continue
                end
                last = obj.backAtStart(other);
                if last == 0
                    continue
                end
                line_ = [other.U(1:last, :), other.Alpha(1:last)];
                from = line_(1:end-1, :);
                along = diff(line_);
                long = vecnorm(along, 2, 2);
                tf = true;
                for i = max(1, round(lap * [1 2 3] / 4))
                    q = [br.U(i, :), br.Alpha(i)];
                    t = min(max(sum((q - from) .* along, 2) ./ max(long.^2, realmin), 0), 1);
                    off = vecnorm(q - from - t .* along, 2, 2);
                    % A chord misses its curve by less than its length.
                    tf = tf && any(off <= long);
                end
                if tf
                    return
                end
            end
        end

        % ---- clicks ----

        function onAxesClick(obj, ev)
            % A plain left press; releaseDiagram decides whether it was a
            % click. A drag with the right or middle button moves the
            % diagram, and a double click draws the whole diagram.
            fig = ancestor(obj.Ui.Axes, "figure");
            plane = obj.Studio.Plane;
            % A move whose release has not come yet ends here.
            plane.panAxes([]);
            how = string(fig.SelectionType);
            if how ~= "normal"
                if how == "open" && ~obj.Busy
                    obj.Flags = bitor(obj.Flags, obj.ShowAllBit);
                    obj.drawAll();
                elseif any(how == ["alt" "extend"])
                    plane.panAxes(obj.Ui.Axes);
                end
                return
            end
            if isprop(ev, "IntersectionPoint") || isfield(ev, "IntersectionPoint")
                p = ev.IntersectionPoint;
            else
                p = obj.Ui.Axes.CurrentPoint(1, :);
            end
            obj.Click = struct("Point", p(1:2), "Pixel", pointerPixel(fig));
            fig.WindowButtonUpFcn = @(~, ~) releaseOn(obj);
        end

        function [sx, sy] = pixelScale(obj)
            % Pixels per data unit of the diagram axes.
            size = obj.plotSize();
            sx = size(1) / diff(obj.Ui.Axes.XLim);
            sy = size(2) / diff(obj.Ui.Axes.YLim);
        end

        function [size, laidOut] = plotSize(obj)
            % Width and height of the diagram axes in pixels. A window that
            % is not laid out yet, as one that is not shown, reports a few
            % pixels or none; it counts as one of a usual size, since a click
            % would else be near everything.
            pos = getpixelposition(obj.Ui.Axes);
            size = pos(3:4);
            laidOut = all(size >= 100);
            if ~laidOut
                size = [500 300];
            end
        end

        function hit = nearest(obj, x, y)
            % The special point within SpecialPixels of (x, y), else the
            % point of a curve within NearPixels, else empty. Where two
            % branches are as near, within a pixel, the newer one wins: a
            % run with a wider range covers an older one.
            hit = [];
            [sx, sy] = obj.pixelScale();
            best = Inf;
            for d = fliplr(obj.Drawn)
                for j = 1:numel(d.SX)
                    dist = hypot((d.SX(j) - x) * sx, (d.SY(j) - y) * sy);
                    older = ~isempty(hit) && d.Index ~= hit.Branch;
                    if dist <= obj.SpecialPixels && dist < best - older
                        best = dist;
                        at = [d.SX(j), d.SY(j)];
                        hit = obj.specialHit(d, j, sx, sy);
                    end
                end
            end
            if ~isempty(hit)
                hit = obj.nextHere(hit, at, sx, sy);
                return
            end
            best = Inf;
            for j = 1:numel(obj.Marked)
                m = obj.Marked{j};
                dist = hypot((m.X - x) * sx, (m.Y - y) * sy);
                if dist <= obj.SpecialPixels && dist < best
                    best = dist;
                    hit = struct("Branch", m.Branch, "Index", m.Mark.Row, "Special", 0, ...
                        "Label", "", "Mark", m.Mark);
                end
            end
            if ~isempty(hit)
                return
            end
            best = Inf;
            for d = fliplr(obj.Drawn)
                if isempty(d.X)
                    continue
                end
                ys = {d.Y, d.Lo};
                for c = 1:2
                    v = ys{c};
                    if all(isnan(v))
                        continue
                    end
                    dist = hypot((d.X - x) * sx, (v - y) * sy);
                    [m, k] = min(dist);
                    older = ~isempty(hit) && d.Index ~= hit.Branch;
                    if m <= obj.NearPixels && m < best - older
                        best = m;
                        hit = struct("Branch", d.Index, "Index", k, "Special", 0, "Label", "");
                    end
                end
            end
        end

        function k = pointOf(~, d, x, y, sx, sy)
            dist = hypot((d.X - x) * sx, (d.Y - y) * sy);
            [~, k] = min(dist);
        end

        function hit = specialHit(obj, d, j, sx, sy)
            % The hit on special point J of the drawn branch D.
            sp = obj.Branches{d.Index}.Specials(d.SK(j));
            % The index of the special point on the branch is the point
            % nearest to it along the curve.
            if isempty(d.X)
                k = sp.Index;
            else
                k = obj.pointOf(d, d.SX(j), d.SY(j), sx, sy);
            end
            hit = struct("Branch", d.Index, "Index", k, "Special", d.SK(j), "Label", sp.Label);
        end

        function hit = nextHere(obj, hit, at, sx, sy)
            % Points of other names lie at AT, the place of HIT, within the
            % 6 pixels that join their labels: a click on the one picked last
            % takes the next one, and AlsoHere names the one after that.
            list = {hit};
            names = string(hit.Label);
            for d = fliplr(obj.Drawn)
                for j = 1:numel(d.SX)
                    if abs(d.SX(j) - at(1)) * sx <= 6 && abs(d.SY(j) - at(2)) * sy <= 6
                        other = obj.specialHit(d, j, sx, sy);
                        if ~any(names == other.Label)
                            list{end+1} = other; %#ok<AGROW>
                            names(end+1) = other.Label; %#ok<AGROW>
                        end
                    end
                end
            end
            if isscalar(list)
                return
            end
            [names, order] = sort(names);
            list = list(order);
            i = find(names == hit.Label, 1);
            if isscalar(obj.Model.Parameters)
                % The first click takes a point that a run starts from.
                can = find(cellfun(@(h) ~isempty(phasecont.app.RunPanel.typesFor( ...
                    obj.Model, obj.Branches{h.Branch}.Type, h.Label)), list), 1);
                if ~isempty(can)
                    i = can;
                end
            end
            for k = 1:numel(list)
                if isequal(obj.LastPick, [list{k}.Branch, list{k}.Special])
                    i = mod(k, numel(list)) + 1;
                end
            end
            hit = list{i};
            next = mod(i, numel(list)) + 1;
            obj.AlsoHere = names(next);
            % Of one parameter, a curve point starts nothing: no click is
            % asked for it.
            if isscalar(obj.Model.Parameters) && isempty(phasecont.app.RunPanel.typesFor( ...
                    obj.Model, obj.Branches{list{next}.Branch}.Type, list{next}.Label))
                obj.AlsoHere = "";
            end
        end

        function applyPick(obj, hit)
            % Move the plane to the picked point, make a labeled point the
            % seed (offering the types of run that start there), and say
            % what happened.
            br = obj.Branches{hit.Branch};
            plane = obj.Studio.Plane;
            % A zoom of the diagram stays over a click.
            zoomed = obj.userLimits();
            moved = false;
            obj.PickedBranch = hit.Branch;
            n = numel(obj.Model.Variables);
            special = hit.Special > 0;
            label = "";
            obj.LastPick = double.empty(1, 0);
            if special
                sp = br.Specials(hit.Special);
                label = sp.Label;
                obj.LastPick = [hit.Branch, hit.Special];
            end
            orbitType = any(br.Type == ["LC" "LPC" "PD" "NS" "HOM"]) && ~obj.Model.IsMap;
            orbit = zeros(0, n);
            if special
                values = sp.P(br.FreeIndex).';
                u = sp.U(:);
                if orbitType
                    orbit = reshape(u, n, []).';
                    u = orbit(1, :).';
                end
            else
                k = hit.Index;
                values = br.Alpha(k, :);
                mark = [];
                if isfield(hit, "Mark") && ~hit.Mark.Cycle
                    mark = hit.Mark;
                    values = mark.X;
                end
                if orbitType
                    [~, orbit] = br.cycle(k);
                    u = orbit(1, :).';
                else
                    u = br.U(k, :).';
                    if ~isempty(mark)
                        u = mark.State.';
                    end
                end
            end
            obj.SeedAt = double.empty(1, 0);
            obj.SeedP = double.empty(1, 0);
            if special
                obj.SeedAt = obj.specialAt(br, sp);
                obj.SeedAtAxis = obj.YAxis;
                obj.SeedP = sp.P(:).';
                obj.SeedAtFree = "";
                if isscalar(br.Free)
                    obj.SeedAtFree = br.Free;
                end
            end
            % The plane takes every parameter of the point: the branch's own
            % values, with its free ones at the point.
            names = obj.Model.Parameters(:);
            if special
                pv = sp.P(:);
            else
                pv = br.P(:);
                pv(br.FreeIndex) = values(:);
            end
            also = strings(0, 1);
            if ~isempty(plane) && isvalid(plane)
                other = pv ~= plane.Params(:);
                other(br.FreeIndex) = false;
                also = compose("%s = %.6g", names(other), pv(other));
                obj.Flags = bitor(obj.Flags, obj.PickBit);
                done = onCleanup(@() obj.pickDone());
                moved = plane.moveKeepingRuns(names.', pv.', u, orbit);
                clear done
            end
            % Should a line below fail, the runs are still computed with the
            % values that the plane has now.
            if moved
                obj.Flags = bitor(obj.Flags, obj.OwedBit);
            end
            owed = onCleanup(@() obj.payOwed());
            msg = strjoin(compose("%s = %.6g", br.Free(:), values(:)), ", ") + ".";
            msg = strip(msg + " " + pointWords(label));
            if isfield(hit, "Mark")
                if hit.Mark.Cycle
                    msg = msg + sprintf(" A mark: the computed point nearest to %.6g.", hit.Mark.Value);
                elseif obj.Model.IsDelay
                    msg = msg + " A mark: the state is interpolated between computed points.";
                else
                    what = "equilibrium";
                    if obj.Model.IsMap
                        what = "fixed point";
                    end
                    msg = msg + " A mark: the " + what + " computed at that value.";
                end
            end
            if obj.AlsoHere ~= ""
                msg = msg + " The " + obj.AlsoHere + " point lies here too: click again for it.";
                obj.AlsoHere = "";
            end
            if ~isempty(also)
                msg = msg + " Also set " + strjoin(also, ", ") + ", as on this branch.";
            end
            if ~special && br.Type == "LC"
                msg = msg + " " + obj.cycleFacts(br, hit.Index, orbit);
            end
            types = phasecont.app.RunPanel.typesFor(obj.Model, br.Type, label);
            call = cell(1, 0);
            if hit.Branch <= numel(obj.BranchCalls)
                call = obj.BranchCalls{hit.Branch};
            end
            repeat = cell(1, 0);
            if special && any(label == ["BP" "BPC"]) && ~isempty(call) && ~isempty(types)
                count = sum(string({br.Specials(1:hit.Special).Label}) == label);
                [repeat, sw, reach] = obj.switchCall(br, hit, call, label + count);
            end
            if ~isempty(repeat)
                % A branch point is not a start: repeat the run that made
                % the branch and switch at this point.
                call = repeat;
                obj.clearStart();
                dirWas = string(obj.Ui.Direction.Value);
                obj.Pending = struct("Call", {call}, "Switch", sw, ...
                    "Branch", hit.Branch, "Run", obj.BranchRuns(hit.Branch), "Boxes", strings(1, 4), ...
                    "More", "", "Free", obj.Free, "Reach", reach, ...
                    "DirWas", dirWas, "DirSet", "");
                % While the boxes are filled, no change of Free drops it.
                waiting = obj.Pending;
                obj.Pending = [];
                obj.fillFromCall(call);
                obj.Pending = waiting;
                obj.Pending.Boxes = obj.boxTexts();
                obj.Pending.More = string(obj.Ui.More.Value);
                obj.Pending.Free = obj.Free;
                obj.Pending.DirSet = string(obj.Ui.Direction.Value);
                obj.Ui.Switch.Value = char(sw);
                obj.offerTypes(types);
                obj.showSeed();
                if isempty(reach)
                    msg = msg + sprintf(" %s point: Start repeats the run of this branch and switches at %s.", ...
                        label, sw);
                else
                    msg = msg + sprintf(" %s point: Start runs from a point of this branch before it and switches at this %s.", ...
                        label, label);
                end
                if label == "BPC"
                    msg = msg + " Add SwitchDirection = 1 or -1 to More.";
                end
            elseif special && any(label == ["BP" "BPC"]) && ~isempty(types)
                % A branch of a session file has no stored run to repeat,
                % and a branch point is no start: no seed.
                obj.SeedAt = double.empty(1, 0);
                obj.SeedP = double.empty(1, 0);
                % Nothing picked before stays either: Start would run an
                % earlier switch, or an earlier equilibrium seed solved
                % again at these values, onto the branch point itself.
                obj.clearStart();
                obj.offerTypes([]);
                obj.fillState();
                obj.showSeed();
                if isempty(call)
                    msg = msg + " " + label + " point: a session file does not keep how this " ...
                        + "branch was run, so no switch can start here. Run it again from a " ...
                        + "point before the " + label + ", then click the new " + label + ".";
                elseif label == "BPC"
                    msg = msg + " BPC point: this branch point cannot be reached this way. " ...
                        + "A run of cycles starts at an H point, so none can start on this " ...
                        + "switched branch.";
                else
                    msg = msg + " " + label + " point: this branch point cannot be reached " ...
                        + "this way. Start a run at a point of this branch, then click its " ...
                        + label + ".";
                end
            elseif isempty(types)
                note = "";
                if special
                    why = "";
                    if label == "BP" && obj.Model.IsDelay
                        % No run starts at the value of the point itself.
                        msg = msg + " BP point: a delay model has no switch here. To follow " ...
                            + "the other branch, set " + br.Free + " a little above or below this " ...
                            + "value, type a State near that branch and press Start.";
                    else
                        if isscalar(obj.Model.Parameters) && phasecont.app.RunPanel.isCurveType(label)
                            why = ", as " + lower(article(label)) + " " + label ...
                                + " curve needs two parameters and this model has one";
                        end
                        msg = msg + " " + label + " point: no run starts from it" + why + ".";
                    end
                    % Such a point changes nothing of what was picked, but a
                    % curve point of one parameter: Start would follow the
                    % branch again from the seed picked before.
                    if why ~= ""
                        obj.SeedAt = double.empty(1, 0);
                        obj.SeedP = double.empty(1, 0);
                        obj.clearStart();
                        obj.offerTypes([]);
                        obj.showSeed();
                        obj.Refused = "No run starts from the " + label + " point, as " ...
                            + lower(article(label)) + " " + label + " curve needs two parameters " ...
                            + "and this model has one: click a point on a branch instead, " ...
                            + "then press Start.";
                    end
                    obj.noteParams();
                else
                    if phasecont.app.RunPanel.isCurveType(br.Type)
                        msg = msg + " A point of a curve starts no run.";
                    end
                    % No new start: the one picked before follows the values.
                    note = obj.seedChanged();
                end
                if isscalar(obj.Model.Parameters) && phasecont.app.RunPanel.isCurveType(label)
                    % Nothing picked before stays.
                elseif note ~= ""
                    msg = msg + " " + note;
                elseif ~isempty(obj.Seed)
                    msg = msg + " The Run seed stays the " + obj.Seed.Label + " point picked before";
                    % Start uses its own values: name those the plane left.
                    if ~isempty(plane) && isvalid(plane)
                        own = obj.Seed.P(:);
                        off = own ~= plane.Params(:);
                        if any(off)
                            msg = msg + ", at " + strjoin(compose("%s = %.6g", names(off), own(off)), ", ");
                        end
                    end
                    msg = msg + ".";
                end
            elseif special
                obj.clearStart();
                obj.Seed = sp;
                obj.SeedRun = obj.BranchRuns(hit.Branch);
                if isscalar(br.Free) && ~phasecont.app.RunPanel.isCurveType(br.Type)
                    obj.setFreeFromBranch(br.Free);
                end
                obj.offerTypes(types);
                obj.Type = types(1);
                obj.Ui.Type.Value = char(types(1));
                obj.refreshControls();
                obj.showSeed();
                said = arrayfun(@(t) t + " (" + typeWords(obj.Model, label, t) + ")", types);
                msg = msg + " " + label + " point: the seed of the next run. Types offered: " ...
                    + strjoin(said, ", ") + ".";
                % A curve takes a second free parameter; with two there is one.
                others = obj.Model.Parameters(obj.Model.Parameters ~= obj.Free);
                if numel(obj.Model.Parameters) == 2 && isscalar(others) && obj.Free2 == "" ...
                        && any(arrayfun(@phasecont.app.RunPanel.isCurveType, types))
                    obj.setFree2(others);
                    msg = msg + " Free 2 = " + others + ", the only other parameter.";
                end
            elseif br.Type == "LC"
                obj.clearStart();
                obj.SeedBranch = hit.Branch;
                obj.SeedIndex = hit.Index;
                obj.Ui.Index.Value = sprintf('%d', hit.Index);
                obj.setFreeFromBranch(br.Free);
                obj.offerTypes(types);
                obj.showSeed();
                msg = msg + sprintf(" Point %d of the cycle branch: the start of a HOM run (give Free 2).", hit.Index);
            else
                p = br.P;
                p(br.FreeIndex) = values;
                pargs = {};
                if isfield(hit, "Mark") && ~isempty(hit.Mark.Point)
                    pargs = {"Eigenvalues", hit.Mark.Point.Eigenvalues};
                elseif size(br.Eigenvalues, 2) > 0 && ~isfield(hit, "Mark")
                    pargs = {"Eigenvalues", br.Eigenvalues(k, :).'};
                end
                seed = phasecont.Point("U", u, "P", p, "Label", "EP", pargs{:}, ...
                    "Model", obj.Model);
                obj.clearStart();
                obj.Seed = seed;
                obj.SeedRun = obj.BranchRuns(hit.Branch);
                obj.offerTypes(types);
                obj.showSeed();
            end
            if ~isempty(types)
                % The new start belongs to the values the plane has now.
                obj.noteParams();
            end
            obj.redrawSeed(zoomed);
            obj.Studio.show("Run");
            % The line of the window replaced the plane's own note.
            if ~isempty(plane) && isvalid(plane)
                msg = msg + plane.outsideNote();
            end
            obj.refreshControls();
            obj.setStatus(msg);
            if moved
                % After the status: a run polls, so a later click can come
                % in meanwhile, and its message stays; the note goes behind
                % it.
                obj.Flags = bitand(obj.Flags, bitcmp(obj.OwedBit));
                note = plane.computeAgain();
                if note ~= "" && isvalid(obj)
                    obj.setStatus(obj.Studio.Status + note);
                end
            end
        end

        function text = cycleFacts(obj, br, k, orbit)
            % The period, the largest and smallest value on the y axis and
            % the stability of point K of a cycle branch, whose orbit is
            % ORBIT. A delay model has no stability test for cycles.
            name = obj.YAxis;
            if obj.cycleAxis() ~= ""
                name = obj.Model.Variables(1);
            end
            if name == "norm"
                y = sqrt(sum(orbit .^ 2, 2));
                name = "the norm";
            else
                y = orbit(:, obj.Model.Variables == name);
            end
            text = sprintf("Period %.6g, %s from %.4g to %.4g", br.Period(k), name, min(y), max(y));
            if obj.cycleAxis() == "frequency"
                text = sprintf("Frequency %.6g, ", 1 / br.Period(k)) + text;
            end
            if ~obj.Model.IsDelay
                words = ["unstable" "stable"];
                if neutralCycle(br.Eigenvalues(k, :))
                    % So on a family of cycles, and on a lone cycle that
                    % attracts very weakly: the words claim neither.
                    text = text + ", neutral to rounding: a second multiplier is at 1, " ...
                        + "so stable or unstable cannot be told";
                else
                    text = text + ", " + words(1 + br.Stable(k));
                end
            end
            text = text + ".";
        end

        function setFreeFromBranch(obj, free)
            % The free parameter of the branch that was clicked becomes the
            % Free of the next run; Free 2 is emptied when it is the same.
            obj.Free = free(1);
            obj.Ui.Free.Value = char(free(1));
            if obj.Free2 == obj.Free
                obj.Free2 = "";
                obj.Ui.Free2.Value = '-';
            end
        end

        function at = specialAt(obj, br, sp)
            % Where the ring of the seed goes: in the branch view the value
            % of the free parameter and the y value of the point, in the
            % parameter plane the two parameter values.
            if obj.View == "branches"
                at = [sp.P(br.FreeIndex), obj.specialY(br, sp)];
            else
                parts = split(obj.View, "|");
                names = obj.Model.Parameters(:).';
                at = [sp.P(find(names == parts(1), 1)), sp.P(find(names == parts(2), 1))];
            end
        end

        function [call, sw, reach] = switchCall(obj, br, hit, call, label)
            % The run that a click on the BP or BPC HIT of the branch BR asks
            % for, from the stored CALL of that branch, and SW, its Switch.
            % LABEL counts the point on BR, and a call follows the first
            % branch of its run. So on the switched branch of a run with a
            % Switch the new run starts at a point of BR before the BP, half
            % way from the special point before it, goes towards the BP and
            % switches at the first BP it meets; REACH then holds the point
            % that it has to switch at, else []. CALL is empty when BR has no
            % such point.
            sw = label;
            reach = [];
            names = lower(string(call(3:2:end)));
            if ~any(names == "switch") ...
                    || (find(obj.BranchRuns == obj.BranchRuns(hit.Branch), 1) == hit.Branch ...
                    && br.RunBranch ~= 2)
                return
            end
            sp = br.Specials(hit.Special);
            before = [br.Specials.Index];
            from = max([1, before(before < sp.Index)]);
            % A run of cycles starts at no point of a cycle branch.
            if sp.Label ~= "BP" || sp.Index - from < 4
                call = cell(1, 0);
                return
            end
            [call, reach] = obj.switchAt(br, sp, call, round((from + sp.Index) / 2));
            if isempty(call)
                return
            end
            sw = "BP1";
            reach.Branch = hit.Branch;
        end

        function fillFromCall(obj, call)
            % Show the options of a stored call in the controls: the type,
            % the free parameters, the direction, the bounds, the steps, the
            % mesh, the index and the roots; the other simple options go to
            % More. The call itself is kept exactly in Pending.
            args = call(3:end);
            names = string(args(1:2:end));
            vals = args(2:2:end);
            more = strings(1, 0);
            % What the call does not name shows as its default.
            obj.setBounds([]);
            obj.setSteps([]);
            obj.setDirection(1);
            for k = 1:numel(names)
                v = vals{k};
                switch lower(names(k))
                    case "type"
                        obj.setType(string(v));
                    case "free"
                        free = string(v);
                        obj.setFree(free(1));
                        if numel(free) > 1
                            obj.setFree2(free(2));
                        else
                            obj.setFree2("");
                        end
                    case "direction"
                        obj.setDirection(v);
                    case "bounds"
                        obj.setBounds(v);
                    case "maxsteps"
                        obj.setSteps(v);
                    case "ntst"
                        obj.Ui.Ntst.Value = sprintf('%d', v);
                    case "ncol"
                        obj.Ui.Ncol.Value = sprintf('%d', v);
                    case "index"
                        obj.setIndex(v);
                    case "roots"
                        obj.setRoots(v.N, v.ReMin);
                    case "switch"
                    otherwise
                        text = phasecont.app.RunPanel.pairText(names(k), v);
                        if text ~= ""
                            more(end+1) = text; %#ok<AGROW>
                        end
                end
            end
            obj.Ui.More.Value = char(strjoin(more, ", "));
        end

        function y = specialY(obj, br, sp)
            way = obj.cycleAxis();
            if way == ""
                [y, ~] = obj.reduce(br, sp.U(:).');
            elseif br.Type ~= "LC"
                y = NaN;
            elseif way == "period"
                y = obj.periodAt(br, sp);
            else
                y = 1 / obj.periodAt(br, sp);
            end
        end
    end
end

% What the status says of the start from a run: the period that the
% engine read from it (the warning ID with the text SAID).
function text = fromRunText(tr, said, id)
text = "";
if ~isempty(tr.Thin)
    text = "The run was thinned, so it was computed again in full. ";
end
if string(id) == "phasecont:continuation:detectedPeriod"
    t = regexp(said, 'period T = ([0-9.eE+-]+):', 'tokens', 'once');
    if ~isempty(t)
        text = text + "Period T = " + t{1} + " read from the run (More: Period sets it).";
    end
end
text = strip(text);
end

function [args, said] = diagramMore(text, stepsTyped)
% The options of the box More that a run of the button Diagram takes, as the
% cell ARGS of names and values, and the sentence SAID on them, or "". A
% name is read as continuation reads it: any case, and the start of a name
% that only one option has. Left out are the options of other run types and
% those that the button sets itself.
known = ["Type" "Free" "NTST" "NCOL" "Index" "MaxSteps" "MaxStep" "Direction" ...
    "Bounds" "H0" "Hmin" "Hmax" "TolX" "TolF" "MaxNewton" "Detect" "Switch" ...
    "SwitchDirection" "Plot" "Var" "Params" "InclinationFlips" "MeshAdapt" ...
    "Period" "Roots" "Omega" "Lyapunov" "Coefficients" "Eps" "Floquet" "Iterate"];
left = ["Type" "Free" "Direction" "Bounds" "Switch" "SwitchDirection" "NTST" ...
    "NCOL" "Index" "InclinationFlips" "MeshAdapt" "Period" "Omega" "Eps" ...
    "Floquet" "Lyapunov" "Coefficients"];
if stepsTyped
    left(end+1) = "MaxSteps";
end
typed = phasecont.app.RunPanel.parseMore(text);
args = cell(1, 0);
out = strings(1, 0);
for k = 1:2:numel(typed)
    name = string(typed{k});
    hit = known(strcmpi(known, name));
    if isempty(hit)
        hit = known(startsWith(known, name, IgnoreCase = true));
    end
    if isscalar(hit)
        name = hit;
    end
    v = typed{k+1};
    if any(name == left) || (name == "Detect" && any(strcmpi(string(v), "BPC")))
        out(end+1) = name; %#ok<AGROW>
    else
        args = phasecont.app.RunPanel.mergePairs(args, {char(name), v});
    end
end
used = strings(1, numel(args) / 2);
for k = 1:numel(used)
    v = args{2*k};
    if isnumeric(v) && isscalar(v)
        used(k) = args{2*k-1} + " = " + string(phasecont.app.RunPanel.numText(v));
    else
        used(k) = phasecont.app.RunPanel.pairText(string(args{2*k-1}), v);
    end
end
used = used(used ~= "");
said = "";
if ~isempty(used)
    said = "From More, Diagram used " + strjoin(used, ", ") + ".";
    if ~isempty(out)
        said = said + " It left out " + strjoin(out, ", ") + ".";
    end
elseif ~isempty(out)
    said = "Diagram left out " + strjoin(out, ", ") + " of More.";
end
end

function putBack(boxes, values)
% The values that the boxes held before a run of the button Diagram.
for k = 1:numel(boxes)
    box = boxes{k};
    if isvalid(box)
        box.Value = values{k};
    end
end
end

function labels = oneLabelAPlace(labels, sx, sy)
% Labels of points that fall on one place, within 6 pixels, are written
% once: each text once, joined, as in "BP, LP". The marks stay.
n = numel(labels);
if n < 2
    return
end
% The places and texts are read once: a property read per pair of labels
% takes seconds for the labels of many branches.
at = cell2mat(get(labels, {'UserData'}));
words = string(get(labels, {'String'}));
keep = true(n, 1);
changed = false(n, 1);
for k = 2:n
    near = [6 / sx, 6 / sy];
    if sx == 1 && sy == 1
        % The size of the axes is not known: half the offset of a label.
        near = at(k, 3:4) / 2;
    end
    j = find(keep(1:k-1) & all(abs(at(k, 1:2) - at(1:k-1, 1:2)) <= near, 2), 1);
    if ~isempty(j)
        words(j) = strjoin(unique([split(words(j), ", "); words(k)], "stable"), ", ");
        changed(j) = true;
        keep(k) = false;
    end
end
for j = find(changed).'
    labels(j).String = char(words(j));
end
delete(labels(~keep));
labels = labels(keep);
end

function h = stabilityRuns(ax, x, y, stable, color, sp, mx, my, unknown)
% Stable runs solid (Tag pc-diagram-stable), unstable runs dashed
% (pc-diagram-unstable). They meet at the special point SP where the
% stability changes, drawn at (MX, MY), and else share a row, as in
% Branch.plot. Runs whose stability is UNKNOWN are dotted. A single point is
% a marker. The lines take no clicks: the axes does.
h = gobjects(0, 1);
npts = numel(x);
if npts == 1
    tag = "pc-diagram-unstable";
    if stable(1)
        tag = "pc-diagram-stable";
    end
    h(end+1, 1) = line(ax, x, y, Color = color, LineStyle = "none", Marker = ".", ...
        MarkerSize = 12, Tag = tag, PickableParts = "none");
    return
end
for piece = phasecont.internal.stabilityPieces(x, y, stable, sp, mx, my).'
    if piece.Stable
        style = "-";
        tag = "pc-diagram-stable";
    else
        style = "--";
        tag = "pc-diagram-unstable";
    end
    if unknown
        style = ":";
    end
    h(end+1, 1) = line(ax, piece.X, piece.Y, Color = color, LineStyle = style, ...
        LineWidth = 1.5, Tag = tag, PickableParts = "none"); %#ok<AGROW>
    % Draw only the rows the axes can show (SPEC 8af-3); the Branch and the
    % data the clicks use stay complete.
    phasecont.internal.drawThin(h(end), piece.X, piece.Y, piece.Rows);
end
end

function n = turnsBack(a)
% How often the values A of a parameter along a branch turn back.
step = sign(diff(a(:)));
step = step(step ~= 0);
n = nnz(diff(step));
end

function tf = sameWay(br, i, j)
% Whether the branch BR runs the same way at its rows I and J: its directions
% there, each axis in the range of the branch, differ by less than 26 degrees.
X = [br.U, br.Alpha(:, 1)];
long = max(X, [], 1) - min(X, [], 1);
long(~(long > 0)) = 1;
N = size(X, 1);
a = (X(min(i + 1, N), :) - X(max(i - 1, 1), :)) ./ long;
b = (X(min(j + 1, N), :) - X(max(j - 1, 1), :)) ./ long;
tf = sum(a .* b) > 0.9 * norm(a) * norm(b);
end

function tf = sameStart(a, b)
% True when the branches A and B start at the same first point.
tf = a.Type == b.Type && isequal(a.Free, b.Free) && ~isempty(a.Alpha) && ~isempty(b.Alpha) ...
    && isequal(a.Alpha(1, :), b.Alpha(1, :)) && isequal(a.U(1, :), b.U(1, :));
end

function style = curveStyle(type)
% The line style of a curve of TYPE in the parameter plane.
switch type
    case "LP"
        style = "-";
    case "H"
        style = "--";
    case "LPC"
        style = "-.";
    case "NS"
        style = "-.";
    otherwise
        style = ":";
end
end

function text = typeWords(m, label, type)
% What a run of TYPE from a point with LABEL computes, in a few words.
switch type
    case "LC"
        text = "periodic orbits born here";
        if label == "PD"
            text = "the cycles of twice the period";
        elseif label == "BPC"
            text = "the other branch of cycles";
        end
    case "H"
        text = "the curve of Hopf points";
    case "LP"
        text = "the curve of folds";
    case "LPC"
        text = "the curve of folds of cycles";
    case "PD"
        text = "the curve of period doublings";
    case "NS"
        text = "the curve of torus points";
        if m.IsMap
            text = "the curve of Neimark-Sacker points";
        end
    case "HOM"
        text = "the curve of homoclinic orbits";
    otherwise
        text = "equilibria from this point";
        if m.IsMap
            text = "fixed points from this point";
        end
        if label == "BP"
            text = "the other branch through this point";
        elseif label == "PD"
            text = "the points of twice the period";
        end
end
end

function [values, wrong] = readMarks(value)
% The numbers of VALUE, a vector or a text, each once, and in WRONG the
% first part that is no finite number, or "".
wrong = "";
if isnumeric(value)
    values = double(value(:).');
    bad = find(~isfinite(values) | imag(values) ~= 0, 1);
    if ~isempty(bad)
        wrong = string(values(bad));
    end
else
    parts = split(string(value), [" " "," ";" "[" "]"]);
    parts = parts(parts ~= "").';
    values = str2double(parts);
    bad = find(~isfinite(values) | imag(values) ~= 0, 1);
    if ~isempty(bad)
        wrong = parts(bad);
    end
end
if wrong ~= ""
    values = zeros(1, 0);
else
    values = unique(real(values), "stable");
end
end

function tf = takesSwitch(m, type)
% True when a run of TYPE of the model M takes Switch: equilibria, and of a
% delay model its cycles only.
tf = (type == "EP" && ~m.IsDelay) || (type == "LC" && m.IsDelay);
end

function tf = startsAt(br, point)
% True when the branch BR starts at POINT, with Alpha and U, within the
% tolerance of phasecont.session.replay.
near = @(a, b) numel(a) == numel(b) && all(abs(a(:) - b(:)) <= 1e-8 * max(1, abs(b(:))));
tf = ~isempty(br.Alpha) && near(br.Alpha(1, :), point.Alpha) && near(br.U(1, :), point.U);
end

function text = unreached(reach)
% The status when the run for a BP of a switched branch did not switch at
% it. REACH is that of switchCall, with Changed: a box of the run was
% changed after the click, which is then the likely reason.
text = sprintf("This branch point cannot be reached this way: the run from a point " ...
    + "of branch %d did not switch at it. ", reach.Branch);
if reach.Changed
    text = text + "Dir, From, To, Steps or More changed since the click, so click " ...
        + "the BP again for the settings of its run.";
else
    text = text + "Start a run at a point of this branch, then click its BP.";
end
end

function checkCurveStart(m, start, args, name)
% A curve whose start lies outside From and To of its second parameter NAME
% would end with that one point: said before the run, and nothing runs.
bounds = lastValue(args, "Bounds");
if numel(bounds) ~= 2
    return
end
p = [];
if isa(start, "phasecont.Branch")
    i = lastValue(args, "Index");
    if ~isscalar(i) || i < 1 || i ~= round(i) || i > size(start.Alpha, 1)
        return
    end
    p = start.P(:);
    p(start.FreeIndex) = start.Alpha(i, :);
elseif isa(start, "phasecont.Point") && isscalar(start)
    p = start.P(:);
end
k = find(m.Parameters == name, 1);
given = lastValue(args, "Params");
if isstruct(given) && isfield(given, name)
    value = given.(name);
elseif isnumeric(given) && numel(given) >= k
    value = given(k);
elseif numel(p) >= k
    value = p(k);
else
    return
end
slack = 1e-6 * (bounds(2) - bounds(1));
if ~isfinite(slack)
    slack = 0;
end
if value < bounds(1) - slack || value > bounds(2) + slack
    error("phasecont:app:badOption", ...
        "The start %s = %.6g lies outside From and To (%.6g to %.6g). Change From or To, then click Start.", ...
        name, value, bounds(1), bounds(2));
end
end

function v = lastValue(args, name)
% The value of the last Name, Value pair NAME of the cell ARGS, or [].
v = [];
at = find(strcmpi(string(args(1:2:end)), name), 1, "last");
if ~isempty(at)
    v = args{2 * at};
end
end

function text = boundMet(br, call)
% Which of From and To a curve that stopped at Bounds met, or "".
text = "";
bounds = lastValue(call(3:end), "Bounds");
if br.Stop ~= "Bounds" || numel(bounds) ~= 2 || isempty(br.Alpha)
    return
end
a = br.Alpha(end, end);
side = "To";
value = bounds(2);
if abs(a - bounds(1)) < abs(a - bounds(2))
    side = "From";
    value = bounds(1);
end
text = sprintf(" (%s reached %s = %.6g)", br.Free(end), side, value);
end

function tf = neutralCycle(mu)
% True when a multiplier beside the trivial one (the one closest to 1) is at
% 1 to rounding and none lies outside the unit circle. To rounding is within
% the band of the search for special points (SPEC section 5):
% max(1e-7, 10 |trivial - 1|).
[~, k] = min(abs(mu - 1));
band = max(1e-7, 10 * abs(mu(k) - 1));
rest = mu([1:k-1, k+1:end]);
tf = all(isfinite(mu)) && any(abs(rest - 1) <= band) && all(abs(rest) <= 1 + band);
end

function tf = sameDrawing(a, b)
% True when two drawnAs structs are of one picture: the same values, and
% the same branch objects (compared by identity, not by their rows).
p = a.Branches;
q = b.Branches;
tf = numel(p) == numel(q) && all(cellfun(@(u, v) isvalid(u) && u == v, p, q)) ...
    && isequal(rmfield(a, "Branches"), rmfield(b, "Branches"));
end

function releaseOn(panel)
% The release after a press on the diagram, unless the panel is gone.
if isvalid(panel)
    panel.releaseDiagram();
end
end

function p = pointerPixel(fig)
% The pointer position in the figure FIG, in pixels.
p = double(fig.CurrentPoint(1, 1:2));
end

function args = dropPair(args, name)
% ARGS without the Name, Value pair NAME.
at = 2 * find(strcmpi(string(args(1:2:end)), name)) - 1;
args([at, at + 1]) = [];
end

function s = readFloquet(name, v)
% The struct of "Floquet = struct(NHist = 12, Count = 4)" in More.
if ~strcmpi(name, "Floquet")
    error("phasecont:app:badOption", "Only Floquet takes struct(...) in More. " ...
        + "For Roots use the boxes Roots N and ReMin.");
end
s = struct();
inner = regexp(char(v), '^struct\s*\((.*)\)$', 'tokens', 'once');
if ~isempty(inner)
    for part = split(string(inner{1}), ",").'
        kv = strtrim(split(part, "="));
        if numel(kv) == 2 && any(kv(1) == ["NHist" "Count"]) && ~isfield(s, kv(1)) ...
                && isfinite(str2double(kv(2)))
            s.(kv(1)) = str2double(kv(2));
        else
            s = struct();
            break
        end
    end
end
if numel(fieldnames(s)) ~= 2
    error("phasecont:app:badOption", "Floquet takes both numbers and has no default, " ...
        + "for example Floquet = struct(NHist = 12, Count = 4).");
end
s = orderfields(s, ["NHist" "Count"]);
end

function [text, held] = stopAdvice(br)
% What to say about a branch that ended for a reason other than its bounds,
% its steps or a cancel, or "", and in HELD the warnings of BR that the text
% holds, which the list of warnings leaves out. A reason of the engine is
% said once and in place of a guess; where it gives none, the text says
% what may have stopped the run.
text = "";
held = strings(0, 1);
if isempty(br.Alpha) || ~any(br.Stop == ["StepTooSmall" "Singular" "Error"])
    return
end
free = br.Free(:).';
at = strjoin(free + " = " + compose("%.6g", br.Alpha(end, 1:numel(free))), ", ");
w = br.Warnings(:);
held = w(startsWith(w, ["the run stopped: " "the step became too small because" ...
    "the step became too small where " "no step was taken: " ...
    "the curve could not be followed beyond " "the curve stopped at its start: "]) ...
    | (startsWith(w, "the point on the bound ") & contains(w, "could not be computed")));
if ~isempty(held)
    why = strjoin(regexprep(held, "^(the run stopped: )?(bad problem: )?", ""), "; ");
elseif br.Stop == "StepTooSmall"
    why = "the model may stop being defined there, or lower Hmin or raise TolF under More";
elseif br.Stop == "Singular"
    why = "the model may not be defined past it, or two branches may meet there";
else
    why = "an error ended it; set From and To to end the run before it";
end
text = "The run stopped near " + at + ": " + why + ".";
end

function [x, isNumber] = readNumbers(text)
% The parts of TEXT between spaces, commas, semicolons and brackets, as
% numbers. ISNUMBER marks the parts that are one whole real number: "1/2"
% and "2*3" are none.
parts = string(regexp(char(text), '[^\s\[\],;]+', 'match'));
x = str2double(parts);
isNumber = imag(x) == 0 & (~isnan(x) | lower(parts) == "nan");
x = real(x);
end

function text = article(type)
% "A" or "An" before the name of a Type of run, as it is read aloud.
text = "A";
if any(type == ["H" "LP" "LPC" "NS"])
    text = "An";
end
end

function text = pointWords(label)
% What the label of a special point stands for, as a sentence, or "".
% The names of the LaTeX tables, the README and docs/SPEC.md.
names = [
    "LP" "a fold"
    "BP" "a branch point"
    "H" "a Hopf point"
    "PD" "a period doubling"
    "NS" "a torus (Neimark-Sacker) point"
    "LPC" "a fold of cycles"
    "BPC" "a branch point of cycles"
    "CP" "a cusp"
    "BT" "a Bogdanov-Takens point"
    "ZH" "a zero-Hopf point"
    "GH" "a generalized Hopf (Bautin) point"
    "HH" "a Hopf-Hopf point"
    "CPC" "a cusp of cycles"
    "GPD" "a generalized period doubling"
    "CH" "a Chenciner point"
    "R1" "a 1:1 resonance"
    "R2" "a 1:2 resonance"
    "R3" "a 1:3 resonance"
    "R4" "a 1:4 resonance"
    "LPPD" "a fold-flip point"
    "LPNS" "a fold-Neimark-Sacker point"
    "PDNS" "a flip-Neimark-Sacker point"
    "NSNS" "a double Neimark-Sacker point"
    "NSA" "a neutral saddle"
    "BLS" "a saddle to saddle-focus point on the stable side"
    "BLU" "a saddle to saddle-focus point on the unstable side"
    "NSF" "a neutral saddle-focus"
    "NDS" "a neutrally divergent point on the stable side"
    "NDU" "a neutrally divergent point on the unstable side"
    "TLS" "a point with three leading eigenvalues on the stable side"
    "TLU" "a point with three leading eigenvalues on the unstable side"
    "ZES" "a zero or Hopf point at the saddle on the stable side"
    "ZEU" "a zero or Hopf point at the saddle on the unstable side"
    "OFS" "an orbit flip on the stable side"
    "OFU" "an orbit flip on the unstable side"
    "IFS" "an inclination flip on the stable side"
    "IFU" "an inclination flip on the unstable side"
    ];
text = "";
k = find(names(:, 1) == label, 1);
if ~isempty(k)
    text = label + " is " + names(k, 2) + ".";
end
end

function [said, known] = shortReason(whole)
% Why a switch at a branch point failed, in a few words; WHOLE is the text
% of the error, which the tooltip of the status line keeps. KNOWN is false
% when the words name no reason.
why = "the run stopped with an error";
known = true;
if contains(whole, "singular matrix")
    why = "singular matrix";
elseif contains(whole, "not refined")
    why = "the point was not located well enough";
elseif contains(whole, "did not converge") || contains(whole, "Newton failed")
    why = "Newton's method did not converge";
else
    known = false;
end
said = why + " (hold the pointer on this line for more)";
end

function tol = lastTolX(call)
% The TolX of the call, 1e-10 (the default of continuation) without one.
tol = 1e-10;
given = lastValue(call(3:end), "TolX");
if isscalar(given)
    tol = given;
end
end

function d = reachOf(br)
% How far the free parameter of BR gets from its start; -Inf for no branch.
d = -Inf;
if ~isempty(br)
    a = br(1).Alpha(:, end);
    d = max(abs(a - a(1)));
end
end

function kept = keptBoxes()
% The boxes of the Run tab that open filled: the key of a session, the box
% and the text it opens with.
kept = {"Dir", "Direction", '+1'; "NTST", "Ntst", '40'; "NCOL", "Ncol", '4'};
end

function tf = isTextValue(v)
% True for a value of a session that a box can take.
tf = (ischar(v) && (isrow(v) || isempty(v))) || (isstring(v) && isscalar(v));
end

function text = counted(n, one, many)
% "1 point" or "N points": N with the word for that count.
text = sprintf("%d %s", n, many);
if n == 1
    text = "1 " + one;
end
end

function said = alike(failed)
% The failed runs of a press, each "what: why", with each why said once.
what = extractBefore(failed, ": ");
why = extractAfter(failed, ": ");
[each, ~, k] = unique(why, "stable");
said = strings(1, numel(each));
for i = 1:numel(each)
    runs = what(k == i);
    said(i) = runs(1);
    if numel(runs) > 1
        said(i) = said(i) + " and " + (numel(runs) - 1) + " more";
    end
    said(i) = said(i) + ": " + each(i);
end
end

function types = canGo(m, types)
% TYPES without the curve types when the model M has one parameter: a curve
% needs two.
if numel(m.Parameters) < 2
    curve = arrayfun(@phasecont.app.RunPanel.isCurveType, types);
    types = types(~curve);
end
end

function types = defaultTypes(m)
% What the Type box offers without a labeled point.
types = canGo(m, phasecont.app.RunPanel.typesOf(m));
end

function word = plural(n)
% "its" for one, "their" for more.
word = "their";
if n == 1
    word = "its";
end
end

function word = pronoun(n)
% "it" for one, "them" for more.
word = "them";
if n == 1
    word = "it";
end
end

function lim = padRange(lo, hi, below, above, tiny)
% [LO HI] widened by the fractions BELOW and ABOVE of the range; a flat range,
% also one that is no wider than the rounding residue TINY, is widened by one
% unit (or 10 % of the value).
if nargin < 5
    tiny = 0;
end
r = hi - lo;
if r <= tiny
    r = max(abs(hi) * 0.1, 1);
end
lim = [lo - below * r, hi + above * r];
end
