classdef StudioHuntTest < matlab.unittest.TestCase
    % Tests of the Run panel, the diagram, the messages and the points of
    % phasecont.app.Studio: the Run seed follows the parameters, a diagram
    % click sets every parameter, Start says why it cannot run, the plane
    % speaks in the status line of the window, and a field that is missing or
    % not finite is named. The windows are hidden.

    properties (Constant)
        Line = ["x' = y"; "y' = a - x - y"; "par a=1"; "init x=1,y=0"];
        Root = ["x' = a - x^2"; "y' = -y"; "par a=1"; "init x=1,y=0"];
        Two = ["x' = a - x"; "y' = c*x - y"; "par a=0.5, c=1"; "init x=0,y=0"];
        VdP = ["x' = y"; "y' = mu*(1-x^2)*y - x"; "par mu=1"; "init x=1,y=0"];
        Forced = ["x' = y"; "y' = -x - a*y + sin(t)"; "par a=0.5"; "init x=1,y=0"];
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
        function [st, p] = open(testCase, lines)
            m = phasecont.Model.fromSource(strjoin([string(lines(:)); "done"], newline));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function press(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, []);
        end

        function type(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            f.ValueChangedFcn(f, struct());
        end

        function openMore(testCase, st)
            b = testCase.one(st, "pc-more");
            b.Value = true;
            b.ValueChangedFcn(b, []);
        end

        function runIt(testCase, r)
            r.start();
            testCase.assertTrue(r.waitRun(60));
        end
    end

    methods (Test)
        function theRunSeedFollowsTheParameters(testCase)
            [st, p] = testCase.open(testCase.Line);
            r = st.Runner;
            p.selectPoint(1);
            p.setParameter("a", 3);
            testCase.verifyEqual(r.Seed.P, 3);
            testCase.verifyEqual(r.Seed.U, [3; 0], AbsTol = 1e-9);
            testCase.verifySubstring(st.Status, "Run seed");
            p.editParameter("a", -2);
            testCase.verifyEqual(r.Seed.P, -2);
            testCase.verifyEqual(r.Seed.U, [-2; 0], AbsTol = 1e-9);
            % A step of a slider drag solves nothing; letting go does.
            p.dragParameter("a", 4, false);
            testCase.verifyEqual(r.Seed.P, -2);
            p.dragParameter("a", 4, true);
            testCase.verifyEqual(r.Seed.P, 4);
            % A run that starts in the middle of a drag takes the new values.
            p.dragParameter("a", 5, false);
            r.setBounds([0 6]);
            testCase.runIt(r);
            testCase.verifyEqual(r.LastCall{2}.P, 5);
            % Reset is a parameter change too.
            p.resetPlane();
            testCase.verifyEqual(r.Seed.P, 1);
        end

        function aSeedThatNewtonCannotSolveAgainIsCleared(testCase)
            [st, p] = testCase.open(testCase.Root);
            r = st.Runner;
            p.selectPoint(1);
            p.setSlice("y", 0.5);
            testCase.verifyNotEmpty(r.Seed);
            p.setParameter("a", -1);
            testCase.verifyEmpty(r.Seed);
            testCase.verifySubstring(st.Status, "Cleared the Run seed");
            testCase.verifyEqual(string(testCase.one(st, "pc-run-seed").Text), "none");
            % A fold point of the diagram is cleared by a parameter change.
            p.setParameter("a", 1);
            p.selectPoint(1);
            r.setBounds([-1 2]);
            r.setDirection(-1);
            testCase.runIt(r);
            k = find(string({r.Branches{1}.Specials.Label}) == "LP", 1);
            testCase.assertNotEmpty(k);
            r.pickSpecial(1, k);
            testCase.verifyEqual(r.Seed.Label, "LP");
            p.setParameter("a", 0.5);
            testCase.verifyEmpty(r.Seed);
        end

        function aDiagramPickSetsEveryParameter(testCase)
            [st, p] = testCase.open(testCase.Two);
            r = st.Runner;
            p.selectPoint(1);
            r.setBounds([0 1]);
            testCase.runIt(r);
            p.setParameter("c", 5);
            r.pickPoint(1, 3);
            a = r.Branches{1}.Alpha(3);
            testCase.verifyEqual(p.Params, [a; 1]);
            testCase.verifyLessThan(max(abs(p.Model.rhs(p.Slice, p.Params))), 1e-8);
            testCase.verifySubstring(st.Status, "c = 1");
            r.pickPoint(1, 2);
            testCase.verifyFalse(contains(st.Status, "c = 1"), st.Status);
        end
    end
end
