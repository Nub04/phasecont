classdef SavedObjectsTest < matlab.unittest.TestCase
    % A MAT-file can give every property of a saved PhaseCont object any
    % value. Such an object is dropped without touching a file, a folder, an
    % engine run or a window. A finished run that was saved and loaded keeps
    % its results.
    %
    % The crafted files are made as somebody else would make them: a class of
    % the same shape in a package whose name has the same length is saved
    % without compression, and the name in the file is then changed.

    properties (Constant)
        % Every class with a destructor, and the properties given to it.
        Shapes = {"Run", ["Engine" "Rows" "Job" "State"]
            "app.PhasePlane", ["LimListeners" "LimTimer" "Studio" "TraceView" "Orbits"]
            "app.LatexStudio", ["Made" "Studio"]
            "app.ModelEditor", "Studio"
            "app.Studio", ["CaseBar" "PopOuts" "Plane"]
            "app.RunPanel", ["Timer" "Current" "Studio"]
            "app.EnsemblePanel", ["Timer" "Current" "Studio"]
            "app.FitPanel", "Studio"
            "app.OrbitPanel", ["Marks" "Ui"]
            "app.CaseBar", ["Menus" "Panel"]
            "app.TraceDetView", "Grid"
            "internal.Run", "Id"
            "internal.Ens", "Id"}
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
            for k = 1:size(testCase.Shapes, 1)
                parts = split(testCase.Shapes{k, 1}, ".");
                folder = fullfile(f.Folder, "+phasecon0");
                for p = 1:numel(parts) - 1
                    folder = fullfile(folder, "+" + parts(p));
                end
                if ~isfolder(folder)
                    mkdir(folder);
                end
                names = [testCase.Shapes{k, 2} "Mark"];
                writelines(["classdef " + parts(end) + " < handle"; "properties"; ...
                    names(:); "end"; "end"], fullfile(folder, parts(end) + ".m"));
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
        function standIn(testCase, package, class, names)
            % A class PACKAGE.CLASS on the path with the properties NAMES.
            folder = fullfile(testCase.Folder, "+" + package);
            mkdir(folder);
            writelines(["classdef " + class + " < handle"; "properties"; ...
                names(:); "end"; "end"], fullfile(folder, class + ".m"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(testCase.Folder));
        end

        function s = fieldsOf(~, obj)
            % The private properties too.
            old = warning("off", "MATLAB:structOnObject");
            restore = onCleanup(@() warning(old));
            s = struct(obj);
        end

        function file = craft(testCase, class, values, package)
            % A MAT-file that holds an object of phasecont.CLASS whose
            % properties have the fields of VALUES.
            if nargin < 4
                package = "phasecon0";
            end
            obj = feval(package + "." + class);
            for name = string(fieldnames(values)).'
                obj.(name) = values.(name);
            end
            file = testCase.Folder + "/crafted.mat";
            save(file, "obj", "-v6");
            fid = fopen(file, "r");
            bytes = fread(fid, [1 Inf], "*uint8");
            fclose(fid);
            text = char(bytes);
            for at = strfind(text, char(package))
                text(at + 8) = 't';
            end
            fid = fopen(file, "w");
            fwrite(fid, uint8(text));
            fclose(fid);
        end

        function dropLoaded(testCase, file, class)
            % Load the object of FILE, check that it is one of phasecont and
            % let it go. A destructor that fails warns, so that must not be.
            lastwarn("");
            s = load(file);
            testCase.assertClass(s.obj, "phasecont." + class);
            lastwarn("");
            clear s
            drawnow
            [message, ~] = lastwarn;
            testCase.verifyEqual(string(message), "", class);
        end

        function file = scratch(testCase, name)
            file = testCase.Folder + "/" + name;
            writelines("scratch", file);
        end

        function m = model(testCase)
            testCase.assumeTrue(phasecont.internal.hasGateway(), "pckern is not built");
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=a-x" ...
                + newline + "y'=x-y" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end

    methods (Test)
        function aCraftedRunDeletesNoFile(testCase)
            victim = testCase.scratch("run.txt");
            for mark = {[], containers.Map(), event.EventData()}
                file = testCase.craft("Run", struct("Engine", char(victim), ...
                    "Mark", mark{1}));
                testCase.dropLoaded(file, "Run");
                testCase.verifyTrue(isfile(victim), "a file was deleted");
            end
        end

        function aCraftedPlaneDeletesNoFile(testCase)
            victim = testCase.scratch("plane.txt");
            file = testCase.craft("app.PhasePlane", struct("LimListeners", char(victim)));
            testCase.dropLoaded(file, "app.PhasePlane");
            testCase.verifyTrue(isfile(victim), "a file was deleted");
        end

        function aCraftedLatexStudioRemovesNoFolder(testCase)
            folder = string(tempname);
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            writelines("scratch", fullfile(folder, "main.tex"));
            file = testCase.craft("app.LatexStudio", struct("Made", folder));
            testCase.dropLoaded(file, "app.LatexStudio");
            testCase.verifyTrue(isfile(fullfile(folder, "main.tex")), "a folder was removed");
        end

        function everyCraftedObjectIsDroppedQuietly(testCase)
            victim = testCase.scratch("any.txt");
            for k = 1:size(testCase.Shapes, 1)
                class = testCase.Shapes{k, 1};
                values = struct();
                for name = testCase.Shapes{k, 2}
                    values.(name) = char(victim);
                end
                if class == "Run"
                    values.State = "done";
                elseif startsWith(class, "internal.")
                    values.Id = uint64(0);
                end
                testCase.dropLoaded(testCase.craft(class, values), class);
                testCase.verifyTrue(isfile(victim), class);
            end
        end

        function aCraftedEngineRunFreesNoLiveRun(testCase)
            m = testCase.model();
            problem = jsonencode(struct(type = "IVP", tspan = [0 1e5]));
            run = phasecont.internal.Run(m, string(problem), [0; 0], 1);
            testCase.addTeardown(@() delete(run));
            file = testCase.craft("internal.Run", struct("Id", run.Id));
            testCase.dropLoaded(file, "internal.Run");
            testCase.verifyWarningFree(@() run.poll());
            run.cancel();
        end

        function aFinishedRunKeepsItsResults(testCase)
            m = testCase.model();
            eq = phasecont.equilibrium(m, [1 1]);
            r = phasecont.Run.continuation(m, eq, Free = "a", Bounds = [0 3], MaxSteps = 50);
            testCase.addTeardown(@() delete(r));
            r.wait();
            file = testCase.Folder + "/done.mat";
            save(file, "r");
            s = load(file);
            q = s.r;
            testCase.addTeardown(@() delete(q));
            testCase.verifyEqual(q.State, r.State);
            testCase.verifyEqual(q.Points, r.Points);
            testCase.verifyEqual(q.poll(), r.poll());
            testCase.verifyTrue(q.wait());
            testCase.verifyTrue(q.isDone());
            testCase.verifyEqual(q.curve(), r.curve());
            br = q.result();
            testCase.verifyEqual(br.Alpha, r.result().Alpha);
            q.cancel();
        end

        function aFinishedRunOfVersion110KeepsItsCurve(testCase)
            % 1.1.0 stored no variable names in the layout of a run. The file
            % is made with a class of the same shape, as the crafted ones.
            m = testCase.model();
            eq = phasecont.equilibrium(m, [1 1]);
            r = phasecont.Run.continuation(m, eq, Free = "a", Bounds = [0 3], MaxSteps = 50);
            testCase.addTeardown(@() delete(r));
            r.wait();
            fields = testCase.fieldsOf(r);
            names = ["Kind" "State" "Points" "Model" "Layout" "Final"];
            old = struct();
            for name = names
                old.(name) = fields.(name);
            end
            testCase.assertTrue(isfield(old.Layout, "Names"));
            old.Layout = rmfield(old.Layout, "Names");
            testCase.standIn("phasecon1", "Run", names);
            s = load(testCase.craft("Run", old, "phasecon1"));
            q = s.obj;
            testCase.assertClass(q, "phasecont.Run");
            testCase.addTeardown(@() delete(q));
            testCase.verifyEqual(q.State, "done");
            testCase.verifyEqual(q.curve(), r.curve());
            testCase.verifyEqual(q.curve("y"), r.curve("y"));
            testCase.verifyEqual(q.curve("norm"), r.curve("norm"));
            testCase.verifyError(@() q.curve("z"), "phasecont:model:unknownVariable");
        end

        function aFinishedEnsembleKeepsItsResult(testCase)
            m = testCase.model();
            r = phasecont.Run.ensemble(m, [0 1; 0 1], [], [0 1], Dt = 0.01, ...
                Precision = "double", Backend = "cpu");
            testCase.addTeardown(@() delete(r));
            r.wait();
            file = testCase.Folder + "/ens.mat";
            save(file, "r");
            s = load(file);
            testCase.addTeardown(@() delete(s.r));
            testCase.verifyEqual(s.r.State, "done");
            testCase.verifyEqual(s.r.result().Final, r.result().Final);
        end

        function aRunSavedWhileItWentSaysSo(testCase)
            m = testCase.model();
            eq = phasecont.equilibrium(m, [1 1]);
            r = phasecont.Run.continuation(m, eq, Free = "a", Bounds = [-1e6 1e6], ...
                MaxSteps = 5e6, H0 = 1e-3, Hmax = 1e-3);
            testCase.addTeardown(@() delete(r));
            file = testCase.Folder + "/going.mat";
            save(file, "r");
            s = load(file);
            testCase.addTeardown(@() delete(s.r));
            testCase.verifyEqual(s.r.State, "running");
            testCase.verifyError(@() s.r.poll(), "phasecont:engine:badHandle");
            testCase.verifyError(@() s.r.result(), "phasecont:engine:badHandle");
            testCase.verifyError(@() s.r.curve(), "phasecont:engine:badHandle");
            testCase.verifyError(@() s.r.cancel(), "phasecont:engine:badHandle");
            r.cancel();
            testCase.verifyTrue(r.wait(60));
        end

        function aSavedWindowComesBackAsNoWindow(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            file = testCase.Folder + "/studio.mat";
            save(file, "st");
            count = numel(findall(0, "Type", "figure"));
            s = load(file);
            testCase.verifyNumElements(findall(0, "Type", "figure"), count);
            delete(s.st);
            testCase.verifyTrue(isvalid(st.Figure));
        end
    end
end
