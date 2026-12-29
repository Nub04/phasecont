classdef sessionCodec
    % Array blocks of the session file. Internal.
    %
    %   [s, coded] = phasecont.internal.sessionCodec.encode(a, compress)
    %   a = phasecont.internal.sessionCodec.decode(s, version)
    %   c = phasecont.internal.sessionCodec.elements(v) % jsondecode list to cell
    %
    % A block is {"shape":[r,c],"f64le":"<base64>"}: the r-by-c matrix as
    % row-major little-endian IEEE 754 binary64, base64 encoded (RFC 4648,
    % with padding). The bytes keep NaN payloads, infinities, -0 and
    % subnormals, and the Rust reader sees the same bits. MATLAB runs
    % little-endian on every platform the toolbox supports, so typecast needs
    % no byte swap.
    %
    % Version 2 also allows {"shape":[r,c],"xor1":"<base64>"}: the values
    % column by column (MATLAB order), each coded against the one before it
    % (SPEC 8af-4). The engine codes and decodes it through
    % pckern("codec", ...), so the bits are the ones the Rust reader gets. A
    % block is written as xor1 only when that takes fewer than 8*r*c bytes.

    properties (Constant)
        % The newest session version this build reads and writes.
        Version = 2
        % The deepest JSON nesting a file may have (the limit of pc-cli).
        MaxDepth = 128
    end

    methods (Static)
        function [s, coded] = encode(a, compress)
            % S is the block of A. With COMPRESS true, S is an "xor1" block
            % when that is shorter than the "f64le" one, and CODED says so.
            arguments
                a (:,:) double
                compress (1,1) logical = false
            end
            [r, c] = size(a);
            coded = false;
            if compress && ~isempty(a)
                b = phasecont.internal.gateway("codec", "encode", a);
                if numel(b) < 8*numel(a)
                    s = struct("shape", [r c], ...
                        "xor1", string(base64Text(b)));
                    coded = true;
                    return
                end
            end
            bytes = typecast(reshape(a.', 1, []), "uint8");
            if isempty(bytes)
                text = "";
            else
                text = string(base64Text(bytes));
            end
            s = struct("shape", [r c], "f64le", text);
        end

        function a = decode(s, version)
            % A is the matrix of the block S, read from a file of VERSION.
            arguments
                s
                version (1,1) double = phasecont.internal.sessionCodec.Version
            end
            if ~(isstruct(s) && isscalar(s) && isfield(s, "shape"))
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "An array block needs ""shape"" and ""f64le"" or ""xor1"".");
            end
            if isfield(s, "xor1")
                if isfield(s, "f64le")
                    phasecont.internal.displayError("phasecont:session:badFile", ...
                        "An array block holds ""f64le"" or ""xor1"", not both.");
                end
                a = phasecont.internal.sessionCodec.decodeXor1(s, version);
                return
            end
            if ~isfield(s, "f64le")
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "An array block needs ""shape"" and ""f64le"" or ""xor1"".");
            end
            shape = phasecont.internal.sessionCodec.shapeOf(s);
            bytes = phasecont.internal.sessionCodec.base64(s.f64le, "f64le");
            if numel(bytes) ~= 8*prod(shape)
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "An array block of shape [%d,%d] needs %d bytes, not %d.", ...
                    shape(1), shape(2), 8*prod(shape), numel(bytes));
            end
            if isempty(bytes)
                a = zeros(shape);
            else
                a = reshape(typecast(bytes(:).', "double"), shape(2), shape(1)).';
            end
        end

        function c = elements(v)
            % A JSON array of objects as jsondecode returns it: a struct
            % array, a cell (the objects have different fields) or [].
            if isempty(v)
                c = cell(1, 0);
            elseif iscell(v)
                c = v(:).';
            elseif isstruct(v)
                c = num2cell(v(:).');
            else
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Expected a list of objects in the session file.");
            end
        end

        function [s, coded] = runStruct(rec, compress)
            % The JSON struct of one RunRecord. Lists are cell arrays so that
            % jsonencode writes arrays for one entry and for none. With
            % COMPRESS true a block may be xor1; CODED says whether one is.
            arguments
                rec
                compress (1,1) logical = false
            end
            coded = false;
            function b = enc(a)
                [b, k] = phasecont.internal.sessionCodec.encode(a, compress);
                coded = coded || k;
            end
            s = struct("kind", rec.Kind, "problem", rec.Problem, ...
                "type", rec.Type, "free", {cellstr(rec.Free)}, ...
                "grid", {num2cell(rec.Grid)}, "n", rec.N, ...
                "u0", enc(rec.U0.'), "p", enc(rec.P.'));
            if rec.Kind == "equilibrium"
                ev = rec.Result.Eigenvalues(:).';
                s.result = struct("u", enc(rec.Result.U(:).'), ...
                    "eig_re", enc(real(ev)), "eig_im", enc(imag(ev)));
                return
            end
            if nargin < 5
                tol = 1e-8;
            end
            nb = rec.branchCount();
            rows = cell(1, nb);
            sp = cell(1, nb);
            for b = 1:nb
                % One row per point: the engine matrices are stride-by-count.
                pts = rec.Points{b};
                if isempty(pts)
                    pts = zeros(rec.Stride, 0);
                end
                spc = rec.Specials{b};
                if isempty(spc)
                    spc = zeros(rec.Stride, 0);
                end
                rows{b} = enc(pts.');
                sp{b} = enc(spc.');
            end
            s.status = rec.Json;
            s.rows = rows;
            s.specials = sp;
        end

        function writeFile(file, header, model, records, items, compress, app)
            % Write a session file.
            %   header   struct: Created, EngineName, EngineVersion, Platform, Matlab
            %   model    struct: Name, Source, Sha256, Evaluator
            %   records  cell of RunRecord
            %   items    k-by-2 [run branch], counted from 1; an equilibrium has branch 0
            %   compress true writes xor1 blocks where they are shorter
            %   app      the object "app" of the file, see appendApp; none
            %            when it has no field
            % The file is version 2 when some block is xor1 and version 1
            % otherwise, so a reader of version 1 still reads it. FILE is
            % replaced only when the whole text is written, see replaceFile.
            arguments
                file
                header
                model
                records
                items
                compress (1,1) logical = false
                app (1,1) struct = struct()
            end
            runs = cell(1, numel(records));
            any_coded = false;
            for k = 1:numel(records)
                [runs{k}, coded] = phasecont.internal.sessionCodec.runStruct( ...
                    records{k}, compress);
                any_coded = any_coded || coded;
            end
            version = 1;
            if any_coded
                version = phasecont.internal.sessionCodec.Version;
            end
            list = cell(1, size(items, 1));
            for k = 1:size(items, 1)
                list{k} = struct("run", items(k, 1), "branch", items(k, 2));
            end
            % jsonencode takes most of the time of a save to escape the base64
            % texts, which need no escaping: they go in after it.
            [runs, blobs] = emptyBlocks(runs);
            s = struct("format", "phasecont-session", "version", version, ...
                "created", header.Created, ...
                "engine", struct("name", header.EngineName, "version", header.EngineVersion), ...
                "platform", header.Platform, "matlab", header.Matlab, ...
                "precision", "f64", ...
                "model", struct("name", model.Name, "source", model.Source, ...
                    "sha256", model.Sha256, "evaluator", model.Evaluator), ...
                "runs", {runs}, "items", {list});
            text = [fillBlocks(jsonencode(s, PrettyPrint = true), blobs, file), newline];
            if ~isempty(fieldnames(app))
                text = phasecont.internal.sessionCodec.withApp(text, app);
            end
            phasecont.internal.sessionCodec.replaceFile(file, ...
                unicode2native(char(text), "UTF-8"));
        end

        function replaceFile(file, bytes, writer)
            % Make BYTES the content of FILE. The bytes go to a new file in
            % the same folder, which takes the name of FILE only when all of
            % them are on disk, so a failed write leaves FILE as it was. The
            % new file has the access rights of the old one. A link stays a
            % link: the file it points to is replaced. WRITER is fwrite; a
            % test passes another. Every error is phasecont:session:badFile
            % with the reason.
            arguments
                file (1,1) string
                bytes uint8
                writer (1,1) function_handle = @fwrite
            end
            import phasecont.internal.sessionCodec
            if isfolder(file)
                sessionCodec.cannotWrite(file, "it is a folder");
            end
            target = file;
            if isSymbolicLink(file) && usejava("jvm")
                % dir gives the absolute folder; Java does not follow cd.
                d = dir(file);
                if isscalar(d)
                    link = java.io.File(fullfile(d.folder, d.name));
                    target = string(link.getCanonicalPath());
                end
            end
            if isfile(target)
                % A file that cannot be opened for writing is not replaced.
                [fid, why] = fopen(target, "a");
                if fid < 0
                    sessionCodec.cannotWrite(file, why);
                end
                fclose(fid);
            end
            % The rights as they are now, for a replacement that does not keep
            % them.
            access = accessList(target);
            [~, part] = fileparts(tempname);
            part = fullfile(fileparts(target), part + ".tmp");
            [fid, why] = fopen(part, "w");
            if fid < 0
                sessionCodec.cannotWrite(file, why);
            end
            try
                if isfile(target)
                    % Before the bytes, so that nobody new can read them.
                    keepRights(target, part);
                end
                count = writer(fid, bytes, "uint8");
                closed = fclose(fid);
                fid = -1;
                made = dir(part);
                if count ~= numel(bytes) || closed ~= 0 ...
                        || ~isscalar(made) || made.bytes ~= numel(bytes)
                    sessionCodec.cannotWrite(file, ...
                        "not all bytes could be written; is the disk full?");
                end
                [moved, why] = takeName(part, target);
                if ~moved
                    sessionCodec.cannotWrite(file, why);
                end
                restoreAccessList(target, access, file);
            catch err
                if fid > 0
                    fclose(fid);
                end
                if isfile(part)
                    delete(part);
                end
                rethrow(err)
            end
        end

        function S = readFile(file)
            % Read and check a session file of version 1 or 2. S has the fields
            % Created, EngineName, EngineVersion, Platform, Matlab, Model
            % (Name, Source, Sha256, Evaluator), Records (cell of RunRecord)
            % and Items (k-by-2). Every error is phasecont:session:badFile.
            file = string(file);
            if isfolder(file)
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Cannot read ""%s"": it is a folder.", file);
            end
            if ~isfile(file)
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Cannot read ""%s"": no such file.", file);
            end
            try
                [fid, why] = fopen(file, "r");
                if fid < 0
                    error("phasecont:session:badFile", "%s", why);
                end
                closer = onCleanup(@() fclose(fid));
                bytes = fread(fid, Inf, "*uint8").';
                clear closer
                text = native2unicode(bytes, "UTF-8");
            catch err
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Cannot read ""%s"": %s", file, err.message);
            end
            % native2unicode turns a byte that is not UTF-8 into U+FFFD, so
            % the text encodes back to other bytes unless the file was UTF-8.
            if ~isequal(unicode2native(text, "UTF-8"), bytes)
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Cannot read ""%s"": the file is not valid UTF-8.", file);
            end
            text = phasecont.internal.sessionCodec.noBom(text);
            phasecont.internal.sessionCodec.checkJsonText(text, "A session file");
            try
                v = jsondecode(text);
            catch err
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Not valid JSON: %s", err.message);
            end
            S = phasecont.internal.sessionCodec.parse(v);
        end

        function appendApp(file, app)
            % Add the object "app" (the settings of the phase-plane app, a
            % scalar struct) to a session file that writeFile wrote. The
            % file keeps its version: readers of the session ignore fields
            % they do not know, and a file without "app" is a file of the
            % app in its default settings. A file has one "app" object: the
            % fields of APP are added to the one that is there.
            file = string(file);
            fid = fopen(file, "r");
            if fid < 0
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "Cannot read ""%s"".", file);
            end
            bytes = fread(fid, Inf, "*uint8").';
            fclose(fid);
            text = phasecont.internal.sessionCodec.noBom(native2unicode(bytes, "UTF-8"));
            % Take out an "app" that is there (the last member, as written
            % by withApp) and keep its fields that APP does not name. A
            % JSON string holds no raw newline, so the match is not inside
            % one.
            old = phasecont.internal.sessionCodec.readApp(file);
            at = strfind(text, [',', newline, '    "app": ']);
            if ~isempty(old) && ~isempty(at)
                text = [text(1:at(end)-1), newline, '}', newline];
                for name = string(fieldnames(old)).'
                    if ~isfield(app, name)
                        app.(name) = old.(name);
                    end
                end
            end
            text = phasecont.internal.sessionCodec.withApp(text, app);
            phasecont.internal.sessionCodec.replaceFile(file, ...
                unicode2native(text, "UTF-8"));
        end

        function app = readApp(file)
            % The "app" object of a session file as a struct, or [] when the
            % file has none (the app then opens with its default settings).
            file = string(file);
            fid = fopen(file, "r");
            if fid < 0
                app = [];
                return
            end
            bytes = fread(fid, Inf, "*uint8").';
            fclose(fid);
            try
                v = jsondecode(phasecont.internal.sessionCodec.noBom( ...
                    native2unicode(bytes, "UTF-8")));
            catch
                app = [];
                return
            end
            if isstruct(v) && isscalar(v) && isfield(v, "app") && isstruct(v.app)
                app = v.app;
            else
                app = [];
            end
        end

        function text = noBom(text)
            % TEXT without the byte order mark that some editors write.
            if ~isempty(text) && text(1) == char(65279)
                text = text(2:end);
            end
        end

        function checkJsonText(text, what)
            % Refuse TEXT before jsondecode when it is not an object or when
            % it nests deeper than MaxDepth levels (the limit of the Rust
            % reader). jsondecode recurses once per level, so a file of a
            % million open brackets ends MATLAB. Brackets inside strings do
            % not count. The scan has no loop over the characters and keeps
            % arrays only for the quotes, backslashes and brackets, so its
            % temporaries are as long as their count and not as the text.
            import phasecont.internal.sessionCodec
            c = char(text);
            first = find(~isspace(c), 1);
            if isempty(first) || c(first) ~= '{'
                sessionCodec.fail("%s must start with a JSON object (""{"").", what);
            end
            q = find(c == '"');
            bs = find(c == '\');
            % A quote starts or ends a string unless an odd number of
            % backslashes comes right before it. A run of backslashes ends
            % at the last position of bs before a gap; the quote after a
            % run of odd length is escaped.
            if ~isempty(q) && ~isempty(bs)
                runStart = [1, find(diff(bs) > 1) + 1];
                runEnd = [runStart(2:end) - 1, numel(bs)];
                runLen = bs(runEnd) - bs(runStart) + 1;
                [hit, at] = ismember(q - 1, bs(runEnd));
                escaped = hit;
                escaped(hit) = bitand(runLen(at(hit)), 1) == 1;
                q = q(~escaped);
            end
            % A bracket is outside a string when an even number of real
            % quotes comes before it (edges 0, q..., n+1 make bin k hold
            % k-1 quotes). The low bits of the code tell an opening bracket
            % from a closing one: [ and { end in binary 1011, ] and } in
            % 1101, so bitand(code, 2) is 2 for an opening bracket and 0
            % for a closing one.
            br = find(c == '[' | c == '{' | c == ']' | c == '}');
            outside = bitand(discretize(br, [0; q(:); numel(c) + 1]), 1) == 1;
            br = br(outside);
            step = bitand(double(c(br)), 2) - 1;
            if max(cumsum(step)) > sessionCodec.MaxDepth
                sessionCodec.fail("%s is nested deeper than %d levels.", ...
                    what, sessionCodec.MaxDepth);
            end
        end

        function checkModelCounts(S, nVars, nPars, isMap)
            % Check the sizes of the records of the session S against the
            % rebuilt model: NVARS variables, NPARS parameters, a map or
            % not. Every error is phasecont:session:badFile and names the
            % field.
            import phasecont.internal.sessionCodec
            for k = 1:numel(S.Records)
                rec = S.Records{k};
                ctx = sprintf("runs[%d]", k - 1);
                if rec.N ~= nVars
                    sessionCodec.fail("%s.n is %d but the model has %d variables.", ...
                        ctx, rec.N, nVars);
                end
                if numel(rec.P) ~= nPars
                    sessionCodec.fail("%s.p has %d entries but the model has %d parameters.", ...
                        ctx, numel(rec.P), nPars);
                end
                if rec.Kind ~= "continuation" && numel(rec.U0) ~= nVars
                    sessionCodec.fail("%s.u0 has %d entries but the model has %d variables.", ...
                        ctx, numel(rec.U0), nVars);
                end
                if rec.Kind == "equilibrium" && numel(rec.Result.U) ~= nVars
                    sessionCodec.fail("%s.result.u has %d entries but the model has %d variables.", ...
                        ctx, numel(rec.Result.U), nVars);
                end
                % Only an "ITER" run on a model that is not a map is refused
                % here. A run of another type on a map still loads, as in
                % 1.0.0: such a session from before map support replays and
                % fails run by run with the refusal of Section 8v.
                if rec.Kind == "simulate" && rec.Type == "ITER" && ~isMap
                    sessionCodec.fail("%s.type is ""ITER"" but the model is not a map.", ctx);
                end
            end
        end

        function S = parse(v)
            % Check the decoded JSON of a session file. See readFile.
            import phasecont.internal.sessionCodec
            if ~(isstruct(v) && isscalar(v))
                sessionCodec.fail("A session file holds one JSON object.");
            end
            if ~(isfield(v, "format") && sessionCodec.isText(v.format) ...
                    && string(v.format) == "phasecont-session")
                sessionCodec.fail("""format"" must be ""phasecont-session"".");
            end
            if ~isfield(v, "version") || ~(isnumeric(v.version) && isscalar(v.version))
                sessionCodec.fail("version: expected a count.");
            end
            if ~any(v.version == 1:sessionCodec.Version)
                sessionCodec.fail("unsupported session version %g; this build reads versions 1 and 2", ...
                    v.version);
            end
            version = double(v.version);
            if sessionCodec.str(v, "precision", "session") ~= "f64"
                sessionCodec.fail("precision: only ""f64"" is supported.");
            end
            engine = sessionCodec.obj(v, "engine", "session");
            model = sessionCodec.obj(v, "model", "session");
            S = struct();
            S.Created = sessionCodec.str(v, "created", "session");
            S.EngineName = sessionCodec.str(engine, "name", "engine");
            S.EngineVersion = sessionCodec.str(engine, "version", "engine");
            S.Platform = sessionCodec.str(v, "platform", "session");
            S.Matlab = sessionCodec.str(v, "matlab", "session");
            S.Model = struct( ...
                "Name", sessionCodec.str(model, "name", "model"), ...
                "Source", sessionCodec.str(model, "source", "model"), ...
                "Sha256", sessionCodec.str(model, "sha256", "model"), ...
                "Evaluator", sessionCodec.str(model, "evaluator", "model"));
            if ~any(S.Model.Evaluator == ["jit" "fallback" "aot"])
                sessionCodec.fail("model.evaluator is ""%s""; it must be ""jit"", ""fallback"" or ""aot"".", ...
                    S.Model.Evaluator);
            end
            % The states without an initial value (Session.save); any
            % other form of the entry is ignored, as other app fields are.
            S.MissingInit = strings(1, 0);
            if isfield(v, "app") && isstruct(v.app) && isscalar(v.app) ...
                    && isfield(v.app, "missing_init") && iscellstr(v.app.missing_init)
                S.MissingInit = reshape(string(v.app.missing_init), 1, []);
            end
            runs = sessionCodec.list(v, "runs", "session");
            S.Records = cell(1, numel(runs));
            for k = 1:numel(runs)
                S.Records{k} = sessionCodec.parseRun(runs{k}, ...
                    sprintf("runs[%d]", k - 1), S.Model.Sha256, version);
            end
            items = sessionCodec.list(v, "items", "session");
            S.Items = zeros(numel(items), 2);
            for k = 1:numel(items)
                ctx = sprintf("items[%d]", k - 1);
                it = items{k};
                if ~(isstruct(it) && isscalar(it))
                    sessionCodec.fail("%s: expected an object.", ctx);
                end
                S.Items(k, :) = [sessionCodec.count(it, "run", ctx), ...
                    sessionCodec.count(it, "branch", ctx)];
                r = S.Items(k, 1);
                b = S.Items(k, 2);
                if r < 1 || r > numel(S.Records)
                    sessionCodec.fail("%s: run %d does not exist.", ctx, r);
                end
                rec = S.Records{r};
                if rec.Kind == "equilibrium"
                    ok = b == 0;
                else
                    ok = b >= 1 && b <= rec.branchCount();
                end
                if ~ok
                    sessionCodec.fail("%s: branch %d does not exist in run %d.", ctx, b, r);
                end
            end
        end

        function rec = parseRun(r, ctx, sha, version)
            % One run object of a file of VERSION as a RunRecord.
            import phasecont.internal.sessionCodec
            if ~(isstruct(r) && isscalar(r))
                sessionCodec.fail("%s: expected an object.", ctx);
            end
            kind = sessionCodec.str(r, "kind", ctx);
            if ~any(kind == ["continuation" "simulate" "equilibrium"])
                sessionCodec.fail("%s.kind: ""%s"" is not continuation, simulate or equilibrium.", ...
                    ctx, kind);
            end
            problem = sessionCodec.str(r, "problem", ctx);
            if ~phasecont.internal.plainProblem(problem)
                % The text is sent to the engine again by replay and by a
                % run from a thinned Trajectory, and the engine's refusal
                % quotes it, so the message here quotes nothing of it.
                sessionCodec.fail("%s.problem: expected the text of a problem, " + ...
                    "which has only letters, digits, spaces and the " + ...
                    "characters _ . , : "" [ ] { } + -.", ctx);
            end
            f = struct("Kind", kind, "Problem", problem, ...
                "Type", sessionCodec.str(r, "type", ctx), ...
                "Free", sessionCodec.strings(r, "free", ctx), ...
                "Grid", sessionCodec.counts(r, "grid", ctx), ...
                "N", sessionCodec.count(r, "n", ctx), "ModelSha", sha);
            f.U0 = sessionCodec.block(r, "u0", ctx, version);
            f.P = sessionCodec.block(r, "p", ctx, version);
            f.U0 = f.U0(:);
            f.P = f.P(:);
            if kind == "equilibrium"
                rctx = ctx + ".result";
                if ~isfield(r, "result") || ~(isstruct(r.result) && isscalar(r.result))
                    sessionCodec.fail("%s: expected an object.", rctx);
                end
                u = sessionCodec.block(r.result, "u", rctx, version);
                re = sessionCodec.block(r.result, "eig_re", rctx, version);
                im = sessionCodec.block(r.result, "eig_im", rctx, version);
                if numel(re) ~= numel(im)
                    sessionCodec.fail("%s: eig_re and eig_im differ in length.", rctx);
                end
                f.Result = struct("U", u(:), "Eigenvalues", complex(re(:), im(:)));
                rec = phasecont.internal.RunRecord(f);
                return
            end
            f.Json = sessionCodec.str(r, "status", ctx);
            sessionCodec.checkJsonText(f.Json, ctx + ".status");
            try
                st = phasecont.internal.Run.decode(char(f.Json));
            catch
                sessionCodec.fail("%s.status: not a JSON object.", ctx);
            end
            need = ["stride" "kind" "n" "state" "branches"];
            if ~all(isfield(st, need)) || ~isnumeric(st.stride) || ~isscalar(st.stride) ...
                    || (~isempty(st.branches) && ~all(isfield(st.branches, ["points" "specials"])))
                sessionCodec.fail("%s.status: missing stride, kind, n, state or branch fields.", ctx);
            end
            for b = 1:numel(st.branches)
                pts = st.branches(b).points;
                if ~(isnumeric(pts) && isscalar(pts) && isfinite(pts) && pts >= 0 ...
                        && pts == fix(pts))
                    sessionCodec.fail("%s.status: branch %d needs a count of points.", ctx, b);
                end
                sessionCodec.checkLabels(st.branches(b).specials, ctx, b);
            end
            rows = sessionCodec.blocks(r, "rows", ctx, version);
            sp = sessionCodec.blocks(r, "specials", ctx, version);
            if numel(rows) ~= numel(sp)
                sessionCodec.fail("%s: %d row blocks but %d special blocks.", ...
                    ctx, numel(rows), numel(sp));
            end
            if numel(st.branches) ~= numel(rows)
                sessionCodec.fail("%s: the status lists %d branches but the file has %d row blocks.", ...
                    ctx, numel(st.branches), numel(rows));
            end
            for b = 1:numel(rows)
                if size(rows{b}, 2) ~= st.stride || size(sp{b}, 2) ~= st.stride ...
                        || size(rows{b}, 1) ~= st.branches(b).points ...
                        || size(sp{b}, 1) ~= numel(st.branches(b).specials)
                    sessionCodec.fail("%s: the blocks of branch %d do not match the status.", ...
                        ctx, b);
                end
                rows{b} = rows{b}.';
                sp{b} = sp{b}.';
            end
            f.Points = rows;
            f.Specials = sp;
            f.Stride = st.stride;
            rec = phasecont.internal.RunRecord(f);
        end

        function r = compareArrays(a, b)
            % Compare a new array A with a stored array B. Same needs equal
            % sizes, equal NaN positions and identical infinities. MaxRelDiff
            % is max |a-b|/max(1,|b|) over the finite entries. Identical is
            % bit equality.
            r = struct("Same", false, "MaxRelDiff", Inf, "Identical", false);
            if ~isequal(size(a), size(b))
                return
            end
            if isempty(a)
                r = struct("Same", true, "MaxRelDiff", 0, "Identical", true);
                return
            end
            if ~isequal(isnan(a), isnan(b))
                return
            end
            ia = isinf(a);
            if ~isequal(ia, isinf(b)) || ~isequal(a(ia), b(ia))
                return
            end
            fin = isfinite(a);
            md = 0;
            if any(fin(:))
                md = max(abs(a(fin) - b(fin)) ./ max(1, abs(b(fin))));
            end
            same = isequal(typecast(a(:), "uint64"), typecast(b(:), "uint64"));
            r = struct("Same", true, "MaxRelDiff", md, "Identical", same);
        end

        function c = compareStatus(newJson, storedJson)
            % Compare two final status strings: kind, n, stride, state, the
            % branch count, the points of each branch (Structure); the stop
            % reasons (Stops), the special points' label and index (Labels)
            % and their coefficients and the warnings (Details).
            % NEWJSON may be the decoded status.
            import phasecont.internal.sessionCodec
            if isstruct(newJson)
                ns = newJson;
            else
                ns = phasecont.internal.Run.decode(char(newJson));
            end
            ss = phasecont.internal.Run.decode(char(storedJson));
            same = @(k) isequal(sessionCodec.pick(ns, k), sessionCodec.pick(ss, k));
            c = struct("Structure", same("kind") && same("n") && same("stride") ...
                && numel(ns.branches) == numel(ss.branches), ...
                "Labels", true, "Stops", same("state"), "Details", true, ...
                "Notes", strings(0, 1));
            for b = 1:min(numel(ns.branches), numel(ss.branches))
                nb = ns.branches(b);
                sb = ss.branches(b);
                if ~isequal(sessionCodec.pick(nb, "points"), sessionCodec.pick(sb, "points"))
                    c.Structure = false;
                    c.Notes(end+1, 1) = sprintf("branch %d: point counts differ", b);
                end
                if ~isequal(sessionCodec.pick(nb, "stop"), sessionCodec.pick(sb, "stop"))
                    c.Stops = false;
                    c.Notes(end+1, 1) = sprintf("branch %d: stop reasons differ", b);
                end
                if ~isequal(sessionCodec.keys(nb), sessionCodec.keys(sb))
                    c.Labels = false;
                    c.Notes(end+1, 1) = sprintf("branch %d: special points differ", b);
                else
                    for what = sessionCodec.detailDiffs(nb, sb).'
                        c.Details = false;
                        c.Notes(end+1, 1) = sprintf("branch %d: %s", b, what);
                    end
                end
            end
        end

        function notes = detailDiffs(nb, sb)
            % What branch status NB says about its special points and its
            % run apart from labels, indexes and numbers of the blocks:
            % the coefficients of each special point and the warnings. A
            % value the file does not store (absent or null) is not
            % compared.
            import phasecont.internal.sessionCodec
            shown = 3;
            notes = strings(0, 1);
            ns = sessionCodec.pick(nb, "specials");
            ss = sessionCodec.pick(sb, "specials");
            changed = @(was, is) ~isempty(was) && ~isequal(was, is);
            for k = 1:min(numel(ns), numel(ss))
                names = strings(1, 0);
                for key = ["coefficient" "coefficient2" "omega" "normalization" "refined"]
                    if changed(sessionCodec.pick(ss(k), key), sessionCodec.pick(ns(k), key))
                        names(end+1) = key; %#ok<AGROW>
                    end
                end
                was = sessionCodec.pick(ss(k), "coefficients");
                is = sessionCodec.pick(ns(k), "coefficients");
                if isstruct(was)
                    for f = string(fieldnames(was)).'
                        v = [];
                        if isstruct(is) && isfield(is, f)
                            v = is.(f);
                        end
                        if changed(was.(f), v)
                            names(end+1) = f; %#ok<AGROW>
                        end
                    end
                end
                if ~isempty(names)
                    label = sessionCodec.pick(ss(k), "label");
                    verb = "differ";
                    if isscalar(names)
                        verb = "differs";
                    end
                    notes(end+1, 1) = sprintf("special point %d (%s): %s %s", ...
                        k, string(label), strjoin(names, ", "), verb); %#ok<AGROW>
                end
            end
            if numel(notes) > shown
                more = numel(notes) - shown;
                notes = [notes(1:shown); sprintf("%d more special points differ", more)];
            end
            if isfield(sb, "warnings") ...
                    && ~isequal(sessionCodec.asList(sessionCodec.pick(nb, "warnings")), ...
                    sessionCodec.asList(sb.warnings))
                notes(end+1, 1) = "warnings differ";
            end
        end

        function v = asList(v)
            % A list of texts as a string column, however jsondecode gave
            % it; a value of another form, from a changed file, stays.
            if isempty(v) || iscellstr(v) || ischar(v) || isstring(v)
                v = reshape(string(v), [], 1);
            end
        end

        function [points, specials, ns, compared, late] = cutToStored(rec, points, specials, ns, ss, tol)
            % A run that was cancelled holds the first points of its
            % branch, and the rerun goes on to the end: cut the rerun down
            % to what the file holds, so that the two compare. A branch
            % that stopped for another reason before the cancel stays
            % whole. The last stored point of a cancelled branch can come
            % from a step that the cancel cut short, so it may differ, and
            % so may a special point found at it or left unrefined.
            % COMPARED counts the stored points that are compared and LATE
            % notes each last point that is not.
            import phasecont.internal.sessionCodec
            compared = 0;
            late = strings(0, 1);
            ns.state = ss.state;
            nb = numel(ss.branches);
            ns.branches = ns.branches(1:min(end, nb));
            points = points(1:min(end, nb));
            specials = specials(1:min(end, nb));
            for b = 1:min(nb, numel(rec.Points))
                old = ss.branches(b);
                rows = rec.Points{b};
                n = size(rows, 2);
                compared = compared + n;
                if ~isequal(sessionCodec.pick(old, "stop"), 'Cancelled') ...
                        || b > numel(points) || size(points{b}, 2) < n ...
                        || size(points{b}, 1) ~= size(rows, 1)
                    continue
                end
                data = points{b}(:, 1:n);
                if n > 0
                    r = sessionCodec.compareArrays(data(:, n), rows(:, n));
                    if ~r.Same || r.MaxRelDiff > tol
                        data(:, n) = rows(:, n);
                        compared = compared - 1;
                        late(end+1, 1) = sprintf("branch %d: the last stored point " ...
                            + "differs and is not compared, as a cancel can cut " ...
                            + "its step short", b); %#ok<AGROW>
                    end
                end
                points{b} = data;
                [ns.branches(b).specials, specials{b}] = sessionCodec.cutSpecials( ...
                    old, rec.Specials{b}, ns.branches(b).specials, specials{b}, n);
                ns.branches(b).points = n;
                ns.branches(b).stop = old.stop;
                ns.branches(b).warnings = sessionCodec.pick(old, "warnings");
            end
        end

        function [list, data] = cutSpecials(old, rows, fresh, freshRows, n)
            % The special points of a cut branch of N points: for each
            % stored one the point of the rerun with its label and index,
            % or the stored one where the cancel excuses it. A point that
            % the rerun finds before the last stored point and the file
            % lacks stays, and so fails.
            import phasecont.internal.sessionCodec
            pick = @sessionCodec.pick;
            was = sessionCodec.pick(old, "specials");
            list = fresh;
            data = freshRows;
            if numel(was) ~= size(rows, 2) || numel(fresh) ~= size(freshRows, 2) ...
                    || size(rows, 1) ~= size(freshRows, 1)
                return
            end
            same = @(x, y) isequal(pick(x, "label"), pick(y, "label")) ...
                && isequal(pick(x, "index"), pick(y, "index"));
            % Found at the last stored point, or past it.
            isLate = @(x) pick(x, "index") + 1 >= n;
            list = reshape(was, [], 1);
            keep = false(numel(list), 1);
            data = zeros(size(rows, 1), 0);
            for k = 1:numel(list)
                j = find(arrayfun(@(f) same(f, was(k)), fresh), 1);
                if ~isempty(j) && isequal(pick(fresh(j), "refined"), pick(was(k), "refined"))
                    for name = string(fieldnames(list)).'
                        if isfield(fresh, name)
                            list(k).(name) = fresh(j).(name);
                        end
                    end
                    data(:, end+1) = freshRows(:, j); %#ok<AGROW>
                    keep(k) = true;
                elseif ~isempty(j) || isLate(was(k)) || (isequal(pick(was(k), "label"), 'BP') ...
                        && isequal(pick(was(k), "refined"), false))
                    % The rerun drops an unrefined BP that is no branch point.
                    data(:, end+1) = rows(:, k); %#ok<AGROW>
                    keep(k) = true;
                end
            end
            list = list(keep);
            for j = 1:numel(fresh)
                if ~isLate(fresh(j)) && ~any(arrayfun(@(w) same(fresh(j), w), was))
                    if isempty(list)
                        list = fresh(j);
                    else
                        extra = list(end);
                        extra.label = fresh(j).label;
                        extra.index = fresh(j).index;
                        list(end+1, 1) = extra; %#ok<AGROW>
                    end
                    data(:, end+1) = freshRows(:, j); %#ok<AGROW>
                end
            end
        end

        function c = compareRun(rec, points, specials, json, tol)
            % Compare a stored run with a rerun. POINTS and SPECIALS are
            % 1-by-nb cells of stride-by-k matrices and JSON is the final
            % status of the rerun. C has Same, MaxRelDiff and Identical over
            % all blocks, Structure, Labels and Stops from compareStatus,
            % the point counts Stored and New per branch, and Notes. For a
            % cancelled run the rerun is cut to what the file holds
            % (cutToStored, TOL for its last point); Cancelled says so,
            % Compared counts the stored points compared, and Points and
            % Specials are the cut rerun.
            import phasecont.internal.sessionCodec
            if nargin < 5
                tol = 1e-8;
            end
            nb = rec.branchCount();
            c = struct("Same", true, "MaxRelDiff", 0, "Identical", true, ...
                "Structure", true, "Labels", true, "Stops", true, ...
                "Numbers", false, "Details", true, ...
                "Stored", cellfun(@(a) size(a, 2), rec.Points), ...
                "New", cellfun(@(a) size(a, 2), points), ...
                "Notes", strings(0, 1), "Cancelled", false, "Compared", 0);
            ss = phasecont.internal.Run.decode(char(rec.Json));
            if ss.state == "cancelled"
                c.Cancelled = true;
                [points, specials, json, c.Compared, late] = ...
                    sessionCodec.cutToStored(rec, points, specials, ...
                    phasecont.internal.Run.decode(char(json)), ss, tol);
                c.Notes = [c.Notes; late];
                % With nothing stored nothing was compared.
                c.Identical = isempty(late) && c.Compared > 0;
            end
            c.Points = points;
            c.Specials = specials;
            if numel(points) ~= nb || numel(specials) ~= nb
                c.Same = false;
                c.MaxRelDiff = Inf;
                c.Identical = false;
                c.Structure = false;
                c.Notes(end+1, 1) = sprintf("the rerun has %d branches, the file %d", ...
                    numel(points), nb);
                return
            end
            for b = 1:nb
                pairs = {points{b}, rec.Points{b}, "points"; ...
                    specials{b}, rec.Specials{b}, "special points"};
                for k = 1:2
                    r = sessionCodec.compareArrays(pairs{k, 1}, pairs{k, 2});
                    if ~r.Same
                        c.Same = false;
                        c.Notes(end+1, 1) = sprintf("branch %d: the %s differ in size, NaN or Inf", ...
                            b, pairs{k, 3});
                    end
                    c.MaxRelDiff = max(c.MaxRelDiff, r.MaxRelDiff);
                    c.Identical = c.Identical && r.Identical;
                end
            end
            s = sessionCodec.compareStatus(json, rec.Json);
            c.Structure = s.Structure;
            c.Labels = s.Labels;
            c.Stops = s.Stops;
            c.Notes = [c.Notes; s.Notes];
            % Numbers says that every stored number came back bit for bit.
            c.Numbers = c.Identical;
            c.Details = s.Details;
            c.Identical = c.Identical && s.Structure && s.Labels && s.Stops ...
                && s.Details;
        end

        function m = buildModel(S, evaluator)
            % Build the model a session file holds and check its hash.
            % EVALUATOR "" uses the "jit" or "fallback" the file records. A
            % file that records "aot" gets "", so phasecont.config("Codegen")
            % decides: what a file records must never select the C compiler
            % route.
            ev = evaluator;
            if ev == "" && any(S.Model.Evaluator == ["jit" "fallback"])
                ev = S.Model.Evaluator;
            end
            m = phasecont.Model.fromSource(S.Model.Source, Name = S.Model.Name, ...
                Evaluator = ev);
            if m.SourceSha256 ~= S.Model.Sha256
                phasecont.internal.displayError("phasecont:session:hashMismatch", ...
                    "The model source in the file hashes to %s but the file records %s.", ...
                    m.SourceSha256, S.Model.Sha256);
            end
            phasecont.internal.sessionCodec.checkModelCounts(S, numel(m.Variables), ...
                numel(m.Parameters), m.IsMap);
            m.forgetInit(S.MissingInit);
        end
    end

    methods (Static, Access = private)
        function fail(fmt, varargin)
            phasecont.internal.displayError("phasecont:session:badFile", fmt, varargin{:});
        end

        function cannotWrite(file, why)
            phasecont.internal.sessionCodec.fail( ...
                "Cannot write ""%s"": %s. An earlier file of that name is unchanged.", ...
                file, regexprep(string(why), "[.\s]+$", ""));
        end

        function text = withApp(text, app)
            % TEXT, a session file, with the object APP as its last member.
            text = char(text);
            at = find(text == '}', 1, "last");
            head = deblank(text(1:at-1));
            block = jsonencode(app, PrettyPrint = true);
            text = [head, ',', newline, '    "app": ', block, newline, '}', newline];
        end

        function tf = isText(v)
            tf = ischar(v) || (isstring(v) && isscalar(v));
        end

        function checkLabels(sp, ctx, b)
            % Every special point SP of branch B of a stored status must
            % have a label of ASCII letters and digits, the only labels
            % the engine writes. The label becomes Point.Label, which
            % error messages print, and markup there (an <a href> link to
            % a matlab: command) would run code when clicked. The error
            % does not repeat the label.
            if isempty(sp)
                return
            end
            if ~(isstruct(sp) && isfield(sp, "label"))
                phasecont.internal.sessionCodec.fail( ...
                    "%s.status: the special points of branch %d have no labels.", ctx, b);
            end
            for k = 1:numel(sp)
                v = sp(k).label;
                ok = phasecont.internal.sessionCodec.isText(v);
                if ok
                    c = char(v);
                    ok = ~isempty(c) && isrow(c) && all(('A' <= c & c <= 'Z') ...
                        | ('a' <= c & c <= 'z') | ('0' <= c & c <= '9'));
                end
                if ~ok
                    phasecont.internal.sessionCodec.fail( ...
                        "%s.status: special point %d of branch %d has a label that is not ASCII letters and digits.", ...
                        ctx, k, b);
                end
            end
        end

        function v = pick(s, key)
            % A field of a decoded status, or [] when it is absent or null.
            if isfield(s, key)
                v = s.(key);
            else
                v = [];
            end
        end

        function k = keys(branchStatus)
            % The (label, index) pairs of the special points of a branch.
            sp = phasecont.internal.sessionCodec.pick(branchStatus, "specials");
            k = cell(numel(sp), 2);
            for i = 1:numel(sp)
                k{i, 1} = phasecont.internal.sessionCodec.pick(sp(i), "label");
                k{i, 2} = phasecont.internal.sessionCodec.pick(sp(i), "index");
            end
        end

        function x = field(s, key, ctx)
            if ~isfield(s, key)
                phasecont.internal.sessionCodec.fail("%s: missing ""%s"".", ctx, key);
            end
            x = s.(key);
        end

        function t = str(s, key, ctx)
            x = phasecont.internal.sessionCodec.field(s, key, ctx);
            if ~phasecont.internal.sessionCodec.isText(x)
                phasecont.internal.sessionCodec.fail("%s.%s: expected a string.", ctx, key);
            end
            t = string(x);
        end

        function n = count(s, key, ctx)
            x = phasecont.internal.sessionCodec.field(s, key, ctx);
            if ~(isnumeric(x) && isscalar(x) && isfinite(x) && x >= 0 && x == fix(x))
                phasecont.internal.sessionCodec.fail("%s.%s: expected a count.", ctx, key);
            end
            n = double(x);
        end

        function o = obj(s, key, ctx)
            o = phasecont.internal.sessionCodec.field(s, key, ctx);
            if ~(isstruct(o) && isscalar(o))
                phasecont.internal.sessionCodec.fail("%s: expected an object.", key);
            end
        end

        function c = list(s, key, ctx)
            x = phasecont.internal.sessionCodec.field(s, key, ctx);
            if ~(isstruct(x) || iscell(x) || (isnumeric(x) && isempty(x)))
                phasecont.internal.sessionCodec.fail("%s: expected a list.", key);
            end
            c = phasecont.internal.sessionCodec.elements(x);
        end

        function t = strings(s, key, ctx)
            x = phasecont.internal.sessionCodec.field(s, key, ctx);
            if isnumeric(x) && isempty(x)
                t = strings(1, 0);
            elseif iscell(x) && all(cellfun(@phasecont.internal.sessionCodec.isText, x(:)))
                t = reshape(string(x), 1, []);
            else
                phasecont.internal.sessionCodec.fail( ...
                    "%s.%s: expected a list of strings.", ctx, key);
            end
        end

        function g = counts(s, key, ctx)
            x = phasecont.internal.sessionCodec.field(s, key, ctx);
            if isnumeric(x) && (isempty(x) || (isvector(x) && all(isfinite(x)) ...
                    && all(x >= 0) && all(x == fix(x))))
                g = reshape(double(x), 1, []);
            else
                phasecont.internal.sessionCodec.fail( ...
                    "%s.%s: expected a list of counts.", ctx, key);
            end
        end

        function a = block(s, key, ctx, version)
            x = phasecont.internal.sessionCodec.field(s, key, ctx);
            try
                a = phasecont.internal.sessionCodec.decode(x, version);
            catch err
                phasecont.internal.sessionCodec.refail(err, "%s.%s", ctx, key);
            end
        end

        function c = blocks(s, key, ctx, version)
            e = phasecont.internal.sessionCodec.list(s, key, ctx);
            c = cell(1, numel(e));
            for k = 1:numel(e)
                try
                    c{k} = phasecont.internal.sessionCodec.decode(e{k}, version);
                catch err
                    phasecont.internal.sessionCodec.refail(err, "%s.%s[%d]", ...
                        ctx, key, k - 1);
                end
            end
        end

        function refail(err, fmt, varargin)
            % Raise ERR as a bad file with the place in front, except an
            % engine that cannot run the codec, which is not the file's fault.
            if err.identifier == "phasecont:engine:load"
                rethrow(err);
            end
            phasecont.internal.sessionCodec.fail("%s: %s", ...
                sprintf(fmt, varargin{:}), err.message);
        end

        function shape = shapeOf(s)
            shape = double(s.shape(:)).';
            if ~isnumeric(s.shape) || numel(shape) ~= 2 || ~all(isfinite(shape)) ...
                    || any(shape < 0) || any(shape ~= fix(shape))
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "An array block needs a shape of two counts, [rows,cols].");
            end
        end

        function bytes = base64(t, key)
            % The bytes of the base64 text T of the field KEY of a block.
            if ~(ischar(t) || (isstring(t) && isscalar(t)))
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "The ""%s"" of an array block must be a string.", key);
            end
            text = char(t);
            if isempty(text)
                bytes = zeros(1, 0, "uint8");
                return
            end
            % RFC 4648 as the Rust reader takes it: only the alphabet, full
            % padding and zero trailing bits. base64decode is more lenient,
            % so the text is checked before it is decoded.
            if ~isCanonicalBase64(text)
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "The ""%s"" of an array block is not valid base64.", key);
            end
            bytes = base64Bytes(text);
        end

        function a = decodeXor1(s, version)
            % The matrix of an xor1 block (SPEC 8af-4).
            if version < 2
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "an ""xor1"" block needs version 2, and this file is version %g", version);
            end
            shape = phasecont.internal.sessionCodec.shapeOf(s);
            bytes = phasecont.internal.sessionCodec.base64(s.xor1, "xor1");
            n = prod(shape);
            % Each value takes 1 to 9 bytes; check before the engine allocates.
            if numel(bytes) < n || numel(bytes) > 9*n
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "An xor1 block of shape [%d,%d] needs %d to %d bytes, not %d.", ...
                    shape(1), shape(2), n, 9*n, numel(bytes));
            end
            try
                a = phasecont.internal.gateway("codec", "decode", bytes, shape(1), shape(2));
            catch err
                if err.identifier == "phasecont:engine:load"
                    rethrow(err);
                end
                phasecont.internal.displayError("phasecont:session:badFile", ...
                    "The ""xor1"" of an array block is not valid: %s", err.message);
            end
        end
    end
end

function keepRights(old, new)
% Give the file NEW the permission bits of the file OLD. Windows has none: there
% the access list is kept by takeName and restoreAccessList.
if ispc
    return
end
try
    from = filePermissions(old);
    to = filePermissions(new);
    for name = ["GroupRead" "GroupWrite" "GroupExecute" "OtherRead" ...
            "OtherWrite" "OtherExecute" "UserExecute"]
        to.(name) = from.(name);
    end
catch
    % A file system without them: NEW keeps the bits of any new file.
end
end

function [done, why] = takeName(part, target)
% Give the file PART the name TARGET, which may be taken. On Windows
% File.Replace leaves the access list of the replaced file as it was. A share
% may not support it; there movefile replaces the file, and restoreAccessList
% gives it the list of the old one.
if ispc && isfile(target)
    try
        System.IO.File.Replace(phasecont.internal.absolutePath(part), ...
            phasecont.internal.absolutePath(target), []);
        done = true;
        why = '';
        return
    catch
    end
end
[done, why] = movefile(part, target);
end

function list = accessList(file)
% The access list of FILE on Windows, [] where there is none to read.
list = [];
if ~ispc || ~isfile(file) || ~usejava("jvm")
    return
end
try
    path = java.io.File(char(phasecont.internal.absolutePath(file))).toPath();
    list = java.nio.file.Files.getAttribute(path, "acl:acl", ...
        javaArray('java.nio.file.LinkOption', 0));
catch
    % A file system without access lists: there is nothing to keep.
end
end

function restoreAccessList(target, list, file)
% Give TARGET the access list LIST when it has another one now: a
% replacement by movefile has the list of any new file.
if isempty(list)
    return
end
try
    path = java.io.File(char(phasecont.internal.absolutePath(target))).toPath();
    options = javaArray('java.nio.file.LinkOption', 0);
    if ~list.equals(java.nio.file.Files.getAttribute(path, "acl:acl", options))
        java.nio.file.Files.setAttribute(path, "acl:acl", list, options);
    end
catch err
    phasecont.internal.displayWarning("phasecont:session:rights", ...
        """%s"" is saved, but its access rights could not be kept: %s", ...
        file, err.message);
end
end

function [v, blobs] = emptyBlocks(v)
% V with "" for the text of every array block in it, and BLOBS, those texts
% in the order in which jsonencode writes their fields.
blobs = strings(1, 0);
if iscell(v)
    for k = 1:numel(v)
        [v{k}, found] = emptyBlocks(v{k});
        blobs = [blobs, found]; %#ok<AGROW>
    end
elseif isstruct(v)
    for name = string(fieldnames(v)).'
        if any(name == ["f64le" "xor1"])
            blobs(end+1) = string(v.(name)); %#ok<AGROW>
            v.(name) = "";
        else
            [v.(name), found] = emptyBlocks(v.(name));
            blobs = [blobs, found]; %#ok<AGROW>
        end
    end
end
end

function text = fillBlocks(text, blobs, file)
% The JSON TEXT of emptyBlocks, for FILE, with BLOBS in their places. A
% quote inside a JSON string follows a backslash, so these matches are the
% fields only.
at = regexp(text, '"(f64le|xor1)":\s*""', "end");
if numel(at) ~= numel(blobs)
    phasecont.internal.displayError("phasecont:session:badFile", ...
        "Cannot write '%s': the arrays do not fit the text. The file is as it was. " ...
        + "Please report this fault of PhaseCont.", file);
end
pieces = cell(1, 2*numel(at) + 1);
from = 1;
for k = 1:numel(at)
    pieces{2*k-1} = text(from:at(k)-1);
    pieces{2*k} = char(blobs(k));
    from = at(k);
end
pieces{end} = text(from:end);
text = [pieces{:}];
end

function text = base64Text(bytes)
% The base64 text (RFC 4648 with padding) of BYTES, as
% matlab.net.base64encode writes it. That function takes seconds on the
% arrays of a large run.
alphabet = base64Alphabet();
n = numel(bytes);
text = repmat('=', 1, 4 * ceil(n / 3));
% A part at a time, so that the integers in between stay small. A part holds
% whole groups of 3 bytes.
part = 3 * 2^14;
for first = 0:part:n-1
    b = reshape(bytes(first+1:min(first + part, n)), 1, []);
    pad = mod(-numel(b), 3);
    b = reshape(uint32([b, zeros(1, pad, "uint8")]), 3, []);
    v = bitor(bitor(bitshift(b(1, :), 16), bitshift(b(2, :), 8)), b(3, :));
    t = alphabet([bitshift(v, -18); bitand(bitshift(v, -12), 63); ...
        bitand(bitshift(v, -6), 63); bitand(v, 63)] + 1);
    % The characters behind the last byte stay "=".
    text(first / 3 * 4 + (1:numel(t) - pad)) = t(1:end-pad);
end
end

function bytes = base64Bytes(text)
% The bytes of TEXT, which isCanonicalBase64 accepted, as
% matlab.net.base64decode returns them in a row. That function takes longer
% on the arrays of a large run.
six = zeros(1, 256, "uint8");
six(double(base64Alphabet()) + 1) = 0:63;
n = numel(text);
pad = (text(n) == '=') + (text(n) == '=' && text(n-1) == '=');
bytes = zeros(1, n / 4 * 3 - pad, "uint8");
% A part at a time, as base64Text does; a part holds whole groups of 4.
part = 4 * 2^14;
for first = 0:part:n-1
    v = uint32(six(uint16(text(first+1:min(first + part, n))) + 1));
    v = reshape(v, 4, []);
    w = bitor(bitor(bitshift(v(1, :), 18), bitshift(v(2, :), 12)), ...
        bitor(bitshift(v(3, :), 6), v(4, :)));
    b = uint8([bitshift(w, -16); bitand(bitshift(w, -8), 255); bitand(w, 255)]);
    at = first / 4 * 3;
    keep = min(numel(b), numel(bytes) - at);
    bytes(at + (1:keep)) = b(1:keep);
end
end

function tf = isCanonicalBase64(text)
% True when TEXT, which is not empty, is what an encode of some bytes writes.
n = numel(text);
tf = isrow(text) && mod(n, 4) == 0;
if ~tf
    return
end
% The value of each character plus 1; 0 for one outside the alphabet, and
% for every character past 255.
six = zeros(1, 256, "uint8");
six(double(base64Alphabet()) + 1) = 1:64;
pad = (text(n) == '=') + (text(n) == '=' && text(n-1) == '=');
v = six(min(uint16(text(1:n-pad)), 255) + 1);
tf = all(v);
if tf && pad > 0
    % The last character before one "=" has 2 bits behind the last byte,
    % before two it has 4: they are zero.
    tf = bitand(v(end) - 1, uint8(3 + 12 * (pad == 2))) == 0;
end
end

function a = base64Alphabet()
a = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
end
