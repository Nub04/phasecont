classdef PhasePlane < handle
    % An interactive phase plane of a model, in a uifigure.
    % The plane is a panel of phasecont.app.Studio. This command opens a
    % Studio window with only the plane live (docs/SPEC.md, section 8ao).
    %
    %   app = phasecont.app.PhasePlane(m)
    %   app = phasecont.app.PhasePlane("diagram.pcsession.json")
    %
    % M is a phasecont.Model: an ODE with at least two variables, or a map
    % (see the map views below). A session file is
    % loaded with phasecont.Session.load and its trajectories and
    % equilibria are drawn. A click in the plot starts a run from that
    % point (the other variables take the slice values): Click mode
    % "Integrate" integrates the model, "Equilibrium" runs Newton's method
    % from the point and marks the result, filled when every eigenvalue has
    % a negative real part (on a map, when every multiplier has modulus
    % below 1) and open otherwise. The check boxes draw a
    % normalized direction field on a 20-by-20 grid and the nullclines on a
    % 101-by-101 grid. The model must be autonomous for the field, the
    % nullclines and the equilibria.
    %
    % Settings that come from the model
    %   @ xp, yp      the variables on the two axes (default: the first two)
    %   @ xlo, xhi    the x range, when both are set and xlo < xhi
    %   @ ylo, yhi    the y range, same rule. The ranges belong to the pair
    %                 the model names (the first two variables when it
    %                 names none); any other pair starts at
    %                 Init +/- max(1, |Init|)
    %   @ total       the integration length T, or on a map the number of
    %                 iterates N. Without it the field is empty and a click
    %                 asks for a value instead of running.
    %   @ meth, dt, bound
    %                 not used. The app integrates with the Dormand-Prince
    %                 5(4) pair, or iterates a map one step at a time, and a
    %                 note says so. On a map the note names dt, bound,
    %                 bounds and any meth that does not start with d.
    % The view range only changes the display. Each integration uses
    % Hmax = T/500 so the drawn lines stay smooth.
    %
    % A model that uses t integrates with t running from 0 to T (Forward),
    % 0 to -T (Backward) or both. Changing a parameter removes the
    % trajectories and equilibria, because they belong to the old values,
    % and redraws the field and the nullclines. Branches loaded from a
    % session go to the diagram of the Run panel (Items holds the runs of
    % the plane only), and saveSession writes them again with the runs.
    %
    % A map (x(t+1)=... or @ meth=discrete) opens one of two views (SPEC 8z).
    %   Map view, two or more variables. The T field is labeled N, the
    %   number of iterates, a whole number from 1 to 1e6. A click iterates
    %   forward N steps and draws the iterates as dots; Direction stays
    %   "Forward" and there is no direction field. A fixed point is filled
    %   when every multiplier has modulus below 1 and open otherwise. The
    %   nullcline of a variable is the curve where the map leaves that
    %   variable unchanged, F_i(x) = x_i. A map that uses t iterates with
    %   t = n from n = 0 and has no nullclines or fixed points.
    %   Cobweb view, one variable. The axes show x against its next value,
    %   with the graph of F and the diagonal behind the runs. A click
    %   starts at its x value and draws the staircase of the iterates. The
    %   map must not use t, and there is no field or nullcline.
    %
    % Find equilibria (check box, on by default for an autonomous ODE or a map
    % with two or more variables). The app runs phasecont.equilibria from a
    % 25-by-25 grid of starts over the window, with the other variables at
    % the slice values, keeps the points inside the window and marks each
    % with its type: filled when stable, open otherwise, with a text label
    % (no background box, above the runs) and a row in the list of the left
    % panel. The list also gives the variables that are not plotted, and it
    % is hidden when the search does not apply. It runs again after a change
    % of parameter, slice, window or axes, never after a click. A failure
    % goes to the status line. It is off for a model that uses t and in the
    % cobweb view. Click mode "Equilibrium" is separate and unchanged.
    %
    % 3D view (phase-plane app paragraph of SPEC, "3D view"). For an ODE with three or more variables, the z axis
    % list ("(none)" by default, or any variable not on the x or y axis) and
    % the fields "z from" and "z to" switch the axes to view(3) with rotation
    % (drag, or the axes toolbar). Runs are 3D lines with a start marker,
    % equilibria sit at their 3D positions, the direction field is a
    % 7-by-7-by-7 grid of normalized arrows whose heads are built in the
    % metric where each axis is scaled by its range, and the automatic
    % search starts Newton's method from a 9-by-9-by-9 grid over the box.
    % The nullclines are off. A click (a press and a release that stay put,
    % a drag rotates) starts where the line of sight meets the plane in
    % which the z variable equals its slice value, when that point is in the
    % box. Outside the box it starts at the point of the line inside the
    % box nearest that plane, and a line that misses the box starts
    % nothing and says so in the status line. clickAt(x, y) starts on the
    % plane z = slice and clickAt3(x, y, z) at a full point. A mouse zoom
    % of the 3D axes becomes the window and the z range once the limits
    % have been still for 0.4 s, and the field and the search run again.
    % "(none)" brings back the 2D view. A map has no 3D view. The z choice
    % is not saved in a session, and @ zp only adds a note that names the
    % variable (the reader refuses @ zlo and @ zhi, so the z range is set in
    % the app). The ranges of x and y are one row each: "x from" and "to".
    %
    % Graphics tags: pc-trajectory, pc-start, pc-equilibrium-stable,
    % pc-equilibrium-unstable, pc-equilibrium-unknown, pc-eigenvector
    % (the eigenvectors of a 2D saddle, unit direction in UserData), pc-field,
    % pc-nullcline (one line per variable, with the variable name in
    % UserData; its vertices are refined on the true right-hand side, and
    % a pole or a jump draws no line), and in the cobweb view pc-cobweb,
    % pc-cobweb-graph and pc-cobweb-diagonal.
    % The automatic search uses pc-auto-equilibrium, pc-auto-label and the
    % table pc-auto-table; the ring of the picked point is pc-selected-point.
    % moveTo draws pc-moved-state (a diamond) and pc-moved-cycle.
    %
    % Methods
    %   clickAt, clickAt3, clickRay, addTrajectory, findEquilibrium, setParameter, setSlice,
    %   setAxes, setWindow, setZAxis, setZWindow, setT, setDirection, setClickMode, showField,
    %   showNullclines, showEquilibria, selectPoint, moveTo, clear, saveSession, openSession, popOut, delete
    %
    % Properties (read only)
    %   Model, Items, Params, Slice, XIndex, YIndex, Window, T, Direction,
    %   ClickMode, Notes, Status, Figure, Axes, EquilibriaOn, AutoEquilibria, ZIndex, ZWindow,
    %   SearchCount, SelectedIndex, SelectedPoint

    properties (SetAccess = private)
        Model phasecont.Model {mustBeScalarOrEmpty} = phasecont.Model.empty
        % Trajectory, Point objects the app holds (the Branch objects of a loaded session go to the diagram), in the order
        % they were added or loaded.
        Items (1,:) cell = cell(1, 0)
        Params (:,1) double = zeros(0, 1)
        % One value per variable. The entries of the two plotted variables
        % are not used; the others hold the slice.
        Slice (:,1) double = zeros(0, 1)
        XIndex (1,1) double = 1
        YIndex (1,1) double = 2
        % [xlo xhi ylo yhi] of the view
        Window (1,4) double = [-1 1 -1 1]
        % Integration length, or empty when it is not known
        T double {mustBeScalarOrEmpty} = []
        Direction (1,1) string = "Forward"
        ClickMode (1,1) string = "Integrate"
        Notes (:,1) string = strings(0, 1)
        Status (1,1) string = ""
        Axes = []
        % The equilibria (fixed points of a map) the app found by itself in the
        % window, the check box "Find equilibria" (SPEC 8ai-2), and the number
        % of searches it has run.
        AutoEquilibria (1,:) phasecont.Point = phasecont.Point.empty
        EquilibriaOn (1,1) logical = false
        SearchCount (1,1) double = 0
        % The row of the Points list that the user picked (0 for none). It is
        % the start of the next run, and a ring in the axes shows it.
        SelectedIndex (1,1) double = 0
        % The variable on the z axis of the 3D view, or 0 for the 2D view,
        % and the range [zlo zhi] of that axis (phase-plane app paragraph of SPEC, "3D view").
        ZIndex (1,1) double = 0
        ZWindow (1,2) double = [-1 1]
    end

    properties (Dependent, SetAccess = private)
        % The uifigure of the Studio window that holds the plane.
        Figure
        % The picked equilibrium (a phasecont.Point), or empty.
        SelectedPoint
    end

    properties (Access = private)
        Ui (1,1) struct = struct()
        % The Studio window that holds the plane, and whether the plane made
        % it (the command phasecont.app.PhasePlane does).
        Studio = []
        OwnsStudio (1,1) logical = false
        OwnsModel (1,1) logical = false
        % The pair of variables that @ xp, @ yp and the @ xlo.. range name.
        OptionPair (1,2) double = [1 2]
        FieldOn (1,1) logical = false
        NullclinesOn (1,1) logical = false
        % "ode", "map" or "cobweb", from the model (SPEC 8z).
        View (1,1) string = "ode"
        % True while the axes are set up for the 3D view.
        Shown3D (1,1) logical = false
        % The axes CurrentPoint and the figure point of the last button
        % press in the 3D view; a click is a press and a release that
        % stay put, and a drag rotates.
        Press struct = struct("Ray", zeros(2, 3), "Pixel", [0 0])
        % The listeners on the axes limits and the timer that waits for a
        % mouse zoom to settle (3D view).
        LimListeners = event.listener.empty
        LimTimer = []
        % The state that moveTo marked, as struct(U, Orbit), or empty.
        Moved = []
    end

    properties (Constant, Access = private)
        FieldGrid = 20
        FieldGrid3 = 7
        AutoGrid = 25
        AutoGrid3 = 9
        NoZ = "(none)"
        ThreeDNote = "3D view: the nullclines are off. Drag to rotate; a click starts a run on the plane z = its slice value."
        NullclineGrid = 101
        HmaxDivisor = 500
        CobwebSamples = 401
        MaxIterates = 1e6
        % Pixel height of the status area: room for the longest click status
        % (an equilibrium of a 3-variable model with its Jacobian) at 330 px.
        StatusHeight = 130
        % Seconds the 3D axes limits must stay still before the field and the
        % search run again after a mouse zoom.
        LimitDelay = 0.4
    end

    methods
        function f = get.Figure(app)
            if isempty(app.Studio) || ~isvalid(app.Studio)
                f = [];
            else
                f = app.Studio.Figure;
            end
        end

        function p = get.SelectedPoint(app)
            if app.SelectedIndex >= 1 && app.SelectedIndex <= numel(app.AutoEquilibria)
                p = app.AutoEquilibria(app.SelectedIndex);
            else
                p = phasecont.Point.empty;
            end
        end

        function selectPoint(app, k)
            % SELECTPOINT(APP, K) picks row K of the Points list: a ring
            % marks the point in the plane and SelectedPoint is the start of
            % the next run. K = 0 clears the pick. A K beyond the list is the
            % error phasecont:app:badPoint. A new search clears the pick.
            arguments
                app (1,1) phasecont.app.PhasePlane
                k (1,1) {mustBeInteger, mustBeNonnegative}
            end
            if k > numel(app.AutoEquilibria)
                error("phasecont:app:badPoint", ...
                    "The list has %d points, so point %d does not exist.", ...
                    numel(app.AutoEquilibria), k);
            end
            app.SelectedIndex = k;
            app.drawSelection();
            if k > 0
                pt = app.AutoEquilibria(k);
                app.setStatus(sprintf("Point %d of %d: %s at %s.", k, ...
                    numel(app.AutoEquilibria), app.autoTypeOf(pt), ...
                    app.pointText(pt)));
                if ~isempty(app.Studio) && isvalid(app.Studio)
                    app.Studio.planePicked();
                end
            end
        end

        function moveTo(app, name, value, u, orbit)
            % MOVETO(APP, NAME, VALUE, U) sets parameter NAME to VALUE, the
            % slice to the state U (one value per variable) and marks U in
            % the plane with a diamond. The trajectories and equilibria
            % computed with the old parameters are removed, as for
            % setParameter, and the search for equilibria runs once. The
            % bifurcation diagram of Studio calls this when a point of a
            % branch is clicked. MOVETO(APP, NAME, VALUE, U, ORBIT) also
            % draws ORBIT, a k-by-n matrix of states, as a line (the cycle
            % of a clicked point of a branch of cycles; Tag pc-moved-cycle).
            % NAME and VALUE can be vectors of the same length, for a point
            % of a curve with two free parameters. The diamond has the Tag
            % pc-moved-state. An unknown NAME is phasecont:app:unknownParameter
            % and a U of the wrong length phasecont:app:badState.
            arguments
                app (1,1) phasecont.app.PhasePlane
                name (1,:) string
                value (1,:) {mustBeReal, mustBeFinite}
                u (:,1) double {mustBeReal}
                orbit (:,:) double = zeros(0, 0)
            end
            plainNumbers(value);
            if numel(name) ~= numel(value) || isempty(name)
                error("phasecont:app:badValue", ...
                    "NAME and VALUE need the same number of entries.");
            end
            idx = zeros(1, numel(name));
            for k = 1:numel(name)
                j = find(app.Model.Parameters == name(k), 1);
                if isempty(j)
                    error("phasecont:app:unknownParameter", ...
                        "The model has no parameter named ""%s"".", name(k));
                end
                idx(k) = j;
            end
            n = numel(app.Model.Variables);
            if numel(u) ~= n || (~isempty(orbit) && size(orbit, 2) ~= n)
                error("phasecont:app:badState", ...
                    "The state needs %d values, one per variable.", n);
            end
            app.requireStudioIdle();
            app.Params(idx) = double(value(:));
            app.Slice = u;
            removed = app.dropRuns();
            app.Moved = struct("U", u, "Orbit", orbit);
            app.refreshControls();
            app.redraw();
            msg = strjoin(compose("%s = %.6g", name(:), double(value(:))), ", ") ...
                + sprintf(", state %s.", app.stateText(u));
            if removed > 0
                msg = msg + sprintf(" Removed %d trajectories and equilibria computed with the old values.", removed);
            end
            msg = msg + app.tellPanels("params");
            app.setStatus(msg);
            app.updateEquilibria(false);
        end

        function app = PhasePlane(source, options)
            % APP = PhasePlane(M) or PhasePlane(FILE) opens a
            % phasecont.app.Studio with the plane live on the model. Visible
            % = "off" builds the window without showing it. Studio is for the
            % Studio itself, which builds the plane into its own window.
            arguments
                source
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
                options.Studio = []
            end
            items = cell(1, 0);
            if isa(source, "phasecont.Model") && isscalar(source)
                m = source;
                owns = false;
            elseif (isstring(source) || ischar(source)) && isscalar(string(source))
                S = phasecont.Session.load(string(source));
                m = S.Model;
                items = S.Items;
                owns = true;
            else
                error("phasecont:app:badSource", ...
                    "PhasePlane takes a phasecont.Model or the name of a session file.");
            end
            try
                view = viewFor(m);
            catch err
                if owns
                    delete(m);
                end
                rethrow(err);
            end
            app.Model = m;
            app.OwnsModel = owns;
            app.Items = items;
            app.View = view;
            try
                app.resetToModel();
                if isempty(options.Studio)
                    st = phasecont.app.Studio(Visible = options.Visible, Live = string.empty(1, 0));
                    app.OwnsStudio = true;
                else
                    st = options.Studio;
                end
                app.Studio = st;
                st.setModel(m);
                app.buildUi();
                st.attachRunner();
                app.handBranches();
            catch err
                app.dropStudio();
                rethrow(err);
            end
            app.refreshControls();
            app.redraw();
            if ~isempty(items)
                app.setStatus(app.describeLoaded());
            else
                app.setStatus("Click in the plot to start a run.");
            end
            app.updateEquilibria(false);
        end

        function tr = clickAt(app, x, y)
            % TR = CLICKAT(APP, X, Y) does what a click at (X, Y) does:
            % integrates in Click mode "Integrate" and returns the
            % Trajectory objects, or finds an equilibrium in mode
            % "Equilibrium" and returns the Point.
            if app.ClickMode == "Equilibrium"
                tr = app.findEquilibrium(x, y);
            else
                tr = app.addTrajectory(x, y);
            end
        end

        function tr = clickAt3(app, x, y, z)
            % TR = CLICKAT3(APP, X, Y, Z) does what a click does in the 3D
            % view, at the full point (X, Y, Z) of the three plotted
            % variables: integrates in Click mode "Integrate" and returns
            % the Trajectory objects, or finds an equilibrium in mode
            % "Equilibrium" and returns the Point. The other variables take
            % the slice values. The error phasecont:app:threeD means the
            % app shows the 2D view.
            arguments
                app (1,1) phasecont.app.PhasePlane
                x (1,1) {mustBeReal, mustBeFinite}
                y (1,1) {mustBeReal, mustBeFinite}
                z (1,1) {mustBeReal, mustBeFinite}
            end
            plainNumbers(x, y, z);
            if app.ZIndex == 0
                error("phasecont:app:threeD", ...
                    "clickAt3 needs the 3D view. Choose a variable in the z axis list first.");
            end
            x0 = app.startState(double(x), double(y), double(z));
            if app.ClickMode == "Equilibrium"
                tr = app.solveEquilibriumFrom(x0);
            else
                tr = app.integrateFrom(x0);
            end
        end

        function tr = clickRay(app, cp)
            % TR = CLICKRAY(APP, CP) does what a click in the 3D view does
            % when the axes' CurrentPoint is CP, a 2-by-3 array holding two
            % points of the line of sight (as Axes.CurrentPoint does).
            % The run starts where that line meets the plane in which the
            % z variable equals its slice value, when that point is inside
            % the box (the x and y window and the z range). When it is
            % outside, the run starts at the point of the line inside the
            % box that is nearest that plane (the line clipped to the
            % box). A line that misses the box starts nothing: TR is empty
            % and the status line says so. The error
            % phasecont:app:parallelRay means the line runs parallel to
            % the plane.
            arguments
                app (1,1) phasecont.app.PhasePlane
                cp (2,3) {mustBeReal, mustBeFinite}
            end
            if app.ZIndex == 0
                error("phasecont:app:threeD", ...
                    "clickRay needs the 3D view. Choose a variable in the z axis list first.");
            end
            cp = double(cp);
            z0 = app.Slice(app.ZIndex);
            d = cp(2, :) - cp(1, :);
            if abs(d(3)) <= 1e-12 * max(1, max(abs(cp(:, 3))))
                error("phasecont:app:parallelRay", ...
                    "The line of sight runs parallel to the plane %s = %.6g. Rotate the view and click again.", ...
                    app.Model.Variables(app.ZIndex), z0);
            end
            lo = [app.Window([1 3]) app.ZWindow(1)];
            hi = [app.Window([2 4]) app.ZWindow(2)];
            % The part of the line P(t) = cp(1,:) + t d inside the box.
            t0 = -Inf;
            t1 = Inf;
            for k = 1:3
                if d(k) == 0
                    if cp(1, k) < lo(k) || cp(1, k) > hi(k)
                        t0 = Inf;
                    end
                else
                    ta = (lo(k) - cp(1, k)) / d(k);
                    tb = (hi(k) - cp(1, k)) / d(k);
                    t0 = max(t0, min(ta, tb));
                    t1 = min(t1, max(ta, tb));
                end
            end
            if ~(t0 <= t1)
                tr = [];
                app.setStatus(sprintf("The line of sight misses the box (x %.4g to %.4g, y %.4g to %.4g, " ...
                    + "%s %.4g to %.4g). Nothing was started. Rotate the view or widen the ranges.", ...
                    lo(1), hi(1), lo(2), hi(2), app.Model.Variables(app.ZIndex), lo(3), hi(3)));
                return
            end
            t = (z0 - cp(1, 3)) / d(3);
            clipped = t < t0 || t > t1;
            t = min(max(t, t0), t1);
            p = cp(1, :) + t * d;
            if ~clipped
                p(3) = z0;
            end
            % Rounding must not put the start outside the box.
            p = min(max(p, lo), hi);
            tr = app.clickAt3(p(1), p(2), p(3));
            if clipped
                app.setStatus(app.Status + " The line of sight meets the plane " ...
                    + app.Model.Variables(app.ZIndex) + " = " + compose("%.6g", z0) ...
                    + " outside the box, so the start is the point of the line inside the box nearest that plane.");
            end
        end

        function tr = addTrajectory(app, x, y)
            % TR = ADDTRAJECTORY(APP, X, Y) integrates from the point
            % (X, Y) in the plane, with the other variables at the slice
            % values, in the chosen direction, and draws the path. TR is a
            % 1-by-k array of Trajectory objects, k = 2 for "Both". The
            % error phasecont:app:missingTime means T is not set.
            arguments
                app (1,1) phasecont.app.PhasePlane
                x (1,1) {mustBeReal, mustBeFinite}
                y (1,1) {mustBeReal, mustBeFinite}
            end
            plainNumbers(x, y);
            x = double(x);
            y = double(y);
            if app.View ~= "ode"
                tr = app.iterateFrom(x, y);
                return
            end
            tr = app.integrateFrom(app.startState(x, y));
        end

        function pt = findEquilibrium(app, x, y)
            % PT = FINDEQUILIBRIUM(APP, X, Y) runs Newton's method from the
            % point (X, Y), with the other variables at the slice values,
            % and marks the equilibrium. The marker is filled when every
            % eigenvalue has a negative real part (on a map, when every
            % multiplier has modulus below 1) and open otherwise. A
            % failure to converge raises the engine error.
            arguments
                app (1,1) phasecont.app.PhasePlane
                x (1,1) {mustBeReal, mustBeFinite}
                y (1,1) {mustBeReal, mustBeFinite}
            end
            plainNumbers(x, y);
            x = double(x);
            y = double(y);
            if app.View ~= "ode"
                pt = app.fixedPointFrom(x, y);
                return
            end
            pt = app.solveEquilibriumFrom(app.startState(x, y));
        end

        function setParameter(app, name, value)
            % SETPARAMETER(APP, NAME, VALUE) sets a parameter, removes the
            % trajectories and equilibria and redraws the field and the
            % nullclines.
            arguments
                app (1,1) phasecont.app.PhasePlane
                name (1,1) string
                value (1,1) {mustBeReal, mustBeFinite}
            end
            plainNumbers(value);
            value = double(value);
            idx = find(app.Model.Parameters == name, 1);
            if isempty(idx)
                error("phasecont:app:unknownParameter", ...
                    "The model has no parameter named ""%s"".", name);
            end
            app.requireStudioIdle();
            app.Params(idx) = value;
            app.Moved = [];
            removed = app.dropRuns();
            app.refreshControls();
            app.redraw();
            msg = sprintf("%s = %.6g.", name, value);
            if removed > 0
                msg = msg + sprintf(" Removed %d trajectories and equilibria computed with the old values.", removed);
            end
            msg = msg + app.tellPanels("params");
            app.setStatus(msg);
            app.updateEquilibria(false);
        end

        function setSlice(app, name, value)
            % SETSLICE(APP, NAME, VALUE) sets the value that variable NAME
            % takes in new runs and in the field and nullclines.
            arguments
                app (1,1) phasecont.app.PhasePlane
                name (1,1) string
                value (1,1) {mustBeReal, mustBeFinite}
            end
            plainNumbers(value);
            value = double(value);
            idx = app.variableIndex(name);
            app.Slice(idx) = value;
            app.Moved = [];
            app.refreshControls();
            app.redrawBackground();
            app.tellPanels("slice");
            app.setStatus(sprintf("Slice value %s = %.6g.", name, value));
            app.updateEquilibria(false);
        end

        function setAxes(app, xname, yname)
            % SETAXES(APP, XNAME, YNAME) plots variable XNAME against YNAME
            % and resets the view to the default range of that pair.
            arguments
                app (1,1) phasecont.app.PhasePlane
                xname (1,1) string
                yname (1,1) string
            end
            ix = app.variableIndex(xname);
            iy = app.variableIndex(yname);
            if ix == iy
                error("phasecont:app:sameAxes", ...
                    "The two axes need different variables.");
            end
            app.XIndex = ix;
            app.YIndex = iy;
            app.Window = app.defaultWindow(ix, iy);
            msg = sprintf("Plotting %s against %s.", yname, xname);
            if app.ZIndex == ix || app.ZIndex == iy
                % The z variable is now on a plotted axis.
                app.ZIndex = 0;
                app.updateThreeDNote();
                msg = msg + " The z axis is off, since that variable is on a plotted axis.";
            end
            app.refreshControls();
            app.redraw();
            msg = msg + app.tellPanels("view");
            app.setStatus(msg);
            app.updateEquilibria(false);
        end

        function setWindow(app, window)
            % SETWINDOW(APP, [XLO XHI YLO YHI]) sets the view. It changes
            % the display only.
            arguments
                app (1,1) phasecont.app.PhasePlane
                window (1,4) {mustBeReal, mustBeFinite}
            end
            plainNumbers(window);
            window = double(window);
            if window(1) >= window(2) || window(3) >= window(4)
                error("phasecont:app:badWindow", ...
                    "The view needs xlo < xhi and ylo < yhi.");
            end
            app.Window = window;
            app.refreshControls();
            app.redrawBackground();
            % The eigenvector lines are sized by the window.
            delete(findobj(app.Axes, "Tag", "pc-eigenvector"));
            for k = 1:numel(app.Items)
                if isa(app.Items{k}, "phasecont.Point")
                    app.drawEigenvectors(app.Items{k});
                end
            end
            app.updateEquilibria(false);
        end

        function setZAxis(app, name)
            % SETZAXIS(APP, NAME) shows the 3D view with the variable NAME
            % on the z axis, or the 2D view for NAME = "(none)". The
            % variable must differ from the two plotted ones, and the 3D
            % view needs an ODE with three or more variables. In the 3D
            % view the axes show view(3) with rotation, runs are 3D lines,
            % the direction field is a 7-by-7-by-7 grid, the automatic
            % equilibrium search uses a 9-by-9-by-9 grid of starts over the
            % box, and the nullclines are off. The range of the z axis is
            % Init +/- max(1, |Init|) of that variable until setZWindow
            % sets it. The z choice is not saved in a session.
            arguments
                app (1,1) phasecont.app.PhasePlane
                name (1,1) string
            end
            if name == app.NoZ
                if app.ZIndex == 0
                    return
                end
                app.ZIndex = 0;
                app.afterZChange("Back to the 2D view.");
                return
            end
            app.requireThreeDPossible();
            idx = app.variableIndex(name);
            if idx == app.XIndex || idx == app.YIndex
                error("phasecont:app:sameAxes", ...
                    "The z axis needs a variable that is not on the x or y axis.");
            end
            if idx ~= app.ZIndex
                app.ZWindow = app.defaultZWindow(idx);
            end
            app.ZIndex = idx;
            app.afterZChange(sprintf("3D view with %s on the z axis.", name));
        end

        function setZWindow(app, range)
            % SETZWINDOW(APP, [ZLO ZHI]) sets the range of the z axis of
            % the 3D view. It changes the display only, and the automatic
            % search looks in the box it makes.
            arguments
                app (1,1) phasecont.app.PhasePlane
                range (1,2) {mustBeReal, mustBeFinite}
            end
            plainNumbers(range);
            range = double(range);
            if range(1) >= range(2)
                error("phasecont:app:badWindow", "The view needs zlo < zhi.");
            end
            if app.ZIndex == 0
                error("phasecont:app:threeD", ...
                    "There is no z range in the 2D view. Choose a variable in the z axis list first.");
            end
            app.ZWindow = range;
            app.refreshControls();
            app.redrawBackground();
            app.updateEquilibria(false);
        end

        function setT(app, value)
            % SETT(APP, T) sets the integration length, a positive number.
            % On a map it sets N, the number of iterates, a whole number
            % from 1 to 1e6. SETT(APP, []) clears it.
            if app.View ~= "ode"
                if ~isempty(value) && ~isIterateCount(value, app.MaxIterates)
                    error("phasecont:app:badValue", ...
                        "N must be a whole number from 1 to 1000000, or empty.");
                end
            elseif ~isempty(value) && ~(isnumeric(value) && isreal(value) ...
                    && isscalar(value) && isfinite(value) && value > 0)
                error("phasecont:app:badValue", ...
                    "T must be a positive finite number, or empty.");
            end
            app.T = double(value);
            app.refreshControls();
        end

        function setDirection(app, direction)
            % SETDIRECTION(APP, "Forward" | "Backward" | "Both")
            arguments
                app (1,1) phasecont.app.PhasePlane
                direction (1,1) string {mustBeMember(direction, ["Forward" "Backward" "Both"])}
            end
            if app.View ~= "ode" && direction ~= "Forward"
                error("phasecont:app:mapModel", "A map is iterated forward only.");
            end
            app.Direction = direction;
            app.refreshControls();
        end

        function setClickMode(app, mode)
            % SETCLICKMODE(APP, "Integrate" | "Equilibrium")
            arguments
                app (1,1) phasecont.app.PhasePlane
                mode (1,1) string {mustBeMember(mode, ["Integrate" "Equilibrium"])}
            end
            app.ClickMode = mode;
            app.refreshControls();
        end

        function showField(app, on)
            % SHOWFIELD(APP, TF) draws or removes the direction field.
            arguments
                app (1,1) phasecont.app.PhasePlane
                on (1,1) logical
            end
            if on && app.View == "map"
                error("phasecont:app:mapModel", "A map has no direction field.");
            elseif on && app.View == "cobweb"
                error("phasecont:app:mapModel", cobwebOnlyText());
            end
            app.requireAutonomous(on, "direction field");
            app.FieldOn = on;
            app.refreshControls();
            app.redrawBackground();
        end

        function showNullclines(app, on)
            % SHOWNULLCLINES(APP, TF) draws or removes the nullclines.
            % The zero level of each plotted right-hand side is found on a
            % 101-by-101 grid, and every vertex is then moved to the root of
            % the true right-hand side on its grid edge by bisection. A sign
            % change through a pole or a jump is not a root and draws no
            % line. A zero set that never changes sign (a double root) and a
            % closed curve inside one cell are not found.
            arguments
                app (1,1) phasecont.app.PhasePlane
                on (1,1) logical
            end
            if on && app.View == "cobweb"
                error("phasecont:app:mapModel", cobwebOnlyText());
            end
            if on && app.ZIndex > 0
                error("phasecont:app:threeD", ...
                    "The 3D view has no nullclines. Choose (none) in the z axis list for them.");
            end
            app.requireAutonomous(on, "nullclines");
            app.NullclinesOn = on;
            app.refreshControls();
            app.redrawBackground();
        end

        function showEquilibria(app, on)
            % SHOWEQUILIBRIA(APP, TF) turns the automatic search on or off.
            % On, the app runs phasecont.equilibria from a 25-by-25 grid of
            % starts over the window (the other variables at the slice
            % values), merges the results by its MergeTol rule, keeps the
            % points inside the window and marks each with its type
            % (AutoEquilibria, Tags pc-auto-equilibrium and pc-auto-label).
            % On a map the points are fixed points. The search runs again
            % after a change of parameter, slice, window or axes, never
            % after a click. The model must be autonomous, and the cobweb
            % view has no search.
            arguments
                app (1,1) phasecont.app.PhasePlane
                on (1,1) logical
            end
            if on && app.View == "cobweb"
                error("phasecont:app:mapModel", ...
                    "The cobweb view finds no equilibria by itself. The fixed points lie where the graph crosses the diagonal.");
            end
            app.requireAutonomous(on, "equilibrium search");
            app.EquilibriaOn = on;
            app.refreshControls();
            app.updateEquilibria(on);
        end

        function clear(app)
            % CLEAR(APP) removes every item the app holds.
            count = numel(app.Items);
            app.Items = cell(1, 0);
            app.redrawItems();
            note = app.tellPanels("clear");
            app.setStatus(sprintf("Cleared %d items.", count) + note);
        end

        function saveSession(app, file)
            % SAVESESSION(APP, FILE) saves the model and every item the
            % app holds as a session file.
            arguments
                app (1,1) phasecont.app.PhasePlane
                file (1,1) string
            end
            items = [app.Items, app.diagramBranches()];
            s = phasecont.Session(app.Model, items);
            save(s, file);
            app.setStatus(sprintf("Saved %d items to %s.", numel(items), file));
        end

        function openSession(app, file)
            % OPENSESSION(APP, FILE) replaces the model and the items with
            % those of a session file. Nothing runs; the stored rows are
            % drawn.
            arguments
                app (1,1) phasecont.app.PhasePlane
                file (1,1) string
            end
            if ~isempty(app.Studio) && isvalid(app.Studio)
                app.Studio.requireIdle();
            end
            S = phasecont.Session.load(file);
            try
                view = viewFor(S.Model);
            catch err
                delete(S.Model);
                rethrow(err);
            end
            old = app.Model;
            ownedOld = app.OwnsModel;
            app.Model = S.Model;
            app.OwnsModel = true;
            app.Items = S.Items;
            app.View = view;
            if ownedOld
                delete(old);
            end
            app.Studio.setModel(app.Model);
            app.resetToModel();
            app.refreshControls();
            app.redraw();
            % The Run panel and the diagram belong to the new model, with the
            % branches of the file.
            app.Studio.attachRunner();
            app.handBranches();
            app.setStatus(app.describeLoaded() + app.Studio.takeDropNote());
            app.updateEquilibria(false);
        end

        function fig = popOut(app)
            % FIG = POPOUT(APP) copies the plot of the plane into a figure of
            % its own and returns it. The copy is a snapshot: later clicks
            % and edits do not change it. It is a plain figure with plain
            % axes, so a 3D view rotates faster there than in the window.
            arguments
                app (1,1) phasecont.app.PhasePlane
            end
            src = app.Axes;
            fig = figure(Name = "PhaseCont phase plane (copy)", Tag = "pc-pop-out-figure", ...
                Visible = app.Figure.Visible);
            if isprop(fig, "Theme") && isprop(app.Figure, "Theme")
                fig.Theme = app.Figure.Theme.BaseColorStyle;
            end
            app.Studio.adoptFigure(fig);
            ax = axes(fig, Box = "on");
            hold(ax, "on");
            kids = src.Children;
            % The first child is drawn last, and a new child goes to the front.
            for k = numel(kids):-1:1
                copyobj(kids(k), ax);
            end
            ax.SortMethod = src.SortMethod;
            ax.XLim = src.XLim;
            ax.YLim = src.YLim;
            if app.ZIndex > 0
                view(ax, 3);
                ax.ZLim = src.ZLim;
                ax.PlotBoxAspectRatio = src.PlotBoxAspectRatio;
                ax.View = src.View;
                zlabel(ax, src.ZLabel.String);
            end
            xlabel(ax, src.XLabel.String);
            ylabel(ax, src.YLabel.String);
            title(ax, src.Title.String);
            grid(ax, "on");
            hold(ax, "off");
        end

        function refreshTheme(app)
            % Redraw with the colors of the theme that the figure shows. The
            % Studio window calls this when its theme changes.
            app.onTheme();
        end

        function delete(app)
            % Close the window and free a model that the app loaded itself.
            app.stopLimWatch();
            app.dropStudio();
            if app.OwnsModel && ~isempty(app.Model) && isvalid(app.Model)
                delete(app.Model);
            end
        end
    end

    methods (Access = private)
        function resetToModel(app)
            % Take the state of the app from the model: parameters, slice,
            % axes, view, T and the notes.
            m = app.Model;
            n = numel(m.Variables);
            notes = strings(0, 1);
            o = m.Options;
            app.Params = m.ParameterValues;
            init = m.Init;
            if numel(init) ~= n
                init = zeros(n, 1);
            end
            app.Slice = init;
            app.Moved = [];

            ix = 1;
            iy = 2;
            if app.View == "cobweb"
                % Both axes show the one variable (SPEC 8z).
                iy = 1;
            elseif isfield(o, "xp") || isfield(o, "yp")
                [ix, iy, notes] = app.axesFromOptions(o, notes);
            end
            app.XIndex = ix;
            app.YIndex = iy;
            app.OptionPair = [ix iy];
            [app.Window, notes] = app.windowFor(ix, iy, notes);

            app.T = [];
            if isfield(o, "total")
                v = str2double(o.total);
                if app.View ~= "ode"
                    if isIterateCount(v, app.MaxIterates)
                        app.T = v;
                    else
                        notes(end+1, 1) = "@ total = " + o.total ...
                            + " is not a whole number from 1 to 1000000; enter N.";
                    end
                elseif isfinite(v) && v > 0
                    app.T = v;
                else
                    notes(end+1, 1) = "@ total = " + o.total + " is not a positive number; enter T.";
                end
            end
            fields = string(fieldnames(o)).';
            if app.View == "ode"
                ignored = intersect(["meth" "dt" "bound" "bounds"], fields);
                if ~isempty(ignored)
                    notes(end+1, 1) = "The model sets @ " + strjoin(ignored, ", ") ...
                        + ". The app integrates with Dormand-Prince 5(4) and ignores them.";
                end
                if ~m.Autonomous
                    notes(end+1, 1) = "The model uses t. Runs start at t = 0. " ...
                        + "The field, the nullclines and the equilibria need an autonomous model.";
                end
            else
                % A meth that starts with d is what makes x'=... a map.
                ignored = intersect(["bound" "bounds" "dt"], fields);
                if isfield(o, "meth") && ~startsWith(string(o.meth), ["d" "D"])
                    ignored = sort([ignored "meth"]);
                end
                if ~isempty(ignored)
                    notes(end+1, 1) = "The model sets @ " + strjoin(ignored, ", ") ...
                        + ". The app iterates the map one step at a time and ignores them.";
                end
                app.Direction = "Forward";
                if app.View == "cobweb"
                    notes(end+1, 1) = "In the cobweb view a click starts at its x value. " ...
                        + "The fixed points lie where the graph crosses the diagonal.";
                elseif m.Autonomous
                    notes(end+1, 1) = "On a map, the nullcline of a variable is the curve " ...
                        + "where the map leaves that variable unchanged.";
                else
                    notes(end+1, 1) = "The model uses t. Iterates start at n = 0 with t = n. " ...
                        + "The nullclines and the fixed points need an autonomous model.";
                end
            end
            % The 2D view is the start. @ zp names the variable of the z axis
            % of XPP's 3D view; the app takes it from the list instead.
            app.ZIndex = 0;
            if app.View == "ode" && isfield(o, "zp") && n >= 3
                hz = find(strcmpi(m.Variables, o.zp), 1);
                if isempty(hz)
                    notes(end+1, 1) = "@ zp = " + o.zp + " is not a variable.";
                elseif hz ~= ix && hz ~= iy
                    notes(end+1, 1) = "The model sets @ zp = " + o.zp ...
                        + ". Choose " + m.Variables(hz) + " in the z axis list for the 3D view.";
                end
            end
            app.Notes = notes;
            app.FieldOn = false;
            app.NullclinesOn = false;
            app.EquilibriaOn = app.autoApplicable();

            % Show the parameters the stored runs used.
            drawn = app.Items(cellfun(@(c) isa(c, "phasecont.Trajectory") ...
                || isa(c, "phasecont.Point"), app.Items));
            if ~isempty(drawn)
                first = drawn{1}.P(:);
                if numel(first) == numel(app.Params)
                    app.Params = first;
                end
                same = cellfun(@(c) isequal(c.P(:), first), drawn);
                if ~all(same)
                    app.Notes(end+1, 1) = "The stored runs use different parameter values. " ...
                        + "The table shows those of the first run.";
                end
            end
        end

        function [ix, iy, notes] = axesFromOptions(app, o, notes)
            % The axes named by @ xp and @ yp, with a note for each name
            % that is not a variable.
            vars = app.Model.Variables;
            ix = 1;
            iy = 2;
            hx = [];
            hy = [];
            if isfield(o, "xp")
                hx = find(strcmpi(vars, o.xp), 1);
                if isempty(hx)
                    notes(end+1, 1) = "@ xp = " + o.xp + " is not a variable.";
                end
            end
            if isfield(o, "yp")
                hy = find(strcmpi(vars, o.yp), 1);
                if isempty(hy)
                    notes(end+1, 1) = "@ yp = " + o.yp + " is not a variable.";
                end
            end
            if ~isempty(hx)
                ix = hx;
            end
            if ~isempty(hy)
                iy = hy;
            end
            if ix == iy
                % Either the names agree or one name is missing. Move y to
                % the first variable that is not x.
                iy = find((1:numel(vars)) ~= ix, 1);
                notes(end+1, 1) = "The axes from @ xp and @ yp coincide; plotting " ...
                    + vars(iy) + " on the y axis.";
            end
        end

        function [w, notes] = windowFor(app, ix, iy, notes)
            % The view for the pair (ix, iy): the @ xlo.. range when the
            % pair is the one the model names, else Init +/- max(1, |Init|).
            % In the cobweb view the y range is @ ylo.. or else the x range.
            if app.View == "cobweb"
                c = app.Slice(1);
                r = max(1, abs(c));
                w = [c - r, c + r, c - r, c + r];
                o = app.Model.Options;
                [xr, notes] = rangeFrom(o, "xlo", "xhi", notes);
                [yr, notes] = rangeFrom(o, "ylo", "yhi", notes);
                if ~isempty(xr)
                    w = [xr xr];
                end
                if ~isempty(yr)
                    w(3:4) = yr;
                end
                return
            end
            c = app.Slice([ix iy]);
            r = max(1, abs(c));
            w = [c(1) - r(1), c(1) + r(1), c(2) - r(2), c(2) + r(2)];
            if ~isequal([ix iy], app.OptionPair)
                return
            end
            o = app.Model.Options;
            [xr, notes] = rangeFrom(o, "xlo", "xhi", notes);
            [yr, notes] = rangeFrom(o, "ylo", "yhi", notes);
            if ~isempty(xr)
                w(1:2) = xr;
            end
            if ~isempty(yr)
                w(3:4) = yr;
            end
        end

        function w = defaultWindow(app, ix, iy)
            w = app.windowFor(ix, iy, strings(0, 1));
        end

        function idx = variableIndex(app, name)
            idx = find(app.Model.Variables == name, 1);
            if isempty(idx)
                error("phasecont:app:unknownVariable", ...
                    "The model has no variable named ""%s"". The variables are: %s.", ...
                    name, strjoin(app.Model.Variables, ", "));
            end
        end

        function pt = solveEquilibriumFrom(app, x0)
            % Newton's method from the full start state X0, drawn and
            % reported.
            app.requireAutonomous(true, "equilibrium search");
            pt = phasecont.equilibrium(app.Model, x0, Params = app.Params);
            app.Items{end+1} = pt;
            app.drawItem(pt);
            top = max(real(pt.Eigenvalues));
            kind = statusWord(pt, top < 0);
            app.setStatus(sprintf( ...
                "Equilibrium at %s: %s, largest real part %.3g.", ...
                app.coordText(pt.U, "%.6g"), kind, top) + app.typeText(pt));
        end

        function text = coordText(app, u, fmt)
            % "(x, y)" or "(x, y, z)" of the plotted variables of the
            % state U, at 6 significant digits for a point and 4 for a start.
            idx = [app.XIndex app.YIndex];
            if app.ZIndex > 0
                idx(end+1) = app.ZIndex;
            end
            text = "(" + strjoin(compose(fmt, u(idx).'), ", ") + ")";
        end

        function requireThreeDPossible(app)
            if app.View ~= "ode" || numel(app.Model.Variables) < 3
                error("phasecont:app:threeD", ...
                    "The 3D view needs an ODE with three or more variables.");
            end
        end

        function w = defaultZWindow(app, idx)
            c = app.Slice(idx);
            r = max(1, abs(c));
            w = [c - r, c + r];
        end

        function afterZChange(app, msg)
            % Redraw after the z axis changed: the nullclines go off in the
            % 3D view, the notes follow the view, and the search runs again.
            if app.ZIndex > 0
                app.NullclinesOn = false;
            end
            app.updateThreeDNote();
            app.refreshControls();
            app.redraw();
            msg = msg + app.tellPanels("view");
            app.setStatus(msg);
            app.updateEquilibria(false);
        end

        function updateThreeDNote(app)
            % The 3D note is in Notes while the 3D view is shown.
            app.Notes(app.Notes == app.ThreeDNote) = [];
            if app.ZIndex > 0
                app.Notes(end+1, 1) = app.ThreeDNote;
            end
        end

        function moveAxes(app, on)
            % Put the axes in the 3D tab for the 3D view and back in the 2D
            % tab otherwise, and show or hide the hint of the 3D tab.
            ui = app.Ui;
            if on
                app.Axes.Parent = ui.Grid3;
                app.Axes.Layout.Row = 1;
            else
                app.Axes.Parent = ui.Grid2;
            end
            ui.Hint3D.Visible = ~on;
            ui.PopOut.Enable = on;
            app.selectPlaneTab();
        end

        function selectPlaneTab(app)
            % The tab follows the z axis. Setting the tab in code does not
            % call the callback of the tab group.
            ui = app.Ui;
            if app.ZIndex > 0
                ui.Tabs.SelectedTab = ui.Grid3.Parent;
            else
                ui.Tabs.SelectedTab = ui.Grid2.Parent;
            end
        end

        function onPlaneTab(app, ev)
            % A click on the 3D tab turns the 3D view on with the first
            % variable that is not plotted; a click on the 2D tab turns it
            % off.
            want3 = ev.NewValue == app.Ui.Grid3.Parent;
            if want3 == (app.ZIndex > 0)
                return
            end
            if ~want3
                app.guard(@() app.setZAxis(app.NoZ));
                return
            end
            others = setdiff(1:numel(app.Model.Variables), [app.XIndex app.YIndex], "stable");
            if isempty(others)
                app.selectPlaneTab();
                app.setStatus("The 3D view needs a model with three states or more.");
                return
            end
            app.guard(@() app.setZAxis(app.Model.Variables(others(1))));
        end

        function syncView(app)
            % Set the axes up for the 2D or the 3D view when the view
            % changed, and keep the z limits and label of the 3D view.
            ax = app.Axes;
            on = app.ZIndex > 0;
            if on ~= app.Shown3D
                app.moveAxes(on);
                if on
                    view(ax, 3);
                    ax.PlotBoxAspectRatio = [1 1 1];
                    % Draw in child order, so the raised markers and labels are
                    % drawn after the runs (depth sorting would mix them).
                    ax.SortMethod = "childorder";
                    ax.Interactions = [rotateInteraction zoomInteraction];
                    ax.Toolbar.Visible = "on";
                    app.startLimWatch();
                else
                    view(ax, 2);
                    ax.PlotBoxAspectRatioMode = "auto";
                    ax.SortMethod = "depth";
                    ax.ZLimMode = "auto";
                    zlabel(ax, "");
                    ax.Interactions = [];
                    ax.Toolbar.Visible = "off";
                    app.stopLimWatch();
                end
                app.Shown3D = on;
            end
            if on
                ax.ZLim = app.ZWindow;
                zlabel(ax, app.Model.Variables(app.ZIndex));
            end
        end

        function startLimWatch(app)
            % Follow the axes limits in the 3D view: a mouse zoom or pan
            % changes them without going through the app.
            app.stopLimWatch();
            ax = app.Axes;
            app.LimListeners = [ ...
                addlistener(ax, "XLim", "PostSet", @(~, ~) app.onLimits()), ...
                addlistener(ax, "YLim", "PostSet", @(~, ~) app.onLimits()), ...
                addlistener(ax, "ZLim", "PostSet", @(~, ~) app.onLimits())];
        end

        function stopLimWatch(app)
            delete(app.LimListeners);
            app.LimListeners = event.listener.empty;
            if ~isempty(app.LimTimer) && isvalid(app.LimTimer)
                stop(app.LimTimer);
                delete(app.LimTimer);
            end
            app.LimTimer = [];
        end

        function onLimits(app)
            % A limit changed. Wait until the limits stop changing, then
            % take them over once (onLimitsSettled), not once per frame.
            if app.ZIndex == 0 || app.limitsMatch()
                return
            end
            if isempty(app.LimTimer) || ~isvalid(app.LimTimer)
                app.LimTimer = timer(ExecutionMode = "singleShot", ...
                    StartDelay = app.LimitDelay, ...
                    TimerFcn = @(~, ~) app.onLimitsSettled());
            else
                stop(app.LimTimer);
            end
            start(app.LimTimer);
        end

        function same = limitsMatch(app)
            ax = app.Axes;
            same = isequal([ax.XLim ax.YLim], app.Window) && isequal(ax.ZLim, app.ZWindow);
        end

        function onLimitsSettled(app)
            % The 3D axes limits are the view now: take them as the window
            % and the z range, redraw the field and run the search again.
            if ~isvalid(app) || app.ZIndex == 0 || app.limitsMatch()
                return
            end
            ax = app.Axes;
            app.guard(@() app.takeLimits(ax.XLim, ax.YLim, ax.ZLim));
        end

        function takeLimits(app, xl, yl, zl)
            app.Window = [xl yl];
            app.ZWindow = zl;
            app.refreshControls();
            app.redrawBackground();
            app.setStatus(sprintf("View set by the mouse: x %.4g to %.4g, y %.4g to %.4g, %s %.4g to %.4g.", ...
                xl, yl, app.Model.Variables(app.ZIndex), zl));
            app.updateEquilibria(false);
        end

        function tr = integrateFrom(app, x0)
            % Integrate from the full start state X0 in the chosen
            % direction and draw the path.
            if isempty(app.T)
                error("phasecont:app:missingTime", ...
                    "The model has no @ total. Enter the integration length T first.");
            end
            T = app.T;
            switch app.Direction
                case "Forward"
                    spans = {[0 T]};
                case "Backward"
                    spans = {[0 -T]};
                otherwise
                    spans = {[0 T], [0 -T]};
            end
            % The notes name the ignored @ options and the status line the
            % early stops, so simulate stays quiet here.
            ws = [warning("off", "phasecont:simulate:stoppedEarly"), ...
                warning("off", "phasecont:simulate:ignoredOption")];
            restore = onCleanup(@() warning(ws));
            runs = cell(1, numel(spans));
            for k = 1:numel(spans)
                runs{k} = phasecont.simulate(app.Model, x0, spans{k}, ...
                    Params = app.Params, Hmax = T / app.HmaxDivisor);
            end
            tr = [runs{:}];
            msg = sprintf("Integrated from %s over |t| up to %.4g.", app.coordText(x0, "%.4g"), T);
            for k = 1:numel(tr)
                app.Items{end+1} = tr(k);
                app.drawItem(tr(k));
                if tr(k).Stop ~= "End"
                    msg = msg + " Stopped early at t = " + sprintf("%.4g", tr(k).T(end)) ...
                        + " (" + tr(k).Stop + ").";
                end
            end
            app.setStatus(msg);
        end

        function x0 = startState(app, x, y, z)
            x0 = app.Slice;
            x0(app.XIndex) = x;
            x0(app.YIndex) = y;
            if nargin > 3
                x0(app.ZIndex) = z;
            end
        end

        function tr = iterateFrom(app, x, y)
            % Iterate a map N steps from a click (SPEC 8z). The cobweb
            % view uses the x of the click only.
            if isempty(app.T)
                error("phasecont:app:missingTime", ...
                    "The model has no @ total. Enter the number of iterates N first.");
            end
            N = app.T;
            if app.View == "cobweb"
                x0 = x;
            else
                x0 = app.startState(x, y);
            end
            ws = [warning("off", "phasecont:simulate:stoppedEarly"), ...
                warning("off", "phasecont:simulate:ignoredOption")];
            restore = onCleanup(@() warning(ws));
            tr = phasecont.simulate(app.Model, x0, [0 N], Params = app.Params);
            clear restore
            app.Items{end+1} = tr;
            app.drawItem(tr);
            if app.View == "cobweb"
                msg = sprintf("Iterated from x = %.4g for %d steps.", x, N);
            else
                msg = sprintf("Iterated from (%.4g, %.4g) for %d steps.", x, y, N);
            end
            if tr.Stop ~= "End"
                msg = msg + sprintf(" Stopped early at n = %d (%s).", tr.T(end), tr.Stop);
            end
            app.setStatus(msg);
        end

        function pt = fixedPointFrom(app, x, y)
            % Newton's method on F(x) = x from a click, marked by the
            % moduli of the multipliers (SPEC 8z).
            app.requireAutonomous(true, "fixed point search");
            if app.View == "cobweb"
                x0 = x;
            else
                x0 = app.startState(x, y);
            end
            pt = phasecont.equilibrium(app.Model, x0, Params = app.Params);
            app.Items{end+1} = pt;
            app.drawItem(pt);
            ev = pt.Eigenvalues;
            if isempty(ev) || ~all(isfinite(ev))
                % Drawn as the cross; there is no modulus to report.
                if app.View == "cobweb"
                    where = sprintf("x = %.6g", pt.U(1));
                else
                    where = sprintf("(%.6g, %.6g)", pt.U(app.XIndex), pt.U(app.YIndex));
                end
                app.setStatus("Fixed point at " + where ...
                    + ": the multipliers are not available.");
                return
            end
            top = max(abs(ev));
            kind = statusWord(pt, all(abs(ev) < 1));
            if app.View == "cobweb"
                app.setStatus(sprintf("Fixed point at x = %.6g: %s, |multiplier| %.3g.", ...
                    pt.U(1), kind, top) + app.typeText(pt));
            else
                app.setStatus(sprintf( ...
                    "Fixed point at (%.6g, %.6g): %s, largest |multiplier| %.3g.", ...
                    pt.U(app.XIndex), pt.U(app.YIndex), kind, top) + app.typeText(pt));
            end
        end

        function text = typeText(app, pt)
            % The classification appended to the status of a click (SPEC
            % 8ac): " Type: <Type>." or " Type: <Type>, <Rotation>.", and
            % " J = <J>." for n of 3 or less. Empty when classify refuses
            % the point.
            text = "";
            c = classifyOrEmpty(pt);
            if isempty(c)
                return
            end
            if isempty(c.Rotation)
                text = " Type: " + c.Type + ".";
            else
                rot = c.Rotation;
                if app.XIndex > app.YIndex
                    % u2 is horizontal and u1 vertical, so the screen
                    % shows the mirror image of the (u1, u2) plane.
                    if rot == "counterclockwise"
                        rot = "clockwise";
                    else
                        rot = "counterclockwise";
                    end
                end
                text = " Type: " + c.Type + ", " + rot + ".";
            end
            if size(c.Jacobian, 1) <= 3
                text = text + " J = " + string(mat2str(c.Jacobian, 4)) + ".";
            end
        end

        function drawEigenvectors(app, pt)
            % The two eigenvectors of a two-dimensional ODE saddle, as
            % lines through the point in the plotted coordinates. Each
            % side spans one tenth of the window, measured with each axis
            % scaled by its own range, so the lines look the same length
            % when the two ranges differ (SPEC 8ac).
            if app.View ~= "ode" || numel(pt.U) ~= 2
                return
            end
            c = classifyOrEmpty(pt);
            if isempty(c) || c.Type ~= "saddle"
                return
            end
            [V, ~] = eig(c.Jacobian);
            range = [app.Window(2) - app.Window(1), app.Window(4) - app.Window(3)];
            x0 = pt.U(app.XIndex);
            y0 = pt.U(app.YIndex);
            ax0 = app.Axes;
            for k = 1:2
                d = [V(app.XIndex, k), V(app.YIndex, k)];
                d = d / norm(d);
                half = 0.1 / norm(d ./ range);
                line(app.Axes, x0 + half * [-d(1) d(1)], y0 + half * [-d(2) d(2)], ...
                    LineStyle = "-", Color = inkOf(ax0), ...
                    Tag = "pc-eigenvector", UserData = d, PickableParts = "none");
            end
        end

        function requireAutonomous(app, on, what)
            if on && ~app.Model.Autonomous
                error("phasecont:app:nonAutonomous", ...
                    "The %s needs an autonomous model, and this model uses t.", what);
            end
        end

        function list = diagramBranches(app)
            % The branches of the diagram (the Run panel), or none.
            list = cell(1, 0);
            if ~isempty(app.Studio) && isvalid(app.Studio) ...
                    && ~isempty(app.Studio.Runner) && isvalid(app.Studio.Runner)
                list = app.Studio.Runner.Branches;
            end
        end

        function handBranches(app)
            % Give the Branch items of the plane to the Run panel, which
            % draws them and keeps them for the next save. Each Branch has
            % one owner.
            isBr = cellfun(@(c) isa(c, "phasecont.Branch"), app.Items);
            if ~any(isBr) || isempty(app.Studio.Runner) || ~isvalid(app.Studio.Runner)
                return
            end
            list = app.Items(isBr);
            app.Items = app.Items(~isBr);
            app.Studio.Runner.loadBranches(list);
        end

        function requireStudioIdle(app)
            % phasecont:app:busy while a run, ensemble, fit or replay holds
            % the Studio window: a change of the parameters would leave the
            % result of that job with the old values.
            if ~isempty(app.Studio) && isvalid(app.Studio)
                app.Studio.requireIdle();
            end
        end

        function note = tellPanels(app, kind)
            % Tell the Ensemble and Fit panels of the window that the plane
            % changed (Studio.planeChanged). The answer is the sentence for
            % the status line, with " " in front, or "".
            note = "";
            if ~isempty(app.Studio) && isvalid(app.Studio)
                note = app.Studio.planeChanged(kind);
            end
        end

        function removed = dropRuns(app)
            % Remove the trajectories and equilibria; keep the branches.
            isRun = cellfun(@(c) isa(c, "phasecont.Trajectory") ...
                || isa(c, "phasecont.Point"), app.Items);
            removed = nnz(isRun);
            app.Items = app.Items(~isRun);
        end

        function text = describeLoaded(app)
            nTr = sum(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items));
            nEq = sum(cellfun(@(c) isa(c, "phasecont.Point"), app.Items));
            nBr = numel(app.diagramBranches());
            text = sprintf("Loaded %d trajectories and %d equilibria.", nTr, nEq);
            if nBr > 0
                text = text + sprintf(" %d branches are in the diagram.", nBr);
            end
        end

        function setStatus(app, text)
            app.Status = text;
            if isfield(app.Ui, "Status") && isvalid(app.Ui.Status)
                app.Ui.Status.Text = char(text);
                app.Ui.Status.Tooltip = char(text);
                app.fitRows();
            end
        end

        function report(app, err)
            % Show an error from a callback.
            app.setStatus(string(err.message));
            if ~isempty(app.Figure) && isvalid(app.Figure) && logical(app.Figure.Visible)
                uialert(app.Figure, err.message, "PhaseCont", Icon = "warning");
            end
        end

        % ---- automatic equilibria ----

        function ok = autoApplicable(app)
            % True when the search can run: an autonomous ODE or map in the
            % plane view (not the cobweb view).
            ok = app.View ~= "cobweb" && app.Model.Autonomous;
        end

        function updateEquilibria(app, announce)
            % Run the search when it is on, then redraw the markers, the
            % labels and the list. A failure goes to the status line. With
            % ANNOUNCE the status says how many points were found.
            app.AutoEquilibria = phasecont.Point.empty;
            app.SelectedIndex = 0;
            failure = "";
            if app.EquilibriaOn
                app.SearchCount = app.SearchCount + 1;
                try
                    app.AutoEquilibria = app.searchEquilibria();
                catch err
                    failure = string(err.message);
                end
            end
            app.drawAuto();
            app.fillAutoTable();
            if failure ~= ""
                app.setStatus(app.Status + " Equilibrium search failed: " + failure);
            elseif announce
                what = "equilibria";
                if app.View == "map"
                    what = "fixed points";
                end
                app.setStatus(sprintf("Found %d %s in the window.", ...
                    numel(app.AutoEquilibria), what));
            end
        end

        function pts = searchEquilibria(app)
            % One phasecont.equilibria call with Window = the box of the
            % plotted variables (AutoGrid starts per axis in 2D, AutoGrid3 in
            % 3D) and the other variables at the slice values. The call keeps
            % the points inside the box, so the list and the plane agree with
            % the same call in a script.
            w = app.Window;
            idx = app.plottedIndices();
            box = [w(1:2); w(3:4)];
            g = app.AutoGrid;
            if app.ZIndex > 0
                box = [box; app.ZWindow];
                g = app.AutoGrid3;
            end
            pts = phasecont.equilibria(app.Model, Window = box, ...
                Variables = app.Model.Variables(idx), At = app.Slice, Grid = g, ...
                Params = app.Params);
        end

        function drawAuto(app)
            % A marker (filled when stable, open otherwise, a cross when
            % the eigenvalues are unusable) and a text label with the type
            % of every automatic equilibrium. The colors come from the
            % axes, so they read on a dark and on a light theme.
            ax = app.Axes;
            delete(findobj(ax, "-regexp", "Tag", "^pc-auto-(equilibrium|label)$"));
            fg = ax.XColor;
            for pt = app.AutoEquilibria
                c = app.coords(pt.U);
                stable = app.stableOf(pt);
                if isempty(stable)
                    line(ax, c{:}, Marker = "x", MarkerSize = 9, LineWidth = 1.5, ...
                        LineStyle = "none", Color = fg, ...
                        Tag = "pc-auto-equilibrium", PickableParts = "none");
                else
                    face = "none";
                    if stable
                        face = fg;
                    end
                    line(ax, c{:}, Marker = "o", MarkerSize = 9, LineWidth = 1.5, ...
                        LineStyle = "none", Color = fg, MarkerFaceColor = face, ...
                        Tag = "pc-auto-equilibrium", PickableParts = "none");
                end
                text(ax, c{:}, "  " + app.autoLabelOf(pt), Color = fg, ...
                    BackgroundColor = "none", EdgeColor = "none", Margin = 5, FontSize = 10, ...
                    HorizontalAlignment = "left", VerticalAlignment = "bottom", ...
                    Clipping = "on", Tag = "pc-auto-label", PickableParts = "none", ...
                    HitTest = "off");
            end
            app.drawSelection();
        end

        function text = pointText(app, pt)
            % The state of PT as "x = 1.5, y = 0" with 4 significant digits.
            text = strjoin(app.Model.Variables(:).' + " = " + compose("%.4g", pt.U(:).'), ", ");
        end

        function drawSelection(app)
            % A ring around the picked point, in a color that is the same
            % on a dark and on a light axes and is not the foreground color
            % of the markers.
            ax = app.Axes;
            delete(findobj(ax, "Tag", "pc-selected-point"));
            pt = app.SelectedPoint;
            if isempty(pt)
                return
            end
            c = app.coords(pt.U);
            line(ax, c{:}, Marker = "o", MarkerSize = 17, LineWidth = 2.5, ...
                LineStyle = "none", Color = [0.93 0.55 0.05], MarkerFaceColor = "none", ...
                Tag = "pc-selected-point", PickableParts = "none", HitTest = "off");
            app.raiseAuto();
        end

        function text = stateText(app, u)
            % The state U as "x = 1.5, y = 0" with 4 significant digits.
            text = strjoin(app.Model.Variables(:).' + " = " + compose("%.4g", u(:).'), ", ");
        end

        function drawMoved(app)
            % The diamond that moveTo put at a state, and the cycle when it
            % was given one. Both are drawn again from the stored state, so
            % they follow a change of axes and of theme.
            ax = app.Axes;
            delete(findobj(ax, "-regexp", "Tag", "^pc-moved-(state|cycle)$"));
            if isempty(app.Moved)
                return
            end
            color = [0.80 0.20 0.65];
            if ~isempty(app.Moved.Orbit)
                idx = app.plottedIndices();
                O = app.Moved.Orbit(:, idx);
                c = num2cell(O, 1);
                line(ax, c{:}, Color = color, LineWidth = 1.5, ...
                    Tag = "pc-moved-cycle", PickableParts = "none", HitTest = "off");
            end
            c = app.coords(app.Moved.U);
            line(ax, c{:}, Marker = "d", MarkerSize = 10, LineWidth = 1.5, ...
                LineStyle = "none", Color = color, MarkerFaceColor = color, ...
                Tag = "pc-moved-state", PickableParts = "none", HitTest = "off");
            app.raiseAuto();
        end

        function onPointRow(app, ev)
            % The user picked a cell of the Points list.
            if isempty(ev.Indices)
                return
            end
            app.selectPoint(ev.Indices(1, 1));
        end

        function stable = stableOf(app, pt)
            % True when the point is stable (multipliers inside the unit
            % circle on a map), false when it is not, [] when the
            % eigenvalues are unusable. A point that classify calls
            % non-hyperbolic is not stable.
            ev = pt.Eigenvalues;
            if isempty(ev) || ~all(isfinite(ev))
                stable = [];
                return
            end
            if app.View ~= "ode"
                stable = all(abs(ev) < 1);
            else
                stable = all(real(ev) < 0);
            end
            if stable
                c = classifyOrEmpty(pt);
                if ~isempty(c) && ~c.Hyperbolic
                    stable = false;
                end
            end
        end

        function type = autoTypeOf(~, pt)
            % The word of the label: the classify type, or "equilibrium"
            % when classify refuses the point.
            c = classifyOrEmpty(pt);
            if isempty(c)
                type = "equilibrium";
            else
                type = c.Type;
            end
        end

        function word = autoLabelOf(app, pt)
            % The type without its parenthesis, which counts the eigenvalues
            % and would run across the plot ("stable node (3 stable, 0
            % unstable)").
            word = strtrim(regexprep(app.autoTypeOf(pt), " \(.*\)$", ""));
        end

        function fillAutoTable(app)
            % The list in the left panel: the two plotted coordinates and
            % the type of each point.
            tbl = app.Ui.AutoTable;
            idx = app.plottedIndices();
            nc = numel(idx);
            names = cellstr(app.Model.Variables(idx));
            tbl.ColumnName = [names(:).', {'Type'}];
            if nc == 3
                tbl.ColumnWidth = {55, 55, 55, 'auto'};
            else
                tbl.ColumnWidth = {70, 70, 'auto'};
            end
            % The list shows only when the search applies (not on a
            % cobweb, not for a model that uses t).
            tbl.Visible = app.autoApplicable();
            others = setdiff(1:numel(app.Model.Variables), idx, "stable");
            k = numel(app.AutoEquilibria);
            data = cell(k, nc + 1);
            for j = 1:k
                pt = app.AutoEquilibria(j);
                for c = 1:nc
                    data{j, c} = pt.U(idx(c));
                end
                type = app.autoTypeOf(pt);
                if ~isempty(others)
                    % The coordinates that are not plotted, so that a point
                    % such as (0, 0, 3) is not read as (0, 0) at the slice.
                    type = strjoin(app.Model.Variables(others) ...
                    + " = " + compose("%.4g", pt.U(others).'), ", ") + "; " + type;
                end
                data{j, nc + 1} = char(type);
            end
            tbl.Data = data;
        end

        % ---- drawing ----

        function redraw(app)
            ax = app.Axes;
            ax.XLim = app.Window(1:2);
            ax.YLim = app.Window(3:4);
            xlabel(ax, app.Model.Variables(app.XIndex));
            if app.View == "cobweb"
                ylabel(ax, app.Model.Variables(1) + "(n+1)");
            else
                ylabel(ax, app.Model.Variables(app.YIndex));
            end
            app.redrawBackground();
            app.redrawItems();
            app.drawMoved();
        end

        function redrawForTheme(app)
            app.redrawBackground();
            app.redrawItems();
            app.drawAuto();
            app.drawMoved();
        end

        function redrawItems(app)
            ax = app.Axes;
            delete(findobj(ax, "-regexp", "Tag", "^pc-(trajectory|start|cobweb|eigenvector|equilibrium-.*)$"));
            for k = 1:numel(app.Items)
                app.drawItemBody(app.Items{k});
            end
            app.raiseAuto();
        end

        function raiseAuto(app)
            % Put the automatic markers and labels above the runs, the
            % start marks and the click markers, so a run never hides them.
            ax = app.Axes;
            kids = ax.Children;
            if isempty(kids)
                return
            end
            isAuto = false(size(kids));
            isRing = false(size(kids));
            for k = 1:numel(kids)
                if isprop(kids(k), "Tag")
                    tag = string(kids(k).Tag);
                    isAuto(k) = any(tag == ["pc-auto-equilibrium" "pc-auto-label"]);
                    isRing(k) = tag == "pc-selected-point";
                end
            end
            top = isAuto | isRing;
            % The ring of the picked point is on top of the markers.
            if any(top) && ~(all(top(1:nnz(top))) && all(isRing(1:nnz(isRing))))
                ax.Children = [kids(isRing); kids(isAuto); kids(~top)];
            end
        end

        function drawItem(app, it)
            app.drawItemBody(it);
            app.raiseAuto();
        end

        function drawItemBody(app, it)
            ax = app.Axes;
            if isa(it, "phasecont.Trajectory") && app.View == "cobweb"
                % The staircase and the start marker, styled as
                % phasecont.cobweb draws them.
                [sx, sy] = phasecont.internal.cobwebSteps(it.X(:, 1));
                color = phasecont.internal.nextColor(ax);
                line(ax, sx, sy, LineStyle = "-", Color = color, ...
                    Tag = "pc-cobweb", PickableParts = "none");
                line(ax, it.X(1, 1), it.X(1, 1), Marker = "o", LineStyle = "none", ...
                    MarkerSize = 5, Color = color, MarkerFaceColor = color, ...
                    Tag = "pc-start", PickableParts = "none");
            elseif isa(it, "phasecont.Trajectory")
                h = plot(it, Parent = ax, Var = app.plottedIndices());
                set(h, PickableParts = "none");
            elseif isa(it, "phasecont.Point")
                ev = it.Eigenvalues;
                if isempty(ev) || ~all(isfinite(ev))
                    % No usable eigenvalues: say so with a cross, since an
                    % empty list would otherwise count as "all stable".
                    c = app.coords(it.U);
                    line(ax, c{:}, Marker = "x", ...
                        MarkerSize = 8, LineStyle = "none", Color = inkOf(ax), ...
                        Tag = "pc-equilibrium-unknown", PickableParts = "none");
                    return
                end
                if app.View ~= "ode"
                    % Multipliers of a map: stable inside the unit circle.
                    stable = all(abs(ev) < 1);
                else
                    stable = all(real(ev) < 0);
                end
                if stable
                    % A point the classification calls non-hyperbolic (a center
                    % whose eigenvalues carry rounding of the real part) is
                    % not drawn as stable beside a "marginal" status.
                    c = classifyOrEmpty(it);
                    if ~isempty(c) && ~c.Hyperbolic
                        stable = false;
                    end
                end
                if stable
                    tag = "pc-equilibrium-stable";
                    face = inkOf(ax);
                else
                    tag = "pc-equilibrium-unstable";
                    face = "none";
                end
                c = app.coords(it.U);
                line(ax, c{:}, Marker = "o", ...
                    MarkerSize = 8, LineStyle = "none", Color = inkOf(ax), ...
                    MarkerFaceColor = face, Tag = tag, PickableParts = "none");
                app.drawEigenvectors(it);
            end
        end

        function idx = plottedIndices(app)
            % The variables on the axes: x and y, and z in the 3D view.
            idx = [app.XIndex app.YIndex];
            if app.ZIndex > 0
                idx(end+1) = app.ZIndex;
            end
        end

        function c = coords(app, u)
            % The plotted coordinates of the state U as a cell, for
            % line(ax, c{:}): {x, y} or, in the 3D view, {x, y, z}.
            idx = app.plottedIndices();
            c = num2cell(u(idx));
        end

        function redrawBackground(app)
            ax = app.Axes;
            app.syncView();
            ax.XLim = app.Window(1:2);
            ax.YLim = app.Window(3:4);
            delete(findobj(ax, "-regexp", "Tag", "^pc-(field|field-head|nullcline|cobweb-graph|cobweb-diagonal)$"));
            if app.View == "cobweb"
                app.drawCobwebBackground();
                return
            end
            if app.ZIndex > 0
                if app.FieldOn
                    app.drawField3();
                end
                return
            end
            if app.NullclinesOn
                app.drawNullclines();
            end
            if app.FieldOn
                app.drawField();
            end
        end

        function drawField3(app)
            % The direction field of the 3D view: normalized arrows on a
            % 7-by-7-by-7 grid of the box, the other variables at the slice
            % values. The shafts are one quiver3 (Tag pc-field, no heads).
            % The heads are one line (Tag pc-field-head) built in the
            % metric where each axis is scaled by its range, as in the 2D
            % field: each arrow has four barbs, each 0.3 of its shaft long
            % and 25 degrees off it, in two planes at right angles, so the
            % head reads from every azimuth. Rows per arrow: barb, tip,
            % barb, NaN, barb, tip, barb, NaN.
            ax = app.Axes;
            g = app.FieldGrid3;
            ix = app.XIndex;
            iy = app.YIndex;
            iz = app.ZIndex;
            w = [app.Window app.ZWindow];
            r = [w(2) - w(1), w(4) - w(3), w(6) - w(5)];
            [X, Y, Z] = meshgrid(linspace(w(1), w(2), g), linspace(w(3), w(4), g), ...
                linspace(w(5), w(6), g));
            S = repmat(app.Slice, 1, numel(X));
            S(ix, :) = X(:).';
            S(iy, :) = Y(:).';
            S(iz, :) = Z(:).';
            F = phasecont.internal.rhsGaps(app.Model, S, app.Params);
            s = [F(ix, :); F(iy, :); F(iz, :)] ./ r.';
            len = sqrt(sum(s .^ 2, 1));
            good = isfinite(len) & len > 0;
            u = zeros(3, numel(len));
            u(:, good) = s(:, good) ./ len(good);
            L = 0.8 / (g - 1);
            shaft = u .* (L * r.');
            h = quiver3(ax, X, Y, Z, reshape(shaft(1, :), size(X)), ...
                reshape(shaft(2, :), size(X)), reshape(shaft(3, :), size(X)), ...
                AutoScale = "off", ShowArrowHead = "off", Color = [0.55 0.55 0.55], ...
                Tag = "pc-field", PickableParts = "none");
            app.sendToBottom(h);
            % A unit vector p normal to u, from the axis u points along least,
            % and q = u x p, complete the frame of the head.
            ug = u(:, good);
            [~, least] = min(abs(ug), [], 1);
            e = zeros(size(ug));
            e(sub2ind(size(e), least, 1:size(ug, 2))) = 1;
            p = e - sum(e .* ug, 1) .* ug;
            p = p ./ sqrt(sum(p .^ 2, 1));
            q = cross(ug, p, 1);
            base = [X(:).'; Y(:).'; Z(:).'];
            tip = base(:, good) + shaft(:, good);
            a = 25;
            dirs = {p, -p, q, -q};
            hx = NaN(8, nnz(good));
            hy = NaN(8, nnz(good));
            hz = NaN(8, nnz(good));
            for k = 1:4
                row = [1 3 5 7];  % the barbs
                b = -0.3 * L * (cosd(a) * ug + sind(a) * dirs{k});
                pos = tip + b .* r.';
                hx(row(k), :) = pos(1, :);
                hy(row(k), :) = pos(2, :);
                hz(row(k), :) = pos(3, :);
            end
            for k = [2 6]
                hx(k, :) = tip(1, :);
                hy(k, :) = tip(2, :);
                hz(k, :) = tip(3, :);
            end
            hh = line(ax, hx(:), hy(:), hz(:), Color = [0.55 0.55 0.55], ...
                Tag = "pc-field-head", PickableParts = "none");
            app.sendToBottom(hh);
        end

        function drawCobwebBackground(app)
            % The graph y = F(x) over the x range, with gaps where F is not
            % finite, and the diagonal y = x across the view (SPEC 8z).
            ax = app.Axes;
            w = app.Window;
            [gx, gy] = phasecont.internal.cobwebGraph(app.Model, app.Params, ...
                w(1), w(2), app.CobwebSamples);
            lo = min(w(1), w(3));
            hi = max(w(2), w(4));
            hd = line(ax, [lo hi], [lo hi], LineStyle = "--", ...
                Color = [0.55 0.55 0.55], Tag = "pc-cobweb-diagonal", ...
                PickableParts = "none");
            app.sendToBottom(hd);
            hg = line(ax, gx, gy, LineStyle = "-", Color = inkOf(ax), LineWidth = 1.2, ...
                Tag = "pc-cobweb-graph", PickableParts = "none");
            app.sendToBottom(hg);
        end

        function drawField(app)
            ax = app.Axes;
            [F, X, Y] = app.gridRhs(app.FieldGrid, app.FieldGrid);
            w = app.Window;
            sx = F(app.XIndex, :) / (w(2) - w(1));
            sy = F(app.YIndex, :) / (w(4) - w(3));
            len = hypot(sx, sy);
            good = isfinite(len) & len > 0;
            u = zeros(size(sx));
            v = zeros(size(sy));
            u(good) = sx(good) ./ len(good);
            v(good) = sy(good) ./ len(good);
            dx = 0.8 * (w(2) - w(1)) / (app.FieldGrid - 1);
            dy = 0.8 * (w(4) - w(3)) / (app.FieldGrid - 1);
            h = quiver(ax, X, Y, reshape(u * dx, size(X)), reshape(v * dy, size(Y)), ...
                AutoScale = "off", ShowArrowHead = "off", Color = [0.55 0.55 0.55], ...
                Tag = "pc-field", PickableParts = "none");
            app.sendToBottom(h);
            % quiver builds its heads in data units, so on axes whose
            % ranges differ by orders of magnitude a barb becomes a line
            % across the plot. The heads are built here instead, in the
            % metric where each axis is scaled by its range (the metric of
            % the shafts): each barb is 0.3 of its shaft and 25 degrees off
            % it. One line holds every head as barb, tip, barb, NaN.
            L = 0.8 / (app.FieldGrid - 1);
            tipX = reshape(X(good), 1, []) + u(good) * dx;
            tipY = reshape(Y(good), 1, []) + v(good) * dy;
            hx = NaN(4, nnz(good));
            hy = NaN(4, nnz(good));
            hx(2, :) = tipX;
            hy(2, :) = tipY;
            for k = [1 3]
                a = 25 * (k - 2);
                bu = -0.3 * L * (cosd(a) * u(good) - sind(a) * v(good));
                bv = -0.3 * L * (sind(a) * u(good) + cosd(a) * v(good));
                hx(k, :) = tipX + bu * (w(2) - w(1));
                hy(k, :) = tipY + bv * (w(4) - w(3));
            end
            hh = line(ax, hx(:), hy(:), Color = [0.55 0.55 0.55], ...
                Tag = "pc-field-head", PickableParts = "none");
            app.sendToBottom(hh);
        end

        function drawNullclines(app)
            % The zero sets of the two plotted right-hand sides. The grid
            % finds the crossings and every vertex is then refined on the
            % true right-hand side, so a pole or a jump draws no line
            % (nullcline refinement in the P7b list of docs/SPEC.md).
            ax = app.Axes;
            [F, X, ~, S] = app.gridRhs(app.NullclineGrid, app.NullclineGrid);
            xs = linspace(app.Window(1), app.Window(2), app.NullclineGrid);
            ys = linspace(app.Window(3), app.Window(4), app.NullclineGrid);
            idx = [app.XIndex app.YIndex];
            colors = [0.85 0.33 0.10; 0.00 0.45 0.74];
            Z = cell(1, 2);
            for k = 1:2
                G = F(idx(k), :);
                if app.View == "map"
                    % Where the map leaves the variable unchanged.
                    G = G - S(idx(k), :);
                end
                Z{k} = reshape(G, size(X));
            end
            xy = nullclineLines(xs, ys, Z, @app.nullclineValues);
            for k = 1:2
                h = line(ax, xy{k}(:, 1), xy{k}(:, 2), Color = colors(k, :), ...
                    LineWidth = 1.2, Tag = "pc-nullcline", ...
                    UserData = app.Model.Variables(idx(k)), PickableParts = "none");
                app.sendToBottom(h);
            end
        end

        function v = nullclineValues(app, px, py, w)
            % The function of nullcline W (1 for the x variable, 2 for the
            % y variable) at the points (PX, PY), other variables at the
            % slice values, through the path of the grid; NaN where it is
            % not finite.
            m = numel(px);
            S = repmat(app.Slice, 1, m);
            S(app.XIndex, :) = px(:).';
            S(app.YIndex, :) = py(:).';
            F = phasecont.internal.rhsGaps(app.Model, S, app.Params);
            idx = [app.XIndex app.YIndex];
            row = reshape(idx(w), 1, []);
            lin = sub2ind(size(F), row, 1:m);
            v = F(lin).';
            if app.View == "map"
                v = v - S(lin).';
            end
        end

        function [F, X, Y, S] = gridRhs(app, nx, ny)
            % The right-hand side on an ny-by-nx grid of the plane, other
            % variables at the slice values, with NaN where it is not
            % finite. F and the grid states S are n-by-(nx*ny).
            xs = linspace(app.Window(1), app.Window(2), nx);
            ys = linspace(app.Window(3), app.Window(4), ny);
            [X, Y] = meshgrid(xs, ys);
            S = repmat(app.Slice, 1, numel(X));
            S(app.XIndex, :) = X(:).';
            S(app.YIndex, :) = Y(:).';
            F = phasecont.internal.rhsGaps(app.Model, S, app.Params);
        end

        function sendToBottom(app, h)
            ax = app.Axes;
            kids = ax.Children;
            ax.Children = [kids(kids ~= h); h];
        end

        % ---- controls ----

        function buildUi(app)
            % Build the controls and the axes into the plane panel of the
            % Studio window. The three tables go to the Parameters, Slice and
            % Points panels. The controls keep the rows and columns that the
            % 1.0.2 window had; the rows of the tables have height 0.
            host = app.Studio.claim("Plane", app);
            root = host.Grid;
            root.ColumnWidth = {app.Studio.sideWidth(), "1x"};
            left = uigridlayout(root, [18 2]);
            left.Layout.Row = 1;
            left.Layout.Column = 1;
            left.ColumnWidth = {70, "1x"};
            left.RowHeight = [repmat({22}, 1, 11), {0}, {0}, {22}, {0}, {28}, {0}, {app.StatusHeight}];
            left.Padding = [2 2 2 2];
            left.RowSpacing = 3;
            left.Scrollable = "on";
            ui = struct();

            ui.XDrop = uidropdown(left, ValueChangedFcn = @(~, ~) app.onAxesChanged());
            place(uilabel(left, Text = "x axis"), 1, 1);
            place(ui.XDrop, 1, 2);
            ui.YDrop = uidropdown(left, ValueChangedFcn = @(~, ~) app.onAxesChanged());
            place(uilabel(left, Text = "y axis"), 2, 1);
            place(ui.YDrop, 2, 2);
            ui.TField = uieditfield(left, "text", ...
                ValueChangedFcn = @(~, ~) app.onTChanged());
            ui.TLabel = uilabel(left, Text = "T");
            place(ui.TLabel, 3, 1);
            place(ui.TField, 3, 2);
            ui.DirDrop = uidropdown(left, Items = {'Forward', 'Backward', 'Both'}, ...
                ValueChangedFcn = @(~, ~) app.onDirection());
            place(uilabel(left, Text = "Direction"), 4, 1);
            place(ui.DirDrop, 4, 2);
            ui.ModeDrop = uidropdown(left, Items = {'Integrate', 'Equilibrium'}, ...
                ValueChangedFcn = @(~, ~) app.onClickMode());
            place(uilabel(left, Text = "Click"), 5, 1);
            place(ui.ModeDrop, 5, 2);
            % One row for each range (from, to), so the z axis list and
            % the z range fit above the slice table, which stays in row 13.
            ranges = {"x", 6, "XLo", "XHi", "pc-x-range"; ...
                "y", 7, "YLo", "YHi", "pc-y-range"};
            for k = 1:2
                row = uigridlayout(left, [1 3]);
                row.ColumnWidth = {"1x", 22, "1x"};
                row.Padding = [0 0 0 0];
                row.ColumnSpacing = 2;
                place(row, ranges{k, 2}, 2);
                place(uilabel(left, Text = ranges{k, 1} + " from"), ranges{k, 2}, 1);
                ui.(ranges{k, 3}) = uieditfield(row, "numeric", ...
                    ValueChangedFcn = @(~, ~) app.onWindowChanged());
                uilabel(row, Text = "to", HorizontalAlignment = "center");
                ui.(ranges{k, 4}) = uieditfield(row, "numeric", ...
                    ValueChangedFcn = @(~, ~) app.onWindowChanged());
            end
            ui.ZDrop = uidropdown(left, Items = {char(app.NoZ)}, Tag = "pc-z-axis", ...
                ValueChangedFcn = @(~, ~) app.onZAxis());
            place(uilabel(left, Text = "z axis"), 8, 1);
            place(ui.ZDrop, 8, 2);
            zrow = uigridlayout(left, [1 3]);
            zrow.ColumnWidth = {"1x", 22, "1x"};
            zrow.Padding = [0 0 0 0];
            zrow.ColumnSpacing = 2;
            place(zrow, 9, 2);
            place(uilabel(left, Text = "z from"), 9, 1);
            ui.ZLo = uieditfield(zrow, "numeric", Tag = "pc-z-from", ...
                ValueChangedFcn = @(~, ~) app.onZWindowChanged());
            uilabel(zrow, Text = "to", HorizontalAlignment = "center");
            ui.ZHi = uieditfield(zrow, "numeric", Tag = "pc-z-to", ...
                ValueChangedFcn = @(~, ~) app.onZWindowChanged());
            ui.FieldBox = uicheckbox(left, Text = "Direction field", ...
                ValueChangedFcn = @(~, ~) app.onField());
            place(ui.FieldBox, 10, [1 2]);
            ui.NullBox = uicheckbox(left, Text = "Nullclines", ...
                ValueChangedFcn = @(~, ~) app.onNullclines());
            place(ui.NullBox, 11, [1 2]);
            ui.AutoBox = uicheckbox(left, Text = "Find equilibria", Tag = "pc-auto-box", ...
                ValueChangedFcn = @(~, ~) app.onAutoBox());
            place(ui.AutoBox, 14, [1 2]);
            pointsGrid = uigridlayout(host.Points, [1 1], Padding = [4 4 4 4]);
            ui.AutoTable = uitable(pointsGrid, ColumnEditable = false, Tag = "pc-auto-table", ...
                ColumnName = {'x', 'y', 'Type'}, RowName = {}, ...
                ColumnWidth = {70, 70, 'auto'}, ...
                CellSelectionCallback = @(~, ev) app.guard(@() app.onPointRow(ev)));
            paramGrid = uigridlayout(host.Parameters, [1 1], Padding = [4 4 4 4]);
            ui.ParamTable = uitable(paramGrid, ColumnEditable = [false true], ...
                ColumnName = {'Parameter', 'Value'}, RowName = {}, ...
                CellEditCallback = @(src, ev) app.onParamEdited(src, ev));
            % The slice table sits in row 13 of its own grid, as it did in the
            % 1.0.2 controls; the rows above it have height 0.
            sliceGrid = uigridlayout(host.Slice, [13 2], Padding = [4 4 4 4]);
            sliceGrid.RowHeight = [repmat({0}, 1, 12), {"1x"}];
            sliceGrid.RowSpacing = 0;
            ui.SliceTable = uitable(sliceGrid, ColumnEditable = [false true], ...
                ColumnName = {'Slice', 'Value'}, RowName = {}, ...
                CellEditCallback = @(src, ev) app.onSliceEdited(src, ev));
            place(ui.SliceTable, 13, [1 2]);
            buttons = uigridlayout(left, [1 3]);
            buttons.Padding = [0 0 0 0];
            place(buttons, 16, [1 2]);
            ui.Clear = uibutton(buttons, Text = "Clear", ...
                ButtonPushedFcn = @(~, ~) app.onClear());
            ui.Save = uibutton(buttons, Text = "Save", Tooltip = "Save session", ...
                ButtonPushedFcn = @(~, ~) app.onSave());
            ui.Open = uibutton(buttons, Text = "Open", Tooltip = "Open session", ...
                ButtonPushedFcn = @(~, ~) app.onOpen());
            ui.Note = uilabel(left, Text = "", WordWrap = "on", VerticalAlignment = "top");
            place(ui.Note, 17, [1 2]);
            ui.Status = uilabel(left, Text = "", WordWrap = "on", VerticalAlignment = "top", ...
                FontWeight = "bold", Tooltip = "");
            place(ui.Status, 18, [1 2]);
            ui.Left = left;

            % The axes sit in the 2D tab; the 3D view moves them to the 3D tab.
            host.Tab3D.RowHeight = {"1x", 26};
            ui.Hint3D = uilabel(host.Tab3D, Text = "Choose a z axis in the controls to see the 3D view.", ...
                Tag = "pc-3d-hint", HorizontalAlignment = "center");
            ui.Hint3D.Layout.Row = 1;
            bar3 = uigridlayout(host.Tab3D, [1 2], Padding = [0 0 0 0]);
            bar3.Layout.Row = 2;
            bar3.ColumnWidth = {"1x", 100};
            ui.PopOut = uibutton(bar3, Text = "Pop out", Tag = "pc-pop-out", Enable = "off", ...
                Tooltip = "Copy the 3D view into its own figure", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.popOut()));
            ui.PopOut.Layout.Column = 2;
            ui.Grid2 = host.Tab2D;
            ui.Grid3 = host.Tab3D;
            ui.Tabs = host.Tabs;
            host.Tabs.SelectionChangedFcn = @(~, ev) app.onPlaneTab(ev);

            ax = uiaxes(host.Tab2D);
            ax.NextPlot = "add";
            ax.Box = "on";
            grid(ax, "on");
            ax.Interactions = [];
            ax.Toolbar.Visible = "off";
            ax.ButtonDownFcn = @(~, ~) app.onClick();

            app.Ui = ui;
            app.Axes = ax;
            app.Studio.applyLayout();
        end

        function dropStudio(app)
            % Leave the Studio window: close it when the plane opened it,
            % else give the plane panel back to its notes.
            st = app.Studio;
            own = app.OwnsStudio;
            app.Studio = [];
            if isempty(st) || ~isvalid(st)
                return
            end
            if own
                st.unregister("Plane", app);
                delete(st);
            else
                st.release("Plane", app);
            end
        end

        function refreshControls(app)
            % Put the state of the app into the controls. Setting a Value
            % in code does not call the callbacks.
            ui = app.Ui;
            m = app.Model;
            vars = cellstr(m.Variables);
            ui.XDrop.Items = vars;
            ui.XDrop.Value = vars{app.XIndex};
            ui.YDrop.Items = vars;
            ui.YDrop.Value = vars{app.YIndex};
            if isempty(app.T)
                ui.TField.Value = '';
            else
                ui.TField.Value = sprintf('%.12g', app.T);
            end
            ui.DirDrop.Value = char(app.Direction);
            ui.ModeDrop.Value = char(app.ClickMode);
            ui.XLo.Value = app.Window(1);
            ui.XHi.Value = app.Window(2);
            ui.YLo.Value = app.Window(3);
            ui.YHi.Value = app.Window(4);
            % The z axis list: (none) and the variables off the x and y axes.
            canZ = app.View == "ode" && numel(vars) >= 3;
            zNames = vars(setdiff(1:numel(vars), [app.XIndex app.YIndex], "stable"));
            ui.ZDrop.Items = [{char(app.NoZ)}, zNames(:).'];
            if app.ZIndex > 0
                ui.ZDrop.Value = vars{app.ZIndex};
            else
                ui.ZDrop.Value = char(app.NoZ);
            end
            ui.ZDrop.Enable = canZ;
            if canZ
                ui.ZDrop.Tooltip = "Choose a variable for a 3D view; (none) gives the 2D view.";
            else
                ui.ZDrop.Tooltip = "The 3D view needs an ODE with three or more variables.";
            end
            ui.ZLo.Value = app.ZWindow(1);
            ui.ZHi.Value = app.ZWindow(2);
            ui.ZLo.Enable = app.ZIndex > 0;
            ui.ZHi.Enable = app.ZIndex > 0;
            ui.FieldBox.Value = app.FieldOn;
            ui.NullBox.Value = app.NullclinesOn;
            ui.AutoBox.Value = app.EquilibriaOn;
            auto = m.Autonomous;
            ode = app.View == "ode";
            if ode
                ui.TLabel.Text = 'T';
            else
                ui.TLabel.Text = 'N';
            end
            ui.DirDrop.Enable = ode;
            ui.XDrop.Enable = app.View ~= "cobweb";
            ui.YDrop.Enable = app.View ~= "cobweb";
            ui.FieldBox.Enable = ode && auto;
            ui.NullBox.Enable = app.View ~= "cobweb" && auto && app.ZIndex == 0;
            if app.ZIndex > 0
                ui.NullBox.Text = 'Nullclines (not in 3D)';
            else
                ui.NullBox.Text = 'Nullclines';
            end
            ui.AutoBox.Enable = app.autoApplicable();
            if app.View == "cobweb"
                ui.AutoBox.Text = 'Find equilibria (not on a cobweb)';
            elseif ~auto
                ui.AutoBox.Text = 'Find equilibria (model uses t)';
            elseif app.View == "map"
                ui.AutoBox.Text = 'Find fixed points';
            else
                ui.AutoBox.Text = 'Find equilibria';
            end
            ui.ParamTable.Data = table(m.Parameters(:), app.Params(:), ...
                VariableNames = {'Parameter', 'Value'});
            others = setdiff(1:numel(vars), [app.XIndex app.YIndex], "stable");
            sliceNames = m.Variables(others);
            sliceValues = app.Slice(others);
            ui.SliceTable.Data = table(sliceNames(:), sliceValues(:), ...
                VariableNames = {'Slice', 'Value'});
            hasSlice = ~isempty(others);
            ui.SliceTable.Visible = hasSlice;
            app.Studio.setSliceRoom(hasSlice);
            app.selectPlaneTab();
            ui.Note.Text = char(strjoin(app.Notes, newline));
            ui.Status.Text = char(app.Status);
            ui.Status.Tooltip = char(app.Status);
            app.fitRows();
        end

    end

    methods (Hidden)
        function g = controlGrid(app)
            % The grid of the control column (for tests of the layout).
            g = app.Ui.Left;
        end

        function fitRows(app)
            % Size the note and status rows of the control column to their
            % text, so the column needs no scroll bar when the text is short.
            % Studio calls this when the width of the column changes.
            if ~isfield(app.Ui, "Left") || ~isvalid(app.Ui.Left)
                return
            end
            chars = max(12, floor(app.Studio.sideWidth() / 7.5));
            rh = app.Ui.Left.RowHeight;
            rh{17} = textHeight(strjoin(app.Notes, newline), chars, 0);
            rh{18} = textHeight(app.Status, chars, 34);
            app.Ui.Left.RowHeight = rh;
        end
    end

    methods (Access = private)

        % ---- callbacks ----

        function guard(app, action)
            % Run a callback body. A failure goes to the status line and
            % the controls go back to the state of the app. A window that was
            % closed during the callback leaves nothing to report to.
            try
                action();
            catch err
                if ~isvalid(app)
                    return
                end
                app.refreshControls();
                app.report(err);
            end
        end

        function onClick(app)
            cp = app.Axes.CurrentPoint;
            if app.ZIndex > 0
                % A press in the 3D view may start a rotation. Remember the
                % ray and the pointer; the release decides.
                app.Press = struct("Ray", cp, "Pixel", app.pointerPixel());
                app.Figure.WindowButtonUpFcn = @(~, ~) app.onRelease();
                return
            end
            app.guard(@() app.clickAt(cp(1, 1), cp(1, 2)));
        end

        function onRelease(app)
            % The release after a press in the 3D view: a click when the
            % pointer stayed within 4 pixels, else a rotation.
            if isempty(app.Figure) || ~isvalid(app.Figure)
                return
            end
            app.Figure.WindowButtonUpFcn = [];
            moved = norm(app.pointerPixel() - app.Press.Pixel);
            if app.ZIndex > 0 && moved <= 4
                ray = app.Press.Ray;
                app.guard(@() app.clickRay(ray));
            end
        end

        function p = pointerPixel(app)
            % The pointer position in the figure, in pixels; [0 0] when the
            % figure does not report it (a click then counts as a click).
            p = [0 0];
            try
                p = double(app.Figure.CurrentPoint(1, 1:2));
            catch
            end
        end

        function onZAxis(app)
            app.guard(@() app.setZAxis(string(app.Ui.ZDrop.Value)));
        end

        function onZWindowChanged(app)
            ui = app.Ui;
            app.guard(@() app.setZWindow([ui.ZLo.Value ui.ZHi.Value]));
        end

        function onAxesChanged(app)
            app.guard(@() app.setAxes(string(app.Ui.XDrop.Value), ...
                string(app.Ui.YDrop.Value)));
        end

        function onTChanged(app)
            text = strtrim(string(app.Ui.TField.Value));
            if text == ""
                app.guard(@() app.setT([]));
            else
                app.guard(@() app.setT(str2double(text)));
            end
        end

        function onDirection(app)
            app.guard(@() app.setDirection(string(app.Ui.DirDrop.Value)));
        end

        function onClickMode(app)
            app.guard(@() app.setClickMode(string(app.Ui.ModeDrop.Value)));
        end

        function onField(app)
            app.guard(@() app.showField(logical(app.Ui.FieldBox.Value)));
        end

        function onNullclines(app)
            app.guard(@() app.showNullclines(logical(app.Ui.NullBox.Value)));
        end

        function onTheme(app)
            app.guard(@() app.redrawForTheme());
        end

        function onAutoBox(app)
            app.guard(@() app.showEquilibria(logical(app.Ui.AutoBox.Value)));
        end

        function onWindowChanged(app)
            ui = app.Ui;
            app.guard(@() app.setWindow([ui.XLo.Value ui.XHi.Value ...
                ui.YLo.Value ui.YHi.Value]));
        end

        function onParamEdited(app, src, ev)
            row = ev.Indices(1);
            name = string(src.Data.Parameter(row));
            app.guard(@() app.setParameter(name, ev.NewData));
        end

        function onSliceEdited(app, src, ev)
            row = ev.Indices(1);
            name = string(src.Data.Slice(row));
            app.guard(@() app.setSlice(name, ev.NewData));
        end

        function onClear(app)
            app.clear();
        end

        function onSave(app)
            [f, d] = uiputfile("*.json", "Save session", "session.pcsession.json");
            figure(app.Figure);
            if isequal(f, 0)
                return
            end
            app.guard(@() app.saveSession(fullfile(d, f)));
        end

        function onOpen(app)
            [f, d] = uigetfile("*.json", "Open session");
            figure(app.Figure);
            if isequal(f, 0)
                return
            end
            app.guard(@() app.openSession(fullfile(d, f)));
        end
    end

end

function h = textHeight(text, chars, minimum)
% Pixel height of TEXT wrapped at CHARS characters a line, 17 px a line,
% or 0 for empty text when MINIMUM is 0.
text = string(text);
if strlength(text) == 0 && minimum == 0
    h = 0;
    return
end
lines = splitlines(text);
n = sum(max(1, ceil(strlength(lines) / chars)));
h = max(minimum, 17 * n + 6);
end

function c = inkOf(ax)
% Black on a light axes background and white on a dark one, for the marks
% that the app draws in one strong color (equilibrium markers, eigenvector
% lines, the graph of a cobweb).
bg = ax.Color;
if isnumeric(bg) && numel(bg) == 3 && mean(bg) < 0.5
    c = [1 1 1];
else
    c = [0 0 0];
end
end

function place(component, row, col)
% Put a component in a grid cell.
component.Layout.Row = row;
component.Layout.Column = col;
end

function [r, notes] = rangeFrom(o, lo, hi, notes)
% The range [lo hi] from two @ options, or [] with a note when it is not
% usable. Nothing is returned when neither option is set.
r = [];
hasLo = isfield(o, lo);
hasHi = isfield(o, hi);
if ~hasLo && ~hasHi
    return
end
if hasLo && hasHi
    a = str2double(o.(lo));
    b = str2double(o.(hi));
    if isfinite(a) && isfinite(b) && a < b
        r = [a b];
        return
    end
end
notes(end+1, 1) = "@ " + lo + " and @ " + hi + " need two numbers with " + lo ...
    + " < " + hi + "; using the default range.";
end

function xy = nullclineLines(xs, ys, Z, evalAt)
% The zero lines of the two arrays Z{1} and Z{2} on the grid XS by YS, as a
% 1-by-2 cell of N-by-2 arrays, one polyline after the other with NaN rows
% between them. contourc finds the candidate crossings and every vertex is
% refined on the true function (nullcline refinement in the P7b list of
% docs/SPEC.md).
% EVALAT(PX, PY, W) returns the function W (1 or 2) at the points (PX, PY),
% NaN where it is not finite.
raw = cell(1, 2);
for k = 1:2
    raw{k} = contourLines(xs, ys, Z{k});
end
xy = refineVertices(xs, ys, Z, raw, evalAt);
end

function xy = contourLines(xs, ys, Z)
% The vertices of the zero level of Z, polylines separated by NaN rows.
xy = [NaN NaN];
try
    C = contourc(xs, ys, Z, [0 0]);
catch
    return
end
parts = {};
k = 1;
while k < size(C, 2)
    len = C(2, k);
    parts{end+1} = [C(:, k+1:k+len).'; NaN NaN]; %#ok<AGROW>
    k = k + len + 1;
end
if ~isempty(parts)
    xy = vertcat(parts{:});
end
end

function out = refineVertices(xs, ys, Z, raw, evalAt)
% Moves every vertex to the root of the true function on its grid edge, or
% turns it into a break of the polyline when the edge holds a pole or a
% jump. contourc puts each vertex on a grid line (a vertex on a node is on
% two). The edge has the nodes a and b, where the function has opposite
% signs. K = 34 bisection steps shrink the bracket to h * 2^-34 = 5.8e-11 h,
% which is below 1e-12 of the window since h = W / 100. Each step is one
% batch evaluation of all vertices of both curves.
%
% The test that tells a root from a pole or a jump is the trend of
% M_k = max(|f(lo_k)|, |f(hi_k)|), the larger end value of the bracket after
% step k (M_0 is the larger end value of the edge). Bisection halves the
% bracket, so for a function that is linear on the bracket M_k halves too:
% with d the distance of the root to the farther end, M_k = |f'| d and
% |f'| L_k / 2 <= M_k <= |f'| L_k for the bracket length L_k = h 2^-k, so
% M_(k+m) / M_k <= 2^-m / (1/2) = 2^(1-m). At a pole both end values only
% grow (each end moves toward the pole), and at a jump they stay at the
% one-sided limits, so neither passes. A vertex is kept when the last
% NSTEP steps show the halving, M_K <= RHO * M_(K-NSTEP) with
% RHO = 2^(2-NSTEP) (the linear bound with a factor 2 for curvature and
% rounding), or when the end values are already below RATIO times M_0: a
% root whose M_k has reached the rounding noise of f (or the spacing of
% doubles in the coordinate) stops halving, and a residual that small
% against the cell shifts a jump or a pole by less than RATIO of a cell
% anyway. A vertex on a node is kept when the value there is zero or at
% most RATIO times the largest neighbouring value.
K = 34;
NSTEP = 8;
RHO = 2^(2 - NSTEP);
RATIO = 1e-6;
TOL = 1e-9;                 % of a cell: a vertex this close is on the line
nx = numel(xs);
ny = numel(ys);
hx = xs(2) - xs(1);
hy = ys(2) - ys(1);
Zall = cat(3, Z{1}, Z{2});
rows = cell(1, 2);
for k = 1:2
    rows{k} = find(isfinite(raw{k}(:, 1)));
end
P = [raw{1}(rows{1}, :); raw{2}(rows{2}, :)];
W = [ones(numel(rows{1}), 1); 2 * ones(numel(rows{2}), 1)];
n = size(P, 1);
fx = (P(:, 1) - xs(1)) / hx;
fy = (P(:, 2) - ys(1)) / hy;
ix = min(max(round(fx), 0), nx - 1);
iy = min(max(round(fy), 0), ny - 1);
dx = abs(fx - ix);
dy = abs(fy - iy);
node = dx <= TOL & dy <= TOL;
vert = ~node & dx < dy;          % on a vertical grid line: the edge runs in y
horz = ~node & ~vert;
% Edge end nodes (column i, row j) of every vertex; a node has a = b.
i0 = ix + 1;
j0 = iy + 1;
i1 = i0;
j1 = j0;
j0(vert) = min(max(floor(fy(vert)) + 1, 1), ny - 1);
j1(vert) = j0(vert) + 1;
i0(horz) = min(max(floor(fx(horz)) + 1, 1), nx - 1);
i1(horz) = i0(horz) + 1;
ia = sub2ind(size(Zall), j0, i0, W);
ib = sub2ind(size(Zall), j1, i1, W);
fa = Zall(ia);
fb = Zall(ib);
keep = false(n, 1);
% A vertex on a node: zero there, or small against the neighbours.
iN = find(node);
if ~isempty(iN)
    Zp = NaN(ny + 2, nx + 2, 2);
    Zp(2:end-1, 2:end-1, :) = Zall;
    nb = NaN(numel(iN), 4);
    shifts = [1 0; -1 0; 0 1; 0 -1];
    for q = 1:4
        nb(:, q) = abs(Zp(sub2ind(size(Zp), j0(iN) + 1 + shifts(q, 1), ...
            i0(iN) + 1 + shifts(q, 2), W(iN))));
    end
    z = abs(fa(iN));
    keep(iN) = z == 0 | z <= RATIO * max(nb, [], 2, "omitnan");
    P(iN, 1) = xs(i0(iN));
    P(iN, 2) = ys(j0(iN));
end
% An edge with a zero at an end node: the vertex is that node.
edge = ~node;
zA = edge & fa == 0;
zB = edge & ~zA & fb == 0;
P(zA, 1) = xs(i0(zA));  P(zA, 2) = ys(j0(zA));
P(zB, 1) = xs(i1(zB));  P(zB, 2) = ys(j1(zB));
keep(zA | zB) = true;
% The remaining edges: bisection on the true function.
b = find(edge & ~zA & ~zB & isfinite(fa) & isfinite(fb));
if ~isempty(b)
    Ax = xs(i0(b)).';  Ay = ys(j0(b)).';
    Dx = xs(i1(b)).' - Ax;  Dy = ys(j1(b)).' - Ay;
    Ax = Ax(:);  Ay = Ay(:);  Dx = Dx(:);  Dy = Dy(:);
    wb = W(b);
    sa = sign(fa(b));
    ne = numel(b);
    fl = fa(b);                  % f at the end of the bracket with sign sa
    fh = fb(b);                  % f at the other end
    Mk = zeros(ne, K + 1);       % column k + 1 holds M_k
    Mk(:, 1) = max(abs(fl), abs(fh));
    lo = zeros(ne, 1);
    hi = ones(ne, 1);
    s = 0.5 * ones(ne, 1);
    alive = true(ne, 1);
    for step = 1:K
        a = find(alive);
        if isempty(a)
            break
        end
        s(a) = (lo(a) + hi(a)) / 2;
        v = evalAt(Ax(a) + Dx(a) .* s(a), Ay(a) + Dy(a) .* s(a), wb(a));
        v = v(:);
        bad = ~isfinite(v);
        alive(a(bad)) = false;
        same = sign(v) == sa(a);
        up = same & ~bad;
        dn = ~same & ~bad;
        lo(a(up)) = s(a(up));
        fl(a(up)) = v(up);
        hi(a(dn)) = s(a(dn));
        fh(a(dn)) = v(dn);
        Mk(a, step + 1) = max(abs(fl(a)), abs(fh(a)));
    end
    halved = Mk(:, K + 1) <= RHO * Mk(:, K + 1 - NSTEP);
    small = Mk(:, K + 1) <= RATIO * Mk(:, 1);
    ok = alive & (halved | small);
    P(b(ok), 1) = Ax(ok) + Dx(ok) .* s(ok);
    P(b(ok), 2) = Ay(ok) + Dy(ok) .* s(ok);
    keep(b(ok)) = true;
end
P(~keep, :) = NaN;
out = cell(1, 2);
at = 0;
for k = 1:2
    xy = raw{k};
    r = rows{k};
    xy(r, :) = P(at + (1:numel(r)), :);
    at = at + numel(r);
    % One NaN row between polylines.
    gap = isnan(xy(:, 1));
    drop = gap & [false; gap(1:end-1)];
    xy(drop, :) = [];
    out{k} = xy;
end
end

function view = viewFor(m)
% The view the app shows for the model M: "ode", "map" or "cobweb"
% (SPEC 8z). Raises the refusal for a model the app cannot show.
n = numel(m.Variables);
if m.IsMap
    if n >= 2
        view = "map";
        return
    end
    if ~m.Autonomous
        error("phasecont:app:nonAutonomous", ...
            "The cobweb view needs a map that does not use t.");
    end
    view = "cobweb";
    return
end
if n < 2
    error("phasecont:app:needTwoStates", ...
        "A phase plane needs a model with at least two variables.");
end
view = "ode";
end

function ok = isIterateCount(v, maxN)
% True when V is a whole number of iterates from 1 to maxN.
ok = isnumeric(v) && isreal(v) && isscalar(v) && isfinite(v) ...
    && v == round(v) && v >= 1 && v <= maxN;
end

function msg = cobwebOnlyText()
% The refusal text for the direction field and the nullclines in the
% cobweb view.
msg = "The cobweb view draws no direction field or nullclines. The fixed " ...
    + "points lie where the graph crosses the diagonal.";
end

function word = statusWord(pt, stable)
% The word of a click status: the classification decides (SPEC 8ac), so a
% center or a point with a zero eigenvalue is "marginal (non-hyperbolic)", not
% "unstable". STABLE is the answer from the eigenvalues, used only when
% classify refuses the point.
c = classifyOrEmpty(pt);
if isempty(c)
    if stable
        word = "stable";
    else
        word = "unstable";
    end
elseif ~c.Hyperbolic
    word = "marginal (non-hyperbolic)";
elseif c.Stable
    word = "stable";
else
    word = "unstable";
end
end

function c = classifyOrEmpty(pt)
% The classify struct of a Point, or [] when classify refuses it.
try
    c = pt.classify();
catch err
    if err.identifier ~= "phasecont:point:noJacobian"
        rethrow(err)
    end
    c = [];
end
end

function plainNumbers(varargin)
% Refuses text in a place that takes numbers. An arguments block turns a
% char into its character codes, so the check runs before the value is used.
for k = 1:numel(varargin)
    if ischar(varargin{k}) || isstring(varargin{k})
        error("phasecont:app:badValue", "A number is needed, not text.");
    end
end
end
