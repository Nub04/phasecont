classdef StudioEditorBoxTest < matlab.unittest.TestCase
    % Tests of what the model editor accepts and says: constant arithmetic in
    % the Parameters and Initial boxes, initial values typed with the
    % equations, spellings it rewrites, warnings, stale tabs, and the room of
    % its boxes and of the Initial values panel. Every test loads pckern.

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

    methods
        function app = makeApp(testCase)
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
        end

        function app = oscillator(testCase)
            app = testCase.makeApp();
            app.setEquations(["x' = y"; "y' = -x"]);
        end

        function box = areaOf(testCase, app, tag)
            box = findobj(app.Figure, "Tag", tag);
            testCase.assertNumElements(box, 1, tag);
        end

        function st = makeStudio(testCase, wh)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Figure.Position(3:4) = wh;
            st.applyLayout();
        end
    end

    methods (Test)
        % ---- constant arithmetic in the value boxes (25) ----

        function constantArithmeticGivesWhatMatlabGives(testCase)
            cases = { ...
                "1/3", 1/3; "2*pi", 2*pi; "pi", pi; "-pi", -pi; "pi/2", pi/2; ...
                "2^3", 2^3; "-2^2", -2^2; "(-2)^2", (-2)^2; "2^-1", 2^-1; ...
                "2^3^2", 2^3^2; "2^-1^2", 2^-1^2; "-2^-2^2", -2^-2^2; ...
                "1/2/4", 1/2/4; "8-3-2", 8-3-2; "1+2*3", 1+2*3; ...
                "(1+2)*3", (1+2)*3; "2*(3+4)/7", 2*(3+4)/7; "10/3*3", 10/3*3; ...
                "1e3", 1e3; "1.5e-2", 1.5e-2; ".5", .5; "2.", 2.; "-(3)", -(3); ...
                "--2", - -2; "2*-3", 2*-3; "2--3", 2 - -3; "2-+3", 2 - +3; ...
                "2*+3", 2*+3; "0.1+0.2", 0.1+0.2; "1/(1+1/3)", 1/(1+1/3); ...
                "pi^2", pi^2; "-pi^2", -pi^2; "4^0.5", 4^0.5; "2^0.5", 2^0.5; ...
                "8^(1/3)", 8^(1/3); "(1+pi)^2", (1+pi)^2; "1/(2*pi)", 1/(2*pi); ...
                "3*pi/4", 3*pi/4; "100*1e-2", 100*1e-2; "1e-400", 1e-400; ...
                "1/(1/0)", 1/(1/0); "((2))", ((2)); "2 * pi", 2 * pi; ...
                " -  4 + 1", - 4 + 1; "7/3", 7/3; "1-1e-16", 1-1e-16; ...
                "2^10-1", 2^10-1; "(-8)^3", (-8)^3; "10^-3", 10^-3; ...
                "1.23456789012345678", 1.23456789012345678; "0^0", 0^0; ...
                "-0.5e1", -0.5e1; "5/2^2", 5/2^2; "-2*-2", -2*-2; ...
                "3^-2*9", 3^-2*9; "1/3+1/3+1/3", 1/3+1/3+1/3; "(((1/7)))", 1/7};
            n = size(cases, 1);
            testCase.assertGreaterThanOrEqual(n, 50);
            app = testCase.makeApp();
            app.setEquations("x' = -x");
            names = "p" + (1:n);
            lines = names + " = " + string(cases(:, 1)).';
            app.setParameters(lines(:));
            testCase.assertTrue(app.check(), app.Status);
            for k = 1:n
                testCase.verifyEqual(app.Model.ParameterValues( ...
                    app.Model.Parameters == names(k)), cases{k, 2}, cases{k, 1});
            end
            % The box keeps what was typed.
            box = testCase.areaOf(app, "pc-editor-par");
            testCase.verifyEqual(string(box.Value{1}), "p1 = 1/3");
        end

        function whatIsNotArithmeticSaysWhereAndGivesAnExample(testCase)
            app = testCase.oscillator();
            bad = ["w = 2pi" "w = a" "w = sqrt(2)" "w = e" "w = 1/0" ...
                "w = (-8)^(1/3)" "w = (1+2" "w = 1 2" "w = +3" "w = +pi" ...
                "w = 2**3" "w =" "w = 1b=2" "w(0) = 1" "w = 1)" "w = PI*" ...
                "w = " + join(repmat("(", 1, 600), "") + "1"];
            for text = bad
                app.setParameters(["# comment"; text]);
                testCase.verifyFalse(app.check(), text);
                d = app.Diagnostics(1);
                testCase.verifyEqual(d.Id, "phasecont:app:badAssignment", text);
                testCase.verifySubstring(d.Message, "Parameters, line 2", text);
                testCase.verifySubstring(d.Message, "for example", text);
            end
        end

        function pairsShareALineAndX0NamesAnInitialValue(testCase)
            app = testCase.oscillator();
            app.setEquations(["x' = a*y"; "y' = -b*x"]);
            app.setParameters("a=1/2 b = 2 * pi");
            app.setInitial("x(0)=1 y(0) = -1/2");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.ParameterValues(app.Model.Parameters == "a"), 0.5);
            testCase.verifyEqual(app.Model.ParameterValues(app.Model.Parameters == "b"), 2*pi);
            testCase.verifyEqual(app.Model.Init, [1; -0.5]);
        end

    end

    methods
        function verifyBoxes(testCase, ed, least)
            drawnow
            for tag = ["pc-editor-eq" "pc-editor-par" "pc-editor-ini"]
                box = testCase.areaOf(ed, tag);
                testCase.verifyGreaterThanOrEqual(box.Position(4), least, tag);
            end
        end

        function verifySliceRows(testCase, st, rows)
            drawnow
            tbl = findobj(st.Panels.Slice, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            testCase.verifyGreaterThanOrEqual(tbl.Position(4), 24 + 22 * rows);
        end
    end
end
