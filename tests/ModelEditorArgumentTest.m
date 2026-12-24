classdef ModelEditorArgumentTest < matlab.unittest.TestCase
    % ModelEditor takes no model by its place; the text says how to open one.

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

    methods (Test)
        function aQuotedOptionNameStillOpens(testCase)
            e = phasecont.app.ModelEditor("Visible", "off");
            testCase.addTeardown(@() delete(e));
            testCase.verifyClass(e, "phasecont.app.ModelEditor");
        end

        function aMisspelledOptionNamesTheOptions(testCase)
            try
                e = phasecont.app.ModelEditor("Visibel", "off");
                delete(e);
                testCase.verifyFail("ModelEditor took a misspelled option");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:app:badSource");
                testCase.verifySubstring(string(err.message), ...
                    "only the options Visible and Studio");
            end
        end

        function aModelByItsPlaceNamesStudio(testCase)
            m = phasecont.Model.fromSource("init x=1" + newline + ...
                "x'=-x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            try
                e = phasecont.app.ModelEditor(m);
                delete(e);
                testCase.verifyFail("ModelEditor took a model");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:app:badSource");
                testCase.verifySubstring(string(err.message), ...
                    "phasecont.app.Studio(Model = m)");
            end
        end
    end
end
