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
        Pitchfork = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" ...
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

    methods (Test)
        function onePressFollowsEveryEquilibriumAndBranchPointOnce(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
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
            testCase.verifySubstring(st.Status, "followed 2 equilibria in r and 1 branch point");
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
            st.Plane.setParameter("r", -1);
            testCase.assertNumElements(st.Plane.AutoEquilibria, 1);
            testCase.range(st, -2, 2);
            testCase.press(st);
            r = st.Runner;
            testCase.assertNumElements(r.Branches, 4);
            testCase.verifySubstring(st.Status, "followed 1 equilibrium in r and 1 branch point");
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
            testCase.range(st, -1, 2);
            x = arrayfun(@(p) p.U(1), st.Plane.AutoEquilibria);
            st.Plane.selectPoint(find(x > 0.5));
            testCase.press(st);
            testCase.verifyNumElements(st.Runner.Branches, 2);
            testCase.verifyTrue(~contains(st.Status, "followed"), st.Status);
        end

        function cancelStopsTheWholePress(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
            testCase.range(st, -1, 2);
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            st.Runner.cancel();
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifyLessThanOrEqual(numel(st.Runner.Branches), 1);
            testCase.verifySubstring(st.Status, "Cancelled");
        end

        function theButtonDeletesTheBranchThatWasClicked(testCase)
            st = testCase.open(EaseDiagramTest.Pitchfork);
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

        function atMostTwentyEquilibriaAreFollowedAndTheStatusSaysSo(testCase)
            st = testCase.open("par r=1" + newline + "x'=sin(pi*x)" + newline + "y'=r-y" ...
                + newline + "init x=1, y=1" + newline + "done" + newline);
            st.Plane.setWindow([0.5 23.5 0 2]);
            testCase.assertNumElements(st.Plane.AutoEquilibria, 23);
            testCase.range(st, 0.5, 1.5);
            testCase.press(st);
            testCase.verifyNumElements(st.Runner.Branches, 40);
            testCase.verifySubstring(st.Status, "At most 20 equilibria are followed");
            testCase.verifySubstring(st.Status, "3 were left out");
        end

        function aDragThatARunEndsUnderGoesOnFromTheNewView(testCase)
            st = testCase.open(EaseDiagramTest.Brusselator);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("b");
            r.setBounds([0.5 3]);
            r.start();
            ax = testCase.diagramAxes(st);
            st.Figure.SelectionType = "alt";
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
