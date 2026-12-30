classdef StudioDiagramSpeedTest < matlab.unittest.TestCase
    % One press of the button Diagram with many runs: what is drawn while
    % it goes and at its end, closed loops, a failure in the timer step and
    % the cap on branch points. The windows are hidden.

    properties (Constant)
        Brusselator = "par a=1, b=1.5" + newline + "x'=a-(b+1)*x+x^2*y" + newline ...
            + "y'=b*x-x^2*y" + newline + "init x=1, y=1.5" + newline + "done" + newline
        % The branch point at r = 0 and the side branches x = +-sqrt(r).
        Pitchfork = "par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
        % Two folds in r, and a curve of them in (r, h).
        Cusp = "par r=1, h=0.1" + newline + "x'=h+r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
        % The equilibria lie on the circle r^2 + x^2 = 1, a closed loop.
        Circle = "par r=0" + newline + "x'=1-r^2-x^2" + newline + "y'=-y" + newline ...
            + "init x=1, y=0" + newline + "done" + newline
        % The line x = 0 and the circle, which cross at r = -1 and r = 1.
        CircleAndLine = "par r=0" + newline + "x'=x*(1-r^2-x^2)" + newline + "y'=-y" + newline ...
            + "init x=1, y=0" + newline + "done" + newline
        % The line x = 0 has a branch point at each whole r; between them
        % the side branches close into ovals.
        Ovals = "par r=1.5" + newline + "x'=x*sin(pi*r)-x^3" + newline + "y'=-y" + newline ...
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
            % The end that grows is typed first, so the box stays in order.
            if values(2) < testCase.one(st, names(1)).Value
                order = [1 2];
            else
                order = [2 1];
            end
            for k = order
                f = testCase.one(st, names(k));
                f.Value = values(k);
                f.ValueChangedFcn(f, struct());
            end
        end

        function press(testCase, st)
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(120));
        end

        function ax = diagramAxes(testCase, st)
            ax = findobj(st.Panels.Diagram, "Type", "axes");
            testCase.assertNumElements(ax, 1);
        end

        function c = picture(~, ax)
            % Every child of the axes and its look, in stacking order.
            drawnow;
            names = ["Tag" "XData" "YData" "Value" "Color" "LineStyle" "LineWidth" "Marker" ...
                "MarkerSize" "MarkerEdgeColor" "MarkerFaceColor" "String" "Position" ...
                "HorizontalAlignment" "VerticalAlignment" "UserData"];
            kids = ax.Children;
            c = cell(numel(kids), 1);
            for k = 1:numel(kids)
                c{k} = struct();
                for n = names
                    if isprop(kids(k), n)
                        c{k}.(n) = kids(k).(n);
                    end
                end
            end
        end

        function c = curves(~, ax)
            % The two ends of each line of the branches. (A long line keeps
            % only some of its points, by the limits it is drawn at.)
            h = findobj(ax, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            c = arrayfun(@(l) [l.XData([1 end]) l.YData([1 end])], h, "UniformOutput", false);
        end

        function stopClock(~)
            % The step of a run that starts later has a timer of its own.
            clock = timerfindall("Tag", "pc-run-timer");
            if ~isempty(clock)
                stop(clock);
            end
        end

        function longRuns(~, st)
            % Runs that are still going when the test acts on them. Their timer
            % makes no step: on a fast computer that would end them first.
            st.Runner.FirstTick = 1000;
            st.Runner.setSteps(100000);
            st.Runner.setMore("Hmax = 1e-5, H0 = 1e-5");
        end

        function firstRunEnds(testCase, r, n)
            % Steps of the timer until the press of Diagram, which had N
            % branches before it, has its first branch and still goes.
            t0 = tic;
            while r.Busy && numel(r.Branches) <= n && toc(t0) < 60
                r.tick();
                pause(0.01);
            end
            testCase.assertTrue(r.Busy && numel(r.Branches) > n, ...
                sprintf("busy %d, %d branches after %d", r.Busy, numel(r.Branches), n));
        end

        function [b, k] = special(testCase, r, label)
            % The first special point LABEL of the branches.
            for b = 1:numel(r.Branches)
                k = find(string({r.Branches{b}.Specials.Label}) == label, 1);
                if ~isempty(k)
                    return
                end
            end
            testCase.assertFail("no " + label + " point");
        end
    end

    methods (Test)

        function thePictureAtTheEndOfAPressIsThatOfOneRedraw(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            testCase.press(st);
            ax = testCase.diagramAxes(st);
            % A second press replaces the branches of the first. (After the first
            % press the key line appears under the diagram once the labels are
            % placed, so a redraw may then place one otherwise.)
            testCase.press(st);
            drawn = testCase.picture(ax);
            st.Runner.refreshTheme();
            testCase.verifyEqual(drawn, testCase.picture(ax));
        end

        function eachFinishedBranchIsSeenWhileThePressGoes(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Ovals);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, 0.5, 3.5);
            r = st.Runner;
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            ax = testCase.diagramAxes(st);
            seen = zeros(0, 2);
            % The test drives the steps. The timer of a run would take one
            % between two lines below and draw the labels anew while they are
            % read.
            testCase.stopClock();
            while r.Busy
                r.tick();
                testCase.stopClock();
                lines = findobj(ax, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
                rings = findobj(ax, "Tag", "pc-diagram-special");
                if r.Busy && ~isempty(r.Branches)
                    seen(end+1, :) = [numel(r.Branches), numel(unique(string(arrayfun( ...
                        @(h) mat2str(h.Color), lines, "UniformOutput", false))))]; %#ok<AGROW>
                    testCase.assertNotEmpty(rings);
                    % A place has one label while the press goes, too.
                    labels = findobj(ax, "Tag", "pc-diagram-label");
                    at = cell2mat(arrayfun(@(h) h.UserData(1:2), labels, ...
                        "UniformOutput", false));
                    testCase.assertLessThanOrEqual(numel(labels), ...
                        size(unique(round(at, 6), "rows"), 1), ...
                        strjoin(string(get(labels, "String")), " | "));
                end
            end
            % The colors drawn grow with the branches that have ended.
            testCase.assertGreaterThan(max(seen(:, 1)), 2);
            testCase.verifyGreaterThan(seen(end, 2), seen(1, 2));
            drawn = testCase.picture(ax);
            r.refreshTheme();
            testCase.verifyEqual(drawn, testCase.picture(ax));
        end

        function atMostTwentyBranchPointsAreFollowedInOnePress(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Ovals);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, 0.5, 22.5);
            st.Runner.setSteps(300);
            testCase.press(st);
            testCase.assertEqual(phasecont.app.RunPanel.DiagramBranchPoints, 20);
            testCase.verifySubstring(st.Status, "and 20 branch points");
            testCase.verifySubstring(st.Status, "At most 20 branch points are followed " ...
                + "in one press, and 2 more were left out");
        end

        function theCountsOfABasinsRunAreAtTheFrontOfTheStatusLine(testCase)
            st = testCase.open("x'=x-x^3" + newline + "y'=-y" + newline + "init x=0.5, y=0.5" ...
                + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline);
            e = st.Ensembler;
            e.setShow("Basins");
            e.setGrid(5);
            e.setT(10);
            e.start();
            testCase.assertTrue(e.waitRun(120));
            testCase.verifyTrue(startsWith(st.Status, "Basins: 20 of 25 starts"), st.Status);
            testCase.verifySubstring(st.Status, "Ensemble: 25 members");
            % The status line shows the start of the text, and its tooltip
            % all of it.
            label = testCase.one(st, "pc-status");
            testCase.verifyEqual(string(label.Tooltip), st.Status);
        end

        function aClosedLoopIsSaidToBeCompleteAndItsPointsAreDrawnOnce(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Circle);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -2, 2);
            testCase.press(st);
            r = st.Runner;
            testCase.assertNumElements(r.Branches, 2);
            for k = 1:2
                br = r.Branches{k};
                testCase.assertEqual(br.Stop, "MaxSteps");
                % Round and round: each fold is found once a lap.
                testCase.assertGreaterThan(numel(br.Specials), 4);
            end
            testCase.verifySubstring(st.Status, "2 branches are closed loops");
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
            ax = testCase.diagramAxes(st);
            % The two folds and the two neutral saddles (at x = -0.5) of the
            % circle, once for each of the two branches.
            rings = findobj(ax, "Tag", "pc-diagram-special");
            testCase.verifyNumElements(rings, 8);
            labels = findobj(ax, "Tag", "pc-diagram-label");
            testCase.verifyEqual(sort(string(get(labels, "String"))), ["LP"; "LP"; "NSA"; "NSA"]);
            % The branches themselves keep every point.
            h = r.Branches{1}.points("LP");
            testCase.verifyGreaterThan(numel(h), 2);
        end

        function aSingleRunAroundAClosedLoopSaysThatItIsComplete(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Circle);
            st.Plane.setWindow([-2 2 -1 1]);
            st.Plane.selectPoint(find(arrayfun(@(p) p.U(1) > 0, st.Plane.AutoEquilibria), 1));
            r = st.Runner;
            r.setFree("r");
            r.setSteps(300);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertEqual(r.Branches{1}.Stop, "MaxSteps");
            testCase.verifySubstring(st.Status, "a closed loop");
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
            % Half the way round is not a loop yet.
            r.setSteps(20);
            st.Plane.selectPoint(find(arrayfun(@(p) p.U(1) > 0, st.Plane.AutoEquilibria), 1));
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyFalse(contains(st.Status, "closed loop"), st.Status);
            testCase.verifySubstring(st.Status, "raise Steps");
        end

        function aLoopWithoutSpecialPointsIsKnownByItsStart(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Circle);
            st.Plane.setWindow([-2 2 -1 1]);
            st.Plane.selectPoint(find(arrayfun(@(p) p.U(1) > 0, st.Plane.AutoEquilibria), 1));
            r = st.Runner;
            r.setFree("r");
            r.setSteps(300);
            r.setMore("Detect = []");
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertEmpty(r.Branches{1}.Specials);
            testCase.verifySubstring(st.Status, "a closed loop");
        end

        function aLoopThatStartsAtABranchPointIsKnown(testCase)
            st = testCase.open(StudioDiagramSpeedTest.CircleAndLine);
            st.Plane.setWindow([-2 2 -1.5 1.5]);
            testCase.range(st, -2, 2);
            testCase.press(st);
            testCase.verifySubstring(st.Status, "closed loop");
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
        end

        function aViewChosenWhileAPressGoesDoesNotStayUnderItsBranches(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Cusp);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            testCase.press(st);
            r = st.Runner;
            % A curve of folds, so that the view box has a parameter plane.
            [b, k] = testCase.special(r, "LP");
            r.pickSpecial(b, k);
            r.setType("LP");
            r.setFree("r");
            r.setFree2("h");
            r.setSteps(100);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.setView("branches");
            testCase.longRuns(st);
            button = testCase.one(st, "pc-slider-diagram-1");
            button.ButtonPushedFcn(button, struct());
            n = numel(r.Branches);
            testCase.assertTrue(r.Busy, "the press ended before the test acted: " + st.Status);
            % The user looks at the plane while the first run goes.
            views = r.views();
            r.setView(views(end));
            testCase.firstRunEnds(r, n);
            ax = testCase.diagramAxes(st);
            testCase.verifyEmpty(findobj(ax, "Tag", "pc-diagram-curve"), ...
                "the curve of the parameter plane lies under the branches");
            testCase.assertTrue(r.waitRun(200));
        end

        function aYAxisChosenWhileAPressGoesDoesNotStayAfterTheNextRun(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Brusselator);
            testCase.range(st, 0.5, 3);
            testCase.press(st);
            r = st.Runner;
            [b, k] = testCase.special(r, "H");
            r.pickSpecial(b, k);
            r.setType("LC");
            r.setSteps(10);
            r.start();
            testCase.assertTrue(r.waitRun(120));
            st.Plane.selectPoint(1);
            testCase.longRuns(st);
            button = testCase.one(st, "pc-slider-diagram-1");
            button.ButtonPushedFcn(button, struct());
            n = numel(r.Branches);
            testCase.assertTrue(r.Busy, "the press ended before the test acted: " + st.Status);
            % The periods are shown while the first run goes. The next run
            % takes the y axis back to the variable.
            r.setYAxis("period");
            testCase.firstRunEnds(r, n);
            ax = testCase.diagramAxes(st);
            drawn = testCase.curves(ax);
            r.refreshTheme();
            testCase.verifyEqual(drawn, testCase.curves(ax), "the periods are still drawn");
            testCase.assertTrue(r.waitRun(200));
        end

        function aFailureWhileAFailureIsHandledLeavesTheRunTabReacting(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Brusselator);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("b");
            r.setBounds([0.5 3]);
            testCase.longRuns(st);
            r.start();
            testCase.assertTrue(r.Busy);
            % The step of the timer writes the count of points there, and so
            % does what it does after a failure: both throw.
            delete(testCase.one(st, "pc-run-progress"));
            r.tick();
            testCase.verifyFalse(r.inTick(), "the next step of the timer would do nothing");
            testCase.verifyFalse(r.Busy);
            testCase.verifyEmpty(r.engineIds());
            testCase.verifyEmpty(timerfindall("Tag", "pc-run-timer"));
            testCase.verifySubstring(st.Status, "The run failed");
        end

        function aFailureWhileARunStartsLeavesNoRunBehind(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Brusselator);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("b");
            r.setBounds([0.5 3]);
            % What starts a run writes the controls of the Run tab after the
            % engine has its run: one that is gone makes that throw.
            delete(testCase.one(st, "pc-run-cancel"));
            failed = false;
            try
                r.start();
            catch
                failed = true;
            end
            testCase.assertTrue(failed);
            testCase.verifyFalse(r.Busy, "no step of a timer would ever end this run");
            testCase.verifyEmpty(r.engineIds());
            testCase.verifyEmpty(timerfindall("Tag", "pc-run-timer"));
        end

        function theYLabelOfCyclesStaysWhileAnEquilibriumRunGoes(testCase)
            st = testCase.open("par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline ...
                + "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0, y=0" + newline + "done" + newline);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("mu");
            r.setBounds([-0.5 0.5]);
            r.start();
            testCase.assertTrue(r.waitRun(60));
            [b, k] = testCase.special(r, "H");
            r.pickSpecial(b, k);
            r.setType("LC");
            r.setSteps(10);
            r.start();
            testCase.assertTrue(r.waitRun(60));
            ax = testCase.diagramAxes(st);
            testCase.assertEqual(string(ax.YLabel.String), "max, min of x");
            st.Plane.selectPoint(1);
            r.setType("EP");
            testCase.longRuns(st);
            r.start();
            testCase.assertTrue(r.Busy);
            testCase.verifyEqual(string(ax.YLabel.String), "max, min of x", ...
                "the cycles of the diagram lost what their two lines are");
            r.cancel();
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyEqual(string(ax.YLabel.String), "max, min of x");
        end

        function aFailureInAPressOfDiagramEndsThePress(testCase)
            st = testCase.open(StudioDiagramSpeedTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            testCase.longRuns(st);
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            r = st.Runner;
            testCase.assertTrue(r.Busy);
            delete(testCase.one(st, "pc-run-progress"));
            r.tick();
            testCase.verifyFalse(r.inTick());
            testCase.verifyFalse(r.Busy);
            testCase.verifyEmpty(r.engineIds());
            testCase.verifyEmpty(timerfindall("Tag", "pc-run-timer"));
            testCase.verifySubstring(st.Status, "The run failed");
        end
    end
end
