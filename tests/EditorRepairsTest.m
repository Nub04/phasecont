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

        function theHintForAProductSaysToWriteAStar(testCase)
            app = testCase.makeApp();
            testCase.hints(app, {
                "r' = r(1 - r^2)", "", "write r*(...)"
                "x' = x(3 - x - 2*x)", "", "write x*(...)"
                "x' = x (1 - x/K)", "K = 1", "write x*(...)"
                "x' = r(1 - x)", "r = 1", "write r*(...)"
                "x' = a(1 - x)", "a = 1", "write a*(...)"
                "x' = a(1 - x)", "", "write a*(...)"
                "x' = rx - x^3", "r = 1", "write r*x"
                "x' = rx - x^3", "K = 2, r = 1", "write r*x"
                ["dx/dt = ay", "dy/dt = -x"], "a = 1", "write a*y"
                "x' = ay", "a = 1" , "`ay` is not declared"
                "x' = x^2 - ax", "a = 1", "write a*x"
                "x' = ramp(x - 1) - x", "", "If you mean a product, write ramp*(...)."
                "x' = heaviside(x - 1) - x", "", "the step function is `heav`"
                "x' = sech(x - 1)", "", "If you mean a product, write sech*(...)."
                "x' = e^(-x)", "", "exp("
                "x' = e^x", "", "exp("
                "x' = mu x", "mu = 1", "write mu*x"
                ["x' = y, y' = -x"], "", "a line of its own"
                ["x' = y; y' = -x"], "", "a line of its own"
                });
            testCase.verifyFalse(contains(app.Diagnostics(1).Message, "Give it a value"));
            % What was said before stays for a plain argument.
            testCase.hints(app, {
                "x' = -x(1)", "", "Write x alone"
                "x' = -x(t-1)", "", "delay(x, "
                "x' = -x - c*y", "", "Give it a value in Parameters, or write an equation c' = ..."
                });
        end

        function theAdviceOnADelayedValueIsGivenOnce(testCase)
            % The engine gives it in a note, the editor in a hint.
            app = testCase.makeApp();
            app.setEquations("x' = -x(t-1)");
            testCase.verifyFalse(app.check());
            said = app.Diagnostics(1).Message;
            testCase.verifySubstring(said, "For x at an earlier time write delay(x, tau)");
            testCase.verifyEqual(count(said, "delay("), 1, said);
        end

        function aCharacterFromAPasteIsNamed(testCase)
            app = testCase.makeApp();
            testCase.hints(app, {
                "x' = -x" + char(8211), "", "a dash, not a minus"
                "x' = " + char(8212) + "x", "", "a dash, not a minus"
                "x' =" + char(160) + "-x", "", "invisible"
                "x' =" + char(8203) + " -x", "", "invisible"
                "x' = -x" + char(8201), "", "invisible"
                "x' = 2" + char(8727) + "x", "", "type * for times"
                "x' = 2" + char(8901) + "x", "", "type * for times"
                });
            app.setEquations("x' = -a*x");
            for pair = {char(8211), "type a plain - for a minus"; ...
                    char(8727), "type * for times"; ...
                    char(215), "type * for times"; ...
                    char(160), "a plain blank"}.'
                app.setParameters("a = 2" + pair{1} + "3");
                testCase.verifyFalse(app.check(), pair{2});
                testCase.verifySubstring(app.Diagnostics(1).Message, pair{2});
            end
        end

        function otherSpellingsSayWhatToTypeInstead(testCase)
            app = testCase.makeApp();
            testCase.hints(app, {
                "x' = |x|", "", "abs("
                "d2x/dt2 = -x", "", "two equations: x' = v and v' = ..."
                ["x' = -x"; "x = 1"], "", "x(0) = 1"
                ["x' = -a*x"; "with a = 1"], "", "Parameters box"
                "x' = arctan(x)", "", "the inverse tangent is `atan`"
                "x' = arcsin(x)", "", "asin("
                "x' = arccos(x)", "", "acos("
                });
        end

        function aConstantInTheEquationsBoxIsSaid(testCase)
            app = testCase.makeApp();
            app.setEquations(["a = 1"; "x' = -a*x"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, ...
                "a is a fixed constant; put it in Parameters to get a slider.");
            testCase.verifyEmpty(app.Diagnostics);
            app.setEquations(["x' = -x"; "x0 = 1"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, ...
                "For an initial value of x write x(0) = 1.");
            testCase.verifyFalse(contains(app.Status, "fixed constant"));
            app.setEquations(["x' = y - x"; "y = x^2"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyFalse(contains(app.Status, "fixed constant"));
            % x0 that an equation reads is a constant of the model.
            app.setEquations(["x' = -(x - x0)"; "x0 = 1"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, ...
                "x0 is a fixed constant; put it in Parameters to get a slider.");
            testCase.verifyFalse(contains(app.Status, "write x(0)"));
        end

        function twoSpellingsOfANameSayThatCaseIsIgnored(testCase)
            app = testCase.makeApp();
            app.setEquations("r' = r*(1-r/R)");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, ...
                "r and R are the same name (case is ignored).");
            testCase.verifyEmpty(app.Diagnostics);
            app.setParameters("R = 2");
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "not case sensitive");
            app.setParameters("");
            app.setEquations(["# X is here"; "x' = -x"; "y' = Sin(x) - y"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyFalse(contains(app.Status, "same name"));
            app.selectTab("Table");
            app.setTable(States = table("x", "-K*x + k", 1, ...
                VariableNames = ["Name" "Rhs" "Init"]), ...
                Params = table("k", 1, VariableNames = ["Name" "Value"]));
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, "are the same name");
        end

        function anInitialValueForNoVariableNamesItsBox(testCase)
            app = testCase.makeApp();
            app.setEquations(["x' = y"; "y' = -x"]);
            app.setInitial("v = 1, w = 0");
            testCase.verifyFalse(app.check());
            testCase.verifyEqual(app.Diagnostics(1).Id, "phasecont:model:unknownInit");
            testCase.verifySubstring(app.Diagnostics(1).Message, ...
                "The Initial box names v, w, but the variables are x, y. " ...
                + "Change or empty that box.");
            app.setInitial("");
            app.setEquations(["x' = y"; "y' = -x"; "x(0) = 1"; "z(0) = 2"]);
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, ...
                "The Equations box gives an initial value for z, but the variables are x, y.");
        end

        function openInPlaneKeepsTheCountOfProblems(testCase)
            app = testCase.makeApp();
            app.setEquations("x' = y +");
            testCase.verifyFalse(app.check());
            testCase.press(app, "Open in plane");
            testCase.verifySubstring(app.Status, "1 problem(s). No model yet.");
            fresh = testCase.makeApp();
            testCase.press(fresh, "Open in plane");
            testCase.verifyEqual(fresh.Status, ...
                "There is no model yet. Click Check first.");
        end

        function aTableEditSaysThatItIsNotApplied(testCase)
            app = testCase.makeApp();
            app.selectTab("Table");
            app.setTable(States = table(["x"; "y"], ["y"; "-x"], [1; 0], ...
                VariableNames = ["Name" "Rhs" "Init"]));
            testCase.verifyTrue(app.check(), app.Status);
            for tag = ["pc-editor-states" "pc-editor-params" "pc-editor-aux"]
                t = findobj(app.Figure, "Tag", tag);
                testCase.assertNotEmpty(t.CellEditCallback, tag);
                testCase.verifyTrue(app.check(), app.Status);
                t.CellEditCallback(t, []);
                testCase.verifyEqual(app.Status, "Not applied yet: click Check.", tag);
            end
            testCase.verifyTrue(app.check(), app.Status);
            states = findobj(app.Figure, "Tag", "pc-editor-states");
            states.CellSelectionCallback(states, struct("Indices", [2 1]));
            del = findobj(app.Figure, "Type", "uibutton", "Text", "Delete row");
            for k = 1:numel(del)
                del(k).ButtonPushedFcn(del(k), []);
                if size(states.Data, 1) == 1
                    break
                end
            end
            testCase.verifySize(states.Data, [1 3]);
            testCase.verifyEqual(app.Status, "Not applied yet: click Check.");
        end

        function twoEquationsOnOneLineAreNotAProduct(testCase)
            app = testCase.makeApp();
            lines = ["x' = -x y' = x", "x' = -x,  y' = x", ...
                "dx/dt = -x dy/dt = x"];
            for line = lines
                testCase.hints(app, {line, "", "Put each equation on a line of its own."});
                testCase.verifyFalse( ...
                    contains(app.Diagnostics(1).Message, "To multiply"), line);
            end
        end

        function aKeywordAfterABlankIsNotAFactor(testCase)
            app = testCase.makeApp();
            testCase.hints(app, {"x' = -x if x>0", "", "if(x>0)then(a)else(b)"});
            testCase.verifyFalse(contains(app.Diagnostics(1).Message, "x*if"));
            testCase.hints(app, {"x' = -x and x", "", "no product"});
            testCase.verifyFalse(contains(app.Diagnostics(1).Message, "x*and"));
        end

        function aGreekLetterSaysToSpellIt(testCase)
            app = testCase.makeApp();
            testCase.hints(app, {
                "x' = " + char(945) + "*x", "", "spell a Greek letter"
                "x' = -k*x", char(955) + " = 1", "spell a Greek letter"
                });
        end

        function aConstantBeforeAPercentCommentIsSaid(testCase)
            app = testCase.makeApp();
            app.setEquations(["x' = -x"; "x0 = 1 % start"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, ...
                "For an initial value of x write x(0) = 1.");
            app.setEquations(["a = 1; % rate"; "x' = -a*x"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, "a is a fixed constant");
            % A name in a comment is not read by the model.
            app.setEquations(["x' = -x % not x0"; "x0 = 1"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifySubstring(app.Status, "write x(0) = 1.");
        end

        function aNameWithUnderscoreDotIsNoDerivative(testCase)
            app = testCase.makeApp();
            testCase.hints(app, {"x_dot = -x", "", ...
                "`x_dot = ...` names a quantity of its own."});
        end

        function theSourceTabFollowsTheModel(testCase)
            st = testCase.makeStudio([1100 700]);
            ed = st.Editor;
            f = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "zw.ode");
            writelines(["par q=7"; "z'=-q*z"; "w'=-w"; "init z=1,w=1"; "done"], f);
            ed.openFile(f);
            testCase.verifyEqual(string(st.Model.Variables), ["z" "w"]);
            % The tab of the editor is tagged with its name.
            tab = findobj(ed.Figure, "Tag", "Source");
            testCase.assertNumElements(tab, 1);
            src = findobj(tab, "Type", "uitextarea");
            testCase.assertNumElements(src, 1);
            for tab = ["Equations" "Table"]
                ed.selectTab(tab);
                if tab == "Equations"
                    ed.setEquations(["x' = y"; "y' = -x"]);
                else
                    ed.setTable(States = table(["a"; "b"], ["b"; "-a"], [1; 0], ...
                        VariableNames = ["Name" "Rhs" "Init"]));
                end
                testCase.verifyTrue(ed.check(), ed.Status);
                testCase.verifyEqual(strtrim(strjoin(string(src.Value), newline)), ...
                    strtrim(ed.Source), tab);
                names = string(st.Model.Variables);
                ed.selectTab("Source");
                testCase.verifyTrue(ed.check(), ed.Status);
                testCase.verifyEqual(string(st.Model.Variables), names, tab);
            end
            % Equations without initial values: a check of their .ode text
            % starts them at 0, and says so.
            ed.selectTab("Equations");
            ed.setInitial("");
            ed.setEquations(["x' = y"; "y' = -x"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            ed.selectTab("Source");
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyEqual(ed.Model.Init, [0; 0]);
            testCase.verifySubstring(ed.Status, ...
                "x, y had no initial value and now start at 0.");
        end

        function aChangedModelAsksBeforeUnsavedBranchesAreLost(testCase)
            st = testCase.makeStudio([1100 700]);
            ed = st.Editor;
            ed.setParameters("r = 1");
            ed.setInitial("x = 0");
            ed.setEquations("x' = r*x - x^3");
            testCase.verifyTrue(ed.check(), ed.Status);
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            testCase.verifyNotEmpty(st.Runner.Branches);
            testCase.assertTrue(st.Runner.unsaved());
            old = st.Model;
            source = ed.Source;
            asked = containers.Map({'n', 'text'}, {0, ''});
            st.Confirm = @(~, message) testCase.answer(asked, message, false);
            st.Figure.Visible = "on";
            % A script is never asked, and keeps what it did before.
            testCase.typed(ed, "x' = r*x - x^5");
            testCase.verifyEqual(asked('n'), 1);
            testCase.verifyEqual(string(asked('text')), ...
                "The diagram has branches that are not in a saved session. " ...
                + "Use the changed model and discard them?");
            testCase.verifySameHandle(st.Model, old);
            testCase.verifySameHandle(ed.Model, old);
            testCase.verifyEqual(ed.Source, source);
            testCase.verifyNotEmpty(st.Runner.Branches);
            box = findobj(ed.Figure, "Tag", "pc-editor-eq");
            testCase.verifyEqual(string(box.Value{1}), "x' = r*x - x^5");
            % The list of problems of the editor sits above its hint.
            hint = findobj(ed.Figure, "Tag", "pc-editor-hint");
            list = findobj(hint.Parent, "Type", "uilistbox");
            testCase.assertNumElements(list, 1);
            testCase.verifyEqual(string(list.Items), ...
                "Not in use yet: the diagram holds unsaved branches. " ...
                + "Save the session, then press Check.");
            testCase.press(ed, "Check");
            testCase.verifyEqual(asked('n'), 2);
            testCase.verifySameHandle(st.Model, old);
            % A check that changes nothing asks nothing and loses nothing.
            testCase.typed(ed, "x' = r*x - x^3");
            testCase.verifyEqual(asked('n'), 2);
            testCase.verifyEmpty(ed.Diagnostics);
            testCase.verifyNotEmpty(st.Runner.Branches);
            testCase.verifySameHandle(st.Model, old);
            % The Open button asks before it reads the file into the tab.
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(folder.Folder, "other.ode");
            writelines(["y' = -y", "init y=1", "done"], file);
            ed.openAsked(string(file));
            testCase.verifyEqual(asked('n'), 3);
            testCase.verifySameHandle(st.Model, old);
            testCase.verifyEqual(ed.Source, source);
            testCase.verifyNotEmpty(st.Runner.Branches);
            % The user says yes.
            st.Confirm = @(~, message) testCase.answer(asked, message, true);
            testCase.typed(ed, "x' = r*x - x^5");
            testCase.verifyEqual(asked('n'), 4);
            testCase.verifyNotEqual(ed.Source, source);
            testCase.verifyEmpty(st.Runner.Branches);
        end

        function aScriptIsNotAskedAndAHiddenWindowIsNot(testCase)
            st = testCase.makeStudio([1100 700]);
            ed = st.Editor;
            ed.setParameters("r = 1");
            ed.setInitial("x = 0");
            ed.setEquations("x' = r*x - x^3");
            testCase.verifyTrue(ed.check(), ed.Status);
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            asked = containers.Map({'n', 'text'}, {0, ''});
            st.Confirm = @(~, message) testCase.answer(asked, message, false);
            % Hidden window, a box edit.
            testCase.typed(ed, "x' = r*x - x^5");
            testCase.verifyEqual(asked('n'), 0);
            testCase.verifyEqual(string(st.Model.Variables), "x");
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            testCase.assertTrue(st.Runner.unsaved());
            st.Figure.Visible = "on";
            ed.setEquations("x' = r*x - x^7");
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyEqual(asked('n'), 0);
        end

        function theTablesShowEveryColumnAndButton(testCase)
            sizes = {[1100 700], [1400 850]};
            for k = 1:numel(sizes)
                st = testCase.makeStudio(sizes{k});
                ed = st.Editor;
                ed.selectTab("Table");
                ed.setTable(States = table(["x"; "y"], ["y"; "-x"], [1; 0], ...
                    VariableNames = ["Name" "Rhs" "Init"]), ...
                    Params = table("a", 1, VariableNames = ["Name" "Value"]), ...
                    Aux = table("e", "x^2", VariableNames = ["Name" "Expr"]));
                drawnow;
                tables = ["pc-editor-states" "pc-editor-params" "pc-editor-aux"];
                wide = zeros(1, 3);
                top = zeros(1, 3);
                for j = 1:3
                    t = findobj(ed.Figure, "Tag", tables(j));
                    p = testCase.settled(t);
                    wide(j) = p(3);
                    top(j) = p(2);
                    % A header and a row.
                    testCase.verifyGreaterThanOrEqual(p(4), 47, tables(j));
                    % The columns share the width of the table, so that a
                    % long right-hand side does not push Init out of sight.
                    testCase.verifyTrue( ...
                        all(endsWith(string(t.ColumnWidth), "x")), tables(j));
                end
                testCase.verifyGreaterThan(min(wide), 200);
                testCase.verifyTrue(issorted(flip(top), "strictascend"), ...
                    "States above Parameters above Aux");
                for text = ["Add row" "Delete row"]
                    b = findobj(ed.Figure, "Type", "uibutton", "Text", text);
                    testCase.assertNumElements(b, 3);
                    for j = 1:3
                        p = testCase.settled(b(j));
                        testCase.verifyGreaterThanOrEqual(p(3), 60, text);
                        testCase.verifyGreaterThanOrEqual(p(4), 20, text);
                    end
                end
                delete(st);
            end
        end

    end

    methods
        function p = settled(~, control)
            % The pixel position once the layout has run.
            fixtures.waitForPlaced(control);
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
