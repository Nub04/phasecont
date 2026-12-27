classdef Trajectory < handle & matlab.mixin.CustomDisplay
    % A computed solution of an initial value problem, or the iterates of
    % a map.
    %
    %   tr = phasecont.simulate(m, [0.1 0.2], [0 50])
    %   plot(tr)                  % phase plane of the first two variables
    %   plot(tr, Var = "x")       % x against t
    %   plot(tr, "x")             % the same
    %   plot(tr, Var = ["x" "y"]) % y against x
    %   plot(tr, Var = ["x" "y" "z"]) % a 3-D path
    %
    % A Trajectory holds copied data and no engine handle, so it stays
    % valid after the Model is deleted. Rows are time points: N points give
    % N-by-n arrays. For a map, rows are iterates.
    %
    % Properties
    %   T         time at each accepted step, N-by-1, with the start time
    %             first; for a map, the iterate index n0, ..., n1
    %   X         states, N-by-n
    %   X0        start state, n-by-1
    %   TSpan     [t0 t1] as given; t1 < t0 integrates backward; [n0 n1]
    %             for a map
    %   P         parameter vector of the run
    %   Stop      why the run stopped: "End" when it reached t1, else
    %             "MaxSteps", "StepTooSmall", "Cancelled" or "Error"
    %             ("" when unknown)
    %   Warnings  warning messages from the run
    %   Model     the phasecont.Model the run used
    %   Thin      the Thin tolerance of simulate, or [] when the run kept
    %             every row
    %   Output    table of the columns the model's only list names, in that
    %             order: t, a state or an aux quantity; an empty table (0
    %             columns, N rows) when the model has no only list
    %
    % Methods
    %   plot, toTable

    properties (SetAccess = private)
        T (:,1) double = zeros(0,1)
        X (:,:) double = zeros(0,0)
        X0 (:,1) double = zeros(0,1)
        TSpan (1,2) double = [0 0]
        P (:,1) double = zeros(0,1)
        Stop (1,1) string = ""
        Warnings (:,1) string = strings(0,1)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        Thin double {mustBeScalarOrEmpty} = []
    end

    properties (SetAccess = private, Hidden)
        % The run that produced the trajectory. A session stores the run.
        Record {mustBeA(Record, "phasecont.internal.RunRecord"), mustBeScalarOrEmpty} = phasecont.internal.RunRecord.empty
        % True for the iterates of a map (record Type "ITER"): plot draws
        % them as dots with no line between them.
        Map (1,1) logical = false
        % The names of the only list and where each Output column comes
        % from: 0 for T, k > 0 for column k of X, k < 0 for column -k of
        % AuxStore. AuxPick holds the indices into the model's aux names of
        % the AuxStore columns.
        OutputNames (1,:) string = strings(1,0)
        OutputSource (1,:) double = zeros(1,0)
        AuxPick (1,:) double = zeros(1,0)
        % The listed aux columns, N-by-numel(AuxPick); empty when the run
        % had no aux columns.
        AuxStore (:,:) double = zeros(0,0)
        % The names of the variables of the model of the run, so that they
        % are still known after it was deleted.
        VariableNames (1,:) string = strings(1,0)
    end

    properties (SetAccess = private, Hidden, Transient)
        % The names of the parameters of that model, for the display.
        ParameterNames (1,:) string = strings(1,0)
    end

    properties (Dependent)
        Output
    end

    methods (Hidden)
        function attachRecord(obj, record)
            % Internal use: remember the run that produced the trajectory.
            obj.Record = record;
        end

        function attachAux(obj, auxRows)
            % Internal use: keep the listed aux columns of the run rows.
            % auxRows is naux-by-N in the order of the model's aux names, or
            % empty when the rows have no aux columns (a run without the
            % aux key, or a session from before round E).
            if isempty(obj.AuxPick) || isempty(auxRows)
                return
            end
            obj.AuxStore = auxRows(obj.AuxPick, :).';
        end
    end

    methods
        function obj = Trajectory(values)
            % Internal use: values is a struct with the property names as fields.
            arguments
                values (1,1) struct = struct()
            end
            for name = string(fieldnames(values))'
                obj.(name) = values.(name);
            end
            if ~isempty(obj.Model) && isvalid(obj.Model)
                obj.VariableNames = obj.Model.Variables(:).';
                obj.ParameterNames = obj.Model.Parameters(:).';
            end
            obj.mapOutput();
        end

        function t = get.Output(obj)
            src = obj.OutputSource;
            if any(src < 0) && isempty(obj.AuxStore)
                error("phasecont:simulate:noAuxColumns", ...
                    "The trajectory was stored without its aux columns; " + ...
                    "run simulate again.");
            end
            cols = cell(1, numel(src));
            for k = 1:numel(src)
                if src(k) == 0
                    cols{k} = obj.T;
                elseif src(k) > 0
                    cols{k} = obj.X(:, src(k));
                else
                    cols{k} = obj.AuxStore(:, -src(k));
                end
            end
            if isempty(cols)
                t = table('Size', [numel(obj.T) 0], ...
                    'VariableTypes', strings(1, 0));
            else
                t = table(cols{:}, 'VariableNames', cellstr(obj.OutputNames));
            end
        end

        function tbl = toTable(tr)
            %TOTABLE The run as a table, for CSV or Excel.
            %   TBL = toTable(TR) has one row per row of TR: the time t (the
            %   iterate n for a map), one column per variable, and the aux
            %   quantities that the only line of the model file lists, which
            %   are the ones a run stores.
            %
            %   A column keeps the name of the model where it can. A variable
            %   called t, or n on a map, gets a suffix such as t_1, and
            %   TBL.Properties.Description says so. The Description also says
            %   when rows were left out (Thin) or the run stopped early.
            %   After delete(model) the names stay.
            %
            %   Example
            %     m = phasecont.Model.fromEquations(["x' = y" "y' = -x"], ...
            %         Init = struct(x = 1, y = 0));
            %     tr = phasecont.simulate(m, m.Init, [0 10]);
            %     tbl = toTable(tr);
            %     writetable(tbl, "run.csv");
            if ~isscalar(tr)
                error("phasecont:model:badTrajectory", ...
                    "toTable works on one Trajectory at a time; call it per element.");
            end
            first = "t";
            if tr.Map
                first = "n";
            end
            names = tr.storedNames();
            data = num2cell(tr.X(:, 1:numel(names)), 1);
            notes = strings(1, 0);
            src = tr.OutputSource;
            aux = find(src < 0);
            if ~isempty(aux) && isempty(tr.AuxStore) && ~isempty(tr.T)
                notes(end+1) = "The run was stored without its aux columns " ...
                    + "(" + strjoin(tr.OutputNames(aux), ", ") + "); run simulate again.";
                warning("phasecont:simulate:noAuxColumns", "%s", ...
                    phasecont.internal.displayText(notes(end)));
            elseif ~isempty(aux) && ~isempty(tr.AuxStore)
                for k = aux
                    names(end+1) = tr.OutputNames(k); %#ok<AGROW>
                    data{end+1} = tr.AuxStore(:, -src(k)); %#ok<AGROW>
                end
            end
            [names, renamed] = phasecont.internal.tableNames(names, first);
            tbl = table(tr.T, data{:}, VariableNames = cellstr([first names]));
            notes = [renamed notes];
            if ~isempty(tr.Thin)
                notes(end+1) = sprintf("Rows were left out (Thin = %g).", tr.Thin);
            end
            if tr.Stop ~= "" && tr.Stop ~= "End"
                notes(end+1) = "The run stopped early (" + tr.Stop + ").";
            end
            tbl.Properties.Description = char(strjoin(notes, " "));
        end

        function h = plot(tr, extra, options)
            % H = PLOT(TR) draws the path in the plane of the first two
            % variables, or x against t for a model with one variable.
            % PLOT(TR, Var = "x") or PLOT(TR, "x") draws that variable against
            % t, and Var = ["x" "y"] draws y against x. A variable is a name
            % or an index into Model.Variables. Var = ["x" "y" "z"] (three
            % different variables) draws a 3-D line with plot3, a marker at
            % the start and a z label, and sets view(3) on axes that still
            % show the 2-D view. PLOT(TR, Parent = AX) draws into AX
            % without resetting it. TR may be a 1-by-K array. Each path is
            % a line with Tag "pc-trajectory" and a marker at its start
            % (Tag "pc-start"). Without Parent the plot uses newplot, so
            % hold on is respected. H holds the lines and markers as a
            % column vector. The iterates of a map are drawn as dots with
            % no line between them, against "n" for one variable. On 2-D
            % axes a path with more rows than 4 times the axes width in
            % pixels is drawn through the rows that keep it within half a
            % pixel of every row, again after each zoom, pan or resize; its
            % UserData.PhaseContRows holds the indices into T of the drawn
            % rows.
            arguments
                tr phasecont.Trajectory
            end
            arguments (Repeating)
                extra
            end
            arguments
                options.Var = []
                options.Parent = []
            end
            options.Var = phasecont.internal.varByPlace(extra, options.Var, "tr", true);
            h = gobjects(0, 1);
            if isempty(tr)
                return
            end
            % A wrong Var is refused before newplot clears the axes.
            if ~isempty(options.Var)
                for k = 1:numel(tr)
                    tr(k).variableIndex(options.Var);
                end
            end
            if isempty(options.Parent)
                ax = newplot;
            else
                ax = options.Parent;
            end
            for k = 1:numel(tr)
                h = [h; tr(k).drawOne(ax, options.Var)]; %#ok<AGROW>
            end
            if nargout == 0
                clear h
            end
        end
    end

    methods (Access = protected)
        function displayScalarObject(tr)
            % What typing tr shows.
            try
                [head, rows] = tr.summary();
                phasecont.internal.showSummary(head, rows, "phasecont.Trajectory");
            catch
                fprintf("  phasecont.Trajectory (no summary)\n\n");
            end
        end
    end

    methods (Access = private)
        function names = storedNames(tr)
            % The variable names that are still known: of the model, else
            % those kept from the run, else x1, x2, ...
            n = size(tr.X, 2);
            if ~isempty(tr.Model) && isvalid(tr.Model)
                names = tr.Model.Variables(:).';
            else
                names = tr.VariableNames;
            end
            if numel(names) ~= n
                names = "x" + (1:n);
            end
        end

        function [head, rows] = summary(tr)
            count = numel(tr.T);
            variable = "t";
            one = "row";
            if tr.Map
                variable = "n";
                one = "iterate";
            end
            head = "phasecont.Trajectory: " + count + " " + one;
            if count ~= 1
                head = head + "s";
            end
            rows = strings(0, 2);
            if count > 0
                head = head + sprintf(", %s from %.6g to %.6g", variable, tr.T(1), tr.T(end));
                names = tr.storedNames();
                rows(end+1, :) = ["Start", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(names, tr.X(1, :)))];
                rows(end+1, :) = ["End", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(names, tr.X(end, :)))];
            end
            if ~isempty(tr.P)
                pars = "p" + (1:numel(tr.P));
                if numel(tr.ParameterNames) == numel(tr.P)
                    pars = tr.ParameterNames;
                end
                if ~isempty(tr.Model) && isvalid(tr.Model) ...
                        && numel(tr.Model.Parameters) == numel(tr.P)
                    pars = tr.Model.Parameters;
                end
                rows(end+1, :) = ["Parameters", phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(pars, tr.P))];
            end
            stop = tr.Stop;
            if stop == ""
                stop = "unknown";
            end
            if ~isempty(tr.Thin)
                stop = stop + sprintf("; rows left out (Thin = %g)", tr.Thin);
            end
            if ~isempty(tr.Warnings)
                stop = stop + "; see Warnings";
            end
            rows(end+1, :) = ["Stop", stop];
        end
    end

    methods (Access = private)
        function mapOutput(obj)
            % Where each name of the model's only list comes from. Names
            % match without regard to case, as in the .ode file.
            m = obj.Model;
            if isempty(m) || ~isvalid(m) || isempty(m.Only)
                return
            end
            names = m.Only;
            vars = lower(m.Variables);
            aux = lower(m.AuxNames);
            src = zeros(1, numel(names));
            pick = zeros(1, 0);
            for k = 1:numel(names)
                key = lower(names(k));
                if key == "t"
                    src(k) = 0;
                elseif any(vars == key)
                    src(k) = find(vars == key, 1);
                else
                    pick(end+1) = find(aux == key, 1); %#ok<AGROW>
                    src(k) = -numel(pick);
                end
            end
            obj.OutputNames = names;
            obj.OutputSource = src;
            obj.AuxPick = pick;
        end

        function h = drawOne(tr, ax, var)
            % Draw this trajectory on ax: one line and a marker at the start.
            n = size(tr.X, 2);
            if isempty(var)
                if n >= 2
                    idx = [1 2];
                else
                    idx = 1;
                end
            else
                idx = tr.variableIndex(var);
            end
            if numel(idx) == 3
                h = tr.drawThree(ax, idx);
                return
            end
            if isscalar(idx)
                x = tr.T;
                y = tr.X(:, idx);
                if tr.Map
                    xlab = "n";
                else
                    xlab = "t";
                end
                ylab = tr.variableName(idx);
            else
                x = tr.X(:, idx(1));
                y = tr.X(:, idx(2));
                xlab = tr.variableName(idx(1));
                ylab = tr.variableName(idx(2));
            end
            wasHeld = ishold(ax);
            hold(ax, "on");
            [color, after] = phasecont.internal.nextColor(ax);
            style = "-";
            if tr.Map
                style = ".";
            end
            line = plot(ax, x, y, style, Color = color, Tag = "pc-trajectory");
            rows = (1:numel(x)).';
            if tr.Map
                % The dots of a map are drawn exact (SPEC 8af-3).
                line.UserData = struct("PhaseContRows", rows);
            else
                phasecont.internal.drawThin(line, x, y, rows);
            end
            mark = plot(ax, x(1), y(1), "o", Color = color, ...
                MarkerFaceColor = color, MarkerSize = 5, Tag = "pc-start");
            ax.ColorOrderIndex = after;
            if ~wasHeld
                hold(ax, "off");
            end
            xlabel(ax, xlab);
            ylabel(ax, ylab);
            h = [line; mark];
        end

        function h = drawThree(tr, ax, idx)
            % Draw this trajectory as a 3-D line (plot3) with a marker at
            % the start. The line is drawn exact: a 3-D view has no
            % thinning (SPEC 8af-3). The dots of a map stay dots.
            x = tr.X(:, idx(1));
            y = tr.X(:, idx(2));
            z = tr.X(:, idx(3));
            wasHeld = ishold(ax);
            hold(ax, "on");
            [color, after] = phasecont.internal.nextColor(ax);
            style = "-";
            if tr.Map
                style = ".";
            end
            line = plot3(ax, x, y, z, style, Color = color, Tag = "pc-trajectory");
            line.UserData = struct("PhaseContRows", (1:numel(x)).');
            mark = plot3(ax, x(1), y(1), z(1), "o", Color = color, ...
                MarkerFaceColor = color, MarkerSize = 5, Tag = "pc-start");
            ax.ColorOrderIndex = after;
            if isequal(ax.View, [0 90])
                view(ax, 3);
            end
            if ~wasHeld
                hold(ax, "off");
            end
            xlabel(ax, tr.variableName(idx(1)));
            ylabel(ax, tr.variableName(idx(2)));
            zlabel(ax, tr.variableName(idx(3)));
            h = [line; mark];
        end

        function idx = variableIndex(tr, var)
            % One, two or three indices into the variables, from names or
            % numbers. Three must differ from each other.
            names = tr.variableNames();
            n = numel(names);
            if isnumeric(var)
                idx = double(var(:)).';
                ok = isreal(idx) && all(idx >= 1 & idx <= n & idx == round(idx));
            else
                v = string(var);
                idx = zeros(1, numel(v));
                ok = true;
                for k = 1:numel(v)
                    hit = find(names == v(k), 1);
                    if isempty(hit)
                        ok = false;
                    else
                        idx(k) = hit;
                    end
                end
            end
            if ok && numel(idx) == 3
                ok = numel(unique(idx)) == 3;
            end
            if ~ok || ~any(numel(idx) == [1 2 3])
                error("phasecont:model:unknownVariable", ...
                    "Var must be one, two or three of: %s (three different ones).", ...
                    strjoin(names, ", "));
            end
        end

        function names = variableNames(tr)
            % The variable names, or x1, x2, ... when the Model is gone.
            if isempty(tr.Model) || ~isvalid(tr.Model)
                names = "x" + (1:size(tr.X, 2));
            else
                names = tr.Model.Variables(:).';
            end
        end

        function name = variableName(tr, vi)
            names = tr.variableNames();
            name = names(vi);
        end
    end
end
