classdef ModelLoadRepairsTest < matlab.unittest.TestCase
    % Tests of what phasecont.Model, scanModel and the importers accept and
    % say: paths, file encodings, argument checks, messages and help texts.
    % Every test loads pckern.

    properties
        Dir
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (TestMethodSetup)
        function makeFolder(testCase)
            testCase.Dir = string(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
        end
    end

    methods
        function f = write(testCase, name, bytes)
            % The file NAME in the folder of the test, holding BYTES or the
            % UTF-8 bytes of a text.
            if ~isa(bytes, "uint8")
                bytes = unicode2native(char(join(string(bytes), newline)), "UTF-8");
            end
            f = fullfile(testCase.Dir, name);
            fid = fopen(f, "w");
            testCase.assertGreaterThan(fid, 0);
            closer = onCleanup(@() fclose(fid));
            fwrite(fid, bytes, "uint8");
        end

        function err = caught(testCase, fcn)
            % The error that FCN raises.
            err = MException.empty;
            try
                fcn();
            catch err
            end
            testCase.assertNotEmpty(err, "no error was raised");
        end

        function says(testCase, fcn, id, parts)
            % FCN raises ID and the message holds each of PARTS.
            err = testCase.caught(fcn);
            testCase.verifyEqual(string(err.identifier), string(id), err.message);
            for part = reshape(string(parts), 1, [])
                testCase.verifySubstring(err.message, part);
            end
        end
    end

    methods (Test)
        function aRelativeSbmlNameIsNotTakenFromThePath(testCase)
            away = fullfile(testCase.Dir, "onpath");
            mkdir(away);
            testCase.write(fullfile("onpath", "only_on_path.xml"), ...
                "<?xml version=""1.0""?><sbml/>");
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(away));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(testCase.Dir));
            testCase.verifyError( ...
                @() phasecont.Model.fromFile("only_on_path.xml"), ...
                "phasecont:import:file");
        end

        function aLocalFunctionOfAScriptSaysWhereToPutIt(testCase)
            testCase.write("ck_script.m", [
                "warning(""off"", ""backtrace"");"
                "m = phasecont.Model.fromFunction(@decay, Init = 1);"
                "function dx = decay(t, x, p)"
                "dx = -3*x;"
                "end"
                ""]);
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(testCase.Dir));
            testCase.says(@() runScript(fullfile(testCase.Dir, "ck_script.m")), ...
                "phasecont:import:unsupported", ["script" "its own .m file"]);
        end

        function aTextInitIsRefusedAndANumberInAStringIsNot(testCase)
            testCase.says(@() phasecont.Model.fromFunction( ...
                @(t, x, p) -x, Init = '12'), "phasecont:model:badValue", ...
                ["Init" "without quotes"]);
            f = testCase.write("ck_dec.m", ...
                ["function dx = ck_dec(t, x)", "dx = -x;", "end", ""]);
            testCase.verifyError(@() phasecont.Model.fromFile(f, Init = '7'), ...
                "phasecont:model:badValue");
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.verifyError(@() app.openFile(f, Init = '7'), ...
                "phasecont:model:badValue");
            m = phasecont.Model.fromFunction(@(t, x, p) -x, Init = "12");
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(m.Init, 12);
            m2 = phasecont.Model.fromFunction(@(t, x, p) -x, Init = [1; 2]);
            testCase.addTeardown(@() delete(m2));
            testCase.verifyEqual(m2.Init, [1; 2]);
        end

        function emptyTextAndNoCapturesSayWhatIsWrong(testCase)
            testCase.says(@() phasecont.Model.fromEquations(""), ...
                "phasecont:engine:model", "no ODE");
            testCase.says(@() phasecont.Model.fromEquations(strings(0, 1)), ...
                "phasecont:engine:model", "no ODE");
            testCase.says(@() phasecont.Model.fromFunction(@(t, x, p) -x, ...
                Init = 1, CapturedAsParams = "zz"), ...
                "phasecont:model:badOption", ["zz" "captured no variables"]);
        end

        function aTableAsParamsOrInitNamesFromTable(testCase)
            t = table("k", 1, VariableNames = ["Name" "Value"]);
            calls = {
                @() phasecont.Model.fromEquations("x' = -k*x", Params = t, Init = struct(x = 1))
                @() phasecont.Model.fromEquations("x' = -x", Init = t)
                @() phasecont.Model.fromFunction(@(t_, x, p) -x, Init = 1, Params = t)
                };
            for k = 1:numel(calls)
                lastwarn("");
                testCase.says(calls{k}, "phasecont:model:badValue", ...
                    ["must be a struct" "fromTable"]);
                testCase.verifyEmpty(lastwarn);
            end
            testCase.says(@() phasecont.Model.fromEquations("x' = -x", ...
                Params = [1 2], Init = struct(x = 1)), ...
                "phasecont:model:badValue", "Params");
        end

        function aBlankNameCellNamesTheRow(testCase)
            states = table(string(missing), "-x", 1, ...
                VariableNames = ["Name" "Rhs" "Init"]);
            testCase.says(@() phasecont.Model.fromTable(States = states), ...
                "phasecont:model:badName", ["States" "row 1 has no name"]);
            good = table("x", "-x", 1, VariableNames = ["Name" "Rhs" "Init"]);
            par = table(["a"; string(missing)], [1; 2], ...
                VariableNames = ["Name" "Value"]);
            testCase.says(@() phasecont.Model.fromTable(States = good, ...
                Params = par), "phasecont:model:badName", ...
                ["Params" "row 2 has no name"]);
        end

        function anErrorAboutParamsOrInitNamesTheArgument(testCase)
            calls = {
                {struct(k = 1, K = 2), struct(x = 1)}, "Params.K"
                {struct(k = 1, x = 1), struct(x = 1)}, "Params.x"
                {struct(k = 1, t = 3), struct(x = 1)}, "Params.t"
                };
            for n = 1:size(calls, 1)
                a = calls{n, 1};
                err = testCase.caught(@() phasecont.Model.fromEquations( ...
                    "x' = -k*x", Params = a{1}, Init = a{2}));
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:model");
                testCase.verifySubstring(err.message, calls{n, 2});
                testCase.verifyFalse(contains(err.message, "equations.ode:"), err.message);
            end
            err = testCase.caught(@() phasecont.Model.fromEquations( ...
                ["x' = -x"; "x(0) = 1"], Init = struct(x = 2)));
            testCase.verifySubstring(err.message, "Init.x");
            testCase.verifyFalse(contains(err.message, "equations.ode:3"), err.message);
            % A line of the text itself keeps its line and column.
            testCase.says(@() phasecont.Model.fromEquations("x' = -q*x", ...
                Init = struct(x = 1)), "phasecont:engine:model", "equations.ode:1:");
        end

        function theConstructorNamesFromFileForOtherKinds(testCase)
            for name = ["a.xml" "a.sbml"]
                f = testCase.write(name, "<?xml version=""1.0""?><sbml/>");
                testCase.says(@() phasecont.Model(f), "phasecont:engine:model", ...
                    "phasecont.Model.fromFile");
            end
            f = testCase.write("fm.m", ...
                ["function dx = fm(t, x)", "dx = -x;", "end", ""]);
            testCase.says(@() phasecont.Model(f), "phasecont:engine:model", ...
                "phasecont.Model.fromFile");
            % Text given as a source says nothing about files.
            err = testCase.caught(@() phasecont.Model.fromSource("nonsense", Name = "a.m"));
            testCase.verifyFalse(contains(err.message, "fromFile"), err.message);
        end

        function aFolderAnEmptyNameAndNoExtensionAreNamed(testCase)
            testCase.says(@() phasecont.Model(testCase.Dir), ...
                "phasecont:model:fileNotFound", "is a folder");
            testCase.says(@() phasecont.Model(""), ...
                "phasecont:model:fileNotFound", "No file name");
            testCase.says(@() phasecont.Model.fromFile("abs"), ...
                "phasecont:model:badOption", ["abs" "no extension"]);
            testCase.says(@() phasecont.Model.fromFile(testCase.Dir), ...
                "phasecont:model:badOption", "is a folder");
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.says(@() app.openFile("abs"), ...
                "phasecont:model:badOption", "no extension");
        end

        function aCharacterAboveTheFirstPlaneIsKept(testCase)
            bytes = [uint8('# ') uint8([240 159 152 128 10]) ...
                uint8(['x''=-x' newline 'init x=1' newline 'done' newline])];
            f = testCase.write("emoji.ode", bytes);
            m = phasecont.Model(f);
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(unicode2native(char(m.Source), "UTF-8"), bytes);
            twin = phasecont.Model.fromSource( ...
                phasecont.internal.readText(f, KeepBom = true));
            testCase.addTeardown(@() delete(twin));
            testCase.verifyEqual(m.SourceSha256, twin.SourceSha256);
        end

        function aRootedPathWithoutADriveOpens(testCase)
            testCase.assumeTrue(ispc, "drive letters exist on Windows only");
            f = testCase.write("rooted.ode", ["x'=-x", "init x=1", "done", ""]);
            testCase.assumeTrue(startsWith(extractAfter(f, 1), ":"), ...
                "the temporary folder is not on a drive");
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(testCase.Dir));
            for rooted = [extractAfter(f, 2) replace(extractAfter(f, 2), "\", "/")]
                m = phasecont.Model(rooted);
                testCase.verifyEqual(m.Variables, "x");
                testCase.verifyEqual(m.File, extractBefore(f, 3) + rooted);
                delete(m);
                R = phasecont.scanModel(rooted);
                testCase.verifyEqual(R.Verdict, "ok");
                m = phasecont.Model.fromFile(rooted);
                delete(m);
            end
        end

        function aUtf16FileSaysSoAndNamesTheFile(testCase)
            text = ['x''=-x' newline 'init x=1' newline 'done' newline];
            for order = ["le" "be"]
                if order == "le"
                    bytes = [uint8([255 254]) typecast(uint16(text), "uint8")];
                else
                    bytes = [uint8([254 255]) typecast(swapbytes(uint16(text)), "uint8")];
                end
                f = testCase.write("wide_" + order + ".ode", bytes);
                testCase.says(@() phasecont.Model(f), "phasecont:engine:badArg", ...
                    ["wide_" + order + ".ode" "UTF-16" "Save it as UTF-8"]);
                R = phasecont.scanModel(f);
                testCase.verifyEqual(R.Verdict, "refused");
                row = R.Findings(R.Findings.Rule == "SCAN010", :);
                testCase.verifyEqual(height(row), 1);
                testCase.verifySubstring(row.Message, "UTF-16");
            end
        end

        function bytesThatAreNotUtf8LoadWithAWarning(testCase)
            tail = uint8(['x''=-x' newline 'init x=1' newline 'done' newline]);
            f = testCase.write("latin.ode", [uint8('# caf') uint8([233 10]) tail]);
            m = testCase.verifyWarning(@() phasecont.Model(f), ...
                "phasecont:model:parseWarning");
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(m.Variables, "x");
            testCase.verifySubstring(m.Source, string(char(65533)));
            [~, said] = lastwarn;
            testCase.verifyEqual(string(said), "phasecont:model:parseWarning");
            testCase.verifySubstring(lastwarn, "latin.ode");
            testCase.verifySubstring(lastwarn, "UTF-8");
            R = phasecont.scanModel(f);
            row = R.Findings(R.Findings.Rule == "SCAN004", :);
            testCase.verifySubstring(row.Message, "not valid UTF-8");
            % Valid text warns about nothing: a byte order mark, a character
            % above U+FFFF, CRLF line ends and a U+FFFD that the file holds.
            good = {
                [uint8([239 187 191]) tail]
                [uint8('# ') uint8([240 159 152 128 10]) tail]
                uint8(strrep(char(tail), newline, sprintf('\r\n')))
                [uint8('# ') uint8([239 191 189 10]) tail]
                };
            for k = 1:numel(good)
                f = testCase.write("good" + k + ".ode", good{k});
                m = testCase.verifyWarningFree(@() phasecont.Model(f));
                delete(m);
                R = phasecont.scanModel(f);
                testCase.verifyFalse(any(contains(R.Findings.Message, "not valid UTF-8")));
            end
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.openFile(fullfile(testCase.Dir, "latin.ode"));
            testCase.verifySubstring(app.Status, "not valid UTF-8");
        end

        function aFunctionWithoutParenthesesSaysToWriteThem(testCase)
            testCase.write("ck_const.m", ["function v = ck_const", "v = 3;", "end", ""]);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(testCase.Dir));
            testCase.says(@() phasecont.Model.fromFunction( ...
                @(t, x, p) ck_const*x, Init = 1), "phasecont:import:undeclared", ...
                "write ck_const()");
            m = phasecont.Model.fromFunction(@(t, x, p) ck_const()*x, Init = 1);
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(m.rhs(2), 6);
        end

        function fromFunctionSaysWhereADelayModelIsBuilt(testCase)
            testCase.says(@() phasecont.Model.fromFunction( ...
                @(t, y, p) -delay(y, 1), Init = 1), ...
                "phasecont:import:unsupported", ["delay" "fromEquations" ".ode file"]);
        end

        function aPackageFunctionSaysThatPackagesAreNotRead(testCase)
            mkdir(fullfile(testCase.Dir, "+ckpk"));
            testCase.write(fullfile("+ckpk", "fpk.m"), ...
                ["function dx = fpk(t, x)", "dx = -x;", "end", ""]);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(testCase.Dir));
            testCase.says(@() phasecont.Model.fromFunction(@ckpk.fpk, Init = 0.5), ...
                "phasecont:import:unsupported", ["ckpk.fpk" "Package functions"]);
        end

        function theHelpOfScanModelHoldsNoProjectNotes(testCase)
            text = string(help("phasecont.scanModel"));
            testCase.verifySubstring(text, "SCAN013");
            testCase.verifyFalse(contains(text, "confirmed"), text);
            testCase.verifyFalse(contains(text, "development machine"), text);
        end

        function theExampleOfScanModelRuns(testCase)
            text = string(help("phasecont.scanModel"));
            block = extractBetween(text, "Example", "See also");
            testCase.assertNumElements(block, 1);
            testCase.applyFixture( ...
                matlab.unittest.fixtures.CurrentFolderFixture(testCase.Dir));
            code = strjoin(strtrim(splitlines(block)), newline);
            out = evalc(code);
            testCase.verifySubstring(out, "ok");
        end

        function theHelpTextsNameNoSpecSection(testCase)
            toolbox = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox");
            names = reshape(publicNames(toolbox), 1, []);
            members = strings(1, 0);
            for name = names
                members = [members publicMembers(name)]; %#ok<AGROW>
            end
            testCase.assertTrue(all(ismember(["phasecont.Branch.plot" ...
                "phasecont.app.PhasePlane.ZIndex"], members)));
            for name = [names members "phasecont.app.ModelEditor.check" ...
                    "phasecont.ee.solve" "phasecont.ee.jstr"]
                testCase.verifyEmpty(regexp(char(help(name)), "\<SPEC\>", "once", "match"), name);
            end
            for name = ["phasecont.Model" "phasecont.scanModel" ...
                    "phasecont.app.ModelEditor" "phasecont.Model.fromFile" ...
                    "phasecont.app.ModelEditor.check" "phasecont.Model.Only" ...
                    "phasecont.Model.AuxNames"]
                testCase.verifyNotEmpty(strtrim(string(help(name))), name);
            end
        end

        function bothContentsFilesListEveryFunction(testCase)
            toolbox = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox");
            names = publicNames(toolbox);
            testCase.assertTrue(all(ismember( ...
                ["phasecont.Model" "phasecont.continuation" "phasecont.simulate"], names)));
            for file = [fullfile(toolbox, "Contents.m") ...
                    fullfile(toolbox, "+phasecont", "Contents.m")]
                testCase.assertTrue(isfile(file), file);
                text = string(fileread(file));
                for name = reshape(names, 1, [])
                    testCase.verifyNotEmpty(regexp(text, ...
                        regexptranslate("escape", name) + "(?![\w.])", "once"), ...
                        file + " lists " + name);
                end
            end
            testCase.verifySubstring(string(help("phasecont")), "phasecont.simulate");
        end

        function theSignatureFileIsValid(testCase)
            toolbox = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox");
            file = fullfile(toolbox, "resources", "functionSignatures.json");
            testCase.assertTrue(isfile(file));
            testCase.verifyEmpty(validateFunctionSignaturesJSON(file));
        end

        function thePointOffersNoChoicesForItsData(testCase)
            % Data of a point is a struct; Data of a session is a choice.
            toolbox = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox");
            json = jsondecode(fileread(fullfile(toolbox, "resources", "functionSignatures.json")));
            inputs = json.phasecont_Point.inputs;
            if isstruct(inputs)
                inputs = num2cell(inputs);
            end
            at = cellfun(@(x) string(x.name) == "Data", inputs);
            testCase.assertEqual(nnz(at), 1);
            testCase.verifyFalse(contains(string(jsonencode(inputs{at})), "choices"));
        end

        function theSignatureFileHoldsTheOptionsOfTheFunctions(testCase)
            % The option names are read from the arguments blocks, so the
            % file cannot fall behind a function.
            toolbox = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox");
            file = fullfile(toolbox, "resources", "functionSignatures.json");
            testCase.assertTrue(isfile(file));
            json = jsondecode(fileread(file));
            want = optionNames(toolbox);
            testCase.assertTrue(isKey(want, 'phasecont.continuation'));
            testCase.assertTrue(isKey(want, 'phasecont.Model.fromFile'));
            text = string(fileread(file));
            keys_ = string(regexp(text, '"(phasecont[\w.]*)"\s*:', "tokens"));
            % Methods without an option have a row too, for their arguments.
            plain = ["phasecont.Branch.toTable" "phasecont.Model.jacobian" ...
                "phasecont.Model.withParams" "phasecont.Trajectory.toTable"];
            testCase.verifyEmpty(setdiff(plain, keys_));
            testCase.verifyEqual(sort(setdiff(reshape(keys_, 1, []), plain)), ...
                sort(string(want.keys)));
            for name = string(want.keys)
                field = matlab.lang.makeValidName(name, ReplacementStyle = "underscore");
                if ~isfield(json, field)
                    testCase.verifyFail("no entry for " + name);
                    continue
                end
                inputs = json.(field).inputs;
                if isstruct(inputs)
                    inputs = num2cell(inputs);
                end
                have = strings(1, 0);
                for k = 1:numel(inputs)
                    if string(inputs{k}.kind) == "namevalue"
                        have(end+1) = string(inputs{k}.name); %#ok<AGROW>
                    end
                end
                testCase.verifyEqual(sort(have), sort(want(char(name))), name);
            end
            % The choices that the functions check themselves.
            testCase.verifySubstring(text, "'EP','LP','H','LC','LPC','PD','NS','HOM'");
            testCase.verifySubstring(text, "'auto','cpu','cuda','opencl','metal'");
            testCase.verifySubstring(text, "'double','single'");
            testCase.verifySubstring(text, "'jit','fallback','aot'");
            testCase.verifySubstring(text, ...
                "'cramer','adjugate','inverse','gaussjordan'");
            testCase.verifySubstring(text, "'adjugate','gaussjordan'}");
        end

    end
