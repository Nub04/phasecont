classdef StudioHandRunTest < matlab.unittest.TestCase
    % What testers found by hand in the diagram, the Run tab, the LaTeX tab
    % and with sessions. The windows are hidden unless a test is about a
    % question, which only a shown window asks.

    properties (Constant)
        % A Hopf point at mu = 0.
        Hopf = "par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0.1,y=0" + newline + "done" + newline
        % Side branches x = +-sqrt(r) from the branch point at r = 0.
        Pitchfork = "par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0" + ...
            newline + "done" + newline
        % A fold and a Hopf point at one place, c = 0.4.
        Rossler = "par a=0.2,b=0.2,c=1" + newline + "x'=-y-z" + newline + ...
            "y'=x+a*y" + newline + "z'=b+z*(x-c)" + newline + ...
            "init x=0,y=0,z=0" + newline + "done" + newline
        DelayLogistic = "par r=1.8" + newline + "x'=r*x*(1-delay(x,1))" + newline + ...
            "init x=0.5" + newline + "done" + newline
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
        function theDiagramOffersNoToolThatTakesItsClicks(testCase)
            st = testCase.hopfDiagram();
            ax = testCase.diagramAxes(st);
            testCase.verifyEqual(string(ax.Toolbar.Visible), "off");
            st.Runner.clearDiagram();
            testCase.diagram(st);
            testCase.verifyEqual(string(ax.Toolbar.Visible), "off");
        end

        function theWheelZoomsTheDiagramOfTheNarrowLayout(testCase)
            st = testCase.hopfDiagram();
            st.Figure.Position(3:4) = [1100 700];
            st.applyLayout();
            testCase.assertEqual(st.LayoutMode, "narrow");
            st.show("Diagram");
            testCase.assertNotEmpty(st.Figure.WindowScrollWheelFcn);
            ax = testCase.diagramAxes(st);
            box = getpixelposition(ax, true);
            xl = ax.XLim;
            st.Plane.wheelAt(-1, box(1:2) + box(3:4) / 2);
            testCase.verifyEqual(diff(ax.XLim), diff(xl) / 1.2, RelTol = 1e-9);
            % The wide layout shows the plane again, here its Time tab, which
            % keeps the zoom of MATLAB.
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            tabs.SelectedTab = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.SelectedTab, "OldValue", old));
            st.Figure.Position(3:4) = [1600 900];
            st.applyLayout();
            testCase.assertEqual(st.LayoutMode, "wide");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
        end

        function theRightAndTheMiddleButtonMoveTheDiagram(testCase)
            st = testCase.hopfDiagram();
            ax = testCase.diagramAxes(st);
            window = st.Plane.Window;
            for how = ["alt" "extend"]
                xl = ax.XLim;
                yl = ax.YLim;
                st.Figure.SelectionType = how;
                ax.ButtonDownFcn(ax, struct());
                testCase.assertNotEmpty(st.Figure.WindowButtonMotionFcn, how);
                st.Plane.panTo([40 20]);
                testCase.verifyLessThan(ax.XLim(1), xl(1), how);
                testCase.verifyLessThan(ax.YLim(1), yl(1), how);
                testCase.verifyEqual(diff(ax.XLim), diff(xl), RelTol = 1e-12);
                testCase.verifyEqual(diff(ax.YLim), diff(yl), RelTol = 1e-12);
                st.Figure.WindowButtonUpFcn(st.Figure, struct());
                testCase.verifyEmpty(st.Figure.WindowButtonMotionFcn);
                testCase.verifyEmpty(st.Figure.WindowButtonUpFcn);
            end
            % The window of the plane is as before.
            testCase.verifyEqual(st.Plane.Window, window);
            % A double click gives the whole diagram back.
            moved = ax.XLim;
            st.Figure.SelectionType = 'open';
            ax.ButtonDownFcn(ax, struct());
            testCase.verifyNotEqual(ax.XLim, moved);
        end

        function theDiagramMovesWhileARunGoes(testCase)
            st = testCase.open(testCase.Hopf, "on");
            testCase.diagram(st);
            ax = testCase.diagramAxes(st);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            r.start();
            testCase.addTeardown(@() r.cancel());
            testCase.assertTrue(st.Busy);
            xl = ax.XLim;
            st.Figure.SelectionType = "alt";
            ax.ButtonDownFcn(ax, struct());
            testCase.assertNotEmpty(st.Figure.WindowButtonMotionFcn);
            st.Plane.panTo([40 20]);
            testCase.verifyLessThan(ax.XLim(1), xl(1));
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            testCase.verifyEmpty(st.Figure.WindowButtonMotionFcn);
            % The window of the plane stays as it is during a run.
            testCase.verifyTrue(st.Busy);
            st.Plane.panAxes(st.Plane.Axes);
            testCase.verifyEmpty(st.Figure.WindowButtonMotionFcn);
        end

        function aChangeOfThemeKeepsTheZoomOfTheDiagram(testCase)
            st = testCase.hopfDiagram();
            ax = testCase.diagramAxes(st);
            xl = ax.XLim / 2;
            yl = ax.YLim / 2;
            ax.XLim = xl;
            ax.YLim = yl;
            st.setTheme("dark");
            testCase.verifyEqual([ax.XLim ax.YLim], [xl yl]);
            st.setTheme("light");
            testCase.verifyEqual([ax.XLim ax.YLim], [xl yl]);
        end

        function aSecondClickOnAJoinedLabelTakesTheOtherPoint(testCase)
            st = testCase.open(testCase.Rossler);
            r = st.Runner;
            d = testCase.one(st, "pc-slider-target-1");
            d.Value = 'p:c';
            d.ValueChangedFcn(d, struct());
            testCase.diagram(st);
            ax = testCase.diagramAxes(st);
            labels = findobj(ax, "Tag", "pc-diagram-label");
            % The fold and the Hopf point of a zero-Hopf point share a label.
            joined = labels(string({labels.String}) == "LP H (ZH)");
            testCase.assertNumElements(joined, 1, "one joined label");
            both = ["H" "LP"];
            at = joined.UserData(1:2);
            first = r.clickDiagram(at(1), at(2));
            testCase.verifySubstring(st.Status, "click again");
            second = r.clickDiagram(at(1), at(2));
            testCase.verifyEqual(sort([string(first.Label) string(second.Label)]), both);
            third = r.clickDiagram(at(1), at(2));
            testCase.verifyEqual(third.Label, first.Label);
            % The Diagram button again replaces the branches, as many as before:
            % the next click is a first click.
            st.Plane.setParameter("c", 1);
            testCase.diagram(st);
            again = r.clickDiagram(at(1), at(2));
            testCase.verifyEqual(again.Label, first.Label);
        end

        function aRunWithoutBoundsOpensOnTheRangeOfTheSlider(testCase)
            st = testCase.open(testCase.DelayLogistic);
            r = st.Runner;
            r.setState(1);
            r.setRoots(10, -2);
            testCase.runNow(st);
            r.setDirection(-1);
            testCase.runNow(st);
            ax = testCase.diagramAxes(st);
            from = testCase.one(st, "pc-slider-from-1").Value;
            to = testCase.one(st, "pc-slider-to-1").Value;
            testCase.verifyEqual(ax.XLim, [from to]);
            testCase.verifySubstring(st.Status, "double click");
            % Each label stands at its ring in this view too.
            labels = findobj(ax, "Tag", "pc-diagram-label");
            testCase.assertNotEmpty(labels);
            for h = reshape(labels, 1, [])
                testCase.verifyLessThan(abs(h.Position(1) - h.UserData(1)), diff(ax.XLim) / 10, ...
                    h.String);
            end
            % The branches reach past the range.
            testCase.verifyGreaterThan(max(cellfun(@(b) max(b.Alpha(:, 1)), r.Branches)), to);
            % A redraw keeps the view.
            r.setYAxis("norm");
            testCase.verifyEqual(ax.XLim, [from to]);
            % A double click shows the whole diagram, and a redraw keeps that.
            st.Figure.SelectionType = 'open';
            ax.ButtonDownFcn(ax, struct());
            testCase.verifyGreaterThan(diff(ax.XLim), to - from);
            whole = ax.XLim;
            r.setYAxis("x");
            testCase.verifyEqual(ax.XLim, whole);
        end

        function aRunInsideTheSliderRangeShowsAsItDid(testCase)
            st = testCase.open(testCase.Pitchfork);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setSteps(5);
            testCase.runNow(st);
            ax = testCase.diagramAxes(st);
            x = r.Branches{1}.Alpha(:, 1);
            from = testCase.one(st, "pc-slider-from-1").Value;
            to = testCase.one(st, "pc-slider-to-1").Value;
            testCase.assertTrue(all(x >= from & x <= to), "the branch stays in the range");
            testCase.verifyNotEqual(ax.XLim, [from to]);
            testCase.verifyFalse(contains(st.Status, "double click"), st.Status);
        end

        function useThePickSaysHowToPick(testCase)
            st = testCase.open(testCase.Pitchfork);
            st.Plane.setParameter("r", 1);
            testCase.assertGreaterThan(numel(st.Plane.AutoEquilibria), 1);
            said = "";
            try
                st.Runner.useSelection();
            catch err
                said = string(err.message);
                testCase.verifyEqual(string(err.identifier), "phasecont:app:noSeed");
            end
            testCase.verifySubstring(said, "Click to Equilibrium");
            testCase.verifySubstring(said, "Use pick");
        end

        function theStateBoxNamesTheVariables(testCase)
            st = testCase.open(testCase.Pitchfork);
            testCase.verifyEqual(string(testCase.one(st, "pc-run-state").Placeholder), "x");
            st = testCase.open(testCase.Hopf);
            testCase.verifyEqual(string(testCase.one(st, "pc-run-state").Placeholder), "x y");
        end

        function aClickSaysTheNameOfThePointInWords(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            testCase.verifySubstring(st.Status, "H is a Hopf point.");
            for tag = ["pc-run-rootsn" "pc-run-remin"]
                tip = string(testCase.one(st, tag).Tooltip);
                testCase.verifyFalse(contains(tip, "struct("), tip);
                testCase.verifySubstring(tip, "characteristic roots");
            end
        end

        function aClickOnTheDiagramComputesTheRunsAgain(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            p = st.Plane;
            p.addTrajectory(0.5, 0.5);
            p.addTrajectory(-0.5, 0.2);
            n = numel(p.Items);
            testCase.assertGreaterThanOrEqual(n, 2);
            old = testCase.trajectories(p);
            [b, j] = testCase.special(r, "H");
            testCase.assertNotEqual(p.Params(1), r.Branches{b}.Specials(j).P(1));
            r.pickSpecial(b, j);
            new = testCase.trajectories(p);
            testCase.assertNumElements(new, numel(old));
            testCase.verifyEqual(new{end}.X0, old{end}.X0);
            testCase.verifyNotEqual(new{end}.X(end, :), old{end}.X(end, :));
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-trajectory"), numel(new));
            testCase.verifySubstring(st.Status, "again.");
            testCase.verifyFalse(contains(st.Status, "Removed"), st.Status);
            % The same point once more: nothing to compute.
            r.pickSpecial(b, j);
            testCase.verifyFalse(contains(st.Status, "again."), st.Status);
            testCase.verifyNumElements(testCase.trajectories(p), numel(new));
        end

        function aClickDuringTheRecomputeLeavesNoOldRun(testCase)
            % A second click on the same point comes in while the runs are
            % computed again: every run still gets the new values.
            st = testCase.hopfDiagram();
            r = st.Runner;
            p = st.Plane;
            p.addTrajectory(0.5, 0.5);
            p.addTrajectory(-0.5, 0.2);
            old = testCase.trajectories(p);
            [b, j] = testCase.special(r, "H");
            again = true;
            p.RerunHook = @clickAgain;
            r.pickSpecial(b, j);
            p.RerunHook = [];
            testCase.assertFalse(again, "the second click came in");
            new = testCase.trajectories(p);
            testCase.assertNumElements(new, numel(old));
            for k = 1:numel(new)
                testCase.verifyNotEqual(new{k}.X(end, :), old{k}.X(end, :), "run " + k);
            end
            testCase.verifySubstring(st.Status, "again.");

            function clickAgain()
                if again
                    again = false;
                    r.pickSpecial(b, j);
                end
            end
        end

        function aMessageThatCameDuringTheRecomputeStays(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            p = st.Plane;
            p.addTrajectory(0.5, 0.5);
            [b, j] = testCase.special(r, "H");
            p.RerunHook = @() st.setStatus("A later message.");
            r.pickSpecial(b, j);
            p.RerunHook = [];
            testCase.verifyTrue(startsWith(st.Status, "A later message."), st.Status);
            testCase.verifySubstring(st.Status, "Computed 1 trajectory again.");
        end

        function theClickRemovesNoRunAndSaysSo(testCase)
            % The line of the plane, beside the plot, says what the window
            % says: nothing was removed.
            st = testCase.hopfDiagram();
            r = st.Runner;
            p = st.Plane;
            p.addTrajectory(0.5, 0.5);
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            testCase.verifyFalse(contains(p.Status, "Removed"), p.Status);
            testCase.verifyFalse(contains(st.Status, "Removed"), st.Status);
        end

        function aPointOfTheDiagramStaysTheSeedAfterTheRecompute(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            p = st.Plane;
            p.findEquilibrium(0, 0);
            p.selectPoint(1);
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            testCase.verifyEqual(r.Seed.Label, "H");
            testCase.verifyEqual(r.Type, "LC");
        end

        function aBranchWithoutSpecialPointsSaysWhereToLook(testCase)
            st = testCase.open(testCase.Pitchfork);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setSteps(5);
            testCase.runNow(st);
            testCase.assertEmpty(r.Branches{1}.Specials);
            st.Latex.setDigits(6);
            said = "";
            try
                st.Latex.insertDiagramTable(1);
            catch err
                said = string(err.message);
                testCase.verifyEqual(string(err.identifier), "phasecont:latex:emptyTable");
            end
            testCase.verifySubstring(said, "special points");
            testCase.verifySubstring(said, "Diagram");
        end

        function openingAnotherJsonNamesTheFile(testCase)
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fullfile(d, "notsession.json");
            writelines("{""hello"": 1}", file);
            st = testCase.open(testCase.Pitchfork);
            st.openAsked(file);
            testCase.verifySubstring(st.Status, "notsession.json is not a session file.");
            testCase.verifySubstring(st.Status, "Open file");
        end

        function openingASessionDoesNotSpeakOfAnOldModel(testCase)
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fullfile(d, "s.pcsession.json");
            st = testCase.hopfDiagram();
            st.Plane.saveSession(file);
            st.openSession(file);
            testCase.verifyFalse(contains(st.Status, "old model"), st.Status);
            testCase.verifySubstring(st.Status, "took the place of 2 diagram branches");
        end

        function closingDuringARunAsksOnce(testCase)
            st = testCase.open(testCase.Hopf, "on");
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            asked = strings(0, 1);
            st.Confirm = @answerNo;
            r.start();
            testCase.assertTrue(st.Busy);
            st.Figure.CloseRequestFcn(st.Figure, struct());
            testCase.assertTrue(isvalid(st) && isvalid(st.Figure), "the window stays");
            testCase.assertNumElements(asked, 1);
            testCase.verifySubstring(asked, "EP run in mu");
            testCase.verifyTrue(st.Busy, "the run goes on");
            st.Confirm = @answerYes;
            st.Figure.CloseRequestFcn(st.Figure, struct());
            testCase.verifyNumElements(asked, 2);
            testCase.verifyFalse(isvalid(st));
            testCase.verifyEmpty(timerfindall("Tag", "pc-run-timer"));

            function tf = answerNo(~, message)
                asked(end+1, 1) = string(message);
                tf = false;
            end

            function tf = answerYes(~, message)
                asked(end+1, 1) = string(message);
                tf = true;
            end
        end
    end

    methods
        function st = open(testCase, text, visible)
            if nargin < 3
                visible = "off";
            end
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = visible, Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function ax = diagramAxes(testCase, st)
            ax = findobj(testCase.one(st, "pc-panel-Diagram"), "Type", "axes");
            testCase.assertNumElements(ax, 1);
        end

        function runNow(testCase, st)
            st.Runner.start();
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function diagram(testCase, st)
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function st = hopfDiagram(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.diagram(st);
            testCase.assertNumElements(st.Runner.Branches, 2);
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

        function list = trajectories(~, p)
            list = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end
    end
end
