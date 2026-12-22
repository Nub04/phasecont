classdef SavedHandleTest < matlab.unittest.TestCase
    % A run object read back from a MAT-file owns no engine handle: deleting
    % it leaves the run that was saved alone. Every test loads pckern.

    properties (Constant)
        % x' = 1 - x, y' = x - y: a run of it lasts as long as its steps.
        Source = "x'=1-x" + newline + "y'=x-y" + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function m = model(testCase)
            m = phasecont.Model.fromSource(testCase.Source);
            testCase.addTeardown(@() delete(m));
        end

        function deleteCopy(testCase, r)
            % Save R, load it and delete what was loaded.
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(tmp.Folder, "run.mat");
            old = warning("off", "all");
            testCase.addTeardown(@() warning(old));
            save(file, "r");
            s = load(file);
            testCase.verifyEqual(s.r.Id, uint64(0));
            delete(s.r);
        end
    end

    methods (Test)
        function aLoadedContinuationFreesNothing(testCase)
            m = testCase.model();
            problem = jsonencode(struct(type = "IVP", tspan = [0 1e5]));
            run = phasecont.internal.Run(m, string(problem), [0; 0], zeros(0, 1));
            testCase.addTeardown(@() delete(run));
            testCase.deleteCopy(run);
            testCase.verifyWarningFree(@() run.poll());
            run.cancel();
        end

        function aLoadedContinuationKeepsItsLastStatus(testCase)
            m = testCase.model();
            problem = jsonencode(struct(type = "IVP", tspan = [0 1]));
            r = phasecont.internal.Run(m, string(problem), [0; 0], zeros(0, 1));
            testCase.addTeardown(@() delete(r));
            r.poll();
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(tmp.Folder, "run.mat");
            save(file, "r");
            s = load(file);
            testCase.verifyEqual(s.r.LastStatus, r.LastStatus);
            testCase.verifyEqual(s.r.Id, uint64(0));
        end

        function aLoadedEnsembleFreesNothing(testCase)
            m = testCase.model();
            job = jsonencode(struct(backend = "cpu", precision = "double", t0 = 0, t1 = 1e4, ...
                method = struct(type = "rk4", dt = 1e-3), output = "final", ...
                bounds = NaN, max_steps = int32(1e9), params = "shared"));
            run = phasecont.internal.Ens(m, string(job), zeros(400, 1), zeros(0, 1));
            testCase.addTeardown(@() delete(run));
            testCase.deleteCopy(run);
            testCase.verifyWarningFree(@() run.poll());
            run.cancel();
        end
    end
end
