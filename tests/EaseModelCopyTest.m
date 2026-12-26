classdef EaseModelCopyTest < matlab.unittest.TestCase
    % m.jacobian(x, p) and m.withParams(p).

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
        function theJacobianOfAnOde(testCase)
            m = testCase.model("par a=2,b=3" + newline + "x'=a*x*y" + newline + "y'=b*x-y^2");
            testCase.verifyEqual(m.jacobian([1 2]), [4 2; 3 -4], AbsTol = 1e-14);
            testCase.verifyEqual(m.jacobian([1; 2], [5 7]), [10 5; 7 -4], AbsTol = 1e-14);
            testCase.verifyEqual(m.jacobian([1 2], struct(b = 7)), [4 2; 7 -4], AbsTol = 1e-14);
            testCase.verifyEqual(m.jacobian([1 2], []), [4 2; 3 -4], AbsTol = 1e-14);
        end

        function theJacobianOfAMapIsThatOfF(testCase)
            m = testCase.model("par r=2" + newline + "x(t+1)=r*x*(1-x)");
            testCase.verifyEqual(m.jacobian(0.25), 1, AbsTol = 1e-14);
        end

        function whatHasNoJacobianSaysWhy(testCase)
            d = testCase.model("par tau=1" + newline + "x'=-delay(x,tau)");
            testCase.verifyWhy(@() d.jacobian(1), "delay");
            f = testCase.model("x'=sin(t)-x");
            testCase.verifyWhy(@() f.jacobian(1), "uses t");
            m = testCase.model("x'=y" + newline + "y'=-x");
            testCase.verifyError(@() m.jacobian([1 2 3]), "phasecont:engine:badArg");
            testCase.verifyError(@() m.jacobian([1 2; 3 4]), "phasecont:engine:badArg");
            testCase.verifyError(@() m.jacobian([1 NaN]), "phasecont:engine:badArg");
            big = testCase.model("x'=1/x");
            testCase.verifyWhy(@() big.jacobian(0), "NaN or infinite");
            testCase.verifyError(@() m.jacobian([1 2], 5), "phasecont:model:badParameter");
        end

        function withParamsGivesANewModel(testCase)
            m = testCase.model("par a=2,b=3" + newline + "x'=a-b*x" + newline + "init x=1");
            m2 = m.withParams(struct(b = 5));
            testCase.addTeardown(@() delete(m2));
            testCase.verifyEqual(m.ParameterValues, [2; 3]);
            testCase.verifyEqual(m2.ParameterValues, [2; 5]);
            testCase.verifyEqual(m.rhs(1), -1);
            testCase.verifyEqual(m2.rhs(1), -3);
            testCase.verifyEqual(m2.SourceSha256, m.SourceSha256);
            testCase.verifyEqual(m2.Init, m.Init);
            testCase.verifyEqual(m2.File, m.File);
            testCase.verifyEqual(m2.Evaluator, m.Evaluator);
            m3 = m2.withParams([7 11]);
            testCase.addTeardown(@() delete(m3));
            testCase.verifyEqual(m3.ParameterValues, [7; 11]);
            testCase.verifyEqual(phasecont.equilibrium(m2, 0).U, 0.4, AbsTol = 1e-10);
            testCase.verifyError(@() m.withParams(struct(c = 1)), ...
                "phasecont:model:unknownParameter");
            testCase.verifyError(@() m.withParams(1), "phasecont:model:badParameter");
            delete(m);
            testCase.verifyEqual(m2.rhs(1), -3);
        end

        function aSavedCopyKeepsItsValues(testCase)
            m = testCase.model("par a=2" + newline + "x'=a-x" + newline + "init x=1");
            m2 = m.withParams(struct(a = 9));
            testCase.addTeardown(@() delete(m2));
            dir = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(dir.Folder, "m.mat");
            save(file, "m2", "m");
            s = load(file);
            testCase.addTeardown(@() delete(s.m2));
            testCase.addTeardown(@() delete(s.m));
            testCase.verifyEqual(s.m2.ParameterValues, 9);
            testCase.verifyEqual(s.m.ParameterValues, 2);
            testCase.verifyEqual(s.m2.rhs(0), 9);
        end

        function anOpenInitialValueStaysOpen(testCase)
            m = phasecont.Model.fromEquationsOpen("x' = -a*x", Params = struct(a = 1));
            testCase.addTeardown(@() delete(m));
            m2 = m.withParams(struct(a = 2));
            testCase.addTeardown(@() delete(m2));
            testCase.verifyTrue(isnan(m2.Init));
        end

        function parseWarningsAreNotRepeated(testCase)
            text = "@ nosuchoption=1" + newline + "par a=1" + newline + "x'=a-x" + newline + "done" + newline;
            old = warning("off", "phasecont:model:parseWarning");
            m = phasecont.Model.fromSource(text);
            warning(old);
            testCase.addTeardown(@() delete(m));
            m2 = testCase.verifyWarningFree(@() m.withParams(struct(a = 2)));
            delete(m2);
        end

        function aScriptSessionKeepsTheRunsNotTheModelValues(testCase)
            % What the help of withParams says about session files.
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + "init x=0");
            m2 = m.withParams(struct(a = 3));
            testCase.addTeardown(@() delete(m2));
            tr = phasecont.simulate(m2, 0, [0 1]);
            dir = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(dir.Folder, "s.pcsession.json");
            save(phasecont.Session(m2, {tr}), file);
            s = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(s.Model));
            testCase.verifyEqual(s.Model.ParameterValues, 1);
            testCase.verifyEqual(s.Items{1}.P, 3);
            testCase.verifyEqual(s.Items{1}.X, tr.X);
        end

        function theWindowSavesTheValuesOfACopy(testCase)
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline + "init x=1,y=1");
            m2 = m.withParams(struct(a = 3));
            testCase.addTeardown(@() delete(m2));
            dir = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(dir.Folder, "a.pcsession.json");
            app = phasecont.app.PhasePlane(m2, Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.saveSession(file);
            back = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(back));
            testCase.verifyEqual(back.Params, 3);
            plain = fullfile(dir.Folder, "b.pcsession.json");
            app1 = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app1));
            app1.saveSession(plain);
            testCase.verifyFalse(contains(fileread(plain), """parameters"""));
        end
        function anEditInTheWindowKeepsTheValuesOfACopy(testCase)
            % An edit that does not touch a parameter keeps the value that
            % the window had for it, for a copy as for a slider.
            m = testCase.model("par a=1,b=0" + newline + "x'=a-x+b" + newline + ...
                "y'=-y" + newline + "init x=1,y=1");
            m2 = m.withParams(struct(a = 3));
            testCase.addTeardown(@() delete(m2));
            app = phasecont.app.Studio(m2, Visible = "off");
            testCase.addTeardown(@() delete(app));
            editor = app.Editor;
            editor.selectTab("Source");
            editor.setSource(replace(m2.Source, "y'=-y", "y'=-2*y"));
            testCase.assertTrue(editor.check());
            testCase.verifyEqual(app.Plane.Params, [3; 0]);
            % A value that the edit itself changed wins.
            editor.setSource(replace(app.Plane.Model.Source, "a=1", "a=5"));
            testCase.assertTrue(editor.check());
            testCase.verifyEqual(app.Plane.Params, [5; 0]);
        end
    end

    methods
        function m = model(testCase, body)
            m = phasecont.Model.fromSource(body + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function verifyWhy(testCase, f, word)
            try
                f();
                testCase.verifyFail("expected an error");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:model:noJacobian");
                testCase.verifySubstring(string(err.message), word);
            end
        end
    end
end
