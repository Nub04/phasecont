classdef StudioEnsembleTest < matlab.unittest.TestCase
    % Tests the Ensemble panel of phasecont.app.Studio (M6): a run from the
    % panel equals phasecont.ensemble on the same start states bit for bit,
    % the end states and the trajectories are drawn in the plane, the summary
    % table counts the members by status, Cancel leaves no result, the one
    % Busy flag keeps the Run panel from starting meanwhile, and the options
    % that have no default are refused with the API's own errors. The windows
    % are hidden and every ensemble runs on the CPU.

    properties (Constant)
        Sink = "par a=1, b=2" + newline + "x'=-a*x" + newline + "y'=-b*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Slow = "par d=0.001" + newline + "x'=y" + newline + "y'=-sin(x)-d*y" + newline + ...
            "init x=1,y=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Logistic = "x(t+1)=a*x*(1-x)" + newline + "par a=3.2" + newline + ...
            "init x=0.3" + newline + "@ xlo=0, xhi=1" + newline + "done" + newline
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
        function [st, e, m] = makeStudio(testCase, src)
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            e = st.Ensembler;
            testCase.assertClass(e, "phasecont.app.EnsemblePanel");
        end

        function fillSink(~, e)
            e.setGrid(4);
            e.setT(3);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
        end
    end

    methods (Test)
        function aRunEqualsTheBlockingCallOnTheGridOfTheWindow(testCase)
            [st, e, m] = testCase.makeStudio(testCase.Sink);
            testCase.fillSink(e);
            e.start();
            testCase.verifyTrue(e.waitRun(60));
            testCase.verifyFalse(st.Busy);
            g = linspace(-2, 2, 4);
            [X, Y] = ndgrid(g, g);
            x0 = [X(:).'; Y(:).'];
            ref = phasecont.ensemble(m, x0, st.Plane.Params, [0 3], Precision = "double", ...
                Rtol = 1e-8, Atol = 1e-10, Backend = "cpu");
            testCase.verifyEqual(e.X0, x0);
            testCase.verifyTrue(isequaln(e.Result.States, ref.States));
            testCase.verifyTrue(isequaln(e.Result.Status, ref.Status));
            testCase.verifyEqual(e.Members, 16);
        end

        function theEnsembleAndFitPanelsSitBesideThePlaneInAWideWindow(testCase)
            [st, ~, ~] = testCase.makeStudio(testCase.Sink);
            fixtures.resizeStudio(st, 1920, 1080);
            testCase.verifyEqual(st.LayoutMode, "wide");
            fig = getpixelposition(st.Figure);
            for name = ["Ensemble" "Fit"]
                st.show(name);
                % The tab itself has no made position; its group has one.
                fixtures.waitForPlaced(st.Panels.Plane, st.Panels.(name).Parent);
                ax = getpixelposition(st.Panels.Plane, true);
                p = getpixelposition(st.Panels.(name), true);
                testCase.verifyGreaterThan(p(3), 150, name + " panel is too narrow");
                testCase.verifyGreaterThan(p(4), 100, name + " panel is too short");
                testCase.verifyGreaterThanOrEqual(p(1), ax(1) + ax(3) - 1, ...
                    name + " panel overlaps the plane panel");
                testCase.verifyLessThanOrEqual(p(1) + p(3), fig(3) + 1, ...
                    name + " panel leaves the window");
            end
        end

        function theEndStatesAreDrawnInThePlaneAndSummarized(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Sink);
            testCase.fillSink(e);
            e.start();
            testCase.assertTrue(e.waitRun(60));
            ax = st.Plane.Axes;
            h = findobj(ax, "Tag", "pc-ensemble-end");
            testCase.assertNumElements(h, 1);
            testCase.verifyNumElements(h.XData, 16);
            testCase.verifyEqual(h.XData(:), e.Result.Final(1, :).');
            testCase.verifyEqual(e.Summary(:, 1:2), {'ok', 16});
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-ens-table").Data{1, 1}), "ok");
            testCase.verifySubstring(st.Status, "16 members");
            testCase.verifySubstring(st.Status, "double precision");
            e.clearMarks();
            testCase.verifyEmpty(findobj(ax, "-regexp", "Tag", "^pc-ensemble-"));
            testCase.verifyEmpty(e.Result);
        end

        function trajectoriesAreOneLineWithBreaks(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Sink);
            testCase.fillSink(e);
            e.setSamples(5);
            e.setShow("Trajectories");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            h = findobj(st.Plane.Axes, "Tag", "pc-ensemble-traj");
            testCase.assertNumElements(h, 1);
            % The start, 5 output times and a break for each of the 16 members.
            testCase.verifyNumElements(h.XData, 16 * 7);
            testCase.verifyEqual(nnz(isnan(h.XData)), 16);
            testCase.verifyEqual(size(e.Result.States, 2), 5);
            e.setShow("End states");
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-traj"));
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"));
        end

        function cancelLeavesNoResultAndFreesTheRun(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Slow);
            e.setGrid(40);
            e.setT(2e4);
            e.setPrecision("double");
            e.setDt(1e-4);
            e.setBackend("cpu");
            before = numel(timerfindall);
            e.start();
            testCase.verifyEqual(numel(timerfindall), before + 1);
            id = e.engineIds();
            testCase.verifyNotEmpty(id);
            e.cancel();
            testCase.verifyTrue(e.waitRun(60));
            testCase.verifyEmpty(e.Result);
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(numel(timerfindall), before);
            testCase.verifySubstring(st.Status, "cancelled");
            testCase.verifyError(@() phasecont.internal.gateway("ens_poll", id), ...
                "phasecont:engine:badHandle");
        end

        function oneBusyFlagKeepsTheRunPanelOut(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Slow);
            st.Plane.selectPoint(1);
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-start").Enable), "on");
            e.setGrid(40);
            e.setT(2e4);
            e.setPrecision("double");
            e.setDt(1e-4);
            e.setBackend("cpu");
            e.start();
            testCase.addTeardown(@() e.cancel());
            testCase.verifyError(@() st.Runner.start(), "phasecont:app:busy");
            testCase.verifyError(@() e.start(), "phasecont:app:busy");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-start").Enable), "off");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-ens-cancel").Enable), "on");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-ens-start").Enable), "off");
            e.cancel();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-start").Enable), "on");
        end

        function optionsWithoutDefaultsAreRefused(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Sink);
            % The panel opens with usual values; empty them first.
            e.setT(""); e.setPrecision(""); e.setRtol(""); e.setAtol("");
            testCase.verifyError(@() e.start(), "phasecont:app:badOption");   % no T
            e.setT(3);
            testCase.verifyError(@() e.start(), "phasecont:ensemble:missingPrecision");
            e.setPrecision("double");
            testCase.verifyError(@() e.start(), "phasecont:ensemble:missingMethod");
            e.setRtol(1e-8);
            testCase.verifyError(@() e.start(), "phasecont:ensemble:missingTolerance");
            e.setAtol(1e-10);
            e.setBackend("cpu");
            e.setGrid(0);
            testCase.verifyError(@() e.start(), "phasecont:app:badOption");
            e.setGrid(2);
            e.setSamples(-1);
            testCase.verifyError(@() e.start(), "phasecont:app:badOption");
            testCase.verifyFalse(st.Busy);
            testCase.verifyFalse(e.Busy);
            % The same refusals come to the status line from the button.
            e.setSamples("");
            e.setPrecision("");
            b = findobj(st.Figure, "Tag", "pc-ens-start");
            b.ButtonPushedFcn(b, []);
            testCase.verifySubstring(st.Status, "Precision is required");
        end

        function moreTakesTheOtherOptions(testCase)
            [~, e, m] = testCase.makeStudio(testCase.Sink);
            testCase.fillSink(e);
            e.setGrid(2);
            e.setMore("Hmax = 0.1");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            ref = phasecont.ensemble(m, [-2 2 -2 2; -2 -2 2 2], [1; 2], [0 3], Precision = "double", ...
                Rtol = 1e-8, Atol = 1e-10, Backend = "cpu", Hmax = 0.1);
            testCase.verifyTrue(isequaln(e.Result.States, ref.States));
        end

        function aMapWithOneVariableIteratesAGridOfStarts(testCase)
            [st, e, m] = testCase.makeStudio(testCase.Logistic);
            e.setGrid(5);
            e.setT(30);
            e.setPrecision("double");
            e.setBackend("cpu");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            w = st.Plane.Window;
            x0 = linspace(w(1), w(2), 5);
            ref = phasecont.ensemble(m, x0, st.Plane.Params, [0 30], Precision = "double", Backend = "cpu");
            testCase.verifyTrue(isequaln(e.Result.States, ref.States));
        end

        function singlePrecisionIsLabeledAsScreening(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Sink);
            testCase.fillSink(e);
            e.setPrecision("single");
            e.setRtol(1e-4);
            e.setAtol(1e-6);
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyTrue(e.Result.Label.SinglePrecision);
            testCase.verifySubstring(st.Status, "Single precision is for screening");
        end

        function devicesListsTheEngineDevices(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Sink);
            t = e.devices();
            testCase.verifyTrue(any(t.Backend == "cpu"));
            testCase.verifySubstring(st.Status, "cpu:0");
        end

        function deletingTheWindowMidRunFreesTheEngineRun(testCase)
            [st, e, ~] = testCase.makeStudio(testCase.Slow);
            e.setGrid(40);
            e.setT(2e4);
            e.setPrecision("double");
            e.setDt(1e-4);
            e.setBackend("cpu");
            e.start();
            id = e.engineIds();
            before = numel(timerfindall);
            delete(st);
            testCase.verifyEqual(numel(timerfindall), before - 1);
            testCase.verifyError(@() phasecont.internal.gateway("ens_poll", id), ...
                "phasecont:engine:badHandle");
        end
    end
end
