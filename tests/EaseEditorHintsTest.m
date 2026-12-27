classdef EaseEditorHintsTest < matlab.unittest.TestCase
    % Tests sentences of the model editor and the LaTeX tab of
    % phasecont.app.Studio: formula lines in the OK line, counts of one, and
    % a window that was read from a .fig file. The windows are hidden.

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
        function st = window(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
        end

        function stub = stubWithOneError(testCase)
            % Stands in for latexmk: it writes a log with one error line.
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            if ispc
                stub = string(fullfile(tmp.Folder, "pcstublatexmk.bat"));
                body = ["@echo off"; "if not ""%1""==""-pdf"" exit /b 0"; "mkdir out"; ...
                    "echo ./main.tex:1: Undefined control sequence.> out\main.log"; ...
                    "exit /b 1"];
            else
                stub = string(fullfile(tmp.Folder, "pcstublatexmk"));
                body = ["#!/bin/sh"; "[ ""$1"" = -pdf ] || exit 0"; "mkdir out"; ...
                    "echo './main.tex:1: Undefined control sequence.' > out/main.log"; ...
                    "exit 1"];
            end
            writelines(body, stub);
            if ~ispc
                fileattrib(char(stub), "+x");
            end
        end

        function ed = typed(testCase, equations)
            st = testCase.window();
            ed = st.Editor;
            ed.setEquations(equations);
            testCase.assertTrue(ed.check(), ed.Status);
        end
    end

    methods (Test)
        function theOkLineNamesAFormulaLine(testCase)
            ed = testCase.typed(["x' = y"; "y = -4*x"]);
            testCase.verifySubstring(ed.Status, ...
                "y is a formula and not a variable. For an equation write y' = ... there.");
        end

        function theOkLineNamesEveryFormulaLineOfAMap(testCase)
            ed = testCase.typed(["x(t+1) = r + s"; "r = x^2"; "s = 2*x"]);
            testCase.verifySubstring(ed.Status, "r, s are formulas and not variables. " ...
                + "For an equation write r(t+1) = ..., s(t+1) = ... there.");
        end

        function aModelWithoutAFormulaSaysNothingOfOne(testCase)
            ed = testCase.typed(["x' = -x"; "y' = x - y"]);
            testCase.verifyFalse(contains(ed.Status, "formula"));
            % A number alone is a constant, which another sentence says.
            ed.setEquations(["x' = -k*x"; "k = 2"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyFalse(contains(ed.Status, "formula"));
            testCase.verifySubstring(ed.Status, "fixed constant");
        end

        function theSecondDerivativeAdviceStandsOnce(testCase)
            st = testCase.window();
            ed = st.Editor;
            ed.setEquations("x'' = -x");
            testCase.assertFalse(ed.check());
            said = ed.Diagnostics(1).Message;
            testCase.verifyNumElements(strfind(lower(said), "second derivative"), 1, said);
            testCase.verifySubstring(said, "two equations: x' = v and v' = ");
        end

        function aWindowReadFromAFigFileSaysThatItIsAPicture(testCase)
            st = testCase.window();
            st.Editor.setEquations("x' = -a*x");
            st.Editor.setParameters("a = 1");
            testCase.assertTrue(st.Editor.check(), st.Editor.Status);
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(tmp.Folder, "studio.fig");
            savefig(st.Figure, file);
            fig = openfig(file, "invisible");
            testCase.addTeardown(@() delete(fig));
            said = "This window is a saved picture. Open Studio again with phasecont.app.Studio.";
            line = findall(fig, "Tag", "pc-status");
            testCase.verifyEqual(string(line.Text), said);
            for tag = ["pc-tool-open" "pc-btn-fill" "pc-case-add"]
                b = findall(fig, "Tag", tag);
                testCase.assertNotEmpty(b, tag);
                line.Text = '';
                b(1).ButtonPushedFcn(b(1), []);
                testCase.verifyEqual(string(line.Text), said, tag);
            end
            more = findall(fig, "Tag", "pc-more");
            line.Text = '';
            more(1).ValueChangedFcn(more(1), []);
            testCase.verifyEqual(string(line.Text), said);
        end

        function oneErrorIsCountedAsOne(testCase)
            stub = testCase.stubWithOneError();
            app = phasecont.app.LatexStudio(Visible = "off", Executable = stub);
            testCase.addTeardown(@() delete(app));
            r = app.compile();
            testCase.assertNumElements(r.Errors, 1);
            testCase.verifyEqual(message(@() app.selectError(2)), ...
                "There is 1 error, so 2 is not one of them.");
        end

        function oneBranchIsCountedAsOne(testCase)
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
            testCase.assertNumElements(r.Branches, 1);
            lat = st.Latex;
            testCase.verifyEqual(message(@() lat.insertDiagramFigure(3)), ...
                "The diagram has 1 branch, so 3 is not one of them.");
        end
    end
end

function text = message(call)
% The sentence of the error that CALL raises, "" when it raises none.
text = "";
try
    call();
catch err
    text = string(err.message);
end
end
