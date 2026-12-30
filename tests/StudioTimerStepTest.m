classdef StudioTimerStepTest < matlab.unittest.TestCase
    % A step of the timer of a run can come between any two lines of other
    % code. These tests put steps at one line each: a conditional breakpoint
    % calls stepHere there, which makes the steps and answers false, so
    % nothing stops.

    properties (Constant)
        % Two halves of one press of Diagram.
        Source = "par r=0.5" + newline + "x'=r-x" + newline + "y'=-y" + newline ...
            + "init x=0, y=0" + newline + "done" + newline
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

    methods (Test)
        function aStepThatEndsThePressInsideAnotherStepIsNoFailure(testCase)
            [st, r] = testCase.press();
            made = testCase.stepAt(r, "RunPanel", "function tick(obj)", ...
                "obj.InTick = true;", @() r.tick());
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.verifyFalse(r.Busy);
            testCase.verifyFalse(r.inTick());
            testCase.verifyFalse(contains(st.Status, "failed"), st.Status);
            testCase.verifySubstring(st.Status, "Diagram: followed 1 equilibrium");
        end

        function aStepInsideCancelDoesNotEndTheRunUnderIt(testCase)
            [st, r] = testCase.press();
            made = testCase.stepAt(r, "RunPanel", "function cancel(obj)", ...
                "p = obj.Pressing;", @() r.cancel());
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.verifySubstring(st.Status, "Cancelling the run.");
            testCase.assertTrue(r.waitRun(60));
            testCase.verifyFalse(contains(st.Status, "failed"), st.Status);
            testCase.verifyFalse(contains(st.Status, "Cancelling"), st.Status);
        end

        function theNameOfTheRunIsReadBeforeItCanEnd(testCase)
            % The close button asks for it.
            [~, r] = testCase.press();
            made = testCase.stepAt(r, "RunPanel", "function text = runGoing(obj)", ...
                "call = obj.Current.Call;", ...
                @() testCase.verifySubstring(r.runGoing(), "run in r"));
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.assertTrue(r.waitRun(60));
        end

        function theControlsComeBackWhenTheRunEndsUnderTheirRefresh(testCase)
            [st, r] = testCase.press();
            start = findobj(st.Figure, "Tag", "pc-run-start");
            testCase.assertNumElements(start, 1);
            pt = phasecont.equilibrium(st.Plane.Model, [0.5; 0]);
            made = testCase.stepAt(r, "RunPanel", "function refreshControls(obj)", ...
                "on = matlab.lang.OnOffSwitchState(idle);", @() r.setSeed(pt));
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.assertTrue(r.waitRun(60));
            testCase.verifyTrue(logical(start.Enable));
        end

        function theStatusOfTheEndIsNotLostToAKey(testCase)
            [st, r] = testCase.press();
            act = st.Figure.WindowKeyPressFcn;
            made = testCase.stepAt(r, "Studio", "function actKey(app, what)", ...
                "app.setStatus(""A run is going, so the key does nothing. Wait for it "" ...", ...
                @() act(st.Figure, struct("Key", 'f5', "Modifier", {{}})));
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.assertTrue(r.waitRun(60));
            testCase.verifySubstring(st.Status, "Diagram: followed 1 equilibrium");
        end

        function aBranchThatEndsWhileTheFileIsWrittenIsNotCountedAsSaved(testCase)
            [st, r] = testCase.press();
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fullfile(folder, "a.pcsession.json");
            made = testCase.stepAt(r, "PhasePlane", "function saveSession(app, file)", ...
                "s.saveWithApp(file, settings);", @() st.Plane.saveSession(file));
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.assertTrue(r.waitRun(60));
            testCase.verifyNotEmpty(r.Branches);
            testCase.verifyTrue(r.unsaved());
        end

        function aStepInsideCancelDoesNotEndTheEnsembleUnderIt(testCase)
            st = testCase.open();
            e = st.Ensembler;
            e.setGrid(4);
            e.setT(3);
            e.setPrecision("double");
            e.setBackend("cpu");
            % Its timer makes no step, before and after it is stopped.
            held = e.holdTicks();
            e.start();
            stop(timerfindall("Tag", "pc-ensemble-timer"));
            clear held
            testCase.assertTrue(e.Busy);
            made = testCase.stepAt(e, "EnsemblePanel", "function cancel(obj)", ...
                "obj.setStatus(""Cancelling the ensemble."");", @() e.cancel());
            testCase.verifyGreaterThan(made, 0, "no step was made at the line");
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyFalse(contains(st.Status, "Cancelling"), st.Status);
        end

        function aFailureWhileAFailureIsHandledLeavesTheEnsembleTabReacting(testCase)
            st = testCase.open();
            e = st.Ensembler;
            e.setGrid(4);
            e.setT(3);
            e.setPrecision("double");
            e.setBackend("cpu");
            held = e.holdTicks();
            e.start();
            stop(timerfindall("Tag", "pc-ensemble-timer"));
            clear held
            testCase.assertTrue(e.Busy);
            % The step writes the line under More, and so does what it does
            % after a failure: both throw.
            line = findobj(st.Figure, "Tag", "pc-ens-progress");
            testCase.assertNumElements(line, 1);
            delete(line);
            e.tick();
            testCase.verifyFalse(e.inTick(), "the next step of the timer would do nothing");
            testCase.verifyFalse(e.Busy);
            testCase.verifyEmpty(e.engineIds());
            testCase.verifyEmpty(timerfindall("Tag", "pc-ensemble-timer"));
            testCase.verifySubstring(st.Status, "The ensemble failed");
        end

        function aStepWithoutARunLeavesThePanelFree(testCase)
            [st, r] = testCase.press();
            testCase.assertTrue(r.waitRun(60));
            said = st.Status;
            r.tick();
            r.cancel();
            testCase.verifyFalse(r.inTick());
            testCase.verifyEqual(st.Status, said);
            % The next press runs as the first did.
            b = findobj(st.Figure, "Tag", "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(r.waitRun(60));
            testCase.verifyFalse(contains(st.Status, "failed"), st.Status);
        end
    end

    methods
        function st = open(testCase)
            m = phasecont.Model.fromSource(testCase.Source);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function [st, r] = press(testCase)
            % A window in which a press of Diagram goes. Its own timer makes
            % no step.
            st = testCase.open();
            r = st.Runner;
            r.FirstTick = 1000;
            b = findobj(st.Figure, "Tag", "pc-slider-diagram-1");
            testCase.assertNumElements(b, 1);
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(r.Busy);
        end

        function made = stepAt(testCase, r, name, method, line, action)
            % Run ACTION with steps of the panel R made at the first LINE
            % after METHOD in the file of the class NAME. MADE is how many
            % were made.
            file = string(which("phasecont.app." + name));
            text = strtrim(readlines(file));
            from = find(startsWith(text, method), 1);
            testCase.assertNotEmpty(from);
            at = from - 1 + find(text(from:end) == line, 1);
            testCase.assertNotEmpty(at);
            before = dbstatus("-completenames");
            testCase.addTeardown(@() putBack(before));
            StudioTimerStepTest.stepHere(r);
            dbstop("in", file, "at", string(at), "if", "StudioTimerStepTest.stepHere()");
            action();
            made = StudioTimerStepTest.stepHere([]);
        end
    end

    methods (Static)
        function out = stepHere(r)
            % stepHere(R) gets R ready, stepHere() makes its steps once and is
            % always false, stepHere([]) is how many steps were made.
            persistent panel made
            out = false;
            if nargin == 1
                out = made;
                panel = r;
                made = 0;
            elseif ~isempty(panel)
                p = panel;
                panel = [];
                t0 = tic;
                % The steps end when the run does, or at once when they are
                % kept out. The Ensemble tab does not tell that, so there
                % they end after 2 s.
                if ismethod(p, "inTick")
                    kept = @() p.inTick();
                else
                    kept = @() toc(t0) > 2;
                end
                while p.Busy && toc(t0) < 60
                    p.tick();
                    made = made + 1;
                    if kept()
                        break
                    end
                    pause(0.01);
                end
            end
        end
    end
end

function putBack(before)
dbclear("all");
if ~isempty(before)
    dbstop(before);
end
end
