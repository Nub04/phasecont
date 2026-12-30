classdef Studio < handle
    % PhaseCont Studio: one window for the model, the phase plane, the
    % bifurcation diagram, runs, ensembles and fits.
    %
    %   app = phasecont.app.Studio
    %   app = phasecont.app.Studio(Visible = "off")
    %   app = phasecont.app.Studio(Theme = "dark")
    %   app = phasecont.app.Studio(m)            % opens the model m
    %   app = phasecont.app.Studio(Model = m)    % the same
    %   app = phasecont.app.Studio(Live = "Model")
    %
    % The window holds the model editor, the phase plane (2D, 3D and Time) and the
    % LaTeX studio. Each of them
    % is the class of the same name, built into a panel of this window:
    % phasecont.app.ModelEditor, phasecont.app.PhasePlane and
    % phasecont.app.LatexStudio. A model that one panel loads is the model of
    % all: when the editor checks a model, the plane opens on it with its
    % opening picture, or computes the runs again when the variables and the
    % kind stay (see phasecont.app.PhasePlane). The panels
    % that were once notes (Ensemble, Fit) are panels of the Run tab group: phasecont.app.EnsemblePanel and
    % phasecont.app.FitPanel. The Run panel and the
    % diagram are a phasecont.app.RunPanel (Runner), built with the plane; Busy is
    % true while its run goes.
    %
    % One run at a time. While a run, an ensemble, a fit or a replay goes
    % (Busy), the calls that read or change what it works on are refused with
    % phasecont:app:busy: openModel (and so the editor's Check), saveSession,
    % openSession, scriptText and copyScript,
    % exportLatex, replaySession, PhasePlane.setParameter and moveTo, and a
    % second run of any kind. The calls that only change the display (axes,
    % window, theme) and Cancel are allowed.
    %
    % Live names the panels that are built when the window opens, any of
    % "Model", "Plane" and "LaTeX" (default: all three). A panel that is not
    % live keeps its note. The plane is built when a model is set: by the
    % Model option, by the editor's Check when "Plane" is live, or by
    % openModel. The commands phasecont.app.PhasePlane, ModelEditor and
    % LatexStudio open a Studio with only their own panel live.
    %
    % Layout. A toolbar on top, a Workspace tab and a LaTeX tab, a status
    % line at the bottom. The Workspace tab has three columns:
    %   left    Model (tabs Equations, Table, Source), Parameters, Slice
    %   middle  Plane (a row of buttons, the sliders and the case bar, tabs
    %           2D, 3D and Time, the start row), and beside it a column of
    %           240 pixels (up to 420 with three variables or more while the
    %           plane keeps 600, unless the model uses t or has a delay) with
    %           the tabs T-D and Closed orbits over
    %           Points
    %   right   Diagram, and a tab group with Run, Ensemble and Fit
    %
    % The settings of the plane (axes, window, coordinates, grid, click
    % mode) are folded away until the button More of the plane is on. They
    % open at the left of the plane; where the window has no room for them
    % and the 240 pixel column, the column gives way while they are open.
    % The cases of the case bar belong to the window: a new model keeps them.
    %
    % Theme. "light" and "dark" set the figure Theme. "auto" gives the
    % figure back to MATLAB (ThemeMode "auto"), so it follows the
    % appearance setting also when that changes while Studio is open. A
    % hidden window, and a release without ThemeMode, take the theme the
    % figure had when Studio opened.
    %
    % Properties (read only)
    %   Figure        the uifigure
    %   Theme         the choice: "auto", "light" or "dark"
    %   ActiveTheme   what the figure shows: "light" or "dark"
    %   Panels        struct of the panel containers, one field per title
    %   PanelNames    the field names of Panels, in layout order
    %   Status        the text of the status line
    %   Model         the model of the window, or empty
    %   Editor, Plane, Latex   the live panel objects, or empty
    %   LayoutMode    "wide" or "narrow"
    %   SelectedPoint the equilibrium picked in the Points list, or empty
    %
    % Window size. A new window is 1450 by 850 pixels, smaller where the
    % screen has no room for it with its title bar; a hidden one is 1400 by
    % 850. In a window narrower than about 1450 pixels the right
    % column (Diagram, Run, Ensemble, Fit) is a tab named "Diagram and runs"
    % next to Workspace, so the plane keeps most of the width; LayoutMode is
    % "wide" or "narrow". In a window narrower still, the Points column and
    % then the Model column are tabs as well. applyLayout sets the columns
    % from the window size and runs when the window is resized.
    %
    % Opening. The list Examples and recent of the toolbar opens the models
    % under toolbox/examples and the last eight files that were opened; "Clear
    % the list" empties the recent ones. A window on screen keeps them in the
    % MATLAB preferences (group PhaseCont, name recent). The Open button
    % takes session files and model files. An empty window shows the first
    % steps under the plot.
    %
    % Sessions. openSession(file) and saveSession(file) load and save the
    % session of the phase plane, with the branches of the diagram; the
    % toolbar buttons Open and Save session call them. delete(app) also
    % closes the pop-out figures of the plane. When the diagram holds
    % branches that are in no saved session, the close button and the Open
    % buttons ask first. A hidden window, a script and a batch run are not
    % asked, and delete and the methods never ask.
    %
    % Keys and mouse
    %   Ctrl+S       Save session; on the LaTeX tab, Save of that tab
    %   Ctrl+O       Open; on the LaTeX tab, Open of that tab
    %   Ctrl+Enter   Check
    %   F5           Run, from the start values
    %   F8           remove the last run
    %   Shift+F8     bring back what F8 or Clear removed
    % On a Mac, Cmd takes the place of Ctrl. A key acts as a click on its
    % button, after it has taken what is typed into a box, and says why when
    % it cannot work. A dialog or a pop-out figure does not take these keys.
    %   Phase plane  a click starts a run (or what Click mode says), the
    %                wheel zooms, a drag with the right or middle button, or
    %                with Shift or Ctrl held, moves the window; in 3D a drag
    %                turns the view
    %   Diagram      a click picks a point, the wheel zooms, a drag with the
    %                right or middle button moves it, a double click shows
    %                all of it
    %
    % Methods: openModel, openSession, saveSession, show, setTheme,
    % setStatus, applyLayout, scriptText, copyScript, exportLatex,
    % replaySession, exportLatexTo, delete. The window
    % closes with the close button or delete(app); both free the figure and
    % every panel in it.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    % A window is of its session: none of it is saved with the object.
    properties (Constant, Access = private)
        % A narrow window folds a column beside the plane into a tab of
        % its own when the plane would get less than this many pixels.
        PlaneLeast = 450
        % The bits of the folded columns.
        SideFold = uint8(1)
        LeftFold = uint8(2)
        % Under this width or height, in pixels, not everything fits.
        SmallestSize = [540 440]
    end

    properties (SetAccess = private, Transient)
        Figure {mustBeA(Figure, "matlab.ui.Figure"), mustBeScalarOrEmpty} = matlab.ui.Figure.empty
        Theme (1,1) string = "auto"
        Panels (1,1) struct = struct()
        Status (1,1) string = ""
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        Editor = []
        Plane = []
        Latex = []
        % "wide" (right column beside the plane) or "narrow" (in a tab).
        LayoutMode (1,1) string = "wide"
        % The Run panel and the diagram, built with the plane (a
        % phasecont.app.RunPanel), or empty.
        Runner = []
        % The Ensemble and Fit panels, built with the plane, or empty.
        Ensembler = []
        Fitter = []
    end

    properties (Constant)
        % Layout order of the panels, with the title each one shows.
        PanelNames = ["Model" "Parameters" "Slice" "Plane" "Points" ...
            "Diagram" "Run" "Ensemble" "Fit" "LaTeX"]
    end

    properties (Dependent, SetAccess = private)
        ActiveTheme
        % The equilibrium picked in the Points list of the plane (a
        % phasecont.Point), or empty. It is the start of the next run.
        SelectedPoint
        % True while a continuation run goes (the one Busy flag of the
        % window): the controls that would change the model, the plane or
        % the session are disabled until the run stops.
        Busy
    end

    properties (Hidden, Transient)
        % Pixels the plane axes need before the right column stays beside it.
        MinAxesWidth (1,1) double = 420
        % Asks the user before unsaved branches are thrown away: a function
        % tf = f(figure, message), for tests. Empty asks with uiconfirm.
        Confirm = []
        % Puts the text of Copy as script on the clipboard: a function
        % f(text). Tests set it, so that they leave the clipboard alone.
        ClipboardWriter = @(text) clipboard("copy", text)
        % The file dialogs of the model editor and of the LaTeX tab, called
        % as uigetfile and uiputfile are. Tests set them.
        GetFile = @uigetfile
        PutFile = @uiputfile
        % Where the menu Examples and recent keeps the files that were
        % opened: a function, list = f() reads them and f(list) writes them,
        % for tests. Empty keeps them in the MATLAB preferences (group
        % PhaseCont, name recent) in a window on screen, and nowhere in a
        % hidden window or a batch run.
        RecentStore = []
    end

    properties (Constant, Access = private)
        % The models that ship under toolbox/examples: file and menu text.
        ExampleFiles = ["van_der_pol.ode" "pitchfork.ode" ...
            "rabbits_and_sheep.ode" "pendulum.ode" "lorenz.ode" ...
            "logistic_map.ode" "morris_lecar.ode" "fitzhugh_nagumo.ode"]
        ExampleNames = ["van der Pol" "Pitchfork" "Rabbits and sheep" ...
            "Pendulum" "Lorenz" "Logistic map" "Morris-Lecar" "FitzHugh-Nagumo"]
        % The menu shows this many of the files opened last.
        MaxRecent = 8
    end

    properties (Access = private, Transient)
        Ui = struct()
        AutoTheme (1,1) string = "light"
        Live (1,:) string = string.empty(1, 0)
        % Pop-out figures of the plane, closed with the window.
        PopOuts = gobjects(0, 1)
        % The width of the plane control column when it is open, and whether
        % it is (the button More of the plane).
        Side (1,1) double = 270
        SettingsOpen (1,1) logical = false
        % The estimated pixel width of the column of the plot tabs.
        PlotWidth (1,1) double = 600
        % What the status line said before it said that the window is small.
        StatusBefore (1,1) string = ""
        % The case bar (a phasecont.app.CaseBar) and the height of the slider
        % rows above it.
        CaseBar = []
        SliderHeight (1,1) double = 0
        % The controls that setBusy disabled, and their old Enable values.
        BusyHandles = gobjects(0, 1)
        BusyValues = strings(0, 1)
        % Who holds the Busy flag: "" (nobody), "run", "ensemble", "fit" or
        % "replay". Only the owner releases it.
        BusyOwner (1,1) string = ""
        % What the panels dropped with the old model (a sentence for the
        % status line that follows the new model), or "".
        DropNote (1,1) string = ""
        % True when the Run panel of the plane of now could not be built.
        NoRunPanel (1,1) logical = false
        % True while a question about unsaved branches or text is open.
        Asking (1,1) logical = false
        % True while an export leaves the text of the LaTeX tab as it is.
        KeepTab (1,1) logical = false
    end

    methods
        function app = Studio(given, options)
            % The one argument by its place is a model: Studio(m) is
            % Studio(Model = m). Anything else is refused with what to write.
            arguments (Repeating)
                given
            end
            arguments
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
                options.Theme (1,1) string {mustBeMember(options.Theme, ["auto" "light" "dark"])} = "auto"
                options.Live string {mustBeMember(options.Live, ["Model" "Plane" "LaTeX"])} = ["Model" "Plane" "LaTeX"]
                options.Model phasecont.Model {mustBeScalarOrEmpty} = phasecont.Model.empty
            end
            if ~isempty(given)
                if numel(given) > 1 || ~isa(given{1}, "phasecont.Model") || ~isscalar(given{1})
                    error("phasecont:app:badSource", "Studio takes one model, " ...
                        + "as in phasecont.app.Studio(m). For a file write " ...
                        + "phasecont.app.Studio(phasecont.Model(""file.ode"")).");
                end
                if ~isempty(options.Model)
                    error("phasecont:app:badSource", "Give the model once: " ...
                        + "phasecont.app.Studio(m) or phasecont.app.Studio(Model = m).");
                end
                options.Model = given{1};
            end
            app.Mark = phasecont.internal.sessionMark();
            app.Live = reshape(options.Live, 1, []);
            app.buildUi(options.Visible);
            app.setTheme(options.Theme);
            try
                if ismember("Model", app.Live)
                    phasecont.app.ModelEditor(Studio = app);
                end
                if ismember("LaTeX", app.Live)
                    phasecont.app.LatexStudio(Studio = app);
                end
                app.setStatus("Studio is open.");
                if ismember("Model", app.Live)
                    why = phasecont.internal.engineProblem();
                    if why ~= ""
                        % Said at once, before anything is typed.
                        app.setStatus("No model can be built, since PhaseCont cannot load " ...
                            + "its compiled library. Install the toolbox again. " + why);
                    end
                end
                if ~isempty(options.Model)
                    app.openModel(options.Model);
                end
            catch err
                delete(app);
                rethrow(err);
            end
        end

        function p = get.SelectedPoint(app)
            if isempty(app.Plane) || ~isvalid(app.Plane)
                p = phasecont.Point.empty;
            else
                p = app.Plane.SelectedPoint;
            end
        end

        function tf = get.Busy(app)
            tf = app.BusyOwner ~= "" || (~isempty(app.Runner) && isvalid(app.Runner) && app.Runner.Busy);
        end

        function set.RecentStore(app, f)
            app.RecentStore = f;
            app.fillExamples();
        end

        function t = get.ActiveTheme(app)
            if isempty(app.Figure) || ~isvalid(app.Figure)
                t = "";
            else
                t = string(app.Figure.Theme.BaseColorStyle);
            end
        end

        function pp = openModel(app, m)
            % PP = openModel(app, M) makes M the model of the window and
            % opens the phase plane on it. The plane that was open is closed.
            % A model the plane cannot show (a map with one variable that uses
            % t, say) raises the error of phasecont.app.PhasePlane; then a plane
            % that was open stays, with its model and the diagram.
            arguments
                app
                m (1,1) phasecont.Model
            end
            app.requireWindow();
            app.requireIdle();
            [pp, removed] = app.replacePlane(m);
            app.reportRemoved(removed);
        end

        function openSession(app, file)
            % openSession(app, FILE) loads a session file into the phase
            % plane: the plane that is open takes the model and the items of
            % the session, and a window without a plane opens one. The error
            % phasecont:app:noPlane means the window was built without
            % "Plane" in Live.
            arguments
                app
                file (1,1) string
            end
            app.requireWindow();
            app.requireIdle();
            if ~app.planeAutoOpens()
                error("phasecont:app:noPlane", ...
                    "This window has no phase plane, so it cannot open a session.");
            end
            if ~isempty(app.Plane) && isvalid(app.Plane)
                app.Plane.openSession(file);
            else
                phasecont.app.PhasePlane(file, Studio = app);
                note = app.takeDropNote();
                if note ~= ""
                    app.setStatus(app.Status + note);
                end
            end
            app.show("Plane");
        end

        function saveSession(app, file)
            % saveSession(app, FILE) saves the model and the items of the
            % phase plane as a session file. The error
            % phasecont:app:noPlane means no plane is open.
            arguments
                app
                file (1,1) string
            end
            app.requireWindow();
            app.requireIdle();
            if isempty(app.Plane) || ~isvalid(app.Plane)
                error("phasecont:app:noPlane", ...
                    "There is no phase plane, so there is nothing to save.");
            end
            app.Plane.saveSession(file);
            app.setStatus("Saved the session to " + file + ".");
        end

        function res = replaySession(app, file)
            % RES = replaySession(app, FILE) runs every run of a session
            % file again with phasecont.session.replay and shows the count
            % of runs that passed in the status line. RES is the struct
            % array that replay returns. The window is busy while it goes;
            % replay is one blocking call, so there is no cancel.
            arguments
                app
                file (1,1) string
            end
            app.requireWindow();
            app.requireIdle();
            app.claimBusy("replay");
            release = onCleanup(@() app.releaseBusy("replay"));
            app.setStatus("Replaying " + file + " ...");
            drawnow;
            res = struct([]);
            if ~isvalid(app)
                return
            end
            % A session without a run is said in the status line below, not
            % a second time as a warning in the Command Window.
            noRuns = warning("off", "phasecont:session:noRuns");
            restore = onCleanup(@() warning(noRuns));
            res = phasecont.session.replay(file);
            clear restore release
            if ~isvalid(app)
                % The window was closed while the runs went.
                return
            end
            nPass = nnz([res.Pass]);
            nSame = nnz([res.Identical]);
            if isempty(res)
                app.setStatus("The session holds no run, so nothing was replayed.");
                return
            end
            runs = "runs";
            if isscalar(res)
                runs = "run";
            end
            app.setStatus(sprintf("Replayed %d %s: %d passed, %d identical bit for bit.", ...
                numel(res), runs, nPass, nSame) + failedRuns(res));
        end

        function txt = scriptText(app)
            % TXT = scriptText(app) is the MATLAB code that repeats the
            % plane runs and every branch of the diagram (see
            % phasecont.app.StudioScript). Running it gives Branch objects
            % with the same data bit for bit, except for a cancelled branch.
            app.requireWindow();
            app.requireIdle();
            if isempty(app.Plane) || ~isvalid(app.Plane)
                error("phasecont:app:noPlane", ...
                    "There is no phase plane, so there is nothing to write as a script.");
            end
            txt = phasecont.app.StudioScript.text(app);
        end

        function txt = copyScript(app)
            % TXT = copyScript(app) puts scriptText on the clipboard and
            % returns it. The toolbar button Copy as script calls this.
            txt = app.scriptText();
            app.ClipboardWriter(char(txt));
            app.setStatus(sprintf("Copied a script of %d lines to the clipboard.", ...
                numel(splitlines(strtrim(txt)))));
        end

        function txt = exportLatex(app, file, options)
            % TXT = exportLatex(app, FILE, Branch = k, Model = tf, Digits = d, Var = v)
            % writes a LaTeX article to FILE and returns its text. The
            % article holds the pgfplots figure and the table of special
            % points of branch K of the diagram (the figures of
            % phasecont.latex), and with Model = true the source of the model
            % in a verbatim block. Branch 0 leaves the branch out. Branch = [1 3]
            % draws those branches into one figure, with a table for each; they
            % must be of one free parameter and show one variable. At least
            % one of the two is needed (phasecont:app:badOption). Digits has
            % no default and a branch needs it (phasecont:latex:missingDigits).
            % Var is the variable of an EP or LC figure; it defaults to the
            % y axis of the diagram, which must be a variable. A branch
            % without special points has no table. The file is written last,
            % so an error leaves no file. The text also goes into the LaTeX
            % tab when it is open, and Save in that tab then writes FILE.
            arguments
                app (1,1) phasecont.app.Studio
                file (1,1) string
                options.Branch (1,:) double {mustBeInteger, mustBeNonnegative} = 0
                options.Model (1,1) logical = false
                options.Digits (1,1) double = NaN
                options.Var = []
            end
            app.requireWindow();
            app.requireIdle();
            % Several numbers give one figure with all of them, a table each.
            k = unique(options.Branch, "stable");
            if isempty(k)
                k = 0;
            elseif ~isscalar(k) && any(k == 0)
                error("phasecont:app:badOption", ...
                    "Branch 0 leaves the branch out; give it alone or give branch numbers from 1.");
            end
            list = {};
            if ~isempty(app.Runner) && isvalid(app.Runner)
                list = app.Runner.Branches;
            end
            if isequal(k, 0) && ~options.Model
                error("phasecont:app:badOption", ...
                    "Choose a branch of the diagram or Model = true; there is nothing to export.");
            end
            if any(k > numel(list))
                noun = "branches";
                if isscalar(list)
                    noun = "branch";
                end
                error("phasecont:app:badOption", ...
                    "The diagram has %d %s, so branch %d does not exist.", numel(list), noun, ...
                    k(find(k > numel(list), 1)));
            end
            if options.Model && isempty(app.Model)
                error("phasecont:app:badOption", "The window has no model to export.");
            end
            lines = phasecont.app.LatexStudio.template();
            if k(1) > 0
                figs = cell(1, numel(k));
                for j = 1:numel(k)
                    br = list{k(j)};
                    var = phasecont.app.LatexStudio.varFor(app, br, options.Var);
                    args = {};
                    if ~isempty(var)
                        args = {"Var", var};
                    end
                    figs{j} = phasecont.latex.figureFromBranch(br, args{:});
                end
                fig = phasecont.latex.pgfplots( ...
                    phasecont.internal.joinFigures(figs, k, list(k)), Digits = options.Digits);
                lines = phasecont.app.LatexStudio.withBlock(lines, fig.Tex);
                for j = 1:numel(k)
                    br = list{k(j)};
                    try
                        tab = phasecont.latex.specialTable(br, Digits = options.Digits);
                        if ~isscalar(k)
                            lines = phasecont.app.LatexStudio.withBlock(lines, ...
                                phasecont.app.LatexStudio.tableHead(br, k(j)));
                        end
                        lines = phasecont.app.LatexStudio.withBlock(lines, tab.Tex);
                    catch err
                        if err.identifier ~= "phasecont:latex:emptyTable"
                            rethrow(err);
                        end
                    end
                end
            end
            small = "";
            if options.Model
                % The status line says when a line runs off the page.
                [tex, said, off] = phasecont.app.LatexStudio.modelBlock(app.Model);
                if off
                    small = said;
                end
                lines = phasecont.app.LatexStudio.withBlock(lines, tex);
                lines = phasecont.app.LatexStudio.declareLetters(lines, app.Model.Source);
            end
            txt = join(string(lines(:)), newline);
            fid = fopen(file, "w", "n", "UTF-8");
            if fid < 0
                error("phasecont:app:saveFailed", "Cannot write %s.", file);
            end
            closer = onCleanup(@() fclose(fid));
            fprintf(fid, "%s", char(txt));
            clear closer
            if ~isempty(app.Latex) && isvalid(app.Latex) && ~app.KeepTab
                app.Latex.showExport(txt, file);
            end
            app.setStatus("Exported " + file + "." + small);
        end

        function txt = exportLatexTo(app, file)
            % TXT = exportLatexTo(app, FILE) is the export of the toolbar
            % button: every branch of the diagram that goes into one figure
            % with the picked one (the last one when none is picked), the
            % model, and the Digits field of the LaTeX tab, which has no
            % default. Without a branch only the model is written. The status
            % line names the branches of the figure and those left out.
            arguments
                app (1,1) phasecont.app.Studio
                file (1,1) string
            end
            app.requireWindow();
            k = 0;
            if ~isempty(app.Runner) && isvalid(app.Runner) && ~isempty(app.Runner.Branches)
                k = app.Runner.PickedBranch;
                if k < 1 || k > numel(app.Runner.Branches)
                    k = numel(app.Runner.Branches);
                end
            end
            d = NaN;
            if k > 0 && ~isempty(app.Latex) && isvalid(app.Latex)
                d = app.Latex.digitsValue();
            end
            left = [];
            if k > 0
                [k, left] = phasecont.internal.branchesOfOneFigure(app.Runner.Branches, k);
            end
            txt = app.exportLatex(file, Branch = k, Model = ~isempty(app.Model), Digits = d);
            if ~isempty(app.Plane) && isvalid(app.Plane)
                app.setStatus(app.Status + " The phase plane is not in the file.");
            end
            if k > 0
                n = numel(app.Runner.Branches);
                if isscalar(k)
                    said = sprintf(" The figure is branch %d of %d of the diagram.", k, n);
                else
                    said = sprintf(" The figure holds %d of the %d branches of the diagram (%s).", ...
                        numel(k), n, strjoin(string(k), ", "));
                end
                if ~isempty(left)
                    said = said + sprintf(" Left out, of another parameter or kind: %s.", ...
                        strjoin(string(left), ", "));
                end
                app.setStatus(app.Status + said);
            end
        end

        function diagramChanged(app)
            % diagramChanged(app) tells the LaTeX tab that the branches of
            % the diagram changed, so its Diagram menu is current.
            if ~isempty(app.Latex) && isvalid(app.Latex)
                app.Latex.refreshDiagram();
            end
        end

        function applyLayout(app)
            % applyLayout(app) sets the widths of the columns from the size
            % of the window. The side columns have a minimum and grow with
            % the window. When the plane would get less than MinAxesWidth
            % pixels, the right column (Diagram, Run, Ensemble, Fit) moves
            % into the tab "Diagram and runs" next to Workspace, and the
            % left column and the plane controls get narrower. When the plane
            % would still be narrower than PlaneLeast pixels, the column beside
            % it (T-D, closed orbits, Points) moves into the tab "Points" and
            % then the Model column into the tab "Model". The window
            % calls this when it is resized; a test that sets Position
            % calls it too.
            if isempty(app.Figure) || ~isvalid(app.Figure) || ~isfield(app.Ui, "Main")
                return
            end
            ui = app.Ui;
            pos = app.Figure.Position;
            w = pos(3) - 24;
            gap = 6;
            % The 240 pixel column beside the plane.
            column = 240;
            left = min(340, max(250, round(0.22 * w)));
            right = min(420, max(340, round(0.27 * w)));
            side = 270;
            % The same measure as before the settings were folded, so that a
            % window keeps the layout mode it had.
            axesWide = w - left - right - 2 * gap - side - 24;
            if axesWide >= app.MinAxesWidth
                mode = "wide";
            else
                mode = "narrow";
                left = min(300, max(250, round(0.23 * w)));
                right = 0;
                if w - left - 2 * gap - side - 24 < 600
                    side = 215;
                end
            end
            app.LayoutMode = mode;
            app.Side = side;
            app.fitToolbar(w);
            live = ~isempty(app.Plane) && isvalid(app.Plane);
            open = live && app.SettingsOpen;
            if ~isempty(app.Latex) && isvalid(app.Latex)
                app.Latex.fitBars(pos(3), pos(4));
            end
            % A narrow window folds the columns beside the plane into tabs,
            % first the one on its right, then the one on its left.
            fold = uint8(0);
            if mode == "narrow"
                if w - left - 3 * gap - column < app.PlaneLeast
                    fold = app.SideFold;
                end
                if w - left - 2 * gap - side * open < app.PlaneLeast
                    fold = bitor(fold, app.LeftFold);
                    left = 0;
                end
            end
            app.placeColumns(mode == "narrow", fold);
            if ~isvalid(app) || ~isvalid(app.Figure)
                return
            end
            ui.Main.ColumnWidth = {left, "1x", right};
            h = pos(4);
            ui.SideCol.RowHeight = {"1x", min(260, max(110, round(0.2 * h)))};
            app.fitParameters();
            % The room of the Initial values panel depends on the height.
            list = findobj(app.Panels.Slice, "Type", "uitable");
            app.setSliceRoom(~isscalar(list) || list.Visible == "on");
            % In a narrow and low window the run tabs stand beside the
            % diagram, so that the diagram keeps its height.
            app.fitRightColumn(mode == "narrow" && h < 800, w);
            % The open settings take the place of the column beside the plane
            % when the window has no room for both.
            beside = ~open || (mode == "wide" && w - left - right - 2 * gap ...
                - gap - column - side - 24 >= app.MinAxesWidth);
            if beside && live && isvalid(app.Plane.Model) ...
                    && numel(app.Plane.Model.Variables) > 2 ...
                    && app.Plane.Model.Autonomous && ~app.Plane.Model.IsDelay
                % With three variables or more a cell of the Type column of
                % the Points list holds more than the type: the column takes
                % up to 420 pixels while the plane keeps 600. A model that
                % uses t and a delay model have no list there.
                column = max(column, min(420, ...
                    w - left - right - 2 * gap - gap - side * open - 600));
            end
            % A folded column takes no room beside the plane.
            beside = beside && ~bitand(fold, app.SideFold);
            ui.MidCol.ColumnWidth = {"1x", column * beside};
            app.PlotWidth = w - left - right - 2 * gap - (gap + column) * beside ...
                - side * open - 16;
            if live
                ui.PlaneGrid.ColumnWidth = {side * open, "1x"};
                app.Plane.foldColumn(open);
                app.Plane.fitRows();
                app.Plane.fitHeading();
            else
                ui.PlaneGrid.ColumnWidth = {0, "1x"};
            end
            if live
                app.settleLayout(ui.RightCol);
                % A hidden window runs no SizeChangedFcn, so place the type
                % labels and the marks again for the new size here.
                app.Plane.fitPlot();
            end
            app.sayTooSmall(pos(3) < app.SmallestSize(1) || pos(4) < app.SmallestSize(2));
        end

        function settleLayout(app, rightItem)
            % settleLayout(app, ITEM) waits until the grid layout of the
            % window has placed the right column. The layout of a uifigure
            % is computed after the property change, not inside it, and one
            % drawnow does not always flush it: a pixel position or a size
            % read right after a change can still be the one from before
            % (the plane at its old place, the right column under it, the
            % diagram axes at the 400 by 300 pixels that a new uiaxes has).
            % In the wide layout ITEM (a panel of the right column) must
            % lie to the right of the plane panel. In the narrow layout the
            % right column sits in a tab, which is laid out only while it is
            % shown, so the wait applies when that tab is selected. In both
            % the diagram axes must have the size of their grid cell. The
            % wait stops after 2 s in the wide layout (a window larger than
            % the screen never puts ITEM right of the plane) and after 10 s
            % in the narrow one (a fresh hidden window on a Linux CI runner
            % takes about 3 s to lay out the tab), and leaves the window as
            % it is.
            if isempty(app.Plane) || ~isvalid(app.Plane)
                return
            end
            wide = app.LayoutMode == "wide";
            if ~wide && ~(app.Ui.ViewTabs.SelectedTab == app.Ui.DiagTab ...
                    && app.Ui.RightCol.Parent == app.Ui.DiagTab)
                return
            end
            limit = 2;
            if ~wide
                limit = 10;
            end
            t0 = tic;
            while true
                drawnow;
                ok = app.diagramSettled();
                if ok && wide
                    a = getpixelposition(app.Panels.Plane, true);
                    b = getpixelposition(rightItem, true);
                    ok = a(3) > 0 && b(3) > 0 && b(1) >= a(1) + a(3) - 1;
                end
                if ok || toc(t0) > limit
                    return
                end
                pause(0.01);
            end
        end

        function show(app, name)
            % show(app, NAME) brings a panel to the front: "Model", "Plane",
            % "Parameters", "Slice", "Points", "Diagram", "Run", "Ensemble",
            % "Fit" or "LaTeX".
            arguments
                app
                name (1,1) string {mustBeMember(name, ["Model" "Parameters" "Slice" ...
                    "Plane" "Points" "Diagram" "Run" "Ensemble" "Fit" "LaTeX"])}
            end
            app.requireWindow();
            if name == "LaTeX"
                app.Ui.ViewTabs.SelectedTab = app.Panels.LaTeX;
                return
            end
            onRight = any(name == ["Diagram" "Run" "Ensemble" "Fit"]);
            left = any(name == ["Model" "Parameters" "Slice"]);
            if left && app.Ui.LeftCol.Parent == app.Ui.ModelViewTab
                app.Ui.ViewTabs.SelectedTab = app.Ui.ModelViewTab;
            elseif name == "Points" && app.Ui.SideCol.Parent == app.Ui.PointsTab
                app.Ui.ViewTabs.SelectedTab = app.Ui.PointsTab;
            elseif onRight && app.LayoutMode == "narrow"
                app.Ui.ViewTabs.SelectedTab = app.Ui.DiagTab;
            else
                app.Ui.ViewTabs.SelectedTab = app.Ui.WorkTab;
            end
            if any(name == ["Run" "Ensemble" "Fit"])
                app.Ui.RunTabs.SelectedTab = app.Panels.(name);
            end
            if onRight
                app.settleLayout(app.Panels.(name));
            end
        end

        function setTheme(app, mode)
            % setTheme(app, "auto" | "light" | "dark")
            arguments
                app
                mode (1,1) string {mustBeMember(mode, ["auto" "light" "dark"])}
            end
            app.requireWindow();
            if mode ~= "auto"
                app.Figure.Theme = mode;
            elseif isprop(app.Figure, "ThemeMode") && logical(app.Figure.Visible)
                app.Figure.ThemeMode = "auto";
            else
                app.Figure.Theme = app.AutoTheme;
            end
            app.Theme = mode;
            app.Ui.ThemeBox.Value = char(upper(extractBefore(mode, 2)) + extractAfter(mode, 1));
        end

        function setStatus(app, text)
            % setStatus(app, TEXT) writes TEXT in the status line of the window.
            arguments
                app
                text (1,1) string
            end
            app.requireWindow();
            app.Status = text;
            app.Ui.StatusLabel.Text = text;
            app.Ui.StatusLabel.Tooltip = char(text);
        end

        function delete(app)
            if ~phasecont.internal.sessionMark(app.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Free the panels and the figure. Safe to call twice and from
            % the close callback.
            app.detachRunner();
            bar = app.CaseBar;
            app.CaseBar = [];
            if ~isempty(bar) && isvalid(bar)
                delete(bar);
            end
            pops = app.PopOuts;
            app.PopOuts = gobjects(0, 1);
            for k = 1:numel(pops)
                if isvalid(pops(k))
                    delete(pops(k));
                end
            end
            panels = {app.Plane, app.Editor, app.Latex};
            app.Plane = [];
            app.Editor = [];
            app.Latex = [];
            for k = 1:numel(panels)
                p = panels{k};
                if ~isempty(p) && isvalid(p)
                    delete(p);
                end
            end
            fig = app.Figure;
            app.Figure = matlab.ui.Figure.empty;
            app.Panels = struct();
            app.Ui = struct();
            if ~isempty(fig) && isvalid(fig)
                fig.CloseRequestFcn = "";
                delete(fig);
            end
        end
    end

    methods (Hidden)
        % The calls below are for the panel classes, which build themselves
        % into the containers of this window.

        function pp = openEdited(app, m, fresh, values, stay)
            % PP = openEdited(app, M, FRESH) is openModel for the model
            % editor. When M has the variables and the kind of the model of
            % the plane, and FRESH is false (M is not a file just opened),
            % the new plane keeps what is shown and computes the runs again.
            % With VALUES true, M has the equations of the model of the plane:
            % then that plane stays and takes M, and only the panels that hold
            % results of the old values are built again.
            % Else the runs of the old model are removed, as by openModel,
            % and the new plane takes its opening picture. With STAY true the
            % tab that is shown stays shown.
            arguments
                app (1,1) phasecont.app.Studio
                m (1,1) phasecont.Model
                fresh (1,1) logical
                values (1,1) logical = false
                stay (1,1) logical = false
            end
            app.requireWindow();
            app.requireIdle();
            old = app.Plane;
            if ~fresh && ~isempty(old) && isvalid(old) && isvalid(old.Model) && old.sameKind(m)
                state = old.editState();
                % The boxes of the Ensemble and Fit tabs go to the new ones.
                panels = {app.Ensembler, app.Fitter};
                boxes = cell(1, 2);
                for k = 1:2
                    if ~isempty(panels{k}) && isvalid(panels{k})
                        boxes{k} = panels{k}.boxState();
                    end
                end
                if values
                    pp = old;
                    pp.takeValues(m, state);
                    if ~stay && isvalid(app) && isvalid(pp)
                        app.show("Plane");
                    end
                else
                    pp = app.replacePlane(m, stay);
                    pp.takeEditState(state);
                end
                if isvalid(app) && isvalid(pp)
                    pp.restartNames();
                end
                if isvalid(app)
                    panels = {app.Ensembler, app.Fitter};
                    for k = 1:2
                        if ~isempty(boxes{k}) && ~isempty(panels{k}) && isvalid(panels{k})
                            panels{k}.takeBoxState(boxes{k});
                        end
                    end
                end
                % A callback of the recompute can have closed the window or
                % opened another model.
                if isvalid(app) && isvalid(pp)
                    app.setStatus(pp.Status + app.takeDropNote());
                end
                return
            end
            [pp, removed] = app.replacePlane(m, stay);
            said = app.removedText(removed);
            pp.startPortrait();
            if isvalid(app) && isvalid(pp)
                pp.fitOpening();
                if isvalid(app) && isvalid(pp)
                    pp.restartNames();
                    app.setStatus(strip(said + " " + pp.Status));
                end
            end
        end

        function tf = mayDiscard(app, message)
            % TF = mayDiscard(app, MESSAGE) is true when nothing is lost: the
            % diagram has no branch that is not in a saved session, or the
            % window is hidden, or the user says so to MESSAGE.
            tf = true;
            r = app.Runner;
            if isempty(r) || ~isvalid(r) || ~r.unsaved() || ~logical(app.Figure.Visible)
                return
            end
            tf = app.askDiscard("Unsaved branches", message);
        end

        function tf = mayDiscardText(app, message)
            % TF = mayDiscardText(app, MESSAGE) is true when nothing is lost:
            % the LaTeX tab holds no text that is not saved, or the window is
            % hidden, or the user says so to MESSAGE.
            tf = true;
            la = app.Latex;
            if isempty(la) || ~isvalid(la) || ~la.unsaved() || ~logical(app.Figure.Visible)
                return
            end
            tf = app.askDiscard("Unsaved text", message);
        end

        function exportAsked(app, file)
            % exportAsked(app, FILE) is exportLatexTo for the Export LaTeX
            % button: it asks before the export takes the place of unsaved
            % text in the LaTeX tab. On Cancel the file is written and the
            % tab keeps its text.
            keep = ~app.mayDiscardText("The LaTeX tab holds text that is not saved. " ...
                + "Put the exported file into the tab and discard that text?");
            if ~isvalid(app)
                return
            end
            app.KeepTab = keep;
            done = onCleanup(@() app.showTabAgain());
            app.exportLatexTo(file);
            if keep
                app.setStatus(app.Status + " The LaTeX tab keeps its text.");
            end
        end

        function comeToFront(app)
            % Show the window before it asks something: it may lie behind
            % the MATLAB desktop or be minimized, and then a close of
            % MATLAB seems to hang.
            if string(app.Figure.WindowState) == "minimized"
                app.Figure.WindowState = "normal";
            end
            figure(app.Figure);
        end

        function ok = openAsked(app, file)
            % OK = openAsked(app, FILE) is what the Open buttons do with a
            % file: a session file is opened by openSession and a model file
            % (.ode, .xml, .sbml, .m) by the model editor, which asks first
            % when unsaved branches would go. Any other file, and a model
            % file in a window without an editor, is answered with a
            % sentence. OK is true when the file was taken.
            % The buttons pass chars, which + would add up as numbers.
            ok = false;
            file = string(file);
            [~, name, ext] = fileparts(file);
            if isModelFile(file) && phasecont.app.ModelEditor.isBlankFile(file)
                % It is no session, which the test below would call it.
                if ~isempty(app.Editor) && isvalid(app.Editor)
                    app.requireWindow();
                    app.requireIdle();
                    ok = app.Editor.openAsked(file);
                else
                    app.setStatus(name + ext + " is empty.");
                end
                return
            end
            if startsOtherThanObject(file)
                if isModelFile(file) && ~isempty(app.Editor) && isvalid(app.Editor)
                    app.requireWindow();
                    app.requireIdle();
                    ok = app.Editor.openAsked(file);
                    if ok && isvalid(app) && isvalid(app.Editor) && hasError(app.Editor.Diagnostics)
                        % The list of problems is in the editor, which the
                        % LaTeX tab hides.
                        app.show("Model");
                        app.setStatus(name + ext + " has problems, so it was not taken. " ...
                            + "The editor lists them.");
                    end
                    return
                end
                app.setStatus(name + ext + " is not a session file. Open takes " ...
                    + "sessions; to open a model, use Open file.");
                return
            end
            if app.mayDiscard("The diagram has branches that are not in a saved session. " ...
                    + "Open the file and discard them?") && isvalid(app)
                try
                    app.openSession(file);
                    ok = true;
                    app.rememberFile(file);
                    % A map that the Open button brought into the window.
                    app.Plane.fillMapN();
                    app.Plane.searchCobweb();
                catch err
                    % The text of sessionCodec for JSON that is no session.
                    if ~startsWith(err.message, """format""")
                        rethrow(err);
                    end
                    app.setStatus(name + ext + " is not a session file. Open takes " ...
                        + "sessions; to open a model, use Open file.");
                end
            end
        end

        function openPicked(app, file)
            % openPicked(app, FILE) opens a file of the menu Examples and
            % recent: as openAsked, and in a window without a model editor a
            % model file is opened as a new model of the plane.
            file = string(file);
            if (isempty(app.Editor) || ~isvalid(app.Editor)) && isModelFile(file) ...
                    && app.planeAutoOpens()
                if app.mayDiscard("The diagram has branches that are not in a saved " ...
                        + "session. Open the model and discard them?") && isvalid(app)
                    app.openEdited(phasecont.Model(file), true);
                    app.rememberFile(file);
                end
                return
            end
            app.openAsked(file);
        end

        function openExample(app, k)
            % openExample(app, K) opens the K-th model that ships under
            % toolbox/examples, the way the menu does.
            app.requireWindow();
            app.requireIdle();
            file = fullfile(examplesFolder(), app.ExampleFiles(k));
            was = app.Model;
            app.openPicked(file);
            if isvalid(app) && ~isempty(app.Model) && (isempty(was) || app.Model ~= was)
                app.setStatus("Opened the example " + app.ExampleNames(k) + ". " ...
                    + app.Status);
            end
        end

        function list = recentFiles(app)
            % The files opened last, the newest first, at most MaxRecent.
            list = strings(0, 1);
            store = app.recentStore();
            if isempty(store)
                return
            end
            try
                list = reshape(string(store()), [], 1);
                list = list(~ismissing(list) & strlength(list) > 0);
                list = list(1:min(app.MaxRecent, end));
            catch
                % A preference that something else wrote is no list.
                list = strings(0, 1);
            end
        end

        function f = recentStore(app)
            % The function that reads and writes the recent files, or [] for
            % a window that keeps none.
            f = app.RecentStore;
            if isempty(f) && ~isempty(app.Figure) && isvalid(app.Figure) ...
                    && logical(app.Figure.Visible) && ~batchStartupOptionUsed
                f = @recentPreference;
            end
        end

        function rememberFile(app, file)
            % Put FILE, which the user opened, first in the recent files. An
            % example is in the menu already and is left out.
            store = app.recentStore();
            d = dir(file);
            if isempty(store) || numel(d) ~= 1
                return
            end
            full = string(fullfile(d.folder, d.name));
            if samePath(string(d.folder), examplesFolder())
                return
            end
            list = app.recentFiles();
            list = [full; list(~samePath(list, full))];
            app.keepRecent(list(1:min(app.MaxRecent, end)));
        end

        function fillExamples(app)
            % The items of the menu Examples and recent: its name, the
            % examples, the files opened last and Clear the list.
            if ~isfield(app.Ui, "Examples") || ~isvalid(app.Ui.Examples)
                return
            end
            items = ["Examples and recent", app.ExampleNames];
            data = ["", "example:" + (1:numel(app.ExampleFiles))];
            list = app.recentFiles().';
            if ~isempty(list)
                [folders, names, exts] = fileparts(list);
                short = names + exts;
                for k = 1:numel(list)
                    % Two files of one name are told apart by their folders.
                    if nnz(samePath(short, short(k))) > 1
                        [~, last] = fileparts(folders(k));
                        items(end+1) = "Recent: " + short(k) + " (" + last + ")"; %#ok<AGROW>
                    else
                        items(end+1) = "Recent: " + short(k); %#ok<AGROW>
                    end
                    data(end+1) = "recent:" + list(k); %#ok<AGROW>
                end
                items(end+1) = "Clear the list";
                data(end+1) = "clear";
            end
            app.Ui.Examples.Items = cellstr(items);
            app.Ui.Examples.ItemsData = cellstr(data);
            app.Ui.Examples.Value = '';
        end

        function tf = readyToExport(app)
            % True when the Export LaTeX button may ask for a file: a branch
            % of the diagram needs the Digits field of the LaTeX tab. Else
            % the status line says so and the tab is shown.
            tf = true;
            r = app.Runner;
            if isempty(r) || ~isvalid(r) || isempty(r.Branches)
                return
            end
            if isempty(app.Latex) || ~isvalid(app.Latex)
                tf = false;
                app.setStatus("This window has no LaTeX tab to take Digits from. " ...
                    + "Export a branch with the method exportLatex and Digits.");
            elseif isnan(app.Latex.Digits)
                tf = false;
                app.show("LaTeX");
                app.setStatus("Enter Digits on the LaTeX tab first (the number of " ...
                    + "significant digits to print, 1 to 17), then press Export LaTeX.");
            end
        end

        function host = claim(app, name, obj)
            % Give the containers of panel NAME to OBJ, with the notes
            % removed, and record OBJ as the live panel of that name.
            app.requireWindow();
            ui = app.Ui;
            switch name
                case "Model"
                    for t = ["Equations" "Table" "Source"]
                        delete(ui.ModelTabHosts.(t).Children);
                    end
                    host = struct(Panel = app.Panels.Model, Grid = ui.ModelGrid, ...
                        Tabs = ui.ModelTabs, TabHosts = ui.ModelTabHosts);
                    app.Editor = obj;
                    app.updateToolbar();
                case "Plane"
                    delete(ui.Plane2Grid.Children);
                    % The row of the card of first steps goes with it.
                    ui.Plane2Grid.RowHeight = {"1x"};
                    delete(ui.Plane3Grid.Children);
                    delete(ui.PlaneTimeTab.Children);
                    delete(app.Panels.Parameters.Children);
                    delete(app.Panels.Slice.Children);
                    delete(app.Panels.Points.Children);
                    delete(ui.SideTD.Children);
                    delete(ui.SideOrbit.Children);
                    app.clearPlaneGrid();
                    ui.PlaneAxes2 = [];
                    ui.PlaneAxes3 = [];
                    app.Ui = ui;
                    host = struct(Panel = app.Panels.Plane, Grid = ui.PlaneGrid, ...
                        Tabs = ui.PlaneTabs, Tab2D = ui.Plane2Grid, Tab3D = ui.Plane3Grid, ...
                        TabTime = ui.PlaneTimeTab, Strip = ui.PlaneStrip, ...
                        Sliders = ui.SliderHost, SideTD = ui.SideTD, SideOrbit = ui.SideOrbit, ...
                        Parameters = app.Panels.Parameters, Slice = app.Panels.Slice, ...
                        Points = app.Panels.Points);
                    app.Plane = obj;
                    app.updateToolbar();
                    app.fitCases();
                case "LaTeX"
                    delete(app.Panels.LaTeX.Children);
                    host = struct(Tab = app.Panels.LaTeX);
                    app.Latex = obj;
                otherwise
                    error("phasecont:app:badPanel", "Unknown panel %s.", name);
            end
        end

        function release(app, name, obj)
            % Take OBJ out of panel NAME and put the note back. Nothing
            % happens when OBJ is not the live panel (the window is being
            % deleted, or a newer panel took its place).
            if isempty(app.Figure) || ~isvalid(app.Figure)
                return
            end
            switch name
                case "Model"
                    if ~isequal(app.Editor, obj)
                        return
                    end
                    app.Editor = [];
                    for t = ["Equations" "Table" "Source"]
                        delete(app.Ui.ModelTabHosts.(t).Children);
                        app.note(app.Ui.ModelTabHosts.(t), app.modelNote(t));
                    end
                    app.Ui.ModelGrid.RowHeight = {"1x", 0, 0, 0};
                case "Plane"
                    if ~isequal(app.Plane, obj)
                        return
                    end
                    app.Plane = [];
                    app.detachRunner();
                    % The tabs stay, their callback was the plane's.
                    app.Ui.PlaneTabs.SelectionChangedFcn = [];
                    delete(app.Panels.Parameters.Children);
                    delete(app.Panels.Slice.Children);
                    delete(app.Panels.Points.Children);
                    delete(app.Ui.SideTD.Children);
                    delete(app.Ui.SideOrbit.Children);
                    app.buildPlanePlaceholders();
                    app.setSliceRoom(true);
                    app.updateToolbar();
                case "LaTeX"
                    if ~isequal(app.Latex, obj)
                        return
                    end
                    app.Latex = [];
                    delete(app.Panels.LaTeX.Children);
                    app.note(app.Panels.LaTeX, app.latexNote());
            end
        end

        function unregister(app, name, obj)
            % Forget OBJ as the live panel NAME, without touching the window.
            % The panel calls this when it deletes the whole Studio.
            switch name
                case "Model"
                    if isequal(app.Editor, obj), app.Editor = []; end
                case "Plane"
                    if isequal(app.Plane, obj)
                        app.Plane = [];
                        app.detachRunner();
                    end
                case "LaTeX"
                    if isequal(app.Latex, obj), app.Latex = []; end
            end
        end

        function setModel(app, m)
            % Record M as the model of the window and show its name.
            app.Model = m;
            [~, nm, ext] = fileparts(m.File);
            app.Ui.ModelLabel.Text = char("Model: " + nm + ext);
            app.Ui.ModelLabel.Tooltip = char(nm + ext);
            if ~isempty(app.Editor) && isvalid(app.Editor)
                app.Editor.showModel(m);
            end
            if ~isempty(app.CaseBar) && isvalid(app.CaseBar)
                app.CaseBar.setModelNames(m.Parameters);
                app.CaseBar.setBase(valuesOf(m.Parameters, m.ParameterValues));
                app.CaseBar.setSets(string({m.Sets.Name}), arrayfun(@setTip, m.Sets));
                app.fitCases();
            end
            app.fitParameters();
        end

        function setSettingsOpen(app, tf)
            % Open or fold the settings of the plane (the button More).
            arguments
                app (1,1) phasecont.app.Studio
                tf (1,1) logical
            end
            app.requireWindow();
            app.SettingsOpen = tf;
            app.applyLayout();
        end

        function tf = settingsOpen(app)
            tf = app.SettingsOpen;
        end

        function w = controlWidth(app)
            % Pixel width of the control column of the plane when open.
            w = app.Side;
        end

        function w = plotWidth(app)
            % An estimate of the pixel width of the column of the plot tabs.
            w = app.PlotWidth;
        end

        function setSliderHeight(app, h)
            % The pixel height of the slider rows, above the case bar.
            app.SliderHeight = h;
            app.fitCases();
        end

        function casesChanged(app)
            % The parameter values of the plane changed: the case bar marks
            % the cases that hold them.
            if ~isempty(app.CaseBar) && isvalid(app.CaseBar)
                app.CaseBar.markCurrent(app.caseValues());
            end
        end

        function list = casesToSave(app)
            % The cases of the bar, as CaseBar.cases gives them.
            list = [];
            if ~isempty(app.CaseBar) && isvalid(app.CaseBar)
                list = app.CaseBar.cases();
            end
        end

        function note = loadCases(app, list)
            % Put the cases of a session file into the bar. NOTE says why
            % they could not be read or how many were left out, or is "".
            note = "";
            if isempty(app.CaseBar) || ~isvalid(app.CaseBar)
                return
            end
            try
                left = app.CaseBar.setCases(list);
                app.casesChanged();
                app.fitCases();
                if left > 0
                    words = ["cases" "were" "them"];
                    if left == 1
                        words = ["case" "was" "it"];
                    end
                    note = sprintf("%d %s of the file %s left out: the " + ...
                        "bar holds at most %d. The file keeps %s only if " + ...
                        "it is not saved again.", left, words(1), words(2), ...
                        phasecont.app.CaseBar.MaxCases, words(3));
                end
            catch err
                note = "The cases of the session were not read: " + string(err.message);
            end
        end

        function setPlaneGridWidth(app, w)
            app.Ui.PlaneGrid.ColumnWidth = {w, "1x"};
        end

        function setStripHeight(app, h)
            % The pixel height of the start strip under the plot tabs. The
            % control column of the plane spans all rows.
            app.Ui.PlaneGrid.RowHeight{4} = h;
        end

        function tf = runPanelMissing(app)
            % True when the Run panel of the plane could not be built.
            tf = app.NoRunPanel;
        end

        function tf = planeAutoOpens(app)
            % True when the editor's Check opens the plane by itself.
            tf = ismember("Plane", app.Live);
        end

        function setSliceRoom(app, needed)
            % Give the Slice panel its height when the model has states that
            % are not plotted, and a title bar when it has none. It takes a
            % row of its table for each of them, up to four, so the Model
            % panel above keeps the rest.
            if ~isfield(app.Ui, "LeftCol")
                return
            end
            h = 36;
            if needed
                h = 90;
                list = findobj(app.Panels.Slice, "Type", "uitable");
                if isscalar(list)
                    rows = min(max(size(list.Data, 1), 1), 4);
                    % In a low window the diagnostics of the editor need the
                    % room, and the table scrolls. It keeps two rows while
                    % there is one warning, and one row otherwise.
                    if ~isempty(app.Editor) && isvalid(app.Editor) ...
                            && ~isempty(app.Editor.Diagnostics) ...
                            && app.Figure.Position(4) < 800
                        ids = string({app.Editor.Diagnostics.Id});
                        one = isscalar(ids) && ids == "phasecont:model:parseWarning";
                        rows = min(rows, 1 + one);
                    end
                    % The title, the paddings and the header take 59 px.
                    h = 59 + 23 * rows;
                end
            end
            app.Ui.LeftCol.RowHeight = {"1x", app.parameterRoom(), h};
            if ~isempty(app.Editor) && isvalid(app.Editor)
                app.Editor.fitTables();
            end
        end

        function w = sideWidth(app)
            % Pixel width that the control column of the plane takes now: 0
            % while the settings are folded.
            w = app.Side * app.SettingsOpen;
        end

        function tf = diagramSettled(app)
            % True when the diagram axes have the size that their grid
            % gives them: the grid cell below the tool row, less the padding
            % (a cell with no room, or a tool row whose height is not given
            % in pixels, counts as settled).
            tf = true;
            if ~isfield(app.Ui, "DiagramAxes") || ~isvalid(app.Ui.DiagramAxes)
                return
            end
            ax = app.Ui.DiagramAxes;
            g = ax.Parent;
            gp = getpixelposition(g, true);
            if ~isnumeric(g.RowHeight{1})
                return
            end
            % The rows other than that of the axes are given in pixels. A
            % row of height 0 (the key while the diagram has no solid or
            % dashed line) gets no spacing in R2026b. That is not
            % documented, so a height with its spacing counts as settled too.
            rows = [g.RowHeight{[1, 3:end]}];
            most = [gp(3) - g.Padding(1) - g.Padding(3), ...
                gp(4) - g.Padding(2) - g.Padding(4) ...
                - nnz(rows) * g.RowSpacing - sum(rows)];
            least = most - [0, nnz(rows == 0) * g.RowSpacing];
            have = ax.Position(3:4);
            tf = all(most < 2 | (have >= least - 2 & have <= most + 2));
        end

        function h = controlRoom(app)
            % Pixel height the plane panel leaves for its control column:
            % the window less 158 px of toolbar, status line, tab header,
            % paddings and panel title, and the Points row. Inf before the
            % layout has set the height of the Points row.
            h = Inf;
            if ~isfield(app.Ui, "SideCol") || ~isvalid(app.Ui.SideCol)
                return
            end
            points = app.Ui.SideCol.RowHeight{2};
            if isnumeric(points)
                h = app.Figure.Position(4) - 158 - points;
            end
        end

        function adoptFigure(app, fig)
            % Close FIG with the window (the pop-out of the plane).
            app.PopOuts(end+1, 1) = fig;
            app.PopOuts = app.PopOuts(isvalid(app.PopOuts));
        end

        function keepFigure(app, fig)
            % FIG stays when the window closes (phasecont.phasePortrait).
            app.PopOuts = app.PopOuts(isvalid(app.PopOuts) & app.PopOuts ~= fig);
        end

        function onFigureTheme(app)
            % Fired by the figure when its theme changes.
            if app.modelGone()
                return
            end
            if ~isempty(app.Plane) && isvalid(app.Plane)
                app.Plane.refreshTheme();
            end
            if ~isempty(app.Runner) && isvalid(app.Runner)
                app.Runner.refreshTheme();
            end
            if ~isempty(app.Ensembler) && isvalid(app.Ensembler)
                app.Ensembler.refreshTheme();
            end
            if ~isempty(app.Fitter) && isvalid(app.Fitter)
                app.Fitter.refreshTheme();
            end
        end

        function attachRunner(app)
            % Build the Run panel and the diagram for the plane that is
            % live in the window. The plane calls this once it is built.
            app.requireWindow();
            app.detachRunner();
            app.NoRunPanel = false;
            if isempty(app.Model) || isempty(app.Plane) || ~isvalid(app.Plane)
                return
            end
            % A panel that cannot be built costs its own tab only: the plane
            % and the other panels stay, and the status line says so.
            names = ["Run" "Ensemble" "Fit"];
            slots = ["Runner" "Ensembler" "Fitter"];
            make = {@phasecont.app.RunPanel, @phasecont.app.EnsemblePanel, ...
                @phasecont.app.FitPanel};
            for k = 1:3
                try
                    app.(slots(k)) = make{k}(app);
                catch err
                    app.NoRunPanel = app.NoRunPanel || k == 1;
                    why = regexprep(string(err.message), "\s+", " ");
                    app.DropNote = strip(app.DropNote + " The " + names(k) ...
                        + " panel could not be built: " + why);
                end
            end
        end

        function detachRunner(app)
            % Delete the Run panel: it cancels a run that goes, frees the
            % engine run and its timer, and the panels get their notes back.
            r = app.Runner;
            en = app.Ensembler;
            ft = app.Fitter;
            % A result of the old model does not carry over: say so once.
            gone = strings(0, 1);
            if ~isempty(en) && isvalid(en) && ~isempty(en.Result)
                gone(end+1, 1) = "the ensemble marks";
            end
            if ~isempty(ft) && isvalid(ft) && ~isempty(ft.Result)
                gone(end+1, 1) = "the fit overlay";
            end
            said = strings(1, 0);
            if ~isempty(gone)
                said = "Removed " + strjoin(gone, " and ") + " of the old model.";
            end
            if ~isempty(r) && isvalid(r) && ~isempty(r.Branches)
                n = numel(r.Branches);
                noun = "1 diagram branch";
                if n > 1
                    noun = n + " diagram branches";
                end
                said(end+1) = "Removed " + noun + " of the old model.";
            end
            if ~isempty(said)
                app.DropNote = strjoin(said, " ");
            end
            app.Ensembler = [];
            app.Fitter = [];
            if ~isempty(en) && isvalid(en)
                delete(en);
            end
            if ~isempty(ft) && isvalid(ft)
                delete(ft);
            end
            app.Runner = [];
            if ~isempty(r) && isvalid(r)
                delete(r);
            end
        end

        function note = planeChanged(app, kind)
            % NOTE = planeChanged(app, KIND) tells the Ensemble, Fit and Run
            % panels that the plane changed: KIND is "coordinates" (the plane takes another coordinate system), "view" (axes or z
            % axis), "slice", "values" (T or a start value: the marks do not
            % depend on it, so the panels only bring their boxes up to
            % date), "params" (a parameter value), "drag" (the
            % parameter value of a step of a slider drag) or "clear". The
            % panels redraw or drop their marks, the Run panel solves or
            % clears its seed (on "params"), and the answer is the sentence
            % for the status line (" " in front), or "".
            note = "";
            parts = strings(0, 1);
            panelKind = kind;
            if kind == "drag"
                panelKind = "params";
            end
            for p = {app.Ensembler, app.Fitter}
                panel = p{1};
                if ~isempty(panel) && isvalid(panel)
                    s = panel.planeChanged(panelKind);
                    if s ~= ""
                        parts(end+1, 1) = s; %#ok<AGROW>
                    end
                end
            end
            if ~isempty(app.Runner) && isvalid(app.Runner)
                if kind == "drag"
                    app.Runner.seedStale();
                elseif kind == "params"
                    s = app.Runner.seedChanged();
                    if s ~= ""
                        parts(end+1, 1) = s;
                    end
                end
            end
            if ~isempty(parts)
                note = " " + strjoin(parts, " ");
                app.setStatus(strjoin(parts, " "));
            end
        end

        function note = takeDropNote(app)
            % NOTE = takeDropNote(app) is what the panels dropped with the
            % old model, as a sentence with " " in front, or "". The note is
            % cleared, so it is said once.
            note = "";
            if app.DropNote ~= ""
                note = " " + app.DropNote;
                app.DropNote = "";
            end
        end

        function planePicked(app)
            % The plane picked a row of the Points list.
            if ~isempty(app.Runner) && isvalid(app.Runner)
                app.Runner.followPick();
            end
        end

        function host = panelHost(app, name)
            % The tab of the Ensemble or Fit panel, for the panel to build into.
            app.requireWindow();
            host = struct(Tab = app.Panels.(name));
        end

        function panelGone(app, name)
            % Put the note of the Ensemble or Fit tab back. The panel calls
            % this when it is deleted.
            if name == "Ensemble"
                app.Ensembler = [];
            else
                app.Fitter = [];
            end
            if isempty(app.Figure) || ~isvalid(app.Figure) || ~isfield(app.Ui, "Main")
                return
            end
            notes = struct(Ensemble = "Parameter sweeps and basin maps, on the CPU or a GPU.", ...
                Fit = "Fit parameters of the model to data.");
            delete(app.Panels.(name).Children);
            app.note(app.Panels.(name), notes.(name));
        end

        function host = runHost(app)
            % The containers the Run panel builds into.
            app.requireWindow();
            ax = app.diagramAxes();
            ui = app.Ui;
            host = struct(Tab = app.Panels.Run, Panel = app.Panels.Diagram, ...
                Axes = ax, VarBox = ui.DiagramVar, ...
                ClearButton = ui.DiagramClear, Hint = ui.DiagramHint, ...
                ViewBox = ui.DiagramView, Key = ui.DiagramKey, Grid = ui.DiagramGrid);
        end

        function runnerGone(app)
            % Put the notes of the Run tab and the empty diagram back. The
            % Run panel calls this when it is deleted.
            if isempty(app.Figure) || ~isvalid(app.Figure) || ~isfield(app.Ui, "Main")
                return
            end
            app.setBusy(false);
            delete(app.Panels.Run.Children);
            app.note(app.Panels.Run, "Start, cancel and watch a continuation run.");
            ax = app.diagramAxes();
            cla(ax);
            xlabel(ax, "parameter");
            ylabel(ax, "state");
            title(ax, "Bifurcation diagram");
            % The box may hold the keys of a cycle branch.
            app.Ui.DiagramVar.ItemsData = [];
            app.Ui.DiagramVar.Items = {'-'};
            app.Ui.DiagramVar.Enable = "off";
            app.Ui.DiagramClear.Enable = "off";
            app.Ui.DiagramHint.Text = '';
            app.Ui.DiagramHint.Tooltip = '';
            app.Ui.DiagramKey.Text = '';
            app.Ui.DiagramKey.Visible = "off";
            app.Ui.DiagramGrid.RowHeight{3} = 0;
            app.Ui.DiagramView.Items = {'Branches'};
            app.Ui.DiagramView.ItemsData = {'branches'};
            app.Ui.DiagramView.Value = 'branches';
            app.Ui.DiagramView.Enable = "off";
        end

        function setBusy(app, tf)
            % The Busy flag of a continuation run (owner "run"); see
            % claimBusy.
            if tf
                app.claimBusy("run");
            else
                app.releaseBusy("run");
            end
        end

        function held = holdRuns(app)
            % Keep the steps of the timers of the Run and Ensemble tabs out
            % until HELD is cleared.
            held = cell(1, 0);
            for panel = {app.Runner, app.Ensembler}
                if ~isempty(panel{1}) && isvalid(panel{1})
                    held{end+1} = panel{1}.holdTicks(); %#ok<AGROW>
                end
            end
        end

        function requireIdle(app, who)
            % Raise phasecont:app:busy when a run, an ensemble, a fit or a
            % replay holds the window. WHO names the caller, which may
            % start when the window is free or held by itself only.
            arguments
                app
                who (1,1) string = ""
            end
            if app.BusyOwner ~= "" && app.BusyOwner ~= who
                article = "A";
                if app.BusyOwner == "ensemble"
                    article = "An";
                end
                % A fit and a replay have no Cancel.
                advice = "Cancel it or wait for it to end.";
                if any(app.BusyOwner == ["fit" "replay"])
                    advice = "Wait for it to end.";
                end
                error("phasecont:app:busy", "%s %s is going. %s", ...
                    article, app.BusyOwner, advice);
            end
        end

        function claimBusy(app, owner)
            % Take the one Busy flag for OWNER ("run", "ensemble", "fit"
            % or "replay"): disable the controls that a running job must
            % not meet (the editor, the plane controls, the parameter and
            % slice tables, the Points list, the Run, Ensemble and Fit
            % tabs, the LaTeX tab and the toolbar buttons) and give them
            % back at releaseBusy. The panel of the owner handles its own
            % Cancel button. A second owner is phasecont:app:busy.
            if isempty(app.Figure) || ~isvalid(app.Figure) || ~isfield(app.Ui, "Main")
                return
            end
            if app.BusyOwner == owner
                return
            end
            app.requireIdle();
            app.BusyOwner = owner;
            app.disableForBusy(owner);
        end

        function releaseBusy(app, owner)
            % Give the Busy flag back. Nothing happens when OWNER does not
            % hold it, so one panel cannot release another's flag.
            if ~isvalid(app) || app.BusyOwner ~= owner
                % A window that is gone has nothing to give back.
                return
            end
            app.BusyOwner = "";
            h = app.BusyHandles;
            vals = app.BusyValues;
            app.BusyHandles = gobjects(0, 1);
            app.BusyValues = strings(0, 1);
            for k = 1:numel(h)
                if isvalid(h(k))
                    h(k).Enable = char(vals(k));
                end
            end
        end
    end

    properties (Access = private, Transient)
        % True while the action of a key goes, so a second press waits.
        Keying (1,1) logical = false
    end

    methods (Hidden)
        function onKey(app, ev)
            % The keys of the window (Keys and mouse in the class help). EV
            % has Key and Modifier, as the event of WindowKeyPressFcn has.
            % A key acts as a click on its button: what is typed into a box
            % is taken first. A key that cannot work now says why.
            key = lower(string(ev.Key));
            held = lower(string(ev.Modifier));
            ctrl = any(held == "control" | held == "command");
            shift = any(held == "shift");
            if any(held == "alt")
                return
            end
            if ctrl && ~shift && any(key == ["s" "o" "return"])
                what = key;
            elseif ~ctrl && ~shift && key == "f5"
                what = "f5";
            elseif ~ctrl && key == "f8"
                what = "f8";
                if shift
                    what = "shift+f8";
                end
            else
                return
            end
            if app.Keying || app.Asking || isempty(app.Figure) || ~isvalid(app.Figure)
                return
            end
            app.Keying = true;
            done = onCleanup(@() app.keyDone());
            try
                app.actKey(what);
            catch err
                if isvalid(app) && ~isempty(app.Figure) && isvalid(app.Figure)
                    app.sayError(err);
                end
            end
        end
    end

    methods (Access = private)
        function keyDone(app)
            if isvalid(app)
                app.Keying = false;
            end
        end

        function leaveButton(app)
            % MATLAB presses the button that has the keyboard for Enter also
            % with Ctrl held, and before the window hears of the Enter. So a
            % button that was clicked gives the keyboard back to the window,
            % and Ctrl+Enter then checks and presses nothing beside it.
            fig = app.Figure;
            if app.Asking || isempty(fig) || ~isvalid(fig) || string(fig.Visible) ~= "on"
                return
            end
            if phasecont.app.Studio.pressedByEnter(fig.CurrentObject)
                focus(fig);
            end
        end

        function actKey(app, what)
            names = struct("s", "Ctrl+S", "o", "Ctrl+O", "return", "Ctrl+Enter", ...
                "f5", "F5");
            held = app.holdRuns();
            if app.Busy
                app.setStatus("A run is going, so the key does nothing. Wait for it " ...
                    + "to end, or press Cancel.");
                return
            end
            clear held
            plane = app.Plane;
            if ~isempty(plane) && ~isvalid(plane)
                plane = [];
            end
            if any(what == ["f8" "shift+f8"])
                if isempty(plane)
                    app.setStatus("There is no phase plane yet. Open a model first.");
                elseif what == "f8"
                    plane.removeLastRun();
                else
                    plane.restoreRemovedRuns();
                end
                return
            end
            app.takeTyped();
            if ~isvalid(app) || isempty(app.Figure) || ~isvalid(app.Figure) ...
                    || app.Asking || app.Busy
                return
            end
            latex = app.Ui.ViewTabs.SelectedTab == app.Panels.LaTeX;
            name = names.(what);
            none = "";
            switch what
                case "s"
                    if latex
                        b = findall(app.Panels.LaTeX, "Tag", "pc-latex-save");
                    else
                        b = app.Ui.SaveSession;
                        none = "there is nothing to save yet. Open a model first.";
                    end
                case "o"
                    if latex
                        b = findall(app.Panels.LaTeX, "Tag", "pc-latex-open");
                    else
                        b = app.Ui.OpenSession;
                        none = "this window cannot open a file.";
                    end
                case "return"
                    b = findall(app.Panels.Model, "Tag", "pc-editor-check");
                    none = "this window has no model editor, so there is nothing to check.";
                    if latex
                        b = gobjects(0);
                        none = "Check is on the Workspace tab.";
                    end
                case "f5"
                    b = findall(app.Panels.Plane, "Tag", "pc-run-initial");
                    none = "there is nothing to run yet. Open a model first.";
                    if ~isempty(b) && string(b(1).Tooltip) ~= "" && app.Model.IsDelay
                        none = string(b(1).Tooltip);
                    end
                    if latex
                        b = gobjects(0);
                        none = "Run is on the Workspace tab.";
                    end
            end
            if isempty(b) || ~isvalid(b(1)) || b(1).Enable == "off"
                if none == ""
                    none = "this cannot work now.";
                end
                app.setStatus(name + ": " + none);
                return
            end
            press = b(1).ButtonPushedFcn;
            press(b(1), []);
        end

        function takeTyped(app)
            % A box takes what is typed into it when the keyboard leaves it,
            % and a key of the window comes before that. So the keyboard goes
            % to the Theme list for the time the text needs, about 0.2 s, and
            % then back. (The plot and a label cannot take the keyboard.) A
            % hidden window holds nothing that was typed.
            fig = app.Figure;
            if string(fig.Visible) ~= "on"
                return
            end
            box = fig.CurrentObject;
            % A button or a list holds no typed text and keeps the keyboard.
            if ~phasecont.app.Studio.holdsTypedText(box)
                return
            end
            before = held(box);
            focus(app.Ui.ThemeBox);
            wait = tic;
            while toc(wait) < 0.5 && isvalid(app) && isvalid(box) && isequaln(held(box), before)
                pause(0.02);
            end
            if isvalid(app) && isvalid(box) && box.Visible == "on" && box.Enable == "on"
                focus(box);
            end
        end
    end

    methods (Static, Hidden)
        function tf = pressedByEnter(control)
            % True for a control that Enter presses while it has the keyboard.
            tf = ~isempty(control) && isvalid(control) ...
                && (isa(control, "matlab.ui.control.Button") ...
                || isa(control, "matlab.ui.control.StateButton"));
        end

        function tf = holdsTypedText(control)
            % True for a control that takes typed text when the keyboard
            % leaves it.
            tf = ~isempty(control) && isvalid(control) ...
                && (isa(control, "matlab.ui.control.EditField") ...
                || isa(control, "matlab.ui.control.NumericEditField") ...
                || isa(control, "matlab.ui.control.Spinner") ...
                || isa(control, "matlab.ui.control.TextArea") ...
                || isa(control, "matlab.ui.control.Table") ...
                || (isa(control, "matlab.ui.control.DropDown") && control.Editable == "on"));
        end

        function savedPicture(fig)
            % A window read from a .fig file has no live app behind it.
            % Every control but the close button says so.
            said = 'This window is a saved picture. Open Studio again with phasecont.app.Studio.';
            line = findall(fig, "Tag", "pc-status");
            if isscalar(line)
                say = @(~, ~) set(line, "Text", said);
                line.Text = said;
            else
                say = @(~, ~) uialert(fig, said, "Saved picture");
            end
            acts = ["ButtonPushedFcn" "ValueChangedFcn" "SelectionChangedFcn" ...
                "CellEditCallback" "CellSelectionCallback" "MenuSelectedFcn" ...
                "ClickedFcn" "DoubleClickedFcn" "ButtonDownFcn" "ImageClickedFcn" ...
                "DisplayDataChangedFcn"];
            % These fire by themselves, so they are emptied.
            moves = ["ValueChangingFcn" "SizeChangedFcn" "ThemeChangedFcn" ...
                "WindowButtonDownFcn" "WindowButtonMotionFcn" "WindowButtonUpFcn" ...
                "KeyPressFcn" "KeyReleaseFcn" "WindowKeyPressFcn" ...
                "WindowKeyReleaseFcn" "WindowScrollWheelFcn" "ContextMenuOpeningFcn"];
            for one = reshape(findall(fig), 1, [])
                for name = acts
                    if isprop(one, name) && ~isempty(one.(name))
                        one.(name) = say;
                    end
                end
                for name = moves
                    if isprop(one, name) && ~isempty(one.(name))
                        one.(name) = '';
                    end
                end
            end
        end

        function position = openingPosition(screen)
            % Where a window opens on a screen of the size SCREEN (the
            % ScreenSize of groot): 1450 by 850 at (60, 60), lower and
            % smaller where the screen has no room for it with the title
            % bar above and the task bar below. At 1450 pixels the diagram
            % stands beside the plane (applyLayout).
            edge = 10;
            taskBar = 48;
            titleBar = 40;
            w = max(400, min(1450, screen(3) - 2 * edge));
            h = max(300, min(850, screen(4) - taskBar - titleBar));
            x = min(60, max(edge, screen(3) - w - edge));
            y = min(60, max(taskBar, screen(4) - h - titleBar));
            position = [x y w h];
        end
    end

    methods (Access = private)
        function placeColumns(app, narrow, fold)
            % Each column stands beside the plane or, in a window too narrow
            % for it, in a tab of its own: the Model column and the side
            % column by the bits of FOLD, the diagram and runs with NARROW.
            ui = app.Ui;
            cols = {ui.LeftCol, ui.SideCol, ui.RightCol};
            tabs = [ui.ModelViewTab, ui.PointsTab, ui.DiagTab];
            homes = {ui.Main, ui.MidCol, ui.Main};
            out = [bitand(fold, app.LeftFold) > 0, ...
                bitand(fold, app.SideFold) > 0, narrow];
            if isequal(out, [cols{1}.Parent == tabs(1), ...
                    cols{2}.Parent == tabs(2), cols{3}.Parent == tabs(3)])
                return
            end
            selected = ui.ViewTabs.SelectedTab;
            if any(selected == tabs(~out))
                % The tab that goes must not hand the view to another one.
                selected = ui.WorkTab;
                ui.ViewTabs.SelectedTab = selected;
            end
            % With no model yet the plane is empty, and the boxes that a
            % model is typed into must not go out of sight.
            if out(1) && cols{1}.Parent ~= tabs(1) && selected == ui.WorkTab ...
                    && isempty(app.Model) && ismember("Model", app.Live)
                selected = tabs(1);
            end
            for k = 1:3
                if out(k) && cols{k}.Parent ~= tabs(k)
                    tabs(k).Parent = ui.ViewTabs;
                    cols{k}.Parent = tabs(k);
                elseif ~out(k) && cols{k}.Parent == tabs(k)
                    cols{k}.Parent = homes{k};
                    cols{k}.Layout.Column = k;
                    tabs(k).Parent = [];
                end
            end
            order = [ui.WorkTab, tabs(out), app.Panels.LaTeX];
            ui.ViewTabs.Children = order(:);
            if selected ~= ui.WorkTab
                % MATLAB moves the selection at its next drawnow after the
                % tabs are reordered.
                drawnow;
                if isvalid(app) && isvalid(app.Figure)
                    ui.ViewTabs.SelectedTab = selected;
                end
            end
        end

        function sayTooSmall(app, small)
            % The status line says it while the window is below what can be
            % laid out, and then says again what it said before.
            said = "The window is too small to show all of Studio. Make it larger.";
            held = app.holdRuns(); %#ok<NASGU>
            if small && app.Status ~= said
                app.StatusBefore = app.Status;
                app.setStatus(said);
            elseif ~small && app.Status == said
                app.setStatus(app.StatusBefore);
            end
        end

        function [pp, removed] = replacePlane(app, m, stay)
            % Delete the plane, make M the model of the window and open the
            % plane on it. REMOVED is the number of runs of the user that
            % went with the old plane. A model the plane cannot show raises;
            % with a plane open, before anything is removed.
            removed = 0;
            if ~isempty(app.Plane) && isvalid(app.Plane)
                % The plane and the diagram that stand must not go for a
                % model that is then refused. The plane refuses only a map
                % with one variable that uses t: ask it first, in a hidden
                % window of its own.
                if isscalar(m.Variables) && m.IsMap && ~m.Autonomous
                    delete(phasecont.app.PhasePlane(m, Visible = "off"));
                end
                removed = app.Plane.userRunCount();
                delete(app.Plane);
            end
            app.setModel(m);
            try
                pp = phasecont.app.PhasePlane(m, Studio = app);
            catch err
                app.reportRemoved(removed);
                rethrow(err);
            end
            if nargin < 3 || ~stay
                app.show("Plane");
            end
        end

        function disableForBusy(app, owner)
            roots = [app.Panels.Model, app.Panels.Parameters, app.Panels.Slice, ...
                app.Panels.Points, app.Panels.LaTeX, app.Ui.PlaneGrid, app.Ui.SideTabs];
            % The run tabs other than the owner's own.
            for tab = ["Run" "Ensemble" "Fit"]
                if lower(tab) ~= owner
                    roots(end+1) = app.Panels.(tab); %#ok<AGROW>
                end
            end
            h = findall(roots, "-property", "Enable");
            keep = false(size(h));
            for k = 1:numel(h)
                keep(k) = ~isa(h(k), "matlab.ui.control.UIAxes") ...
                    && ~isa(h(k), "matlab.ui.control.Label");
            end
            h = [h(keep); app.Ui.OpenSession; app.Ui.SaveSession; ...
                app.Ui.Replay; app.Ui.ExportLatex; app.Ui.CopyScript; app.Ui.Examples];
            if owner ~= "run"
                % A run greys the diagram's Clear button itself.
                h = [h(:); app.Ui.DiagramClear];
            end
            h = h(:);
            vals = strings(numel(h), 1);
            for k = 1:numel(h)
                vals(k) = string(h(k).Enable);
                h(k).Enable = "off";
            end
                app.BusyHandles = h;
                app.BusyValues = vals;
        end

        function reportRemoved(app, n)
            % Say in the status line that a new model took the place of the
            % old one and the runs of the old model went with it.
            text = app.removedText(n);
            if text ~= ""
                app.setStatus(text);
            end
        end

        function text = removedText(app, n)
            % The sentences on the N runs that went with the old model and
            % on what its panels dropped, or "".
            note = app.takeDropNote();
            if n == 0
                text = strip(note);
                return
            end
            if n == 1
                noun = "1 run (trajectory or equilibrium)";
            else
                noun = n + " runs (trajectories and equilibria)";
            end
            text = "The new model replaced the old one. Removed " + noun + ...
                " of the old model." + note;
        end

        function fitToolbar(app, w)
            % The row of the buttons needs 760 pixels, the menu Examples and
            % recent up to 170 more, and some room for the name of the model.
            % Below 1180 pixels the buttons are narrower, so that the name
            % stays whole. Below 940 the word beside the Theme menu goes into
            % its tooltip too, so that the menu stays in the window. Where
            % even that row has no room for the examples menu, it is left out.
            bar = app.Ui.Bar;
            if w < 940
                menu = min(150, max(0, w - 600));
                if menu < 70
                    menu = 0;
                end
                bar.ColumnSpacing = 6;
                bar.ColumnWidth = {50, 92, 56, 92, 104, menu, "1x", 0, 72};
            elseif w < 1180
                bar.ColumnSpacing = 8;
                bar.ColumnWidth = {64, 100, 64, 100, 112, ...
                    min(160, max(120, w - 890)), "1x", 60, 100};
            else
                bar.ColumnSpacing = 10;
                bar.ColumnWidth = {80, 120, 80, 110, 120, min(170, w - 820), "1x", 60, 110};
            end
        end

        function tf = canOpenModels(app)
            % True when a model can be opened in this window.
            tf = app.planeAutoOpens() || ismember("Model", app.Live);
        end

        function keepRecent(app, list)
            store = app.recentStore();
            if isempty(store)
                return
            end
            try
                store(cellstr(list));
            catch err
                app.setStatus("The list of recent files was not kept: " + string(err.message));
            end
            app.fillExamples();
        end

        function onExamples(app, box)
            choice = string(box.Value);
            box.Value = '';
            if choice == ""
                return
            end
            try
                if choice == "clear"
                    app.keepRecent(strings(0, 1));
                    app.setStatus("Cleared the list of recent files.");
                elseif startsWith(choice, "example:")
                    app.openExample(double(extractAfter(choice, "example:")));
                else
                    file = extractAfter(choice, "recent:");
                    if ~isfile(file)
                        list = app.recentFiles();
                        app.keepRecent(list(~samePath(list, file)));
                        [~, name, ext] = fileparts(file);
                        app.setStatus(name + ext + " is no longer there, so it was " ...
                            + "taken off the list of recent files.");
                        return
                    end
                    app.openPicked(file);
                end
            catch err
                app.sayError(err);
            end
        end

        function updateToolbar(app)
            if ~isfield(app.Ui, "OpenSession")
                return
            end
            if ~isempty(app.Editor) && app.planeAutoOpens()
                app.Ui.OpenSession.Tooltip = ['Open a session file, or a model file ' ...
                    '(.ode, .xml, .sbml, .m). Key: Ctrl+O.'];
            elseif app.planeAutoOpens()
                app.Ui.OpenSession.Tooltip = 'Open a session file (runs and branches). Key: Ctrl+O.';
            end
            live = ~isempty(app.Plane) && isvalid(app.Plane);
            app.Ui.OpenSession.Enable = matlab.lang.OnOffSwitchState(app.planeAutoOpens());
            app.Ui.SaveSession.Enable = matlab.lang.OnOffSwitchState(live);
            app.Ui.Replay.Enable = matlab.lang.OnOffSwitchState(live);
            app.Ui.ExportLatex.Enable = matlab.lang.OnOffSwitchState(live);
            app.Ui.CopyScript.Enable = matlab.lang.OnOffSwitchState(live);
        end

        function onOpenSession(app)
            if isempty(app.Editor)
                [f, d] = app.GetFile("*.json", "Open session");
            else
                [f, d] = app.GetFile({'*.json;*.ode;*.xml;*.sbml;*.m', ...
                    'Sessions and models (*.json, *.ode, *.xml, *.sbml, *.m)'}, ...
                    'Open session or model');
            end
            figure(app.Figure);
            if isequal(f, 0)
                return
            end
            try
                app.openAsked(fullfile(d, f));
            catch err
                if isvalid(app)
                    app.setStatus(string(err.message));
                end
            end
        end

        function gone = modelGone(app)
            % True when the model of the window was deleted, which the
            % status line then says.
            gone = ~isempty(app.Model) && ~isvalid(app.Model);
            if gone
                app.setStatus("The model of this window was deleted. Open a model to go on.");
            end
        end

        function onCopyScript(app)
            if app.modelGone()
                return
            end
            try
                app.copyScript();
            catch err
                app.sayError(err);
            end
        end

        function onReplay(app)
            [f, d] = uigetfile("*.json", "Replay session");
            figure(app.Figure);
            if isequal(f, 0)
                return
            end
            try
                app.replaySession(fullfile(d, f));
            catch err
                app.sayError(err);
            end
        end

        function sayError(app, err)
            % The message of a failed button in the status line, unless the
            % window was closed while it worked.
            if isvalid(app)
                app.setStatus(string(err.message));
            end
        end

        function onExportLatex(app)
            if app.modelGone()
                return
            end
            try
                if ~app.readyToExport()
                    return
                end
            catch err
                app.setStatus(string(err.message));
                return
            end
            [f, d] = uiputfile("*.tex", "Export LaTeX", "phasecont.tex");
            figure(app.Figure);
            if isequal(f, 0)
                return
            end
            try
                app.exportAsked(fullfile(d, f));
            catch err
                app.sayError(err);
            end
        end

        function onSaveSession(app)
            if app.modelGone()
                return
            end
            [f, d] = app.PutFile("*.json", "Save session", "session.pcsession.json");
            figure(app.Figure);
            if isequal(f, 0)
                return
            end
            try
                app.saveSession(fullfile(d, f));
            catch err
                app.sayError(err);
            end
        end

        function onClose(app, fig)
            % The close button of the window FIG. delete(app) never asks.
            if ~phasecont.internal.sessionMark(app.Mark)
                % A window read from a file, as savefig writes it: only a
                % picture, which closes. Only a figure is deleted: delete of
                % a text would remove a file.
                if nargin > 1 && isa(fig, "matlab.ui.Figure")
                    delete(fig);
                end
                return
            end
            try
                going = "";
                if ~isempty(app.Runner) && isvalid(app.Runner) && logical(app.Figure.Visible)
                    going = app.Runner.runGoing();
                end
                if going ~= ""
                    % One question, for the run and the branches together.
                    text = going + " is still going. Close the window and discard it?";
                    if app.Runner.unsaved()
                        text = going + " is still going, and the diagram has branches that " ...
                            + "are not in a saved session. Close the window and discard them all?";
                    end
                    if ~app.askDiscard("A run is going", text)
                        return
                    end
                elseif ~app.mayDiscard("The diagram has branches that are not in a saved session. " ...
                        + "Close the window and discard them?")
                    return
                end
                if isvalid(app) && ~app.mayDiscardText("The LaTeX tab holds text that is " ...
                        + "not saved. Close the window and discard it?")
                    return
                end
            catch err
                if isvalid(app)
                    app.setStatus(string(err.message));
                end
                return
            end
            if isvalid(app)
                delete(app);
            end
        end

        function tf = askDiscard(app, title, message)
            % The question Discard / Cancel with MESSAGE; false while another
            % question is open. Nobody can answer in a batch run.
            if app.Asking
                tf = false;
                return
            end
            app.Asking = true;
            done = onCleanup(@() app.answered());
            tf = true;
            if ~isempty(app.Confirm)
                tf = app.Confirm(app.Figure, message);
            elseif ~batchStartupOptionUsed
                app.comeToFront();
                choice = uiconfirm(app.Figure, message, title, ...
                    Options = ["Discard" "Cancel"], DefaultOption = "Cancel", ...
                    CancelOption = "Cancel", Icon = "warning");
                tf = strcmp(choice, "Discard");
            end
        end

        function answered(app)
            if isvalid(app)
                app.Asking = false;
            end
        end

        function showTabAgain(app)
            if isvalid(app)
                app.KeepTab = false;
            end
        end

        function h = parameterRoom(app)
            % Pixel height of the Parameters box: a row for each parameter of
            % the model in the plane, at least 150 and at most 0.35 of the
            % window, so that the model above keeps its lines.
            h = 150;
            if ~isempty(app.Model) && isvalid(app.Model) && ~isempty(app.Plane) && isvalid(app.Plane)
                % The title, the paddings and the header take 61 px.
                h = max(150, min(61 + 23 * numel(app.Model.Parameters), ...
                    round(0.35 * app.Figure.Position(4))));
            end
        end

        function fitParameters(app)
            if isfield(app.Ui, "LeftCol")
                app.Ui.LeftCol.RowHeight{2} = app.parameterRoom();
            end
        end

        function fitRightColumn(app, beside, wide)
            % The diagram stands above the run tabs, or with BESIDE left of
            % them; WIDE is the width of their tab then.
            col = app.Ui.RightCol;
            tabs = app.Ui.RunTabs;
            % Under 340 pixels the menus of the Run tab cut their words.
            beside = beside && wide >= 580;
            if beside
                tabs.Layout.Row = 1;
                tabs.Layout.Column = 2;
                col.RowHeight = {"1x"};
                % The Ensemble tab needs about 420 pixels for its menus;
                % the diagram keeps 400 before the tabs get more than 340.
                col.ColumnWidth = {"1x", min(420, max(340, wide - 400))};
                col.ColumnSpacing = 6;
            else
                tabs.Layout.Column = 1;
                tabs.Layout.Row = 2;
                col.ColumnWidth = {"1x"};
                col.RowHeight = {"1x", 250};
            end
            % The tool row above a diagram beside the tabs can be narrow. Its
            % full form needs 376 pixels for a whole hint, the form without
            % "y axis" needs 304; with less the hint is left out.
            tools = app.Ui.DiagramVar.Parent;
            room = Inf;
            if beside
                room = wide - col.ColumnWidth{2} - col.ColumnSpacing;
            end
            if room < 304
                tools.ColumnWidth = {0, 0, 0, 72, 92, 52, 0};
            elseif room < 376
                tools.ColumnWidth = {0, 0, 0, 72, 92, 52, "1x"};
            else
                tools.ColumnWidth = {0, 0, "fit", 88, 104, 56, "1x"};
            end
        end

        function requireWindow(app)
            if isempty(app.Figure) || ~isvalid(app.Figure)
                error("phasecont:app:closed", "The Studio window is closed.");
            end
        end

        function buildUi(app, visible)
            position = [60 60 1400 850];
            if visible == "on"
                position = phasecont.app.Studio.openingPosition(get(groot, "ScreenSize"));
            end
            fig = uifigure(Visible = visible, Name = "PhaseCont Studio", ...
                Position = position, Tag = "pc-studio");
            fig.CloseRequestFcn = @(src, ~) app.onClose(src);
            fig.AutoResizeChildren = "off";
            fig.SizeChangedFcn = @(~, ~) app.applyLayout();
            fig.WindowKeyPressFcn = @(~, ev) app.onKey(ev);
            try
                addlistener(fig, "WindowMouseRelease", @(~, ~) app.leaveButton());
            catch
                % Without the event, which is not documented, a button that was
                % clicked keeps the keyboard.
            end
            app.Figure = fig;
            app.AutoTheme = string(fig.Theme.BaseColorStyle);
            if isprop(fig, "ThemeChangedFcn")
                % Colors taken from the axes are fixed when a line is drawn.
                fig.ThemeChangedFcn = @(~, ~) app.onFigureTheme();
            end

            root = uigridlayout(fig, [3 1]);
            root.RowHeight = {36, "1x", 30};
            root.Padding = [6 6 6 6];
            root.RowSpacing = 6;
            app.buildToolbar(root);

            views = uitabgroup(root, Tag = "pc-view-tabs");
            views.Layout.Row = 2;
            work = uitab(views, Title = "Workspace", Tag = "pc-view-workspace");
            latex = uitab(views, Title = "LaTeX", Tag = "pc-panel-LaTeX");
            app.Ui.ViewTabs = views;
            app.Ui.WorkTab = work;
            app.Panels.LaTeX = latex;
            app.note(latex, app.latexNote());
            % The right column moves into this tab when the window is narrow.
            diag = uitab(views, Title = "Diagram and runs", Tag = "pc-view-diagram");
            app.Ui.DiagTab = diag;
            % The other columns move into these when it is narrower still.
            app.Ui.ModelViewTab = uitab(views, Title = "Model", Tag = "pc-view-model");
            app.Ui.PointsTab = uitab(views, Title = "Points", Tag = "pc-view-points");

            main = uigridlayout(work, [1 3]);
            app.Ui.Main = main;
            main.ColumnWidth = {340, "1x", 400};
            main.Padding = [0 0 0 0];
            main.ColumnSpacing = 6;
            app.buildLeft(main);
            app.buildMiddle(main);
            app.buildRight(main);
            diag.Parent = [];
            app.Ui.ModelViewTab.Parent = [];
            app.Ui.PointsTab.Parent = [];

            statusRow = uigridlayout(root, [1 1]);
            statusRow.Layout.Row = 3;
            statusRow.Padding = [4 0 4 0];
            app.Ui.StatusLabel = uilabel(statusRow, Text = "", Tag = "pc-status", ...
                HorizontalAlignment = "left");
            app.applyLayout();
            app.updateToolbar();
            % A window that savefig wrote and openfig reads is a picture:
            % its controls say so. Text, as for a popped-out plot: a handle
            % would keep the folder of this toolbox.
            fig.CreateFcn = 'try, phasecont.app.Studio.savedPicture(gcbo); catch, end';
        end

        function buildToolbar(app, root)
            bar = uigridlayout(root, [1 9]);
            bar.Layout.Row = 1;
            bar.ColumnWidth = {80, 120, 80, 110, 120, 170, "1x", 60, 110};
            bar.Padding = [0 0 0 0];
            app.Ui.Bar = bar;
            tips = ["Open a session file (runs and branches). Key: Ctrl+O." ...
                "Save the runs of the plane and the branches of the diagram as a session. Key: Ctrl+S." ...
                "Run the runs of a session file again and compare" "Export the diagram as LaTeX" ...
                "Copy MATLAB code that repeats the plane runs and the branches of the diagram"];
            names = ["Open" "Save session" "Replay" "Export LaTeX" "Copy as script"];
            if ~app.planeAutoOpens()
                tips(1) = "This window cannot open a file. Type phasecont.app.Studio for one that can.";
            end
            for k = 1:5
                b = uibutton(bar, Text = names(k), Enable = "off", Tooltip = char(tips(k)));
                b.Layout.Column = k;
                b.Tag = "pc-tool-" + lower(replace(names(k), " ", "-"));
                if k == 1
                    b.ButtonPushedFcn = @(~, ~) app.onOpenSession();
                    app.Ui.OpenSession = b;
                elseif k == 2
                    b.ButtonPushedFcn = @(~, ~) app.onSaveSession();
                    app.Ui.SaveSession = b;
                elseif k == 3
                    b.ButtonPushedFcn = @(~, ~) app.onReplay();
                    app.Ui.Replay = b;
                elseif k == 4
                    b.ButtonPushedFcn = @(~, ~) app.onExportLatex();
                    app.Ui.ExportLatex = b;
                else
                    b.ButtonPushedFcn = @(~, ~) app.onCopyScript();
                    app.Ui.CopyScript = b;
                end
            end
            tip = "Open an example model, or a file you opened before. The window " ...
                + "keeps the last eight files in your MATLAB preferences.";
            if ~app.canOpenModels()
                tip = "This window cannot open a model. Type phasecont.app.Studio " ...
                    + "for one that can.";
            end
            app.Ui.Examples = uidropdown(bar, Items = {'Examples and recent'}, ...
                ItemsData = {''}, Tag = "pc-tool-examples", ...
                Enable = matlab.lang.OnOffSwitchState(app.canOpenModels()), ...
                Tooltip = char(tip), ValueChangedFcn = @(src, ~) app.onExamples(src));
            app.Ui.Examples.Layout.Column = 6;
            app.fillExamples();
            app.Ui.ModelLabel = uilabel(bar, Text = "Model: none", Tag = "pc-model-name");
            app.Ui.ModelLabel.Layout.Column = 7;
            lbl = uilabel(bar, Text = "Theme", HorizontalAlignment = "right");
            lbl.Layout.Column = 8;
            app.Ui.ThemeBox = uidropdown(bar, Items = {'Auto', 'Light', 'Dark'}, ...
                Value = 'Auto', Tag = "pc-theme", ...
                Tooltip = "Theme of the window", ...
                ValueChangedFcn = @(src, ~) app.onTheme(src));
            app.Ui.ThemeBox.Layout.Column = 9;
        end

        function buildLeft(app, main)
            col = uigridlayout(main, [3 1]);
            col.Layout.Column = 1;
            app.Ui.LeftCol = col;
            col.RowHeight = {"1x", 150, 90};
            col.Padding = [0 0 0 0];
            col.RowSpacing = 6;
            model = uipanel(col, Title = "Model", Tag = "pc-panel-Model");
            model.Layout.Row = 1;
            % Rows: the tabs, the buttons, the diagnostics, the status. The
            % editor sizes the last three when it is built.
            mg = uigridlayout(model, [4 1]);
            mg.Padding = [4 4 4 4];
            mg.RowSpacing = 4;
            mg.RowHeight = {"1x", 0, 0, 0};
            tabs = uitabgroup(mg, Tag = "pc-model-tabs");
            tabs.Layout.Row = 1;
            host = struct();
            for name = ["Equations" "Table" "Source"]
                tab = uitab(tabs, Title = char(name));
                app.note(tab, app.modelNote(name));
                host.(name) = tab;
            end
            app.Ui.ModelTabs = tabs;
            app.Ui.ModelGrid = mg;
            app.Panels.Model = model;
            app.Ui.ModelTabHosts = host;
            app.Panels.Parameters = app.titledPanel(col, 2, "Parameters", ...
                "One row per parameter: value and a field to edit it.");
            app.Panels.Slice = app.titledPanel(col, 3, "Slice", ...
                "Values of the states that are not plotted (more than two states).");
        end

        function buildMiddle(app, main)
            col = uigridlayout(main, [1 2]);
            col.Layout.Column = 2;
            app.Ui.MidCol = col;
            col.ColumnWidth = {"1x", 240};
            col.Padding = [0 0 0 0];
            col.ColumnSpacing = 6;
            plane = uipanel(col, Title = "Plane", Tag = "pc-panel-Plane");
            plane.Layout.Column = 1;
            % Column 1 is the controls of the plane. Column 2 holds, top to
            % bottom, the buttons, the sliders and the case bar, the plot
            % tabs and the start strip; the plane fills all but the case bar
            % when it is built.
            g = uigridlayout(plane, [4 2]);
            g.ColumnWidth = {0, "1x"};
            g.RowHeight = {0, 0, "1x", 0};
            g.Padding = [4 4 4 4];
            g.ColumnSpacing = 4;
            g.RowSpacing = 2;
            area = uigridlayout(g, [2 1], Padding = [0 0 0 0], RowSpacing = 2, ...
                Tag = "pc-plane-controls");
            area.Layout.Row = 2;
            area.Layout.Column = 2;
            area.RowHeight = {0, 0};
            host = uigridlayout(area, [1 1], Padding = [0 0 0 0], RowSpacing = 2);
            host.Layout.Row = 1;
            app.Ui.SliderArea = area;
            app.Ui.SliderHost = host;
            app.CaseBar = phasecont.app.CaseBar(area, @() app.caseValues(), ...
                @(v) app.chooseCase(v), @(t) app.caseStatus(t));
            app.CaseBar.Panel.Layout.Row = 2;
            app.CaseBar.HeightChangedFcn = @(~) app.fitCases();
            app.CaseBar.SetChosenFcn = @(k) app.chooseSet(k);
            tabs = uitabgroup(g, Tag = "pc-plane-tabs");
            tabs.Layout.Row = 3;
            tabs.Layout.Column = 2;
            strip = uigridlayout(g, [1 1], Padding = [0 0 0 0], Tag = "pc-plane-strip");
            strip.Layout.Row = 4;
            strip.Layout.Column = 2;
            app.Ui.PlaneStrip = strip;
            t2 = uitab(tabs, Title = "2D");
            t3 = uitab(tabs, Title = "3D");
            app.Ui.PlaneTimeTab = uitab(tabs, Title = "Time");
            app.Ui.PlaneGrid = g;
            app.Ui.PlaneTabs = tabs;
            app.Ui.Plane2Tab = t2;
            app.Ui.Plane3Tab = t3;
            app.Panels.Plane = plane;
            side = uigridlayout(col, [2 1], Padding = [0 0 0 0], RowSpacing = 6);
            side.Layout.Column = 2;
            side.RowHeight = {"1x", 150};
            app.Ui.SideCol = side;
            sideTabs = uitabgroup(side, Tag = "pc-side-tabs");
            sideTabs.Layout.Row = 1;
            app.Ui.SideTabs = sideTabs;
            app.Ui.SideTD = uitab(sideTabs, Title = "T-D", Tag = "pc-side-td");
            app.Ui.SideOrbit = uitab(sideTabs, Title = "Closed orbits", Tag = "pc-side-orbit");
            app.Panels.Points = app.titledPanel(side, 2, "Points", ...
                "Equilibria in the window, with their type and eigenvalues.");
            app.buildPlanePlaceholders();
        end

        function clearPlaneGrid(app)
            % Remove what a plane built beside, above and under the plot
            % tabs: its control column, the buttons, the slider rows and the
            % start strip. The case bar is the window's and stays.
            kids = app.Ui.PlaneGrid.Children;
            keep = kids == app.Ui.PlaneTabs | kids == app.Ui.PlaneStrip ...
                | kids == app.Ui.SliderArea;
            delete(kids(~keep));
            delete(app.Ui.PlaneStrip.Children);
            delete(app.Ui.SliderHost.Children);
            app.Ui.PlaneGrid.RowHeight = {0, 0, "1x", 0};
            app.SliderHeight = 0;
            app.fitCases();
        end

        function fitCases(app)
            % The height of the slider area: the slider rows, and under them
            % the case bar while a plane shows a model with parameters or
            % with set blocks.
            if isempty(app.CaseBar) || ~isvalid(app.CaseBar) || ~isfield(app.Ui, "SliderArea") ...
                    || ~isvalid(app.Ui.SliderArea)
                return
            end
            on = ~isempty(app.Plane) && isvalid(app.Plane) && ~isempty(app.Model) ...
                && isvalid(app.Model) && ~(isempty(app.Model.Parameters) && isempty(app.Model.Sets));
            app.CaseBar.Panel.Visible = on;
            bar = 0;
            if on
                bar = app.CaseBar.Height;
            end
            slider = app.SliderHeight;
            app.Ui.SliderArea.RowHeight = {slider, bar};
            total = slider + bar;
            if slider > 0 && bar > 0
                total = total + app.Ui.SliderArea.RowSpacing;
            end
            app.Ui.PlaneGrid.RowHeight{2} = total;
        end

        function v = caseValues(app)
            % The parameter values of the plane, for the case bar.
            v = struct();
            p = app.Plane;
            if ~isempty(p) && isvalid(p) && ~isempty(p.Model) && isvalid(p.Model)
                v = valuesOf(p.Model.Parameters, p.Params);
            end
        end

        function chooseCase(app, values)
            % A case of the bar was picked: its parameters are set in one go
            % and what is on screen is computed once.
            p = app.Plane;
            if isempty(p) || ~isvalid(p) || app.modelGone()
                return
            end
            try
                names = string(fieldnames(values)).';
                p.editParameters(names, cellfun(@(n) values.(n), cellstr(names)));
            catch err
                if isvalid(p)
                    p.say(string(err.message));
                end
            end
        end

        function chooseSet(app, k)
            % The button of the K-th set block of the file was pressed. As
            % XPPAUT does, it sets each parameter and each initial value that
            % the block names, and computes what is on screen once. An entry
            % without a number that XPPAUT reads, and any other name (an @
            % option, say), is left out and named in the status line.
            p = app.Plane;
            if isempty(p) || ~isvalid(p) || app.modelGone() || k > numel(p.Model.Sets)
                return
            end
            try
                m = p.Model;
                one = m.Sets(k);
                names = reshape(one.Values.Name, 1, []);
                values = reshape(one.Values.Value, 1, []);
                read = isfinite(values);
                isPar = read & ismember(names, m.Parameters);
                isVar = read & ~isPar & ismember(names, m.Variables);
                [vars, at] = unique(names(isVar), "last");
                starts = values(isVar);
                starts = starts(at);
                if ~isempty(vars)
                    p.setStarts(vars, starts, any(isPar));
                end
                [pars, at] = unique(names(isPar), "last");
                new = values(isPar);
                new = new(at);
                after = "";
                if ~isempty(pars)
                    p.editParameters(pars, new);
                    if ~isvalid(app) || ~isvalid(p)
                        return
                    end
                    % The sentences of the plane after its list of values:
                    % what it computed again.
                    list = strjoin(compose("%s = %.6g", pars(:), new(:)), ", ") + ".";
                    if startsWith(p.Status, list)
                        after = extractAfter(p.Status, strlength(list));
                    end
                end
                set = strings(1, 0);
                if ~isempty(pars)
                    set(end+1) = strjoin(compose("%s = %.6g", pars(:), new(:)), ", ");
                end
                if ~isempty(vars)
                    set(end+1) = "start values " ...
                        + strjoin(compose("%s = %.6g", vars(:), starts(:)), ", ");
                end
                if isempty(set)
                    said = "The set " + one.Name + " changes nothing in this model.";
                else
                    said = "Set " + one.Name + " of the file: " + strjoin(set, "; ") + ".";
                end
                other = names(read & ~isPar & ~isVar);
                if ~isempty(other)
                    said = said + " Left out, being no parameter or variable: " ...
                        + strjoin(other, ", ") + ".";
                end
                unread = names(~read);
                if ~isempty(unread)
                    said = said + " Left out, XPPAUT reading no number there: " ...
                        + strjoin(unread, ", ") + ".";
                end
                said = said + after;
                p.say(said);
                app.setStatus(said);
            catch err
                if isvalid(p)
                    p.say(string(err.message));
                end
                if isvalid(app)
                    app.sayError(err);
                end
            end
        end

        function caseStatus(app, text)
            % The status line of the plane, or of the window without one.
            if isempty(app.Figure) || ~isvalid(app.Figure) || app.modelGone()
                return
            end
            if ~isempty(app.Plane) && isvalid(app.Plane)
                % A case is a struct of the parameter values, so a name that
                % MATLAB keeps for itself has no field in it.
                names = app.Plane.Model.Parameters;
                lost = names(~arrayfun(@isvarname, names));
                if ~isempty(lost)
                    text = text + " A MATLAB keyword cannot name a value of a case, " ...
                        + "so these are not stored: " + strjoin(lost, ", ") + ".";
                end
                app.Plane.say(text);
            end
            app.setStatus(text);
        end

        function buildPlanePlaceholders(app)
            % The empty axes of the plane before a model is set, and the
            % notes of the panels that the plane fills.
            app.clearPlaneGrid();
            ui = app.Ui;
            delete(ui.Plane2Tab.Children);
            delete(ui.Plane3Tab.Children);
            delete(ui.PlaneTimeTab.Children);
            % A note and no axes: the Time tab makes its axes when a plane
            % first shows it.
            app.note(ui.PlaneTimeTab, "The variables of the runs against time are drawn here.");
            [ui.PlaneAxes2, ui.Plane2Grid] = app.emptyAxes(ui.Plane2Tab, "x", "y", "Phase plane (2D)");
            if all(ismember(["Model" "Plane"], app.Live))
                app.buildFirstSteps(ui.Plane2Grid);
            end
            [ui.PlaneAxes3, ui.Plane3Grid] = app.emptyAxes(ui.Plane3Tab, "x", "y", "Phase space (3D)");
            view(ui.PlaneAxes3, 3);
            zlabel(ui.PlaneAxes3, "z");
            ui.PlaneGrid.ColumnWidth = {0, "1x"};
            app.Ui = ui;
            delete(ui.SideTD.Children);
            delete(ui.SideOrbit.Children);
            app.note(ui.SideTD, "The trace and determinant of the points are drawn here.");
            app.note(ui.SideOrbit, "The checks for closed orbits are here.");
            notes = struct(Parameters = "One row per parameter: value and a field to edit it.", ...
                Slice = "Values of the states that are not plotted (more than two states).", ...
                Points = "Equilibria in the window, with their type and eigenvalues.");
            for n = ["Parameters" "Slice" "Points"]
                p = app.Panels.(n);
                if isempty(p.Children)
                    app.note(p, notes.(n));
                end
            end
        end

        function buildFirstSteps(app, grid)
            % A card under the empty plane of a window that has no model:
            % what to do first, and two buttons that do it.
            grid.RowHeight = {"1x", "fit"};
            card = uigridlayout(grid, [2 3], Padding = [4 4 4 4], ...
                RowSpacing = 6, ColumnSpacing = 8, Tag = "pc-first-steps");
            card.Layout.Row = 2;
            card.Layout.Column = 1;
            card.RowHeight = {"fit", 26};
            card.ColumnWidth = {110, 110, "1x"};
            text = uilabel(card, WordWrap = "on", Text = ...
                ("First steps: 1. Type an equation on the Equations tab, or open an example. " ...
                + "2. Press Check. 3. Click in the plot to start a run. " ...
                + "4. Press Diagram beside a parameter slider."));
            text.Layout.Row = 1;
            text.Layout.Column = [1 3];
            b = uibutton(card, Text = "Open example", Tag = "pc-first-example", ...
                Tooltip = "Opens the van der Pol example; more are under Examples and recent.", ...
                ButtonPushedFcn = @(~, ~) app.onFirstExample());
            b.Layout.Row = 2;
            b.Layout.Column = 1;
            b = uibutton(card, Text = "Open file", Tag = "pc-first-file", ...
                Tooltip = "Opens a model file (.ode, .xml, .sbml or .m).", ...
                ButtonPushedFcn = @(~, ~) app.onFirstFile());
            b.Layout.Row = 2;
            b.Layout.Column = 2;
        end

        function onFirstExample(app)
            try
                app.openExample(1);
            catch err
                app.sayError(err);
            end
        end

        function onFirstFile(app)
            if ~isempty(app.Editor) && isvalid(app.Editor)
                app.Editor.chooseFile();
            end
        end

        function buildRight(app, main)
            col = uigridlayout(main, [2 1]);
            col.Layout.Column = 3;
            app.Ui.RightCol = col;
            col.RowHeight = {"1x", 250};
            col.Padding = [0 0 0 0];
            col.RowSpacing = 6;
            dia = uipanel(col, Title = "Diagram", Tag = "pc-panel-Diagram");
            dia.Layout.Row = 1;
            % Rows: the tools, the axes and the key of the line styles, which
            % the Run panel shows when the diagram has branches.
            g = uigridlayout(dia, [3 1]);
            g.Padding = [4 4 4 4];
            g.RowSpacing = 4;
            g.RowHeight = {24, "1x", 0};
            % The row above the axes: the variable on the y axis, Clear and
            % a hint. The Run panel fills them in when it is built.
            tb = uigridlayout(g, [1 7]);
            tb.Layout.Row = 1;
            tb.Padding = [0 0 0 0];
            tb.ColumnSpacing = 6;
            % The last column holds the hint; at its narrowest in the wide
            % layout it still shows "Click a point".
            tb.ColumnWidth = {0, 0, "fit", 88, 104, 56, "1x"};
            % Two empty columns first: the older tests find the plane controls by
            % (row, column) over the whole window.
            yl = uilabel(tb, Text = "y axis", HorizontalAlignment = "right");
            yl.Layout.Column = 3;
            app.Ui.DiagramVar = uidropdown(tb, Items = {'-'}, Enable = "off", ...
                Tag = "pc-diagram-var", Tooltip = "Variable or norm drawn against the free parameter");
            app.Ui.DiagramClear = uibutton(tb, Text = "Clear", Enable = "off", ...
                Tag = "pc-diagram-clear", Tooltip = "Remove the branches from the diagram");
            app.Ui.DiagramHint = uilabel(tb, Text = '', Tag = "pc-diagram-hint", ...
                HorizontalAlignment = "left");
            app.Ui.DiagramView = uidropdown(tb, Items = {'Branches'}, ItemsData = {'branches'}, ...
                Value = 'branches', Enable = "off", Tag = "pc-diagram-view", ...
                Tooltip = "Branches of one parameter, or the parameter plane of a curve");
            app.Ui.DiagramVar.Layout.Column = 4;
            app.Ui.DiagramView.Layout.Column = 5;
            app.Ui.DiagramClear.Layout.Column = 6;
            app.Ui.DiagramHint.Layout.Column = 7;
            app.Ui.DiagramGrid = g;
            app.Ui.DiagramAxes = app.emptyAxes(g, "parameter", "state", "Bifurcation diagram");
            app.Ui.DiagramAxes.Layout.Row = 2;
            % A tool of MATLAB left on would take the clicks of the diagram.
            app.Ui.DiagramAxes.Toolbar.Visible = "off";
            % The key sits in a grid of its own behind three empty columns:
            % the older tests find a label of the plane controls by (row,
            % column) over the whole window.
            kg = uigridlayout(g, [1 4]);
            kg.Layout.Row = 3;
            kg.Padding = [0 0 0 0];
            kg.ColumnSpacing = 0;
            kg.ColumnWidth = {0, 0, 0, "1x"};
            app.Ui.DiagramKey = uilabel(kg, Text = '', Tag = "pc-diagram-key", ...
                HorizontalAlignment = "center", Visible = "off");
            app.Ui.DiagramKey.Layout.Column = 4;
            app.Panels.Diagram = dia;
            tabs = uitabgroup(col, Tag = "pc-run-tabs");
            tabs.Layout.Row = 2;
            notes = struct( ...
                Run = "Start, cancel and watch a continuation run.", ...
                Ensemble = "Parameter sweeps and basin maps, on the CPU or a GPU.", ...
                Fit = "Fit parameters of the model to data.");
            for name = ["Run" "Ensemble" "Fit"]
                tab = uitab(tabs, Title = char(name), Tag = "pc-panel-" + name);
                app.note(tab, notes.(name));
                app.Panels.(name) = tab;
            end
            app.Ui.RunTabs = tabs;
        end

        function ax = diagramAxes(app)
            % The axes of the diagram, made again when they were deleted
            % (only the Command Window can do that).
            if ~isgraphics(app.Ui.DiagramAxes)
                app.Ui.DiagramAxes = app.emptyAxes(app.Ui.DiagramGrid, "parameter", ...
                    "state", "Bifurcation diagram");
                app.Ui.DiagramAxes.Layout.Row = 2;
            end
            ax = app.Ui.DiagramAxes;
        end

        function text = modelNote(app, tab)
            % The text of the Model tab TAB while it has no editor. A window
            % that is opened without the editor says how to get one.
            if ismember("Model", app.Live)
                text = "The " + lower(tab) + " editor of the model goes here.";
            else
                text = "This window has no equations editor. " ...
                    + "Type phasecont.app.Studio for a window with one.";
            end
        end

        function text = latexNote(app)
            % The same for the LaTeX tab.
            if ismember("LaTeX", app.Live)
                text = "The LaTeX studio goes here.";
            else
                text = "This window has no LaTeX editor. " ...
                    + "Type phasecont.app.Studio for a window with one.";
            end
        end

        function p = titledPanel(app, parent, row, title, text)
            p = uipanel(parent, Title = char(title), Tag = "pc-panel-" + title);
            p.Layout.Row = row;
            app.note(p, text);
        end

        function note(~, parent, text)
            g = uigridlayout(parent, [1 1]);
            g.Padding = [8 8 8 8];
            uilabel(g, Text = char(text), WordWrap = "on", ...
                VerticalAlignment = "top", Tag = "pc-note");
        end

        function [ax, host] = emptyAxes(~, parent, xl, yl, ttl)
            host = parent;
            if isa(parent, "matlab.ui.container.Tab")
                % A bare axes in a tab keeps its default size; a grid fills the tab.
                host = uigridlayout(parent, [1 1], Padding = [4 4 4 4]);
            end
            ax = uiaxes(host, Box = "on");
            xlabel(ax, xl);
            ylabel(ax, yl);
            title(ax, ttl);
            grid(ax, "on");
        end

        function onTheme(app, src)
            mode = lower(string(src.Value));
            try
                app.setTheme(mode);
            catch err
                if isvalid(app)
                    app.setStatus(string(err.message));
                end
            end
        end
    end
end

function text = failedRuns(res)
% Which runs of a replay did not pass, and why: " Failed: run 2 (EP), it
% stops for another reason.", or "". RES is what replay returns.
text = "";
failed = find(~[res.Pass]);
if isempty(failed)
    return
end
parts = strings(1, 0);
for k = failed(1:min(3, end))
    r = res(k);
    name = string(r.Type);
    if name == ""
        name = string(r.Kind);
    end
    if isempty(r.Rows.Stored)
        why = "it could not be run again (see the Command Window)";
    elseif ~isequal(r.Rows.Stored, r.Rows.New)
        why = "it has another number of points";
    elseif ~r.LabelsMatch
        why = "its special points differ";
    elseif ~r.StopMatch
        why = "it stops for another reason";
    elseif all(r.Rows.Stored == 0)
        % A run cancelled before its first point.
        why = "it stored no points to compare";
    else
        why = sprintf("its numbers differ by %.2g", r.MaxRelDiff);
    end
    parts(end+1) = sprintf("run %d (%s), %s", k, name, why); %#ok<AGROW>
end
if numel(failed) > numel(parts)
    parts(end+1) = sprintf("%d more", numel(failed) - numel(parts));
end
text = " Failed: " + strjoin(parts, "; ") + ".";
end

function text = setTip(one)
% The tooltip of the button of a set block: its entries as they are written.
entries = strjoin(one.Values.Name + " = " + one.Values.Text, ", ");
if isempty(one.Values.Name)
    entries = "nothing";
elseif strlength(entries) > 200
    entries = extractBefore(entries, 198) + "...";
end
text = "A set block of the model file: " + entries + ". A press sets these values; " ...
    + "the button is not saved with a session.";
end

function v = valuesOf(names, values)
% The parameter values as a struct, the form of the case bar.
v = struct();
for k = 1:numel(names)
    if isvarname(names(k))
        v.(names(k)) = values(k);
    end
end
end

function folder = examplesFolder()
% toolbox/examples, in the repository and in an installed toolbox.
folder = string(fullfile(fileparts(fileparts(fileparts(mfilename("fullpath")))), "examples"));
end

function tf = isModelFile(file)
% True for the file types that the model editor opens.
[~, ~, ext] = fileparts(file);
tf = any(lower(ext) == [".ode" ".xml" ".sbml" ".m"]);
end

function tf = samePath(a, b)
% Which of A name the same file as B; Windows ignores case.
if ispc
    tf = strcmpi(a, b);
else
    tf = strcmp(a, b);
end
end

function list = recentPreference(list)
% The recent files in the MATLAB preferences of the user: LIST =
% recentPreference() reads them, recentPreference(LIST) writes them.
if nargin == 0
    % getpref with a default would write the preference: a window that
    % only opens writes nothing.
    list = {};
    if ispref("PhaseCont", "recent")
        list = getpref("PhaseCont", "recent");
    end
else
    setpref("PhaseCont", "recent", list);
    list = {};
end
end

function tf = hasError(d)
% True when the diagnostics D hold more than warnings of the parser.
tf = ~isempty(d) && any(string({d.Id}) ~= "phasecont:model:parseWarning");
end

function tf = startsOtherThanObject(file)
% True when the first character of FILE that is not blank is not "{", which
% every session file starts with. False when the file cannot be read.
tf = false;
fid = fopen(file, "r");
if fid < 0
    return
end
bytes = fread(fid, 4096, "*uint8").';
fclose(fid);
if numel(bytes) >= 3 && isequal(bytes(1:3), uint8([239 187 191]))
    bytes = bytes(4:end);
end
at = find(~ismember(bytes, uint8([9 10 13 32])), 1);
tf = ~isempty(at) && bytes(at) ~= uint8('{');
end

function v = held(box)
% What a box holds, or [] for a thing that holds nothing.
v = [];
if isempty(box) || ~isvalid(box)
    return
end
if isprop(box, "Value")
    v = box.Value;
elseif isprop(box, "Data")
    v = box.Data;
end
end
