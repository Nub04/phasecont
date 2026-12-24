classdef EditorRepairsTest < matlab.unittest.TestCase
    % Tests of the model editor: what it says about a slip, the Source tab,
    % the Table tab and the question before unsaved branches are lost. Every
    % test loads pckern.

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

        function st = makeStudio(testCase, wh)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Figure.Position(3:4) = wh;
            st.applyLayout();
        end

        function hints(testCase, app, cases)
            % Each row of CASES: equation lines, parameter lines, and the
            % text that the first problem holds.
            for k = 1:size(cases, 1)
                app.setEquations(cases{k, 1});
                app.setParameters(cases{k, 2});
                said = strjoin(cases{k, 1}, " | ");
                testCase.verifyFalse(app.check(), said);
                testCase.verifySubstring(app.Diagnostics(1).Message, ...
                    cases{k, 3}, said);
            end
        end

        function press(testCase, app, text)
            b = findobj(app.Figure, "Type", "uibutton", "Text", text);
            testCase.assertNotEmpty(b, text);
            b(1).ButtonPushedFcn(b(1), []);
        end

        function typed(testCase, app, text)
            % TEXT typed into the equation box, as a user leaves the box.
            box = findobj(app.Figure, "Tag", "pc-editor-eq");
            testCase.assertNumElements(box, 1);
            app.setEquations(text);
            box.ValueChangedFcn(box, []);
        end
    end

    methods (Test)
        function aNameThatStartsWithAnUnderscoreNamesBoxAndLine(testCase)
            app = testCase.makeApp();
            app.setEquations("x' = -x");
            app.setParameters("_a = 1");
            testCase.verifyFalse(app.check());
            testCase.verifyEqual(app.Diagnostics(1).Id, "phasecont:app:badAssignment");
            testCase.verifySubstring(app.Diagnostics(1).Message, "Parameters, line 1");
            testCase.verifySubstring(app.Diagnostics(1).Message, "starts with a letter");
            app.setParameters("");
            app.setInitial("_x = 1");
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "Initial values, line 1");
        end

    end

    methods
        function p = settled(~, control)
            % The pixel position once the layout has run.
            p = getpixelposition(control, true);
            for k = 1:50
                pause(0.1);
                drawnow;
                q = getpixelposition(control, true);
                if isequal(p, q)
                    return
                end
                p = q;
            end
        end

        function tf = answer(~, asked, message, value)
            asked('n') = asked('n') + 1;
            asked('text') = char(message);
            tf = value;
        end

        function runIt(testCase, runner)
            runner.start();
            testCase.assertTrue(runner.waitRun(60));
        end
    end
end
