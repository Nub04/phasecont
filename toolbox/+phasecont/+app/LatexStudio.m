classdef LatexStudio < handle
    % A window for writing a LaTeX document with PhaseCont figures and tables.
    %
    %   app = phasecont.app.LatexStudio
    %   app = phasecont.app.LatexStudio(Visible = "off")
    %   app = phasecont.app.LatexStudio(Executable = "C:\texlive\bin\latexmk.exe")
    %   app = phasecont.app.LatexStudio(Timeout = 60)
    %
    % The editor on the left holds a whole LaTeX document. Insert figure and
    % Insert table add the LaTeX of a Branch from the base workspace, as a
    % pgfplots figure or a booktabs table of its special points, just before
    % the last \end{document} (at the end when there is none). The figure
    % always writes its points into the document, so one file compiles
    % alone. A new window starts with an article that loads pgfplots and
    % booktabs.
    %
    % Digits, the number of significant digits of every number that Insert
    % writes, has no default. Leave it empty and an Insert raises
    % phasecont:latex:missingDigits.
    %
    % Compile runs phasecont.latex.build on the editor text, so it needs
    % latexmk from TeX Live or MiKTeX on the system path, or Executable. The
    % window blocks while latexmk runs. By default there is no time limit,
    % so a document that never ends blocks it until you press Ctrl-C in the
    % MATLAB window; Timeout sets a limit in seconds. The right side shows the result of the last compile. The Errors tab lists each TeX error with its line,
    % and selecting one shows the lines of the document around it. The Log
    % tab holds the TeX log. Open PDF hands the file to the system viewer;
    % there is no preview inside the window. The build folder goes when the
    % window closes, so Save PDF keeps a copy of the PDF where you say.
    %
    % Methods
    %   newDocument, setSource, setDigits, openFile, saveFile, insertModel,
    %   insertFigure, insertTable, insertDiagramFigure, insertDiagramTable,
    %   compile, selectError, openPdf, refreshDiagram, refreshBranches, delete
    %
    % Options of the command: Visible, Executable, Timeout, and Opener, a
    % function handle that Open PDF calls with the path of the PDF.
    %
    % Properties (read only)
    %   Source, Digits, Result, File, Status, Figure
    %
    % File is the file that Save writes: the one that Open or Save last
    % used, or the one that an export of the window put into the editor.
    % The line under the status names it. The buttons New and Open and the
    % closing of the window ask before text that is not saved goes; the
    % methods do not ask.
    %
    % Result is the struct of phasecont.latex.build (Ok, Pdf, Folder, Log,
    % Errors, Command, TimedOut) for the last Compile. Digits is NaN while
    % the field is empty or is not a number.

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (Dependent, SetAccess = private)
        % The text of the editor.
        Source (1,1) string
        % The number in the Digits field, NaN when it has none.
        Digits (1,1) double
    end

    properties (SetAccess = private)
        % The result of the last Compile.
        Result (1,1) struct = struct("Ok", false, "Pdf", "", "Folder", "", ...
            "Log", "", "Errors", repmat(struct("File", "", "Line", 0, ...
            "Message", ""), 0, 1), "Command", "", "TimedOut", false)
        % The file that Open, Save or an export last used, or "".
        File (1,1) string = ""
        Status (1,1) string = ""
    end

    properties (Dependent, SetAccess = private)
        % The uifigure of the Studio window.
        Figure
    end

    properties (Access = private, Transient)
        Ui (1,1) struct = struct()
        % The Studio window that holds the studio, and whether the studio
        % made it (the command phasecont.app.LatexStudio does).
        Studio = []
        OwnsStudio (1,1) logical = false
        Executable (1,1) string = ""
        Timeout (1,1) double = Inf
        Opener = []
        % The document text that the last Compile read.
        CompiledSource (1,1) string = ""
        % The build folders that Compile got back from latex.build in this
        % session and has not removed yet.
        Made (1,:) string = string.empty(1, 0)
        % The text that was last read, saved or started, and whether a key
        % was typed since then (the Value of a text area changes only when
        % it loses the focus).
        Saved (1,1) string = ""
        Typed (1,1) logical = false
    end

    methods
        function set.File(app, file)
            app.File = file;
            app.showFile();
        end

        function f = get.Figure(app)
            if isempty(app.Studio) || ~isvalid(app.Studio)
                f = [];
            else
                f = app.Studio.Figure;
            end
        end

        function app = LatexStudio(options)
            % APP = LatexStudio opens a phasecont.app.Studio with the LaTeX
            % panel live and shown. Visible = "off" builds the window without
            % showing it. Studio is for the Studio itself, which builds its
            % own LaTeX panel into its window. Executable is the path of latexmk, and
            % Opener is a function handle that takes the PDF path, both for
            % tests and for a TeX install that is not on the path. Timeout is
            % the number of seconds that one Compile may take, Inf for no
            % limit.
            arguments
                options.Visible (1,1) string {mustBeMember(options.Visible, ["on" "off"])} = "on"
                options.Executable (1,1) string = ""
                options.Timeout (1,1) double {mustBePositive} = Inf
                options.Opener = []
                options.Studio = []
            end
            app.Mark = phasecont.internal.sessionMark();
            if ~isempty(options.Opener) && ~isa(options.Opener, "function_handle")
                error("phasecont:app:badOpener", ...
                    "Opener must be a function handle that takes the PDF path.");
            end
            app.Executable = options.Executable;
            app.Timeout = options.Timeout;
            if isempty(options.Opener)
                app.Opener = @defaultOpener;
            else
                app.Opener = options.Opener;
            end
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
            if app.OwnsStudio
                st.show("LaTeX");
            end
            app.newDocument();
            app.refreshBranches();
            app.refreshDiagram();
            app.setStatus("Set Digits, then insert a figure or a table, or click Compile.");
        end

        function s = get.Source(app)
            s = join(string(app.Ui.Src.Value(:)), newline);
        end

        function d = get.Digits(app)
            text = strtrim(string(app.Ui.Digits.Value));
            d = str2double(text);
            if contains(text, ",")
                d = NaN;    % str2double reads 1,5 as 15
            end
        end

        function newDocument(app)
            % NEWDOCUMENT(APP) replaces the text with an empty article that
            % loads pgfplots and booktabs.
            arguments
                app (1,1) phasecont.app.LatexStudio
            end
            app.Ui.Src.Value = textLines(templateText());
            app.File = "";
            app.keepSaved();
            app.setStatus("New document.");
        end

        function setSource(app, text)
            % SETSOURCE(APP, TEXT) replaces the text of the editor. TEXT is
            % a string, or a string array with one line per entry.
            arguments
                app (1,1) phasecont.app.LatexStudio
                text string {mustBeNonmissing}
            end
            app.Ui.Src.Value = textLines(text);
        end

        function setDigits(app, n)
            % SETDIGITS(APP, N) sets the Digits field. The range 1 to 17 is
            % checked when a figure or a table is inserted. NaN raises
            % phasecont:latex:badDigits.
            arguments
                app (1,1) phasecont.app.LatexStudio
                n (1,1) double
            end
            if isnan(n)
                error("phasecont:latex:badDigits", ...
                    "Digits must be a whole number from 1 to 17, not NaN.");
            end
            app.Ui.Digits.Value = char(string(n));
        end

        function openFile(app, file)
            % OPENFILE(APP, FILE) reads a UTF-8 .tex file into the editor.
            arguments
                app (1,1) phasecont.app.LatexStudio
                file (1,1) string
            end
            if ~isfile(file)
                error("phasecont:app:openFailed", "Cannot read %s.", file);
            end
            text = phasecont.internal.readText(file, KeepBom=true);
            app.Ui.Src.Value = textLines(text);
            app.File = file;
            app.keepSaved();
            app.setStatus("Opened " + file);
        end

        function saveFile(app, file)
            % SAVEFILE(APP, FILE) writes the editor text as UTF-8.
            arguments
                app (1,1) phasecont.app.LatexStudio
                file (1,1) string
            end
            fid = fopen(file, "w", "n", "UTF-8");
            if fid < 0
                error("phasecont:app:saveFailed", "Cannot write %s.", file);
            end
            closer = onCleanup(@() fclose(fid));
            fprintf(fid, "%s", char(app.Source));
            clear closer
            app.File = file;
            app.keepSaved();
            app.setStatus("Saved " + file);
        end

        function insertFigure(app, br, options)
            % INSERTFIGURE(APP, BR) adds the pgfplots figure of the Branch
            % BR before the last \end{document}. Var, Color and Title are
            % the options of phasecont.latex.figureFromBranch. The Digits
            % field must hold a number.
            arguments
                app (1,1) phasecont.app.LatexStudio
                br (1,1) phasecont.Branch
                options.Var = []
                options.Color (1,1) string = "#000000"
                options.Title (1,1) string = ""
            end
            fig = phasecont.latex.figureFromBranch(br, Var = options.Var, ...
                Color = options.Color, Title = options.Title);
            r = phasecont.latex.pgfplots(fig, Digits = app.digitsValue());
            app.insertText(r.Tex);
            app.setStatus("Inserted a figure.");
        end

        function insertTable(app, source)
            % INSERTTABLE(APP, SOURCE) adds the table of special points of
            % SOURCE before the last \end{document}. SOURCE is a Branch or
            % the struct that phasecont.latex.specialTable takes. The
            % Digits field must hold a number.
            arguments
                app (1,1) phasecont.app.LatexStudio
                source (1,1)
            end
            r = phasecont.latex.specialTable(source, Digits = app.digitsValue());
            app.insertText(r.Tex);
            app.setStatus("Inserted a table.");
        end

        function insertDiagramFigure(app, k, options)
            % INSERTDIAGRAMFIGURE(APP, K) adds the pgfplots figure of branch K
            % of the diagram (the Run panel of the window). Var is the
            % variable of an EP or LC branch; it defaults to the y axis of
            % the diagram, and a diagram that shows the norm needs Var. A
            % curve takes no Var. The Digits field must hold a number. K = -1
            % draws every branch that goes into one figure with the last one.
            arguments
                app (1,1) phasecont.app.LatexStudio
                k (1,1) double {mustBeInteger}
                options.Var = []
            end
            if k == -1
                app.insertAllFigure(options.Var);
                return
            end
            br = app.diagramBranch(k);
            var = phasecont.app.LatexStudio.varFor(app.Studio, br, options.Var);
            app.insertFigure(br, Var = var);
        end

        function insertDiagramTable(app, k)
            % INSERTDIAGRAMTABLE(APP, K) adds the table of special points of
            % branch K of the diagram (K = -1: a table for each branch of
            % the figure of all branches). A branch without special points
            % raises phasecont:latex:emptyTable.
            arguments
                app (1,1) phasecont.app.LatexStudio
                k (1,1) double {mustBeInteger}
            end
            if k == -1
                app.insertAllTables();
                return
            end
            br = app.diagramBranch(k);
            % Without Digits, insertTable says that first.
            if isempty(br.Specials) && ~isnan(app.digitsValue())
                error("phasecont:latex:emptyTable", ...
                    "This branch has no special points to list. Pick another branch in Diagram.");
            end
            app.insertTable(br);
        end

        function insertModel(app, m)
            % INSERTMODEL(APP, M) adds the source text of the model M in a
            % verbatim block. There is no typeset form of the equations.
            arguments
                app (1,1) phasecont.app.LatexStudio
                m (1,1) phasecont.Model
            end
            [tex, small] = phasecont.app.LatexStudio.modelBlock(m);
            app.insertText(tex);
            said = "Inserted the model source." + small;
            codes = lettersToDeclare(m.Source);
            if ~isempty(codes)
                letters = arrayfun(@letterOf, codes(1:min(end, 8)));
                said = said + " pdflatex may not print " + join(letters, " ") ...
                    + ": replace these in the model, or declare them before \begin{document}.";
            end
            app.setStatus(said);
        end

        function refreshDiagram(app)
            % REFRESHDIAGRAM(APP) lists the branches of the diagram in the
            % Diagram menu. The window calls it when a run ends.
            arguments
                app (1,1) phasecont.app.LatexStudio
            end
            items = {'(no branch in the diagram)'};
            data = {0};
            st = app.Studio;
            if ~isempty(st) && isvalid(st) && ~isempty(st.Runner) && isvalid(st.Runner)
                list = st.Runner.Branches;
                if ~isempty(list)
                    items = cell(1, numel(list));
                    data = cell(1, numel(list));
                    for j = 1:numel(list)
                        b = list{j};
                        word = "points";
                        if size(b.Alpha, 1) == 1
                            word = "point";
                        end
                        items{j} = sprintf('%d: %s in %s, %d %s', j, b.Type, ...
                            char(strjoin(b.Free, ", ")), size(b.Alpha, 1), word);
                        data{j} = j;
                    end
                    in = phasecont.internal.branchesOfOneFigure(list, numel(list));
                    if numel(in) > 1
                        items{end+1} = sprintf('All branches of %s (%d)', ...
                            char(strjoin(list{end}.Free, ", ")), numel(in)); %#ok<AGROW>
                        data{end+1} = -1; %#ok<AGROW>
                    end
                end
            end
            app.Ui.Diagram.ItemsData = {};
            app.Ui.Diagram.Items = items;
            app.Ui.Diagram.ItemsData = data;
        end

        function result = compile(app)
            % RESULT = COMPILE(APP) builds the document with latexmk and
            % shows the outcome. A TeX error is part of RESULT and does not
            % raise, and neither does a run that the Timeout stopped (TimedOut
            % is true). A missing latexmk raises phasecont:latex:engineNotFound.
            arguments
                app (1,1) phasecont.app.LatexStudio
            end
            tex = app.Source;
            if strtrim(tex) == ""
                error("phasecont:app:empty", ...
                    "Nothing to compile. Write or open a document first.");
            end
            app.setStatus("Compiling ...");
            app.setBusy(true);
            idle = onCleanup(@() app.setBusy(false));
            args = {"Timeout", app.Timeout};
            if app.Executable ~= ""
                args = [args, {"Executable", app.Executable}];
            end
            try
                r = phasecont.latex.build(tex, args{:});
            catch err
                if err.identifier ~= "phasecont:latex:engineNotFound"
                    rethrow(err);
                end
                % The text of the script function names an argument that
                % the window does not have.
                what = "Cannot run latexmk. Install TeX Live or MiKTeX, or start";
                if app.Executable ~= ""
                    what = "Cannot run """ + app.Executable + """. Start";
                end
                error("phasecont:latex:engineNotFound", "%s", what ...
                    + " phasecont.app.LatexStudio(Executable = ""path of latexmk""). " ...
                    + "Save still writes the .tex file.");
            end
            clear idle
            if ~isvalid(app)
                % The window was closed while latexmk ran: there is nothing
                % to show the result in, and its folder goes with it.
                if phasecont.app.LatexStudio.mayRemove(string(r.Folder))
                    [~, ~] = rmdir(r.Folder, "s");
                end
                result = r;
                return
            end
            app.Made = [app.Made, string(r.Folder)];
            if r.Ok
                % The new PDF replaces the old one in the window, so the
                % folders of earlier compiles are of no use any more.
                app.removeMade(string(r.Folder));
            end
            app.Result = r;
            app.CompiledSource = tex;
            app.showResult();
            result = r;
        end

        function lines = selectError(app, k)
            % LINES = SELECTERROR(APP, K) selects the K-th error of the last
            % Compile and shows the lines of the document around it. LINES
            % is the text that the window shows, one string per line, with
            % ">" in front of the line that TeX named.
            arguments
                app (1,1) phasecont.app.LatexStudio
                k (1,1) double {mustBeInteger}
            end
            errs = app.Result.Errors;
            if k < 1 || k > numel(errs)
                said = sprintf("There are %d errors", numel(errs));
                if isscalar(errs)
                    said = "There is 1 error";
                end
                error("phasecont:app:noSuchError", "%s, so %d is not one of them.", said, k);
            end
            lines = app.errorContext(errs(k));
            app.Ui.List.Value = app.Ui.List.Items{k};
            app.Ui.Context.Value = textLines(lines);
        end

        function openPdf(app)
            % OPENPDF(APP) opens the PDF of the last Compile in the system
            % viewer. The error phasecont:app:noPdf means there is none.
            arguments
                app (1,1) phasecont.app.LatexStudio
            end
            pdf = app.Result.Pdf;
            if pdf == ""
                error("phasecont:app:noPdf", ...
                    "There is no PDF. Click Compile and fix the errors first.");
            end
            app.Opener(char(pdf));
            app.setStatus("Opened " + pdf);
        end

        function refreshBranches(app)
            % REFRESHBRANCHES(APP) lists the Branch variables of the base
            % workspace in the Branch menu.
            arguments
                app (1,1) phasecont.app.LatexStudio
            end
            vars = evalin("base", "whos");
            keep = false(1, numel(vars));
            for k = 1:numel(vars)
                keep(k) = string(vars(k).class) == "phasecont.Branch" ...
                    && prod(vars(k).size) == 1;
            end
            names = string({vars(keep).name});
            app.Ui.Branch.ItemsData = {};
            if isempty(names)
                app.Ui.Branch.Items = {'(no Branch in the workspace)'};
                app.Ui.Branch.ItemsData = {''};
            else
                app.Ui.Branch.Items = cellstr(names);
                app.Ui.Branch.ItemsData = cellstr(names);
            end
        end

        function delete(app)
            if ~phasecont.internal.sessionMark(app.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            % Close the window when the studio opened it, else take the
            % studio out of the Studio window. Remove the build folders it made.
            app.dropStudio();
            app.removeMade("");
        end
    end

    methods (Hidden)
        function fitBars(app, w, h)
            % fitBars(app, W, H) lays out the two bars for a window of W by H
            % pixels. A bar that does not fit in one row takes two, and in a
            % window that is not tall the list of errors gives up the height
            % they take, so the boxes beside the text stay in sight.
            if ~isfield(app.Ui, "Root") || ~isvalid(app.Ui.Root)
                return
            end
            % The width each bar needs for one row, with a list that can
            % still be read.
            narrow = w < [980 790];
            height = [32 28];
            for k = 1:2
                g = app.Ui.Bars(k);
                second = app.Ui.Second(k);
                if narrow(k)
                    g.ColumnWidth = {"1x"};
                    g.RowHeight = {height(k), height(k)};
                    place(second, 2, 1);
                    height(k) = 2 * height(k) + g.RowSpacing;
                else
                    wide = [460 510];
                    place(second, 1, 2);
                    g.RowHeight = {"1x"};
                    g.ColumnWidth = {"1x", wide(k)};
                end
            end
            % Below the first bar the buttons of the second one share the
            % width, since their fixed widths need more than 540 pixels.
            if narrow(2)
                app.Ui.Second(2).ColumnWidth = {"14x", "13x", "10x", "11x"};
            else
                app.Ui.Second(2).ColumnWidth = {140, 130, 100, 110};
            end
            list = 170;
            if h < 850
                list = 170 - sum(height - [32 28]);
            end
            app.Ui.Root.RowHeight = {height(1), height(2), "1x", list, 36, 18};
        end

        function d = digitsValue(app)
            % The Digits field as a number. An empty field gives NaN, which
            % the render call turns into phasecont:latex:missingDigits.
            text = strtrim(string(app.Ui.Digits.Value));
            if text == ""
                d = NaN;
                return
            end
            d = app.Digits;
            if isnan(d)
                error("phasecont:latex:badDigits", ...
                    "Digits must be a whole number from 1 to 17, not ""%s"".", text);
            end
        end

        function savePdf(app, file)
            % SAVEPDF(APP, FILE) copies the PDF of the last Compile to
            % FILE, the button Save PDF.
            pdf = app.Result.Pdf;
            if pdf == ""
                error("phasecont:app:noPdf", ...
                    "There is no PDF. Click Compile and fix the errors first.");
            end
            [ok, why] = copyfile(pdf, file, "f");
            if ~ok
                error("phasecont:app:saveFailed", "Cannot write %s: %s", file, why);
            end
            app.setStatus("Saved PDF " + file);
        end

        function showExport(app, text, file)
            % SHOWEXPORT(APP, TEXT, FILE) puts the exported document TEXT,
            % just written to FILE, into the editor. FILE becomes the File
            % of the tab, so Save never writes the export over another
            % document.
            app.setSource(text);
            d = dir(file);
            if isscalar(d)
                file = string(fullfile(d.folder, d.name));
            end
            app.File = file;
            app.keepSaved();
        end

        function tf = unsaved(app)
            % True when the editor holds text that is not saved.
            tf = app.Typed || app.Source ~= app.Saved;
        end

        function newAsked(app)
            % The button New: newDocument, after a question when unsaved
            % text would go.
            if app.Studio.mayDiscardText("The LaTeX tab holds text that is not saved. " ...
                    + "Start a new document and discard it?") && isvalid(app)
                app.newDocument();
            end
        end

        function openAsked(app, file)
            % The button Open: openFile, after a question when unsaved text
            % would go.
            if app.Studio.mayDiscardText("The LaTeX tab holds text that is not saved. " ...
                    + "Open the file and discard it?") && isvalid(app)
                app.openFile(file);
            end
        end
    end

    methods (Static, Hidden)
        function lines = template()
            % The lines of the new document: an article that loads pgfplots
            % and booktabs.
            lines = templateText();
        end

        function merged = withBlock(lines, tex)
            % LINES with the text TEX on its own lines before the last
            % \end{document} (at the end when there is none).
            lines = string(lines(:));
            block = splitlines(string(regexprep(char(tex), '\s+$', '')));
            at = find(startsWith(strtrim(lines), "\end{document}"), 1, "last");
            if isempty(at)
                at = numel(lines) + 1;
            end
            merged = [lines(1:at-1); ""; block(:); ""; lines(at:end)];
        end

        function [tex, said, off] = modelBlock(m)
            % The source text of a model (any object with a Source) in a
            % verbatim block. Text that holds the end of the block cannot be
            % written inside it and raises phasecont:latex:badInput.
            % A line longer than the page is set in smaller type: a line of
            % the article of this tab holds 65, 73, 81 and 92 characters in
            % normal, small, footnote and script size (measured with
            % pdflatex). SAID says which size was taken, and names the lines
            % that are too long even then; "" for a block in normal size. OFF
            % is true when a line runs off the page.
            src = string(m.Source);
            if contains(src, "\end{verbatim}")
                error("phasecont:latex:badInput", "%s", ...
                    "The model source holds \end{verbatim}, which a verbatim block cannot contain.");
            end
            if ~endsWith(src, newline)
                src = src + newline;
            end
            tex = "\begin{verbatim}" + newline + src + "\end{verbatim}";
            said = "";
            off = false;
            fit = [65 73 81 92];
            width = strlength(erase(splitlines(src), char(13)));
            longest = max(width);
            if longest > fit(1)
                sizes = ["small" "footnotesize" "scriptsize"];
                k = min([find(longest <= fit(2:end), 1), numel(sizes)]);
                tex = "\begingroup\" + sizes(k) + newline + tex + newline + "\endgroup";
                said = sprintf(" The model source is in smaller type, for a line of %d characters.", longest);
                over = find(width > fit(end));
                off = ~isempty(over);
                if off
                    named = "Line " + over(1);
                    verb = " runs";
                    if numel(over) > 1
                        named = "Lines " + join(string(over(1:end-1)), ", ") + " and " + over(end);
                        verb = " run";
                    end
                    said = " " + named + " of the model source" + verb + " off the page, " ...
                        + "which holds " + fit(end) + " characters. On the Source tab, break it " ...
                        + "with a \ at the end of the first part.";
                end
            end
            tex = "\noindent\textbf{Model source}" + newline + tex;
        end

        function lines = declareLetters(lines, src)
            % LINES with a declaration before \begin{document} for every
            % character of the model source SRC that pdflatex may not print
            % in a verbatim block. A source of plain letters changes
            % nothing. A character without a name here prints as "?" where
            % LaTeX has no definition of its own.
            codes = lettersToDeclare(src);
            if isempty(codes)
                return
            end
            [known, names] = letterNames();
            add = "% Characters of the model source that pdflatex does not print by itself.";
            guarded = strings(0, 1);
            for code = codes
                hex = string(sprintf("%04X", code));
                k = find(known == code, 1);
                if isempty(k)
                    guarded(end+1, 1) = "\expandafter\ifx\csname u8:\detokenize{" ...
                        + letterOf(code) + "}\endcsname\relax\DeclareUnicodeCharacter{" ...
                        + hex + "}{?}\fi"; %#ok<AGROW>
                else
                    add(end+1, 1) = "\DeclareUnicodeCharacter{" + hex + "}{" + names(k) + "}"; %#ok<AGROW>
                end
            end
            if ~isempty(guarded)
                add = [add; "\makeatletter"; guarded; "\makeatother"];
            end
            lines = string(lines(:));
            at = find(startsWith(strtrim(lines), "\begin{document}"), 1);
            lines = [lines(1:at-1); add; lines(at:end)];
        end

        function tex = tableHead(br, k)
            % The line above the table of branch K when a document holds
            % the tables of several branches.
            tex = sprintf("\\noindent Special points of branch %d (%s in %s).\\par", ...
                k, br.Type, strjoin(replace(br.Free, "_", "\_"), ", "));
        end

        function var = varFor(st, br, override)
            % The Var of figureFromBranch for branch BR: none for a curve,
            % OVERRIDE when given, else the y variable of the diagram. A
            % diagram that shows the norm has no variable to use.
            if ~any(br.Type == ["EP" "LC"])
                var = [];
                return
            end
            if ~isempty(override)
                var = override;
                return
            end
            y = "";
            if ~isempty(st) && isvalid(st) && ~isempty(st.Runner) && isvalid(st.Runner)
                y = st.Runner.YAxis;
            end
            if ~any(y == st.Model.Variables)
                error("phasecont:app:badOption", ...
                    "The diagram shows ""%s"", which is not a variable. Choose a variable on its y axis (%s) or give Var.", ...
                    y, strjoin(st.Model.Variables, ", "));
            end
            var = y;
        end

        function tf = mayRemove(folder)
            % TF = MAYREMOVE(FOLDER) is true for a folder that the studio may
            % delete: a folder directly under tempdir that holds main.tex,
            % which is what phasecont.latex.build makes. The path is read as
            % text, and a "." or ".." part makes it false.
            folder = string(folder);
            tf = false;
            if ~isscalar(folder) || folder == "" || ~isfolder(folder)
                return
            end
            parts = split(replace(folder, "\", "/"), "/");
            if any(parts == "." | parts == "..")
                return
            end
            [parent, name] = fileparts(char(regexprep(folder, "[\\/]+$", "")));
            base = regexprep(char(tempdir), "[\\/]+$", "");
            if name == "" || isempty(parent)
                return
            end
            if ispc
                same = strcmpi(parent, base);
            else
                same = strcmp(parent, base);
            end
            tf = same && isfile(fullfile(folder, "main.tex"));
        end
    end

    methods (Access = private)
        function keepSaved(app)
            app.Saved = app.Source;
            app.Typed = false;
        end

        function markTyped(app)
            app.Typed = true;
        end

        function showFile(app)
            % The line that names the file that Save writes.
            if ~isfield(app.Ui, "FileLabel") || ~isvalid(app.Ui.FileLabel)
                return
            end
            text = "Save asks for a file name.";
            if app.File ~= ""
                text = "Save writes " + app.File;
            end
            app.Ui.FileLabel.Text = char(text);
            app.Ui.FileLabel.Tooltip = char(text);
        end

        function removeMade(app, keep)
            % Remove the folders of earlier compiles, all but KEEP. A folder
            % that cannot be removed (a viewer holds its PDF) stays in the
            % list for the next try.
            left = string.empty(1, 0);
            for folder = app.Made
                if folder == keep
                    left(end+1) = folder; %#ok<AGROW>
                elseif phasecont.app.LatexStudio.mayRemove(folder)
                    [ok, ~] = rmdir(folder, "s");
                    if ~ok && isfolder(folder)
                        left(end+1) = folder; %#ok<AGROW>
                    end
                end
            end
            app.Made = left;
        end

        function insertText(app, tex)
            % Put TEX on its own lines before the last \end{document}.
            lines = string(app.Ui.Src.Value(:));
            app.Ui.Src.Value = textLines(phasecont.app.LatexStudio.withBlock(lines, tex));
        end

        function showResult(app)
            r = app.Result;
            yesNo = ["no" "yes"];
            app.Ui.Summary.Value = textLines([ ...
                "Compiled: " + yesNo(1 + r.Ok) + timedOutNote(r.TimedOut, app.Timeout); ...
                "PDF: " + r.Pdf; ...
                "Folder: " + r.Folder; ...
                "Command: " + r.Command]);
            n = numel(r.Errors);
            items = cell(1, n);
            for k = 1:n
                e = r.Errors(k);
                place = string(sprintf("line %d", e.Line));
                if ~endsWith(e.File, "main.tex")
                    place = e.File + ", " + place;
                end
                items{k} = char(string(sprintf("%d. ", k)) + place + ": " + e.Message);
            end
            app.Ui.List.Items = items;
            app.Ui.Log.Value = textLines(r.Log);
            app.Ui.Context.Value = {''};
            if n > 0
                app.selectError(1);
            end
            if r.Ok
                app.setStatus("Compiled. Click Open PDF to read it.");
            elseif r.TimedOut
                app.setStatus(sprintf( ...
                    "Compile stopped after %g s. Raise Timeout, or look for a loop in the document.", ...
                    app.Timeout));
            elseif n > 0
                app.setStatus(sprintf("Compile failed with %d error(s).", n) ...
                    + missingFileNote(r.Errors(1).Message));
            else
                app.setStatus("Compile failed. The Log tab has the output.");
            end
        end

        function lines = errorContext(app, e)
            % Three lines of the document on each side of the error line.
            if ~endsWith(e.File, "main.tex")
                lines = e.File + ", line " + e.Line + ": " + e.Message;
                return
            end
            src = splitlines(app.CompiledSource);
            first = max(1, e.Line - 3);
            last = min(numel(src), e.Line + 3);
            lines = strings(0, 1);
            for k = first:last
                mark = " ";
                if k == e.Line
                    mark = ">";
                end
                lines(end+1, 1) = string(sprintf("%s %4d  %s", mark, k, src(k))); %#ok<AGROW>
            end
            lines = [lines; ""; string(e.Message)];
        end

        function setBusy(app, busy)
            if isvalid(app) && isfield(app.Ui, "Compile") && isvalid(app.Ui.Compile)
                if busy
                    app.Ui.Compile.Enable = "off";
                else
                    app.Ui.Compile.Enable = "on";
                end
                drawnow
            end
        end

        function [list, in] = allBranches(app)
            % The branches that go into one figure with the last one.
            list = {};
            st = app.Studio;
            if ~isempty(st) && isvalid(st) && ~isempty(st.Runner) && isvalid(st.Runner)
                list = st.Runner.Branches;
            end
            if isempty(list)
                error("phasecont:app:noBranch", "There is no branch in the diagram. Run one, then click Refresh.");
            end
            in = phasecont.internal.branchesOfOneFigure(list, numel(list));
        end

        function insertAllFigure(app, over)
            [list, in] = app.allBranches();
            figs = cell(1, numel(in));
            for j = 1:numel(in)
                br = list{in(j)};
                figs{j} = phasecont.latex.figureFromBranch(br, ...
                    Var = phasecont.app.LatexStudio.varFor(app.Studio, br, over));
            end
            r = phasecont.latex.pgfplots( ...
                phasecont.internal.joinFigures(figs, in, list(in)), Digits = app.digitsValue());
            app.insertText(r.Tex);
            app.setStatus(sprintf("Inserted a figure of %d branches.", numel(in)));
        end

        function insertAllTables(app)
            [list, in] = app.allBranches();
            digits = app.digitsValue();
            n = 0;
            for j = 1:numel(in)
                br = list{in(j)};
                if ~isempty(br.Specials) || isnan(digits)
                    r = phasecont.latex.specialTable(br, Digits = digits);
                    app.insertText(phasecont.app.LatexStudio.tableHead(br, in(j)));
                    app.insertText(r.Tex);
                    n = n + 1;
                end
            end
            if n == 0
                error("phasecont:latex:emptyTable", "No branch has special points to list.");
            end
            said = "Inserted a table.";
            if n > 1
                said = sprintf("Inserted %d tables.", n);
            end
            app.setStatus(said);
        end

        function br = diagramBranch(app, k)
            list = {};
            st = app.Studio;
            if ~isempty(st) && isvalid(st) && ~isempty(st.Runner) && isvalid(st.Runner)
                list = st.Runner.Branches;
            end
            if k < 1 || k > numel(list)
                said = sprintf("The diagram has %d branches", numel(list));
                if isscalar(list)
                    said = "The diagram has 1 branch";
                end
                error("phasecont:app:noBranch", "%s, so %d is not one of them.", said, k);
            end
            br = list{k};
        end

        function setStatus(app, text)
            app.Status = text;
            if isfield(app.Ui, "StatusLabel") && isvalid(app.Ui.StatusLabel)
                app.Ui.StatusLabel.Text = char(text);
            end
        end

        function report(app, err)
            % Show an error from a callback.
            app.setStatus(string(err.message));
            if ~isempty(app.Figure) && isvalid(app.Figure) && logical(app.Figure.Visible)
                uialert(app.Figure, err.message, "PhaseCont", Icon = "warning");
            end
        end

        function guard(app, action)
            % Run a callback body. A failure goes to the status line.
            try
                action();
            catch err
                % A window that was closed meanwhile has no line for it.
                if isvalid(app)
                    app.report(err);
                end
            end
        end

        % ---- window ----

        function buildUi(app)
            % Build the studio into the LaTeX tab of the Studio window.
            host = app.Studio.claim("LaTeX", app);
            root = uigridlayout(host.Tab, [6 1]);
            root.RowHeight = {32, 28, "1x", 170, 36, 18};
            root.RowSpacing = 6;
            ui = struct();

            % Each bar is two groups that stand side by side, or one above
            % the other in a narrow window (fitBars).
            bar = uigridlayout(root, [1 2], Padding = [0 0 0 0]);
            bar.Layout.Row = 1;
            files = uigridlayout(bar, [1 7], Padding = [0 0 0 0], RowHeight = {"1x"});
            files.ColumnWidth = {56, 56, 56, 46, 48, "1x", 64};
            place(files, 1, 1);
            uibutton(files, Text = "New", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.newAsked()));
            uibutton(files, Text = "Open", Tag = "pc-latex-open", ButtonPushedFcn = @(~, ~) app.onOpen());
            uibutton(files, Text = "Save", Tag = "pc-latex-save", ButtonPushedFcn = @(~, ~) app.onSave());
            uilabel(files, Text = "Digits", HorizontalAlignment = "right");
            ui.Digits = uieditfield(files, "text", Value = '');
            ui.Branch = uidropdown(files, Items = {'(no Branch in the workspace)'}, ...
                ItemsData = {''});
            uibutton(files, Text = "Refresh", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.refreshBranches()));
            make = uigridlayout(bar, [1 5], Padding = [0 0 0 0], RowHeight = {"1x"});
            make.ColumnWidth = {100, 92, 72, 80, 76};
            place(make, 1, 2);
            uibutton(make, Text = "Insert figure", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.onInsert("figure")));
            uibutton(make, Text = "Insert table", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.onInsert("table")));
            ui.Compile = uibutton(make, Text = "Compile", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.compile()));
            uibutton(make, Text = "Open PDF", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.openPdf()));
            uibutton(make, Text = "Save PDF", Tooltip = "Keep a copy of the compiled PDF", ...
                ButtonPushedFcn = @(~, ~) app.onSavePdf());

            % The branches of the diagram in the Run panel of the window.
            bar2 = uigridlayout(root, [1 2], Padding = [0 0 0 0]);
            bar2.Layout.Row = 2;
            pick = uigridlayout(bar2, [1 2], Padding = [0 0 0 0], RowHeight = {"1x"});
            pick.ColumnWidth = {70, "1x"};
            place(pick, 1, 1);
            uilabel(pick, Text = "Diagram", HorizontalAlignment = "right");
            ui.Diagram = uidropdown(pick, Items = {'(no branch in the diagram)'}, ...
                ItemsData = {0}, Tag = "pc-latex-diagram");
            ins = uigridlayout(bar2, [1 4], Padding = [0 0 0 0], RowHeight = {"1x"});
            ins.ColumnWidth = {140, 130, 100, 110};
            place(ins, 1, 2);
            uibutton(ins, Text = "Insert diagram figure", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.onInsertDiagram("figure")));
            uibutton(ins, Text = "Insert diagram table", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.onInsertDiagram("table")));
            uibutton(ins, Text = "Insert model", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.onInsertModelButton()));
            uibutton(ins, Text = "Refresh diagram", ...
                ButtonPushedFcn = @(~, ~) app.guard(@() app.refreshDiagram()));
            ui.Root = root;
            ui.Bars = [bar, bar2];
            % The right group of each bar, which goes below the left one.
            ui.Second = [make, ins];

            body = uigridlayout(root, [1 2]);
            body.Padding = [0 0 0 0];
            body.ColumnWidth = {"3x", "2x"};
            body.Layout.Row = 3;
            ui.Src = uitextarea(body, FontName = "monospaced", ...
                ValueChangingFcn = @(~, ~) app.markTyped());
            ui.Src.Layout.Column = 1;

            side = uigridlayout(body, [4 1]);
            side.Padding = [0 0 0 0];
            side.RowHeight = {22, 96, 22, "1x"};
            side.Layout.Column = 2;
            uilabel(side, Text = "Result of the last compile");
            ui.Summary = uitextarea(side, Editable = "off");
            uilabel(side, Text = "Document around the selected error");
            ui.Context = uitextarea(side, Editable = "off", FontName = "monospaced");

            tabs = uitabgroup(root);
            tabs.Layout.Row = 4;
            errTab = uitab(tabs, Title = "Errors");
            logTab = uitab(tabs, Title = "Log");
            eg = uigridlayout(errTab, [1 1]);
            ui.List = uilistbox(eg, Items = cell(1, 0), ...
                ValueChangedFcn = @(~, ev) app.guard(@() app.onError(ev.Value)));
            lg = uigridlayout(logTab, [1 1]);
            ui.Log = uitextarea(lg, Editable = "off", FontName = "monospaced");

            ui.StatusLabel = uilabel(root, Text = "", WordWrap = "on", ...
                VerticalAlignment = "top", FontWeight = "bold");
            ui.StatusLabel.Layout.Row = 5;
            ui.FileLabel = uilabel(root, Text = "", Tag = "pc-latex-file");
            ui.FileLabel.Layout.Row = 6;

            app.Ui = ui;
            app.showFile();
            app.fitBars(app.Figure.Position(3), app.Figure.Position(4));
        end

        function dropStudio(app)
            % Leave the Studio window: close it when the studio opened it,
            % else give the LaTeX panel back to its note.
            st = app.Studio;
            own = app.OwnsStudio;
            app.Studio = [];
            if isempty(st) || ~isvalid(st)
                return
            end
            if own
                st.unregister("LaTeX", app);
                delete(st);
            else
                st.release("LaTeX", app);
            end
        end

        % ---- callbacks ----

        function toFront(app)
            % A file dialog can leave another window in front. A hidden
            % window stays hidden.
            if app.Figure.Visible
                figure(app.Figure);
            end
        end

        function onOpen(app)
            [f, d] = app.Studio.GetFile({'*.tex', 'LaTeX (*.tex)'}, 'Open document');
            app.toFront();
            if isequal(f, 0)
                return
            end
            app.guard(@() app.openAsked(string(fullfile(d, f))));
        end

        function onSave(app)
            file = app.File;
            if file == ""
                [f, d] = app.Studio.PutFile({'*.tex', 'LaTeX (*.tex)'}, 'Save document', ...
                    'document.tex');
                app.toFront();
                if isequal(f, 0)
                    return
                end
                file = string(fullfile(d, f));
            end
            app.guard(@() app.saveFile(file));
        end

        function onSavePdf(app)
            if app.Result.Pdf == ""
                app.guard(@() app.savePdf(""));    % says that there is no PDF
                return
            end
            name = "document";
            if app.File ~= ""
                [~, name] = fileparts(app.File);
            end
            [f, d] = app.Studio.PutFile({'*.pdf', 'PDF (*.pdf)'}, 'Save PDF', char(name + ".pdf"));
            app.toFront();
            if isequal(f, 0)
                return
            end
            app.guard(@() app.savePdf(string(fullfile(d, f))));
        end

        function onInsert(app, what)
            name = string(app.Ui.Branch.Value);
            if name == ""
                error("phasecont:app:noBranch", ...
                    "There is no Branch to insert. Compute one, then click Refresh.");
            end
            br = evalin("base", name);
            if ~isa(br, "phasecont.Branch") || ~isscalar(br)
                error("phasecont:app:noBranch", ...
                    "%s is not a single Branch. Click Refresh.", name);
            end
            if what == "figure"
                app.insertFigure(br);
            else
                app.insertTable(br);
            end
        end

        function onInsertDiagram(app, what)
            k = app.Ui.Diagram.Value;
            if isempty(k) || k == 0
                error("phasecont:app:noBranch", ...
                    "There is no branch in the diagram. Run one, then click Refresh.");
            end
            if what == "figure"
                app.insertDiagramFigure(k);
            else
                app.insertDiagramTable(k);
            end
        end

        function onInsertModelButton(app)
            if isempty(app.Studio.Model)
                error("phasecont:app:noModel", "The window has no model.");
            end
            app.insertModel(app.Studio.Model);
        end

        function onError(app, value)
            k = find(strcmp(app.Ui.List.Items, value), 1);
            if ~isempty(k)
                app.selectError(k);
            end
        end
    end
end

function place(c, row, column)
c.Layout.Row = row;
c.Layout.Column = column;
end

function text = templateText()
text = [ ...
    "\documentclass{article}"
    "\usepackage{pgfplots}"
    "\pgfplotsset{compat=1.18}"
    "\usepackage{booktabs}"
    "\begin{document}"
    ""
    "\end{document}"];
end

function defaultOpener(pdf)
% Open a file with the program that the system chose for it.
if ispc
    winopen(pdf);
    return
end
if ismac
    program = "open";
else
    program = "xdg-open";
end
[status, out] = system(program + " """ + string(pdf) + """ &");
if status ~= 0
    error("phasecont:app:openFailed", "Cannot open %s: %s", pdf, strtrim(out));
end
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

function codes = lettersToDeclare(src)
% The code points of SRC that pdflatex may not print: the ones named in
% letterNames, C1 controls, and everything past Latin Extended-A except the
% quotes, dashes and signs that LaTeX knows.
c = double(char(src));
high = find(c >= 55296 & c <= 56319);
high = high(high < numel(c));
for k = fliplr(high(:).')
    c(k) = 65536 + (c(k) - 55296) * 1024 + (c(k+1) - 56320);
    c(k+1) = [];
end
c = unique(c(c > 127));
plain = [8211 8212 8216 8217 8218 8220 8221 8222 8224 8225 8226 8230 8364 8482];
codes = c(ismember(c, letterNames()) | (c >= 128 & c <= 159) | (c >= 384 & ~ismember(c, plain)));
codes = codes(:).';
end

function s = letterOf(code)
% The character of a code point, as a string.
if code > 65535
    code = code - 65536;
    s = string(char([55296 + floor(code / 1024), 56320 + mod(code, 1024)]));
else
    s = string(char(code));
end
end

function [codes, names] = letterNames()
% Greek letters, common signs and small digits, with what pdflatex prints.
greek = ["\alpha" "\beta" "\gamma" "\delta" "\varepsilon" "\zeta" "\eta" "\theta" ...
    "\iota" "\kappa" "\lambda" "\mu" "\nu" "\xi" "o" "\pi" "\rho" "\varsigma" ...
    "\sigma" "\tau" "\upsilon" "\varphi" "\chi" "\psi" "\omega"];
capital = ["A" "B" "\Gamma" "\Delta" "E" "Z" "H" "\Theta" "I" "K" "\Lambda" "M" "N" ...
    "\Xi" "O" "\Pi" "P" "\Sigma" "T" "\Upsilon" "\Phi" "X" "\Psi" "\Omega"];
signs = {8722 "-"; 8776 "\approx"; 8800 "\neq"; 8804 "\leq"; 8805 "\geq"; ...
    8594 "\rightarrow"; 8592 "\leftarrow"; 8596 "\leftrightarrow"; 8658 "\Rightarrow"; ...
    8734 "\infty"; 8706 "\partial"; 8711 "\nabla"; 8721 "\sum"; 8747 "\int"; ...
    8730 "\surd"; 8733 "\propto"; 8801 "\equiv"; 8712 "\in"; 8901 "\cdot"; ...
    8242 "{}^{\prime}"; 8764 "\sim"; 977 "\vartheta"; 981 "\phi"; 1013 "\epsilon"};
codes = [945:969, 913:929, 931:937, cell2mat(signs(:, 1)).', 8320:8329, 8304, 8308:8313];
math = [greek, capital, [signs{:, 2}], "{}_{" + (0:9) + "}", "{}^{" + [0 4:9] + "}"];
names = "\ensuremath{" + math + "}";
end

function s = missingFileNote(message)
% What to do when TeX did not find a file, or "".
s = "";
name = regexp(string(message), "File `(.*?)' not found", "tokens", "once");
if isempty(name)
    return
end
if endsWith(name, [".sty" ".cls"])
    s = " TeX has no " + name + ". Install that package, then click Compile.";
else
    s = " " + name + " was not found: Compile reads only the text in this tab. " ...
        + "Save the document and run latexmk yourself in its folder.";
end
end

function s = timedOutNote(timedOut, seconds)
% " (stopped after 60 s)" for a run that the time limit ended, else "".
s = "";
if timedOut
    s = string(sprintf(" (stopped after %g s)", seconds));
end
end
