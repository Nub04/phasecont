classdef PhasePlane < handle
    % An interactive phase plane of a model, in a uifigure.
    % The plane is a panel of phasecont.app.Studio. This command opens a
    % Studio window with only the plane live.
    %
    %   app = phasecont.app.PhasePlane(m)
    %   app = phasecont.app.PhasePlane("diagram.pcsession.json")
    %   app = phasecont.app.PhasePlane(m, Visible = "off")
    %
    % With Visible = "off" the window is built and not shown, for scripts
    % and tests; the default is "on".
    %
    % M is a phasecont.Model: an ODE (one variable gives the phase line
    % below; a delay model with one variable gets an empty plane and is
    % used from the Run tab), or a map (see the map views below). A session file is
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
    %   @ axes=3d     XPP's 3D plot: the window is then xmin..xmax and
    %                 ymin..ymax, the z range of the variable of @ zp is
    %                 zmin..zmax, and xlo..yhi (XPP's view of the projected
    %                 plot) are not used. Without axes=3d, xmin..zmax are not
    %                 used. A note says so in both cases.
    %   @ total       the integration length T, or on a map the number of
    %                 iterates N; XPPAUT reads a longer name that starts
    %                 with total, such as totaltime, in the same way. Without
    %                 it an ODE runs with T = 20, which the box shows and
    %                 marks "(default)". The field N of a map is empty in a
    %                 window that a script opens, and a click asks for a
    %                 value instead of running; a map opened in the window
    %                 (editor, file or example) gets N = 100 in that field.
    %   @ meth, dt, bound
    %                 not used. The app integrates with the Dormand-Prince
    %                 5(4) pair, or iterates a map one step at a time, and a
    %                 note says so. On a map the note names dt, bound,
    %                 bounds and any meth that does not start with d.
    % The view range only changes the display. Each integration uses
    % Hmax = T/500 so the drawn lines stay smooth, and T/2000 for a model
    % that uses t, so that a short pulse is not stepped over.
    %
    % A model that uses t integrates with t running from 0 to T (Forward),
    % 0 to -T (Backward) or both. Branches loaded from a
    % session go to the diagram of the Run panel (Items holds the runs of
    % the plane only), and saveSession writes them again with the runs. A
    % session file also holds each view setting that differs from how the
    % model opens (T, direction, axes, window, arrows, nullclines,
    % parameters, slice, slider rows, Max steps, click mode; the z axis of
    % a 3D view is not kept). The button
    % Open asks first when the diagram has branches that are in no saved
    % session; openSession does not ask.
    %
    % Start values and Run. The row under the plot has one field per plotted
    % variable; the other variables are in the Slice table. Run integrates
    % (or iterates) from all of them. An empty field means "not given": what
    % needs that value raises phasecont:app:missingInitial with the name, and
    % nothing is replaced by 0. A click does not change the fields.
    %
    % T. The box takes a positive number; the buttons beside it halve and
    % double it. A change in the box or by a button computes the runs on
    % screen again from their own start states. setT leaves them as they are.
    %
    % Opening picture. A model that reaches the plane from the editor
    % (Check, Open file, Open in plane) opens with the arrows and the
    % nullclines on, the equilibria marked and one run from the initial
    % values. A value that is not given is asked for by name; the run is
    % then made with the button Run, or by Check once the value is in the
    % editor. The constructor, Studio.openModel and openSession draw no run.
    % When a model is typed or opened, and its file sets no window, the
    % window holds what counts: a run that settles in full, any other one
    % up to twice the start window, and equilibria of a box ten times as
    % wide when the window stays at most five times as long. A run settles
    % when its extent is at most twice the extent without its last quarter
    % of the time. An axis on which everything, zero counted, lies inside a
    % tenth of it narrows to that. Reset gives this window.
    % An edit of initial values only makes the opening run again from the
    % new values; Reset then gives this window only while it holds the new
    % start. The first click on the 3D tab fits the z range in the same way.
    %
    % A model edit that keeps the variables and the kind (ODE or map)
    % computes each run again from its own start point, over its own time
    % span, and solves the equilibria again. The window, axes, T, view and
    % slider rows stay; a value that the edit changed wins. Other variables
    % or the other kind remove the runs, and the status says how many.
    %
    % Fill runs 16 starts from a 4 by 4 grid inside the window (ODE plane).
    % Reset puts back the parameters, start values, T and direction the
    % plane opened with, and its window when the axes and coordinates are
    % still those of then, and draws the opening picture again.
    %
    % Points. Each marked point has a name (P1, P2, ...) on the plot, in the
    % points table and in the trace-determinant view. The line under the
    % plot says what the colors and marks of the present view mean. A click
    % on a marked equilibrium (within 8 pixels) picks it and starts no run,
    % and the pick stays while a slider or a table moves a parameter. The
    % button Manifolds under More draws the stable and unstable
    % manifolds of a picked saddle.
    %
    % Runs. In the 2D view an arrow head on each run shows the way t
    % increases. Continue, beside Run, goes on the last runs for another T.
    % Hold, under More, keeps the curves shown now in a faded color while
    % parameters change; a second press releases them.
    %
    % More. "Angle x, y" draws a variable as an angle, from 0 to 2 pi or
    % from -pi to pi, and is refused when the right-hand side changes as the
    % variable grows by 2 pi. "Section" marks where the runs cross a value of
    % a variable (up, down or both), or, for a model that uses t, the states
    % every period P. "Save picture" writes the plot, or the bifurcation
    % diagram, to a png, pdf or jpg file. Graphics tags: pc-wrap-x,
    % pc-wrap-y, pc-section-cut, pc-section-value, pc-section (the marks;
    % UserData has their times T and states X), pc-save-picture.
    %
    % Edits. A parameter edited in the table computes the runs on screen
    % again with the new value and solves the equilibria found by click from
    % their old points; one that Newton's method no longer finds is dropped,
    % and the status says how many. setParameter instead removes the
    % trajectories and equilibria, because they belong to the old values.
    % Both redraw the field and the nullclines.
    %
    % Sliders (phasecont.app.SliderStrip). Rows under the start row move a
    % parameter, an initial value or T while the plot follows. A parameter
    % acts as an edit in the table; an initial value computes the run from
    % the start values again. The button Diagram of a parameter row follows
    % the picked equilibrium over the range of the slider, both ways; with
    % none in the window it looks in a box ten times as large.
    %
    % Time tab (phasecont.app.TimeView). The variables of the runs against
    % t (n on a map). A one-variable ODE opens on it. The button Pop out
    % above the plot (on the 3D tab: below it) copies the plot that is shown;
    % popOut copies the plane.
    %
    % Fit. The button sets the window (and the z range) to the runs and
    % equilibria on screen with a margin of 5%. A run that has not settled,
    % or that stopped early, counts only until it leaves a box ten times as
    % wide as the window the model opens with, widened to the start of every
    % run, every clicked point and the state that a diagram click marked. The
    % data and the curve of the Fit tab count too. An equilibrium of the search
    % counts when it lies outside the margin of the rest. A point of a line of
    % equilibria does not count: each window holds other ones. So a second
    % press keeps the window.
    %
    % Phase line. An ODE with one variable draws x across and x' up: the
    % graph of the right-hand side (not for a model that uses t), the zero
    % line with an arrow in each interval between two zeros, the equilibria
    % on it and the runs along it. A click starts at its
    % x value. There is no direction field, nullcline or guide grid.
    %
    % A map (x(t+1)=... or @ meth=discrete) opens one of two views.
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
    % 3D view. For an ODE with three or more variables, the z axis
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
    % Coordinates and grids (1.0.2). Coordinates = "euclidean" (default),
    % "polar", "cylindrical" or "spherical" says that the model is written in
    % those coordinates: the x, y and z axis variables are (r, theta),
    % (r, theta, z) or the spherical triple of Convention "math" (rho, theta
    % azimuth, phi polar) or "iso" (ISO 80000-2: r, theta polar, phi
    % azimuth), in radians. The plot is Cartesian, Window and ZWindow are
    % display ranges, clicks are display points, the direction field is
    % pushed forward through the Jacobian of the map, and the automatic search
    % also finds equilibria on the singular set (AutoSingular). Grid =
    % "none" (default), "polar", "cylindrical" or "spherical" draws a guide
    % grid on any model and ends the status of a click with its coordinates
    % in that system. Options of the constructor: Coordinates=, Convention=,
    % Grid=; methods setCoordinates, setGrid; session files keep them.
    %
    % Graphics tags: pc-trajectory, pc-start, pc-equilibrium-stable,
    % pc-equilibrium-unstable, pc-equilibrium-unknown, pc-eigenvector
    % (the eigenvectors of a 2D saddle, unit direction in UserData), pc-field,
    % pc-nullcline (one line per variable, with the variable name in
    % UserData; its vertices are refined on the true right-hand side, and
    % a pole or a jump draws no line), in the cobweb view pc-cobweb,
    % pc-cobweb-graph and pc-cobweb-diagonal, and on the phase line
    % pc-line-graph, pc-line-zero and pc-line-end (the end of a run). The
    % arrow head of a run is pc-run-head, a manifold pc-manifold and a held
    % curve pc-held-* after the tag it copies.
    % The automatic search uses pc-auto-equilibrium, pc-auto-label and the
    % table pc-auto-table; the ring of the picked point is pc-selected-point.
    % moveTo draws pc-moved-state (a diamond) and pc-moved-cycle. The point
    % names are pc-point-name, the line under the plot is pc-color-line and
    % the buttons Fill and Reset are pc-btn-fill and pc-btn-reset.
    %
    % Methods
    %   setCoordinates, setGrid,
    %   clickAt, clickAt3, clickRay, addTrajectory, findEquilibrium, setParameter, setSlice,
    %   setAxes, setWindow, setZAxis, setZWindow, setT, setDirection, setClickMode, showField,
    %   showNullclines, showEquilibria, selectPoint, moveTo, clear, saveSession, openSession, popOut, delete
    %
    % Properties (read only)
    %   Model, Items, Params, Slice, XIndex, YIndex, Window, T, Direction,
    %   ClickMode, Notes, Status, Figure, Axes, EquilibriaOn, AutoEquilibria, ZIndex, ZWindow,
    %   SearchCount, SelectedIndex, SelectedPoint, Coordinates, Convention, Grid,
    %   AutoSingular

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (SetAccess = private)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        % Trajectory, Point objects the app holds (the Branch objects of a loaded session go to the diagram), in the order
        % they were added or loaded.
        Items (1,:) cell = cell(1, 0)
        Params (:,1) double = zeros(0, 1)
        % The start state, one value per variable, NaN for one that is not
        % given. The entries of the plotted variables are what Run starts
        % from; the others hold the slice. startValues reads it.
        Slice (:,1) double = zeros(0, 1)
        XIndex (1,1) double = 1
        YIndex (1,1) double = 2
        % [xlo xhi ylo yhi] of the view
        Window (1,4) double = [-1 1 -1 1]
        % Integration length that the model or the user gave, or empty. An ODE
        % with no @ total then runs with DefaultT (runTime).
        T double {mustBeScalarOrEmpty} = []
        Direction (1,1) string = "Forward"
        ClickMode (1,1) string = "Integrate"
        Notes (:,1) string = strings(0, 1)
        Status (1,1) string = ""
    end

    properties (SetAccess = private, Transient)
        Axes = []
    end

    properties (SetAccess = private)
        % The equilibria (fixed points of a map) the app found by itself in the
        % window, the check box "Find equilibria", and the number
        % of searches it has run.
        AutoEquilibria (1,:) {mustBeA(AutoEquilibria, "phasecont.Point")} = phasecont.Point.empty
        EquilibriaOn (1,1) logical = false
        SearchCount (1,1) double = 0
        % The row of the Points list that the user picked (0 for none). It is
        % the start of the next run, and a ring in the axes shows it.
        SelectedIndex (1,1) double = 0
        % The variable on the z axis of the 3D view, or 0 for the 2D view,
        % and the range [zlo zhi] of that axis.
        ZIndex (1,1) double = 0
        ZWindow (1,2) double = [-1 1]
        % The coordinate system of the model (A) and the guide grid (B) of the
        % display. Window and ZWindow are display (Cartesian) ranges.
        Coordinates (1,1) string = "euclidean"
        Convention (1,1) string = "math"
        Grid (1,1) string = "none"
        % The equilibria on the singular set of the coordinates (the origin of
        % polar coordinates, the axis of cylindrical ones), found from the
        % display field. Fields Display, Jacobian, Eigenvalues, Type, Stable.
        AutoSingular (1,:) struct = repmat(struct("Display", [], "Jacobian", [], "Eigenvalues", [], "Type", "", "Stable", false), 1, 0)
        % The unclassified points of AutoSingular (rows of display x, y, z): the
        % field is zero there but its Jacobian limit is not shown to exist.
        % They are marked, listed and named in a note, with no type.
        RoughPoints (:,3) double = zeros(0, 3)
    end

    properties (Dependent, SetAccess = private)
        % The uifigure of the Studio window that holds the plane.
        Figure
        % The picked equilibrium (a phasecont.Point), or empty.
        SelectedPoint
    end

    properties (Constant, Hidden)
        % Pixels the type label of an automatic equilibrium sits right of and
        % above its point. The label is left and bottom aligned, so its lower
        % left corner is this far from the point, plus the two spaces of its
        % text. That is outside the orange selection ring (radius 8.5 pt
        % marker + 1.25 pt line, about 13 px) and the start dot (3 px) that
        % can share the point. The Margin of a text has no effect without a
        % box, so the offset is in the position. In a 3D view the label
        % moves up the z axis by LabelOffset3D of the z range instead.
        LabelOffset = 10
        LabelOffset3D = 0.07
        % The T of an ODE that sets no @ total.
        DefaultT = 20
        % The N of a map that the window itself filled in (MapDefault).
        DefaultN = 100
        % simulate's own MaxSteps, which the Max steps box shows while the
        % user types none.
        DefaultMaxSteps = 100000
    end

    properties (SetAccess = private, Hidden)
        % DefaultN on a map that was typed or opened in the window and sets
        % no @ total, else empty: scripts give their own N (runTime).
        MapDefault double {mustBeScalarOrEmpty} = []
        % The MaxSteps of the runs of the plane as the user typed it in the
        % Max steps box, or empty: then simulate's default applies.
        MaxSteps double {mustBeScalarOrEmpty} = []
    end

    properties (Hidden, Transient)
        % Called after each solve of rerunItems, where a callback of the
        % window can run; for the tests of an edit that comes in there.
        RerunHook = []
        % Called after the solve of a click run, where a callback of the
        % window can run; for the tests of a change that comes in there.
        ClickHook = []
        % Seconds one step of a slider drag may spend computing
        % trajectories. The rest are computed when the slider is let go.
        DragBudget (1,1) double = 0.08
    end

    properties (Access = private, Transient)
        Ui (1,1) struct = struct()
        % Counts the changes that make a rerun of the items stale.
        Generation (1,1) double = 0
        % Counts the fills, so that a second Fill during a fill ends the first.
        Fills (1,1) double = 0
        % The Studio window that holds the plane, and whether the plane made
        % it (the command phasecont.app.PhasePlane does).
        Studio = []
        OwnsStudio (1,1) logical = false
        OwnsModel (1,1) logical = false
        % The pair of variables that @ xp, @ yp and the @ xlo.. range name.
        OptionPair (1,2) double = [1 2]
        FieldOn (1,1) logical = false
        NullclinesOn (1,1) logical = false
        % "ode", "line" (an ODE with one variable), "delay" (a delay model
        % with one variable, drawn as an empty plane), "map" or "cobweb", from
        % the model.
        View (1,1) string = "ode"
        % The lines that drawBackground puts under the others, kept until the
        % drawing ends: one new order of the children costs less than one per line.
        BottomList = []
        BottomWait (1,1) logical = false
        % The wheel callback of the figure (updateColorLine).
        WheelFcn = []
        % The Time tab is drawn once for an edit of the parameters: TimeLater
        % while the edit draws the plane, TimeOwed while the tab waits for it.
        TimeLater (1,1) logical = false
        TimeOwed (1,1) logical = false
        % True while the axes are set up for the 3D view.
        Shown3D (1,1) logical = false
        % The z variable and the range of the first 3D view (firstThreeD),
        % which Reset gives again; no variable before that view.
        First3D struct = struct("Index", 0, "Range", [0 0])
        % Every point that has had a name since the parameter values NamedAt,
        % one per row as listedStates gives it, with the number in its name
        % (P1, P2 ...), and the rows and numbers of the list shown now.
        NamedStates (:,:) double = zeros(0, 0)
        NameNumbers (1,:) double = zeros(1, 0)
        NamedAt (:,1) double = zeros(0, 1)
        ListedPoints (:,:) double = zeros(0, 0)
        ListedNumbers (1,:) double = zeros(1, 0)
        % A button press in the 3D view under way (startTurn): a click is a
        % press and a release that stay put, and a drag turns the view.
        Turn = []
        % The listeners on the chosen tab of the views around the plane.
        ViewListeners = event.listener.empty
        % The listeners on the axes limits and the timer that waits for a
        % mouse zoom to settle (3D view).
        LimListeners = event.listener.empty
        LimTimer = []
        % A move of the window with the mouse under way (startPan), and the
        % timer that waits for the wheel to rest.
        Pan = []
        WheelTimer = []
        % The state that moveTo marked, as struct(U, Orbit), or empty.
        Moved = []
        % True while the guide grid has switched the Cartesian grid off.
        GuideShown (1,1) logical = false
        % True when the last search found the polar axis to be a line of equilibria.
        AxisLine (1,1) logical = false
        % The sentence of the last search when it converged from no start,
        % else "".
        Missed (1,1) string = ""
        % The display points where the last search could not evaluate the model (NaN or Inf).
        UnevaluatedPoints (:,3) double = zeros(0, 3)
        % True while the axes have the equal data aspect of a polar or 3D guide.
        AspectSet (1,1) logical = false
        % The size of the axes in pixels that the labels were placed for.
        LabelSize (1,2) double = [0 0]
        % The Time tab (a phasecont.app.TimeView) and the slider rows (a
        % phasecont.app.SliderStrip).
        Times = []
        % What the Fit tab found against t, for the Time tab (setFitSeries).
        FitSeries = []
        Sliders = []
        % The trajectories of the last Run from the start values, which a
        % drag of an initial value computes again.
        InitialRuns (1,:) cell = cell(1, 0)
        % The trajectories of the opening picture: they are not counted when
        % the app says how many runs it removed.
        OpeningRuns (1,:) cell = cell(1, 0)
        % The runs of the last click, Run or Fill, which Continue goes on.
        LastRuns (1,:) cell = cell(1, 0)
        % The saddles whose manifolds are drawn, one state per column, and
        % the runs of those manifolds.
        Saddles (:,:) double = zeros(0, 0)
        ManifoldRuns (1,:) cell = cell(1, 0)
        % Saddles that a held slider lost, said when the knob is let go.
        LostSaddles (1,1) double = 0
        % While a change of parameters restores the pick and the saddles:
        % rows [place in the old list, place in the new one] of the points
        % that followPoints followed.
        Followed (:,2) double = zeros(0, 2)
        % The arguments of followPoints while a change of parameters
        % searches: it runs before the points are drawn, so that they are
        % drawn once.
        ToFollow cell = {}
        % Of those, the ones that are still listed and are no saddle any more.
        TurnedSaddles (1,:) string = strings(1, 0)
        % The pick and the saddles as they were before a step of a held
        % slider that lost one of them: the release follows them from there.
        DragLost = []
        % The parameter values the held curves were made with.
        HeldAt (1,1) string = ""
        % The runs drawn so far and the place of each in the color order of
        % the axes, which it keeps over every redraw.
        ColorRuns (1,:) cell = cell(1, 0)
        ColorSlots (1,:) double = zeros(1, 0)
        % The place of the color order that the opening run took.
        OpeningSlot (1,1) double = 0
        % The bit Pending: the opening run waits for a start value or N.
        Marks (1,1) uint8 = 0
        % True for a cobweb that the window opened: it lists the fixed
        % points of the map, which a plane of a script does not.
        CobwebSearch (1,1) logical = false
        % What Reset goes back to, as the plane was when the model opened.
        Opened (1,1) struct = struct()
        % The number of listed points before a drag of a parameter slider.
        DragFrom = []
        % True while a step of a parameter slider draws: the tables follow
        % when the knob is let go.
        Held (1,1) logical = false
        % The slider rows of a session file, until the strip is there.
        SessionRows = []
        % The 3D view that was left last, as struct(Name, Range, View), for
        % the 3D tab to bring back; empty when there is none.
        Last3D = []
        % The variables drawn as angles (the lists "Angle"), 1 for 0 to 2 pi
        % and 2 for -pi to pi, the window each one had before, and the
        % sentence about one that had to be taken back.
        AngleNames (1,:) string = strings(1, 0)
        AngleCodes (1,:) uint8 = zeros(1, 0, "uint8")
        AngleWindows (:,4) double = zeros(0, 4)
        AngleNote (1,1) string = ""
        % The row "Section": the cut (0 off, 1 a value of a variable, 2 every
        % period), the variable, the text of the value box and its number
        % (NaN while there is none), and the crossings that count (bit 1 up,
        % bit 2 down). Nothing has a value until the user gives one.
        SectionKind (1,1) uint8 = 0
        SectionVariable (1,1) string = ""
        SectionText (1,1) string = ""
        SectionValue (1,1) double = NaN
        SectionWays (1,1) uint8 = 0
        % True while a copy of the plot is made only to be saved as a file.
        Exporting (1,1) logical = false
        % The widgets of the side column: a phasecont.app.TraceDetView and a
        % phasecont.app.OrbitPanel.
        TraceView = []
        Orbits = []
    end

    properties (Constant, Access = private)
        FieldGrid = 20
        FieldGrid3 = 7
        AutoGrid = 25
        AutoGrid3 = 9
        NoZ = "(none)"
        DelayViewText = "A delay model with one variable has no phase plane. " ...
            + "In the Run tab, type State, Roots N and ReMin, then press Start."
        ThreeDNote = "3D view: the nullclines are off. Drag to rotate; a click starts a run on the plane z = its slice value."
        NullclineGrid = 101
        % The colors of the unstable and of the stable manifold of a saddle,
        % on a light and on a dark background alike.
        UnstableColor = [0.78 0.15 0.62]
        StableColor = [0.13 0.60 0.28]
        % The nullclines of the x and of the y axis variable: their colors
        % and line styles, on the plane and in the line under it.
        NullclineColors = [0.85 0.33 0.10; 0.00 0.45 0.74]
        % The same two as text, dark enough on a light window and light
        % enough on a dark one: 4.5 to 1 or more.
        KeyColorsLight = [0.72 0.27 0.05; 0.00 0.45 0.74]
        KeyColorsDark = [0.95 0.50 0.25; 0.30 0.65 0.95]
        NullclineStyles = ["-" "--"]
        % The largest step of a run is T over this; the second for a model
        % that uses t.
        HmaxDivisor = 500
        HmaxDivisorForced = 2000
        CobwebSamples = 401
        MaxIterates = 1e6
        % Pixel height of the status area: room for the longest click status
        % (an equilibrium of a 3-variable model with its Jacobian) at 330 px.
        StatusHeight = 130
        % Least pixel height the note and status text keeps under the controls.
        MinTextHeight = 40
        % Heights of the line of equations and of the row of buttons, and the
        % pixels one character of that line takes at the most.
        HeadingHeight = 18
        ButtonHeight = 26
        % The widths of the buttons above the plot: Nullclines, Arrows,
        % Backward, Fill, Clear, Reset, Fit, More and Pop out (fitButtons).
        ButtonWidths = [76 56 70 36 46 46 36 50 58]
        % A plot column narrower than this many pixels takes two button rows.
        TwoRowWidth = 440
        % The pixel height of a type label or point name, and how many
        % points with a zero eigenvalue make a line of equilibria.
        LabelPixels = 18
        LineCount = 5
        ColorLineHeight = 18
        CharPixels = 6.5
        % A check of closed orbits that took longer than this is not made
        % again during a slider drag, only when the slider is let go.
        DragCheckSeconds = 0.03
        % Seconds the 3D axes limits must stay still before the field and the
        % search run again after a mouse zoom.
        LimitDelay = 0.4
        % The factor of one notch of the wheel over the plot.
        WheelStep = 1.2
        % A press in the 3D view that moves more than this many pixels turns
        % the view, by this many degrees a pixel.
        ClickPixels = 4
        DegreesPerPixel = 0.5
        TurnTip = "Wheel: zoom. Drag: turn the view."
        MouseTip = "Wheel: zoom. Drag with the right or middle button, or with" ...
            + " Shift or Ctrl held: move the window."
        % How many times as large as the window the box is that the opening
        % picture and Diagram search when the window does not do.
        WideFactor = 10
        % A run settles when its extent is at most this many times the
        % extent without its last quarter.
        SettleFactor = 2
        % A run that has not settled makes an axis of the opening picture at
        % most this many times as long.
        RunReach = 2
        % The opening window holds equilibria of the wider search when it is
        % then at most this many times as long.
        EquilibriumReach = 5
        % An axis on which everything, zero counted, lies inside this part of
        % it narrows.
        NarrowFraction = 0.1
        % Starts per axis of the button Fill.
        FillStarts = 4
        % Bits of Marks and of the toggles that an edit of the model keeps.
        PendingBit = uint8(1)
        FieldBit = uint8(2)
        NullclineBit = uint8(4)
        EquilibriaBit = uint8(8)
        % Bits of Marks: an edit took a start value away from the opening
        % run, which is made again when it is back; the opening widened the
        % window.
        DroppedBit = uint8(16)
        WidenedBit = uint8(32)
        % Bit of Marks: the nullclines were on when the user went to the 3D view.
        Nulls3DBit = uint8(64)
        % Bit of Marks: the user gave the y range of the phase line, which a
        % zoom then keeps.
        YGivenBit = uint8(128)
        % The barbs of the arrow head of a run, and the least length of the
        % run that gets one, both with each axis scaled by its range.
        HeadBarb = 0.025
        HeadLeast = 0.04
        % A click this many pixels or less from the center of a marked
        % equilibrium picks it.
        PickPixels = 8
        % The width of Run and of Continue in the start row.
        RunWidth = 44
        ContinueWidth = 62
        % How far from a saddle the runs of its manifolds start, as a part of
        % the window size: each axis is scaled by its range.
        ManifoldStart = 1e-4
        % Bits that say what a run of Items was.
        OpeningBit = uint8(1)
        InitialBit = uint8(2)
        ManifoldBit = uint8(4)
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
            % In the window the pick stays when a parameter or a slice value
            % is changed by a slider or a table: it goes to the same point of
            % the new list. A click on a marked equilibrium picks it too.
            arguments
                app (1,1) phasecont.app.PhasePlane
                k (1,1) {mustBeInteger, mustBeNonnegative}
            end
            if k > numel(app.AutoEquilibria)
                error("phasecont:app:badPoint", ...
                    "The list has %s, so point %d does not exist.", ...
                    counted(numel(app.AutoEquilibria), "point", "points"), k);
            end
            app.SelectedIndex = k;
            app.drawSelection();
            if k > 0
                pt = app.AutoEquilibria(k);
                % By the name of the point, which a new list can put on
                % another row.
                names = app.pointNames(numel(app.AutoEquilibria));
                app.setStatus(sprintf("Point %s: %s at %s.", names(k), ...
                    app.autoTypeOf(pt), app.pointText(pt)) ...
                    + eigenText(pt.Eigenvalues, app.Model.IsMap));
                if ~isempty(app.Studio) && isvalid(app.Studio)
                    app.Studio.planePicked();
                end
            end
        end

        function moveTo(app, name, value, u, orbit)
            % MOVETO(APP, NAME, VALUE, U) sets parameter NAME to VALUE (the
            % diagram of Studio gives every parameter of the point), the
            % slice to the state U (one value per variable) and marks U in
            % the plane with a diamond. The trajectories and equilibria
            % computed with the old parameters are removed, as for
            % setParameter, and the search for equilibria runs once. A click
            % on a point of a branch in the diagram of Studio does the same,
            % but computes them again. MOVETO(APP, NAME, VALUE, U, ORBIT) also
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
                    "The state needs %s, one per variable.", counted(n, "value", "values"));
            end
            app.requireStudioIdle();
            app.DragFrom = [];
            app.DragLost = [];
            app.Params(idx) = double(value(:));
            app.Slice = u;
            removed = app.dropRuns();
            app.Moved = struct("U", u, "Orbit", orbit);
            app.refreshControls();
            app.redraw();
            msg = strjoin(compose("%s = %.6g", name(:), double(value(:))), ", ") ...
                + sprintf(", state %s.", app.stateText(u));
            if removed > 0
                msg = msg + " Removed " + counted(removed, "trajectory or equilibrium", "trajectories and equilibria") ...
                    + " computed with the old values.";
            end
            msg = msg + app.tellPanels("params");
            app.setStatus(msg + app.outsideNote());
            app.updateEquilibria(false);
            app.checkOrbits(false);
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
                options.Coordinates (1,1) string {mustBeMember(options.Coordinates, ["" "euclidean" "polar" "cylindrical" "spherical"])} = ""
                options.Convention (1,1) string {mustBeMember(options.Convention, ["" "math" "iso"])} = ""
                options.Grid (1,1) string {mustBeMember(options.Grid, ["" "none" "polar" "cylindrical" "spherical"])} = ""
            end
            app.Mark = phasecont.internal.sessionMark();
            items = cell(1, 0);
            appFields = [];
            if isa(source, "phasecont.Model") && isscalar(source)
                m = source;
                owns = false;
            elseif (isstring(source) || ischar(source)) && isscalar(string(source))
                try
                    S = phasecont.Session.load(string(source));
                catch err
                    refuseModelFile(string(source), err);
                end
                m = S.Model;
                items = S.Items;
                owns = true;
                appFields = phasecont.internal.sessionCodec.readApp(string(source));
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
                try
                    app.takeCoordinateOptions(appFields, options);
                catch err
                    % Before the Studio window exists, so a bad option leaves
                    % nothing open; a model that was loaded here goes too.
                    if owns
                        delete(m);
                    end
                    rethrow(err);
                end
                if isempty(options.Studio)
                    st = phasecont.app.Studio(Visible = options.Visible, Live = string.empty(1, 0));
                    app.OwnsStudio = true;
                else
                    st = options.Studio;
                end
                app.Studio = st;
                st.setModel(m);
                app.buildUi();
                app.watchViews();
                st.attachRunner();
                if owns
                    app.handBranches(string(source));
                end
            catch err
                app.dropStudio();
                rethrow(err);
            end
            app.refreshControls();
            app.redraw();
            if ~isempty(items)
                app.setStatus(app.describeLoaded());
            elseif m.IsDelay
                app.setStatus(app.delayText());
            elseif m.IsMap && isempty(app.runTime())
                app.setStatus("Give N, then click in the plot.");
            else
                app.setStatus("Click in the plot to start a run.");
            end
            app.updateEquilibria(false);
            if owns
                % A session shows its own cases; openModel keeps those
                % of the window.
                app.takeSessionRows();
                app.takeCases(appFields);
                app.takeSessionRange(appFields);
            end
            app.openTimeTab();
            app.keepOpened();
            app.sayNoRun();
            app.takeSessionRun(appFields);
            if app.OwnsStudio
                % A window of the Studio says this where it opens the model.
                note = app.Studio.takeDropNote();
                if note ~= ""
                    app.setStatus(app.Status + note);
                end
            end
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
            if isvalid(app) && ~isempty(tr)
                app.appendReadout([double(x) double(y) double(z)]);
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
            z0 = app.planeZ();
            d = cp(2, :) - cp(1, :);
            if abs(d(3)) <= 1e-12 * max(1, max(abs(cp(:, 3))))
                error("phasecont:app:parallelRay", ...
                    "The line of sight runs parallel to the plane %s = %.6g. Rotate the view and click again.", ...
                    app.planeName(), z0);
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
                    lo(1), hi(1), lo(2), hi(2), app.planeName(), lo(3), hi(3)));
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
                    + app.planeName() + " = " + compose("%.6g", z0) ...
                    + " outside the box, so the start is the point of the line inside the box nearest that plane.");
            end
        end

        function tr = addTrajectory(app, x, y)
            % TR = ADDTRAJECTORY(APP, X, Y) integrates from the point
            % (X, Y) in the plane, with the other variables at the slice
            % values, in the chosen direction, and draws the path. On the
            % phase line the start is X and Y is not used. TR is a
            % 1-by-k array of Trajectory objects, k = 2 for "Both". The
            % error phasecont:app:missingTime means there is no T, and
            % phasecont:app:missingInitial that a slice value is not given.
            arguments
                app (1,1) phasecont.app.PhasePlane
                x (1,1) {mustBeReal, mustBeFinite}
                y (1,1) {mustBeReal, mustBeFinite}
            end
            plainNumbers(x, y);
            x = double(x);
            y = double(y);
            if app.Model.IsMap
                tr = app.iterateFrom(x, y);
                return
            end
            tr = app.integrateFrom(app.startState(x, y));
            if isvalid(app) && ~isempty(tr)
                app.appendReadout(app.clickPoint(x, y));
            end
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
            if app.Model.IsMap
                pt = app.fixedPointFrom(x, y);
                return
            end
            pt = app.solveEquilibriumFrom(app.startState(x, y));
            app.appendReadout(app.clickPoint(x, y));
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
            idx = app.parameterIndex(name);
            app.requireStudioIdle();
            app.DragFrom = [];
            app.DragLost = [];
            app.Params(idx) = value;
            app.Moved = [];
            removed = app.dropRuns();
            app.refreshControls();
            app.redraw();
            msg = sprintf("%s = %.6g.", name, value);
            if removed > 0
                msg = msg + " Removed " + counted(removed, "trajectory or equilibrium", "trajectories and equilibria") ...
                    + " computed with the old values.";
            end
            msg = msg + app.tellPanels("params");
            app.setStatus(msg);
            app.updateEquilibria(false);
            app.checkOrbits(false);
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
            app.releaseHeld();
            app.XIndex = ix;
            app.YIndex = iy;
            app.Window = app.turnWindow(app.defaultWindow(ix, iy));
            msg = sprintf("Plotting %s against %s.", yname, xname);
            if app.needsZ() && (app.ZIndex == ix || app.ZIndex == iy)
                % Cylindrical and spherical coordinates need the z axis: it
                % takes the first variable that is on no other axis.
                app.ZIndex = app.freeVariable([ix iy]);
                app.ZWindow = app.defaultZWindow(app.ZIndex);
                msg = msg + sprintf(" The z axis takes %s.", app.Model.Variables(app.ZIndex));
            elseif app.ZIndex == ix || app.ZIndex == iy
                % The z variable is now on a plotted axis.
                app.ZIndex = 0;
                app.updateThreeDNote();
                msg = msg + " The z axis is off, since that variable is on a plotted axis." + app.dropWrongGrid();
            end
            if app.Coordinates ~= "euclidean"
                L = phasecont.internal.coordMap.labels(app.Coordinates, app.Convention, ...
                    app.Model.Variables(app.plottedIndices()));
                msg = msg + sprintf(" In %s coordinates the display axes are %s and %s; the view is reset to the default window.", ...
                    app.Coordinates, L(1), L(2));
            end
            app.refreshControls();
            app.redraw();
            msg = msg + app.roleNote() + app.tellPanels("view");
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
            if app.View == "line" && ~isequal(window(3:4), app.Window(3:4))
                app.Marks = bitor(app.Marks, app.YGivenBit);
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
            % So are the arrow heads of the runs.
            app.drawRunHeads();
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
                if app.needsZ()
                    error("phasecont:app:coordinates", ...
                        "%s coordinates need the z axis. Choose Euclidean or polar coordinates for the 2D view.", ...
                        app.Coordinates);
                end
                app.Last3D = struct("Name", app.Model.Variables(app.ZIndex), ...
                    "Range", app.ZWindow, "View", app.Axes.View);
                app.ZIndex = 0;
                app.afterZChange("Back to the 2D view.");
                return
            end
            app.requireThreeDPossible();
            if app.Coordinates == "polar"
                error("phasecont:app:coordinates", ...
                    "Polar coordinates draw the 2D view. Choose another coordinate system for a 3D view.");
            end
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
            % from 1 to 1e6. SETT(APP, []) clears it; an ODE with no
            % @ total then runs with T = 20 again. The runs on screen stay.
            if app.Model.IsMap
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
            % The T box of the Ensemble tab follows.
            app.tellPanels("values");
        end

        function setDirection(app, direction)
            % SETDIRECTION(APP, "Forward" | "Backward" | "Both")
            arguments
                app (1,1) phasecont.app.PhasePlane
                direction (1,1) string {mustBeMember(direction, ["Forward" "Backward" "Both"])}
            end
            if app.Model.IsMap && direction ~= "Forward"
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
            elseif on && app.View == "line"
                error("phasecont:app:needTwoStates", "A direction field needs two variables. " ...
                    + "On the phase line the graph shows which way the variable moves.");
            end
            app.requireAutonomous(on, "direction field");
            if on
                app.startValues(app.offAxes());
            end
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
            if on && app.View == "line"
                error("phasecont:app:needTwoStates", "Nullclines need two variables. " ...
                    + "On the phase line the equilibria are where the graph crosses zero.");
            end
            if on && app.ZIndex > 0
                error("phasecont:app:threeD", ...
                    "The 3D view has no nullclines. Choose (none) in the z axis list for them.");
            end
            app.requireAutonomous(on, "nullclines");
            if on
                app.startValues(app.offAxes());
            end
            app.NullclinesOn = on;
            app.refreshControls();
            app.redrawBackground();
            if on && app.Coordinates ~= "euclidean"
                app.setStatus("Nullclines of the model, drawn in display space: " + app.nullclineWords());
            end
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
            % after a click. The model must be autonomous. A cobweb searches
            % only when the window opened the model.
            arguments
                app (1,1) phasecont.app.PhasePlane
                on (1,1) logical
            end
            if on && app.View == "cobweb" && ~app.CobwebSearch
                error("phasecont:app:mapModel", ...
                    "The cobweb view finds no equilibria by itself. The fixed points lie where the graph crosses the diagonal.");
            end
            app.requireAutonomous(on, "equilibrium search");
            if on && ~app.EquilibriaOn && ~app.Model.IsDelay
                % The sentence that the search is off goes first: the search
                % can fail and then only adds to the status.
                app.setStatus(strtrim(erase(app.Status, app.searchText())));
            end
            app.EquilibriaOn = on;
            app.refreshControls();
            app.updateEquilibria(on);
            if ~on && ~app.Model.IsDelay
                app.setStatus(app.searchText());
            end
        end

        function setCoordinates(app, system, convention)
            % SETCOORDINATES(APP, SYSTEM) or SETCOORDINATES(APP, SYSTEM,
            % CONVENTION) sets the coordinate system in which the model is
            % written. SYSTEM is "euclidean" (the default),
            % "polar", "cylindrical" or "spherical".
            %   polar        the x axis variable is r and the y axis variable
            %                is theta; the display is x = r cos(theta),
            %                y = r sin(theta). 2D view only.
            %   cylindrical  x, y and z axis variables are r, theta and z.
            %   spherical    x, y and z axis variables are the radius and two
            %                angles. CONVENTION "math" (default): rho, theta
            %                (azimuth), phi (polar angle), x = rho sin(phi)
            %                cos(theta), y = rho sin(phi) sin(theta),
            %                z = rho cos(phi). CONVENTION "iso" (ISO 80000-2):
            %                r, theta (polar angle), phi (azimuth), x = r
            %                sin(theta) cos(phi), y = r sin(theta) sin(phi),
            %                z = r cos(theta). Radians.
            % The engine still integrates in the model coordinates; the
            % display converts. Window and ZWindow are display ranges. The
            % view takes its default window for the new system, and the 3D
            % systems switch to the 3D view (the z axis list takes the first
            % variable that is on no other axis) and polar to the 2D view.
            % The error phasecont:app:coordinates names a request the model
            % cannot meet, phasecont:app:mapModel a map.
            arguments
                app (1,1) phasecont.app.PhasePlane
                system (1,1) string {mustBeMember(system, ["euclidean" "polar" "cylindrical" "spherical"])}
                convention (1,1) string {mustBeMember(convention, ["" "math" "iso"])} = ""
            end
            msg = app.applyCoordinates(system, convention);
            app.refreshControls();
            app.redraw();
            % The ensemble marks and the fit overlay were drawn in the old
            % coordinates; they are removed, as for a change of parameter.
            msg = msg + app.roleNote() + app.tellPanels("coordinates");
            app.setStatus(msg);
            app.updateEquilibria(false);
            % The new view can hold none of the equilibria: say so, since an
            % empty Points list does not.
            none = app.searchText();
            if startsWith(none, "The search found no ") && ~contains(app.Status, ["search found no " "search failed"])
                app.setStatus(app.Status + " " + none);
            end
        end

        function setGrid(app, grid)
            % SETGRID(APP, GRID) draws a guide grid on the display and gives
            % the readout of a click in that system: "none" (default),
            % "polar" (rings and spokes, 2D view), "cylindrical" or
            % "spherical" (3D view). It works for any model, whatever its
            % Coordinates. The status of a click then ends with the click
            % point as (r, theta), (r, theta, z) or the spherical triple of
            % Convention.
            arguments
                app (1,1) phasecont.app.PhasePlane
                grid (1,1) string {mustBeMember(grid, ["none" "polar" "cylindrical" "spherical"])}
            end
            app.applyGrid(grid);
            app.refreshControls();
            app.redrawBackground();
            if grid == "none"
                app.setStatus("Guide grid off.");
            else
                app.setStatus("Guide grid: " + grid + ". The status of a click gives its " + grid + " coordinates.");
            end
        end

        function clear(app)
            % CLEAR(APP) removes every item the app holds.
            count = numel(app.Items);
            app.Generation = app.Generation + 1;
            app.stashRuns(1:numel(app.Items));
            app.Items = cell(1, 0);
            app.OpeningRuns = cell(1, 0);
            app.forgetRuns();
            app.releaseHeld();
            app.Marks = bitand(app.Marks, bitcmp(bitor(app.PendingBit, app.DroppedBit)));
            app.redrawItems();
            note = app.tellPanels("clear");
            app.setStatus("Cleared " + counted(count, "item", "items") + "." + note);
        end

        function saveSession(app, file)
            % SAVESESSION(APP, FILE) saves the model and every item the
            % app holds as a session file. The view settings that differ
            % from those the model opens with are saved too (T, Direction,
            % window, axes, arrows, nullclines, parameters, slice, slider
            % rows, Max steps, click mode). The z axis of a 3D view is not
            % kept. The boxes From, To, Steps, More, Roots N and ReMin of the
            % Run tab are kept when they are filled, and Dir, NTST, NCOL and
            % Find equilibria when they differ from what opens.
            arguments
                app (1,1) phasecont.app.PhasePlane
                file (1,1) string
            end
            if ~isempty(app.Studio) && isvalid(app.Studio)
                % A run that ends while the file is written would count as
                % saved and not be in the file.
                held = app.Studio.holdRuns(); %#ok<NASGU>
            end
            items = [app.Items, app.diagramBranches()];
            s = phasecont.Session(app.Model, items);
            settings = struct();
            if app.Coordinates ~= "euclidean" || app.Grid ~= "none"
                settings = app.appFields();
            end
            settings = app.viewFields(settings);
            if ~isempty(app.Studio) && isvalid(app.Studio)
                cases = app.Studio.casesToSave();
                if ~isempty(cases)
                    settings.cases = cases;
                end
            end
            run = struct();
            if ~isempty(app.Studio) && isvalid(app.Studio) && ~isempty(app.Studio.Runner) ...
                    && isvalid(app.Studio.Runner)
                run = app.Studio.Runner.fieldsToSave();
            end
            if ~isempty(fieldnames(run))
                settings.run = run;
            end
            if ~isempty(app.Studio) && isvalid(app.Studio) && ~isempty(app.Studio.Ensembler) ...
                    && isvalid(app.Studio.Ensembler)
                boxes = app.Studio.Ensembler.fieldsToSave();
                if ~isempty(fieldnames(boxes))
                    settings.ensemble = boxes;
                end
            end
            % One write: the file never holds the runs without the settings.
            s.saveWithApp(file, settings);
            % The branches of the diagram are in a file now.
            if ~isempty(app.Studio) && isvalid(app.Studio) && ~isempty(app.Studio.Runner) ...
                    && isvalid(app.Studio.Runner)
                app.Studio.Runner.markSaved();
            end
            app.setStatus("Saved " + counted(numel(items), "item", "items") + " to " + file + ".");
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
            app.releaseHeld();
            % The z range of the first 3D view and the pending opening run
            % are those of the last model, as in takeValues.
            app.First3D = struct("Index", 0, "Range", [0 0]);
            app.Marks = uint8(0);
            app.Model = S.Model;
            app.OwnsModel = true;
            app.Items = S.Items;
            % A session that a script opens has no list on a cobweb.
            app.CobwebSearch = false;
            app.View = view;
            app.Generation = app.Generation + 1;
            if ownedOld
                delete(old);
            end
            app.Studio.setModel(app.Model);
            app.resetToModel();
            app.SessionRows = [];
            % The angles and the section are those of the file, not those of
            % the last model.
            app.AngleNames = strings(1, 0);
            app.AngleCodes = zeros(1, 0, "uint8");
            app.AngleWindows = zeros(0, 4);
            app.dropSection();
            app.takeCoordinateOptions(phasecont.internal.sessionCodec.readApp(file), ...
                struct("Coordinates", "", "Convention", "", "Grid", ""));
            app.refreshControls();
            app.redraw();
            % The Run panel and the diagram belong to the new model, with the
            % branches of the file.
            app.Studio.attachRunner();
            app.handBranches(file);
            % The session may be of the same model: no word of an old one.
            note = regexprep(app.Studio.takeDropNote(), ["Removed (\d+ diagram branch(es)?) of the old model\." ...
                " of the old model\."], ["The diagram of the session took the place of $1." "."]);
            app.setStatus(app.describeLoaded() + note);
            app.updateEquilibria(false);
            app.takeSessionRows();
            app.takeCases(phasecont.internal.sessionCodec.readApp(file));
            app.takeSessionRange(phasecont.internal.sessionCodec.readApp(file));
            app.checkOrbits(false);
            app.openTimeTab();
            app.keepOpened();
            app.sayNoRun();
            app.takeSessionRun(phasecont.internal.sessionCodec.readApp(file));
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
                Visible = app.popVisibility(), WindowStyle = "normal");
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
            if app.AspectSet
                % The equal scales of a polar or 3D coordinate guide.
                ax.DataAspectRatio = src.DataAspectRatio;
            end
            if app.ZIndex > 0
                view(ax, 3);
                ax.ZLim = src.ZLim;
                ax.PlotBoxAspectRatio = src.PlotBoxAspectRatio;
                ax.View = src.View;
                zlabel(ax, src.ZLabel.String, Interpreter = "none");
            end
            xlabel(ax, src.XLabel.String, Interpreter = "none");
            ylabel(ax, src.YLabel.String, Interpreter = "none");
            if app.View == "line"
                set(ax.YLabel, Rotation = src.YLabel.Rotation, ...
                    HorizontalAlignment = src.YLabel.HorizontalAlignment, ...
                    VerticalAlignment = src.YLabel.VerticalAlignment);
            end
            if isempty(src.Title.String)
                title(ax, cellstr(app.popTitle()), Interpreter = "none");
            else
                title(ax, src.Title.String);
            end
            % Held curves are of other values than those of the title.
            if ~isempty(findobj(ax, "-regexp", "Tag", "^pc-held-"))
                note = "faded: held curves";
                if app.HeldAt ~= ""
                    note = "faded: held at " + app.HeldAt;
                end
                ax.Title.String = [cellstr(ax.Title.String); cellstr(note)];
            end
            % The window switches the Cartesian grid off under a guide grid.
            ax.XGrid = src.XGrid;
            ax.YGrid = src.YGrid;
            ax.ZGrid = src.ZGrid;
            hold(ax, "off");
            % A legend is not a child of the axes, and the key of the window
            % stays there: name the copied nullclines.
            vars = app.Model.Variables([app.XIndex app.YIndex]);
            lines = gobjects(1, 0);
            names = strings(1, 0);
            for k = find(app.drawnNullclines())
                h = findobj(ax, "Tag", "pc-nullcline", "-and", "UserData", vars(k));
                lines(end+1) = h(1); %#ok<AGROW>
                if app.Model.IsMap
                    names(end+1) = vars(k) + "(n+1) = " + vars(k); %#ok<AGROW>
                else
                    names(end+1) = vars(k) + "' = 0"; %#ok<AGROW>
                end
            end
            if ~isempty(lines)
                legend(ax, lines, names, AutoUpdate = "off", Interpreter = "none");
            end
            % The copied marks and labels hold the colors of the theme they
            % were drawn in: they follow a later change of the theme.
            if isprop(fig, "ThemeChangedFcn")
                setappdata(ax, "pcColors", [inkOf(src); src.XColor]);
                % From the figure: a saved and opened copy has other axes.
                fig.ThemeChangedFcn = @(f, ~) phasecont.app.PhasePlane.recolorPopped(f);
                % savefig does not keep ThemeChangedFcn: a figure opened
                % from its file sets it again. Both are text: a handle
                % would keep the folder of this toolbox, and after an
                % update a change of theme would end in an error. Without
                % the toolbox the colors stay.
                again = 'try, phasecont.app.PhasePlane.recolorPopped(gcbo); catch, end';
                fig.CreateFcn = sprintf('set(gcbo, ''ThemeChangedFcn'', ''%s'')', again);
            end
        end

        function refreshTheme(app)
            % Redraw with the colors of the theme that the figure shows. The
            % Studio window calls this when its theme changes.
            if app.modelGone()
                return
            end
            app.onTheme();
        end

        function delete(app)
            if ~phasecont.internal.sessionMark(app.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Close the window and free a model that the app loaded itself.
            delete(app.ViewListeners);
            app.stopLimWatch();
            app.dropMouse();
            app.dropWidgets();
            app.dropStudio();
            if app.OwnsModel && ~isempty(app.Model) && isvalid(app.Model)
                delete(app.Model);
            end
        end
    end

    properties (Constant, Access = private)
        % Removals that restoreRemovedRuns can still take back.
        MostRemovals = 20
    end

    properties (Access = private, Transient)
        % What clear and removeLastRun took away, the last removal last.
        Removed (1,:) cell = cell(1, 0)
    end

    methods (Hidden)
        function setStarts(app, names, values, more)
            % setStart for several variables at once (a set button of the
            % file): the controls are written once. With MORE true a change
            % of parameters follows, which writes them. The variables that
            % are off the axes are searched one by one, as setStart does.
            owed = false;
            for j = 1:numel(names)
                app.requireStudioIdle();
                idx = app.variableIndex(names(j));
                app.Slice(idx) = double(values(j));
                off = any(app.offAxes() == idx);
                owed = ~off;
                if off
                    app.refreshControls();
                end
                if off || j == numel(names)
                    app.setStatus(sprintf("Start value %s = %.6g.", names(j), values(j)));
                end
                if off
                    app.redrawBackground();
                    app.tellPanels("slice");
                    app.updateEquilibria(false);
                end
            end
            if owed
                if ~more
                    app.refreshControls();
                end
                app.tellPanels("values");
            end
        end

        function removeLastRun(app)
            % Remove the last run; with the run goes the one of the other
            % time direction from the same start. restoreRemovedRuns brings
            % it back. Equilibria stay.
            app.requireStudioIdle();
            isRun = @(c) isa(c, "phasecont.Trajectory");
            k = find(cellfun(isRun, app.Items), 1, "last");
            if isempty(k)
                app.setStatus("There is no run to remove.");
                return
            end
            last = app.Items{k};
            take = k;
            if k > 1 && isRun(app.Items{k-1}) && isequaln(app.Items{k-1}.X0, last.X0) ...
                    && diff(app.Items{k-1}.TSpan) * diff(last.TSpan) < 0
                take = [k-1 k];
            end
            from = app.coordText(last.X0, "%.4g");
            app.stashRuns(take);
            app.Items(take) = [];
            app.Generation = app.Generation + 1;
            app.redrawItems();
            note = app.tellPanels("values");
            app.setStatus("Removed the last run, from " + from ...
                + ". Shift+F8 brings it back." + note);
        end

        function restoreRemovedRuns(app)
            % Put back what the last clear or removeLastRun took away, with
            % its colors. Nothing is computed again, so it is only put back
            % while the model, the parameters and the slice values are those
            % it was made with.
            app.requireStudioIdle();
            if isempty(app.Removed)
                app.setStatus("There is nothing to bring back.");
                return
            end
            b = app.Removed{end};
            if ~(isvalid(b.Model) && b.Model == app.Model)
                app.Removed = cell(1, 0);
                app.setStatus("Nothing is brought back: what was removed is of another model.");
                return
            end
            off = app.offAxes();
            if ~(isequal(b.Params, app.Params) && isequaln(b.Slice(off), app.Slice(off)))
                app.setStatus("Nothing is brought back: what was removed was made with " ...
                    + "other parameter or slice values. Set them again first.");
                return
            end
            app.Removed(end) = [];
            % A run that was made again since is not drawn twice.
            back = cellfun(@(c) ~drawnAlready(app.Items, c), b.Items);
            if ~any(back)
                app.setStatus("Nothing is brought back: what was removed is in the plane already.");
                return
            end
            items = b.Items(back);
            slots = b.Slots(back);
            listed = @(list) list(cellfun(@(c) holds(items, c), list));
            for k = 1:numel(items)
                it = items{k};
                if slots(k) > 0 && isempty(runAt(app.ColorRuns, it))
                    app.ColorRuns{end+1} = it;
                    app.ColorSlots(end+1) = slots(k);
                end
            end
            app.Items = [app.Items, items];
            app.OpeningRuns = [app.OpeningRuns, listed(b.Opening)];
            % A Run made since the removal keeps the start values.
            if isempty(app.InitialRuns)
                app.InitialRuns = listed(b.Initial);
            end
            app.Generation = app.Generation + 1;
            app.redrawItems();
            note = app.tellPanels("values");
            noun = "1 item";
            if numel(items) > 1
                noun = numel(items) + " items";
            end
            twice = "";
            if ~all(back)
                twice = " What is in the plane already was not added again.";
            end
            app.setStatus("Brought back " + noun + "." + twice + note);
        end

        function searchCobweb(app)
            % The window opened a map with one variable: list its fixed
            % points, which Diagram follows.
            if app.View ~= "cobweb" || ~app.Model.Autonomous
                return
            end
            app.CobwebSearch = true;
            app.EquilibriaOn = true;
            app.refreshControls();
            app.updateEquilibria(false);
            app.updateColorLine();
        end

        function tf = listsPoints(app)
            % True when this view fills the Points list by a search.
            tf = app.autoApplicable();
        end
    end

    methods (Access = private)
        function stashRuns(app, at)
            % Keep the items AT for restoreRemovedRuns.
            if isempty(at)
                return
            end
            items = app.Items(at);
            slots = zeros(1, numel(items));
            for k = 1:numel(items)
                i = [];
                if isa(items{k}, "phasecont.Trajectory")
                    i = runAt(app.ColorRuns, items{k});
                end
                if ~isempty(i)
                    slots(k) = app.ColorSlots(i);
                end
            end
            listed = @(list) list(cellfun(@(c) ~isempty(runAt(items, c)), list));
            app.Removed{end+1} = struct("Items", {items}, "Slots", slots, ...
                "Opening", {listed(app.OpeningRuns)}, "Initial", {listed(app.InitialRuns)}, ...
                "Model", app.Model, "Params", app.Params, "Slice", app.Slice);
            app.Removed(1:end - app.MostRemovals) = [];
            % The lists of start runs let go of what is removed, so that
            % putting it back lists each run once.
            kept = @(list) list(cellfun(@(c) isempty(runAt(items, c)), list));
            app.OpeningRuns = kept(app.OpeningRuns);
            app.InitialRuns = kept(app.InitialRuns);
        end
    end

    methods (Static, Hidden)
        function recolorPopped(fig)
            % The theme of the popped out figure FIG changed: recolor its
            % axes.
            for ax = reshape(findobj(fig, "Type", "axes"), 1, [])
                recolorCopy(ax);
            end
        end
    end

    methods (Access = private)
        function keepOpened(app)
            % What Reset goes back to.
            app.Opened = struct("Params", app.Params, "Slice", app.Slice, "T", app.T, ...
                "Direction", app.Direction, "Window", app.Window, ...
                "Pair", [app.XIndex app.YIndex], "Coordinates", app.Coordinates, ...
                "MaxSteps", app.MaxSteps, "Portrait", false);
            app.restartNames();
        end

        function init = modelStart(app)
            % The start values of the model, one per variable.
            init = app.Model.Init;
            if numel(init) ~= numel(app.Model.Variables)
                init = zeros(numel(app.Model.Variables), 1);
            end
        end

        function [ran, why] = openingRun(app)
            % The run of the opening picture, from the start values. When it
            % cannot be made, WHY says what is needed and the run is pending.
            ran = false;
            why = "";
            T = app.runTime();
            missing = find(isnan(app.Slice));
            if ~isempty(missing)
                why = missingMessage(app.Model.Variables(missing));
            elseif isempty(T)
                if app.Model.IsMap
                    why = "Enter the number of iterates N, then press Run.";
                else
                    why = "Enter the integration length T, then press Run.";
                end
            else
                % Pending until the run is there: an edit that comes while
                % it is solved runs it in the new plane.
                app.Marks = bitor(app.Marks, app.PendingBit);
                try
                    tr = app.runInitial();
                    if ~isvalid(app)
                        return
                    end
                    if isempty(tr)
                        % Dropped: a change came in during the solve.
                        return
                    end
                    app.OpeningRuns = num2cell(tr);
                    ran = true;
                catch err
                    if ~isvalid(app)
                        return
                    end
                    why = "No run from the start values: " + string(err.message);
                end
            end
            app.Marks = bitand(app.Marks, bitcmp(app.PendingBit));
            if ran
                app.Marks = bitand(app.Marks, bitcmp(app.DroppedBit));
            else
                app.Marks = bitor(app.Marks, app.PendingBit);
            end
        end

        function tr = solveRuns(app, x0, T)
            % The runs from the full start state X0 in the chosen direction.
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
            limit = app.stepArgs();
            for k = 1:numel(spans)
                runs{k} = phasecont.simulate(app.Model, x0, spans{k}, limit{:}, ...
                    Params = app.Params, Hmax = app.largestStep(T));
            end
            tr = [runs{:}];
        end

        function resetToModel(app)
            % Take the state of the app from the model: parameters, slice,
            % axes, view, T and the notes.
            m = app.Model;
            n = numel(m.Variables);
            app.forgetRuns();
            notes = strings(0, 1);
            o = m.Options;
            app.Last3D = [];
            app.DragFrom = [];
            app.DragLost = [];
            app.Params = m.ParameterValues;
            app.MaxSteps = [];
            % What a session file does not name is as in a new window.
            app.Direction = "Forward";
            app.ClickMode = "Integrate";
            app.Coordinates = "euclidean";
            app.Convention = "math";
            app.Grid = "none";
            app.AutoSingular = app.AutoSingular(1, []);
            init = m.Init;
            if numel(init) ~= n
                init = zeros(n, 1);
            end
            app.Slice = init;
            app.Moved = [];

            ix = 1;
            iy = 2;
            if app.oneAxis()
                % Both axes show the one variable (SPEC 8z), or the phase
                % line has only the x axis.
                iy = 1;
            elseif isfield(o, "xp") || isfield(o, "yp")
                [ix, iy, notes] = app.axesFromOptions(o, notes);
            end
            app.XIndex = ix;
            app.YIndex = iy;
            app.OptionPair = [ix iy];
            [app.Window, notes] = app.windowFor(ix, iy, notes);
            if app.View == "ode"
                notes = plotBoxNotes(o, notes);
                if threeDAxes(o)
                    [~, notes] = rangeFrom(o, "zmin", "zmax", notes);
                end
            end

            [app.T, note] = app.optionTotal();
            notes = [notes; note(note ~= "")];
            fields = string(fieldnames(o)).';
            if ~m.IsMap
                ignored = intersect(["meth" "dt" "bound" "bounds" "t0" "trans" "njmp"], fields);
                if ~isempty(ignored)
                    notes(end+1, 1) = "The model sets @ " + strjoin(ignored, ", ") ...
                        + ". The app integrates with Dormand-Prince 5(4) and ignores them.";
                end
                if app.View == "line" && ~m.Autonomous
                    notes(end+1, 1) = "The model uses t. Runs start at t = 0. " ...
                        + "The graph and the equilibria need an autonomous model.";
                elseif app.View == "line"
                    notes(end+1, 1) = "Phase line: " + m.Variables(1) + "' against " ...
                        + m.Variables(1) + ".";
                elseif ~m.Autonomous
                    notes(end+1, 1) = "The model uses t. Runs start at t = 0. " ...
                        + "The field, the nullclines and the equilibria need an autonomous model.";
                end
            else
                % A meth that starts with d is what makes x'=... a map.
                ignored = intersect(["bound" "bounds" "dt" "t0" "trans" "njmp"], fields);
                if isfield(o, "meth") && ~startsWith(string(o.meth), ["d" "D"])
                    ignored = sort([ignored "meth"]);
                end
                if ~isempty(ignored)
                    notes(end+1, 1) = "The model sets @ " + strjoin(ignored, ", ") ...
                        + ". The app iterates the map one step at a time and ignores them.";
                end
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
            app.Marks = bitand(app.Marks, bitcmp(bitor(app.YGivenBit, ...
                bitor(app.DroppedBit, app.WidenedBit))));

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

        function [T, note] = optionTotal(app)
            % The T (N on a map) that @ total gives, or [], and a note when
            % the model sets one that cannot be used.
            T = [];
            note = "";
            [key, text] = totalOption(app.Model.Options);
            if key == ""
                return
            end
            v = str2double(text);
            if app.Model.IsMap
                if isIterateCount(v, app.MaxIterates)
                    T = v;
                else
                    note = "@ " + key + " = " + text + " is not a whole number from 1 to 1000000; enter N.";
                end
            elseif isfinite(v) && v > 0
                T = v;
            else
                note = "@ " + key + " = " + text + " is not a positive number; enter T.";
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
            % @ xp = t is XPP's plot against time, which the Time tab shows:
            % it names no axis of the plane and there is nothing to tell.
            timePlot = isfield(o, "xp") && strcmpi(o.xp, "t");
            if isfield(o, "xp")
                hx = find(strcmpi(vars, o.xp), 1);
                if isempty(hx) && ~timePlot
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
                if ~timePlot
                    notes(end+1, 1) = "The axes from @ xp and @ yp coincide; plotting " ...
                        + vars(iy) + " on the y axis.";
                end
            end
        end

        function [w, notes] = windowFor(app, ix, iy, notes)
            % The view for the pair (ix, iy): the @ xlo.. range when the
            % pair is the one the model names, else Init +/- max(1, |Init|).
            % In the cobweb view the y range is @ ylo.. or else the x range,
            % on the phase line @ ylo.. or else the range of the graph. A
            % value that is not given centers its range at 0.
            if app.View == "line"
                c = givenOrZero(app.Slice(1));
                r = max(1, abs(c));
                o = app.Model.Options;
                [xr, notes] = rangeFrom(o, "xlo", "xhi", notes);
                if isempty(xr)
                    xr = [c - r, c + r];
                end
                [yr, notes] = rangeFrom(o, "ylo", "yhi", notes);
                if isempty(yr)
                    yr = app.lineRange(xr);
                end
                w = [xr yr];
                return
            end
            if app.View == "cobweb"
                c = givenOrZero(app.Slice(1));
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
            c = givenOrZero(app.Slice([ix iy]));
            r = max(1, abs(c));
            w = [c(1) - r(1), c(1) + r(1), c(2) - r(2), c(2) + r(2)];
            if ~isequal([ix iy], app.OptionPair)
                return
            end
            o = app.Model.Options;
            keys = windowKeys(o);
            [xr, notes] = rangeFrom(o, keys(1), keys(2), notes);
            [yr, notes] = rangeFrom(o, keys(3), keys(4), notes);
            if ~isempty(xr)
                w(1:2) = xr;
            end
            if ~isempty(yr)
                w(3:4) = yr;
            end
        end

        function w = modelZRange(app, idx)
            % zmin..zmax of a 3D file (@ axes=3d) when @ zp names the
            % variable IDX, else [].
            w = [];
            o = app.Model.Options;
            if threeDAxes(o) && isfield(o, "zp") && app.Coordinates == "euclidean" ...
                    && isequal(find(strcmpi(app.Model.Variables, o.zp), 1), idx)
                w = rangeFrom(o, "zmin", "zmax", strings(0, 1));
            end
        end

        function w = defaultWindow(app, ix, iy)
            w = app.windowFor(ix, iy, strings(0, 1));
            if app.Coordinates ~= "euclidean"
                % The display window: a square that holds r up to the
                % larger end of the range of the radial variable.
                R = max(abs(w(1:2)));
                if R == 0
                    R = 1;
                end
                w = [-R R -R R];
            end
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
            idx = app.plottedIndices();
            if app.View == "line" || app.View == "delay"
                text = app.Model.Variables(idx) + " = " + compose(fmt, u(idx));
                return
            end
            if app.Coordinates ~= "euclidean"
                text = "(" + strjoin(app.Model.Variables(idx) + " = " + compose(fmt, u(idx).'), ", ") + ")";
                return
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
            w = app.modelZRange(idx);
            if ~isempty(w)
                return
            end
            c = givenOrZero(app.Slice(idx));
            r = max(1, abs(c));
            w = [c - r, c + r];
            if app.Coordinates == "spherical"
                R = max(abs(app.Window));
                w = [-R R];
            end
        end

        function afterZChange(app, msg)
            % Redraw after the z axis changed: the nullclines go off in the
            % 3D view, the notes follow the view, and the search runs again.
            if app.ZIndex > 0
                app.NullclinesOn = false;
            end
            app.releaseHeld();
            app.updateThreeDNote();
            msg = msg + app.dropWrongGrid();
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
            app.selectPlaneTab(true);
        end

        function openTimeTab(app)
            % A one-variable ODE opens on the Time tab: x against t says
            % more than the line. When the app chose that tab, the next
            % model with a plane leaves it. The note of that is on the tab
            % group, which stays when the plane is replaced.
            tabs = app.Ui.Tabs;
            if app.View == "line"
                if tabs.SelectedTab ~= app.Ui.TimeTab
                    tabs.SelectedTab = app.Ui.TimeTab;
                    setappdata(tabs, "pcTimeByApp", true);
                end
                app.Times.show();
                app.updateColorLine();
            elseif isappdata(tabs, "pcTimeByApp")
                rmappdata(tabs, "pcTimeByApp");
                if tabs.SelectedTab == app.Ui.TimeTab
                    app.selectPlaneTab(true);
                    app.placeLabels();
                end
            end
        end

        function updateColorLine(app)
            % The line under the plot says what its marks and colors mean and
            % what a click does, for the view that shows.
            if app.modelGone()
                return
            end
            if ~isfield(app.Ui, "ColorLine") || ~isvalid(app.Ui.ColorLine)
                return
            end
            app.updateRunButtons();
            app.Ui.ColorLine.Text = char(strjoin(app.colorParts(), " &nbsp; "));
            tip = regexprep(strjoin(app.colorParts(), "   "), ...
                ["<[^>]*>" "&nbsp;" "&#\d+;"], ["" " " ""]);
            if app.wheelZooms()
                tip = tip + " " + app.MouseTip;
            elseif app.turnShows()
                tip = tip + " " + app.TurnTip;
            end
            % The delay view draws nothing, so its 2D plot has no zoom of
            % MATLAB to lose, and the diagram of the model needs the callback.
            if app.wheelZooms() || app.turnShows() || app.diagramAlone() ...
                    || (app.View == "delay" && app.Ui.Tabs.SelectedTab ~= app.Ui.TimeTab)
                % Writing the property of the figure costs a few milliseconds, so it
                % is written only when it changes.
                if isempty(app.WheelFcn)
                    app.WheelFcn = @(~, ev) app.onWheel(ev);
                end
                if ~isequal(app.Figure.WindowScrollWheelFcn, app.WheelFcn)
                    app.Figure.WindowScrollWheelFcn = app.WheelFcn;
                end
            else
                % A figure callback stops the wheel zoom that MATLAB gives every
                % axes of the window, so onWheel zooms the plane and the diagram
                % itself. It is set while the 2D plot or the 3D view shows, and
                % while the diagram shows without the plane, since MATLAB gives
                % an axes with a ButtonDownFcn no zoom: the Time tab keeps the
                % zoom of MATLAB.
                if ~isempty(app.Figure.WindowScrollWheelFcn)
                    app.Figure.WindowScrollWheelFcn = '';
                end
            end
            app.Ui.ColorLine.Tooltip = char(tip);
            % Every change of the selected tab comes through here. The 3D tab
            % has a button Pop out of its own, so the row shows none there.
            app.Ui.PopBtn.Visible = app.Ui.Tabs.SelectedTab ~= app.Ui.Grid3.Parent;
        end

        function tf = wheelZooms(app)
            % True while the 2D plot of a model with a window shows: its
            % tab is chosen, and so is every tab around the plane.
            tabs = app.Ui.Tabs;
            tf = tabs.SelectedTab ~= app.Ui.TimeTab && tabs.SelectedTab ~= app.Ui.Grid3.Parent ...
                && app.ZIndex == 0 && app.View ~= "delay" && app.planeShows();
        end

        function tf = turnShows(app)
            % True while the 3D view shows: the mouse turns and zooms it.
            tf = app.Ui.Tabs.SelectedTab == app.Ui.Grid3.Parent && app.ZIndex > 0 ...
                && app.planeShows();
        end

        function tf = planeShows(app)
            % True while every tab around the plane is chosen.
            tf = true;
            tab = ancestor(app.Ui.Tabs, "uitab");
            while tf && ~isempty(tab)
                tf = isequal(tab.Parent.SelectedTab, tab);
                tab = ancestor(tab.Parent, "uitab");
            end
        end

        function tf = diagramAlone(app)
            % True while the narrow layout of Studio shows the diagram, which
            % hides the plane.
            tf = ~isempty(app.Studio) && isvalid(app.Studio) ...
                && app.Studio.LayoutMode == "narrow" && isfield(app.Studio.Panels, "Diagram");
            if ~tf
                return
            end
            h = app.Studio.Panels.Diagram;
            while tf && ~isa(h, "matlab.ui.Figure")
                if isa(h, "matlab.ui.container.Tab")
                    tf = isequal(h.Parent.SelectedTab, h);
                end
                h = h.Parent;
            end
        end

        function watchViews(app)
            % A wheel callback of a figure stops the zoom of every axes in
            % it, so it is set only while the plane shows: the line under
            % the plot is made again when a view around the plane changes.
            tab = ancestor(app.Ui.Tabs, "uitab");
            while ~isempty(tab)
                app.ViewListeners(end+1) = addlistener(tab.Parent, "SelectedTab", ...
                    "PostSet", @(~, ~) app.onView());
                tab = ancestor(tab.Parent, "uitab");
            end
        end

        function onView(app)
            % A tab group also changes while the window is being closed.
            if isvalid(app) && isvalid(app.Figure) && ~app.Figure.BeingDeleted && isvalid(app.Ui.Tabs)
                app.updateColorLine();
            end
        end

        function parts = colorParts(app)
            isMap = app.Model.IsMap;
            if app.Ui.Tabs.SelectedTab == app.Ui.TimeTab
                what = "t";
                if isMap
                    what = "n";
                end
                parts = "Each variable against " + what + ".";
                if nnz(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items)) > 1
                    parts = ["Color: one per run, as in the plane." "Line style: one per variable."];
                end
                return
            end
            parts = strings(1, 0);
            if app.View == "delay"
                parts = "A delay model: start runs in the Run tab.";
                return
            elseif app.View == "cobweb"
                parts = ["graph of the map and the diagonal" "click to start iterating"];
                if app.ClickMode == "Equilibrium"
                    parts(2) = "click to find a fixed point";
                elseif isempty(app.runTime())
                    parts(2) = "give N, then " + parts(2);
                end
                if any(cellfun(@(c) isa(c, "phasecont.Point"), app.Items)) || ~isempty(app.AutoEquilibria)
                    parts = [parts(1) "&#9679; stable &nbsp; &#9675; unstable or marginal" parts(2)];
                end
                return
            elseif app.View == "line"
                v = app.Model.Variables(app.XIndex);
                if app.Model.Autonomous
                    parts = "graph: " + v + "' against " + v;
                end
            elseif app.NullclinesOn && app.ZIndex == 0 && ~app.Model.IsDelay ...
                    && app.missingText() == ""
                idx = [app.XIndex app.YIndex];
                % Two bars, joined for a solid line and apart for a dashed one.
                marks = ["&#9644;&#9644;" "&#9644; &#9644;"];
                colors = app.KeyColorsLight;
                if isprop(app.Figure, "Theme") && string(app.Figure.Theme.BaseColorStyle) == "dark"
                    colors = app.KeyColorsDark;
                end
                for k = find(app.drawnNullclines())
                    v = app.Model.Variables(idx(k));
                    text = v + "' = 0";
                    if isMap
                        text = v + "(n+1) = " + v;
                    end
                    hex = sprintf("%02x%02x%02x", round(255 * colors(k, :)));
                    % uilabel keeps the color of a font tag, not of a style.
                    parts(end+1) = "<font color=""#" + hex + """>" + marks(k) ...
                        + " " + text + "</font>"; %#ok<AGROW>
                end
            end
            if app.HeldAt ~= "" || ~isempty(findobj(app.Axes, "-regexp", "Tag", "^pc-held-"))
                if app.HeldAt == ""
                    parts(end+1) = "faded: held curves";
                else
                    parts(end+1) = "faded: held at " + app.HeldAt;
                end
            end
            if ~isempty(app.ManifoldRuns)
                % Only the kinds that are drawn: a surface has no lines.
                hex = @(c) sprintf("%02x%02x%02x", round(255 * c));
                ahead = cellfun(@(r) r.TSpan(2) > r.TSpan(1), app.ManifoldRuns);
                kinds = strings(1, 0);
                if any(ahead)
                    kinds(end+1) = "<font color=""#" + hex(app.UnstableColor) + """>&#9644; unstable</font>";
                end
                if any(~ahead)
                    kinds(end+1) = "<font color=""#" + hex(app.StableColor) + """>&#9644; stable</font>";
                end
                parts(end+1) = strjoin(kinds, " ") + " manifold";
            end
            % A delay model has no search, and none runs while a variable off
            % the axes has no value; a point in Items is still marked.
            off = app.offAxes();
            off = off(isnan(app.Slice(off)));
            if app.EquilibriaOn && ~app.Model.IsDelay && isempty(off) ...
                    || any(cellfun(@(c) isa(c, "phasecont.Point"), app.Items))
                parts(end+1) = "&#9679; stable &nbsp; &#9675; unstable or marginal";
            end
            if app.ZIndex > 0
                parts(end+1) = "drag to rotate";
            end
            % In the 3D view a click also starts on the plane of the z value.
            need = off;
            z = app.ZIndex;
            if z > 0 && isnan(app.Slice(z))
                need = union(off, z);
            end
            if ~isempty(need)
                parts(end+1) = "a click needs a value for " ...
                    + strjoin(app.Model.Variables(need), ", ");
            elseif app.ClickMode == "Equilibrium"
                what = "an equilibrium";
                if isMap
                    what = "a fixed point";
                end
                parts(end+1) = "click to find " + what;
            elseif app.Model.IsDelay
                parts(end+1) = "a delay model: start runs in the Run tab";
            elseif isempty(app.runTime()) && isMap
                parts(end+1) = "give N, then click to iterate from a point";
            elseif isempty(app.runTime())
                parts(end+1) = "give T, then click to start a run";
            elseif isMap
                parts(end+1) = "click to iterate from a point";
            elseif z > 0
                % The label of the axis can be "z = rho cos(phi)": the name.
                parts(end+1) = sprintf("click to start a run on %s = %.4g", ...
                    extractBefore(app.axisLabel(3) + " = ", " = "), app.planeZ());
            else
                parts(end+1) = "click to start a run";
            end
        end

        function timeChanged(app)
            % The items of the plane changed: the Time tab draws them, and
            % the section marks their points.
            app.drawSection();
            if app.TimeLater
                app.TimeOwed = true;
                return
            end
            app.TimeOwed = false;
            if ~isempty(app.Times) && isvalid(app.Times)
                app.Times.refresh();
            end
        end

        function paintOwedTime(app)
            % The end of editParameters, also after an error, a stop or
            % Ctrl-C: a Time tab that still waits for the edit is drawn now.
            if ~isvalid(app)
                return
            end
            app.TimeLater = false;
            if app.TimeOwed && ~app.modelGone()
                app.timeChanged();
            end
        end

        function selectPlaneTab(app, leaveTime)
            % The tab follows the z axis. Setting the tab in code does not
            % call the callback of the tab group. The Time tab stays selected
            % unless LEAVETIME: a redraw of the controls does not take the
            % user out of it, a change of the z axis does.
            ui = app.Ui;
            if nargin < 2
                leaveTime = false;
            end
            if ~leaveTime && ui.Tabs.SelectedTab == ui.TimeTab
                return
            end
            if app.ZIndex > 0
                ui.Tabs.SelectedTab = ui.Grid3.Parent;
            else
                ui.Tabs.SelectedTab = ui.Grid2.Parent;
            end
            app.updateColorLine();
        end

        function onPlaneTab(app, ev)
            % A click on the 3D tab turns the 3D view on with the first
            % variable that is not plotted; a click on the 2D tab turns it
            % off. The Time tab leaves the z axis as it is.
            % The user chose this tab, so a new model keeps it.
            if app.modelGone()
                return
            end
            if isappdata(app.Ui.Tabs, "pcTimeByApp")
                rmappdata(app.Ui.Tabs, "pcTimeByApp");
            end
            app.updateColorLine();
            if ev.NewValue == app.Ui.TimeTab
                app.guard(@() app.Times.show());
                return
            end
            want3 = ev.NewValue == app.Ui.Grid3.Parent;
            if want3 == (app.ZIndex > 0)
                % The labels of an axes that was never on screen are placed
                % for the size it has now.
                app.placeLabels();
                return
            end
            if ~want3
                app.guard(@() app.userZAxis(app.NoZ));
                return
            end
            app.rememberNullclines();
            others = setdiff(1:numel(app.Model.Variables), [app.XIndex app.YIndex], "stable");
            if isempty(others)
                app.selectPlaneTab(true);
                app.setStatus("The 3D view needs a model with three states or more.");
                return
            end
            last = app.Last3D;
            if ~isempty(last) && any(app.Model.Variables(others) == last.Name)
                app.guard(@() app.comeBack3D(last));
                return
            end
            app.guard(@() app.firstThreeD(app.Model.Variables(others(1))));
        end

        function rememberNullclines(app)
            % The user leaves the 2D view, which switches the nullclines off.
            app.Marks = bitand(app.Marks, bitcmp(app.Nulls3DBit));
            if app.NullclinesOn
                app.Marks = bitor(app.Marks, app.Nulls3DBit);
            end
        end

        function userZAxis(app, name)
            % The z axis as the user chose it: the nullclines that the 3D
            % view switched off come back with the 2D view. The method
            % setZAxis of a script leaves them off.
            if app.ZIndex == 0 && name ~= app.NoZ
                app.rememberNullclines();
            end
            back = app.ZIndex > 0 && name == app.NoZ ...
                && bitand(app.Marks, app.Nulls3DBit) ~= 0;
            if back
                app.NullclinesOn = true;
            end
            was = app.ZIndex;
            try
                app.setZAxis(name);
                if app.ZIndex ~= was
                    % A z variable chosen in the list: its range holds the
                    % runs, as at the first click on the 3D tab.
                    app.fitThreeD();
                end
            catch err
                % The 3D view stays, and so do its nullclines off.
                if back
                    app.NullclinesOn = false;
                end
                rethrow(err);
            end
            if back
                app.Marks = bitand(app.Marks, bitcmp(app.Nulls3DBit));
            end
        end

        function comeBack3D(app, last)
            % The 3D view as it was left: the z variable, its range and the
            % rotation.
            app.setZAxis(last.Name);
            app.setZWindow(last.Range);
            app.Axes.View = last.View;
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
                zlabel(ax, app.axisLabel(3), Interpreter = "none");
            end
        end

        function applyAspect(app)
            % Equal scales in the coordinate systems that have circles: 2D
            % polar (coordinates or guide) with one unit the same length on
            % both axes, cylindrical equal in x and y with the box of the
            % window, spherical equal in x, y and z. Euclidean axes without a
            % guide stay as they were.
            ax = app.Axes;
            want = "";
            if app.View ~= "cobweb"
                if app.ZIndex == 0 && (app.Coordinates == "polar" || app.Grid == "polar")
                    want = "2d";
                elseif app.ZIndex > 0 && (any(app.Coordinates == ["cylindrical" "spherical"]) ...
                        || any(app.Grid == ["cylindrical" "spherical"]))
                    want = "cylindrical";
                    if any([app.Coordinates app.Grid] == "spherical")
                        want = "spherical";
                    end
                end
            end
            if want == ""
                if app.AspectSet
                    ax.DataAspectRatioMode = "auto";
                    if app.ZIndex > 0
                        ax.PlotBoxAspectRatio = [1 1 1];
                    else
                        ax.PlotBoxAspectRatioMode = "auto";
                    end
                    app.AspectSet = false;
                end
                return
            end
            w = app.Window;
            switch want
                case "2d"
                    ax.DataAspectRatio = [1 1 1];
                case "spherical"
                    ax.DataAspectRatio = [1 1 1];
                otherwise
                    % As many units of z as the z range over the x range on
                    % the length of one unit of x: the box is as tall as it
                    % is wide.
                    ax.DataAspectRatio = [1 1 (app.ZWindow(2) - app.ZWindow(1)) / max(w(2) - w(1), w(4) - w(3))];
            end
            ax.PlotBoxAspectRatioMode = "auto";
            app.AspectSet = true;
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
            % delete of text would remove the file it names.
            if isa(app.LimListeners, "event.listener")
                delete(app.LimListeners);
            end
            app.LimListeners = event.listener.empty;
            if isa(app.LimTimer, "timer") && isvalid(app.LimTimer)
                stop(app.LimTimer);
                delete(app.LimTimer);
            end
            app.LimTimer = [];
        end

        function onLimits(app)
            % A limit changed. Wait until the limits stop changing, then
            % take them over once (onLimitsSettled), not once per frame.
            if app.modelGone()
                return
            end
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
            if isvalid(app) && app.modelGone()
                return
            end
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
            T = app.runTime();
            if isempty(T)
                error("phasecont:app:missingTime", ...
                    "Enter the integration length T first.");
            end
            mine = app.Generation;
            m = app.Model;
            p = app.Params;
            tr = app.solveRuns(x0, T);
            if isvalid(app) && ~isempty(app.ClickHook)
                app.ClickHook();
            end
            % A callback of the solve can close the window or take another
            % model, and then there is no plane to draw on.
            if ~isvalid(app)
                return
            end
            if app.overtaken(mine, m, p)
                tr = tr([]);
                return
            end
            % A run of one row took no step: the start itself failed.
            none = all(arrayfun(@(r) isscalar(r.T), tr));
            if none
                msg = sprintf("No run from %s.", app.coordText(x0, "%.4g"));
            else
                msg = sprintf("Integrated from %s over |t| up to %.4g.", app.coordText(x0, "%.4g"), T);
            end
            stops = strings(1, 0);
            app.LastRuns = num2cell(tr);
            for k = 1:numel(tr)
                app.Items{end+1} = tr(k);
                app.drawItem(tr(k));
                if tr(k).Stop ~= "End"
                    stops(end+1) = " Stopped early at t = " + sprintf("%.4g", tr(k).T(end)) ...
                        + " (" + tr(k).Stop + ")" + app.stopReason(tr(k)); %#ok<AGROW>
                end
            end
            if none
                % Forward and backward fail alike at the start: say it once.
                stops = unique(stops, "stable");
            end
            app.setStatus(msg + strjoin(stops, ""));
        end

        function h = largestStep(app, len)
            % The Hmax of a run over the time LEN.
            if app.Model.Autonomous
                h = len / app.HmaxDivisor;
            else
                h = len / app.HmaxDivisorForced;
            end
        end

        function n = stepLimit(app)
            % The MaxSteps that a run of the plane has now.
            n = app.MaxSteps;
            if isempty(n)
                n = app.DefaultMaxSteps;
            end
        end

        function args = stepArgs(app)
            % MaxSteps for simulate, only when the user typed one.
            args = {};
            if ~isempty(app.MaxSteps)
                args = {"MaxSteps", app.MaxSteps};
            end
        end

        function text = stopReason(app, run)
            % What the run of an ODE that stopped early says after "(STOP)".
            switch run.Stop
                case "MaxSteps"
                    text = sprintf(": it reached Max steps = %d; change Max steps under More.", app.stepLimit());
                case "Error"
                    text = phasecont.internal.planeErrorText(run.Warnings);
                case "StepTooSmall"
                    text = ": the step length became too small; the solution may blow up, " ...
                        + "or the model may be stiff there.";
                otherwise
                    text = ".";
            end
        end

        function x0 = startState(app, x, y, z)
            % The full start state of a click: the point gives the plotted
            % variables, the others come from the start values.
            if app.View == "line" || app.View == "delay"
                x0 = x;
                return
            end
            given = [app.XIndex app.YIndex];
            if app.ZIndex > 0 && nargin > 3
                given(end+1) = app.ZIndex;
            end
            x0 = app.startValues(setdiff(1:numel(app.Slice), given, "stable"));
            if app.Coordinates ~= "euclidean"
                % The click is a display point; the run starts at its
                % model coordinates.
                P = [x y];
                if app.ZIndex > 0
                    if nargin > 3
                        P(3) = z;
                    else
                        P(3) = app.planeZ();
                    end
                end
                Q = phasecont.internal.coordMap.inverse(app.Coordinates, app.Convention, P);
                x0(app.plottedIndices()) = Q;
                return
            end
            x0(app.XIndex) = x;
            x0(app.YIndex) = y;
            if nargin > 3
                x0(app.ZIndex) = z;
            end
        end

        function tr = iterateFrom(app, x, y)
            % Iterate a map N steps from a click (SPEC 8z). The cobweb
            % view uses the x of the click only.
            if app.View == "cobweb"
                x0 = x;
            else
                x0 = app.startState(x, y);
            end
            tr = app.iterateState(x0);
        end

        function tr = iterateState(app, x0)
            % Iterate a map N steps from the full start state X0 and draw
            % the iterates.
            N = app.runTime();
            if isempty(N)
                error("phasecont:app:missingTime", ...
                    "The model has no @ total. Enter the number of iterates N first.");
            end
            ws = [warning("off", "phasecont:simulate:stoppedEarly"), ...
                warning("off", "phasecont:simulate:ignoredOption")];
            restore = onCleanup(@() warning(ws));
            mine = app.Generation;
            m = app.Model;
            p = app.Params;
            tr = phasecont.simulate(app.Model, x0, [0 N], Params = app.Params);
            clear restore
            if isvalid(app) && ~isempty(app.ClickHook)
                app.ClickHook();
            end
            if ~isvalid(app)
                return
            end
            if app.overtaken(mine, m, p)
                tr = tr([]);
                return
            end
            app.LastRuns = {tr};
            app.Items{end+1} = tr;
            app.drawItem(tr);
            if app.View == "cobweb"
                msg = sprintf("Iterated from x = %.4g", x0(1));
            else
                msg = sprintf("Iterated from (%.4g, %.4g)", x0(app.XIndex), x0(app.YIndex));
            end
            msg = msg + " for " + counted(N, "step", "steps") + ".";
            if tr.Stop ~= "End"
                % The reason goes first: the sentence on the stop ends the line.
                if tr.Stop == "Error"
                    msg = msg + " The values became infinite or NaN.";
                end
                msg = msg + sprintf(" Stopped early at n = %d (%s).", tr.T(end), tr.Stop);
            end
            app.setStatus(msg);
        end

        function tf = overtaken(app, mine, m, p)
            % True when a callback changed the plane while a click run was
            % computed: the run belongs to what was there before and is not
            % drawn.
            tf = app.Generation ~= mine || app.Model ~= m || ~isequal(app.Params, p);
            if tf
                app.setStatus(strip(app.Status + " The run was not drawn, because " ...
                    + "the plane changed while it was computed. Start it again."));
            end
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
                if app.Coordinates ~= "euclidean"
                    text = text + " (J is in the model coordinates.)";
                end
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
            if app.Coordinates ~= "euclidean"
                app.drawEigenvectorsMapped(pt, c);
                return
            end
            [V, ~] = eig(c.Jacobian);
            range = [app.Window(2) - app.Window(1), app.Window(4) - app.Window(3)];
            at = app.toDisplay([pt.U(app.XIndex) pt.U(app.YIndex)]);
            x0 = at(1);
            y0 = at(2);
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

        function handBranches(app, file)
            % Give the Branch items of the plane to the Run panel, which
            % draws them and keeps them for the next save. Each Branch has
            % one owner. FILE is the session they came from, which Copy as
            % script names.
            isBr = cellfun(@(c) isa(c, "phasecont.Branch"), app.Items);
            if ~any(isBr) || isempty(app.Studio.Runner) || ~isvalid(app.Studio.Runner)
                return
            end
            list = app.Items(isBr);
            app.Items = app.Items(~isBr);
            app.Studio.Runner.loadBranches(list);
            d = dir(file);
            app.Studio.Runner.noteSource(string(fullfile(d.folder, d.name)));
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
            % KIND "values" (a start value of a plotted variable, or T) only
            % brings the boxes of those panels up to date: no mark is drawn
            % again and no result is dropped.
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
            app.Generation = app.Generation + 1;
            app.forgetRuns();
        end

        function text = describeLoaded(app)
            nTr = sum(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items));
            nEq = sum(cellfun(@(c) isa(c, "phasecont.Point"), app.Items));
            nBr = numel(app.diagramBranches());
            text = "Loaded " + counted(nTr, "trajectory", "trajectories") + " and " ...
                + counted(nEq, "equilibrium", "equilibria") + ".";
            if nBr > 0
                text = text + " " + counted(nBr, "branch is", "branches are") + " in the diagram.";
            end
        end

        function setStatus(app, text)
            if app.AngleNote ~= ""
                text = text + " " + app.AngleNote;
                app.AngleNote = "";
            end
            app.Status = text;
            if isfield(app.Ui, "Status") && isvalid(app.Ui.Status)
                app.Ui.Status.Text = char(text);
                app.Ui.Status.Tooltip = char(text);
                app.fitRows();
                app.mirrorStatus();
            end
        end

        function mirrorStatus(app)
            % The status of the plane is a small label in the settings
            % column, so it goes to the status line of the window as well.
            st = app.Studio;
            if ~isempty(st) && isvalid(st) && ~isempty(st.Figure) && isvalid(st.Figure) ...
                    && app.Status ~= ""
                st.setStatus(app.Status);
            end
        end

        function sayNoRun(app)
            % Add to the status why the Run panel can start no run on this
            % model, when it cannot.
            if isempty(app.Studio) || ~isvalid(app.Studio) || isempty(app.Studio.Runner) ...
                    || ~isvalid(app.Studio.Runner)
                return
            end
            why = app.Studio.Runner.noStart();
            if why ~= "" && ~contains(app.Status, why)
                app.setStatus(strip(app.Status + " " + why));
            end
        end

        function takeCases(app, f)
            % The bar of the window shows the cases of a session file (F, from
            % readApp), and none when the file has none.
            if ~isempty(app.Studio) && isvalid(app.Studio)
                list = [];
                if isstruct(f) && isfield(f, "cases")
                    list = f.cases;
                end
                note = app.Studio.loadCases(list);
                if note ~= ""
                    app.setStatus(app.Status + " " + note);
                end
            end
        end

        % ---- the side column ----

        function text = delayText(app)
            % What the status says of a delay model.
            if app.View == "delay"
                text = app.DelayViewText;
            else
                text = "A delay model: the plane draws no arrows, nullclines, " ...
                    + "equilibria or runs for it. Start runs in the Run tab.";
            end
        end

        function takeSessionRun(app, f)
            % The boxes of the Run tab that the session file F (from
            % readApp, or empty) keeps under run. Without the key they stay
            % as a new model has them.
            if isfield(f, "ensemble") && ~isempty(app.Studio) && isvalid(app.Studio) ...
                    && ~isempty(app.Studio.Ensembler) && isvalid(app.Studio.Ensembler)
                note = app.Studio.Ensembler.loadFields(f.ensemble);
                if note ~= ""
                    app.setStatus(app.Status + " " + note);
                end
            end
            if ~isfield(f, "run") || isempty(app.Studio) || ~isvalid(app.Studio) ...
                    || isempty(app.Studio.Runner) || ~isvalid(app.Studio.Runner)
                return
            end
            note = app.Studio.Runner.loadFields(f.run);
            if note ~= ""
                app.setStatus(app.Status + " " + note);
            end
        end

        function takeSessionRows(app)
            % The slider rows of the session file that was just read. A file
            % without them means the usual rows of the model.
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                app.Sliders.sync();
                rows = app.SessionRows;
                if isempty(rows)
                    init = app.modelStart();
                    rows = app.Sliders.openedRows(init(1));
                end
                app.Sliders.setRows(rows);
                if ~isempty(app.SessionRows)
                    app.Sliders.keepChoice();
                end
            end
            app.noteLineRange();
            app.SessionRows = [];
        end

        function P = orbitAxesPoints(app, P)
            % Model states (2-by-K, in the order of the variables) as points
            % of the axes.
            if app.XIndex == 2
                P = P([2 1], :);
            end
        end

        function w = orbitWindow(app)
            % The window in the order of the variables, or [] where the axes
            % do not show the variables themselves.
            w = [];
            if app.Coordinates == "euclidean" && numel(app.Model.Variables) == 2 ...
                    && ~any(app.angleOf([app.XIndex app.YIndex]))
                w = app.Window;
                if app.XIndex == 2
                    w = w([3 4 1 2]);
                end
            end
        end

        function ax = orbitAxes(app)
            % The axes the closed-orbit marks go on, or [].
            ax = [];
            if app.Coordinates == "euclidean" && app.ZIndex == 0 && app.View == "ode" ...
                    && ~any(app.angleOf([app.XIndex app.YIndex]))
                ax = app.Axes;
            end
        end

        function orbitStatus(app, text)
            if isempty(app.orbitAxes())
                text = text + " Marks are drawn in the 2D euclidean view only.";
            end
            app.setStatus(text);
        end

        function redrawOrbits(app)
            if ~isempty(app.Orbits) && isvalid(app.Orbits)
                app.Orbits.redraw();
            end
        end

        function checkOrbits(app, dragging)
            % The model or a parameter changed. In a drag a check that takes
            % long waits for the release.
            panel = app.Orbits;
            if isempty(panel) || ~isvalid(panel)
                return
            end
            if dragging && ~isempty(panel.Result) && ~(panel.LastSeconds < app.DragCheckSeconds)
                return
            end
            panel.refresh();
        end

        function showTraceDet(app, c)
            % C holds the classify result of every point of the Points list,
            % or [] where it has none. The view names them P1, P2, ...
            view_ = app.TraceView;
            if isempty(view_) || ~isvalid(view_)
                return
            end
            what = "equilibria";
            if app.Model.IsMap
                what = "fixed points";
            end
            ok = find(~cellfun(@isempty, c));
            why = "";
            if numel(app.Model.Variables) ~= 2
                why = "The T-D view needs a model with two variables.";
            elseif ~app.Model.Autonomous
                why = "The T-D view needs a model that does not use t.";
            elseif app.Model.IsDelay
                why = "A delay model: the plane has no equilibrium search.";
            elseif ~app.EquilibriaOn
                why = "Turn on Find equilibria (under More) to see the points here.";
            elseif isempty(ok)
                why = "No " + what + " in the window.";
            end
            if why ~= ""
                view_.showNote(why);
            else
                names = app.pointNames(numel(c));
                % A click in the view is a click on the row of the Points
                % list; OK gives the row of each point shown.
                view_.Picked = @(k) app.guard(@() app.onPointRow(struct("Indices", [ok(k) 1])));
                view_.show(names(ok), [c{ok}], app.Model.IsMap);
            end
        end

        function dropWidgets(app)
            for w = {app.TraceView, app.Orbits}
                if ~isempty(w{1}) && isvalid(w{1})
                    delete(w{1});
                end
            end
            app.TraceView = [];
            app.Orbits = [];
        end

        function report(app, err)
            % Show an error from a callback.
            text = phasecont.app.RunPanel.plainError(err);
            if err.identifier == "phasecont:app:missingTime" && app.Model.IsMap
                % A click needs N, and nothing on the screen is named @ total.
                text = "Enter the number of iterates N first.";
            end
            if contains(string(err.message), "singular matrix") && app.notIsolated()
                text = "The equilibria are not isolated, so a search from a click cannot" ...
                    + " settle on one: pick one in the Points list.";
            end
            app.setStatus(text);
            if ~isempty(app.Figure) && isvalid(app.Figure) && logical(app.Figure.Visible)
                uialert(app.Figure, text, "PhaseCont", Icon = "warning");
            end
        end

        % ---- automatic equilibria ----

        function [P, loose] = shownPoints(app, w, zw)
            % The runs, points and equilibria on screen as rows of the
            % coordinates of the axes; LOOSE marks the rows of runs that
            % have not settled. A run settles when it reached its end and on
            % each axis its extent is at most SettleFactor times the extent
            % without its last quarter (by time). Such a run counts in full.
            % Any other one counts only until it leaves a box ten times as
            % wide as the window W and z range ZW. Without them they are those
            % on screen, and the equilibria of the search are rows too; with
            % them (Fit) those are left out (foundRows).
            idx = app.plottedIndices();
            if app.oneAxis()
                idx = app.XIndex;
            end
            d = numel(idx);
            if nargin < 2
                w = app.Window;
                zw = app.ZWindow;
            end
            center = [mean(w(1:2)) mean(w(3:4)) mean(zw)];
            sides = [w(2) - w(1), w(4) - w(3), diff(zw)];
            P = zeros(0, d);
            loose = false(0, 1);
            states = cell(1, 0);
            for k = 1:numel(app.Items)
                it = app.Items{k};
                if isa(it, "phasecont.Point")
                    states{end+1} = it.U; %#ok<AGROW>
                elseif isa(it, "phasecont.Trajectory")
                    Q = app.toDisplay(it.X(:, idx));
                    Q = Q(:, 1:d);
                    settled = it.Stop == "End" && settles(it.T, Q, sides(1:d), app.SettleFactor);
                    if ~settled
                        far = any(~(abs(Q - center(1:d)) <= 5 * sides(1:d)), 2);
                        Q = Q(1:find([far; true], 1) - 1, :);
                    end
                    P = [P; Q]; %#ok<AGROW>
                    loose = [loose; repmat(~settled, size(Q, 1), 1)]; %#ok<AGROW>
                end
            end
            if nargin < 2
                for pt = app.AutoEquilibria
                    states{end+1} = pt.U; %#ok<AGROW>
                end
            end
            for k = 1:numel(states)
                Q = app.toDisplay(states{k}(idx).');
                P = [P; Q(:, 1:d)]; %#ok<AGROW>
            end
            for s = app.AutoSingular(1:end * (nargin < 2))
                P = [P; s.Display(1:d)]; %#ok<AGROW>
            end
            loose(end+1:size(P, 1), 1) = false;
            keep = all(isfinite(P), 2);
            P = P(keep, :);
            loose = loose(keep);
        end

        function E = foundRows(app, d, noLine, more)
            % The equilibria that the search found and those of MORE, one
            % row each, in the first D coordinates of the axes; with NOLINE
            % without those that have a zero eigenvalue, the points of a
            % line.
            E = zeros(0, d);
            idx = app.plottedIndices();
            if app.oneAxis()
                idx = app.XIndex;
            end
            for pt = [reshape(app.AutoEquilibria, 1, []), more]
                if noLine && app.zeroRate(pt)
                    continue
                end
                Q = app.toDisplay(pt.U(idx).');
                E = [E; Q(:, 1:d)]; %#ok<AGROW>
            end
            for s = app.AutoSingular
                E = [E; s.Display(1:d)]; %#ok<AGROW>
            end
            E = E(all(isfinite(E), 2), :);
        end

        function [w, zw] = fittedWindow(app)
            % The window and z range that fitWindow sets; W is empty when
            % there is nothing to fit.
            [box, zbox] = app.fitBox();
            P = app.shownPoints(box, zbox);
            % The state that a diagram click marked, and its cycle. The
            % opening window does not count them (shownPoints).
            if ~isempty(app.Moved)
                Q = app.axisRows([app.Moved.U(:).'; app.Moved.Orbit]);
                P = [P; Q(all(isfinite(Q), 2), :)];
            end
            % The data and the curve of the Fit tab. The opening window does not
            % count them either.
            for h = reshape(findobj(app.Axes, "-regexp", "Tag", "^pc-fit-(data|curve|path)$"), 1, [])
                Q = [h.XData(:) h.YData(:)];
                if size(P, 2) == 3
                    Q(:, 3) = h.ZData(:);
                end
                Q = Q(:, 1:size(P, 2));
                P = [P; Q(all(isfinite(Q), 2), :)]; %#ok<AGROW>
            end
            % An equilibrium of the search inside the margin of the runs and
            % points is in sight already and does not widen the window. The
            % search finds others in every window: counting those would move
            % the window on the next press.
            % A line of equilibria runs through every window: its points,
            % counted, would widen the window at each press.
            % The equilibria of the box count too: a window zoomed far in
            % found only those inside it.
            pts = app.equilibriaOfBox(box, zbox);
            zero = arrayfun(@(pt) app.zeroRate(pt), pts);
            noLine = app.notIsolated() || nnz(zero) >= app.LineCount;
            E = app.foundRows(size(P, 2), noLine, pts);
            if ~isempty(P)
                out = false(size(E, 1), 1);
                for k = 1:size(P, 2)
                    r = paddedRange(P(:, k));
                    out = out | E(:, k) < r(1) | E(:, k) > r(2);
                end
                E = E(out, :);
            end
            P = [P; E];
            zw = app.ZWindow;
            w = [];
            if isempty(P)
                return
            end
            switch app.View
                case "cobweb"
                    r = paddedRange(P);
                    w = [r r];
                case "line"
                    r = paddedRange(P);
                    w = [r app.lineRange(r)];
                otherwise
                    w = [paddedRange(P(:, 1)) paddedRange(P(:, 2))];
                    if size(P, 2) == 3
                        zw = paddedRange(P(:, 3));
                    end
            end
            w = app.turnWindow(w);
        end

        function pts = equilibriaOfBox(app, w, zw)
            % The equilibria of the box W and z range ZW of Fit; none when
            % the window is that box, whose search is on screen already, or
            % where the search is off, does not apply or fails.
            pts = phasecont.Point.empty(1, 0);
            if sameRanges(w, app.Window) && sameRanges(zw, app.ZWindow) ...
                    || ~app.EquilibriaOn || app.Coordinates ~= "euclidean" ...
                    || ~app.autoApplicable() || app.Model.IsDelay || app.missingText() ~= ""
                return
            end
            try
                pts = reshape(app.searchBox(w, zw), 1, []);
            catch
                % The box can leave the domain of the model.
            end
        end

        function [w, zw] = fitBox(app)
            % The box by which Fit cuts a run that has not settled: the
            % window the model opens with, widened to the start of every run,
            % every clicked point and the state a diagram click marked. It
            % does not depend on the window on screen.
            w = app.defaultWindow(app.XIndex, app.YIndex);
            zw = app.ZWindow;
            if app.ZIndex > 0
                if app.Coordinates == "spherical"
                    zw = w(1:2);
                else
                    zw = app.defaultZWindow(app.ZIndex);
                end
            end
            S = zeros(0, numel(app.Model.Variables));
            for k = 1:numel(app.Items)
                it = app.Items{k};
                if isa(it, "phasecont.Trajectory")
                    S(end+1, :) = it.X(1, :); %#ok<AGROW>
                elseif isa(it, "phasecont.Point")
                    S(end+1, :) = it.U(:).'; %#ok<AGROW>
                end
            end
            if ~isempty(app.Moved)
                S = [S; app.Moved.U(:).'];
            end
            if isempty(S)
                return
            end
            Q = app.axisRows(S);
            Q = Q(all(isfinite(Q), 2), :);
            for k = 1:size(Q, 2)
                side = 2 * k + [-1 0];
                box = [w, zw];
                r = [min([box(side(1)); Q(:, k)]), max([box(side(2)); Q(:, k)])];
                if k == 3
                    zw = r;
                else
                    w(side) = r;
                end
            end
        end

        function w = openingWindow(app, P, loose)
            % The window that holds the rows P by the rule of openingRange,
            % one axis at a time. A phase line takes its y range from the
            % graph; a cobweb has one variable on both axes.
            w = app.Window;
            for k = 1:size(P, 2)
                side = 2 * k + [-1 0];
                w(side) = openingRange(w(side), P(~loose, k), P(loose, k), ...
                    app.RunReach, app.NarrowFraction);
            end
            if isequal(w, app.Window) || ~app.oneAxis()
                return
            end
            narrowed = diff(w(1:2)) < diff(app.Window(1:2));
            if app.View == "cobweb"
                r = w(1:2);
                if ~narrowed
                    r = [min(r(1), app.Window(3)), max(r(2), app.Window(4))];
                end
                w = [r r];
            else
                r = app.lineRange(w(1:2));
                if ~narrowed
                    r = [min(w(3), r(1)), max(w(4), r(2))];
                end
                w(3:4) = r;
            end
        end

        function firstThreeD(app, name)
            % The first click on the 3D tab: the z range holds what counts,
            % by the rule of the opening window. A script's setZAxis keeps
            % the start value +/- max(1, |value|).
            app.setZAxis(name);
            app.fitThreeD();
        end

        function fitThreeD(app)
            % The z range of a new 3D view: the rule of the opening window.
            if app.ZIndex == 0 || ~isempty(app.modelZRange(app.ZIndex))
                return
            end
            [P, loose] = app.shownPoints();
            if size(P, 2) < 3
                return
            end
            r = openingRange(app.ZWindow, P(~loose, 3), P(loose, 3), ...
                app.RunReach, app.NarrowFraction);
            if ~isequal(r, app.ZWindow)
                app.setZWindow(r);
            end
            app.First3D = struct("Index", app.ZIndex, "Range", app.ZWindow);
        end

        function Q = axisRows(app, states)
            % The states, one in a row, as rows of the coordinates of the
            % axes: one column on a phase line or a cobweb.
            idx = app.plottedIndices();
            if app.oneAxis()
                idx = app.XIndex;
            end
            Q = app.toDisplay(states(:, idx));
            Q = Q(:, 1:numel(idx));
        end

        function ok = autoApplicable(app)
            % True when the search can run: an autonomous ODE or map in the
            % plane view, or in a cobweb that the window opened.
            ok = (app.View ~= "cobweb" || app.CobwebSearch) && app.Model.Autonomous;
        end

        function updateEquilibria(app, announce)
            % Run the search when it is on, then redraw the markers, the
            % labels and the list. A failure goes to the status line. With
            % ANNOUNCE the status says how many points were found.
            if app.Held && app.CobwebSearch && app.View == "cobweb"
                % A search on each step of a held slider makes the drag
                % slow on a cobweb: the marks go, and letting go finds the
                % points again. The list is kept, for the pick.
                delete(findobj(app.Axes, "-regexp", "Tag", ...
                    "^pc-(auto-equilibrium|auto-label|point-name|selected-point)$"));
                return
            end
            app.AutoEquilibria = phasecont.Point.empty;
            app.SelectedIndex = 0;
            app.AutoSingular = app.AutoSingular(1, []);
            app.AxisLine = false;
            app.RoughPoints = zeros(0, 3);
            app.UnevaluatedPoints = zeros(0, 3);
            noStart = false;
            failure = "";
            % A delay model has no search: only a request for one says why.
            if app.EquilibriaOn && (announce || ~app.Model.IsDelay)
                app.SearchCount = app.SearchCount + 1;
                try
                    [app.AutoEquilibria, noStart] = app.searchEquilibria();
                    app.AutoEquilibria = app.onePerTurn(app.AutoEquilibria);
                    if app.Coordinates ~= "euclidean"
                        app.AutoSingular = app.searchSingular();
                        app.dropCovered();
                    end
                catch err
                    failure = phasecont.app.RunPanel.plainError(err);
                end
            end
            missing = "";
            if failure == "" && (app.FieldOn || app.NullclinesOn)
                missing = app.missingText();
            end
            if ~isempty(app.ToFollow)
                app.followPoints(app.ToFollow{:});
            end
            app.drawAuto();
            app.fillAutoTable();
            app.updateCoordNote();
            if isfield(app.Ui, "Note") && isvalid(app.Ui.Note)
                app.Ui.Note.Text = char(strjoin(app.Notes, newline));
                app.fitLeft();
            end
            if failure ~= ""
                % A second search of one change says nothing twice.
                said = "Equilibrium search failed: " + failure;
                if ~contains(app.Status, said)
                    app.setStatus(app.Status + " " + said);
                end
            elseif missing ~= ""
                if ~contains(app.Status, missing)
                    app.setStatus(app.Status + " " + missing);
                end
            elseif announce
                one = "equilibrium";
                many = "equilibria";
                if app.Model.IsMap
                    one = "fixed point";
                    many = "fixed points";
                end
                app.setStatus("Found " + counted(numel(app.AutoEquilibria) ...
                    + numel(app.AutoSingular), one, many) + " in the window.");
            end
            % The sentence of a missed search is about the window searched
            % last: one of an earlier search goes.
            said = withoutMissed(app.Status);
            app.Missed = "";
            if noStart && isempty(app.AutoSingular)
                one = "equilibrium";
                if app.Model.IsMap
                    one = "fixed point";
                end
                none = "The search found no " + one + " inside the window.";
                tail = "There may be none, or the search missed one: try a smaller window.";
                app.Missed = none + " " + tail;
                if contains(said, "Found 0 ")
                    said = strtrim(said + " " + tail);
                else
                    said = strtrim(said + " " + app.Missed);
                end
            end
            if said ~= app.Status
                app.setStatus(said);
            end
            line = app.lineText();
            if line ~= "" && ~contains(app.Status, line)
                app.setStatus(strtrim(app.Status + " " + line));
            end
            % The Time tab of a one-variable model has a line at each one.
            if any(app.View == ["line" "cobweb"]) && ~app.Held
                app.timeChanged();
            end
        end

        function [pts, noStart] = searchEquilibria(app)
            % One phasecont.equilibria call with Window = the box of the
            % plotted variables (AutoGrid starts per axis in 2D, AutoGrid3 in
            % 3D) and the other variables at the slice values. The call keeps
            % the points inside the box, so the list and the plane agree with
            % the same call in a script. A model written in polar,
            % cylindrical or spherical coordinates searches a model-coordinate
            % box instead.
            % NOSTART is true when Newton's method converged from no start.
            % With one variable searchBox can add a point to those of the call.
            if app.Coordinates ~= "euclidean"
                [pts, noStart] = app.searchEquilibriaMapped();
                return
            end
            [pts, noStart] = app.searchBox(app.Window, app.ZWindow);
        end

        function [pts, noStart] = searchBox(app, w, zw)
            % phasecont.equilibria over the window W, and the z range ZW in
            % the 3D view.
            idx = app.plottedIndices();
            if app.View == "cobweb"
                % Both axes show the one variable.
                idx = app.XIndex;
            end
            box = [w(1:2); w(3:4)];
            box = box(1:min(2, numel(idx)), :);
            g = app.AutoGrid;
            if app.ZIndex > 0
                box = [box; zw];
                g = app.AutoGrid3;
            end
            % Only entries of plotted variables can be NaN after this call.
            % The search takes those from the box and does not use them.
            at = app.startValues(app.offAxes());
            at(isnan(at)) = 0;
            [pts, raw] = phasecont.equilibria(app.Model, Window = box, ...
                Variables = app.Model.Variables(idx), At = at, Grid = g, ...
                Params = app.Params);
            noStart = ~any(raw.Converged);
            if isscalar(app.Model.Variables)
                pts = app.withMissed(pts);
            end
        end

        function pts = withMissed(app, pts)
            % One variable: between two neighbouring simple zeros of F
            % (of f(x) - x on a map) at which F' has the same sign lies
            % another zero. Where the search returned such a pair, look
            % between them. The points of PTS stay as they are; what is
            % found comes after them, so they keep their names.
            if numel(pts) < 2
                return
            end
            u = arrayfun(@(q) q.U(1), pts);
            slope = arrayfun(@(q) app.slopeSign(q), pts);
            [u, order] = sort(u(:).');
            slope = slope(order);
            apart = false(size(slope(2:end)));
            for k = find(slope(1:end-1) .* slope(2:end) > 0)
                apart(k) = app.simpleZero(pts(order(k))) && app.simpleZero(pts(order(k + 1)));
            end
            k = find(apart);
            if ~isempty(k)
                pts = [reshape(pts, 1, []), app.zerosBetween(u(k), u(k + 1), slope(k))];
            end
        end

        function s = slopeSign(app, pt)
            % The sign of F' at a zero of one variable; 0 when unknown.
            s = 0;
            ev = pt.Eigenvalues;
            if isscalar(ev) && isfinite(ev)
                s = sign(real(ev) - double(app.Model.IsMap));
            end
        end

        function tf = simpleZero(app, pt)
            % False for a zero that classify reads as degenerate: a double
            % zero is found a little beside its place, with a slope of
            % either sign.
            tf = app.Model.IsMap;
            if ~tf
                c = classifyOrEmpty(pt);
                tf = isempty(c) || c.Hyperbolic;
            end
        end

        function found = zerosBetween(app, a, b, s)
            % Between the zeros A(i) and B(i), at both of which F' has the
            % sign S(i), F has the sign S(i) just right of A(i) and the
            % other one just left of B(i). Halve every interval until it is
            % as small as the rule for equal points (MergeTol of
            % phasecont.equilibria), then solve; all intervals go to the
            % engine together. Nothing is added for one where F does not
            % take both signs (a double zero at an end), where F is not
            % finite (a pole) or where the solve gives no third point of the
            % other slope (a jump).
            found = phasecont.Point.empty(1, 0);
            near = @(x, y) abs(x - y) <= 1e-6 * max(1, abs(y));
            lo = a;
            hi = b;
            % Bit 1: a value of the sign S was met; bit 2: the other sign.
            met = zeros(size(a), "uint8");
            live = true(size(a));
            p = app.Params(:);
            while true
                k = find(live & ~near(lo, hi));
                if isempty(k)
                    break
                end
                x = lo(k) + (hi(k) - lo(k)) / 2;
                F = phasecont.internal.rhsGaps(app.Model, x, p) - double(app.Model.IsMap) * x;
                live(k(~isfinite(F))) = false;
                zero = F == 0;
                same = sign(F) == s(k);
                other = isfinite(F) & ~zero & ~same;
                lo(k(zero | same)) = x(zero | same);
                hi(k(zero | other)) = x(zero | other);
                met(k(zero)) = 3;
                met(k(same)) = bitor(met(k(same)), 1);
                met(k(other)) = bitor(met(k(other)), 2);
            end
            k = find(live & met == 3);
            if isempty(k)
                return
            end
            [q, raw] = phasecont.equilibria(app.Model, lo(k) + (hi(k) - lo(k)) / 2, ...
                Params = app.Params);
            for i = find(raw.Group > 0)
                pt = q(raw.Group(i));
                j = k(i);
                if app.slopeSign(pt) == -s(j) && pt.U > a(j) && pt.U < b(j) ...
                        && ~near(pt.U, a(j)) && ~near(pt.U, b(j))
                    found(end+1) = pt; %#ok<AGROW>
                end
            end
        end

        function pts = searchAround(app)
            % The equilibria of the box WideFactor times as large as the
            % window, about its middle; none where the search does not apply
            % or fails.
            pts = phasecont.Point.empty;
            if app.Coordinates ~= "euclidean" || ~app.autoApplicable() || app.Model.IsDelay || app.missingText() ~= ""
                return
            end
            try
                pts = app.searchBox(widened(app.Window, app.WideFactor), ...
                    widened(app.ZWindow, app.WideFactor));
            catch
                % The wider box can leave the domain of the model.
            end
        end

        function drawAuto(app)
            % A marker (filled when stable, open otherwise, a cross when
            % the eigenvalues are unusable) and a text label with the type
            % of every automatic equilibrium. The colors come from the
            % axes, so they read on a dark and on a light theme.
            ax = app.Axes;
            delete(findobj(ax, "-regexp", "Tag", "^pc-(auto-equilibrium|auto-label|point-name)$"));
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
                anchor = [c{:}];
                word = "  " + app.autoLabelOf(pt);
                [spot, side, stand] = app.labelSpot(anchor, word);
                spot = num2cell(spot);
                text(ax, spot{:}, word, Color = fg, ...
                    BackgroundColor = "none", EdgeColor = "none", Margin = 5, FontSize = 10, ...
                    UserData = anchor, ...
                    HorizontalAlignment = side, VerticalAlignment = stand, ...
                    Clipping = "on", Tag = "pc-auto-label", PickableParts = "none", ...
                    HitTest = "off");
            end
            app.drawAutoSingular(fg);
            app.drawPointNames(fg);
            app.hideCrowded();
            app.drawSelection();
            app.raiseAuto();
        end

        function names = pointNames(app, n)
            % The names of the first N rows of the Points list, the same on
            % the plane, in the list and in the T-D view. A point keeps its
            % name when a new search finds it again (Fit, a zoom, a step of
            % a parameter), also after a window that left it out.
            U = app.listedStates();
            if ~isempty(U) && ~isequaln(U, app.ListedPoints)
                % The points move with the parameters only: a start value or
                % a slice value leaves each where it is.
                at = app.Params;
                if ~isequaln(at, app.NamedAt)
                    % The points have moved: one that left the list is gone.
                    app.NamedStates = app.ListedPoints;
                    app.NameNumbers = app.ListedNumbers;
                end
                [num, mem, memNum] = sameNumbers(app.NamedStates, app.NameNumbers, ...
                    U, isequaln(at, app.NamedAt));
                app.NamedStates = mem;
                app.NameNumbers = memNum;
                app.NamedAt = at;
                app.ListedPoints = U;
                app.ListedNumbers = num;
            end
            names = "P" + app.ListedNumbers(1:n);
        end

        function U = listedStates(app)
            % The points of the Points list, one per row: 0 and the state of
            % a point the search found, then 1 and the place on the plot of
            % one on the singular set.
            m = numel(app.Model.Variables);
            U = zeros(0, m + 1);
            for pt = app.AutoEquilibria
                U(end+1, :) = [0, pt.U(:).']; %#ok<AGROW>
            end
            for s = app.AutoSingular
                row = [1, zeros(1, m)];
                row(1 + (1:numel(s.Display))) = s.Display;
                U(end+1, :) = row; %#ok<AGROW>
            end
        end

        function text = searchText(app)
            % What the Points list holds, for its tooltip and the opening
            % status.
            if ~app.EquilibriaOn && ~app.Model.IsDelay
                % The name of the check box.
                box = "Find equilibria";
                if app.Model.IsMap
                    box = "Find fixed points";
                end
                text = box + " is off: the Points list is empty.";
                return
            end
            what = "equilibria";
            one = "equilibrium";
            if app.Model.IsMap
                what = "fixed points";
                one = "fixed point";
            end
            text = "Points lists the " + what + " inside the window.";
            % Only a search that was run says that it found none.
            if app.EquilibriaOn && ~app.Model.IsDelay && app.missingText() == "" ...
                    && isempty(app.AutoEquilibria) && isempty(app.AutoSingular)
                text = "The search found no " + one + " inside the window.";
            end
            if app.lineText() ~= ""
                text = text + " " + app.lineText();
            end
        end

        function drawPointNames(app, fg)
            % A text with the name of each point of the Points list, beside
            % its marker: the automatic ones first, then those on the
            % singular set.
            anchors = cell(1, 0);
            for pt = app.AutoEquilibria
                c = app.coords(pt.U);
                anchors{end+1} = [c{:}]; %#ok<AGROW>
            end
            for s = app.AutoSingular
                anchors{end+1} = s.Display; %#ok<AGROW>
            end
            names = app.pointNames(numel(anchors));
            for k = 1:numel(anchors)
                [spot, side, stand] = app.nameSpot(anchors{k});
                spot = num2cell(spot);
                text(app.Axes, spot{:}, names(k), Color = fg, Margin = 1, FontSize = 9, ...
                    UserData = anchors{k}, HorizontalAlignment = side, ...
                    VerticalAlignment = stand, Clipping = "on", Tag = "pc-point-name", ...
                    PickableParts = "none", HitTest = "off");
            end
        end

        function text = pointText(app, pt)
            % The state of PT as "x = 1.5, y = 0" with 4 significant digits.
            % As in the list, a plotted coordinate at rounding level of its
            % axis shows as 0, and another one at rounding level of its own
            % start value.
            u = pt.U(:).';
            others = setdiff(1:numel(u), app.plottedIndices());
            hidden = app.hiddenZero(u(others), others);
            u(abs(u) <= app.roundingLevel()) = 0;
            u(others) = hidden;
            text = strjoin(app.Model.Variables(:).' + " = " + compose("%.4g", u), ", ");
        end

        function tiny = roundingLevel(app)
            % For each variable, what is rounding noise: 1e-12 of the length
            % of its axis, and of the longer of x and y for one without an
            % axis or in polar, cylindrical and spherical coordinates.
            w = app.Window;
            tiny = repmat(max(w(2) - w(1), w(4) - w(3)), 1, numel(app.Model.Variables));
            if app.Coordinates == "euclidean"
                tiny(app.XIndex) = w(2) - w(1);
                if ~app.oneAxis()
                    tiny(app.YIndex) = w(4) - w(3);
                end
                if app.ZIndex > 0
                    tiny(app.ZIndex) = diff(app.ZWindow);
                end
            end
            tiny = 1e-12 * tiny;
        end

        function u = hiddenZero(app, u, idx)
            % U, values of the variables IDX that are not plotted, with
            % rounding residue as 0: at most 1e-12 of the size of the start
            % value, or of 1 where that is 0 or not given. The window of the
            % plotted variables says nothing about them.
            init = app.modelStart();
            s = abs(init(idx(:)));
            s(~(s > 0)) = 1;
            u(abs(u(:)) <= 1e-12 * s) = 0;
        end

        function drawSelection(app)
            % A ring around the picked point, in a color that is the same
            % on a dark and on a light axes and is not the foreground color
            % of the markers.
            ax = app.Axes;
            delete(findobj(ax, "Tag", "pc-selected-point"));
            pt = app.SelectedPoint;
            app.updateManifoldButton();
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
            if isempty(app.Moved) || app.View == "delay"
                return
            end
            color = [0.80 0.20 0.65];
            if ~isempty(app.Moved.Orbit)
                idx = app.plottedIndices();
                if any(app.angleOf(idx))
                    O = app.angleCurve(app.Moved.Orbit(:, idx));
                else
                    O = app.toDisplay(app.Moved.Orbit(:, idx));
                end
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
            k = ev.Indices(1, 1);
            if k > numel(app.AutoEquilibria)
                % A row of the coordinate singular set (origin, polar axis):
                % it has no Point to start a run from.
                app.SelectedIndex = 0;
                app.drawSelection();
                app.setStatus("Row " + k + " is on the coordinate singular set. It has no state to start a run from.");
                return
            end
            app.selectPoint(k);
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
            if app.Model.IsMap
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
            if word == "hyperbolic"
                % Four states or more: the counts say which it is.
                c = classifyOrEmpty(pt);
                if c.NUnstable == 0
                    word = "stable";
                elseif c.NStable == 0
                    word = "unstable";
                else
                    word = "saddle";
                end
            end
        end

        function fillAutoTable(app)
            % The list of the Points panel: the plotted coordinates and the
            % type of each point. The classify results also go to the T-D
            % view.
            tbl = app.Ui.AutoTable;
            idx = app.plottedIndices();
            if app.View == "cobweb"
                idx = app.XIndex;
            end
            nc = numel(idx);
            names = cellstr(app.Model.Variables(idx));
            tbl.ColumnName = [names(:).', {'Type'}];
            % A coordinate at rounding level for its axis is shown as 0.
            % The points keep their values.
            w = app.Window;
            sizes = [w(2) - w(1), w(4) - w(3), diff(app.ZWindow)];
            if app.Coordinates ~= "euclidean"
                sizes(:) = max(sizes(1:2));
            end
            tiny = 1e-12 * sizes;
            % The list shows only when the search applies (not on a
            % cobweb, not for a model that uses t).
            tbl.Visible = app.autoApplicable();
            others = setdiff(1:numel(app.Model.Variables), idx, "stable");
            k = numel(app.AutoEquilibria);
            data = cell(k, nc + 1);
            found = cell(1, k);
            for j = 1:k
                pt = app.AutoEquilibria(j);
                for c = 1:nc
                    data{j, c} = pt.U(idx(c));
                end
                found{j} = classifyOrEmpty(pt);
                if isempty(found{j})
                    type = "equilibrium";
                else
                    type = found{j}.Type;
                end
                if ~isempty(others)
                    % The coordinates that are not plotted, so that a point
                    % such as (0, 0, 3) is not read as (0, 0) at the slice.
                    u = app.hiddenZero(pt.U(others), others);
                    type = app.withHidden(type, others, u);
                end
                data{j, nc + 1} = char(type);
            end
            data = [data; app.singularRows(idx, nc)];
            % The T-D view has the marked singular points too, after the
            % others, so that its names are those of the list.
            for s = app.AutoSingular
                c = [];
                if ~contains(s.Type, "not classified")
                    c = phasecont.internal.classifyJacobian(s.Jacobian, false, []);
                end
                found{end+1} = c; %#ok<AGROW>
            end
            % A column is as wide as its longest number, so that no exponent
            % is cut off. A long variable name may be cut in the head.
            widths = cell(1, nc);
            for c = 1:nc
                long = min(strlength(app.Model.Variables(idx(c))), 6);
                for j = 1:size(data, 1)
                    v = data{j, c};
                    if isnumeric(v)
                        if abs(v) <= tiny(c)
                            v = 0;
                            data{j, c} = v;
                        end
                        long = max(long, listLength(v));
                    end
                end
                widths{c} = max(34, 7 * long + 12);
            end
            rowNames = strings(1, 0);
            if size(data, 1) > 0
                rowNames = app.pointNames(size(data, 1));
            end
            % A list is not written on a step of a held slider: it costs time
            % in a window, and letting go fills it.
            if app.Held
                app.showTraceDet(found);
                return
            end
            tbl.ColumnWidth = [widths, {app.typeWidth(data, widths)}];
            tbl.ColumnFormat = [repmat({'short g'}, 1, nc), {[]}];
            if ~isequaln(tbl.Data, data) || ~isequal(string(tbl.RowName(:)), rowNames(:))
                tbl.RowName = {};
                tbl.Data = data;
                if size(data, 1) > 0
                    tbl.RowName = cellstr(rowNames);
                end
            end
            % A type that the column cuts is whole in the tooltip.
            tip = "";
            if app.autoApplicable()
                tip = app.searchText();
                for j = 1:size(data, 1)
                    tip(end+1) = rowNames(j) + ": " + data{j, nc + 1}; %#ok<AGROW>
                end
            end
            writeChanged(tbl, "Tooltip", char(strjoin(tip, newline)));
            app.showTraceDet(found);
        end

        % ---- coordinates and guide grids (1.0.2) ----

        function takeCoordinateOptions(app, f, o)
            % The settings of a session file (F, from readApp, or empty) and
            % then the constructor options O (empty text means not given).
            if isstruct(f)
                app.applyAppFields(f);
            end
            if o.Coordinates ~= "" || o.Convention ~= ""
                sys = o.Coordinates;
                if sys == ""
                    sys = app.Coordinates;
                end
                app.applyCoordinates(sys, o.Convention);
            end
            if o.Grid ~= ""
                app.applyGrid(o.Grid);
            end
        end

        function applyAppFields(app, f)
            % Take the "app" object of a session file. A field that does not
            % fit this model is left out with a note.
            vars = app.Model.Variables;
            % A session edited by hand can hold anything here.
            text = @(key) textField(f, key);
            for key = ["coordinates" "convention" "grid" "x" "y" "z"]
                if ~isempty(getfield_(f, key, [])) && ~isTextField(getfield_(f, key, []))
                    app.Notes(end+1, 1) = "The session's " + key + " setting is not text and was left out.";
                end
            end
            sys = text("coordinates");
            if sys == ""
                sys = "euclidean";
            end
            if ~any(sys == ["euclidean" "polar" "cylindrical" "spherical"])
                app.Notes(end+1, 1) = "The session names the coordinates """ + sys + """, which this app does not know; Euclidean is used.";
                sys = "euclidean";
            end
            try
                if sys ~= "euclidean"
                    ix = find(vars == text("x"), 1);
                    iy = find(vars == text("y"), 1);
                    iz = find(vars == text("z"), 1);
                    if isempty(ix) || isempty(iy) || ix == iy
                        app.Notes(end+1, 1) = "The session's axis variables (" + text("x") + ", " + text("y") + ") do not fit this model; the default axes are used.";
                    end
                    if ~isempty(ix) && ~isempty(iy) && ix ~= iy
                        app.XIndex = ix;
                        app.YIndex = iy;
                        if ~isempty(iz) && iz ~= ix && iz ~= iy && sys ~= "polar" ...
                                && app.View == "ode" && numel(vars) >= 3
                            app.ZIndex = iz;
                        end
                    end
                    conv = text("convention");
                    if conv ~= "" && ~any(conv == ["math" "iso"])
                        app.Notes(end+1, 1) = "The session's spherical convention """ + conv + """ is not known; the default is used.";
                    end
                    if ~any(conv == ["math" "iso"])
                        conv = "";
                    end
                    app.applyCoordinates(sys, conv);
                    w = double(getfield_(f, "window", []));
                    if numel(w) == 4 && all(isfinite(w)) && w(1) < w(2) && w(3) < w(4)
                        app.Window = w(:).';
                    end
                    zw = double(getfield_(f, "zwindow", []));
                    if app.ZIndex > 0 && numel(zw) == 2 && all(isfinite(zw)) && zw(1) < zw(2)
                        app.ZWindow = zw(:).';
                    end
                else
                    conv = text("convention");
                    if any(conv == ["math" "iso"])
                        app.Convention = conv;
                    end
                end
                grid = text("grid");
                if grid ~= "" && ~any(grid == ["none" "polar" "cylindrical" "spherical"])
                    app.Notes(end+1, 1) = "The session's grid """ + grid + """ is not known; no grid is drawn.";
                end
                if any(grid == ["polar" "cylindrical" "spherical"])
                    app.applyGrid(grid);
                end
            catch err
                app.Notes(end+1, 1) = "The coordinate settings of the session were not applied: " + string(err.message);
            end
            app.applyViewFields(f);
        end

        function applyViewFields(app, f)
            % The settings of the view in the "app" object of a session file
            % (F). The axes come first, since a window belongs to a pair, and
            % one that does not fit this model is left out with a note; none
            % stops the file from opening. The z axis is not one of them.
            plain = any(textField(f, "coordinates") == ["" "euclidean"]);
            bad = strings(1, 0);
            for key = ["x" "window" "T" "direction" "field" "nullclines" "parameters" "slice" ...
                    "sliders" "maxSteps" "clickMode" "equilibria" "manifolds" "wrap" "section"]
                if ~isfield(f, key)
                    continue
                end
                try
                    ok = app.applyViewField(key, f, plain);
                catch
                    ok = false;
                end
                if ~ok
                    bad(end+1) = key; %#ok<AGROW>
                end
            end
            if ~isempty(bad)
                app.Notes(end+1, 1) = "These settings of the session do not fit this model and were left out: " ...
                    + strjoin(bad, ", ") + ".";
            end
        end

        function ok = applyViewField(app, key, f, plain)
            % One setting of applyViewFields; false when it does not fit. In
            % the coordinates that are not Euclidean (PLAIN false) the axes
            % and windows are those applyAppFields has set.
            ok = true;
            m = app.Model;
            vars = reshape(m.Variables, 1, []);
            v = f.(key);
            switch key
                case "wrap"
                    ok = isstruct(v) && isscalar(v) && all(isfield(v, ["names" "ranges"]));
                    if ok
                        names = reshape(string(v.names), 1, []);
                        [known, code] = ismember(reshape(string(v.ranges), 1, []), ["0 to 2 pi" "-pi to pi"]);
                        ok = ~isempty(names) && numel(names) == numel(code) && all(known) ...
                            && all(ismember(names, vars)) && numel(unique(names)) == numel(names) ...
                            && any(app.View == ["ode" "map" "line"]);
                    end
                    if ok
                        app.AngleNames = names;
                        app.AngleCodes = uint8(code);
                        % Turned off, the window of the model comes back.
                        app.AngleWindows = repmat(app.defaultWindow(app.XIndex, app.YIndex), numel(names), 1);
                    end
                case "section"
                    ok = isstruct(v) && isscalar(v) && app.noSectionReason() == "";
                    if ok && isfield(v, "period")
                        P = givenOrNaN(v.period);
                        ok = ~m.Autonomous && isfinite(P) && P > 0;
                        if ok
                            app.SectionKind = 2;
                            app.SectionValue = P;
                        end
                    elseif ok
                        ok = all(isfield(v, ["variable" "value" "direction"])) ...
                            && isTextField(v.variable) && any(vars == string(v.variable)) ...
                            && isTextField(v.direction) && isfinite(givenOrNaN(v.value));
                        if ok
                            ways = find(["up" "down" "both"] == string(v.direction), 1);
                            ok = ~isempty(ways);
                        end
                        if ok
                            app.SectionKind = 1;
                            app.SectionVariable = string(v.variable);
                            app.SectionValue = givenOrNaN(v.value);
                            app.SectionWays = uint8(ways);
                        end
                    end
                    if ok
                        app.SectionText = phasecont.internal.exactText(app.SectionValue);
                        thinned = nnz(cellfun(@(c) ~isempty(c.Thin), app.ownRuns()));
                        if thinned > 0
                            app.Notes(end+1, 1) = thinnedNote(thinned);
                        end
                    end
                case "manifolds"
                    n = numel(vars);
                    ok = isstruct(v) && isscalar(v) && all(isfield(v, ["items" "saddles"])) ...
                        && isnumeric(v.items) && isnumeric(v.saddles) && ~isempty(v.items) ...
                        && all(v.items == fix(v.items) & v.items >= 1 & v.items <= numel(app.Items)) ...
                        && mod(numel(v.saddles), n) == 0 && all(isfinite(v.saddles));
                    if ok
                        list = app.Items(v.items(:).');
                        ok = all(cellfun(@(c) isa(c, "phasecont.Trajectory"), list));
                    end
                    if ok
                        app.ManifoldRuns = list;
                        app.Saddles = reshape(double(v.saddles), n, []);
                    end
                case "maxSteps"
                    ok = isnumeric(v) && isscalar(v) && isreal(v) && v >= 1 && v <= flintmax && v == fix(v);
                    if ok && v ~= app.DefaultMaxSteps
                        app.MaxSteps = double(v);
                    end
                case "clickMode"
                    ok = isTextField(v) && any(string(v) == ["Integrate" "Equilibrium"]);
                    if ok
                        app.ClickMode = string(v);
                    end
                case "sliders"
                    % One object per row: what it moves and its range.
                    known = ["p:" + reshape(m.Parameters, 1, []), "s:" + vars, "t"];
                    ok = isstruct(v) && ~isempty(v) && numel(v) <= 3 ...
                        && all(isfield(v, ["target" "from" "to"]));
                    codes = strings(1, 0);
                    ranges = zeros(0, 2);
                    for k = 1:numel(v) * ok
                        r = [givenOrNaN(v(k).from), givenOrNaN(v(k).to)];
                        ok = ok && isTextField(v(k).target) && any(known == string(v(k).target)) ...
                            && (all(isnan(r)) || (all(isfinite(r)) && r(1) < r(2)));
                        if ok
                            codes(end+1) = string(v(k).target); %#ok<AGROW>
                            ranges(end+1, :) = r; %#ok<AGROW>
                        end
                    end
                    if ok
                        app.SessionRows = struct("Codes", codes, "Ranges", ranges);
                    end
                case "x"
                    if ~plain
                        return
                    end
                    ix = find(vars == string(v), 1);
                    iy = find(vars == string(f.y), 1);
                    ok = ~app.oneAxis() && ~isempty(ix) && ~isempty(iy) && ix ~= iy;
                    if ok
                        app.XIndex = ix;
                        app.YIndex = iy;
                        app.Window = app.windowFor(ix, iy, strings(0, 1));
                    end
                case "window"
                    if ~plain
                        return
                    end
                    ok = isnumeric(v) && numel(v) == 4 && all(isfinite(v)) && v(1) < v(2) && v(3) < v(4);
                    if ok
                        app.Window = double(v(:)).';
                    end
                case "T"
                    ok = isnumeric(v) && isscalar(v) && isfinite(v) && v > 0 ...
                        && (~m.IsMap || isIterateCount(v, app.MaxIterates));
                    if ok
                        app.T = double(v);
                    end
                case "direction"
                    ok = any(string(v) == ["Forward" "Backward" "Both"]) ...
                        && (~m.IsMap || string(v) == "Forward");
                    if ok
                        app.Direction = string(v);
                    end
                case "field"
                    ok = isequal(v, true) && app.View == "ode" && m.Autonomous && ~m.IsDelay;
                    if ok
                        app.FieldOn = true;
                    end
                case "nullclines"
                    ok = isequal(v, true) && ~app.oneAxis() && m.Autonomous && ~m.IsDelay ...
                        && app.ZIndex == 0;
                    if ok
                        app.NullclinesOn = true;
                    end
                case "equilibria"
                    ok = isequal(v, false) && app.autoApplicable() && ~m.IsDelay;
                    if ok
                        app.EquilibriaOn = false;
                    end
                case "parameters"
                    names = string(v.names(:));
                    values = double(v.values(:));
                    ok = numel(names) == numel(values) && all(isfinite(values));
                    for k = 1:numel(names) * ok
                        j = find(m.Parameters == names(k), 1);
                        if isempty(j)
                            ok = false;
                        else
                            app.Params(j) = values(k);
                        end
                    end
                    % The table shows these, not those of the first run.
                    app.Notes = replace(app.Notes, "The table shows those of the first run.", ...
                        "The table shows those the session was saved with.");
                case "slice"
                    names = string(v.names(:));
                    values = double(v.values(:));
                    open = string(v.missing(:));
                    ok = numel(names) == numel(values) && all(isfinite(values)) ...
                        && all(ismember([names; open], vars));
                    if ok
                        [~, at] = ismember(names, vars);
                        app.Slice(at) = values;
                        app.Slice(ismember(vars, open)) = NaN;
                    end
            end
        end

        function f = viewFields(app, f)
            % Add to F, the "app" object of a session file, each setting of
            % the view that differs from how openModel opens this model. A
            % plane in those settings adds nothing.
            m = app.Model;
            vars = reshape(m.Variables, 1, []);
            if ~isempty(app.T) && ~isequal(app.T, app.optionTotal())
                f.T = app.T;
            end
            if app.Direction ~= "Forward"
                f.direction = char(app.Direction);
            end
            if ~isfield(f, "x") && ~app.oneAxis() && ~isequal([app.XIndex app.YIndex], app.OptionPair)
                f.x = char(vars(app.XIndex));
                f.y = char(vars(app.YIndex));
            end
            % The windows the model opens with come from its own start
            % values and parameters, not from those of now.
            slice = app.Slice;
            params = app.Params;
            app.Slice = app.modelStart();
            app.Params = m.FileValues;
            window = app.defaultWindow(app.XIndex, app.YIndex);
            app.Slice = slice;
            app.Params = params;
            if ~isfield(f, "window") && ~isequal(app.Window, window)
                f.window = app.Window;
            end
            if app.FieldOn
                f.field = true;
            end
            if app.NullclinesOn
                f.nullclines = true;
            end
            % A session of a cobweb holds no key for its list: a plane of a
            % script has none there.
            if app.autoApplicable() && app.View ~= "cobweb" && ~m.IsDelay && ~app.EquilibriaOn
                f.equilibria = false;
            end
            if ~isempty(app.MaxSteps)
                f.maxSteps = app.MaxSteps;
            end
            if app.ClickMode ~= "Integrate"
                f.clickMode = char(app.ClickMode);
            end
            turned = ismember(app.AngleNames, vars);
            if any(turned)
                words = ["0 to 2 pi" "-pi to pi"];
                f.wrap = struct("names", {cellstr(app.AngleNames(turned))}, ...
                    "ranges", {cellstr(words(app.AngleCodes(turned)))});
            end
            % A section only once it has all it needs.
            if app.SectionKind == 2 && ~isnan(app.SectionValue)
                f.section = struct("period", app.SectionValue);
            elseif app.SectionKind == 1 && ~isnan(app.SectionValue) && app.SectionWays > 0
                words = ["up" "down" "both"];
                f.section = struct("variable", char(app.SectionVariable), ...
                    "value", app.SectionValue, "direction", char(words(app.SectionWays)));
            end
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                init = app.modelStart();
                rows = app.Sliders.rows();
                if ~isequaln(rows, app.Sliders.openedRows(init(1)))
                    f.sliders = struct("target", cellstr(rows.Codes).', ...
                        "from", num2cell(rows.Ranges(:, 1)), "to", num2cell(rows.Ranges(:, 2)));
                end
            end
            % The runs that are manifolds, by their place among the items.
            at = find(cellfun(@(c) holds(app.ManifoldRuns, c), app.Items));
            if ~isempty(at)
                f.manifolds = struct("items", at, "saddles", reshape(app.Saddles, 1, []));
            end
            % The values of the file, not those of the model: a copy made by
            % withParams holds others, and a session stores only the text.
            if ~isequal(app.Params, m.FileValues)
                f.parameters = struct("names", {cellstr(reshape(m.Parameters, 1, []))}, ...
                    "values", reshape(app.Params, 1, []));
            end
            if ~isequaln(app.Slice, app.modelStart())
                given = ~isnan(app.Slice(:).');
                f.slice = struct("names", {cellstr(vars(given))}, ...
                    "values", reshape(app.Slice(given), 1, []), "missing", {cellstr(vars(~given))});
            end
            % A y range of the phase line that the app computed stays one it
            % computes after the file is opened, also when the parameters of
            % the file give another range.
            if app.View == "line" && bitand(app.Marks, app.YGivenBit) == 0 ...
                    && any(isfield(f, ["window" "parameters"]))
                f.yComputed = true;
            end
        end

        function f = appFields(app)
            % The coordinate settings of a session file, as a struct.
            f = struct("coordinates", char(app.Coordinates), ...
                "convention", char(app.Convention), "grid", char(app.Grid));
            if app.Coordinates ~= "euclidean"
                vars = app.Model.Variables;
                f.x = char(vars(app.XIndex));
                f.y = char(vars(app.YIndex));
                f.z = "";
                if app.ZIndex > 0
                    f.z = char(vars(app.ZIndex));
                    f.zwindow = app.ZWindow;
                end
                f.window = app.Window;
            end
        end

        function msg = applyCoordinates(app, system, convention)
            % Set the coordinate system (state only) and return the status.
            if convention == ""
                convention = app.Convention;
            end
            if system ~= "euclidean"
                if app.Model.IsMap
                    error("phasecont:app:mapModel", ...
                        "Polar, cylindrical and spherical coordinates are for ODE models, and this model is a map.");
                end
                need = phasecont.internal.coordMap.dimension(system);
                if numel(app.Model.Variables) < need
                    error("phasecont:app:coordinates", ...
                        "%s coordinates need a model with at least %d variables.", system, need);
                end
            end
            oldConvention = app.Convention;
            changed = system ~= app.Coordinates ...
                || (system == "spherical" && convention ~= app.Convention);
            app.Coordinates = system;
            app.Convention = convention;
            msg = "Coordinates: " + system;
            if system == "spherical"
                msg = msg + " (" + convention + ")";
            end
            msg = msg + ".";
            if ~changed && system ~= "spherical" && convention ~= oldConvention
                msg = "The spherical convention is " + convention + "; it applies to spherical coordinates and the spherical grid, and the model coordinates stay " + system + ".";
            end
            if system == "polar" && app.ZIndex > 0
                app.ZIndex = 0;
                msg = msg + " The 2D view is on.";
            elseif app.needsZ() && app.ZIndex == 0
                app.ZIndex = app.freeVariable([app.XIndex app.YIndex]);
                app.ZWindow = app.defaultZWindow(app.ZIndex);
                msg = msg + sprintf(" The 3D view is on, with %s on the z axis.", app.Model.Variables(app.ZIndex));
            end
            if changed
                app.releaseHeld();
                app.Window = app.defaultWindow(app.XIndex, app.YIndex);
                if app.ZIndex > 0
                    app.ZWindow = app.defaultZWindow(app.ZIndex);
                end
                msg = msg + " The view is reset to the default window.";
            end
            if app.ZIndex > 0
                app.NullclinesOn = false;
            end
            app.updateThreeDNote();
            msg = msg + app.dropWrongGrid();
        end

        function applyGrid(app, grid)
            % Set the guide grid (state only), after checking the view.
            if grid ~= "none"
                if app.View == "cobweb"
                    error("phasecont:app:mapModel", ...
                        "The cobweb view has no guide grid. " + cobwebOnlyText());
                end
                if app.View == "line" || app.View == "delay"
                    error("phasecont:app:needTwoStates", "A guide grid needs two variables.");
                end
                if grid ~= "polar" && (app.Model.IsMap || numel(app.Model.Variables) < 3)
                    error("phasecont:app:coordinates", ...
                        "The %s grid needs a model with three variables.", grid);
                end
                if grid == "polar" && app.ZIndex > 0
                    error("phasecont:app:coordinates", ...
                        "The polar grid is for the 2D view. Choose cylindrical or spherical for the 3D view.");
                elseif grid ~= "polar" && app.ZIndex == 0
                    error("phasecont:app:coordinates", ...
                        "The %s grid needs the 3D view. Choose a variable in the z axis list first.", grid);
                end
            end
            app.Grid = grid;
        end

        function msg = dropWrongGrid(app)
            % Turn the guide grid off when the view no longer fits it.
            msg = "";
            if (app.Grid == "polar" && app.ZIndex > 0) ...
                    || (any(app.Grid == ["cylindrical" "spherical"]) && app.ZIndex == 0)
                msg = " The " + app.Grid + " grid is off, since the view changed.";
                app.Grid = "none";
            end
        end

        function tf = needsZ(app)
            tf = any(app.Coordinates == ["cylindrical" "spherical"]);
        end

        function v = freeVariable(app, taken)
            % The first variable that is not in TAKEN.
            free = setdiff(1:numel(app.Model.Variables), taken, "stable");
            if isempty(free)
                error("phasecont:app:coordinates", "The model has no variable left for the z axis.");
            end
            v = free(1);
        end

        function z = planeZ(app)
            % The display height of the plane that a click on the 3D view
            % starts in: the slice value of the z variable, and in the
            % coordinate systems the Z of the slice state.
            if app.Coordinates == "euclidean"
                u = app.startValues(app.ZIndex);
                z = u(app.ZIndex);
                return
            end
            P = phasecont.internal.coordMap.forward(app.Coordinates, app.Convention, ...
                app.Slice(app.plottedIndices()).');
            z = P(3);
            if ~isfinite(z)
                app.startValues(app.plottedIndices());
            end
        end

        function name = planeName(app)
            if app.Coordinates == "euclidean"
                name = app.Model.Variables(app.ZIndex);
            else
                name = "Z";
            end
        end

        function p = clickPoint(app, x, y)
            % The display point of a click at (x, y): on the plane in 3D.
            p = [x y];
            if app.ZIndex > 0
                p(3) = app.planeZ();
            end
        end

        function appendReadout(app, P)
            % Add the click point to the status: its display coordinates
            % when the model has its own coordinates, and its coordinates in
            % the guide grid system when there is one.
            extra = "";
            if app.Coordinates ~= "euclidean"
                extra = extra + " Click at display (" + strjoin(compose("%.4g", P), ", ") + ").";
            end
            if app.Grid ~= "none"
                d = phasecont.internal.coordMap.dimension(app.Grid);
                Q = phasecont.internal.coordMap.inverse(app.Grid, app.Convention, P(1:d));
                names = phasecont.internal.coordMap.roles(app.Grid, app.Convention);
                extra = extra + " Click in " + app.Grid + " coordinates: " ...
                    + strjoin(names + " = " + compose("%.4g", Q), ", ") + ".";
            end
            if extra ~= ""
                app.setStatus(app.Status + extra);
            end
        end

        function updateCoordNote(app)
            % The note for the coordinate systems follows the axes.
            app.Notes(startsWith(app.Notes, ["Model coordinates" "The polar axis" "The field vanishes at" "The model cannot be evaluated"])) = [];
            if app.Coordinates == "euclidean"
                return
            end
            app.Notes(end+1, 1) = "Model coordinates (" + app.Coordinates + ").";
            if app.AxisLine
                app.Notes(end+1, 1) = "The polar axis is a line of equilibria; none of it is marked.";
            end
            for k = 1:size(app.RoughPoints, 1)
                app.Notes(end+1, 1) = sprintf("The field vanishes at (%s) but is not differentiable there: the point is marked as an equilibrium and not classified.", ...
                    strjoin(compose("%.3g", app.RoughPoints(k, 1:numel(app.plottedIndices()))), ", "));
            end
            for k = 1:size(app.UnevaluatedPoints, 1)
                app.Notes(end+1, 1) = sprintf("The model cannot be evaluated at (%s); check it by hand.", ...
                    strjoin(compose("%.3g", app.UnevaluatedPoints(k, 1:numel(app.plottedIndices()))), ", "));
            end
        end

        function s = axisLabel(app, k)
            % The label of axis K: the variable, or in a coordinate system
            % the display quantity.
            idx = app.plottedIndices();
            if app.Coordinates == "euclidean"
                s = app.Model.Variables(idx(k));
                if app.angleOf(idx(k))
                    s = s + " (mod 2 pi)";
                end
            else
                L = phasecont.internal.coordMap.labels(app.Coordinates, app.Convention, ...
                    app.Model.Variables(idx));
                s = L(k);
            end
        end

        function tol = singularTol(app)
            % The length under which a point counts as on the singular set.
            tol = 1e-9 * max([app.Window(2) - app.Window(1), app.Window(4) - app.Window(3)]);
        end

        function G = mappedRhs(app, P)
            % The display field at the display points P (one row each): the
            % model field at the inverse point, pushed forward through the
            % Jacobian of the map. NaN where the coordinates are singular.
            cm = phasecont.internal.coordMap;
            Q = cm.inverse(app.Coordinates, app.Convention, P);
            G = cm.pushForward(app.Coordinates, app.Convention, Q, app.modelField(Q));
            G(cm.singular(app.Coordinates, app.Convention, Q, app.singularTol()), :) = NaN;
        end

        function F = modelField(app, Q)
            % The model right-hand side of the plotted variables at the model
            % points Q (one row each, the columns in the order of the roles),
            % the other variables at their slice values. Not masked: a point
            % on the singular set is evaluated as it is (r = 0 and so on).
            idx = app.plottedIndices();
            S = repmat(app.startValues(app.offAxes()), 1, size(Q, 1));
            S(idx, :) = Q.';
            F = phasecont.internal.rhsGaps(app.Model, S, app.Params);
            F = F(idx, :).';
        end

        function F = fieldAt(app, S)
            % The right-hand side at the columns of S, whose plotted rows
            % are display coordinates in a coordinate system. The plotted
            % rows of F are the display field then; the other rows are NaN.
            if app.Coordinates == "euclidean"
                F = phasecont.internal.rhsGaps(app.Model, S, app.Params);
                return
            end
            idx = app.plottedIndices();
            F = NaN(size(S));
            F(idx, :) = app.mappedRhs(S(idx, :).').';
        end

        function R = cornerRadius(app)
            % The largest radius of the coordinate system in the display box:
            % the distance from the origin, or from the axis of a cylinder,
            % where the height is a coordinate of its own.
            w = app.Window;
            v = [max(abs(w(1:2))), max(abs(w(3:4)))];
            if app.ZIndex > 0 && app.Coordinates ~= "cylindrical"
                v(3) = max(abs(app.ZWindow));
            end
            R = norm(v);
        end

        function [pts, noStart] = searchEquilibriaMapped(app)
            % The automatic search in a coordinate system: Newton's method
            % from a grid in the model coordinates (r in (0, R], one period
            % of each angle, the polar angle in (0, pi)), the points kept
            % when they lie in the model's domain (r >= 0, polar angle in
            % [0, pi]) and in the display box, merged in display space.
            cm = phasecont.internal.coordMap;
            sys = app.Coordinates;
            conv = app.Convention;
            w = app.Window;
            idx = app.plottedIndices();
            R = app.cornerRadius();
            if numel(idx) == 2
                g = app.AutoGrid;
                [A, B] = ndgrid(R * (1:g) / g, -pi + 2 * pi * (0:g-1) / g);
                Q0 = [A(:) B(:)];
            else
                g = app.AutoGrid3;
                r = R * (1:g) / g;
                az = -pi + 2 * pi * (0:g-1) / g;
                if sys == "cylindrical"
                    [A, B, C] = ndgrid(r, az, linspace(app.ZWindow(1), app.ZWindow(2), g));
                else
                    pol = pi * ((1:g) - 0.5) / g;
                    if conv == "iso"
                        [A, B, C] = ndgrid(r, pol, az);
                    else
                        [A, B, C] = ndgrid(r, az, pol);
                    end
                end
                Q0 = [A(:) B(:) C(:)];
            end
            X0 = repmat(app.startValues(app.offAxes()), 1, size(Q0, 1));
            X0(idx, :) = Q0.';
            pts = phasecont.equilibria(app.Model, X0, Params = app.Params);
            noStart = isempty(pts);
            if isempty(pts)
                return
            end
            U = [pts.U];
            Qm = U(idx, :).';
            ok = Qm(:, 1) >= -1e-12;
            azCol = [];
            if sys == "spherical"
                polCol = 3;
                azCol = 2;
                if conv == "iso"
                    polCol = 2;
                    azCol = 3;
                end
                ok = ok & Qm(:, polCol) >= -1e-12 & Qm(:, polCol) <= pi + 1e-12;
            elseif numel(idx) >= 2
                azCol = 2;
            end
            P = cm.forward(sys, conv, Qm);
            e = 1e-9 * [w(2) - w(1), w(4) - w(3)];
            inside = P(:, 1) >= w(1) - e(1) & P(:, 1) <= w(2) + e(1) ...
                & P(:, 2) >= w(3) - e(2) & P(:, 2) <= w(4) + e(2);
            if numel(idx) == 3
                ez = 1e-9 * (app.ZWindow(2) - app.ZWindow(1));
                inside = inside & P(:, 3) >= app.ZWindow(1) - ez & P(:, 3) <= app.ZWindow(2) + ez;
            end
            keep = find(ok & inside);
            % A point whose azimuth is already in (-pi, pi] is the one kept
            % of a group that differs by whole turns.
            inr = Qm(keep, azCol) > -pi & Qm(keep, azCol) <= pi;
            [~, ord] = sort(double(~inr));
            keep = keep(ord);
            % Two points are one when they meet in the display, where the
            % coordinates that come from one radius share a scale, and in
            % every variable that is not plotted.
            scale = repmat(max(abs(P), [], 2), 1, size(P, 2));
            if sys == "cylindrical"
                scale = [repmat(max(abs(P(:, 1:2)), [], 2), 1, 2), abs(P(:, 3))];
            end
            rest = U(app.offAxes(), :).';
            Q = [P, rest];
            tol = 1e-6 * max(1, [scale, abs(rest)]);
            chosen = zeros(1, 0);
            for i = keep.'
                dup = false;
                for j = chosen
                    if all(abs(Q(i, :) - Q(j, :)) <= tol(i, :))
                        dup = true;
                        break
                    end
                end
                if ~dup
                    chosen(end+1) = i; %#ok<AGROW>
                end
            end
            pts = pts(sort(chosen));
        end

        function out = searchSingular(app)
            % The equilibria on the singular set, found from the display
            % field (phasecont.internal.coordSingular) and classified with
            % the Jacobian of that field.
            out = app.AutoSingular(1, []);
            idx = app.plottedIndices();
            w = app.Window;
            if numel(idx) == 2
                g = app.FieldGrid;
                [X, Y] = meshgrid(linspace(w(1), w(2), g), linspace(w(3), w(4), g));
                P = [X(:) Y(:)];
                zw = [0 0];
            else
                g = app.FieldGrid3;
                zw = app.ZWindow;
                [X, Y, Z] = meshgrid(linspace(w(1), w(2), g), linspace(w(3), w(4), g), ...
                    linspace(zw(1), zw(2), g));
                P = [X(:) Y(:) Z(:)];
            end
            scale = max(vecnorm(app.mappedRhs(P), 2, 2), [], "omitnan");
            [found, app.AxisLine, app.RoughPoints, app.UnevaluatedPoints] = phasecont.internal.coordSingular( ...
                app.Coordinates, app.Convention, @(Q) app.mappedRhs(Q), w, zw, scale, @(Q) app.modelField(Q));
            for k = 1:numel(found)
                J = found(k).Jacobian;
                if ~found(k).Classified
                    % An equilibrium whose Jacobian limit is not shown to exist.
                    out(end+1) = struct("Display", found(k).Display, "Jacobian", J, ...
                        "Eigenvalues", zeros(0, 1), "Type", "equilibrium, not classified (coordinate singularity)", ...
                        "Stable", false); %#ok<AGROW>
                    continue
                end
                ev = eig(J);
                c = phasecont.internal.classifyJacobian(J, false, []);
                out(end+1) = struct("Display", found(k).Display, "Jacobian", J, ...
                    "Eigenvalues", ev, "Type", string(c.Type), ...
                    "Stable", all(real(ev) < 0) && c.Hyperbolic); %#ok<AGROW>
            end
        end

        function dropCovered(app)
            % A regular equilibrium that lies on a point found on the singular
            % set is that point (Newton's method reached r = 0 with some
            % angle): the display classification replaces it. A
            % point where the field vanishes without a linearization covers
            % the same way, and is named in a note.
            if isempty(app.AutoEquilibria)
                return
            end
            idx = app.plottedIndices();
            U = [app.AutoEquilibria.U];
            cm = phasecont.internal.coordMap;
            P = cm.forward(app.Coordinates, app.Convention, U(idx, :).');
            tol = repmat(1e-6 * max(1, app.cornerRadius()), 1, numel(idx));
            if app.Coordinates == "cylindrical"
                tol(3) = 1e-6 * max(1, max(abs(app.ZWindow)));
            end
            % A point of the singular set itself (r = 0, rho = 0, the polar
            % axis) is left to the analysis of the singular set.
            covered = cm.singular(app.Coordinates, app.Convention, U(idx, :).', app.singularTol()).';
            if ~isempty(app.AutoSingular)
                where = reshape([app.AutoSingular.Display], numel(idx), []).';
                for k = 1:size(where, 1)
                    covered = covered | all(abs(P - where(k, :)) <= tol, 2).';
                end
            end
            app.AutoEquilibria = app.AutoEquilibria(~covered);
        end

        function drawAutoSingular(app, fg)
            % Markers and labels of the equilibria on the singular set.
            ax = app.Axes;
            for s = app.AutoSingular
                c = num2cell(s.Display);
                face = "none";
                if s.Stable
                    face = fg;
                end
                line(ax, c{:}, Marker = "o", MarkerSize = 9, LineWidth = 1.5, ...
                    LineStyle = "none", Color = fg, MarkerFaceColor = face, ...
                    Tag = "pc-auto-equilibrium", PickableParts = "none");
                label = strtrim(regexprep(s.Type, " \(.*\)$", ""));
                anchor = [c{:}];
                word = "  " + label;
                [spot, side, stand] = app.labelSpot(anchor, word);
                spot = num2cell(spot);
                text(ax, spot{:}, word, Color = fg, ...
                    BackgroundColor = "none", EdgeColor = "none", Margin = 5, FontSize = 10, ...
                    UserData = anchor, ...
                    HorizontalAlignment = side, VerticalAlignment = stand, ...
                    Clipping = "on", Tag = "pc-auto-label", PickableParts = "none", ...
                    HitTest = "off");
            end
        end

        function text = withHidden(app, type, others, u)
            % The text of the Type column of a point whose variables OTHERS,
            % with values U, are not plotted. One goes first, as it did; with
            % two or more the type goes first, so that it is not cut off.
            values = strjoin(app.Model.Variables(others) + " = " + compose("%.4g", u(:).'), ", ");
            if isscalar(others)
                text = values + "; " + type;
            else
                text = type + "; " + values;
            end
        end

        function width = typeWidth(app, data, widths)
            % The width of the Type column: it stretches while the table holds
            % its longest text, and else takes the pixels of that text, so
            % that the table scrolls.
            width = 'auto';
            if isempty(data)
                return
            end
            need = 12 + ceil(app.CharPixels * max(cellfun(@numel, data(:, end))));
            at = getpixelposition(app.Ui.AutoTable);
            room = at(3);
            if room < 100
                room = 240;
            end
            if need > room - sum([widths{:}]) - 40
                width = need;
            end
        end

        function rows = singularRows(app, idx, nc)
            % The rows of the list for the equilibria on the singular set:
            % the radius, 0, and a dash where the angle is not defined.
            cm = phasecont.internal.coordMap;
            k = numel(app.AutoSingular);
            rows = cell(k, nc + 1);
            others = setdiff(1:numel(app.Model.Variables), idx, "stable");
            for j = 1:k
                s = app.AutoSingular(j);
                Q = cm.inverse(app.Coordinates, app.Convention, s.Display);
                undefinedRole = false(1, nc);
                if app.Coordinates == "spherical"
                    if app.Convention == "iso"
                        angles = [2 3];
                        azimuth = 3;
                    else
                        angles = [2 3];
                        azimuth = 2;
                    end
                    if Q(1) <= app.singularTol()
                        undefinedRole(angles) = true;
                    else
                        undefinedRole(azimuth) = true;
                    end
                else
                    undefinedRole(2) = true;
                end
                for c = 1:nc
                    if undefinedRole(c)
                        rows{j, c} = '-';
                    else
                        rows{j, c} = Q(c);
                    end
                end
                type = s.Type;
                if ~contains(type, "not classified")
                    % The type first: a narrow column cuts the end.
                    type = type + " (singular point)";
                end
                if ~isempty(others)
                    u = app.startValues(others);
                    type = app.withHidden(type, others, u(others));
                end
                rows{j, nc + 1} = char(type);
            end
        end

        function drawTrajectoryMapped(app, tr)
            % A run of a model written in a coordinate system: the points
            % are mapped to the display. One line with a start marker, as
            % Trajectory.plot draws them.
            ax = app.Axes;
            idx = app.plottedIndices();
            P = phasecont.internal.coordMap.forward(app.Coordinates, app.Convention, tr.X(:, idx));
            color = phasecont.internal.nextColor(ax);
            c = num2cell(P, 1);
            h = line(ax, c{:}, LineStyle = "-", Color = color, Tag = "pc-trajectory", ...
                PickableParts = "none");
            rows = (1:size(P, 1)).';
            if numel(idx) == 2
                phasecont.internal.drawThin(h, P(:, 1), P(:, 2), rows);
            else
                h.UserData = struct("PhaseContRows", rows);
            end
            s = num2cell(P(1, :));
            line(ax, s{:}, Marker = "o", LineStyle = "none", MarkerSize = 5, ...
                Color = color, MarkerFaceColor = color, Tag = "pc-start", PickableParts = "none");
        end

        function drawEigenvectorsMapped(app, pt, c)
            % The eigenvector lines of a saddle of a polar model: the model
            % directions pushed through the Jacobian of the map at the
            % point, drawn as in drawEigenvectors. Nothing at r = 0.
            cm = phasecont.internal.coordMap;
            q = pt.U([app.XIndex app.YIndex]).';
            if cm.singular(app.Coordinates, app.Convention, q, app.singularTol())
                return
            end
            [V, ~] = eig(c.Jacobian);
            J = cm.jacobian(app.Coordinates, app.Convention, q);
            P = cm.forward(app.Coordinates, app.Convention, q);
            range = [app.Window(2) - app.Window(1), app.Window(4) - app.Window(3)];
            for k = 1:2
                d = (J(:, :, 1) * V([app.XIndex app.YIndex], k)).';
                d = real(d) / norm(real(d));
                half = 0.1 / norm(d ./ range);
                line(app.Axes, P(1) + half * [-d(1) d(1)], P(2) + half * [-d(2) d(2)], ...
                    LineStyle = "-", Color = inkOf(app.Axes), ...
                    Tag = "pc-eigenvector", UserData = d, PickableParts = "none");
            end
        end

        function drawNullclinesMapped(app)
            % The model's own nullclines, x' = 0 and y' = 0 of the two plotted
            % variables, found on a model-coordinate grid (r in [0, R], the
            % angle over one period) and mapped to the display. Each line
            % has DisplayName "<variable>' = 0", and a legend names them.
            ax = app.Axes;
            g = app.NullclineGrid;
            R = app.cornerRadius();
            rs = linspace(0, R, g);
            ts = linspace(-pi - 0.5, pi + 0.5, g);   % past the seam, so a branch on theta = +-pi is whole
            [RR, TT] = meshgrid(rs, ts);
            S = repmat(app.startValues(app.offAxes()), 1, numel(RR));
            S(app.XIndex, :) = RR(:).';
            S(app.YIndex, :) = TT(:).';
            F = phasecont.internal.rhsGaps(app.Model, S, app.Params);
            idx = [app.XIndex app.YIndex];
            colors = app.NullclineColors;
            Z = cell(1, 2);
            for k = 1:2
                Z{k} = reshape(F(idx(k), :), size(RR));
            end
            xy = nullclineLines(rs, ts, Z, @app.nullclineValues);
            for k = 1:2
                xy{k}(abs(xy{k}(:, 2)) > pi + 1e-6, :) = NaN;   % the padding past the seam is not part of the model range
            end
            hs = gobjects(1, 2);
            drawn = false(1, 2);
            for k = 1:2
                P = phasecont.internal.coordMap.forward(app.Coordinates, app.Convention, xy{k});
                drawn(k) = any(all(isfinite(P), 2));
                name = app.Model.Variables(idx(k));
                hs(k) = line(ax, P(:, 1), P(:, 2), Color = colors(k, :), ...
                    LineWidth = 1.2, LineStyle = app.NullclineStyles(k), ...
                    Tag = "pc-nullcline", UserData = name, ...
                    DisplayName = char(name + "' = 0"), PickableParts = "none");
                app.sendToBottom(hs(k));
            end
            % The legend names the curves that are drawn; a nullcline with
            % no point in the box has no entry, and no curve means no legend.
            if any(drawn)
                lg = legend(ax, hs(drawn), Location = "northeast", Tag = "pc-coord-legend", ...
                    Interpreter = "none");
                lg.AutoUpdate = "off";
            else
                legend(ax, "off");
            end
        end

        function drawGuide(app)
            % The guide grid (B): rings and spokes in 2D, the cylindrical or
            % spherical guides in 3D. The Cartesian grid is off while it
            % shows. Lines have the Tag pc-grid and sit under everything.
            ax = app.Axes;
            if app.Grid == "none"
                if app.GuideShown
                    grid(ax, "on");
                    app.GuideShown = false;
                end
                return
            end
            if ~app.GuideShown
                grid(ax, "off");
                app.GuideShown = true;
            end
            gray = [0.6 0.6 0.6];
            w = app.Window;
            R = hypot(max(abs(w(1:2))), max(abs(w(3:4))));
            t = linspace(0, 2 * pi, 181);
            segs = cell(0, 1);
            switch app.Grid
                case "polar"
                    for r = ringRadii(R)
                        segs{end+1} = {r * cos(t), r * sin(t)}; %#ok<AGROW>
                    end
                    for a = (0:11) * pi / 6
                        segs{end+1} = {[0 R * cos(a)], [0 R * sin(a)]}; %#ok<AGROW>
                    end
                case "cylindrical"
                    z0 = app.ZWindow(1);
                    z1 = app.ZWindow(2);
                    radii = ringRadii(R);
                    for r = radii
                        segs{end+1} = {r * cos(t), r * sin(t), z0 + 0 * t}; %#ok<AGROW>
                    end
                    segs{end+1} = {radii(end) * cos(t), radii(end) * sin(t), z1 + 0 * t};
                    for a = (0:11) * pi / 6
                        segs{end+1} = {[0 R * cos(a)], [0 R * sin(a)], [z0 z0]}; %#ok<AGROW>
                    end
                    for a = (0:3) * pi / 2
                        segs{end+1} = {radii(end) * [1 1] * cos(a), radii(end) * [1 1] * sin(a), [z0 z1]}; %#ok<AGROW>
                    end
                case "spherical"
                    R3 = app.cornerRadius();
                    for r = ringRadii(R3, 3)
                        segs{end+1} = {r * cos(t), r * sin(t), 0 * t}; %#ok<AGROW>
                        for a = (0:3) * pi / 4
                            segs{end+1} = {r * cos(a) * cos(t), r * sin(a) * cos(t), r * sin(t)}; %#ok<AGROW>
                        end
                    end
            end
            for k = 1:numel(segs)
                h = line(ax, segs{k}{:}, Color = gray, LineWidth = 0.5, Tag = "pc-grid", ...
                    PickableParts = "none", HitTest = "off");
                app.sendToBottom(h);
            end
        end

        % ---- drawing ----

        function redraw(app, itemsLater)
            % With ITEMSLATER the caller draws the items itself.
            if nargin < 2
                itemsLater = false;
            end
            ax = app.Axes;
            ax.XLim = app.Window(1:2);
            ax.YLim = app.Window(3:4);
            if app.View == "delay"
                % An empty plane: no axis names a variable.
                xlabel(ax, "");
            else
                xlabel(ax, app.axisLabel(1), Interpreter = "none");
            end
            if app.View == "delay"
                ylabel(ax, "");
            elseif app.View == "cobweb"
                ylabel(ax, app.Model.Variables(1) + "(n+1)", Interpreter = "none");
            elseif app.View == "line"
                ylabel(ax, app.Model.Variables(1) + "'", Interpreter = "none");
            else
                ylabel(ax, app.axisLabel(2), Interpreter = "none");
            end
            % Upright on the phase line: turned, the prime of x' reads as a
            % minus sign.
            if app.View == "line"
                ax.YLabel.Rotation = 0;
                ax.YLabel.HorizontalAlignment = "right";
                ax.YLabel.VerticalAlignment = "middle";
            else
                ax.YLabel.RotationMode = "auto";
                ax.YLabel.HorizontalAlignmentMode = "auto";
                ax.YLabel.VerticalAlignmentMode = "auto";
            end
            app.redrawBackground();
            if ~itemsLater
                app.redrawItems();
            end
            app.drawMoved();
        end

        function redrawForTheme(app)
            app.redrawBackground();
            app.redrawItems();
            app.drawAuto();
            app.drawMoved();
            for h = reshape(findobj(app.Axes, "-regexp", "Tag", "^pc-held-"), 1, [])
                app.paintHeld(h);
            end
            if ~isempty(app.TraceView) && isvalid(app.TraceView)
                app.TraceView.refreshTheme();
            end
        end

        function redrawItems(app)
            ax = app.Axes;
            delete(findobj(ax, "-regexp", "Tag", "^pc-(trajectory|manifold|run-head|start|cobweb|line-end|eigenvector|equilibrium-.*)$"));
            % Runs that left the plane give up their places.
            kept = cellfun(@(c) ~isempty(runAt(app.Items, c)), app.ColorRuns);
            app.ColorRuns = app.ColorRuns(kept);
            app.ColorSlots = app.ColorSlots(kept);
            for k = 1:numel(app.Items)
                app.drawItemBody(app.Items{k});
            end
            app.raiseAuto();
            app.timeChanged();
            % The legend of the points depends on the items.
            app.updateColorLine();
        end

        function raiseAuto(app)
            % Put the automatic markers and labels above the runs, the
            % start marks and the click markers, so a run never hides them.
            ax = app.Axes;
            kids = ax.Children;
            if isempty(kids)
                return
            end
            % The ring of the picked point is on top of the markers and
            % labels, and the point names are under them.
            rank = 4 * ones(numel(kids), 1);
            for k = 1:numel(kids)
                if isprop(kids(k), "Tag")
                    tag = string(kids(k).Tag);
                    if tag == "pc-selected-point"
                        rank(k) = 1;
                    elseif any(tag == ["pc-auto-equilibrium" "pc-auto-label"])
                        rank(k) = 2;
                    elseif tag == "pc-point-name"
                        rank(k) = 3;
                    end
                end
            end
            [~, order] = sort(rank);
            if ~isequal(order, (1:numel(kids)).')
                ax.Children = kids(order);
            end
        end

        function drawItem(app, it)
            app.drawItemBody(it);
            app.raiseAuto();
            app.timeChanged();
            app.updateColorLine();
        end

        function drawItemBody(app, it)
            if app.View == "delay"
                return
            end
            if ~isa(it, "phasecont.Trajectory")
                app.drawShapes(it);
                return
            end
            old = numel(app.Axes.Children);
            % A run is drawn in its own place of the color order; a new one
            % takes the next place.
            next = app.Axes.ColorOrderIndex;
            if holds(app.ManifoldRuns, it)
                app.drawManifoldRun(it);
                app.Axes.ColorOrderIndex = next;
                return
            end
            at = runAt(app.ColorRuns, it);
            if isempty(at)
                app.ColorRuns{end+1} = it;
                app.ColorSlots(end+1) = next;
                app.drawShapes(it);
            else
                app.Axes.ColorOrderIndex = app.ColorSlots(at);
                app.drawShapes(it);
                app.Axes.ColorOrderIndex = next;
            end
            % The Time tab gives a run the color it has here: each new line
            % of a run keeps the run. The newest children come first; only
            % those are read, not every line of every run.
            made = app.Axes.Children;
            for h = reshape(made(1:numel(made) - old), 1, [])
                if any(strcmp(h.Tag, {'pc-trajectory', 'pc-cobweb'}))
                    setappdata(h, "pcRun", it);
                    if strcmp(h.Tag, 'pc-trajectory')
                        app.drawRunHead(it, h.Color);
                    end
                end
            end
        end

        function drawManifoldRun(app, tr)
            % A run of a manifold: in its own color, Tag pc-manifold, with no
            % start dot. It takes no place in the color order of the runs.
            old = numel(app.Axes.Children);
            app.drawShapes(tr);
            made = app.Axes.Children;
            color = app.StableColor;
            if tr.TSpan(2) > tr.TSpan(1)
                color = app.UnstableColor;
            end
            for h = reshape(made(1:numel(made) - old), 1, [])
                if strcmp(h.Tag, 'pc-start')
                    delete(h);
                elseif strcmp(h.Tag, 'pc-trajectory')
                    h.Tag = "pc-manifold";
                    h.Color = color;
                    h.LineWidth = 1.8;
                    setappdata(h, "pcRun", tr);
                    app.drawRunHead(tr, color);
                end
            end
        end

        function drawRunHead(app, tr, color)
            % One arrow head halfway along the part of the run TR that the
            % window shows, pointing the way t increases (Tag pc-run-head).
            % As the heads of the field it is built with each axis scaled by
            % its range. A run of one row and one that hardly moves get none.
            if app.View ~= "ode" || app.ZIndex > 0 || numel(tr.T) < 2
                return
            end
            w = app.Window;
            corner = [w(1) w(3)];
            range = [w(2) - w(1), w(4) - w(3)];
            if any(app.angleOf([app.XIndex app.YIndex]))
                % No head on the break between the two sides.
                P = app.angleCurve(tr.X(:, [app.XIndex app.YIndex]));
            else
                P = app.toDisplay(tr.X(:, [app.XIndex app.YIndex]));
            end
            U = (P(:, 1:2) - corner) ./ range;
            if tr.T(end) < tr.T(1)
                U = flipud(U);
            end
            D = diff(U, 1, 1);
            len = hypot(D(:, 1), D(:, 2));
            inside = all(U >= 0 & U <= 1, 2);
            len(~(inside(1:end-1) & inside(2:end))) = 0;
            along = cumsum(len);
            if ~(along(end) >= app.HeadLeast)
                return
            end
            k = find(along >= along(end) / 2, 1);
            d = D(k, :) / len(k);
            tip = U(k, :) + d * (along(end) / 2 - along(k) + len(k) + app.HeadBarb / 2);
            a = 25;
            barb = @(s) app.HeadBarb * [cosd(a) * d(1) - s * sind(a) * d(2), ...
                s * sind(a) * d(1) + cosd(a) * d(2)];
            Q = corner + [tip - barb(1); tip; tip - barb(-1)] .* range;
            line(app.Axes, Q(:, 1), Q(:, 2), Color = color, LineWidth = 1.5, ...
                Tag = "pc-run-head", PickableParts = "none");
        end

        function drawRunHeads(app)
            % The heads again, for the window that the axes have now.
            delete(findobj(app.Axes, "Tag", "pc-run-head"));
            for h = reshape(findobj(app.Axes, "-regexp", "Tag", "^pc-(trajectory|manifold)$"), 1, [])
                run = getappdata(h, "pcRun");
                if ~isempty(run)
                    app.drawRunHead(run, h.Color);
                end
            end
        end

        function drawShapes(app, it)
            % The lines of one item of Items.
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
            elseif isa(it, "phasecont.Trajectory") && app.View == "line"
                app.drawTrajectoryLine(it);
            elseif isa(it, "phasecont.Trajectory") && app.Coordinates ~= "euclidean"
                app.drawTrajectoryMapped(it);
            elseif isa(it, "phasecont.Trajectory") && any(app.angleOf(app.plottedIndices()))
                app.drawTrajectoryWrapped(it);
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
                if app.Model.IsMap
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

        function drawTrajectoryWrapped(app, tr)
            % A run with a variable drawn as an angle: the line breaks where
            % it leaves at one side and comes back in at the other. Colors,
            % marks and tags are those of Trajectory.plot.
            ax = app.Axes;
            idx = app.plottedIndices();
            [color, after] = phasecont.internal.nextColor(ax);
            if app.Model.IsMap
                P = app.toDisplay(tr.X(:, idx));
                h = line(ax, P(:, 1), P(:, 2), LineStyle = "none", Marker = ".", ...
                    Color = color, Tag = "pc-trajectory", PickableParts = "none");
                h.UserData = struct("PhaseContRows", (1:size(P, 1)).');
            else
                [P, rows] = app.angleCurve(tr.X(:, idx));
                h = line(ax, P(:, 1), P(:, 2), Color = color, Tag = "pc-trajectory", ...
                    PickableParts = "none");
                phasecont.internal.drawThin(h, P(:, 1), P(:, 2), rows);
            end
            line(ax, P(1, 1), P(1, 2), Marker = "o", LineStyle = "none", MarkerSize = 5, ...
                Color = color, MarkerFaceColor = color, Tag = "pc-start", PickableParts = "none");
            ax.ColorOrderIndex = after;
        end

        function drawTrajectoryLine(app, tr)
            % A run on the phase line: the part of the line it covers, a dot
            % at its start and an arrow head at its end.
            ax = app.Axes;
            x = tr.X(:, 1);
            shown = app.angleCurve(x);
            color = phasecont.internal.nextColor(ax);
            line(ax, shown, zeros(size(shown)), LineStyle = "-", LineWidth = 2.5, ...
                Color = color, Tag = "pc-trajectory", PickableParts = "none");
            line(ax, shown(1), 0, Marker = "o", LineStyle = "none", MarkerSize = 6, ...
                Color = color, MarkerFaceColor = color, Tag = "pc-start", PickableParts = "none");
            if x(end) ~= x(1)
                head = ">";
                if x(end) < x(1)
                    head = "<";
                end
                line(ax, shown(end), 0, Marker = head, LineStyle = "none", MarkerSize = 8, ...
                    Color = color, MarkerFaceColor = color, Tag = "pc-line-end", ...
                    PickableParts = "none");
            end
        end

        function drawLineBackground(app)
            % The phase line: the zero line, and the graph of the right-hand
            % side over the x range for a model that does not use t, and on
            % the zero line the arrows of the flow.
            ax = app.Axes;
            w = app.Window;
            hz = line(ax, w(1:2), [0 0], LineStyle = "-", Color = [0.55 0.55 0.55], ...
                Tag = "pc-line-zero", PickableParts = "none");
            if app.Model.Autonomous
                [gx, gy] = phasecont.internal.cobwebGraph(app.Model, app.Params, ...
                    w(1), w(2), app.CobwebSamples);
                hg = line(ax, gx, gy, LineStyle = "-", Color = inkOf(ax), LineWidth = 1.2, ...
                    Tag = "pc-line-graph", PickableParts = "none");
                app.sendToBottom(hg);
                app.drawFlowArrows(gx, gy);
            end
            app.sendToBottom(hz);
        end

        function drawFlowArrows(app, x, f)
            % One arrow head on the zero line in each interval between two
            % zeros of the graph (X, F), pointing where x goes: right where
            % x' > 0. A gap of the graph (a pole) and a place where the graph
            % touches zero also end an interval.
            side = sign(f);
            side(~isfinite(f)) = 0;
            height = abs(f);
            height(~isfinite(f)) = 0;
            touch = [false, height(2:end-1) <= height(1:end-2) ...
                & height(2:end-1) < height(3:end) ...
                & height(2:end-1) <= 1e-3 * max(height), false];
            side(touch) = 0;
            edge = find([true, diff(side) ~= 0, true]);
            color = inkOf(app.Axes);
            for k = 1:numel(edge) - 1
                first = edge(k);
                last = edge(k+1) - 1;
                % Fewer than three samples are rounding noise at a zero.
                if side(first) == 0 || last - first < 2
                    continue
                end
                head = ">";
                if side(first) < 0
                    head = "<";
                end
                line(app.Axes, (x(first) + x(last)) / 2, 0, Marker = head, ...
                    LineStyle = "none", MarkerSize = 8, Color = color, ...
                    MarkerFaceColor = color, Tag = "pc-line-arrow", PickableParts = "none");
            end
        end

        function yr = lineRange(app, xr)
            % The y range of the phase line over the x range XR: the graph
            % and 0, with a margin of 5%. [-1 1] when there is no graph. Where
            % the graph has a pole, so that its whole range is more than ten
            % times that of the middle 90% of the samples, the latter counts.
            v = 0;
            if app.Model.Autonomous
                try
                    [~, gy] = phasecont.internal.cobwebGraph(app.Model, app.Params, ...
                        xr(1), xr(2), app.CobwebSamples);
                    v = [0 gy(isfinite(gy))];
                    s = sort(gy(isfinite(gy)));
                    n = numel(s);
                    middle = [0 s(floor(0.05 * n) + 1:ceil(0.95 * n))];
                    if max(v) - min(v) > 10 * (max(middle) - min(middle)) ...
                            && max(middle) > min(middle)
                        v = middle;
                    end
                catch
                    % A model that cannot be evaluated here has no graph; the
                    % drawing says why.
                end
            end
            d = 0.05 * (max(v) - min(v));
            if d > 0
                yr = [min(v) - d, max(v) + d];
            else
                yr = [-1 1];
            end
        end

        function tf = oneAxis(app)
            % True for the views with one variable, on the x axis.
            tf = any(app.View == ["cobweb" "line" "delay"]);
        end

        function idx = offAxes(app)
            % The variables that are not plotted.
            idx = setdiff(1:numel(app.Model.Variables), app.plottedIndices(), "stable");
        end

        function text = missingText(app)
            % "Enter an initial value for z first." when a variable off the
            % axes has no value, else "".
            off = app.offAxes();
            off = off(isnan(app.Slice(off)));
            text = "";
            if ~isempty(off)
                text = missingMessage(app.Model.Variables(off));
            end
        end

        function idx = plottedIndices(app)
            % The variables on the axes: x and y, and z in the 3D view; the
            % one variable of the phase line.
            if app.View == "line" || app.View == "delay"
                idx = app.XIndex;
                return
            end
            idx = [app.XIndex app.YIndex];
            if app.ZIndex > 0
                idx(end+1) = app.ZIndex;
            end
        end

        function c = coords(app, u)
            % The plotted coordinates of the state U as a cell, for
            % line(ax, c{:}): {x, y} or, in the 3D view, {x, y, z}.
            idx = app.plottedIndices();
            if app.View == "line" || app.View == "delay"
                codes = app.angleOf(idx);
                c = {u(idx), 0};
                if codes
                    c{1} = angleValues(c{1}, codes);
                end
                return
            end
            if app.Coordinates ~= "euclidean"
                c = num2cell(phasecont.internal.coordMap.forward( ...
                    app.Coordinates, app.Convention, u(idx).'));
                return
            end
            c = num2cell(u(idx));
            codes = app.angleOf(idx);
            for k = find(codes)
                c{k} = angleValues(c{k}, codes(k));
            end
        end

        function redrawBackground(app)
            app.checkAngles();
            app.drawBackground();
            % The nullclines go to the bottom of the axes, over the marks.
            app.redrawOrbits();
            % The line under the plot names what is drawn now.
            app.updateColorLine();
        end

        function drawBackground(app)
            app.BottomWait = true;
            flush = onCleanup(@() app.sendNow());
            ax = app.Axes;
            app.syncView();
            ax.XLim = app.Window(1:2);
            ax.YLim = app.Window(3:4);
            app.applyAspect();
            delete(findobj(ax, "-regexp", "Tag", "^pc-(field|field-head|nullcline|cobweb-graph|cobweb-diagonal|line-graph|line-zero|line-arrow|grid|delay-note)$"));
            if ~isempty(ax.Legend)
                legend(ax, "off");
            end
            if app.View == "delay"
                text(ax, 0.5, 0.5, ["A delay model with one variable has no phase plane."; ...
                    "In the Run tab, type State, Roots N and ReMin, then press Start."], ...
                    Units = "normalized", HorizontalAlignment = "center", ...
                    Interpreter = "none", Tag = "pc-delay-note", PickableParts = "none");
                return
            end
            app.drawGuide();
            if app.View == "cobweb"
                app.drawCobwebBackground();
                return
            end
            if app.View == "line"
                app.drawLineBackground();
                return
            end
            % Without a slice value there is no field and no nullcline; the
            % status says so (updateEquilibria).
            if app.missingText() ~= ""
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
            S = repmat(app.startValues(app.offAxes()), 1, numel(X));
            S(ix, :) = X(:).';
            S(iy, :) = Y(:).';
            S(iz, :) = Z(:).';
            F = app.fieldAt(S);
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
            if app.Coordinates ~= "euclidean"
                app.drawNullclinesMapped();
                return
            end
            ax = app.Axes;
            [F, X, ~, S] = app.gridRhs(app.NullclineGrid, app.NullclineGrid);
            xs = linspace(app.Window(1), app.Window(2), app.NullclineGrid);
            ys = linspace(app.Window(3), app.Window(4), app.NullclineGrid);
            idx = [app.XIndex app.YIndex];
            colors = app.NullclineColors;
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
                    LineWidth = 1.2, LineStyle = app.NullclineStyles(k), Tag = "pc-nullcline", ...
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
            S = repmat(app.startValues(app.offAxes()), 1, m);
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
            S = repmat(app.startValues(app.offAxes()), 1, numel(X));
            S(app.XIndex, :) = X(:).';
            S(app.YIndex, :) = Y(:).';
            F = app.fieldAt(S);
        end

        function sendNow(app)
            % Put the lines that wait in BottomList under the others, in the
            % order in which they were sent.
            if ~isvalid(app)
                return
            end
            app.BottomWait = false;
            h = app.BottomList;
            app.BottomList = [];
            if isempty(h) || ~isvalid(app.Axes)
                return
            end
            % Only live handles: a drawing inside this one deletes lines that
            % wait.
            h = h(isvalid(h));
            kids = app.Axes.Children;
            app.Axes.Children = [kids(~ismember(kids, h)); h];
        end

        function sendToBottom(app, h)
            if app.BottomWait
                app.BottomList = [app.BottomList; h];
                return
            end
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
            root.RowHeight{1} = app.HeadingHeight + 2 + app.ButtonHeight;
            % The column has two parts: the controls (rows 1 to 18, which fit the
            % height the plane leaves at 1100 x 700 in every coordinate
            % system) and, under them, the note and status text, which has its
            % own scroll bar when the text is longer than the room left.
            colg = uigridlayout(root, [2 1]);
            % Row 5 is the color line under the start strip.
            root.RowHeight{5} = app.ColorLineHeight;
            colg.Layout.Row = [1 5];
            colg.Layout.Column = 1;
            colg.Padding = [0 0 0 0];
            colg.RowSpacing = 2;
            colg.RowHeight = {"1x", app.StatusHeight};
            left = uigridlayout(colg, [20 2]);
            left.Layout.Row = 1;
            left.ColumnWidth = {70, "1x"};
            % The rows Angle (19) and Section (20) are 20 px high, so that the
            % text below still fits without a scroll bar at 1100x700.
            left.RowHeight = [repmat({22}, 1, 11), {0}, {22}, {22}, {0}, {22}, {0}, {28}, {20}, {20}];
            left.Padding = [2 2 2 2];
            left.RowSpacing = 1;
            left.Scrollable = "on";
            textGrid = uigridlayout(colg, [2 1]);
            textGrid.Layout.Row = 2;
            textGrid.Padding = [2 0 2 0];
            textGrid.RowSpacing = 2;
            textGrid.RowHeight = {0, 34};
            textGrid.Scrollable = "on";
            ui = struct();

            ui.XDrop = uidropdown(left, ValueChangedFcn = @(~, ~) app.onAxesChanged());
            ui.XLab = uilabel(left, Text = "x axis");
            place(ui.XLab, 1, 1);
            place(ui.XDrop, 1, 2);
            ui.YDrop = uidropdown(left, ValueChangedFcn = @(~, ~) app.onAxesChanged());
            ui.YLab = uilabel(left, Text = "y axis");
            place(ui.YLab, 2, 1);
            place(ui.YDrop, 2, 2);
            ui.TRow = uigridlayout(left, [1 4], Padding = [0 0 0 0]);
            ui.TRow.ColumnSpacing = 2;
            ui.TField = uieditfield(ui.TRow, "text", Tag = "pc-t-field", ...
                ValueChangedFcn = @(src, ~) app.onTChanged(src));
            ui.TMark = uilabel(ui.TRow, Text = "(default)", FontSize = 10, Tag = "pc-t-default");
            ui.THalf = uibutton(ui.TRow, Text = "1/2", Tag = "pc-t-half", ...
                ButtonPushedFcn = @(~, ~) app.onScaleT(0.5));
            ui.TDouble = uibutton(ui.TRow, Text = "x2", Tag = "pc-t-double", ...
                ButtonPushedFcn = @(~, ~) app.onScaleT(2));
            ui.TLabel = uilabel(left, Text = "T");
            place(ui.TLabel, 3, 1);
            place(ui.TRow, 3, 2);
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
            % A range row spans both columns, its label as wide as its words,
            % so that the boxes hold a number such as -0.0001235.
            ranges = {"x", 6, "XLo", "XHi", "pc-x-range"; ...
                "y", 7, "YLo", "YHi", "pc-y-range"};
            for k = 1:2
                row = uigridlayout(left, [1 4]);
                row.ColumnWidth = {"fit", "1x", 14, "1x"};
                row.Padding = [0 0 0 0];
                row.ColumnSpacing = 1;
                place(row, ranges{k, 2}, [1 2]);
                uilabel(row, Text = ranges{k, 1} + " from");
                ui.(ranges{k, 3}) = uieditfield(row, "numeric", ...
                    ValueChangedFcn = @(~, ~) app.onWindowChanged());
                uilabel(row, Text = "to", HorizontalAlignment = "center");
                ui.(ranges{k, 4}) = uieditfield(row, "numeric", ...
                    ValueChangedFcn = @(~, ~) app.onWindowChanged());
            end
            ui.ZDrop = uidropdown(left, Items = {char(app.NoZ)}, Tag = "pc-z-axis", ...
                ValueChangedFcn = @(~, ~) app.onZAxis());
            ui.ZLab = uilabel(left, Text = "z axis");
            place(ui.ZLab, 8, 1);
            place(ui.ZDrop, 8, 2);
            zrow = uigridlayout(left, [1 4]);
            zrow.ColumnWidth = {"fit", "1x", 14, "1x"};
            zrow.Padding = [0 0 0 0];
            zrow.ColumnSpacing = 1;
            place(zrow, 9, [1 2]);
            uilabel(zrow, Text = "z from");
            ui.ZLo = uieditfield(zrow, "numeric", Tag = "pc-z-from", ...
                ValueChangedFcn = @(~, ~) app.onZWindowChanged());
            uilabel(zrow, Text = "to", HorizontalAlignment = "center");
            ui.ZHi = uieditfield(zrow, "numeric", Tag = "pc-z-to", ...
                ValueChangedFcn = @(~, ~) app.onZWindowChanged());
            ui.StepsField = uieditfield(left, "text", Tag = "pc-max-steps", ...
                ValueChangedFcn = @(src, ~) app.onMaxSteps(src));
            place(uilabel(left, Text = "Max steps"), 11, 1);
            place(ui.StepsField, 11, 2);
            % Direction field and Nullclines share row 10, so that the rows
            % for the coordinate system (13) and the guide grid (14) fit the
            % column without a scroll bar at 1100 x 700. Row 11 is Max
            % steps. Row 15 is the spherical convention (no height unless
            % it applies). The slice table (row 13 of its own grid) and the
            % rows below keep their places.
            checks = uigridlayout(left, [1 2]);
            checks.Padding = [0 0 0 0];
            checks.ColumnSpacing = 2;
            place(checks, 10, [1 2]);
            ui.FieldBox = uicheckbox(checks, Text = "Direction field", ...
                ValueChangedFcn = @(~, ~) app.onField());
            ui.NullBox = uicheckbox(checks, Text = "Nullclines", ...
                ValueChangedFcn = @(~, ~) app.onNullclines());
            place(uilabel(left, Text = "Coordinates"), 13, 1);
            crow = uigridlayout(left, [1 1], Padding = [0 0 0 0]);
            place(crow, 13, 2);
            ui.CoordDrop = uidropdown(crow, Tag = "pc-coordinates", ...
                Items = {'Euclidean', 'Polar', 'Cylindrical', 'Spherical'}, ...
                ItemsData = {'euclidean', 'polar', 'cylindrical', 'spherical'}, ...
                Tooltip = "The coordinates the model is written in. The plot is Cartesian.", ...
                ValueChangedFcn = @(~, ~) app.onCoordinates());
            ui.GridLab = uilabel(left, Text = "Grid");
            place(ui.GridLab, 14, 1);
            grow = uigridlayout(left, [1 1], Padding = [0 0 0 0]);
            place(grow, 14, 2);
            ui.GridDrop = uidropdown(grow, Tag = "pc-grid-list", ...
                Items = {'None', 'Polar', 'Cylindrical', 'Spherical'}, ...
                ItemsData = {'none', 'polar', 'cylindrical', 'spherical'}, ...
                Tooltip = "Guide grid and click readout in these coordinates (any model).", ...
                ValueChangedFcn = @(~, ~) app.onGrid());
            ui.ConvDrop = uidropdown(left, Tag = "pc-convention", ...
                Items = {'math', 'ISO 80000-2'}, ...
                Tooltip = "Spherical: math is (rho, theta azimuth, phi polar); ISO 80000-2 is (r, theta polar, phi azimuth).", ...
                ValueChangedFcn = @(~, ~) app.onConvention());
            ui.ConvLab = uilabel(left, Text = "Spherical");
            place(ui.ConvLab, 15, 1);
            place(ui.ConvDrop, 15, 2);
            % Hold, and Continue while the start row has no room for it.
            keep = uigridlayout(left, [1 2], Padding = [0 0 0 0]);
            keep.ColumnSpacing = 4;
            keep.RowHeight = {"1x"};
            place(keep, 12, [1 2]);
            ui.Hold = uibutton(keep, "state", Text = "Hold", Tag = "pc-btn-hold", ...
                ValueChangedFcn = @(src, ~) app.guard(@() app.holdCurves(logical(src.Value))));
            place(ui.Hold, 1, 1);
            ui.KeepRow = keep;
            left.RowHeight{12} = 22;
            ui.AutoBox = uicheckbox(left, Text = "Find equilibria", Tag = "pc-auto-box", ...
                ValueChangedFcn = @(~, ~) app.onAutoBox());
            place(ui.AutoBox, 16, [1 2]);
            ui.ManifoldBtn = uibutton(left, Text = "Manifolds", Tag = "pc-btn-manifolds", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.drawManifolds()));
            place(ui.ManifoldBtn, 17, 1);
            left.RowHeight{17} = 22;
            % One list for both pictures: two buttons do not fit beside
            % Manifolds in a narrow column.
            ui.SaveList = uidropdown(left, Tag = "pc-save-picture", ...
                Items = {'Save picture', 'of the plot', 'of the diagram'}, ItemsData = [0 1 2], ...
                Tooltip = "Save the plot that is shown (plane or time), or the bifurcation diagram, as a png, pdf or jpg file.", ...
                ValueChangedFcn = @(src, ~) app.guard(@() app.onSavePicture(src)));
            place(ui.SaveList, 17, 2);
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
            % The variables of the x and y axis as angles. The two lists
            % stand in columns 1 and 3: older tests find a list by its row
            % and column over the whole window.
            turns = uigridlayout(left, [1 3], Padding = [0 0 0 0]);
            turns.ColumnSpacing = 2;
            turns.ColumnWidth = {"1x", 0, "1x"};
            turns.RowHeight = {"1x"};
            place(turns, 19, 2);
            ui.AngleLab = uilabel(left, Text = "Angle x, y");
            place(ui.AngleLab, 19, 1);
            for k = 1:2
                ui.Angle(k) = uidropdown(turns, Items = {'off', '0..2pi', [char(177) 'pi']}, ...
                    ItemsData = [0 1 2], Tag = "pc-wrap-" + extract("xy", k), ...
                    ValueChangedFcn = @(src, ~) app.guard(@() app.takeAngle(k, src.Value)));
                place(ui.Angle(k), 1, 2 * k - 1);
            end
            cut = uigridlayout(left, [1 2], Padding = [0 0 0 0]);
            cut.ColumnSpacing = 2;
            cut.ColumnWidth = {"3x", "2x"};
            cut.RowHeight = {"1x"};
            place(cut, 20, 2);
            ui.SectionLab = uilabel(left, Text = "Section");
            place(ui.SectionLab, 20, 1);
            ui.SectionCut = uidropdown(cut, Tag = "pc-section-cut", ...
                ValueChangedFcn = @(src, ~) app.guard(@() app.takeSectionCut(src.Value)));
            ui.SectionValue = uieditfield(cut, "text", Tag = "pc-section-value", ...
                ValueChangedFcn = @(src, ~) app.guard(@() app.takeSectionValue(src.Value)));
            buttons = uigridlayout(left, [1 3]);
            buttons.Padding = [0 0 0 0];
            place(buttons, 18, [1 2]);
            ui.Clear = uibutton(buttons, Text = "Clear", ...
                ButtonPushedFcn = @(~, ~) app.onClear());
            ui.Save = uibutton(buttons, Text = "Save", Tooltip = "Save session", ...
                ButtonPushedFcn = @(~, ~) app.onSave());
            ui.Open = uibutton(buttons, Text = "Open", Tooltip = "Open session", ...
                ButtonPushedFcn = @(~, ~) app.onOpen());
            % What the button row above the plot, the start row under it and
            % the toolbar show already has no second control in sight here:
            % T, Direction field, Nullclines, Clear and Save. A script can
            % still set a hidden control and run its callback. The list
            % Direction stays, since the button Backward does not give the
            % direction Backward. Open stays where the toolbar cannot open.
            ui.TLabel.Visible = "off";
            ui.TRow.Visible = "off";
            checks.Visible = "off";
            ui.Clear.Visible = "off";
            ui.Save.Visible = "off";
            left.RowHeight([3 10]) = {0};
            open = findobj(app.Studio.Figure, "Tag", "pc-tool-open");
            if app.OwnsStudio
                buttons.ColumnWidth = {0, 0, "1x"};
                open.Visible = "off";
                open.Parent.ColumnWidth{1} = 0;
            elseif open.Enable == "on"
                ui.Open.Visible = "off";
                left.RowHeight{18} = 0;
            else
                buttons.ColumnWidth = {0, 0, "1x"};
            end
            ui.Note = uilabel(textGrid, Text = "", WordWrap = "on", VerticalAlignment = "top");
            ui.Note.Layout.Row = 1;
            ui.Status = uilabel(textGrid, Text = "", WordWrap = "on", VerticalAlignment = "top", ...
                FontWeight = "bold", Tooltip = "");
            ui.Status.Layout.Row = 2;
            ui.Left = left;
            ui.ColumnGrid = colg;
            ui.TextGrid = textGrid;
            ui = app.buildButtons(ui, root);
            ui = app.buildStrip(ui, host.Strip);
            ui.ColorLine = uilabel(root, Text = "", Interpreter = "html", Tag = "pc-color-line");
            ui.ColorLine.Layout.Row = 5;
            ui.ColorLine.Layout.Column = 2;
            ui.SliderHost = host.Sliders;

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
            ui.TimeTab = host.TabTime;
            app.Times = phasecont.app.TimeView(app, host.TabTime);
            host.Tabs.SelectionChangedFcn = @(~, ev) app.onPlaneTab(ev);

            ax = uiaxes(host.Tab2D);
            ax.NextPlot = "add";
            ax.Box = "on";
            grid(ax, "on");
            ax.Interactions = [];
            ax.Toolbar.Visible = "off";
            ax.ButtonDownFcn = @(~, ~) app.onClick();
            % The labels are offset in pixels, so a new size of the axes moves them.
            host.Tabs.AutoResizeChildren = "off";
            host.Tabs.SizeChangedFcn = @(~, ~) relabel(app);
            try
                % The layout gives the axes their size after the first
                % labels are placed, and in a hidden window the tabs say
                % nothing. The axes have this event, which is not documented.
                addlistener(ax, "SizeChanged", @(~, ~) relabelMoved(app));
            catch
                % Without it a label can stand some pixels off its place.
            end

            app.Ui = ui;
            app.Axes = ax;
            app.Sliders = phasecont.app.SliderStrip(app);
            app.fitStrip();
            app.TraceView = phasecont.app.TraceDetView(host.SideTD);
            app.Orbits = phasecont.app.OrbitPanel(host.SideOrbit, ...
                Model = @() app.Model, Params = @() app.Params, ...
                Window = @() app.orbitWindow(), Axes = @() app.orbitAxes(), ...
                Status = @(text) app.orbitStatus(text), ...
                ToAxes = @(P) app.orbitAxesPoints(P));
            app.Studio.applyLayout();
        end

        function ui = buildButtons(app, ui, root)
            % Above the sliders: the equations (or the name of the model) and
            % the row of buttons.
            bar = uigridlayout(root, [2 1], Padding = [0 0 0 0], RowSpacing = 2, ...
                Tag = "pc-buttons");
            bar.Layout.Row = 1;
            bar.Layout.Column = 2;
            bar.RowHeight = {app.HeadingHeight, app.ButtonHeight};
            ui.Heading = uilabel(bar, Text = "", Tag = "pc-equations", Interpreter = "none");
            row = uigridlayout(bar, [1 10], Padding = [0 0 0 0], ColumnSpacing = 4);
            row.Layout.Row = 2;
            row.RowHeight = {"1x"};
            row.ColumnWidth = [num2cell(app.ButtonWidths), {"1x"}];
            ui.ButtonRow = row;
            ui.NullBtn = uibutton(row, "state", Text = "Nullclines", Tag = "pc-btn-nullclines", ...
                Tooltip = "Draw the curves where a right-hand side is zero.", ...
                ValueChangedFcn = @(src, ~) app.onNullButton(src));
            ui.ArrowBtn = uibutton(row, "state", Text = "Arrows", Tag = "pc-btn-arrows", ...
                Tooltip = "Draw the direction field.", ...
                ValueChangedFcn = @(src, ~) app.onArrowButton(src));
            ui.BackBtn = uibutton(row, "state", Text = "Backward", Tag = "pc-btn-backward", ...
                Tooltip = "On: runs go both ways in time (Direction Both). Off: forward only.", ...
                ValueChangedFcn = @(src, ~) app.onBackButton(src));
            ui.FillBtn = uibutton(row, Text = "Fill", Tag = "pc-btn-fill", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.fillPlane()));
            ui.ClearBtn = uibutton(row, Text = "Clear", Tag = "pc-btn-clear", ...
                Tooltip = "Remove the runs and points.", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.clear()));
            ui.ResetBtn = uibutton(row, Text = "Reset", Tag = "pc-btn-reset", ...
                Tooltip = "Parameters, start values, T, window and direction as the model opened; " ...
                + "the runs are replaced by the opening picture.", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.resetPlane()));
            ui.Fit = uibutton(row, Text = "Fit", Tag = "pc-fit-window", ...
                Tooltip = "Set the window to the runs and equilibria on screen. " ...
                + "The wheel over the plot zooms.", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.fitWindow()));
            ui.MoreBtn = uibutton(row, "state", Text = "More", Tag = "pc-more", ...
                ValueChangedFcn = @(src, ~) app.onMore(src));
            ui.PopBtn = uibutton(row, Text = "Pop out", Tag = "pc-pop-out-view", ...
                Tooltip = "Copy the plot that is shown (plane or time) into a figure of its own.", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.popShown()));
            ui.Bar = bar;
        end

        function ui = buildStrip(app, ui, host)
            % The strip under the plot tabs: a column of rows. Row 1 is the
            % start row: a field per plotted variable, Run, and T with its
            % two buttons. T and its buttons are a grid of their own, which
            % takes a row of its own when the plot is too narrow (fitStart).
            strip = uigridlayout(host, [1 1], Padding = [0 0 0 0]);
            strip.RowHeight = {26};
            strip.RowSpacing = 2;
            row = uigridlayout(strip, [1 9], Padding = [0 0 0 0]);
            row.Layout.Row = 1;
            row.RowHeight = {"1x"};
            row.ColumnSpacing = 3;
            tip = "Start values of Run. A click in the plot takes its own point instead.";
            place(uilabel(row, Text = "Start", Tooltip = tip), 1, 1);
            for k = 1:3
                ui.StartLabel(k) = uilabel(row, Text = "", HorizontalAlignment = "right", ...
                    Tooltip = tip);
                place(ui.StartLabel(k), 1, 2 * k);
                ui.StartField(k) = uieditfield(row, "numeric", AllowEmpty = "on", ...
                    Value = [], Tag = "pc-init-value", ...
                    ValueChangedFcn = @(src, ~) app.onStartEdited(src));
                place(ui.StartField(k), 1, 2 * k + 1);
            end
            % Run and, where the row has room, Continue beside it (fitStart).
            runs = uigridlayout(row, [1 2], Padding = [0 0 0 0]);
            place(runs, 1, 8);
            runs.RowHeight = {"1x"};
            runs.ColumnWidth = {app.RunWidth, app.ContinueWidth};
            runs.ColumnSpacing = 3;
            ui.Run = uibutton(runs, Text = "Run", Tag = "pc-run-initial", ...
                ButtonPushedFcn = @(~, ~) app.onRunInitial());
            place(ui.Run, 1, 1);
            ui.Continue = uibutton(runs, Text = "Continue", Tag = "pc-btn-continue", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.continueRuns()));
            place(ui.Continue, 1, 2);
            ui.RunGroup = runs;
            group = uigridlayout(row, [1 5], Padding = [0 0 0 0]);
            place(group, 1, 9);
            group.RowHeight = {"1x"};
            group.ColumnSpacing = 3;
            ui.TStartLabel = uilabel(group, Text = "T", HorizontalAlignment = "right", ...
                Tag = "pc-t-start-label");
            place(ui.TStartLabel, 1, 1);
            ui.TStart = uieditfield(group, "text", Tag = "pc-t-start", ...
                ValueChangedFcn = @(src, ~) app.onTChanged(src));
            place(ui.TStart, 1, 2);
            ui.TStartMark = uilabel(group, Text = "(default)", FontSize = 10, ...
                Tag = "pc-t-start-default");
            place(ui.TStartMark, 1, 3);
            ui.TStartHalf = uibutton(group, Text = "1/2", Tag = "pc-t-start-half", ...
                ButtonPushedFcn = @(~, ~) app.onScaleT(0.5));
            place(ui.TStartHalf, 1, 4);
            ui.TStartDouble = uibutton(group, Text = "x2", Tag = "pc-t-start-double", ...
                ButtonPushedFcn = @(~, ~) app.onScaleT(2));
            place(ui.TStartDouble, 1, 5);
            ui.TGroup = group;
            ui.Strip = strip;
            ui.StartRow = row;
        end

        function refreshStart(app)
            % The start row shows the plotted variables and their values.
            ui = app.Ui;
            idx = app.plottedIndices();
            if app.oneAxis()
                idx = app.XIndex;
            else
                % A variable off the axes for which the model gave no value
                % takes a free field, so it is asked for here by name.
                open = find(isnan(app.modelStart())).';
                open = setdiff(open, idx, "stable");
                idx = [idx, open(1:min(numel(open), 3 - numel(idx)))];
            end
            widths = {"fit", 0, 0, 0, 0, 0, 0, ui.StartRow.ColumnWidth{8}, ui.StartRow.ColumnWidth{9}};
            for k = 1:3
                on = k <= numel(idx);
                ui.StartLabel(k).Visible = on;
                ui.StartField(k).Visible = on;
                if on
                    name = app.Model.Variables(idx(k));
                    ui.StartLabel(k).Text = char(name + " =");
                    ui.StartField(k).UserData = name;
                    ui.StartField(k).Tooltip = char("Start value of " + name ...
                        + " for Run. Empty: not given.");
                    v = app.Slice(idx(k));
                    wide = 54;
                    if isnan(v)
                        v = [];
                    else
                        % A box of 54 pixels holds 7 characters: a longer
                        % number is never cut, and the tip says it whole.
                        shown = strlength(strtrim(sprintf("%.4g", v)));
                        if shown > 7
                            wide = 7 * shown + 12;
                        end
                        ui.StartField(k).Tooltip = char(ui.StartField(k).Tooltip ...
                            + " Now " + sprintf("%.15g", v) + ".");
                    end
                    ui.StartField(k).Value = v;
                    widths{2 * k} = "fit";
                    widths{2 * k + 1} = wide;
                else
                    ui.StartField(k).UserData = "";
                end
            end
            ui.StartRow.ColumnWidth = widths;
            app.fitStart();
        end

        function fitStart(app)
            % The widths of T and its buttons, and their place: beside Run,
            % or in a row of their own when the plot is too narrow for one.
            if isempty(app.Studio) || ~isvalid(app.Studio) || ~isfield(app.Ui, "TGroup") ...
                    || ~isvalid(app.Ui.TGroup)
                return
            end
            app.fitButtons();
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                app.Sliders.fit(app.Studio.plotWidth());
            end
            ui = app.Ui;
            mark = 0;
            if isempty(app.T) && ~isempty(app.runTime())
                mark = 48;
            end
            ui.TGroup.ColumnWidth = {12, 54, mark, 30, 30};
            group = 12 + 54 + mark + 30 + 30 + 4 * ui.TGroup.ColumnSpacing;
            % "Start" and Run, a label and a field per variable, T, and the
            % gaps between the nine columns.
            need = 32 + app.RunWidth + group + 8 * ui.StartRow.ColumnSpacing;
            fields = ui.StartRow.ColumnWidth;
            for k = 1:3
                name = ui.StartField(k).UserData;
                if ~isempty(name) && name ~= ""
                    need = need + ceil(strlength(ui.StartLabel(k).Text) * app.CharPixels) + 4 + fields{2 * k + 1};
                end
            end
            strip = ui.Strip;
            own = need > app.Studio.plotWidth();
            % Continue stands beside Run when that moves T nowhere; else it
            % is in the settings column (More).
            more = app.ContinueWidth + ui.RunGroup.ColumnSpacing;
            beside = need - group * own + more <= app.Studio.plotWidth();
            app.placeContinue(beside);
            run = app.RunWidth + more * beside;
            if own && ui.TGroup.Parent ~= strip
                strip.RowHeight = {26, 26};
                ui.TGroup.Parent = strip;
                place(ui.TGroup, 2, 1);
            elseif ~own && ui.TGroup.Parent ~= ui.StartRow
                ui.TGroup.Parent = ui.StartRow;
                place(ui.TGroup, 1, 9);
                strip.RowHeight = {26};
            end
            % Column 9 of the start row holds T while it is beside Run.
            % A name too long for the row is cut, so that Run stays in reach.
            widths = ui.StartRow.ColumnWidth;
            shown = find(arrayfun(@(f) ~isempty(f.UserData) && f.UserData ~= "", ui.StartField));
            if ~isempty(shown)
                names = arrayfun(@(l) ceil(strlength(l.Text) * app.CharPixels), ui.StartLabel(shown));
                room = app.Studio.plotWidth() - 32 - run - group * ~own ...
                    - 8 * ui.StartRow.ColumnSpacing - sum([widths{2 * shown + 1}]) - 4 * numel(shown);
                if sum(names) > room
                    widths(2 * shown) = {max(24, floor(room / numel(shown)))};
                else
                    widths(2 * shown) = {"fit"};
                end
            end
            widths{8} = run;
            widths{9} = group * ~own;
            ui.StartRow.ColumnWidth = widths;
            app.Studio.setStripHeight(gridHeight(strip));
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

        function fitLeft(app)
            % The rows of the control column that depend on the state: the
            % spherical convention shows only when it applies (row 15), and
            % the note and status rows take the height of their text
            % (fitRows). The parameter table is not in this column but in
            % the Parameters panel of the Studio window, which scrolls it.
            ui = app.Ui;
            showConv = app.Coordinates == "spherical" || app.Grid == "spherical";
            ui.ConvLab.Visible = showConv;
            ui.ConvDrop.Visible = showConv;
            ui.Left.RowHeight{15} = 22 * showConv;
            app.fitRows();
        end

        function refreshControls(app)
            % Put the state of the app into the controls. Setting a Value
            % in code does not call the callbacks. All of them are written,
            % also when a step of a held slider was interrupted.
            app.Held = false;
            if app.modelGone()
                return
            end
            ui = app.Ui;
            m = app.Model;
            app.updateCoordNote();
            vars = cellstr(m.Variables);
            ui.XDrop.Items = vars;
            ui.XDrop.Value = vars{app.XIndex};
            ui.YDrop.Items = vars;
            ui.YDrop.Value = vars{app.YIndex};
            T = app.runTime();
            app.showT();
            isDefault = isempty(app.T) && ~isempty(T);
            if isDefault
                name = "T";
                if m.IsMap
                    name = "N";
                end
                tip = sprintf("%s = %g is the default: the model sets no @ total. Type your own value.", name, T);
            elseif m.IsMap
                tip = "Number of iterates N. A change here computes the runs on screen again.";
            else
                tip = "Integration time T. A change here computes the runs on screen again.";
            end
            ui.TField.Tooltip = char(tip);
            ui.TLabel.Tooltip = char(tip);
            ui.TMark.Tooltip = char(tip);
            name = "T";
            if m.IsMap
                name = "N";
            end
            for h = [ui.THalf ui.TStartHalf]
                h.Enable = ~isempty(T);
                h.Tooltip = char("Half the " + name + "; the runs on screen are computed again.");
            end
            for h = [ui.TDouble ui.TStartDouble]
                h.Enable = ~isempty(T);
                h.Tooltip = char("Twice the " + name + "; the runs on screen are computed again.");
            end
            ui.TStart.Tooltip = char(tip);
            ui.TStartLabel.Tooltip = char(tip);
            ui.TStartMark.Tooltip = char(tip);
            ui.TStartLabel.Text = char(name);
            ui.StepsField.Value = sprintf('%d', app.stepLimit());
            ui.StepsField.Enable = ~m.IsMap && ~m.IsDelay;
            if m.IsMap
                ui.StepsField.Tooltip = 'A map runs N iterates; no step limit applies.';
            elseif m.IsDelay
                ui.StepsField.Tooltip = 'The plane runs nothing for a delay model.';
            else
                ui.StepsField.Tooltip = char(sprintf("Most steps of a run of the plane; %d unless you " ...
                    + "type a value. A change computes the runs on screen again.", app.DefaultMaxSteps));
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
            ui.CoordDrop.Value = char(app.Coordinates);
            ui.ConvDrop.Value = char(app.convText(app.Convention));
            ui.ConvDrop.Enable = app.Coordinates == "spherical" || app.Grid == "spherical";
            ui.GridDrop.Value = char(app.Grid);
            app.showAngles();
            app.showSection();
            ui.GridDrop.Enable = ~app.oneAxis();
            ui.CoordDrop.Enable = app.View == "ode";
            roles = phasecont.internal.coordMap.roles(app.Coordinates, app.Convention);
            if app.Coordinates == "euclidean"
                roles = ["x axis" "y axis" "z axis"];
            else
                roles = strrep(strrep(roles, " (azimuth)", " az"), " (polar)", " polar");
            end
            ui.XLab.Text = char(roles(1));
            ui.YLab.Text = char(roles(2));
            if numel(roles) >= 3
                ui.ZLab.Text = char(roles(3));
            else
                ui.ZLab.Text = 'z axis';
            end
            ui.FieldBox.Value = app.FieldOn;
            ui.NullBox.Value = app.NullclinesOn;
            ui.ArrowBtn.Value = app.FieldOn;
            ui.NullBtn.Value = app.NullclinesOn;
            ui.BackBtn.Value = app.Direction ~= "Forward";
            ui.MoreBtn.Value = app.Studio.settingsOpen();
            ui.MoreBtn.Tooltip = char(strjoin(["Axes, window, coordinates, grid and click mode."; ...
                app.Notes], newline));
            ui.AutoBox.Value = app.EquilibriaOn && ~m.IsDelay;
            auto = m.Autonomous;
            if m.IsMap
                ui.TLabel.Text = 'N';
            else
                ui.TLabel.Text = 'T';
            end
            ui.DirDrop.Enable = ~m.IsMap;
            ui.XDrop.Enable = ~app.oneAxis();
            ui.YDrop.Enable = ~app.oneAxis();
            if app.View == "line"
                ui.YDrop.Items = {[vars{1} '''']};
            end
            % The plane starts no run of a delay model.
            ui.Run.Enable = ~m.IsDelay;
            if m.IsDelay
                ui.Run.Tooltip = 'A delay model starts runs in the Run tab.';
            else
                ui.Run.Tooltip = ['Integrate from the start values with T (iterate a map N ' ...
                    'times). A click in the plot starts from the point you click. Key: F5.'];
            end
            ui.FieldBox.Enable = app.View == "ode" && auto && ~m.IsDelay;
            ui.NullBox.Enable = ~app.oneAxis() && auto && app.ZIndex == 0 && ~m.IsDelay;
            ui.FieldBox.Tooltip = '';
            if m.IsDelay
                ui.FieldBox.Tooltip = 'The plane draws no arrows for a delay model.';
                ui.NullBox.Tooltip = 'The plane draws no nullclines for a delay model.';
            elseif app.View == "line"
                ui.FieldBox.Tooltip = 'A direction field needs two variables.';
                ui.NullBox.Tooltip = 'Nullclines need two variables.';
            elseif app.ZIndex > 0
                ui.NullBox.Tooltip = 'Nullclines are not drawn in the 3D view.';
            else
                ui.NullBox.Tooltip = '';
            end
            ui.ArrowBtn.Enable = ui.FieldBox.Enable;
            ui.NullBtn.Enable = ui.NullBox.Enable;
            ui.BackBtn.Enable = ~m.IsMap;
            why = app.noFill();
            if ~app.jobBusy()
                ui.FillBtn.Enable = why == "";
            end
            if why == ""
                why = "Start runs from a 4 by 4 grid inside the window.";
            end
            ui.FillBtn.Tooltip = char(why);
            if ~isempty(ui.FieldBox.Tooltip)
                ui.ArrowBtn.Tooltip = ui.FieldBox.Tooltip;
            end
            if ~isempty(ui.NullBox.Tooltip)
                ui.NullBtn.Tooltip = ui.NullBox.Tooltip;
            end
            app.fitHeading();
            ui.AutoBox.Enable = app.autoApplicable() && ~m.IsDelay;
            ui.AutoBox.Tooltip = '';
            if m.IsDelay
                ui.AutoBox.Tooltip = 'The plane finds no equilibria of a delay model.';
            end
            if app.View == "cobweb" && ~app.CobwebSearch
                ui.AutoBox.Text = 'Find equilibria (not on a cobweb)';
            elseif ~auto
                ui.AutoBox.Text = 'Find equilibria (model uses t)';
            elseif m.IsMap
                ui.AutoBox.Text = 'Find fixed points';
            else
                ui.AutoBox.Text = 'Find equilibria';
            end
            writeChanged(ui.ParamTable, "Data", table(m.Parameters(:), app.Params(:), ...
                VariableNames = {'Parameter', 'Value'}));
            others = setdiff(1:numel(vars), [app.XIndex app.YIndex], "stable");
            sliceNames = m.Variables(others);
            sliceValues = app.Slice(others);
            writeChanged(ui.SliceTable, "Data", table(sliceNames(:), sliceColumn(sliceValues(:)), ...
                VariableNames = {'Slice', 'Value'}));
            hasSlice = ~isempty(others);
            ui.SliceTable.Visible = hasSlice;
            app.Studio.setSliceRoom(hasSlice);
            app.refreshStart();
            app.selectPlaneTab();
            app.updateColorLine();
            ui.Note.Text = char(strjoin(app.Notes, newline));
            app.fitLeft();
            ui.Status.Text = char(app.Status);
            ui.Status.Tooltip = char(app.Status);
            app.fitRows();
            app.followValues();
            % Region boxes that the Closed orbits panel filled itself.
            if ~isempty(app.Orbits) && isvalid(app.Orbits)
                app.Orbits.followWindow();
            end
        end

        function showT(app)
            % The T boxes of the settings and of the start row, and the marks
            % of the default.
            ui = app.Ui;
            T = app.runTime();
            text = '';
            if ~isempty(T)
                text = sprintf('%.12g', T);
            end
            ui.TField.Value = text;
            ui.TStart.Value = text;
            isDefault = isempty(app.T) && ~isempty(T);
            ui.TMark.Visible = isDefault;
            ui.TStartMark.Visible = isDefault;
            app.fitStart();
            % One write: a second width before the next drawing would lay
            % the row out again.
            widths = {"1x", "fit", 28, 28};
            if ~isDefault
                widths{2} = 0;
            end
            ui.TRow.ColumnWidth = widths;
        end

        function showValues(app)
            % The controls that hold values, for a step of a slider drag;
            % refreshControls does the rest of them too.
            ui = app.Ui;
            if ~app.Held && ~isequal(ui.ParamTable.Data.Value, app.Params)
                ui.ParamTable.Data.Value = app.Params;
            end
            others = app.offAxes();
            if app.View ~= "line" && ~isempty(others)
                others = setdiff(1:numel(app.Slice), [app.XIndex app.YIndex], "stable");
                values = sliceColumn(app.Slice(others));
                if ~isequaln(ui.SliceTable.Data.Value, values)
                    ui.SliceTable.Data.Value = values;
                end
            end
            % A parameter moves neither a start value nor T.
            if ~app.Held
                app.refreshStart();
                app.showT();
            end
            app.followValues();
        end

        function followValues(app)
            % The sliders and the line on the diagram follow the values.
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                app.Sliders.sync();
            end
            if ~isempty(app.Studio) && isvalid(app.Studio)
                app.Studio.casesChanged();
                if ~isempty(app.Studio.Runner) && isvalid(app.Studio.Runner)
                    app.Studio.Runner.markNow();
                end
            end
        end

    end

    methods (Hidden)
        % The calls below are for the controls of the window and the classes
        % of the app; scripts use the methods above.

        function setFitSeries(app, s)
            % The fitted curve and the data of the Fit tab against t, for
            % the Time tab; [] removes them.
            app.FitSeries = s;
            if ~isempty(app.Times) && isvalid(app.Times)
                app.Times.fitChanged();
            end
        end

        function s = fitSeries(app)
            s = app.FitSeries;
        end

        function E = stableEquilibria(app)
            % The states of the stable equilibria (fixed points of a map)
            % of the Points list and of those found by a click, one per
            % column, each once; for the Basins of the Ensemble tab.
            clicked = app.Items(cellfun(@(c) isa(c, "phasecont.Point"), app.Items));
            pts = [num2cell(app.AutoEquilibria(:)); clicked(:)];
            E = zeros(numel(app.Model.Variables), 0);
            for k = 1:numel(pts)
                u = pts{k}.U(:);
                if isequal(app.stableOf(pts{k}), true) ...
                        && ~any(all(abs(E - u) <= 1e-6 * max(1, abs(u)), 1))
                    E(:, end + 1) = u; %#ok<AGROW>
                end
            end
        end

        function exportRunNumbers(app, varargin)
            % The button Export numbers of the Time tab: every run of the
            % plane, or what phasecont.internal.exportNumbers is told.
            try
                runs = app.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items));
                if isempty(runs)
                    error("phasecont:app:badOption", "There is no run yet: click in the plot of the plane first.");
                end
                parts = cellfun(@toTable, runs, UniformOutput = false);
                said = phasecont.internal.exportNumbers(app.Studio, parts, "run", varargin{:});
                if said ~= ""
                    app.setStatus(said);
                end
            catch err
                app.setStatus(string(err.message));
            end
        end

        function fig = plainCopy(app)
            % The pop-out of the plane as a figure that stays when the
            % window closes (phasecont.phasePortrait).
            fig = app.popOut();
            % A run draws all its rows again, thinned for this figure:
            % the copy holds only the rows the window drew.
            from = findobj(app.Axes, "Tag", "pc-trajectory");
            to = findobj(fig, "Tag", "pc-trajectory");
            for k = 1:numel(to)
                if isappdata(from(k), "PhaseContFull")
                    full = getappdata(from(k), "PhaseContFull");
                    set(to(k), "XData", full{1}, "YData", full{2});
                    phasecont.internal.drawThin(to(k), full{:});
                end
            end
            % Last: until here the figure is deleted with the window, so an
            % error leaves none behind.
            app.Studio.keepFigure(fig);
        end

        function tf = pickNear(app, xy)
            % TF = pickNear(APP, [X Y]) picks the marked equilibrium whose
            % center is at most PickPixels pixels from the point (X, Y) of
            % the axes and starts no run; TF is false when there is none, in
            % the 3D view and in Click mode "Equilibrium".
            tf = false;
            if app.ZIndex > 0 || app.ClickMode ~= "Integrate" || isempty(app.AutoEquilibria)
                return
            end
            ax = app.Axes;
            ip = ax.InnerPosition;
            if any(ip(3:4) < 50)
                ip(3:4) = [400 400];
            end
            per = ip(3:4) ./ [diff(ax.XLim) diff(ax.YLim)];
            if app.AspectSet
                % Equal scales on both axes.
                per(:) = min(per);
            end
            at = zeros(numel(app.AutoEquilibria), 2);
            for k = 1:numel(app.AutoEquilibria)
                c = app.coords(app.AutoEquilibria(k).U);
                at(k, :) = [c{1:2}];
            end
            [least, k] = min(vecnorm((at - xy) .* per, 2, 2));
            if ~(least <= app.PickPixels)
                return
            end
            tf = true;
            app.selectPoint(k);
            more = "";
            if app.noManifolds(app.SelectedPoint) == ""
                more = " Manifolds under More draws its manifolds.";
            end
            app.setStatus(app.Status + more + sprintf( ...
                " To start a run, click more than %d px from the point.", app.PickPixels));
        end

        % ---- Continue ----

        function why = noContinue(app)
            % Why the button Continue cannot work now, or "".
            why = "";
            if app.Model.IsDelay
                why = "A delay model starts runs in the Run tab.";
                return
            end
            list = app.continuable();
            if isempty(list)
                why = "Nothing to continue: start a run first.";
                return
            end
            ended = cellfun(@(c) c.Stop == "End", list);
            if ~any(ended)
                run = list{end};
                why = sprintf("The last run stopped early at %s = %.4g", app.timeName(), run.T(end));
                if run.Stop == "MaxSteps"
                    why = why + ": it reached Max steps = " + app.stepLimit() ...
                        + ". Raise Max steps under More first.";
                else
                    why = why + " (" + run.Stop + "), so it has no end to go on from.";
                end
            end
        end

        function continueRuns(app)
            % The runs of the last click, Run or Fill go on for another T (N
            % iterates on a map), each in its own direction. The run is
            % computed again from its own start over the longer time, so it
            % stays one run: its earlier part is the same but for the last
            % step. A run that stopped early is left as it is.
            app.requireStudioIdle();
            why = app.noContinue();
            if why ~= ""
                error("phasecont:app:noContinue", "%s", why);
            end
            T = app.runTime();
            if isempty(T)
                error("phasecont:app:missingTime", "Enter the integration length T first.");
            end
            list = app.continuable();
            ended = cellfun(@(c) c.Stop == "End", list);
            left = nnz(~ended);
            list = list(ended);
            mine = app.Generation;
            m = app.Model;
            p = app.Params;
            new = cell(size(list));
            ws = [warning("off", "phasecont:simulate:stoppedEarly"), ...
                warning("off", "phasecont:simulate:ignoredOption")];
            restore = onCleanup(@() warning(ws));
            limit = app.stepArgs();
            for k = 1:numel(list)
                old = list{k};
                if m.IsMap
                    span = [old.TSpan(1), old.TSpan(2) + T];
                    if diff(span) > app.MaxIterates
                        error("phasecont:app:noContinue", ...
                            "A run has at most %d iterates. Press Clear and start from the end.", app.MaxIterates);
                    end
                    new{k} = phasecont.simulate(m, old.X0, span, Params = old.P);
                else
                    len = abs(diff(old.TSpan)) + T;
                    span = old.TSpan(1) + [0, sign(diff(old.TSpan)) * len];
                    new{k} = phasecont.simulate(m, old.X0, span, limit{:}, ...
                        Params = old.P, Hmax = app.largestStep(T));
                end
                if isvalid(app) && ~isempty(app.ClickHook)
                    app.ClickHook();
                end
                if ~isvalid(app) || app.overtaken(mine, m, p)
                    return
                end
                if abs(new{k}.T(end) - old.T(1)) < abs(old.T(end) - old.T(1))
                    error("phasecont:app:noContinue", ...
                        "The longer run does not get as far as the one there is: raise Max steps under More.");
                end
            end
            ends = zeros(1, numel(list));
            stops = "";
            for k = 1:numel(list)
                at = find(cellfun(@(c) holds(list(k), c), app.Items), 1);
                app.Items{at} = new{k};
                app.replaceInitial(list{k}, new{k});
                ends(k) = new{k}.T(end);
                if new{k}.Stop ~= "End"
                    stops = sprintf(" Stopped early at %s = %.4g (%s)", app.timeName(), ...
                        new{k}.T(end), new{k}.Stop) + app.stopReason(new{k});
                end
            end
            app.redrawItems();
            ends = unique(round(ends, 10), "stable");
            if numel(ends) > 4
                ends = ends(1:4);
            end
            text = "Continued " + counted(numel(list), "run", "runs") + " to " ...
                + strjoin(app.timeName() + " = " + compose("%.6g", ends), " and ") + ".";
            if left > 0
                text = text + " " + counted(left, "run that had", "runs that had") + " stopped early stayed.";
            end
            app.setStatus(text + stops);
        end

        % ---- Hold ----

        function holdCurves(app, on)
            % Hold: a faded copy of the runs, the nullclines and the
            % equilibria that are shown stays (Tags pc-held-*), also when a
            % parameter changes; ON false takes the copies away.
            app.releaseHeld();
            if ~on
                app.updateColorLine();
                app.setStatus("The held curves are released.");
                return
            end
            tags = "^pc-(trajectory|manifold|run-head|cobweb|line-end|nullcline|auto-equilibrium|equilibrium-.*)$";
            list = findobj(app.Axes, "-regexp", "Tag", tags);
            if isempty(list)
                app.showHold();
                app.setStatus("Nothing to hold yet: start a run or turn on the nullclines first.");
                return
            end
            % findobj lists the newest first: the copies keep the order.
            for k = numel(list):-1:1
                app.holdOne(list(k));
            end
            app.HeldAt = strjoin(compose("%s = %.6g", app.Model.Parameters(:), app.Params(:)), ", ");
            app.showHold();
            app.updateColorLine();
            what = "these curves";
            if app.HeldAt ~= ""
                what = "the curves of " + app.HeldAt;
            end
            app.setStatus("Holding " + what + " in a faded color. Press Hold again (under More) to release them.");
        end

        function holdOne(app, from)
            % One faded copy of the line FROM.
            x = from.XData;
            y = from.YData;
            z = from.ZData;
            if isappdata(from, "PhaseContFull")
                full = getappdata(from, "PhaseContFull");
                x = full{1};
                y = full{2};
                if numel(full) > 2
                    z = full{3};
                end
            end
            h = line(app.Axes, "XData", x, "YData", y, "ZData", z, ...
                "LineStyle", from.LineStyle, "LineWidth", from.LineWidth, ...
                "Marker", from.Marker, "MarkerSize", from.MarkerSize, ...
                "Tag", "pc-held-" + extractAfter(from.Tag, "pc-"), "PickableParts", "none");
            ink = inkOf(app.Axes);
            h.UserData = struct("Color", from.Color, "Ink", isequal(from.Color, ink), ...
                "Filled", ~(ischar(from.MarkerFaceColor) && strcmp(from.MarkerFaceColor, 'none')));
            app.paintHeld(h);
            app.sendToBottom(h);
        end

        function paintHeld(app, h)
            % The color of a held line: halfway to the background.
            ax = app.Axes;
            back = ax.Color;
            if ~isnumeric(back)
                back = app.Figure.Color;
            end
            c = h.UserData.Color;
            if h.UserData.Ink
                c = inkOf(ax);
            end
            c = 0.45 * c + 0.55 * back;
            h.Color = c;
            if h.UserData.Filled
                h.MarkerFaceColor = c;
            end
        end

        function releaseHeld(app)
            if isempty(app.Axes) || ~isvalid(app.Axes)
                return
            end
            delete(findobj(app.Axes, "-regexp", "Tag", "^pc-held-"));
            app.HeldAt = "";
            app.showHold();
        end

        function showHold(app)
            % The button Hold shows whether curves are held.
            if isfield(app.Ui, "Hold") && isvalid(app.Ui.Hold)
                app.Ui.Hold.Value = ~isempty(findobj(app.Axes, "-regexp", "Tag", "^pc-held-"));
            end
        end

        % ---- Manifolds ----

        function why = noManifolds(app, pt)
            % Why no manifolds of the point PT can be drawn here, or "".
            why = "";
            n = numel(app.Model.Variables);
            if app.Model.IsMap
                why = "Manifolds are drawn for ODE models, not for maps.";
            elseif app.Model.IsDelay || ~app.Model.Autonomous
                why = "Manifolds need an autonomous ODE model.";
            elseif n ~= 2 && n ~= 3
                why = "Manifolds are drawn for models with two or three variables.";
            elseif n == 3 && app.ZIndex == 0
                why = "Choose a variable in the z axis list first: the start is measured in the window of all three.";
            elseif isempty(pt)
                why = "Pick a saddle in the Points list (or click its mark), then press.";
            else
                c = classifyOrEmpty(pt);
                if isempty(c) || ~c.Hyperbolic || c.NStable == 0 || c.NUnstable == 0
                    why = "Only a saddle has manifolds to draw (the picked point: " ...
                        + app.autoTypeOf(pt) + ").";
                end
            end
        end

        function drawManifolds(app)
            % The stable and unstable manifolds of the picked saddle, where
            % the direction is one line (the button Manifolds): a run from
            % each side of the saddle along the eigenvector, forward for the
            % unstable direction and backward for the stable one, over T.
            % The start is ManifoldStart of the window size away from the
            % saddle, with each axis scaled by its range.
            app.requireStudioIdle();
            pt = app.SelectedPoint;
            why = app.noManifolds(pt);
            if why ~= ""
                error("phasecont:app:noManifolds", "%s", why);
            end
            if isempty(app.runTime())
                error("phasecont:app:missingTime", "Enter the integration length T first.");
            end
            name = app.pointNames(numel(app.AutoEquilibria));
            name = name(app.SelectedIndex);
            [made, said] = app.addManifolds(pt);
            if ~made
                return
            end
            app.setStatus("Manifolds of " + name + ": " + said);
        end

        function [made, said] = addManifolds(app, pt)
            % Compute, keep and draw the manifolds of the saddle PT; SAID is
            % the sentence about them.
            made = false;
            said = "";
            T = app.runTime();
            m = app.Model;
            p = app.Params;
            mine = app.Generation;
            c = classifyOrEmpty(pt);
            [V, L] = eig(c.Jacobian);
            rate = real(diag(L));
            dirs = zeros(numel(pt.U), 0);
            forward = false(1, 0);
            words = strings(1, 0);
            if c.NUnstable == 1
                dirs(:, end+1) = real(V(:, find(rate > 0, 1)));
                forward(end+1) = true;
                words(end+1) = "unstable (forward)";
            end
            if c.NStable == 1
                dirs(:, end+1) = real(V(:, find(rate < 0, 1)));
                forward(end+1) = false;
                words(end+1) = "stable (backward)";
            end
            idx = app.plottedIndices();
            w = app.Window;
            range = [w(2) - w(1), w(4) - w(3), diff(app.ZWindow)];
            range = range(1:numel(idx));
            ws = [warning("off", "phasecont:simulate:stoppedEarly"), ...
                warning("off", "phasecont:simulate:ignoredOption")];
            restore = onCleanup(@() warning(ws));
            limit = app.stepArgs();
            runs = cell(1, 0);
            early = strings(1, 0);
            for k = 1:size(dirs, 2)
                v = dirs(:, k);
                % The length of a small step along v on the screen.
                h = 1e-7 * max(1, norm(pt.U)) / norm(v);
                moved = app.toDisplayRaw((pt.U(idx) + h * v(idx)).') - app.toDisplayRaw(pt.U(idx).');
                offset = app.ManifoldStart * h * v / norm(moved(1:numel(idx)) ./ range);
                for side = [1 -1]
                    span = [0, T];
                    if ~forward(k)
                        span = [0, -T];
                    end
                    r = phasecont.simulate(m, pt.U + side * offset, span, limit{:}, ...
                        Params = p, Hmax = app.largestStep(T));
                    if isvalid(app) && ~isempty(app.ClickHook)
                        app.ClickHook();
                    end
                    if ~isvalid(app) || app.overtaken(mine, m, p)
                        return
                    end
                    runs{end+1} = r; %#ok<AGROW>
                    if r.Stop ~= "End"
                        early(end+1) = sprintf("%.4g (%s)", r.T(end), r.Stop); %#ok<AGROW>
                    end
                end
            end
            % A second press for the same saddle takes the place of the first.
            app.dropManifoldsOf(pt.U);
            app.Saddles(:, end+1) = pt.U(:);
            app.ManifoldRuns = [app.ManifoldRuns, runs];
            app.Items = [app.Items, runs];
            for k = 1:numel(runs)
                app.drawItemBody(runs{k});
            end
            app.raiseAuto();
            app.timeChanged();
            app.updateColorLine();
            made = true;
            said = strjoin(words, " and ") + " over T = " + sprintf("%.6g", T) ...
                + ", started 1e-4 of the window size off the saddle.";
            if size(dirs, 2) < 2 && numel(pt.U) == 3
                other = "stable";
                if ~forward(1)
                    other = "unstable";
                end
                said = said + " The " + other + " manifold is a surface and is not drawn.";
            end
            if ~isempty(early)
                said = said + " Stopped early at t = " + strjoin(early, ", ") + ".";
            end
        end

        function dropManifoldsOf(app, u)
            % Take away the manifold runs that start beside the saddle U.
            at = [];
            if ~isempty(app.Saddles)
                at = find(all(app.Saddles == u(:), 1));
            end
            if isempty(at)
                return
            end
            gone = cell(1, 0);
            for k = 1:numel(app.ManifoldRuns)
                X0 = app.ManifoldRuns{k}.X0;
                d = vecnorm(app.Saddles - X0, 2, 1);
                [~, near] = min(d);
                if any(at == near)
                    gone{end+1} = app.ManifoldRuns{k}; %#ok<AGROW>
                end
            end
            app.Items = app.Items(~cellfun(@(c) holds(gone, c), app.Items));
            app.ManifoldRuns = app.ManifoldRuns(~cellfun(@(c) holds(gone, c), app.ManifoldRuns));
            app.Saddles(:, at) = [];
            for h = reshape(findobj(app.Axes, "Tag", "pc-manifold"), 1, [])
                run = getappdata(h, "pcRun");
                if holds(gone, run)
                    delete(h);
                end
            end
            app.drawRunHeads();
        end

        function dropManifoldRuns(app)
            % The manifold runs, which belong to the values they were made
            % with; the saddles stay noted, for followSaddles.
            app.Items = app.Items(~cellfun(@(c) holds(app.ManifoldRuns, c), app.Items));
            app.ManifoldRuns = cell(1, 0);
        end

        function lost = followSaddles(app, old, names)
            % After a parameter moved: each noted saddle goes to the same
            % point of the new list (samePoint, from the list OLD), which
            % must have the name it had there, NAMES. LOST counts those
            % with none; they are forgotten.
            lost = 0;
            now = app.pointNames(numel(app.AutoEquilibria));
            keep = false(1, size(app.Saddles, 2));
            for k = 1:size(app.Saddles, 2)
                at = 0;
                for i = 1:numel(old)
                    if isequal(old(i).U(:), app.Saddles(:, k))
                        at = i;
                    end
                end
                if at > 0
                    j = app.pointNow(old, at);
                    if j > 0 && now(j) == names(at)
                        q = app.AutoEquilibria(j);
                        if app.noManifolds(q) == ""
                            app.Saddles(:, k) = q.U(:);
                            keep(k) = true;
                        else
                            % Still listed: say what it is now.
                            c = classifyOrEmpty(q);
                            if ~isempty(c) && (~c.Hyperbolic || c.NStable == 0 || c.NUnstable == 0)
                                app.TurnedSaddles(end+1) = names(at) ...
                                    + " is no longer a saddle (now: " + app.autoLabelOf(q) + ").";
                            end
                        end
                    end
                end
                lost = lost + ~keep(k);
            end
            app.Saddles = app.Saddles(:, keep);
        end

        function text = redrawManifolds(app, lost)
            % Draw the manifolds of the noted saddles again, at the end of a
            % parameter change; LOST saddles are said to be gone. TEXT is
            % what the status says of them.
            text = "";
            saddles = app.Saddles;
            app.Saddles = zeros(size(saddles, 1), 0);
            made = 0;
            for k = 1:size(saddles, 2)
                for i = 1:numel(app.AutoEquilibria)
                    if isequal(app.AutoEquilibria(i).U(:), saddles(:, k)) && ~isempty(app.runTime())
                        made = made + app.addManifolds(app.AutoEquilibria(i));
                        if ~isvalid(app)
                            return
                        end
                    end
                end
            end
            if made > 0
                text = " The manifolds were drawn again at the new saddle.";
            end
            turned = app.TurnedSaddles;
            app.TurnedSaddles = strings(1, 0);
            if lost > 0
                lead = " Some manifolds were removed: ";
                if made == 0
                    lead = " The manifolds were removed: ";
                    text = "";
                end
                why = turned;
                if lost > numel(turned)
                    why = ["their saddle is not in the new list.", why];
                end
                text = text + lead + strjoin(why, " ");
            end
            if text ~= ""
                app.setStatus(app.Status + text);
            end
        end

        function releaseSliders(app)
            % What the sliders do when the mouse button goes up.
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                app.Sliders.letGo();
            end
        end

        function foldColumn(app, open)
            % The control column shows while OPEN is true. A column of no
            % width keeps its controls in the Tab order, so it is hidden.
            if isfield(app.Ui, "ColumnGrid") && isvalid(app.Ui.ColumnGrid)
                app.Ui.ColumnGrid.Visible = open;
            end
        end

        function restartNames(app)
            % The points listed now are P1, P2, ... in their order: the end
            % of an opening, and Reset.
            changed = ~isequal(app.ListedNumbers, 1:numel(app.ListedNumbers));
            app.NamedStates = zeros(0, 0);
            app.NameNumbers = zeros(1, 0);
            app.NamedAt = zeros(0, 1);
            app.ListedPoints = zeros(0, 0);
            app.ListedNumbers = zeros(1, 0);
            % The list shown now is named at once: a zoom can come before
            % anything draws the list again.
            app.pointNames(0);
            if changed
                app.drawAuto();
                app.fillAutoTable();
            end
        end

        function note = outsideNote(app)
            % A sentence for the status when the window does not hold the
            % state that moveTo marked, else "". RunPanel writes its own
            % status after moveTo and adds it.
            note = "";
            if isempty(app.Moved) || app.View == "delay"
                return
            end
            Q = app.axisRows(app.Moved.U(:).');
            d = numel(Q);
            lo = [app.Window([1 3]) app.ZWindow(1)];
            hi = [app.Window([2 4]) app.ZWindow(2)];
            if any(Q < lo(1:d) | Q > hi(1:d))
                note = " The point is outside the window: press Fit.";
            end
        end

        function x0 = startValues(app, need)
            % X0 = startValues(APP, NEED) is the start state, one value per
            % variable, NaN for one that is not given. NEED lists the
            % variables the caller reads (default all); one of them without a
            % value is phasecont:app:missingInitial.
            x0 = app.Slice;
            if nargin < 2
                need = 1:numel(x0);
            end
            missing = need(isnan(x0(need)));
            if ~isempty(missing)
                error("phasecont:app:missingInitial", "%s", ...
                    missingMessage(app.Model.Variables(missing)));
            end
        end

        function setStart(app, name, value)
            % setStart(APP, NAME, VALUE) sets the start value of variable
            % NAME, as its field or its slice row does; [] or NaN clears it.
            app.requireStudioIdle();
            idx = app.variableIndex(name);
            if isempty(value)
                value = NaN;
            end
            if ~(isnumeric(value) && isreal(value) && isscalar(value) && ~isinf(value))
                error("phasecont:app:badValue", ...
                    "The start value of %s must be a finite number, or empty.", name);
            end
            app.Slice(idx) = double(value);
            app.refreshControls();
            if isnan(value)
                app.setStatus("No start value for " + name + ".");
            else
                app.setStatus(sprintf("Start value %s = %.6g.", name, value));
            end
            if any(app.offAxes() == idx)
                app.redrawBackground();
                app.tellPanels("slice");
                app.updateEquilibria(false);
            else
                app.tellPanels("values");
            end
        end

        function T = runTime(app)
            % The T of a run: what the model or the user gave, else DefaultT
            % on an ODE that sets no @ total, and MapDefault on a map that
            % sets none; else [] (a map of a script, or a @ total that is
            % not usable).
            T = app.T;
            if isempty(T) && totalOption(app.Model.Options) == ""
                if app.Model.IsMap
                    T = app.MapDefault;
                else
                    T = app.DefaultT;
                end
            end
        end

        function fillMapN(app)
            % A map that the window opened and that sets no @ total gets
            % N = 100, shown in the box and marked "(default)".
            if ~app.Model.IsMap || ~isempty(app.runTime()) ...
                    || totalOption(app.Model.Options) ~= ""
                return
            end
            app.MapDefault = app.DefaultN;
            app.refreshControls();
            app.updateColorLine();
            app.tellPanels("values");
            if app.Status == "Give N, then click in the plot."
                app.setStatus(sprintf("Click in the plot to iterate %d steps.", app.DefaultN));
            end
        end

        function tr = runInitial(app)
            % TR = runInitial(APP) integrates from the start values with T
            % and Direction, or iterates a map N times from them (Run).
            app.requireStudioIdle();
            x0 = app.startValues();
            if app.Model.IsMap
                tr = app.iterateState(x0);
            else
                tr = app.integrateFrom(x0);
            end
            if isvalid(app) && ~isempty(tr)
                app.InitialRuns = num2cell(tr);
            end
        end

        % ---- the opening picture, and an edit of the model ----

        function startPortrait(app)
            % The opening picture of a model that the user typed or opened:
            % arrows and nullclines where the view has them, the equilibria
            % (the constructor has searched) and one run from the start
            % values with T. What is not drawn or run is named in the
            % status; a value that is not given is asked for by name.
            app.requireStudioIdle();
            app.OpeningRuns = cell(1, 0);
            app.Marks = bitand(app.Marks, bitcmp(bitor(app.PendingBit, app.DroppedBit)));
            m = app.Model;
            if m.IsDelay
                app.setStatus(app.delayText());
                return
            end
            app.fillMapN();
            said = strings(1, 0);
            if app.View == "line"
                said(end+1) = "One variable: no nullclines. The Time tab draws the slope field.";
            elseif app.View == "cobweb"
                said(end+1) = "Cobweb view: no arrows or nullclines.";
                app.searchCobweb();
            elseif ~m.Autonomous
                said(end+1) = "The model uses t: no arrows, nullclines or equilibria.";
            else
                if app.View == "map"
                    said(end+1) = "A map: no arrows.";
                else
                    app.FieldOn = true;
                end
                app.NullclinesOn = app.ZIndex == 0;
                try
                    app.refreshControls();
                    app.redrawBackground();
                catch err
                    app.FieldOn = false;
                    app.NullclinesOn = false;
                    app.refreshControls();
                    said(end+1) = "No arrows or nullclines: " + string(err.message);
                end
            end
            off = app.offAxes();
            off = off(isnan(app.Slice(off)));
            if ~isempty(off) && m.Autonomous && app.View ~= "line" && app.View ~= "cobweb"
                % The arrows, the curves and the search need a value for
                % every variable off the axes.
                what = "No arrows, nullclines or equilibria";
                if app.View == "map"
                    what = "No nullclines or fixed points";
                end
                verb = " has a value.";
                if numel(off) > 1
                    verb = " have values.";
                end
                said(end+1) = what + " until " + strjoin(m.Variables(off), ", ") + verb;
            end
            mine = app.Generation;
            model = app.Model;
            app.OpeningSlot = app.Axes.ColorOrderIndex;
            [ran, why] = app.openingRun();
            if ~isvalid(app)
                return
            end
            if app.Generation ~= mine || app.Model ~= model
                % A change came in during the run; its status stays.
                return
            end
            if ~ran
                said = [why, said];
                if app.missingText() == "" && ~isempty(app.runTime())
                    % A click gives the plotted values, so it can run.
                    said(end+1) = "Click in the plot to start a run.";
                end
            else
                said = [withoutMissed(app.Status), said];
            end
            if app.autoApplicable() && app.EquilibriaOn && isempty(off)
                % A search that converged from no start left the list empty.
                if app.Missed == ""
                    said(end+1) = app.searchText();
                else
                    said(end+1) = app.Missed;
                end
            end
            app.setStatus(strjoin(said(said ~= ""), " "));
            app.sayNoRun();
        end

        function fitOpening(app)
            % At the end of the opening picture: the window holds what counts
            % (shownPoints) with a margin of 5%, and the equilibria are
            % searched once more. A run that has not settled makes an axis at
            % most RunReach times as long. Equilibria of a box WideFactor
            % times as wide are held too when the window then is at most
            % EquilibriumReach times as long. An axis on which everything
            % lies inside NarrowFraction of it, zero counted, narrows to that.
            % A window that the model sets stays.
            % An opening picture: openWindowAgain may set this window anew,
            % but never that of a session or of openModel.
            app.Opened.Portrait = true;
            o = app.Model.Options;
            keys = windowKeys(o);
            none = strings(0, 1);
            if app.Model.IsDelay || app.ZIndex > 0 || ~isempty(rangeFrom(o, keys(1), keys(2), none)) ...
                    || ~isempty(rangeFrom(o, keys(3), keys(4), none))
                return
            end
            [P, loose] = app.shownPoints();
            w = [];
            found = phasecont.Point.empty;
            if app.EquilibriaOn
                found = app.searchAround();
            end
            if ~isempty(found)
                E = app.axisRows(reshape([found.U], [], numel(found)).');
                E = E(all(isfinite(E), 2), :);
                % Only when the window that holds them stays near the start
                % window.
                alone = app.openingWindow(E, false(size(E, 1), 1));
                limit = app.EquilibriumReach * [diff(app.Window(1:2)), diff(app.Window(3:4))];
                if all([diff(alone(1:2)), diff(alone(3:4))] <= limit * (1 + 1e-9))
                    w = app.openingWindow([P; E], [loose; false(size(E, 1), 1)]);
                end
            end
            if isempty(w)
                w = app.openingWindow(P, loose);
            end
            if isequal(w, app.Window)
                return
            end
            said = app.Status;
            had = app.searchText();
            app.setWindow(w);
            if ~isvalid(app)
                return
            end
            app.Marks = bitand(app.Marks, bitcmp(app.YGivenBit));
            if ~contains(app.Status, "Equilibrium search failed")
                % The sentence on a missed search is that of the wider window.
                % The sentence on the list fits the window shown now.
                now = app.searchText();
                if app.Missed ~= ""
                    now = "";
                end
                app.setStatus(strtrim(strrep(withoutMissed(said), had, now) + " " + app.Missed));
            end
            app.Marks = bitor(app.Marks, app.WidenedBit);
            app.Opened.Window = app.Window;
        end

        function tf = sameKind(app, m)
            % True when M has the variables of the model of the plane and is
            % an ODE or a map as that one is.
            old = app.Model;
            tf = m.IsMap == old.IsMap && numel(m.Variables) == numel(old.Variables) ...
                && all(ismember(m.Variables, old.Variables));
        end

        function s = editState(app)
            % What an edit of the model keeps: the model as it was, what the
            % user sees and set, and the runs.
            m = app.Model;
            s = struct();
            s.Variables = m.Variables;
            s.Parameters = m.Parameters;
            % Of the file: a copy made by withParams holds others, which an
            % edit of the equations keeps.
            s.Values = m.FileValues;
            s.Init = app.modelStart();
            s.Options = m.Options;
            for name = ["Params" "Slice" "T" "Direction" "ClickMode" "XIndex" "YIndex" ...
                    "ZIndex" "Window" "ZWindow" "Coordinates" "Convention" "Grid" "RerunHook" "MaxSteps" ...
                    "Last3D" "AngleNames" "AngleCodes" "AngleWindows" "SectionKind" ...
                    "SectionVariable" "SectionText" "SectionValue" "SectionWays"]
                s.(name) = app.(name);
            end
            % A toggle that this model could not have is on for the next,
            % as it is in the opening picture.
            bits = bitand(app.Marks, bitor(app.PendingBit, bitor(app.DroppedBit, ...
                bitor(app.WidenedBit, bitor(app.Nulls3DBit, app.YGivenBit)))));
            s.Opened = app.Opened.Window;
            s.OpenedPair = app.Opened.Pair;
            s.OpenedCoordinates = app.Opened.Coordinates;
            s.Portrait = app.Opened.Portrait;
            could = m.Autonomous && ~m.IsDelay;
            if app.FieldOn || ~could || app.View ~= "ode"
                bits = bitor(bits, app.FieldBit);
            end
            if app.NullclinesOn || ~could || app.oneAxis()
                bits = bitor(bits, app.NullclineBit);
            end
            if app.EquilibriaOn || ~could || ~app.autoApplicable()
                bits = bitor(bits, app.EquilibriaBit);
            end
            s.Bits = bits;
            s.Items = app.Items;
            % The place of each run in the color order, 0 for any other item.
            s.ColorSlots = zeros(1, numel(app.Items));
            for k = 1:numel(app.Items)
                at = [];
                if isa(app.Items{k}, "phasecont.Trajectory")
                    at = runAt(app.ColorRuns, app.Items{k});
                end
                if ~isempty(at)
                    s.ColorSlots(k) = app.ColorSlots(at);
                end
            end
            s.NextColor = app.Axes.ColorOrderIndex;
            s.ItemBits = zeros(1, numel(app.Items), "uint8");
            for k = 1:numel(app.Items)
                if holds(app.OpeningRuns, app.Items{k})
                    s.ItemBits(k) = bitor(s.ItemBits(k), app.OpeningBit);
                end
                if holds(app.InitialRuns, app.Items{k})
                    s.ItemBits(k) = bitor(s.ItemBits(k), app.InitialBit);
                end
                if holds(app.ManifoldRuns, app.Items{k})
                    % An edit of the model drops them.
                    s.ItemBits(k) = bitor(s.ItemBits(k), app.ManifoldBit);
                end
            end
            s.View = [];
            if app.ZIndex > 0
                s.View = app.Axes.View;
            end
            s.Rows = app.Sliders.rows();
            s.RowsByHand = app.Sliders.chosenByHand();
            s.Tab = string(app.Ui.Tabs.SelectedTab.Title);
            s.CobwebSearch = app.CobwebSearch;
            s.TimeNames = app.Times.chosen();
            s.Orbits = [];
            if ~isempty(app.Orbits) && isvalid(app.Orbits)
                s.Orbits = app.Orbits.state();
            end
        end

        function takeValues(app, m, s)
            % The plane stays for M, which has the equations of its model and
            % other values. What a new plane takes from the model is taken
            % again, and S, the editState from before, goes on top as on a
            % new plane.
            app.requireStudioIdle();
            old = app.Model;
            owned = app.OwnsModel;
            app.Model = m;
            app.OwnsModel = false;
            app.Generation = app.Generation + 1;
            app.Items = cell(1, 0);
            app.InitialRuns = cell(1, 0);
            app.OpeningRuns = cell(1, 0);
            app.ColorRuns = cell(1, 0);
            app.ColorSlots = zeros(1, 0);
            app.OpeningSlot = 0;
            app.SelectedIndex = 0;
            app.First3D = struct("Index", 0, "Range", [0 0]);
            app.Marks = uint8(0);
            app.SessionRows = [];
            app.Studio.setModel(m);
            app.resetToModel();
            app.refreshControls();
            app.redraw();
            % The diagram and the results of the old values go, as with a
            % new plane.
            app.Studio.attachRunner();
            if owned && isvalid(old) && old ~= m
                delete(old);
            end
            app.keepOpened();
            app.takeEditState(s);
        end

        function takeEditState(app, s)
            % Put S, the editState of the plane this one replaces, onto the
            % plane of the edited model, and compute its runs again. A value
            % that the edit itself changed wins over the one S holds.
            app.CobwebSearch = s.CobwebSearch && app.View == "cobweb";
            m = app.Model;
            vars = m.Variables;
            % For each variable its place in the old model, and back.
            [~, from] = ismember(vars(:).', s.Variables(:).');
            to(from) = 1:numel(from);
            for j = 1:numel(m.Parameters)
                i = find(s.Parameters == m.Parameters(j), 1);
                if ~isempty(i) && isequal(m.FileValues(j), s.Values(i))
                    app.Params(j) = s.Params(i);
                end
            end
            init = app.modelStart();
            restart = false;
            for k = 1:numel(init)
                if isequaln(init(k), s.Init(from(k)))
                    app.Slice(k) = s.Slice(from(k));
                else
                    % The opening run starts from the initial values.
                    restart = true;
                end
            end
            same = @(keys) all(arrayfun(@(key) isequal(getfield_(m.Options, key, ""), ...
                getfield_(s.Options, key, "")), keys));
            [~, oldTotal] = totalOption(s.Options);
            [~, newTotal] = totalOption(m.Options);
            if isequal(oldTotal, newTotal)
                app.T = s.T;
            end
            % An edit in the window: a map without @ total keeps an N.
            if m.IsMap && newTotal == ""
                app.MapDefault = app.DefaultN;
            end
            app.Direction = s.Direction;
            app.MaxSteps = s.MaxSteps;
            app.ClickMode = s.ClickMode;
            app.Last3D = s.Last3D;
            app.Coordinates = s.Coordinates;
            app.Convention = s.Convention;
            app.Grid = s.Grid;
            % The angles and the section name their variables, and the edited
            % model has the same ones (sameKind).
            for name = ["AngleNames" "AngleCodes" "AngleWindows" "SectionKind" ...
                    "SectionVariable" "SectionText" "SectionValue" "SectionWays"]
                app.(name) = s.(name);
            end
            sameAxes = same(["xp" "yp"]);
            if sameAxes
                app.XIndex = to(s.XIndex);
                app.YIndex = to(s.YIndex);
            end
            app.ZIndex = 0;
            if s.ZIndex > 0 && ~any(to(s.ZIndex) == [app.XIndex app.YIndex])
                app.ZIndex = to(s.ZIndex);
            elseif app.needsZ()
                app.ZIndex = app.freeVariable([app.XIndex app.YIndex]);
            end
            if sameAxes && same(["xlo" "xhi" "ylo" "yhi"])
                app.Window = s.Window;
            else
                w = app.defaultWindow(app.XIndex, app.YIndex);
                % Switched off, an angle gives the window of this model back.
                app.AngleWindows = repmat(w, numel(app.AngleNames), 1);
                app.Window = app.turnWindow(w);
            end
            if app.ZIndex > 0
                if s.ZIndex > 0 && app.ZIndex == to(s.ZIndex)
                    app.ZWindow = s.ZWindow;
                else
                    app.ZWindow = app.defaultZWindow(app.ZIndex);
                end
            end
            draws = m.Autonomous && ~m.IsDelay;
            app.FieldOn = bitand(s.Bits, app.FieldBit) ~= 0 && draws && app.View == "ode";
            app.NullclinesOn = bitand(s.Bits, app.NullclineBit) ~= 0 && draws ...
                && ~app.oneAxis() && app.ZIndex == 0;
            app.EquilibriaOn = bitand(s.Bits, app.EquilibriaBit) ~= 0 && app.autoApplicable() ...
                && ~m.IsDelay;
            app.Marks = bitand(s.Bits, bitor(app.PendingBit, bitor(app.DroppedBit, ...
                bitor(app.Nulls3DBit, app.YGivenBit))));
            % Reset goes on to give the window the user saw at the opening.
            % After new start values that is decided below, from the run.
            widened = bitand(s.Bits, app.WidenedBit) ~= 0 && sameAxes && same(["xlo" "xhi" "ylo" "yhi"]);
            if widened && ~restart
                app.Marks = bitor(app.Marks, app.WidenedBit);
            end
            app.updateThreeDNote();
            app.dropWrongGrid();
            app.RerunHook = s.RerunHook;
            app.Opened.Portrait = s.Portrait;
            % What these equations no longer allow goes, before anything is
            % drawn, and the status says so at the end. A sentence that waits
            % from before is on the angles of the plane before S.
            app.AngleNote = "";
            lost = strip(strjoin([app.dropLostAngles(), app.dropLostSection()], " "));
            app.refreshControls();
            % The panels of the new model opened with the T of the model.
            app.tellPanels("values");
            app.redraw();
            % The rotation, when the same variable is still on the z axis.
            if ~isempty(s.View) && app.ZIndex > 0 && app.ZIndex == to(s.ZIndex)
                app.Axes.View = s.View;
            end
            % The list of the Time tab, filled or not, takes the choice.
            app.Times.choose(s.TimeNames);
            % A model that had no parameter and has one now: a row that the
            % window chose by itself shows the parameter.
            if s.RowsByHand || ~isempty(s.Parameters) || isempty(m.Parameters)
                app.Sliders.setRows(s.Rows);
                if s.RowsByHand
                    app.Sliders.keepChoice();
                end
            end
            % A one-variable delay model has no time plot to stay on.
            if s.Tab == "Time" && app.View ~= "delay"
                app.Ui.Tabs.SelectedTab = app.Ui.TimeTab;
                app.Times.show();
            else
                app.selectPlaneTab(true);
            end
            app.updateColorLine();
            app.setStatus("The model is updated.");
            app.updateEquilibria(false);
            app.checkOrbits(false);
            if ~isempty(s.Orbits) && ~isempty(app.Orbits) && isvalid(app.Orbits)
                app.Orbits.setState(s.Orbits);
            end
            % The manifolds were those of the saddle of the old equations or
            % values: they go.
            stay = bitand(s.ItemBits, app.ManifoldBit) == 0;
            s.Items = s.Items(stay);
            s.ItemBits = s.ItemBits(stay);
            s.ColorSlots = s.ColorSlots(stay);
            app.Items = s.Items;
            app.OpeningRuns = s.Items(bitand(s.ItemBits, app.OpeningBit) ~= 0);
            app.InitialRuns = s.Items(bitand(s.ItemBits, app.InitialBit) ~= 0);
            app.ColorRuns = s.Items(s.ColorSlots > 0);
            app.ColorSlots = s.ColorSlots(s.ColorSlots > 0);
            app.Axes.ColorOrderIndex = s.NextColor;
            if isequal(from, 1:numel(from))
                from = [];
            end
            if restart && ~isempty(app.OpeningRuns) && any(isnan(app.Slice))
                % A start value was taken away: the opening run waits for it.
                gone = @(list) cellfun(@(c) holds(app.OpeningRuns, c), list);
                app.InitialRuns = app.InitialRuns(~gone(app.InitialRuns));
                app.Items = app.Items(~gone(app.Items));
                app.OpeningRuns = cell(1, 0);
                app.Marks = bitor(app.Marks, bitor(app.PendingBit, app.DroppedBit));
            end
            res = app.rerunItems(true, Inf, [], from, restart);
            if res.Stale
                return
            end
            if bitand(app.Marks, app.WidenedBit) ~= 0
                app.Opened.Window = s.Opened;
            end
            app.redrawItems();
            app.setStatus(app.Status + app.rerunText(res));
            if m.IsDelay
                app.setStatus(app.Status + " " + app.delayText());
            end
            % A first opening that could not make its run had less to fit
            % its window to than the model now gives. A delay model opens
            % without one. A window, axes, a z axis or coordinates that the
            % user set are not those of the opening.
            unrun = s.Portrait && isempty(s.Items) && (m.IsDelay || bitand(app.Marks, ...
                bitor(app.PendingBit, app.DroppedBit)) == app.PendingBit);
            untouched = sameAxes && s.ZIndex == 0 && isequal(s.Window, s.Opened) ...
                && isequal([s.XIndex s.YIndex], s.OpenedPair) ...
                && s.Coordinates == s.OpenedCoordinates && isempty(s.AngleNames);
            ran = false;
            if bitand(app.Marks, app.PendingBit) ~= 0 ...
                    && (isempty(app.Items) || bitand(app.Marks, app.DroppedBit) ~= 0)
                [ran, why] = app.openingRun();
                if ~isvalid(app)
                    return
                end
                if ran
                    app.setStatus("The model is updated. " + app.Status);
                elseif ~contains(app.Status, why)
                    app.setStatus(strip(app.Status + " " + why));
                end
            end
            again = unrun && untouched && (ran || restart);
            if again
                app.openWindowAgain();
                if ~isvalid(app)
                    return
                end
            elseif unrun && untouched
                % Still the window of the opening, also for Reset.
                app.Opened.Window = app.Window;
            end
            if restart
                % The widened window stays for Reset while it holds the start.
                if ~again && widened && app.startShows(s.Opened)
                    app.Marks = bitor(app.Marks, app.WidenedBit);
                    app.Opened.Window = s.Opened;
                end
                app.sayOutside();
            end
            if lost ~= ""
                app.setStatus(app.Status + " " + lost);
            end
        end

        function said = dropLostAngles(app)
            % Drop the angles that the equations of an edit do not allow, on
            % an axis or not: every angle of a delay model, one whose variable
            % is gone, and one whose right-hand side is not periodic. An axis
            % gets back the range it had without the angle. SAID is the
            % sentences on them, or "".
            said = strings(1, 0);
            idx = [app.XIndex app.YIndex];
            if app.oneAxis()
                idx = app.XIndex;
            end
            for name = app.AngleNames
                i = find(app.Model.Variables == name, 1);
                if isempty(i)
                    why = "the model has no variable of that name.";
                elseif app.Model.IsDelay
                    why = "a delay model takes no angle here.";
                elseif app.turnsBack(i)
                    continue
                else
                    why = "the right-hand side now changes when " + name + " grows by 2 pi.";
                end
                at = find(app.AngleNames == name, 1);
                k = find(idx == i, 1);
                % In other coordinates the window is not in the units of the
                % variable, and the angle was not in it.
                if ~isempty(k) && app.Coordinates == "euclidean"
                    app.giveRangeBack(at, k);
                end
                app.dropAngle(at);
                said(end+1) = name + " is no longer wrapped: " + why; %#ok<AGROW>
            end
            said = strjoin(said, " ");
        end

        function said = dropLostSection(app)
            % Switch off a section that the model of an edit cannot take.
            % SAID is the sentence on it, or "".
            said = "";
            if app.SectionKind == 0
                return
            end
            why = app.noSectionReason();
            if why == "" && app.SectionKind == 2 && app.Model.Autonomous
                why = "The model no longer uses t, so there is no period to cut at.";
            elseif why == "" && app.SectionKind == 1 ...
                    && ~any(app.Model.Variables == app.SectionVariable)
                why = "The model has no variable " + app.SectionVariable + ".";
            end
            if why ~= ""
                app.dropSection();
                said = "The section is off. " + why;
            end
        end

        function openWindowAgain(app)
            % The window of a first opening of the model as it is now: that
            % of the start values, the search in it, then the fit.
            app.Marks = bitand(app.Marks, bitcmp(app.WidenedBit));
            w = app.defaultWindow(app.XIndex, app.YIndex);
            % The same window needs no second drawing and search: that of a
            % delay model never changes.
            if ~isequal(w, app.Window)
                app.setWindow(w);
                if ~isvalid(app)
                    return
                end
            end
            app.Marks = bitand(app.Marks, bitcmp(app.YGivenBit));
            app.Opened.Window = app.Window;
            app.fitOpening();
        end

        function tf = startShows(app, w)
            % True when the initial values of the model, where the opening
            % run starts, lie in the window W. They need no run: Clear
            % removes it.
            idx = app.plottedIndices();
            if app.oneAxis()
                idx = app.XIndex;
            end
            init = app.modelStart();
            Q = app.toDisplay(reshape(init(idx), 1, []));
            n = min(numel(idx), 2);
            lo = w([1 3]);
            hi = w([2 4]);
            tf = all(Q(1:n) >= lo(1:n) & Q(1:n) <= hi(1:n));
        end

        function sayOutside(app)
            % The window stays on an edit, so new start values can put the
            % opening run where nothing of its start shows: say so.
            if isempty(app.OpeningRuns) || app.startShows(app.Window)
                return
            end
            idx = app.plottedIndices();
            if app.oneAxis()
                idx = app.XIndex;
            end
            x0 = app.OpeningRuns{1}.X(1, idx);
            app.setStatus(app.Status + " The start (" + strjoin(compose("%.4g", x0), ", ") ...
                + ") is outside the window: press Fit.");
        end

        function n = userRunCount(app)
            % The runs and points of the plane, less the runs of the opening
            % picture.
            n = numel(app.Items) - nnz(cellfun(@(c) holds(app.OpeningRuns, c), app.Items));
        end

        % ---- Fill and Reset ----

        function why = noFill(app)
            % Why the button Fill cannot work here, or "".
            why = "";
            if app.Model.IsMap
                why = "Fill starts runs on the plane of an ODE, not of a map.";
            elseif app.Model.IsDelay
                why = "A delay model starts runs in the Run tab.";
            elseif app.View ~= "ode"
                why = "Fill needs a plane of two variables.";
            elseif app.ZIndex > 0
                why = "Fill works in the 2D view.";
            end
        end

        function fillPlane(app)
            % Runs from a 4-by-4 grid of starts inside the window, the other
            % variables at their start values, with T and Direction (the
            % button Fill). A solve polls, so callbacks can run: a change of
            % the plane meanwhile ends the fill and adds nothing.
            app.requireStudioIdle();
            why = app.noFill();
            if why ~= ""
                error("phasecont:app:noFill", "%s", why);
            end
            T = app.runTime();
            if isempty(T)
                error("phasecont:app:missingTime", "Enter the integration length T first.");
            end
            n = app.FillStarts;
            w = app.Window;
            [X, Y] = ndgrid(w(1) + (w(2) - w(1)) * ((1:n) - 0.5) / n, ...
                w(3) + (w(4) - w(3)) * ((1:n) - 0.5) / n);
            % A missing start value is asked for before anything runs.
            x0 = arrayfun(@(x, y) app.startState(x, y), X(:), Y(:), "UniformOutput", false);
            % A fill does not count as a change: a rerun that runs now goes on.
            app.Fills = app.Fills + 1;
            fill = app.Fills;
            mine = app.Generation;
            m = app.Model;
            runs = cell(1, 0);
            failed = 0;
            failure = "";
            for k = 1:numel(x0)
                try
                    runs = [runs, num2cell(app.solveRuns(x0{k}, T))]; %#ok<AGROW>
                catch err
                    failed = failed + 1;
                    failure = string(err.message);
                end
                if isvalid(app) && ~isempty(app.RerunHook)
                    app.RerunHook();
                end
                if ~isvalid(app) || app.Generation ~= mine || app.Fills ~= fill ...
                        || ~isvalid(m) || app.Model ~= m || app.jobBusy()
                    return
                end
            end
            app.Items = [app.Items, runs];
            app.LastRuns = runs;
            for k = 1:numel(runs)
                app.drawItemBody(runs{k});
            end
            app.raiseAuto();
            app.timeChanged();
            app.updateColorLine();
            text = "Filled the window from " + counted(numel(x0) - failed, "start", "starts") ...
                + sprintf(" over |t| up to %.4g.", T);
            stopped = nnz(cellfun(@(c) c.Stop ~= "End", runs));
            if stopped > 0
                text = text + " " + counted(stopped, "run", "runs") + " stopped early.";
            end
            capped = nnz(cellfun(@(c) c.Stop == "MaxSteps", runs));
            if capped > 0
                text = text + sprintf(" %d reached Max steps = %d.", capped, app.stepLimit());
            end
            if failed > 0
                text = text + " " + counted(failed, "start", "starts") + " failed: " + failure;
            end
            app.setStatus(text);
        end

        function resetPlane(app)
            % Parameters, start values, T, window and direction as the model
            % opened, and the runs replaced by the opening picture (the
            % button Reset). The diagram branches stay.
            app.requireStudioIdle();
            removed = app.userRunCount();
            app.AngleNames = strings(1, 0);
            app.AngleCodes = zeros(1, 0, "uint8");
            app.AngleWindows = zeros(0, 4);
            app.dropSection();
            o = app.Opened;
            changed = ~isequal(app.Params, o.Params);
            % The opening run takes the color it had at the opening: its own
            % place while it is here, else the one noted then.
            slot = max(app.OpeningSlot, 1);
            if ~isempty(app.OpeningRuns)
                at = runAt(app.ColorRuns, app.OpeningRuns{1});
                if ~isempty(at)
                    slot = app.ColorSlots(at);
                end
            end
            app.Params = o.Params;
            app.Slice = o.Slice;
            app.T = o.T;
            app.MaxSteps = o.MaxSteps;
            app.Direction = o.Direction;
            app.Moved = [];
            app.Items = cell(1, 0);
            app.InitialRuns = cell(1, 0);
            app.OpeningRuns = cell(1, 0);
            app.ColorRuns = cell(1, 0);
            app.ColorSlots = zeros(1, 0);
            app.forgetRuns();
            app.releaseHeld();
            app.Axes.ColorOrderIndex = slot;
            app.Generation = app.Generation + 1;
            if isequal([app.XIndex app.YIndex], o.Pair) && app.Coordinates == o.Coordinates
                app.Window = o.Window;
            else
                app.Window = app.defaultWindow(app.XIndex, app.YIndex);
            end
            app.noteLineRange();
            if app.ZIndex > 0
                app.ZWindow = app.defaultZWindow(app.ZIndex);
                if app.First3D.Index == app.ZIndex
                    app.ZWindow = app.First3D.Range;
                end
            end
            app.EquilibriaOn = app.autoApplicable();
            app.refreshControls();
            % The sliders cover what they covered when the model opened.
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                app.Sliders.reopen();
            end
            app.redraw();
            kind = "clear";
            if changed
                kind = "params";
            end
            note = app.tellPanels(kind);
            app.updateEquilibria(false);
            app.checkOrbits(false);
            app.startPortrait();
            if ~isvalid(app)
                return
            end
            app.restartNames();
            app.setStatus("Reset to the model as it opened. Removed " ...
                + counted(removed, "run", "runs") + "." + note + " " + app.Status);
        end

        function dragParameter(app, name, value, release)
            % One step of the slider of parameter NAME. A step computes the
            % runs again for DragBudget seconds and leaves the equilibria
            % found by click; with RELEASE it is editParameter, which does
            % all of them.
            if release
                app.editParameter(name, value);
                return
            end
            app.requireStudioIdle();
            if isempty(app.DragFrom)
                app.DragFrom = app.pointCount();
            end
            app.Held = true;
            free = onCleanup(@() app.unhold());
            pick = app.pickState();
            listed = app.AutoEquilibria;
            listedNames = app.pointNames(numel(listed));
            before = struct("From", app.Params, "Listed", listed, "Names", listedNames, ...
                "Pick", pick, "Saddles", app.Saddles);
            % The manifolds come back when the knob is let go.
            if ~isempty(app.ManifoldRuns)
                app.dropManifoldRuns();
                app.redrawItems();
            end
            app.Params(app.parameterIndex(name)) = value;
            app.Moved = [];
            app.showValues();
            app.redrawBackground();
            app.drawMoved();
            app.setStatus(sprintf("%s = %.6g.", name, value) + app.tellPanels("drag"));
            app.updateEquilibria(false);
            app.restorePick(pick);
            app.LostSaddles = app.LostSaddles + app.followSaddles(listed, listedNames);
            % A step can jump past the rule of restorePick, as a click on the
            % track of a slider does. A held cobweb is not searched, so its
            % list is still the one of before.
            if isempty(app.DragLost) && (size(app.Saddles, 2) < size(before.Saddles, 2) ...
                    && isempty(pick) || ~isempty(pick) && (app.SelectedIndex == 0 ...
                    || app.CobwebSearch && app.View == "cobweb"))
                app.DragLost = before;
            end
            app.checkOrbits(true);
            res = app.rerunItems(false, app.DragBudget);
            if res.Stale
                return
            end
            app.redrawItems();
            text = app.rerunText(res);
            if any(cellfun(@(c) isa(c, "phasecont.Point"), app.Items))
                text = text + " The equilibria found by click follow when you let go.";
            end
            app.setStatus(app.Status + text);
        end

        function giveRangeBack(app, at, axis)
            % The x (AXIS 1) or y axis shows the range it had before angle AT.
            part = 2 * axis - [1 0];
            if app.View == "line"
                % The y range of the phase line is that of its x range.
                part = 1:4;
            end
            app.Window(part) = app.AngleWindows(at, part);
        end

        function dropAngle(app, at)
            app.AngleNames(at) = [];
            app.AngleCodes(at) = [];
            app.AngleWindows(at, :) = [];
        end

        function w = turnWindow(app, w)
            % The window W with the range of an angle on each axis that has
            % one.
            if isempty(w)
                return
            end
            idx = [app.XIndex app.YIndex];
            if app.oneAxis()
                idx = app.XIndex;
            end
            codes = app.angleOf(idx);
            for k = find(codes)
                % Not -pi times 0: the box would show -0.
                lo = 0;
                if codes(k) == 2
                    lo = -pi;
                end
                w(2 * k - [1 0]) = [lo, lo + 2 * pi];
            end
            if app.View == "line" && codes(1) && bitand(app.Marks, app.YGivenBit) == 0
                w(3:4) = app.lineRange(w(1:2));
            end
        end

        function tf = turnsBack(app, i)
            % True when the right-hand side is the same after variable I
            % grows by 2 pi, at 12 points spread over one turn (on a map the
            % variable itself may go on by whole turns).
            m = app.Model;
            n = numel(m.Variables);
            k = 1:12;
            base = app.Slice;
            base(isnan(base)) = 0;
            X = base + max(1, abs(base)) .* sin((1:n).' * k * 0.7548776662 + k * 0.5698402909);
            % Angles that no small number of waves hits in step.
            X(i, :) = 2 * pi * mod(k * 0.6180339887, 1);
            Y = X;
            Y(i, :) = Y(i, :) + 2 * pi;
            times = {cell(1, 0)};
            if ~m.Autonomous
                times = {{0}, {1.7}};
            end
            tf = false;
            seen = 0;
            for j = 1:numel(times)
                t = times{j};
                f = phasecont.internal.rhsGaps(m, X, app.Params, t{:});
                g = phasecont.internal.rhsGaps(m, Y, app.Params, t{:});
                d = g - f;
                if m.IsMap
                    d(i, :) = d(i, :) - 2 * pi * round(d(i, :) / (2 * pi));
                end
                fine = isfinite(f) & isfinite(g);
                if any(isfinite(f) ~= isfinite(g), "all")
                    return
                end
                big = abs(f);
                big(~fine) = 0;
                % Each component in its own size, so that the units of the
                % model do not decide; the second term covers one that is
                % nothing but rounding.
                tol = 1e-9 * max(big, [], 2) + 1e-14 * max(big, [], "all");
                if any(abs(d) > tol & fine, "all")
                    return
                end
                seen = seen + nnz(fine);
            end
            tf = seen > 0;
        end

        function checkAngles(app)
            % An angle whose right-hand side is no longer periodic, after a
            % new parameter value, is drawn as it is again.
            if isempty(app.AngleNames)
                return
            end
            idx = [app.XIndex app.YIndex];
            if app.oneAxis()
                idx = app.XIndex;
            end
            for i = idx(app.angleOf(idx) > 0)
                if app.turnsBack(i)
                    continue
                end
                name = app.Model.Variables(i);
                at = find(app.AngleNames == name, 1);
                app.giveRangeBack(at, find(idx == i));
                app.dropAngle(at);
                app.AngleNote = name + " is no longer wrapped: the right-hand side now changes when " ...
                    + name + " grows by 2 pi.";
                app.refreshControls();
            end
        end

        function pts = onePerTurn(app, pts)
            % The equilibria of a search without the copies that a window of
            % a whole turn shows at both of its sides.
            idx = app.plottedIndices();
            turned = idx(app.angleOf(idx) > 0);
            if isempty(turned) || numel(pts) < 2
                return
            end
            U = cell2mat(arrayfun(@(q) q.U(:).', pts(:), UniformOutput = false));
            % The one with the smaller angle stays.
            [~, order] = sortrows(U(:, turned));
            V = U(order, :);
            keep = true(numel(pts), 1);
            for k = 2:numel(pts)
                d = V(1:k-1, :) - V(k, :);
                d(:, turned) = mod(d(:, turned) + pi, 2 * pi) - pi;
                keep(k) = ~any(keep(1:k-1) & max(abs(d), [], 2) <= 1e-6);
            end
            pts = pts(sort(order(keep)));
        end

        function why = noSectionReason(app)
            % Why no section can be taken here; "" when one can.
            why = "";
            if app.View == "map" || app.View == "cobweb"
                why = "A map needs no section: its iterates are the points.";
            elseif app.View == "delay" || app.Model.IsDelay
                why = "No section is taken of a delay model here.";
            elseif app.View == "line" && app.Model.Autonomous
                why = "In one variable a run passes a value once at most.";
            end
        end

        function showSection(app)
            % The row "Section": the list of cuts, the value box, and why
            % they are grey. A cut of a variable is named by one number, the
            % index of the variable times 4 plus the crossings that count.
            ui = app.Ui;
            vars = reshape(app.Model.Variables, 1, []);
            words = ["up"; "down"; "both"];
            names = ["off", reshape(vars + " " + words, 1, [])];
            codes = [0, reshape(4 * (1:numel(vars)) + (1:3).', 1, [])];
            if ~app.Model.Autonomous
                names(end+1) = "every P";
                codes(end+1) = -1;
            end
            why = app.noSectionReason();
            code = 0;
            if why == "" && app.SectionKind == 2 && ~app.Model.Autonomous
                code = -1;
            elseif why == "" && app.SectionKind == 1
                at = find(vars == app.SectionVariable, 1);
                if ~isempty(at)
                    code = 4 * at + double(app.SectionWays);
                end
            end
            % Only a change is set: a slider step refreshes the controls.
            if ~isequal(ui.SectionCut.ItemsData, codes) || ~isequal(string(ui.SectionCut.Items), names)
                set(ui.SectionCut, Items = cellstr(names), ItemsData = codes);
            end
            ui.SectionCut.Value = code;
            ui.SectionCut.Enable = why == "";
            tip = why;
            if tip == ""
                tip = "Mark where the runs cut a Poincare section: a variable and which way it crosses.";
            end
            ui.SectionCut.Tooltip = char(tip);
            ui.SectionValue.Value = char(app.SectionText);
            ui.SectionValue.Enable = code ~= 0;
            ui.SectionValue.Placeholder = "value";
            if code > 0
                tip = "The value of " + app.SectionVariable + " at which the section cuts.";
            elseif code < 0
                ui.SectionValue.Placeholder = "as 2*pi";
                tip = "The period P: the points are the states at t = 0, P, 2 P and so on.";
            elseif why == ""
                tip = "Choose first what the section cuts.";
            end
            ui.SectionValue.Tooltip = char(tip);
        end

        function takeSectionCut(app, code)
            % The list of the row "Section": 0 off, -1 every period, else a
            % variable and its crossings. A value typed for one variable
            % means nothing for another, so the box is emptied then.
            app.requireStudioIdle();
            kind = uint8(0);
            name = "";
            ways = uint8(0);
            if code < 0
                kind = uint8(2);
            elseif code > 0
                kind = uint8(1);
                name = app.Model.Variables(bitshift(uint32(code), -2));
                ways = uint8(bitand(uint32(code), 3));
            end
            if kind ~= app.SectionKind || name ~= app.SectionVariable
                app.SectionText = "";
                app.SectionValue = NaN;
            end
            app.SectionKind = kind;
            app.SectionVariable = name;
            app.SectionWays = ways;
            app.changeSection();
        end

        function takeSectionValue(app, text)
            app.requireStudioIdle();
            text = strtrim(string(text));
            v = sectionNumber(text);
            if text ~= "" && (isnan(v) || (app.SectionKind == 2 && v <= 0))
                app.showSection();
                if app.SectionKind == 2
                    error("phasecont:app:badValue", "Type the period P as a positive number " ...
                        + "or a multiple of pi, for example 2*pi, with a point for decimals.");
                end
                error("phasecont:app:badValue", "Type a number or a multiple of pi, " ...
                    + "for example 0.5 or 2*pi, with a point for decimals.");
            end
            app.SectionText = text;
            app.SectionValue = v;
            app.changeSection();
        end

        function changeSection(app)
            app.showSection();
            app.setStatus(app.drawSection());
        end

        function dropSection(app)
            app.SectionKind = 0;
            app.SectionVariable = "";
            app.SectionText = "";
            app.SectionValue = NaN;
            app.SectionWays = uint8(0);
        end

        function said = drawSection(app)
            % The points where the runs of the plane cut the section (Tag
            % pc-section; UserData has their times T and states X), and the
            % sentence about them. While a knob is moved there are none.
            delete(findobj(app.Axes, "Tag", "pc-section"));
            said = "The section is off.";
            if app.SectionKind == 0 || app.noSectionReason() ~= ""
                return
            end
            if app.SectionKind == 2
                if isnan(app.SectionValue)
                    said = "Section: give the period P, for example 2*pi.";
                    return
                end
                cut = struct("Period", app.SectionValue);
                said = "Section every P = " + app.SectionText;
            else
                name = app.SectionVariable;
                at = find(app.Model.Variables == name, 1);
                if isempty(at)
                    return
                end
                if isnan(app.SectionValue)
                    said = "Section: give the value of " + name + " at which it cuts, for example 0.";
                    return
                end
                said = "Section " + name + " = " + app.SectionText;
                cut = struct("Variable", at, "Value", app.SectionValue, "Direction", app.SectionWays);
                if app.angleOf(at)
                    % An angle passes the value once every turn.
                    cut.Turn = 2 * pi;
                    said = said + " (and every 2 pi from it)";
                end
                words = [", going up" ", going down" ", both ways"];
                said = said + words(app.SectionWays);
            end
            if app.knobHeld()
                return
            end
            runs = app.ownRuns();
            idx = app.plottedIndices();
            points = 0;
            thinned = 0;
            more = false;
            for k = 1:numel(runs)
                tr = runs{k};
                if ~isempty(tr.Thin)
                    % Between the rows that are left the curve is not known
                    % well enough.
                    thinned = thinned + 1;
                    continue
                end
                [t, x, over] = phasecont.internal.sectionPoints(app.Model, tr.P, tr.T, tr.X, cut);
                more = more || over;
                if isempty(t)
                    continue
                end
                points = points + numel(t);
                P = app.toDisplay(x(:, idx));
                at3 = {};
                if size(P, 2) > 2
                    at3 = {P(:, 3)};
                end
                line(app.Axes, P(:, 1), P(:, 2), at3{:}, LineStyle = "none", Marker = "x", ...
                    MarkerSize = 8, LineWidth = 1.5, Color = [0.93 0.2 0.55], Tag = "pc-section", ...
                    PickableParts = "none", UserData = struct("T", t, "X", x));
            end
            if isempty(runs)
                said = said + ": there is no run yet, so click in the plane to start one.";
                return
            end
            said = said + ": " + counted(points, "point", "points") + " on " ...
                + counted(numel(runs) - thinned, "run", "runs") + ".";
            if more
                said = said + " Only the first 100000 points of a run are marked.";
            end
            if thinned > 0
                said = said + " " + thinnedNote(thinned);
            end
        end

        function showAngles(app)
            % The two lists "Angle": their values, and why one is grey.
            vars = app.Model.Variables;
            idx = [app.XIndex app.YIndex];
            why = "";
            if app.Coordinates ~= "euclidean"
                why = "These coordinates have their angle already.";
            elseif app.ZIndex > 0
                why = "Angles are drawn in the 2D view.";
            elseif app.View == "cobweb"
                why = "A cobweb shows the values as they are.";
            elseif app.View == "delay"
                why = "A delay model has no plot here.";
            end
            for k = 1:2
                h = app.Ui.Angle(k);
                code = uint8(0);
                if why == ""
                    at = [];
                    if k <= numel(idx) && idx(k) <= numel(vars)
                        at = find(app.AngleNames == vars(idx(k)), 1);
                    end
                    if ~isempty(at) && ~(k == 2 && app.oneAxis())
                        code = app.AngleCodes(at);
                    end
                end
                h.Value = double(code);
                reason = why;
                if reason == "" && k == 2 && app.oneAxis()
                    reason = "The phase line has one axis.";
                end
                h.Enable = reason == "";
                if reason == ""
                    reason = "Draw " + vars(idx(k)) + " as an angle: modulo 2 pi, for a model " ...
                        + "that repeats when it grows by 2 pi.";
                end
                h.Tooltip = char(reason);
            end
        end

        function endExport(app)
            if isvalid(app)
                app.Exporting = false;
            end
        end

        function unhold(app)
            if isvalid(app)
                app.Held = false;
            end
        end

        function dragStart(app, name, value)
            % One step of the slider of the start value of NAME: the run
            % from the start values is computed again, or drawn when there
            % is none. A state off the plane redraws what depends on it.
            app.requireStudioIdle();
            idx = app.variableIndex(name);
            app.Slice(idx) = value;
            app.Moved = [];
            app.showValues();
            app.setStatus(sprintf("Start value %s = %.6g.", name, value));
            if any(app.offAxes() == idx)
                app.redrawBackground();
                app.setStatus(app.Status + app.tellPanels("slice"));
                pick = app.pickState();
                app.updateEquilibria(false);
                app.restorePick(pick);
                % The value can be the one a click was waiting for.
                app.updateColorLine();
            else
                app.tellPanels("values");
            end
            missing = find(isnan(app.Slice));
            if ~isempty(missing)
                app.setStatus(sprintf("Start value %s = %.6g. ", name, value) ...
                    + missingMessage(app.Model.Variables(missing)));
                return
            end
            if app.Model.IsDelay
                app.setStatus(sprintf("Start value %s = %.6g. ", name, value) ...
                    + "A delay model: start runs in the Run tab.");
                return
            end
            try
                app.rerunInitial();
            catch err
                % A map with no N has no run to make; the words of a click.
                if err.identifier ~= "phasecont:app:missingTime" || ~app.Model.IsMap
                    rethrow(err);
                end
                app.setStatus(sprintf("Start value %s = %.6g. ", name, value) ...
                    + "Enter the number of iterates N first.");
            end
        end

        function dragT(app, value, release)
            % One step of the slider of T (N on a map), within DragBudget
            % seconds, or with RELEASE all the runs.
            app.requireStudioIdle();
            name = "T";
            if app.Model.IsMap
                name = "N";
                value = min(app.MaxIterates, max(1, round(value)));
            end
            app.T = value;
            app.showValues();
            app.tellPanels("values");
            budget = app.DragBudget;
            if release
                budget = Inf;
            end
            res = app.rerunItems(false, budget, value);
            if res.Stale
                return
            end
            app.redrawItems();
            app.setStatus(sprintf("%s = %.6g.", name, value) + app.rerunText(res));
        end

        function tf = jobBusy(app)
            % True while a run, ensemble, fit or replay holds the window.
            tf = ~isempty(app.Studio) && isvalid(app.Studio) && app.Studio.Busy;
        end

        function say(app, text)
            % Put TEXT on the status line of the plane.
            app.setStatus(text);
        end

        function why = noDiagram(app)
            % Why the Diagram button cannot work on this model, or "".
            why = "";
            if app.Model.IsDelay
                why = "A diagram of a delay model needs Roots: start the run in the Run tab.";
            elseif ~app.Model.Autonomous
                why = "A diagram needs an autonomous model, and this model uses t.";
            elseif app.View == "cobweb" && ~app.CobwebSearch
                why = "The cobweb view has no Points list: start the run in the Run tab.";
            elseif ~isempty(app.Studio) && isvalid(app.Studio) && app.Studio.runPanelMissing()
                why = "The Run panel could not be built, so there is no diagram.";
            end
        end

        function diagramFrom(app, name, bounds)
            % diagramFrom(APP, NAME, [FROM TO]) follows an equilibrium in
            % parameter NAME, first one way and then the other, through the
            % Run panel and shows the diagram (the button Diagram of a
            % slider row). It starts from the equilibrium picked in the Points
            % list; with none picked it follows all of them and the branches
            % from the branch points it finds (RunPanel.follow).
            app.requireStudioIdle();
            why = app.noDiagram();
            if why ~= ""
                error("phasecont:app:noDiagram", "%s", why);
            end
            value = app.Params(app.parameterIndex(name));
            pt = app.SelectedPoint;
            if isempty(pt) && isscalar(app.AutoEquilibria)
                pt = app.AutoEquilibria;
            end
            % With none in the window, look further out: one is the start.
            found = phasecont.Point.empty;
            missing = app.missingText();
            if app.EquilibriaOn && missing == "" && isempty(pt) && isempty(app.AutoEquilibria) ...
                    && isempty(app.AutoSingular)
                found = app.searchAround();
                if isscalar(found)
                    pt = found;
                end
            end
            text = "";
            one = "equilibrium";
            many = "equilibria";
            if app.Model.IsMap
                one = "fixed point";
                many = "fixed points";
            end
            if isempty(pt) && ~app.EquilibriaOn
                % No search was made: say why, not that there is none.
                text = "Turn on Find " + many + " (under More), then press Diagram.";
            elseif isempty(pt) && missing ~= "" && isempty(app.AutoEquilibria)
                text = missing + " Then press Diagram.";
            elseif isempty(pt) && numel(found) > 1
                text = sprintf("There is no %s in the window, and the box ten times as large holds %d %s. Widen the window, pick one in the Points list, then press Diagram.", one, numel(found), many);
            elseif isempty(pt) && isempty(app.AutoEquilibria)
                text = "There is no " + one + " in the window to start the diagram from. " ...
                    + "Press Fit or widen the window, then press Diagram.";
            elseif value < bounds(1) || value > bounds(2)
                text = sprintf("%s = %.6g is outside the range from %.6g to %.6g. Widen the range, then press Diagram.", ...
                    name, value, bounds);
            end
            if text ~= ""
                app.setStatus(text);
                app.Studio.setStatus(text);
                return
            end
            app.Studio.show("Diagram");
            all = isempty(app.SelectedPoint);
            if isempty(pt)
                pt = app.AutoEquilibria;
            end
            app.Studio.Runner.follow(pt, name, bounds, all);
        end

        function editT(app, value)
            % editT(APP, T) is setT from the box or its buttons: the runs on
            % screen are computed again with the new T.
            app.requireStudioIdle();
            old = app.runTime();
            app.setT(value);
            T = app.runTime();
            name = "T";
            if app.Model.IsMap
                name = "N";
            end
            if isempty(T)
                app.setStatus("No " + name + " is set.");
                return
            end
            msg = sprintf("%s = %.6g.", name, T);
            if ~isequal(old, T)
                res = app.rerunItems(false, Inf, T);
                if res.Stale
                    return
                end
                app.redrawItems();
                msg = msg + app.rerunText(res);
            end
            app.setStatus(msg);
        end

        function editMaxSteps(app, n)
            % editMaxSteps(APP, N) sets the MaxSteps of the runs of the
            % plane (N empty: simulate's default) and computes the runs on
            % screen again.
            app.requireStudioIdle();
            old = app.stepLimit();
            if isequal(n, app.DefaultMaxSteps)
                n = [];
            end
            app.MaxSteps = n;
            app.refreshControls();
            msg = sprintf("Max steps = %d.", app.stepLimit());
            if app.stepLimit() ~= old
                res = app.rerunItems(false, Inf);
                if res.Stale
                    return
                end
                app.redrawItems();
                msg = msg + app.rerunText(res);
            end
            app.setStatus(msg);
        end

        function editParameter(app, name, value)
            % editParameter(APP, NAME, VALUE) is an edit of the parameter
            % table: it sets the parameter and computes the items again
            % (rerunItems), where setParameter removes them.
            app.parameterIndex(name);
            if ~(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value))
                error("phasecont:app:badValue", "Type a number for %s.", name);
            end
            app.editParameters(name, value);
        end

        function editParameters(app, names, values)
            % editParameters(APP, NAMES, VALUES) is editParameter for several
            % parameters at once (a case of the case bar): the items are
            % computed again once.
            app.requireStudioIdle();
            idx = arrayfun(@(n) app.parameterIndex(n), names);
            if ~(isnumeric(values) && isreal(values) && numel(values) == numel(names) ...
                    && all(isfinite(values)))
                error("phasecont:app:badValue", "Type a number for %s.", strjoin(names, ", "));
            end
            % How many points there were before the edit, or before the drag
            % that ends here.
            before = app.DragFrom;
            if isempty(before)
                before = app.pointCount();
            end
            app.DragFrom = [];
            pick = app.pickState();
            listed = app.AutoEquilibria;
            listedNames = app.pointNames(numel(listed));
            % The lines of the runs stay until the runs are computed again. With
            % another item they are drawn at once too: a point would change the
            % color that the next run takes. So are they with a variable drawn
            % as an angle, since the new value can end the wrapping
            % (checkAngles), and on the phase line, whose arrows are drawn over
            % the runs that are there.
            keep = isempty(app.ManifoldRuns) && isempty(app.AngleNames) && app.View ~= "line" ...
                && all(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items));
            app.dropManifoldRuns();
            from = app.Params;
            was = app.DragLost;
            app.DragLost = [];
            if ~isempty(was) && (isempty(pick) || isequal([listed.U], [was.Listed.U]))
                % The held slider lost something: go from the values it had
                % before that step.
                [from, listed, listedNames, pick] = deal(was.From, was.Listed, ...
                    was.Names, was.Pick);
                app.Saddles = was.Saddles;
                app.LostSaddles = 0;
                app.TurnedSaddles = strings(1, 0);
            end
            app.Params(idx) = double(values(:));
            app.Moved = [];
            app.refreshControls();
            app.TimeLater = true;
            app.TimeOwed = true;
            once = onCleanup(@() app.paintOwedTime());
            app.redraw(keep);
            msg = strjoin(compose("%s = %.6g", names(:), double(values(:))), ", ") + ".";
            app.setStatus(msg + app.tellPanels("params"));
            app.ToFollow = {from, listed, listedNames, pick};
            app.updateEquilibria(false);
            app.ToFollow = {};
            app.restorePick(pick);
            lost = app.LostSaddles + app.followSaddles(listed, listedNames);
            app.LostSaddles = 0;
            app.Followed = zeros(0, 2);
            after = app.pointCount();
            app.checkOrbits(false);
            app.TimeLater = false;
            res = app.rerunItems(true);
            if res.Stale
                return
            end
            app.redrawItems();
            app.setStatus(app.Status + app.rerunText(res) + app.countText(before, after));
            app.redrawManifolds(lost);
        end

        function n = pointCount(app)
            % The number of rows of the Points list, or [] when no search of
            % the values of now stands behind it.
            n = [];
            if app.EquilibriaOn && app.autoApplicable() && ~app.Model.IsDelay ...
                    && app.missingText() == "" && ~contains(app.Status, "Equilibrium search failed")
                n = numel(app.AutoEquilibria) + numel(app.AutoSingular);
            end
        end

        function text = countText(app, before, after)
            % What the status says when an edit changed the number of points.
            text = "";
            if isempty(before) || isempty(after) || before == after
                return
            end
            what = "Equilibria";
            if app.Model.IsMap
                what = "Fixed points";
            end
            text = sprintf(" %s in the window: %d before, %d now.", what, before, after);
        end

        function out = rerunItems(app, withPoints, budget, len, from, restart)
            % OUT = rerunItems(APP, WITHPOINTS, BUDGET, LEN) computes every
            % trajectory again from its own start, with the parameters of
            % now, in its own direction and over its own time span, or over
            % the time LEN when it is given. With WITHPOINTS the equilibria
            % are solved again from their old points; one that does not
            % converge is removed. A run polls, so callbacks of the window
            % can run inside it: after each solve the call gives up, with
            % OUT.Stale true and nothing written, when the window, the model
            % or the items were changed meanwhile. A job that started (Start
            % of the Run panel, say) ends it too. The caller draws the
            % items. With BUDGET (seconds, default Inf) it stops after the
            % first item that ends past it, and OUT.Left counts the items
            % not computed. FROM, when the model was edited and lists its
            % variables in another order, is the old place of each variable.
            % With RESTART the runs of the opening picture start from the
            % start values of now.
            if nargin < 6
                restart = false;
            end
            if nargin < 5
                from = [];
            end
            if nargin < 3
                budget = Inf;
            end
            if nargin < 4
                len = [];
            end
            t0 = tic;
            app.Generation = app.Generation + 1;
            mine = app.Generation;
            m = app.Model;
            out = struct("Stale", false, "Redrawn", 0, "Stopped", 0, "Solved", 0, ...
                "Lost", 0, "Failed", 0, "Error", "", "Removed", 0, "Left", 0, "Capped", 0);
            at = find(cellfun(@(c) isa(c, "phasecont.Trajectory") ...
                || (withPoints && isa(c, "phasecont.Point")), app.Items));
            k = 1;
            while k <= numel(at)
                if k > 1 && toc(t0) > budget
                    out.Left = numel(at) - k + 1;
                    return
                end
                old = app.Items{at(k)};
                new = [];
                failure = "";
                try
                    if restart && holds(app.OpeningRuns, old)
                        new = app.recompute(old, len, app.Slice);
                    elseif isempty(from)
                        new = app.recompute(old, len);
                    elseif isa(old, "phasecont.Point")
                        new = app.recompute(old, len, old.U(from));
                    else
                        new = app.recompute(old, len, old.X0(from));
                    end
                catch err
                    failure = string(err.message);
                end
                if isvalid(app) && ~isempty(app.RerunHook)
                    app.RerunHook();
                end
                if ~isvalid(app) || app.Generation ~= mine || ~isvalid(m) || app.Model ~= m
                    out.Stale = true;
                    return
                end
                if ~isempty(app.Studio) && isvalid(app.Studio) && app.Studio.Busy
                    % What is left belongs to the old parameters. A change of
                    % T leaves those runs as they are.
                    if withPoints
                        app.Items(at(k:end)) = [];
                        out.Removed = numel(at) - k + 1;
                    end
                    return
                end
                isRun = isa(old, "phasecont.Trajectory");
                if failure == "" && ~isempty(new)
                    app.Items{at(k)} = new;
                    if isRun
                        app.replaceInitial(old, new);
                        out.Redrawn = out.Redrawn + 1;
                        out.Stopped = out.Stopped + (new.Stop ~= "End");
                        out.Capped = out.Capped + (new.Stop == "MaxSteps");
                    else
                        out.Solved = out.Solved + 1;
                    end
                    k = k + 1;
                else
                    app.Items(at(k)) = [];
                    at(k+1:end) = at(k+1:end) - 1;
                    at(k) = [];
                    if isRun
                        out.Failed = out.Failed + 1;
                        out.Error = failure;
                    else
                        out.Lost = out.Lost + 1;
                    end
                end
            end
        end

        function fitWindow(app)
            % fitWindow(APP) sets the window, and the z range in the 3D view,
            % to the runs and equilibria on screen, and the data and curve of
            % the Fit tab, with a margin of 5% (the button Fit). A run that has
            % not settled counts only until it leaves a box ten times as wide
            % as the one of fitBox, and an equilibrium inside the margin of the
            % rest or on a line of equilibria does not widen the window, so a
            % second press keeps it.
            if app.View == "delay"
                app.setStatus(app.DelayViewText);
                return
            end
            [w, zw] = app.fittedWindow();
            if isempty(w)
                if any(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items))
                    app.setStatus("No part of a run can be drawn. Press Clear, then start a run.");
                else
                    app.setStatus("Nothing to fit yet. Click in the plot or press Run first.");
                end
                return
            end
            app.setStatus("The window is fitted to the runs and equilibria.");
            % A wider window can show equilibria that the old one did not
            % have: the fit is made again until the window stays.
            for k = 1:3
                if sameRanges(w, app.Window) && sameRanges(zw, app.ZWindow)
                    break
                end
                app.ZWindow = zw;
                app.setWindow(w);
                if ~isvalid(app)
                    return
                end
                [w, zw] = app.fittedWindow();
                if isempty(w)
                    break
                end
            end
            app.Marks = bitand(app.Marks, bitcmp(app.YGivenBit));
        end

        function g = stripGrid(app)
            % The column of slider rows above the plot tabs. A panel that
            % adds a row calls fitStrip after it.
            g = app.Ui.SliderHost;
        end

        function fitStrip(app)
            % Give the slider rows and the start strip the height of their
            % rows, which are numbers.
            app.Studio.setSliderHeight(gridHeight(app.Ui.SliderHost));
            app.Studio.setStripHeight(gridHeight(app.Ui.Strip));
        end

        function fitButtons(app)
            % The buttons above the plot keep their set widths while the row
            % holds them; in a narrower plot each is as wide as its text, and
            % in a plot narrower than that they take two rows.
            if ~isfield(app.Ui, "ButtonRow") || ~isvalid(app.Ui.ButtonRow)
                return
            end
            ui = app.Ui;
            row = ui.ButtonRow;
            buttons = [ui.NullBtn ui.ArrowBtn ui.BackBtn ui.FillBtn ui.ClearBtn ...
                ui.ResetBtn ui.Fit ui.MoreBtn ui.PopBtn];
            count = numel(buttons);
            width = app.Studio.plotWidth();
            lines = 1 + (width < app.TwoRowWidth);
            each = ceil(count / lines);
            if lines > 1
                row.RowHeight = {app.ButtonHeight, app.ButtonHeight};
            end
            for k = 1:count
                place(buttons(k), ceil(k / each), 1 + mod(k - 1, each));
            end
            if lines > 1 || sum(app.ButtonWidths) + count * 4 > width
                row.ColumnSpacing = 2;
                row.ColumnWidth = [repmat({"fit"}, 1, each), {"1x"}];
            else
                row.ColumnSpacing = 4;
                row.ColumnWidth = [num2cell(app.ButtonWidths), {"1x"}];
            end
            if lines == 1
                row.RowHeight = {"1x"};
            end
            row.RowSpacing = 2;
            height = lines * app.ButtonHeight + 2 * (lines - 1);
            ui.Bar.RowHeight = {app.HeadingHeight, height};
            root = ui.Bar.Parent;
            root.RowHeight{1} = app.HeadingHeight + 2 + height;
        end

        function fitHeading(app)
            % The line above the buttons: the equations when they fit on it,
            % else the name of the model.
            if app.modelGone()
                return
            end
            if ~isfield(app.Ui, "Heading") || ~isvalid(app.Ui.Heading)
                return
            end
            [~, stem, ext] = fileparts(app.Model.File);
            text = "Model: " + stem + ext;
            eq = equationsOf(app.Model);
            if eq ~= "" && strlength(eq) * app.CharPixels <= app.Studio.plotWidth()
                text = eq;
            end
            app.Ui.Heading.Text = char(text);
            app.Ui.Heading.Tooltip = char(eq);
        end

        function fitPlot(app)
            % Place what depends on the size of the axes again.
            if app.modelGone()
                return
            end
            app.placeLabels();
            app.redrawOrbits();
            app.fitStart();
        end

        function P = toDisplay(app, M)
            % toDisplayRaw with the variables drawn as angles taken modulo
            % 2 pi.
            P = app.toDisplayRaw(M);
            if isempty(app.AngleNames) || isempty(P)
                return
            end
            codes = app.angleOf(app.plottedIndices());
            for k = find(codes(1:min(numel(codes), size(P, 2))))
                P(:, k) = angleValues(P(:, k), codes(k));
            end
        end

        function P = toDisplayRaw(app, M)
            % P = toDisplayRaw(app, M) maps the rows of M, the values of the
            % plotted variables in model coordinates (one column per plotted
            % variable), to the Cartesian coordinates of the axes. In a
            % Euclidean plane it returns M, and on the phase line (M in x
            % only) the points of the zero line. The Ensemble and Fit panels
            % use it to draw their marks.
            if app.View == "line" && ~isempty(M)
                P = [M(:, 1), zeros(size(M, 1), 1)];
            elseif app.Coordinates == "euclidean" || isempty(M)
                P = M;
            else
                P = phasecont.internal.coordMap.forward(app.Coordinates, app.Convention, M);
            end
        end

        function g = controlGrid(app)
            % The grid of the control column (for tests of the layout).
            g = app.Ui.Left;
        end

        function fitRows(app)
            % Size the note and status rows of the control column to their
            % text, so the column needs no scroll bar when the text is short.
            % Studio calls this when the width of the column changes.
            if app.modelGone()
                return
            end
            if ~isfield(app.Ui, "Left") || ~isvalid(app.Ui.Left)
                return
            end
            chars = max(12, floor(app.Studio.controlWidth() / 7.5));
            noteH = textHeight(strjoin(app.Notes, newline), chars, 0);
            statusH = textHeight(app.Status, chars, 34);
            app.Ui.TextGrid.RowHeight = {noteH, statusH};
            % The text area takes what it needs, but never so much that the
            % controls lose their rows: it gets the height the plane panel
            % leaves less the controls (at least MinTextHeight) and scrolls
            % itself when its text is longer. The Points list stands beside
            % this column, not under it, so its height is not taken off.
            want = noteH + statusH + app.Ui.TextGrid.RowSpacing;
            room = app.Studio.Figure.Position(4) - 158 - app.controlsNeed() - app.Ui.ColumnGrid.RowSpacing;
            app.Ui.ColumnGrid.RowHeight = {"1x", min(want, max(app.MinTextHeight, room))};
        end
    end

    methods (Hidden)

        function zoomAt(app, count, point)
            % Zoom by COUNT notches of the wheel (below 0 zooms in) about
            % the point [x y] of the axes. The limits move at once; the
            % window follows when the wheel rests.
            if ~isempty(app.Pan)
                % A drag of the window is under way.
                return
            end
            ax = app.Axes;
            f = app.WheelStep ^ count;
            xl = point(1) + (ax.XLim - point(1)) * f;
            yl = point(2) + (ax.YLim - point(2)) * f;
            if app.View == "line"
                yl = ax.YLim;
            end
            if ~all(isfinite([xl yl])) || xl(1) >= xl(2) || yl(1) >= yl(2)
                return
            end
            ax.XLim = xl;
            ax.YLim = yl;
            if isempty(app.WheelTimer) || ~isvalid(app.WheelTimer)
                app.WheelTimer = timer(ExecutionMode = "singleShot", ...
                    StartDelay = app.LimitDelay, TimerFcn = @(~, ~) app.takeWheel());
            else
                stop(app.WheelTimer);
            end
            start(app.WheelTimer);
        end

        function wheelAt(app, count, pixel)
            % COUNT notches of the wheel with the pointer at PIXEL of the
            % figure: zoom what is under it, the plane or the diagram.
            if app.wheelZooms() && app.overAxes(app.Axes, pixel)
                if ~app.jobBusy()
                    cp = app.Axes.CurrentPoint;
                    app.zoomAt(count, cp(1, 1:2));
                end
                return
            end
            if app.turnShows() && app.overAxes(app.Axes, pixel)
                if ~app.jobBusy()
                    app.zoomBox(count);
                end
                return
            end
            app.zoomDiagram(count, pixel);
        end

        function turnTo(app, pixel)
            % Turn the 3D view with the pointer, now at PIXEL of the figure:
            % to the right for the view to go round to the left, up to see it
            % from below, as MATLAB's own rotation does.
            if isempty(app.Turn) || app.ZIndex == 0
                return
            end
            d = pixel - app.Turn.Pixel;
            if ~app.Turn.Turned && norm(d) <= app.ClickPixels
                return
            end
            app.Turn.Turned = true;
            v = app.Turn.View - app.DegreesPerPixel * d;
            app.Axes.View = [v(1), min(90, max(-90, v(2)))];
        end

        function panTo(app, pixel)
            % Move the limits with the pointer, now at PIXEL of the figure.
            if isempty(app.Pan)
                return
            end
            shift = (pixel - app.Pan.Pixel) .* app.Pan.Scale;
            w = app.Pan.Window;
            app.Pan.Axes.XLim = w(1:2) - shift(1);
            app.Pan.Axes.YLim = w(3:4) - shift(2);
        end

        function panAxes(app, ax)
            % panAxes(APP, AX) moves the limits of AX, the axes of the diagram
            % of Studio, with the pointer until the release, as the right
            % button does in the plane. panAxes(APP, []) ends a move whose
            % release has not come.
            app.endPan();
            if ~isempty(ax)
                app.startPan(ax);
            end
        end

        function tiny = roundingOf(app, name)
            % The rounding level of the variable NAME (roundingLevel), and
            % for a name that is no variable, as "norm", the largest one.
            tiny = app.roundingLevel();
            k = find(app.Model.Variables == name, 1);
            if isempty(k)
                tiny = max(tiny);
            else
                tiny = tiny(k);
            end
        end

        function restartPan(app, ax)
            % A move of AX that is under way goes on from the limits that AX
            % has now and from the pointer of now.
            if ~isempty(app.Pan) && isequal(app.Pan.Axes, ax)
                app.panAxes(ax);
            end
        end

        function moved = moveKeepingRuns(app, name, value, u, orbit)
            % moveTo for a click on the diagram of Studio, which keeps the
            % runs and points of the plane: computeAgain then computes them
            % with the new values, as after a slider step. MOVED is true when
            % a parameter changed.
            items = app.Items;
            was = app.Params;
            generation = app.Generation;
            % What moveTo forgets of the runs that stay.
            last = app.LastRuns;
            manifolds = app.ManifoldRuns;
            saddles = app.Saddles;
            listed = app.AutoEquilibria;
            listedNames = app.pointNames(numel(listed));
            % moveTo finds no run to remove, and so says nothing of one.
            app.Items = items(~cellfun(@(c) isa(c, "phasecont.Trajectory") ...
                || isa(c, "phasecont.Point"), items));
            try
                app.moveTo(name, value, u, orbit);
            catch err
                app.Items = items;
                app.ManifoldRuns = manifolds;
                app.Saddles = saddles;
                rethrow(err);
            end
            app.LastRuns = last;
            app.Saddles = saddles;
            moved = ~isequal(was, app.Params);
            if moved
                % The manifolds belong to the values they were made with:
                % computeAgain draws them again at the saddle of the new ones.
                app.Items = items(~cellfun(@(c) holds(manifolds, c), items));
                app.LostSaddles = app.LostSaddles + app.followSaddles(listed, listedNames);
            else
                % Nothing to compute: runs that are being computed, with
                % these values, go on (rerunItems).
                app.Items = items;
                app.ManifoldRuns = manifolds;
                app.Generation = generation;
            end
            app.redrawItems();
        end

        function [values, stable, words] = lineEquilibria(app, range)
            % The values of the marked equilibria (fixed points) of a
            % one-variable model, which of them are stable and the word for
            % each, for the Time tab. A point that is not hyperbolic has the
            % word of the Points list, since it can attract. None when they
            % are not isolated points. RANGE is what the time plot shows:
            % where it reaches past the window of the plane it is searched
            % too, unless a knob is moved or "Find equilibria" is off.
            values = zeros(1, 0);
            stable = false(1, 0);
            words = strings(1, 0);
            if ~any(app.View == ["line" "cobweb"]) || ~app.Model.Autonomous ...
                    || app.notIsolated()
                return
            end
            clicked = app.Items(cellfun(@(c) isa(c, "phasecont.Point"), app.Items));
            more = {};
            if nargin > 1 && app.EquilibriaOn && ~app.knobHeld() ...
                    && (range(1) < app.Window(1) || range(2) > app.Window(2))
                try
                    more = num2cell(app.searchBox([range 0 1], [0 0]));
                catch
                    % A range the model cannot be evaluated on: the marked
                    % ones stay.
                end
            end
            for c = [num2cell(app.AutoEquilibria), clicked, more(:).']
                pt = c{1};
                yes = app.stableOf(pt);
                if isempty(yes) || any(abs(values - pt.U(1)) <= 1e4 * app.roundingLevel())
                    continue
                end
                values(end+1) = pt.U(1); %#ok<AGROW>
                stable(end+1) = yes; %#ok<AGROW>
                word = "stable";
                if ~yes
                    word = "unstable";
                    found = classifyOrEmpty(pt);
                    if ~isempty(found) && ~found.Hyperbolic
                        word = app.autoLabelOf(pt);
                    end
                end
                words(end+1) = word; %#ok<AGROW>
            end
        end

        function state = popVisibility(app)
            % Whether a copy of a plot is shown: as the window is, but not
            % when the copy is made only to save it.
            state = app.Figure.Visible;
            if app.Exporting
                state = "off";
            end
        end

        function onSavePicture(app, list)
            % The list shows "Save picture" again, so the same picture can
            % be saved twice.
            what = list.Value;
            list.Value = 0;
            if what == 1
                app.savePicture("plot");
            elseif what == 2
                app.savePicture("diagram");
            end
        end

        function savePicture(app, what)
            % The list "Save picture": WHAT "plot" (the plane or the time
            % plot, whichever is shown) or "diagram". Asks for a file and
            % writes a png, pdf or jpg picture there.
            name = "phase plane";
            file = "phaseplane.png";
            if what == "diagram"
                name = "diagram";
                file = "diagram.png";
                if isempty(app.diagramBranches())
                    app.setStatus("The diagram has no branches yet: run a continuation " ...
                        + "in the Run tab first, then save it.");
                    return
                end
            elseif app.Ui.Tabs.SelectedTab == app.Ui.TimeTab
                name = "time plot";
                file = "timeplot.png";
            end
            [f, d] = app.Studio.PutFile({'*.png', 'PNG picture (*.png)'; ...
                '*.pdf', 'PDF (*.pdf)'; '*.jpg', 'JPEG picture (*.jpg)'}, ...
                'Save picture', char(file));
            if logical(app.Figure.Visible)
                figure(app.Figure);
            end
            if isequal(f, 0) || ~isvalid(app)
                return
            end
            file = string(fullfile(d, f));
            [~, ~, ending] = fileparts(file);
            if ~any(lower(ending) == [".png" ".pdf" ".jpg" ".jpeg"])
                error("phasecont:app:badValue", ...
                    "Give the picture a name that ends in .png, .pdf or .jpg.");
            end
            if what == "diagram"
                from = findobj(app.Studio.Panels.Diagram, "-isa", "matlab.ui.control.UIAxes");
                from = from(1);
            else
                app.Exporting = true;
                shown = onCleanup(@() app.endExport());
                if name == "time plot"
                    from = app.Times.popOut();
                else
                    from = app.popOut();
                end
                closing = onCleanup(@() delete(from));
            end
            if lower(ending) == ".pdf"
                exportgraphics(from, file, ContentType = "vector");
            else
                exportgraphics(from, file, Resolution = 150);
            end
            app.setStatus("Saved the picture of the " + name + " to " + file + ".");
        end

        function runs = ownRuns(app)
            % The trajectories of the plane that are no manifold, in the
            % order they were made.
            own = @(c) isa(c, "phasecont.Trajectory") && ~holds(app.ManifoldRuns, c);
            runs = app.Items(cellfun(own, app.Items));
        end

        function codes = angleOf(app, idx)
            % For each variable of IDX how it is drawn now: 0 as it is, 1
            % from 0 to 2 pi, 2 from -pi to pi. Angles are drawn in the 2D
            % euclidean plane and on the phase line.
            codes = zeros(1, numel(idx), "uint8");
            if isempty(app.AngleNames) || app.Coordinates ~= "euclidean" || app.ZIndex > 0 ...
                    || ~any(app.View == ["ode" "map" "line"])
                return
            end
            [known, at] = ismember(app.Model.Variables(idx), app.AngleNames);
            codes(known) = app.AngleCodes(at(known));
        end

        function [P, rows] = angleCurve(app, M)
            % The curve through the rows of M, one column per plotted
            % variable, as it is drawn with its angles: where it leaves at
            % one side it goes on to that edge, breaks, and comes back in at
            % the other. ROWS names the row of M behind each row of P.
            P = M;
            rows = (1:size(M, 1)).';
            codes = app.angleOf(app.plottedIndices());
            for k = find(codes(1:size(M, 2)))
                [P, rows] = turnColumn(P, rows, k, codes(k));
            end
        end

        function takeAngle(app, axis, code)
            % The list "Angle" of the x (AXIS 1) or y axis: CODE 0 draws the
            % variable as it is, 1 from 0 to 2 pi and 2 from -pi to pi.
            app.requireStudioIdle();
            idx = [app.XIndex app.YIndex];
            name = app.Model.Variables(idx(axis));
            if code > 0 && ~app.turnsBack(idx(axis))
                app.refreshControls();
                app.setStatus(name + " was not wrapped: the right-hand side changes when " ...
                    + name + " grows by 2 pi, so the wrapped picture would be wrong.");
                return
            end
            at = find(app.AngleNames == name, 1);
            app.releaseHeld();
            if code > 0
                if isempty(at)
                    at = numel(app.AngleNames) + 1;
                    app.AngleWindows(at, :) = app.Window;
                    app.AngleNames(at) = name;
                end
                app.AngleCodes(at) = code;
                app.Window = app.turnWindow(app.Window);
                words = ["0 to 2 pi" "-pi to pi"];
                msg = name + " is drawn as an angle from " + words(code) ...
                    + ": runs that leave at one side come back in at the other.";
            else
                if ~isempty(at)
                    app.giveRangeBack(at, axis);
                    app.dropAngle(at);
                end
                msg = name + " is drawn as it is.";
            end
            app.refreshControls();
            app.redraw();
            app.setStatus(msg + app.tellPanels("view"));
            app.updateEquilibria(false);
        end

        function tf = knobHeld(app)
            % True while a slider is being moved: what need not follow each
            % step waits until it is let go.
            tf = app.Held || (~isempty(app.Sliders) && isvalid(app.Sliders) ...
                && app.Sliders.knobHeld());
        end

        function s = sliderRows(app)
            % What each slider row moves and over which range, as
            % SliderStrip.rows; no row without sliders.
            s = struct("Codes", strings(1, 0), "Ranges", zeros(0, 2));
            if ~isempty(app.Sliders) && isvalid(app.Sliders)
                s = app.Sliders.rows();
            end
        end

        function text = computeAgain(app)
            % The runs and points of the plane, computed with the values of
            % now; TEXT says it, and is "" when something else changed the
            % plane meanwhile.
            text = "";
            res = app.rerunItems(true);
            if res.Stale
                return
            end
            app.redrawItems();
            app.checkOrbits(false);
            lost = app.LostSaddles;
            app.LostSaddles = 0;
            text = app.rerunText(res);
            text = text + app.redrawManifolds(lost);
        end

        function color = runColor(app, tr)
            % The color of the run TR in the plane, or [] when it is not
            % drawn there.
            color = [];
            for h = reshape(findobj(app.Axes, "-regexp", "Tag", "^pc-(trajectory|manifold|cobweb)$"), 1, [])
                run = getappdata(h, "pcRun");
                if ~isempty(run) && run == tr
                    color = h.Color;
                    return
                end
            end
        end

        function takeSessionRange(app, f)
            % The y range of the phase line in the session file F was one
            % the app computed: it computes it again after a zoom.
            if isfield(f, "yComputed") && isequal(f.yComputed, true)
                app.Marks = bitand(app.Marks, bitcmp(app.YGivenBit));
            end
        end

        function noteLineRange(app)
            % After a window that came from a session or from Reset: its y
            % range is one the user gave unless it is that of its x range.
            app.Marks = bitand(app.Marks, bitcmp(app.YGivenBit));
            if app.View == "line"
                yr = app.lineRange(app.Window(1:2));
                if any(abs(app.Window(3:4) - yr) > 1e-9 * diff(yr))
                    app.Marks = bitor(app.Marks, app.YGivenBit);
                end
            end
        end

        function lines = popTitle(app)
            % The title of a pop-out: the model and its parameter values, so
            % that two copies can be told apart.
            lines = equationsOf(app.Model);
            if strlength(lines) > 78
                % One equation to a line, each cut at the width of the plot.
                lines = split(lines, ",   ");
                long = strlength(lines) > 78;
                lines(long) = extractBefore(lines(long), 76) + "...";
            end
            if isequal(lines, "") || numel(lines) > 8
                [~, stem, ext] = fileparts(app.Model.File);
                lines = "Model: " + stem + ext;
            end
            text = "";
            for k = 1:numel(app.Params)
                item = app.Model.Parameters(k) + " = " + sprintf("%g", app.Params(k));
                if text == ""
                    text = item;
                elseif strlength(text) + strlength(item) > 78
                    lines(end+1, 1) = text; %#ok<AGROW>
                    text = item;
                else
                    text = text + ",  " + item;
                end
            end
            if text ~= ""
                lines(end+1, 1) = text;
            end
        end

        function [pos, side, stand] = labelSpot(app, anchor, word)
            % Where the type label WORD of the point ANCHOR (1-by-2 or
            % 1-by-3, in the coordinates of the axes) is put: LabelOffset
            % pixels right of and above it in a 2D view, so that the label is
            % clear of the selection ring and of a start dot at the same
            % point; in a 3D view a fraction of the z range up. The axes clip
            % their text, so near the right edge the label is left of the
            % point and near the top edge under it. SIDE and STAND are the
            % alignments.
            ax = app.Axes;
            side = "left";
            stand = "bottom";
            if numel(anchor) == 3
                pos = anchor + [0 0 app.LabelOffset3D * diff(ax.ZLim)];
                return
            end
            ip = ax.InnerPosition;
            if any(ip(3:4) < 50)
                ip(3:4) = [400 400];
            end
            shift = app.LabelOffset * [diff(ax.XLim) diff(ax.YLim)] ./ ip(3:4);
            % The pixels from the point to the right edge and to the top. The
            % box of the word has a margin of 5 pixels.
            room = ([ax.XLim(2) ax.YLim(2)] - anchor) ./ [diff(ax.XLim) diff(ax.YLim)] .* ip(3:4);
            if room(1) < app.LabelOffset + app.CharPixels * strlength(word) + 4 + 5
                side = "right";
                shift(1) = -shift(1);
            end
            if room(2) < app.LabelOffset + app.LabelPixels
                stand = "top";
                shift(2) = -shift(2);
            end
            pos = anchor + shift;
        end

        function placeLabels(app)
            % Put the type labels at their offset again, for the size that
            % the axes have now (the offset is in pixels).
            ax = app.Axes;
            if isempty(ax) || ~isvalid(ax)
                return
            end
            for h = findobj(ax, "Tag", "pc-auto-label").'
                if numel(h.UserData) >= 2
                    [h.Position, h.HorizontalAlignment, h.VerticalAlignment] = app.labelSpot(h.UserData, h.String);
                end
            end
            for h = findobj(ax, "Tag", "pc-point-name").'
                if numel(h.UserData) >= 2
                    [h.Position, h.HorizontalAlignment, h.VerticalAlignment] = app.nameSpot(h.UserData);
                end
            end
            app.hideCrowded();
        end

        function hideCrowded(app)
            % Of the type labels with one word, and of the point names, show
            % only those clear of the ones before: the points of a line of
            % equilibria would stack them, and there a label hides any that
            % would lie on it. The marks all stay. Elsewhere a type label
            % whose word would lie on another word goes to another corner of
            % its point, if one is free, and a name keeps off a label that
            % did and off the label of another point. The boxes are estimates
            % in pixels, since reading Extent draws the figure.
            ax = app.Axes;
            ip = ax.InnerPosition;
            app.LabelSize = ip(3:4);
            if app.ZIndex > 0
                return
            end
            if any(ip(3:4) < 50)
                ip(3:4) = [400 400];
            end
            scale = ip(3:4) ./ [diff(ax.XLim) diff(ax.YLim)];
            % On a line of equilibria the labels of all kinds stand in one
            % crowd: each is checked against every one before it.
            line = app.notIsolated();
            boxes = zeros(0, 4);
            words = strings(0, 1);
            labels = reshape(flip(findobj(ax, "Tag", "pc-auto-label")), 1, []);
            % The points that have a label, in pixels. A label whose word
            % would reach over another point comes last: it is the one to
            % move, since beside that point it reads as its word.
            points = zeros(0, 2);
            if ~line
                for t = labels
                    if numel(t.UserData) == 2
                        points(end+1, :) = (t.UserData - [ax.XLim(1) ax.YLim(1)]) .* scale; %#ok<AGROW>
                    end
                end
                over = false(size(labels));
                for k = 1:numel(labels)
                    t = labels(k);
                    if numel(t.UserData) == 2
                        anchor = (t.UserData - [ax.XLim(1) ax.YLim(1)]) .* scale;
                        natural = wordBox(anchor, app.LabelOffset, ...
                            [2 * (t.HorizontalAlignment == "left") - 1, 2 * (t.VerticalAlignment == "bottom") - 1], ...
                            app.CharPixels * strlength(strtrim(t.String)), app.LabelPixels);
                        over(k) = reachesOver(natural, anchor, points);
                    end
                end
                [~, order] = sort(over);
                labels = labels(order);
            end
            % The words of the type labels shown, and of those that changed
            % their corner.
            types = zeros(0, 4);
            typesAt = zeros(0, 2);
            turned = zeros(0, 4);
            names = reshape(flip(findobj(ax, "Tag", "pc-point-name")), 1, []);
            stack = [labels, names];
            for k = 1:numel(stack)
                t = stack(k);
                type = k <= numel(labels);
                if ~line && k == numel(labels) + 1
                    boxes = zeros(0, 4);
                    words = strings(0, 1);
                end
                at = (t.Position(1:2) - [ax.XLim(1) ax.YLim(1)]) .* scale;
                wide = app.CharPixels * strlength(t.String) + 4;
                left = at(1) - wide * (t.HorizontalAlignment == "right");
                low = at(2) - app.LabelPixels * (t.VerticalAlignment == "top");
                box = [left, left + wide, low, low + app.LabelPixels];
                word = "";
                if type
                    word = string(t.String);
                end
                if line && type
                    % The margin of the text moves its letters away from
                    % the point.
                    box = box + [0, 6, -5 * (t.VerticalAlignment == "top"), ...
                        5 * (t.VerticalAlignment == "bottom")];
                end
                same = words == word | line;
                crowded = any(same & box(1) < boxes(:, 2) & box(2) > boxes(:, 1) ...
                    & box(3) < boxes(:, 4) & box(4) > boxes(:, 3));
                corner = [2 * (t.HorizontalAlignment == "left") - 1, 2 * (t.VerticalAlignment == "bottom") - 1];
                long = app.CharPixels * strlength(strtrim(t.String));
                moved = false;
                if ~line && ~crowded && numel(t.UserData) == 2
                    anchor = (t.UserData - [ax.XLim(1) ax.YLim(1)]) .* scale;
                    if type && overlapsAny(wordBox(anchor, app.LabelOffset, corner, long, app.LabelPixels), types)
                        off = app.LabelOffset;
                        other = freeCorner(anchor, off, [wide app.LabelPixels], long, types, points, ip(3:4));
                        moved = ~isempty(other);
                    elseif ~type && overlapsAny(box, [turned; ...
                            types(any(abs(typesAt - anchor) > 1, 2), :)])
                        % Two points close together put the name of one
                        % on the label of the other.
                        off = 0.6 * app.LabelOffset;
                        other = freeCorner(anchor, off, [wide app.LabelPixels], [], ...
                            [types; boxes], zeros(0, 2), ip(3:4));
                        moved = ~isempty(other);
                    end
                end
                if moved
                    corner = other;
                    low = anchor + corner * off - [wide app.LabelPixels] .* (corner < 0);
                    box = [low(1), low(1) + wide, low(2), low(2) + app.LabelPixels];
                    t.Position(1:2) = t.UserData + corner * off ./ scale;
                    sides = ["right" "left"];
                    stands = ["top" "bottom"];
                    t.HorizontalAlignment = sides(1 + (corner(1) > 0));
                    t.VerticalAlignment = stands(1 + (corner(2) > 0));
                end
                t.Visible = ~crowded;
                if ~crowded
                    boxes(end+1, :) = box; %#ok<AGROW>
                    words(end+1, 1) = word; %#ok<AGROW>
                    if type && ~line && numel(t.UserData) == 2
                        anchor = (t.UserData - [ax.XLim(1) ax.YLim(1)]) .* scale;
                        types(end+1, :) = wordBox(anchor, app.LabelOffset, corner, long, app.LabelPixels); %#ok<AGROW>
                        typesAt(end+1, :) = anchor; %#ok<AGROW>
                        if moved
                            turned(end+1, :) = types(end, :); %#ok<AGROW>
                        end
                    end
                end
            end
        end

        function text = lineText(app)
            % What to say when the equilibria are a line of them, else "".
            text = "";
            if ~app.notIsolated()
                return
            end
            if app.Model.IsMap
                text = "The fixed points are not isolated: many have a multiplier 1," ...
                    + " as points on a line of them do.";
            else
                text = "The equilibria are not isolated: many have a zero eigenvalue," ...
                    + " as points on a line of them do.";
            end
        end

        function yes = notIsolated(app)
            % True when so many of the equilibria have a zero eigenvalue (a
            % multiplier 1 on a map) that they lie on a line of them.
            count = 0;
            for pt = app.AutoEquilibria
                count = count + app.zeroRate(pt);
            end
            yes = count >= app.LineCount;
        end

        function yes = zeroRate(app, pt)
            % True when the equilibrium PT has a zero eigenvalue (a fixed
            % point of a map a multiplier 1). Zero is judged by the other
            % eigenvalues of the point, so that the unit of time of the
            % model does not count.
            ev = pt.Eigenvalues;
            least = 0;
            if app.Model.IsMap
                ev = ev - 1;
                least = 1;
            end
            yes = any(abs(ev) <= 1e-6 * max([least; abs(pt.Eigenvalues(:))]));
        end

        function [pos, side, stand] = nameSpot(app, anchor)
            % Where the name of the point ANCHOR is put: left of and below
            % it, opposite the type label, and on the other side of the point
            % where the left or the lower edge of the axes is too close. Where
            % the type label has gone there too, the name goes past it. In a
            % 3D view a fraction of the z range down.
            ax = app.Axes;
            side = "right";
            stand = "top";
            if numel(anchor) == 3
                off = app.LabelOffset3D * diff(ax.ZLim);
                pos = anchor - [0 0 off];
                if pos(3) < ax.ZLim(1)
                    % A name under the lower face would be clipped: it goes
                    % left of and above the point, clear of the type label.
                    pos(3) = max(anchor(3), ax.ZLim(1)) + 0.4 * off;
                    stand = "bottom";
                end
                return
            end
            ip = ax.InnerPosition;
            if any(ip(3:4) < 50)
                ip(3:4) = [400 400];
            end
            shift = 0.6 * app.LabelOffset * [diff(ax.XLim) diff(ax.YLim)] ./ ip(3:4);
            % 26 pixels hold a name, 18 its height.
            if (anchor(1) - ax.XLim(1)) / diff(ax.XLim) * ip(3) < 26
                side = "left";
            end
            if (anchor(2) - ax.YLim(1)) / diff(ax.YLim) * ip(4) < 18
                stand = "bottom";
            end
            pos = anchor + shift .* [2 * (side == "left") - 1, 2 * (stand == "bottom") - 1];
            % The type label is under its point only near the upper edge (see
            % labelSpot), and only a label on the side of the name is in its
            % way. Most names are settled here, without a search for the
            % label: a line of equilibria has hundreds of each.
            nearTop = (ax.YLim(2) - anchor(2)) / diff(ax.YLim) * ip(4) < app.LabelOffset + app.LabelPixels;
            if (stand == "bottom") == nearTop
                return
            end
            word = "";
            for t = findobj(ax, "Tag", "pc-auto-label").'
                if isequal(t.UserData, anchor)
                    word = string(t.String);
                end
            end
            [~, typeSide] = app.labelSpot(anchor, word);
            % The type label is right of its point for "left".
            if (side == "left") ~= (typeSide == "left")
                return
            end
            if side == "left" && stand == "bottom"
                % In the lower left corner the type label is beside this
                % spot: the name starts over the point, not right of it.
                pos(1) = anchor(1);
            else
                % Past the type label: over it or under it.
                pos(2) = anchor(2) + (2 * (stand == "bottom") - 1) ...
                    * (app.LabelOffset + app.LabelPixels) * diff(ax.YLim) / ip(4);
            end
        end

        function n = controlsNeed(app)
            % Pixel height the rows of the control column need: the row
            % heights, the spacing between rows and the padding.
            g = app.Ui.Left;
            h = [g.RowHeight{:}];
            n = sum(h) + g.RowSpacing * (numel(h) - 1) + g.Padding(2) + g.Padding(4);
        end
    end

    methods (Access = private)

        % ---- callbacks ----

        function gone = modelGone(app)
            % True when the model of the plane was deleted: the callbacks of
            % the window then do nothing, and the status says why.
            gone = ~isempty(app.Model) && ~isvalid(app.Model);
            text = "The model of this window was deleted. Open a model to go on.";
            if gone && app.Status ~= text
                app.setStatus(text);
            elseif gone
                % Another part of the window can have written over it.
                app.mirrorStatus();
            end
        end

        function guard(app, action)
            % Run a callback body. A failure goes to the status line and
            % the controls go back to the state of the app. A window that was
            % closed during the callback leaves nothing to report to.
            if app.modelGone()
                return
            end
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
            if app.modelGone()
                return
            end
            if app.View == "delay"
                return
            end
            % A drag whose release has not come yet ends here.
            app.endPan();
            app.endTurn();
            % Only a plain left press starts a run: a double click sends a
            % second press, and the other buttons move the window.
            how = string(app.Figure.SelectionType);
            if app.ZIndex > 0
                % In the 3D view every button turns; the release decides.
                app.startTurn(how == "normal");
                return
            end
            if how ~= "normal"
                if any(how == ["alt" "extend"])
                    app.startPan();
                end
                return
            end
            cp = app.Axes.CurrentPoint;
            app.guard(@() app.takeClick(cp(1, 1:2)));
        end

        function takeClick(app, xy)
            % A plain left press at XY: on a marked equilibrium it picks it,
            % else it does what clickAt does. A press with no pointer over
            % the plot picks nothing.
            if app.overAxes(app.Axes, app.pointerPixel()) && app.pickNear(xy)
                return
            end
            app.clickAt(xy(1), xy(2));
        end

        function startTurn(app, click)
            % Follow the pointer from a press in the 3D view to the release.
            % With CLICK true a press that stays put starts a run. MATLAB's
            % own rotation is off while the axes hear a press.
            fig = app.Figure;
            app.Turn = struct("Ray", app.Axes.CurrentPoint, "Pixel", app.pointerPixel(), ...
                "View", app.Axes.View, "Click", click, "Turned", false, ...
                "Motion", {fig.WindowButtonMotionFcn}, "Up", {fig.WindowButtonUpFcn});
            fig.WindowButtonMotionFcn = @(~, ~) app.turnTo(app.pointerPixel());
            fig.WindowButtonUpFcn = @(~, ~) app.onRelease();
        end

        function onRelease(app)
            % The release after a press in the 3D view: a click when the
            % pointer stayed within ClickPixels, else the view has turned.
            if ~isvalid(app) || isempty(app.Turn) || isempty(app.Figure) || ~isvalid(app.Figure)
                return
            end
            press = app.Turn;
            app.endTurn();
            if app.ZIndex > 0 && press.Click && ~press.Turned ...
                    && norm(app.pointerPixel() - press.Pixel) <= app.ClickPixels
                app.guard(@() app.clickRay(press.Ray));
            end
        end

        function endTurn(app)
            if isempty(app.Turn)
                return
            end
            app.Figure.WindowButtonMotionFcn = app.Turn.Motion;
            app.Figure.WindowButtonUpFcn = app.Turn.Up;
            turned = app.Turn.Turned;
            app.Turn = [];
            if turned && app.ZIndex > 0
                % The labels stand a number of pixels off their places.
                app.placeLabels();
            end
        end

        function zoomBox(app, count)
            % COUNT notches of the wheel over the 3D view: the x, y and z
            % limits grow or shrink about their middles. The limit watch
            % takes them as the window and the z range.
            f = app.WheelStep ^ count;
            for name = ["XLim" "YLim" "ZLim"]
                now = app.Axes.(name);
                next = mean(now) + (now - mean(now)) * f;
                if all(isfinite(next)) && next(1) < next(2)
                    app.Axes.(name) = next;
                end
            end
        end

        function onWheel(app, ev)
            if app.modelGone()
                return
            end
            app.wheelAt(ev.VerticalScrollCount, app.pointerPixel());
        end

        function zoomDiagram(app, count, pixel)
            % The wheel over the diagram of Studio. The figure callback of the
            % plane stops MATLAB's own zoom there, so zoom about the pointer as
            % in the plane; a double click gives the whole diagram back.
            if isempty(app.Studio) || ~isvalid(app.Studio) ...
                    || ~isfield(app.Studio.Panels, "Diagram")
                return
            end
            for ax = reshape(findobj(app.Studio.Panels.Diagram, "Type", "axes"), 1, [])
                if app.overAxes(ax, pixel)
                    cp = ax.CurrentPoint;
                    f = app.WheelStep ^ count;
                    xl = cp(1, 1) + (ax.XLim - cp(1, 1)) * f;
                    yl = cp(1, 2) + (ax.YLim - cp(1, 2)) * f;
                    if all(isfinite([xl yl])) && xl(1) < xl(2) && yl(1) < yl(2)
                        ax.XLim = xl;
                        ax.YLim = yl;
                    end
                end
            end
        end

        function tf = overAxes(~, ax, pixel)
            % True when PIXEL of the figure is in the box of the axes AX and the
            % view that holds them shows. hittest names the figure here.
            tf = false;
            h = ax.Parent;
            while ~isa(h, "matlab.ui.Figure")
                if isa(h, "matlab.ui.container.Tab") && h.Parent.SelectedTab ~= h
                    return
                end
                h = h.Parent;
            end
            box = getpixelposition(ax, true);
            p = pixel - box(1:2);
            tf = all(p >= 0 & p <= box(3:4));
        end

        function takeWheel(app)
            % The wheel rests: the limits are the window now.
            if isvalid(app) && app.modelGone()
                return
            end
            if isvalid(app) && app.ZIndex == 0
                app.takeAxes();
            end
        end

        function takeAxes(app)
            window = [app.Axes.XLim app.Axes.YLim];
            if isequal(window, app.Window)
                return
            end
            % The phase line computes its y range again for the new x range,
            % unless the user or the model gave one.
            own = app.View == "line" && bitand(app.Marks, app.YGivenBit) == 0 ...
                && isempty(rangeFrom(app.Model.Options, "ylo", "yhi", strings(0, 1)));
            if own
                window(3:4) = app.lineRange(window(1:2));
            end
            app.guard(@() app.takeWindow(window));
            if own && isvalid(app)
                app.Marks = bitand(app.Marks, bitcmp(app.YGivenBit));
            end
        end

        function startPan(app, ax)
            % Move the window with the pointer until the release; or the
            % limits of AX, another axes, which changes no window.
            if nargin < 2
                ax = app.Axes;
            end
            plane = isequal(ax, app.Axes);
            % The plane's window stays as it is while a run goes; the
            % diagram may be moved then, as the wheel zooms it.
            if plane && app.jobBusy()
                return
            end
            ip = ax.InnerPosition;
            if any(ip(3:4) < 50)
                ip(3:4) = [400 400];
            end
            window = [ax.XLim ax.YLim];
            scale = [window(2) - window(1), window(4) - window(3)] ./ ip(3:4);
            if plane && app.AspectSet
                % Equal scales on both axes.
                scale(:) = max(scale);
            end
            if plane && app.View == "line"
                % The phase line sets its own y range.
                scale(2) = 0;
            end
            fig = app.Figure;
            app.Pan = struct("Axes", ax, "Pixel", app.pointerPixel(), "Window", window, ...
                "Scale", scale, "Motion", {fig.WindowButtonMotionFcn}, ...
                "Up", {fig.WindowButtonUpFcn});
            fig.WindowButtonMotionFcn = @(~, ~) app.panTo(app.pointerPixel());
            fig.WindowButtonUpFcn = @(~, ~) app.endPan();
        end

        function endPan(app)
            if ~isvalid(app) || isempty(app.Pan)
                return
            end
            app.Figure.WindowButtonMotionFcn = app.Pan.Motion;
            app.Figure.WindowButtonUpFcn = app.Pan.Up;
            plane = isequal(app.Pan.Axes, app.Axes);
            app.Pan = [];
            if plane
                app.takeAxes();
            end
        end

        function dropMouse(app)
            % Free the mouse of the window, which may stay after the plane.
            if ~isempty(app.WheelTimer) && isvalid(app.WheelTimer)
                stop(app.WheelTimer);
                delete(app.WheelTimer);
            end
            app.WheelTimer = [];
            if isempty(app.Studio) || ~isvalid(app.Studio) ...
                    || isempty(app.Figure) || ~isvalid(app.Figure)
                return
            end
            app.Figure.WindowScrollWheelFcn = '';
            if ~isempty(app.Pan) || ~isempty(app.Turn)
                app.Figure.WindowButtonMotionFcn = '';
                app.Figure.WindowButtonUpFcn = '';
                app.Pan = [];
                app.Turn = [];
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

        function text = convText(~, conv)
            if conv == "iso"
                text = "ISO 80000-2";
            else
                text = "math";
            end
        end

        function conv = convFromUi(app)
            conv = "math";
            if string(app.Ui.ConvDrop.Value) == "ISO 80000-2"
                conv = "iso";
            end
        end

        function onCoordinates(app)
            sys = string(app.Ui.CoordDrop.Value);
            conv = "";
            if sys == "spherical"
                conv = app.convFromUi();
            end
            app.guard(@() app.takeCoordinates(sys, conv));
        end

        function onConvention(app)
            conv = app.convFromUi();
            app.guard(@() app.takeCoordinates(app.Coordinates, conv));
        end

        function onGrid(app)
            app.guard(@() app.setGrid(string(app.Ui.GridDrop.Value)));
        end

        function onZAxis(app)
            app.guard(@() app.userZAxis(string(app.Ui.ZDrop.Value)));
        end

        function onZWindowChanged(app)
            ui = app.Ui;
            values = [ui.ZLo.Value ui.ZHi.Value];
            app.guard(@() app.takeRange(@app.takeZWindow, values, ["z from" "z to"]));
        end

        % What a control did goes to the status line. The methods that
        % scripts call stay silent.

        function takeWindow(app, window)
            % Set before the view, so that a failed search is added to it.
            app.setStatus(sprintf("Window: x %.4g to %.4g, y %.4g to %.4g.", window));
            app.setWindow(window);
        end

        function takeZWindow(app, range)
            app.setStatus(sprintf("Window: z %.4g to %.4g.", range));
            app.setZWindow(range);
        end

        function takeArrows(app, on)
            app.showField(on);
            words = "Arrows off.";
            if on
                words = "Arrows on.";
            end
            app.setStatus(words);
        end

        function takeNullclines(app, on)
            app.showNullclines(on);
            if ~on
                app.setStatus("Nullclines off.");
                return
            end
            % In another coordinate system showNullclines has said it.
            if app.Coordinates ~= "euclidean"
                return
            end
            app.setStatus("Nullclines on: " + app.nullclineWords());
        end

        function text = nullclineWords(app)
            % The names and colors of the curves that are drawn.
            vars = app.Model.Variables([app.XIndex app.YIndex]);
            names = vars + "' = 0";
            if app.Model.IsMap
                names = vars + "(n+1) = " + vars;
            end
            names = names(:).' + " (" + ["orange" "blue"] + ")";
            drawn = app.drawnNullclines();
            if any(drawn)
                text = strjoin(names(drawn), " and ") + ".";
            else
                text = "no curve reaches this window.";
            end
        end

        function drawn = drawnNullclines(app)
            % For the x and the y variable: whether its nullcline has a
            % point on the plot. A right-hand side that is never zero there
            % leaves an empty line.
            drawn = [false false];
            vars = app.Model.Variables([app.XIndex app.YIndex]);
            for h = findobj(app.Axes, "Tag", "pc-nullcline").'
                k = find(vars == string(h.UserData), 1);
                if ~isempty(k) && any(isfinite(h.XData) & isfinite(h.YData))
                    drawn(k) = true;
                end
            end
        end

        function takeDirection(app, direction)
            app.setDirection(direction);
            words = struct("Forward", "forward", "Backward", "backward", ...
                "Both", "forward and backward");
            app.setStatus("Direction: runs go " + words.(direction) + " in time.");
        end

        function takeRange(app, set, values, names)
            % The boxes of a range: each needs a finite number, which the
            % message names. A lower end that does not lie under the upper
            % one yet stays in its box, so that both are applied when they
            % fit: an error would put the boxes back.
            bad = find(~isfinite(values), 1);
            if ~isempty(bad)
                error("phasecont:app:badValue", "%s must be a finite number.", names(bad));
            end
            wrong = find(values(1:2:end) >= values(2:2:end), 1);
            if ~isempty(wrong)
                app.setStatus(names(2 * wrong - 1) + " must be smaller than " + names(2 * wrong) + ".");
                return
            end
            set(values);
        end

        function onAxesChanged(app)
            % A list that takes the variable of the other axis swaps the two.
            x = string(app.Ui.XDrop.Value);
            y = string(app.Ui.YDrop.Value);
            if x == y
                old = app.Model.Variables([app.XIndex app.YIndex]);
                if x ~= old(1)
                    y = old(1);
                else
                    x = old(2);
                end
            end
            app.guard(@() app.setAxes(x, y));
        end

        function onTChanged(app, box)
            % BOX is the T box of the settings or of the start row.
            text = strtrim(string(box.Value));
            app.guard(@() app.takeTText(text));
        end

        function takeTText(app, text)
            % The text of the T box: a number, or empty. A comma is refused,
            % since str2double reads "0,5" as 5.
            if text == ""
                app.editT([]);
                return
            end
            v = str2double(text);
            ok = ~contains(text, ",") && isreal(v) && isfinite(v) && v > 0;
            if app.Model.IsMap && ~(ok && isIterateCount(v, app.MaxIterates))
                error("phasecont:app:badValue", ...
                    "Type a whole number of iterates from 1 to 1000000, for example 100.");
            elseif ~ok
                error("phasecont:app:badValue", ...
                    "Type a positive number for T, for example 50, with a point for decimals.");
            end
            app.editT(v);
        end

        function onMaxSteps(app, box)
            text = strtrim(string(box.Value));
            app.guard(@() app.takeStepsText(text));
        end

        function takeStepsText(app, text)
            % The text of the Max steps box: a positive whole number, or
            % empty for the default.
            if text == ""
                app.editMaxSteps([]);
                return
            end
            v = str2double(text);
            % Past flintmax (2^53) a double is not every whole number, and
            % simulate refuses the largest ones: the runs would be dropped.
            if contains(text, ",") || ~(isreal(v) && v >= 1 && v <= flintmax && v == fix(v))
                app.refreshControls();
                error("phasecont:app:badValue", ...
                    "Max steps must be a whole number from 1 to 2^53, for example %d.", app.DefaultMaxSteps);
            end
            app.editMaxSteps(v);
        end

        function onScaleT(app, factor)
            if app.modelGone()
                return
            end
            T = app.runTime();
            if isempty(T)
                return
            end
            T = T * factor;
            if app.Model.IsMap
                T = min(app.MaxIterates, max(1, floor(T)));
            end
            app.guard(@() app.editT(T));
        end

        function onStartEdited(app, src)
            app.guard(@() app.setStart(src.UserData, src.Value));
        end

        function popShown(app)
            % The button Pop out above the plot: the plot of the tab that is
            % shown, the plane or the variables against time.
            if app.Ui.Tabs.SelectedTab == app.Ui.TimeTab
                app.Studio.adoptFigure(app.Times.popOut());
            else
                app.popOut();
            end
        end

        function onRunInitial(app)
            % With a start value missing, the status line says so and the
            % cursor stands where the first one goes. No dialog is shown
            % for that: it would take the keyboard from the box.
            missing = find(isnan(app.Slice), 1);
            if isempty(missing) || app.modelGone()
                app.guard(@() app.runInitial());
                return
            end
            try
                app.runInitial();
            catch err
                app.refreshControls();
                if err.identifier ~= "phasecont:app:missingInitial"
                    app.report(err);
                    return
                end
                app.setStatus(phasecont.app.RunPanel.plainError(err));
                if logical(app.Figure.Visible)
                    f = app.Ui.StartField(arrayfun(@(h) string(h.UserData) ...
                        == app.Model.Variables(missing), app.Ui.StartField));
                    if isempty(f)
                        focus(app.Ui.SliceTable);
                    else
                        focus(f(1));
                    end
                end
            end
        end

        function idx = parameterIndex(app, name)
            idx = find(app.Model.Parameters == name, 1);
            if isempty(idx)
                error("phasecont:app:unknownParameter", ...
                    "The model has no parameter named ""%s"".", name);
            end
        end

        function replaceInitial(app, old, new)
            % The records of the runs from the start values, of the colors, of
            % the last runs and of the manifolds follow a rerun.
            for j = 1:numel(app.LastRuns)
                if app.LastRuns{j} == old
                    app.LastRuns{j} = new;
                end
            end
            for j = 1:numel(app.ManifoldRuns)
                if app.ManifoldRuns{j} == old
                    app.ManifoldRuns{j} = new;
                end
            end
            for j = 1:numel(app.ColorRuns)
                if app.ColorRuns{j} == old
                    app.ColorRuns{j} = new;
                end
            end
            for j = 1:numel(app.InitialRuns)
                if app.InitialRuns{j} == old
                    app.InitialRuns{j} = new;
                end
            end
            for j = 1:numel(app.OpeningRuns)
                if app.OpeningRuns{j} == old
                    app.OpeningRuns{j} = new;
                end
            end
        end

        function rerunInitial(app)
            % The runs of the last Run from the start values that are still
            % there, from the start values of now, each in its own
            % direction; a new Run when there is none. Like rerunItems it
            % gives up when a callback changed the plane during a solve.
            held = cell(1, 0);
            for j = 1:numel(app.InitialRuns)
                if any(cellfun(@(c) isa(c, "phasecont.Trajectory") && c == app.InitialRuns{j}, app.Items))
                    held{end+1} = app.InitialRuns{j}; %#ok<AGROW>
                end
            end
            app.InitialRuns = held;
            if isempty(held)
                app.runInitial();
                return
            end
            app.Generation = app.Generation + 1;
            mine = app.Generation;
            m = app.Model;
            x0 = app.Slice;
            note = "";
            for k = 1:numel(held)
                old = held{k};
                new = app.recompute(old, app.runTime(), x0);
                if isvalid(app) && ~isempty(app.RerunHook)
                    app.RerunHook();
                end
                if ~isvalid(app) || app.Generation ~= mine || ~isvalid(m) || app.Model ~= m || app.jobBusy()
                    return
                end
                at = cellfun(@(c) isa(c, "phasecont.Trajectory") && c == old, app.Items);
                app.Items{find(at, 1)} = new;
                app.replaceInitial(old, new);
                if new.Stop ~= "End"
                    note = " A run stopped early (" + new.Stop + ")" + app.stopReason(new);
                end
            end
            app.redrawItems();
            app.setStatus(app.Status + note);
        end

        function new = recompute(app, old, len, x0)
            % OLD, a Trajectory or a Point of Items, computed with the
            % parameters of now; [] for a point that is not an equilibrium.
            % A trajectory runs over the time LEN, or over its own when LEN
            % is [], from X0 when it is given, else from its own start.
            new = [];
            m = app.Model;
            if isa(old, "phasecont.Point")
                if old.Label ~= "EP"
                    return
                end
                args = {"Params", app.Params};
                if m.IsMap && old.Iterate > 1
                    args = [args, {"Iterate", old.Iterate}];
                end
                if nargin < 4
                    x0 = old.U;
                end
                new = phasecont.equilibrium(m, x0, args{:});
                return
            end
            if isempty(len)
                len = abs(diff(old.TSpan));
            end
            ws = [warning("off", "phasecont:simulate:stoppedEarly"), ...
                warning("off", "phasecont:simulate:ignoredOption")];
            restore = onCleanup(@() warning(ws));
            if nargin < 4
                x0 = old.X0;
            end
            if m.IsMap
                new = phasecont.simulate(m, x0, old.TSpan(1) + [0 len], Params = app.Params);
            else
                limit = app.stepArgs();
                new = phasecont.simulate(m, x0, old.TSpan(1) + [0 sign(diff(old.TSpan)) * len], limit{:}, ...
                    Params = app.Params, Hmax = app.largestStep(len));
            end
        end

        function text = rerunText(app, res)
            % What rerunItems did, as sentences with " " in front.
            text = "";
            one = "equilibrium";
            many = "equilibria";
            if app.Model.IsMap
                one = "fixed point";
                many = "fixed points";
            end
            if res.Redrawn > 0
                text = text + " Computed " + counted(res.Redrawn, "trajectory", "trajectories") + " again.";
            end
            if res.Stopped > 0
                text = text + sprintf(" %d of them stopped early.", res.Stopped);
            end
            if res.Capped > 0
                text = text + sprintf(" %d reached Max steps = %d.", res.Capped, app.stepLimit());
            end
            if res.Solved > 0
                text = text + " Solved " + counted(res.Solved, one, many) + " again.";
            end
            if res.Lost > 0
                text = text + " Dropped " + counted(res.Lost, one, many) ...
                    + " that Newton's method did not find again.";
            end
            if res.Failed > 0
                text = text + " Dropped " + counted(res.Failed, "trajectory", "trajectories") ...
                    + ": " + res.Error;
            end
            if res.Removed > 0
                text = text + " A job started, so " + counted(res.Removed, "item", "items") ...
                    + " with the old values were removed.";
            end
            if res.Left > 0
                text = text + " " + counted(res.Left, "run", "runs") ...
                    + " still to compute: that happens when you let go.";
            end
        end

        function onNullButton(app, src)
            app.guard(@() app.takeNullclines(logical(src.Value)));
        end

        function onArrowButton(app, src)
            app.guard(@() app.takeArrows(logical(src.Value)));
        end

        function onBackButton(app, src)
            direction = "Forward";
            if src.Value
                direction = "Both";
            end
            app.guard(@() app.takeDirection(direction));
        end

        function onMore(app, src)
            app.guard(@() app.openSettings(logical(src.Value)));
        end

        function openSettings(app, tf)
            app.Studio.setSettingsOpen(tf);
            app.refreshControls();
        end

        function onDirection(app)
            app.guard(@() app.takeDirection(string(app.Ui.DirDrop.Value)));
        end

        function onClickMode(app)
            app.guard(@() app.setClickMode(string(app.Ui.ModeDrop.Value)));
        end

        function onField(app)
            app.guard(@() app.takeArrows(logical(app.Ui.FieldBox.Value)));
        end

        function onNullclines(app)
            app.guard(@() app.takeNullclines(logical(app.Ui.NullBox.Value)));
        end

        function onTheme(app)
            app.guard(@() app.redrawForTheme());
        end

        function onAutoBox(app)
            app.guard(@() app.showEquilibria(logical(app.Ui.AutoBox.Value)));
        end

        function onWindowChanged(app)
            ui = app.Ui;
            values = [ui.XLo.Value ui.XHi.Value ui.YLo.Value ui.YHi.Value];
            app.guard(@() app.takeRange(@app.takeWindow, values, ["x from" "x to" "y from" "y to"]));
        end

        function onParamEdited(app, src, ev)
            row = ev.Indices(1);
            name = string(src.Data.Parameter(row));
            if app.refusedComma(ev, name)
                return
            end
            app.guard(@() app.editParameter(name, ev.NewData));
        end

        function onSliceEdited(app, src, ev)
            row = ev.Indices(1);
            name = string(src.Data.Slice(row));
            if app.refusedComma(ev, name)
                return
            end
            value = ev.NewData;
            if ischar(value) || isstring(value)
                value = str2double(value);
            end
            app.guard(@() app.takeSlice(name, value));
        end

        function tf = refusedComma(app, ev, name)
            % True when the text typed into a table cell holds a comma,
            % which is then said. A column of numbers reads "0,5" as 5
            % itself; guard puts the old value back. EditData holds what
            % was typed.
            typed = ev.NewData;
            if isprop(ev, "EditData") || isfield(ev, "EditData")
                typed = ev.EditData;
            end
            tf = (ischar(typed) || isstring(typed)) && any(contains(string(typed), ","));
            if tf
                app.guard(@() error("phasecont:app:badValue", ...
                    "Type %s with a point for decimals, not a comma.", name));
            end
        end

        function forgetRuns(app)
            % What is noted of runs that are gone.
            app.DragLost = [];
            app.LastRuns = cell(1, 0);
            app.ManifoldRuns = cell(1, 0);
            app.Saddles = zeros(numel(app.Model.Variables), 0);
            app.LostSaddles = 0;
            app.TurnedSaddles = strings(1, 0);
        end

        function list = continuable(app)
            % The runs that Continue goes on: those of the last click, Run or
            % Fill that are still there, else the last run that is no
            % manifold.
            here = @(c) holds(app.Items, c);
            list = app.LastRuns(cellfun(here, app.LastRuns));
            if isempty(list)
                for k = numel(app.Items):-1:1
                    c = app.Items{k};
                    if isa(c, "phasecont.Trajectory") && ~holds(app.ManifoldRuns, c)
                        list = {c};
                        return
                    end
                end
            end
        end

        function name = timeName(app)
            name = "t";
            if app.Model.IsMap
                name = "n";
            end
        end

        function placeContinue(app, beside)
            % Continue stands beside Run, or in the settings column.
            ui = app.Ui;
            if beside && ui.Continue.Parent ~= ui.RunGroup
                ui.Continue.Parent = ui.RunGroup;
                place(ui.Continue, 1, 2);
            elseif ~beside && ui.Continue.Parent ~= ui.KeepRow
                ui.Continue.Parent = ui.KeepRow;
                place(ui.Continue, 1, 2);
            end
            width = 0;
            if beside
                width = app.ContinueWidth;
            end
            ui.RunGroup.ColumnWidth = {app.RunWidth, width};
        end

        function updateRunButtons(app)
            % Continue and Hold are greyed where they cannot work, and say why.
            if ~isfield(app.Ui, "Continue") || ~isvalid(app.Ui.Continue) || app.jobBusy()
                return
            end
            why = app.noContinue();
            app.Ui.Continue.Enable = why == "";
            if why == ""
                what = "T";
                if app.Model.IsMap
                    what = "N";
                end
                why = "Go on from the end of the last run for another " + what + ".";
            end
            app.Ui.Continue.Tooltip = char(why);
            app.Ui.Hold.Enable = app.View ~= "delay";
            if app.View == "delay"
                app.Ui.Hold.Tooltip = 'The plane draws no curves for a delay model.';
            else
                app.Ui.Hold.Tooltip = 'Keep the curves shown now in a faded color, to compare parameter values. Press again to release them.';
            end
        end

        function updateManifoldButton(app)
            if ~isfield(app.Ui, "ManifoldBtn") || ~isvalid(app.Ui.ManifoldBtn) || app.jobBusy()
                return
            end
            why = app.noManifolds(app.SelectedPoint);
            app.Ui.ManifoldBtn.Enable = why == "";
            if why == ""
                why = "Draw the stable and unstable manifolds of the picked saddle over T, " ...
                    + "started 1e-4 of the window size away from it.";
            end
            app.Ui.ManifoldBtn.Tooltip = char(why);
        end

        function note = roleNote(app)
            % A sentence when a variable named as a coordinate (r, rho,
            % theta, phi, z) stands where another one is read. Nothing is
            % swapped.
            note = "";
            if app.Coordinates == "euclidean"
                return
            end
            names = lower(app.Model.Variables(app.plottedIndices()));
            roles = phasecont.internal.coordMap.roles(app.Coordinates, app.Convention);
            roles = extractBefore(roles(:).' + " ", " ");
            angle = 2;
            if app.Coordinates == "spherical"
                angle = 3;
            end
            vars = app.Model.Variables(app.plottedIndices());
            wrong = strings(1, 0);
            for k = 1:numel(names)
                switch names(k)
                    case {"r", "rho"}
                        home = 1;
                    case "theta"
                        home = 2;
                    case "phi"
                        home = angle;
                    case "z"
                        home = 3 * (app.Coordinates == "cylindrical");
                    otherwise
                        home = 0;
                end
                if home == 0 || home == k
                    continue
                end
                if any(roles(k) == ["r" "rho"])
                    read = "the radius";
                elseif roles(k) == "z"
                    read = "the height";
                elseif any(names(k) == ["r" "rho" "z"])
                    read = "the angle";
                else
                    read = "the angle " + roles(k);
                end
                if isempty(wrong)
                    wrong = vars(k) + " is read as " + read;
                else
                    wrong(end+1) = vars(k) + " as " + read; %#ok<AGROW>
                end
            end
            if ~isempty(wrong)
                note = " " + strjoin(wrong, ", ") ...
                    + ": the x, y and z axis lists set the roles, so swap them there if that is not meant.";
            end
        end

        function takeCoordinates(app, system, convention)
            % setCoordinates from the list of the window: the runs that there
            % are then set the window, as the button Fit does.
            was = [app.Coordinates app.Convention];
            app.setCoordinates(system, convention);
            if isequal(was, [app.Coordinates app.Convention]) ...
                    || ~any(cellfun(@(c) isa(c, "phasecont.Trajectory"), app.Items))
                return
            end
            [w, zw] = app.fittedWindow();
            if isempty(w)
                return
            end
            said = replace(app.Status, "The view is reset to the default window.", ...
                "The window is fitted to the runs.");
            app.ZWindow = zw;
            app.setWindow(w);
            if isvalid(app)
                app.setStatus(said);
            end
        end

        function takeSlice(app, name, value)
            % A cell of the slice table.
            if ~(isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value))
                error("phasecont:app:badValue", "Type a finite number for %s.", name);
            end
            pick = app.pickState();
            app.setSlice(name, value);
            app.restorePick(pick);
        end

        % ---- the picked equilibrium ----

        function s = pickState(app)
            % What restorePick needs after a new search: the Points list as
            % it is, the picked row and its name; [] when nothing is picked.
            s = [];
            k = app.SelectedIndex;
            if k >= 1 && k <= numel(app.AutoEquilibria)
                names = app.pointNames(numel(app.AutoEquilibria));
                s = struct("Points", app.AutoEquilibria, "Index", k, "Name", names(k));
            end
        end

        function restorePick(app, s)
            % Pick the point of the new list that is the one S held, after a
            % parameter or a slice value moved. The status says which it was.
            if isempty(s) || (app.Held && app.CobwebSearch && app.View == "cobweb")
                return
            end
            j = app.pointNow(s.Points, s.Index);
            if j > 0
                names = app.pointNames(numel(app.AutoEquilibria));
                if names(j) ~= s.Name
                    j = 0;
                end
            end
            if j == 0
                app.setStatus(app.Status + " " + s.Name + " is no longer picked.");
                return
            end
            app.SelectedIndex = j;
            app.drawSelection();
            app.setStatus(app.Status + " " + s.Name + " stays picked.");
            % The Run tab takes the new point as its seed; during a slider
            % drag that waits until the knob is let go.
            if ~app.Held && ~isempty(app.Studio) && isvalid(app.Studio)
                app.Studio.planePicked();
            end
        end

        function j = pointNow(app, old, k)
            % The place in the list of now of the point K of the list OLD, or
            % 0: where followPoints followed it, else by samePoint.
            at = find(app.Followed(:, 1) == k, 1);
            if isempty(at)
                j = app.samePoint(old, k, app.AutoEquilibria);
            else
                j = app.Followed(at, 2);
            end
        end

        function followPoints(app, from, old, names, pick)
            % After the parameters went from FROM to the values of now in one
            % step: where the rule of restorePick and followSaddles loses the
            % picked point or a saddle with manifolds of the list OLD, with the
            % names NAMES, go from FROM to now in parts. Each part solves from
            % the points of the part before (Newton) and is taken when the
            % point that the solve reaches is also the one that samePoint and
            % the names give and at which det J has the sign it had (it
            % changes along a branch only where the branch meets another one);
            % a part that is not taken is halved. Followed then
            % says where each point went, and it keeps its name. Nothing
            % changes for a point that does not get to the end, as one that
            % merged with another on the way: after 20 refused parts, each of
            % them half the one before (2^-20 is about 1e-6, the rule for
            % equal points), the way is given up. No clock: the same change
            % keeps the same points on a busy machine.
            app.Followed = zeros(0, 2);
            new = app.AutoEquilibria;
            to = app.Params(:);
            from = from(:);
            if isempty(old) || isempty(new) || isequal(from, to)
                return
            end
            want = zeros(1, 0);
            if ~isempty(pick)
                want = pick.Index;
            end
            for i = 1:numel(old)
                if any(all(app.Saddles == old(i).U(:), 1))
                    want(end+1) = i; %#ok<AGROW>
                end
            end
            want = unique(want);
            now = app.pointNames(numel(new));
            % The points of the new list that the rule already gives to a
            % point of the old one.
            taken = zeros(1, numel(old));
            for i = 1:numel(old)
                j = app.samePoint(old, i, new);
                if j > 0 && now(j) == names(i)
                    taken(i) = j;
                end
            end
            want = want(taken(want) == 0);
            % With every new point taken, a lost one has no place to go: it
            % left, or merged with another, and no part is solved.
            if isempty(want) || numel(unique(taken(taken > 0))) == numel(new)
                return
            end
            numbers = str2double(extractAfter(names, 1));
            cur = old;
            track = want;
            num = numbers;
            done = 0;
            part = 1;
            refused = 0;
            while done < 1
                next = min(1, done + part);
                if next == done || refused > 20
                    return
                end
                try
                    [pts, raw] = phasecont.equilibria(app.Model, [cur.U], ...
                        Params = from + next * (to - from));
                catch
                    % The way can leave the domain of the model.
                    return
                end
                numNext = sameNumbers(stateRows(cur), num, stateRows(pts), false);
                at = zeros(size(track));
                for i = 1:numel(track)
                    j = app.samePoint(cur, track(i), pts);
                    % Two points that Newton takes to one have merged:
                    % the part is not taken, so no point passes a merge.
                    if j > 0 && j == raw.Group(track(i)) && numNext(j) == num(track(i)) ...
                            && nnz(raw.Group == j) == 1 ...
                            && app.detSign(pts(j)) * app.detSign(cur(track(i))) > 0
                        at(i) = j;
                    end
                end
                if all(at > 0)
                    cur = pts;
                    num = numNext;
                    track = at;
                    done = next;
                    part = 2 * part;
                else
                    part = part / 2;
                    refused = refused + 1;
                end
            end
            % The last part ends at the values of now: take the same points
            % of the list.
            found = zeros(0, 2);
            for i = 1:numel(want)
                j = app.samePoint(cur, track(i), new);
                u = cur(track(i)).U;
                if j > 0 && all(abs(new(j).U - u) <= 1e-6 * max(1, abs(u)))
                    found(end+1, :) = [want(i), j]; %#ok<AGROW>
                end
            end
            if isempty(found)
                return
            end
            app.Followed = found;
            app.keepNames(found(:, 2), numbers(found(:, 1)));
        end

        function s = detSign(app, pt)
            % The sign of det J at a point of the Points list (of
            % det(J - I) on a map), 0 where an eigenvalue is 0 or unknown.
            % Only real eigenvalues below 0 change the sign of the product.
            ev = pt.Eigenvalues - double(app.Model.IsMap);
            s = 0;
            if all(isfinite(ev) & ev ~= 0)
                s = 1 - 2 * mod(nnz(imag(ev) == 0 & real(ev) < 0), 2);
            end
        end

        function keepNames(app, rows, numbers)
            % Give the rows ROWS of the Points list the NUMBERS of their
            % names; another row that had one of them takes the smallest free
            % number.
            all_ = app.ListedNumbers;
            clash = ismember(all_, numbers);
            clash(rows) = false;
            all_(rows) = numbers;
            for i = find(clash)
                k = 1;
                while any(all_([1:i-1, i+1:end]) == k)
                    k = k + 1;
                end
                all_(i) = k;
            end
            app.ListedNumbers = all_;
            app.NamedStates = app.ListedPoints;
            app.NameNumbers = all_;
            app.NamedAt = app.Params;
        end

        function j = samePoint(app, old, k, new)
            % The place in the list NEW of the point K of the list OLD, or 0.
            % Each of the two points must be the nearest of the other one,
            % with a plotted variable measured in its axis and another one
            % in its size. The lists need not be as long as each other: the
            % callers also ask that the name of the point is the same.
            j = 0;
            if isempty(new)
                return
            end
            A = reshape([old.U], [], numel(old));
            B = reshape([new.U], [], numel(new));
            scale = max(1, max(abs([A B]), [], 2));
            if app.Coordinates == "euclidean"
                w = app.Window;
                scale(app.XIndex) = w(2) - w(1);
                if ~app.oneAxis()
                    scale(app.YIndex) = w(4) - w(3);
                end
                if app.ZIndex > 0
                    scale(app.ZIndex) = diff(app.ZWindow);
                end
            end
            [~, near] = min(vecnorm((B - A(:, k)) ./ scale, 2, 1));
            [~, back] = min(vecnorm((A - B(:, near)) ./ scale, 2, 1));
            if back == k
                j = near;
            end
        end

        function onClear(app)
            if app.modelGone()
                return
            end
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
            app.guard(@() app.openAsked(fullfile(d, f)));
        end

        function openAsked(app, file)
            % Opens FILE as the Open button of the window does: it asks
            % about branches that are not in a saved session, and says so
            % when FILE is not a session.
            app.Studio.openAsked(file);
        end
    end

end

function tf = overlapsAny(box, taken)
% True when BOX, [left right low high], lies on one of the rows of TAKEN.
tf = any(box(1) < taken(:, 2) & box(2) > taken(:, 1) ...
    & box(3) < taken(:, 4) & box(4) > taken(:, 3));
end

function box = wordBox(anchor, off, corner, long, high)
% The box of the word of a type label, LONG by HIGH pixels, that stands OFF
% pixels from ANCHOR in the CORNER, the signs of the two offsets. The text
% has a margin of 5 pixels, and two blanks start it at its left. A few
% pixels more on both sides keep two words apart.
left = anchor(1) + off + 11;
if corner(1) < 0
    left = anchor(1) - off - 5 - long;
end
low = anchor(2) + corner(2) * off - high * (corner(2) < 0);
box = [left - 3, left + long + 3, low, low + high];
end

function tf = reachesOver(box, anchor, points)
% True when BOX reaches over or under the mark of another of POINTS, one in
% the height of the label of the point at ANCHOR.
others = any(abs(points - anchor) > 1, 2);
tf = any(others & points(:, 1) > box(1) - 5 & points(:, 1) < box(2) + 5 ...
    & points(:, 2) > box(3) - 18 & points(:, 2) < box(4) + 18);
end

function corner = freeCorner(anchor, off, extent, long, taken, points, room)
% The corner of the point at ANCHOR at which a text of the width and height
% EXTENT, OFF pixels across and up or down, lies inside the axes of the size
% ROOM and on none of TAKEN: the signs of the two offsets, or [] when none
% of the four corners is free. For a type label, LONG is the length of its
% word, and a corner from which the word does not reach over one of POINTS
% comes first.
corners = [1 -1 1 -1; 1 1 -1 -1];
for clear = [true false]
    for c = corners
        corner = c.';
        low = anchor + corner * off - extent .* (corner < 0);
        if ~(all(low >= 0) && all(low + extent <= room))
            continue
        end
        if isempty(long)
            box = [low(1), low(1) + extent(1), low(2), low(2) + extent(2)];
        else
            box = wordBox(anchor, off, corner, long, extent(2));
        end
        if ~overlapsAny(box, taken) && ~(clear && reachesOver(box, anchor, points))
            return
        end
    end
end
corner = [];
end

function tf = holds(list, item)
% True when ITEM, a run of the plane, is one of the trajectories of LIST.
tf = isa(item, "phasecont.Trajectory") ...
    && any(cellfun(@(c) isa(c, "phasecont.Trajectory") && c == item, list));
end

function at = runAt(list, run)
% The place of the trajectory RUN in LIST, or [].
at = find(cellfun(@(c) isa(c, "phasecont.Trajectory") && c == run, list), 1);
end

function tf = drawnAlready(list, item)
% True when LIST has a run with the values of the run ITEM.
tf = isa(item, "phasecont.Trajectory") && any(cellfun(@(c) isa(c, "phasecont.Trajectory") ...
    && isequaln(c.X0, item.X0) && isequaln(c.TSpan, item.TSpan) && isequaln(c.P, item.P) ...
    && isequaln(c.T, item.T) && isequaln(c.X, item.X), list));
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

function [key, value] = totalOption(o)
% The rule of phasecont.internal.totalOption, which the Ensemble tab reads too.
[key, value] = phasecont.internal.totalOption(o);
end

function v = getfield_(s, key, default)
% A field of the struct S, or DEFAULT when it is missing.
if isfield(s, key)
    v = s.(key);
else
    v = default;
end
end

function tf = isTextField(v)
% A value of a session file that names something: a char row or one string.
tf = (ischar(v) && (isrow(v) || isempty(v))) || (isstring(v) && isscalar(v));
end

function v = textField(s, key)
% The text of the field KEY of S, or "" when it has none or holds something
% else.
v = getfield_(s, key, "");
if isTextField(v)
    v = string(v);
else
    v = "";
end
end

function r = ringRadii(R, count)
% The radii of the rings of a guide grid up to R: multiples of a round step
% (1, 2 or 5 times a power of ten) that gives about COUNT rings.
if nargin < 2
    count = 4;
end
if ~(R > 0)
    r = zeros(1, 0);
    return
end
x = R / count;
e = 10 ^ floor(log10(x));
m = x / e;
if m < 1.5
    step = e;
elseif m < 3.5
    step = 2 * e;
elseif m < 7.5
    step = 5 * e;
else
    step = 10 * e;
end
r = step * (1:ceil(R / step));
end

function recolorCopy(ax)
% Give the marks and labels of the popped out plot AX that had the ink or the
% text color of the theme those of the theme it has now.
if ~isgraphics(ax) || ~isappdata(ax, "pcColors")
    return
end
old = getappdata(ax, "pcColors");
new = [inkOf(ax); ax.XColor];
for h = ax.Children.'
    for name = ["Color" "MarkerFaceColor"]
        if isprop(h, name)
            k = find([isequal(h.(name), old(1, :)) isequal(h.(name), old(2, :))], 1);
            if ~isempty(k)
                h.(name) = new(k, :);
            end
        end
    end
end
setappdata(ax, "pcColors", new);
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

function relabel(app)
% Size callback of the plane tabs: put the type labels at their pixel offset.
if isvalid(app) && ~app.modelGone()
    app.fitPlot();
end
end

function relabelMoved(app)
% Size event of the axes: place the labels again when the axes have another
% size than the labels were placed for.
if isvalid(app) && ~isempty(app.Axes) && isvalid(app.Axes) ...
        && any(abs(app.Axes.InnerPosition(3:4) - app.LabelSize) > 1) && ~app.modelGone()
    app.placeLabels();
end
end

function v = angleValues(v, code)
% V modulo 2 pi, in [0, 2 pi) for CODE 1 and [-pi, pi) for CODE 2.
lo = -pi * double(code == 2);
v = mod(v - lo, 2 * pi) + lo;
end

function [R, rows] = turnColumn(R, rows, k, code)
% Column K of the curve R drawn as an angle. Between two rows that are on
% different turns the curve goes on to the edge it leaves by, breaks (a NaN
% row) and starts again at the other edge. The other columns are
% interpolated there, linearly.
lo = -pi * double(code == 2);
v = R(:, k);
w = angleValues(v, code);
at = find(abs(diff(w) - diff(v)) > pi);
R(:, k) = w;
if isempty(at)
    return
end
step = v(at + 1) - v(at);
edge = lo + 2 * pi * (step > 0);
part = min(1, max(0, (edge - w(at)) ./ step));
other = R(at + 1, :);
other(:, k) = v(at + 1);
here = R(at, :);
here(:, k) = v(at);
A = here + part .* (other - here);
B = A;
A(:, k) = edge;
B(:, k) = lo + 2 * pi * (step <= 0);
n = size(R, 1);
after = false(n, 1);
after(at + 1) = true;
pos = (1:n).' + 3 * cumsum(after);
out = nan(n + 3 * numel(at), size(R, 2));
out(pos, :) = R;
out(pos(at) + 1, :) = A;
out(pos(at) + 3, :) = B;
from = zeros(size(out, 1), 1);
from(pos) = rows;
from(pos(at) + 1) = rows(at);
from(pos(at) + 2) = rows(at);
from(pos(at) + 3) = rows(at + 1);
R = out;
rows = from;
end

function place(component, row, col)
% Put a component in a grid cell.
component.Layout.Row = row;
component.Layout.Column = col;
end

function U = stateRows(pts)
% The points PTS as rows of listedStates, for sameNumbers.
U = zeros(numel(pts), 0);
if ~isempty(pts)
    U = [zeros(numel(pts), 1), reshape([pts.U], [], numel(pts)).'];
end
end

function [num, mem, memNum] = sameNumbers(old, oldNum, new, reserve)
% NUM is the number in the name of each row of NEW: a row that lies near a
% row of OLD takes its number, each other the smallest number that no row of
% NEW has. The first column is the kind of the point, which must be equal.
% Near is within a quarter, in every variable, of the spread of the points or
% of the largest value of the variable where that is more.
% With RESERVE the rows of OLD that none took keep their numbers, so that a
% point of a window that left them out does not take one: MEM and MEMNUM are
% the rows of NEW and, after them, those rows, at most 64, the ones that were
% listed last. Without it MEM and MEMNUM are NEW and NUM.
n = size(new, 1);
num = zeros(1, n);
if size(old, 2) ~= size(new, 2)
    old = zeros(0, size(new, 2));
    oldNum = zeros(1, 0);
end
gone = true(1, size(old, 1));
if ~isempty(old)
    both = [old; new];
    scale = max(max(both, [], 1) - min(both, [], 1), max(abs(both), [], 1));
    % A variable that is rounding residue of 0 at every point.
    scale = max(scale, 1e-12 * max(scale));
    scale(scale == 0) = 1;
    D = zeros(size(old, 1), n);
    for i = 1:size(old, 1)
        D(i, :) = max(abs(new - old(i, :)) ./ scale, [], 2).';
        D(i, new(:, 1) ~= old(i, 1)) = Inf;
    end
    while ~isempty(D)
        [d, at] = min(D(:));
        if ~(d <= 0.25)
            break
        end
        [i, j] = ind2sub(size(D), at);
        num(j) = oldNum(i);
        gone(i) = false;
        D(i, :) = Inf;
        D(:, j) = Inf;
    end
end
for j = find(num == 0)
    k = 1;
    while any(num == k) || (reserve && any(oldNum == k))
        k = k + 1;
    end
    num(j) = k;
end
if ~reserve
    gone(:) = false;
end
mem = [new; old(gone, :)];
memNum = [num, oldNum(gone)];
kept = 1:min(numel(memNum), n + 64);
mem = mem(kept, :);
memNum = memNum(kept);
end

function text = withoutMissed(text)
% TEXT without the sentence of a search that converged from no start.
text = strtrim(regexprep(text, "(The search found no [^.]*\. )?There may be none, or the search missed one[^.]*\. ?", ""));
end

function [r, notes] = rangeFrom(o, lo, hi, notes)
% The range [lo hi] from two @ options, or [] with a note when it is not
% usable. Nothing is returned when neither option is set. With @ xp = t
% the four limits are those of XPP's plot against time, not of the states,
% and are not used.
r = [];
if isfield(o, "xp") && strcmpi(o.xp, "t")
    return
end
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
% docs/SPEC.md). Lines that cross inside a cell are joined at the crossing.
% EVALAT(PX, PY, W) returns the function W (1 or 2) at the points (PX, PY),
% NaN where it is not finite.
raw = cell(1, 2);
for k = 1:2
    raw{k} = contourLines(xs, ys, Z{k});
end
xy = joinCrossings(xs, ys, Z, refineVertices(xs, ys, Z, raw, evalAt), evalAt);
for k = 1:2
    xy{k} = [xy{k}; edgeLines(xs, ys, Z{k}, xy{k})];
end
end

function xy = joinCrossings(xs, ys, Z, xy, evalAt)
% Two lines of one zero set that cross between the nodes of the grid leave a
% gap there: contourc joins each cut of an edge to the next one around its
% cell, and an edge that both lines cut shows no sign change at all. The
% crossing is a saddle point of the function with the value 0. Differences
% on the grid give the candidates and two smaller stencils of the true
% function refine them. Every vertex near it lies on one of the four rays
% that leave the crossing, and a segment that misses it runs from one ray to
% another; the point goes into each of these.
% With the value f and the smaller curvature c in units of a cell, two lines
% that do not meet pass each other at the distance 2 sqrt(2 f / c). They are
% joined up to f / c = RATIO, a tenth of a cell, less than a pixel.
RATIO = 1e-3;
MOST = 400;                 % more crossings than this are finer than the grid
nx = numel(xs);
ny = numel(ys);
P = zeros(0, 2);            % in cells from the first node
w = zeros(0, 1);
for k = 1:2
    A = Z{k};
    in = {2:ny-1, 2:nx-1};
    [du, dv, ratio] = saddleOf(A(in{:}), ...
        A(2:ny-1, 1:nx-2), A(2:ny-1, 3:nx), A(1:ny-2, 2:nx-1), A(3:ny, 2:nx-1), ...
        A(1:ny-2, 1:nx-2), A(1:ny-2, 3:nx), A(3:ny, 1:nx-2), A(3:ny, 3:nx));
    [j, i] = find(ratio <= 0.1 & abs(du) <= 1 & abs(dv) <= 1);
    at = sub2ind(size(du), j, i);
    % Neighbouring nodes find the same point.
    Q = uniquetol([i(:) + du(at(:)), j(:) + dv(at(:))], 0.2, ByRows = true, DataScale = 1);
    P = [P; Q]; %#ok<AGROW>
    w = [w; repmat(k, size(Q, 1), 1)]; %#ok<AGROW>
end
if isempty(P) || size(P, 1) > MOST
    return
end
hx = xs(2) - xs(1);
hy = ys(2) - ys(1);
su = [0 -1 1 0 0 -1 1 -1 1];
sv = [0 0 0 -1 1 -1 -1 1 1];
for r = [0.25 0.05 0.01]
    U = P(:, 1) + r * su;
    V = P(:, 2) + r * sv;
    F = reshape(evalAt(xs(1) + hx * U(:), ys(1) + hy * V(:), repmat(w, 9, 1)), [], 9);
    F = num2cell(F, 1);
    [du, dv, ratio, along] = saddleOf(F{:});
    ok = ratio * r^2 <= 0.1 & abs(du) * r <= 1 & abs(dv) * r <= 1;
    if ~any(ok)
        return
    end
    P = P(ok, :) + r * [du(ok), dv(ok)];
    w = w(ok);
    ratio = ratio(ok) * r^2;
    along = along(ok, :);
end
for q = find(ratio <= RATIO).'
    k = w(q);
    D = [cos(along(q, :)); sin(along(q, :))];
    angle = acos(min(abs(D(:, 1).' * D(:, 2)), 1));
    D = [D, -D]; %#ok<AGROW>
    R = [(xy{k}(:, 1) - xs(1)) / hx, (xy{k}(:, 2) - ys(1)) / hy] - P(q, :);
    far = hypot(R(:, 1), R(:, 2));
    [on, ray] = max(R * D, [], 2);
    % A segment stays in one cell, so its ends are at most sqrt(2) apart, and
    % lines at a small angle miss each other over several cells. A vertex
    % counts only near its ray: other lines may pass here too.
    near = far >= 1e-3 & far <= min(1 + 0.75 / sin(angle / 2), 30) & on >= far * cos(0.35 * angle);
    i = find(near(1:end-1) & near(2:end) & ray(1:end-1) ~= ray(2:end));
    for i = flipud(i).'
        pt = [xs(1) + hx * P(q, 1), ys(1) + hy * P(q, 2)];
        xy{k} = [xy{k}(1:i, :); pt; xy{k}(i+1:end, :)];
    end
end
end

function [du, dv, ratio, along] = saddleOf(f, l, r, b, t, lb, rb, lt, rt)
% The saddle point of the quadratic through nine values: at the center,
% left, right, bottom, top and the corners. DU, DV is its place from the
% center in steps, RATIO is |value| over the smaller curvature (Inf where
% there is no saddle), ALONG holds the angles of the two lines where the
% quadratic has the value of the saddle.
gu = (r - l) / 2;
gv = (t - b) / 2;
a = r - 2 * f + l;
c = t - 2 * f + b;
m = (rt - lt - rb + lb) / 4;
d = a .* c - m.^2;
du = (m .* gv - c .* gu) ./ d;
dv = (m .* gu - a .* gv) ./ d;
s = hypot((a - c) / 2, m);
mid = (a + c) / 2;
ratio = abs(f + (gu .* du + gv .* dv) / 2) ./ (s - abs(mid));
ratio(~(d < 0) | isnan(ratio)) = Inf;
turn = atan2(m, (a - c) / 2) / 2;
half = atan2(sqrt(max(s + mid, 0)), sqrt(max(s - mid, 0)));
along = [turn(:) + half(:), turn(:) - half(:)];
end

function add = edgeLines(xs, ys, Z, xy)
% The parts of the zero set of Z that lie on an edge of the grid and that
% the lines XY do not hold: contourc traces only one side of a zero row or
% column. A part joins two neighbouring nodes of an edge where Z is exactly 0
% and is not 0 at one of the two nodes inward of them, so that a function
% that is 0 on a whole region draws no frame.
add = zeros(0, 2);
nx = numel(xs);
ny = numel(ys);
% Each edge: its nodes, and the values on it and one row or column inward.
edges = {[repmat(xs(1), ny, 1), ys(:)], Z(:, 1), Z(:, 2); ...
    [repmat(xs(nx), ny, 1), ys(:)], Z(:, nx), Z(:, nx - 1); ...
    [xs(:), repmat(ys(1), nx, 1)], Z(1, :).', Z(2, :).'; ...
    [xs(:), repmat(ys(ny), nx, 1)], Z(ny, :).', Z(ny - 1, :).'};
for e = 1:size(edges, 1)
    [P, on, in] = edges{e, :};
    near = isfinite(in) & in ~= 0;
    want = on(1:end-1) == 0 & on(2:end) == 0 & (near(1:end-1) | near(2:end));
    % A part that the lines already hold is not drawn twice, which would
    % fill the gaps of a dashed line.
    [there, node] = ismember(xy, P, "rows");
    pair = there(1:end-1) & there(2:end) & abs(node(1:end-1) - node(2:end)) == 1;
    want(min(node([pair; false]), node([false; pair]))) = false;
    for i = find(want).'
        if ~isempty(add) && isequal(add(end - 1, :), P(i, :))
            add(end, :) = P(i + 1, :);
            add(end + 1, :) = NaN; %#ok<AGROW>
        else
            add = [add; P(i:i + 1, :); NaN NaN]; %#ok<AGROW>
        end
    end
end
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

function n = listLength(v)
% The characters of V in a "short g" column of a table: a whole number
% below 1e5 as it is, a smaller or larger one with an exponent
% (4.0000e-07), any other with four decimals (1.5000).
a = abs(v);
if v == round(v) && a < 1e5
    n = strlength(compose("%d", v));
elseif a >= 1e5 || a < 1e-2
    n = strlength(compose("%.4e", v));
else
    n = strlength(compose("%.4f", v));
end
end

function view = viewFor(m)
% The view the app shows for the model M: "ode", "line", "delay", "map" or "cobweb"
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
    if m.IsDelay
        % Nothing to draw: the model is used from the Run tab.
        view = "delay";
        return
    end
    view = "line";
    return
end
view = "ode";
end

function c = sliceColumn(v)
% The Value column of the slice table: numbers, or where one is not given
% cells, so that its cell shows empty and not NaN.
c = v;
if any(isnan(v))
    c = num2cell(v);
    c(isnan(v)) = {[]};
end
end

function h = gridHeight(g)
% The pixel height of the rows of G, which are numbers. A grid without
% children has none.
h = 0;
if ~isempty(g.Children)
    rows = [g.RowHeight{:}];
    h = sum(rows) + g.RowSpacing * (numel(rows) - 1);
end
end

function text = equationsOf(m)
% The equations of the source of M, one line: "x' = y,  y' = -x". "" when
% the source does not write every variable as one plain line.
lines = strtrim(splitlines(m.Source));
parts = strings(1, numel(m.Variables));
for k = 1:numel(m.Variables)
    name = regexptranslate("escape", m.Variables(k));
    found = regexpi(cellstr(lines), ['^(' char(name) '\s*''|d' char(name) '\s*/\s*dt|' ...
        char(name) '\s*\(\s*[tn]\s*\+\s*1\s*\))\s*=\s*(.*)$'], "tokens", "once");
    hit = find(~cellfun(@isempty, found));
    if numel(hit) ~= 1
        text = "";
        return
    end
    lhs = regexprep(string(found{hit}{1}), "\s", "");
    parts(k) = lhs + " = " + strtrim(string(found{hit}{2}));
end
text = strjoin(parts, ",   ");
end

function v = givenOrZero(v)
% The center of a default window: 0 for a value that is not given.
v(isnan(v)) = 0;
end

function w = widened(w, factor)
% The ranges W = [lo hi lo hi ...], each FACTOR times as long about its
% middle.
mid = (w(1:2:end) + w(2:2:end)) / 2;
half = factor * (w(2:2:end) - w(1:2:end)) / 2;
w(1:2:end) = mid - half;
w(2:2:end) = mid + half;
end

function text = thinnedNote(n)
% N runs of the plane have rows left out, so they get no section points.
text = counted(n, "thinned run has", "thinned runs have") ...
    + " no points: run again without Thin to mark them.";
end

function v = sectionNumber(text)
% A number, or a multiple of pi such as 2*pi or -pi/2; NaN for anything
% else. A comma is refused, since str2double reads "1,5" as 15.
v = NaN;
if contains(text, ",")
    return
end
if contains(text, "pi")
    % [-+] [number [*]] pi [/ number]
    part = split(erase(text, " "), "pi");
    if numel(part) ~= 2
        return
    end
    times = part(1);
    sign = 1;
    if startsWith(times, "-") || startsWith(times, "+")
        sign = 1 - 2 * startsWith(times, "-");
        times = extractAfter(times, 1);
    end
    if endsWith(times, "*") && strlength(times) > 1
        times = extractBefore(times, strlength(times));
    end
    over = part(2);
    if startsWith(over, "/")
        over = extractAfter(over, 1);
    elseif over == ""
        over = "1";
    else
        return
    end
    v = sign * pi * unsignedNumber(times, 1) / unsignedNumber(over, NaN);
else
    v = str2double(text);
end
if ~(isreal(v) && isfinite(v))
    v = NaN;
end
end

function v = unsignedNumber(text, empty)
% The number TEXT without a sign; EMPTY when there is no text and NaN when
% it is no number.
if text == ""
    v = empty;
elseif isempty(regexp(text, "^(\d+(\.\d*)?|\.\d+)$", "once"))
    v = NaN;
else
    v = str2double(text);
end
end

function v = givenOrNaN(v)
% V as one number: NaN where a session file holds null or no number.
if ~(isnumeric(v) && isreal(v) && isscalar(v))
    v = NaN;
end
v = double(v);
end

function tf = settles(t, Q, sides, factor)
% True when on each axis the extent of the run Q, one row per time in T, is
% at most FACTOR times its extent without the last quarter of the time. SIDES
% are the lengths of the window: a run that moves less than 1e-9 of one is at
% rest on that axis.
first = abs(t - t(1)) <= 0.75 * abs(t(end) - t(1));
full = max(Q, [], 1) - min(Q, [], 1);
part = max(Q(first, :), [], 1) - min(Q(first, :), [], 1);
tf = all(isfinite(Q), "all") && all(full <= max(factor * part, 1e-9 * sides));
end

function r = openingRange(w, held, loose, reach, narrow)
% The range of one axis of the opening window and of the first 3D view. W =
% [lo hi] is the range as it is, HELD the values that count in full and LOOSE
% those of runs that have not settled, which make the range at most REACH
% times as long. When all of them and zero lie inside the part NARROW of W,
% the range is theirs and zero.
% Zero counts, so that a run at rest away from zero is not taken for a
% small state.
r = w;
all_ = [held; loose];
if isempty(all_)
    return
end
side = diff(w);
v = [all_; 0];
spread = max(v) - min(v);
if spread <= narrow * side && spread > 1e-9 * max(1, max(abs(v)))
    r = paddedRange(v);
    return
end
limit = mean(w) + reach * side / 2 * [-1 1];
if ~isempty(held)
    margin = 0.05 * (max([held; w(2)]) - min([held; w(1)]));
    limit = [min(limit(1), min(held) - margin), max(limit(2), max(held) + margin)];
end
data = [held; min(max(loose, limit(1)), limit(2))];
tol = 1e-6 * side;
if min(data) <= w(1) + tol || max(data) >= w(2) - tol
    p = paddedRange(data);
    r = [min(w(1), max(p(1), limit(1))), max(w(2), min(p(2), limit(2)))];
end
end

function tf = sameRanges(a, b)
% True when the ranges A, [lo hi] pairs, are those of B to rounding.
tf = all(abs(a - b) <= 1e-9 * repelem(b(2:2:end) - b(1:2:end), 2));
end

function tf = threeDAxes(o)
% True when the @ options O ask for XPP's 3D plot (axes=3d). xmin..zmax are
% then the box of the variables; xlo..yhi only set the view of the
% projected plot (XPPAUT documentation, the options XLO and XMIN).
tf = isfield(o, "axes") && any(strcmpi(string(o.axes), ["3" "3d"]));
end

function keys = windowKeys(o)
% The @ options that hold the window of the plane: xlo, xhi, ylo, yhi, or
% xmin, xmax, ymin, ymax for a 3D file.
keys = ["xlo" "xhi" "ylo" "yhi"];
if threeDAxes(o)
    keys = ["xmin" "xmax" "ymin" "ymax"];
end
end

function notes = plotBoxNotes(o, notes)
% A note for the window options of the model that the plane does not use.
if threeDAxes(o)
    unused = ["xlo" "xhi" "ylo" "yhi"];
    why = ": with @ axes=3d they set XPP's view of the 3D plot, not a range of the variables.";
else
    unused = ["xmin" "xmax" "ymin" "ymax" "zmin" "zmax"];
    why = ": they set the box of a 3D plot (@ axes=3d).";
end
unused = unused(isfield(o, unused));
if ~isempty(unused)
    notes(end+1, 1) = "Not used: @ " + strjoin(unused, ", ") + why;
end
end

function r = paddedRange(v)
% [lo hi] of the values V with a margin of 5%; for one value, that value
% +/- max(1, |value|).
lo = min(v);
hi = max(v);
if hi - lo > 1e-9 * max(1, max(abs([lo hi])))
    r = [lo - 0.05 * (hi - lo), hi + 0.05 * (hi - lo)];
else
    c = (lo + hi) / 2;
    r = c + max(1, abs(c)) * [-1 1];
end
end

function text = missingMessage(names)
% The refusal that asks for start values by name.
text = "Enter an initial value for " + strjoin(names, ", ") + " first.";
end

function text = counted(n, one, many)
if n == 1
    text = "1 " + one;
else
    text = n + " " + many;
end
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

function text = eigenText(ev, isMap)
% " Eigenvalues: a, b." of a picked point (the multipliers on a map), or ""
% when it has none that are finite.
text = "";
if isempty(ev) || ~all(isfinite(ev))
    return
end
parts = strings(1, numel(ev));
for k = 1:numel(ev)
    re = real(ev(k));
    im = imag(ev(k));
    if abs(re) <= 1e-12 * abs(ev(k))
        re = 0;
    end
    if im == 0
        parts(k) = sprintf("%.4g", re);
    else
        parts(k) = sprintf("%.4g%+.4gi", re, im);
    end
end
name = "Eigenvalues";
if isMap
    name = "Multipliers";
end
text = " " + name + ": " + strjoin(parts, ", ") + ".";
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

function writeChanged(h, name, value)
% Set the property NAME of a control only when VALUE is another one: a
% table is drawn again on every write of its data or tooltip, even of the
% same one. The selection of a table stays either way.
if ~isequaln(h.(name), value)
    h.(name) = value;
end
end

function c = classifyOrEmpty(pt)
% The classify struct of a Point, or [] when classify refuses it.
% A point on a line of equilibria has a singular Jacobian, and classify
% solves with it: the warnings of that would flood the command window.
quiet = [warning("off", "MATLAB:nearlySingularMatrix"), ...
    warning("off", "MATLAB:singularMatrix")];
restore = onCleanup(@() warning(quiet));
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

function refuseModelFile(source, err)
% Throws ERR, the failure of Session.load on the file SOURCE. A file that
% does not start like a session (a model file, for example) gets a message
% that names the call which opens a model.
if err.identifier == "phasecont:session:badFile" && isfile(source)
    fid = fopen(source, "r");
    if fid >= 0
        text = fread(fid, [1 4096], "*char");
        fclose(fid);
        if ~startsWith(strtrim(erase(string(text), char(65279))), "{")
            % The name of a file is not ours: as in Session.load, it must not
            % become a link, and the quotes in the call are doubled.
            phasecont.internal.displayError("phasecont:session:badFile", ...
                "%s is not a session file. For a model file use " ...
                + "phasecont.app.PhasePlane(phasecont.Model(""%s"")).", source, ...
                replace(source, """", """"""));
        end
    end
end
rethrow(err);
end
