classdef EaseFromRunTest < matlab.unittest.TestCase
    % The button From run of the Run tab starts a cycle branch from the last
    % forward run of the plane. The windows are hidden.

    properties (Constant)
        % The cycle for mu > 0 is the circle of radius sqrt(mu), period 2 pi.
        Hopf = "par mu=1" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline ...
            + "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=2, y=0" + newline + "done" + newline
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

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            testCase.assertEqual(string(b.Enable), "on", tag);
            b.ButtonPushedFcn(b, struct());
        end
    end

    methods (Test)
        function theLastRunGivesTheCycleBranch(testCase)
            st = testCase.open(testCase.Hopf);
            st.Plane.clickAt(2, 0);
            testCase.push(st, "pc-run-from-run");
            r = st.Runner;
            testCase.verifyEqual(string(testCase.one(st, "pc-run-type").Value), "LC");
            testCase.verifySubstring(string(testCase.one(st, "pc-run-seed").Text), "the last run");
            testCase.verifySubstring(st.Status, "press Start");
            r.setBounds([0.3 2]);
            r.setSteps(20);
            testCase.push(st, "pc-run-start");
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNumElements(r.Branches, 1);
            br = r.Branches{1};
            testCase.verifyEqual(br.Type, "LC");
            testCase.verifyEqual(br.Period, 2 * pi * ones(numel(br.Period), 1), "RelTol", 1e-5);
            [~, x] = br.cycle(1);
            testCase.verifyEqual(max(x(:, 1)), sqrt(br.Alpha(1)), "RelTol", 1e-4);
            testCase.verifySubstring(st.Status, "Period T = 6.283");
        end

        function theScriptRepeatsTheRunAndTheBranch(testCase)
            st = testCase.open(testCase.Hopf);
            st.Plane.clickAt(2, 0);
            testCase.push(st, "pc-run-from-run");
            st.Runner.setSteps(5);
            testCase.push(st, "pc-run-start");
            testCase.assertTrue(st.Runner.waitRun(90));
            txt = st.scriptText();
            testCase.verifySubstring(txt, "lastRun1 = phasecont.simulate(m, ");
            testCase.verifySubstring(txt, "phasecont.continuation(m, lastRun1, ");
            saved = get(groot, "defaultFigureVisible");
            set(groot, "defaultFigureVisible", "off");
            testCase.addTeardown(@() set(groot, "defaultFigureVisible", saved));
            testCase.addTeardown(@() close("all", "force"));
            s = warning("off", "phasecont:continuation:detectedPeriod");
            testCase.addTeardown(@() warning(s));
            testCase.applyFixture(fixtures.HiddenFigures);
            got = runScript(txt);
            testCase.verifyEqual(got{1}.Alpha, st.Runner.Branches{1}.Alpha);
        end

        function withoutAForwardRunItSaysWhatToDo(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.push(st, "pc-run-from-run");
            testCase.verifySubstring(st.Status, "no run yet");
            st.Plane.setDirection("Backward");
            st.Plane.clickAt(0.5, 0);
            testCase.push(st, "pc-run-from-run");
            testCase.verifySubstring(st.Status, "forward run");
            % With Both the forward run is taken.
            st.Plane.setDirection("Both");
            st.Plane.clickAt(2, 0);
            testCase.push(st, "pc-run-from-run");
            testCase.verifySubstring(string(testCase.one(st, "pc-run-seed").Text), "t from 0 to");
        end

        function aRunOfOtherParameterValuesIsRefused(testCase)
            st = testCase.open(testCase.Hopf);
            st.Plane.clickAt(2, 0);
            testCase.push(st, "pc-run-from-run");
            st.Plane.setParameter("mu", 0.5);
            testCase.verifyEqual(string(testCase.one(st, "pc-run-seed").Text), "none");
            % setParameter removes the runs, so there is none to start from.
            testCase.push(st, "pc-run-from-run");
            testCase.verifySubstring(st.Status, "no run yet");
            st.Plane.clickAt(2, 0);
            testCase.push(st, "pc-run-from-run");
            testCase.verifySubstring(string(testCase.one(st, "pc-run-seed").Text), "the last run");
        end

        function anotherSeedTakesItsPlace(testCase)
            st = testCase.open(testCase.Hopf);
            st.Plane.clickAt(2, 0);
            testCase.push(st, "pc-run-from-run");
            st.Runner.setType("EP");
            testCase.verifyFalse(contains(string(testCase.one(st, "pc-run-seed").Text), "last run"));
        end

        function mapsAndDelayModelsHaveTheButtonGreyWithTheReason(testCase)
            st = testCase.open("x(t+1)=0.5*x" + newline + "par a=1" + newline + "init x=1" + newline + "done" + newline);
            b = testCase.one(st, "pc-run-from-run");
            testCase.verifyEqual(string(b.Enable), "off");
            testCase.verifySubstring(string(b.Tooltip), "map");
            st = testCase.open("par tau=1" + newline + "x'=-delay(x,tau)" + newline + "init x=1" + newline + "done" + newline);
            b = testCase.one(st, "pc-run-from-run");
            testCase.verifyEqual(string(b.Enable), "off");
            testCase.verifySubstring(string(b.Tooltip), "delay");
        end
    end
end

function branches = runScript(txt)
% The branches that the copied script makes.
branches = {};
eval(char(txt));
end
