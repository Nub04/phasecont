classdef FitPanel < handle
    % The Fit panel of phasecont.app.Studio.
    %
    % Studio builds one FitPanel for the plane that is live in its window.
    % Fit calls phasecont.fit(model, X0, P, T, Y, Fit = ..., Observe = ...,
    % ...) with the settings of the panel and shows the fitted values in a
    % table, the cost and the stop reason in the status line, and the fitted
    % trajectory in the plane. The panel holds no numerics. It opens with the
    % Initial values in X0 and with the options of the example in help
    % phasecont.fit in Options, where they can be changed; phasecont.fit
    % itself still asks for every one, and its error names the one that is
    % missing. A map is refused by phasecont.fit (phasecont:fit:mapModel), a
    % delay model by the panel.
    %
    % Fields
    %   Data      a variable of the base workspace, or the path of a file.
    %             The data is a matrix whose first column is the times T and
    %             whose other columns are the observed values, one column per
    %             name in Observe, in that order. A table works like a matrix.
    %             A file is read with readmatrix (.csv, .txt, .dat, .xlsx),
    %             or is a .mat file with one variable of real, full numbers.
    %             Its other variables are not loaded. Save the numbers of a
    %             table with table2array.
    %             A .mat file can run code when MATLAB loads it, so take a
    %             .mat file only from someone you trust, or use a .csv file
    %   Fit       the parameters to fit, names separated by commas or spaces
    %   Observe   the variables the data belongs to
    %   X0        the start state, numbers. It holds the Initial values of the
    %             plane until one is typed; "Use slice" copies the slice of the
    %             plane into the field
    %   Starts    optional, one column per start and one row per name in Fit,
    %             rows separated by semicolons: 1 2 3; 0.5 1 1.5
    %   Options   Name = value pairs of the other options of phasecont.fit:
    %             T0, Dt (or Rtol and Atol), FdStep, FdScale, Tau, GradTol,
    %             StepTol, MaxIter, MaxSteps
    %
    % The parameters of the plane are P: the start values of the fit and the
    % fixed values of the parameters that are not fitted. phasecont.fit blocks
    % and reports no progress (each iteration is a call of phasecont.ensemble
    % inside it), so the window is busy until it returns and there is no
    % Cancel; Ctrl+C in the MATLAB window stops it.
    %
    % The fitted trajectory is phasecont.ensemble on the CPU in double
    % precision from X0 with the fitted parameters, the options of the fit
    % and the output times T. Its line (tag pc-fit-path) is computed at many
    % more times between T0 and the last data time, and a mark (tag
    % pc-fit-curve) shows the state at each data time. When both variables of
    % the plane axes are observed, the data points are drawn too (tag
    % pc-fit-data).
    %
    % Use estimates sets the parameters of the plane to the fitted values;
    % the table and the curve stay.
    %
    % The overlay and the estimates belong to the parameters and the model of
    % the fit. A change of the axes of the plane redraws the overlay in them;
    % a change of a parameter, Clear on the plane and a new model remove the
    % result, the overlay and the table, and the status line says so
    % (planeChanged). Clear overlay on the panel does the same without a
    % change of the plane.
    %
    % Methods (what a click does)
    %   setData, setFit, setObserve, setX0, useSlice, setStarts, setOptions,
    %   run, clearOverlay
    %
    % Properties (read only)
    %   Result (a phasecont.FitResult or empty), Overlay (n-by-(S+1) states of
    %   the fitted trajectory at T0 and T), Busy

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    % The window is of its session: it is not saved with the object.
    properties (SetAccess = private, Transient)
        Studio
    end

    properties (SetAccess = private)
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        Busy (1,1) logical = false
        Result = []
        % The states of the fitted trajectory at T0 and the data times, n-by-(S+1).
        Overlay (:,:) double = zeros(0, 0)
        % The data of the last fit, [T Y].
        Data (:,:) double = zeros(0, 0)
    end

    properties (Access = private, Transient)
        Ui (1,1) struct = struct()
        % The bits X0Bit (X0 holds the Initial values of the plane, as filled
        % in) and ApplyingBit (useEstimates sets the parameters now, so the
        % result stays).
        Flags (1,1) uint8 = 1
        % The states along the fitted trajectory, n-by-k, for the line.
        Path (:,:) double = zeros(0, 0)
        % The times of the columns of Path, for the Time tab.
        PathT (1,:) double = zeros(1, 0)
    end

    properties (Constant, Access = private)
        X0Bit = uint8(1)
        ApplyingBit = uint8(2)
    end

    properties (Constant, Hidden)
        % The options of the example in help phasecont.fit.
        UsualOptions = "T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, " ...
            + "GradTol = 1e-8, StepTol = 1e-8, MaxIter = 200"
        % The output times of the line of the fitted trajectory.
        PathPoints = 1001
    end

    methods
        function obj = FitPanel(studio)
            arguments
                studio (1,1) phasecont.app.Studio
            end
            obj.Mark = phasecont.internal.sessionMark();
            obj.Studio = studio;
            obj.Model = studio.Model;
            host = studio.panelHost("Fit");
            obj.build(host);
            % The usual values, in their boxes where the user sees them. The
            % function fit itself still asks for every one.
            if ~obj.Model.IsMap && ~obj.Model.IsDelay
                obj.Ui.Options.Value = char(obj.UsualOptions);
            end
            obj.refreshX0();
        end

        function setData(obj, text)
            % setData(obj, TEXT) sets Data, a workspace variable or a file.
            obj.Ui.Data.Value = char(text);
        end

        function setFit(obj, text)
            % setFit(obj, NAMES) sets Fit, the parameters to fit.
            obj.Ui.Fit.Value = char(strjoin(string(text), ", "));
        end

        function setObserve(obj, text)
            % setObserve(obj, NAMES) sets Observe, the variables of the data.
            obj.Ui.Observe.Value = char(strjoin(string(text), ", "));
        end

        function setX0(obj, x)
            % setX0(obj, X) sets X0, the start state, to the numbers X.
            text = "";
            if ~isempty(x)
                text = strjoin(compose("%.17g", x(:).'), " ");
            end
            obj.Ui.X0.Value = char(text);
            obj.typedX0();
        end

        function useSlice(obj)
            % useSlice(obj) copies the start values of the plane (one value
            % per variable) into the X0 field.
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                error("phasecont:app:noPlane", "There is no phase plane.");
            end
            obj.setX0(plane.startValues());
        end

        function setStarts(obj, text)
            % setStarts(obj, TEXT) sets Starts, one column per start.
            obj.Ui.Starts.Value = char(text);
        end

        function setOptions(obj, text)
            % setOptions(obj, TEXT) sets Options, further options of phasecont.fit.
            obj.Ui.Options.Value = char(text);
        end

        function r = run(obj)
            % R = run(obj) fits with the settings of the panel and returns the
            % phasecont.FitResult. The window is busy until it returns.
            if obj.Busy
                error("phasecont:app:busy", "A fit is going.");
            end
            obj.Studio.requireIdle();
            [m, x0, p, t, Y, args, note, fitArgs] = obj.call();
            obj.Busy = true;
            obj.Studio.claimBusy("fit");
            release = onCleanup(@() obj.release());
            obj.Ui.Run.Enable = "off";
            obj.setStatus("Fitting ... phasecont.fit blocks the window and reports no progress.");
            drawnow;
            try
                r = phasecont.fit(m, x0, p, t, Y, fitArgs{:});
                obj.Result = r;
                obj.Data = [t(:) Y];
                obj.makeOverlay(m, x0, t, r, args);
            catch err
                % The estimates of an earlier fit do not answer this one.
                if isvalid(obj)
                    obj.dropResult();
                end
                rethrow(err);
            end
            clear release
            obj.fillTable();
            obj.draw();
            said = sprintf("Fit: cost %.6g after %d iterations, stop %s%s.", ...
                r.Cost, r.Iterations, r.Stop, convergedText(r));
            if r.Iterations == 1
                said = replace(said, "after 1 iterations", "after 1 iteration");
            end
            obj.setStatus(said ...
                + obj.apartText() + obj.shortText() + obj.lineText() + obj.outsideText() + obj.timeText() + note);
        end

        function clearOverlay(obj)
            % clearOverlay(obj) removes the fitted curve, the result and the table.
            obj.Result = [];
            obj.Overlay = zeros(0, 0);
            obj.Path = zeros(0, 0);
            obj.draw();
            obj.fillTable();
            obj.setStatus("Cleared the fit overlay.");
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            st = obj.Studio;
            obj.Studio = [];
            obj.Busy = false;
            if ~isempty(st) && isvalid(st)
                st.releaseBusy("fit");
                obj.removeMarks(st);
                if ~isempty(st.Plane) && isvalid(st.Plane)
                    st.Plane.setFitSeries([]);
                end
                st.panelGone("Fit");
            end
        end

        function refreshTheme(obj)
            % refreshTheme(obj) draws the overlay again in the colors of the window.
            obj.draw();
        end

        function note = planeChanged(obj, kind)
            % NOTE = planeChanged(obj, KIND) is what the plane tells the
            % panel when it changes (see EnsemblePanel.planeChanged). "view"
            % and "slice" redraw the overlay in the new axes, "params" and
            % "clear" remove the result, the overlay and the table. NOTE is
            % a sentence for the status line, or "" when nothing changed.
            note = "";
            obj.refreshX0();
            if bitand(obj.Flags, obj.ApplyingBit) && kind == "params"
                % The parameters take the estimates: the result is still true.
                return
            end
            if isempty(obj.Result)
                return
            end
            switch kind
                case "view"
                    obj.draw();
                    note = "The fit overlay follows the new axes.";
                case "slice"
                    obj.draw();
                case "params"
                    obj.dropResult();
                    note = "Removed the fit overlay and the estimates: they were computed with the old values.";
                case "clear"
                    obj.dropResult();
                    note = "Removed the fit overlay and the estimates with the cleared items.";
                case "coordinates"
                    % The estimates do not depend on the plane; only the
                    % overlay was drawn in the old plane coordinates.
                    obj.draw();
                    note = "The fit overlay follows the new plane coordinates.";
            end
        end
    end

    methods (Hidden)
        function s = boxState(obj)
            % What the boxes hold and whether X0 is still filled in, for the
            % panel of the same model after an edit (Studio.openEdited).
            s = struct("Flags", bitand(obj.Flags, obj.X0Bit));
            for name = ["Data" "Fit" "Observe" "X0" "Starts" "Options"]
                s.(name) = obj.Ui.(name).Value;
            end
        end

        function takeBoxState(obj, s)
            % Put what boxState read into the boxes. A result is not kept.
            for name = ["Data" "Fit" "Observe" "X0" "Starts" "Options"]
                obj.Ui.(name).Value = s.(name);
            end
            obj.Flags = bitor(bitand(obj.Flags, bitcmp(obj.X0Bit)), s.Flags);
            obj.refreshX0();
        end

        function useEstimates(obj)
            % useEstimates(obj) sets the parameters of the plane to the
            % estimates. The table and the fitted curve stay.
            r = obj.Result;
            if isempty(r)
                return
            end
            plane = obj.Studio.Plane;
            obj.Flags = bitor(obj.Flags, obj.ApplyingBit);
            done = onCleanup(@() obj.applied());
            plane.editParameters(reshape(r.Fit, 1, []), r.Estimate);
            clear done
            obj.draw();
            obj.setStatus(obj.Studio.Status + " The estimates are now the parameters; the table and the curve stay.");
        end
    end

    methods (Static, Hidden)
        function Q = parseStarts(text)
            % The matrix of a Starts field: numbers separated by spaces or
            % commas, rows by semicolons. An empty field is [].
            text = strtrim(string(text));
            if text == ""
                Q = [];
                return
            end
            text = erase(erase(text, "["), "]");
            rows = strtrim(split(text, ";"));
            rows = rows(rows ~= "");
            Q = [];
            for k = 1:numel(rows)
                v = str2double(split(strtrim(regexprep(rows(k), "[,\s]+", " ")), " "));
                if ~all(isfinite(v))
                    error("phasecont:app:badOption", "Starts holds a value that is not a finite number.");
                end
                if k > 1 && numel(v) ~= size(Q, 2)
                    error("phasecont:app:badOption", "The rows of Starts have different lengths.");
                end
                Q(k, :) = v(:).'; %#ok<AGROW>
            end
        end

        function [t, Y, note] = readData(text)
            % The times and the values of a Data field (see the class help).
            % NOTE names the variable read from a .mat file and says when
            % the file holds others, else it is "".
            note = "";
            text = strtrim(string(text));
            if text == ""
                error("phasecont:app:badOption", "Data is required: a workspace variable or a file.");
            end
            if isvarname(text) && evalin("base", "exist('" + text + "', 'var')") == 1
                D = evalin("base", char(text));
            elseif isfile(text)
                [~, ~, ext] = fileparts(text);
                if lower(ext) == ".mat"
                    [S, why, others] = phasecont.app.FitPanel.loadData(text);
                    names = fieldnames(S);
                    if isempty(names) && why ~= ""
                        phasecont.internal.displayError("phasecont:app:badOption", "%s", why);
                    elseif numel(names) ~= 1
                        error("phasecont:app:badOption", ...
                            "A .mat data file must hold exactly one numeric variable.");
                    end
                    D = S.(names{1});
                    [~, file, ext] = fileparts(text);
                    note = " Read the variable " + names{1} + " of " + file + ext + ".";
                    if others > 0
                        note = note + " Its other variables were left out.";
                    end
                else
                    D = readmatrix(text);
                    % A file with decimal commas is refused only when it was not read
                    % as such: a reading that is right today stays.
                    if ~any(lower(ext) == [".xlsx" ".xls" ".xlsm" ".xlsb" ".ods"]) ...
                            && decimalCommas(fileread(text)) ...
                            && ~isequaln(D, readmatrix(text, Delimiter = ";", DecimalSeparator = ","))
                        error("phasecont:app:badOption", ...
                            "The data file writes numbers with a decimal comma. Write them with a decimal point, as 0.5.");
                    end
                end
            else
                error("phasecont:app:badOption", ...
                    "Data ""%s"" is neither a variable of the base workspace nor a file.", text);
            end
            if istable(D)
                D = table2array(D);
            end
            if ~(isnumeric(D) && isreal(D) && ismatrix(D) && size(D, 2) >= 2)
                error("phasecont:app:badOption", ...
                    "The data must be a real matrix with the times in column 1 and one column per observed variable.");
            end
            D = double(D);
            bad = ~isfinite(D);
            if any(bad, "all")
                row = find(any(bad, 2), 1);
                column = find(bad(row, :), 1);
                id = "phasecont:fit:badData";
                if column == 1
                    id = "phasecont:fit:badTime";
                end
                error(id, "The data have no finite number in data row %d, column %d. " ...
                    + "Fill that value in or remove the row.", row, column);
            end
            t = D(:, 1);
            Y = D(:, 2:end);
        end

        function [S, why, others] = loadData(file)
            % MATLAB runs code of a .mat file when it loads some kinds of
            % variables, so of a file only its plain real numbers are
            % loaded (phasecont.internal.matNumbers). WHY says what to do
            % about a table, an object or a figure of the file, and is ""
            % when there is none.
            [S, other] = phasecont.internal.matNumbers(file);
            others = numel(other);
            why = "";
            for kind = ["table" "sparse" "complex" "object"]
                for k = 1:numel(other)
                    n = other(k).Name;
                    class = other(k).Class;
                    if class == "string"   % text, which is no data
                        continue
                    elseif kind == "table" && class == "table"
                        why = n + " is a table. Save its numbers: " + n ...
                            + " = table2array(" + n + "); save data.mat " + n;
                    elseif other(k).Kind ~= kind
                        continue
                    elseif kind == "sparse"
                        why = n + " is a sparse matrix. Save its full numbers: " + n ...
                            + " = full(" + n + "); save data.mat " + n;
                    elseif kind == "complex"
                        why = "The data must be a real matrix with the times in column 1 " ...
                            + "and one column per observed variable.";
                    elseif class == "matlab.ui.Figure"
                        why = n + " is a figure. Save the numbers that it shows as a matrix " ...
                            + "with the times in column 1 and one column per observed variable.";
                    else
                        why = n + " is an object of the class " + class + ". Save its numbers " ...
                            + "as a matrix with the times in column 1 and one column per observed variable.";
                    end
                    return
                end
            end
        end
    end

    methods (Access = private)
        function [m, x0, p, t, Y, args, note, fitArgs] = call(obj)
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                error("phasecont:app:noPlane", "There is no phase plane.");
            end
            m = obj.Model;
            if m.IsDelay
                error("phasecont:app:badOption", ...
                    "The Fit tab does not run delay models: press Start in the Run tab.");
            end
            obj.refreshX0();
            obj.requireInputs();
            [t, Y, note] = phasecont.app.FitPanel.readData(obj.Ui.Data.Value);
            fitNames = names(obj.Ui.Fit.Value);
            obsNames = names(obj.Ui.Observe.Value);
            if size(Y, 2) ~= numel(obsNames)
                have = size(Y, 2) + " columns";
                if size(Y, 2) == 1
                    have = "1 column";
                end
                named = numel(obsNames) + " variables";
                if isscalar(obsNames)
                    named = "1 variable";
                end
                error("phasecont:fit:badData", "The data have %s after the time " ...
                    + "column, but Observe names %s. Give one column per name, in the order of Observe.%s", ...
                    have, named, note);
            end
            x0Text = strtrim(string(obj.Ui.X0.Value));
            try
                x0 = phasecont.app.RunPanel.parseState(x0Text);
            catch
                error("phasecont:app:badOption", ...
                    "X0 must be numbers, like [0.1 0.2], not ""%s"". Press Use slice to copy the slice of the plane.", ...
                    x0Text);
            end
            p = plane.Params(:);
            args = {"Fit", fitNames, "Observe", obsNames};
            Q = phasecont.app.FitPanel.parseStarts(obj.Ui.Starts.Value);
            if ~isempty(Q)
                args = [args, {"Starts", Q}];
            end
            try
                more = phasecont.app.RunPanel.parseMore(string(obj.Ui.Options.Value));
            catch err
                text = regexprep(string(err.message), "^More", "Options");
                if ~isempty(regexp(obj.Ui.Options.Value, "=\s*-?\d+,\d", "once"))
                    text = text + " Write a number with a decimal point, as 1.5.";
                end
                error(err.identifier, "%s", text);
            end
            args = phasecont.app.RunPanel.mergePairs(args, ...
                phasecont.internal.toleranceMore(more, true));
            % fit names the tolerances in a warning as the box spells them.
            fitArgs = args;
            typed = string(more(1:2:end));
            for pair = ["Rtol" "RelTol"; "Atol" "AbsTol"].'
                long = arrayfun(@(g) startsWith(pair(2), g, IgnoreCase = true) ...
                    && ~startsWith(pair(1), g, IgnoreCase = true), typed);
                for k = 1:2:numel(fitArgs)
                    if any(long) && string(fitArgs{k}) == pair(1)
                        fitArgs{k} = char(pair(2));
                    end
                end
            end

            function n = names(text)
                n = strtrim(split(strtrim(string(text)), [",", " "]));
                n = n(n ~= "");
                n = reshape(n, 1, []);
            end
        end

        function requireInputs(obj)
            % One error for every input that is still empty, so that nobody
            % presses Fit once per input. The id and the first sentence are
            % those of the first one, in the order of the checks of
            % phasecont.fit. The options of a map are left to
            % phasecont.fit, which refuses a map whatever they are.
            u = obj.Ui;
            names = strings(1, 0);
            ids = strings(1, 0);
            says = strings(1, 0);
            if strtrim(string(u.Data.Value)) == ""
                need("Data", "phasecont:app:badOption", ...
                    "Data is required: a workspace variable or a file.");
            end
            if isempty(regexp(u.Fit.Value, "[^,\s]", "once"))
                need("Fit", "phasecont:fit:missingFit", "Fit is required. It has no default.");
            end
            if isempty(regexp(u.Observe.Value, "[^,\s]", "once"))
                need("Observe", "phasecont:fit:missingObserve", ...
                    "Observe is required. It has no default.");
            end
            if strtrim(string(u.X0.Value)) == ""
                need("X0 (or press Use slice)", "phasecont:app:badOption", ...
                    "X0 is empty: type the start state in X0, or press Use slice.");
            end
            given = strings(1, 0);
            readable = ~obj.Model.IsMap;
            try
                args = phasecont.internal.toleranceMore( ...
                    phasecont.app.RunPanel.parseMore(string(u.Options.Value)));
                given = string(args(1:2:end));
            catch
                % Options cannot be read: the check of that box says why.
                readable = false;
            end
            if readable
                % A name of the box counts as phasecont.fit takes it: any
                % case, also shortened.
                has = @(name) any(arrayfun(@(g) startsWith(name, g, IgnoreCase = true), given));
                required = ["T0" "FdStep" "FdScale" "Tau" "GradTol" "StepTol" "MaxIter"];
                kinds = ["missingTime" "missingFdStep" "missingFdScale" "missingTau" ...
                    "missingGradTol" "missingStepTol" "missingMaxIter"];
                for k = 1:numel(required)
                    if ~has(required(k))
                        need(required(k), "phasecont:fit:" + kinds(k), ...
                            required(k) + " is required. It has no default.");
                    end
                end
                if ~has("Dt") && ~has("Rtol") && ~has("Atol")
                    need("Rtol and Atol (or Dt)", "phasecont:ensemble:missingMethod", ...
                        "Give Rtol and Atol, or Dt. The step control has no default.");
                elseif ~has("Dt") && ~(has("Rtol") && has("Atol"))
                    half = ["Rtol" "Atol"];
                    need(half(1 + has("Rtol")), "phasecont:ensemble:missingTolerance", ...
                        "Rtol and Atol are both required. They have no default.");
                end
            end
            if ~isempty(ids)
                text = says(1);
                if numel(names) > 1
                    text = text + " Also missing: " + strjoin(names(2:end), ", ") + ".";
                end
                error(ids(1), "%s", text);
            end

            function need(name, id, sentence)
                names(end+1) = name;
                ids(end+1) = id;
                says(end+1) = sentence;
            end
        end

        function makeOverlay(obj, m, x0, t, r, args)
            % The fitted trajectory at T0 and the data times: the call of
            % phasecont.fit's iterations, once, at the fitted parameters.
            names = string(args(1:2:end));
            vals = args(2:2:end);
            t0 = vals{names == "T0"};
            opts = {};
            for n = ["Dt" "Rtol" "Atol" "MaxSteps"]
                k = find(names == n, 1);
                if ~isempty(k)
                    opts = [opts, {char(n), vals{k}}]; %#ok<AGROW>
                end
            end
            e = phasecont.ensemble(m, x0(:), r.P, [t0; t(:)].', "Precision", "double", ...
                "Backend", "cpu", opts{:});
            obj.Overlay = [e.X0, reshape(e.States, numel(m.Variables), [])];
            % The data states stand in for the line until it is computed.
            obj.Path = obj.Overlay;
            obj.PathT = [t0; t(:)].';
            % The line between those states, at many more times. MaxSteps
            % counts the extra ones too.
            span = [t0; t(:)];
            T = unique([linspace(t0, span(end), obj.PathPoints).'; span]).';
            k = find(names == "MaxSteps", 1);
            if ~isempty(k)
                opts = [opts, {"MaxSteps", min(vals{k} + numel(T), double(intmax("uint32")))}];
            end
            was = warning("off", "phasecont:ensemble:memberStopped");
            restore = onCleanup(@() warning(was));
            % Nor of the step limit, which the extra times can pass.
            steps = warning("off", "phasecont:ensemble:stepLimit");
            restoreSteps = onCleanup(@() warning(steps));
            d = phasecont.ensemble(m, x0(:), r.P, T, "Precision", "double", ...
                "Backend", "cpu", opts{:});
            obj.Path = [d.X0, reshape(d.States, numel(m.Variables), [])];
            obj.PathT = T;
            clear restore restoreSteps
        end

        function dropResult(obj)
            obj.Result = [];
            obj.Overlay = zeros(0, 0);
            obj.Path = zeros(0, 0);
            obj.Data = zeros(0, 0);
            obj.draw();
            obj.fillTable();
        end

        function release(obj)
            if ~isvalid(obj)
                % The window was closed during the fit.
                return
            end
            obj.Busy = false;
            if ~isempty(obj.Studio) && isvalid(obj.Studio)
                obj.Studio.releaseBusy("fit");
                obj.Ui.Run.Enable = "on";
            end
        end

        function refreshX0(obj)
            % The X0 box follows the Initial values of the plane while the
            % user typed none. It stays empty while one of them is missing.
            plane = obj.Studio.Plane;
            if ~bitand(obj.Flags, obj.X0Bit) || isempty(plane) || ~isvalid(plane)
                return
            end
            x = plane.Slice(:).';
            text = "";
            if ~isempty(x) && all(isfinite(x))
                text = strjoin(arrayfun(@phasecont.internal.exactText, x), " ");
            end
            obj.Ui.X0.Value = char(text);
        end

        function typedX0(obj)
            obj.Flags = bitand(obj.Flags, bitcmp(obj.X0Bit));
        end

        function applied(obj)
            obj.Flags = bitand(obj.Flags, bitcmp(obj.ApplyingBit));
        end

        function text = apartText(obj)
            % The warnings of phasecont.fit that the data do not fix a
            % parameter, or only a combination of some.
            fixed = obj.Result.Warnings(startsWith(obj.Result.Warnings, "The data "));
            text = "";
            if ~isempty(fixed)
                text = " " + strjoin(replace(fixed, "fit again.", "press Fit again."), " ");
            end
        end

        function text = shortText(obj)
            % The warnings of phasecont.fit that a parameter did not move, or
            % that the estimates may be far from the best ones.
            late = obj.Result.Warnings(startsWith(obj.Result.Warnings, ...
                ["The fit stopped" "The estimates may be far"]));
            text = "";
            if ~isempty(late)
                text = " " + strjoin(replace(late, "start from these estimates and fit again", ...
                    "press Use estimates and then Fit"), " ");
            end
        end

        function text = outsideText(obj)
            % A sentence when data or the fitted curve lie outside the
            % window of the plane, where they cannot be seen.
            text = "";
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane) || isempty(plane.Axes) || ~isgraphics(plane.Axes)
                return
            end
            w = plane.Window;
            for h = findobj(plane.Axes, "-regexp", "Tag", "^pc-fit-").'
                out = any(h.XData < w(1) | h.XData > w(2));
                if numel(obj.Model.Variables) > 1
                    out = out || any(h.YData < w(3) | h.YData > w(4));
                end
                if plane.ZIndex > 0
                    z = plane.ZWindow;
                    out = out || any(h.ZData < z(1) | h.ZData > z(2));
                end
                if out
                    text = " Some of the data or the fitted curve is outside the window: " ...
                        + "press Fit above the plane.";
                    return
                end
            end
        end

        function text = lineText(obj)
            % Where the fit is drawn. The marks of a one-variable model are on
            % the phase line: that tab is shown, and the sentence says so.
            text = "";
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            if numel(obj.Model.Variables) == 1
                phasecont.internal.showPlaneTab(plane);
                text = " The fitted values are on the phase line.";
            end
            if obj.Studio.LayoutMode == "narrow"
                % The plane is behind the other tab of the window.
                text = text + " See the plane in the Workspace tab.";
            end
        end

        function text = timeText(obj)
            % A sentence when the plane cannot show the data against t.
            text = "";
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane) || isempty(plane.Axes) || ~isgraphics(plane.Axes)
                return
            end
            if numel(obj.Model.Variables) == 1 || isempty(findobj(plane.Axes, "Tag", "pc-fit-data"))
                text = " See the Time tab for the data against t.";
            end
        end

        function fillTable(obj)
            obj.Ui.Apply.Enable = matlab.lang.OnOffSwitchState(~isempty(obj.Result));
            r = obj.Result;
            if isempty(r)
                obj.Ui.Table.Data = cell(0, 2);
                return
            end
            rows = cell(numel(r.Fit), 2);
            for k = 1:numel(r.Fit)
                rows(k, :) = {char(r.Fit(k)), r.Estimate(k)};
            end
            obj.Ui.Table.Data = rows;
        end

        function draw(obj)
            plane = obj.Studio.Plane;
            if isempty(plane) || ~isvalid(plane)
                return
            end
            ax = plane.Axes;
            if isempty(ax) || ~isgraphics(ax)
                return
            end
            obj.removeMarks(obj.Studio);
            if isempty(obj.Result)
                plane.setFitSeries([]);
                return
            end
            idx = [plane.XIndex plane.YIndex];
            if plane.ZIndex > 0
                idx = [idx plane.ZIndex];
            end
            % The fitted states are in model coordinates; the axes are Cartesian.
            % The line through many times, and a point at each data time.
            color = [0.85 0.33 0.10];
            c = num2cell(plane.toDisplay(obj.Path(idx, :).').', 2);
            line(ax, c{:}, Color = color, LineWidth = 2, Tag = "pc-fit-path", ...
                PickableParts = "none", HitTest = "off");
            c = num2cell(plane.toDisplay(obj.Overlay(idx, :).').', 2);
            line(ax, c{:}, Color = color, LineStyle = "none", Marker = ".", ...
                MarkerSize = 12, Tag = "pc-fit-curve", PickableParts = "none", HitTest = "off");
            obs = obj.Result.Observe;
            vars = obj.Model.Variables;
            ix = find(vars(plane.XIndex) == obs, 1);
            iy = find(vars(plane.YIndex) == obs, 1);
            if ~isempty(ix) && ~isempty(iy) && plane.ZIndex == 0
                Y = obj.Data(:, 2:end);
                P = plane.toDisplay([Y(:, ix) Y(:, iy)]);
                line(ax, P(:, 1), P(:, 2), Marker = "o", MarkerSize = 5, LineStyle = "none", ...
                    Color = [0.30 0.30 0.30], Tag = "pc-fit-data", ...
                    PickableParts = "none", HitTest = "off");
            end
            % The same against t, in the Time tab of the plane.
            plane.setFitSeries(struct("Observe", obs, "T", obj.PathT, "X", obj.Path, ...
                "DataT", obj.Data(:, 1), "Y", obj.Data(:, 2:end)));
        end

        function removeMarks(~, st)
            if isempty(st) || ~isvalid(st) || isempty(st.Plane) || ~isvalid(st.Plane)
                return
            end
            ax = st.Plane.Axes;
            if ~isempty(ax) && isgraphics(ax)
                delete(findobj(ax, "-regexp", "Tag", "^pc-fit-"));
            end
        end

        function setStatus(obj, text)
            obj.Studio.setStatus(text);
        end

        function guard(obj, action)
            plane = obj.Studio.Plane;
            if ~isempty(plane) && isvalid(plane) && ~isvalid(plane.Model)
                obj.setStatus("The model of this window was deleted. Open a model to go on.");
                return
            end
            try
                action();
            catch err
                if isvalid(obj) && ~isempty(obj.Studio) && isvalid(obj.Studio)
                    obj.setStatus(string(err.message));
                end
            end
        end

        function build(obj, host)
            tab = host.Tab;
            delete(tab.Children);
            root = uigridlayout(tab, [2 1]);
            root.Padding = [4 2 4 2];
            root.RowSpacing = 3;
            root.RowHeight = {"fit", "1x"};
            g = uigridlayout(root, [6 4]);
            g.Padding = [0 0 0 0];
            g.RowSpacing = 1;
            g.ColumnSpacing = 3;
            g.RowHeight = repmat({20}, 1, 6);
            g.ColumnWidth = {48, "1x", 48, "1x"};
            ui = struct();
            ui.Data = wide(g, 1, "Data", "pc-fit-data-field", ...
                "A workspace variable or a file: times in column 1, one column per observed variable. " + ...
                "Of a .mat file only plain numbers are loaded. " + ...
                "A .mat file can run code when MATLAB loads it, so take one only from someone you trust, or use a .csv file");
            lbl(g, 2, 1, "Fit");
            ui.Fit = uieditfield(g, "text", Tag = "pc-fit-names", Placeholder = "a, b", ...
                Tooltip = "Parameters to fit");
            ui.Fit.Layout.Row = 2;
            ui.Fit.Layout.Column = 2;
            lbl(g, 2, 3, "Observe");
            ui.Observe = uieditfield(g, "text", Tag = "pc-fit-observe", Placeholder = "x, y", ...
                Tooltip = "Variables the data belongs to, in the order of its columns");
            ui.Observe.Layout.Row = 2;
            ui.Observe.Layout.Column = 4;
            lbl(g, 4, 1, "X0");
            ui.X0 = uieditfield(g, "text", Tag = "pc-fit-x0", Placeholder = "x y", ...
                Tooltip = "Start state of the model at T0");
            ui.X0.Layout.Row = 4;
            ui.X0.Layout.Column = [2 3];
            ui.X0.ValueChangedFcn = @(~, ~) obj.guard(@() obj.typedX0());
            ui.Slice = uibutton(g, Text = "Use slice", Tag = "pc-fit-slice", ...
                Tooltip = "Copy the slice of the plane into X0", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.useSlice()));
            ui.Slice.Layout.Row = 4;
            ui.Slice.Layout.Column = 4;
            ui.Starts = wide(g, 5, "Starts", "pc-fit-starts", ...
                "Optional start values: one row per fitted parameter, one column per start, rows separated by ;");
            ui.Options = wide(g, 6, "Options", "pc-fit-options", ...
                "Name = value pairs, all required. Opens with the example of help phasecont.fit");
            ui.Run = uibutton(g, Text = "Fit", Tag = "pc-fit-run", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.run()));
            ui.Run.Layout.Row = 3;
            ui.Run.Layout.Column = [1 2];
            ui.Clear = uibutton(g, Text = "Clear", Tag = "pc-fit-clear", ...
                Tooltip = "Remove the fit overlay from the plane", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.clearOverlay()));
            ui.Clear.Layout.Row = 3;
            ui.Clear.Layout.Column = 3;
            ui.Apply = uibutton(g, Text = "Use estimates", Tag = "pc-fit-apply", Enable = "off", ...
                Tooltip = "Set the parameters of the plane to the estimates", ...
                ButtonPushedFcn = @(~, ~) obj.guard(@() obj.useEstimates()));
            ui.Apply.Layout.Row = 3;
            ui.Apply.Layout.Column = 4;
            ui.Table = uitable(root, Data = cell(0, 2), ColumnName = {'Parameter', 'Estimate'}, ...
                ColumnWidth = {120, 'auto'}, RowName = {}, Tag = "pc-fit-table", ...
                ColumnEditable = false);
            ui.Table.Layout.Row = 2;
            obj.Ui = ui;

            function lbl(parent, row, col, text)
                l = uilabel(parent, Text = char(text), HorizontalAlignment = "right");
                l.Layout.Row = row;
                l.Layout.Column = col;
            end

            function e = wide(parent, row, text, tag, tip)
                lbl(parent, row, 1, text);
                e = uieditfield(parent, "text", Tag = tag, Tooltip = tip);
                e.Layout.Row = row;
                e.Layout.Column = [2 4];
            end
        end
    end
end

function s = convergedText(r)
if r.Converged
    s = ", converged";
else
    s = ", not converged";
end
end

function tf = decimalCommas(text)
% True for a file that separates its columns by ; and writes a number such
% as 0,5. A comma before exactly three digits can group thousands, unless a
% lone 0 stands before it.
tf = contains(text, ";") && ~isempty(regexp(text, ...
    "(^|;)[ \t]*[+-]?(0,\d+|\d+,(\d{1,2}|\d{4,}))([eE][+-]?\d+)?[ \t\r]*(;|$)", "once", "lineanchors"));
end
