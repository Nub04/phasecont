classdef StudioDiagramRepairTest < matlab.unittest.TestCase
    % The Diagram button, the runs that follow it, what the status says of a
    % run of one point and of a point of a cycle, and the place of the
    % diagram hint and of a label. The windows are hidden.

    properties (Constant)
        % A Hopf point at mu = 0: cycles of radius sqrt(mu) for mu > 0.
        Hopf = "par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0.1,y=0" + newline + "done" + newline
        % Side branches x = +-sqrt(r) from the branch point at r = 0.
        Pitchfork = "par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + ...
            newline + "done" + newline
        One = "par a=1" + newline + "x'=a-x" + newline + "init x=0.5" + newline + ...
            "done" + newline
        % Cycles of the subcritical Hopf point fold back (LPC).
        Fold = "par mu=-0.4" + newline + "x'=mu*x-y+x*(x^2+y^2)-x*(x^2+y^2)^2" + newline + ...
            "y'=x+mu*y+y*(x^2+y^2)-y*(x^2+y^2)^2" + newline + "init x=0,y=0" + newline + "done" + newline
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

        function diagram(testCase, st)
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function [k, j] = newest(testCase, r, label)
            % The last branch with a special point LABEL, and its index.
            for k = numel(r.Branches):-1:1
                j = find(string({r.Branches{k}.Specials.Label}) == label, 1);
                if ~isempty(j)
                    return
                end
            end
            testCase.assertFail("no " + label + " point");
        end

        function v = option(~, args, name)
            at = find(cellfun(@(a) (isstring(a) || ischar(a)) && isscalar(string(a)) ...
                && string(a) == name, args), 1);
            v = [];
            if ~isempty(at)
                v = args{at + 1};
            end
        end
    end

    methods (Test)
        function theDiagramButtonLeavesTheRunBoxesEmpty(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.diagram(st);
            r = st.Runner;
            a = r.options();
            testCase.verifyEqual(testCase.option(a, "Direction"), 1);
            testCase.verifyEmpty(testCase.option(a, "Bounds"));
            testCase.verifyEmpty(testCase.option(a, "MaxSteps"));
            % The two runs of the button are as before.
            testCase.verifyEqual(cellfun(@(c) testCase.option(c, "Direction"), r.BranchCalls), [1 -1]);
            testCase.verifyEqual(testCase.option(r.BranchCalls{2}, "Bounds"), [-1 0]);
        end

        function whatWasTypedComesBackAndTypedStepsStay(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            r.setBounds([-3 3]);
            r.setDirection(-1);
            r.setSteps(7);
            testCase.diagram(st);
            a = r.options();
            testCase.verifyEqual(testCase.option(a, "Bounds"), [-3 3]);
            testCase.verifyEqual(testCase.option(a, "Direction"), -1);
            testCase.verifyEqual(testCase.option(a, "MaxSteps"), 7);
            testCase.verifyEqual(cellfun(@(c) testCase.option(c, "MaxSteps"), r.BranchCalls), [7 7]);
        end

        function aCancelledDiagramKeepsTheBoxes(testCase)
            n = 120;
            eq = "v" + (2:n) + "'=v" + (1:n-1) + "-v" + (2:n);
            st = testCase.open("par a=1" + newline + "v1'=a-v1" + newline + strjoin(eq, newline) ...
                + newline + "init " + strjoin("v" + (1:n) + "=1", ",") + newline + "done" + newline);
            r = st.Runner;
            r.setBounds([-2 2]);
            testCase.range(st, -1e6, 1e6);
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Busy);
            r.cancel();
            testCase.assertTrue(r.waitRun(60));
            testCase.verifyEqual(testCase.option(r.options(), "Bounds"), [-2 2]);
        end

        function theCycleFromTheHopfPointOfADiagramIsFollowed(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.diagram(st);
            r = st.Runner;
            [k, j] = testCase.newest(r, "H");
            r.pickSpecial(k, j);
            r.setType("LC");
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{end};
            testCase.verifyEqual(br.Type, "LC");
            testCase.verifyGreaterThan(numel(br.Alpha), 10);
            testCase.verifyFalse(contains(st.Status, "direction is ignored"), st.Status);
        end
        function theNewestBranchWinsAClickOnTheBranchPoint(testCase)
            st = testCase.open(testCase.Pitchfork);
            testCase.diagram(st);
            r = st.Runner;
            [k, j] = testCase.newest(r, "BP");
            r.pickSpecial(k, j);
            r.start();
            testCase.assertTrue(r.waitRun(60));
            testCase.verifySubstring(st.Status, "1 points, stop Bounds");
            testCase.verifyTrue(endsWith(st.Status, ...
                "The branch leaves From and To (-2 to 0) at its start: run it again with a wider range."), ...
                st.Status);
            testCase.range(st, -1, 1);
            testCase.diagram(st);
            made = numel(r.Branches);
            r.clickDiagram(0, 0);
            r.start();
            testCase.assertTrue(r.waitRun(60));
            new = r.Branches(made + 1:end);
            testCase.verifyTrue(any(cellfun(@(b) max(abs(b.U(:))) > 0.1, new)), st.Status);
        end

        function aStartOutsideFromAndToIsSaid(testCase)
            st = testCase.open(testCase.One);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([2 3]);
            r.start();
            testCase.assertTrue(r.waitRun(60));
            testCase.assertNumElements(r.Branches{end}.Alpha, 1, st.Status);
            testCase.verifyTrue(endsWith(st.Status, ...
                "The start a = 1 lies outside From and To (2 to 3)."), st.Status);
        end
        function aCycleThatLeavesTheRangeAtOnceSaysWhy(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.range(st, -2, 0);
            testCase.diagram(st);
            r = st.Runner;
            [k, j] = testCase.newest(r, "H");
            r.pickSpecial(k, j);
            r.setType("LC");
            r.setBounds([-2 0]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNumElements(r.Branches{end}.Alpha, 1, st.Status);
            testCase.verifySubstring(st.Status, "leaves From and To (-2 to 0) at its start");
        end
        function aPointOfACycleGivesPeriodExtremaAndStability(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.range(st, -1, 0.5);
            testCase.diagram(st);
            r = st.Runner;
            [k, j] = testCase.newest(r, "H");
            r.pickSpecial(k, j);
            r.setType("LC");
            r.start();
            testCase.assertTrue(r.waitRun(90));
            br = r.Branches{end};
            testCase.assertEqual(br.Type, "LC");
            i = numel(br.Alpha);
            r.pickPoint(numel(r.Branches), i);
            a = sqrt(br.Alpha(i));
            said = sprintf("mu = %.6g. Period %.6g, x from %.4g to %.4g, stable.", ...
                br.Alpha(i), br.Period(i), -a, a);
            testCase.verifySubstring(st.Status, "Period 6.283");
            testCase.verifySubstring(st.Status, ", stable.");
            testCase.verifySubstring(st.Status, "x from -0.");
            testCase.verifySubstring(st.Status, ...
                sprintf("Point %d of the cycle branch: the start of a HOM run (give Free 2).", i));
            testCase.log(st.Status + " | exact radius gives " + said);
        end
    end
end
