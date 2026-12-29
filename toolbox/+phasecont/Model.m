classdef Model < handle & matlab.mixin.CustomDisplay
    % A model read from an XPP/XPPAUT .ode file: an ODE, a map or a model
    % with delays.
    %
    %   m = phasecont.Model(file)
    %   m = phasecont.Model(file, Evaluator = "fallback")
    %   f = m.rhs(x)
    %   f = m.rhs(x, p)       % p: numeric vector or struct of parameters
    %   f = m.rhs(x, p, t)    % t: time, needed when the equations use t
    %   F = m.rhs(X, p)       % X is n-by-k, one point per column; F is n-by-k
    %   J = m.jacobian(x, p)  % the partial derivatives at x, n-by-n
    %   m2 = m.withParams(p)  % a new Model with other parameter values
    %   m = phasecont.Model.fromSource(text, Name = "model.ode")
    %   m = phasecont.Model.fromEquations(text, Params = P, Init = X0)
    %   m = phasecont.Model.fromTable(States = T, Params = P, Init = X0)
    %   m = phasecont.Model.fromFunction(@(t,x,p) ..., Init = X0)
    %   m = phasecont.Model.fromFile("model.xml")   % .ode, .xml, .sbml, .m
    %
    % Every route ends as .ode text handed to fromSource, so sessions,
    % continuation and the ensemble engine treat all models alike.
    %
    % The model lives in the engine and is freed when the object is deleted
    % or cleared. Saving a Model stores its source text, and loading it
    % compiles the text again. A model saved with Evaluator "aot" loads
    % with the evaluator that phasecont.config("Codegen") names, so loading
    % a MAT file starts the C compiler only when Codegen is "aot".
    %
    % Evaluator chooses how the engine runs the equations:
    %   "jit"       native code compiled in the MATLAB process
    %   "fallback"  an interpreter, slower, for hosts without a JIT
    %   "aot"       a C library built with mex, which needs a C compiler
    %               chosen with mex -setup C. If the build or the load
    %               fails, the model runs on the JIT and a warning with an
    %               identifier phasecont:aot:* says so. A delay model
    %               always uses the JIT. A model that calls a recursive
    %               function uses the JIT too, with the note
    %               phasecont:aot:recursive once per model.
    % With no Evaluator argument, or Evaluator = "", the session option
    % phasecont.config("Codegen") decides; it is "jit" until it is set.
    % Model.Evaluator holds the evaluator the model runs on, and
    % Model.AotInfo holds Compiler, Version, Flags and Library of the AOT
    % library ("" for every other evaluator).

    properties (Access = private, Transient)
        % Set by the constructor; a loaded object lacks it (sessionMark).
        Mark = []
    end

    properties (SetAccess = private)
        File (1,1) string = ""
        Source (1,1) string = ""
        Variables (1,:) string = strings(1,0)
        Parameters (1,:) string = strings(1,0)
        ParameterValues (:,1) double = zeros(0,1)
        % Init holds the initial state. A NaN entry means no value was given,
        % which only the model editor allows.
        Init (:,1) double = zeros(0,1)
        Evaluator (1,1) string = "jit"
        % AotInfo holds Compiler, Version, Flags and Library of the AOT
        % library when Evaluator is "aot"; the fields are "" otherwise.
        AotInfo (1,1) struct = struct("Compiler", "", "Version", "", ...
            "Flags", "", "Library", "")
        % Autonomous is false when the equations use t.
        Autonomous (1,1) logical = true
        % IsDelay is true when the equations use delay(...). The engine runs
        % such a model with the JIT only, and only through the delay entries.
        IsDelay (1,1) logical = false
        % IsMap is true for a map, written x(t+1)=... or with @ meth=discrete.
        % simulate and ensemble iterate a map, and equilibrium and
        % continuation work on its fixed points.
        IsMap (1,1) logical = false
        % SourceSha256 is the SHA-256 of the exact source text, as 64 lower-case
        % hex digits. A saved session stores it to check that a replay runs
        % the same model.
        SourceSha256 (1,1) string = ""
        % Options holds the `@` options of the file as a struct of strings,
        % with lower-case field names and the last value of a repeated name.
        % An option with blanks around `=` is left out: XPPAUT 8.5.2 ignores it.
        Options (1,1) struct = struct()
        Diagnostics (:,1) struct = repmat(struct("code", [], "severity", [], ...
            "file", [], "line", [], "col", [], "end_line", [], "end_col", [], ...
            "message", [], "fix_it", [], "notes", []), 0, 1)
    end

    properties (SetAccess = private, Transient)
        % Sets lists the set NAME {a=1, b=2} blocks of the file in file order,
        % a 1-by-k struct array with the fields Name and Values, 1-by-0
        % without one. Values is a table with a row per entry and the
        % variables Name (spelled as Variables or Parameters spell it),
        % Value and Text (the value as written). Value is NaN when Text is
        % not one number, or XPPAUT would not read the entry: a blank next
        % to "=", or only a tab after the entry before. Two blocks can have
        % one name. No set is applied by loading the model.
        %
        %   m = phasecont.Model.fromSource("par a=1" + newline + ...
        %       "x'=-a*x" + newline + "set fast {a=5, x=2}");
        %   v = m.Sets(1).Values
        %   p = m.ParameterValues;
        %   [isPar, k] = ismember(v.Name, m.Parameters);
        %   use = isPar & ~isnan(v.Value);
        %   p(k(use)) = v.Value(use);
        %   f = m.rhs(1, p)
        Sets (1,:) struct = struct("Name", cell(1, 0), "Values", cell(1, 0))
    end

    properties (Hidden, SetAccess = private)
        % Only is the only list of the file: the names of the Output
        % columns of a simulation, in order; empty without one.
        Only (1,:) string = strings(1,0)
        % AuxNames lists the aux quantities in the order of the aux
        % columns of a run.
        AuxNames (1,:) string = strings(1,0)
    end

    properties (Hidden, Transient, SetAccess = private)
        Id (1,1) uint64 = uint64(0)
        % Notices lists the one-time notices already given for this model.
        Notices (1,:) string = strings(1,0)
        % FileValues holds the parameter values of the source text, which
        % differ from ParameterValues on a copy made by withParams.
        FileValues (:,1) double = zeros(0,1)
    end

    methods
        function obj = Model(file, options)
            arguments
                file (1,1) string
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
                % Source: model text to use instead of reading FILE, which is then
                % only the name. Use Model.fromSource rather than this option.
                options.Source (1,1) string = string(missing)
            end
            if ~phasecont.internal.hasGateway()
                phasecont.internal.displayError("phasecont:engine:load", ...
                    "The PhaseCont engine (pckern.%s) was not found. " + ...
                    "Reinstall the toolbox.", mexext);
            end
            problem = "";
            if ismissing(options.Source)
                full = phasecont.internal.absolutePath(file);
                if ~isfile(full)
                    problem = "The model file """ + full + """ does not exist.";
                    if contains(file, "=")
                        problem = problem + " To build a model from equations, " + ...
                            "use phasecont.Model.fromEquations or phasecont.Model.fromSource.";
                    end
                    if file == ""
                        problem = "No file name was given. Give the name of an .ode file.";
                    elseif isfolder(full)
                        problem = """" + full + """ is a folder, not a model file. " + ...
                            "Give the name of an .ode file in it.";
                    end
                    phasecont.internal.displayError("phasecont:model:fileNotFound", "%s", ...
                        problem);
                end
                % fileread changes characters above U+FFFF, and with them
                % the hash of the text.
                [text, problem] = phasecont.internal.readModel(full);
                if problem == "utf16"
                    phasecont.internal.displayError("phasecont:engine:badArg", ...
                        "%s is UTF-16 text. Save it as UTF-8 and load it again.", full);
                end
            else
                full = file;
                text = options.Source;
            end
            obj.File = full;
            obj.Source = text;
            if options.Evaluator == ""
                % No Evaluator given: the session option decides.
                obj.Evaluator = phasecont.config("Codegen");
            else
                obj.Evaluator = options.Evaluator;
            end
            try
                obj.build();
            catch err
                [~, ~, ext] = fileparts(full);
                if ismissing(options.Source) && err.identifier == "phasecont:engine:model" ...
                        && any(lower(ext) == [".m" ".xml" ".sbml"])
                    % The constructor reads every file as .ode text.
                    error(err.identifier, "%s", err.message + ...
                        " Use phasecont.Model.fromFile for this file.");
                end
                rethrow(err);
            end
            if problem == "notUtf8"
                phasecont.internal.displayWarning("phasecont:model:parseWarning", ...
                    "%s is not valid UTF-8: the bytes that do not fit were " + ...
                    "replaced, so the model text differs from the file. Save " + ...
                    "the file as UTF-8.", full);
            end
        end

        function f = rhs(obj, x, p, t)
            % F = M.RHS(X), M.RHS(X, P) or M.RHS(X, P, T): the right-hand side
            % at X. A model that uses t (Autonomous is false) needs T; a model
            % that does not use t ignores it. P defaults to ParameterValues
            % when it is omitted or []. A delay model raises phasecont:engine:badArg.
            %
            % A vector X with one entry per variable is one point and F is a
            % column. A matrix X with one row per variable is k points, one per
            % column, and F is n-by-k. A model with one variable takes a row
            % vector of k points the same way.
            arguments
                obj (1,1) phasecont.Model
                x {mustBeNumeric, mustBeReal}
                p = []
                t = []
            end
            haveT = nargin > 3;
            if haveT
                if ~(isnumeric(t) && isreal(t) && isscalar(t) && isfinite(t))
                    phasecont.internal.displayError("phasecont:model:badTime", ...
                        "t must be a finite real numeric scalar.");
                end
            elseif ~obj.Autonomous
                name = obj.File;
                if name == ""
                    name = "model";
                end
                phasecont.internal.displayError("phasecont:model:missingTime", ...
                    "%s uses t; call rhs(x, p, t)", name);
            end
            if nargin < 3 || (isnumeric(p) && isempty(p))
                % An empty P, the usual placeholder, means ParameterValues.
                p = obj.ParameterValues;
            else
                p = obj.paramVector(p);
            end
            n = numel(obj.Variables);
            if ~ismatrix(x)
                phasecont.internal.displayError("phasecont:model:badState", ...
                    "x must be a vector or a matrix, not an array with %d dimensions.", ...
                    ndims(x));
            end
            if n >= 1 && isequal(size(x), [n 0])
                f = zeros(n, 0);   % no points, no call
                return
            end
            single = isempty(x) || (isvector(x) && (numel(x) == n || n ~= 1));
            if single
                if numel(x) ~= n
                    rows = "rows";
                    if n == 1
                        rows = "row";
                    end
                    phasecont.internal.displayError("phasecont:engine:badArg", ...
                        "x needs %d %s, one per variable (%s), but has %d.", ...
                        n, rows, strjoin(obj.Variables, ", "), numel(x));
                end
                if haveT
                    f = phasecont.internal.gateway("model_rhs", obj.Id, double(x), p, double(t));
                else
                    f = phasecont.internal.gateway("model_rhs", obj.Id, double(x), p);
                end
                f = f(:);
                return
            end
            if size(x, 1) ~= n
                phasecont.internal.displayError("phasecont:model:badState", ...
                    "x must have %d rows, one per variable, but has %d.", ...
                    n, size(x, 1));
            end
            if haveT
                f = phasecont.internal.gateway("model_rhs_batch", obj.Id, double(x), p, double(t));
            else
                f = phasecont.internal.gateway("model_rhs_batch", obj.Id, double(x), p);
            end
        end

        function J = jacobian(obj, x, p)
            % J = M.JACOBIAN(X) and M.JACOBIAN(X, P): the matrix of partial
            % derivatives of the right-hand side at the point X, one row per
            % equation and one column per variable. P is a numeric vector or
            % a struct of parameters and defaults to ParameterValues, as for
            % rhs. On a map this is the Jacobian of the map itself.
            %
            % A delay model and a model that uses t have no Jacobian here and
            % raise phasecont:model:noJacobian, as does a point where an
            % entry is NaN or infinite. X is one point: a wrong number of
            % entries, or one that is not finite, is phasecont:engine:badArg.
            %
            % Example
            %   m = phasecont.Model.fromEquations(["x' = y" "y' = -sin(x)"], ...
            %       Init = struct(x = 0, y = 0));
            %   J = m.jacobian([0 0])      % [0 1; -1 0]
            arguments
                obj (1,1) phasecont.Model
                x {mustBeNumeric, mustBeReal}
                p = []
            end
            if isnumeric(p) && isempty(p)
                p = obj.ParameterValues;
            else
                p = obj.paramVector(p);
            end
            n = numel(obj.Variables);
            if ~obj.IsDelay && obj.Autonomous && ~(isvector(x) && numel(x) == n)
                phasecont.internal.displayError("phasecont:engine:badArg", ...
                    "jacobian takes one point: x needs %d entries, one per " + ...
                    "variable (%s), but has %d.", n, ...
                    strjoin(obj.Variables, ", "), numel(x));
            end
            if ~obj.IsDelay && obj.Autonomous && ~all(isfinite(x))
                phasecont.internal.displayError("phasecont:engine:badArg", ...
                    "jacobian needs finite numbers in x.");
            end
            [J, why] = phasecont.internal.modelJacobian(obj, double(x), p, 1);
            if contains(why, "NaN or")
                % The engine names its own matrix; say it in plain words.
                why = "a derivative is NaN or infinite at this x";
            end
            if why ~= ""
                phasecont.internal.displayError("phasecont:model:noJacobian", ...
                    "No Jacobian: %s.", why);
            end
        end

        function copy = withParams(obj, p)
            % M2 = M.WITHPARAMS(P): a new Model of the same source text whose
            % ParameterValues are those of M with P put in. P is a struct that
            % names the parameters to change, for example struct(c = 0.5), or
            % a numeric vector with all of them. M stays as it was. M2 is used
            % wherever a Model is: simulate, equilibrium, continuation,
            % phasePortrait and the windows take its values.
            %
            % A session file does not hold the values of the model. It stores
            % the source text and, with each run, the parameters of that run,
            % so the runs come back as computed, but the Model that
            % Session.load returns has the values of the file. The window
            % (PhaseContStudio) does save the values of its parameter table.
            % A MAT-file keeps the values of M2.
            %
            % Example
            %   m = phasecont.Model.fromEquations("x' = a - x", ...
            %       Params = struct(a = 1), Init = struct(x = 0));
            %   m2 = m.withParams(struct(a = 3));
            %   m2.rhs(0)     % 3
            %   m.rhs(0)      % 1
            arguments
                obj (1,1) phasecont.Model
                p
            end
            values = obj.paramVector(p);
            % The warnings of the file were given when obj was built.
            quiet = warning("off", "phasecont:model:parseWarning");
            restore = onCleanup(@() warning(quiet));
            copy = phasecont.Model.fromSource(obj.Source, Name = obj.File, ...
                Evaluator = obj.Evaluator);
            copy.ParameterValues = values;
            copy.Init = obj.Init;
        end

        function delete(obj)
            if ~phasecont.internal.sessionMark(obj.Mark)
                return   % read from a MAT-file: nothing here is live
            end
            if isempty(obj.Id) || obj.Id == 0
                return
            end
            try
                phasecont.internal.gateway("free", obj.Id);
            catch err
                if err.identifier ~= "phasecont:engine:badHandle"
                    phasecont.internal.displayWarning("phasecont:model:freeFailed", "%s", err.message);
                end
            end
            obj.Id = uint64(0);
        end
    end

    methods (Access = protected)
        function displayScalarObject(obj)
            % What typing m shows. It reads the properties only: no call of
            % the engine.
            try
                [head, rows] = obj.summary();
                phasecont.internal.showSummary(head, rows, "phasecont.Model");
            catch
                fprintf("  phasecont.Model (no summary)\n\n");
            end
        end
    end

    methods (Hidden)
        function p = paramVector(obj, p)
            % Parameter vector from a numeric vector or a scalar struct.
            if isstruct(p)
                if ~isscalar(p)
                    phasecont.internal.displayError("phasecont:model:badParameter", ...
                        "Parameters given as a struct must be a scalar struct.");
                end
                v = obj.ParameterValues;
                names = string(fieldnames(p));
                for k = 1:numel(names)
                    idx = find(obj.Parameters == names(k), 1);
                    if isempty(idx)
                        phasecont.internal.displayError("phasecont:model:unknownParameter", ...
                            "The model has no parameter named ""%s"".", names(k));
                    end
                    val = p.(names(k));
                    if ~(isnumeric(val) && isreal(val) && isscalar(val) ...
                            && isfinite(val))
                        phasecont.internal.displayError("phasecont:model:badParameter", ...
                            "Parameter ""%s"" must be a finite real numeric scalar.", ...
                            names(k));
                    end
                    v(idx) = double(val);
                end
                p = v;
            elseif isnumeric(p) && isreal(p) && (isvector(p) || isempty(p)) ...
                    && all(isfinite(p), "all") && numel(p) == numel(obj.Parameters)
                p = double(p(:));
            else
                phasecont.internal.displayError("phasecont:model:badParameter", ...
                    "Parameters must be a struct or a finite real numeric " + ...
                    "vector with %d values.", numel(obj.Parameters));
            end
        end

        function forgetInit(obj, names)
            % Mark the initial values of the states NAMES as not given (NaN).
            % A name that is not a state is ignored.
            obj.Init(ismember(obj.Variables, names)) = NaN;
        end

        function info = engineInfo(obj)
            info = jsondecode(phasecont.internal.gateway("model_info", obj.Id));
        end

        function tf = firstNotice(obj, key)
            % True the first time KEY is asked for on this model and false
            % after that, so a warning can be given once per model.
            tf = ~any(obj.Notices == key);
            if tf
                obj.Notices(end+1) = key;
            end
        end
    end

    methods (Static)
        function obj = fromSource(text, options)
            % M = phasecont.Model.fromSource(TEXT, Name = "model.ode",
            % Evaluator = "jit") builds a model from source text. Name goes
            % into File and the diagnostics; it is not read from disk. The
            % text is hashed as it is, so the same text gives the same
            % SourceSha256 on every platform.
            arguments
                text (1,1) string {mustBeNonmissing}
                options.Name (1,1) string = "model.ode"
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
            end
            obj = phasecont.Model(options.Name, ...
                Evaluator = options.Evaluator, Source = text);
        end

        function obj = fromEquations(text, options)
            % M = phasecont.Model.fromEquations(TEXT, Params = struct(...),
            % Init = struct(...), Name = "equations.ode") builds a model from
            % equation lines such as
            %
            %   x' = y
            %   dy/dt = -x - c*y
            %
            % Params and Init are structs of numbers. The engine reads them as
            % `par` and `init` lines added after the equations, so a parser
            % diagnostic keeps the line number of TEXT. TEXT is one string or
            % a string array with one line per entry.
            %
            % Nothing is defaulted. A state without an Init entry raises
            % phasecont:model:missingInit, an Init name that is not a state
            % raises phasecont:model:unknownInit, and a symbol that is neither
            % a state nor a parameter is a parse error with its line and
            % column. TEXT must not hold `init` lines; use fromSource for a
            % complete .ode text.
            arguments
                text string {mustBeNonmissing}
                options.Params = struct()
                options.Init = struct()
                options.Name (1,1) string = "equations.ode"
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
            end
            options.Params = phasecont.internal.scalarStruct(options.Params, "Params");
            options.Init = phasecont.internal.scalarStruct(options.Init, "Init");
            obj = phasecont.Model.equationsModel(text, options, true);
        end

        function obj = fromTable(options)
            % M = phasecont.Model.fromTable(States = T, Params = P, Init = X,
            % Aux = A) builds a model from tables or structs.
            %
            %   States  table with Name and Rhs columns (and an optional Init
            %           column), or a struct of right-hand sides
            %   Params  table with Name and Value columns, or a struct
            %   Init    table with Name and Value columns, or a struct
            %   Aux     table with Name and Expr columns, or a struct
            %
            % A right-hand side is text, or a number for a constant. A NaN in
            % the Init column of States means no value was given, and the
            % model then raises phasecont:model:missingInit. The rules of
            % fromEquations apply from there on.
            arguments
                options.States = []
                options.Params = struct()
                options.Init = struct()
                options.Aux = struct()
                options.Name (1,1) string = "table.ode"
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
            end
            if isnumeric(options.States) && isempty(options.States)
                phasecont.internal.displayError("phasecont:model:badTable", ...
                    "States is required: a table with Name and Rhs columns " + ...
                    "or a struct of right-hand sides.");
            end
            [eq, p, x0] = phasecont.internal.tableToEquations( ...
                options.States, options.Params, options.Init, options.Aux);
            obj = phasecont.Model.fromEquations(eq, Params = p, Init = x0, ...
                Name = options.Name, Evaluator = options.Evaluator);
        end

        function obj = fromFunction(h, options)
            % M = phasecont.Model.fromFunction(@(t,x,p) [...], Init = x0,
            % Params = struct(...), StateNames = ["x" "y"]) translates a
            % MATLAB function handle into a model. The engine reads the text
            % of the handle and never calls it, so only a subset of MATLAB
            % works: arithmetic, indexing, vectors of known length, the usual
            % math functions, if/elseif/else (also return inside an if), for
            % loops whose range is known when the function is translated
            % (they are unrolled), and calls to your own functions: local
            % functions of the file, private functions and functions on the
            % path (read as text, never run), and anonymous functions or
            % function handles the handle captured. A recursive function
            % becomes a recursive .ode function. A while loop, or a for loop
            % whose bounds depend on the state, t or a parameter, also
            % becomes recursive .ode functions (no AOT C or GPU). Their
            % derivatives are those of the trips taken, so a loop that stops
            % on a tolerance can have a poor or zero derivative; give such an
            % iteration a fixed number of trips. A matrix product,
            % a nested function, a return inside such a loop and any other
            % unknown call raise
            % phasecont:import:unsupported with their position; a position in
            % one of your own files names that file.
            %
            % Numeric values the handle captured become constants. Pass
            % CapturedAsParams = true to make the captured numbers that the
            % translated code reads parameters instead, with the captured
            % values, so continuation can vary them. A scalar k becomes the
            % parameter k and the element A(2) of a vector becomes A_2; a
            % variable k of a captured handle g becomes g_k. A string array
            % converts only the named captured variables. The parameters
            % follow those of Params, in the order they are first read. A
            % captured number that the translation needs as a number (a loop
            % bound, an index, a size) stays a constant, and a warning says
            % so. A name that is not a captured variable raises
            % phasecont:model:badOption; a name that is also a Params field
            % or a state raises phasecont:import:nameCollision.
            %
            % Params is a struct whose field order gives p(1), p(2), and so
            % on. The handle reads p(1), not p.c, and Params = [0.1] is refused:
            % write Params = struct(c = 0.1). Init holds one value per state and
            % has no default; leaving it out raises
            % phasecont:import:missingValue.
            arguments
                h (1,1) function_handle
                options.Init = zeros(0, 1)
                options.Params = struct()
                options.StateNames string = strings(0, 1)
                options.Name (1,1) string = "function.ode"
                options.CapturedAsParams = false
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
            end
            % Test Init as given: a conversion, a function output or an index
            % can drop a zero imaginary part, and which of them does differs
            % between MATLAB releases.
            if isnumeric(options.Init) && ~isreal(options.Init)
                error("phasecont:model:badValue", ...
                    "Init must hold finite real numbers.");
            end
            options.Init = phasecont.internal.initVector(options.Init);
            options.Params = phasecont.internal.scalarStruct(options.Params, "Params");
            % double of a string can give a complex number.
            if ~isreal(options.Init)
                error("phasecont:model:badValue", ...
                    "Init must hold finite real numbers.");
            end
            [text, opts, skipped, taken] = phasecont.internal.importRequest(h, ...
                options.Init(:), options.Params, options.StateNames(:), "", ...
                options.CapturedAsParams);
            ode = phasecont.internal.importText("matlab", text, opts, skipped, taken);
            obj = phasecont.Model.fromSource(ode, Name = options.Name, ...
                Evaluator = options.Evaluator);
        end

        function obj = fromFile(file, options)
            % M = phasecont.Model.fromFile(FILE) reads a model by file
            % extension:
            %
            %   .ode            an XPP/XPPAUT file, as phasecont.Model(FILE)
            %   .xml, .sbml     SBML levels 2 and 3 (species, parameters,
            %                   compartments, reactions, rate and assignment
            %                   rules). Refused by name: events, function
            %                   definitions, initial assignments, algebraic
            %                   rules, conversion factors, stoichiometry math,
            %                   a denominator on a species reference,
            %                   compartments with 0 spatial dimensions, fast
            %                   reactions, rules that change a compartment size
            %                   or a stoichiometry, required packages, and in
            %                   the math delay, rateOf, avogadro, infinity,
            %                   notanumber, a piecewise without otherwise,
            %                   chained comparisons, xor, implies, max, min,
            %                   factorial, quotient, rem, the inverse
            %                   hyperbolic functions, arcsec, arccsc, arccot and
            %                   any other operator or symbol that the reader
            %                   does not translate
            %   .m              a MATLAB function file, translated as in
            %                   fromFunction: the first function is the entry,
            %                   and the functions it calls are read as text
            %                   from the same file, its private folder and the
            %                   MATLAB path (there is no CapturedAsParams)
            %
            % Init, Params and StateNames apply to .m files only. Passing them
            % with another extension raises phasecont:model:badOption.
            arguments
                file (1,1) string
                options.Init = zeros(0, 1)
                options.Params = struct()
                options.StateNames string = strings(0, 1)
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
            end
            options.Params = phasecont.internal.scalarStruct(options.Params, "Params");
            [~, stem, ext] = fileparts(file);
            ext = lower(string(ext));
            given = ~isempty(options.Init) || ~isempty(fieldnames(options.Params)) ...
                || ~isempty(options.StateNames);
            if ext == ".m"
                % Test Init as given: a conversion, a function output or an index
                % can drop a zero imaginary part, and which of them does differs
                % between MATLAB releases.
                if isnumeric(options.Init) && ~isreal(options.Init)
                    error("phasecont:model:badValue", ...
                        "Init must hold finite real numbers.");
                end
                options.Init = phasecont.internal.initVector(options.Init);
                % double of a string can give a complex number.
                if ~isreal(options.Init)
                    error("phasecont:model:badValue", ...
                        "Init must hold finite real numbers.");
                end
                [text, opts, skipped] = phasecont.internal.importRequest( ...
                    file, options.Init(:), options.Params, ...
                    options.StateNames(:), "");
                ode = phasecont.internal.importText("matlab", text, opts, skipped);
            elseif any(ext == [".ode" ".xml" ".sbml"])
                if given
                    phasecont.internal.displayError("phasecont:model:badOption", ...
                        "Init, Params and StateNames apply to .m files only. " + ...
                        "A %s file holds its own values.", ext);
                end
                if ext == ".ode"
                    obj = phasecont.Model(file, Evaluator = options.Evaluator);
                    return
                end
                text = phasecont.internal.readSbml(file);
                ode = phasecont.internal.importText("sbml", text);
            else
                phasecont.internal.refuseExtension(file, ext);
            end
            obj = phasecont.Model.fromSource(ode, Name = string(stem) + ".ode", ...
                Evaluator = options.Evaluator);
        end

        function obj = loadobj(s)
            % Compile the saved source text again. Id is transient. A MAT
            % file is data, so a recorded "aot" (or any value other than
            % "jit" and "fallback") does not start the C compiler: the
            % Codegen setting picks the evaluator instead, as it does for a
            % session file.
            %
            % MATLAB passes a struct when the saved object does not fit the
            % class. Its fields are whatever the file holds, a function
            % handle named like a method too, so nothing is done with it.
            if ~isa(s, "phasecont.Model")
                phasecont.internal.displayError("phasecont:model:badSave", ...
                    "This saved phasecont.Model cannot be restored. " + ...
                    "Build the model again from its .ode file.");
            end
            obj = s;
            obj.Id = uint64(0);
            if ~any(string(obj.Evaluator) == ["jit" "fallback"])
                obj.Evaluator = phasecont.config("Codegen");
            end
            % The source text would give 0 to a value that was not given.
            open = isnan(obj.Init);
            % A copy made by withParams was saved with its own values.
            saved = obj.ParameterValues;
            obj.build();
            if numel(saved) == numel(obj.ParameterValues) && all(isfinite(saved))
                obj.ParameterValues = saved;
            end
            obj.Init(open) = NaN;
        end
    end

    methods (Static, Hidden)
        function obj = fromEquationsOpen(text, options)
            % fromEquations for the model editor: a state without an Init
            % entry does not raise, and its Init is NaN. The .ode text has no
            % init line for it.
            arguments
                text string {mustBeNonmissing}
                options.Params (1,1) struct = struct()
                options.Init (1,1) struct = struct()
                options.Name (1,1) string = "equations.ode"
                options.Evaluator (1,1) string {mustBeMember(options.Evaluator, ["" "jit" "fallback" "aot"])} = ""
            end
            obj = phasecont.Model.equationsModel(text, options, false);
        end
    end

    methods (Access = private)
        function [head, rows] = summary(obj)
            n = numel(obj.Variables);
            kind = "ODE";
            if obj.IsDelay
                kind = "delay model";
            elseif obj.IsMap
                kind = "map";
            end
            if ~obj.Autonomous
                kind = kind + " that uses t";
            end
            count = n + " variables";
            if n == 1
                count = "1 variable";
            end
            head = "phasecont.Model: " + kind + ", " + count;
            [~, stem, ext] = fileparts(obj.File);
            name = stem + ext;
            if strlength(name) > 30
                name = extractBefore(name, 28) + "...";
            end
            if name ~= ""
                head = head + " (" + name + ")";
            end
            rows = ["Variables", phasecont.internal.shortList( ...
                phasecont.internal.namedValues(obj.Variables, obj.Init))];
            parameters = "none";
            if ~isempty(obj.Parameters)
                parameters = phasecont.internal.shortList( ...
                    phasecont.internal.namedValues(obj.Parameters, obj.ParameterValues));
            end
            rows(end+1, :) = ["Parameters", parameters];
            rows(end+1, :) = ["Evaluator", obj.Evaluator];
        end

        function build(obj)
            % Parse, compile and read back the model for obj.Source.
            % Set before the id, for delete; loadobj ends here too.
            obj.Mark = phasecont.internal.sessionMark();
            text = obj.Source;
            file = obj.File;
            [id, diag, msg] = phasecont.internal.gateway("model_from_ode", char(text));
            % Frees id when this function ends before obj takes it, by an error or by
            % Ctrl+C, which a try block does not catch.
            guard = onCleanup(@() freeUntaken(obj, id));
            d = jsondecode(diag);
            entries = phasecont.Model.toStructs(d.diagnostics);
            if id == 0
                % The first error, or the error of a cap that stopped the
                % lexer (ODE0079, ODE0080) when there is one, since it says
                % why the model is refused.
                text = "";
                pick = [];
                for k = 1:numel(entries)
                    if string(entries(k).severity) ~= "error"
                        continue
                    end
                    if any(string(entries(k).code) == ["ODE0079" "ODE0080"])
                        pick = k;
                        break
                    end
                    if isempty(pick)
                        pick = k;
                    end
                end
                if ~isempty(pick)
                    e = entries(pick);
                    text = sprintf("%s:%d:%d: %s", file, e.line, e.col, ...
                        phasecont.internal.diagnosticText(e));
                end
                if text == ""
                    text = file + ": " + string(msg);
                end
                text = phasecont.internal.noiseNote(text);
                phasecont.internal.displayError("phasecont:engine:model", "%s", text);
            end
            aot = phasecont.Model.emptyAotInfo();
            % A delay model has no AOT route; use the JIT without a warning.
            % Only the AOT route needs model_info before the compile (for
            % delay and recursive); on the others the one call after the
            % compile gives the same fields, so the load reads it once.
            isDelay = false;
            recursive = strings(1, 0);
            if obj.Evaluator == "aot"
                first = jsondecode(phasecont.internal.gateway("model_info", id));
                if isfield(first, "delay")
                    isDelay = logical(first.delay);
                end
                if isDelay
                    obj.Evaluator = "jit";
                end
                % Compiled C does not run recursive calls, so a model that
                % reaches a recursive function uses the JIT, with one note
                % per model (SPEC 8af-5, F-5).
                if isfield(first, "recursive")
                    recursive = reshape(string(first.recursive), 1, []);
                end
            end
            noteRecursive = ~isempty(recursive) && obj.Evaluator == "aot";
            if noteRecursive
                obj.Evaluator = "jit";
            end
            if obj.Evaluator == "aot"
                [ok, aot] = phasecont.Model.compileAot(id);
                if ~ok
                    obj.Evaluator = "jit";
                end
            end
            % The AOT build only emits the C text, so after a failed
            % attempt the JIT is built here like for any other model.
            if obj.Evaluator ~= "aot"
                phasecont.internal.gateway("model_compile", id, ...
                    sprintf('{"evaluator":"%s"}', obj.Evaluator));
            end
            info = jsondecode(phasecont.internal.gateway("model_info", id));
            % The delay flag does not change across the compile.
            isDelay = isfield(info, "delay") && logical(info.delay);
            obj.Id = id;
            % Warn after obj.Id is set, so delete frees the handle if a warning throws.
            for k = 1:numel(entries)
                if string(entries(k).severity) == "warning"
                    e = entries(k);
                    % ODE0054 says a delay model needs the dde-* commands of the
                    % CLI. This front end runs it, so only Diagnostics keeps it.
                    if isDelay && string(e.code) == "ODE0054"
                        continue
                    end
                    phasecont.internal.displayWarning("phasecont:model:parseWarning", "%s", ...
                        sprintf("%s:%d:%d: %s", file, e.line, e.col, ...
                        phasecont.internal.diagnosticText(e)));
                end
            end
            if noteRecursive && obj.firstNotice("aotRecursive")
                phasecont.internal.displayWarning("phasecont:aot:recursive", ...
                    "Compiled C does not run recursive functions (%s), using the JIT.", ...
                    strjoin(recursive, ", "));
            end
            obj.Variables = phasecont.Model.toNames(info.variables);
            obj.Parameters = phasecont.Model.toNames(info.parameters);
            obj.ParameterValues = phasecont.Model.toColumn(info.values);
            obj.FileValues = obj.ParameterValues;
            obj.Init = phasecont.Model.toColumn(info.init);
            obj.Evaluator = string(info.evaluator);
            obj.AotInfo = aot;
            obj.Autonomous = logical(info.autonomous);
            obj.IsDelay = isDelay;
            obj.IsMap = isfield(info, "map") && logical(info.map);
            obj.SourceSha256 = string(info.source_sha256);
            obj.Options = phasecont.Model.toOptions(info.options);
            if isfield(info, "sets")
                obj.Sets = phasecont.Model.toSets(info.sets);
            end
            if isfield(info, "aux")
                obj.AuxNames = phasecont.Model.toNames(info.aux);
            end
            if isfield(info, "only")
                obj.Only = phasecont.Model.toNames(info.only);
            end
            obj.Diagnostics = entries;
        end
    end

    methods (Static, Access = private)
        function obj = equationsModel(text, options, needInit)
            % The body of fromEquations and fromEquationsOpen. NEEDINIT false
            % leaves the Init of a state without a value at NaN.
            if isempty(text)
                text = "";
            end
            text = join(text(:), newline);
            lines = splitlines(text);
            if any(~cellfun(@isempty, regexp(cellstr(lines), ...
                    '^\s*(i|ic|init)\s+[A-Za-z_]', 'once', 'ignorecase')))
                phasecont.internal.displayError("phasecont:model:initInText", ...
                    "The equation text has an init line. Remove it and " + ...
                    "pass Init, or use Model.fromSource for a complete " + ...
                    ".ode text.");
            end
            source = phasecont.internal.odeText(text, options.Params, ...
                options.Init);
            given = string(fieldnames(options.Init));
            try
                obj = phasecont.Model.fromSource(source, Name = options.Name, ...
                    Evaluator = options.Evaluator);
            catch err
                % The parser refuses an init line for a name that is not a
                % state, and its message does not say that Init is the
                % cause. Parse the equations without Init to read the
                % states, and name the extra entries when there are any.
                extra = string.empty;
                if err.identifier == "phasecont:engine:model" && ~isempty(given)
                    try
                        probe = phasecont.Model.fromSource( ...
                            phasecont.internal.odeText(text, options.Params, struct()), ...
                            Name = options.Name, Evaluator = options.Evaluator);
                        if needInit
                            extra = setdiff(given, probe.Variables, "stable");
                        else
                            extra = given(~ismember(lower(given), lower(probe.Variables)));
                            if ~isempty(extra)
                                phasecont.Model.unknownForEditor(extra, probe.Variables);
                            end
                        end
                    catch probeErr
                        if probeErr.identifier == "phasecont:model:unknownInit"
                            rethrow(probeErr);
                        end
                    end
                end
                if ~isempty(extra)
                    phasecont.internal.displayError("phasecont:model:unknownInit", ...
                        "Init has names that are not states of the model: %s.", ...
                        join(extra, ", "));
                end
                if needInit
                    % The editor places these lines itself.
                    phasecont.Model.nameArgument(err, text, source);
                end
                rethrow(err);
            end
            if ~needInit
                % The editor's Init names match the variables without case, as
                % the engine reads them. No two variables differ in case only.
                extra = given(~ismember(lower(given), lower(obj.Variables)));
                if ~isempty(extra)
                    phasecont.Model.unknownForEditor(extra, obj.Variables);
                end
                obj.forgetInit(obj.Variables(~ismember(lower(obj.Variables), lower(given))));
                return
            end
            missing = setdiff(obj.Variables, given, "stable");
            if needInit && ~isempty(missing)
                phasecont.internal.displayError("phasecont:model:missingInit", ...
                    "No initial value for %s. Give one in Init.", ...
                    join(missing, ", "));
            end
            extra = setdiff(given, obj.Variables, "stable");
            if ~isempty(extra)
                phasecont.internal.displayError("phasecont:model:unknownInit", ...
                    "Init has names that are not states of the model: %s.", ...
                    join(extra, ", "));
            end
            obj.forgetInit(missing);
        end

        function nameArgument(err, text, source)
            % An error on a par or init line that was added to TEXT is about
            % Params or Init: raise it with the name of the argument in place
            % of a line and column that the caller never wrote. Every other
            % error is left to the caller.
            if err.identifier ~= "phasecont:engine:model"
                return
            end
            tok = regexp(char(err.message), '^.*?:(\d+):(\d+):\s*(.*)$', ...
                "tokens", "once");
            if isempty(tok)
                return
            end
            lines = splitlines(source);
            row = str2double(tok{1});
            own = splitlines(text);
            if own(end) == ""
                own(end) = [];
            end
            done = find(~cellfun(@isempty, regexpi(cellstr(own), ...
                '^\s*d(one)?\s*(#.*)?$', 'once')), 1);
            if isempty(done)
                done = numel(own) + 1;
            end
            if row < done || row > numel(lines)
                return
            end
            line = char(lines(row));
            box = "";
            if startsWith(line, "par ")
                box = "Params";
            elseif startsWith(line, "init ")
                box = "Init";
            end
            [at, names] = regexp(line, '[A-Za-z_]\w*(?==)', "start", "match");
            if box == "" || isempty(at)
                return
            end
            k = max(1, nnz(at <= str2double(tok{2})));
            phasecont.internal.displayError("phasecont:engine:model", ...
                "%s.%s: %s", box, names{k}, tok{3});
        end

        function unknownForEditor(extra, variables)
            % The message of the editor route for Init names that no variable
            % has: it says what the variables are.
            phasecont.internal.displayError("phasecont:model:unknownInit", ...
                "No variable has the name %s. The variables of the model are %s.", ...
                join(extra, ", "), join(variables, ", "));
        end

        function s = emptyAotInfo()
            s = struct("Compiler", "", "Version", "", "Flags", "", "Library", "");
        end

        function [ok, aot] = compileAot(id)
            % Build and load the AOT library for model id. On any failure
            % warn and return ok = false; the caller then builds the JIT.
            % aotBuild rebuilds a cached library that does not match its
            % record. A library that still does not load has its folder
            % removed and is built and loaded once more before the load
            % failure is reported.
            ok = false;
            aot = phasecont.Model.emptyAotInfo();
            for attempt = 1:2
                try
                    [lib, built] = phasecont.internal.aotBuild(id);
                catch err
                    phasecont.internal.displayWarning("phasecont:aot:compile", ...
                        "AOT compile failed, using the JIT: %s", err.message);
                    return
                end
                try
                    phasecont.internal.gateway("model_compile", id, jsonencode( ...
                        struct("evaluator", "aot", "aot_lib", char(lib))));
                    ok = true;
                    aot = built;
                    return
                catch err
                end
                if attempt == 1
                    % A folder that another process already evicted counts as
                    % removed: the retry then rebuilds it.
                    [removed, ~] = rmdir(fileparts(lib), "s");
                    removed = removed || ~isfolder(fileparts(lib));
                    if ~removed
                        break
                    end
                end
            end
            phasecont.internal.displayWarning("phasecont:aot:load", ...
                "AOT library could not be loaded, using the JIT: %s", ...
                err.message);
        end

        function names = toNames(v)
            % jsondecode gives a cell for a string list and [] for an empty one.
            if isempty(v)
                names = strings(1, 0);
            else
                names = reshape(string(v), 1, []);
            end
        end

        function s = toOptions(v)
            % The name/value list of model_info as a struct of strings.
            % jsondecode gives [] for no entries and a struct array otherwise.
            s = struct();
            for k = 1:numel(v)
                s.(matlab.lang.makeValidName(string(v(k).name))) = ...
                    string(v(k).value);
            end
        end

        function sets = toSets(v)
            % The set blocks of model_info as Sets holds them. jsondecode gives
            % [] for an empty list, also for a value that is null.
            sets = struct("Name", cell(1, 0), "Values", cell(1, 0));
            for k = 1:numel(v)
                entries = v(k).values;
                n = numel(entries);
                Name = strings(n, 1);
                Value = NaN(n, 1);
                Text = strings(n, 1);
                for i = 1:n
                    Name(i) = entries(i).name;
                    Text(i) = entries(i).text;
                    if ~isempty(entries(i).value)
                        Value(i) = entries(i).value;
                    end
                end
                sets(k).Name = string(v(k).name);
                sets(k).Values = table(Name, Value, Text);
            end
        end

        function col = toColumn(v)
            if isempty(v)
                col = zeros(0, 1);
            else
                col = double(v(:));
            end
        end

        function s = toStructs(v)
            % Diagnostics as a column struct array, 0-by-1 when empty.
            if isempty(v)
                s = repmat(struct("code", [], "severity", [], "file", [], ...
                    "line", [], "col", [], "end_line", [], "end_col", [], ...
                    "message", [], "fix_it", [], "notes", []), 0, 1);
            elseif iscell(v)
                % Entries with different fields: give each the union.
                names = strings(1, 0);
                for k = 1:numel(v)
                    names = union(names, string(fieldnames(v{k}))', "stable");
                end
                s = repmat(cell2struct(cell(numel(names), 1), names, 1), numel(v), 1);
                for k = 1:numel(v)
                    for n = string(fieldnames(v{k}))'
                        s(k).(n) = v{k}.(n);
                    end
                end
                s = s(:);
            else
                s = v(:);
            end
        end
    end
end

function freeUntaken(obj, id)
% Frees the engine model id unless obj took it.
if id ~= 0 && obj.Id ~= id
    try
        phasecont.internal.gateway("free", id);
    catch
    end
end
end
