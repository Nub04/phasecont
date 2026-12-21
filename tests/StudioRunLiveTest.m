classdef StudioRunLiveTest < matlab.unittest.TestCase
    % Tests what the Run panel shows while a run goes and when it ends: the
    % status line names the run and counts the points, a long run is drawn
    % with a capped number of points while the Branch keeps every point and
    % equals the blocking call bit for bit, and the labels of the special
    % points lie inside the limits of the diagram axes. The windows are
    % hidden.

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
        function [st, m] = makeStudio(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end
    end

    methods (Test)
        function theStatusLineNamesTheRunAndCountsThePoints(testCase)
            st = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            r.start();
            testCase.verifySubstring(st.Status, "EP run in I from the picked equilibrium: ");
            testCase.verifyFalse(contains(st.Status, "started"));
            t0 = tic;
            while r.Progress < 2000 && toc(t0) < 30
                r.waitRun(0.1);
            end
            r.waitRun(0.2);
            testCase.verifyGreaterThan(r.Progress, 0);
            counts = str2double(regexp(st.Status, "(\d+) points", "tokens", "once"));
            testCase.verifyGreaterThan(counts, 0);
            testCase.verifyLessThanOrEqual(counts, r.Progress);
            r.cancel();
            testCase.verifyTrue(r.waitRun(60));
        end

        function strideIndexKeepsShortLinesAndTheLastRowOfLongOnes(testCase)
            f = @phasecont.app.RunPanel.strideIndex;
            testCase.verifyEqual(f(0, 10), zeros(0, 1));
            testCase.verifyEqual(f(10, 10), (1:10).');
            idx = f(25, 10);
            testCase.verifyEqual(idx(1), 1);
            testCase.verifyEqual(idx(end), 25);
            testCase.verifyLessThanOrEqual(numel(idx), 10 + 1);
            testCase.verifyTrue(issorted(idx, "strictascend"));
            idx = f(1e6, 4000);
            testCase.verifyLessThanOrEqual(numel(idx), 4001);
            testCase.verifyEqual(idx(end), 1e6);
        end

        function aLongRunIsDrawnWithACapAndTheBranchStaysComplete(testCase)
            st = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(30000);
            r.start();
            cap = phasecont.app.RunPanel.LiveCap;
            t0 = tic;
            while r.Busy && toc(t0) < 120
                r.waitRun(0.15);
                live = findobj(st.Figure, "Tag", "pc-diagram-live");
                if ~isempty(live)
                    testCase.verifyLessThanOrEqual(numel(live(1).XData), cap + 1);
                end
            end
            % A fast machine can finish the run within one tick, which
            % draws the rows and removes the live line before this loop
            % looks, so the panel's counts say whether it was drawn.
            testCase.verifyGreaterThan(r.LiveDraws, 0);
            testCase.verifyGreaterThan(r.LiveMost, 0);
            testCase.verifyLessThanOrEqual(r.LiveMost, cap + 1);
            testCase.verifyFalse(r.Busy);
            br = r.Branches{1};
            testCase.verifyGreaterThan(numel(br.Alpha), cap);
            solo = phasecont.continuation(r.LastCall{:});
            testCase.verifyTrue(isequaln(br.Alpha, solo.Alpha));
            testCase.verifyTrue(isequaln(br.U, solo.U));
            testCase.verifyTrue(isequaln(br.Stable, solo.Stable));
        end

        function aShortRunIsDrawnOnceAndLeavesNoLiveLine(testCase)
            % A run of a few steps can end before the timer's first tick.
            % The tick that sees it stopped still draws its rows, then keeps
            % the branch and removes the live line.
            st = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(20);
            r.start();
            testCase.verifyTrue(r.waitRun(60));
            testCase.verifyFalse(r.Busy);
            testCase.verifyGreaterThan(r.LiveDraws, 0);
            testCase.verifyGreaterThan(r.LiveMost, 0);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-diagram-live"));
            testCase.verifyNumElements(r.Branches, 1);
            % Under the cap the live line held every row of the branch.
            testCase.verifyEqual(r.LiveMost, numel(r.Branches{1}.Alpha));
        end

        function labelsLieInsideTheLimitsOfTheDiagram(testCase)
            st = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            testCase.verifyTrue(r.waitRun(60));
            h = r.Branches{1}.points("H");
            testCase.assertNotEmpty(h);
            r.clickDiagram(h(1).P(1), h(1).U(1));
            r.setBounds([80 120]);
            r.setSteps(300);
            r.setMore("Hmax = 0.5, MaxNewton = 15");
            r.start();
            testCase.verifyTrue(r.waitRun(120));
            ax = findobj(st.Figure, "Tag", "pc-diagram-label");
            testCase.assertNotEmpty(ax);
            ax = ancestor(ax(1), "axes");
            labels = findobj(ax, "Tag", "pc-diagram-label");
            testCase.verifyGreaterThanOrEqual(numel(labels), 2);
            yl = ax.YLim;
            xl = ax.XLim;
            for k = 1:numel(labels)
                p = labels(k).Position;
                % The label sits above and right of its point; its height is
                % under 10 % of the axes, so 10 % of room above is enough.
                testCase.verifyLessThan(p(2) + 0.08 * diff(yl), yl(2));
                testCase.verifyGreaterThan(p(2), yl(1));
                testCase.verifyLessThan(p(1) + 0.05 * diff(xl), xl(2));
                testCase.verifyGreaterThan(p(1), xl(1));
            end
        end
    end
end
