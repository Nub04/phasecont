classdef EaseReviewTest < matlab.unittest.TestCase
    % Cases found in the review of the manifolds, the angles, the section
    % and the Time tab. The windows are hidden.

    properties (Constant)
        % A damped pendulum; saddles at (-pi, 0) and (pi, 0).
        Pendulum = "par b=0" + newline + "x'=y" + newline + "y'=-sin(x)-b*y" + newline ...
            + "init x=1,y=0" + newline + "@ total=8,xlo=-5,xhi=5,ylo=-3,yhi=3" + newline ...
            + "done" + newline
        % x = (cos t + sin t)/2 from 1/2.
        Forced = "x'=-x+cos(t)" + newline + "init x=0.5" + newline + "done" + newline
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
        function [st, p] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function pickSaddle(testCase, p)
            u = [p.AutoEquilibria.U];
            k = find(abs(u(1, :) - pi) < 1e-6 & abs(u(2, :)) < 1e-6, 1);
            testCase.assertNotEmpty(k, "saddle at (pi, 0)");
            p.selectPoint(k);
        end
    end

    methods (Test)
        function aDiagramClickKeepsTheManifoldsRight(testCase)
            [~, p] = testCase.open(testCase.Pendulum);
            testCase.pickSaddle(p);
            p.drawManifolds();
            testCase.assertNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
            % A click on the diagram with the values of now changes nothing.
            testCase.assertFalse(p.moveKeepingRuns("b", 0, [pi; 0], zeros(0, 2)));
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
            % With another value they are drawn again for it.
            testCase.assertTrue(p.moveKeepingRuns("b", 0.5, [pi; 0], zeros(0, 2)));
            said = p.computeAgain();
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
            testCase.verifySubstring(said, "manifolds were drawn again");
            runs = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
            testCase.verifyTrue(any(cellfun(@(r) r.P(1) == 0.5 && abs(r.X0(1) - pi) < 0.01, runs)));
            % A parameter edit after it does not report old saddles.
            p.editParameter("b", 0.4);
            testCase.verifyFalse(contains(p.Status, "removed"), p.Status);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
        end

        function aSectionWithATinyPeriodIsCut(testCase)
            [st, p] = testCase.open(testCase.Forced);
            p.addTrajectory(0.5, 0);
            h = findobj(st.Figure, "Tag", "pc-section-cut");
            h.Value = -1;
            h.ValueChangedFcn(h, struct());
            v = findobj(st.Figure, "Tag", "pc-section-value");
            v.Value = "0.00005";
            v.ValueChangedFcn(v, struct());
            marks = findobj(p.Axes, "Tag", "pc-section");
            testCase.assertNotEmpty(marks);
            testCase.verifyLessThanOrEqual(numel(marks(1).UserData.T), 100000);
            testCase.verifySubstring(p.Status, "first 100000");
        end

        function aSmallRightHandSideThatIsNotPeriodicIsNotWrapped(testCase)
            [st, p] = testCase.open("x'=1e-11*x" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            p.takeAngle(1, 2);
            testCase.verifySubstring(p.Status, "was not wrapped");
            h = findobj(st.Figure, "Tag", "pc-wrap-x");
            testCase.verifyEqual(h.Value, 0);
        end

        function aPeriodicSideWithManyWavesIsWrapped(testCase)
            [~, p] = testCase.open("x'=sin(12*x)" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            p.takeAngle(1, 2);
            testCase.verifyFalse(contains(p.Status, "was not wrapped"), p.Status);
        end

        function anAuxQuantityAloneGetsNoSlopesAndNoEquilibriumLines(testCase)
            [st, p] = testCase.open("x'=x*(1-x/2)" + newline + "aux growth=x*(1-x/2)" ...
                + newline + "init x=0.2" + newline + "@ total=8,xlo=-1,xhi=4" + newline + "done" + newline);
            p.addTrajectory(0.2, 0);
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
            list = findobj(st.Figure, "Tag", "pc-time-vars");
            box = findobj(st.Figure, "Tag", "pc-time-slopes");
            list.Value = {'growth'};
            list.ValueChangedFcn(list, struct());
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-equilibrium"));
            testCase.verifyFalse(logical(box.Enable));
            testCase.verifySubstring(string(box.Tooltip), "only x is chosen");
            list.Value = {'x', 'growth'};
            list.ValueChangedFcn(list, struct());
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-time-equilibrium"), 2);
            testCase.verifyFalse(logical(box.Enable));
            list.Value = {'x'};
            list.ValueChangedFcn(list, struct());
            testCase.verifyTrue(logical(box.Enable));
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-time-field"), 1);
        end

        function aCopyOfHeldCurvesSaysWhichValuesTheyHave(testCase)
            [~, p] = testCase.open(testCase.Pendulum);
            p.addTrajectory(1, 0);
            fig = p.popOut();
            testCase.addTeardown(@() close(fig));
            testCase.verifyFalse(contains(join(string(fig.CurrentAxes.Title.String)), "lighter"));
            p.holdCurves(true);
            p.setParameter("b", 0.5);
            fig = p.popOut();
            testCase.addTeardown(@() close(fig));
            title = join(string(fig.CurrentAxes.Title.String));
            testCase.verifySubstring(title, "b = 0.5");
            testCase.verifySubstring(title, "lighter: held at b = 0");
        end

        function theSlopeFieldBoxSaysWhatItDid(testCase)
            [st, p] = testCase.open(testCase.Forced);
            p.addTrajectory(0.5, 0);
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
            box = findobj(st.Figure, "Tag", "pc-time-slopes");
            box.Value = false;
            box.ValueChangedFcn(box, struct());
            testCase.verifySubstring(p.Status, "slope field is hidden");
            box.Value = true;
            box.ValueChangedFcn(box, struct());
            testCase.verifySubstring(p.Status, "20 by 15");
        end

        function aSaddleLostWhileASliderIsHeldIsSaid(testCase)
            [~, p] = testCase.open("par a=1" + newline + "x'=x^2-a" + newline ...
                + "y'=y" + newline + "init x=0,y=0" + newline + "@ total=3,xlo=-3,xhi=3,ylo=-2,yhi=2" ...
                + newline + "done" + newline);
            u = [p.AutoEquilibria.U];
            p.selectPoint(find(u(1, :) < 0, 1));
            p.drawManifolds();
            p.dragParameter("a", -1, false);
            p.dragParameter("a", -1, true);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-manifold"));
            testCase.verifySubstring(p.Status, "manifolds were removed");
        end

    end
end
