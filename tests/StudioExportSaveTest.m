classdef StudioExportSaveTest < matlab.unittest.TestCase
    % Export LaTeX puts its document into the LaTeX tab. Save in that tab
    % must then write the exported file, never a file of the user. The
    % windows are hidden.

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
        function st = open(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=a-x" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function pressSave(testCase, st)
            b = findobj(st.Panels.LaTeX, "Type", "uibutton", "Text", "Save");
            testCase.assertNumElements(b, 1);
            b.ButtonPushedFcn(b, struct());
        end
    end

    methods (Test)
        function saveAfterAnExportLeavesTheUsersFileAlone(testCase)
            st = testCase.open();
            lat = st.Latex;
            mine = string(fullfile(testCase.Temp, "my_report.tex"));
            lat.setSource(["\documentclass{article}"; "\begin{document}"; ...
                "My report."; "\end{document}"]);
            lat.saveFile(mine);
            before = fileread(mine);
            other = string(fullfile(testCase.Temp, "other.tex"));
            txt = st.exportLatex(other, Model = true);
            testCase.pressSave(st);
            testCase.verifyEqual(fileread(mine), before);
            testCase.verifyEqual(lat.File, other);
            testCase.verifyEqual(string(fileread(other)), txt);
        end

        function anExportToARelativeNameIsSavedToTheSameFile(testCase)
            st = testCase.open();
            here = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            away = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            cd1 = testCase.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(here.Folder)); %#ok<NASGU>
            st.exportLatex("rel.tex", Model = true);
            written = string(fullfile(here.Folder, "rel.tex"));
            cd(away.Folder);
            st.Latex.setSource("changed in the tab");
            testCase.pressSave(st);
            testCase.verifyFalse(isfile(fullfile(away.Folder, "rel.tex")));
            testCase.verifyEqual(string(fileread(written)), "changed in the tab");
        end
    end
end
