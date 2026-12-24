classdef IntegrationItemsTest < matlab.unittest.TestCase
    % Small repairs of release 1.1.1: an @ option that starts with total,
    % the notes of a diagnostic of the engine, a session with no run, a help
    % text of continuation, a sentence that the status line said twice and
    % the line style of the cycles of a delay model.
    % The windows are hidden.

    properties (Constant)
        Plane = "x'=-x" + newline + "y'=-y" + newline + "init x=1,y=1" + newline
    end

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
            testCase.Temp = t.Folder;
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = studio(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function app = editor(testCase)
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
        end

        function type(~, st, tag, value)
            box = findobj(st.Figure, "Tag", tag);
            old = box.Value;
            box.Value = value;
            if ~isempty(box.ValueChangedFcn)
                box.ValueChangedFcn(box, struct("Value", value, "PreviousValue", old));
            end
        end

        function start(testCase, st)
            button = findobj(st.Figure, "Tag", "pc-run-start");
            button.ButtonPushedFcn(button, struct());
            testCase.assertTrue(st.Runner.waitRun(120), st.Status);
        end

        function message = refusal(testCase, text)
            message = "";
            try
                testCase.model(text);
            catch err
                message = string(err.message);
            end
        end
    end

    methods (Test)
        % ---- @ totaltime and other names that start with total ----

        function aLongerNameThatStartsWithTotalSetsT(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ totaltime=200" + newline + "done" + newline));
            testCase.verifyEqual(st.Plane.T, 200);
        end

        function theLastNameThatStartsWithTotalWins(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ total=5" + newline + "@ totalx=7" + newline + "done" + newline));
            testCase.verifyEqual(st.Plane.T, 7);
        end

        function aBadValueIsNamedAsItIsWritten(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ totaltime=abc" + newline + "done" + newline));
            testCase.verifyEmpty(st.Plane.T);
            testCase.verifySubstring(strjoin(st.Plane.Notes, " "), ...
                "@ totaltime = abc is not a positive number; enter T.");
        end

        function aChangedTotaltimeIsTakenFromTheEditor(testCase)
            st = testCase.studio(Model = testCase.model( ...
                testCase.Plane + "@ totaltime=30" + newline + "done" + newline));
            p = st.openEdited(testCase.model( ...
                testCase.Plane + "@ totaltime=40" + newline + "done" + newline), false);
            testCase.verifyEqual(p.T, 40);
        end

        % ---- the notes of a diagnostic ----

        function theErrorOfAModelGivesTheNote(testCase)
            said = testCase.refusal("x'=-e*x" + newline + "done" + newline);
            testCase.verifySubstring(said, ...
                "`e` is not declared; note: for Euler's number write `exp(1)`");
        end

        function aNoteAboutAnotherLineNamesTheLine(testCase)
            said = testCase.refusal("x'=-x" + newline + "x=1" + newline + "done" + newline);
            testCase.verifySubstring(said, "note: `x` is first declared here (line 1)");
        end

        function theEditorShowsTheNote(testCase)
            app = testCase.editor();
            app.setEquations("x' = -e*x");
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, ...
                "`e` is not declared. For Euler's number write `exp(1)`. ");
            hint = findobj(app.Figure, "Tag", "pc-editor-hint");
            testCase.verifySubstring(string(hint.Text), "exp(1)");
        end

        function theNoteKeepsTheHintOfTheEditor(testCase)
            app = testCase.editor();
            app.setEquations(["x' = -x"; "x = 1"]);
            testCase.verifyFalse(app.check());
            said = app.Diagnostics(1).Message;
            testCase.verifySubstring(said, "`x` is first declared here (line 1)");
            testCase.verifySubstring(said, "For an initial value write x(0) = 1.");
            testCase.verifyFalse(contains(said, "note:"));
        end

        function theTableTabNamesNoLineOfTheHiddenText(testCase)
            app = testCase.editor();
            app.selectTab("Table");
            app.setTable(States = table("x", "-x", 1, VariableNames = ["Name" "Rhs" "Init"]), ...
                Params = table("x", 2, VariableNames = ["Name" "Value"]));
            testCase.verifyFalse(app.check());
            said = app.Diagnostics(1).Message;
            testCase.verifySubstring(said, "`x` is first declared here (States row 1)");
            testCase.verifyFalse(contains(said, "(line "), said);
        end

        function theScanGivesTheNote(testCase)
            R = phasecont.scanModel(Text = "x'=-e*x" + newline + "done" + newline);
            row = R.Findings(R.Findings.Rule == "SCAN010", :);
            testCase.verifySubstring(row.Message, "for Euler's number write `exp(1)`");
        end

        % ---- a session with no run ----

        function replayOfASessionWithNoRunSaysSo(testCase)
            file = fullfile(testCase.Temp, "none.pcsession.json");
            save(phasecont.Session(testCase.model(testCase.Plane + "done" + newline), {}), file);
            r = testCase.verifyWarning(@() phasecont.session.replay(file), ...
                "phasecont:session:noRuns");
            testCase.verifyEmpty(r);
        end

        function studioSaysThatASessionHoldsNoRun(testCase)
            file = fullfile(testCase.Temp, "none_studio.pcsession.json");
            m = testCase.model(testCase.Plane + "done" + newline);
            save(phasecont.Session(m, {}), file);
            st = testCase.studio(Model = m);
            w = warning("off", "phasecont:session:noRuns");
            testCase.addTeardown(@() warning(w));
            st.replaySession(file);
            testCase.verifyEqual(st.Status, ...
                "The session holds no run, so nothing was replayed.");
        end

        % ---- the diagram of a delay model ----

        function cyclesOfADelayModelAreDottedInTheDiagram(testCase)
            % Their stability is not computed, so they are not drawn dashed.
            st = testCase.studio(Model = testCase.model( ...
                "par r=1" + newline + "x'=r*x*(1-delay(x,1))" + newline + "done" + newline));
            st.show("Run");
            testCase.type(st, "pc-run-from", '0.5');
            testCase.type(st, "pc-run-to", '2.5');
            testCase.type(st, "pc-run-rootsn", '20');
            testCase.type(st, "pc-run-remin", '-2');
            testCase.type(st, "pc-run-state", '0.8');
            testCase.start(st);
            dashed = findobj(st.Figure, "Tag", "pc-diagram-unstable");
            testCase.assertNumElements(dashed, 1);
            st.Runner.pickSpecial(1, 1);
            st.Runner.setType("LC");
            st.Runner.setMesh(20, 4);
            st.Runner.setSteps(3);
            st.Runner.setMore("Eps = 0.05");
            testCase.start(st);
            testCase.assertNumElements(st.Runner.Branches, 2);
            ln = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            styles = sort(string({ln.LineStyle}));
            % The equilibria stay solid and dashed, the two cycle lines are dotted.
            testCase.verifyEqual(styles, ["-" "--" ":" ":"]);
        end

        % ---- help and status ----

        function theHelpOfContinuationNamesTheStartIterations(testCase)
            text = string(help("phasecont.continuation"));
            testCase.verifySubstring(text, "equilibrium run takes up to 50 unless MaxNewton is given");
        end

        function aGivenMaxNewtonHoldsForTheFirstPointToo(testCase)
            % From 20 Newton's method needs more than 6 steps to x^3 = 1.
            % Without MaxNewton the run gets there; a given 6 does not.
            m = testCase.model("par a=1" + newline + "x'=x^3-a" + newline + "done" + newline);
            br = phasecont.continuation(m, 20, Free = "a", MaxSteps = 2);
            testCase.verifyEqual(br.U(1), 1, AbsTol = 1e-8);
            testCase.verifyError(@() phasecont.continuation(m, 20, Free = "a", ...
                MaxSteps = 2, MaxNewton = 6), "phasecont:engine:numeric");
        end

        function aMissingStartValueIsSaidOnce(testCase)
            st = testCase.studio();
            e = st.Editor;
            e.setEquations(["x' = y"; "y' = -x"; "z' = -z"]);
            e.setInitial("x=1, y=0");
            testCase.assertTrue(e.check());
            e.setEquations(["x' = y"; "y' = -2*x"; "z' = -z"]);
            testCase.assertTrue(e.check());
            said = st.Plane.Status;
            testCase.verifyEqual(count(said, "Enter an initial value for z first."), 1, said);
        end
    end
end
