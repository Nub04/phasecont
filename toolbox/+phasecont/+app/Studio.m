classdef Studio < handle
    % PhaseCont Studio: one window for the model, the phase plane, the
    % bifurcation diagram, runs, ensembles and fits.
    %
    %   app = phasecont.app.Studio
    %   app = phasecont.app.Studio(Visible = "off")
    %   app = phasecont.app.Studio(Theme = "dark")
    %   app = phasecont.app.Studio(Model = m)
    %   app = phasecont.app.Studio(Live = "Model")
    %
    % The window holds the model editor, the phase plane (2D and 3D) and the
    % LaTeX studio (docs/SPEC.md, section "PhaseCont Studio"). Each of them
    % is the class of the same name, built into a panel of this window:
    % phasecont.app.ModelEditor, phasecont.app.PhasePlane and
    % phasecont.app.LatexStudio. A model that one panel loads is the model of
    % all: when the editor checks a model, the plane opens on it. The panels
    % that are not built yet (Diagram, Run, Ensemble, Fit) hold a note.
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
    %   middle  Plane (controls, tabs 2D and 3D), Points
    %   right   Diagram, and a tab group with Run, Ensemble and Fit
    %
    % Theme. "light" and "dark" set the figure Theme. "auto" sets the theme
    % the figure had when Studio opened, which is the one MATLAB picked
    % from its own appearance setting. MATLAB has no value that follows the
    % setting afterwards, so a change of that setting while Studio is open
    % needs a new choice here.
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
    %
    % Methods: openModel, show, setTheme, setStatus, delete. The window
    % closes with the close button or delete(app); both free the figure and
    % every panel in it.

    properties (SetAccess = private)
        Figure matlab.ui.Figure
        Theme (1,1) string = "auto"
        Panels (1,1) struct = struct()
        Status (1,1) string = ""
        Model phasecont.Model {mustBeScalarOrEmpty} = phasecont.Model.empty
        Editor = []
        Plane = []
        Latex = []
    end

    properties (Constant)
        % Layout order of the panels, with the title each one shows.
        PanelNames = ["Model" "Parameters" "Slice" "Plane" "Points" ...
            "Diagram" "Run" "Ensemble" "Fit" "LaTeX"]
    end

    properties (Dependent, SetAccess = private)
        ActiveTheme
    end

    properties (Access = private)
        Ui = struct()
        AutoTheme (1,1) string = "light"
        Live (1,:) string = string.empty(1, 0)
    end

    methods
        function app = Studio(options)
            arguments
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
                options.Theme (1,1) string {mustBeMember(options.Theme, ["auto" "light" "dark"])} = "auto"
                options.Live string {mustBeMember(options.Live, ["Model" "Plane" "LaTeX"])} = ["Model" "Plane" "LaTeX"]
                options.Model phasecont.Model {mustBeScalarOrEmpty} = phasecont.Model.empty
            end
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
                if ~isempty(options.Model)
                    app.openModel(options.Model);
                end
            catch err
                delete(app);
                rethrow(err);
            end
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
            % A model the plane cannot show (one state, say) raises the
            % error of phasecont.app.PhasePlane, and the plane stays empty.
            arguments
                app
                m (1,1) phasecont.Model
            end
            app.requireWindow();
            if ~isempty(app.Plane) && isvalid(app.Plane)
                delete(app.Plane);
            end
            app.setModel(m);
            pp = phasecont.app.PhasePlane(m, Studio = app);
            app.show("Plane");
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
            app.Ui.ViewTabs.SelectedTab = app.Ui.WorkTab;
            if any(name == ["Run" "Ensemble" "Fit"])
                app.Ui.RunTabs.SelectedTab = app.Panels.(name);
            end
        end

        function setTheme(app, mode)
            % setTheme(app, "auto" | "light" | "dark")
            arguments
                app
                mode (1,1) string {mustBeMember(mode, ["auto" "light" "dark"])}
            end
            app.requireWindow();
            if mode == "auto"
                app.Figure.Theme = app.AutoTheme;
            else
                app.Figure.Theme = mode;
            end
            app.Theme = mode;
            app.Ui.ThemeBox.Value = char(upper(extractBefore(mode, 2)) + extractAfter(mode, 1));
        end

        function setStatus(app, text)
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
            % Free the panels and the figure. Safe to call twice and from
            % the close callback.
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
                case "Plane"
                    delete(ui.Plane2Grid.Children);
                    delete(ui.Plane3Grid.Children);
                    delete(app.Panels.Parameters.Children);
                    delete(app.Panels.Slice.Children);
                    delete(app.Panels.Points.Children);
                    ui.PlaneAxes2 = [];
                    ui.PlaneAxes3 = [];
                    app.Ui = ui;
                    host = struct(Panel = app.Panels.Plane, Grid = ui.PlaneGrid, ...
                        Tabs = ui.PlaneTabs, Tab2D = ui.Plane2Grid, Tab3D = ui.Plane3Grid, ...
                        Parameters = app.Panels.Parameters, Slice = app.Panels.Slice, ...
                        Points = app.Panels.Points);
                    app.Plane = obj;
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
                        app.note(app.Ui.ModelTabHosts.(t), "The " + lower(t) + " editor of the model goes here.");
                    end
                    app.Ui.ModelGrid.RowHeight = {"1x", 0, 0, 0};
                case "Plane"
                    if ~isequal(app.Plane, obj)
                        return
                    end
                    app.Plane = [];
                    delete(app.Panels.Parameters.Children);
                    delete(app.Panels.Slice.Children);
                    delete(app.Panels.Points.Children);
                    app.buildPlanePlaceholders();
                case "LaTeX"
                    if ~isequal(app.Latex, obj)
                        return
                    end
                    app.Latex = [];
                    delete(app.Panels.LaTeX.Children);
                    app.note(app.Panels.LaTeX, "The LaTeX studio goes here.");
            end
        end

        function unregister(app, name, obj)
            % Forget OBJ as the live panel NAME, without touching the window.
            % The panel calls this when it deletes the whole Studio.
            switch name
                case "Model"
                    if isequal(app.Editor, obj), app.Editor = []; end
                case "Plane"
                    if isequal(app.Plane, obj), app.Plane = []; end
                case "LaTeX"
                    if isequal(app.Latex, obj), app.Latex = []; end
            end
        end

        function setModel(app, m)
            % Record M as the model of the window and show its name.
            app.Model = m;
            [~, nm, ext] = fileparts(m.File);
            app.Ui.ModelLabel.Text = char("Model: " + nm + ext);
        end

        function setPlaneGridWidth(app, w)
            app.Ui.PlaneGrid.ColumnWidth = {w, "1x"};
        end

        function tf = planeAutoOpens(app)
            % True when the editor's Check opens the plane by itself.
            tf = ismember("Plane", app.Live);
        end

        function onFigureTheme(app)
            % Fired by the figure when its theme changes.
            if ~isempty(app.Plane) && isvalid(app.Plane)
                app.Plane.refreshTheme();
            end
        end
    end

    methods (Access = private)
        function requireWindow(app)
            if isempty(app.Figure) || ~isvalid(app.Figure)
                error("phasecont:app:closed", "The Studio window is closed.");
            end
        end

        function buildUi(app, visible)
            fig = uifigure(Visible = visible, Name = "PhaseCont Studio", ...
                Position = [60 60 1400 850], Tag = "pc-studio");
            fig.CloseRequestFcn = @(~, ~) delete(app);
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
            app.note(latex, "The LaTeX studio goes here.");

            main = uigridlayout(work, [1 3]);
            main.ColumnWidth = {340, "1x", 400};
            main.Padding = [0 0 0 0];
            main.ColumnSpacing = 6;
            app.buildLeft(main);
            app.buildMiddle(main);
            app.buildRight(main);

            statusRow = uigridlayout(root, [1 1]);
            statusRow.Layout.Row = 3;
            statusRow.Padding = [4 0 4 0];
            app.Ui.StatusLabel = uilabel(statusRow, Text = "", Tag = "pc-status", ...
                HorizontalAlignment = "left");
        end

        function buildToolbar(app, root)
            bar = uigridlayout(root, [1 7]);
            bar.Layout.Row = 1;
            bar.ColumnWidth = {80, 120, 80, 110, "1x", 60, 110};
            bar.Padding = [0 0 0 0];
            tips = ["Open a model or a session" "Save the items as a session" ...
                "Replay a session" "Export the diagram as LaTeX"];
            names = ["Open" "Save session" "Replay" "Export LaTeX"];
            for k = 1:4
                b = uibutton(bar, Text = names(k), Enable = "off", Tooltip = char(tips(k) + " (not built yet)"));
                b.Layout.Column = k;
                b.Tag = "pc-tool-" + lower(replace(names(k), " ", "-"));
            end
            app.Ui.ModelLabel = uilabel(bar, Text = "Model: none", Tag = "pc-model-name");
            app.Ui.ModelLabel.Layout.Column = 5;
            lbl = uilabel(bar, Text = "Theme", HorizontalAlignment = "right");
            lbl.Layout.Column = 6;
            app.Ui.ThemeBox = uidropdown(bar, Items = {'Auto', 'Light', 'Dark'}, ...
                Value = 'Auto', Tag = "pc-theme", ...
                ValueChangedFcn = @(src, ~) app.onTheme(src));
            app.Ui.ThemeBox.Layout.Column = 7;
        end

        function buildLeft(app, main)
            col = uigridlayout(main, [3 1]);
            col.Layout.Column = 1;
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
                app.note(tab, "The " + lower(name) + " editor of the model goes here.");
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
            col = uigridlayout(main, [2 1]);
            col.Layout.Column = 2;
            col.RowHeight = {"3x", "1x"};
            col.Padding = [0 0 0 0];
            col.RowSpacing = 6;
            plane = uipanel(col, Title = "Plane", Tag = "pc-panel-Plane");
            plane.Layout.Row = 1;
            % Column 1 is the controls of the plane, which are built with it.
            g = uigridlayout(plane, [1 2]);
            g.ColumnWidth = {0, "1x"};
            g.Padding = [4 4 4 4];
            g.ColumnSpacing = 4;
            tabs = uitabgroup(g, Tag = "pc-plane-tabs");
            tabs.Layout.Column = 2;
            t2 = uitab(tabs, Title = "2D");
            t3 = uitab(tabs, Title = "3D");
            app.Ui.PlaneGrid = g;
            app.Ui.PlaneTabs = tabs;
            app.Ui.Plane2Tab = t2;
            app.Ui.Plane3Tab = t3;
            app.Panels.Plane = plane;
            app.Panels.Points = app.titledPanel(col, 2, "Points", ...
                "Equilibria in the window, with their type and eigenvalues.");
            app.buildPlanePlaceholders();
        end

        function buildPlanePlaceholders(app)
            % The empty axes of the plane before a model is set, and the
            % notes of the panels that the plane fills.
            ui = app.Ui;
            delete(ui.Plane2Tab.Children);
            delete(ui.Plane3Tab.Children);
            [ui.PlaneAxes2, ui.Plane2Grid] = app.emptyAxes(ui.Plane2Tab, "x", "y", "Phase plane (2D)");
            [ui.PlaneAxes3, ui.Plane3Grid] = app.emptyAxes(ui.Plane3Tab, "x", "y", "Phase space (3D)");
            view(ui.PlaneAxes3, 3);
            zlabel(ui.PlaneAxes3, "z");
            ui.PlaneGrid.ColumnWidth = {0, "1x"};
            app.Ui = ui;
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

        function buildRight(app, main)
            col = uigridlayout(main, [2 1]);
            col.Layout.Column = 3;
            col.RowHeight = {"1x", 250};
            col.Padding = [0 0 0 0];
            col.RowSpacing = 6;
            dia = uipanel(col, Title = "Diagram", Tag = "pc-panel-Diagram");
            dia.Layout.Row = 1;
            g = uigridlayout(dia, [1 1]);
            g.Padding = [4 4 4 4];
            app.Ui.DiagramAxes = app.emptyAxes(g, "parameter", "state", "Bifurcation diagram");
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
