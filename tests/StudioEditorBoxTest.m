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
                "2^3", 2^3; "-2^2", -2^2; "(-2)^2", (-2)^2; "2^-1", 2^(-1); ...
                "2^3^2", (2^3)^2; "2^-1^2", (2^(-1))^2; "-2^-2^2", -((2^(-2))^2); ...
                "1/2/4", 1/2/4; "8-3-2", 8-3-2; "1+2*3", 1+2*3; ...
                "(1+2)*3", (1+2)*3; "2*(3+4)/7", 2*(3+4)/7; "10/3*3", 10/3*3; ...
                "1e3", 1e3; "1.5e-2", 1.5e-2; ".5", .5; "2.", 2.; "-(3)", -(3); ...
                "--2", -(-2); "2*-3", 2*-3; "2--3", 2 - -3; "2-+3", 2 - +3; ...
                "2*+3", 2*+3; "0.1+0.2", 0.1+0.2; "1/(1+1/3)", 1/(1+1/3); ...
                "pi^2", pi^2; "-pi^2", -pi^2; "4^0.5", 4^0.5; "2^0.5", 2^0.5; ...
                "8^(1/3)", 8^(1/3); "(1+pi)^2", (1+pi)^2; "1/(2*pi)", 1/(2*pi); ...
                "3*pi/4", 3*pi/4; "100*1e-2", 100*1e-2; "1e-400", 1e-400; ...
                "1/(1/0)", 1/(1/0); "((2))", ((2)); "2 * pi", 2 * pi; ...
                " -  4 + 1", - 4 + 1; "7/3", 7/3; "1-1e-16", 1-1e-16; ...
                "2^10-1", 2^10-1; "(-8)^3", (-8)^3; "10^-3", 10^(-3); ...
                "1.23456789012345678", 1.23456789012345678; "0^0", 0^0; ...
                "-0.5e1", -0.5e1; "5/2^2", 5/2^2; "-2*-2", -2*-2; ...
                "3^-2*9", (3^(-2))*9; "1/3+1/3+1/3", 1/3+1/3+1/3; "(((1/7)))", 1/7};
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

        % ---- initial values typed with the equations (43) ----

        function initialValuesInTheEquationsBoxAreRead(testCase)
            app = testCase.oscillator();
            app.setEquations(["x' = y"; "y' = -x"; "x(0) = 1"; "init y=1/4"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.Init, [1; 0.25]);
            testCase.verifySubstring(app.Status, ...
                "Initial values from the Equations box: x = 1, y = 0.25.");
            % The same value in both boxes is one value.
            app.setInitial("X = 1");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.Init, [1; 0.25]);
            % A case variant and the i and ic spellings.
            app.setInitial("");
            app.setEquations(["x' = y"; "y' = -x"; "i X=2, Y(0)=3"]);
            testCase.verifyFalse(app.check());
            app.setEquations(["x' = y"; "y' = -x"; "ic X=2 Y=3"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.Init, [2; 3]);
        end

        function twoDifferentInitialValuesAreADiagnostic(testCase)
            app = testCase.oscillator();
            app.setParameters("c = 1");
            testCase.verifyTrue(app.check());
            good = app.Model;
            app.setEquations(["x' = y"; "y' = -x"; "x(0) = 1"]);
            app.setInitial("x = 2");
            testCase.verifyFalse(app.check());
            testCase.verifySameHandle(app.Model, good);
            d = app.Diagnostics(1);
            testCase.verifyEqual(d.Id, "phasecont:model:ambiguousInit");
            testCase.verifyEqual(d.Line, 3);
            box = findobj(app.Figure, "Type", "uilistbox");
            testCase.verifySubstring(string(box.Items), "line 3");
            testCase.verifySubstring(d.Message, "x");
            app.setInitial("");
            app.setEquations(["x' = y"; "y' = -x"; "x(0) = 1"; "x(0) = 2"]);
            testCase.verifyFalse(app.check());
            testCase.verifyEqual(app.Diagnostics(1).Id, "phasecont:model:ambiguousInit");
            testCase.verifyEqual(app.Diagnostics(1).Line, 4);
            % A value that is not arithmetic names its line.
            app.setEquations(["x' = y"; "y' = -x"; "x(0) = a"]);
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "line 3");
        end

        function aLineNumberStaysAfterTheInitialValueLines(testCase)
            app = testCase.makeApp();
            app.setEquations(["x(0) = 1"; "x' = -q*x"]);
            testCase.verifyFalse(app.check());
            testCase.verifyEqual(app.Diagnostics(1).Line, 2);
        end

        function theScriptBuildersAreUnchanged(testCase)
            testCase.verifyError(@() phasecont.Model.fromEquations( ...
                "x' = -x" + newline + "init x=1"), "phasecont:model:initInText");
            testCase.verifyError(@() phasecont.Model.fromEquations("x' = -x", ...
                Init = struct(X = 1)), "phasecont:model:missingInit");
        end

        % ---- initial value names without case (21) ----

        function initialNamesIgnoreCaseAndOthersNameTheVariables(testCase)
            app = testCase.oscillator();
            app.setInitial("X = 1, Y = 0");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.Init, [1; 0]);
            app.setInitial("z = 1");
            testCase.verifyFalse(app.check());
            testCase.verifyEqual(app.Diagnostics(1).Id, "phasecont:model:unknownInit");
            testCase.verifySubstring(app.Diagnostics(1).Message, "z");
            testCase.verifySubstring(app.Diagnostics(1).Message, "x, y");
            app.setInitial("x = 1, X = 2");
            testCase.verifyFalse(app.check());
            testCase.verifyEqual(app.Diagnostics(1).Id, "phasecont:model:duplicateName");
        end

        % ---- spellings (14) ----

        function harmlessSpellingsAreRead(testCase)
            ref = phasecont.Model.fromEquations(["x' = y"; "y' = -x^3 - 2*x"], ...
                Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(ref));
            forms = { ...
                ["x'(t) = y"; "y'(t) = -x(t)^3 - 2*x(t)"], ...
                ["dx(t)/dt = y"; "dy(t)/dt = -x^3 - 2*x"], ...
                ["x' = y;"; "y' = -x^3 - 2*x ;;"], ...
                ["% a comment"; "x' = y % speed"; "y' = -x^3 - 2*x; % force"], ...
                ["x' = y"; "y' = -x.^3 - 2.*x./1"], ...
                ["x' = y"; "y' = " + char(8722) + "x" + char(179) + " " ...
                    + char(8722) + " 2" + char(183) + "x"], ...
                ["x' = y"; "y' = -x^3 - 2" + char(215) + "x"]};
            app = testCase.makeApp();
            app.setInitial("x = 1, y = 0");
            for k = 1:numel(forms)
                app.setEquations(forms{k});
                testCase.verifyTrue(app.check(), strjoin(forms{k}, " | ") + " " + app.Status);
                testCase.verifyEqual(app.Model.rhs([0.3; -0.7]), ...
                    ref.rhs([0.3; -0.7]), ...
                    strjoin(forms{k}, " | "), AbsTol = 1e-12);
            end
            app.setEquations("x(t+1) = 0.5*x(t)");
            app.setInitial("x = 1");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyTrue(app.Model.IsMap);
            app.setEquations(["x' = y"; "y' = -x" + char(178)]);
            app.setInitial("");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.rhs([3; 0]), [0; -9]);
            % An array block keeps its percent signs.
            app.setEquations(["%[1..2]"; "x[j]' = -x[j]"; "%"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.Variables, ["x1" "x2"]);
        end

        function spellingsWithoutACertainMeaningGetAHint(testCase)
            app = testCase.makeApp();
            cases = { ...
                "x'' = -x", "two equations: x' = v and v' = "; ...
                "x(n+1) = 2*x", "x(t+1) = "; ...
                ["xdot = y"; "y' = -x"], "write x' = "; ...
                ["xdot = y"; "ydot = -x"], "write y' = "; ...
                "x' = x" + char(8800), "plain"};
            for k = 1:size(cases, 1)
                app.setEquations(cases{k, 1});
                testCase.verifyFalse(app.check(), strjoin(cases{k, 1}, " | "));
                testCase.verifySubstring(app.Diagnostics(1).Message, cases{k, 2}, ...
                    strjoin(cases{k, 1}, " | "));
            end
            testCase.verifySubstring( ...
                findobj(app.Figure, "Type", "uilabel", "Text", "Equations").Tooltip, ...
                "x(t+1)");
        end

        % ---- spellings that must not change the meaning (14) ----

        function aRaisedDigitNeverJoinsWhatFollows(testCase)
            app = testCase.makeApp();
            two = char(178);
            app.setParameters("e1 = 4");
            app.setInitial("x = 1.7, y = -2.3");
            x = 1.7;
            y = -2.3;
            same = {['x' two 'y'], x^2*y; ['x' two 'e1'], x^2*4; ...
                ['x' two '(1-x)'], x^2*(1-x); ['x' two 'x'], x^3};
            for k = 1:size(same, 1)
                app.setEquations(["x' = " + string(same{k, 1}); "y' = e1"]);
                testCase.verifyTrue(app.check(), same{k, 1} + " " + app.Status);
                f = app.Model.rhs([x; y]);
                testCase.verifyEqual(f(1), same{k, 2}, same{k, 1}, AbsTol = 1e-12);
                % The student typed no 2y, so no warning names one.
                testCase.verifyEmpty(app.Diagnostics, same{k, 1});
            end
            % A digit after it, a power in front of it and an argument of t
            % have no single reading.
            for text = [string(['x' two '2']) string(['x' two '.5']) ...
                    string(['y**x' two]) string(['x' two '(t)']) ...
                    string(['x' two '(t-1)'])]
                app.setEquations(["x' = " + text; "y' = e1"]);
                testCase.verifyFalse(app.check(), text);
                testCase.verifySubstring(app.Diagnostics(1).Message, ...
                    "such as x^2", text);
            end
        end

        function aTableLineKeepsItsPercentSign(testCase)
            app = testCase.makeApp();
            app.setEquations(["table h % 11 0 1 t^2 % a square"; ...
                "tab g % 11 0 1 t"; "x' = -h(x) - g(x)"]);
            app.setInitial("x = 1");
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.rhs(0.5), -0.75, AbsTol = 1e-12);
        end

        function hintsSayWhatToTypeForWhatIsMeant(testCase)
            app = testCase.makeApp();
            app.setInitial("x = 1");
            cases = { ...
                "x' = -x(t-1)", "delay(x, "; ...
                "x' = -x(t - tau)", "delay(x, "; ...
                "x' = -x(1)", "Write x alone"; ...
                string(['x' char(8217) ' = -x']), "straight apostrophe"; ...
                string(['x' char(8242) ' = -x']), "straight apostrophe"; ...
                "x' = x" + char(8800), "letters, digits, + - * / ^"};
            app.setParameters("tau = 1");
            for k = 1:size(cases, 1)
                app.setEquations(cases{k, 1});
                testCase.verifyFalse(app.check(), cases{k, 1});
                testCase.verifySubstring(app.Diagnostics(1).Message, ...
                    cases{k, 2}, cases{k, 1});
            end
            % What the hint for a delay says to type builds.
            app.setEquations("x' = -delay(x, tau)");
            testCase.verifyTrue(app.check(), app.Status);
        end

        function initLinesAreReadOrSayWhy(testCase)
            app = testCase.oscillator();
            % XPP takes any word that starts with i for init.
            app.setEquations(["x' = y"; "y' = -x"; "ini x=1"; "Init y=2"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(app.Model.Init, [1; 2]);
            app.setEquations(["x' = y"; "y' = -x"; "init x(0)=1"]);
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "init line");
            % Two values that differ after the sixth digit are told apart.
            app.setEquations(["x' = y"; "y' = -x"; "x(0) = 1/3"]);
            app.setInitial("x = 0.333333");
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "0.3333333333333333");
        end

        function aMessageThatSaysWhatToTypeIsShownWhole(testCase)
            % A list line does not wrap, so its end is out of sight.
            app = testCase.oscillator();
            app.setInitial("x = 1, y = 0");
            app.setParameters("a = e");
            testCase.verifyFalse(app.check());
            label = findobj(app.Figure, "Tag", "pc-editor-hint");
            testCase.verifyEqual(string(label.Visible), "on");
            testCase.verifyEqual(string(label.Text), app.Diagnostics(1).Message);
            testCase.verifySubstring(label.Text, "for example a = 2*pi/3");
            app.setParameters("");
            app.setEquations(["x' = y"; "y' = -x"; "init x(0)=1"]);
            app.setInitial("");
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(label.Text, "without (0)");
            app.setEquations(["x' = y +"; "y' = -x"]);
            testCase.verifyFalse(app.check());
            testCase.verifyTrue(startsWith(label.Text, "line 1, column "), label.Text);
            app.setEquations(["x' = y"; "y' = -x"]);
            testCase.verifyTrue(app.check(), app.Status);
            testCase.verifyEqual(string(label.Visible), "off");
        end

        function aBeginnersSlipNamesWhatToType(testCase)
            app = testCase.oscillator();
            cases = { ...
                "w = 2pi", "write * before pi, as in 2*pi"; ...
                "w = 2 pi", "write * before pi, as in 2*pi"; ...
                "w = 1,5", "a decimal takes a point, as in 1.5"; ...
                "w = " + char(8722) + "1", "type a plain - for a minus"; ...
                "w = 1,,c = 2", "line 1: an entry between two separators is empty"};
            for k = 1:size(cases, 1)
                app.setParameters(cases{k, 1});
                testCase.verifyFalse(app.check(), cases{k, 1});
                testCase.verifySubstring(app.Diagnostics(1).Message, ...
                    cases{k, 2}, cases{k, 1});
            end
        end

        % ---- warnings (26) ----

        function parserWarningsStandInTheListAndDoNotBlock(testCase)
            app = testCase.makeApp();
            app.setEquations(["x' = 2x"; "y' = -y"]);
            testCase.verifyTrue(app.check());
            testCase.verifyNotEmpty(app.Model);
            testCase.assertNumElements(app.Diagnostics, 1);
            d = app.Diagnostics(1);
            testCase.verifyEqual(d.Id, "phasecont:model:parseWarning");
            testCase.verifyEqual(d.Line, 1);
            testCase.verifySubstring(d.Message, "Warning: ");
            testCase.verifySubstring(d.Message, "write `2*x`");
            testCase.verifySubstring(app.Status, "1 warning(s)");
            box = findobj(app.Figure, "Type", "uilistbox");
            testCase.verifySubstring(string(box.Items), "line 1");
            app.setEquations(["x' = 2*x"; "y' = -y"]);
            testCase.verifyTrue(app.check());
            testCase.verifyEmpty(app.Diagnostics);
        end

        % ---- the other tabs follow the model (32) ----

        function staleTabsAreEmptiedAndSayWhichModelIsOpen(testCase)
            st = testCase.makeStudio([1100 700]);
            ed = st.Editor;
            eq = testCase.areaOf(ed, "pc-editor-eq");
            ed.setEquations(["u' = v"; "v' = -u"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyEqual(string(eq.Value{1}), "u' = v");
            f = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "xy.ode");
            writelines(["x'=y"; "y'=-x"; "init x=1"; "done"], f);
            ed.openFile(f);
            testCase.verifyEqual(string(st.Model.Variables), ["x" "y"]);
            testCase.verifyEqual(strtrim(string(eq.Value)), "");
            testCase.verifySubstring(string(eq.Placeholder), "xy.ode");
            ed.selectTab("Equations");
            testCase.verifyFalse(ed.check());
            testCase.verifyEqual(string(st.Model.Variables), ["x" "y"]);
            % A model from outside the editor empties them as well.
            m = phasecont.Model.fromEquations(["p' = q"; "q' = -p"], ...
                Init = struct(p = 1, q = 0), Name = "pq.ode");
            testCase.addTeardown(@() delete(m));
            ed.setEquations(["x' = y"; "y' = -x"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            st.openModel(m);
            testCase.verifyEqual(strtrim(string(eq.Value)), "");
            testCase.verifySubstring(string(eq.Placeholder), "pq.ode");
            testCase.verifyEqual(height(ed.Figure.findobj("Tag", "pc-editor-states").Data), 0);
            % A good Table check empties the Equations box; a failed one
            % keeps what is typed.
            ed.selectTab("Equations");
            ed.setEquations(["x' = y"; "y' = -q*x"]);
            testCase.verifyFalse(ed.check());
            testCase.verifyEqual(string(eq.Value{1}), "x' = y");
            ed.selectTab("Table");
            ed.setTable(States = table(["a"; "b"], ["b"; "-a"], [1; 0], ...
                VariableNames = ["Name" "Rhs" "Init"]));
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyEqual(strtrim(string(eq.Value)), "");
            testCase.verifySubstring(string(eq.Placeholder), "Table");
            states = findobj(ed.Figure, "Tag", "pc-editor-states");
            testCase.verifySize(states.Data, [2 3]);
            note = findobj(ed.Figure, "Tag", "pc-editor-table-note");
            testCase.verifyEqual(string(note.Visible), "off");
            ed.selectTab("Equations");
            ed.setEquations(["x' = y"; "y' = -x"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifySize(states.Data, [0 3]);
            testCase.verifyEqual(string(note.Visible), "on");
            testCase.verifySubstring(string(note.Text), "Equations");
            % With a row typed into it the tab is not empty any more.
            ed.selectTab("Table");
            add = findobj(ed.Figure, "Type", "uibutton", "Text", "Add row");
            add(1).ButtonPushedFcn(add(1), []);
            testCase.verifyEqual(string(note.Visible), "off");
            % setTable fills it too.
            ed.selectTab("Equations");
            ed.setEquations(["x' = -y"; "y' = x"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyEqual(string(note.Visible), "on");
            ed.setTable(Params = table("a", 1, VariableNames = ["Name" "Value"]));
            testCase.verifyEqual(string(note.Visible), "off");
        end

        % ---- room (10, 33) ----

        function theBoxesAndTheInitialValuesPanelHaveRoom(testCase)
            % A line of a text box is 14 px and its frame 8 px, so two lines
            % need 36 px and three need 50 px.
            st = testCase.makeStudio([1100 700]);
            ed = st.Editor;
            lorenz = ["x' = s*(y - x)"; "y' = r*x - y - x*z"; "z' = x*y - b*z"];
            ed.setEquations(lorenz);
            ed.setParameters("s=10" + newline + "r=28" + newline + "b=8/3");
            ed.setInitial("x=1" + newline + "y=1" + newline + "z=1");
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifyBoxes(ed, 50);
            testCase.verifySliceRows(st, 1);
            % With a problem under the tabs every box still has two lines.
            ed.setEquations(["x' = s*(y - x)"; "y' = r*x - y - x*z"; "z' = x*y - q*z"]);
            testCase.verifyFalse(ed.check());
            testCase.verifyBoxes(ed, 36);
            % The same with a long message that is shown whole.
            ed.setParameters("s=10" + newline + "r=28" + newline + "b=e");
            testCase.verifyFalse(ed.check());
            testCase.verifyBoxes(ed, 36);
            % A message longer than the room is cut in its middle: what to
            % type stands at its end and the tooltip holds all of it.
            ed.setParameters("s=10" + newline + "r=28" + newline ...
                + "b=" + join(repmat("abcdefgh", 1, 30), ""));
            testCase.verifyFalse(ed.check());
            testCase.verifyBoxes(ed, 36);
            label = findobj(ed.Figure, "Tag", "pc-editor-hint");
            testCase.verifySubstring(label.Text, "for example a = 2*pi/3.");
            testCase.verifySubstring(label.Text, "Parameters, line 3");
            testCase.verifyEqual(string(label.Tooltip), ed.Diagnostics(1).Message);
            % A message of the parser that quotes a long line with no blank.
            ed.setParameters("s=10" + newline + "r=28" + newline + "b=8/3");
            ed.setEquations(["x' = s*(y - x)"; "y' = r*x - y - x*z"; ...
                "solve z = " + join(repmat("x*y", 1, 80), "+")]);
            testCase.verifyFalse(ed.check());
            testCase.verifyBoxes(ed, 36);
            testCase.verifyLessThanOrEqual(strlength(label.Text), 170);
            testCase.verifyGreaterThan(strlength(ed.Diagnostics(1).Message), 200);
            testCase.verifyEqual(string(label.Tooltip), ed.Diagnostics(1).Message);
            % Wide letters take more lines for the same length.
            wide = ["solve Z = " + join(repmat("W*W", 1, 80), "+")
                "SOLVE Z = " + join(repmat("MMMMMM", 1, 40), " ")];
            for line = wide'
                ed.setEquations(["x' = s*(y - x)"; "y' = r*x - y - x*z"; line]);
                testCase.verifyFalse(ed.check());
                testCase.verifyBoxes(ed, 36);
            end
            ed.setEquations(lorenz);
            ed.setParameters("s=10" + newline + "r=28" + newline + "b=8/3");
            % Six states: four rows of the Initial values panel show, two
            % while there is one warning and one while there is a problem
            % or more than one warning, when the list shows two entries.
            six = ["a' = b"; "b' = c"; "c' = d"; "d' = e"; "f' = a"];
            ed.setEquations([six; "e' = -a"]);
            ed.setParameters("");
            ed.setInitial("");
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifySliceRows(st, 4);
            ed.setEquations([six; "e' = -2a"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.verifySliceRows(st, 2);
            testCase.verifyBoxes(ed, 36);
            ed.setEquations([six(1:4); "f' = 2a"; "e' = -2a"]);
            testCase.verifyTrue(ed.check(), ed.Status);
            testCase.assertNumElements(ed.Diagnostics, 2);
            testCase.verifySliceRows(st, 1);
            testCase.verifyBoxes(ed, 36);
            list = findobj(st.Panels.Model, "Type", "uilistbox");
            testCase.verifyGreaterThanOrEqual(testCase.settledHeight(list, 60, Inf), 60);
            ed.setEquations([six; "e' = -q"]);
            testCase.verifyFalse(ed.check());
            testCase.verifySliceRows(st, 1);
            testCase.verifyBoxes(ed, 36);
        end
    end

    methods
        function verifyBoxes(testCase, ed, least)
            for tag = ["pc-editor-eq" "pc-editor-par" "pc-editor-ini"]
                h = testCase.settledHeight(testCase.areaOf(ed, tag), least, Inf);
                testCase.verifyGreaterThanOrEqual(h, least, tag);
            end
        end

        function verifySliceRows(testCase, st, rows)
            % The height of the table itself: its header and ROWS rows.
            tbl = findobj(st.Panels.Slice, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            h = testCase.settledHeight(tbl, 24 + 23 * rows, 36 + 23 * rows);
            testCase.verifyGreaterThanOrEqual(h, 24 + 23 * rows);
            testCase.verifyLessThanOrEqual(h, 36 + 23 * rows);
        end

        function h = settledHeight(~, control, low, high)
            % The height once two looks a moment apart agree in [LOW, HIGH].
            % A hidden window reports an earlier height until it lays out.
            % After 60 s the height that it has.
            drawnow
            h = control.Position(4);
            clock = tic;
            k = 0;
            while toc(clock) < 60
                pause(0.2)
                drawnow
                before = h;
                h = control.Position(4);
                k = k + 1;
                if h == before && k > 2 && h >= low && h <= high
                    return
                end
            end
        end
    end
end
