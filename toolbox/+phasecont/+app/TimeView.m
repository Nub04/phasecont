classdef TimeView < handle
    % The Time tab of the phase plane in phasecont.app.Studio: the chosen
    % variables of every trajectory of the plane against t (on a map the
    % iterates as dots against n). The list beside the plot chooses the
    % variables (at first all, up to four). phasecont.app.PhasePlane builds
    % one for its window and calls refresh when its items change. The
    % contents are made the first time the tab is shown and are drawn only
    % while it is shown.
    %
    % Graphics tags: pc-time-axes, pc-time-vars (the list), pc-time-series
    % (one line per trajectory and variable, with the variable name in
    % UserData), pc-time-stop (the end of a run that stopped early),
    % pc-time-key (the lines of the legend) and pc-time-empty. A fit of the
    % Fit tab adds pc-fit-time-path and pc-fit-time-data.

    properties (Constant, Access = private)
        % With two or more runs the variables differ by these.
        RunStyles = ["-" "--" ":" "-."]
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
        end

        function fig = popOut(obj)
            % Copy the time plot into a figure of its own and return it. The
            % copy is a snapshot, as the one of the plane is.
            obj.show();
            src = obj.Ui.Axes;
            window = obj.Plane.Figure;
            fig = figure(Name = "PhaseCont time plot (copy)", Tag = "pc-pop-out-figure", ...
                Visible = window.Visible, WindowStyle = "normal");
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
                fig.ThemeChangedFcn = @(~, ~) set(findobj(ax, "Tag", "pc-time-key", ...
                    "-and", "UserData", true), "Color", ax.XColor);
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

    methods (Access = private)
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
            g = uigridlayout(obj.Tab, [3 2], Padding = [4 4 4 4]);
            g.ColumnWidth = {104, "1x"};
            g.RowHeight = {18, "1x", 22};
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
            ui.Export.Layout.Row = 3;
            ui.Export.Layout.Column = 1;
            ui.Axes = uiaxes(g, Box = "on", Tag = "pc-time-axes");
            ui.Axes.Layout.Row = [1 3];
            ui.Axes.Layout.Column = 2;
            ui.Axes.NextPlot = "add";
            ui.Axes.Toolbar.Visible = "off";
            % Room above and below, so that no curve lies on the frame.
            ui.Axes.YLimitMethod = "padded";
            grid(ui.Axes, "on");
            obj.Ui = ui;
            obj.Names = strings(1, 0);
        end

        function draw(obj)
            p = obj.Plane;
            ax = obj.Ui.Axes;
            list = obj.Ui.List;
            m = p.Model;
            vars = reshape(m.Variables, 1, []);
            if ~isequal(obj.Names, vars)
                obj.Names = vars;
                list.Items = cellstr(vars);
                pick = vars(ismember(vars, obj.Wanted));
                if isempty(pick)
                    pick = vars(1:min(4, numel(vars)));
                end
                list.Value = cellstr(pick);
                obj.Wanted = strings(1, 0);
            end
            chosen = string(list.Value);
            at = find(ismember(vars, chosen));
            delete(findobj(ax, "-regexp", "Tag", "^(pc-time-(series|stop|empty)|pc-fit-time-.*)$"));
            fit = p.fitSeries();
            runs = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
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
            stopped = 0;
            % The values at which the x marks stand.
            ends = zeros(1, 0);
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
                    h = line(ax, tr.T, tr.X(:, i), Color = color, Tag = "pc-time-series", ...
                        UserData = vars(i), PickableParts = "none");
                    if m.IsMap
                        set(h, LineStyle = "none", Marker = ".", MarkerSize = 9);
                        if several
                            [h.Marker, h.MarkerSize] = obj.runMark(j);
                        end
                    elseif several
                        h.LineStyle = obj.RunStyles(1 + mod(j - 1, numel(obj.RunStyles)));
                    end
                    if tr.Stop ~= "End"
                        line(ax, tr.T(end), tr.X(end, i), Color = color, LineStyle = "none", ...
                            Marker = "x", MarkerSize = 9, LineWidth = 1.5, Tag = "pc-time-stop", ...
                            PickableParts = "none");
                        ends(end+1) = tr.X(end, i); %#ok<AGROW>
                    end
                end
            end
            if ~isempty(fit)
                obj.drawFit(fit, vars, at, several);
            end
            limits = obj.cutLimits(runs, at);
            if ~isempty(limits)
                ax.YLim = limits;
            end
            if stopped == 0
                title(ax, "");
            else
                head = "1 run stopped early";
                if stopped > 1
                    head = stopped + " runs stopped early";
                end
                % The x is named only when one is in view.
                seen = isfinite(ends);
                if ~isempty(limits)
                    seen = seen & ends >= limits(1) & ends <= limits(2);
                end
                if any(seen)
                    head = head + " (x)";
                end
                if ~isempty(limits)
                    head = head + "; the plot does not follow a blow-up";
                end
                title(ax, head);
            end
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
                % Over the middle of the axes, whatever their limits.
                text(ax, 0.5, 0.5, char(msg), Units = "normalized", ...
                    HorizontalAlignment = "center", Tag = "pc-time-empty");
            end
        end

        function limits = cutLimits(obj, runs, at)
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
                v = cellfun(@(r) r.X(:, at(j)), runs(~blown), UniformOutput = false);
                v = [vertcat(v{:}); obj.usualRange(at(j))];
                v = v(isfinite(v));
                lo(j) = min(v);
                hi(j) = max(v);
            end
            center = (lo + hi) / 2;
            reach = 5 * (hi - lo);
            seen = cell(numel(runs), 1);
            cut = false;
            for k = 1:numel(runs)
                Q = runs{k}.X(:, at);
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
            if p.Coordinates == "euclidean" && i == p.XIndex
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
