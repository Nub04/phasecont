classdef CaseBar < handle
    % Buttons for named sets of parameter values ("cases") in
    % phasecont.app.Studio.
    %
    %   bar = phasecont.app.CaseBar(parent, getValues, choose, setStatus)
    %
    % PARENT is any uifigure container. getValues() returns the present
    % values as a scalar struct, parameter name to number. choose(values) is
    % called with such a struct when a case is chosen. setStatus(text) shows
    % a line of text. The bar reports the chosen values and changes no model.
    %
    % "+ Case" stores the present values under a name. The name says what
    % differs from the last case, or from the values given to setBase while
    % there is no case: "a = 0.4", two values at most. The menu of a case
    % button renames it in place, replaces its values with the present ones
    % or deletes it. No two cases share a name: the second one gets a number.
    %
    % A case button is pressed when its values are the present ones
    % (markCurrent). A case that names a parameter the model lacks
    % (setModelNames) is grey and cannot be chosen; it is never dropped.
    %
    % setSets puts a button in front of the cases for each set block of the
    % model file. Such a button is not a case: it is not saved, renamed or
    % deleted, and a press calls SetChosenFcn with its number.
    %
    % cases() returns a struct array with the fields Name and Values, where
    % each value is text with 17 digits ("0.10000000000000001", "-0",
    % "Inf"). It goes through jsonencode and jsondecode with every bit, and
    % setCases takes it back in any shape that jsondecode gives. It makes
    % buttons for at most MaxCases cases and says how many it left out.
    %
    % The bar wraps its buttons into rows of 26 pixels and shows two rows at
    % most; more rows scroll. Height is the height the bar asks for, and
    % HeightChangedFcn, when set, is called with it when it changes.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (Hidden, Transient)
        % Called as HeightChangedFcn(pixels) when Height changes.
        HeightChangedFcn = []
        % Called as SetChosenFcn(k) when the button of the k-th set of
        % setSets is pressed.
        SetChosenFcn = []
    end

    properties (Hidden, SetAccess = private, Transient)
        % The panel that holds the bar. Set its Layout to place the bar.
        Panel
        % The height in pixels that the bar asks for: one or two rows.
        Height (1,1) double = 26
    end

    properties (Access = private, Transient)
        GetValues
        Choose
        SetStatus
        Rows
        AddButton
        Field = []
        OkButton = []
        % One entry per case, in the order of the buttons.
        Ids = zeros(1, 0)
        Names = strings(1, 0)
        Values = cell(1, 0)
        Flags = zeros(1, 0, "uint8")
        Buttons = gobjects(1, 0)
        % The buttons of the set blocks of the model file.
        SetButtons = gobjects(1, 0)
        % The context menus, children of the figure and not of the panel.
        Menus = gobjects(1, 0)
        NextId = 1
        Base = []
        % The parameter names of the model (a string row, which may be
        % empty), or [] while none were given.
        ModelNames = []
        Present = []
        % The buttons in each row, and the width it was made for.
        Plan = {}
        Width = 0
    end

    properties (Constant, Hidden)
        % A list of a session file gives at most this many buttons.
        MaxCases = 200
    end

    properties (Constant, Access = private)
        % Bits of Flags.
        Greyed = uint8(1)
        Current = uint8(2)
        Renaming = uint8(4)
        % Pixels.
        RowPixels = 26
        Gap = 4
        ButtonMargin = 16
        AddWidth = 56
        FieldWidth = 150
        OkWidth = 36
        ScrollBar = 16
        % The width taken while the window has not laid the bar out.
        DefaultWidth = 480
    end

    methods (Hidden)
        function obj = CaseBar(parent, getValues, choose, setStatus)
            arguments
                parent
                getValues (1,1) function_handle
                choose (1,1) function_handle
                setStatus (1,1) function_handle
            end
            obj.Mark = phasecont.internal.sessionMark();
            obj.GetValues = getValues;
            obj.Choose = choose;
            obj.SetStatus = setStatus;
            obj.Panel = uipanel(parent, BorderType = "none", ...
                AutoResizeChildren = "off", Tag = "pc-case-bar");
            % The event fires in a window on screen; the other methods also
            % look at the width.
            obj.Panel.SizeChangedFcn = @(~, ~) act(obj, @(o) o.relayout());
            % The menus of the buttons go with the panel, also when the host
            % is deleted before the bar.
            obj.Panel.DeleteFcn = @(~, ~) act(obj, @(o) o.dropMenus());
            obj.Rows = uigridlayout(obj.Panel, [1 1], ColumnWidth = {'1x'}, ...
                RowHeight = {obj.RowPixels}, RowSpacing = obj.Gap, ...
                Padding = [0 0 0 0], Scrollable = "on", Tag = "pc-case-rows");
            obj.AddButton = uibutton(obj.Rows, Text = "+ Case", ...
                Tag = "pc-case-add", ...
                Tooltip = "Store the present parameter values as a case", ...
                ButtonPushedFcn = @(~, ~) act(obj, @(o) o.addCase()));
            obj.refresh();
        end

        function s = cases(obj)
            % S = cases(obj) is a struct array with the fields Name and
            % Values, one per case.
            s = struct("Name", {}, "Values", {});
            for k = 1:numel(obj.Names)
                v = obj.Values{k};
                for n = string(fieldnames(v)).'
                    v.(n) = string(sprintf("%.17g", v.(n)));
                end
                s(k).Name = obj.Names(k);
                s(k).Values = v;
            end
        end

        function left = setCases(obj, list)
            % left = setCases(obj, LIST) puts back what cases() gave, also
            % after jsonencode and jsondecode. The first MaxCases entries get
            % a button, and LEFT is the number of the others. A LIST that
            % cannot be read raises phasecont:app:badOption and changes
            % nothing.
            if isempty(list)
                items = {};
            elseif iscell(list)
                items = list(:).';
            elseif isstruct(list)
                items = num2cell(list(:).');
            else
                badCases();
            end
            kept = min(numel(items), obj.MaxCases);
            left = numel(items) - kept;
            names = strings(1, kept);
            values = cell(1, kept);
            % The number that unique_ gave for each name, where it goes on.
            tried = containers.Map("KeyType", "char", "ValueType", "double");
            for k = 1:numel(items)
                [name, v] = readCase(items{k});
                if k > kept
                    continue
                end
                if name == ""
                    name = "Case " + k;
                end
                key = char(name);
                n = 1;
                if isKey(tried, key)
                    n = tried(key);
                end
                [names(k), tried(key)] = unique_(name, names(1:k-1), n);
                values{k} = v;
            end
            if ~obj.alive()
                return
            end
            obj.closeField();
            for k = numel(obj.Names):-1:1
                obj.remove(k);
            end
            for k = 1:numel(names)
                obj.append(names(k), values{k});
            end
            obj.refresh();
        end

        function setSets(obj, names, tips)
            % setSets(obj, NAMES, TIPS) makes a button for each set block of
            % the model file, with its name from NAMES and the line of TIPS
            % that says what it sets. The buttons of an earlier call go; at
            % most MaxCases are made. A name that comes twice gets a number.
            if ~obj.alive()
                return
            end
            names = reshape(string(names), 1, []);
            tips = reshape(string(tips), 1, []);
            n = min(numel(names), obj.MaxCases);
            delete(obj.SetButtons(isvalid(obj.SetButtons)));
            obj.SetButtons = gobjects(1, n);
            shown = strings(1, n);
            for k = 1:n
                shown(k) = unique_(names(k), shown(1:k-1));
                obj.SetButtons(k) = uibutton(obj.Rows, Text = char("Set: " + shown(k)), ...
                    Tag = "pc-set", Tooltip = char(tips(k)), ...
                    ButtonPushedFcn = @(~, ~) act(obj, @(o) o.pressSet(k)));
            end
            obj.Plan = {};
            obj.refresh();
        end

        function setBase(obj, values)
            % setBase(obj, VALUES) gives the values of the model, which the
            % name of the first case is compared with.
            obj.Base = numbers(values);
        end

        function setModelNames(obj, names)
            % setModelNames(obj, NAMES) greys the cases that name a
            % parameter outside NAMES.
            obj.ModelNames = reshape(string(names), 1, []);
            if obj.alive()
                % The bar shows for a model without parameters when its file
                % has sets; there is nothing to store in a case then.
                if isempty(obj.ModelNames)
                    obj.AddButton.Enable = "off";
                    obj.AddButton.Tooltip = "A case stores parameter values, and this model has no parameter.";
                else
                    obj.AddButton.Enable = "on";
                    obj.AddButton.Tooltip = "Store the present parameter values as a case";
                end
                obj.refresh();
            end
        end

        function markCurrent(obj, values)
            % markCurrent(obj, VALUES) presses the buttons of the cases
            % whose values are all equal to those in VALUES.
            obj.Present = numbers(values);
            if obj.alive()
                obj.refresh();
            end
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            obj.dropMenus();
            if ~isempty(obj.Panel) && isvalid(obj.Panel)
                delete(obj.Panel);
            end
        end
    end

    methods (Hidden)
        function relayout(obj)
            % Wrap the buttons again when the width of the bar changed.
            if obj.alive() && obj.measure() ~= obj.Width
                obj.arrange();
            end
        end
    end

    methods (Access = private)
        function tf = alive(obj)
            tf = isvalid(obj) && ~isempty(obj.Panel) && isvalid(obj.Panel) ...
                && isvalid(obj.Rows);
        end

        function dropMenus(obj)
            delete(obj.Menus(isvalid(obj.Menus)));
        end

        function say(obj, text)
            obj.SetStatus(text);
        end

        % ---- the actions of the buttons and menus ----

        function pressSet(obj, k)
            obj.closeField();
            if ~isempty(obj.SetChosenFcn)
                obj.SetChosenFcn(k);
            end
        end

        function addCase(obj)
            obj.closeField();
            v = numbers(obj.GetValues());
            if ~obj.alive()
                return
            end
            if isempty(fieldnames(v))
                obj.say("This model has no parameters to store in a case.");
                return
            end
            name = unique_(obj.nameOf(v), obj.Names);
            obj.append(name, v);
            obj.Present = v;
            obj.refresh();
            % The new button is last: show its row when the rows scroll.
            if numel(obj.Rows.RowHeight) > 2
                scroll(obj.Rows, "bottom");
            end
            obj.say("Stored the case """ + name + """.");
        end

        function press(obj, id)
            k = find(obj.Ids == id, 1);
            if isempty(k)
                return
            end
            obj.closeField();
            % The click turned the state button over: show the true state
            % before the choice, which can fail.
            obj.refresh();
            if bitand(obj.Flags(k), obj.Greyed)
                missing_ = setdiff(string(fieldnames(obj.Values{k})).', ...
                    obj.ModelNames, "stable");
                obj.say("The case """ + obj.Names(k) + """ sets " ...
                    + strjoin(missing_, ", ") + ", which this model does not have.");
                return
            end
            obj.Choose(obj.Values{k});
            % The choice may have closed the window or removed the bar.
            if ~obj.alive()
                return
            end
            v = numbers(obj.GetValues());
            if obj.alive()
                obj.markCurrent(v);
            end
        end

        function replace(obj, id)
            obj.closeField();
            v = numbers(obj.GetValues());
            k = find(obj.Ids == id, 1);
            if isempty(k) || ~obj.alive()
                return
            end
            if isempty(fieldnames(v))
                obj.say("This model has no parameters to store in a case.");
                return
            end
            obj.Values{k} = v;
            obj.Present = v;
            obj.refresh();
            obj.say("The case """ + obj.Names(k) + """ now holds the present values.");
        end

        function deleteCase(obj, id)
            obj.closeField();
            k = find(obj.Ids == id, 1);
            if isempty(k)
                return
            end
            name = obj.Names(k);
            obj.remove(k);
            obj.refresh();
            obj.say("Deleted the case """ + name + """.");
        end

        function startRename(obj, id)
            obj.closeField();
            k = find(obj.Ids == id, 1);
            if isempty(k)
                return
            end
            obj.Flags(k) = bitor(obj.Flags(k), obj.Renaming);
            obj.Field = uieditfield(obj.Rows, "text", Value = char(obj.Names(k)), ...
                Tag = "pc-case-field", ...
                ValueChangedFcn = @(~, ~) act(obj, @(o) o.commitRename()));
            obj.OkButton = uibutton(obj.Rows, Text = "OK", Tag = "pc-case-ok", ...
                ButtonPushedFcn = @(~, ~) act(obj, @(o) o.commitRename()));
            obj.arrange();
        end

        function commitRename(obj)
            k = find(bitand(obj.Flags, obj.Renaming), 1);
            if isempty(k) || isempty(obj.Field) || ~isvalid(obj.Field)
                return
            end
            name = strtrim(string(obj.Field.Value));
            obj.closeField();
            if name ~= "" && name ~= obj.Names(k)
                others = obj.Names;
                others(k) = [];
                obj.Names(k) = unique_(name, others);
            end
            obj.refresh();
        end

        function closeField(obj)
            % Take the text field away and show the button again.
            was = bitand(obj.Flags, obj.Renaming) ~= 0;
            obj.Flags = bitand(obj.Flags, bitcmp(obj.Renaming));
            field = obj.Field;
            ok = obj.OkButton;
            obj.Field = [];
            obj.OkButton = [];
            if ~isempty(field) && isvalid(field)
                delete(field);
            end
            if ~isempty(ok) && isvalid(ok)
                delete(ok);
            end
            if any(was) && obj.alive()
                obj.arrange();
            end
        end

        % ---- the list ----

        function name = nameOf(obj, v)
            % What differs from the last case, or from the base values.
            if ~isempty(obj.Values)
                ref = obj.Values{end};
            else
                ref = obj.Base;
            end
            parts = strings(1, 0);
            if ~isempty(ref)
                for n = string(fieldnames(v)).'
                    if ~isfield(ref, n) || ~isequaln(ref.(n), v.(n))
                        parts(end+1) = n + " = " + sprintf("%.6g", v.(n)); %#ok<AGROW>
                    end
                end
            end
            if isempty(parts)
                name = "Case " + (numel(obj.Names) + 1);
            elseif numel(parts) > 2
                name = strjoin(parts(1:2), ", ") + ", ...";
            else
                name = strjoin(parts, ", ");
            end
        end

        function append(obj, name, values)
            id = obj.NextId;
            obj.NextId = id + 1;
            b = uibutton(obj.Rows, "state", Tag = "pc-case", ...
                ValueChangedFcn = @(~, ~) act(obj, @(o) o.press(id)));
            menu = uicontextmenu(ancestor(obj.Panel, "figure"));
            uimenu(menu, Text = "Rename", ...
                MenuSelectedFcn = @(~, ~) act(obj, @(o) o.startRename(id)));
            uimenu(menu, Text = "Replace with present values", ...
                MenuSelectedFcn = @(~, ~) act(obj, @(o) o.replace(id)));
            uimenu(menu, Text = "Delete", ...
                MenuSelectedFcn = @(~, ~) act(obj, @(o) o.deleteCase(id)));
            b.ContextMenu = menu;
            obj.Ids(end+1) = id;
            obj.Names(end+1) = name;
            obj.Values{end+1} = values;
            obj.Flags(end+1) = 0;
            obj.Buttons(end+1) = b;
            obj.Menus(end+1) = menu;
        end

        function remove(obj, k)
            if isvalid(obj.Menus(k))
                delete(obj.Menus(k));
            end
            if isvalid(obj.Buttons(k))
                delete(obj.Buttons(k));
            end
            obj.Ids(k) = [];
            obj.Names(k) = [];
            obj.Values(k) = [];
            obj.Flags(k) = [];
            obj.Buttons(k) = [];
            obj.Menus(k) = [];
            obj.Plan = {};
        end

        % ---- drawing ----

        function refresh(obj)
            % Texts, grey, pressed state, then the rows.
            % A name wider than the bar is cut on its button.
            long = obj.widths() > obj.measure() - obj.ScrollBar;
            for k = 1:numel(obj.Names)
                v = obj.Values{k};
                own = string(fieldnames(v)).';
                grey = isstring(obj.ModelNames) && ~all(ismember(own, obj.ModelNames));
                now = obj.Present;
                on = ~grey && ~isempty(own) && ~isempty(now) && all(isfield(now, own));
                for n = own
                    on = on && isequaln(now.(n), v.(n));
                end
                flags = bitand(obj.Flags(k), obj.Renaming);
                if grey
                    flags = bitor(flags, obj.Greyed);
                end
                if on
                    flags = bitor(flags, obj.Current);
                end
                obj.Flags(k) = flags;
                b = obj.Buttons(k);
                b.Text = obj.Names(k);
                b.UserData = k;
                b.Value = on;
                tip = strings(1, 0);
                for n = own
                    tip(end+1) = n + " = " + sprintf("%.6g", v.(n)); %#ok<AGROW>
                end
                if long(k)
                    tip = [obj.Names(k), tip]; %#ok<AGROW>
                end
                if grey
                    b.FontColor = [0.5 0.5 0.5];
                    tip(end+1) = "not all of these are parameters of the model"; %#ok<AGROW>
                else
                    b.FontColorMode = "auto";
                end
                tip(end+1) = "Right click: rename, replace, delete"; %#ok<AGROW>
                b.Tooltip = strjoin(tip, newline);
            end
            obj.arrange();
        end

        function w = measure(obj)
            p = getpixelposition(obj.Panel);
            w = p(3);
            % A panel that was not laid out yet reports 100 or less.
            if w <= 100
                w = obj.DefaultWidth;
            end
        end

        function w = widths(obj)
            % The estimated width of each case in a row. 'fit' columns give
            % each button its exact width; the estimate only says where to
            % wrap and which names are too wide, so it is on the large side.
            w = textPixels(obj.Names) + obj.ButtonMargin;
            w(bitand(obj.Flags, obj.Renaming) ~= 0) = ...
                obj.FieldWidth + obj.OkWidth + obj.Gap;
        end

        function w = setWidths(obj)
            % The estimated width of each button of a set, as widths gives it
            % for the cases.
            w = zeros(1, numel(obj.SetButtons));
            for k = 1:numel(obj.SetButtons)
                w(k) = textPixels(string(obj.SetButtons(k).Text)) + obj.ButtonMargin;
            end
        end

        function plan = wrap(obj, width)
            % The buttons in each row, the sets first and then the cases,
            % counted together; the first row starts with "+ Case".
            plan = {zeros(1, 0)};
            used = obj.AddWidth;
            w = [obj.setWidths(), obj.widths()];
            for k = 1:numel(w)
                if used + obj.Gap + w(k) > width && used > 0
                    plan{end+1} = zeros(1, 0); %#ok<AGROW>
                    used = 0;
                    plan{end}(end+1) = k;
                    used = used + w(k);
                else
                    plan{end}(end+1) = k;
                    used = used + obj.Gap + w(k);
                end
            end
        end

        function arrange(obj)
            % Put the buttons into rows. Each row is a grid of its own, so
            % its columns fit its own buttons.
            width = obj.measure();
            obj.Width = width;
            plan = obj.wrap(width);
            limit = width;
            if numel(plan) > 2
                limit = width - obj.ScrollBar;
                plan = obj.wrap(limit);
            end
            renaming = bitand(obj.Flags, obj.Renaming) ~= 0;
            sets = numel(obj.SetButtons);
            % A button that is wider than the bar gets the width of the bar.
            cut = [obj.setWidths(), obj.widths()] > limit & [true(1, sets), ~renaming];
            key = [plan, {renaming, strlength(obj.Names), cut*limit, obj.setWidths()}];
            if isequal(key, obj.Plan)
                return
            end
            obj.Plan = key;
            % Take everything out of the old row grids before they go.
            old = findobj(obj.Rows.Children, "flat", "Type", "uigridlayout");
            obj.AddButton.Parent = obj.Rows;
            for k = 1:sets
                obj.SetButtons(k).Parent = obj.Rows;
            end
            for k = 1:numel(obj.Buttons)
                obj.Buttons(k).Parent = obj.Rows;
            end
            if ~isempty(obj.Field)
                obj.Field.Parent = obj.Rows;
                obj.OkButton.Parent = obj.Rows;
            end
            delete(old);
            rows = numel(plan);
            obj.Rows.RowHeight = repmat({obj.RowPixels}, 1, rows);
            for r = 1:rows
                line = uigridlayout(obj.Rows, [1 1], RowHeight = {obj.RowPixels}, ...
                    ColumnSpacing = obj.Gap, Padding = [0 0 0 0], Tag = "pc-case-row");
                line.Layout.Row = r;
                line.Layout.Column = 1;
                cells = {};
                if r == 1
                    put(obj.AddButton, line, 1);
                    cells = {'fit'};
                end
                for at = plan{r}
                    k = at - sets;
                    if k < 1
                        put(obj.SetButtons(at), line, numel(cells) + 1);
                        if cut(at)
                            obj.SetButtons(at).HorizontalAlignment = "left";
                            cells = [cells, {limit}]; %#ok<AGROW>
                        else
                            cells = [cells, {'fit'}]; %#ok<AGROW>
                        end
                    elseif renaming(k)
                        % The button waits, out of sight, under the field.
                        put(obj.Buttons(k), line, numel(cells) + 1);
                        obj.Buttons(k).Visible = "off";
                        put(obj.Field, line, numel(cells) + 1);
                        put(obj.OkButton, line, numel(cells) + 2);
                        cells = [cells, {obj.FieldWidth, obj.OkWidth}]; %#ok<AGROW>
                    else
                        put(obj.Buttons(k), line, numel(cells) + 1);
                        obj.Buttons(k).Visible = "on";
                        if cut(at)
                            obj.Buttons(k).HorizontalAlignment = "left";
                            cells = [cells, {limit}]; %#ok<AGROW>
                        else
                            obj.Buttons(k).HorizontalAlignment = "center";
                            cells = [cells, {'fit'}]; %#ok<AGROW>
                        end
                    end
                end
                line.ColumnWidth = [cells, {'1x'}];
            end
            % A grid adds rows and columns for a component put into it without
            % a place, as the moves above do: take them away again.
            obj.Rows.ColumnWidth = {'1x'};
            obj.Rows.RowHeight = repmat({obj.RowPixels}, 1, rows);
            height = min(rows, 2)*obj.RowPixels + (min(rows, 2) - 1)*obj.Gap;
            if height ~= obj.Height
                obj.Height = height;
                if ~isempty(obj.HeightChangedFcn)
                    obj.HeightChangedFcn(height);
                end
            end
        end
    end
end

function act(obj, what)
% A callback of the bar: nothing for a deleted bar, and every error goes to
% the status line.
if ~isvalid(obj)
    return
end
try
    what(obj);
catch err
    if isvalid(obj)
        try
            obj.say(string(err.message));
        catch
            warning("phasecont:app:caseBar", "%s", err.message);
        end
    end
end
end

function put(component, grid, column)
component.Parent = grid;
component.Layout.Row = 1;
component.Layout.Column = column;
end

function w = textPixels(names)
% An estimate of the width in pixels of each of NAMES in the font of a
% button, on the large side. The table holds one width per code point up to
% 591 (narrow, small, capital and wide characters) and 12 for all above.
persistent each
if isempty(each)
    s = char(0:591);
    each = repmat(6.8, 1, 593);
    each([isstrprop(s, "upper") | s == 'w', false]) = 9;
    each([ismember(s, ' ftrI()[]{}/\-'), false]) = 4.5;
    each([ismember(s, 'ijl|.,:;!'''), false]) = 3.5;
    each([ismember(s, 'WMm@%'), false]) = 11.5;
    each(593) = 12;
end
w = zeros(size(names));
for k = 1:numel(names)
    w(k) = sum(each(min(double(char(names(k))) + 1, 593)));
end
end

function [name, k] = unique_(name, taken, k)
% NAME, or NAME with the first number from 2 that is not taken. K, when
% given, is the number that an earlier call gave for this NAME: the names
% below it are still taken, so the search starts there.
base = name;
if nargin < 3
    k = 1;
elseif k > 1
    name = base + " (" + k + ")";
end
while any(taken == name)
    k = k + 1;
    name = base + " (" + k + ")";
end
end

function v = numbers(values)
% The scalar struct VALUES with every field a double scalar.
if ~(isstruct(values) && isscalar(values))
    error("phasecont:app:badOption", ...
        "Parameter values must be a struct with one number per name.");
end
v = values;
for n = string(fieldnames(v)).'
    x = v.(n);
    if ~(isnumeric(x) && isscalar(x) && isreal(x))
        error("phasecont:app:badOption", ...
            "The value of %s must be a real number.", n);
    end
    v.(n) = double(x);
end
end

function [name, values] = readCase(item)
% One entry of setCases: the name and the values as numbers.
if ~(isstruct(item) && isscalar(item) && isfield(item, "Name") ...
        && isfield(item, "Values"))
    badCases();
end
name = item.Name;
values = item.Values;
if ~(ischar(name) || (isstring(name) && isscalar(name))) ...
        || ~(isstruct(values) && isscalar(values))
    badCases();
end
name = strtrim(string(name));
if ismissing(name)
    name = "";
end
for n = string(fieldnames(values)).'
    x = values.(n);
    if ischar(x) || (isstring(x) && isscalar(x))
        % str2double reads "1i" as imaginary and "1,5" as 15.
        number = str2double(x);
        if contains(x, ",") || ~isreal(number) ...
                || (isnan(number) && string(x) ~= "NaN")
            badCases();
        end
        values.(n) = number;
    elseif isnumeric(x) && isscalar(x) && isreal(x)
        values.(n) = double(x);
    else
        badCases();
    end
end
end

function badCases()
error("phasecont:app:badOption", ...
    "The cases must be a list of entries with a Name and a struct of Values.");
end
