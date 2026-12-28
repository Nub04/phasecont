classdef ModelEditor < handle
    % A window for writing a model without XPP syntax.
    %
    %   app = phasecont.app.ModelEditor
    %   app = phasecont.app.ModelEditor(Visible = "off")
    %
    % Three tabs build a model, and Check compiles it:
    %
    %   Equations  equation lines (x' = ... or dx/dt = ...), a Parameters box
    %              and an Initial values box with one `name = value` per
    %              line (commas and blanks also separate entries; # and %
    %              start a comment). A value is a number or constant
    %              arithmetic with + - * / ^, parentheses and pi, such as
    %              1/3 or 2*pi; it may not start with "+". In the Initial
    %              values box x(0) = 1 is the initial value of x. The box
    %              keeps what you typed; the model holds the double that
    %              MATLAB gives for it.
    %   Table      States (Name, Rhs, Init), Parameters (Name, Value) and
    %              Aux (Name, Expr), one row per entry. An Init or Value
    %              cell takes the values that the Parameters box takes; a
    %              decimal comma and text that is no number are refused.
    %   Source     a complete XPP/XPPAUT .ode text. Open file fills it.
    %
    % Nothing is defaulted. A parameter with no value and a symbol that is
    % not declared each give a diagnostic, and the model is not built. On
    % the Equations and Table tabs an undeclared symbol also gets a hint,
    % in the list and under it. A failed Check keeps the last good Model.
    % In a window whose diagram holds branches that are in no saved session,
    % Check and the Open file button ask before they replace the model. A
    % script, a hidden window and a batch run are not asked.
    %
    % Initial values are optional on the Equations and Table tabs: a state
    % without one builds, Model.Init holds NaN for it and the status line
    % names it. An initial value for a name that is not a state is a
    % diagnostic. Names are matched without case. On the Equations tab an
    % init line or x(0) = 1 among the equations gives initial values too;
    % two different values for one state are a diagnostic. A .ode text
    % (Source tab) with no init line for a state
    % starts that state at 0.
    %
    % On the Equations tab some spellings are read as the .ode form: a %
    % comment, a ; at the end of a line, x'(t) and dx(t)/dt, x(t) on the
    % right for a state x, .^ .* ./ and the minus, times, dot and raised 2
    % and 3 characters. Others get a hint (x'', x(n+1), xdot). The Source
    % tab is read as it stands.
    %
    % Open file reads .ode, .xml and .sbml (SBML) and .m (a MATLAB function
    % file, which needs Init, and often Params and StateNames). The result
    % is shown on the Source tab as .ode text, so you can read and edit what
    % the importer made. Open in plane starts phasecont.app.PhasePlane
    % on the last good model. Save as .ode writes that model's source text.
    % In the Studio, Check and Open in plane give the plane its opening
    % picture; after an edit that keeps the variables and the kind they
    % compute the runs again. A file read by Open file is a new model. When
    % that file changes on disk, a Check or a change of tab says so until
    % Open file reads it again; a file that is gone is named once.
    %
    % After a good Check with an empty Initial box the status line names each
    % line of the Equations tab that is a formula, such as y = -4*x, since it
    % adds no variable.
    %
    % Diagnostics is a struct array with the fields Line, Column, Message
    % and Id. A check that works can hold warnings of the parser in it (Id
    % phasecont:model:parseWarning, Message starting "Warning: "), and they
    % do not stop the model. Line and Column are NaN when the message has no
    % position.
    % On the Equations tab a line number is a line of the equation box. On the
    % Table tab it counts the kept States rows, then the Aux rows, then the
    % par lines (8 parameters each) and the init line; the list names the
    % table row instead.
    %
    % Methods
    %   setEquations, setParameters, setInitial, setTable, setSource,
    %   selectTab, check, openFile, saveOde, openPhasePlane, delete
    %
    % Properties (read only)
    %   Model, Source, Diagnostics, Tab, Status, Figure

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (SetAccess = private)
        % The last model that built without a diagnostic, or empty. Its Init
        % is NaN at a state whose initial value was not given.
        Model {mustBeA(Model, "phasecont.Model"), mustBeScalarOrEmpty} = phasecont.Model.empty
        % The .ode text of Model.
        Source (1,1) string = ""
        Diagnostics (:,1) struct = repmat(struct("Line", NaN, "Column", NaN, ...
            "Message", "", "Id", ""), 0, 1)  % same fields as emptyDiagnostics
        % "Equations", "Table" or "Source"
        Tab (1,1) string = "Equations"
        Status (1,1) string = ""
    end

    properties (Dependent, SetAccess = private)
        % The uifigure of the Studio window.
        Figure
    end

    properties (Access = private, Transient)
        Ui (1,1) struct = struct()
        % The Studio window that holds the editor, and whether the editor
        % made it (the command phasecont.app.ModelEditor does).
        Studio = []
        OwnsStudio (1,1) logical = false
        % Name used in diagnostics for the Source tab.
        SourceName (1,1) string = "source.ode"
        % The uitable row of each row that the last build kept (a blank row
        % is dropped), for States and Aux, and the number of Params rows kept.
        TableMap (1,1) struct = struct("States", zeros(0, 1), ...
            "Aux", zeros(0, 1), "Params", 0)
        Selected (1,1) struct = struct("States", [], "Params", [], "Aux", [])
        % The names in the Initial values box at the last build of the
        % Equations tab, for the hint on an undeclared name.
        InitNames (:,1) string = strings(0, 1)
        % The names that the Initial values box itself holds.
        BoxNames (:,1) string = strings(0, 1)
        % The initial values that the last build of the Equations tab took
        % from the equations: names, values and lines.
        % The first line that the Equations tab appends to the .ode text, and
        % the number of its par and init lines.
        Appended (1,3) double = [Inf 0 0]
        Typed (1,1) struct = struct("names", strings(0, 1), ...
            "values", zeros(0, 1), "lines", zeros(0, 1))
        % True from the check that built a file of Open file until the
        % plane has taken its model.
        Fresh (1,1) logical = false
        % True from Open file until a check succeeds.
        FilePending (1,1) logical = false
        % What the Equations boxes and the Table tab held at the last check
        % that built them: text or rows that differ never built.
        Built (1,1) struct = struct("Equations", [], "Table", [])
        % The .m file of the last dialog of Open file and what was typed.
        Answered (1,1) struct = struct("File", "", "Answer", {{'', '', ''}})
        % What the boxes held when the check of a gesture that runs now
        % began, "" when none runs, and whether one more is asked for.
        Checking (1,1) string = ""
        CheckAgain (1,1) logical = false
        % Whether the Check button was pressed in the gesture that runs.
        Pressed (1,1) logical = false
        % The file that Open file read last, as struct(File, Time, Bytes,
        % Gone), to say when it changes on disk; [] without one. Gone is
        % true once it was said that the file is no longer there.
        FileSeen = []
    end

    properties (Constant, Access = private)
        EquationsBit = uint8(1)
        TableBit = uint8(2)
    end

    methods
        function f = get.Figure(app)
            if isempty(app.Studio) || ~isvalid(app.Studio)
                f = [];
            else
                f = app.Studio.Figure;
            end
        end

        function app = ModelEditor(given, options)
            % APP = ModelEditor opens a phasecont.app.Studio with the model
            % panel live and builds the editor into it. Visible = "off"
            % builds the window without showing it. Studio is for the
            % Studio itself, which builds its own editor into its window.
            % ModelEditor takes no argument by its place. GIVEN is here so
            % that ModelEditor(m) gets an answer that names Model =.
            arguments (Repeating)
                given
            end
            arguments
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
                options.Studio = []
            end
            if ~isempty(given)
                error("phasecont:app:badSource", "ModelEditor takes only the options " ...
                    + "Visible and Studio. To open it on a model, use " ...
                    + "phasecont.app.Studio(Model = m).");
            end
            app.Mark = phasecont.internal.sessionMark();
            if isempty(options.Studio)
                st = phasecont.app.Studio(Visible = options.Visible, Live = string.empty(1, 0));
                app.OwnsStudio = true;
            else
                st = options.Studio;
            end
            app.Studio = st;
            try
                app.buildUi();
            catch err
                app.dropStudio();
                rethrow(err);
            end
            app.setStatus("Enter equations, then click Check.");
        end

        function setEquations(app, text)
            % SETEQUATIONS(APP, TEXT) fills the equation box on the
            % Equations tab. TEXT is a string, or a string array with one
            % line per entry.
            arguments
                app (1,1) phasecont.app.ModelEditor
                text string {mustBeNonmissing}
            end
            app.Ui.Eq.Value = textLines(text);
        end

        function setParameters(app, text)
            % SETPARAMETERS(APP, TEXT) fills the Parameters box, for example
            % "w = 2" + newline + "c = 0.1".
            arguments
                app (1,1) phasecont.app.ModelEditor
                text string {mustBeNonmissing}
            end
            app.Ui.Par.Value = textLines(text);
        end

        function setInitial(app, text)
            % SETINITIAL(APP, TEXT) fills the Initial values box.
            arguments
                app (1,1) phasecont.app.ModelEditor
                text string {mustBeNonmissing}
            end
            app.Ui.Ini.Value = textLines(text);
        end

        function setTable(app, options)
            % SETTABLE(APP, States = T, Params = P, Aux = A) fills the
            % Table tab. Each argument is a table with the columns the tab
            % shows (Name and Rhs, and Init, for States; Name and Value for
            % Params; Name and Expr for Aux). An argument that is left out
            % keeps its rows.
            arguments
                app (1,1) phasecont.app.ModelEditor
                options.States table = table()
                options.Params table = table()
                options.Aux table = table()
            end
            given = ["States" "Params" "Aux"];
            cols = {["Name" "Rhs" "Init"], ["Name" "Value"], ["Name" "Expr"]};
            for k = 1:3
                t = options.(given(k));
                if width(t) == 0 && height(t) == 0
                    continue
                end
                app.Ui.(given(k)).Data = tableData(t, cols{k}, given(k));
                app.hideTableNote();
            end
        end

        function setSource(app, text)
            % SETSOURCE(APP, TEXT) fills the Source tab with .ode text.
            arguments
                app (1,1) phasecont.app.ModelEditor
                text string {mustBeNonmissing}
            end
            app.Ui.Src.Value = textLines(text);
        end

        function selectTab(app, name)
            % SELECTTAB(APP, NAME) shows "Equations", "Table" or "Source".
            arguments
                app (1,1) phasecont.app.ModelEditor
                name (1,1) string {mustBeMember(name, ["Equations" "Table" "Source"])}
            end
            app.Ui.Group.SelectedTab = app.Ui.Tabs.(name);
            app.Tab = name;
        end

        function ok = check(app)
            % OK = CHECK(APP) builds the model from the tab that is
            % showing. On success Model and Source take the new model and
            % Diagnostics holds only warnings of the parser, if any. On
            % failure Diagnostics lists the
            % problems and Model and Source keep their last good values. OK
            % tells which happened.
            ok = app.checkTab(false);
        end

        function openFile(app, file, options)
            % OPENFILE(APP, FILE) reads an .ode, .xml, .sbml or .m file,
            % shows its .ode text on the Source tab and checks it. Init,
            % Params and StateNames apply to .m files only, as in
            % phasecont.Model.fromFile, and an .m file needs Init.
            arguments
                app (1,1) phasecont.app.ModelEditor
                file (1,1) string
                options.Init = zeros(0, 1)
                options.Params = struct()
                options.StateNames string = strings(0, 1)
            end
            % Another file: the problems listed for the one before go. The
            % warnings of the model in use stay until another one builds.
            d0 = app.Diagnostics;
            if ~isempty(d0) && any(string({d0.Id}) ~= "phasecont:model:parseWarning")
                app.Diagnostics = emptyDiagnostics();
                app.showDiagnostics();
            end
            options.Params = phasecont.internal.scalarStruct(options.Params, "Params");
            [~, stem, ext] = fileparts(file);
            ext = lower(string(ext));
            problem = "";
            given = ~isempty(options.Init) || ~isempty(fieldnames(options.Params)) ...
                || ~isempty(options.StateNames);
            if ext == ".m"
                init = phasecont.internal.initVector(options.Init);
                [text, opts, skipped] = phasecont.internal.importRequest(file, ...
                    init(:), options.Params, options.StateNames(:), "");
                ode = phasecont.internal.importText("matlab", text, opts, skipped);
            elseif any(ext == [".ode" ".xml" ".sbml"])
                if given
                    error("phasecont:model:badOption", ...
                        "Init, Params and StateNames apply to .m files only. " + ...
                        "A %s file holds its own values.", ext);
                end
                if ext == ".ode"
                    if ~isfile(file)
                        error("phasecont:import:file", ...
                            "Cannot open the file %s.", file);
                    end
                    [ode, problem] = phasecont.internal.readModel(file);
                    if problem == "utf16"
                        error("phasecont:engine:badArg", ...
                            "%s is UTF-16 text. Save it as UTF-8 and open it again.", file);
                    end
                else
                    ode = phasecont.internal.importText("sbml", ...
                        phasecont.internal.readSbml(file));
                end
            else
                phasecont.internal.refuseExtension(file, ext);
            end
            app.SourceName = string(stem) + ".ode";
            app.setSource(ode);
            app.selectTab("Source");
            app.seeFile(file);
            % Another file is another model: the plane does not keep what
            % it showed for the one before. That holds once the file has
            % built (checkTab), not for a file that fails.
            app.FilePending = true;
            if app.check() && problem == "notUtf8"
                app.setStatus(app.Status + " Warning: the file is not valid UTF-8; " ...
                    + "the bytes that do not fit were replaced.");
            end
        end

        function saveOde(app, file)
            % SAVEODE(APP, FILE) writes the .ode text of the last good
            % model, as UTF-8. The error phasecont:app:noModel means Check
            % has not built a model yet.
            arguments
                app (1,1) phasecont.app.ModelEditor
                file (1,1) string
            end
            app.forgetDeleted();
            if isempty(app.Model)
                error("phasecont:app:noModel", ...
                    "There is no model to save. Click Check first.");
            end
            fid = fopen(file, "w", "n", "UTF-8");
            if fid < 0
                error("phasecont:app:saveFailed", "Cannot write %s.", file);
            end
            closer = onCleanup(@() fclose(fid));
            fprintf(fid, "%s", char(app.Source));
            clear closer
            % The file that was opened now holds what was saved.
            d = dir(file);
            if ~isempty(app.FileSeen) && isscalar(d) ...
                    && string(fullfile(d.folder, d.name)) == app.FileSeen.File
                app.seeFile(file);
            end
            status = "Saved " + file;
            open = app.Model.Variables(isnan(app.Model.Init));
            if ~isempty(open)
                status = status + ". No init line for " + join(open, ", ") ...
                    + ": a .ode file with no init line starts at 0.";
            end
            app.setStatus(status);
        end

        function pp = openPhasePlane(app, options)
            % PP = OPENPHASEPLANE(APP) opens the phase plane of the same
            % Studio window on the last good model, and returns it. A plane
            % that was open is closed. The plane keeps its own reference, so
            % a later Check does not change it (unless the Studio has the plane
            % live, where Check opens it on the new model).
            arguments
                app (1,1) phasecont.app.ModelEditor
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
            end
            app.forgetDeleted();
            if isempty(app.Model)
                error("phasecont:app:noModel", ...
                    "There is no model yet. Click Check first.");
            end
            if options.Visible == "on" && ~logical(app.Studio.Figure.Visible)
                app.Studio.Figure.Visible = "on";
                % A hidden window keeps its theme; shown, it follows Auto.
                app.Studio.setTheme(app.Studio.Theme);
            end
            pp = app.Studio.openEdited(app.Model, app.Fresh);
            app.Fresh = false;
        end

    end

    methods (Hidden)
        function fitTables(app)
            % With a problem listed, a low window leaves each table of the
            % Table tab less than three rows: they keep that height then,
            % and the tab scrolls. The window calls it when it is resized.
            if ~isfield(app.Ui, "TableGrid")
                return
            end
            rows = {"1x", "1x", "1x"};
            % A taller window leaves each table more than three rows.
            if ~isempty(app.Diagnostics) && app.Figure.Position(4) < 933
                % A header and three rows.
                rows = {102, 102, 102};
            end
            app.Ui.TableGrid.RowHeight([2 4 6]) = rows;
        end

        function showModel(app, m)
            % showModel(app, M) shows the source of a model that did not come
            % from this editor (Studio opened it from a model, a file or a
            % session). The Source tab takes its .ode text and becomes the
            % tab that shows. A model that the editor built itself is left
            % alone. Studio calls this when it takes a model.
            arguments
                app (1,1) phasecont.app.ModelEditor
                m (1,1) phasecont.Model
            end
            if ~isempty(app.Model) && app.Model == m
                return
            end
            [~, stem] = fileparts(m.File);
            if strlength(stem) > 0
                app.SourceName = string(stem) + ".ode";
            end
            before = app.Source;
            app.Model = m;
            app.Fresh = false;
            app.FilePending = false;
            app.FileSeen = [];
            app.Source = m.Source;
            app.setSource(m.Source);
            app.selectTab("Source");
            % Text that never built is not thrown away: it is in no model.
            kept = app.unbuilt();
            app.emptyOtherTabs("Source", before, kept);
            app.Diagnostics = warningsOf(m);
            app.showDiagnostics();
            status = "Showing the source of " + app.SourceName + ".";
            if app.Source ~= before && bitand(kept, app.EquationsBit)
                status = status + " The Equations tab keeps your text, which is not the open model.";
            end
            if app.Source ~= before && bitand(kept, app.TableBit)
                status = status + " The Table tab keeps your rows, which are not the open model.";
            end
            open = m.Variables(isnan(m.Init));
            if ~isempty(open)
                status = status + " No initial value for " + join(open, ", ") ...
                    + " yet. Check on this tab starts it at 0.";
            end
            app.setStatus(status);
        end
    end

    methods

        function delete(app)
            if ~phasecont.internal.sessionMark(app.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Close the window when the editor opened it, else take the
            % editor out of the Studio window.
            app.dropStudio();
        end
    end

    methods (Access = private)
        function ok = checkTab(app, byUser)
            % check, and, when BYUSER, a question before the branches of a
            % diagram that are in no saved session go with the old model.
            app.forgetDeleted();
            try
                app.Typed.names = strings(0, 1);
                app.Typed.values = zeros(0, 1);
                app.Appended = [Inf 0 0];
                m = app.build();
            catch err
                if ~startsWith(string(err.identifier), "phasecont:")
                    rethrow(err);
                end
                [d, notes] = app.takeNotes(app.diagnose(err));
                heads = string({d.Message});
                [d, hint] = app.addHint(app.nameBox(d));
                [app.Diagnostics, hint] = putNotes(d, hint, heads, notes);
                app.showDiagnostics(hint);
                n = numel(app.Diagnostics);
                if isempty(app.Model)
                    keep = "No model yet.";
                else
                    keep = "The last good model is kept.";
                end
                app.setStatus(sprintf("%d problem(s). %s", n, keep));
                if byUser
                    app.notTaken(sprintf("%d problem(s), see the list under Check.", n));
                end
                app.sayFileChanged();
                ok = false;
                return
            end
            shared = true;
            if byUser
                % The text of the model that the plane shows is that
                % model: nothing is to be built for it.
                held = app.standing(m.Source);
                unsaved = app.holdsUnsaved();
                if ~isempty(held) && (unsaved || ~app.FilePending)
                    m = held;
                    shared = false;
                elseif unsaved && ~app.mayReplace()
                    app.Diagnostics = struct("Line", NaN, "Column", NaN, ...
                        "Message", "Not in use yet: the diagram holds unsaved " ...
                        + "branches. Save the session, then press Check.", "Id", "");
                    app.showDiagnostics();
                    app.setStatus("The last good model is kept.");
                    app.notTaken("the diagram holds unsaved branches.");
                    ok = false;
                    return
                end
            end
            % A check of the .ode text starts a variable without an init
            % line at 0: say so for one that had no value before.
            zeroed = strings(1, 0);
            if app.Tab == "Source" && ~isempty(app.Model)
                zeroed = app.Model.Variables(isnan(app.Model.Init));
                zeroed = zeroed(ismember(zeroed, m.Variables(~isnan(m.Init))));
            end
            before = app.Source;
            app.Model = m;
            app.Source = m.Source;
            app.emptyOtherTabs(app.Tab, before);
            if app.Tab ~= "Source"
                app.Built.(app.Tab) = app.tabContent(app.Tab);
            end
            if app.FilePending
                % Only the check of the file's own text takes the file.
                app.Fresh = app.Tab == "Source";
                app.FilePending = false;
            end
            if app.Tab ~= "Source"
                % The Source tab follows the model, so a Check there keeps it.
                app.setSource(m.Source);
                [~, stem] = fileparts(m.File);
                app.SourceName = stem + ".ode";
            end
            app.Diagnostics = warningsOf(m);
            app.showDiagnostics();
            status = string(sprintf("OK: %d variable(s) (%s), %d parameter(s).", ...
                numel(m.Variables), join(m.Variables, ", "), ...
                numel(m.Parameters)));
            open = m.Variables(isnan(m.Init));
            if ~isempty(open)
                status = status + " No initial value yet for " + join(open, ", ") + ".";
            end
            if ~isempty(app.Diagnostics)
                status = status + sprintf(" %d warning(s), see the list.", ...
                    numel(app.Diagnostics));
            end
            if ~isempty(zeroed)
                status = status + " " + join(zeroed, ", ") ...
                    + " had no initial value and now start at 0.";
            end
            typed = app.Typed;
            if app.Tab == "Equations" && ~isempty(typed.names)
                status = status + " Initial values from the Equations box: " ...
                    + strjoin(typed.names + " = " + compose("%g", typed.values), ", ") + ".";
            end
            if app.Tab == "Equations"
                status = status + constantNote(app.lines(app.Ui.Eq), m.Variables);
                % With initial values typed for the variables, a line that
                % has none is meant as a formula. With an empty box a
                % forgotten prime would pass without a word.
                if all(strtrim(string(app.lines(app.Ui.Ini))) == "")
                    status = status + formulaNote(app.lines(app.Ui.Eq), m.Variables);
                end
            end
            status = status + caseNote(app.formulaNames(), [m.Variables m.Parameters]);
            app.setStatus(status);
            if byUser && ~shared
                app.takenAgain();
            end
            if shared
                app.shareModel(m, byUser);
            end
            if isvalid(app)
                app.sayFileChanged();
            end
            ok = true;
        end

        function seeFile(app, file)
            % Keep the size and the time of FILE, which was just read.
            app.FileSeen = [];
            d = dir(file);
            if isscalar(d)
                app.FileSeen = struct("File", string(fullfile(d.folder, d.name)), ...
                    "Time", d.datenum, "Bytes", d.bytes, "Gone", false);
            end
        end

        function sayFileChanged(app)
            % Say when the file that was opened is not what is on disk now.
            % Nothing is read again by itself.
            seen = app.FileSeen;
            if isempty(seen)
                return
            end
            [~, name, ext] = fileparts(seen.File);
            d = dir(seen.File);
            hint = "";
            if ~isscalar(d)
                if ~seen.Gone
                    hint = "The file " + name + ext + " is no longer on disk.";
                    app.FileSeen.Gone = true;
                end
            elseif d.datenum ~= seen.Time || d.bytes ~= seen.Bytes
                hint = "The file " + name + ext + " changed on disk since it was " ...
                    + "opened; Open file reads it again.";
            end
            if hint == ""
                return
            end
            if ~contains(app.Status, hint)
                app.setStatus(strip(app.Status + " " + hint));
            end
            st = app.Studio;
            if ~isempty(st) && isvalid(st) && ~contains(st.Status, hint)
                st.setStatus(strip(st.Status + " " + hint));
            end
        end

        function m = build(app)
            % The model of the tab that is showing. Each tab goes through
            % the public builders, so it gets their checks.
            % A warning of the parser is in the list under Check. It is not
            % printed to the Command Window as well.
            was = warning("off", "phasecont:model:parseWarning");
            back = onCleanup(@() warning(was));
            switch app.Tab
                case "Equations"
                    eq = app.lines(app.Ui.Eq);
                    if all(strtrim(eq) == "")
                        error("phasecont:app:empty", ...
                            "Nothing to check. Enter equations first.");
                    end
                    par = parseAssignments(app.lines(app.Ui.Par), "Parameters");
                    ini = parseAssignments(app.lines(app.Ui.Ini), "Initial values");
                    [eq, typed] = liftInitialValues( ...
                        phasecont.internal.plainEquations(eq));
                    app.BoxNames = string(fieldnames(ini));
                    ini = addInitialValues(ini, typed);
                    app.InitNames = string(fieldnames(ini));
                    app.Appended = appendedLines(eq, par, ini);
                    m = phasecont.Model.fromEquationsOpen(eq, Params = par, ...
                        Init = ini, Name = "equations.ode");
                    app.Typed = typed;
                case "Table"
                    [states, sRows] = tableFrom(app.Ui.States.Data, ...
                        ["Name" "Rhs" "Init"], [false false true]);
                    params = tableFrom(app.Ui.Params.Data, ...
                        ["Name" "Value"], [false true]);
                    [aux, aRows] = tableFrom(app.Ui.Aux.Data, ["Name" "Expr"], ...
                        [false false]);
                    app.TableMap = struct("States", sRows, "Aux", aRows, ...
                        "Params", height(params));
                    if height(states) == 0
                        error("phasecont:app:empty", ...
                            "Nothing to check. Add a row to States first.");
                    end
                    % The steps of fromTable, with the route that takes a
                    % state whose Init cell is empty.
                    [eq, par, ini] = phasecont.internal.tableToEquations( ...
                        states, params, struct(), aux);
                    m = phasecont.Model.fromEquationsOpen(eq, Params = par, ...
                        Init = ini, Name = "table.ode");
                otherwise
                    lines = app.lines(app.Ui.Src);
                    if all(strtrim(lines) == "")
                        said = "Nothing to check. Enter .ode text or open a file.";
                        if app.FilePending
                            % The file that was opened holds no text.
                            said = "The file " + app.SourceName + " is empty.";
                        end
                        error("phasecont:app:empty", "%s", said);
                    end
                    % A text area keeps the empty line after a final newline,
                    % so the text already ends in one. Add a newline only when
                    % it does not, which keeps the hash of the file text.
                    text = join(lines, newline);
                    if ~endsWith(text, newline)
                        text = text + newline;
                    end
                    m = phasecont.Model.fromSource(text, Name = app.SourceName);
            end
        end

        function names = formulaNames(app)
            % The names typed in the formulas of the tab that shows, as they
            % are spelled, in the order they appear.
            text = strings(0, 1);
            if app.Tab == "Equations"
                text = [app.lines(app.Ui.Eq); app.lines(app.Ui.Par)];
                text = regexprep(text, '[%#].*$', '');
            elseif app.Tab == "Table"
                for key = ["States" "Params" "Aux"]
                    data = app.Ui.(key).Data;
                    for r = 1:size(data, 1)
                        cells = data(r, 1:min(2, size(data, 2)));
                        cells = cells(cellfun(@ischar, cells));
                        text(end+1, 1) = strjoin(string(cells), " "); %#ok<AGROW>
                    end
                end
            end
            names = regexp(strjoin(text, newline), '(?<![A-Za-z0-9_.])[A-Za-z_]\w*', "match");
            names = unique(reshape(string(names), 1, []), "stable");
        end

        function lines = lines(~, area)
            lines = string(area.Value);
            lines = lines(:);
        end

        function d = diagnose(app, err)
            % Turn an error into Diagnostics. The engine reports a parse
            % problem as <file>:<line>:<col>: <message>, one per line.
            d = emptyDiagnostics();
            id = string(err.identifier);
            parts = splitlines(string(err.message));
            parts(strtrim(parts) == "") = [];
            if isempty(parts)
                parts = id;
            end
            for k = 1:numel(parts)
                tok = [];
                if id == "phasecont:engine:model"
                    tok = regexp(parts(k), '^.*?:(\d+):(\d+):\s*(.*)$', ...
                        "tokens", "once");
                end
                of = [];
                if id == "phasecont:model:ambiguousInit"
                    of = regexp(parts(k), '^Equations, line (\d+):\s*(.*)$', ...
                        "tokens", "once");
                end
                if ~isempty(of)
                    one = struct("Line", str2double(of{1}), "Column", NaN, ...
                        "Message", string(of{2}), "Id", id);
                elseif isempty(tok)
                    one = struct("Line", NaN, "Column", NaN, ...
                        "Message", parts(k), "Id", id);
                else
                    one = struct("Line", str2double(tok{1}), ...
                        "Column", str2double(tok{2}), ...
                        "Message", string(tok{3}), "Id", id);
                end
                if app.Tab == "Equations"
                    one.Message = app.sayEquations(one.Message);
                end
                d(end+1, 1) = one; %#ok<AGROW>
            end
        end

        function said = sayEquations(app, said)
            % An engine message about the Equations box without the name of
            % the file that the box is read as, which the user never wrote.
            said = regexprep(said, "^equations\.ode(:\d+:\d+)?:\s*", "");
            if said ~= "the model has no ODE and no map"
                return
            end
            said = "No equation was read. ";
            text = cellstr(strtrim(app.lines(app.Ui.Eq)));
            made = regexp(text, "^[A-Za-z]\w*\(\s*[A-Za-z]\w*(\s*,\s*[A-Za-z]\w*)*\s*\)\s*=", "once", "match");
            k = find(~cellfun(@isempty, made), 1);
            if ~isempty(k)
                said = string(text{k}) + " defines a function, not an equation. ";
            end
            said = said + "Write each equation on a line of its own, as x' = -x " ...
                + "or dx/dt = -x (a map as x(t+1) = ...).";
        end

        function [d, notes] = takeNotes(app, d)
            % The notes of the engine, which follow "; note: " in a message,
            % taken off each message, so that the hints read the message
            % alone. NOTES holds one string per diagnostic, "" when none.
            notes = strings(numel(d), 1);
            at = app.Appended;
            for k = 1:numel(d)
                parts = split(d(k).Message, "; note: ");
                if isscalar(parts)
                    continue
                end
                d(k).Message = parts(1);
                parts = parts(2:end);
                % The line numbers of the Table tab are those of a text
                % that the tab does not show, and so are those of the
                % lines that the Equations tab adds: the note names the
                % row or the box, as the list does.
                for j = 1:numel(parts)
                    line = str2double(regexp(parts(j), "(?<= \(line )\d+(?=\)$)", "match", "once"));
                    added = app.Tab == "Equations" && line >= at(1) && line < at(1) + at(2) + at(3);
                    if ~isnan(line) && (app.Tab == "Table" || added)
                        place = app.locate(struct("Line", line, "Column", NaN));
                        parts(j) = regexprep(parts(j), " \(line \d+\)$", ...
                            " (" + extractBefore(place, strlength(place) - 1) + ")");
                    end
                    parts(j) = upper(extractBefore(parts(j), 2)) + extractAfter(parts(j), 1);
                end
                notes(k) = join(parts, ". ");
            end
        end

        function d = nameBox(app, d)
            % An initial value for no variable: name the box it stands in.
            if app.Tab ~= "Equations"
                return
            end
            for k = 1:numel(d)
                tok = regexp(d(k).Message, ...
                    '^No variable has the name (.*)\. The variables of the model are (.*)\.$', ...
                    "tokens", "once");
                if d(k).Id ~= "phasecont:model:unknownInit" || isempty(tok)
                    continue
                end
                extra = split(string(tok{1}), ", ").';
                inBox = extra(ismember(extra, app.BoxNames));
                % A name that a line without a prime defines.
                formulas = inBox(definedNames(app.lines(app.Ui.Eq), inBox));
                if ~isempty(formulas)
                    d(k).Message = "The Initial box names " + strjoin(inBox, ", ") + ", but in " ...
                        + formulaSentence(formulas, app.lines(app.Ui.Eq));
                elseif ~isempty(inBox)
                    d(k).Message = "The Initial box names " + strjoin(inBox, ", ") ...
                        + ", but the variables are " + string(tok{2}) ...
                        + ". Change or empty that box.";
                else
                    d(k).Message = "The Equations box gives an initial value for " ...
                        + strjoin(extra, ", ") + ", but the variables are " ...
                        + string(tok{2}) + ". Change or delete that line.";
                end
            end
        end

        function [d, hint] = addHint(app, d)
            % What to do about an undeclared name, put after the engine's
            % message. HINT is that text, or "". The .ode source tab has
            % neither box that the hints name, so it has none.
            hint = "";
            if app.Tab == "Source"
                return
            end
            for k = 1:numel(d)
                tok = regexp(d(k).Message, '^`(\w+)` is not declared$', ...
                    "tokens", "once");
                other = "";
                if app.Tab == "Equations"
                    % mu x: the engine says to delete the blank, which
                    % makes one name of two.
                    joined = regexp(d(k).Message, ...
                        '^XPPAUT deletes this blank and joins `(\w+)` and `(\w+)` into one word', ...
                        "tokens", "once");
                    if ~isempty(joined) && ~twoEquations(app.lines(app.Ui.Eq), d(k))
                        hint = blankHint(joined{1}, joined{2});
                        d(k).Message = "A blank between `" + joined{1} + "` and `" ...
                            + joined{2} + "` is no product. " + hint;
                        continue
                    end
                    if ~isempty(joined)
                        hint = "Put each equation on a line of its own.";
                        d(k).Message = hint;
                        continue
                    end
                    other = spellingHint(app.lines(app.Ui.Eq), d(k), ...
                        app.lines(app.Ui.Par));
                end
                if other ~= ""
                    hint = other;
                    % The hint says what the engine said of a second
                    % derivative: once is enough.
                    if startsWith(hint, "Write a second derivative")
                        d(k).Message = regexprep(d(k).Message, ...
                            "; for a second derivative write .*?`v'=\.\.\.`", "");
                    end
                    d(k).Message = d(k).Message + ". " + hint;
                    continue
                end
                % y = y*(2 - x - y): the prime of an equation is missing.
                own = regexp(d(k).Message, '^`(\w+)` is defined in terms of itself$', ...
                    "tokens", "once");
                if app.Tab == "Equations" && ~isempty(own) ...
                        && definedNames(app.lines(app.Ui.Eq), string(own{1}))
                    hint = "In " + formulaSentence(string(own{1}), app.lines(app.Ui.Eq));
                    d(k).Message = d(k).Message + ". " + hint;
                    continue
                end
                if isempty(tok)
                    continue
                end
                name = string(tok{1});
                % A map is written x(t+1) = ..., so the hint is too.
                index = "";
                if app.Tab == "Equations"
                    index = mapIndex(app.lines(app.Ui.Eq));
                end
                left = name + "'";
                also = " (or d" + name + "/dt = ...)";
                if index ~= ""
                    left = name + "(" + index + "+1)";
                    also = "";
                end
                if app.Tab == "Table"
                    hint = "Add it to Parameters with a value, or add a row for it to States.";
                elseif any(strcmpi(app.InitNames, name))
                    hint = "`" + name + "` has an initial value but no equation. Write " ...
                        + left + " = ..." + also + ".";
                else
                    hint = "Give it a value in Parameters, or write an equation " ...
                        + left + " = ...";
                end
                d(k).Message = d(k).Message + ". " + hint;
            end
        end

        function t = tabContent(app, tab)
            % What the Equations boxes or the Table tab hold now.
            ui = app.Ui;
            if tab == "Equations"
                t = {app.lines(ui.Eq), app.lines(ui.Par), app.lines(ui.Ini)};
            else
                t = {ui.States.Data, ui.Params.Data, ui.Aux.Data};
            end
        end

        function bits = unbuilt(app)
            % EquationsBit and TableBit for the tabs that hold something
            % that no check has built into a model.
            bits = uint8(0);
            now = app.tabContent("Equations");
            if any(strtrim(vertcat(now{:})) ~= "") && ~isequaln(now, app.Built.Equations)
                bits = bitor(bits, app.EquationsBit);
            end
            now = app.tabContent("Table");
            if any(cellfun(@hasValue, now)) && ~isequaln(now, app.Built.Table)
                bits = bitor(bits, app.TableBit);
            end
        end

        function emptyOtherTabs(app, holder, before, kept)
            % The Equations and Table tabs that do not hold the model of
            % the window are emptied, and say which model is open, so Check
            % on them cannot bring back an older one. HOLDER is the tab that
            % holds it, BEFORE the .ode text of the model before. The same
            % text is the same model, and nothing changes. KEPT holds the
            % bits of unbuilt for the tabs to leave as they are.
            if app.Source == before
                return
            end
            if nargin < 4
                kept = uint8(0);
            end
            if holder == "Source"
                open = "the open model is " + app.SourceName + ". Its text is on the Source tab.";
            else
                open = "the open model was built on the " + holder + " tab.";
            end
            note = "Empty: " + open;
            ui = app.Ui;
            if holder == "Equations"
                ui.Eq.Placeholder = '';
            elseif ~bitand(kept, app.EquationsBit)
                ui.Eq.Value = {''};
                ui.Par.Value = {''};
                ui.Ini.Value = {''};
                ui.Eq.Placeholder = char(note);
            end
            keep = holder == "Table";
            if bitand(kept, app.TableBit) && ~keep
                ui.TableNote.Text = 'These rows are not the open model.';
            elseif ~keep
                for key = ["States" "Params" "Aux"]
                    ui.(key).Data = cell(0, numel(ui.(key).ColumnName));
                    app.Selected.(key) = [];
                end
                ui.TableNote.Text = char(note);
            end
            ui.TableNote.Visible = ~keep;
            rows = {0};
            if ~keep
                rows = {"fit"};
            end
            ui.TableGrid.RowHeight(7) = rows;
        end

        function hideTableNote(app)
            % A row is there to type into or filled: the Table tab is not
            % empty any more.
            app.Ui.TableNote.Visible = "off";
            app.Ui.TableGrid.RowHeight(7) = {0};
        end

        function showDiagnostics(app, hint)
            % The list, and under it the hint or the one problem in full: a
            % list line does not wrap, so its end can be out of sight.
            if nargin < 2
                hint = "";
            end
            d = app.Diagnostics;
            items = cell(1, numel(d));
            for k = 1:numel(d)
                items{k} = char(app.locate(d(k)) + d(k).Message);
            end
            app.Ui.List.Items = items;
            % The Initial values panel gives up rows while there are
            % problems in a low window, and takes them back.
            st = app.Studio;
            if ~isempty(st) && isvalid(st)
                list = findobj(st.Panels.Slice, "Type", "uitable");
                if isscalar(list)
                    st.setSliceRoom(list.Visible == "on");
                end
            end
            app.Ui.List.Tooltip = strjoin(string(items), newline);
            % One problem with no hint is shown whole in place of its list
            % line: that line does not wrap, and what to type is at its end.
            whole = hint == "" && isscalar(d);
            if whole
                hint = string(items{1});
            end
            % A longer text would take the room of the boxes above. The cut
            % is in its middle, since what to type is at its end.
            app.Ui.Hint.Tooltip = char(hint);
            % Capitals, m and w are about twice as wide as other letters.
            wide = 1 + ismember(char(hint), ['A':'Z' 'mw@%&']);
            if sum(wide) > 170
                at = cumsum(wide);
                hint = extractBefore(hint, nnz(at <= 65) + 1) + " ... " ...
                    + extractAfter(hint, nnz(at <= at(end) - 95));
            end
            app.Ui.Hint.Text = char(hint);
            app.Ui.Hint.Visible = hint ~= "";
            if hint == ""
                app.Ui.Problems.RowHeight = {"1x", 0};
                app.Ui.Problems.RowSpacing = 0;
                % An empty list takes no room from the tabs.
                % Two entries need a second line above the scroll bar.
                app.Ui.Root.RowHeight{3} = 16 * ~isempty(items) ...
                    + 24 * min(numel(items), 2);
            else
                app.Ui.Problems.RowHeight = {36 * ~whole, "fit"};
                app.Ui.Problems.RowSpacing = 4 * ~whole;
                app.Ui.Root.RowHeight{3} = "fit";
            end
            app.fitTables();
        end

        function text = locate(app, d)
            % "line 3, column 5: " in front of a message, or "".
            text = "";
            if isnan(d.Line)
                return
            end
            at = app.Appended;
            if app.Tab == "Equations" && d.Line >= at(1) && d.Line < at(1) + at(2) + at(3)
                % A line that the tab adds is named by its box.
                text = "Parameters: ";
                if d.Line >= at(1) + at(2)
                    text = "Initial values: ";
                end
            elseif app.Tab == "Table"
                % The engine counts the rows that were kept: the states, then
                % the aux lines, then the par lines (eight entries each) and
                % the init line. The row shown is the one in the uitable.
                map = app.TableMap;
                nStates = numel(map.States);
                nAux = numel(map.Aux);
                nPar = ceil(map.Params / 8);
                if d.Line <= nStates
                    text = sprintf("States row %d: ", map.States(d.Line));
                elseif d.Line <= nStates + nAux
                    text = sprintf("Aux row %d: ", map.Aux(d.Line - nStates));
                elseif d.Line <= nStates + nAux + nPar
                    text = "Params: ";
                else
                    text = "Initial values: ";
                end
            elseif isnan(d.Column)
                text = sprintf("line %d: ", d.Line);
            else
                text = sprintf("line %d, column %d: ", d.Line, d.Column);
            end
        end

        function setStatus(app, text)
            app.Status = text;
            if isfield(app.Ui, "Status") && isvalid(app.Ui.Status)
                app.Ui.Status.Text = char(text);
            end
        end

        function report(app, err)
            % Show an error from a callback.
            app.setStatus(string(err.message));
            if ~isempty(app.Figure) && isvalid(app.Figure) && logical(app.Figure.Visible)
                uialert(app.Figure, err.message, "PhaseCont", Icon = "warning");
            end
        end

        % ---- controls ----

        function buildUi(app)
            % Build the editor into the model panel of the Studio window.
            host = app.Studio.claim("Model", app);
            root = host.Grid;
            % The status row fits its text, which can hold a long file path.
            root.RowHeight = {"1x", 50, 0, "fit"};
            root.RowSpacing = 2;
            ui = struct();

            ui.Group = host.Tabs;
            ui.Group.SelectionChangedFcn = @(~, ev) app.onTab(ev);
            ui.Tabs = host.TabHosts;
            for name = ["Equations" "Table" "Source"]
                ui.Tabs.(name).Tag = char(name);
            end

            g = uigridlayout(ui.Tabs.Equations, [4 2]);
            g.ColumnWidth = {"1x", "1x"};
            % The equations take the whole width, with Parameters and Initial
            % side by side under them. Tight, so those two keep a line in the
            % smallest window.
            g.RowHeight = {16, "1x", 16, "1x"};
            g.RowSpacing = 2;
            g.ColumnSpacing = 6;
            g.Padding = [4 2 4 2];
            place(uilabel(g, Text = "Equations", ...
                Tooltip = "One equation per line: x' = ... or dx/dt = ...; a map is x(t+1) = ..."), 1, [1 2]);
            ui.Eq = uitextarea(g, Tag = "pc-editor-eq", ...
                ValueChangedFcn = @(~, ~) app.onTextEdited());
            place(ui.Eq, 2, [1 2]);
            place(uilabel(g, Text = "Parameters", ...
                Tooltip = "name = value per line or per entry; 1/3 and 2*pi work"), 3, 1);
            ui.Par = uitextarea(g, Tag = "pc-editor-par", ...
                ValueChangedFcn = @(~, ~) app.onTextEdited());
            place(ui.Par, 4, 1);
            place(uilabel(g, Text = "Initial", ...
                Tooltip = "Initial values, name = value per line or per entry; x(0) = 1 and 1/3 work"), 3, 2);
            ui.Ini = uitextarea(g, Tag = "pc-editor-ini", ...
                ValueChangedFcn = @(~, ~) app.onTextEdited());
            place(ui.Ini, 4, 2);

            % The three tables one above the other: side by side, a narrow
            % model column hides the value columns and cuts the buttons.
            t = uigridlayout(ui.Tabs.Table, [7 1]);
            t.ColumnWidth = {"1x"};
            % No gaps: in the smallest window each table keeps its header
            % and a row, also before a model is there.
            t.RowHeight = {20, "1x", 20, "1x", 20, "1x", 0};
            t.RowSpacing = 0;
            t.Padding = [4 0 4 0];
            t.Scrollable = "on";
            % The widths are shares of the table, so a long right-hand side
            % does not push a column out of sight.
            defs = {"States", "States", ...
                    {'Name', 'Rhs', 'Init'}, {'char', 'char', 'numeric'}, ...
                    {'1x', '2x', '1x'}; ...
                "Params", "Parameters", ...
                    {'Name', 'Value'}, {'char', 'numeric'}, {'1x', '1x'}; ...
                "Aux", "Aux", ...
                    {'Name', 'Expr'}, {'char', 'char'}, {'1x', '2x'}};
            for k = 1:3
                key = defs{k, 1};
                b = uigridlayout(t, [1 3]);
                b.ColumnWidth = {"1x", 62, 74};
                b.Padding = [0 0 0 0];
                b.ColumnSpacing = 4;
                place(b, 2*k - 1, 1);
                uilabel(b, Text = defs{k, 2});
                uibutton(b, Text = "Add row", ...
                    ButtonPushedFcn = @(~, ~) app.onAddRow(key));
                uibutton(b, Text = "Delete row", ...
                    ButtonPushedFcn = @(~, ~) app.onDeleteRow(key));
                ui.(key) = uitable(t, ColumnName = defs{k, 3}, ...
                    ColumnFormat = defs{k, 4}, ColumnWidth = defs{k, 5}, ...
                    ColumnEditable = true(1, numel(defs{k, 3})), RowName = {}, ...
                    Data = cell(0, numel(defs{k, 3})), ...
                    CellSelectionCallback = @(~, ev) app.onSelect(key, ev), ...
                    CellEditCallback = @(src, ev) app.onTableEdit(src, ev));
                ui.(key).Tag = char("pc-editor-" + lower(key));
                place(ui.(key), 2*k, 1);
            end

            ui.TableNote = uilabel(t, Text = "", Tag = "pc-editor-table-note", ...
                WordWrap = "on", Visible = "off");
            place(ui.TableNote, 7, 1);
            ui.TableGrid = t;

            s = uigridlayout(ui.Tabs.Source, [1 1]);
            ui.Src = uitextarea(s, ValueChangedFcn = @(~, ~) app.onTextEdited());

            buttons = uigridlayout(root, [2 2]);
            buttons.Padding = [0 0 0 0];
            % Low rows: the tabs above need the room.
            buttons.RowHeight = {24, 24};
            buttons.RowSpacing = 2;
            buttons.Layout.Row = 2;
            ui.OpenFile = uibutton(buttons, Text = "Open file", ...
                ButtonPushedFcn = @(~, ~) app.onOpen());
            ui.Check = uibutton(buttons, Text = "Check", Tag = "pc-editor-check", ...
                Tooltip = "Build the model from the tab that shows. Key: Ctrl+Enter.", ...
                ButtonPushedFcn = @(~, ~) app.onCheck());
            ui.Phase = uibutton(buttons, Text = "Open in plane", Tooltip = "Open the model in the phase plane", ...
                ButtonPushedFcn = @(~, ~) app.onPhasePlane());
            ui.Save = uibutton(buttons, Text = "Save as .ode", ...
                ButtonPushedFcn = @(~, ~) app.onSave());

            problems = uigridlayout(root, [2 1]);
            problems.Padding = [0 0 0 0];
            problems.RowSpacing = 0;
            problems.RowHeight = {"1x", 0};
            problems.Layout.Row = 3;
            ui.List = uilistbox(problems, Items = cell(1, 0));
            place(ui.List, 1, 1);
            ui.Hint = uilabel(problems, Text = "", Tag = "pc-editor-hint", ...
                WordWrap = "on", VerticalAlignment = "top", Visible = "off");
            place(ui.Hint, 2, 1);
            ui.Root = root;
            ui.Problems = problems;
            ui.Status = uilabel(root, Text = "", WordWrap = "on", ...
                VerticalAlignment = "top", FontWeight = "bold");
            ui.Status.Layout.Row = 4;

            app.Ui = ui;
        end

        function notTaken(app, why)
            % The status line of the window says that the model of the
            % boxes is not the one in use.
            st = app.Studio;
            if isempty(st) || ~isvalid(st)
                return
            end
            keep = "The last good model is kept.";
            if isempty(app.Model)
                keep = "No model yet.";
            end
            st.setStatus("The model was not taken: " + why + " " + keep);
        end

        function takenAgain(app)
            % A check that keeps the plane takes back what notTaken said.
            st = app.Studio;
            if ~isempty(st) && isvalid(st) && startsWith(st.Status, "The model was not taken")
                st.setStatus("This model is the one in use. The plane is kept.");
            end
        end

        function m = standing(app, source)
            % The model of the window when the plane shows it and its text
            % is SOURCE, else empty.
            m = phasecont.Model.empty;
            st = app.Studio;
            if isempty(st) || ~isvalid(st) || isempty(st.Model) ...
                    || ~isvalid(st.Model) || st.Model.Source ~= source
                return
            end
            p = st.Plane;
            if ~isempty(p) && isvalid(p) && isvalid(p.Model) && p.Model == st.Model
                m = st.Model;
            end
        end

        function shareModel(app, m, byUser)
            % A model that builds is the model of the whole window. When the
            % Studio has the plane live, the plane opens on it.
            st = app.Studio;
            if isempty(st) || ~isvalid(st)
                return
            end
            if ~st.planeAutoOpens()
                st.setModel(m);
                return
            end
            % A gesture that changes only values leaves the plane standing.
            p = st.Plane;
            values = byUser && ~app.Fresh && ~isempty(p) && isvalid(p) && isvalid(p.Model) ...
                && ~m.IsDelay && ~p.Model.IsDelay ...
                && textShape(p.Model.Source) == textShape(m.Source);
            % Say at once that the window is at work: the plane takes
            % seconds to build.
            said = "Building the plane for the model...";
            if values
                said = "Computing with the new values...";
            end
            st.setStatus(said);
            fig = st.Figure;
            was = fig.Pointer;
            fig.Pointer = "watch";
            back = onCleanup(@() pointerBack(fig, was));
            % Paint the sign before the work starts. A hidden window has
            % nothing to paint, and drawnow can hang in one without a model.
            if logical(fig.Visible)
                drawnow;
            end
            % A callback that the drawnow ran can have closed the window or
            % taken another model.
            if ~isvalid(app) || ~isvalid(st) || ~isequal(app.Model, m)
                return
            end
            % Leaving a box must not take the boxes out of sight: the user
            % goes on to the next one.
            stay = app.Checking ~= "" && app.inOwnTab();
            try
                st.openEdited(m, app.Fresh, values, stay);
                app.Fresh = false;
            catch err
                % A callback of a run can have closed the window.
                if isvalid(st)
                    st.setStatus(string(err.message));
                end
            end
        end

        function dropStudio(app)
            % Leave the Studio window: close it when the editor opened it,
            % else give the model panel back to its notes.
            st = app.Studio;
            own = app.OwnsStudio;
            app.Studio = [];
            if isempty(st) || ~isvalid(st)
                return
            end
            if own
                st.unregister("Model", app);
                delete(st);
            else
                st.release("Model", app);
            end
        end

        % ---- callbacks ----

        function guard(app, action)
            % Run a callback body. A failure goes to the status line.
            try
                action();
            catch err
                app.report(err);
            end
        end

        function onTab(app, ev)
            app.Tab = string(ev.NewValue.Tag);
            app.guard(@() app.sayFileChanged());
        end

        function onTextEdited(app)
            app.guard(@() app.checkGesture(false));
        end

        function onCheck(app)
            app.guard(@() app.checkGesture(true));
        end

        function checkGesture(app, pressed)
            % The check of the button or of an edited box. One that comes
            % while it runs (a press taken up during its drawnow or under
            % its question) is done after it, and only when the boxes then
            % held something that it had not read.
            if app.Checking ~= ""
                app.Pressed = app.Pressed || pressed;
                app.CheckAgain = app.CheckAgain || app.Checking ~= app.boxText();
                return
            end
            app.Pressed = pressed;
            done = onCleanup(@() app.checkDone());
            again = true;
            ok = false;
            while again
                app.CheckAgain = false;
                app.Checking = app.boxText();
                ok = app.checkTab(true);
                again = isvalid(app) && app.CheckAgain;
            end
            % The button shows the plane, also from the tab that holds the
            % boxes in a narrow window.
            if ok && isvalid(app) && app.Pressed && app.inOwnTab()
                app.Studio.show("Plane");
            end
        end

        function tf = inOwnTab(app)
            % True when the boxes stand in a tab of their own, as they do in
            % a narrow window, and that tab is shown.
            tab = ancestor(app.Ui.Group, "uitab");
            tf = ~isempty(tab) && string(tab.Tag) == "pc-view-model" ...
                && isequal(tab.Parent.SelectedTab, tab);
        end

        function checkDone(app)
            if isvalid(app)
                app.Checking = "";
                app.CheckAgain = false;
            end
        end

        function text = boxText(app)
            % What the tab that shows holds, as one string.
            if app.Tab == "Source"
                held = app.lines(app.Ui.Src);
            else
                held = app.tabContent(app.Tab);
            end
            text = app.Tab + newline + string(jsonencode(held));
        end

        function tf = holdsUnsaved(app)
            % True when the window shows a model whose diagram has branches
            % that are in no saved session. A hidden window is never asked.
            tf = false;
            st = app.Studio;
            if isempty(st) || ~isvalid(st) || ~logical(st.Figure.Visible)
                return
            end
            r = st.Runner;
            tf = ~isempty(r) && isvalid(r) && r.unsaved() && ~isempty(st.Model);
        end

        function tf = mayReplace(app, ask)
            % ASK says what a yes does.
            % False when the user keeps the unsaved branches.
            if nargin < 2
                ask = "Use the changed model and discard them?";
            end
            tf = true;
            st = app.Studio;
            if ~isempty(st) && isvalid(st)
                tf = st.mayDiscard("The diagram has branches that are not in a saved " ...
                    + "session. " + ask);
            end
        end

        function onSelect(app, key, ev)
            if isempty(ev.Indices)
                app.Selected.(key) = [];
            else
                app.Selected.(key) = unique(ev.Indices(:, 1)).';
            end
        end

        function onAddRow(app, key)
            data = app.Ui.(key).Data;
            blank = cell(1, size(data, 2));
            for k = 1:numel(blank)
                if any(strcmp(app.Ui.(key).ColumnFormat{k}, "numeric"))
                    blank{k} = [];
                else
                    blank{k} = '';
                end
            end
            app.Ui.(key).Data = [data; blank];
            app.hideTableNote();
        end

        function onDeleteRow(app, key)
            data = app.Ui.(key).Data;
            rows = app.Selected.(key);
            rows = rows(rows >= 1 & rows <= size(data, 1));
            if isempty(rows)
                app.setStatus("Select a cell in the row to delete.");
                return
            end
            data(rows, :) = [];
            app.Ui.(key).Data = data;
            app.Selected.(key) = [];
            app.onTableEdit();
        end

        function onTableEdit(app, tbl, ev)
            % The tables apply on Check only; say so. TBL and EV are those of
            % an edited cell.
            if nargin > 2 && ~isempty(ev) && ~app.takeCell(tbl, ev)
                return
            end
            app.setStatus("Not applied yet: click Check.");
        end

        function ok = takeCell(app, tbl, ev)
            % A cell of a column of numbers takes what the Parameters box
            % takes, such as 1/3 or 2*pi. A decimal comma, which the table
            % reads as nothing (0,5 as 5), and text that is no number are
            % refused: the old value comes back and the status line says why.
            ok = true;
            at = ev.Indices;
            if ~strcmp(tbl.ColumnFormat{at(2)}, "numeric") ...
                    || ~(isprop(ev, "EditData") || isfield(ev, "EditData"))
                return
            end
            typed = strtrim(string(ev.EditData));
            if typed == ""
                return
            end
            name = strtrim(string(tbl.Data{at(1), 1}));
            if name == ""
                name = "the value";
            end
            why = "Type " + name + " with a point for decimals, not a comma.";
            if ~contains(typed, ",")
                try
                    [~, v] = phasecont.internal.readAssignments( ...
                        "v = " + regexprep(typed, "^\+\s*", ""), "Value", false);
                catch
                    v = [];
                end
                if isscalar(v) && isfinite(v)
                    tbl.Data{at(1), at(2)} = v;
                    return
                end
                why = "Type a finite number for " + name + ".";
            end
            tbl.Data{at(1), at(2)} = ev.PreviousData;
            app.setStatus(why);
            ok = false;
        end

        function onOpen(app)
            [f, d] = app.Studio.GetFile({'*.ode;*.xml;*.sbml;*.m', ...
                'Models (*.ode, *.xml, *.sbml, *.m)'}, 'Open model');
            app.toFront();
            if isequal(f, 0)
                return
            end
            app.openAsked(string(fullfile(d, f)));
        end
    end

    methods (Hidden)
        function chooseFile(app)
            % The button Open file of the editor, for the card of first
            % steps of the window.
            app.guard(@() app.onOpen());
        end

        function ok = openAsked(app, file)
            % OK = openAsked(app, FILE) is what the Open button does with the
            % file that was chosen: it asks first when unsaved branches would
            % go, then reads FILE. OK is true when the file was read, also
            % when its text has problems to mend.
            ok = false;
            if phasecont.app.ModelEditor.isBlankFile(file)
                % Nothing is replaced, so nothing is asked.
                [~, name, ext] = fileparts(string(file));
                said = name + ext + " is empty.";
                % The list holds what is wrong with this file, not the
                % problems of the file before.
                app.Diagnostics = struct("Line", NaN, "Column", NaN, ...
                    "Message", char(said), "Id", "phasecont:app:empty");
                app.showDiagnostics();
                app.report(struct("message", char(said)));
                if ~isempty(app.Studio) && isvalid(app.Studio)
                    app.Studio.setStatus(said);
                end
                % The list says what is wrong, the line under it what to do.
                app.setStatus("Open another file, or type a model here and press Check.");
                return
            end
            if ~app.mayReplace("Open the file and discard them?") || ~isvalid(app)
                return
            end
            [~, ~, ext] = fileparts(file);
            if lower(string(ext)) ~= ".m"
                ok = app.readAsked(@() app.openFile(file), file);
                return
            end
            answer = inputdlg({ ...
                "Initial values, one per state (numbers separated by spaces or commas)", ...
                "State names (optional, separated by spaces or commas)", ...
                "Parameters (name = value, name = value; leave empty only if the function reads none)"}, ...
                "Open MATLAB function", [1 70], app.matlabDefaults(file));
            figure(app.Figure);
            if isempty(answer)
                return
            end
            ok = app.readAsked(@() app.openMatlabFile(file, answer), file);
        end

        function ok = readAsked(app, action, file)
            % Run ACTION, which reads FILE, and put FILE among the recent
            % files of the window when it was read.
            ok = false;
            try
                action();
                ok = true;
            catch err
                % The words of a reader do not say which file they are about.
                [~, name, ext] = fileparts(string(file));
                said = string(err.message);
                if ~startsWith(string(err.identifier), "phasecont:app:") ...
                        && ~contains(said, name + ext)
                    said = name + ext + " could not be read: " + said;
                end
                app.report(struct("message", char(said)));
                % The line of the window says it too, not the words of the
                % file before.
                if isvalid(app) && ~isempty(app.Studio) && isvalid(app.Studio)
                    app.Studio.setStatus(said);
                end
            end
            if ok && isvalid(app) && ~isempty(app.Studio) && isvalid(app.Studio)
                app.Studio.rememberFile(file);
            end
        end

        function openMatlabFile(app, file, answer)
            % openMatlabFile(app, FILE, ANSWER) reads the MATLAB function
            % FILE with the three answers of the dialog of openAsked.
            % Each word is read as the value box of the editor reads it.
            app.Answered = struct("File", file, "Answer", {reshape(cellstr(string(answer)), 1, [])});
            words = splitWords(unbracket(answer{1}));
            init = zeros(numel(words), 1);
            for k = 1:numel(words)
                try
                    [~, v] = phasecont.internal.readAssignments( ...
                        "v = " + regexprep(words(k), "^\+", ""), ...
                        "Initial values", false);
                catch
                    v = [];
                end
                if ~isscalar(v) || ~isfinite(v)
                    phasecont.internal.displayError("phasecont:app:badAssignment", ...
                        "Initial values: ""%s"" is not a finite number. Type numbers, " ...
                        + "pi or arithmetic without blanks, such as 1/3.", words(k));
                end
                init(k) = v;
            end
            names = splitWords(unbracket(answer{2}));
            par = parseAssignments(unbracket(answer{3}), "Parameters");
            try
                app.openFile(file, Init = init, Params = par, StateNames = names);
            catch err
                said = shortFields(err.message, file, ...
                    [numel(init) numel(names) numel(fieldnames(par))]);
                if said == ""
                    rethrow(err);
                end
                phasecont.internal.displayError(err.identifier, "%s", said);
            end
        end

        function answer = matlabDefaults(app, file)
            % answer = matlabDefaults(app, FILE) is what the dialog of Open
            % file holds for FILE: the answers typed for it last, else none.
            answer = {'', '', ''};
            if app.Answered.File == string(file)
                answer = app.Answered.Answer;
            end
        end
    end

    methods (Static, Hidden)
        function tf = isBlankFile(file)
            % True for a file that can be read and holds nothing but blanks.
            tf = false;
            fid = fopen(file, "r");
            if fid < 0
                return
            end
            bytes = fread(fid, 4096, "*uint8");
            whole = feof(fid);
            fclose(fid);
            if numel(bytes) >= 3 && isequal(bytes(1:3), uint8([239; 187; 191]))
                bytes = bytes(4:end);
            end
            tf = whole && all(ismember(bytes, uint8([9 10 13 32])));
        end
    end

    methods (Access = private)
        function forgetDeleted(app)
            % A model that was deleted is none: the next check builds one.
            if ~isempty(app.Model) && ~isvalid(app.Model)
                app.Model = phasecont.Model.empty;
            end
        end

        function onPhasePlane(app)
            if ~isempty(app.Model) && ~isvalid(app.Model)
                % The model was deleted: build it again from the tab.
                if ~app.checkTab(true) || ~isvalid(app)
                    return
                end
            end
            if isempty(app.Model) && ~isempty(app.Diagnostics)
                % Check has run and failed: keep saying so.
                app.setStatus(sprintf("%d problem(s). No model yet. Correct " ...
                    + "them, then click Check.", numel(app.Diagnostics)));
                return
            end
            st = app.Studio;
            if ~isempty(app.Model) && ~isempty(st) && isvalid(st) ...
                    && ~isempty(st.Plane) && isvalid(st.Plane)
                % The button replaces no plane that already shows this
                % model, and asks before unsaved branches go.
                if isvalid(st.Plane.Model) && st.Plane.Model.Source == app.Model.Source
                    app.guard(@() st.show("Plane"));
                    return
                end
                if app.holdsUnsaved() && ~app.mayReplace()
                    return
                end
                if ~isvalid(app)
                    return
                end
            end
            app.guard(@() app.openPhasePlane());
        end

        function toFront(app)
            % A file dialog can leave another window in front. A hidden
            % window stays hidden.
            if app.Figure.Visible
                figure(app.Figure);
            end
        end

        function onSave(app)
            app.forgetDeleted();
            if isempty(app.Model)
                % Say it before a name is asked for.
                app.guard(@() error("phasecont:app:noModel", ...
                    "There is no model to save. Click Check first."));
                return
            end
            [f, d] = app.Studio.PutFile("*.ode", "Save model", "model.ode");
            app.toFront();
            if isequal(f, 0)
                return
            end
            app.guard(@() app.saveOde(fullfile(d, f)));
        end
    end
end

function key = textShape(source)
% The .ode text without the values of its par, init and x(0) lines. Two
% texts with one key have the same equations and differ only in values. A
% keyword has a name after it: p = a*x and i = a*x are quantities.
lines = strtrim(splitlines(string(source)));
at = ~cellfun(@isempty, regexpi(cellstr(lines), ...
    '^((p|par|param|params|parameter|i|in|init)\s+[A-Za-z_]|[A-Za-z_]\w*\(0\)\s*=)', "once"));
lines(at) = regexprep(lines(at), '=\s*[^\s,;]+', '=');
key = strjoin(lines, newline);
end

function pointerBack(fig, was)
if isvalid(fig)
    fig.Pointer = was;
end
end

function index = mapIndex(lines)
% The index, t or n, of the first equation in LINES that is written as a
% map, x(t+1) = ...; "" when none is.
index = "";
for line = reshape(string(lines), 1, [])
    tok = regexp(line, '^\s*\w+\s*\(\s*([tn])\s*\+\s*1\s*\)\s*=', "tokens", "once", "ignorecase");
    if ~isempty(tok)
        index = lower(string(tok{1}));
        return
    end
end
end

function tf = definedNames(lines, names)
% Which of NAMES a line name = ... of LINES defines. Names ignore case, and
% a line after done is not read.
tf = false(size(names));
for line = reshape(phasecont.internal.plainEquations(lines), 1, [])
    if ~isempty(regexpi(line, '^\s*d(one)?\s*(#.*)?$', "once"))
        break
    end
    tok = regexp(line, '^\s*([A-Za-z_]\w*)\s*=', "tokens", "once");
    if ~isempty(tok)
        tf = tf | strcmpi(names, tok{1});
    end
end
end

function text = formulaSentence(names, lines)
% What to write when NAMES are formulas and not variables, from the LINES of
% the Equations box. The text goes on from "In " or "in ".
index = mapIndex(lines);
left = names + "'";
if index ~= ""
    left = names + "(" + index + "+1)";
end
what = " is a formula and not a variable";
if numel(names) > 1
    what = " are formulas and not variables";
end
text = "the Equations box " + strjoin(names, ", ") + what + ". For an equation write " ...
    + strjoin(left + " = ...", ", ") + " there";
% No line says whether the model is a map: name that form too.
if index == "" && all(cellfun(@isempty, regexp(cellstr(phasecont.internal.plainEquations(lines)), ...
        "^\s*([A-Za-z_]\w*'|d[A-Za-z_]\w*\s*/\s*dt)\s*=", "once", "ignorecase")))
    text = text + ", or " + strjoin(names + "(t+1) = ...", ", ") + " for a map";
end
text = text + ".";
end

function d = emptyDiagnostics()
d = repmat(struct("Line", NaN, "Column", NaN, "Message", "", "Id", ""), 0, 1);
end

function tf = hasValue(data)
% True when a table of the Table tab holds more than blank cells.
tf = false;
if ~iscell(data)
    data = table2cell(data);
end
for k = 1:numel(data)
    v = data{k};
    if isnumeric(v)
        tf = tf || any(isfinite(v(:)));
    else
        tf = tf || any(strtrim(string(v)) ~= "");
    end
end
end

function place(component, row, col)
% Put a component in a grid cell or a span of cells.
component.Layout.Row = row;
component.Layout.Column = col;
end

function c = textLines(text)
% Lines of text as the cell array of char that a text area takes.
text = text(:);
if isempty(text)
    c = {''};
    return
end
lines = splitlines(join(text, newline));
c = cellstr(lines);
end

function text = unbracket(text)
% An answer of the dialog without the [ ] around it, as a matrix is typed.
text = strtrim(string(text));
% A column written as [1 0]' is taken as well.
in = regexp(text, '^\[(.*)\]\.?''?$', "tokens", "once");
if ~isempty(in)
    text = strtrim(replace(string(in{1}), ";", ","));
end
end

function said = shortFields(message, file, given)
% The fields of the dialog of Open file that hold fewer values than the
% function of FILE reads, from the MESSAGE of the import; "" when MESSAGE
% says something else. GIVEN counts the initial values, the state names and
% the parameters that were given.
said = "";
tok = regexp(message, '`([A-Za-z]\w*)\((\d+)\)` is (?:past the|read, but only)', "tokens", "once");
if isempty(tok)
    return
end
code = withoutComments(splitlines(phasecont.internal.readText(file)));
% The entry function is the first one. Its own functions further down have
% names of their own, so only its lines are read.
heads = find(~cellfun(@isempty, regexp(cellstr(code), '^\s*function\>', "once")));
if isempty(heads)
    return
end
last = numel(code);
if numel(heads) > 1
    last = heads(2) - 1;
end
line = regexp(message, '\(line (\d+)', "tokens", "once");
if ~isempty(line) && (str2double(line{1}) < heads(1) || str2double(line{1}) > last)
    return
end
code = strjoin(code(heads(1):last), newline);
args = regexp(code, '(?<![\w])function\s[^\n(]*\(([^)]*)\)', "tokens", "once");
if isempty(args)
    return
end
args = strtrim(split(string(args{1}), ","));
% The second argument is the state, the third the parameters.
read = [0 0];
atLeast = ["" ""];
for k = 1:min(2, numel(args) - 1)
    name = char(args(k + 1));
    n = str2double(string(regexp(code, ['(?<![\w.])' name '\((\d+)\)'], "tokens")));
    read(k) = max([n(:); 0]);
    if string(tok{1}) == args(k + 1)
        read(k) = max(read(k), str2double(tok{2}));
    end
    % An index that is no number can read further than the numbers say.
    used = regexp(code, ['(?<![\w.])' name '\((?!\d+\))'], "once");
    if ~isempty(used)
        atLeast(k) = "at least ";
    end
end
if ~any(string(tok{1}) == args(2:min(3, numel(args))))
    return
end
field = ["Initial values" "State names" "Parameters"];
one = ["value" "name" "value"];
need = [read(1) read(1) read(2)];
least = [atLeast(1) atLeast(1) atLeast(2)];
how = ["Give one value per state." ...
    "Give one name per state, or leave the field empty." ...
    "Give them as name = value, name = value, in the order the function reads them."];
for k = 1:3
    % No state names at all is fine.
    if given(k) >= need(k) || (k == 2 && given(k) == 0)
        continue
    end
    what = one(k);
    if given(k) ~= 1
        what = what + "s";
    end
    said = strtrim(said + " " + field(k) + " holds " + given(k) + " " + what ...
        + " and the function reads " + least(k) + need(k) + ". " + how(k));
end
end

function code = withoutComments(code)
% The lines CODE of a .m file without their comments, the lines and the
% blocks between %{ and %}; a line keeps its number.
depth = 0;
for k = 1:numel(code)
    mark = strtrim(code(k));
    depth = depth + (mark == "%{");
    if depth > 0
        depth = depth - (mark == "%}");
        code(k) = "";
    end
end
% Text after ... is a comment too.
code = regexprep(code, '(%|\.\.\.).*$', '');
end

function w = splitWords(text)
% Words separated by blanks or commas, as a string column. Empty text gives
% no words.
text = strtrim(string(text));
if text == ""
    w = strings(0, 1);
    return
end
w = split(text, [" ", ","]);
w = w(w ~= "");
w = w(:);
end

function [eq, typed] = liftInitialValues(eq)
% The initial values that are written with the equations: an init line (also
% i and ic) and a line of x(0) = value. Those lines are left empty, so the
% line numbers of the rest do not move, and TYPED holds their names, values
% and lines. A line after done is not read, as in a .ode file.
names = strings(0, 1);
values = zeros(0, 1);
at = zeros(0, 1);
for k = 1:numel(eq)
    if ~isempty(regexpi(eq(k), '^\s*d(one)?\s*(#.*)?$', 'once'))
        break
    end
    % XPP takes any word that starts with i for init.
    rest = regexpi(eq(k), '^\s*i[A-Za-z_]*\s+([A-Za-z_].*)$', "tokens", "once");
    if ~isempty(rest)
        if ~isempty(regexp(rest, '[A-Za-z_]\w*\s*\(\s*0\s*\)\s*=', "once"))
            phasecont.internal.displayError("phasecont:app:badAssignment", ...
                "Equations, line %d: on an init line write x = value, without (0).", k);
        end
        [n, v] = phasecont.internal.readAssignments(rest, "Equations", false, k);
    elseif ~isempty(regexp(eq(k), '^\s*[A-Za-z_]\w*\s*\(\s*0\s*\)\s*=', "once"))
        [n, v] = phasecont.internal.readAssignments(eq(k), "Equations", true, k);
    else
        continue
    end
    names = [names; n]; %#ok<AGROW>
    values = [values; v]; %#ok<AGROW>
    at = [at; repmat(k, numel(n), 1)]; %#ok<AGROW>
    eq(k) = "";
end
typed = struct("names", names, "values", values, "lines", at);
end

function ini = addInitialValues(ini, typed)
% INI with the values of the equation lines. Names are matched without case,
% as the engine reads them. The same value twice is one value; two
% different values are a diagnostic, not a choice.
from = strings(numel(fieldnames(ini)), 1);
from(:) = "in the Initial values box";
for k = 1:numel(typed.names)
    names = string(fieldnames(ini));
    same = find(strcmpi(names, typed.names(k)), 1);
    if isempty(same)
        ini.(typed.names(k)) = typed.values(k);
        from(end+1, 1) = "on line " + typed.lines(k); %#ok<AGROW>
    elseif ini.(names(same)) ~= typed.values(k)
        here = sprintf("%g", typed.values(k));
        there = sprintf("%g", ini.(names(same)));
        if here == there
            % They differ after the digits that %g shows.
            here = sprintf("%.17g", typed.values(k));
            there = sprintf("%.17g", ini.(names(same)));
        end
        error("phasecont:model:ambiguousInit", ...
            "Equations, line %d: %s has two initial values, %s here and %s %s. Keep one.", ...
            typed.lines(k), typed.names(k), here, there, from(same));
    end
end
end

function hint = spellingHint(lines, d, par)
% What to type instead of a spelling that the .ode form does not have and that
% has no single meaning, for the diagnostic D of the Equations tab; else "".
hint = "";
line = "";
if d.Line >= 1 && d.Line <= numel(lines)
    line = lines(d.Line);
end
if twoEquations(lines, d)
    hint = "Put each equation on a line of its own.";
    return
end
second = regexp(line, '^\s*([A-Za-z_]\w*)''''', "tokens", "once");
state = regexp(d.Message, '^`(\w+)` is a state, not a function$', "tokens", "once");
undeclared = regexp(d.Message, '^`(\w+)` is not declared$', "tokens", "once");
twice = regexp(d.Message, '^`(\w+)` is declared twice; it is already a state$', "tokens", "once");
declared = regexp(d.Message, '^`(\w+)` is declared twice', "tokens", "once");
if ~isempty(declared)
    names = regexp(strjoin(regexprep([lines; par], '[%#].*$', ''), newline), ...
        "(?<![A-Za-z0-9_])" + declared{1} + "(?![A-Za-z0-9_])", "match", "ignorecase");
    if numel(unique(string(names))) > 1
        hint = "Names are not case sensitive: " ...
            + strjoin(unique(string(names), "stable"), " and ") + " are one name.";
        return
    end
end
derivative = regexp(line, '^\s*d\^?2([A-Za-z_]\w*)\s*/\s*dt\^?2', "tokens", "once");
constant = regexp(d.Message, '^`(\w+)` is a parameter, not a function$', "tokens", "once");
called = regexp(d.Message, '^function `(\w+)` is not declared$', "tokens", "once");
if ~isempty(called) && any(called{1} == ["arctan" "arcsin" "arccos"])
    hint = "Write a" + extractAfter(string(called{1}), "arc") + "(...).";
    return
end
if ~isempty(derivative)
    hint = "Write a second derivative as two equations: " + derivative{1} ...
        + "' = v and v' = ...";
    return
end
if contains(d.Message, "`|`")
    hint = "For an absolute value write abs(x).";
    return
end
if ~isempty(regexp(line, '^\s*with\s+[A-Za-z_]\w*\s*=', "once"))
    hint = "Write the value in the Parameters box, without the word with.";
    return
end
if ~isempty(twice)
    value = regexp(line, "^\s*" + twice{1} + "\s*=\s*([-+]?[\d.]+([eE][-+]?\d+)?)\s*;?\s*$", ...
        "tokens", "once");
    if ~isempty(value)
        hint = "For an initial value write " + twice{1} + "(0) = " + value{1} + ".";
        return
    end
end
if ~isempty(state) || ~isempty(constant) || ~isempty(called)
    hint = productHint(line, [state constant called], isempty(called));
    if hint ~= ""
        return
    end
end
if ~isempty(undeclared)
    hint = undeclaredHint(lines, line, string(undeclared(1)), par);
    if hint ~= ""
        return
    end
end
if ~isempty(second)
    name = second(1);
    hint = "Write a second derivative as two equations: " + name ...
        + "' = v and v' = ...";
elseif ~isempty(regexp(line, '\(\s*n\s*\+\s*1\s*\)\s*=', "once"))
    hint = "Write a map as x(t+1) = ..., with x alone on the right.";
elseif ~isempty(state)
    name = state(1);
    hint = "Write " + name + " alone for its value now.";
    if ~isempty(regexp(line, "(?<![A-Za-z0-9_])" + name + "\s*\(\s*t\s*-", "once"))
        hint = "For " + name + " at an earlier time write delay(" + name ...
            + ", tau), with tau the delay.";
    end
elseif ~isempty(undeclared) && any(~cellfun(@isempty, regexpi(cellstr(lines), ...
        '^\s*' + string(undeclared(1)) + '_?dot\s*=', "once")))
    name = string(undeclared(1));
    word = regexpi(strjoin(lines, newline), ...
        "(?<![A-Za-z0-9_])" + name + "_?dot(?=\s*=)", "match", "once");
    hint = "`" + word + " = ...` names a quantity of its own. For the " ...
        + "derivative of " + name + " write " + name + "' = ... (or d" + name ...
        + "/dt = ...).";
elseif contains(d.Message, "unexpected character")
    if contains(line, [string(char(178)) string(char(179))])
        hint = "Write a power with ^, such as x^2.";
    elseif contains(line, [string(char(8216)) string(char(8217)) string(char(8242))])
        hint = "Type the straight apostrophe ' for a derivative, such as x' = ...";
    elseif contains(line, string(char((8208:8213).')))
        hint = "That is a dash, not a minus: type a plain -.";
    elseif contains(line, string(char([160 8192:8203 8239 65279].')))
        hint = "An invisible or non-breaking space came with the paste: delete " ...
            + "it and type a plain blank.";
    elseif contains(line, string(char([8727 8901].')))
        hint = "To multiply type * for times.";
    elseif any(isstrprop(char(line), 'alpha') & char(line) > 127)
        hint = "A name takes only a to z, digits and _: spell a Greek " ...
            + "letter, as in alpha.";
    else
        hint = "Write the equation with plain characters: letters, digits, " ...
            + "+ - * / ^ and ( ).";
    end
end
end

function tf = twoEquations(lines, d)
% True when the line of the diagnostic D holds two equations, x' = ... y' = ...
tf = false;
if d.Line >= 1 && d.Line <= numel(lines)
    left = "([A-Za-z_]\w*'|d[A-Za-z_]\w*\s*/\s*dt)\s*=";
    tf = ~isempty(regexp(regexprep(lines(d.Line), '#.*$', ''), ...
        "^\s*" + left + ".*?[\s,;]" + left, "once"));
end
end

function hint = blankHint(first, second)
% What to do about the blank between the words FIRST and SECOND.
if strcmpi(second, "if") || strcmpi(first, "if")
    hint = "Write a condition as if(x>0)then(a)else(b).";
elseif any(strcmpi(["then" "else" "and" "or" "not" "for" "when" "where" "with"], second))
    hint = "Remove the word " + second + ".";
else
    hint = "To multiply write " + first + "*" + second + ".";
end
end

function hint = productHint(line, name, declared)
% r(1 - r^2) is meant as a product: what to write in place of NAME(...) on
% LINE; "" when the argument is a time or a plain number, as in x(t - 1) and
% x(1). A name that is not declared is a product only when the argument holds
% an operator, as in a(1 - x).
name = string(name);
hint = "";
[at, from] = regexp(line, "(?<![A-Za-z0-9_])" + name + "\s*\(", "start", "end", "once");
if isempty(at)
    return
end
text = char(line);
depth = 1;
last = from;
while depth > 0 && last < numel(text)
    last = last + 1;
    depth = depth + (text(last) == '(') - (text(last) == ')');
end
inside = strtrim(string(text(from+1:last-1)));
if ~isempty(regexp(inside, '^(t(\s*[-+].*)?|[-+]?[\d.]+([eE][-+]?\d+)?)$', "once"))
    return
end
if ~declared && isempty(regexp(inside, '[-+*/^]', "once"))
    return
end
if declared
    hint = "To multiply write " + name + "*(...). " + name + " alone is its value now.";
else
    % heaviside(x - 1) is a function that is not there, a(1 - x) a product.
    hint = "If you mean a product, write " + name + "*(...).";
end
end

function hint = undeclaredHint(lines, line, name, par)
% A hint for a name that is not declared because of how LINE is written; "".
% PAR holds the lines of the Parameters box.
hint = "";
if name == "e" && ~isempty(regexp(line, '(?<![A-Za-z0-9_])e\s*(\^|\*\*)', "once"))
    hint = "For e to a power write exp(...), such as exp(-x).";
    return
end
if ~isempty(regexp(line, "[,;]\s*(d\s*)?" + name + "(\s*'|\s*/\s*dt)\s*=", "once"))
    hint = "Put each equation on a line of its own.";
    return
end
% rx with the parameter r and the variable x is meant as r*x.
params = regexp(strjoin(regexprep(par, '[%#].*$', ''), newline), ...
    '[A-Za-z_]\w*(?=\s*=)', "match");
states = strings(1, 0);
for k = 1:numel(lines)
    % One line at a time, and no group inside a group, whose text regexp
    % does not return.
    tok = regexp(lines(k), "^\s*([A-Za-z_]\w*)'\s*=|^\s*d([A-Za-z_]\w*)\s*/\s*dt\s*=", ...
        "tokens", "once");
    states = [states reshape(string(tok), 1, [])]; %#ok<AGROW>
end
declared = [states(:); reshape(string(params), [], 1)];
for k = 1:strlength(name) - 1
    first = extractBefore(name, k + 1);
    rest = extractAfter(name, k);
    if any(first == ["sin" "cos" "tan" "exp" "log" "sqrt" "abs" "sinh" "cosh" "tanh" "ln"]) ...
            && any(strcmpi(declared, rest))
        hint = "To call the function write " + first + "(" + rest + ").";
        return
    end
    if any(strcmpi(declared, first)) && any(strcmpi(declared, rest))
        hint = "To multiply write " + first + "*" + rest + ".";
        return
    end
end
end

function note = constantNote(lines, variables)
% A line a = 1 on the Equations tab makes a fixed quantity, as in a .ode
% file: no slider and no diagram. x0 = 1 is no initial value. Say both.
note = "";
fixed = strings(1, 0);
% Without % comments and a ; at the end of a line, as the build reads them.
lines = phasecont.internal.plainEquations(lines);
code = regexprep(reshape(lines, 1, []), '#.*$', '');
for line = reshape(string(lines), 1, [])
    if ~isempty(regexpi(line, '^\s*d(one)?\s*(#.*)?$', "once"))
        break
    end
    tok = regexp(line, ...
        '^\s*([A-Za-z_]\w*)\s*=\s*([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)\s*;?\s*(?:#.*)?$', ...
        "tokens", "once");
    if isempty(tok)
        continue
    end
    name = string(tok{1});
    of = find(strcmpi(variables + "0", name), 1);
    % x0 that another line reads is a constant of the model.
    reads = nnz(~cellfun(@isempty, regexpi(cellstr(code), ...
        "(?<![A-Za-z0-9_])" + name + "(?![A-Za-z0-9_])", "once")));
    if isempty(of) || reads > 1
        fixed(end+1) = name; %#ok<AGROW>
    else
        note = note + " For an initial value of " + variables(of) + " write " ...
            + variables(of) + "(0) = " + string(tok{2}) + ".";
    end
end
if isscalar(fixed)
    note = note + " " + fixed + " is a fixed constant; put it in Parameters to get a slider.";
elseif ~isempty(fixed)
    note = note + " " + strjoin(fixed, ", ") ...
        + " are fixed constants; put them in Parameters to get sliders.";
end
end

function note = formulaNote(lines, variables)
% A line y = -4*x on the Equations tab is a formula: y is no variable. Name
% such lines, and say what an equation looks like. A line with a number
% alone is the business of constantNote.
note = "";
names = strings(1, 0);
plain = phasecont.internal.plainEquations(lines);
for line = reshape(string(plain), 1, [])
    if ~isempty(regexpi(line, '^\s*d(one)?\s*(#.*)?$', "once"))
        break
    end
    tok = regexp(line, '^\s*([A-Za-z_]\w*)\s*=\s*(.*)$', "tokens", "once");
    if isempty(tok) || any(strcmpi(variables, tok{1})) || ~isempty(regexp(tok{2}, ...
            '^[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?\s*;?\s*(?:#.*)?$', "once"))
        continue
    end
    names(end+1) = string(tok{1}); %#ok<AGROW>
end
if ~isempty(names)
    note = " In " + formulaSentence(names, lines);
end
end

function note = caseNote(names, declared)
% Names ignore case, so R in a formula is the variable r: say so when a name
% of the model is spelled in two ways.
note = "";
for name = reshape(declared, 1, [])
    spelled = names(strcmpi(names, name));
    if numel(spelled) > 1
        note = note + " " + strjoin(spelled, " and ") ...
            + " are the same name (case is ignored).";
    end
end
end

function [d, hint] = putNotes(d, hint, heads, notes)
% Each note after its message, ahead of the hint that followed it, and ahead
% of the hint under the list. The hint for a value at an earlier time says
% what the note of the engine says, so that note is left out.
for k = find(contains(string({d.Message}), " at an earlier time write delay("))
    parts = split(notes(k), ". ");
    parts(startsWith(parts, "For a delayed value write `delay(")) = [];
    notes(k) = strjoin(parts, ". ");
end
for k = find(notes.' ~= "")
    if startsWith(d(k).Message, heads(k))
        d(k).Message = heads(k) + ". " + notes(k) + extractAfter(d(k).Message, strlength(heads(k)));
    else
        d(k).Message = d(k).Message + ". " + notes(k);
    end
end
if hint ~= "" && any(notes ~= "")
    hint = join(unique(notes(notes ~= ""), "stable"), ". ") + ". " + hint;
end
end

function d = warningsOf(m)
% The warnings of the parser as diagnostics. They do not stop the model. A
% delay model runs here, so the note that it needs the command line is left
% out, as in Model.
d = emptyDiagnostics();
for k = 1:numel(m.Diagnostics)
    e = m.Diagnostics(k);
    if string(e.severity) ~= "warning" || (m.IsDelay && string(e.code) == "ODE0054")
        continue
    end
    d(end+1, 1) = struct("Line", double(e.line), "Column", double(e.col), ...
        "Message", "Warning: " + phasecont.internal.diagnosticText(e), ...
        "Id", "phasecont:model:parseWarning"); %#ok<AGROW>
end
end

function a = appendedLines(eq, par, ini)
% Where the par and init lines go in the .ode text of the equation lines, as
% odeText puts them (in front of done, else at the end): the first of them
% and the number of par and init lines, each holding eight entries.
lines = splitlines(join(eq, newline));
if lines(end) == ""
    lines(end) = [];
end
at = find(~cellfun(@isempty, regexpi(cellstr(lines), ...
    '^\s*d(one)?\s*(#.*)?$', 'once')), 1);
if isempty(at)
    at = numel(lines) + 1;
end
a = [at, ceil(numel(fieldnames(par)) / 8), ceil(numel(fieldnames(ini)) / 8)];
end

function s = parseAssignments(lines, label)
% A struct from the lines of a value box. readAssignments reads the form of
% the entries and their constant arithmetic; a name is listed once.
[names, values] = phasecont.internal.readAssignments(lines, label, ...
    label == "Initial values");
s = struct();
for k = 1:numel(names)
    % An initial value belongs to a variable, and those differ in case only
    % in one of them.
    if isfield(s, names(k)) || (label == "Initial values" && any(strcmpi(fieldnames(s), names(k))))
        error("phasecont:model:duplicateName", ...
            "%s: the name %s is listed more than once.", label, names(k));
    end
    s.(names(k)) = values(k);
end
end

function [t, rows] = tableFrom(data, vars, numeric)
% A table of the rows of a uitable. A row with every cell empty is dropped.
% An empty text cell is "" and an empty number is NaN. ROWS holds the uitable
% row of each row that was kept.
if isempty(data)
    data = cell(0, numel(vars));
end
keep = true(size(data, 1), 1);
for r = 1:size(data, 1)
    keep(r) = ~all(cellfun(@isBlank, data(r, :)));
end
rows = find(keep);
data = data(keep, :);
cols = cell(1, numel(vars));
for k = 1:numel(vars)
    if numeric(k)
        col = nan(size(data, 1), 1);
        for r = 1:size(data, 1)
            if ~isempty(data{r, k})
                col(r) = double(data{r, k});
            end
        end
    else
        col = strings(size(data, 1), 1);
        for r = 1:size(data, 1)
            if ~isempty(data{r, k})
                col(r) = string(data{r, k});
            end
        end
    end
    cols{k} = col;
end
t = table(cols{:}, VariableNames = cellstr(vars));
end

function tf = isBlank(v)
tf = isempty(v) || ((ischar(v) || isstring(v)) && strtrim(string(v)) == "") ...
    || (isnumeric(v) && isscalar(v) && isnan(v));
end

function data = tableData(t, vars, label)
% The cell array a uitable takes, from a table with the columns VARS. The
% columns after Name and the first value column are optional.
have = string(t.Properties.VariableNames);
need = vars(1:min(2, numel(vars)));
absent = need(~ismember(need, have));
if ~isempty(absent)
    error("phasecont:model:badTable", "%s table needs the column %s.", ...
        label, join(absent, ", "));
end
use = vars(ismember(vars, have));
data = cell(height(t), numel(vars));
for k = 1:numel(vars)
    if ~ismember(vars(k), use)
        for r = 1:height(t)
            data{r, k} = defaultCell(vars(k));
        end
        continue
    end
    col = t.(vars(k));
    for r = 1:height(t)
        if iscell(col)
            v = col{r};
        else
            v = col(r);
        end
        if isstring(v) || iscategorical(v)
            v = char(string(v));
        elseif ischar(v)
            v = char(v);
        elseif isnumeric(v) || islogical(v)
            v = double(v);
            if isscalar(v) && isnan(v)
                v = [];    % a NaN cell means "no value"; show it blank
            end
        end
        data{r, k} = v;
    end
end
end

function v = defaultCell(var)
% An empty cell of the column's kind: [] for Init and Value, '' otherwise.
if any(var == ["Init" "Value"])
    v = [];
else
    v = '';
end
end
