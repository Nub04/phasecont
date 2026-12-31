classdef TimeView < handle
    % The Time tab of the phase plane in phasecont.app.Studio: the chosen
    % variables of every trajectory of the plane against t (on a map the
    % iterates as dots against n). The list beside the plot chooses the
    % variables (at first all, up to four). The aux quantities of the file
    % are in the list too, marked (aux); their values at the rows of a run
    % are computed when one is chosen. phasecont.app.PhasePlane builds
    % one for its window and calls refresh when its items change. The
    % contents are made the first time the tab is shown and are drawn only
    % while it is shown.
    %
    % Graphics tags: pc-time-axes, pc-time-vars (the list), pc-time-series
    % (one line per trajectory and variable, with the variable name in
    % UserData), pc-time-stop (the end of a run that stopped early),
    % pc-time-key (the lines of the legend), pc-time-empty and
    % pc-time-period (the line under the plot with the period of the last
    % run of an ODE with two or more variables). pc-time-equilibrium is a
    % line at a marked equilibrium of a one-variable model, solid when it is
    % stable and dashed when it is not. An ODE with one variable has its
    % slope field behind the curves (pc-time-field), which the check box
    % "Slope field" (pc-time-slopes) takes away. A fit of the Fit tab adds
    % pc-fit-time-path and pc-fit-time-data.

    properties (Constant, Access = private)
        % With two or more runs the variables differ by these.
        RunStyles = ["-" "--" ":" "-."]
        % The height of the row of the slope field box.
        FootHeight = 18
        % A period is shown when the run comes back to within this part of
        % its size, the floor of phasecont.internal.lastReturn.
        CloseEnough = 1e-3
        % The segments of the slope field along t and along x, and the part
        % of the distance to the next one that each is long.
        FieldColumns = 20
        FieldRows = 15
        FieldLength = 0.6
    end

    properties (Access = private)
        Plane
        Tab
        Ui (1,1) struct = struct()
        % The variables of the list, of the model they came from.
        Names (1,:) string = strings(1, 0)
        % The variables to choose when the list is filled next, those that
        % were chosen before an edit of the model.
        Wanted (1,:) string = strings(1, 0)
        % What the title of the plot says: the runs that stopped early, the
        % places [t y] of their marks, and whether the y limits cut a
        % blow-up.
        Stopped (1,1) double = 0
        Ends (:,2) double = zeros(0, 2)
        Cut (1,1) logical = false
        % True while draw sets the limits, which it does not follow.
        Drawing (1,1) logical = false
        % Whether lines are drawn at the equilibria in view, if there are any.
        Lines (1,1) logical = false
        % The limits [x y] that the title, the slope field and the lines
        % were last drawn for, NaN when MATLAB chose them.
        Shown (1,4) double = nan(1, 4)
        % The names of the list: the variables, then the aux quantities.
        All (1,:) string = strings(1, 0)
        % The runs whose aux columns are kept, and those columns.
        AuxRuns (1,:) cell = cell(1, 0)
        AuxValues (1,:) cell = cell(1, 0)
        % True while aux columns are computed, which lets callbacks in, and
        % whether one of them asked for a draw.
        Busy (1,1) logical = false
        Again (1,1) logical = false
    end

    methods (Hidden)
        function obj = TimeView(plane, tab)
            arguments
                plane (1,1) phasecont.app.PhasePlane
                tab (1,1) matlab.ui.container.Tab
            end
            obj.Plane = plane;
            obj.Tab = tab;
        end

        function show(obj)
            % Draw the runs of the plane, building the axes and the list
            % when this is the first time. The tab has been selected.
            obj.build();
            obj.draw();
        end

        function names = chosen(obj)
            % The variables that are chosen, or those still waiting to be.
            names = obj.Wanted;
            if isempty(names) && ~isempty(obj.Names) && isvalid(obj.Ui.List)
                names = reshape(string(obj.Ui.List.Value), 1, []);
            end
        end

        function choose(obj, names)
            % Choose NAMES, as far as the model has them, when the list is
            % filled next.
            obj.Wanted = names;
            obj.Names = strings(1, 0);
            obj.AuxRuns = cell(1, 0);
            obj.AuxValues = cell(1, 0);
        end

        function fig = popOut(obj)
            % Copy the time plot into a figure of its own and return it. The
            % copy is a snapshot, as the one of the plane is.
            obj.show();
            src = obj.Ui.Axes;
            window = obj.Plane.Figure;
            fig = figure(Name = "PhaseCont time plot (copy)", Tag = "pc-pop-out-figure", ...
                Visible = obj.Plane.popVisibility(), WindowStyle = "normal");
            if isprop(fig, "Theme") && isprop(window, "Theme")
                fig.Theme = window.Theme.BaseColorStyle;
            end
            ax = axes(fig, Box = "on");
            hold(ax, "on");
            kids = src.Children;
            % The first child is drawn last, and a new child goes to the front.
            for k = numel(kids):-1:1
                copyobj(kids(k), ax);
            end
            ax.XLim = src.XLim;
            ax.YLim = src.YLim;
            xlabel(ax, src.XLabel.String, Interpreter = "none");
            ylabel(ax, src.YLabel.String, Interpreter = "none");
            stop = string(src.Title.String);
            text = [obj.Plane.popTitle(); stop(stop ~= "")];
            title(ax, cellstr(text), Interpreter = "none");
            grid(ax, "on");
            keys = flip(findobj(ax, "Tag", "pc-time-key"));
            if ~isempty(keys)
                lg = legend(ax, keys, {keys.DisplayName}, Location = "northoutside", ...
                    Orientation = "horizontal", AutoUpdate = "off", Interpreter = "none");
                if ~isempty(src.Legend)
                    lg.Title.String = src.Legend.Title.String;
                end
            end
            hold(ax, "off");
            % With more runs the keys are in the ink of the theme: they follow
            % a later change of the theme of the copy.
            if isprop(fig, "ThemeChangedFcn")
                % From the figure: a saved and opened copy has other axes.
                fig.ThemeChangedFcn = @(f, ~) phasecont.app.TimeView.recolorPopped(f);
                % savefig does not keep ThemeChangedFcn: a figure opened
                % from its file sets it again, as PhasePlane.popOut does.
                again = 'try, phasecont.app.TimeView.recolorPopped(gcbo); catch, end';
                fig.CreateFcn = sprintf('set(gcbo, ''ThemeChangedFcn'', ''%s'')', again);
            end
        end

        function fitChanged(obj)
            % The fit of the Fit tab changed (PhasePlane.setFitSeries).
            if isfield(obj.Ui, "Axes") && isvalid(obj.Ui.Axes)
                delete(findobj(obj.Ui.Axes, "-regexp", "Tag", "^pc-fit-time-"));
            end
            obj.refresh();
        end

        function refresh(obj)
            % The runs of the plane changed: draw them when the tab is shown.
            if isvalid(obj.Tab) && obj.Tab.Parent.SelectedTab == obj.Tab
                obj.show();
            end
        end
    end

    methods (Static, Hidden)
        function recolorPopped(fig)
            % The theme of the popped out figure FIG changed: the keys that
            % are in the ink of the theme take the new one.
            for ax = reshape(findobj(fig, "Type", "axes"), 1, [])
                set(findobj(ax, "Tag", "pc-time-key", "-and", "UserData", true), ...
                    "Color", ax.XColor);
                set(findobj(ax, "Tag", "pc-time-equilibrium"), "Color", ax.XColor);
                set(findobj(ax, "Tag", "pc-time-equilibrium-word"), ...
                    "Color", ax.XColor, "BackgroundColor", ax.Color);
                set(findobj(ax, "Tag", "pc-time-empty"), "BackgroundColor", ax.Color);
            end
        end
    end

    methods (Access = private)
        function slopesChanged(obj)
            % The check box "Slope field".
            obj.draw();
            text = "The slope field is hidden.";
            if obj.Ui.Slopes.Value
                text = sprintf("The slope field is shown: short lines with the slope on a %d by %d grid.", ...
                    obj.FieldColumns, obj.FieldRows);
            end
            obj.Plane.say(text);
        end

        function drawn(obj)
            obj.Drawing = false;
            obj.Busy = false;
        end

        function limitsChanged(obj)
            % A zoom or pan: the title follows, and the slope field covers
            % what is now in view.
            if ~isvalid(obj.Plane) || ~isvalid(obj.Plane.Model)
                return
            end
            obj.retitle();
            if obj.Drawing || ~isfield(obj.Ui, "Axes") || ~isvalid(obj.Ui.Axes)
                return
            end
            ax = obj.Ui.Axes;
            obj.Shown = [ax.XLim ax.YLim];
            old = findobj(ax, "Tag", "pc-time-field");
            if ~isempty(old)
                delete(old);
                h = obj.drawField(ax.XLim, ax.YLim);
                uistack(h, "bottom");
            end
            if obj.Lines
                % Also when no line was in view before.
                delete(findobj(ax, "-regexp", "Tag", "^pc-time-equilibrium"));
                obj.drawEquilibria();
            end
        end

        function limitsSettled(obj)
            % A stored view that is restored sets the limits without a
            % PostSet event. The axes report it here, some time later, as
            % they report every change since they were last rendered. Only
            % limits that are fixed and that nothing was drawn for yet are
            % followed. What is drawn for them does not move fixed limits, so
            % this ends.
            if obj.Drawing || obj.Busy || ~isvalid(obj.Plane) ...
                    || ~isfield(obj.Ui, "Axes") || ~isvalid(obj.Ui.Axes)
                return
            end
            ax = obj.Ui.Axes;
            if ax.XLimMode == "manual" && ax.YLimMode == "manual" ...
                    && ~isequal([ax.XLim ax.YLim], obj.Shown)
                obj.limitsChanged();
            end
        end

        function modeChanged(obj)
            % A view that is taken back can leave the limits to MATLAB,
            % which computes them late and counts what is drawn for the
            % view: a plot with lines at equilibria is drawn whole instead,
            % also when only one of the two axes is taken back.
            if ~isvalid(obj.Plane) || ~isvalid(obj.Plane.Model)
                return
            end
            ax = obj.Ui.Axes;
            if ~obj.Drawing && ~obj.Busy && obj.Lines ...
                    && (ax.XLimMode == "auto" || ax.YLimMode == "auto")
                obj.draw();
            else
                obj.retitle();
            end
        end

        function [xr, yr] = fieldRange(obj, runs)
            % The limits of the plot with a slope field: the times of the
            % runs, or 0 to T, and their values with the equilibria, or the
            % x range of the window.
            p = obj.Plane;
            if isempty(runs)
                T = p.runTime();
                if isempty(T)
                    T = 1;
                end
                xr = [0 T];
                if p.Direction == "Backward"
                    xr = [-T 0];
                end
                yr = p.Window(1:2);
                return
            end
            t = cellfun(@(r) [min(r.T) max(r.T)], runs, UniformOutput = false);
            t = vertcat(t{:});
            xr = [min(t(:, 1)) max(t(:, 2))];
            if ~(xr(2) > xr(1))
                xr = xr(1) + [0 1];
            end
            yr = obj.cutLimits(runs, cellfun(@(r) r.X, runs, UniformOutput = false), 1);
            if ~isempty(yr)
                return
            end
            v = cellfun(@(r) r.X(:, 1), runs, UniformOutput = false);
            yr = obj.withMargin(vertcat(v{:}), p.lineEquilibria().');
        end

        function [xr, yr] = drawnRange(obj, runs, yr)
            % The limits of the plot of a one-variable model without a slope
            % field: those of the curves that are drawn and, when there is a
            % run, of the equilibria. YR is given when a blow-up is cut, else
            % []. MATLAB would compute them some time after the drawing.
            h = findobj(obj.Ui.Axes, "-regexp", "Tag", "^(pc-time-(series|stop)|pc-fit-time-.*)$");
            t = arrayfun(@(q) reshape(q.XData, [], 1), h, UniformOutput = false);
            v = arrayfun(@(q) reshape(q.YData, [], 1), h, UniformOutput = false);
            t = vertcat(t{:});
            v = vertcat(v{:});
            seen = isfinite(t) & isfinite(v);
            if ~any(seen)
                [xr, own] = obj.fieldRange(runs);
            else
                xr = [min(t(seen)) max(t(seen))];
                if ~(xr(2) > xr(1))
                    xr = xr(1) + [0 1];
                end
                at = zeros(0, 1);
                if ~isempty(runs)
                    at = obj.Plane.lineEquilibria().';
                end
                own = obj.withMargin(v(seen), at);
            end
            if isempty(yr)
                yr = own;
            end
        end

        function yr = withMargin(obj, v, at)
            % The range of the numbers V and the equilibria AT with room
            % above and below, or the x range of the window when there are
            % none. The search finds a multiple root of f with an error that
            % is about 1e-10 when f is written in factors, whatever the
            % window: when V is one value, an equilibrium within 1e-8 of it
            % (relative for large values) counts as the same.
            v = v(isfinite(v));
            if ~isempty(v) && obj.oneValue([min(v) max(v)])
                at = at(abs(at - v(1)) > 1e-8 * max(1, abs(v(1))));
            end
            v = [v; at];
            if isempty(v)
                yr = obj.Plane.Window(1:2);
                return
            end
            yr = [min(v) max(v)];
            yr = yr + obj.margin(yr) * [-1 1];
        end

        function d = margin(obj, yr)
            % The room above and below the values from YR(1) to YR(2).
            d = 0.08 * diff(yr);
            if obj.oneValue(yr)
                d = max(1, max(abs(yr))) / 2;
            end
        end

        function tf = oneValue(obj, yr)
            % Whether the values from YR(1) to YR(2) differ by rounding only.
            tf = ~(diff(yr) > 1e-12 * obj.sizeOf(yr));
        end

        function s = sizeOf(obj, v)
            % The size of the numbers V and of the x range of the window.
            s = max(abs([v obj.Plane.Window(1:2)]));
        end

        function [xr, yr] = holdFit(obj, xr, yr, fit, name, alone)
            % The limits XR and YR widened to the fitted curve and the data
            % of the variable NAME; those of the fit when it stands ALONE.
            t = [fit.T(:); fit.DataT(:)];
            v = [reshape(fit.X(1, :), [], 1); fit.Y(:, find(fit.Observe == name, 1))];
            v = v(isfinite(v));
            if alone
                xr = [min(t) max(t)];
                yr = [min(v) max(v)];
            end
            room = obj.margin([min([v; yr(:)]) max([v; yr(:)])]);
            if alone || min(v) < yr(1)
                yr(1) = min(v) - room;
            end
            if alone || max(v) > yr(2)
                yr(2) = max(v) + room;
            end
            xr = [min([xr(1); t]) max([xr(2); t])];
        end

        function h = drawField(obj, xr, yr)
            % Short lines with the slope of the solutions at the points of a
            % grid over [xr] by [yr]. They are as long in pixels as each
            % other; a point where f is not a number has none.
            p = obj.Plane;
            m = p.Model;
            ax = obj.Ui.Axes;
            nt = obj.FieldColumns;
            nx = obj.FieldRows;
            step = [diff(xr) / nt, diff(yr) / nx];
            t = xr(1) + ((1:nt) - 0.5) * step(1);
            u = yr(1) + ((1:nx).' - 0.5) * step(2);
            if m.Autonomous
                F = repmat(phasecont.internal.rhsGaps(m, u.', p.Params).', 1, nt);
            else
                F = zeros(nx, nt);
                % One call for each column, since rhs takes one time.
                for k = 1:nt
                    F(:, k) = phasecont.internal.rhsGaps(m, u.', p.Params, t(k)).';
                end
            end
            pix = ax.InnerPosition(3:4);
            if any(pix < 50)
                pix = [400 300];
            end
            per = pix ./ [diff(xr) diff(yr)];
            angle = atan2(per(2) * F, per(1) * ones(nx, nt));
            half = obj.FieldLength / 2 * min(pix ./ [nt nx]);
            hx = half * cos(angle) / per(1);
            hy = half * sin(angle) / per(2);
            [tc, uc] = meshgrid(t, u);
            keep = isfinite(angle);
            X = [tc(keep) - hx(keep), tc(keep) + hx(keep), nan(nnz(keep), 1)].';
            Y = [uc(keep) - hy(keep), uc(keep) + hy(keep), nan(nnz(keep), 1)].';
            h = line(ax, X(:), Y(:), Color = [0.55 0.55 0.55], LineWidth = 0.75, ...
                Tag = "pc-time-field", PickableParts = "none");
        end

        function showPeriod(obj)
            % The period of the last run of the plane, by the rule that
            % starts a limit cycle from a run (phasecont.internal.lastReturn).
            % An ODE with one variable has no periodic run, and a map and a
            % delay model have no line.
            p = obj.Plane;
            m = p.Model;
            label = obj.Ui.Period;
            shown = ~m.IsMap && ~m.IsDelay && numel(m.Variables) > 1;
            % The plot leaves the last row to the line of the period.
            rows = [1 4 - shown];
            if ~isequal(obj.Ui.Axes.Layout.Row, rows)
                obj.Ui.Axes.Layout.Row = rows;
            end
            label.Visible = shown;
            label.Text = '';
            label.Tooltip = '';
            obj.Ui.Grid.RowHeight{3} = obj.FootHeight * double(obj.Ui.Slopes.Visible);
            runs = p.ownRuns();
            if ~shown || isempty(runs)
                return
            end
            if ~m.Autonomous
                label.Text = 'No period is read: the model uses t.';
                return
            end
            if p.knobHeld()
                label.Text = 'Period of the last run: shown when the slider is let go.';
                return
            end
            forward = runs(cellfun(@(r) numel(r.T) > 1 && r.T(end) > r.T(1), runs));
            if isempty(forward)
                label.Text = 'No period is read from a backward run: set Direction to Forward.';
                return
            end
            tr = forward{end};
            if ~isempty(tr.Thin)
                label.Text = 'No period is read from a thinned run: run it again without Thin.';
                return
            end
            found = false;
            try
                [~, ~, r] = phasecont.internal.lastReturn(m, tr.T, tr.X, tr.P);
                found = isempty(r.Shorter) && r.Distance <= obj.CloseEnough * r.Size ...
                    && ~phasecont.internal.atRest(tr.T, tr.X, r.Period, r.Size);
            catch err
                % A run that never comes back, or that ends where f is zero.
                if ~startsWith(err.identifier, "phasecont:") && ~startsWith(err.identifier, "MATLAB:")
                    rethrow(err);
                end
            end
            if found
                label.Text = sprintf('Period of the last run: T = %.6g', r.Period);
                label.Tooltip = sprintf(['The run comes back to within %.2g of its size of ' ...
                    'its last point after this time.'], r.Distance / r.Size);
            else
                label.Text = 'Last run: no period found (it does not close on itself).';
                label.Tooltip = ['A period shows when the run comes back to its last point. ' ...
                    'A larger T lets it settle first.'];
            end
        end

        function drawEquilibria(obj)
            % A line at each marked equilibrium (fixed point) of a
            % one-variable model, solid when it is stable and dashed when it
            % is not, as the plane marks them, with the word of each on the
            % color of the axes, over the slope marks and under the curves.
            ax = obj.Ui.Axes;
            [values, stable, words] = obj.Plane.lineEquilibria(ax.YLim);
            styles = ["--" "-"];
            for k = 1:numel(values)
                h = yline(ax, values(k), styles(1 + stable(k)), Color = ax.XColor, ...
                    LineWidth = 0.75, Tag = "pc-time-equilibrium");
                h.PickableParts = "none";
            end
            % The label of a line has no background, so each word is a text.
            % It is placed when all lines are in and the limits are set.
            if isempty(values)
                return
            end
            xr = ax.XLim;
            yr = ax.YLim;
            texts = gobjects(1, 0);
            for k = find(values >= yr(1) & values <= yr(2))
                % Under the line when there is no room over it.
                stand = "bottom";
                if values(k) > yr(2) - 0.08 * diff(yr)
                    stand = "top";
                end
                texts(end+1) = text(ax, xr(2) - 0.005 * diff(xr), values(k), words(k), ...
                    Color = ax.XColor, BackgroundColor = ax.Color, Margin = 1, ...
                    FontSize = h.FontSize, HorizontalAlignment = "right", ...
                    VerticalAlignment = stand, Interpreter = "none", Clipping = "on", ...
                    HitTest = "off", PickableParts = "none", ...
                    Tag = "pc-time-equilibrium-word"); %#ok<AGROW>
            end
            field = findobj(ax, "Tag", "pc-time-field");
            if ~isempty(texts)
                % Under the runs, and over the slope marks.
                uistack(texts, "bottom");
                if ~isempty(field)
                    uistack(field, "bottom");
                end
            end
        end

        function nameTips(obj, h, name)
            % A data tip of the curve H reads the time and the variable NAME.
            time = "t";
            if obj.Plane.Model.IsMap
                time = "n";
            end
            h.DataTipTemplate.Interpreter = "none";
            h.DataTipTemplate.DataTipRows = [dataTipTextRow(time, "XData"); ...
                dataTipTextRow(name, "YData")];
        end

        function [mark, size] = runMark(~, j)
            % The marker of the J-th variable of a map with two or more runs.
            marks = ["." "o" "+" "*"];
            sizes = [9 4 5 5];
            n = 1 + mod(j - 1, numel(marks));
            mark = marks(n);
            size = sizes(n);
        end

        function build(obj)
            if isfield(obj.Ui, "Axes") && isvalid(obj.Ui.Axes)
                return
            end
            delete(obj.Tab.Children);
            g = uigridlayout(obj.Tab, [4 2], Padding = [4 4 4 4]);
            % The third row holds the box of the slope field, where there is one.
            g.ColumnWidth = {104, "1x"};
            g.RowHeight = {18, "1x", 0, 22};
            g.RowSpacing = 2;
            g.ColumnSpacing = 4;
            head = uilabel(g, Text = "Variables");
            head.Layout.Row = 1;
            head.Layout.Column = 1;
            ui.List = uilistbox(g, Multiselect = "on", Items = {}, Tag = "pc-time-vars", ...
                Tooltip = "The variables drawn against time. Ctrl-click or Shift-click picks several.", ...
                ValueChangedFcn = @(~, ~) obj.draw());
            ui.List.Layout.Row = 2;
            ui.List.Layout.Column = 1;
            ui.Export = uibutton(g, Text = "Export numbers", Tag = "pc-time-export", ...
                Enable = "off", Tooltip = "The runs as numbers, to a CSV file or the workspace", ...
                ButtonPushedFcn = @(~, ~) obj.Plane.exportRunNumbers());
            ui.Export.Layout.Row = 4;
            ui.Export.Layout.Column = 1;
            ui.Axes = uiaxes(g, Box = "on", Tag = "pc-time-axes");
            ui.Axes.Layout.Row = [1 4];
            ui.Axes.Layout.Column = 2;
            ui.Axes.NextPlot = "add";
            ui.Axes.Toolbar.Visible = "off";
            % Room above and below, so that no curve lies on the frame.
            ui.Axes.YLimitMethod = "padded";
            grid(ui.Axes, "on");
            ui.Period = uilabel(g, Text = "", Tag = "pc-time-period", Interpreter = "none");
            ui.Period.Layout.Row = 4;
            ui.Period.Layout.Column = 2;
            ui.Grid = g;
            ui.Slopes = uicheckbox(g, Text = "Slope field", Value = true, Tag = "pc-time-slopes", ...
                Visible = "off", ValueChangedFcn = @(~, ~) obj.slopesChanged());
            ui.Slopes.Layout.Row = 3;
            ui.Slopes.Layout.Column = 1;
            obj.Ui = ui;
            obj.Names = strings(1, 0);
            % A zoom or pan can take the marks out of view or bring them in.
            addlistener(ui.Axes, "XLim", "PostSet", @(~, ~) obj.limitsChanged());
            addlistener(ui.Axes, "YLim", "PostSet", @(~, ~) obj.limitsChanged());
            addlistener(ui.Axes, "XLimMode", "PostSet", @(~, ~) obj.modeChanged());
            addlistener(ui.Axes, "YLimMode", "PostSet", @(~, ~) obj.modeChanged());
            ui.Axes.XAxis.LimitsChangedFcn = @(~, ~) obj.limitsSettled();
            ui.Axes.YAxis.LimitsChangedFcn = @(~, ~) obj.limitsSettled();
        end

        function draw(obj)
            if obj.Busy
                obj.Again = true;
                return
            end
            % The aux columns come first: computing them lets callbacks in,
            % which can change the runs.
            obj.Busy = true;
            free = onCleanup(@() obj.drawn());
            obj.Again = true;
            while obj.Again
                obj.Again = false;
                obj.fillList();
                obj.computeAux();
                if ~isvalid(obj.Plane) || ~isvalid(obj.Ui.Axes)
                    return
                end
            end
            obj.Drawing = true;
            obj.paint();
        end

        function fillList(obj)
            % The list of the variables and aux quantities of the model.
            m = obj.Plane.Model;
            vars = reshape(m.Variables, 1, []);
            aux = reshape(m.AuxNames, 1, []);
            aux = aux(~ismember(lower(aux), lower(vars)));
            if isequal(obj.Names, vars) && isequal(obj.All, [vars aux])
                return
            end
            list = obj.Ui.List;
            obj.Names = vars;
            obj.All = [vars aux];
            obj.AuxRuns = cell(1, 0);
            obj.AuxValues = cell(1, 0);
            list.ItemsData = [];
            list.Items = cellstr([vars, aux + " (aux)"]);
            if ~isempty(aux)
                list.ItemsData = cellstr(obj.All);
            end
            pick = obj.All(ismember(obj.All, obj.Wanted));
            if isempty(pick)
                pick = vars(1:min(4, numel(vars)));
            end
            list.Value = cellstr(pick);
            obj.Wanted = strings(1, 0);
        end

        function runs = shownRuns(obj)
            items = obj.Plane.Items;
            runs = items(cellfun(@(c) isa(c, "phasecont.Trajectory"), items));
        end

        function computeAux(obj)
            % The aux columns of each run, when an aux quantity is chosen.
            % A held slider computes none: they follow when it is let go.
            p = obj.Plane;
            chosen = string(obj.Ui.List.Value);
            if ~any(ismember(obj.All(numel(obj.Names)+1:end), chosen)) || p.knobHeld()
                return
            end
            runs = obj.shownRuns();
            have = cellfun(@(r) any(cellfun(@(c) c == r, obj.AuxRuns)), runs);
            said = "";
            for k = find(~have)
                [A, why] = phasecont.internal.auxColumns(p.Model, runs{k});
                if ~isvalid(p) || obj.Again
                    return
                end
                if why ~= ""
                    said = why;
                end
                obj.AuxRuns{end+1} = runs{k};
                obj.AuxValues{end+1} = A;
            end
            if said ~= ""
                p.say("The aux quantities of a run are left out: " + said + ".");
            end
        end

        function Y = columns(obj, runs)
            % The values of each run against its times, one column per name
            % of the list: its states, then its aux quantities, NaN where
            % they are not there.
            na = numel(obj.All) - numel(obj.Names);
            aux = reshape(obj.Plane.Model.AuxNames, 1, []);
            [~, pick] = ismember(obj.All(numel(obj.Names)+1:end), aux);
            Y = cell(1, numel(runs));
            kept = false(1, numel(obj.AuxRuns));
            for k = 1:numel(runs)
                A = nan(numel(runs{k}.T), na);
                j = find(cellfun(@(c) c == runs{k}, obj.AuxRuns), 1);
                if ~isempty(j)
                    kept(j) = true;
                    if ~isempty(obj.AuxValues{j})
                        A = obj.AuxValues{j}(:, pick);
                    end
                end
                Y{k} = [runs{k}.X, A];
            end
            % Columns of runs that are gone go.
            obj.AuxRuns = obj.AuxRuns(kept);
            obj.AuxValues = obj.AuxValues(kept);
        end

        function paint(obj)
            p = obj.Plane;
            ax = obj.Ui.Axes;
            m = p.Model;
            vars = obj.All;
            chosen = string(obj.Ui.List.Value);
            at = find(ismember(vars, chosen));
            delete(findobj(ax, "-regexp", "Tag", ...
                "^(pc-time-(series|stop|empty|equilibrium(-word)?|field)|pc-fit-time-.*)$"));
            fit = p.fitSeries();
            runs = obj.shownRuns();
            Y = obj.columns(runs);
            % With two or more runs the color says which run, the line
            % style which variable.
            several = numel(runs) > 1;
            obj.Ui.Export.Enable = matlab.lang.OnOffSwitchState(~isempty(runs));
            if isempty(runs)
                obj.Ui.Export.Tooltip = 'There is no run yet: click in the plot of the plane first';
            else
                obj.Ui.Export.Tooltip = 'The runs as numbers, to a CSV file or the workspace';
            end
            extra = strings(1, 0);
            if ~isempty(fit) && any(ismember(vars(at), fit.Observe))
                extra = ["fit" "data"];
            end
            obj.drawKey(vars, at, several, extra);
            xlabel(ax, "t");
            if m.IsMap
                xlabel(ax, "n");
            end
            label = "";
            if isscalar(at)
                label = vars(at);
            end
            ylabel(ax, label, Interpreter = "none");
            % A zoom or pan fixes the limits; new runs are shown whole.
            ax.XLimMode = "auto";
            ax.YLimMode = "auto";
            colors = ax.ColorOrder;
            % The slope field goes under the curves, so it is drawn first,
            % over limits that are known before they are.
            slopes = ~m.IsMap && ~m.IsDelay && isscalar(obj.Names);
            obj.Ui.Slopes.Visible = slopes;
            % The field and the equilibrium lines are those of the variable:
            % with an aux quantity alone there is nothing to draw them for.
            obj.Ui.Slopes.Enable = isequal(at, 1);
            obj.Ui.Slopes.Tooltip = "Short lines with the slope " + vars(1) + "' at each point. " ...
                + "Every solution follows them.";
            if ~isequal(at, 1)
                obj.Ui.Slopes.Tooltip = "The slope field is drawn when only " + vars(1) ...
                    + " is chosen in the list.";
            end
            xr = [];
            yr = [];
            % A drag must not wait for what only reads: the slope field is
            % drawn and the curves get data tips when the knob is let go.
            held = p.knobHeld();
            % The field is that of the variable alone.
            if slopes && obj.Ui.Slopes.Value && isequal(at, 1)
                [xr, yr] = obj.fieldRange(runs);
                if ~isempty(fit) && any(fit.Observe == vars(1))
                    [xr, yr] = obj.holdFit(xr, yr, fit, vars(1), isempty(runs));
                end
                if ~held
                    obj.drawField(xr, yr);
                end
            end
            stopped = 0;
            % The places [t y] at which the x marks stand.
            ends = zeros(0, 2);
            for k = 1:numel(runs)
                tr = runs{k};
                stopped = stopped + (tr.Stop ~= "End");
                if several
                    own = p.runColor(tr);
                    if isempty(own)
                        own = colors(mod(k - 1, size(colors, 1)) + 1, :);
                    end
                end
                for j = 1:numel(at)
                    i = at(j);
                    color = colors(mod(i - 1, size(colors, 1)) + 1, :);
                    if several
                        color = own;
                    end
                    % plot, not line: only its curves take data tips with
                    % names. A held slider takes line, which costs less.
                    if held
                        h = line(ax, tr.T, Y{k}(:, i), Color = color, Tag = "pc-time-series", ...
                            UserData = vars(i));
                    else
                        h = plot(ax, tr.T, Y{k}(:, i), Color = color, Tag = "pc-time-series", ...
                            UserData = vars(i));
                        obj.nameTips(h, vars(i));
                    end
                    if m.IsMap
                        set(h, LineStyle = "none", Marker = ".", MarkerSize = 9);
                        if several
                            [h.Marker, h.MarkerSize] = obj.runMark(j);
                        end
                    elseif several
                        h.LineStyle = obj.RunStyles(1 + mod(j - 1, numel(obj.RunStyles)));
                    end
                    if tr.Stop ~= "End"
                        line(ax, tr.T(end), Y{k}(end, i), Color = color, LineStyle = "none", ...
                            Marker = "x", MarkerSize = 9, LineWidth = 1.5, Tag = "pc-time-stop", ...
                            PickableParts = "none");
                        ends(end+1, :) = [tr.T(end), Y{k}(end, i)]; %#ok<AGROW>
                    end
                end
            end
            if ~isempty(fit)
                obj.drawFit(fit, vars, at, several);
            end
            obj.Stopped = 0;
            limits = obj.cutLimits(runs, Y, at);
            if ~isempty(limits)
                ax.YLim = limits;
            end
            % What is drawn for one variable covers the view.
            whole = isscalar(obj.Names) && ~m.IsDelay && any(at == 1);
            if whole && isempty(xr)
                [xr, yr] = obj.drawnRange(runs, limits);
            end
            if ~isempty(xr)
                % The segments and the lines at equilibria reach to the edges
                % and are not to widen them.
                ax.XLim = xr;
                ax.YLim = yr;
                obj.Shown = [xr yr];
            else
                obj.Shown = nan(1, 4);
            end
            % After the limits are set: the lines are searched in them.
            obj.Lines = whole && ~held;
            if obj.Lines
                obj.drawEquilibria();
            end
            obj.Stopped = stopped;
            obj.Ends = ends;
            obj.Cut = ~isempty(limits);
            obj.retitle();
            obj.showPeriod();
            msg = "";
            if isempty(at)
                msg = "Choose a variable in the list";
            elseif m.IsDelay
                msg = "The plane has no time plot for a delay model.";
            elseif isempty(runs) && isempty(fit)
                msg = "Press Run, or click in the 2D tab";
                bare = m.Variables(isnan(m.Init));
                if ~isempty(bare)
                    msg = "Give a start value for " + strjoin(bare, ", ") ...
                        + " and press Run, or click in the 2D tab";
                end
            end
            if msg ~= ""
                % Near the top of the axes, whatever their limits: the middle
                % is where the line of an equilibrium often runs.
                text(ax, 0.5, 0.94, char(msg), Units = "normalized", ...
                    HorizontalAlignment = "center", VerticalAlignment = "top", ...
                    BackgroundColor = ax.Color, Tag = "pc-time-empty");
            end
        end

        function retitle(obj)
            % The title says how many runs stopped early, and names their x
            % marks only when one is in view.
            if ~isfield(obj.Ui, "Axes") || ~isvalid(obj.Ui.Axes)
                return
            end
            ax = obj.Ui.Axes;
            if obj.Stopped == 0
                title(ax, "");
                return
            end
            head = "1 run stopped early";
            if obj.Stopped > 1
                head = obj.Stopped + " runs stopped early";
            end
            t = obj.Ends(:, 1);
            y = obj.Ends(:, 2);
            % Limits that MATLAB chooses hold all the data, and until the
            % plot is drawn they still read as the limits of before. Only a
            % zoom or pan is asked.
            seen = isfinite(y);
            if ax.XLimMode == "manual"
                seen = seen & t >= ax.XLim(1) & t <= ax.XLim(2);
            end
            if ax.YLimMode == "manual"
                seen = seen & y >= ax.YLim(1) & y <= ax.YLim(2);
            end
            if any(seen)
                head = head + " (x)";
            end
            if obj.Cut
                head = head + "; the plot does not follow a blow-up";
            end
            title(ax, head);
        end

        function limits = cutLimits(obj, runs, Y, at)
            % The y limits when a run that blows up would flatten the others,
            % else []. Such a run (stopped with Error or StepTooSmall) counts
            % only until it leaves a box ten times as wide as the window, or
            % as the values of the other runs; MATLAB scales the rest.
            limits = [];
            blown = cellfun(@(r) any(r.Stop == ["Error" "StepTooSmall"]), runs);
            if ~any(blown) || isempty(at)
                return
            end
            lo = zeros(1, numel(at));
            hi = lo;
            for j = 1:numel(at)
                v = cellfun(@(q) q(:, at(j)), Y(~blown), UniformOutput = false);
                v = [vertcat(v{:}); obj.usualRange(at(j))];
                v = v(isfinite(v));
                if isempty(v)
                    return
                end
                lo(j) = min(v);
                hi(j) = max(v);
            end
            center = (lo + hi) / 2;
            reach = 5 * (hi - lo);
            seen = cell(numel(runs), 1);
            cut = false;
            for k = 1:numel(runs)
                Q = Y{k}(:, at);
                if blown(k)
                    far = any(~(abs(Q - center) <= reach), 2);
                    Q = Q(1:find([far; true], 1) - 1, :);
                    cut = cut || size(Q, 1) < size(runs{k}.X, 1);
                end
                seen{k} = Q(:);
            end
            v = vertcat(seen{:});
            v = v(isfinite(v));
            if ~cut || isempty(v)
                return
            end
            margin = 0.05 * (max(v) - min(v));
            if margin == 0
                margin = 1;
            end
            limits = [min(v) - margin, max(v) + margin];
        end

        function r = usualRange(obj, i)
            % The range of variable I before any run: the window of the
            % plane, or its start value +/- max(1, |value|).
            p = obj.Plane;
            if i > numel(p.Slice)
                % An aux quantity has no window.
                r = zeros(0, 1);
            elseif p.Coordinates == "euclidean" && i == p.XIndex
                r = p.Window(1:2).';
            elseif p.Coordinates == "euclidean" && i == p.YIndex
                r = p.Window(3:4).';
            else
                u = p.Slice(i);
                if isnan(u)
                    u = 0;
                end
                r = u + max(1, abs(u)) * [-1; 1];
            end
        end

        function drawFit(obj, fit, vars, at, several)
            % For each chosen variable that was observed, the fitted line and
            % the data. Its color is that of the variable; with two or more
            % runs, whose colors say which run, it is in ink.
            ax = obj.Ui.Axes;
            colors = ax.ColorOrder;
            for j = 1:numel(at)
                i = at(j);
                k = find(fit.Observe == vars(i), 1);
                if isempty(k)
                    continue
                end
                color = colors(mod(i - 1, size(colors, 1)) + 1, :);
                style = "-";
                if several
                    color = ax.XColor;
                    style = obj.RunStyles(1 + mod(j - 1, numel(obj.RunStyles)));
                end
                line(ax, fit.T, fit.X(i, :), Color = color, LineStyle = style, LineWidth = 2, ...
                    Tag = "pc-fit-time-path", UserData = vars(i), PickableParts = "none");
                line(ax, fit.DataT, fit.Y(:, k), Color = color, LineStyle = "none", Marker = "o", ...
                    MarkerSize = 5, Tag = "pc-fit-time-data", UserData = vars(i), PickableParts = "none");
            end
        end

        function drawKey(obj, vars, at, several, extra)
            % The legend, one entry per chosen variable: its color with one
            % run, its line style with more. It is made again only when the
            % choice changes, since a drag redraws often.
            ax = obj.Ui.Axes;
            have = flip(findobj(ax, "Tag", "pc-time-key"));
            colors = ax.ColorOrder;
            % The colors change with the theme.
            wanted = colors(mod(at - 1, size(colors, 1)) + 1, :);
            if several
                wanted = repmat(ax.XColor, numel(at), 1);
            end
            % EXTRA are the two entries of the fit, in ink: thick line and circles.
            names = [vars(at) extra];
            wanted = [wanted; repmat(ax.XColor, numel(extra), 1)];
            inked = [repmat(several, 1, numel(at)) true(1, numel(extra))];
            if isequal(reshape(arrayfun(@(h) string(h.DisplayName), have), 1, []), names) ...
                    && isequal(reshape(arrayfun(@(h) h.Color, have, UniformOutput = false), [], 1), ...
                    num2cell(wanted, 2)) ...
                    && isequal(reshape(arrayfun(@(h) h.UserData, have), 1, []), inked)
                return
            end
            legend(ax, "off");
            delete(have);
            if isempty(at)
                return
            end
            keys = gobjects(1, numel(names));
            for k = 1:numel(at)
                color = wanted(k, :);
                keys(k) = line(ax, NaN, NaN, Color = color, LineWidth = 1.5, ...
                    DisplayName = char(vars(at(k))), Tag = "pc-time-key", UserData = several);
                if several && obj.Plane.Model.IsMap
                    keys(k).LineStyle = "none";
                    [keys(k).Marker, keys(k).MarkerSize] = obj.runMark(k);
                elseif several
                    keys(k).LineStyle = obj.RunStyles(1 + mod(k - 1, numel(obj.RunStyles)));
                end
            end
            for k = 1:numel(extra)
                keys(numel(at) + k) = line(ax, NaN, NaN, Color = ax.XColor, ...
                    DisplayName = char(extra(k)), Tag = "pc-time-key", UserData = true);
                if extra(k) == "fit"
                    keys(numel(at) + k).LineWidth = 2;
                else
                    set(keys(numel(at) + k), LineStyle = "none", Marker = "o", MarkerSize = 5);
                end
            end
            % Above the axes, so it never covers a run.
            lg = legend(ax, keys, cellstr(names), Location = "northoutside", ...
                Orientation = "horizontal", AutoUpdate = "off", Interpreter = "none");
            if several
                lg.Title.String = "Color: one per run, as in the plane";
            end
        end
    end
end
