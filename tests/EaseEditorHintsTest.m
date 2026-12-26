classdef EaseEditorHintsTest < matlab.unittest.TestCase
    % Tests sentences of the LaTeX tab of phasecont.app.Studio: counts of
    % one. The windows are hidden.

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
    end

    methods (Test)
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
