classdef IntegrationItemsTest < matlab.unittest.TestCase
    % Small repairs of release 1.1.1: an @ option that starts with total,
    % the notes of a diagnostic of the engine, a session with no run, a help
    % text of continuation and a sentence that the status line said twice.
    % The windows are hidden.

    properties (Constant)
        Plane = "x'=-x" + newline + "y'=-y" + newline + "init x=1,y=1" + newline
    end

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = studio(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function app = editor(testCase)
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
        end

        function message = refusal(testCase, text)
            message = "";
            try
                testCase.model(text);
            catch err
                message = string(err.message);
            end
        end
    end

    methods (Test)
        % ---- @ totaltime and other names that start with total ----

        function aLongerNameThatStartsWithTotalSetsT(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ totaltime=200" + newline + "done" + newline));
            testCase.verifyEqual(st.Plane.T, 200);
        end

        function theLastNameThatStartsWithTotalWins(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ total=5" + newline + "@ totalx=7" + newline + "done" + newline));
            testCase.verifyEqual(st.Plane.T, 7);
        end

        function aBadValueIsNamedAsItIsWritten(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ totaltime=abc" + newline + "done" + newline));
            testCase.verifyEmpty(st.Plane.T);
            testCase.verifySubstring(strjoin(st.Plane.Notes, " "), ...
                "@ totaltime = abc is not a positive number; enter T.");
        end

        function aChangedTotaltimeIsTakenFromTheEditor(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ totaltime=30" + newline + "done" + newline));
            p = st.openEdited(testCase.model( ...
                testCase.Plane + "@ totaltime=40" + newline + "done" + newline), false);
            testCase.verifyEqual(p.T, 40);
        end
    end
end
