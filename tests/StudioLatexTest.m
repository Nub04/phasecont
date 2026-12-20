classdef StudioLatexTest < matlab.unittest.TestCase
    % Tests the LaTeX export of phasecont.app.Studio (M6): Export LaTeX writes
    % a whole document with the model source and the figure and the table of
    % a picked branch, the LaTeX tab inserts the same blocks from the diagram,
    % Digits has no default, and the document compiles with latexmk (the
    % compile tests are filtered when latexmk is not on the path). The
    % windows are hidden.

    properties
        HasLatexmk (1,1) logical = false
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
            [status, ~] = system("latexmk -norc -v");
            testCase.HasLatexmk = status == 0;
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, m] = runEp(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            testCase.assertTrue(r.waitRun(60));
        end
    end

    methods (Test)
        function theExportHoldsTheModelTheFigureAndTheTable(testCase)
            [st, m] = testCase.runEp();
            file = fullfile(testCase.Temp, "doc.tex");
            txt = st.exportLatex(file, Branch = 1, Model = true, Digits = 6);
            testCase.verifyTrue(isfile(file));
            testCase.verifyEqual(string(fileread(file)), txt);
            testCase.verifySubstring(txt, "\begin{axis}");
            testCase.verifySubstring(txt, "\begin{tabular}");
            testCase.verifySubstring(txt, "\begin{verbatim}" + newline + m.Source);
            testCase.verifyTrue(endsWith(strtrim(txt), "\end{document}"));
            % The figure is the one figureFromBranch and pgfplots make.
            br = st.Runner.Branches{1};
            fig = phasecont.latex.pgfplots(phasecont.latex.figureFromBranch(br, Var = "v"), Digits = 6);
            testCase.verifySubstring(txt, strtrim(fig.Tex));
            tab = phasecont.latex.specialTable(br, Digits = 6);
            testCase.verifySubstring(txt, strtrim(tab.Tex));
            % The LaTeX tab holds the document.
            testCase.verifyEqual(string(st.Latex.Source), txt);
            testCase.verifyEqual(st.Status, "Exported " + file + ".");
        end

        function digitsHasNoDefaultAndNothingIsWrittenWithoutIt(testCase)
            [st, ~] = testCase.runEp();
            file = fullfile(testCase.Temp, "nodigits.tex");
            testCase.verifyError(@() st.exportLatex(file, Branch = 1), "phasecont:latex:missingDigits");
            testCase.verifyFalse(isfile(file));
            % The model alone needs no digits.
            st.exportLatex(file, Model = true);
            testCase.verifyTrue(isfile(file));
            testCase.verifyError(@() st.exportLatex(file), "phasecont:app:badOption");
            testCase.verifyError(@() st.exportLatex(file, Branch = 9, Digits = 6), "phasecont:app:badOption");
        end

        function theNormAxisNeedsAVariable(testCase)
            [st, ~] = testCase.runEp();
            st.Runner.setYAxis("norm");
            file = fullfile(testCase.Temp, "norm.tex");
            testCase.verifyError(@() st.exportLatex(file, Branch = 1, Digits = 6), "phasecont:app:badOption");
            txt = st.exportLatex(file, Branch = 1, Digits = 6, Var = "w");
            testCase.verifySubstring(txt, "\begin{axis}");
            % The figure follows the variable of the diagram when it is one.
            st.Runner.setYAxis("w");
            a = st.exportLatex(file, Branch = 1, Digits = 6);
            testCase.verifyEqual(a, txt);
        end

        function theToolbarExportUsesThePickedBranchAndTheDigitsField(testCase)
            [st, ~] = testCase.runEp();
            file = fullfile(testCase.Temp, "toolbar.tex");
            b = findobj(st.Figure, "Tag", "pc-tool-export-latex");
            testCase.verifyNotEmpty(b.ButtonPushedFcn);
            testCase.verifyEqual(string(b.Enable), "on");
            % The Digits field of the LaTeX tab is empty: no export.
            testCase.verifyError(@() st.exportLatexTo(file), "phasecont:latex:missingDigits");
            testCase.verifyFalse(isfile(file));
            st.Latex.setDigits(5);
            txt = st.exportLatexTo(file);
            testCase.verifySubstring(txt, "\begin{axis}");
            testCase.verifySubstring(txt, "\begin{verbatim}");
            testCase.verifyTrue(isfile(file));
        end

        function theLatexTabInsertsFromTheDiagram(testCase)
            [st, m] = testCase.runEp();
            lat = st.Latex;
            lat.setDigits(6);
            items = string(findobj(st.Figure, "Tag", "pc-latex-diagram").Items);
            testCase.verifyEqual(numel(items), 1);
            testCase.verifySubstring(items(1), "EP");
            lat.insertDiagramFigure(1);
            lat.insertDiagramTable(1);
            lat.insertModel(m);
            src = lat.Source;
            testCase.verifySubstring(src, "\begin{axis}");
            testCase.verifySubstring(src, "\begin{tabular}");
            testCase.verifySubstring(src, "\begin{verbatim}");
            testCase.verifyError(@() lat.insertDiagramFigure(3), "phasecont:app:noBranch");
            % A new run shows up in the list; Clear empties it.
            st.Runner.clearDiagram();
            items = string(findobj(st.Figure, "Tag", "pc-latex-diagram").Items);
            testCase.verifySubstring(items(1), "no branch");
        end

        function aModelWithTheVerbatimEndIsRefused(testCase)
            src = "par a=1" + newline + "x'=-a*x" + newline + "y'=-y" + newline + ...
                "init x=1,y=1" + newline + "done" + newline;
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            fake = struct("Source", "a" + newline + "\end{verbatim}" + newline + "b");
            testCase.verifyError(@() phasecont.app.LatexStudio.modelBlock(fake), "phasecont:latex:badInput");
        end

        function theExportedDocumentCompiles(testCase)
            testCase.assumeTrue(testCase.HasLatexmk, "latexmk is not installed");
            [st, ~] = testCase.runEp();
            file = fullfile(testCase.Temp, "compile.tex");
            txt = st.exportLatex(file, Branch = 1, Model = true, Digits = 6);
            r = phasecont.latex.build(txt);
            testCase.verifyTrue(r.Ok, r.Log);
            testCase.verifyTrue(isfile(r.Pdf));
            rmdir(r.Folder, "s");
        end

        function theLatexTabCompilesWhatItInserted(testCase)
            testCase.assumeTrue(testCase.HasLatexmk, "latexmk is not installed");
            [st, m] = testCase.runEp();
            lat = st.Latex;
            lat.setDigits(6);
            lat.insertDiagramFigure(1);
            lat.insertDiagramTable(1);
            lat.insertModel(m);
            r = lat.compile();
            testCase.verifyTrue(r.Ok, r.Log);
        end
    end
end
