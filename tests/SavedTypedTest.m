classdef SavedTypedTest < matlab.unittest.TestCase
    % MATLAB calls the constructor of the class of a property to convert a
    % value of another class, also while it loads an object. So no saved
    % property of a PhaseCont class has a class with a constructor that does
    % something: a MAT-file that holds text where the model belongs must not
    % build a model from that text.
    %
    % The crafted files are made as somebody else would make them: a class of
    % the same name in a package whose name has the same length is saved
    % without compression, and the name in the file is then changed.

    properties (Constant)
        % Each class with a property of a class of PhaseCont, and the property.
        ModelProperties = {"Run", "Branch", "Point", "Session", "Trajectory", ...
            "EnsembleResult", "app.PhasePlane", "app.RunPanel", "app.FitPanel", ...
            "app.ModelEditor", "app.Studio", ...
            "app.EnsemblePanel"}
        RecordProperties = {"Branch", "Point", "Trajectory"}
    end

    properties
        Folder
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end

        function writeStandIns(testCase)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            for class = string(testCase.ModelProperties)
                parts = split(class, ".");
                folder = fullfile(f.Folder, "+phasecon0");
                for p = 1:numel(parts) - 1
                    folder = fullfile(folder, "+" + parts(p));
                end
                if ~isfolder(folder)
                    mkdir(folder);
                end
                writelines(["classdef " + parts(end) + " < handle"; "properties"; ...
                    "Model"; "Record"; "end"; "end"], fullfile(folder, parts(end) + ".m"));
            end
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(f.Folder));
        end
    end

    methods (TestMethodSetup)
        function makeFolder(testCase)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Folder = string(f.Folder);
        end
    end

    methods
        function value = loaded(testCase, class, name, given)
            % What a file whose object of phasecont.CLASS has GIVEN in the
            % property NAME leaves in that property.
            obj = feval("phasecon0." + class);
            obj.(name) = given;
            file = testCase.Folder + "/crafted.mat";
            save(file, "obj", "-v6");
            fid = fopen(file, "r");
            % Not *char, which decodes the bytes.
            text = char(fread(fid, [1 Inf], "*uint8")); %#ok<FREAD>
            fclose(fid);
            for at = strfind(text, 'phasecon0')
                text(at + 8) = 't';
            end
            fid = fopen(file, "w");
            fwrite(fid, uint8(text));
            fclose(fid);
            old = warning("off", "all");
            restore = onCleanup(@() warning(old));
            s = load(file);
            value = [];
            if isstruct(s.obj)
                if isfield(s.obj, name)
                    value = s.obj.(name);
                end
            else
                testCase.assertClass(s.obj, "phasecont." + class);
                value = s.obj.(name);
            end
        end

        function m = model(testCase)
            testCase.assumeTrue(phasecont.internal.hasGateway(), "pckern is not built");
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=a-x" ...
                + newline + "y'=x-y" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end

    methods (Test)
        function textInPlaceOfAModelBuildsNoModel(testCase)
            testCase.assumeTrue(phasecont.internal.hasGateway(), "pckern is not built");
            ode = testCase.Folder + "/chosen.ode";
            writelines(["x'=-x"; "done"], ode);
            for class = string(testCase.ModelProperties)
                value = testCase.loaded(class, "Model", char(ode));
                testCase.verifyTrue(isempty(value), ...
                    class + " built a model from the text of the file");
            end
        end

        function aStructInPlaceOfARecordBuildsNoRecord(testCase)
            for class = string(testCase.RecordProperties)
                value = testCase.loaded(class, "Record", struct("Kind", "simulate"));
                testCase.verifyTrue(isempty(value), ...
                    class + " built a record from the file");
            end
        end

        function noPropertyOfAToolboxClassConvertsToAClass(testCase)
            % Only the value classes of MATLAB, whose constructors run nothing.
            plain = ["double" "single" "logical" "char" "string" "cell" "struct" ...
                "table" "int8" "uint8" "int16" "uint16" "int32" "uint32" "int64" "uint64"];
            root = fileparts(fileparts(mfilename("fullpath")));
            files = dir(fullfile(root, "toolbox", "+phasecont", "**", "*.m"));
            found = strings(1, 0);
            classes = 0;
            for k = 1:numel(files)
                parts = split(string(files(k).folder), "+phasecont");
                package = replace(parts(end), [filesep + "+", "+"], ".");
                name = "phasecont" + erase(package, filesep) + "." + extractBefore(files(k).name, ".m");
                mc = meta.class.fromName(name);
                if isempty(mc)
                    continue
                end
                classes = classes + 1;
                for p = mc.PropertyList.'
                    v = p.Validation;
                    if ~isempty(v) && ~isempty(v.Class) && ~any(v.Class.Name == plain)
                        found(end+1) = name + "." + p.Name + " (" + v.Class.Name + ")"; %#ok<AGROW>
                    end
                end
            end
            testCase.verifyGreaterThan(classes, 20);
            testCase.verifyEmpty(found, strjoin(found, ", "));
        end

        function savedObjectsComeBackAsTheyWere(testCase)
            m = testCase.model();
            eq = phasecont.equilibrium(m, [1 1]);
            br = phasecont.continuation(m, eq, Free = "a", Bounds = [0 3], MaxSteps = 30);
            br = br(1);
            tr = phasecont.simulate(m, [0 0], [0 1]);
            run = phasecont.Run.continuation(m, eq, Free = "a", Bounds = [0 3], MaxSteps = 30);
            testCase.addTeardown(@() delete(run));
            run.wait();
            session = phasecont.Session(m, {eq, br, tr});
            file = testCase.Folder + "/objects.mat";
            save(file, "eq", "br", "tr", "run", "session");
            s = load(file);
            testCase.addTeardown(@() delete(s.run));
            for name = ["eq" "br" "tr" "run" "session"]
                testCase.verifyClass(s.(name).Model, "phasecont.Model", name);
                testCase.verifyEqual(s.(name).Model.rhs([1 1]), m.rhs([1 1]), name);
            end
            testCase.verifyEqual(s.eq.U, eq.U);
            testCase.verifyClass(s.br.Specials, "phasecont.Point");
            testCase.verifySize(s.br.Specials, size(br.Specials));
            testCase.verifyEqual([s.br.Specials.U], [br.Specials.U]);
            testCase.verifyEqual(s.br.Alpha, br.Alpha);
            testCase.verifyClass(s.br.Record, "phasecont.internal.RunRecord");
            testCase.verifyEqual(s.br.Record.Problem, br.Record.Problem);
            testCase.verifyClass(s.eq.Record, "phasecont.internal.RunRecord");
            testCase.verifyClass(s.tr.Record, "phasecont.internal.RunRecord");
            testCase.verifyEqual(s.run.result().Alpha, run.result().Alpha);
        end
    end
end
