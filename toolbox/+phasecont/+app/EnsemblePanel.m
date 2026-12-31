classdef EnsemblePanel < handle
    % The Ensemble panel of phasecont.app.Studio.
    %
    % Studio builds one EnsemblePanel for the plane that is live in its
    % window. Run starts phasecont.Run.ensemble(model, X0, P, TSPAN, ...) and
    % returns at once; a timer polls the run, and the finished
    % phasecont.EnsembleResult is drawn in the plane and summarized in a
    % table. The panel holds no numerics.
    %
    % Fields
    %   Grid        members per plotted axis: the start states are a regular
    %               grid over the window of the plane (two axes), over the
    %               window and the z range (three axes), or over the x range
    %               (a map with one variable); the other variables take the
    %               slice values. Grid = 1 is one start at the centre of the
    %               window (of each range). The panel starts with 10.
    %               In polar, cylindrical and spherical coordinates the grid is
    %               over the display window (x, y and z for 3D), and each grid
    %               point is mapped to model coordinates by the inverse map
    %               the plane uses for a click (theta in (-pi, pi]); points
    %               the inverse cannot map are dropped and counted in the
    %               status line. The end states and paths are drawn through
    %               PhasePlane.toDisplay. Run.ensemble stays in model coordinates
    %   T           the end time (the end iterate of a map); the panel opens
    %               with the T of the plane (N of a map), or empty. The
    %               start time is 0
    %   Samples     number of output times after 0, spread evenly to T; empty
    %               means the end time only (the end states)
    %   Precision   "single" or "double"; the panel opens with "double"
    %   Dt, Rtol, Atol  the step rule: Dt, or Rtol and Atol. The panel opens
    %               with Rtol 1e-6 and Atol 1e-9, empty for a map. A box
    %               that still holds the value the panel filled in is emptied
    %               when Dt is given or More names it, and filled again when
    %               that goes. phasecont.ensemble itself has no default
    %   Backend     "auto" (the API default), "cpu", "cuda", "opencl" or
    %               "metal", and Device, the device index within the backend
    %               (empty for the first). Devices lists what the engine found
    %   More        further options as Name = value pairs (Hmax, MaxSteps,
    %               Bounds, FastMath, StackLayout)
    %   Show        "End states" (the states at T) "Trajectories" (the
    %               states at the output times, one line with breaks) or
    %               "Basins" (see below)
    %
    % Show "Basins" colors each start by the stable equilibrium of the
    % plane (those of the Points list and those found by a click) that its
    % run ends at: the end state lies within 1 percent of the window of it,
    % each axis measured in the length of its window. All other starts, and
    % members that stopped early, are one grey class named "other".
    %
    % On a map the button Orbit diagram (tags pc-ens-orbit and
    % pc-ens-orbit-*) runs one ensemble over Values values of the parameter
    % Par from From to To, in double precision from the start values of the
    % plane, leaves out Skip iterates and draws the Keep after them against
    % the value, in a figure of its own (tag pc-orbit-figure). It opens with
    % Values 400, Skip 500 and Keep 100; From and To have no value until
    % typed. It holds at most 1e7 numbers (variables times Values times
    % Keep).
    %
    % The parameters are those of the plane, shared by every member. A result
    % in single precision is labeled as such in the status line and is meant
    % for screening: refine it in double precision before it feeds
    % continuation (EnsembleResult.refine).
    %
    % The result belongs to the parameters, the model and the axes it was made
    % with. A change of the axes or the z axis of the plane redraws the marks
    % and renames the table columns; a change of a parameter, Clear on the
    % plane and a new model remove the marks and the result, and the status
    % line says so (planeChanged). The table holds one row per status with
    % the mean of the two plotted variables over the members of that status;
    % "-" means no member of the row has a final state (members that stopped
    % before T have none). The columns are named "Mean " plus the variable.
    %
    % Methods (what a click does)
    %   setGrid, setT, setSamples, setPrecision, setDt, setRtol, setAtol,
    %   setBackend, setDevice, setMore, setShow, start, cancel, waitRun,
    %   clearMarks, devices
    %
    % Properties (read only)
    %   Busy, Result, Members, Summary
    %
    % Tags in the plane axes: pc-ensemble-end (members that ended "ok"),
    % pc-ensemble-stopped (the others), pc-ensemble-traj and, for Basins,
    % pc-ensemble-basin (the starts of one class, UserData its number, 0 for
    % other). The ensemble
    % does not report progress, so the status line shows the time since the
    % start. Errors: phasecont:app:busy, phasecont:app:badOption, and the
    % identifiers of phasecont.Run.ensemble.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    % The window is of its session: it is not saved with the object.
    properties (SetAccess = private, Transient)
        Studio
    end

    properties (SetAccess = private)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        Busy (1,1) logical = false
        % The EnsembleResult of the last run, or empty.
        Result = []
        % The start states of the last run, n-by-M.
        X0 (:,:) double = zeros(0, 0)
        % Grid points of the last start the coordinate map could not place.
        Dropped (1,1) double = 0
        % The table under the controls: Status, Members, mean x and y.
        Summary = cell(0, 4)
    end

    properties (Dependent)
        Members
    end

    properties (Access = private, Transient)
        Ui (1,1) struct = struct()
        Current = []
        Timer = []
        Started = []
        InTick (1,1) logical = false
        % The orbit diagram that the run going computes, or [].
        Orbit = []
        OrbitFigure = []
        DevicesText (1,1) string = ""
        % What More set in place of a filled box, for the end of the run.
        MoreNote (1,1) string = ""
        % What the status said of the run of Result, for a Show that has no
        % text of its own.
        RunSaid (1,1) string = ""
        % The boxes that still hold a value the panel filled in: the bits
        % TBit, PrecisionBit, RtolBit and AtolBit.
        Filled (1,1) uint8 = 0
    end

    properties (Constant, Hidden)
        Ticks = 0.1
        % Members of the grid the panel starts with, per axis.
        DefaultGrid = 10
        MaxMembers = 1e6
        % The usual values of the boxes the panel fills in at opening.
        UsualPrecision = "double"
        UsualRtol = "1e-6"
        UsualAtol = "1e-9"
        NoPaths = "No paths: the run kept only the end state. Type 200 in Samples and press Run."
        % Basins: an end state belongs to an equilibrium within this share of
        % the window (owner value), and the colors of the classes.
        BasinTol = 0.01
        % Orbit diagram (maps): the boxes it opens with (owner values) and
        % the most numbers, variables times Values times Keep, it holds.
        OrbitValues = 400
        OrbitSkip = 500
        OrbitKeep = 100
        MaxOrbitNumbers = 1e7
        BasinColors = [0 0.45 0.74; 0.85 0.33 0.10; 0.47 0.67 0.19; 0.49 0.18 0.56; ...
            0.93 0.69 0.13; 0.30 0.75 0.93; 0.64 0.08 0.18]
    end

    properties (Constant, Access = private)
        TBit = uint8(1)
        PrecisionBit = uint8(2)
        RtolBit = uint8(4)
        AtolBit = uint8(8)
    end

    methods
        function obj = EnsemblePanel(studio)
            arguments
                studio (1,1) phasecont.app.Studio
            end
            obj.Mark = phasecont.internal.sessionMark();
            obj.Studio = studio;
            obj.Model = studio.Model;
            host = studio.panelHost("Ensemble");
            obj.build(host);
            obj.fillUsual();
            obj.refreshHeaders();
            obj.refreshControls();
        end

        function n = get.Members(obj)
            n = 0;
            if ~isempty(obj.Result)
                n = obj.Result.Members;
            end
        end

        function setGrid(obj, n)
            % setGrid(obj, N) sets Grid, the members per plotted axis.
            obj.Ui.Grid.Value = char(string(n));
        end

        function setT(obj, t)
            % setT(obj, T) sets T, the end time (the end iterate of a map).
            obj.Ui.T.Value = char(string(t));
            obj.typed("T");
        end

        function setSamples(obj, n)
            % setSamples(obj, N) sets Samples, the number of output times after 0.
            obj.Ui.Samples.Value = char(string(n));
        end

        function setPrecision(obj, p)
            % setPrecision(obj, P) sets Precision: "single", "double" or "".
            arguments
                obj
                p (1,1) string {mustBeMember(p, ["" "single" "double"])}
            end
            obj.Ui.Precision.Value = char(p);
            obj.typed("Precision");
        end

        function setDt(obj, v)
            % setDt(obj, V) sets Dt, the fixed step size.
            obj.Ui.Dt.Value = char(string(v));
            obj.typed("Dt");
        end

        function setRtol(obj, v)
            % setRtol(obj, V) sets Rtol, the relative error bound of a step.
            obj.Ui.Rtol.Value = char(string(v));
            obj.typed("Rtol");
        end

        function setAtol(obj, v)
            % setAtol(obj, V) sets Atol, the absolute error bound of a step.
            obj.Ui.Atol.Value = char(string(v));
            obj.typed("Atol");
        end

        function setBackend(obj, b)
            % setBackend(obj, B) sets Backend: auto, cpu, cuda, opencl or metal.
            arguments
                obj
                b (1,1) string {mustBeMember(b, ["auto" "cpu" "cuda" "opencl" "metal"])}
            end
            obj.Ui.Backend.Value = char(b);
        end

        function setDevice(obj, d)
            % setDevice(obj, D) sets Device, the device number within the backend.
            obj.Ui.Device.Value = char(string(d));
        end

        function setMore(obj, text)
            % setMore(obj, TEXT) sets More, the further Name = value options.
            obj.Ui.More.Value = char(text);
            obj.typed("More");
        end

        function setShow(obj, what)
            % setShow(obj, WHAT) sets Show to "End states", "Trajectories" or
            % "Basins".
            arguments
                obj
                what (1,1) string {mustBeMember(what, ["End states" "Trajectories" "Basins"])}
            end
            obj.Ui.Show.Value = char(what);
            obj.showChanged();
        end

        function t = devices(obj)
            % T = devices(obj) lists the devices of phasecont.gpuDevices in
            % the status line and returns the table. The first call loads
            % the GPU libraries, which can take a moment, so it is not made
            % when the window opens.
            t = phasecont.gpuDevices();
            parts = strings(height(t), 1);
            for k = 1:height(t)
                parts(k) = sprintf("%s:%d %s", t.Backend(k), t.Index(k), t.Name(k));
            end
            obj.DevicesText = strjoin(parts, "; ");
            obj.setStatus("Devices: " + obj.DevicesText);
        end

        function start(obj)
            % start(obj) starts phasecont.Run.ensemble with the settings of
            % the panel and returns at once. A start while any run, ensemble
            % or fit goes is phasecont:app:busy.
            if obj.Busy
                error("phasecont:app:busy", "The ensemble is running. Cancel it or wait for it to end.");
            end
            obj.Studio.requireIdle();
            [m, x0, p, tspan, args] = obj.call();
            run = phasecont.Run.ensemble(m, x0, p, tspan, args{:});
            obj.Current = run;
            obj.X0 = x0;
            obj.Started = tic;
            obj.Busy = true;
            obj.Studio.claimBusy("ensemble");
            obj.refreshControls();
            obj.setStatus("Ensemble running: " + memberCount(size(x0, 2)) + "." + obj.droppedText());
            obj.startTimer();
        end

        function cancel(obj)
            % cancel(obj) asks the engine to stop. A cancelled ensemble has
            % no result and the marks of the last result stay.
            held = obj.holdTicks(); %#ok<NASGU>
            % No step of the timer ends the run from here on, so the status
            % of its end comes last.
            if ~obj.Busy || isempty(obj.Current)
                return
            end
            run = obj.Current;
            obj.Ui.Cancel.Enable = "off";
            obj.setStatus("Cancelling the ensemble.");
            if isvalid(run)
                run.cancel();
            end
        end

        function tf = waitRun(obj, seconds)
            % TF = waitRun(obj, SECONDS) drives the step the timer runs until
            % the ensemble stops or SECONDS pass (default 60). For tests.
            arguments
                obj (1,1) phasecont.app.EnsemblePanel
                seconds (1,1) double = 60
            end
            t0 = tic;
            while obj.Busy && toc(t0) < seconds
                obj.tick();
                pause(0.01);
            end
            tf = ~obj.Busy;
        end

        function clearMarks(obj)
            % clearMarks(obj) removes the ensemble marks from the plane and
            % forgets the result.
            if obj.Busy
                return
            end
            obj.Result = [];
            obj.Summary = cell(0, 4);
            obj.draw();
            obj.fillTable();
            obj.setStatus("Cleared the ensemble marks.");
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Cancel a run that goes, free the engine run and the timer, and
            % give the panel back to its note.
            obj.stopTimer();
            run = obj.Current;
            obj.Current = [];
            if isa(run, "phasecont.Run") && isvalid(run)
                delete(run);
            end
            obj.Busy = false;
            st = obj.Studio;
            obj.Studio = [];
            if ~isempty(st) && isvalid(st)
                st.releaseBusy("ensemble");
                obj.removeMarks(st);
                st.panelGone("Ensemble");
            end
        end

        function refreshTheme(obj)
            % refreshTheme(obj) draws the marks again in the colors of the window.
            obj.draw();
        end

        function note = planeChanged(obj, kind)
            % NOTE = planeChanged(obj, KIND) is what the plane tells the
            % panel when it changes. KIND is "view" (the axes or the z axis:
            % the marks and the table follow them), "coordinates" (the plane
            % takes another coordinate system: the marks are drawn in it,
            % `phasecont.app.PhasePlane.toDisplay`), "slice" (the plotted
            % coordinates did not move: redraw only), "values" (T or a
            % start value: the T box follows, the marks stay), "params"
            % (the marks were computed with the old values: drop them) or
            % "clear" (the items were cleared: drop the marks). NOTE is a
            % sentence for the status line, or "" when nothing visible
            % changed. A running ensemble is not touched: its marks are drawn
            % when it ends, in the plane as it is then.
            note = "";
            if obj.Busy
                return
            end
            obj.refreshT();
            obj.refreshHeaders();
            if isempty(obj.Result)
                return
            end
            switch kind
                case "view"
                    obj.draw();
                    obj.fillTable();
                    note = "The ensemble marks follow the new axes.";
                    % The plane keeps its window limits per axis, so after a
                    % swap the end states can lie outside it.
                    note = note + obj.outsideText();
                case "slice"
                    obj.draw();
                case "params"
                    obj.dropResult();
                    note = "Removed the ensemble marks: they were computed with the old values.";
                case "clear"
                    obj.dropResult();
                    note = "Removed the ensemble marks with the cleared items.";
                case "coordinates"
                    % The end states are model states; the new system only
                    % changes where they sit in the plot.
                    obj.draw();
                    note = "The ensemble marks follow the new plane coordinates.";
            end
        end
    end

    methods (Hidden)
        function startOrbit(obj)
            % The button Orbit diagram: each of Values values of the
            % parameter from From to To is one member of an ensemble run of
            % the map, in double precision, from the start values of the
            % plane; Skip iterates are left out and Keep are drawn.
            if obj.Busy
                error("phasecont:app:busy", "The ensemble is running. Cancel it or wait for it to end.");
            end
            obj.Studio.requireIdle();
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                error("phasecont:app:noPlane", "There is no phase plane.");
            end
            m = obj.Model;
            par = string(obj.Ui.OrbitPar.Value);
            from = obj.orbitNumber("OrbitFrom", "From", -realmax, realmax, false);
            to = obj.orbitNumber("OrbitTo", "To", -realmax, realmax, false);
            values = obj.orbitNumber("Values", "Values", 2, obj.MaxMembers, true);
            skip = obj.orbitNumber("Skip", "Skip", 0, double(intmax("uint32")), true);
            keep = obj.orbitNumber("Keep", "Keep", 1, double(intmax("uint32")), true);
            if from == to
                error("phasecont:app:badOption", "From and To are equal: give two values.");
            end
            n = numel(m.Variables);
            if n * values * keep > obj.MaxOrbitNumbers
                error("phasecont:app:badOption", "Values times Keep times %d variables is %g numbers, " ...
                    + "and the orbit diagram holds at most %g: type a smaller Values or Keep.", ...
                    n, n * values * keep, obj.MaxOrbitNumbers);
            end
            if skip + keep > double(intmax("uint32"))
                error("phasecont:app:badOption", "Skip plus Keep is at most %d.", intmax("uint32"));
            end
            x0 = plane.startValues();
            at = linspace(from, to, values);
            p = repmat(plane.Params(:), 1, values);
            p(m.Parameters == par, :) = at;
            args = {"Precision", "double", "Backend", string(obj.Ui.Backend.Value)};
            dev = obj.number(obj.Ui.Device.Value, "Device");
            if ~isnan(dev)
                args = [args, {"Device", dev}];
            end
            more = phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value));
            args = phasecont.app.RunPanel.mergePairs(args, more);
            args = phasecont.app.RunPanel.mergePairs(args, {"Precision", "double"});
            tspan = [0, skip + (1:keep)];
            run = phasecont.Run.ensemble(m, repmat(x0(:), 1, values), p, tspan, args{:});
            obj.Orbit = struct("Par", par, "At", at, "Skip", skip, "Keep", keep, ...
                "Var", plane.XIndex);
            obj.Current = run;
            obj.Started = tic;
            obj.Busy = true;
            obj.Studio.claimBusy("ensemble");
            obj.refreshControls();
            obj.setStatus(sprintf("Orbit diagram running: %d values of %s.", values, par));
            obj.startTimer();
        end

        function tick(obj)
            % One step of the timer: poll the run and, when it has stopped,
            % keep its result. A failure ends the run and goes to the status
            % line.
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
            left = onCleanup(@() obj.letTicks(false));
            try
                st = obj.Current.poll();
                if st.State == "running"
                    obj.progress(sprintf('%.1f s', toc(obj.Started)));
                else
                    obj.finish();
                end
            catch err
                if isvalid(obj)
                    try
                        obj.fail(err);
                    catch
                        % What failed once failed again while it was
                        % handled. The run is gone by then.
                        obj.setStatus("The ensemble failed: " + obj.said(err));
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

        function letTicks(obj, was)
            % The end of a holdTicks, back to the state WAS before it.
            if isvalid(obj)
                obj.InTick = was;
            end
        end

        function id = engineIds(obj)
            id = uint64.empty;
            if ~isempty(obj.Current) && isvalid(obj.Current)
                id = obj.Current.EngineId;
            end
        end

        function s = fieldsToSave(obj)
            % The texts of the boxes that a session keeps: those that differ
            % from what a new tab of this plane would show.
            s = struct();
            usual = obj.openingTexts();
            for name = fieldnames(usual).'
                box = char(name);
                v = char(obj.Ui.(box).Value);
                if box == "T"
                    if ~bitand(obj.Filled, obj.TBit) && ~isempty(v)
                        s.T = v;
                    end
                elseif ~strcmp(v, usual.(box))
                    s.(box) = v;
                end
            end
        end

        function note = loadFields(obj, s)
            % NOTE = loadFields(obj, S) puts the texts of fieldsToSave into
            % the boxes; a box that S does not name gets what the tab opens
            % with. NOTE is "" or says that something of S was not read.
            obj.Studio.requireIdle();
            note = "";
            bad = "Some Ensemble settings of the session were not read. Check the boxes of the Ensemble tab.";
            usual = obj.openingTexts();
            for name = fieldnames(usual).'
                obj.Ui.(char(name)).Value = usual.(char(name));
            end
            obj.fillUsual();
            if ~isstruct(s) || ~isscalar(s)
                note = bad;
                return
            end
            typedBoxes = ["T" "Precision" "Rtol" "Atol"];
            for name = fieldnames(usual).'
                box = char(name);
                if ~isfield(s, box)
                    continue
                end
                v = s.(box);
                e = obj.Ui.(box);
                text = (ischar(v) && (isrow(v) || isempty(v))) || (isstring(v) && isscalar(v));
                if ~text || (isprop(e, "Items") && ~any(strcmp(char(v), e.Items)))
                    note = bad;
                    continue
                end
                e.Value = char(v);
                if any(typedBoxes == box)
                    obj.typed(box);
                end
            end
            obj.syncUsual();
            obj.showChanged();
        end

        function s = boxState(obj)
            % What the boxes hold and which of them are still filled in, for
            % the panel of the same model after an edit (Studio.openEdited).
            s = struct("Filled", obj.Filled);
            for name = ["Grid" "T" "Samples" "Precision" "Dt" "Rtol" "Atol" ...
                    "Backend" "Device" "More" "Show" obj.orbitBoxes()]
                s.(name) = obj.Ui.(name).Value;
            end
        end

        function takeBoxState(obj, s)
            % Put what boxState read into the boxes. A result is not kept.
            for name = ["Grid" "T" "Samples" "Precision" "Dt" "Rtol" "Atol" ...
                    "Backend" "Device" "More" "Show" obj.orbitBoxes()]
                obj.Ui.(name).Value = s.(name);
            end
            obj.Filled = s.Filled;
            % A T that the panel filled in is that of the plane.
            obj.refreshT();
        end
    end

    methods (Access = private)
        function [m, x0, p, tspan, args] = call(obj)
            % The arguments of phasecont.Run.ensemble from the fields.
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                error("phasecont:app:noPlane", "There is no phase plane.");
            end
            m = obj.Model;
            if m.IsDelay
                error("phasecont:app:badOption", ...
                    "The Ensemble tab does not run delay models: press Start in the Run tab.");
            end
            % A T the panel filled in is the plane's, also when the plane took
            % another one since.
            obj.refreshT();
            obj.Dropped = 0;
            n = numel(m.Variables);
            % An empty Grid or T is reported here, the other missing inputs
            % after the start values, as before.
            if strtrim(string(obj.Ui.Grid.Value)) == "" || strtrim(string(obj.Ui.T.Value)) == ""
                obj.requireInputs();
            end
            g = obj.number(obj.Ui.Grid.Value, "Grid");
            if isnan(g) || g < 1 || g ~= fix(g)
                error("phasecont:app:badOption", "Grid must be a whole number of 1 or more.");
            end
            t1 = obj.number(obj.Ui.T.Value, "T");
            if isnan(t1)
                error("phasecont:app:badOption", ...
                    "T is required: the end time (the end iterate of a map). It has no default.");
            end
            ix = plane.XIndex;
            iy = plane.YIndex;
            iz = plane.ZIndex;
            axesIdx = unique([ix iy iz(iz > 0)], "stable");
            members = g ^ numel(axesIdx);
            if members > obj.MaxMembers
                error("phasecont:app:badOption", ...
                    "%d members is more than the %d the panel starts. Lower Grid.", ...
                    members, obj.MaxMembers);
            end
            w = plane.Window;
            ranges = {w(1:2), w(3:4)};
            if numel(axesIdx) == 1
                ranges = {w(1:2)};
            elseif numel(axesIdx) == 3
                ranges = {w(1:2), w(3:4), plane.ZWindow};
            end
            axesVals = cell(1, numel(axesIdx));
            for k = 1:numel(axesIdx)
                if g == 1
                    % One start: the centre of the window (linspace would
                    % give the upper end).
                    axesVals{k} = (ranges{k}(1) + ranges{k}(2)) / 2;
                else
                    axesVals{k} = linspace(ranges{k}(1), ranges{k}(2), g);
                end
            end
            grids = cell(1, numel(axesIdx));
            [grids{:}] = ndgrid(axesVals{:});
            x0 = repmat(plane.startValues(setdiff(1:n, axesIdx)), 1, members);
            for k = 1:numel(axesIdx)
                x0(axesIdx(k), :) = grids{k}(:).';
            end
            if size(x0, 1) ~= n
                error("phasecont:app:badOption", "The slice has %d values, not %d.", size(x0, 1), n);
            end
            if plane.Coordinates ~= "euclidean"
                % The grid is over the display window; each point is a
                % display point, mapped to model coordinates by the inverse
                % the plane uses for a click. Points the inverse cannot map
                % are dropped and counted.
                P = x0(axesIdx, :).';
                Q = phasecont.internal.coordMap.inverse(plane.Coordinates, plane.Convention, P);
                keep = all(isfinite(Q), 2);
                obj.Dropped = nnz(~keep);
                if ~any(keep)
                    error("phasecont:app:badOption", ...
                        "No grid point of the window maps to a state in %s coordinates.", plane.Coordinates);
                end
                x0 = repmat(plane.startValues(setdiff(1:n, axesIdx)), 1, nnz(keep));
                x0(axesIdx, :) = Q(keep, :).';
            end
            p = plane.Params(:);
            s = obj.number(obj.Ui.Samples.Value, "Samples");
            if ~isnan(s) && (s < 0 || s ~= fix(s))
                error("phasecont:app:badOption", "Samples must be a whole number of 0 or more.");
            end
            if obj.Model.IsMap && ~(t1 >= 1 && t1 == fix(t1))
                error("phasecont:app:badOption", ...
                    "For a map T is the end iterate: type a whole number of 1 or more in T.");
            end
            if obj.Model.IsMap && t1 > double(intmax("uint32"))
                error("phasecont:app:badOption", "For a map T is the end iterate, at most %d: " ...
                    + "type a smaller number in T.", intmax("uint32"));
            end
            if isnan(s) || s == 0
                tspan = [0 t1];
            else
                if obj.Model.IsMap && t1 <= 1e12 && mod(t1, s) ~= 0
                    error("phasecont:app:badOption", "%s", samplesOfAMap(s, t1));
                end
                try
                    tspan = linspace(0, t1, s + 1);
                catch
                    error("phasecont:app:badOption", ...
                        "Samples = %g is too large for memory: type a smaller number.", s);
                end
            end
            obj.requireInputs();
            args = {};
            prec = string(obj.Ui.Precision.Value);
            if prec ~= ""
                args = [args, {"Precision", prec}];
            end
            for name = ["Dt" "Rtol" "Atol"]
                v = obj.number(obj.Ui.(name).Value, name);
                if ~isnan(v)
                    args = [args, {char(name), v}]; %#ok<AGROW>
                end
            end
            args = [args, {"Backend", string(obj.Ui.Backend.Value)}];
            dev = obj.number(obj.Ui.Device.Value, "Device");
            if ~isnan(dev)
                args = [args, {"Device", dev}];
            end
            more = phasecont.internal.toleranceMore( ...
                phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value)), true);
            obj.MoreNote = obj.overridden(more);
            args = phasecont.app.RunPanel.mergePairs(args, more);
        end

        function requireInputs(obj)
            % One error for every input that is still empty, so that nobody
            % presses Start once per input. The id and the first sentence are
            % those of the first one.
            u = obj.Ui;
            names = strings(1, 0);
            ids = strings(1, 0);
            says = strings(1, 0);
            if strtrim(string(u.Grid.Value)) == ""
                need("Grid", "phasecont:app:badOption", "Grid must be a whole number of 1 or more.");
            end
            if strtrim(string(u.T.Value)) == ""
                need("T", "phasecont:app:badOption", ...
                    "T is required: the end time (the end iterate of a map). It has no default.");
            end
            given = strings(1, 0);
            readable = true;
            try
                args = phasecont.internal.toleranceMore( ...
                    phasecont.app.RunPanel.parseMore(string(u.More.Value)));
                given = string(args(1:2:end));
            catch
                % More cannot be read: the check of that box says why.
                readable = false;
            end
            % A name counts in its own field or in More, as the run takes it:
            % any case, also shortened.
            has = @(name) strtrim(string(u.(name).Value)) ~= "" ...
                || any(arrayfun(@(g) startsWith(name, g, IgnoreCase = true), given));
            if readable && ~has("Precision")
                need("Precision", "phasecont:ensemble:missingPrecision", ...
                    "Precision is required: ""single"" or ""double"". It has no default.");
            end
            if readable && ~obj.Model.IsMap && ~has("Dt")
                if ~has("Rtol") && ~has("Atol")
                    need("Rtol and Atol (or Dt)", "phasecont:ensemble:missingMethod", ...
                        "Give Rtol and Atol, or Dt. The step control has no default.");
                elseif ~(has("Rtol") && has("Atol"))
                    half = ["Rtol" "Atol"];
                    need(half(1 + has("Rtol")), "phasecont:ensemble:missingTolerance", ...
                        "Rtol and Atol are both required. They have no default.");
                end
            end
            if ~isempty(ids)
                text = says(1);
                if numel(names) > 1
                    text = text + " Also missing: " + strjoin(names(2:end), ", ") + ".";
                end
                error(ids(1), "%s", text);
            end

            function need(name, id, sentence)
                names(end+1) = name;
                ids(end+1) = id;
                says(end+1) = sentence;
            end
        end

        function text = overridden(obj, more)
            % A sentence for each value of More that takes the place of a box
            % the user filled with another one, or "". Backend is always
            % filled: "auto" is no choice.
            text = "";
            boxes = ["Precision" "Dt" "Rtol" "Atol" "Backend" "Device"];
            for k = 1:2:numel(more)
                hit = boxes(startsWith(boxes, string(more{k}), IgnoreCase = true));
                if ~isscalar(hit)
                    continue
                end
                v = more{k + 1};
                box = strtrim(string(obj.Ui.(hit).Value));
                if box == "" || (hit == "Backend" && box == "auto")
                    continue
                end
                if isnumeric(v) && isscalar(v)
                    same = str2double(box) == v;
                    value = sprintf("%g", v);
                elseif (ischar(v) || isstring(v)) && isscalar(string(v))
                    same = strcmpi(box, string(v));
                    value = """" + string(v) + """";
                else
                    continue
                end
                if ~same
                    text = text + " More set " + hit + " = " + value ...
                        + " in place of the box (" + box + ").";
                end
            end
        end

        function s = openingTexts(obj)
            % What the boxes hold in a new tab, T aside: the values the panel
            % fills in, which leave a box as syncUsual does.
            tol = [string(obj.UsualRtol) string(obj.UsualAtol)];
            if obj.Model.IsMap
                tol = ["" ""];
            end
            more = strings(1, 0);
            try
                args = phasecont.internal.toleranceMore( ...
                    phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value)));
                more = string(args(1:2:end));
            catch
                % More cannot be read: the run says why.
            end
            named = @(n) any(arrayfun(@(g) startsWith(n, g, IgnoreCase = true), more));
            if strtrim(string(obj.Ui.Dt.Value)) ~= "" || named("Dt")
                tol = ["" ""];
            end
            if named("Rtol")
                tol(1) = "";
            end
            if named("Atol")
                tol(2) = "";
            end
            prec = string(obj.UsualPrecision);
            if named("Precision")
                prec = "";
            end
            s = struct("Grid", num2str(obj.DefaultGrid), "T", '', "Samples", '', ...
                "Precision", char(prec), "Dt", '', "Rtol", char(tol(1)), "Atol", char(tol(2)), ...
                "Backend", 'auto', "Device", '', "More", '', "Show", 'End states');
            if obj.Model.IsMap && ~isempty(obj.Model.Parameters)
                s.OrbitPar = char(obj.Model.Parameters(1));
                s.OrbitFrom = '';
                s.OrbitTo = '';
                s.Values = num2str(obj.OrbitValues);
                s.Skip = num2str(obj.OrbitSkip);
                s.Keep = num2str(obj.OrbitKeep);
            end
        end

        function fillUsual(obj)
            % The usual values, in their boxes where the user sees them. The
            % function ensemble itself still asks for every one. A map takes
            % no tolerance.
            obj.Filled = obj.TBit;
            obj.refreshT();
            obj.Ui.Precision.Value = char(obj.UsualPrecision);
            obj.Filled = bitor(obj.Filled, obj.PrecisionBit);
            if ~obj.Model.IsMap
                obj.Ui.Rtol.Value = char(obj.UsualRtol);
                obj.Ui.Atol.Value = char(obj.UsualAtol);
                obj.Filled = bitor(obj.Filled, bitor(obj.RtolBit, obj.AtolBit));
            end
        end

        function refreshT(obj)
            % The T box follows the T of the plane while the user typed none.
            plane = obj.Studio.Plane;
            if ~bitand(obj.Filled, obj.TBit) || isempty(plane) || ~isvalid(plane)
                return
            end
            v = plane.T;
            if isempty(v) && obj.Model.IsMap
                v = plane.MapDefault;
            end
            if isempty(v) && ~obj.Model.IsMap ...
                    && phasecont.internal.totalOption(obj.Model.Options) == ""
                v = plane.DefaultT;
            end
            text = "";
            if ~isempty(v)
                text = phasecont.internal.exactText(v);
            end
            obj.Ui.T.Value = char(text);
        end

        function typed(obj, name)
            % The box NAME holds what the user put there from now on. Dt and
            % More decide whether the filled tolerances stay.
            switch name
                case "T"
                    obj.Filled = bitand(obj.Filled, bitcmp(obj.TBit));
                case "Precision"
                    obj.Filled = bitand(obj.Filled, bitcmp(obj.PrecisionBit));
                case "Rtol"
                    obj.Filled = bitand(obj.Filled, bitcmp(obj.RtolBit));
                case "Atol"
                    obj.Filled = bitand(obj.Filled, bitcmp(obj.AtolBit));
                otherwise
                    obj.syncUsual();
            end
        end

        function syncUsual(obj)
            % A value the panel filled in leaves its box when More names it,
            % a tolerance also when a step Dt is given (Runge-Kutta 4 takes
            % none). It comes back when that goes.
            given = strings(1, 0);
            try
                args = phasecont.internal.toleranceMore( ...
                    phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value)));
                given = string(args(1:2:end));
            catch
                % More cannot be read: the run says why.
            end
            named = @(name) any(arrayfun(@(g) startsWith(name, g, IgnoreCase = true), given));
            step = strtrim(string(obj.Ui.Dt.Value)) ~= "" || named("Dt");
            if bitand(obj.Filled, obj.PrecisionBit)
                obj.put("Precision", obj.UsualPrecision, named("Precision"));
            end
            if bitand(obj.Filled, obj.RtolBit)
                obj.put("Rtol", obj.UsualRtol, step || named("Rtol"));
            end
            if bitand(obj.Filled, obj.AtolBit)
                obj.put("Atol", obj.UsualAtol, step || named("Atol"));
            end
        end

        function put(obj, name, value, away)
            if away
                value = "";
            end
            obj.Ui.(name).Value = char(value);
        end

        function tf = noPaths(obj)
            % True when Trajectories are asked for a run that kept no output
            % time but the last: there is no path to draw.
            tf = ~isempty(obj.Result) && string(obj.Ui.Show.Value) == "Trajectories" ...
                && size(obj.Result.States, 2) < 2;
        end

        function tf = showLine(obj)
            % True for an ODE with one variable. Its marks are on the phase
            % line, so that tab is shown.
            tf = false;
            plane = obj.Studio.Plane;
            if numel(obj.Model.Variables) > 1 || obj.Model.IsMap || isempty(plane) || ~isvalid(plane)
                return
            end
            phasecont.internal.showPlaneTab(plane);
            tf = true;
        end

        function showChanged(obj)
            held = obj.holdTicks(); %#ok<NASGU>
            obj.draw();
            obj.fillTable();
            obj.refreshControls();
            if obj.basins()
                obj.setStatus(strtrim(obj.basinText()));
            end
            if obj.noPaths()
                obj.setStatus(obj.noPathsText());
            end
            if ~obj.basins() && ~obj.noPaths() && ~isempty(obj.Result)
                % A note about the view before this one does not stay.
                obj.setStatus(obj.RunSaid);
            end
        end

        function text = said(~, err)
            % The message of a failed run, with what to do where the engine
            % does not know the boxes.
            text = string(err.message);
            if contains(text, "tolerance too tight")
                text = text + " Raise Rtol, or choose double in Prec.";
            end
        end

        function t = noPathsText(obj)
            % The advice for a run that has no path. A map keeps whole
            % iterates only, so the number of samples has to divide N: the
            % largest such number up to 200, or else N itself.
            t = obj.NoPaths;
            if ~obj.Model.IsMap
                return
            end
            n = obj.Result.Times(end);
            d = 1:min(n, 200);
            s = max(d(mod(n, d) == 0));
            if s == 1
                s = n;
            end
            t = replace(t, "200", sprintf("%.0f", s));
        end

        function t = droppedText(obj)
            % A sentence for the status line when grid points of the window
            % had no model coordinates (a non-Euclidean plane), else "".
            t = "";
            if obj.Dropped > 0
                t = sprintf(" %d grid points of the window had no model coordinates and were dropped.", obj.Dropped);
                if obj.Dropped == 1
                    t = " 1 grid point of the window had no model coordinates and was dropped.";
                end
            end
        end

        function v = number(~, text, name)
            % The number in a field; NaN for an empty one. A field that is
            % not a number is phasecont:app:badOption.
            text = strtrim(string(text));
            if text == ""
                v = NaN;
                return
            end
            phasecont.app.EnsemblePanel.refuseComma(text, name);
            v = str2double(text);
            if isnan(v)
                error("phasecont:app:badOption", "%s is not a number: ""%s"".", name, text);
            end
            if ~isfinite(v)
                error("phasecont:app:badOption", "%s must be a finite number, not ""%s"".", name, text);
            end
        end

        function finish(obj)
            run = obj.Current;
            state = run.State;
            res = run.result();
            obj.stopTimer();
            obj.Current = [];
            delete(run);
            obj.Busy = false;
            obj.Studio.releaseBusy("ensemble");
            obj.refreshControls();
            orbit = obj.Orbit;
            obj.Orbit = [];
            if state == "cancelled" && ~isempty(orbit)
                obj.setStatus("The orbit diagram was cancelled.");
                return
            end
            if state == "cancelled"
                obj.setStatus("The ensemble was cancelled. It has no result.");
                return
            end
            if ~isempty(orbit)
                obj.showOrbit(orbit, res);
                return
            end
            obj.Result = res;
            obj.draw();
            obj.fillTable();
            obj.refreshControls();
            lab = res.Label;
            text = sprintf("Ensemble: %s on %s (%s), %s precision, %.1f s.", ...
                memberCount(res.Members), lab.Backend, lab.Device, lab.Precision, toc(obj.Started));
            nOk = nnz(res.Status == "ok");
            text = text + sprintf(" %d ended ok.", nOk);
            text = text + obj.droppedText();
            text = text + obj.MoreNote;
            if obj.basins()
                % In front: the line is cut where the window ends.
                text = strip(obj.basinText()) + " " + text;
            end
            outside = obj.outsideText();
            if outside ~= ""
                text = text + outside;
                if obj.Model.IsMap
                    text = text + " If it diverges, set Bounds under More.";
                end
            end
            if lab.SinglePrecision
                text = text + " Single precision is for screening: refine in double precision before continuation.";
            end
            after = "";
            if obj.showLine()
                after = " The marks are on the phase line.";
            end
            if obj.Studio.LayoutMode == "narrow"
                % The plane is behind the other tab of the window.
                after = after + " See the plane in the Workspace tab.";
            end
            obj.RunSaid = text + after;
            if obj.basins()
                % Basins has its own text in front, which another view drops.
                obj.RunSaid = extractAfter(obj.RunSaid, strlength(strip(obj.basinText()) + " "));
            end
            if obj.noPaths()
                text = text + " " + obj.noPathsText();
            end
            obj.setStatus(text + after);
        end

        function fail(obj, err)
            obj.Orbit = [];
            obj.stopTimer();
            run = obj.Current;
            obj.Current = [];
            if ~isempty(run) && isvalid(run)
                delete(run);
            end
            obj.Busy = false;
            if ~isempty(obj.Studio) && isvalid(obj.Studio)
                obj.Studio.releaseBusy("ensemble");
                obj.refreshControls();
                obj.setStatus("The ensemble failed: " + obj.said(err));
            end
        end

        function draw(obj)
            % The marks of the result in the axes of the plane.
            held = obj.holdTicks(); %#ok<NASGU>
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            ax = plane.Axes;
            if isempty(ax) || ~isgraphics(ax)
                return
            end
            obj.removeMarks(obj.Studio);
            res = obj.Result;
            if isempty(res)
                return
            end
            % A plane with one variable names it twice: a map puts a state x
            % on the diagonal of its cobweb, at (x, x).
            idx = [plane.XIndex plane.YIndex plane.ZIndex(plane.ZIndex > 0)];
            ok = res.Status == "ok";
            if string(obj.Ui.Show.Value) == "Basins"
                obj.drawBasins(ax, idx);
            elseif string(obj.Ui.Show.Value) == "End states"
                F = res.Final;
                obj.dots(ax, F(idx, ok), "pc-ensemble-end", "o", [0.00 0.45 0.74]);
                obj.dots(ax, F(idx, ~ok), "pc-ensemble-stopped", "x", [0.85 0.33 0.10]);
            else
                S = size(res.States, 2);
                M = res.Members;
                if S < 2
                    % The start and the end alone are no path.
                    return
                end
                % One line: the start, the output times, then a break.
                cols = cell(1, numel(idx));
                for k = 1:numel(idx)
                    block = [reshape(res.X0(idx(k), :), 1, M); ...
                        reshape(res.States(idx(k), :, :), S, M); nan(1, M)];
                    cols{k} = block(:);
                end
                cols = num2cell(plane.toDisplay([cols{:}]), 1);
                color = [0.00 0.45 0.74];
                line(ax, cols{:}, Color = [color 0.35], LineWidth = 0.75, ...
                    Tag = "pc-ensemble-traj", PickableParts = "none", HitTest = "off");
            end
        end

        function dots(obj, ax, F, tag, marker, color)
            if isempty(F)
                return
            end
            % The end states are in model coordinates; the axes are Cartesian.
            F = obj.Studio.Plane.toDisplay(F.').';
            c = num2cell(F, 2);
            line(ax, c{:}, Marker = marker, MarkerSize = 4, LineStyle = "none", ...
                Color = color, Tag = tag, PickableParts = "none", HitTest = "off");
        end

        function tf = basins(obj)
            plane = obj.Studio.Plane;
            tf = ~isempty(obj.Result) && string(obj.Ui.Show.Value) == "Basins" ...
                && ~isempty(plane) && isvalid(plane);
        end

        function [cls, E] = basinClasses(obj)
            % CLS(m) is the number of the stable equilibrium that member m
            % ends at, or 0; the columns of E are those equilibria. The
            % distance is measured in the plot, each axis in the length of
            % its window, and is at most BasinTol.
            res = obj.Result;
            plane = obj.Studio.Plane;
            E = plane.stableEquilibria();
            cls = zeros(size(res.Final, 2), 1);
            if isempty(E)
                return
            end
            idx = [plane.XIndex plane.YIndex plane.ZIndex(plane.ZIndex > 0)];
            w = [diff(plane.Window(1:2)) diff(plane.Window(3:4))].';
            if plane.ZIndex > 0
                w = [w; diff(plane.ZWindow)];
            end
            F = plane.toDisplay(res.Final(idx, :).').';
            Q = plane.toDisplay(E(idx, :).').';
            if isscalar(obj.Model.Variables)
                % The one state is named twice; it counts once.
                F = F(1, :);
                Q = Q(1, :);
                w = w(1);
            end
            % d-by-K-by-M differences, in window lengths.
            D = (reshape(F, size(F, 1), 1, []) - Q) ./ w;
            [least, k] = min(sqrt(sum(D.^2, 1)), [], 2);
            near = least(:) <= obj.BasinTol & res.Status(:) == "ok";
            cls(near) = k(near);
        end

        function text = basinText(obj)
            % What Basins found, with a space in front.
            [cls, E] = obj.basinClasses();
            if ~obj.Model.Autonomous
                text = " Basins: a model that uses t has no equilibria to color by, so every start is grey.";
                return
            end
            if isempty(E)
                one = "equilibrium";
                if obj.Model.IsMap
                    one = "fixed point";
                end
                plane = obj.Studio.Plane;
                if obj.Model.IsMap && isscalar(obj.Model.Variables)
                    % The cobweb finds no fixed points by itself.
                    text = " Basins: the plane has no stable equilibrium, so every " ...
                        + "start is grey. Click one in Equilibrium mode, then press Run.";
                elseif plane.EquilibriaOn
                    text = " Basins: every start is grey. No stable " + one ...
                        + " lies in the window. Widen the window; a cycle or chaos " ...
                        + "has no basin color.";
                else
                    text = " Basins: every start is grey. Turn on Find equilibria " ...
                        + "(under More), or click one with Equilibrium mode.";
                end
                return
            end
            text = sprintf(" Basins: %d of %d starts ended within 1 percent of the window of a stable equilibrium (%d in the list); the others are grey.", ...
                nnz(cls), numel(cls), size(E, 2));
            % A start that ended outside the window (it may rest at an equilibrium
            % that is not in the list) or that diverged or stopped early is not
            % helped by a longer time: only grey starts that ran to the end
            % inside the window count.
            [~, out] = obj.outsideText();
            if any(cls(:) == 0 & obj.Result.Status(:) == "ok" & ~out(:))
                name = "t";
                longer = "T";
                if obj.Model.IsMap
                    name = "n";
                    longer = "N";
                end
                text = extractBefore(text, strlength(text)) + sprintf(": they had not " ...
                    + "reached one by %s = %.6g, and a larger %s may help.", name, ...
                    obj.Result.Times(end), longer);
            end
        end

        function c = basinColor(obj, k)
            c = [0.60 0.60 0.60];
            if k > 0
                c = obj.BasinColors(1 + mod(k - 1, size(obj.BasinColors, 1)), :);
            end
        end

        function drawBasins(obj, ax, idx)
            % Each start of the grid in the color of its class.
            [cls, E] = obj.basinClasses();
            for k = 0:size(E, 2)
                X = obj.Result.X0(idx, cls == k);
                if isempty(X)
                    continue
                end
                c = num2cell(obj.Studio.Plane.toDisplay(X.').', 2);
                line(ax, c{:}, Marker = "s", MarkerSize = 6, LineStyle = "none", ...
                    Color = obj.basinColor(k), MarkerFaceColor = obj.basinColor(k), ...
                    Tag = "pc-ensemble-basin", UserData = k, PickableParts = "none", HitTest = "off");
            end
        end

        function fillBasins(obj, columns)
            % One row per stable equilibrium, then the starts of the rest.
            [cls, E] = obj.basinClasses();
            K = size(E, 2);
            rows = cell(K + 1, 2 + numel(columns));
            for k = 1:K
                rows(k, :) = [{sprintf('eq %d', k), nnz(cls == k)}, num2cell(E(columns, k).')];
            end
            rows(K + 1, :) = [{'other', nnz(cls == 0)}, repmat({'-'}, 1, numel(columns))];
            obj.Summary = rows;
            obj.Ui.Table.Data = rows;
            obj.refreshHeaders();
            for k = 1:K + 1
                addStyle(obj.Ui.Table, uistyle(FontColor = obj.basinColor(mod(k, K + 1)), ...
                    FontWeight = "bold"), "cell", [k 1]);
            end
        end

        function names = orbitBoxes(obj)
            names = strings(1, 0);
            if obj.Model.IsMap
                names = ["OrbitPar" "OrbitFrom" "OrbitTo" "Values" "Skip" "Keep"];
            end
        end

        function v = orbitNumber(obj, box, name, low, high, whole)
            text = strtrim(string(obj.Ui.(box).Value));
            phasecont.app.EnsemblePanel.refuseComma(text, name);
            v = str2double(text);
            if ~isreal(v) || ~isfinite(v) || v < low || v > high || (whole && v ~= floor(v))
                if whole
                    error("phasecont:app:badOption", "%s must be a whole number from %.10g to %.10g.", name, low, high);
                end
                error("phasecont:app:badOption", "Type a number in %s, the parameter value of the orbit diagram.", name);
            end
        end

        function showOrbit(obj, orbit, res)
            % The kept iterates of each value against the value, in a figure
            % of its own; a value whose run stopped early is left out.
            ok = res.Status == "ok";
            if orbit.Keep == 1
                states = res.Final(orbit.Var, ok);
            else
                first = size(res.States, 2) - orbit.Keep + 1;
                states = reshape(res.States(orbit.Var, first:end, ok), orbit.Keep, []);
            end
            at = repelem(orbit.At(ok), orbit.Keep);
            fig = obj.OrbitFigure;
            if isempty(fig) || ~isvalid(fig)
                window = obj.Studio.Plane.Figure;
                fig = figure(Name = "PhaseCont orbit diagram", Tag = "pc-orbit-figure", ...
                    Visible = window.Visible, WindowStyle = "normal");
                if isprop(fig, "Theme") && isprop(window, "Theme")
                    fig.Theme = window.Theme.BaseColorStyle;
                end
                obj.Studio.adoptFigure(fig);
                obj.OrbitFigure = fig;
            end
            delete(findobj(fig, "Type", "axes"));
            ax = axes(fig, Box = "on");
            line(ax, at(:), states(:), LineStyle = "none", Marker = ".", MarkerSize = 2, ...
                Color = [0 0.45 0.74], Tag = "pc-orbit-dots");
            name = obj.Model.Variables(orbit.Var);
            xlabel(ax, orbit.Par, Interpreter = "none");
            ylabel(ax, name, Interpreter = "none");
            title(ax, sprintf("%s after %d skipped iterates, %d kept", name, orbit.Skip, orbit.Keep), ...
                Interpreter = "none");
            grid(ax, "on");
            xlim(ax, sort(orbit.At([1 end])));
            said = sprintf("Orbit diagram: %d values of %s from %.10g to %.10g, %d iterates skipped, " ...
                + "%d kept, in its own figure.", numel(orbit.At), orbit.Par, orbit.At(1), orbit.At(end), ...
                orbit.Skip, orbit.Keep);
            if ~all(ok)
                said = said + sprintf(" %d values are left out: their runs stopped early.", nnz(~ok));
            end
            obj.setStatus(said);
        end

        function removeMarks(~, st)
            if isempty(st) || ~isvalid(st) || isempty(st.Plane) || ~isvalid(st.Plane)
                return
            end
            ax = st.Plane.Axes;
            if ~isempty(ax) && isgraphics(ax)
                delete(findobj(ax, "-regexp", "Tag", "^pc-ensemble-"));
            end
        end

        function fillTable(obj)
            res = obj.Result;
            % One variable is one mean: the two axes hold the same one.
            plane = obj.Studio.Plane;
            columns = 1;
            if ~isempty(plane) && isvalid(plane)
                columns = unique([plane.XIndex plane.YIndex], "stable");
            end
            removeStyle(obj.Ui.Table);
            if obj.basins()
                obj.fillBasins(columns);
                return
            end
            rows = cell(0, 2 + numel(columns));
            if ~isempty(res)
                F = res.Final;
                for s = unique(res.Status, "stable")'
                    sel = res.Status == s;
                    means = arrayfun(@(k) meanOrDash(F(k, sel)), columns, UniformOutput = false);
                    rows(end+1, :) = [{char(s), nnz(sel)}, means]; %#ok<AGROW>
                end
            end
            obj.Summary = rows;
            obj.Ui.Table.Data = rows;
            obj.refreshHeaders();
        end

        function [text, out] = outsideText(obj)
            % A sentence with the count of the end states of the result that
            % lie outside the window of the plane, or ""; OUT is true for each.
            text = "";
            pl = obj.Studio.Plane;
            F = obj.Result.Final;
            w = pl.Window;
            pidx = [pl.XIndex pl.YIndex pl.ZIndex(pl.ZIndex > 0)];
            D = pl.toDisplay(F(pidx, :).').';
            have = isfinite(D(1, :)) & isfinite(D(2, :));
            out = D(1, :) < w(1) | D(1, :) > w(2);
            % With one variable the second axis holds x' or x(n+1).
            if numel(obj.Model.Variables) > 1
                out = out | D(2, :) < w(3) | D(2, :) > w(4);
            end
            if size(D, 1) > 2
                z = pl.ZWindow;
                have = have & isfinite(D(3, :));
                out = out | D(3, :) < z(1) | D(3, :) > z(2);
            end
            out = out & have;
            if any(out)
                text = " " + nnz(out) + " of " + nnz(have) + " end states lie outside the window.";
            end
        end

        function refreshHeaders(obj)
            % The column names of the two means are the plane variables.
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            vars = obj.Model.Variables;
            names = vars(unique([plane.XIndex plane.YIndex], "stable"));
            if obj.basins()
                obj.Ui.Table.ColumnName = [{'Basin', 'Members'}, cellstr(names(:).')];
            else
                obj.Ui.Table.ColumnName = [{'Status', 'Members'}, cellstr("Mean " + names(:).')];
            end
        end

        function dropResult(obj)
            obj.Result = [];
            obj.Summary = cell(0, 4);
            obj.draw();
            obj.fillTable();
        end

        function setStatus(obj, text)
            obj.Studio.setStatus(text);
        end

        function startTimer(obj)
            obj.stopTimer();
            obj.Timer = timer(ExecutionMode = "fixedSpacing", Period = obj.Ticks, ...
                BusyMode = "drop", Tag = "pc-ensemble-timer", ...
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

        function refreshControls(obj)
            held = obj.holdTicks(); %#ok<NASGU>
            on = matlab.lang.OnOffSwitchState(~obj.Busy);
            for name = ["Grid" "T" "Samples" "Precision" "Dt" "Rtol" "Atol" ...
                    "Backend" "Device" "More" "Show" "Devices" "Clear" obj.orbitBoxes()]
                obj.Ui.(name).Enable = on;
            end
            if obj.Model.IsMap
                obj.Ui.Orbit.Enable = matlab.lang.OnOffSwitchState(~obj.Busy && ~isempty(obj.Model.Parameters));
            end
            obj.Ui.Start.Enable = on;
            obj.Ui.Cancel.Enable = matlab.lang.OnOffSwitchState(obj.Busy);
            if ~obj.Busy
                text = '';
                if obj.basins()
                    text = 'Color: stable equilibrium within 1 % of the window; grey: other.';
                end
                obj.progress(text);
            end
        end

        function guard(obj, action)
            if isscalar(obj.Model) && ~isvalid(obj.Model)
                obj.setStatus("The model of this window was deleted. Open a model to go on.");
                return
            end
            try
                action();
            catch err
                if isvalid(obj) && ~isempty(obj.Studio) && isvalid(obj.Studio)
                    obj.setStatus(obj.said(err));
                    obj.refreshControls();
                end
            end
        end

        function progress(obj, text)
            % The line under More. A map gives it no height while it is empty.
            obj.Ui.Progress.Text = text;
            if obj.Model.IsMap
                heights = obj.Ui.Controls.RowHeight;
                heights{5} = 20 * ~isempty(text);
                obj.Ui.Controls.RowHeight = heights;
            end
        end

        function build(obj, host)
            tab = host.Tab;
            delete(tab.Children);
            root = uigridlayout(tab, [2 1]);
            root.Padding = [4 2 4 2];
            root.RowSpacing = 3;
            root.RowHeight = {"fit", "1x"};
            rows = 5 + 2 * obj.Model.IsMap;
            g = uigridlayout(root, [rows 8]);
            g.Padding = [0 0 0 0];
            g.RowSpacing = 3;
            g.ColumnSpacing = 3;
            g.RowHeight = repmat({22}, 1, rows);
            if obj.Model.IsMap
                % Two rows more for the orbit diagram: closer rows, and no height
                % for the empty line under More, so that the table keeps its rows.
                g.RowSpacing = 2;
                g.RowHeight = repmat({20}, 1, rows);
                g.RowHeight{5} = 0;
            end
            % The last column is wider, so that the list of the precision shows
            % its whole word at 1100x700.
            g.ColumnWidth = {34, "1x", 34, "1x", 54, "1x", 34, "1.35x"};
            ui = struct();
            ui.Controls = g;
            ui.Grid = field(g, 1, 1, "Grid", "pc-ens-grid", num2str(obj.DefaultGrid), ...
                "Members per plotted axis: a regular grid of start states over the window");
            ui.T = field(g, 1, 3, "T", "pc-ens-t", '', "End time (end iterate of a map). Opens with the T of the plane");
            ui.Samples = field(g, 1, 5, "Samples", "pc-ens-samples", '', ...
                "Output times after 0, evenly spread to T. Empty: the end time only");
            ui.Show = uidropdown(g, Items = {'End states', 'Trajectories', 'Basins'}, Value = 'End states', ...
                Tag = "pc-ens-show", ...
                Tooltip = "What the plane shows. Basins: each start colored by the stable equilibrium its run ends at", ...
                ValueChangedFcn = @(~, ~) obj.guard(@() obj.showChanged()));
            ui.Show.Layout.Row = 1;
            ui.Show.Layout.Column = [7 8];
            lbl(g, 2, 7, "Prec.");
            ui.Precision = uidropdown(g, Items = {'', 'double', 'single'}, Value = '', ...
                Tag = "pc-ens-precision", Tooltip = "Required. Opens with double. Single precision is for screening");
            ui.Precision.Layout.Row = 2;
            ui.Precision.Layout.Column = 8;
            ui.Dt = field(g, 2, 1, "Dt", "pc-ens-dt", '', "Step of Runge-Kutta 4 (or Rtol and Atol)");
            ui.Rtol = field(g, 2, 3, "Rtol", "pc-ens-rtol", '', "Relative tolerance of Dormand-Prince 5(4). Emptied when Dt is given");
            ui.Atol = field(g, 2, 5, "Atol", "pc-ens-atol", '', "Absolute tolerance of Dormand-Prince 5(4). Emptied when Dt is given");
            lbl(g, 4, 1, "Dev.");
            ui.Backend = uidropdown(g, Items = {'auto', 'cpu', 'cuda', 'opencl', 'metal'}, Value = 'auto', ...
                Tag = "pc-ens-backend", Tooltip = "Backend of the ensemble");
            ui.Backend.Layout.Row = 4;
            ui.Backend.Layout.Column = [2 3];
            ui.Device = field(g, 4, 4, "No.", "pc-ens-device", '', "Device index within the backend (empty: the first)");
            lbl(g, 4, 6, "More");
            ui.More = uieditfield(g, "text", Tag = "pc-ens-more", Placeholder = "Hmax = 0.5", ...
                Tooltip = "Further options of phasecont.ensemble as Name = value pairs");
            ui.More.Layout.Row = 4;
            ui.More.Layout.Column = [7 8];
            ui.Start = uibutton(g, Text = "Run", Tag = "pc-ens-start", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.start()));
            ui.Start.Layout.Row = 3;
            ui.Start.Layout.Column = [1 2];
            ui.Cancel = uibutton(g, Text = "Cancel", Tag = "pc-ens-cancel", Enable = "off", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.cancel()));
            ui.Cancel.Layout.Row = 3;
            ui.Cancel.Layout.Column = [3 4];
            ui.Devices = uibutton(g, Text = "Devices", Tag = "pc-ens-devices", ...
                Tooltip = "List the devices of phasecont.gpuDevices in the status line", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.devices()));
            ui.Devices.Layout.Row = 3;
            ui.Devices.Layout.Column = [5 6];
            ui.Clear = uibutton(g, Text = "Clear", Tag = "pc-ens-clear", ...
                Tooltip = "Remove the ensemble marks from the plane", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.clearMarks()));
            ui.Clear.Layout.Row = 3;
            ui.Clear.Layout.Column = [7 8];
            ui.Progress = uilabel(g, Text = '', Tag = "pc-ens-progress");
            ui.Progress.Layout.Row = 5;
            ui.Progress.Layout.Column = [1 8];
            if obj.Model.IsMap
                % The orbit diagram of a map: one ensemble run over a parameter.
                lbl(g, 6, 1, "Par.");
                names = cellstr(obj.Model.Parameters(:).');
                ui.OrbitPar = uidropdown(g, Items = names, Tag = "pc-ens-orbit-par", ...
                    Tooltip = "The parameter of the orbit diagram");
                ui.OrbitPar.Layout.Row = 6;
                ui.OrbitPar.Layout.Column = 2;
                ui.OrbitFrom = field(g, 6, 3, "From", "pc-ens-orbit-from", '', "First value of the parameter");
                ui.OrbitTo = field(g, 6, 5, "To", "pc-ens-orbit-to", '', "Last value of the parameter");
                ui.Orbit = uibutton(g, Text = "Orbit diagram", Tag = "pc-ens-orbit", ...
                    Tooltip = "Iterate at each value and plot the kept iterates against the parameter", ...
                    ButtonPushedFcn = @(~, ~) obj.guard(@() obj.startOrbit()));
                ui.Orbit.Layout.Row = 6;
                ui.Orbit.Layout.Column = [7 8];
                ui.Skip = field(g, 7, 1, "Skip", "pc-ens-orbit-skip", num2str(obj.OrbitSkip), ...
                    "Iterates at the start of each value that are not drawn");
                ui.Keep = field(g, 7, 3, "Keep", "pc-ens-orbit-keep", num2str(obj.OrbitKeep), ...
                    "Iterates drawn for each value");
                ui.Values = field(g, 7, 5, "Values", "pc-ens-orbit-values", num2str(obj.OrbitValues), ...
                    "How many values of the parameter, From to To");
                if isempty(names)
                    ui.Orbit.Enable = "off";
                    ui.Orbit.Tooltip = "The map has no parameter to vary";
                end
            end
            ui.Table = uitable(root, Data = cell(0, 4), ...
                ColumnName = {'Status', 'Members', 'Mean x', 'Mean y'}, ...
                ColumnWidth = {90, 70, 'auto', 'auto'}, RowName = {}, ...
                Tag = "pc-ens-table", ColumnEditable = false);
            ui.Table.Layout.Row = 2;
            % What the user types is the user's: the panel no longer fills it.
            for name = ["T" "Precision" "Dt" "Rtol" "Atol" "More"]
                ui.(name).ValueChangedFcn = @(~, ~) obj.guard(@() obj.typed(name));
            end
            obj.Ui = ui;

            function lbl(parent, row, col, text)
                l = uilabel(parent, Text = char(text), HorizontalAlignment = "right");
                l.Layout.Row = row;
                l.Layout.Column = col;
            end

            function e = field(parent, row, col, text, tag, value, tip)
                lbl(parent, row, col, text);
                e = uieditfield(parent, "text", Value = value, Tag = tag, Tooltip = tip);
                e.Layout.Row = row;
                e.Layout.Column = col + 1;
            end
        end
    end

    methods (Static, Access = private)
        function refuseComma(text, name)
            % str2double reads "0,5" as 5.
            if contains(text, ",")
                error("phasecont:app:badOption", ...
                    "%s takes a point for decimals, not a comma: ""%s"".", name, text);
            end
        end
    end
end

function v = meanOrDash(x)
% The mean of the finite values of X, or '-' when there is none (members that
% stopped before the end have NaN final states).
v = mean(x, "omitnan");
if isnan(v)
    v = '-';
end
end

function text = memberCount(n)
% "1 member" or "N members".
text = sprintf("%d members", n);
if n == 1
    text = "1 member";
end
end

% A map keeps whole iterates only, so Samples has to divide the end iterate
% N, the T of the tab: name the numbers next to the typed one that do.
function text = samplesOfAMap(s, n)
    k = 1:floor(sqrt(n));
    k = k(mod(n, k) == 0);
    d = unique([k, n ./ k]);
    near = unique([max(d(d <= s)), min(d(d >= s))]);
    what = "does not divide T = %.0f";
    if s > n
        what = "is more than T = %.0f";
    end
    text = sprintf("Samples = %.0f " + what + ": a map keeps whole iterates only. Type %s in Samples.", ...
        s, n, strjoin(compose("%.0f", near), " or "));
end
