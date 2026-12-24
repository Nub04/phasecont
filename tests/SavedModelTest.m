classdef SavedModelTest < matlab.unittest.TestCase
    % MATLAB hands loadobj a struct when a saved object does not fit the
    % class, and such a struct holds whatever the file holds. Model refuses
    % it, so that nothing in it is called.

    properties (Constant)
        Ran = "pcSavedModelRan"
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
        end
    end

    methods (TestMethodSetup)
        function forgetBeforeAndAfter(testCase)
            testCase.forget();
            testCase.addTeardown(@() testCase.forget());
        end
    end

    methods
        function forget(testCase)
            if isappdata(0, testCase.Ran)
                rmappdata(0, testCase.Ran);
            end
        end
    end

    methods (Test)
        function aStructIsRefusedAndNothingInItIsCalled(testCase)
            name = testCase.Ran;
            s = struct("Evaluator", "jit", "Init", 0, ...
                "build", @() setappdata(0, name, true));
            testCase.verifyError(@() phasecont.Model.loadobj(s), ...
                "phasecont:model:badSave");
            testCase.verifyFalse(isappdata(0, name), "a handle of the file ran");
        end

        function aSavedModelStillLoads(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            m = phasecont.Model.fromSource("par a=2" + newline + "x'=-a*x" ...
                + newline + "init x=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            tmp = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(tmp.Folder, "model.mat");
            save(file, "m");
            s = load(file);
            testCase.addTeardown(@() delete(s.m));
            testCase.verifyClass(s.m, "phasecont.Model");
            testCase.verifyEqual(s.m.rhs(1), -2);
        end

        function theMessageSaysWhatToDo(testCase)
            testCase.verifyError(@() phasecont.Model.loadobj(struct()), ...
                "phasecont:model:badSave");
            try
                phasecont.Model.loadobj(struct());
            catch err
                testCase.verifySubstring(string(err.message), ".ode file");
            end
        end
    end
end
