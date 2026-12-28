classdef SliderStrip < handle
    % The slider rows under the start row of the phase plane in
    % phasecont.app.Studio. phasecont.app.PhasePlane builds one for its
    % window and calls sync whenever a value it holds may have changed.
    %
    % One row at first, up to three (+ adds one, - removes it). A row has
    % the list of targets (the parameters, the initial value of each state
    % as "x(0)", and T, or N on a map), the two ends of its range, the
    % slider, the value, and on a parameter row the button Diagram. The
    % range is what the slider covers and the bounds of Diagram; editing it
    % changes no result. A value from outside the range (typed, or set
    % elsewhere) widens it.
    %
    % While the thumb moves, each step computes the plane again
    % (dragParameter, dragStart, dragT of the plane). A move that comes in
    % during a step is only stored, one per target with its newest value;
    % the step that goes computes the stored moves in order when it is
    % done, so the last value of each target is not lost. A dragged value
    % is rounded to a step of about 1/500 of the range.
    %
    % Graphics tags, with the number of the row: pc-slider-<row>,
    % pc-slider-target-<row>, pc-slider-from-<row>, pc-slider-to-<row>,
    % pc-slider-value-<row>, pc-slider-diagram-<row>,
    % pc-slider-remove-<row>, and pc-slider-add on the first row.

    properties (Access = private)
        Plane
        % The grid with one row per slider row, itself a row of the strip.
        Grid
        % The controls of each row.
        Ui = struct([])
        % What each row moves: "p:<name>", "s:<name>" or "t".
        Codes (1,:) string = strings(1, 0)
        % [from to] of each row, NaN for a row without a range yet.
        Ranges (:,2) double = zeros(0, 2)
        % The value each row showed last, to see that it changed.
        Last (1,:) double = zeros(1, 0)
        % The model the targets belong to.
        Model = []
        % The moves that wait to be computed, oldest first and one per
        % target: the code of the target, its newest value, and the bit
        % Release when the thumb was let go.
        WaitCodes (1,:) string = strings(1, 0)
        WaitValues (1,:) double = zeros(1, 0)
        WaitBits (1,:) uint8 = zeros(1, 0, "uint8")
        % The bit Moving while a step is being computed.
        State (1,1) uint8 = 0
        % The row whose thumb the mouse holds, 0 when none, and the last
        % place it gave.
        Grip (1,1) double = 0
        Gripped (1,1) double = 0
        % Hears the mouse button go up over the window.
        ReleaseListener = []
        % True where the narrow row has room for longer limit boxes.
        LongBoxes (1,1) logical = false
        % The width in pixels of the plot column, as fit got it.
        Width (1,1) double = Inf
    end

    properties (SetAccess = private, Hidden)
        % True where the plot is too narrow for the full widths of a row.
        Narrow (1,1) logical = false
    end

    properties (Constant, Access = private)
        Moving = uint8(1)
        Release = uint8(2)
        % The bit of State that says the user chose what the rows show.
        Chosen = uint8(4)
        MaxRows = 3
        RowHeight = 26
        % A plot column narrower than this many pixels takes the narrow row.
        NarrowWidth = 440
        % A narrow row in a column of at least this many pixels has room
        % for longer limit boxes and a slider of 60 pixels.
        LongWidth = 370
        RowSpacing = 2
    end

    methods (Hidden)
        function obj = SliderStrip(plane)
            arguments
                plane (1,1) phasecont.app.PhasePlane
            end
            obj.Plane = plane;
            g = plane.stripGrid();
            % The row is added first: a child of a full grid would add a "1x"
            % row of its own, and fitStrip needs numbers. A grid without
            % children still has its one empty row, which is taken.
            row = numel(g.RowHeight);
            if ~isempty(g.Children)
                row = row + 1;
            end
            g.RowHeight{row} = obj.RowHeight;
            obj.Grid = uigridlayout(g, [1 1], Padding = [0 0 0 0]);
            obj.Grid.Layout.Row = row;
            obj.Grid.RowSpacing = obj.RowSpacing;
            obj.reset();
            try
                % A thumb let go where its drag started sends no
                % ValueChanged. The window has this event, which is not
                % documented.
                obj.ReleaseListener = addlistener(plane.Figure, "WindowMouseRelease", ...
                    @(~, ~) obj.letGo());
            catch
                % Without it such a drag ends at the next change of the row.
            end
        end

        function delete(obj)
            if ~isempty(obj.ReleaseListener)
                delete(obj.ReleaseListener);
            end
        end

        function tf = knobHeld(obj)
            % True while the thumb of a row is held.
            tf = obj.Grip ~= 0;
        end

        function letGo(obj)
            % The mouse button went up. A drag that still holds a thumb ends
            % here; one that sent ValueChanged holds none.
            if isempty(obj.Grid) || ~isvalid(obj.Grid)
                % The strip of a window that was built again.
                delete(obj.ReleaseListener);
                return
            end
            k = obj.Grip;
            if k == 0 || k > numel(obj.Codes) || ~isvalid(obj.Plane)
                return
            end
            if bitand(obj.State, obj.Moving) == 0 ...
                    && ~isequal(obj.valueOf(obj.Codes(k)), obj.snap(k, obj.Gripped))
                % Something else set the value since: show that one.
                obj.Grip = 0;
                obj.sync();
                return
            end
            obj.live(@() obj.move(k, obj.Gripped, true));
        end

        function fit(obj, width)
            % Narrow boxes in a plot column of WIDTH pixels, so that the
            % slider keeps a length that can be dragged.
            narrow = width < obj.NarrowWidth;
            long = width >= obj.LongWidth;
            obj.Width = width;
            if narrow == obj.Narrow && long == obj.LongBoxes
                for k = 1:numel(obj.Ui)
                    obj.fitLimits(k);
                end
                return
            end
            obj.Narrow = narrow;
            obj.LongBoxes = long;
            for row = reshape(obj.Grid.Children, 1, [])
                obj.setColumns(row);
            end
            for k = 1:numel(obj.Ui)
                obj.fitValue(k);
                obj.fitLimits(k);
            end
        end

        function s = rows(obj)
            % What each row moves and over which range, for the plane that
            % replaces this one after an edit of the model.
            s = struct("Codes", obj.Codes, "Ranges", obj.Ranges);
        end

        function setRows(obj, s)
            % The rows S of rows(). A row whose target the model does not
            % have is left out; with none left the rows stay as they are. A
            % value outside the range of its row widens it.
            keep = ismember(s.Codes, obj.targets());
            if ~any(keep)
                return
            end
            obj.Codes = s.Codes(keep);
            obj.Ranges = s.Ranges(keep, :);
            obj.Last = NaN(1, numel(obj.Codes));
            for k = 1:numel(obj.Codes)
                v = obj.valueOf(obj.Codes(k));
                if isfinite(v)
                    obj.widen(k, v);
                end
                obj.Last(k) = v;
            end
            obj.resize();
        end

        function sync(obj)
            % Show the values that the plane holds now.
            if isempty(obj.Grid) || ~isvalid(obj.Grid)
                return
            end
            if ~isequal(obj.Model, obj.Plane.Model)
                several = numel(obj.Codes) > 1;
                obj.reset();
                if several
                    obj.fitHeight();
                end
                return
            end
            for k = 1:numel(obj.Codes)
                v = obj.valueOf(obj.Codes(k));
                % Only a new value widens: a range the user set stays.
                if isfinite(v) && ~isequal(v, obj.Last(k))
                    obj.widen(k, v);
                end
                obj.Last(k) = v;
                obj.showRow(k);
            end
        end

        function s = openedRows(obj, first)
            % The rows of a window that opens the model with the values of
            % now, as rows() gives them: one row on the first target, over
            % the range of the model's own value, wider when the value of
            % now lies outside it. FIRST is the initial value of the first
            % state, for a model without parameters.
            codes = obj.targets();
            v = first;
            if startsWith(codes(1), "p:")
                v = obj.Model.ParameterValues(1);
            end
            r = obj.rangeFor(codes(1), v);
            held = obj.valueOf(codes(1));
            if isfinite(held) && ~obj.pastByRounding(r, held)
                r = [min(r(1), held), max(r(2), held)];
            end
            s = struct("Codes", codes(1), "Ranges", r);
        end

        function tf = chosenByHand(obj)
            % True when the user chose what the rows show or their ranges.
            tf = bitand(obj.State, obj.Chosen) ~= 0;
        end

        function keepChoice(obj)
            % The rows are a choice of the user: those of a session file, or
            % those the user chose before an edit of the model.
            obj.State = bitor(obj.State, obj.Chosen);
        end

        function reopen(obj)
            % Each row gets the range that the value of now would open with
            % (the button Reset, after the values are back).
            if isempty(obj.Grid) || ~isvalid(obj.Grid)
                return
            end
            obj.Grip = 0;
            for k = 1:numel(obj.Codes)
                v = obj.valueOf(obj.Codes(k));
                obj.Ranges(k, :) = obj.rangeFor(obj.Codes(k), v);
                obj.Last(k) = v;
                obj.showRow(k);
            end
        end
    end

    methods (Access = private)
        function reset(obj)
            % One row, on the first target of the model of now.
            obj.Model = obj.Plane.Model;
            obj.State = bitand(obj.State, bitcmp(obj.Chosen));
            codes = obj.targets();
            obj.Codes = strings(1, 0);
            obj.Ranges = zeros(0, 2);
            obj.Last = zeros(1, 0);
            obj.forget(numel(obj.WaitCodes));
            obj.append(codes(1));
            obj.build();
        end

        function append(obj, code)
            v = obj.valueOf(code);
            obj.Codes(end+1) = code;
            obj.Ranges(end+1, :) = obj.rangeFor(code, v);
            obj.Last(end+1) = v;
        end

        function [codes, labels] = targets(obj)
            m = obj.Model;
            params = reshape(m.Parameters, 1, []);
            vars = reshape(m.Variables, 1, []);
            codes = ["p:" + params, "s:" + vars, "t"];
            name = "T";
            if m.IsMap
                name = "N";
            end
            if any(params == name)
                name = name + " (time)";
            end
            labels = [params, vars + "(0)", name];
        end

        function v = valueOf(obj, code)
            % The value the plane holds for CODE, NaN for one not given.
            p = obj.Plane;
            if code == "t"
                v = p.runTime();
                if isempty(v)
                    v = NaN;
                end
            elseif startsWith(code, "p:")
                v = p.Params(obj.Model.Parameters == extractAfter(code, 2));
            else
                v = p.Slice(obj.Model.Variables == extractAfter(code, 2));
            end
        end

        function r = rangeFor(obj, code, v)
            if code == "t"
                if isnan(v)
                    r = [NaN NaN];
                elseif obj.Model.IsMap
                    r = [1 max(2, 2 * v)];
                else
                    r = [v / 100, 2 * v];
                end
            elseif startsWith(code, "p:")
                % From 0 to twice a positive value. A negative one goes past
                % 0, where a normal form bifurcates.
                if v > 0
                    r = [0, 2 * v];
                elseif v < 0
                    r = [2 * v, -v];
                else
                    r = [-1 1];
                end
            elseif isnan(v)
                r = [-1 1];
            else
                r = v + max(1, abs(v)) * [-1 1];
            end
        end

        function tf = pastByRounding(~, r, v)
            % True when V lies outside the range R by no more than rounding:
            % 1e-12 of its length, as for an axis of the plane.
            past = max(r(1) - v, v - r(2));
            tf = past > 0 && past <= 1e-12 * (r(2) - r(1));
        end

        function v = shownValue(obj, k)
            % The value that row K shows: 0 for one that is zero but for
            % rounding and lies past an end. The plane computes with the
            % value as it is.
            v = obj.Last(k);
            r = obj.Ranges(k, :);
            if obj.pastByRounding(r, v) && abs(v) <= 1e-12 * (r(2) - r(1))
                v = 0;
            end
        end

        function widen(obj, k, v)
            r = obj.Ranges(k, :);
            if any(isnan(r))
                obj.Ranges(k, :) = obj.rangeFor(obj.Codes(k), v);
                return
            end
            % A value that rounding alone put past an end leaves the range.
            if obj.pastByRounding(r, v)
                return
            end
            if v < r(1)
                r(1) = v;
            end
            if v > r(2)
                r(2) = v;
                if obj.Codes(k) == "t"
                    % Room to go on: T doubles past the end.
                    r(2) = 2 * v;
                end
            end
            obj.Ranges(k, :) = r;
        end

        function setColumns(obj, row)
            if obj.Narrow
                box = 38;
                if obj.LongBoxes
                    box = 54;
                end
                row.ColumnWidth = {64, box, "1x", box, 48, 56, 20};
                row.ColumnSpacing = 2;
            else
                row.ColumnWidth = {72, 56, "1x", 56, 60, 58, 22};
                row.ColumnSpacing = 4;
            end
        end

        function build(obj)
            % Make the rows again from Codes. Each row is a grid of its
            % own with the target list in column 1.
            obj.Grip = 0;
            delete(obj.Grid.Children);
            n = numel(obj.Codes);
            obj.Grid.RowHeight = repmat({obj.RowHeight}, 1, n);
            [codes, labels] = obj.targets();
            ui = struct([]);
            for k = 1:n
                row = uigridlayout(obj.Grid, [1 7], Padding = [0 0 0 0]);
                row.Layout.Row = k;
                row.RowHeight = {"1x"};
                obj.setColumns(row);
                ui(k).Target = uidropdown(row, Items = cellstr(labels), ItemsData = cellstr(codes), ...
                    Value = char(obj.Codes(k)), Tag = "pc-slider-target-" + k, ...
                    ValueChangedFcn = @(src, ~) obj.live(@() obj.pickTarget(k, string(src.Value))));
                ui(k).From = uieditfield(row, "numeric", AllowEmpty = "on", Value = [], ...
                    Tag = "pc-slider-from-" + k, ...
                    Tooltip = "Lower end of the slider, and the lower bound of Diagram.", ...
                    ValueChangedFcn = @(~, ~) obj.live(@() obj.rangeEdited(k)));
                ui(k).Slider = uislider(row, Tag = "pc-slider-" + k, ...
                    MajorTicks = [], MinorTicks = [], ...
                    ValueChangingFcn = @(~, ev) obj.live(@() obj.move(k, ev.Value, false)), ...
                    ValueChangedFcn = @(~, ev) obj.live(@() obj.move(k, ev.Value, true)));
                ui(k).To = uieditfield(row, "numeric", AllowEmpty = "on", Value = [], ...
                    Tag = "pc-slider-to-" + k, ...
                    Tooltip = "Upper end of the slider, and the upper bound of Diagram.", ...
                    ValueChangedFcn = @(~, ~) obj.live(@() obj.rangeEdited(k)));
                ui(k).Value = uieditfield(row, "numeric", AllowEmpty = "on", Value = [], ...
                    Tag = "pc-slider-value-" + k, Tooltip = "The value now. Type one to set it.", ...
                    ValueChangedFcn = @(src, ~) obj.live(@() obj.typed(k, src.Value)));
                ui(k).Value.FontWeight = "bold";
                ui(k).Diagram = uibutton(row, Text = "Diagram", Tag = "pc-slider-diagram-" + k, ...
                    ButtonPushedFcn = @(~, ~) obj.live(@() obj.diagram(k)));
                if k == 1
                    ui(k).Edit = uibutton(row, Text = "+", Tag = "pc-slider-add", ...
                        Tooltip = "Add a slider (up to three).", ...
                        ButtonPushedFcn = @(~, ~) obj.live(@() obj.addRow()));
                else
                    ui(k).Edit = uibutton(row, Text = "-", Tag = "pc-slider-remove-" + k, ...
                        Tooltip = "Remove this slider.", ...
                        ButtonPushedFcn = @(~, ~) obj.live(@() obj.removeRow(k)));
                end
            end
            obj.Ui = ui;
            for k = 1:n
                obj.showRow(k);
            end
        end

        function showRow(obj, k)
            ui = obj.Ui(k);
            code = obj.Codes(k);
            v = obj.Last(k);
            r = obj.Ranges(k, :);
            % The list is narrow and cuts a long name: the tip says it whole.
            name = string(ui.Target.Items(strcmp(ui.Target.ItemsData, char(code))));
            ui.Target.Tooltip = char(name + ": what the slider moves, a parameter, " ...
                + "an initial value or the integration time.");
            ranged = all(isfinite(r));
            if ranged
                ui.From.Value = r(1);
                ui.To.Value = r(2);
                % A box can cut a long number: the tip says it whole.
                ui.From.Tooltip = char("Lower end of the slider, and the lower bound of Diagram. Now " ...
                    + sprintf("%.15g", r(1)) + ".");
                ui.To.Tooltip = char("Upper end of the slider, and the upper bound of Diagram. Now " ...
                    + sprintf("%.15g", r(2)) + ".");
                % The thumb belongs to the mouse until it is let go. A value
                % written before that reaches the window after newer places
                % of the mouse, and the thumb would go back there and stay.
                held = bitand(obj.State, obj.Moving) ~= 0 || obj.Grip == k;
                if ~held
                    ui.Slider.Limits = r;
                    at = v;
                    if isnan(at)
                        at = 0;
                    end
                    ui.Slider.Value = min(r(2), max(r(1), at));
                end
            else
                ui.From.Value = [];
                ui.To.Value = [];
                ui.From.Tooltip = 'Lower end of the slider, and the lower bound of Diagram.';
                ui.To.Tooltip = 'Upper end of the slider, and the upper bound of Diagram.';
            end
            if isnan(v)
                ui.Value.Value = [];
                ui.Value.Tooltip = 'The value now. Type one to set it.';
            else
                ui.Value.Value = obj.shownValue(k);
                % A tip is not rewritten while the knob is held: each new one
                % is drawn. It follows when the move ends.
                if obj.Grip == 0
                    ui.Value.Tooltip = char("The value now. Type one to set it. Now " ...
                        + sprintf("%.15g", v) + ".");
                end
            end
            obj.fitValue(k);
            obj.fitLimits(k);
            isParam = startsWith(code, "p:");
            ui.Diagram.Visible = isParam;
            if obj.Plane.jobBusy()
                return
            end
            ui.Slider.Enable = ranged;
            ui.From.Enable = ranged;
            ui.To.Enable = ranged;
            if isParam
                why = obj.Plane.noDiagram();
                ui.Diagram.Enable = why == "";
                if why == ""
                    why = "Follow the picked equilibrium in " + extractAfter(code, 2) ...
                        + " over the range of this slider, both ways.";
                end
                ui.Diagram.Tooltip = char(why);
            end
            if k == 1
                ui.Edit.Enable = numel(obj.Codes) < obj.MaxRows;
            end
        end

        function fitValue(obj, k)
            % The value box of row K shows its number whole: one with an
            % exponent takes two digits, and the box is as wide as the text
            % needs, at about 7 pixels a character. While the mouse holds
            % the thumb no width changes, or the thumb would move under the
            % pointer.
            box = obj.Ui(k).Value;
            v = obj.shownValue(k);
            format = "%11.4g";
            if contains(sprintf("%.4g", v), "e")
                format = "%.2g";
            end
            box.ValueDisplayFormat = format;
            if obj.Grip == k
                return
            end
            width = 60;
            if obj.Narrow
                width = 48;
            end
            if ~isnan(v)
                width = max(width, 7 * strlength(strtrim(sprintf(format, v))) + 8);
            end
            row = box.Parent;
            columns = row.ColumnWidth;
            if ~isequal(columns{box.Layout.Column}, width)
                columns{box.Layout.Column} = width;
                row.ColumnWidth = columns;
            end
        end

        function fitLimits(obj, k)
            % The two limit boxes of row K show their numbers whole, as the
            % value box does, as far as the row keeps a slider that can be
            % dragged; a number with an exponent takes two digits. While the
            % mouse holds a thumb no width changes.
            if obj.Grip == k
                return
            end
            row = obj.Ui(k).From.Parent;
            base = 56;
            if obj.Narrow
                base = 38 + 16 * obj.LongBoxes;
            end
            boxes = [obj.Ui(k).From, obj.Ui(k).To];
            need = [base base];
            r = obj.Ranges(k, :);
            for i = 1:2
                format = "%11.4g";
                if contains(sprintf("%.4g", r(i)), "e")
                    format = "%.2g";
                end
                boxes(i).ValueDisplayFormat = format;
                if isfinite(r(i))
                    need(i) = max(base, 7 * strlength(strtrim(sprintf(format, r(i)))) + 8);
                end
            end
            columns = row.ColumnWidth;
            % What the row has beside the slider and the two limit boxes.
            others = [columns{[1 5 6 7]}];
            room = obj.Width - sum(others) - 6 * row.ColumnSpacing - 40;
            if sum(need) > room
                need = base + floor(max(0, room - 2 * base) * (need - base) / max(1, sum(need - base)));
            end
            if ~isequal(columns([2 4]), num2cell(need))
                columns([2 4]) = num2cell(need);
                row.ColumnWidth = columns;
            end
        end

        function addRow(obj)
            if numel(obj.Codes) >= obj.MaxRows
                return
            end
            codes = obj.targets();
            free = codes(~ismember(codes, obj.Codes));
            if isempty(free)
                free = codes;
            end
            obj.State = bitor(obj.State, obj.Chosen);
            obj.append(free(1));
            obj.resize();
        end

        function removeRow(obj, k)
            obj.State = bitor(obj.State, obj.Chosen);
            obj.Codes(k) = [];
            obj.Ranges(k, :) = [];
            obj.Last(k) = [];
            obj.resize();
        end

        function resize(obj)
            obj.build();
            obj.fitHeight();
        end

        function fitHeight(obj)
            % The strip row of the plane is as high as the rows.
            g = obj.Plane.stripGrid();
            n = numel(obj.Codes);
            g.RowHeight{obj.Grid.Layout.Row} = n * obj.RowHeight + (n - 1) * obj.RowSpacing;
            obj.Plane.fitStrip();
        end

        function pickTarget(obj, k, code)
            obj.Grip = 0;
            obj.State = bitor(obj.State, obj.Chosen);
            v = obj.valueOf(code);
            obj.Codes(k) = code;
            obj.Ranges(k, :) = obj.rangeFor(code, v);
            obj.Last(k) = v;
            obj.showRow(k);
        end

        function rangeEdited(obj, k)
            obj.Grip = 0;
            lo = obj.Ui(k).From.Value;
            hi = obj.Ui(k).To.Value;
            ok = ~isempty(lo) && ~isempty(hi) && isfinite(lo) && isfinite(hi) && lo < hi ...
                && (obj.Codes(k) ~= "t" || lo > 0);
            if ~ok
                obj.showRow(k);
                text = "The range of a slider needs from < to.";
                if obj.Codes(k) == "t"
                    text = "The range of a time slider needs 0 < from < to.";
                end
                if any(~isfinite([lo hi]))
                    text = "The from and to boxes of the slider of " + obj.targetName(k) ...
                        + " need finite numbers.";
                end
                obj.Plane.say(text);
                return
            end
            obj.State = bitor(obj.State, obj.Chosen);
            obj.Ranges(k, :) = [lo hi];
            obj.showRow(k);
            obj.Plane.say(sprintf("The slider runs from %g to %g.", lo, hi));
        end

        function name = targetName(obj, k)
            % What the slider of row K moves, as its list shows it.
            ui = obj.Ui(k);
            name = string(ui.Target.Items(strcmp(ui.Target.ItemsData, char(obj.Codes(k)))));
        end

        function typed(obj, k, v)
            % A value typed in the value box. It widens the range.
            obj.Grip = 0;
            code = obj.Codes(k);
            if isempty(v)
                if startsWith(code, "s:")
                    obj.guard(@() obj.Plane.setStart(extractAfter(code, 2), []));
                elseif code == "t"
                    obj.guard(@() obj.Plane.editT([]));
                else
                    obj.showRow(k);
                end
                return
            end
            % The box takes Inf, which no value of the plane may be.
            if ~isfinite(v)
                obj.showRow(k);
                obj.Plane.say("Type a finite number in the value box of the slider of " ...
                    + obj.targetName(k) + ".");
                return
            end
            if code == "t" && ~(v > 0)
                obj.showRow(k);
                obj.Plane.say("Type a positive number for T.");
                return
            end
            if code == "t" && obj.Model.IsMap
                v = round(v);
            end
            obj.compute(k, v, true);
        end

        function move(obj, k, v, released)
            % The thumb of row K moved to V, or was let go there.
            obj.Grip = k * ~released;
            obj.Gripped = v;
            obj.compute(k, obj.snap(k, v), released);
        end

        function v = snap(obj, k, v)
            % The value that the place V of the thumb of row K stands for.
            r = obj.Ranges(k, :);
            if obj.Codes(k) == "t" && obj.Model.IsMap
                v = max(1, round(v));
            else
                v = round(v, -floor(log10((r(2) - r(1)) / 500)));
                v = min(r(2), max(r(1), v));
            end
        end

        function compute(obj, k, v, released)
            % Store the move and compute it, unless a step goes: the loop of
            % that step takes the newest one when it is done.
            code = obj.Codes(k);
            at = find(obj.WaitCodes == code, 1);
            if isempty(at)
                at = numel(obj.WaitCodes) + 1;
                obj.WaitCodes(at) = code;
                obj.WaitBits(at) = uint8(0);
            end
            obj.WaitValues(at) = v;
            if released
                obj.WaitBits(at) = bitor(obj.WaitBits(at), obj.Release);
            end
            if bitand(obj.State, obj.Moving) ~= 0
                return
            end
            obj.State = bitor(obj.State, obj.Moving);
            plane = obj.Plane;
            model = plane.Model;
            done = onCleanup(@() obj.rest());
            while ~isempty(obj.WaitCodes)
                code = obj.WaitCodes(1);
                value = obj.WaitValues(1);
                release = bitand(obj.WaitBits(1), obj.Release) ~= 0;
                obj.forget(1);
                try
                    obj.apply(code, value, release);
                catch err
                    % Into the status line: an alert for every step of a
                    % drag would bury the window.
                    if isvalid(plane)
                        plane.say(string(err.message));
                    end
                end
                if ~obj.alive(plane, model)
                    return
                end
                % Show the step and take the moves that came in.
                drawnow;
                if ~obj.alive(plane, model)
                    return
                end
            end
            delete(done);
            obj.sync();
        end

        function apply(obj, code, v, release)
            if code == "t"
                obj.Plane.dragT(v, release);
            elseif startsWith(code, "p:")
                obj.Plane.dragParameter(extractAfter(code, 2), v, release);
            else
                obj.Plane.dragStart(extractAfter(code, 2), v);
            end
        end

        function tf = alive(obj, plane, model)
            % True while the window, the plane, its model and the rows that
            % the move began with are still there.
            tf = isvalid(obj) && isvalid(plane) && isvalid(obj.Grid) ...
                && isvalid(model) && plane.Model == model;
        end

        function rest(obj)
            % The end of a move, however it ended.
            if isvalid(obj)
                obj.State = bitand(obj.State, obj.Chosen);
                obj.forget(numel(obj.WaitCodes));
            end
        end

        function forget(obj, n)
            % Drop the N oldest waiting moves.
            obj.WaitCodes(1:n) = [];
            obj.WaitValues(1:n) = [];
            obj.WaitBits(1:n) = [];
        end

        function diagram(obj, k)
            code = obj.Codes(k);
            r = obj.Ranges(k, :);
            % A value that rounding put past an end, which widens no range,
            % is still where the diagram starts.
            v = obj.valueOf(code);
            if obj.pastByRounding(r, v)
                r = [min(r(1), v), max(r(2), v)];
            end
            obj.guard(@() obj.Plane.diagramFrom(extractAfter(code, 2), r));
        end

        function live(obj, action)
            % Run a callback of a row, unless the model of the plane was
            % deleted: then the status line says so.
            m = obj.Plane.Model;
            if ~isempty(m) && ~isvalid(m)
                obj.Plane.say("The model of this window was deleted. Open a model to go on.");
                return
            end
            action();
        end

        function guard(obj, action)
            % Run a callback body; a failure goes to the status line.
            try
                action();
            catch err
                if isvalid(obj) && isvalid(obj.Plane)
                    obj.Plane.say(string(err.message));
                    obj.sync();
                end
            end
        end
    end
end
