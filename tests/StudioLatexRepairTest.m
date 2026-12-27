classdef StudioLatexRepairTest < matlab.unittest.TestCase
    % The LaTeX export and the LaTeX tab: the status of the toolbar export,
    % a missing input file, letters that pdflatex lacks, Save PDF, the
    % Digits box and the message without TeX. A stand-in for latexmk writes
    % a prepared log, so no TeX install is needed for those.

    properties
        Temp
        HasLatexmk (1,1) logical = false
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
        function st = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function exe = standIn(testCase, name, log, makePdf)
            % A program that answers as latexmk: it writes LOG (and a PDF
            % when MAKEPDF) into out and fails when there is no PDF.
            prepared = fullfile(testCase.Temp, name + ".log");
            fid = fopen(prepared, "w");
            fprintf(fid, "%s\n", log);
            fclose(fid);
            if ispc
                exe = string(fullfile(testCase.Temp, name + ".bat"));
                lines = ["@echo off"; "if ""%~2""==""-v"" exit /b 0"; ...
                    "if not exist out mkdir out"; ...
                    "copy """ + prepared + """ out\main.log >nul"];
                if makePdf
                    lines = [lines; "echo pdf> out\main.pdf"; "exit /b 0"];
                else
                    lines = [lines; "exit /b 1"];
                end
            else
                exe = string(fullfile(testCase.Temp, name));
                lines = ["#!/bin/sh"; "[ ""$2"" = ""-v"" ] && exit 0"; "mkdir -p out"; ...
                    "cp '" + prepared + "' out/main.log"];
                if makePdf
                    lines = [lines; "echo pdf > out/main.pdf"; "exit 0"];
                else
                    lines = [lines; "exit 1"];
                end
            end
            fid = fopen(exe, "w");
            fprintf(fid, "%s\n", lines);
            fclose(fid);
            if ~ispc
                fileattrib(char(exe), "+x");
            end
        end

        function app = latex(testCase, varargin)
            app = phasecont.app.LatexStudio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(app));
        end

        function s = statusOf(~, app)
            s = string(app.Status);
        end

        function press(testCase, app, text)
            b = findobj(app.Figure, "Type", "uibutton", "Text", text);
            testCase.assertNumElements(b, 1, "button " + text);
            b.ButtonPushedFcn(b, struct());
        end

        function runEp(testCase, st, n)
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 3]);
            for k = 1:n
                r.start();
                testCase.assertTrue(r.waitRun(60));
            end
        end
    end

    methods (Test)
        function theToolbarExportNamesTheBranchOfTheFigure(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x" + newline + "init x=0.5" ...
                + newline + "done" + newline);
            testCase.runEp(st, 2);
            st.Latex.setDigits(5);
            st.exportLatexTo(string(fullfile(testCase.Temp, "two.tex")));
            testCase.verifySubstring(st.Status, "Exported ");
            testCase.verifyTrue(endsWith(st.Status, ...
                " The figure holds 2 of the 2 branches of the diagram (1, 2)."), st.Status);
        end
        function aMissingInputFileIsNamed(testCase)
            log = ["! LaTeX Error: File `part.tex' not found."; ""; ...
                "Type X to quit or <RETURN> to proceed,"; "Enter file name: "; ...
                "./main.tex:3: Emergency stop."];
            app = testCase.latex(Executable = testCase.standIn("missing", log, false));
            app.setSource("\documentclass{article}");
            r = app.compile();
            testCase.assertNumElements(r.Errors, 1);
            testCase.verifyEqual(r.Errors(1).Line, 3);
            testCase.verifySubstring(string(r.Errors(1).Message), "part.tex");
            testCase.verifySubstring(testCase.statusOf(app), "part.tex");
            testCase.verifySubstring(testCase.statusOf(app), "only the text in this tab");
        end

        function aMissingPackageAsksForTheInstall(testCase)
            log = ["! LaTeX Error: File `nothere.sty' not found."; ""; ...
                "./main.tex:2: Emergency stop."];
            app = testCase.latex(Executable = testCase.standIn("nosty", log, false));
            app.setSource("\documentclass{article}");
            app.compile();
            testCase.verifySubstring(testCase.statusOf(app), "nothere.sty");
            testCase.verifySubstring(testCase.statusOf(app), "Install");
        end

        function anOrdinaryErrorKeepsItsText(testCase)
            log = ["./main.tex:3: Undefined control sequence."; "l.3 \nope"];
            app = testCase.latex(Executable = testCase.standIn("ordinary", log, false));
            app.setSource("\documentclass{article}");
            r = app.compile();
            testCase.assertNumElements(r.Errors, 1);
            testCase.verifyEqual(string(r.Errors(1).Message), "Undefined control sequence.");
            testCase.verifyEqual(testCase.statusOf(app), "Compile failed with 1 error(s).");
        end
        function anExportWithGreekInAModelCommentCompiles(testCase)
            alpha = string(char(945));
            approx = string(char(8776));
            text = "# rate " + alpha + " " + approx + " 1, x" + string(char(8321)) ...
                + " and " + string(char(233)) + newline + "par a=1" + newline ...
                + "x'=a-x" + newline + "init x=0.5" + newline + "done" + newline;
            st = testCase.open(text);
            file = string(fullfile(testCase.Temp, "greek.tex"));
            txt = st.exportLatex(file, Model = true);
            head = extractBefore(txt, "\begin{document}");
            testCase.verifySubstring(head, "\DeclareUnicodeCharacter{03B1}");
            testCase.verifySubstring(head, "\DeclareUnicodeCharacter{2248}");
            testCase.verifySubstring(txt, "\begin{verbatim}" + newline + st.Model.Source);
            if testCase.HasLatexmk
                r = phasecont.latex.build(txt);
                testCase.verifyTrue(r.Ok, r.Log);
                rmdir(r.Folder, "s");
            else
                testCase.log("latexmk not found: the document was not compiled");
            end
        end

        function anExportOfAPlainModelDeclaresNothing(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x" + newline + "init x=0.5" ...
                + newline + "done" + newline);
            txt = st.exportLatex(string(fullfile(testCase.Temp, "plain.tex")), Model = true);
            testCase.verifyFalse(contains(txt, "DeclareUnicodeCharacter"));
        end

        function insertModelWarnsAboutGreek(testCase)
            text = "# rate " + string(char(945)) + newline + "par a=1" + newline ...
                + "x'=a-x" + newline + "init x=0.5" + newline + "done" + newline;
            st = testCase.open(text);
            st.Latex.insertModel(st.Model);
            testCase.verifySubstring(testCase.statusOf(st.Latex), "pdflatex");
            testCase.verifySubstring(testCase.statusOf(st.Latex), string(char(945)));
        end
        function savePdfKeepsAPdfAfterTheWindowCloses(testCase)
            exe = testCase.standIn("good", "This is pdfTeX.", true);
            app = phasecont.app.LatexStudio(Visible = "off", Executable = exe);
            testCase.addTeardown(@() delete(app));
            b = findobj(app.Figure, "Type", "uibutton", "Text", "Save PDF");
            testCase.assertNumElements(b, 1);
            target = string(fullfile(testCase.Temp, "kept.pdf"));
            testCase.verifyError(@() app.savePdf(target), "phasecont:app:noPdf");
            app.setSource("\documentclass{article}");
            r = app.compile();
            testCase.assertTrue(r.Ok, r.Log);
            app.savePdf(target);
            testCase.verifySubstring(testCase.statusOf(app), "kept.pdf");
            delete(app);
            testCase.verifyTrue(isfile(target));
        end
        function aCommaInDigitsIsRefused(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x" + newline + "init x=0.5" ...
                + newline + "done" + newline);
            testCase.runEp(st, 1);
            box = findobj(st.Panels.LaTeX, "Type", "uieditfield");
            testCase.assertNumElements(box, 1);
            box.Value = '1,5';
            file = string(fullfile(testCase.Temp, "comma.tex"));
            testCase.verifyError(@() st.exportLatexTo(file), "phasecont:latex:badDigits");
            testCase.verifyFalse(isfile(file));
            testCase.verifyError(@() st.Latex.insertDiagramFigure(1), "phasecont:latex:badDigits");
            box.Value = '5';
            st.exportLatexTo(file);
            testCase.verifyTrue(isfile(file));
        end
        function theMessageWithoutTexSaysWhatToDoInTheWindow(testCase)
            app = testCase.latex(Executable = "C:\nowhere\latexmk.exe");
            app.setSource("x");
            testCase.verifyError(@() app.compile(), "phasecont:latex:engineNotFound");
            testCase.press(app, "Compile");
            s = testCase.statusOf(app);
            testCase.verifySubstring(s, "LatexStudio(Executable");
            testCase.verifySubstring(s, "Save");
            testCase.verifyFalse(contains(s, "pass Executable"), s);
        end
    end
end
