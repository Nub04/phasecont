classdef EaseAllBranchesTest < matlab.unittest.TestCase
    % One LaTeX export of several branches of the diagram: exportLatex with
    % Branch = [1 2], the toolbar button, and All branches in the LaTeX tab.
    % The windows are hidden.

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
        function [st, m] = open(testCase)
            m = phasecont.Model.fromSource("par a=1, b=1" + newline + "x'=a-x^3+x" ...
                + newline + "init x=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function [br1, br2] = twoBranches(testCase, m, st)
            br1 = phasecont.continuation(m, 1.3247, Free = "a", Bounds = [-1 1.5], Direction = -1);
            br2 = phasecont.continuation(m, -1.3247, Free = "a", Bounds = [-1.5 1], Direction = 1);
            testCase.assertNotEmpty(br1.Specials);
            st.Runner.loadBranches({br1, br2});
        end

        function file = out(testCase, name)
            file = string(fullfile(testCase.Temp, name));
        end
    end

    methods (Test)
        function twoBranchesGoIntoOneFigureWithATableEach(testCase)
            [st, m] = testCase.open();
            [br1, br2] = testCase.twoBranches(m, st);
            txt = st.exportLatex(testCase.out("both.tex"), Branch = [1 2], Digits = 6);
            testCase.verifyEqual(count(txt, "\begin{axis}"), 1);
            testCase.verifyEqual(count(txt, "\begin{tabular}"), ...
                nnz([~isempty(br1.Specials) ~isempty(br2.Specials)]));
            testCase.verifySubstring(txt, "Special points of branch 1 (EP in a).");
            % Every series of both branches is in the one figure.
            one = st.exportLatex(testCase.out("one.tex"), Branch = 1, Digits = 6);
            two = st.exportLatex(testCase.out("two.tex"), Branch = 2, Digits = 6);
            testCase.verifyEqual(count(txt, "\addplot"), ...
                count(one, "\addplot") + count(two, "\addplot"));
        end

        function oneNumberGivesTheSameTextAsBefore(testCase)
            [st, m] = testCase.open();
            [br1, ~] = testCase.twoBranches(m, st);
            txt = st.exportLatex(testCase.out("k.tex"), Branch = 1, Digits = 6);
            testCase.verifyEqual(count(txt, "Special points of branch"), 0);
            fig = phasecont.latex.pgfplots(phasecont.latex.figureFromBranch(br1, Var = "x"), Digits = 6);
            testCase.verifySubstring(txt, strtrim(fig.Tex));
        end

        function branchesOfOtherParametersAreRefusedByName(testCase)
            [st, m] = testCase.open();
            br1 = phasecont.continuation(m, 1.3247, Free = "a", Bounds = [-1 1.5], Direction = -1);
            br2 = phasecont.continuation(m, 1.3247, Free = "b", Bounds = [0 2]);
            st.Runner.loadBranches({br1, br2});
            file = testCase.out("mixed.tex");
            try
                st.exportLatex(file, Branch = [1 2], Digits = 6);
                testCase.verifyFail("no error");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:app:badOption");
                testCase.verifySubstring(err.message, "Branch 2 (EP in b)");
            end
            testCase.verifyFalse(isfile(file));
            testCase.verifyError(@() st.exportLatex(file, Branch = [1 0], Digits = 6), ...
                "phasecont:app:badOption");
            testCase.verifyError(@() st.exportLatex(file, Branch = [1 9], Digits = 6), ...
                "phasecont:app:badOption");
        end

        function theToolbarExportTakesTheBranchesOfOneParameter(testCase)
            [st, m] = testCase.open();
            br1 = phasecont.continuation(m, 1.3247, Free = "a", Bounds = [-1 1.5], Direction = -1);
            br2 = phasecont.continuation(m, 1.3247, Free = "b", Bounds = [0 2]);
            br3 = phasecont.continuation(m, -1.3247, Free = "a", Bounds = [-1.5 1], Direction = 1);
            st.Runner.loadBranches({br1, br2, br3});
            st.Latex.setDigits(5);
            txt = st.exportLatexTo(testCase.out("tool.tex"));
            testCase.verifySubstring(st.Status, ...
                " The figure holds 2 of the 3 branches of the diagram (1, 3).");
            testCase.verifySubstring(st.Status, " Left out, of another parameter or kind: 2.");
            testCase.verifySubstring(txt, "Special points of branch");
        end

        function theLatexTabOffersAllBranches(testCase)
            [st, m] = testCase.open();
            testCase.twoBranches(m, st);
            lat = st.Latex;
            lat.setDigits(6);
            pick = findobj(st.Figure, "Tag", "pc-latex-diagram");
            testCase.verifyEqual(string(pick.Items(end)), "All branches of a (2)");
            testCase.verifyEqual(pick.ItemsData{end}, -1);
            before = count(lat.Source, "\begin{axis}");
            lat.insertDiagramFigure(-1);
            testCase.verifyEqual(count(lat.Source, "\begin{axis}"), before + 1);
            lat.insertDiagramTable(-1);
            testCase.verifySubstring(lat.Source, "Special points of branch 1 (EP in a).");
            % Only one of the two branches has special points.
            testCase.verifySubstring(lat.Status, "Inserted a table.");
            st.Runner.clearDiagram();
            testCase.verifyEqual(numel(pick.Items), 1);
        end
    end
end
