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
    % pc-time-key (the lines of the legend) and pc-time-empty.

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
                legend(ax, keys, {keys.DisplayName}, Location = "northoutside", ...
                    Orientation = "horizontal", AutoUpdate = "off", Interpreter = "none");
            end
            hold(ax, "off");
        end

        function refresh(obj)
            % The runs of the plane changed: draw them when the tab is shown.
            if isvalid(obj.Tab) && obj.Tab.Parent.SelectedTab == obj.Tab
                obj.show();
            end
        end
    end

    methods (Access = private)
        function build(obj)
            if isfield(obj.Ui, "Axes") && isvalid(obj.Ui.Axes)
                return
            end
            delete(obj.Tab.Children);
            g = uigridlayout(obj.Tab, [2 2], Padding = [4 4 4 4]);
            g.ColumnWidth = {90, "1x"};
            g.RowHeight = {18, "1x"};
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
            ui.Axes = uiaxes(g, Box = "on", Tag = "pc-time-axes");
            ui.Axes.Layout.Row = [1 2];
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
            delete(findobj(ax, "-regexp", "Tag", "^pc-time-(series|stop|empty)$"));
            obj.drawKey(vars, at);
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
            runs = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
            colors = ax.ColorOrder;
            stopped = 0;
            for k = 1:numel(runs)
                tr = runs{k};
                stopped = stopped + (tr.Stop ~= "End");
                for i = at
                    color = colors(mod(i - 1, size(colors, 1)) + 1, :);
                    h = line(ax, tr.T, tr.X(:, i), Color = color, Tag = "pc-time-series", ...
                        UserData = vars(i), PickableParts = "none");
                    if m.IsMap
                        set(h, LineStyle = "none", Marker = ".", MarkerSize = 9);
                    end
                    if tr.Stop ~= "End"
                        line(ax, tr.T(end), tr.X(end, i), Color = color, LineStyle = "none", ...
                            Marker = "x", MarkerSize = 9, LineWidth = 1.5, Tag = "pc-time-stop", ...
                            PickableParts = "none");
                    end
                end
            end
            limits = obj.cutLimits(runs, at);
            if ~isempty(limits)
                ax.YLim = limits;
            end
            if stopped == 0
                title(ax, "");
            else
                head = "1 run stopped early (x)";
                if stopped > 1
                    head = stopped + " runs stopped early (x)";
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
            elseif isempty(runs)
                msg = "Press Run, or click in the 2D tab";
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

        function drawKey(obj, vars, at)
            % The legend, one entry per chosen variable. It is made again
            % only when the choice changes, since a drag redraws often.
            ax = obj.Ui.Axes;
            have = flip(findobj(ax, "Tag", "pc-time-key"));
            colors = ax.ColorOrder;
            % The colors change with the theme.
            wanted = colors(mod(at - 1, size(colors, 1)) + 1, :);
            if isequal(reshape(arrayfun(@(h) string(h.DisplayName), have), 1, []), vars(at)) ...
                    && isequal(reshape(arrayfun(@(h) h.Color, have, UniformOutput = false), [], 1), ...
                    num2cell(wanted, 2))
                return
            end
            legend(ax, "off");
            delete(have);
            if isempty(at)
                return
            end
            keys = gobjects(1, numel(at));
            for k = 1:numel(at)
                color = colors(mod(at(k) - 1, size(colors, 1)) + 1, :);
                keys(k) = line(ax, NaN, NaN, Color = color, LineWidth = 1.5, ...
                    DisplayName = char(vars(at(k))), Tag = "pc-time-key");
            end
            % Above the axes, so it never covers a run.
            legend(ax, keys, cellstr(vars(at)), Location = "northoutside", ...
                Orientation = "horizontal", AutoUpdate = "off", Interpreter = "none");
        end
    end
end
