classdef Studio < handle
    % PhaseCont Studio: one window for the model, the phase plane, the
    % bifurcation diagram, runs, ensembles and fits.
    %
    %   app = phasecont.app.Studio
    %   app = phasecont.app.Studio(Visible = "off")
    %   app = phasecont.app.Studio(Theme = "dark")
    %
    % This is the shell (docs/SPEC.md, section "PhaseCont Studio"). It
    % builds the layout and the theme switch. Every panel holds a title and
    % a note that says what it will show; the numerics come with the later
    % milestones and each button will call one public function of the
    % toolbox.
    %
    % Layout. A toolbar on top, three columns, a status line at the bottom.
    %   left    Model (tabs Equations, Table, Source), Parameters, Slice
    %   middle  Plane (tabs 2D and 3D), Points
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
    %
    % Methods: setTheme, setStatus, delete. The window closes with the
    % close button or delete(app); both free the figure.

    properties (SetAccess = private)
        Figure matlab.ui.Figure
        Theme (1,1) string = "auto"
        Panels (1,1) struct = struct()
        Status (1,1) string = ""
    end

    properties (Constant)
        % Layout order of the panels, with the title each one shows.
        PanelNames = ["Model" "Parameters" "Slice" "Plane" "Points" ...
            "Diagram" "Run" "Ensemble" "Fit"]
    end

    properties (Dependent, SetAccess = private)
        ActiveTheme
    end

    properties (Access = private)
        Ui = struct()
        AutoTheme (1,1) string = "light"
    end

    methods
        function app = Studio(options)
            arguments
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
                options.Theme (1,1) string {mustBeMember(options.Theme, ["auto" "light" "dark"])} = "auto"
            end
            app.buildUi(options.Visible);
            app.setTheme(options.Theme);
            app.setStatus("Studio is a shell: the panels are empty.");
        end

        function t = get.ActiveTheme(app)
            if isempty(app.Figure) || ~isvalid(app.Figure)
                t = "";
            else
                t = string(app.Figure.Theme.BaseColorStyle);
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
            % Free the figure. Safe to call twice and from the close callback.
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

            root = uigridlayout(fig, [3 1]);
            root.RowHeight = {36, "1x", 30};
            root.Padding = [6 6 6 6];
            root.RowSpacing = 6;
            app.buildToolbar(root);

            main = uigridlayout(root, [1 3]);
            main.Layout.Row = 2;
            main.ColumnWidth = {300, "1x", 400};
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
            mg = uigridlayout(model, [1 1]);
            mg.Padding = [4 4 4 4];
            tabs = uitabgroup(mg, Tag = "pc-model-tabs");
            host = struct();
            for name = ["Equations" "Table" "Source"]
                tab = uitab(tabs, Title = char(name));
                app.note(tab, "The " + lower(name) + " editor of the model goes here.");
                host.(name) = tab;
            end
            app.Ui.ModelTabs = tabs;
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
            g = uigridlayout(plane, [1 1]);
            g.Padding = [4 4 4 4];
            tabs = uitabgroup(g, Tag = "pc-plane-tabs");
            t2 = uitab(tabs, Title = "2D");
            t3 = uitab(tabs, Title = "3D");
            app.Ui.PlaneAxes2 = app.emptyAxes(t2, "x", "y", "Phase plane (2D)");
            app.Ui.PlaneAxes3 = app.emptyAxes(t3, "x", "y", "Phase space (3D)");
            view(app.Ui.PlaneAxes3, 3);
            zlabel(app.Ui.PlaneAxes3, "z");
            app.Ui.PlaneTabs = tabs;
            app.Panels.Plane = plane;
            app.Panels.Points = app.titledPanel(col, 2, "Points", ...
                "Equilibria in the window, with their type and eigenvalues.");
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

        function ax = emptyAxes(~, parent, xl, yl, ttl)
            if isa(parent, "matlab.ui.container.Tab")
                % A bare axes in a tab keeps its default size; a grid fills the tab.
                parent = uigridlayout(parent, [1 1], Padding = [4 4 4 4]);
            end
            ax = uiaxes(parent, Box = "on");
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
