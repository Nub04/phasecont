classdef RunPanel < handle
    % The Run panel and the bifurcation diagram of phasecont.app.Studio.
    %
    % Studio builds one RunPanel for the plane that is live in its window.
    % Every button maps to one call of the public API: Start calls
    % phasecont.Run.continuation(model, seed, Type = ..., Free = ..., ...),
    % a timer polls that run a few times a second and draws the rows that
    % arrived, and the finished phasecont.Branch objects are kept in Branches
    % and drawn with their special points. The panel holds no numerics.
    %
    % Run panel (the Run tab)
    %   Seed        the point the run starts from: a row of the Points list
    %               (the panel follows the pick), "Use pick" for the pick or
    %               the last equilibrium found by a click, or a labeled point
    %               of the diagram
    %   Type        "EP" (branch of equilibria from an equilibrium) or "LC"
    %               (cycles from an H point, which the diagram labels)
    %   Free        the free parameter, Dir the first direction (+1 or -1)
    %   From, To    bounds of the parameter, both or neither
    %   Steps       MaxSteps; empty keeps the engine default
    %   NTST, NCOL  the mesh of a cycle run (40 and 4 are the values the
    %               panel starts with; the engine has no default)
    %   More        further options as Name = value pairs separated by
    %               commas, for example Hmax = 0.5, MaxNewton = 15,
    %               Detect = [LP BP]; numbers, [a b] vectors, true, false
    %               and words are understood
    %   Start, Cancel   one run goes at a time. While it goes the other
    %               controls of the window are disabled (Studio.Busy) and
    %               Cancel keeps the points computed so far as a branch with
    %               Stop = "Cancelled"
    %
    % Diagram (the panel above the Run tab)
    %   The branch is drawn while the run goes (a line, updated about ten
    %   times a second) and then as the stability runs of Branch.plot: solid
    %   where stable, dashed where not, a ring and the label (LP, BP, H, LPC,
    %   ...) at every special point. The y axis is a variable or "norm" (for
    %   a cycle, the maximum and the minimum over the orbit). Clicking a
    %   point sets the free parameter in the plane to its value, sets the
    %   slice to its state and marks the state in the plane (a cycle is
    %   drawn). Clicking a labeled point also makes it the seed of the next
    %   run, and an H point sets Type to "LC". Branches of another free
    %   parameter are kept in Branches but not drawn.
    %
    % Methods (what a click does)
    %   setSeed, useSelection, setType, setFree, setDirection, setBounds,
    %   setSteps, setMesh, setMore, setYAxis, start, cancel, waitRun,
    %   clickDiagram, clearDiagram, options
    %
    % Properties (read only)
    %   Seed, Type, Free, Busy, Branches, LastCall, Progress, YAxis
    %
    % Errors: phasecont:app:busy (Start while a run goes),
    % phasecont:app:noSeed, phasecont:app:badSeed, phasecont:app:badOption
    % (a field that does not parse), and the identifiers of
    % phasecont.Run.continuation for the options it refuses.

    properties (SetAccess = private)
        Studio
        Model phasecont.Model {mustBeScalarOrEmpty} = phasecont.Model.empty
        % The point the next run starts from, or empty.
        Seed phasecont.Point {mustBeScalarOrEmpty} = phasecont.Point.empty
        Type (1,1) string = "EP"
        Free (1,1) string = ""
        % True while a run goes.
        Busy (1,1) logical = false
        % The finished branches, in the order they ended (a cancelled run
        % keeps its points).
        Branches (1,:) cell = cell(1, 0)
        % The arguments of the last Run.continuation call, {m, seed, Name,
        % Value, ...}. phasecont.continuation(LastCall{:}) gives the same
        % branch bit for bit.
        LastCall (1,:) cell = cell(1, 0)
        % Points copied from the run that goes, or from the last run.
        Progress (1,1) double = 0
        % The y axis of the diagram: a variable name or "norm".
        YAxis (1,1) string = ""
    end

    properties (Access = private)
        Ui (1,1) struct = struct()
        Current = []
        Timer = []
        InTick (1,1) logical = false
        % The parameter the diagram shows, and the branches drawn on it.
        DiagramFree (1,1) string = ""
        Drawn struct = struct("Index", {}, "X", {}, "Y", {}, "Lo", {}, ...
            "SX", {}, "SY", {}, "SK", {})
        % [x y] of the diagram point that is the seed, or empty.
        SeedAt (1,:) double = double.empty(1, 0)
        Live = gobjects(0, 1)
        % The text that goes with the seed in the Run tab.
        Origin (1,1) string = ""
    end

    properties (Constant, Hidden)
        Ticks = 0.1
        % Most points a live line holds. A longer run is drawn with every
        % k-th point (and the last); the Branch keeps every point.
        LiveCap = 4000
        SpecialPixels = 16
        NearPixels = 80
    end

    methods
        function obj = RunPanel(studio)
            arguments
                studio (1,1) phasecont.app.Studio
            end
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
            obj.refreshControls();
            obj.setStatus("Pick a point in the Points list, then Start.");
        end

        % ---- the seed ----

        function setSeed(obj, pt)
            % setSeed(obj, PT) makes the phasecont.Point PT the seed of the
            % next run.
            arguments
                obj (1,1) phasecont.app.RunPanel
                pt (1,1) phasecont.Point
            end
            obj.Seed = pt;
            obj.SeedAt = double.empty(1, 0);
            obj.Origin = "";
            obj.showSeed();
            obj.drawAll();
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
                error("phasecont:app:noSeed", ...
                    "There is no equilibrium to use. Pick a row of the Points list or click an equilibrium in the plane.");
            end
            obj.setSeed(pt);
        end

        % ---- the options ----

        function setType(obj, type)
            arguments
                obj (1,1) phasecont.app.RunPanel
                type (1,1) string {mustBeMember(type, ["EP" "LC"])}
            end
            obj.requireIdle();
            obj.Type = type;
            obj.Ui.Type.Value = char(type);
            obj.refreshControls();
        end

        function setFree(obj, name)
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
        end

        function setDirection(obj, d)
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
                obj.Ui.From.Value = sprintf('%.15g', b(1));
                obj.Ui.To.Value = sprintf('%.15g', b(2));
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
            % the free parameter. The diagram is drawn again.
            arguments
                obj (1,1) phasecont.app.RunPanel
                name (1,1) string
            end
            if ~any(name == [obj.Model.Variables(:); "norm"])
                error("phasecont:model:unknownVariable", ...
                    "The y axis must be one of: %s, norm.", ...
                    strjoin(obj.Model.Variables, ", "));
            end
            obj.YAxis = name;
            obj.Ui.YBox.Value = char(name);
            obj.drawAll();
        end

        function args = options(obj)
            % ARGS = options(obj) is the cell {"Type", ..., "Free", ...} of
            % name-value arguments that Start passes to
            % phasecont.Run.continuation, read from the controls.
            args = {"Type", char(obj.Type), "Free", char(obj.Free)};
            args = [args, {"Direction", obj.directionValue()}];
            lo = strtrim(string(obj.Ui.From.Value));
            hi = strtrim(string(obj.Ui.To.Value));
            if lo ~= "" || hi ~= ""
                if lo == "" || hi == ""
                    error("phasecont:app:badOption", ...
                        "Enter both bounds, From and To, or neither.");
                end
                args = [args, {"Bounds", [obj.number(lo, "From") obj.number(hi, "To")]}];
            end
            steps = strtrim(string(obj.Ui.Steps.Value));
            if steps ~= ""
                args = [args, {"MaxSteps", obj.number(steps, "Steps")}];
            end
            if obj.Type == "LC"
                args = [args, {"NTST", obj.number(obj.Ui.Ntst.Value, "NTST"), ...
                    "NCOL", obj.number(obj.Ui.Ncol.Value, "NCOL")}];
            end
            args = [args, phasecont.app.RunPanel.parseMore(string(obj.Ui.More.Value))];
        end

        % ---- runs ----

        function start(obj)
            % start(obj) starts the run with the seed and the options of
            % the panel and returns at once; a timer follows the run. A
            % second Start while a run goes is phasecont:app:busy.
            if obj.Busy
                error("phasecont:app:busy", ...
                    "A run is going. Cancel it or wait for it to end.");
            end
            if isempty(obj.Seed)
                error("phasecont:app:noSeed", ...
                    "There is no seed. Pick a row of the Points list or a labeled point of the diagram.");
            end
            if obj.Type == "LC" && obj.Seed.Label ~= "H"
                error("phasecont:app:badSeed", ...
                    "A cycle run starts at an H point, and the seed is %s. Click an H label in the diagram.", ...
                    obj.Seed.Label);
            end
            args = obj.options();
            run = phasecont.Run.continuation(obj.Model, obj.Seed, args{:});
            obj.Current = run;
            obj.LastCall = run.Call;
            obj.Progress = 0;
            if obj.DiagramFree ~= obj.Free
                obj.DiagramFree = obj.Free;
                obj.drawAll();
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
            if ~obj.Busy || isempty(obj.Current)
                return
            end
            obj.Current.cancel();
            obj.setStatus("Cancelling the run.");
            obj.Ui.Cancel.Enable = "off";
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

        % ---- the diagram ----

        function hit = clickDiagram(obj, x, y)
            % HIT = clickDiagram(obj, X, Y) is a click at the data point
            % (X, Y) of the diagram. It finds the nearest drawn point and
            % moves the plane there. A labeled point also becomes the seed
            % (an H point sets Type to "LC"). HIT is a struct with Branch
            % (index into Branches), Index (point of the branch) and Special
            % (index into its Specials, 0 for an ordinary point), or empty
            % when no point is near.
            arguments
                obj (1,1) phasecont.app.RunPanel
                x (1,1) double
                y (1,1) double
            end
            hit = [];
            if obj.Busy
                obj.setStatus("A run is going. Cancel it or wait before clicking the diagram.");
                return
            end
            hit = obj.nearest(x, y);
            if isempty(hit)
                obj.setStatus("No point of a branch is near that click.");
                return
            end
            obj.applyPick(hit);
        end

        function clearDiagram(obj)
            % clearDiagram(obj) removes the branches from the diagram and
            % from Branches.
            if obj.Busy
                return
            end
            obj.Branches = cell(1, 0);
            obj.DiagramFree = "";
            obj.SeedAt = double.empty(1, 0);
            obj.drawAll();
            obj.setStatus("The diagram is empty.");
        end

        function refreshTheme(obj)
            % Draw again with the colors of the theme the figure shows.
            obj.drawAll();
        end

        function delete(obj)
            % Cancel a run that goes, free the engine run and the timer, and
            % give the panels back to the window.
            obj.stopTimer();
            run = obj.Current;
            obj.Current = [];
            if ~isempty(run) && isvalid(run)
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
        function followPick(obj)
            % The plane picked a row of the Points list: it is the seed,
            % unless a run goes.
            if obj.Busy
                return
            end
            pt = obj.Studio.SelectedPoint;
            if ~isempty(pt)
                obj.setSeed(pt);
            end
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
            if obj.InTick || ~isvalid(obj) || ~obj.Busy || isempty(obj.Current)
                return
            end
            obj.InTick = true;
            try
                st = obj.Current.poll();
                obj.Progress = st.Points;
                obj.drawLive();
                if st.State ~= "running"
                    obj.finishRun();
                else
                    obj.Ui.Progress.Text = sprintf('%d points', st.Points);
                    obj.setStatus(obj.runText(st.Points));
                end
            catch err
                if isvalid(obj)
                    obj.failRun(err);
                end
            end
            if isvalid(obj)
                obj.InTick = false;
            end
        end
    end

    methods (Static, Hidden)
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
            % are optional).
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
                if chars(k) == '['
                    depth = depth + 1;
                elseif chars(k) == ']'
                    depth = depth - 1;
                elseif chars(k) == ',' && depth == 0
                    parts(end+1) = string(chars(from:k-1)); %#ok<AGROW>
                    from = k + 1;
                end
            end
            parts(end+1) = string(chars(from:end));
            for p = parts
                kv = split(strtrim(p), "=");
                if numel(kv) ~= 2 || isempty(regexp(strtrim(kv(1)), "^[A-Za-z]\w*$", "once")) ...
                        || strtrim(kv(2)) == ""
                    error("phasecont:app:badOption", ...
                        "More takes Name = value pairs separated by commas, not ""%s"".", strtrim(p));
                end
                name = strtrim(kv(1));
                v = strtrim(kv(2));
                if startsWith(v, "[") && endsWith(v, "]")
                    nums = sscanf(regexprep(char(extractBetween(v, 2, strlength(v) - 1)), ...
                        "[,;]", " "), "%f").';
                    if isempty(nums)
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
        function requireIdle(obj)
            if obj.Busy
                error("phasecont:app:busy", ...
                    "A run is going. Cancel it or wait for it to end.");
            end
        end

        function d = directionValue(obj)
            d = 1;
            if string(obj.Ui.Direction.Value) == "-1"
                d = -1;
            end
        end

        function v = number(~, text, name)
            v = str2double(string(text));
            if ~isfinite(v)
                error("phasecont:app:badOption", "%s must be a number, not ""%s"".", name, string(text));
            end
        end

        function setStatus(obj, text)
            obj.Studio.setStatus(text);
        end

        % ---- building ----

        function buildRunTab(obj, tab)
            delete(tab.Children);
            g = uigridlayout(tab, [6 8]);
            g.Padding = [6 6 6 6];
            g.RowSpacing = 4;
            g.ColumnSpacing = 4;
            g.RowHeight = repmat({24}, 1, 6);
            g.ColumnWidth = {0, 0, 42, "1x", 42, "1x", 42, "1x"};
            ui = struct();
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
            ui.Type = uidropdown(g, Items = {'EP', 'LC'}, Value = 'EP', Tag = "pc-run-type", ...
                Tooltip = "EP: branch of equilibria. LC: cycles from an H point", ...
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
            lbl(g, 3, 1, "From");
            ui.From = uieditfield(g, "text", Tag = "pc-run-from", Placeholder = "none");
            ui.From.Layout.Row = 3;
            ui.From.Layout.Column = 2;
            lbl(g, 3, 3, "To");
            ui.To = uieditfield(g, "text", Tag = "pc-run-to", Placeholder = "none");
            ui.To.Layout.Row = 3;
            ui.To.Layout.Column = 4;
            lbl(g, 3, 5, "Steps");
            ui.Steps = uieditfield(g, "text", Tag = "pc-run-steps", Placeholder = "default", ...
                Tooltip = "MaxSteps: most steps per branch");
            ui.Steps.Layout.Row = 3;
            ui.Steps.Layout.Column = 6;
            lbl(g, 4, 1, "NTST");
            ui.Ntst = uieditfield(g, "text", Value = '40', Tag = "pc-run-ntst", ...
                Tooltip = "Mesh intervals of a cycle run (Type LC)");
            ui.Ntst.Layout.Row = 4;
            ui.Ntst.Layout.Column = 2;
            lbl(g, 4, 3, "NCOL");
            ui.Ncol = uieditfield(g, "text", Value = '4', Tag = "pc-run-ncol", ...
                Tooltip = "Collocation points per interval of a cycle run (Type LC)");
            ui.Ncol.Layout.Row = 4;
            ui.Ncol.Layout.Column = 4;
            lbl(g, 5, 1, "More");
            ui.More = uieditfield(g, "text", Tag = "pc-run-more", ...
                Placeholder = "Hmax = 0.5, MaxNewton = 15", ...
                Tooltip = "Further options of phasecont.continuation as Name = value pairs");
            ui.More.Layout.Row = 5;
            ui.More.Layout.Column = [2 6];
            ui.Start = uibutton(g, Text = "Start", Tag = "pc-run-start", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.start()));
            ui.Start.Layout.Row = 6;
            ui.Start.Layout.Column = [1 2];
            ui.Cancel = uibutton(g, Text = "Cancel", Tag = "pc-run-cancel", Enable = "off", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.cancel()));
            ui.Cancel.Layout.Row = 6;
            ui.Cancel.Layout.Column = [3 4];
            ui.Progress = uilabel(g, Text = '', Tag = "pc-run-progress");
            ui.Progress.Layout.Row = 6;
            ui.Progress.Layout.Column = [5 6];
            % Move every cell two columns right, behind two empty columns.
            % The plane controls sit in a grid of their own and the older
            % tests look for a control by (row, column) over the whole
            % window, so these positions must not read as theirs.
            for h = g.Children.'
                h.Layout.Column = h.Layout.Column + 2;
            end
            obj.Ui = ui;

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
            cla(ui.Axes);
            names = cellstr([obj.Model.Variables(:); "norm"]');
            ui.YBox.Items = names;
            ui.YBox.Value = names{1};
            ui.YBox.ValueChangedFcn = @(s, ~) obj.guard(@() obj.setYAxis(string(s.Value)));
            ui.Clear.ButtonPushedFcn = @(~, ~) obj.guard(@() obj.clearDiagram());
            ui.Hint.Text = 'Click a point to move the plane there.';
            ui.Axes.ButtonDownFcn = @(~, ev) obj.guard(@() obj.onAxesClick(ev));
            ui.Axes.HitTest = "on";
            xlabel(ui.Axes, obj.Free);
            ylabel(ui.Axes, obj.Model.Variables(1));
            title(ui.Axes, "Bifurcation diagram");
            obj.Ui = ui;
        end

        function refreshControls(obj)
            ui = obj.Ui;
            idle = ~obj.Busy;
            on = matlab.lang.OnOffSwitchState(idle);
            for name = ["Use" "Type" "Free" "Direction" "From" "To" "Steps" "More"]
                ui.(name).Enable = on;
            end
            lc = matlab.lang.OnOffSwitchState(idle && obj.Type == "LC");
            ui.Ntst.Enable = lc;
            ui.Ncol.Enable = lc;
            hasParams = ~isempty(obj.Model.Parameters);
            ui.Start.Enable = matlab.lang.OnOffSwitchState(idle && hasParams);
            ui.Cancel.Enable = matlab.lang.OnOffSwitchState(obj.Busy);
            ui.YBox.Enable = "on";
            ui.Clear.Enable = on;
            if ~obj.Busy
                ui.Progress.Text = '';
            end
        end

        function showSeed(obj)
            pt = obj.Seed;
            if isempty(pt)
                text = 'none';
            else
                text = char(pt.Label + ": " + strjoin(obj.Model.Variables(:).' + "=" ...
                    + compose("%.4g", pt.U(:).'), ", ") + obj.typeSuffix(pt));
            end
            obj.Ui.Seed.Text = text;
            obj.Ui.Seed.Tooltip = text;
        end

        function s = typeSuffix(~, pt)
            s = "";
            if pt.Label == "EP"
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
            try
                action();
            catch err
                if isvalid(obj) && ~isempty(obj.Studio) && isvalid(obj.Studio)
                    obj.setStatus(string(err.message));
                    obj.refreshControls();
                end
            end
        end

        % ---- the run ----

        function startTimer(obj)
            obj.stopTimer();
            obj.Timer = timer(ExecutionMode = "fixedSpacing", Period = obj.Ticks, ...
                BusyMode = "drop", Tag = "pc-run-timer", ...
                TimerFcn = @(~, ~) obj.tick(), ErrorFcn = @(~, ~) []);
            start(obj.Timer);
        end

        function stopTimer(obj)
            t = obj.Timer;
            obj.Timer = [];
            if ~isempty(t) && isvalid(t)
                stop(t);
                delete(t);
            end
        end

        function finishRun(obj)
            run = obj.Current;
            state = run.State;
            br = run.result();
            obj.stopTimer();
            obj.Current = [];
            delete(run);
            delete(obj.Live(isgraphics(obj.Live)));
            obj.Live = gobjects(0, 1);
            for k = 1:numel(br)
                obj.Branches{end+1} = br(k);
            end
            obj.Busy = false;
            obj.Studio.setBusy(false);
            obj.refreshControls();
            obj.drawAll();
            obj.setStatus(obj.summary(br, state));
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
            if ~isempty(obj.Studio) && isvalid(obj.Studio)
                obj.Studio.setBusy(false);
                obj.refreshControls();
                obj.setStatus("The run failed: " + string(err.message));
            end
        end

        function names = freeNames(obj)
            % The free parameters of the run that the controls describe.
            names = string(obj.Free);
        end

        function text = runText(obj, points)
            % The status line while a run goes: what runs and how many
            % points have arrived.
            if isempty(obj.Seed)
                from = "the start state";
            elseif obj.Seed.Label == "EP"
                from = "the picked equilibrium";
            else
                from = "the " + obj.Seed.Label + " point";
            end
            text = sprintf("%s run in %s from %s: %d points. Cancel stops it.", ...
                obj.Type, strjoin(obj.freeNames(), ", "), from, points);
        end

        function text = summary(obj, br, state)
            parts = strings(1, 0);
            for k = 1:numel(br)
                labels = string({br(k).Specials.Label});
                if isempty(labels)
                    spec = "no special points";
                else
                    spec = strjoin(labels, " ");
                end
                what = br(k).Type + " branch in " + strjoin(br(k).Free, ", ");
                parts(end+1) = sprintf("%s: %d points, stop %s, %s", what, ...
                    numel(br(k).Alpha), br(k).Stop, spec); %#ok<AGROW>
            end
            if state == "cancelled"
                text = "Cancelled. " + strjoin(parts, "; ") + ".";
            else
                text = strjoin(parts, "; ") + ".";
            end
            obj.Progress = sum(arrayfun(@(b) numel(b.Alpha), br));
        end

        % ---- drawing ----

        function ax = axesHandle(obj)
            ax = obj.Ui.Axes;
        end

        function color = colorOf(obj, k)
            order = obj.Ui.Axes.ColorOrder;
            color = order(mod(k - 1, size(order, 1)) + 1, :);
        end

        function prepareLive(obj)
            % The axes labels of the run that starts and an empty line for
            % each branch the run may make.
            ax = obj.axesHandle();
            xlabel(ax, obj.Free);
            ylabel(ax, obj.yLabel(obj.Type == "LC"));
            delete(obj.Live(isgraphics(obj.Live)));
            obj.Live = gobjects(0, 1);
            ax.XLimMode = "auto";
            ax.YLimMode = "auto";
        end

        function drawLive(obj)
            % The rows copied so far, one line per branch.
            run = obj.Current;
            if isempty(run)
                return
            end
            ax = obj.axesHandle();
            c = run.curve(obj.YAxis);
            for b = 1:numel(c)
                if b > numel(obj.Live) || ~isgraphics(obj.Live(b))
                    color = obj.colorOf(numel(obj.Branches) + b);
                    obj.Live(b) = line(ax, NaN, NaN, Color = color, LineWidth = 1.5, ...
                        Tag = "pc-diagram-live", PickableParts = "none");
                end
                idx = phasecont.app.RunPanel.strideIndex(numel(c(b).X), obj.LiveCap);
                set(obj.Live(b), XData = c(b).X(idx), YData = c(b).Y(idx));
            end
        end

        function text = yLabel(obj, cycle)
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

        function drawAll(obj)
            % Draw every branch of the diagram parameter again.
            if isempty(obj.Ui) || ~isfield(obj.Ui, "Axes") || ~isgraphics(obj.Ui.Axes)
                return
            end
            ax = obj.Ui.Axes;
            delete(findobj(ax, "-regexp", "Tag", "^pc-diagram-"));
            obj.Drawn = obj.Drawn([]);
            ax.ColorOrderIndex = 1;
            drawn = 0;
            for k = 1:numel(obj.Branches)
                br = obj.Branches{k};
                if ~isempty(br.Alpha) && isscalar(br.Free) && br.Free == obj.DiagramFree ...
                        && any(br.Type == ["EP" "LC"])
                    obj.drawBranch(k);
                    drawn = drawn + 1;
                end
            end
            if ~isempty(obj.SeedAt)
                line(ax, obj.SeedAt(1), obj.SeedAt(2), Marker = "o", MarkerSize = 15, ...
                    LineWidth = 2.5, LineStyle = "none", Color = [0.93 0.55 0.05], ...
                    MarkerFaceColor = "none", Tag = "pc-diagram-seed", ...
                    PickableParts = "none", HitTest = "off");
            end
            if drawn > 0
                xlabel(ax, obj.DiagramFree);
                cyc = any(cellfun(@(b) b.Type == "LC", obj.Branches( ...
                    cellfun(@(b) isscalar(b.Free) && b.Free == obj.DiagramFree, obj.Branches))));
                ylabel(ax, obj.yLabel(cyc));
                obj.padLimits();
            else
                ax.XLimMode = "auto";
                ax.YLimMode = "auto";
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
            for d = obj.Drawn
                x = [x; d.X(:); d.SX(:)]; %#ok<AGROW>
                y = [y; d.Y(:); d.Lo(:); d.SY(:)]; %#ok<AGROW>
            end
            x = x(isfinite(x));
            y = y(isfinite(y));
            if isempty(x) || isempty(y)
                return
            end
            ax.XLim = padRange(min(x), max(x), 0.04, 0.10);
            ax.YLim = padRange(min(y), max(y), 0.06, 0.14);
        end

        function drawBranch(obj, k)
            ax = obj.Ui.Axes;
            br = obj.Branches{k};
            color = obj.colorOf(k);
            x = br.Alpha(:, 1);
            [hi, lo] = obj.reduce(br, br.U);
            stable = br.Stable(:);
            if numel(stable) ~= numel(x)
                stable = false(size(x));
            end
            stabilityRuns(ax, x, hi, stable, color);
            if br.Type == "LC"
                stabilityRuns(ax, x, lo, stable, color);
            end
            sp = br.Specials;
            px = zeros(numel(sp), 1);
            py = px;
            for j = 1:numel(sp)
                px(j) = sp(j).P(br.FreeIndex);
                [h, ~] = obj.reduce(br, sp(j).U(:).');
                py(j) = h;
            end
            rx = max(x) - min(x);
            ry = max([hi; lo(~isnan(lo))]) - min([hi; lo(~isnan(lo))]);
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
                    Tag = "pc-diagram-label", PickableParts = "none", HitTest = "off");
            end
            entry = struct("Index", k, "X", x, "Y", hi, "Lo", lo, ...
                "SX", px, "SY", py, "SK", (1:numel(sp)).');
            obj.Drawn(end+1) = entry;
        end

        % ---- clicks ----

        function onAxesClick(obj, ev)
            if isprop(ev, "IntersectionPoint")
                p = ev.IntersectionPoint;
            else
                p = obj.Ui.Axes.CurrentPoint(1, :);
            end
            obj.clickDiagram(p(1), p(2));
        end

        function [sx, sy] = pixelScale(obj)
            % Pixels per data unit of the diagram axes (1 when the size is
            % not known yet, as in a window that is not shown).
            ax = obj.Ui.Axes;
            sx = 1;
            sy = 1;
            try
                pos = getpixelposition(ax);
                dx = diff(ax.XLim);
                dy = diff(ax.YLim);
                if pos(3) > 0 && pos(4) > 0 && dx > 0 && dy > 0
                    sx = pos(3) / dx;
                    sy = pos(4) / dy;
                end
            catch
            end
        end

        function hit = nearest(obj, x, y)
            % The special point within SpecialPixels of (x, y), else the
            % point of a curve within NearPixels, else empty.
            hit = [];
            [sx, sy] = obj.pixelScale();
            best = Inf;
            for d = obj.Drawn
                for j = 1:numel(d.SX)
                    dist = hypot((d.SX(j) - x) * sx, (d.SY(j) - y) * sy);
                    if dist <= obj.SpecialPixels && dist < best
                        best = dist;
                        sp = obj.Branches{d.Index}.Specials(d.SK(j));
                        % The index of the special point on the branch is
                        % the point nearest to it along the curve.
                        k = obj.pointOf(d, d.SX(j), d.SY(j), sx, sy);
                        hit = struct("Branch", d.Index, "Index", k, "Special", d.SK(j), "Label", sp.Label);
                        
                    end
                end
            end
            if ~isempty(hit)
                return
            end
            best = Inf;
            for d = obj.Drawn
                ys = {d.Y, d.Lo};
                for c = 1:2
                    v = ys{c};
                    if all(isnan(v))
                        continue
                    end
                    dist = hypot((d.X - x) * sx, (v - y) * sy);
                    [m, k] = min(dist);
                    if m <= obj.NearPixels && m < best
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

        function applyPick(obj, hit)
            % Move the plane to the picked point, make a labeled point the
            % seed, and say what happened.
            br = obj.Branches{hit.Branch};
            plane = obj.Studio.Plane;
            n = numel(obj.Model.Variables);
            if hit.Special > 0
                sp = br.Specials(hit.Special);
                value = sp.P(br.FreeIndex);
                u = sp.U(:);
                orbit = zeros(0, n);
                if br.Type == "LC"
                    orbit = reshape(u, n, []).';
                    u = orbit(1, :).';
                end
                seed = sp;
                obj.SeedAt = [value, obj.specialY(br, sp)];
            else
                k = hit.Index;
                value = br.Alpha(k);
                orbit = zeros(0, n);
                if br.Type == "LC"
                    [~, orbit] = br.cycle(k);
                    u = orbit(1, :).';
                    seed = phasecont.Point.empty;
                else
                    u = br.U(k, :).';
                    p = br.P;
                    p(br.FreeIndex) = value;
                    seed = phasecont.Point(U = u, P = p, Label = "EP", ...
                        Eigenvalues = br.Eigenvalues(k, :).', Model = obj.Model);
                end
                obj.SeedAt = double.empty(1, 0);
            end
            if ~isempty(plane) && isvalid(plane)
                plane.moveTo(br.Free, value, u, orbit);
            end
            msg = sprintf("%s = %.6g.", br.Free, value);
            if ~isempty(seed)
                obj.Seed = seed;
                obj.showSeed();
                if seed.Label == "H" && obj.Type ~= "LC"
                    obj.Type = "LC";
                    obj.Ui.Type.Value = 'LC';
                    obj.refreshControls();
                end
                if seed.Label == "H"
                    msg = msg + " H point: the seed of a cycle run (Type LC). Press Start.";
                else
                    msg = msg + " " + seed.Label + " point: the seed of the next run.";
                end
            end
            obj.drawAll();
            obj.Studio.show("Run");
            obj.setStatus(msg);
        end

        function y = specialY(obj, br, sp)
            [y, ~] = obj.reduce(br, sp.U(:).');
        end
    end
end

function h = stabilityRuns(ax, x, y, stable, color)
% Stable runs solid (Tag pc-diagram-stable), unstable runs dashed
% (pc-diagram-unstable); neighbouring runs share their boundary point and a
% single point is a marker. The lines take no clicks: the axes does.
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
change = find(diff(stable) ~= 0);
first = [1; change + 1];
last = [change; npts];
for r = 1:numel(first)
    rows = first(r):min(last(r) + 1, npts);
    if stable(first(r))
        style = "-";
        tag = "pc-diagram-stable";
    else
        style = "--";
        tag = "pc-diagram-unstable";
    end
    h(end+1, 1) = line(ax, x(rows), y(rows), Color = color, LineStyle = style, ...
        LineWidth = 1.5, Tag = tag, PickableParts = "none"); %#ok<AGROW>
    % Draw only the rows the axes can show (SPEC 8af-3); the Branch and the
    % data the clicks use stay complete.
    phasecont.internal.drawThin(h(end), x(rows), y(rows), rows(:));
end
end

function lim = padRange(lo, hi, below, above)
% [LO HI] widened by the fractions BELOW and ABOVE of the range; a flat range
% is widened by one unit (or 10 % of the value).
r = hi - lo;
if r <= 0
    r = max(abs(hi) * 0.1, 1);
end
lim = [lo - below * r, hi + above * r];
end
