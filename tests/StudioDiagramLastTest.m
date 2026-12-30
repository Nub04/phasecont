classdef StudioDiagramLastTest < matlab.unittest.TestCase
    % A press of the button Diagram that keeps the controls taken between its
    % runs, a Start from a branch point that fails, the loop of a branch from
    % a branch point, a way back from the far end and a step of the timer
    % that lands in a draw. The windows are hidden.

    properties (Constant)
        % The branch point at r = 0 and the side branches x = +-sqrt(r).
        Pitchfork = "par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
        % Two folds in r, and a curve of them in (r, h).
        Cusp = "par r=1, h=0.1" + newline + "x'=h+r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
        % The point at r = 0 is too flat to be located.
        Flat = "par r=-1" + newline + "x'=x*(r-x)^3" + newline + "init x=0.3" ...
            + newline + "done" + newline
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
        function st = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function range(testCase, st, lo, hi)
            names = ["pc-slider-from-1" "pc-slider-to-1"];
            values = [lo hi];
            order = [2 1];
            if values(2) < testCase.one(st, names(1)).Value
                order = [1 2];
            end
            for k = order
                f = testCase.one(st, names(k));
                f.Value = values(k);
                f.ValueChangedFcn(f, struct());
            end
        end

        function push(testCase, st)
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
        end

        function press(testCase, st)
            testCase.push(st);
            testCase.assertTrue(st.Runner.waitRun(120));
        end

        function st = pitchfork(testCase)
            st = testCase.open(StudioDiagramLastTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
        end

        function [h, on] = enabled(~, st)
            % The controls of the window that are on.
            h = findall(st.Figure, "-property", "Enable");
            on = arrayfun(@(x) string(x.Enable) == "on", h);
            h = h(on);
        end

        function givenBack(testCase, st, h)
            % Every control of H, on before a press, is on again.
            testCase.verifyFalse(st.Busy);
            h = h(isvalid(h));
            off = h(arrayfun(@(x) string(x.Enable) ~= "on", h));
            testCase.verifyEmpty(off, strjoin(string(arrayfun(@(x) string(x.Tag) ...
                + " " + class(x), off, UniformOutput = false)), ", "));
        end

        function n = claims(testCase, st)
            % How often the press that follows disables the controls.
            profile("off");
            profile("clear");
            profile("on");
            stop = onCleanup(@() profile("off"));
            testCase.press(st);
            profile("off");
            p = profile("info");
            names = string({p.FunctionTable.FunctionName});
            n = sum([p.FunctionTable(endsWith(names, "disableForBusy")).NumCalls]);
        end

        function failNext(testCase, name)
            % The next call of the function NAME raises an error, and only
            % that one.
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "MATLAB:dispatcher:nameConflict"));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fopen(fullfile(folder, name + ".m"), "w");
            fprintf(file, "function varargout = %s(varargin)\n", name);
            fprintf(file, "rmpath(fileparts(mfilename(""fullpath"")));\n");
            fprintf(file, "error(""test:notStarted"", ""The test stopped this start."");\n");
            fprintf(file, "end\n");
            fclose(file);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder));
        end

        function longRuns(~, r)
            % A run that is still going when the test acts on it. Its timer
            % makes no step: on a fast computer that would end the run first.
            r.FirstTick = 1000;
            r.setSteps(100000);
            r.setMore("Hmax = 1e-5, H0 = 1e-5");
        end

        function slowPress(~, st)
            % Runs long enough that a press still goes when the test acts,
            % and only the steps that the test makes itself.
            st.Runner.FirstTick = 1000;
            st.Runner.setSteps(20000);
            st.Runner.setMore("Hmax = 2e-4, H0 = 2e-4");
        end

        function [st, r, curve] = cancelledRunBesideACurve(testCase)
            % A diagram with a curve of folds, and a run of equilibria that
            % was cancelled and has stopped in the engine, but whose last
            % step of the timer has not come.
            st = testCase.open(StudioDiagramLastTest.Cusp);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            testCase.press(st);
            r = st.Runner;
            [b, k] = testCase.special(r, "LP");
            r.pickSpecial(b, k);
            r.setType("LP");
            r.setFree("r");
            r.setFree2("h");
            r.setSteps(30);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            curve = r.views();
            curve = curve(end);
            r.setView("branches");
            st.Plane.selectPoint(1);
            r.setType("EP");
            r.setFree("r");
            testCase.longRuns(r);
            r.start();
            testCase.stopClock();
            testCase.assertTrue(r.Busy);
            r.cancel();
            pause(2);
        end

        function verifyStepHeld(testCase, st, r)
            testCase.verifyEqual(getappdata(0, "pcStepped"), true, "no step was made");
            testCase.verifyTrue(r.Busy, "the run ended inside the draw");
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-diagram-now"));
        end

        function ticks(testCase, r, n)
            % Steps of the timer until the diagram has more than N branches.
            % The test drives them: a timer of its own would end runs
            % between two lines of the test.
            t0 = tic;
            testCase.stopClock();
            while r.Busy && numel(r.Branches) <= n && toc(t0) < 60
                r.tick();
                testCase.stopClock();
                pause(0.01);
            end
        end

        function stopClock(~)
            clock = timerfindall("Tag", "pc-run-timer");
            if ~isempty(clock)
                stop(clock);
            end
        end
    end

    methods (Test)

        % ---- the controls during a press ----

        function aPressOfManyRunsDisablesTheControlsOnce(testCase)
            st = testCase.pitchfork();
            [h, ~] = testCase.enabled(st);
            testCase.verifyEqual(testCase.claims(st), 1);
            testCase.assertGreaterThan(numel(st.Runner.Branches), 2);
            testCase.givenBack(st, h);
        end

        function aPressBesideRunsAndHeldCurvesGivesTheControlsBack(testCase)
            st = testCase.pitchfork();
            st.Plane.clickAt(0.5, 0.2);
            st.Plane.holdCurves(true);
            st.Plane.setParameter("r", 1.5);
            [h, ~] = testCase.enabled(st);
            testCase.press(st);
            testCase.givenBack(st, h);
        end

        function aPressWhoseNextRunDoesNotStartGivesTheControlsBack(testCase)
            % The second half of the first branch, and then a later run.
            for n = [-1 0]
                st = testCase.pitchfork();
                [h, ~] = testCase.enabled(st);
                testCase.slowPress(st);
                testCase.push(st);
                r = st.Runner;
                testCase.ticks(r, n);
                testCase.assertTrue(r.Busy, st.Status);
                testCase.failNext("lastwarn");
                testCase.assertTrue(r.waitRun(120));
                line = findall(st.Figure, "Tag", "pc-status");
                testCase.verifySubstring(string(line.Tooltip), "The test stopped this start");
                testCase.givenBack(st, h);
                testCase.press(st);
                testCase.givenBack(st, h);
            end
        end

        function aCancelledPressGivesTheControlsBack(testCase)
            for n = [0 2]
                st = testCase.pitchfork();
                [h, ~] = testCase.enabled(st);
                testCase.slowPress(st);
                testCase.push(st);
                r = st.Runner;
                testCase.ticks(r, n);
                r.cancel();
                testCase.assertTrue(r.waitRun(90));
                testCase.givenBack(st, h);
            end
        end

        function aSecondPressDuringTheFirstChangesNothing(testCase)
            st = testCase.pitchfork();
            [h, ~] = testCase.enabled(st);
            testCase.slowPress(st);
            testCase.push(st);
            r = st.Runner;
            testCase.ticks(r, 1);
            testCase.assertTrue(r.Busy, st.Status);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-diagram-1").Enable), "off");
            testCase.push(st);
            testCase.assertTrue(r.waitRun(120));
            testCase.givenBack(st, h);
            testCase.verifyNumElements(r.Branches, 4);
        end

        % ---- a Start from a branch point that fails ----

        function aFailedSwitchOfAClickIsOneShortSentence(testCase)
            st = testCase.open(StudioDiagramLastTest.Flat);
            testCase.press(st);
            r = st.Runner;
            [b, k] = testCase.special(r, "BP");
            r.pickSpecial(b, k);
            start = testCase.one(st, "pc-run-start");
            start.ButtonPushedFcn(start, struct());
            testCase.assertTrue(r.waitRun(90));
            testCase.verifySubstring(st.Status, "The run failed: the point was not located " ...
                + "well enough (hold the pointer on this line for more).");
            testCase.verifyFalse(contains(st.Status, "switching needs"), st.Status);
            line = findall(st.Figure, "Tag", "pc-status");
            testCase.verifySubstring(string(line.Tooltip), ...
                "bad problem: the BP is not refined; switching needs the refined point");
            testCase.verifySubstring(string(line.Tooltip), st.Status);
        end

        function aStartThatEndsBeforeItsBranchPointSaysWhatToCheck(testCase)
            % A run that is too short for its branch point, after a click on
            % the point.
            st = testCase.pitchfork();
            testCase.press(st);
            r = st.Runner;
            [b, k] = testCase.special(r, "BP");
            r.pickSpecial(b, k);
            r.setSteps(3);
            start = testCase.one(st, "pc-run-start");
            start.ButtonPushedFcn(start, struct());
            testCase.assertTrue(r.waitRun(90));
            testCase.verifySubstring(st.Status, "The run failed: no branch point was " ...
                + "reached: check From, To, Dir and Steps (hold the pointer on this " ...
                + "line for more).");
            line = findall(st.Figure, "Tag", "pc-status");
            testCase.verifySubstring(string(line.Tooltip), "no special point BP1 to switch at");
        end

        function aFailedSwitchOfAPressKeepsItsWords(testCase)
            % The advice to check From, To, Dir and Steps is for Start: a
            % press reads no Dir box. The switch of the press is made to end
            % before its branch point.
            st = testCase.pitchfork();
            testCase.failSwitch("no special point BP1 to switch at: the first " ...
                + "branch ended without it; give wider bounds or more steps");
            testCase.push(st);
            testCase.assertTrue(st.Runner.waitRun(120));
            testCase.verifySubstring(st.Status, "the run stopped with an error " ...
                + "(hold the pointer on this line for more)");
            testCase.verifyFalse(contains(st.Status, "check From"), st.Status);
        end

        function aPressWhoseLastRunDoesNotStartTellsTheLatexTab(testCase)
            % The press replaces the branches of the one before, also when
            % its last run, the switch, cannot start.
            st = testCase.pitchfork();
            st.show("LaTeX");
            testCase.press(st);
            testCase.failSwitch("the test stopped this switch");
            testCase.press(st);
            testCase.assertSubstring(st.Status, "Replaced the");
            testCase.assertSubstring(st.Status, "A run failed");
            menus = findall(st.Panels.LaTeX, "Type", "uidropdown");
            items = arrayfun(@(h) string(h.Items), menus, UniformOutput = false);
            menu = find(cellfun(@(x) any(startsWith(x, "1: EP in r")), items));
            testCase.assertNumElements(menu, 1);
            listed = nnz(~cellfun(@isempty, regexp(items{menu}, "^\d+: ", "once")));
            testCase.verifyEqual(listed, numel(st.Runner.Branches));
        end

        % ---- a failure between two runs of a press ----

        function aFailureBetweenTwoRunsOfALongPressGivesTheControlsBack(testCase)
            % The draw between two runs fails: the press goes on, and its end
            % gives the controls back.
            st = testCase.pitchfork();
            [h, ~] = testCase.enabled(st);
            % The pitchfork runs end inside the press, so these are long.
            testCase.longRuns(st.Runner);
            testCase.push(st);
            testCase.assertTrue(st.Runner.Busy);
            testCase.failNext("xline");
            testCase.assertTrue(st.Runner.waitRun(120));
            testCase.verifySubstring(st.Status, "The test stopped this start.");
            testCase.givenBack(st, h);
        end

        function aFailureBetweenTheHalvesOfAPressGivesTheControlsBack(testCase)
            % One equilibrium: the press ends at the failure.
            st = testCase.open("par r=1" + newline + "x'=r-x" + newline ...
                + "init x=0.5" + newline + "done" + newline);
            [h, ~] = testCase.enabled(st);
            % A press on this model ends inside the button, so the runs are long.
            testCase.longRuns(st.Runner);
            testCase.push(st);
            testCase.assertTrue(st.Runner.Busy);
            testCase.failNext("xline");
            testCase.assertTrue(st.Runner.waitRun(120));
            testCase.verifySubstring(st.Status, "The test stopped this start.");
            testCase.givenBack(st, h);
        end

        % ---- the loop of a branch from a branch point ----

        function aLoopBackThroughItsBranchPointIsNotSaidToMissASide(testCase)
            % The circle r^2 + x^2 = 1 crosses the line x = r/2. The branch
            % from a crossing goes once round and then leaves along the line.
            st = testCase.open("par r=-1.5" + newline + "x'=(x-r/2)*(x^2+r^2-1)" ...
                + newline + "init x=-0.75" + newline + "done" + newline);
            testCase.range(st, -2, 2);
            testCase.press(st);
            testCase.verifySubstring(st.Status, "branch point");
            testCase.verifyFalse(contains(st.Status, "may be missing"), st.Status);
            % The whole circle is drawn.
            angle = zeros(0, 1);
            for k = 1:numel(st.Runner.Branches)
                br = st.Runner.Branches{k};
                on = abs(br.U(:, 1).^2 + br.Alpha(:, 1).^2 - 1) < 1e-6;
                angle = [angle; atan2(br.U(on, 1), br.Alpha(on, 1))]; %#ok<AGROW>
            end
            angle = sort(angle);
            testCase.verifyLessThan(max(diff([angle; angle(1) + 2 * pi])), 0.2);
        end

        % ---- a way back from the far end ----

        function aWayBackFromTheFarEndDrawsTheSwitchedHalfOnce(testCase)
            % The pitchfork with states around 1e6: the run back from the far
            % end of the upper half follows that half again, through the
            % branch point to the lower one.
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3*1e-12" + newline ...
                + "init x=3e5" + newline + "@ xlo=-2e6,xhi=2e6" + newline + "done" + newline);
            testCase.range(st, -2, 1);
            testCase.press(st);
            for side = [1 -1]
                testCase.verifyEqual(testCase.drawnAt(st, 0.5, side * sqrt(0.5) * 1e6), 1, ...
                    "lines through x = " + side * sqrt(0.5) + "e6 at r = 0.5");
            end
            % The lower half is drawn from the branch point on, with no gap.
            lines = findobj(st.Figure, "Tag", "pc-diagram-stable");
            lower = lines(arrayfun(@(h) min(h.YData) < -5e5, lines));
            testCase.assertNumElements(lower, 1);
            testCase.verifyLessThan(min(hypot(lower.XData, lower.YData / 1e6)), 1e-6);
        end

        % ---- a click right after the diagram is drawn again ----

        function aLabelThatIsNotLaidOutDoesNotTakeAClick(testCase)
            % The extent of a label that the renderer has not placed yet can
            % cover the whole plot. A label in a font of 400 points has such
            % an extent here.
            st = testCase.open(StudioDiagramLastTest.Pitchfork);
            testCase.press(st);
            r = st.Runner;
            br = r.Branches{1};
            k = size(br.Alpha, 1);
            % The window can draw the diagram again in a drawnow just after a
            % press, so the handles are taken after one.
            drawnow;
            line = findobj(st.Figure, "Tag", "pc-diagram-stable");
            ax = line(1).Parent;
            % The axes of a slow machine are laid out late, and a label
            % measured before that has a box for axes of another size.
            fixtures.waitForPlaced(ax);
            drawnow;
            labels = findobj(ax, "Tag", "pc-diagram-label");
            branchPoint = labels(contains(string(get(labels, "String")), "BP"));
            testCase.assertNumElements(branchPoint, 1);
            st.Figure.SelectionType = "normal";
            % A click on a label is a click on its point. The label has to be
            % laid out: until then it reads an extent of [0 0 1 1], which one
            % drawnow may leave.
            waited = tic;
            while isequal(branchPoint.Extent, [0 0 1 1]) && toc(waited) < 20
                pause(0.05);
                drawnow;
            end
            e = branchPoint.Extent;
            testCase.assertNotEqual(e, [0 0 1 1], "the label is not laid out");
            onLabel = branchPoint.UserData(1);
            ax.ButtonDownFcn(ax, struct("IntersectionPoint", [e(1:2) + e(3:4) / 2, 0]));
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            testCase.verifyEqual(st.Plane.Params(1), onLabel, st.Status);
            for h = findobj(ax, "Tag", "pc-diagram-label").'
                h.FontSize = 400;
            end
            at = struct("IntersectionPoint", [br.Alpha(k), br.U(k, 1), 0]);
            ax.ButtonDownFcn(ax, at);
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            testCase.verifyEqual(st.Plane.Params(1), br.Alpha(k), st.Status);
        end

        function aLabelBoxOfTheUnitSquareDoesNotTakeAClick(testCase)
            % Until a label is drawn its extent can read [0 0 1 1] in the
            % units of the axes, as after a redraw of a window that has not
            % been rendered yet. On wide ranges that box is small enough in
            % pixels to pass for a label. MATLAB does not always leave a
            % label in that state, so a few windows are tried.
            seen = false;
            for attempt = 1:6
                st = testCase.open("par r=1" + newline + "x'=r*x-0.01*x^3" ...
                    + newline + "y'=-y" + newline + "init x=5, y=0" + newline ...
                    + "done" + newline);
                testCase.range(st, -50, 100);
                testCase.press(st);
                st.Runner.refreshTheme();
                line = findobj(st.Figure, "Tag", "pc-diagram-stable");
                ax = line(1).Parent;
                labels = findobj(ax, "Tag", "pc-diagram-label");
                seen = any(arrayfun(@(t) isequal(t.Extent, [0 0 1 1]), labels));
                if seen
                    break
                end
                delete(st);
            end
            testCase.assumeTrue(seen, "the labels were laid out at once");
            st.Figure.SelectionType = "normal";
            % The start of the line x = 0, inside that box.
            ax.ButtonDownFcn(ax, struct("IntersectionPoint", [1 0 0]));
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            testCase.verifyEqual(st.Plane.Params(1), 1, st.Status);
        end

        % ---- a step of the timer that lands in a draw ----

        function aTimerStepDuringADrawWaitsForIt(testCase)
            [st, r, curve] = testCase.cancelledRunBesideACurve();
            % The step that would end the run comes while the mark of the
            % parameter plane is put under the curves.
            testCase.stepInUistack(r);
            r.setView(curve);
            testCase.verifyStepHeld(st, r);
        end

        function aTimerStepWhileTheMarkAloneIsMovedWaitsForIt(testCase)
            % A zoom or a drag of the diagram moves the mark by itself.
            [st, r, curve] = testCase.cancelledRunBesideACurve();
            r.setView(curve);
            testCase.stepInUistack(r);
            r.markNow();
            testCase.verifyStepHeld(st, r);
        end
    end

    methods
        function n = drawnAt(~, st, x, y)
            % How many lines of the diagram go through (X, Y): within a fifth
            % of Y at the parameter value X, as a few long chords are.
            lines = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            n = 0;
            for h = lines.'
                a = h.XData(:);
                v = h.YData(:);
                i = find((a(1:end-1) - x) .* (a(2:end) - x) <= 0 & a(2:end) ~= a(1:end-1));
                w = v(i) + (x - a(i)) ./ (a(i+1) - a(i)) .* (v(i+1) - v(i));
                n = n + any(abs(w - y) <= 0.2 * abs(y));
            end
        end

        function failSwitch(testCase, why)
            % The next start of a run that launch makes itself, a switch of a
            % press, raises an engine error that says WHY.
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "MATLAB:dispatcher:nameConflict"));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fopen(fullfile(folder, "lastwarn.m"), "w");
            fprintf(file, "function varargout = lastwarn(varargin)\n");
            fprintf(file, "s = dbstack;\n");
            fprintf(file, "if numel(s) > 2 && endsWith(s(3).name, ""launch"")\n");
            fprintf(file, "rmpath(fileparts(mfilename(""fullpath"")));\n");
            fprintf(file, "error(""phasecont:engine:badProblem"", ""%s"");\n", why);
            fprintf(file, "end\n");
            fprintf(file, "[varargout{1:nargout}] = builtin(""lastwarn"", varargin{:});\n");
            fprintf(file, "end\n");
            fclose(file);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder));
        end

        function stepInUistack(testCase, r)
            % The next call of uistack makes one step of the timer first.
            setappdata(0, "pcStepped", false);
            setappdata(0, "pcRunner", r);
            setappdata(0, "pcUistack", @uistack);
            testCase.addTeardown(@() rmappdata(0, "pcStepped"));
            testCase.addTeardown(@() rmappdata(0, "pcRunner"));
            testCase.addTeardown(@() rmappdata(0, "pcUistack"));
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "MATLAB:dispatcher:nameConflict"));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fopen(fullfile(folder, "uistack.m"), "w");
            fprintf(file, "function uistack(varargin)\n");
            fprintf(file, "rmpath(fileparts(mfilename(""fullpath"")));\n");
            fprintf(file, "setappdata(0, ""pcStepped"", true);\n");
            fprintf(file, "r = getappdata(0, ""pcRunner"");\n");
            fprintf(file, "r.tick();\n");
            fprintf(file, "real = getappdata(0, ""pcUistack"");\n");
            fprintf(file, "real(varargin{:});\n");
            fprintf(file, "end\n");
            fclose(file);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder));
        end

        function [b, j] = special(testCase, r, label)
            for b = 1:numel(r.Branches)
                j = find(string({r.Branches{b}.Specials.Label}) == label, 1);
                if ~isempty(j)
                    return
                end
            end
            testCase.assertFail("no " + label + " point");
        end
    end
end
