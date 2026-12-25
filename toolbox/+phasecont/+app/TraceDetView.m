classdef TraceDetView < handle
    % The trace-determinant view of phasecont.app.Studio: a plot of the
    % points in the (T, D) plane and a table of T, D and T^2 - 4 D.
    %
    %   view = phasecont.app.TraceDetView(parent)
    %   view.show(names, c, isMap)
    %   view.showNote(text)
    %
    % PARENT is any uifigure container. The view classifies nothing: C holds
    % the results of phasecont.Point.classify, one per name, and the view
    % reads Type, Stable, Hyperbolic, T, D and Disc from them.
    %
    % A marker is filled when the point is stable, open when it is not and
    % gray when the linearization does not decide. A point whose T or D is
    % not finite (a model without two variables) has no marker, and its row
    % shows "-".
    %
    % The axis range is kept while every point stays inside it. It is made
    % again when a point leaves it, or when the range that the points ask
    % for is less than a quarter of it in T or in D.
    %
    % show updates the graphics objects it has, so it can be called on every
    % move of a slider. The axes and the table are made by the first show and
    % removed by showNote.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (Hidden, SetAccess = private, Transient)
        % The grid that holds the view. Set its Layout to place the view.
        Grid
    end

    properties (Hidden, Transient)
        % Called with the number of a point of the last show when its mark
        % or its table row is clicked, or empty.
        Picked = []
    end

    properties (Access = private, Transient)
        Note
        Axes = []
        Table = []
        % [Tlo Thi Dlo Dhi] of the axes, or empty before the first show.
        Range = []
        IsMap (1,1) logical = false
        % The data of the last show, for refreshTheme.
        Names = strings(1, 0)
        Results = struct([])
        % Pools of graphics objects; the surplus is hidden.
        Markers = gobjects(1, 0)
        Texts = gobjects(1, 0)
        Words = gobjects(1, 0)
        Curves = gobjects(1, 0)
        % The strings in the table now.
        Rows = cell(0, 4)
    end

    properties (Constant, Access = private)
        % Pixels: the text size of the names and of the region words, the
        % width of one character, the height of a line and of a table row.
        FontSize = 10
        CharWidth = 6.5
        LineHeight = 13
        % The width of the column of point names.
        NameWidth = 46
        % Pixel heights measured in R2026b at font sizes 10 and 9.
        HeaderHeight = 28
        RowHeight = 20.75
        SmallRowHeight = 19.5
        % Table rows that are visible before the table scrolls.
        TableRows = 5
        % Gray for a point the linearization does not decide, and for words.
        Gray = [0.55 0.55 0.55]
        % The words on a light theme: Gray is too pale there to be read.
        WordGray = [0.42 0.42 0.42]
    end

    methods (Hidden)
        function obj = TraceDetView(parent)
            obj.Mark = phasecont.internal.sessionMark();
            obj.Grid = uigridlayout(parent, [3 1], RowHeight = {'1x', 0, 0}, ...
                ColumnWidth = {'1x'}, Padding = [0 0 0 0], RowSpacing = 4, ...
                Tag = "pc-td-view");
            obj.Note = uilabel(obj.Grid, Text = "", WordWrap = "on", ...
                VerticalAlignment = "top", Visible = "off", Tag = "pc-td-note");
            obj.Note.Layout.Row = 1;
            obj.Note.Layout.Column = 1;
        end

        function show(obj, names, c, isMap)
            % show(obj, NAMES, C, ISMAP) draws the points NAMES with the
            % classify results C (a struct array of the same length). ISMAP
            % true adds the stability triangle of a map.
            arguments
                obj (1,1) phasecont.app.TraceDetView
                names string
                c struct
                isMap (1,1) logical
            end
            if numel(names) ~= numel(c)
                error("phasecont:app:badOption", ...
                    "%d names for %d classify results.", numel(names), numel(c));
            end
            % Refuse before anything is stored, so a later resize still draws.
            if any(ismissing(names(:))) || (~isempty(c) ...
                    && ~all(isfield(c, ["T" "D" "Disc" "Stable" "Hyperbolic"])))
                error("phasecont:app:badOption", ...
                    "Each point needs a name and a classify result.");
            end
            if ~obj.alive()
                return
            end
            obj.Names = reshape(names, 1, []);
            obj.Results = reshape(c, 1, []);
            if isempty(obj.Axes)
                obj.build();
            end
            if isMap ~= obj.IsMap
                obj.Range = [];
                obj.IsMap = isMap;
            end
            obj.draw();
        end

        function showNote(obj, text)
            % showNote(obj, TEXT) puts one line of text in the place of the
            % plot and the table.
            arguments
                obj (1,1) phasecont.app.TraceDetView
                text (1,1) string
            end
            if ~obj.alive()
                return
            end
            obj.removePlot();
            obj.Note.Text = text;
            obj.Note.Visible = "on";
            % The words stand off the edge; the plot and the table do not.
            obj.Grid.Padding = [8 8 8 8];
            obj.Grid.RowHeight = {'1x', 0, 0};
        end

        function refreshTheme(obj)
            % Draw again with the colors of the theme that the figure shows.
            % The names are also placed again for the present size.
            if obj.alive() && ~isempty(obj.Axes)
                obj.draw();
                % The words are drawn with a new range only, and take the
                % color of the theme here.
                obj.drawWords();
            end
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            if ~isempty(obj.Grid) && isvalid(obj.Grid)
                delete(obj.Grid);
            end
        end
    end

    methods (Access = private)
        function tf = alive(obj)
            tf = isvalid(obj) && ~isempty(obj.Grid) && isvalid(obj.Grid);
        end

        function build(obj)
            obj.Note.Visible = "off";
            obj.Grid.Padding = [0 0 0 0];
            ax = uiaxes(obj.Grid, Tag = "pc-td-axes", Box = "on", ...
                FontSize = obj.FontSize);
            ax.Layout.Row = 2;
            ax.Layout.Column = 1;
            hold(ax, "on");
            disableDefaultInteractivity(ax);
            ax.Interactions = [];
            ax.Toolbar.Visible = "off";
            xlabel(ax, "T");
            ylabel(ax, "D");
            obj.Axes = ax;
            tbl = uitable(obj.Grid, ColumnName = {'Point', 'T', 'D', 'T^2-4D'}, ...
                RowName = {}, ColumnWidth = {obj.NameWidth, '5x', '5x', '8x'}, ...
                Data = cell(0, 4), Tag = "pc-td-table", FontSize = 10, ...
                CellSelectionCallback = @(~, ev) obj.pickRow(ev));
            tbl.Layout.Row = 3;
            tbl.Layout.Column = 1;
            addStyle(tbl, uistyle(HorizontalAlignment = "right"), "column", 2:4);
            obj.Table = tbl;
            obj.Rows = cell(0, 4);
            obj.Grid.RowHeight = {0, '1x', obj.tableHeight(0)};
            % The axes report their size in pixels only after the window has
            % laid them out: draw again then, and after every resize, so the
            % names are placed for the real size. The event is not documented.
            try
                addlistener(ax, "SizeChanged", @(~, ~) resized(obj));
            catch
                % Without the event the next show places the names again.
            end
        end

        function h = tableHeight(obj, n)
            % The height that shows the header and whole rows.
            row = obj.RowHeight;
            if ~isempty(obj.Table) && obj.Table.FontSize < 10
                row = obj.SmallRowHeight;
            end
            h = ceil(obj.HeaderHeight + row*min(n, obj.TableRows) + 1);
        end

        function removePlot(obj)
            if ~isempty(obj.Axes)
                delete(obj.Axes);
                delete(obj.Table);
            end
            obj.Axes = [];
            obj.Table = [];
            obj.Range = [];
            obj.Markers = gobjects(1, 0);
            obj.Texts = gobjects(1, 0);
            obj.Words = gobjects(1, 0);
            obj.Curves = gobjects(1, 0);
        end

        function draw(obj)
            c = obj.Results;
            n = numel(c);
            T = NaN(n, 1);
            D = NaN(n, 1);
            for k = 1:n
                T(k) = c(k).T;
                D(k) = c(k).D;
            end
            has = isfinite(T) & isfinite(D);
            obj.frame(T(has), D(has));
            obj.fillTable();
            obj.drawMarkers(T, D, has);
            obj.placeNames(T, D, has);
        end

        function frame(obj, T, D)
            % Keep the range, or make it again, with the curves and words.
            fresh = wantedRange(T, D, obj.IsMap);
            r = obj.Range;
            if ~isempty(r)
                w = r(2) - r(1);
                h = r(4) - r(3);
                % A marker on the edge of the axes is cut in half, so a
                % point near it counts as outside.
                out = any(abs(T) > 0.92 * r(2) | D < 0.96 * r(3) | D > 0.96 * r(4));
                small = fresh(2) - fresh(1) < w/4 || fresh(4) - fresh(3) < h/4;
                if ~out && ~small
                    return
                end
            end
            obj.Range = fresh;
            ax = obj.Axes;
            ax.XLim = fresh(1:2);
            ax.YLim = fresh(3:4);
            curves = phasecont.internal.tdCurves([], [], obj.IsMap, fresh);
            for k = 1:numel(curves)
                s = curves(k);
                if numel(obj.Curves) < k
                    obj.Curves(k) = line(ax, s.X, s.Y, Color = s.Color, ...
                        LineStyle = s.LineStyle, Tag = s.Tag, HitTest = "off");
                else
                    set(obj.Curves(k), XData = s.X, YData = s.Y, Visible = "on");
                end
            end
            set(obj.Curves(numel(curves)+1:end), Visible = "off");
            obj.drawWords();
        end

        function w = wordSpots(obj)
            % The region words: text, position in the data and alignment.
            r = obj.Range;
            dx = 0.03*(r(2) - r(1));
            dy = 0.09*(r(4) - r(3));
            if obj.IsMap
                w = struct("Text", "stable", "X", 0, "Y", 0.45, "Align", "center");
            else
                w = struct("Text", {"stable", "unstable", "saddles"}, ...
                    "X", {r(1) + dx, r(2) - dx, r(2) - dx}, ...
                    "Y", {r(4) - dy, r(4) - dy, r(3) + dy}, ...
                    "Align", {"left", "right", "right"});
            end
        end

        function drawWords(obj)
            color = obj.WordGray;
            fig = ancestor(obj.Axes, "figure");
            if isprop(fig, "Theme") && string(fig.Theme.BaseColorStyle) == "dark"
                color = obj.Gray;
            end
            spots = obj.wordSpots();
            for k = 1:numel(spots)
                s = spots(k);
                if numel(obj.Words) < k
                    obj.Words(k) = text(obj.Axes, s.X, s.Y, s.Text, ...
                        FontSize = obj.FontSize, ...
                        VerticalAlignment = "middle", Clipping = "on", ...
                        Tag = "pc-td-word", HitTest = "off");
                end
                set(obj.Words(k), Position = [s.X s.Y 0], String = s.Text, Color = color, ...
                    HorizontalAlignment = s.Align, Visible = "on");
            end
            set(obj.Words(numel(spots)+1:end), Visible = "off");
        end

        function pickMark(obj, src)
            % Only a plain left click picks.
            if string(ancestor(src, "figure").SelectionType) == "normal"
                obj.pick(src.UserData);
            end
        end

        function pickRow(obj, ev)
            if ~isempty(ev.Indices)
                obj.pick(ev.Indices(1, 1));
            end
        end

        function pick(obj, k)
            if ~isempty(obj.Picked)
                obj.Picked(k);
            end
        end

        function fillTable(obj)
            c = obj.Results;
            n = numel(c);
            rows = cell(n, 4);
            for k = 1:n
                rows(k, :) = {char(obj.Names(k)), number(c(k).T), ...
                    number(c(k).D), number(c(k).Disc)};
            end
            if ~isequal(rows, obj.Rows)
                obj.Table.Data = rows;
                obj.fitColumns(rows);
                h = obj.tableHeight(n);
                if ~isequal(obj.Grid.RowHeight{3}, h)
                    obj.Grid.RowHeight{3} = h;
                end
                obj.Rows = rows;
            end
        end

        function fitColumns(obj, rows)
            % Give each number column a share of the width in proportion to
            % its longest entry (the header counts too), and use a smaller
            % font when all three are long, so that no number is cut off at
            % 240 pixels.
            chars = max([5 5 8; cellfun(@numel, rows(:, 2:4))], [], 1);
            % The header of the last column is the widest of the three.
            share = [chars(1:2), max(chars(3), 11)];
            widths = [{obj.NameWidth}, cellstr(compose("%dx", share))];
            if ~isequal(obj.Table.ColumnWidth, widths)
                obj.Table.ColumnWidth = widths;
            end
            font = 10 - (sum(chars) > 27);
            if obj.Table.FontSize ~= font
                obj.Table.FontSize = font;
            end
        end

        function drawMarkers(obj, T, D, has)
            ax = obj.Axes;
            ink = ax.XColor;
            ground = ax.Color;
            if ~isnumeric(ground)
                ground = ancestor(ax, "figure").Color;
            end
            n = numel(T);
            for k = 1:n
                if numel(obj.Markers) < k
                    obj.Markers(k) = line(ax, 0, 0, LineStyle = "none", ...
                        Marker = "o", MarkerSize = 7, LineWidth = 1.2, ...
                        Tag = "pc-td-point", UserData = k, ...
                        ButtonDownFcn = @(src, ~) obj.pickMark(src));
                end
                if ~has(k)
                    obj.Markers(k).Visible = "off";
                    continue
                end
                c = obj.Results(k);
                if ~c.Hyperbolic || isempty(c.Stable)
                    face = obj.Gray;
                elseif c.Stable
                    face = ink;
                else
                    face = ground;
                end
                set(obj.Markers(k), XData = T(k), YData = D(k), ...
                    MarkerEdgeColor = ink, MarkerFaceColor = face, Visible = "on");
            end
            set(obj.Markers(n+1:end), Visible = "off");
        end

        function placeNames(obj, T, D, has)
            % Put each name beside its marker, clear of the other names, the
            % markers and the region words. The boxes are in pixels, from an
            % estimate of the text size: reading Extent would draw the figure
            % on every call.
            ax = obj.Axes;
            area = ax.InnerPosition(3:4);
            if any(area < 20)
                area = [180 120];
            end
            r = obj.Range;
            scale = area ./ [r(2) - r(1), r(4) - r(3)];
            at = ([T D] - r([1 3])) .* scale;
            % Boxes are [left right bottom top].
            marks = [at(has, 1) - 5, at(has, 1) + 5, at(has, 2) - 5, at(has, 2) + 5];
            words = zeros(0, 4);
            for s = obj.wordSpots()
                p = ([s.X s.Y] - r([1 3])) .* scale;
                wide = obj.CharWidth*strlength(s.Text);
                if s.Align == "right"
                    p(1) = p(1) - wide;
                elseif s.Align == "center"
                    p(1) = p(1) - wide/2;
                end
                words(end+1, :) = [p(1), p(1) + wide, ...
                    p(2) - obj.LineHeight/2, p(2) + obj.LineHeight/2]; %#ok<AGROW>
            end
            used = zeros(0, 4);
            n = numel(T);
            for k = 1:n
                if numel(obj.Texts) < k
                    obj.Texts(k) = text(ax, 0, 0, "", FontSize = obj.FontSize, ...
                        VerticalAlignment = "middle", Interpreter = "none", ...
                        Margin = 0.5, Tag = "pc-td-name", UserData = k, ...
                        HitTest = "off");
                end
                if ~has(k)
                    obj.Texts(k).Visible = "off";
                    continue
                end
                [box, right] = obj.spot(at(k, :), strlength(obj.Names(k)), ...
                    area, used, [marks; words]);
                if overlaps(box, [used; words])
                    % No clear place is left, as on a line of equilibria:
                    % the table still lists the point.
                    obj.Texts(k).Visible = "off";
                    continue
                end
                used(end+1, :) = box; %#ok<AGROW>
                if right
                    x = box(1);
                    align = "left";
                else
                    x = box(2);
                    align = "right";
                end
                y = (box(3) + box(4))/2;
                set(obj.Texts(k), Position = [r(1) + x/scale(1), r(3) + y/scale(2), 0], ...
                    String = obj.Names(k), HorizontalAlignment = align, Visible = "on");
            end
            set(obj.Texts(n+1:end), Visible = "off");
        end

        function [box, right] = spot(obj, p, chars, area, names, others)
            % The box of a name of CHARS characters beside the pixel point P:
            % the nearest place that covers no name and, if there is one, no
            % marker and no word either. Places are in steps of a line up and
            % down, and in columns one name wide to the right and left: three
            % steps and two columns, so that a name stands by its own marker.
            wide = obj.CharWidth*chars + 2;
            tall = obj.LineHeight;
            up = 7 + tall*(0:2);
            up = reshape([up; -up], [], 1);
            columns = 0:1;
            [dy, column, side] = ndgrid(up, columns, [1 0]);
            [~, order] = sort(abs(dy(:)) + column(:)*wide);
            dy = dy(order);
            column = column(order);
            side = logical(side(order));
            left = p(1) - 6 - wide - column*(wide + 2);
            left(side) = p(1) + 6 + column(side)*(wide + 2);
            boxes = [left, left + wide, p(2) + dy - tall/2, p(2) + dy + tall/2];
            free = boxes(:, 1) >= 0 & boxes(:, 2) <= area(1) & boxes(:, 3) >= 0 ...
                & boxes(:, 4) <= area(2) & ~overlaps(boxes, names);
            best = find(free & ~overlaps(boxes, others), 1);
            if isempty(best)
                best = find(free, 1);
            end
            if isempty(best)
                % No free place inside the axes: above and to the right.
                box = [p(1) + 6, p(1) + 6 + wide, p(2), p(2) + tall];
                right = true;
                return
            end
            box = boxes(best, :);
            right = side(best);
        end
    end
