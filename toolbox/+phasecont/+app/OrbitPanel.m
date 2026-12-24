classdef OrbitPanel < handle
    % The closed-orbit checks of a two-variable ODE, as a widget.
    %
    %   P = phasecont.app.OrbitPanel(PARENT, Model = F1, Params = F2, ...
    %       Window = F3, Axes = F4, Status = F5) builds the controls in the
    %   container PARENT. The panel asks the window that holds it through
    %   five functions:
    %     Model    @() the present phasecont.Model, or [] without one
    %     Params   @() the present parameter vector
    %     Window   @() the present window [x0 x1 y0 y1], in the order of the
    %              model variables, or [] when there is none
    %     Axes     @() the axes to draw on, or []
    %     Status   @(text) sets the status text
    %   ToAxes = @(P) Q is optional: it maps 2-by-K model states to 2-by-K
    %   points of the axes, for a plane that does not plot the first
    %   variable across and the second up. The default changes nothing. The
    %   edges of cells and of the region are drawn straight between the
    %   mapped corners.
    %
    % Controls: the Test list (Gradient, Lyapunov, Dulac, Trapping region),
    % one box for V or g, the region (first the window, and it follows the
    % window until a box is typed over) and the grid (first
    % 41 by 41), Use window, Check, Remove marks and the result text. The
    % checks are those of phasecont.closedOrbitChecks, with its default Tol,
    % which the text states before the first check.
    %
    % The marks are one patch or line object per color, tagged
    % pc-orbit-mark. They take no clicks, lie behind the runs and do not
    % change the limits of the axes. Cells are shaded by the sign of Vdot or
    % div(g f) (orange positive, blue negative), or where J12 and J21
    % differ. The trapping check draws the rectangle and, at up to 11 places
    % a side, an arrow along f: green where f points in or along the side,
    % red where it points out. An arrow stands for a stretch of samples and
    % is the most outward one of the stretch when any of them points out.
    %
    % P.refresh() is for the window to call after the model or a parameter
    % changed. It checks again when the last check took under 100 ms and the
    % boxes are as they were (a region that the panel filled may have
    % followed the window), and else removes the marks and says that the
    % result is out of date. A model that the checks refuse disables the
    % panel and says why.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (Hidden, SetAccess = private)
        % The result of the last check, as phasecont.closedOrbitChecks
        % returns it, or [] without one.
        Result = []
        % True when the model or a parameter changed after the last check.
        OutOfDate (1,1) logical = false
        % The time of the last check with its marks, in seconds.
        LastSeconds (1,1) double = NaN
    end

    properties (Hidden)
        % A check that took less than this is made again by refresh.
        FastSeconds (1,1) double = 0.1
    end

    properties (Access = private, Transient)
        Fcn (1,1) struct = struct()
        Ui (1,1) struct = struct()
        % The variables that the boxes are for.
        Names (1,:) string = strings(1, 0)
        % True while the model is refused or missing.
        Refused (1,1) logical = false
        % V and g as typed.
        Expression (1,2) string = ["" ""]
        % The test whose box is shown.
        Shown (1,1) string = "Gradient"
        % The samples of the last check while its marks are wanted, else [].
        Sample = []
        % The boxes as they were at the last check.
        Inputs = []
        % The text of the last result.
        Body (1,1) string = ""
        Marks = gobjects(0, 1)
        % The region that the panel put into the boxes itself. A box that
        % still holds it follows the window; a typed one stays.
        Filled (1,4) double = NaN(1, 4)
    end

    properties (Constant, Hidden)
        Tests = ["Gradient" "Lyapunov" "Dulac" "Trapping region"]
        Tol = 1e-9
        DefaultGrid = 41
        % Places a side where the trapping check draws an arrow.
        Places = 11
        Proof = "Samples are not a proof."
        RegionTip = "The region is a rectangle: x from, x to, y from, y to. No other shape can be tested."
    end

    methods (Hidden)
        function obj = OrbitPanel(parent, options)
            arguments
                parent (1,1)
                options.Model (1,1) function_handle
                options.Params (1,1) function_handle
                options.Window (1,1) function_handle
                options.Axes (1,1) function_handle
                options.Status (1,1) function_handle
                options.ToAxes (1,1) function_handle = @(P) P
            end
            obj.Mark = phasecont.internal.sessionMark();
            for name = ["Model" "Params" "Window" "Axes" "Status"]
                if ~isfield(options, name)
                    error("phasecont:app:missingCallback", ...
                        "OrbitPanel needs the callback %s.", name);
                end
            end
            obj.Fcn = options;
            obj.build(parent);
            % The marks are in another container than the controls.
            obj.Ui.Root.DeleteFcn = @(~, ~) obj.removeMarks();
            obj.refresh();
        end

        function refresh(obj)
            % refresh(P) follows a change of the model or of a parameter.
            if ~obj.alive()
                return
            end
            try
                m = obj.usableModel();
                if isempty(m)
                    return
                end
                if ~isequal(m.Variables, obj.Names)
                    obj.reset(m);
                    return
                end
                obj.fillFirst();
                if obj.Refused
                    obj.prompt();
                elseif ~isempty(obj.Result)
                    if ~obj.OutOfDate && ~isempty(obj.Sample) ...
                            && obj.LastSeconds < obj.FastSeconds ...
                            && obj.unchanged()
                        obj.evaluate(m);
                    else
                        obj.markOutOfDate();
                    end
                end
            catch err
                obj.fail(err);
            end
        end

        function followWindow(obj)
            % The region boxes that the panel filled take the new window.
            if ~obj.alive() || isempty(obj.Names)
                return
            end
            w = obj.window();
            if isempty(w)
                return
            end
            boxes = ["X0" "X1" "Y0" "Y1"];
            for k = 1:4
                v = obj.Ui.(boxes(k)).Value;
                if ~isempty(v) && v == obj.Filled(k)
                    obj.Ui.(boxes(k)).Value = w(k);
                    obj.Filled(k) = w(k);
                end
            end
        end

        function s = state(obj)
            % What the plane that replaces this one after an edit of the
            % model takes over: the inputs and the last result.
            obj.storeExpression();
            u = obj.Ui;
            region = {u.X0.Value, u.X1.Value, u.Y0.Value, u.Y1.Value};
            typed = cellfun(@(v, f) isempty(v) || v ~= f, region, num2cell(obj.Filled));
            s = struct("Names", obj.Names, "Test", string(u.Test.Value), ...
                "Expression", obj.Expression, "Region", {region}, ...
                "Typed", typed, "Grid", [u.Nx.Value u.Ny.Value], ...
                "Result", obj.Result, "Inputs", obj.Inputs, "Body", obj.Body);
        end

        function setState(obj, s)
            % Take S, the state() of the panel before an edit. It fits
            % only the same variables. A result is shown as out of date.
            if ~obj.alive() || ~isequal(s.Names, obj.Names)
                return
            end
            try
                u = obj.Ui;
                u.Test.Value = char(s.Test);
                obj.Shown = s.Test;
                obj.Expression = s.Expression;
                obj.showExpression();
                u.Nx.Value = s.Grid(1);
                u.Ny.Value = s.Grid(2);
                boxes = ["X0" "X1" "Y0" "Y1"];
                for k = find(s.Typed)
                    u.(boxes(k)).Value = s.Region{k};
                end
                if ~isempty(s.Result)
                    obj.Result = s.Result;
                    obj.Inputs = s.Inputs;
                    obj.Body = s.Body;
                    obj.markOutOfDate();
                end
            catch err
                obj.fail(err);
            end
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            obj.removeMarks();
            if isfield(obj.Ui, "Root") && isvalid(obj.Ui.Root)
                delete(obj.Ui.Root);
            end
        end
    end

    methods (Hidden)
        function redraw(obj)
            % redraw(P) draws the marks of the last check again without
            % computing it, for a new theme or new axes.
            if ~obj.alive() || isempty(obj.Sample)
                return
            end
            try
                obj.draw();
            catch err
                obj.fail(err);
            end
        end
    end

    methods (Access = private)
        % ---- the callbacks ----

        function act(obj, action)
            % Run a callback body. A deleted panel does nothing, and a
            % failure goes to the result text and the status.
            if ~obj.alive()
                return
            end
            try
                action();
            catch err
                obj.fail(err);
            end
        end

        function check(obj)
            m = obj.usableModel();
            if isempty(m)
                return
            end
            if ~isequal(m.Variables, obj.Names)
                obj.reset(m);
                obj.say("The model changed. Look at the region and press Check again.");
                return
            end
            obj.evaluate(m);
            if ~isempty(obj.Result)
                obj.tell(obj.shortName() + " check: " + obj.verdict().Verdict + ".");
            end
        end

        function evaluate(obj, m)
            in = obj.boxes();
            symbol = obj.symbolOf(in.Test);
            if symbol ~= "" && in.Expression == ""
                text = "Type " + symbol + " first, a function of " + m.Variables(1) ...
                    + " and " + m.Variables(2) + ". The box is empty.";
                if symbol == "g"
                    text = text + " Bendixson's criterion is g = 1.";
                end
                obj.ask(text);
                return
            end
            u = obj.Ui;
            empty = [isempty(u.X0.Value) isempty(u.X1.Value) ...
                isempty(u.Y0.Value) isempty(u.Y1.Value)];
            if any(empty)
                sides = [m.Variables(1) + [" from" " to"], m.Variables(2) + [" from" " to"]];
                obj.ask("Region box """ + sides(find(empty, 1)) ...
                    + """ is empty. Type a number, or press Use window.");
                return
            end
            start = tic;
            options = struct("Region", in.Region, "Grid", in.Grid, ...
                "Params", obj.Fcn.Params(), "Gradient", in.Test == "Gradient", ...
                "Lyapunov", [], "Dulac", [], ...
                "Trapping", in.Test == "Trapping region", "Tol", obj.Tol);
            if in.Test == "Lyapunov" || in.Test == "Dulac"
                options.(in.Test) = in.Expression;
            end
            [r, s] = phasecont.internal.orbitChecks(m, options);
            obj.Result = r;
            obj.Sample = s;
            obj.Inputs = in;
            obj.OutOfDate = false;
            obj.draw();
            obj.LastSeconds = toc(start);
            obj.Body = obj.describe();
            obj.say(obj.Body);
        end

        function ask(obj, text)
            % A value is missing: no result, and both texts ask for it.
            obj.forget();
            obj.say(text);
            obj.tell(text);
        end

        function onTest(obj)
            obj.storeExpression();
            obj.Shown = string(obj.Ui.Test.Value);
            obj.showExpression();
        end

        function useWindow(obj)
            w = obj.window();
            if isempty(w)
                obj.tell("The window is not available. The region boxes are unchanged.");
                return
            end
            obj.fillRegion(w);
        end

        function onRemove(obj)
            obj.removeMarks();
            obj.Sample = [];
            obj.tell("Removed the marks of the check.");
        end

        % ---- state ----

        function tf = alive(obj)
            tf = isvalid(obj) && isfield(obj.Ui, "Root") && isvalid(obj.Ui.Root);
        end

        function m = usableModel(obj)
            % The present model when the checks take it, with the controls
            % enabled; else [] with the controls disabled and the reason.
            m = obj.Fcn.Model();
            if isempty(m) || ~isvalid(m)
                why = "There is no model to check.";
            else
                why = phasecont.internal.orbitRefusal(m);
                if why ~= ""
                    why = "These checks need an ODE with two variables that " ...
                        + "does not use t and has no delay terms. This model " ...
                        + "cannot be checked because " + why + ".";
                end
            end
            obj.enable(why == "");
            if why ~= ""
                m = [];
                obj.forget();
                obj.Refused = true;
                obj.say(why);
            end
        end

        function reset(obj, m)
            % The boxes for a model with other variables.
            obj.forget();
            obj.Names = m.Variables;
            obj.Expression = ["" ""];
            obj.nameRange(obj.Ui.XFrom, m.Variables(1), m.Variables(2));
            obj.nameRange(obj.Ui.YFrom, m.Variables(2), m.Variables(1));
            w = obj.window();
            if isempty(w)
                for name = ["X0" "X1" "Y0" "Y1"]
                    obj.Ui.(name).Value = [];
                end
            else
                obj.fillRegion(w);
            end
            obj.showExpression();
            obj.prompt();
        end

        function prompt(obj)
            % What the text says before a check.
            obj.Refused = false;
            obj.say("Press Check to test a hypothesis at samples of a rectangle. " ...
                + "A value within Tol = " + sprintf("%g", obj.Tol) ...
                + " times the largest sampled size counts as zero." ...
                + newline + obj.Proof);
        end

        function forget(obj)
            % Drop the result and its marks.
            obj.removeMarks();
            obj.Result = [];
            obj.Sample = [];
            obj.Inputs = [];
            obj.Body = "";
            obj.OutOfDate = false;
            obj.LastSeconds = NaN;
        end

        function markOutOfDate(obj)
            obj.removeMarks();
            obj.Sample = [];
            obj.OutOfDate = true;
            obj.say("Out of date: model or parameter changed. Press Check." ...
                + newline + obj.Body);
        end

        function fail(obj, err)
            % A failed check has no result; its own words are the text.
            if ~obj.alive()
                return
            end
            obj.forget();
            obj.say(string(err.message));
            obj.tell(string(err.message));
        end

        function w = window(obj)
            % The window as four numbers with x0 < x1 and y0 < y1, or [].
            try
                w = obj.Fcn.Window();
            catch
                w = [];
            end
            if ~(isnumeric(w) && numel(w) == 4 && all(isfinite(w)) ...
                    && w(1) < w(2) && w(3) < w(4))
                w = [];
            else
                % The number fields take doubles only.
                w = double(w);
            end
        end

        function fillFirst(obj)
            % A window that came after the model fills empty boxes.
            u = obj.Ui;
            if isempty([u.X0.Value u.X1.Value u.Y0.Value u.Y1.Value])
                w = obj.window();
                if ~isempty(w)
                    obj.fillRegion(w);
                end
            end
        end

        function tf = unchanged(obj)
            % True when the boxes ask for the last check again. A region
            % that the panel filled, then and now, follows the window.
            in = obj.boxes();
            if in.Filled && obj.Inputs.Filled
                in.Region = obj.Inputs.Region;
            end
            tf = isequaln(in, obj.Inputs);
        end

        function in = boxes(obj)
            obj.storeExpression();
            test = string(obj.Ui.Test.Value);
            symbol = obj.symbolOf(test);
            e = "";
            if symbol ~= ""
                e = strtrim(obj.Expression(1 + (symbol == "g")));
            end
            u = obj.Ui;
            in = struct("Test", test, "Expression", e, ...
                "Region", [u.X0.Value u.X1.Value u.Y0.Value u.Y1.Value], ...
                "Grid", [u.Nx.Value u.Ny.Value], ...
                "Filled", isequal([u.X0.Value u.X1.Value u.Y0.Value u.Y1.Value], obj.Filled));
        end

        function storeExpression(obj)
            symbol = obj.symbolOf(obj.Shown);
            if symbol ~= ""
                obj.Expression(1 + (symbol == "g")) = string(obj.Ui.Expr.Value);
            end
        end

        function showExpression(obj)
            % The box of the shown test: V, g or none.
            symbol = obj.symbolOf(obj.Shown);
            names = obj.Names;
            if numel(names) ~= 2
                names = ["x" "y"];
            end
            on = matlab.lang.OnOffSwitchState(symbol ~= "");
            obj.Ui.ExprLabel.Visible = on;
            obj.Ui.Expr.Visible = on;
            heights = obj.Ui.Root.RowHeight;
            heights{2} = 22 * (symbol ~= "");
            obj.Ui.Root.RowHeight = heights;
            if symbol == ""
                return
            end
            obj.Ui.ExprLabel.Text = char(symbol);
            obj.Ui.Expr.Value = char(obj.Expression(1 + (symbol == "g")));
            % An example with long names would not fit the box.
            tooLong = sum(strlength(names)) > 12;
            if symbol == "V"
                example = "e.g. " + names(1) + "^2 + " + names(2) + "^2";
                if tooLong
                    example = "e.g. a sum of squares";
                end
                obj.Ui.Expr.Tooltip = "V of the model variables and parameters, to test the sign of Vdot";
            else
                example = "e.g. 1/(" + names(1) + "*" + names(2) + ")";
                if tooLong
                    example = "e.g. 1";
                end
                obj.Ui.Expr.Tooltip = "g of the model variables and parameters, to test the sign of div(g f). Bendixson's criterion is g = 1";
            end
            obj.Ui.Expr.Placeholder = char(example);
        end

        function fillRegion(obj, w)
            obj.Filled = w(:).';
            obj.Ui.X0.Value = w(1);
            obj.Ui.X1.Value = w(2);
            obj.Ui.Y0.Value = w(3);
            obj.Ui.Y1.Value = w(4);
        end

        function nameRange(obj, label, name, other)
            % The label of a region row. A long name is cut in the middle,
            % so the two boxes keep their room, and the tooltip has it all.
            label.Tooltip = char(name + ". " + obj.RegionTip);
            short = obj.cut(name);
            if short == obj.cut(other)
                % Both are cut to the same text: show the part where they
                % first differ.
                a = char(name);
                b = char(other);
                n = min(numel(a), numel(b));
                at = find([a(1:n) ~= b(1:n) true], 1);
                from = max(1, at - 3);
                to = min(numel(a), from + 6);
                short = string(a(from:to));
                if from > 1
                    short = ".." + short;
                end
                if to < numel(a)
                    short = short + "..";
                end
            end
            if strlength(short) <= 5
                short = short + " from";
            end
            label.Text = char(short);
        end

        function enable(obj, tf)
            on = matlab.lang.OnOffSwitchState(tf);
            for name = ["Test" "Expr" "X0" "X1" "Y0" "Y1" "Nx" "Ny" ...
                    "UseWindow" "Check" "Remove"]
                obj.Ui.(name).Enable = on;
            end
        end

        % ---- text ----

        function say(obj, text)
            obj.Ui.Result.Value = splitlines(string(text));
        end

        function tell(obj, text)
            % The status text of the window. A window that cannot take it
            % leaves the result text, which says the same.
            try
                obj.Fcn.Status(string(text));
            catch
            end
        end

        function c = verdict(obj)
            field = obj.Inputs.Test;
            if field == "Trapping region"
                field = "Trapping";
            end
            c = obj.Result.(field);
        end

        function name = shortName(obj)
            name = obj.Inputs.Test;
            if name == "Trapping region"
                name = "Trapping";
            end
        end

        function text = describe(obj)
            % The verdict and its reason, that samples are not a
            % proof, what was tested and what the marks mean.
            c = obj.verdict();
            in = obj.Inputs;
            what = in.Test;
            symbol = obj.symbolOf(in.Test);
            if symbol ~= ""
                what = what + ", " + symbol + " = " + in.Expression;
            end
            tested = sprintf("%s. %s %g to %g, %s %g to %g, %d x %d samples, Tol %g.", ...
                what, obj.Names(1), in.Region(1), in.Region(2), obj.Names(2), ...
                in.Region(3), in.Region(4), in.Grid(1), in.Grid(2), obj.Tol);
            switch in.Test
                case "Gradient"
                    marks = "Shaded cells: J12 and J21 differ.";
                case "Lyapunov"
                    marks = "Cells: orange Vdot > 0, blue Vdot < 0, zero not shaded.";
                case "Dulac"
                    marks = "Cells: orange div(g f) > 0, blue div(g f) < 0, zero not shaded.";
                otherwise
                    marks = "Arrows: green f points in or along the side, red out. " ...
                        + "A stretch with an outward sample shows its most outward one.";
            end
            text = strjoin([c.Verdict + ". " + c.Reason, obj.Proof, tested, marks], newline);
        end

        % ---- marks ----

        function removeMarks(obj)
            h = obj.Marks;
            delete(h(isgraphics(h)));
            obj.Marks = gobjects(0, 1);
        end

        function draw(obj)
            obj.removeMarks();
            ax = obj.Fcn.Axes();
            if isempty(obj.Sample) || isempty(ax) || ~isgraphics(ax)
                return
            end
            s = obj.Sample;
            colors = obj.colorsFor(ax);
            if obj.Inputs.Test == "Trapping region"
                obj.drawRegion(ax);
                obj.drawArrows(ax, colors);
            else
                v = s.(obj.Inputs.Test);
                positive = bitand(v.State, s.Bits.Positive) ~= 0;
                negative = bitand(v.State, s.Bits.Negative) ~= 0;
                if obj.Inputs.Test == "Gradient"
                    % A gradient system has J12 = J21: mark where it is not.
                    obj.drawCells(ax, positive | negative, colors.Differ, colors.Alpha);
                else
                    obj.drawCells(ax, positive, colors.Positive, colors.Alpha);
                    obj.drawCells(ax, negative, colors.Negative, colors.Alpha);
                end
            end
            obj.sendBack(ax);
        end

        function drawCells(obj, ax, which, color, alpha)
            % One patch with a cell around each marked sample, cut at the
            % edges of the region.
            if ~any(which)
                return
            end
            s = obj.Sample;
            R = obj.Result.Region;
            h = [R(2) - R(1); R(4) - R(3)] ./ (s.Grid(:) - 1) / 2;
            X = s.X(:, which);
            lo = max(R([1 3])', X - h);
            hi = min(R([2 4])', X + h);
            x = [lo(1, :); hi(1, :); hi(1, :); lo(1, :)];
            y = [lo(2, :); lo(2, :); hi(2, :); hi(2, :)];
            Q = obj.Fcn.ToAxes([x(:)'; y(:)']);
            n = size(X, 2);
            h = patch(ax, "Faces", reshape(1:4*n, 4, n)', "Vertices", Q', ...
                "FaceColor", color, "FaceAlpha", alpha, "EdgeColor", "none", ...
                "Tag", "pc-orbit-mark", "HitTest", "off", "PickableParts", "none", ...
                "XLimInclude", "off", "YLimInclude", "off");
            obj.keep(h);
        end

        function keep(obj, h)
            % One more mark, left out of a legend of the axes.
            h.Annotation.LegendInformation.IconDisplayStyle = "off";
            obj.Marks(end+1, 1) = h;
        end

        function drawRegion(obj, ax)
            R = obj.Result.Region;
            Q = obj.Fcn.ToAxes([R([1 2 2 1 1]); R([3 3 4 4 3])]);
            h = line(ax, Q(1, :), Q(2, :), Color = ax.XColor, LineWidth = 1, ...
                Tag = "pc-orbit-mark", HitTest = "off", PickableParts = "none", ...
                XLimInclude = "off", YLimInclude = "off");
            obj.keep(h);
        end

        function drawArrows(obj, ax, colors)
            s = obj.Sample;
            t = s.Trapping;
            out = bitand(t.State, s.Bits.Positive) ~= 0;
            pick = obj.places(t, out);
            P = t.X(:, pick);
            F = t.F(:, pick);
            R = obj.Result.Region;
            % The directions of f on the axes, in pixels, so the arrows
            % have one length. The step only maps a direction through ToAxes.
            A = obj.Fcn.ToAxes(P);
            unit = F ./ max(vecnorm(F), realmin);
            B = obj.Fcn.ToAxes(P + 1e-6 * hypot(R(2) - R(1), R(4) - R(3)) * unit);
            span = [diff(ax.XLim); diff(ax.YLim)];
            pixels = obj.plotPixels(ax, span);
            e = (B - A) .* (pixels ./ span);
            e = e ./ max(vecnorm(e), realmin);
            perData = span ./ pixels;
            len = min(24, max(10, 0.06 * min(pixels)));
            % An arrow that points out ends at its sample and one that
            % points in starts there, so both lie inside the region.
            state = t.State(pick);
            back = (bitand(state, s.Bits.Positive) ~= 0) ...
                + 0.5 * (bitand(state, s.Bits.Zero) ~= 0);
            tail = A - len * back .* e .* perData;
            head = tail + len * e .* perData;
            turn = [cosd(25) -sind(25); sind(25) cosd(25)];
            wing1 = head - 0.45 * len * (turn * e) .* perData;
            wing2 = head - 0.45 * len * (turn' * e) .* perData;
            gap = NaN(size(tail));
            % Seven columns an arrow: tail, head, break, wing, head, wing,
            % break.
            V = permute(cat(3, tail, head, gap, wing1, head, wing2, gap), [1 3 2]);
            zero = all(F == 0, 1);
            red = out(pick);
            obj.drawArrowLine(ax, V(:, :, ~red), zero(~red), colors.In, 1.5);
            obj.drawArrowLine(ax, V(:, :, red), zero(red), colors.Out, 2.2);
        end

        function drawArrowLine(obj, ax, V, zero, color, width)
            % One line object for the arrows of one color. A sample where f
            % is zero has no direction and gets a dot.
            if isempty(V)
                return
            end
            x = reshape(V(1, :, :), 1, []);
            y = reshape(V(2, :, :), 1, []);
            h = line(ax, x, y, Color = color, LineWidth = width, ...
                Tag = "pc-orbit-mark", HitTest = "off", PickableParts = "none", ...
                XLimInclude = "off", YLimInclude = "off");
            if any(zero)
                h.MarkerIndices = 7 * find(zero) - 6;
                h.Marker = "o";
                h.MarkerSize = 4;
                h.MarkerFaceColor = color;
            end
            obj.keep(h);
        end

        function pick = places(obj, t, out)
            % The boundary values that get an arrow: each side is cut into
            % at most Places stretches. A stretch where f points out shows
            % its most outward value. Ties and the other stretches take the
            % value at the middle, or at the inner end in the first and the
            % last stretch, so arrows do not stick out past the corners.
            pick = zeros(1, 0);
            for side = 1:4
                on = find(t.Side == side);
                n = numel(on);
                m = min(n, obj.Places);
                edges = round(linspace(0, n, m + 1));
                for k = 1:m
                    stretch = on(edges(k) + 1:edges(k + 1));
                    if k == 1
                        at = stretch(end);
                    elseif k == m
                        at = stretch(1);
                    else
                        at = stretch(ceil(numel(stretch) / 2));
                    end
                    shown = stretch(out(stretch));
                    if isempty(shown)
                        shown = stretch;
                    else
                        shown = shown(t.q(shown) == max(t.q(shown)));
                    end
                    [~, i] = min(abs(shown - at));
                    pick(end+1) = shown(i); %#ok<AGROW>
                end
            end
        end

        function sendBack(obj, ax)
            % The marks go behind everything else in the axes: the runs, the
            % points and the field.
            if isempty(obj.Marks)
                return
            end
            kids = ax.Children;
            mine = arrayfun(@(k) any(k == obj.Marks), kids);
            ax.Children = [kids(~mine); kids(mine)];
        end

        % ---- controls ----

        function build(obj, parent)
            u = struct();
            u.Root = uigridlayout(parent, [7 1], Padding = [4 4 4 4], ...
                RowSpacing = 3, Tag = "pc-orbit-panel");
            u.Root.RowHeight = {22, 0, 22, 22, 22, 22, "1x"};

            row = rowGrid(1, {"fit", "1x", 0});
            uilabel(row, Text = "Test");
            u.Test = uidropdown(row, Items = cellstr(obj.Tests), Tag = "pc-orbit-test", ...
                ValueChangedFcn = @(~, ~) obj.act(@() obj.onTest()));
            u.Test.Layout.Column = [2 3];

            row = rowGrid(2, {18, "1x", 0});
            u.ExprLabel = uilabel(row, Text = "V", Tag = "pc-orbit-expr-label");
            u.Expr = uieditfield(row, "text", Tag = "pc-orbit-expr", ...
                ValueChangedFcn = @(~, ~) obj.act(@() obj.storeExpression()));
            u.Expr.Layout.Column = [2 3];

            tip = char(obj.RegionTip);
            [u.XFrom, u.X0, u.X1] = rangeRow(3, "x", "pc-orbit-x0", "pc-orbit-x1");
            [u.YFrom, u.Y0, u.Y1] = rangeRow(4, "y", "pc-orbit-y0", "pc-orbit-y1");

            row = rowGrid(5, {"fit", "1x", "fit", "1x", 82});
            uilabel(row, Text = "Grid", Tooltip = "Samples in x and in y");
            u.Nx = uieditfield(row, "numeric", Value = obj.DefaultGrid, ...
                Tag = "pc-orbit-nx", Tooltip = "Samples in the first variable");
            uilabel(row, Text = "by");
            u.Ny = uieditfield(row, "numeric", Value = obj.DefaultGrid, ...
                Tag = "pc-orbit-ny", Tooltip = "Samples in the second variable");
            u.UseWindow = uibutton(row, Text = "Use window", Tag = "pc-orbit-use-window", ...
                Tooltip = "Set the region to the window of the plane", ...
                ButtonPushedFcn = @(~, ~) obj.act(@() obj.useWindow()));

            row = rowGrid(6, {"1x", "1x"});
            u.Check = uibutton(row, Text = "Check", Tag = "pc-orbit-check", ...
                ButtonPushedFcn = @(~, ~) obj.act(@() obj.check()));
            u.Remove = uibutton(row, Text = "Remove marks", Tag = "pc-orbit-remove", ...
                ButtonPushedFcn = @(~, ~) obj.act(@() obj.onRemove()));

            u.Result = uitextarea(u.Root, Editable = "off", Tag = "pc-orbit-result");
            u.Result.Layout.Row = 7;
            obj.Ui = u;

            function g = rowGrid(at, widths)
                % One row of controls. Each control sits in row 1 of its own
                % grid, away from the places older tests search.
                g = uigridlayout(u.Root, [1 numel(widths)], Padding = [0 0 0 0], ...
                    ColumnSpacing = 3);
                g.ColumnWidth = widths;
                g.Layout.Row = at;
            end

            function [label, from, to] = rangeRow(at, name, tagFrom, tagTo)
                g = rowGrid(at, {"fit", "1x", "fit", "1x"});
                label = uilabel(g, Text = char(name + " from"), Tooltip = tip);
                from = uieditfield(g, "numeric", AllowEmpty = "on", Value = [], ...
                    Tag = tagFrom, Tooltip = tip);
                uilabel(g, Text = "to");
                to = uieditfield(g, "numeric", AllowEmpty = "on", Value = [], ...
                    Tag = tagTo, Tooltip = tip);
            end
        end
    end

    methods (Static, Access = private)
        function short = cut(name)
            % A name of more than 9 characters, cut in the middle.
            short = name;
            if strlength(name) > 9
                short = extractBefore(name, 5) + ".." + extractAfter(name, strlength(name) - 3);
            end
        end

        function symbol = symbolOf(test)
            % The box a test needs: "V", "g" or none.
            symbol = "";
            if test == "Lyapunov"
                symbol = "V";
            elseif test == "Dulac"
                symbol = "g";
            end
        end

        function pixels = plotPixels(ax, span)
            % The pixels that SPAN, the width and height in data units,
            % take on the screen. With equal data scales or a set box shape
            % the plot box is smaller than the frame of the axes.
            units = ax.Units;
            if ~strcmp(units, "pixels")
                ax.Units = "pixels";
            end
            pixels = ax.InnerPosition(3:4)';
            ax.Units = units;
            % An axes that was never laid out has no size to measure.
            if any(pixels < 50)
                pixels = [300; 300];
            end
            shape = [];
            if strcmp(ax.DataAspectRatioMode, "manual")
                shape = span ./ ax.DataAspectRatio(1:2)';
            elseif strcmp(ax.PlotBoxAspectRatioMode, "manual")
                shape = ax.PlotBoxAspectRatio(1:2)';
            end
            if ~isempty(shape)
                pixels = shape * min(pixels ./ shape);
            end
        end

        function c = colorsFor(ax)
            % Orange and blue, green and red from the color-blind safe set
            % of Okabe and Ito, brighter on a dark axes.
            bg = ax.Color;
            if isnumeric(bg) && numel(bg) == 3 && mean(bg) < 0.5
                c = struct("Positive", [1.00 0.69 0.20], "Negative", [0.34 0.71 0.91], ...
                    "Differ", [0.90 0.60 0.80], "In", [0.20 0.80 0.60], ...
                    "Out", [1.00 0.45 0.25], "Alpha", 0.24);
            else
                c = struct("Positive", [0.90 0.60 0.00], "Negative", [0.00 0.45 0.70], ...
                    "Differ", [0.80 0.47 0.65], "In", [0.00 0.55 0.40], ...
                    "Out", [0.84 0.25 0.00], "Alpha", 0.22);
            end
        end
    end
end
