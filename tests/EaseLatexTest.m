classdef EaseLatexTest < matlab.unittest.TestCase
    % A long line of the model source in the LaTeX of the Studio window is
    % set in smaller type, so that it stays on the page (docs/SPEC.md,
    % section 9).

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

    methods (Test)
        function aShortSourceIsWrittenAsBefore(testCase)
            m = testCase.model(65);
            [tex, said] = phasecont.app.LatexStudio.modelBlock(m);
            testCase.verifyEqual(tex, "\noindent\textbf{Model source}" + newline ...
                + "\begin{verbatim}" + newline + m.Source + newline + "\end{verbatim}");
            testCase.verifyEqual(said, "");
        end

        function aLongerLineTakesSmallerType(testCase)
            sizes = ["small" "footnotesize" "scriptsize"];
            widths = [66 73; 74 81; 82 92];
            for k = 1:3
                for w = widths(k, :)
                    [tex, said] = phasecont.app.LatexStudio.modelBlock(testCase.model(w));
                    testCase.verifySubstring(tex, "\begingroup\" + sizes(k) + newline ...
                        + "\begin{verbatim}", string(w));
                    testCase.verifyTrue(endsWith(tex, "\end{verbatim}" + newline + "\endgroup"));
                    testCase.verifyEqual(said, ...
                        " The model source is in smaller type, for a line of " + w + " characters.");
                end
            end
        end

        function aLineTooLongEvenThenIsNamed(testCase)
            m = testCase.model(93);
            [tex, said] = phasecont.app.LatexStudio.modelBlock(m);
            testCase.verifySubstring(tex, "\begingroup\scriptsize");
            testCase.verifyEqual(said, " Line 1 of the model source runs off the page, " ...
                + "which holds 92 characters. On the Source tab, break it with a \ at the end of the first part.");
        end

        function theExportAndTheInsertSayIt(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(testCase.model(78));
            file = fullfile(testCase.Temp, "model.tex");
            txt = st.exportLatex(file, Model = true);
            testCase.verifySubstring(txt, "\begingroup\footnotesize");
            % It fits there, so the status line is as before.
            testCase.verifyEqual(st.Status, "Exported " + file + ".");
            st.Latex.insertModel(st.Model);
            testCase.verifyEqual(st.Latex.Status, "Inserted the model source. " ...
                + "The model source is in smaller type, for a line of 78 characters.");
            st.openModel(testCase.model(100));
            st.exportLatex(file, Model = true);
            testCase.verifySubstring(st.Status, "Exported " + file ...
                + ". Line 1 of the model source runs off the page");
        end

        function theSmallerTypeFitsThePage(testCase)
            [status, ~] = system("latexmk -norc -v");
            testCase.assumeTrue(status == 0, "latexmk is not installed");
            for w = [65 73 81 92]
                st = phasecont.app.Studio(Visible = "off");
                closer = onCleanup(@() delete(st));
                st.openModel(testCase.model(w));
                txt = st.exportLatex(fullfile(testCase.Temp, "page" + w + ".tex"), Model = true);
                r = phasecont.latex.build(txt);
                testCase.verifyTrue(r.Ok, string(w));
                testCase.verifyFalse(contains(r.Log, "Overfull \hbox"), string(w));
                rmdir(r.Folder, "s");
                clear closer
            end
        end
    end

    methods
        function m = model(~, width)
            % A model whose first source line has WIDTH characters.
            head = "x' = -x";
            line = head + join(repmat(" ", 1, width - strlength(head) - strlength("+0*x")), "") + "+0*x";
            assert(strlength(line) == width);
            m = phasecont.Model.fromSource(line + newline + "init x=1" + newline + "done");
        end
    end
end
