classdef RestWinTest < matlab.unittest.TestCase
    % Repairs of the Run tab, the panels and their help texts. The windows
    % are hidden.

    properties (Constant)
        One = "par a=1" + newline + "x'=a-x" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Plane2 = "par a=0" + newline + "x'=a-x" + newline + "y'=-y" + newline + "done" + newline
    end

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
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = open(testCase, text)
            st = phasecont.app.Studio(Visible = "off", Model = testCase.model(text));
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function file = temp(testCase, name)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = string(fullfile(f.Folder, name));
        end

        function press(testCase, st, text)
            b = findobj(st.Figure, "Type", "uibutton", "Text", text);
            testCase.assertNumElements(b, 1, "one button " + text);
            b.ButtonPushedFcn(b, struct());
        end

        function pressLatex(testCase, st, text)
            b = findobj(st.Panels.LaTeX, "Type", "uibutton", "Text", text);
            testCase.assertNumElements(b, 1, "one button " + text);
            b.ButtonPushedFcn(b, struct());
        end
    end

    methods (Test)
        % ---- a Diagram press that starts at From or To ----

        function aPressFromToSaysNothingOfTheEmptyHalf(testCase)
            % The slider stands on To: the first half ends with one point,
            % the second draws the branch.
            st = testCase.open(testCase.One);
            st.Plane.diagramFrom("a", [0 1]);
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifyFalse(contains(st.Status, "leaves From and To"), st.Status);
            testCase.verifyFalse(contains(st.Status, "a: 1 point"), st.Status);
            testCase.verifySubstring(st.Status, "EP branch in a: ");
        end

        function aPressFromFromSaysNothingOfTheEmptyHalf(testCase)
            st = testCase.open(testCase.One);
            st.Plane.diagramFrom("a", [1 3]);
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifyFalse(contains(st.Status, "leaves From and To"), st.Status);
            testCase.verifyFalse(contains(st.Status, "a: 1 point"), st.Status);
            testCase.verifySubstring(st.Status, "EP branch in a: ");
        end

        function aPressWithTwoEmptyHalvesSaysWhy(testCase)
            st = testCase.open(testCase.One);
            st.Plane.diagramFrom("a", [1 - 1e-13, 1]);
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifySubstring(st.Status, "leaves From and To");
            testCase.verifySubstring(st.Status, "a: 1 point, stop Bounds");
            testCase.verifyFalse(contains(st.Status, "1 points"), st.Status);
        end

        % ---- the T box of the Ensemble tab ----

        function theEnsembleReadsTotalAsThePlaneDoes(testCase)
            % XPPAUT reads every name that starts with total as total. An
            % unusable one leaves T empty in both.
            st = testCase.open("@ totaltime=abc" + newline + "x'=-x" + newline + "done" + newline);
            testCase.verifyEmpty(st.Plane.T);
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-t").Value), "");
            st = testCase.open("@ totaltime=30" + newline + "x'=-x" + newline + "done" + newline);
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-t").Value), "30");
        end

        % ---- a replay of a session without a run ----

        function aReplayWithoutARunSaysItOnce(testCase)
            st = testCase.open(testCase.Plane2);
            file = testCase.temp("none.json");
            st.saveSession(file);
            res = testCase.verifyWarningFree(@() st.replaySession(file));
            testCase.verifyEmpty(res);
            testCase.verifyEqual(st.Status, ...
                "The session holds no run, so nothing was replayed.");
            % The function for scripts still warns.
            testCase.verifyWarning(@() phasecont.session.replay(file), ...
                "phasecont:session:noRuns");
        end

        % ---- the tables of the model editor with a problem shown ----

        function theTablesKeepThreeRowsBesideAProblem(testCase)
            for sz = [1100 1400; 700 850]
                st = phasecont.app.Studio(Visible = "off");
                testCase.addTeardown(@() delete(st));
                st.Figure.Position = [50 50 sz.'];
                st.applyLayout();
                ed = st.Editor;
                ed.selectTab("Table");
                ed.setTable(States = table("x", "-x + y", 0, ...
                    VariableNames = ["Name" "Rhs" "Init"]), ...
                    Params = table("a", 1, VariableNames = ["Name" "Value"]));
                testCase.verifyFalse(ed.check());
                for tag = ["pc-editor-states" "pc-editor-params" "pc-editor-aux"]
                    t = testCase.one(st, tag);
                    p = settledPosition(t);
                    % A header and three rows.
                    testCase.verifyGreaterThanOrEqual(p(4), 96, ...
                        sprintf("%s at %d by %d", tag, sz));
                end
                % The States table, which the problem names, is in sight:
                % inside the box of the Table tab, which scrolls.
                t = testCase.one(st, "pc-editor-states");
                p = settledPosition(t);
                box = settledPosition(t.Parent);
                testCase.verifyGreaterThanOrEqual(p(2), box(2) - 1, mat2str([p; box]));
                testCase.verifyLessThanOrEqual(p(2) + p(4), box(2) + box(4) + 1, mat2str([p; box]));
                % With the problem gone the tables share the tab again.
                ed.setTable(Params = table("y", 1, VariableNames = ["Name" "Value"]));
                testCase.verifyTrue(ed.check(), ed.Status);
                g = testCase.one(st, "pc-editor-states").Parent;
                testCase.verifyEqual(string(g.RowHeight([2 4 6])), ["1x" "1x" "1x"]);
            end
        end

        function aTallWindowSharesTheTabBetweenTheTables(testCase)
            % Three rows are a floor: a window that has room for more keeps
            % its taller tables beside a problem.
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Figure.Position = [50 50 1100 999];
            st.applyLayout();
            testCase.assumeGreaterThanOrEqual(st.Figure.Position(4), 990);
            ed = st.Editor;
            ed.selectTab("Table");
            ed.setTable(States = table("x", "-x + y", 0, ...
                VariableNames = ["Name" "Rhs" "Init"]), ...
                Params = table("a", 1, VariableNames = ["Name" "Value"]));
            testCase.verifyFalse(ed.check());
            p = settledPosition(testCase.one(st, "pc-editor-states"));
            testCase.verifyGreaterThanOrEqual(p(4), 115);
        end

        % ---- the marks of an ensemble of a map ----

        function theEnsembleMarksOfAMapLieOnTheDiagonal(testCase)
            % The plane of a map with one variable is a cobweb, where a
            % state x is the point (x, x). Both kinds of member, the ones
            % that stay and the ones that escape, have their marks.
            st = testCase.open("par r=2.8" + newline + "x(t+1)=r*x*(1-x)" ...
                + newline + "init x=0.4" + newline + "@ total=50" + newline + "done" + newline);
            testCase.one(st, "pc-ens-backend").Value = "cpu";
            st.Plane.setWindow([0.1 0.9 0 1]);
            st.Ensembler.start();
            testCase.assertTrue(st.Ensembler.waitRun(90));
            testCase.verifySubstring(st.Status, "Ensemble: ");
            ends = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNumElements(ends, 1, st.Status);
            testCase.verifyEqual(ends.XData, ends.YData);
            testCase.verifyEqual(ends.XData, 1 - 1/2.8 + 0 * ends.XData, AbsTol = 1e-3);
            st.Plane.setWindow([-0.6 1.4 -0.6 1.4]);
            testCase.verifyWarning(@() runEnsemble(st), "phasecont:ensemble:memberStopped");
            testCase.verifySubstring(st.Status, "Ensemble: ");
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"), st.Status);
            % The paths lie on the diagonal too.
            testCase.one(st, "pc-ens-samples").Value = "50";
            testCase.one(st, "pc-ens-show").Value = "Trajectories";
            testCase.verifyWarning(@() runEnsemble(st), "phasecont:ensemble:memberStopped");
            paths = findobj(st.Plane.Axes, "Tag", "pc-ensemble-traj");
            testCase.assertNumElements(paths, 1, st.Status);
            testCase.verifyEqual(paths.XData, paths.YData);
        end

        function theNoPathsAdviceOfAMapCanBeFollowed(testCase)
            % A map keeps whole iterates, so the number that the advice
            % names has to divide N.
            st = testCase.open("par r=2.8" + newline + "x(t+1)=r*x*(1-x)" ...
                + newline + "init x=0.4" + newline + "@ total=50" + newline + "done" + newline);
            testCase.one(st, "pc-ens-backend").Value = "cpu";
            testCase.one(st, "pc-ens-show").Value = "Trajectories";
            st.Plane.setWindow([0.1 0.9 0 1]);
            st.Ensembler.start();
            testCase.assertTrue(st.Ensembler.waitRun(90));
            testCase.verifySubstring(st.Status, "Type 50 in Samples");
            testCase.one(st, "pc-ens-samples").Value = "50";
            st.Ensembler.start();
            testCase.assertTrue(st.Ensembler.waitRun(90));
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-traj"), st.Status);
        end

        % ---- the diagram list of the LaTeX tab ----

        function theLatexDiagramListSaysOnePoint(testCase)
            st = testCase.open(testCase.One);
            st.Plane.diagramFrom("a", [0 1]);
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.pressLatex(st, "Refresh diagram");
            items = string(testCase.one(st, "pc-latex-diagram").Items);
            testCase.verifyTrue(any(endsWith(items, ", 1 point")), join(items, " | "));
            testCase.verifyFalse(any(endsWith(items, ", 1 points")), join(items, " | "));
        end

        % ---- help texts ----

        function theHelpSaysThatADelayModelIsRefused(testCase)
            m = testCase.model("x'=-delay(x,1)" + newline + "done" + newline);
            testCase.verifyError(@() phasecont.equilibrium(m, 1), "phasecont:engine:badArg");
            testCase.verifyError(@() phasecont.equilibria(m, 1), "phasecont:engine:badArg");
            testCase.verifyError(@() phasecont.simulate(m, 1, [0 1]), "phasecont:engine:badArg");
            for name = ["phasecont.equilibrium" "phasecont.equilibria" "phasecont.simulate"]
                said = join(split(strtrim(string(help(name)))), " ");
                testCase.verifySubstring(lower(said), "a delay model", name);
                testCase.verifySubstring(said, "phasecont:engine:badArg", name);
            end
        end

        function theScriptTextHasItsOwnHelp(testCase)
            said = string(help("phasecont.app.StudioScript.text"));
            testCase.verifySubstring(said, "Copy as script");
        end

        % ---- a singular matrix with no cause from the engine ----

        function aSingularMatrixWithoutACauseSaysWhatIsKnown(testCase)
            said = phasecont.app.RunPanel.plainError(MException("phasecont:engine:numeric", ...
                "%s", "singular matrix: matrix is singular to working precision"), true);
            testCase.verifySubstring(said, "No equilibrium was found from this start");
            testCase.verifySubstring(said, "Try another start");
            testCase.verifyFalse(contains(said, "not isolated"), said);
        end

        % ---- the buttons of the model editor and of the LaTeX tab ----

        function theModelButtonsDoTheirWork(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            ed = st.Editor;
            ed.setEquations("x' = a - x");
            ed.setParameters("a = 2");
            testCase.press(st, "Check");
            testCase.assertNotEmpty(ed.Model, ed.Status);
            testCase.press(st, "Open in plane");
            testCase.verifyNotEmpty(st.Plane);
            file = testCase.temp("made.ode");
            [folder, name, ext] = fileparts(file);
            % Cancel in the dialog writes nothing.
            st.PutFile = @(varargin) deal(0, 0);
            testCase.press(st, "Save as .ode");
            testCase.verifyFalse(isfile(file));
            st.PutFile = @(varargin) deal(char(name + ext), char(folder + filesep));
            testCase.press(st, "Save as .ode");
            testCase.assertTrue(isfile(file), ed.Status);
            testCase.verifySubstring(string(fileread(file)), "a=2");
            writelines(["par b=3"; "z'=b-z"; "done"], file);
            st.GetFile = @(varargin) deal(char(name + ext), char(folder + filesep));
            testCase.press(st, "Open file");
            testCase.verifyEqual(ed.Model.Variables(:), "z", ed.Status);
            ed.selectTab("Table");
            t = testCase.one(st, "pc-editor-params");
            add = buttonOfRow(t.Parent, "Add row", 3);
            del = buttonOfRow(t.Parent, "Delete row", 3);
            rows = height(t.Data);
            add.ButtonPushedFcn(add, struct());
            testCase.verifyEqual(height(t.Data), rows + 1);
            t.CellSelectionCallback(t, struct("Indices", [rows + 1, 1]));
            del.ButtonPushedFcn(del, struct());
            testCase.verifyEqual(height(t.Data), rows);
        end

        function theLatexButtonsDoTheirWork(testCase)
            % A fold at a = 0, so the diagram has a point for the table.
            st = testCase.open("par a=1" + newline + "x'=a-x^2" + newline + "init x=1" ...
                + newline + "done" + newline);
            st.Plane.selectPoint(1);
            st.Plane.diagramFrom("a", [-1 2]);
            testCase.assertTrue(st.Runner.waitRun(90));
            tex = st.Latex;
            src = testCase.temp("in.tex");
            writelines(["\documentclass{article}"; "\begin{document}"; "MARK"; "\end{document}"], src);
            [folder, name, ext] = fileparts(src);
            st.GetFile = @(varargin) deal(char(name + ext), char(folder + filesep));
            testCase.pressLatex(st, "Open");
            testCase.assertSubstring(tex.Source, "MARK");
            out = testCase.temp("out.tex");
            [folder, name, ext] = fileparts(out);
            % A document without a file asks where to save.
            testCase.pressLatex(st, "New");
            st.PutFile = @(varargin) deal(char(name + ext), char(folder + filesep));
            testCase.pressLatex(st, "Save");
            testCase.assertTrue(isfile(out), tex.Status);
            tex.setDigits(6);
            testCase.pressLatex(st, "Refresh diagram");
            % The second branch of the press holds the fold.
            k = find(cellfun(@(b) ~isempty(b.Specials), st.Runner.Branches), 1);
            testCase.assertNotEmpty(k);
            pick = testCase.one(st, "pc-latex-diagram");
            pick.Value = k;
            testCase.pressLatex(st, "Insert diagram figure");
            testCase.verifySubstring(tex.Source, "\begin{axis}");
            testCase.pressLatex(st, "Insert diagram table");
            testCase.verifySubstring(tex.Source, "\begin{tabular}");
            br = st.Runner.Branches{k};
            assignin("base", "pcButtonBranch", br);
            testCase.addTeardown(@() evalin("base", "clear pcButtonBranch"));
            testCase.pressLatex(st, "Refresh");
            before = count(tex.Source, "\begin{axis}");
            testCase.pressLatex(st, "Insert figure");
            testCase.verifyEqual(count(tex.Source, "\begin{axis}"), before + 1, tex.Status);
            testCase.pressLatex(st, "Insert table");
            testCase.verifyEqual(count(tex.Source, "\begin{tabular}"), 2, tex.Status);
            testCase.pressLatex(st, "Insert model");
            testCase.verifySubstring(tex.Source, "x'=a-x^2");
        end

    end
end

function runEnsemble(st)
st.Ensembler.start();
st.Ensembler.waitRun(90);
end

function p = settledPosition(control)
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

function b = buttonOfRow(grid, text, row)
% The button TEXT of the button row ROW of the Table tab.
all_ = findobj(grid, "Type", "uibutton", "Text", text);
at = arrayfun(@(h) h.Parent.Layout.Row == row, all_);
b = all_(at);
end
