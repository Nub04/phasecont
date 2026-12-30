classdef EaseDiagramTest < matlab.unittest.TestCase
    % The bifurcation diagram of the Studio window: a drag that a run ends
    % under, a branch that is flat to rounding, an error after a pick, one
    % press of Diagram for all equilibria, period on the y axis, marks at
    % parameter values, the sentences of the status line, the key of the
    % parameter plane and deleting a branch. The windows are hidden.

    properties (Constant)
        Brusselator = "par a=1, b=1.5" + newline + "x'=a-(b+1)*x+x^2*y" + newline ...
            + "y'=b*x-x^2*y" + newline + "init x=1, y=1.5" + newline + "done" + newline
        Decay = "par a=1" + newline + "x'=-a*x" + newline + "y'=-y" + newline ...
            + "init x=1, y=1" + newline + "done" + newline
        % The branch point at r = 0 and the side branches x = +-sqrt(r).
        Pitchfork = "par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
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
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function ax = diagramAxes(testCase, st)
            ax = findobj(st.Panels.Diagram, "Type", "axes");
            testCase.assertNumElements(ax, 1);
        end

        function box = yBox(testCase, st)
            boxes = findobj(st.Panels.Diagram, "Type", "uidropdown");
            box = boxes(arrayfun(@(b) any(strcmp(b.Items, 'norm')), boxes));
            testCase.assertNumElements(box, 1);
        end

        function y = drawnY(~, ax)
            lines = findobj(ax, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            y = arrayfun(@(h) h.YData(:), lines, "UniformOutput", false);
            y = vertcat(y{:});
            y = y(isfinite(y));
        end

        function scriptGivesTheSameBranches(testCase, st)
            drawn = st.Runner.Branches;
            shown = get(groot, "DefaultFigureVisible");
            set(groot, "DefaultFigureVisible", "off");
            testCase.addTeardown(@() set(groot, "DefaultFigureVisible", shown));
            out = StudioScriptTest.evalText(st.scriptText());
            testCase.addTeardown(@() delete(out.m));
            testCase.assertNumElements(out.branches, numel(drawn));
            for k = 1:numel(drawn)
                testCase.verifyEqual(out.branches{k}.U, drawn{k}.U, "branch " + k);
                testCase.verifyEqual(out.branches{k}.Alpha, drawn{k}.Alpha, "branch " + k);
            end
        end
    end

    methods (Static)
        function T = periodsOf(br)
            % The periods of the rows and of the special points of a branch.
            T = br.Period(:);
            for sp = br.Specials(:).'
                if isfield(sp.Data, "period")
                    T(end+1) = sp.Data.period; %#ok<AGROW>
                end
            end
        end
    end

    methods (Test)
        function onePressFollowsEveryEquilibriumAndBranchPointOnce(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(st.Plane.AutoEquilibria, 3);
            testCase.range(st, -1, 2);
            testCase.press(st);
            r = st.Runner;
            % The line x = 0 and the parabola x = +-sqrt(r), each both ways.
            testCase.assertNumElements(r.Branches, 4);
            ends = cellfun(@(b) b.U(end, 1), r.Branches);
            testCase.verifyEqual(nnz(abs(ends) < 1e-6), 2);
            testCase.verifyGreaterThan(max(ends), 1);
            testCase.verifyLessThan(min(ends), -1);
            testCase.verifySubstring(st.Status, "followed 2 equilibria of the window in r and 1 branch point");
            testCase.verifySubstring(st.Status, "1 equilibrium found on a branch already drawn");
            testCase.verifySubstring(st.Status, "1e-6");
            testCase.scriptGivesTheSameBranches(st);
            % A second press replaces all of the first.
            testCase.press(st);
            testCase.verifyNumElements(r.Branches, 4);
            testCase.verifySubstring(st.Status, "Replaced the 4 branches");
        end

        function theBranchFromABranchPointIsFollowedBothWays(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            st.Plane.setParameter("r", -1);
            testCase.assertNumElements(st.Plane.AutoEquilibria, 1);
            testCase.range(st, -2, 2);
            testCase.press(st);
            r = st.Runner;
            testCase.assertNumElements(r.Branches, 4);
            testCase.verifySubstring(st.Status, "followed 1 equilibrium of the window in r and 1 branch point");
            side = cellfun(@(b) b.U(end, 1), r.Branches);
            testCase.verifyGreaterThan(max(side), 1.2);
            testCase.verifyLessThan(min(side), -1.2);
            testCase.scriptGivesTheSameBranches(st);
            file = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "ease.mat");
            st.saveSession(file);
            s = phasecont.Session.load(file);
            saved = s.Items(cellfun(@(c) isa(c, "phasecont.Branch"), s.Items));
            testCase.assertNumElements(saved, 4);
            for k = 1:4
                testCase.verifyEqual(saved{k}.U, r.Branches{k}.U);
            end
        end

        function aPickedEquilibriumIsFollowedAlone(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            x = arrayfun(@(p) p.U(1), st.Plane.AutoEquilibria);
            st.Plane.selectPoint(find(x > 0.5));
            testCase.press(st);
            testCase.verifyNumElements(st.Runner.Branches, 2);
            testCase.verifyTrue(~contains(st.Status, "followed"), st.Status);
        end

        function cancelStopsTheWholePress(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            % Runs long enough to still be going when Cancel is pressed, and no
            % step of the timer: on a fast computer it would end them first.
            st.Runner.FirstTick = 1000;
            st.Runner.setSteps(100000);
            st.Runner.setMore("Hmax = 1e-5, H0 = 1e-5");
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.Busy, "the press ended before Cancel");
            % Cancel adds at most the branch of the run that goes.
            done = numel(st.Runner.Branches);
            st.Runner.cancel();
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifyLessThanOrEqual(numel(st.Runner.Branches), done + 1);
            testCase.verifySubstring(st.Status, "Cancelled");
            testCase.verifySubstring(st.Status, "not followed");
        end

        function theButtonDeletesTheBranchThatWasClicked(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -1, 2);
            x = arrayfun(@(p) p.U(1), st.Plane.AutoEquilibria);
            st.Plane.selectPoint(find(x > 0.5));
            testCase.press(st);
            r = st.Runner;
            b = testCase.one(st, "pc-diagram-delete");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(b.Tooltip, "Click a point");
            keep = r.Branches{1}.U;
            r.pickPoint(2, 3);
            testCase.verifyTrue(logical(b.Enable));
            testCase.verifySubstring(b.Tooltip, "branch 2");
            b.ButtonPushedFcn(b, struct());
            testCase.assertNumElements(r.Branches, 1);
            testCase.verifyEqual(r.Branches{1}.U, keep);
            testCase.verifySubstring(st.Status, "Deleted branch 2 (EP in r");
            testCase.verifySubstring(st.Status, "1 branch is left");
            % The start that the click had picked on the deleted branch is gone.
            testCase.verifyEqual(string(testCase.one(st, "pc-run-seed").Text), "none");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifyError(@() r.deleteBranch(2), "phasecont:app:badPoint");
            testCase.verifyError(@() r.deleteBranch(0.5), "phasecont:app:badPoint");
            testCase.scriptGivesTheSameBranches(st);
            r.deleteBranch(1);
            testCase.verifyEmpty(r.Branches);
            testCase.verifySubstring(st.Status, "The diagram is empty");
        end

        function theScriptStillGivesTheBranchesAfterADelete(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            st.Plane.setWindow([-2 2 -1 1]);
            st.Plane.setParameter("r", -1);
            testCase.range(st, -2, 2);
            testCase.press(st);
            r = st.Runner;
            testCase.assertNumElements(r.Branches, 4);
            file = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "ease.mat");
            st.saveSession(file);
            r.deleteBranch(1);
            testCase.scriptGivesTheSameBranches(st);
            % Branches read from a file keep their place in it.
            other = testCase.open(EaseDiagramTest.Pitchfork);
            other.openSession(file);
            testCase.assertNumElements(other.Runner.Branches, 4);
            other.Runner.deleteBranch(1);
            testCase.verifySubstring(other.scriptText(), "branches{1} = fromFile{2};");
            testCase.scriptGivesTheSameBranches(other);
        end

        function aHopfClickSaysWhatEachTypeComputesAndFillsFree2(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "H", 1));
            testCase.verifySubstring(st.Status, "LC (periodic orbits born here)");
            testCase.verifySubstring(st.Status, "H (the curve of Hopf points)");
            testCase.verifySubstring(st.Status, "Free 2 = a, the only other parameter.");
            testCase.verifyEqual(r.Free2, "a");
        end

        function aRunThatUsesUpItsStepsSaysHowFarItGot(testCase)
            st = testCase.open(EaseDiagramTest.Decay);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("a");
            r.setSteps(3);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{1};
            testCase.verifySubstring(st.Status, "stopped after 3 steps;");
            testCase.verifySubstring(st.Status, sprintf("go further. It reached a = %.6g.", br.Alpha(end)));
        end

        function aCycleBranchThatKeepsItsParameterIsExplained(testCase)
            st = testCase.open("par mu=0.4" + newline + "x'=y" + newline ...
                + "y'=mu*(1-x^2)*y-x" + newline + "init x=0.1, y=0" + newline + "done" + newline);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("mu");
            r.setDirection(-1);
            r.setBounds([-1 1]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "H", 1));
            r.setSteps(20);
            r.setBounds([-1 1]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{end};
            testCase.assertEqual(br.Type, "LC");
            testCase.verifySubstring(st.Status, "mu stayed at 0 along the whole branch");
            testCase.verifySubstring(st.Status, "first Lyapunov coefficient 0");
        end

        function aFoldAndAHopfPointAtOnePlaceAreNamedZH(testCase)
            st = testCase.open("par mu=1" + newline + "x'=mu-x^2" + newline + "y'=x*y-z" ...
                + newline + "z'=y+x*z" + newline + "init x=1, y=0, z=0" + newline + "done" + newline);
            r = st.Runner;
            st.Plane.selectPoint(find(arrayfun(@(p) p.U(1) > 0.5, st.Plane.AutoEquilibria)));
            r.setFree("mu");
            r.setDirection(-1);
            r.setBounds([-1 2]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            text = string(get(findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-label"), "String"));
            testCase.verifyTrue(any(contains(text, "LP H (ZH)")), ...
                strjoin([text(:); r.Branches{1}.Warnings(:)], "; "));
        end

        function warningsThatDifferInNumbersAreOneLine(testCase)
            w = ["H point at r = 0.5: no normal form coefficient: x"; ...
                "H point at r = -1.25e-03: no normal form coefficient: x"; ...
                "roots with a positive real part are missing (first: point 4, 3 of 4 found)"; ...
                "roots with a positive real part are missing (first: point 9, 1 of 4 found)"];
            out = phasecont.app.RunPanel.groupWarnings(w);
            testCase.verifyNumElements(out, 2);
            testCase.verifyEqual(nnz(endsWith(out, "(2 places)")), 2);
        end

        function theCyclesCanBeDrawnByPeriodAndFrequency(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            testCase.verifyError(@() r.setYAxis("period"), "phasecont:app:badOption");
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "H", 1));
            r.setSteps(10);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            lc = r.Branches{end};
            testCase.assertEqual(lc.Type, "LC");
            box = testCase.yBox(st);
            testCase.verifyTrue(all(ismember({'x', 'y', 'norm', 'period', 'frequency (1/T)'}, box.Items)));
            box.Value = 'period';
            box.ValueChangedFcn(box, struct());
            testCase.verifyEqual(r.YAxis, "period");
            ax = testCase.diagramAxes(st);
            testCase.verifyEqual(string(ax.YLabel.String), "period T");
            periods = EaseDiagramTest.periodsOf(lc);
            testCase.verifyTrue(all(ismember(testCase.drawnY(ax), periods)));
            testCase.verifySubstring(st.Status, "equilibrium branches are not drawn");
            r.pickPoint(numel(r.Branches), 5);
            testCase.verifySubstring(st.Status, sprintf("Period %.6g, x from", lc.Period(5)));
            r.setYAxis("frequency");
            testCase.verifyEqual(string(ax.YLabel.String), "frequency (1/T)");
            testCase.verifyTrue(all(ismember(testCase.drawnY(ax), 1 ./ periods)));
            r.pickPoint(numel(r.Branches), 5);
            testCase.verifySubstring(st.Status, sprintf("Frequency %.6g", 1 / lc.Period(5)));
            file = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "ease.tex");
            testCase.verifyError(@() st.exportLatex(file, Branch = 2, Digits = 4), ...
                "phasecont:app:badOption");
            try
                st.exportLatex(file, Branch = 2, Digits = 4);
            catch err
                testCase.verifySubstring(err.message, "(x, y)");
            end
            % A run of equilibria goes back to a variable.
            r.setType("EP");
            st.Plane.selectPoint(1);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyEqual(r.YAxis, "x");
            r.clearDiagram();
            testCase.verifyTrue(~any(strcmp(testCase.yBox(st).Items, 'period')));
        end

        function aMarkIsDrawnAndAClickOnItMovesThePlaneThere(testCase)
            st = testCase.open(EaseDiagramTest.Decay);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("a");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            box = testCase.one(st, "pc-run-marks");
            box.Value = '1.5 2 7';
            box.ValueChangedFcn(box, struct());
            testCase.verifySubstring(st.Status, "Marked a = 1.5, 2; click a mark");
            testCase.verifySubstring(st.Status, "No branch passes a = 7.");
            marks = findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-mark");
            testCase.assertNumElements(marks, 2);
            testCase.verifyEqual(sort([marks.XData]), [1.5 2], "AbsTol", 1e-12);
            hit = r.clickDiagram(1.5, marks([marks.XData] == 1.5).YData);
            testCase.assertNotEmpty(hit);
            testCase.verifyEqual(st.Plane.Params(1), 1.5);
            testCase.verifySubstring(st.Status, "A mark: the equilibrium computed at that value.");
            testCase.verifyError(@() r.setMarks("1 two"), "phasecont:app:badOption");
            testCase.verifyEqual(box.Value, '1.5 2 7');
            r.setMarks([]);
            testCase.verifyEmpty(findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-mark"));
            testCase.verifySubstring(st.Status, "Marks taken off");
        end

        function theMarksOfASessionComeBack(testCase)
            st = testCase.open(EaseDiagramTest.Decay);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("a");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.setMarks("1.5");
            file = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "ease.mat");
            st.saveSession(file);
            other = testCase.open(EaseDiagramTest.Decay);
            other.openSession(file);
            testCase.verifyEqual(other.Runner.Marks, 1.5);
            testCase.verifyNumElements(findobj(testCase.diagramAxes(other), "Tag", "pc-diagram-mark"), 1);
        end

        function aMarkOnACycleBranchSaysWhichPointItIs(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "H", 1));
            r.setSteps(20);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            lc = r.Branches{end};
            v = mean(lc.Alpha([10 11]));
            r.setMarks(v);
            testCase.verifySubstring(st.Status, "nearest computed point (b = ");
            marks = findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-mark");
            testCase.verifyGreaterThanOrEqual(numel(marks), 2);
            testCase.verifyTrue(all(ismember([marks.XData], [v; lc.Alpha])));
        end

        function marksOfADelayModelSayThatTheyAreInterpolated(testCase)
            st = testCase.open("par a=0.5" + newline + "x'=-a*delay(x,1)" + newline ...
                + "init x=0" + newline + "done" + newline);
            r = st.Runner;
            r.setState(0);
            r.setFree("a");
            r.setBounds([0.2 1]);
            r.setRoots(30, -2);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.setMarks("0.6");
            testCase.verifySubstring(st.Status, "interpolated between computed points");
            marks = findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-mark");
            testCase.assertNumElements(marks, 1);
            testCase.verifyEqual(marks.XData, 0.6);
        end

        function deletingTheLastCycleBranchLeavesThePeriodAxis(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "H", 1));
            r.setSteps(10);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.setMarks("1.75");
            r.setYAxis("period");
            r.pickPoint(2, 3);
            r.deleteBranch(2);
            testCase.verifyEqual(r.YAxis, "x");
            testCase.verifySubstring(st.Status, "The y axis shows x again");
            ax = testCase.diagramAxes(st);
            testCase.verifyNumElements(findobj(ax, "Tag", "pc-diagram-mark"), 1);
            r.clearDiagram();
            testCase.verifyEmpty(findobj(ax, "Tag", "pc-diagram-mark"));
        end

        function aMarkOfAMapSaysFixedPoint(testCase)
            st = testCase.open("par c=-0.5" + newline + "x(t+1)=x^2+c" + newline ...
                + "y(t+1)=0.5*y" + newline + "done" + newline);
            testCase.range(st, -1, 0.2);
            testCase.press(st);
            r = st.Runner;
            r.setMarks("-0.2");
            marks = findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-mark");
            testCase.assertNotEmpty(marks);
            r.clickDiagram(marks(1).XData(1), marks(1).YData(1));
            testCase.verifySubstring(st.Status, "A mark: the fixed point computed at that value.");
        end

        function deletingABranchRenumbersAWaitingSwitch(testCase)
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3" + newline ...
                + "y'=(x^2-0.5)*y-y^3" + newline + "done" + newline);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("r");
            r.setBounds([-1 2]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "BP", 1));
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNumElements(r.Branches, 3);
            % The BP of the switched branch waits for a run from a point of
            % that branch.
            r.pickSpecial(3, find([r.Branches{3}.Specials.Label] == "BP", 1));
            seed = testCase.one(st, "pc-run-seed");
            testCase.assertSubstring(seed.Text, "branch 3");
            r.deleteBranch(2);
            testCase.verifySubstring(seed.Text, "branch 2");
        end

        function theDeleteButtonSaysWhyItIsGreyWhileARunGoes(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickPoint(1, 3);
            % No step of the timer: on a fast computer it would end the run
            % before the test acts.
            r.FirstTick = 1000;
            r.setSteps(100000);
            r.setMore("Hmax = 1e-5, H0 = 1e-5");
            r.start();
            testCase.assertTrue(r.Busy, "the run ended at once");
            b = testCase.one(st, "pc-diagram-delete");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(b.Tooltip, "a run goes");
            r.cancel();
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyFalse(contains(string(b.Tooltip), "a run goes"));
        end

        function theScriptGivesACycleBranchWhoseParentWasDeleted(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickSpecial(1, find([r.Branches{1}.Specials.Label] == "H", 1));
            r.setSteps(10);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.pickPoint(1, 3);
            r.deleteBranch(1);
            testCase.assertNumElements(r.Branches, 1);
            testCase.verifyEmpty(findobj(testCase.diagramAxes(st), "Tag", "pc-diagram-seed"));
            testCase.scriptGivesTheSameBranches(st);
        end

        function marksOfASessionThatCannotBeReadGiveASentence(testCase)
            st = testCase.open(EaseDiagramTest.Decay);
            r = st.Runner;
            for bad = {5, "1 two", struct()}
                note = r.loadFields(struct("Marks", bad{1}));
                testCase.verifySubstring(note, "Check the boxes of the Run tab");
                testCase.verifyEmpty(r.Marks);
            end
        end

        function atMostTwentyEquilibriaAreFollowedAndTheStatusSaysSo(testCase)
            st = testCase.open("par r=1" + newline + "x'=sin(pi*x)" + newline + "y'=r*sin(pi*y)" ...
                + newline + "init x=1, y=1" + newline + "done" + newline);
            st.Plane.setWindow([0.5 6.5 0.5 6.5]);
            % The search of the window does not find every one of them.
            n = numel(st.Plane.AutoEquilibria);
            testCase.assertGreaterThan(n, 21);
            testCase.range(st, 0.5, 1.5);
            testCase.press(st);
            testCase.verifyNumElements(st.Runner.Branches, 40);
            testCase.verifySubstring(st.Status, "At most 20 equilibria are followed");
            testCase.verifySubstring(st.Status, (n - 20) + " more were left out");
        end

        function aDragThatARunEndsUnderGoesOnFromTheNewView(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("b");
            r.setBounds([0.5 3]);
            % A long run without steps of the timer, so that it is still going
            % when the button goes down.
            r.FirstTick = 1000;
            r.setSteps(100000);
            r.setMore("Hmax = 1e-5, H0 = 1e-5");
            r.start();
            ax = testCase.diagramAxes(st);
            st.Figure.SelectionType = "alt";
            testCase.assertTrue(r.Busy, "the run ended before the button went down");
            ax.ButtonDownFcn(ax, struct());
            testCase.assertTrue(r.waitRun(90));
            after = [ax.XLim ax.YLim];
            st.Plane.panTo(double(st.Figure.CurrentPoint(1, 1:2)));
            testCase.verifyEqual([ax.XLim ax.YLim], after, "AbsTol", 1e-9);
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
        end

        function aBranchThatIsFlatToRoundingCanBeClicked(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.setYAxis("x");
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{1};
            testCase.assertLessThan(max(br.U(:, 1)) - min(br.U(:, 1)), 1e-9);
            ax = testCase.diagramAxes(st);
            testCase.verifyGreaterThan(diff(ax.YLim), 1e-3);
            h = br.points("H");
            testCase.assertNumElements(h, 1);
            hit = r.clickDiagram(h.P(2), 1);
            testCase.assertNotEmpty(hit);
            testCase.verifyEqual(hit.Label, "H");
        end

        function anErrorAfterAPickLeavesNoRunOfTheOldValues(testCase)
            st = testCase.open(EaseDiagramTest.Decay);
            p = st.Plane;
            p.showEquilibria(true);
            p.selectPoint(1);
            r = st.Runner;
            r.setFree("a");
            r.setBounds([0.5 3]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            p.setT(1);
            p.clickAt(1, 1);
            tr = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
            testCase.assertNumElements(tr, 1);
            testCase.assertEqual(tr{1}.X(end, 1), exp(-1), "RelTol", 1e-3);
            br = r.Branches{1};
            [~, k] = max(br.Alpha);
            testCase.assertGreaterThan(br.Alpha(k), 1.5);
            % The pick fails after the plane has moved.
            delete(testCase.one(st, "pc-run-type"));
            testCase.verifyError(@() r.pickPoint(1, k), ?MException);
            testCase.assertEqual(p.Params(1), br.Alpha(k), "AbsTol", 1e-12);
            tr = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
            testCase.verifyEqual(tr{1}.X(end, 1), exp(-br.Alpha(k)), "RelTol", 1e-3);
        end
    end
end