end

function resized(obj)
% The size listener of the axes: a deleted view does nothing.
if ~isvalid(obj) || isempty(obj.Grid) || ~isvalid(obj.Grid)
    return
end
try
    obj.refreshTheme();
catch err
    warning("phasecont:app:traceDetView", "%s", err.message);
end
end

function tf = overlaps(boxes, others)
% True for each of BOXES (rows [left right bottom top]) that covers one of OTHERS.
tf = any(boxes(:, 1) < others(:, 2).' & boxes(:, 2) > others(:, 1).' ...
    & boxes(:, 3) < others(:, 4).' & boxes(:, 4) > others(:, 3).', 2);
end

function s = number(v)
% A table entry with 4 significant digits; the exponent has no "+" and no
% leading zeros, so the entry stays short.
if isfinite(v)
    % Adding 0 turns -0, which a slider passes through, into 0.
    s = regexprep(sprintf('%.4g', v + 0), 'e\+?(-?)0*', 'e$1');
else
    s = '-';
end
end

function r = wantedRange(T, D, isMap)
% The range [Tlo Thi Dlo Dhi] that the view asks for. T is symmetric about 0,
% so both halves of the plane show. D goes up with the points and toward the
% parabola, and down far enough for the saddles.
half = max([1; 1.5*abs(T)]);
if isMap
    half = max(half, 2.4);
end
top = max([1; 1.3*D]);
top = max(top, min(1.05*half^2/4, 3*top));
bottom = max([0.5; -1.5*D; 0.35*top]);
if isMap
    bottom = max(bottom, 1.3);
end
r = [-half half -bottom top];
end
