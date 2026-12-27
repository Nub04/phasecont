classdef StudioScript
    % The text of "Copy as script" in phasecont.app.Studio.
    %
    %   txt = phasecont.app.StudioScript.text(studio)
    %
    % The script rebuilds the model from its source, restates the plane (the
    % parameter values, the axes and the window, as comments and a struct),
    % repeats each trajectory and equilibrium of the plane, and repeats the
    % run of every branch of the diagram with the arguments of the call that
    % made it. The branches and the trajectories are the same bit for bit:
    % numbers are printed with 17 significant digits, and the start
    % of a run that began at a special point of an earlier branch is written as
    % that point (branches{k}.Specials(i)), not as numbers.
    %
    % Equilibria are the exception: each is started at the stored solution, not at
    % the click, so it is equal to rounding (about 1e-16), not bit for bit.
    %
    % A branch that was cancelled has no call that reproduces it, since the
    % points depend on when the cancel came; the script writes its call as a
    % comment, with a note, and its entry stays empty. A call that starts at
    % such a branch, or at a loaded one, is left out the same way. A branch
    % loaded from a session file has no stored call; the script says so and
    % leaves its entry empty, unless the file is known: then it is read
    % with phasecont.Session.load. The script ends with the plots: the runs
    % and points of the plane in one figure, and one figure for the branches
    % of each free parameter (or pair).
    %
    % The runs take the Hmax, the tolerances and the step limit of the run in
    % the window. The equilibria that the window marks by itself are plotted as
    % numbers, the window limits are set on a 2D plot (not for a variable that
    % the window draws as an angle), and a map with one variable is drawn with
    % phasecont.cobweb. For a two-variable ODE in Euclidean coordinates the
    % nullclines and the arrows that the window shows are drawn from a plain
    % grid (the window refines its nullclines, so the script's curves can
    % differ). In other views they are not in the script, and it says so. The
    % section marks, the ensemble and the fit are not in it either.
    %
    % The script silences phasecont:simulate:stoppedEarly and
    % phasecont:simulate:ignoredOption around the trajectories, as the phase
    % plane does.
    %
    % value(x) is the MATLAB text of x for a double or integer array, a
    % logical, a char row, a string (array) or a scalar struct of those. Any
    % other type raises phasecont:app:scriptValue, and so does text with a
    % control character or a line separator.
    %
    % One entry of the text is one line, whatever name stands in a comment:
    % nothing that a session file holds can go on as code on the next line.

    properties (Constant, Access = private)
        % What MATLAB, an editor or a browser takes for the end of a line.
        LineEnds = char([10:13 133 8232 8233])
    end

    methods (Static)
        function txt = text(st)
            %TEXT The script behind Copy as script of a Studio window.
            %   TXT = phasecont.app.StudioScript.text(ST) returns the MATLAB
            %   code, one string with line breaks, that repeats the runs of
            %   the plane and the diagram of the window ST.
            arguments
                st (1,1) phasecont.app.Studio
            end
            plane = st.Plane;
            if isempty(plane) || ~isvalid(plane)
                error("phasecont:app:noPlane", ...
                    "There is no phase plane, so there is nothing to write as a script.");
            end
            m = st.Model;
            runner = st.Runner;
            val = @phasecont.app.StudioScript.value;
            L = strings(0, 1);
            L(end+1, 1) = "% PhaseCont Studio script: the model, the runs of the plane and the";
            L(end+1, 1) = "% branches of the diagram. branches{k} is the k-th branch of the diagram.";
            L(end+1, 1) = "";
            L = [L; phasecont.app.StudioScript.modelLines(m)];
            L(end+1, 1) = "";
            L = [L; phasecont.app.StudioScript.planeLines(plane, m)];
            branches = cell(1, 0);
            calls = cell(1, 0);
            runs = zeros(1, 0);
            if ~isempty(runner) && isvalid(runner)
                branches = runner.Branches;
                calls = runner.BranchCalls;
                runs = runner.BranchRuns;
            end
            L(end+1, 1) = "";
            L(end+1, 1) = sprintf("branches = cell(1, %d);", numel(branches));
            emitted = false(1, numel(branches));
            % The entries of branches that hold a branch after the script.
            filled = false(1, numel(branches));
            source = "";
            if ~isempty(runner) && isvalid(runner)
                source = runner.SourceFile;
            end
            read = false;
            done = zeros(1, 0);
            for k = 1:numel(branches)
                if isempty(calls{k})
                    L(end+1, 1) = sprintf("%% Branch %d was loaded from a session file and has no stored call.", k); %#ok<AGROW>
                    if source == ""
                        L(end+1, 1) = sprintf("%% Read it with phasecont.Session.load. branches{%d} stays empty here.", k); %#ok<AGROW>
                        continue
                    end
                    % Which branch of the file it is: one may have been deleted.
                    loaded = find(cellfun(@(b) b == branches{k}, runner.LoadedList), 1);
                    if isempty(loaded)
                        continue
                    end
                    if ~read
                        L(end+1, 1) = "% It is read from that file, which has to be there unchanged."; %#ok<AGROW>
                        L(end+1, 1) = "session = phasecont.Session.load(" + val(source) + ");"; %#ok<AGROW>
                        L(end+1, 1) = "fromFile = session.Items(cellfun(@(c) isa(c, ""phasecont.Branch""), session.Items));"; %#ok<AGROW>
                        read = true;
                    end
                    L(end+1, 1) = sprintf("branches{%d} = fromFile{%d};", k, loaded); %#ok<AGROW>
                    filled(k) = true;
                    continue
                end
                id = runs(k);
                if any(done == id)
                    continue
                end
                done(end+1) = id; %#ok<AGROW>
                mine = find(runs == id);
                cancelled = false;
                for j = mine
                    if branches{j}.Stop == "Cancelled"
                        L(end+1, 1) = sprintf("%% Branch %d was cancelled in Studio. Its points depend on when the cancel came,", j); %#ok<AGROW>
                        L(end+1, 1) = "% so the call below, if it ran, would go to its own end and give a longer branch."; %#ok<AGROW>
                        L(end+1, 1) = sprintf("%% It is written as a comment: remove the %% to run it. branches{%d} stays empty.", j); %#ok<AGROW>
                        cancelled = true;
                        break
                    end
                end
                call = calls{k};
                if isa(call{2}, "phasecont.Trajectory")
                    % A cycle run from a run of the plane: the script makes it
                    % again, by the same call of simulate.
                    tr = call{2};
                    pv = cell2struct(num2cell(tr.P(:)), cellstr(m.Parameters(:)), 1);
                    start = sprintf("lastRun%d", id);
                    again = start + " = phasecont.simulate(m, " + val(tr.X0(:).') + ", " ...
                        + val(tr.TSpan) + ", Params = " + val(pv) ...
                        + phasecont.app.StudioScript.runOptions(tr, m, plane) + ");";
                    if cancelled
                        again = "% " + again;
                    end
                    L(end+1, 1) = again; %#ok<AGROW>
                else
                    try
                        start = phasecont.app.StudioScript.startText(call{2}, branches, emitted, filled);
                    catch err
                        if err.identifier ~= "phasecont:app:scriptValue"
                            rethrow(err);
                        end
                        L(end+1, 1) = sprintf("%% Branch %d starts at a branch that has no call in this script, so its call is left out.", mine(1)); %#ok<AGROW>
                        continue
                    end
                end
                args = call(3:end);
                text = "phasecont.continuation(m, " + start;
                for a = 1:2:numel(args)
                    text = text + ", " + string(args{a}) + " = " + val(args{a+1});
                end
                text = text + ")";
                % Which branch of its run each one is: the button Diagram keeps
                % the second one alone, the branch that a run switched to.
                nth = 1:numel(mine);
                for i = 1:numel(mine)
                    if ~isnan(branches{mine(i)}.RunBranch)
                        nth(i) = branches{mine(i)}.RunBranch;
                    end
                end
                if isequal(nth, 1) && ~any(strcmpi(args(1:2:end), "Switch"))
                    code = string(sprintf("branches{%d} = %s;", mine, text));
                else
                    code = string(sprintf("run%d = %s;", id, text));
                    for i = 1:numel(mine)
                        code(end+1) = string(sprintf("branches{%d} = run%d(%d);", mine(i), id, nth(i))); %#ok<AGROW>
                    end
                end
                if cancelled
                    L = [L; "% " + code(:)]; %#ok<AGROW>
                    continue
                end
                L = [L; code(:)]; %#ok<AGROW>
                emitted(mine) = true;
                filled(mine) = true;
            end
            if ~isempty(st.Ensembler) && isvalid(st.Ensembler) && ~isempty(st.Ensembler.Result)
                L(end+1, 1) = "";
                L(end+1, 1) = "% The ensemble of the Ensemble tab is not in this script; phasecont.ensemble computes one.";
            end
            if ~isempty(st.Fitter) && isvalid(st.Fitter) && ~isempty(st.Fitter.Result)
                L(end+1, 1) = "";
                L(end+1, 1) = "% The fit of the Fit tab is not in this script; phasecont.fit computes one.";
            end
            L = [L; phasecont.app.StudioScript.plotLines(plane, m, branches, filled)];
            L = replace(L, string(num2cell(phasecont.app.StudioScript.LineEnds)), " ");
            txt = join(L, newline) + newline;
        end

        function s = value(x)
            % The MATLAB text of X, exact to the last bit.
            if isa(x, "double") || isa(x, "single") || (isnumeric(x) && isinteger(x)) ...
                    || islogical(x)
                if ~ismatrix(x)
                    phasecont.app.StudioScript.badValue(x, "an array with more than two dimensions");
                end
                s = string(mat2str(x, 17));
            elseif ischar(x)
                if ~(isrow(x) || isempty(x)) || any(phasecont.app.StudioScript.isOdd(x))
                    phasecont.app.StudioScript.badValue(x, "a char array that is not one line");
                end
                s = "'" + replace(string(x), "'", "''") + "'";
                if isempty(x) && ~isequal(size(x), [0 0])
                    s = "char.empty(" + size(x, 1) + ", " + size(x, 2) + ")";
                end
            elseif isstring(x)
                if ~(isscalar(x) || (isrow(x) && ~isempty(x))) || any(ismissing(x))
                    phasecont.app.StudioScript.badValue(x, "a string array that is not a row");
                end
                parts = strings(1, numel(x));
                for k = 1:numel(x)
                    if any(phasecont.app.StudioScript.isOdd(char(x(k))))
                        phasecont.app.StudioScript.badValue(x, "a string with control characters");
                    end
                    parts(k) = """" + replace(x(k), """", """""") + """";
                end
                if isscalar(x)
                    s = parts;
                else
                    s = "[" + join(parts, " ") + "]";
                end
            elseif isstruct(x) && isscalar(x)
                names = string(fieldnames(x))';
                if isempty(names)
                    s = "struct()";
                    return
                end
                parts = strings(1, 2 * numel(names));
                for k = 1:numel(names)
                    parts(2*k-1) = phasecont.app.StudioScript.value(names(k));
                    parts(2*k) = phasecont.app.StudioScript.value(x.(names(k)));
                end
                s = "struct(" + join(parts, ", ") + ")";
            else
                phasecont.app.StudioScript.badValue(x, "a value of class " + class(x));
            end
        end
    end

    methods (Static, Access = private)
        function tf = isOdd(chars)
            % The characters that value cannot print in a line of text.
            tf = chars < 32 | ismember(chars, phasecont.app.StudioScript.LineEnds);
        end

        function badValue(~, why)
            error("phasecont:app:scriptValue", ...
                "Copy as script cannot write %s as MATLAB text.", why);
        end

        function L = modelLines(m)
            val = @phasecont.app.StudioScript.value;
            % Only the line end of MATLAB splits the source: another control
            % character or line separator stays in its line, as a number.
            src = split(replace(string(m.Source), char([13 10]), newline), newline);
            L = strings(0, 1);
            L(end+1, 1) = "% The model, from its source text.";
            L(end+1, 1) = "src = [";
            for k = 1:numel(src)
                L(end+1, 1) = "    " + phasecont.app.StudioScript.sourceText(src(k)) + ";"; %#ok<AGROW>
            end
            L(end+1, 1) = "];";
            ev = string(m.Evaluator);
            if any(ev == ["jit" "fallback"])
                L(end+1, 1) = "m = phasecont.Model.fromSource(join(src, newline), Evaluator = " + val(ev) + ");";
            else
                L(end+1, 1) = "% The model used the """ + ev + """ evaluator; phasecont.config(""Codegen"") decides here.";
                L(end+1, 1) = "m = phasecont.Model.fromSource(join(src, newline));";
            end
            open = m.Variables(isnan(m.Init));
            if ~isempty(open)
                L(end+1, 1) = "% No initial value was given for " + join(open, ", ") ...
                    + ". The source has no init line for it, so m.Init is 0 there.";
            end
        end

        function L = planeLines(plane, m)
            val = @phasecont.app.StudioScript.value;
            L = strings(0, 1);
            names = m.Parameters(:);
            L(end+1, 1) = "% The plane: parameter values, axes and window.";
            if isempty(names)
                L(end+1, 1) = "params = struct();";
            else
                L(end+1, 1) = "params = " + val(cell2struct(num2cell(plane.Params(:)), cellstr(names), 1)) + ";";
            end
            vars = m.Variables;
            L(end+1, 1) = "% Axes: x = " + vars(plane.XIndex) + ", y = " + vars(plane.YIndex) ...
                + ". Window [xlo xhi ylo yhi] = " + val(plane.Window) + ".";
            line = "slice = " + val(plane.Slice(:).') + ";  % values of the variables that are not plotted";
            if any(isnan(plane.Slice))
                line = line + "; NaN: no initial value was given";
            end
            L(end+1, 1) = line;
            if plane.Coordinates ~= "euclidean"
                how = plane.Coordinates;
                if how == "spherical"
                    how = how + ", convention " + plane.Convention;
                end
                L(end+1, 1) = "% Coordinates: the model is written in " + how ...
                    + " coordinates; the plot of the plane is Cartesian and Window is in plot coordinates. The runs below use model coordinates.";
            end
            items = plane.Items;
            nTr = nnz(cellfun(@(c) isa(c, "phasecont.Trajectory"), items));
            nEq = nnz(cellfun(@(c) isa(c, "phasecont.Point"), items));
            L(end+1, 1) = sprintf("trajectories = cell(1, %d);", nTr);
            L(end+1, 1) = sprintf("equilibria = cell(1, %d);", nEq);
            if nTr > 0
                L(end+1, 1) = "ws = [warning(""off"", ""phasecont:simulate:stoppedEarly""), ...";
                L(end+1, 1) = "    warning(""off"", ""phasecont:simulate:ignoredOption"")];";
            end
            if nEq > 0
                L(end+1, 1) = "% Each equilibrium is started at the stored solution: it is equal to rounding";
                L(end+1, 1) = "% (about 1e-16) to the one in the window, not bit for bit.";
            end
            iTr = 0;
            iEq = 0;
            for k = 1:numel(items)
                it = items{k};
                pv = cell2struct(num2cell(it.P(:)), cellstr(names), 1);
                if isa(it, "phasecont.Trajectory")
                    iTr = iTr + 1;
                    ts = it.TSpan;
                    extra = phasecont.app.StudioScript.runOptions(it, m, plane);
                    L(end+1, 1) = sprintf("trajectories{%d} = phasecont.simulate(m, %s, %s, Params = %s%s);", ...
                        iTr, val(it.X0(:).'), val(ts), val(pv), extra); %#ok<AGROW>
                elseif isa(it, "phasecont.Point")
                    iEq = iEq + 1;
                    % A point of period K of a map is a fixed point of F^K.
                    extra = "";
                    if it.Iterate ~= 1
                        extra = ", Iterate = " + val(it.Iterate);
                    end
                    L(end+1, 1) = sprintf("equilibria{%d} = phasecont.equilibrium(m, %s, Params = %s%s);  %% started at the stored solution", ...
                        iEq, val(it.U(:).'), val(pv), extra); %#ok<AGROW>
                end
            end
            if nTr > 0
                L(end+1, 1) = "warning(ws);";
            end
        end

        function L = plotLines(plane, m, branches, filled)
            % The plots of what the script made: the plane, and the branches
            % by free parameter. FILLED marks the entries of branches that
            % have one.
            val = @phasecont.app.StudioScript.value;
            vars = reshape(m.Variables, 1, []);
            nTr = nnz(cellfun(@(c) isa(c, "phasecont.Trajectory"), plane.Items));
            nEq = nnz(cellfun(@(c) isa(c, "phasecont.Point"), plane.Items));
            L = strings(0, 1);
            auto = plane.AutoEquilibria;
            fromGrid = phasecont.app.StudioScript.gridLines(plane, m);
            if nTr + nEq + numel(auto) > 0 || ~isempty(fromGrid)
                shown = vars([plane.XIndex plane.YIndex]);
                if numel(vars) == 1
                    shown = vars;
                elseif plane.ZIndex > 0
                    shown(3) = vars(plane.ZIndex);
                end
                [~, idx] = ismember(shown, vars);
                cobweb = m.IsMap && numel(vars) == 1 && m.Autonomous;
                L(end+1, 1) = "";
                if nTr + nEq + numel(auto) > 0
                    L(end+1, 1) = "% The runs and points of the plane.";
                else
                    L(end+1, 1) = "% The plane.";
                end
                L(end+1, 1) = "figure;";
                L(end+1, 1) = "hold on";
                L = [L; fromGrid];
                if nTr > 0 && cobweb
                    L(end+1, 1) = "ws = [warning(""off"", ""phasecont:simulate:stoppedEarly""), ...";
                    L(end+1, 1) = "    warning(""off"", ""phasecont:simulate:ignoredOption"")];";
                    L(end+1, 1) = "for k = 1:numel(trajectories)";
                    L(end+1, 1) = "    t = trajectories{k};";
                    L(end+1, 1) = "    phasecont.cobweb(m, t.X0, t.TSpan(2) - t.TSpan(1), Params = t.P);";
                    L(end+1, 1) = "end";
                    L(end+1, 1) = "warning(ws);";
                elseif nTr > 0
                    extra = "";
                    if numel(shown) > 1
                        extra = ", Var = " + val(shown);
                    end
                    L(end+1, 1) = "for k = 1:numel(trajectories)";
                    L(end+1, 1) = "    plot(trajectories{k}" + extra + ");";
                    L(end+1, 1) = "end";
                end
                if nEq > 0
                    at = "equilibria{k}.U(" + idx + ")";
                    L(end+1, 1) = "for k = 1:numel(equilibria)";
                    if cobweb
                        L(end+1, 1) = "    plot(" + at(1) + ", " + at(1) + ", ""o"");";
                    elseif numel(shown) == 1
                        L(end+1, 1) = "    yline(" + at + ", "":"");";
                    elseif numel(shown) == 2
                        L(end+1, 1) = "    plot(" + at(1) + ", " + at(2) + ", ""o"");";
                    else
                        L(end+1, 1) = "    plot3(" + join(at, ", ") + ", ""o"");";
                    end
                    L(end+1, 1) = "end";
                end
                if ~isempty(auto)
                    % As numbers: a search again could find other points.
                    U = [auto.U];
                    L(end+1, 1) = "% The equilibria that the window marks by itself, one column each.";
                    L(end+1, 1) = "marked = " + val(U(idx, :)) + ";";
                    if cobweb
                        L(end+1, 1) = "plot(marked, marked, ""o"");";
                    elseif numel(shown) == 1
                        L(end+1, 1) = "yline(marked, "":"");";
                    elseif numel(shown) == 2
                        L(end+1, 1) = "plot(marked(1, :), marked(2, :), ""o"");";
                    else
                        L(end+1, 1) = "plot3(marked(1, :), marked(2, :), marked(3, :), ""o"");";
                    end
                end
                if ~m.IsMap && ~m.IsDelay && numel(vars) > 1 && isempty(fromGrid)
                    L(end+1, 1) = "% The nullclines and arrows of the window are not in this script.";
                end
                if ~isempty(findobj(plane.Axes, "Tag", "pc-section"))
                    L(end+1, 1) = "% The section marks of the window are not in this script.";
                end
                if cobweb || (numel(shown) == 2 && numel(vars) > 1 && plane.Coordinates == "euclidean")
                    % A variable that the window draws as an angle is plotted
                    % as it is here, so the limits of one turn would cut it.
                    turned = [plane.angleOf(idx) > 0, false];
                    limits = ["xlim" "ylim"];
                    for k = 1:2
                        if turned(k)
                            L(end+1, 1) = "% " + shown(k) + " is drawn as an angle in the window; " + ...
                                "here it is plotted as it is."; %#ok<AGROW>
                        else
                            L(end+1, 1) = limits(k) + "(" + val(plane.Window(2 * k - 1:2 * k)) + ");"; %#ok<AGROW>
                        end
                    end
                end
                L(end+1, 1) = "hold off";
            end
            % One figure for the branches of each free parameter, or pair.
            keys = strings(1, numel(branches));
            for k = find(filled)
                keys(k) = join(reshape(string(branches{k}.Free), 1, []), ",");
            end
            for key = reshape(unique(keys(filled), "stable"), 1, [])
                L(end+1, 1) = ""; %#ok<AGROW>
                L(end+1, 1) = "% The branches in " + replace(key, ",", " and ") + "."; %#ok<AGROW>
                L(end+1, 1) = "figure;"; %#ok<AGROW>
                L(end+1, 1) = "hold on"; %#ok<AGROW>
                for k = find(filled & keys == key)
                    L(end+1, 1) = sprintf("plot(branches{%d});", k); %#ok<AGROW>
                end
                L(end+1, 1) = "hold off"; %#ok<AGROW>
            end
        end

        function L = gridLines(plane, m)
            % The nullclines and arrows that the window shows for a
            % two-variable ODE in Euclidean coordinates, as code on a plain
            % grid; empty when it shows neither or in another view.
            val = @phasecont.app.StudioScript.value;
            L = strings(0, 1);
            if m.IsMap || m.IsDelay || numel(m.Variables) ~= 2 ...
                    || plane.ZIndex > 0 || plane.Coordinates ~= "euclidean"
                return
            end
            curves = ~isempty(findobj(plane.Axes, "Tag", "pc-nullcline"));
            arrows = ~isempty(findobj(plane.Axes, "Tag", "pc-field"));
            if ~(curves || arrows)
                return
            end
            w = plane.Window;
            ix = plane.XIndex;
            iy = plane.YIndex;
            % One row per variable, in the order of the model.
            states = "[X(:).'; Y(:).']";
            if ix == 2
                states = "[Y(:).'; X(:).']";
            end
            meshLine = @(n) "[X, Y] = meshgrid(linspace(" + val(w(1)) + ", " + val(w(2)) + ", " + n ...
                + "), linspace(" + val(w(3)) + ", " + val(w(4)) + ", " + n + "));";
            if arrows
                wx = w(2) - w(1);
                wy = w(4) - w(3);
                grey = "Color = [0.55 0.55 0.55]";
                L(end+1, 1) = "% The arrows, on a plain grid of 20 by 20 points, all of one length.";
                [call, note] = phasecont.app.StudioScript.gridCall(m, plane, states, 20);
                L = [L; note];
                L(end+1, 1) = meshLine(20);
                L(end+1, 1) = "F = " + call + ";";
                L(end+1, 1) = "u = F(" + ix + ", :) / " + val(wx) + ";  % on the screen: per width and height";
                L(end+1, 1) = "v = F(" + iy + ", :) / " + val(wy) + ";";
                L(end+1, 1) = "n = hypot(u, v);";
                L(end+1, 1) = "u = u ./ n;";
                L(end+1, 1) = "v = v ./ n;";
                L(end+1, 1) = "dx = " + val(0.8 * wx / 19) + " * u;";
                L(end+1, 1) = "dy = " + val(0.8 * wy / 19) + " * v;";
                L(end+1, 1) = "quiver(X, Y, reshape(dx, size(X)), reshape(dy, size(Y)), ""off"", ShowArrowHead = ""off"", " + grey + ");";
                % The heads are built here: those of quiver become long
                % lines on axes whose ranges differ a lot.
                L(end+1, 1) = "% The heads, sized to the window: those of quiver stretch on unequal axes.";
                L(end+1, 1) = "c = 0.3 * " + val(0.8 / 19) + " * cosd(25);";
                L(end+1, 1) = "s = 0.3 * " + val(0.8 / 19) + " * sind(25);";
                L(end+1, 1) = "tx = X(:).' + dx;";
                L(end+1, 1) = "ty = Y(:).' + dy;";
                L(end+1, 1) = "hx = [tx - " + val(wx) + " * (c*u + s*v); tx; tx - " + val(wx) + " * (c*u - s*v); NaN(size(tx))];";
                L(end+1, 1) = "hy = [ty - " + val(wy) + " * (c*v - s*u); ty; ty - " + val(wy) + " * (c*v + s*u); NaN(size(ty))];";
                L(end+1, 1) = "line(hx(:), hy(:), " + grey + ");";
            end
            if curves
                L(end+1, 1) = "% The nullclines, from a plain grid of 101 by 101 points. They are not the";
                L(end+1, 1) = "% refined curves of the window: a jump through a pole can show as a line.";
                [call, note] = phasecont.app.StudioScript.gridCall(m, plane, states, 101);
                L = [L; note];
                L(end+1, 1) = meshLine(101);
                L(end+1, 1) = "F = " + call + ";";
                L(end+1, 1) = "contour(X, Y, reshape(F(" + ix + ", :), size(X)), [0 0], LineColor = [0.85 0.33 0.1]);";
                L(end+1, 1) = "contour(X, Y, reshape(F(" + iy + ", :), size(X)), [0 0], LineColor = [0 0.45 0.74], LineStyle = ""--"");";
                L(end+1, 1) = "xlabel(" + val(m.Variables(ix)) + ");";
                L(end+1, 1) = "ylabel(" + val(m.Variables(iy)) + ");";
            end
        end

        function [call, note] = gridCall(m, plane, states, n)
            % The call that evaluates the model on the N by N grid of the
            % script, its states written as STATES. The engine refuses a
            % grid with a value that is not finite (a pole); rhsGaps leaves a
            % gap at such a point instead, and NOTE says so.
            val = @phasecont.app.StudioScript.value;
            w = plane.Window;
            [X, Y] = meshgrid(linspace(w(1), w(2), n), linspace(w(3), w(4), n));
            S = zeros(2, numel(X));
            S(plane.XIndex, :) = X(:).';
            S(plane.YIndex, :) = Y(:).';
            call = "m.rhs(" + states + ", params)";
            note = strings(0, 1);
            try
                m.rhs(S, plane.Params(:));
            catch err
                if err.identifier ~= "phasecont:engine:numeric"
                    rethrow(err);
                end
                call = "phasecont.internal.rhsGaps(m, " + states + ", m.paramVector(params))";
                note = "% rhsGaps leaves a gap where the right-hand side is not finite.";
            end
        end

        function s = sourceText(line)
            % The MATLAB text of a line of the source: a control character
            % (a tab) or a line separator is written as char(k) between the
            % quoted pieces.
            chars = char(line);
            at = [0 find(phasecont.app.StudioScript.isOdd(chars)) numel(chars) + 1];
            s = strings(1, 0);
            for k = 1:numel(at) - 1
                if k > 1
                    s(end+1) = "char(" + double(chars(at(k))) + ")"; %#ok<AGROW>
                end
                piece = string(chars(at(k)+1:at(k+1)-1));
                s(end+1) = phasecont.app.StudioScript.value(piece); %#ok<AGROW>
            end
            s = join(s, " + ");
        end

        function extra = runOptions(it, m, plane)
            % The options of the run in the window, from its record, as
            % arguments of simulate with ", " in front.
            val = @phasecont.app.StudioScript.value;
            extra = "";
            if it.Map
                return
            end
            o = struct();
            if ~isempty(it.Record)
                problem = jsondecode(it.Record.Problem);
                if isfield(problem, "options")
                    o = problem.options;
                end
            end
            if isfield(o, "hmax")
                extra = ", Hmax = " + val(o.hmax);
            elseif isempty(it.Record)
                % No record: the step the plane takes.
                divisor = 500;
                if ~m.Autonomous
                    divisor = 2000;
                end
                extra = ", Hmax = " + val(abs(it.TSpan(2) - it.TSpan(1)) / divisor);
            elseif ~m.Autonomous
                % The run had no cap, and simulate would set one.
                extra = ", Hmax = Inf";
            end
            if isfield(o, "rtol")
                extra = extra + ", RelTol = " + val(o.rtol);
            end
            if isfield(o, "atol")
                extra = extra + ", AbsTol = " + val(o.atol);
            end
            if isfield(o, "max_steps")
                extra = extra + ", MaxSteps = " + val(o.max_steps);
            elseif ~isempty(plane.MaxSteps)
                extra = extra + ", MaxSteps = " + val(plane.MaxSteps);
            end
            if ~isempty(it.Thin)
                extra = extra + ", Thin = " + val(it.Thin);
            end
        end

        function s = startText(start, branches, emitted, filled)
            % The text of the start argument of a run: a special point of
            % an emitted branch, a branch that the script has (FILLED, also
            % one it loads), a Point as numbers, or a state vector.
            val = @phasecont.app.StudioScript.value;
            if nargin < 4
                filled = emitted;
            end
            if isa(start, "phasecont.Branch")
                for j = find(filled)
                    if branches{j} == start
                        s = sprintf("branches{%d}", j);
                        return
                    end
                end
                error("phasecont:app:scriptValue", ...
                    "Copy as script cannot write the start of a run that began at a branch with no call.");
            elseif isa(start, "phasecont.Point")
                for j = find(emitted)
                    sp = branches{j}.Specials;
                    for i = 1:numel(sp)
                        if isequaln(sp(i), start)
                            s = sprintf("branches{%d}.Specials(%d)", j, i);
                            return
                        end
                    end
                end
                s = "phasecont.Point(U = " + val(start.U(:)) + ", P = " + val(start.P(:)) ...
                    + ", Eigenvalues = " + val(start.Eigenvalues(:)) ...
                    + ", Label = " + val(start.Label);
                if ~isnan(start.Index)
                    s = s + ", Index = " + val(start.Index);
                end
                if ~isempty(fieldnames(start.Data))
                    s = s + ", Data = " + val(start.Data);
                end
                if start.Iterate ~= 1
                    s = s + ", Iterate = " + val(start.Iterate);
                end
                s = s + ", Model = m)";
            else
                s = val(start);
            end
        end
    end
end
