classdef EaseFileChangedTest < matlab.unittest.TestCase
    % Tests the sentence of the model editor of phasecont.app.Studio when the
    % opened model file changed on disk (docs/SPEC.md, section 8ao). The
    % windows are hidden.

    properties (Constant)
        Said = "changed on disk since it was opened; Open file reads it again."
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
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function [st, file] = opened(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            file = fullfile(testCase.Temp, "disk.ode");
            writelines(["x'=-x"; "init x=1"; "done"], file);
            st.Editor.openFile(file);
        end

        function check(testCase, st)
            b = findobj(st.Panels.Model, "Type", "uibutton", "Text", "Check");
            testCase.assertNumElements(b, 1);
            b.ButtonPushedFcn(b, struct());
        end

        function change(testCase, st, tab)
            tabs = findobj(st.Figure, "Tag", "pc-model-tabs");
            from = tabs.SelectedTab;
            to = findobj(tabs, "Tag", tab);
            testCase.assertNumElements(to, 1);
            tabs.SelectedTab = to;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", to, "OldValue", from));
        end
    end

    methods (Test)
        function anUnchangedFileSaysNothing(testCase)
            st = testCase.opened();
            testCase.check(st);
            testCase.change(st, "Equations");
            testCase.verifyFalse(contains(st.Editor.Status, "on disk"));
            testCase.verifyFalse(contains(st.Status, "on disk"));
        end

        function checkSaysThatTheFileChanged(testCase)
            [st, file] = testCase.opened();
            writelines(["x'=-2*x"; "init x=1"; "done"], file);
            testCase.check(st);
            testCase.verifySubstring(st.Editor.Status, "disk.ode " + testCase.Said);
            testCase.verifySubstring(st.Status, testCase.Said);
            % Nothing was read again.
            testCase.verifyFalse(contains(st.Model.Source, "-2*x"));
        end

        function aChangeOfTheTabSaysItOnce(testCase)
            [st, file] = testCase.opened();
            writelines(["x'=-2*x"; "init x=1"; "done"], file);
            testCase.change(st, "Equations");
            testCase.change(st, "Source");
            testCase.verifyEqual(count(st.Editor.Status, testCase.Said), 1);
        end

        function aMissingFileIsSaidOnce(testCase)
            [st, file] = testCase.opened();
            delete(file);
            testCase.check(st);
            testCase.verifySubstring(st.Status, "disk.ode is no longer on disk.");
            testCase.check(st);
            testCase.verifyFalse(contains(st.Editor.Status, "no longer on disk"));
        end

        function savingOverTheOpenedFileIsNoChangeOnDisk(testCase)
            [st, file] = testCase.opened();
            st.Editor.saveOde(file);
            testCase.check(st);
            testCase.verifyFalse(contains(st.Editor.Status, "on disk"));
            testCase.verifyFalse(contains(st.Status, "on disk"));
        end

        function anotherModelClearsIt(testCase)
            [st, file] = testCase.opened();
            writelines(["x'=-2*x"; "done"], file);
            st.openModel(phasecont.Model.fromSource("u'=-u" + newline + "done" + newline));
            testCase.check(st);
            testCase.verifyFalse(contains(st.Editor.Status, "on disk"));
        end
    end
end