end

function names = publicNames(toolbox)
% Every public function and class of the package.
root = fullfile(toolbox, "+phasecont");
files = dir(fullfile(root, "**", "*.m"));
names = strings(1, 0);
for k = 1:numel(files)
    rel = extractAfter(string(files(k).folder), strlength(root));
    parts = split(strip(replace(rel, "\", "/"), "/"), "/");
    parts = parts(parts ~= "");
    % The parts of the Studio window are no functions of their own.
    panels = ["CaseBar" "EnsemblePanel" "FitPanel" "OrbitPanel" "RunPanel" ...
        "SliderStrip" "StudioScript" "TimeView" "TraceDetView"] + ".m";
    if any(parts == "+internal") || string(files(k).name) == "Contents.m" ...
            || any(string(files(k).name) == panels)
        continue
    end
    [~, stem] = fileparts(files(k).name);
    names(end+1) = strjoin(["phasecont"; erase(parts(:), "+"); string(stem)], "."); %#ok<AGROW>
end
end

function map = optionNames(toolbox)
% For each public function, the names that its arguments blocks declare as
% options.NAME. A method that is hidden or private is left out, and so are
% the helpers of a file.
map = containers.Map("KeyType", "char", "ValueType", "any");
for name = publicNames(toolbox)
    path_ = split(name, ".");
    folders = path_(2:end-1);
    file = fullfile(toolbox, "+phasecont", ...
        strjoin(["" ; "+" + folders(:); path_(end) + ".m"], filesep));
    lines = splitlines(string(fileread(file)));
    isClass = any(startsWith(strtrim(lines), "classdef"));
    shown = true;
    current = "";
    count = 0;
    for k = 1:numel(lines)
        line = lines(k);
        % \b is a backspace to regexp, not the end of a word.
        if ~isempty(regexp(line, "^\s*methods(?!\w)", "once"))
            shown = isempty(regexp(line, "Hidden|private|protected", "once"));
            continue
        end
        % No "(" inside the group: regexp then returns no token.
        tok = regexp(line, "^\s*function\s+(?:[^=]*=\s*)?([\w.]+)", "tokens", "once");
        if ~isempty(tok)
            count = count + 1;
            current = "";
            if isClass && shown && ~startsWith(line, "function") ...
                    && ~contains(tok(1), ".")
                current = name + "." + tok(1);
                if tok(1) == path_(end)
                    current = name;
                end
            elseif ~isClass && count == 1
                current = name;
            end
            continue
        end
        tok = regexp(line, "^\s*options\.(\w+)(?!\w)(?!\s*=\s*options)", "tokens", "once");
        % A declaration stands alone on its line; an assignment in a body
        % is indented under a function and names a declared option.
        if isempty(tok) || current == ""
            continue
        end
        key = char(current);
        if isKey(map, key)
            list = map(key);
        else
            list = strings(1, 0);
        end
        % A name that the function refuses with a hint is not offered, nor a
        % short name it takes for MaxSteps or a tolerance, nor one that only the toolbox
        % itself passes: Studio takes the window
        % of a panel, Record the run of a point, Source a text for a model.
        inner = any(tok(1) == ["MaxStep" "MaxS" "MaxSt" "MaxSte" "M" "Ma" "Max" "R" "A" "Studio" "Record"]) ...
            || (tok(1) == "Source" && current == "phasecont.Model");
        if ~inner && ~any(list == tok(1))
            map(key) = [list tok(1)];
        end
    end
end
end

function members = publicMembers(name)
% The public methods and properties that the class NAME declares, as help
% takes them; none for a function.
members = strings(1, 0);
mc = meta.class.fromName(name);
parts = split(name, ".");
if isempty(mc)
    return
end
for k = 1:numel(mc.MethodList)
    m = mc.MethodList(k);
    if ~m.Hidden && isequal(m.Access, 'public') && strcmp(m.DefiningClass.Name, name) ...
            && m.Name ~= parts(end)
        members(end+1) = name + "." + m.Name; %#ok<AGROW>
    end
end
for k = 1:numel(mc.PropertyList)
    p = mc.PropertyList(k);
    if ~p.Hidden && isequal(p.GetAccess, 'public') && strcmp(p.DefiningClass.Name, name)
        members(end+1) = name + "." + p.Name; %#ok<AGROW>
    end
end
end

function runScript(file)
% A script makes variables, so it needs a workspace that takes new ones.
run(file);
end
