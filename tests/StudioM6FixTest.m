classdef StudioM6FixTest < matlab.unittest.TestCase
    % Tests the fixes after the M6 verification of phasecont.app.Studio: the
    % ensemble marks and the fit overlay follow the axes of the plane and are
    % dropped when the parameters, the model or the items change; Grid = 1
    % starts at the window centre; the table names the plane variables;
    % the generated script silences the ignored-option warning and says
    % which parts equal to rounding; Studio calls that read or change the
    % state of a busy window are refused with phasecont:app:busy; and the
    % class help of phasecont.Run covers ensembles. The windows are hidden
    % and every ensemble runs on the CPU.

    properties (Constant)
        Sink = "par a=1, b=2" + newline + "x'=-a*x" + newline + "y'=-b*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Sink3 = "par a=1, b=2, c=3" + newline + "x'=-a*x" + newline + "y'=-b*y" + newline + ...
            "z'=-c*z" + newline + "init x=0.7,y=1,z=1" + newline + "done" + newline
        Slow = "par d=0.001" + newline + "x'=y" + newline + "y'=-sin(x)-d*y" + newline + ...
            "init x=1,y=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Hidden = "par a=1, c=1" + newline + "x'=-a*x" + newline + "y'=-c*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-0.5, xhi=1.5, ylo=-0.5, yhi=1.5" + newline + "done" + newline
        FitOptions = "T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, " + ...
            "GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100"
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
        function [st, m] = makeStudio(testCase, src)
            if isa(src, "phasecont.Model")
                m = src;
            else
                m = phasecont.Model.fromSource(src);
            end
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end

        function fillSink(~, e)
            e.setGrid(4);
            e.setT(3);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
        end

        function slowEnsemble(~, e)
            e.setGrid(40);
            e.setT(2e4);
            e.setPrecision("double");
            e.setDt(1e-4);
            e.setBackend("cpu");
            e.setMore("MaxSteps = 1e9");
        end

        function runEnsemble(testCase, e)
            e.start();
            testCase.assertTrue(e.waitRun(60));
        end

        function fitted(testCase, st)
            % A finished fit of the Hidden model on closed-form data.
            f = st.Fitter;
            t = (0.5:0.5:3).';
            D = [t exp(-0.5 * t) exp(-2 * t)];
            assignin("base", "pcM6FixData", D);
            testCase.addTeardown(@() evalin("base", "clear pcM6FixData"));
            f.setData("pcM6FixData");
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setX0([1 1]);
            f.setOptions(testCase.FitOptions);
            f.run();
        end
    end

    methods (Test)
        function theEnsembleMarksFollowTheAxes(testCase)
            [st, ~] = testCase.makeStudio(testCase.Sink);
            e = st.Ensembler;
            testCase.fillSink(e);
            testCase.runEnsemble(e);
            F = e.Result.Final;
            h = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.verifyEqual(h.XData(:), F(1, :).');
            st.Plane.setAxes("y", "x");
            h = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.XData(:), F(2, :).');
            testCase.verifyEqual(h.YData(:), F(1, :).');
            testCase.verifyNotEmpty(e.Result);
            testCase.verifySubstring(st.Status, "ensemble marks");
            tbl = findobj(st.Figure, "Tag", "pc-ens-table");
            testCase.verifyEqual(string(tbl.ColumnName(3:4)).', ["Mean y" "Mean x"]);
            testCase.verifyEqual(e.Summary{1, 3}, mean(F(2, :)));
            testCase.verifyEqual(e.Summary{1, 4}, mean(F(1, :)));
        end

        function theEnsembleMarksAreDroppedByAParameterChangeAndClear(testCase)
            [st, ~] = testCase.makeStudio(testCase.Sink);
            e = st.Ensembler;
            testCase.fillSink(e);
            testCase.runEnsemble(e);
            ax = st.Plane.Axes;
            testCase.assertNotEmpty(findobj(ax, "Tag", "pc-ensemble-end"));
            st.Plane.setParameter("a", 1.5);
            testCase.verifyEmpty(findobj(ax, "-regexp", "Tag", "^pc-ensemble-"));
            testCase.verifyEmpty(e.Result);
            testCase.verifyEmpty(e.Summary);
            testCase.verifySubstring(st.Status, "ensemble");
            testCase.verifySubstring(st.Status, "old values");
            tbl = findobj(st.Figure, "Tag", "pc-ens-table");
            testCase.verifyEmpty(tbl.Data);
            % Clear on the plane does the same.
            testCase.runEnsemble(e);
            testCase.assertNotEmpty(findobj(ax, "Tag", "pc-ensemble-end"));
            st.Plane.clear();
            testCase.verifyEmpty(findobj(ax, "-regexp", "Tag", "^pc-ensemble-"));
            testCase.verifyEmpty(e.Result);
            testCase.verifySubstring(st.Status, "ensemble");
            % A slice change keeps the marks (the plotted coordinates did not move).
            testCase.runEnsemble(e);
            st.Plane.setSlice("x", 0.5);
            testCase.verifyNotEmpty(findobj(ax, "Tag", "pc-ensemble-end"));
        end

        function aNewModelDropsTheEnsembleMarksAndSaysSo(testCase)
            [st, ~] = testCase.makeStudio(testCase.Sink);
            e = st.Ensembler;
            testCase.fillSink(e);
            testCase.runEnsemble(e);
            m2 = phasecont.Model.fromSource(testCase.Slow);
            testCase.addTeardown(@() delete(m2));
            st.openModel(m2);
            testCase.verifyEmpty(findobj(st.Plane.Axes, "-regexp", "Tag", "^pc-ensemble-"));
            testCase.verifyEmpty(st.Ensembler.Result);
            testCase.verifySubstring(st.Status, "ensemble");
        end

        function theFitOverlayFollowsTheAxesAndIsDropped(testCase)
            [st, ~] = testCase.makeStudio(testCase.Hidden);
            testCase.fitted(st);
            f = st.Fitter;
            ax = st.Plane.Axes;
            O = f.Overlay;
            c = findobj(ax, "Tag", "pc-fit-curve");
            testCase.assertNumElements(c, 1);
            testCase.verifyEqual(c.XData(:), O(1, :).');
            st.Plane.setAxes("y", "x");
            c = findobj(ax, "Tag", "pc-fit-curve");
            testCase.assertNumElements(c, 1);
            testCase.verifyEqual(c.XData(:), O(2, :).');
            testCase.verifyEqual(c.YData(:), O(1, :).');
            d = findobj(ax, "Tag", "pc-fit-data");
            testCase.assertNumElements(d, 1);
            testCase.verifyEqual(d.XData(:), f.Data(:, 3));
            testCase.verifySubstring(st.Status, "fit");
            % A parameter change drops the overlay and the table.
            st.Plane.setParameter("a", 0.7);
            testCase.verifyEmpty(findobj(ax, "-regexp", "Tag", "^pc-fit-"));
            testCase.verifyEmpty(f.Result);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-fit-table").Data);
            testCase.verifySubstring(st.Status, "fit");
            % So does Clear.
            testCase.fitted(st);
            testCase.assertNotEmpty(findobj(ax, "Tag", "pc-fit-curve"));
            st.Plane.clear();
            testCase.verifyEmpty(findobj(ax, "-regexp", "Tag", "^pc-fit-"));
            testCase.verifyEmpty(f.Result);
            testCase.verifySubstring(st.Status, "fit");
        end

        function aNewModelDropsTheFitOverlayAndSaysSo(testCase)
            [st, ~] = testCase.makeStudio(testCase.Hidden);
            testCase.fitted(st);
            m2 = phasecont.Model.fromSource(testCase.Sink);
            testCase.addTeardown(@() delete(m2));
            st.openModel(m2);
            testCase.verifyEmpty(findobj(st.Plane.Axes, "-regexp", "Tag", "^pc-fit-"));
            testCase.verifyEmpty(st.Fitter.Result);
            testCase.verifySubstring(st.Status, "fit");
        end

        function gridOneStartsAtTheCentreOfTheWindow(testCase)
            [st, ~] = testCase.makeStudio(testCase.Sink);
            e = st.Ensembler;
            testCase.fillSink(e);
            st.Plane.setWindow([0 2 0 4]);
            e.setGrid(1);
            testCase.runEnsemble(e);
            testCase.verifyEqual(e.X0, [1; 2]);
            testCase.verifyEqual(e.Members, 1);
        end

        function theTableNamesThePlaneVariablesOnOtherAxesAndASlice(testCase)
            [st, m] = testCase.makeStudio(testCase.Sink3);
            e = st.Ensembler;
            st.Plane.setAxes("z", "y");
            st.Plane.setSlice("x", 0.7);
            st.Plane.setWindow([0 2 0 2]);
            e.setGrid(2);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-10);
            e.setAtol(1e-12);
            e.setBackend("cpu");
            testCase.runEnsemble(e);
            tbl = findobj(st.Figure, "Tag", "pc-ens-table");
            testCase.verifyEqual(string(tbl.ColumnName(3:4)).', ["Mean z" "Mean y"]);
            % Independent reference: the model is linear and decoupled.
            testCase.verifyEqual(e.X0, [0.7 0.7 0.7 0.7; 0 0 2 2; 0 2 0 2]);
            rates = [1; 2; 3];
            ref = e.X0 .* exp(-rates);
            testCase.verifyEqual(e.Result.Final, ref, AbsTol = 1e-8);
            testCase.verifyEqual(e.Summary{1, 3}, mean(ref(3, :)), AbsTol = 1e-8);
            testCase.verifyEqual(e.Summary{1, 4}, mean(ref(2, :)), AbsTol = 1e-8);
            testCase.verifyEqual(numel(m.Variables), 3);
        end

        function membersThatStoppedHaveNoMeanAndShowADash(testCase)
            [st, ~] = testCase.makeStudio(testCase.Slow);
            e = st.Ensembler;
            e.setGrid(3);
            e.setT(100);
            e.setPrecision("double");
            e.setDt(1e-4);
            e.setBackend("cpu");
            e.setMore("MaxSteps = 5");
            testCase.runEnsemble(e);
            rows = e.Summary;
            testCase.assertNotEmpty(rows);
            stopped = rows(~strcmp(rows(:, 1), 'ok'), :);
            testCase.assertNotEmpty(stopped);
            for k = 1:size(stopped, 1)
                testCase.verifyEqual(stopped{k, 3}, '-');
                testCase.verifyEqual(stopped{k, 4}, '-');
            end
        end

        function theSamplesLabelHasRoomForItsText(testCase)
            [st, ~] = testCase.makeStudio(testCase.Sink);
            lab = findobj(st.Figure, "Type", "uilabel", "Text", "Samples");
            testCase.assertNumElements(lab, 1);
            g = lab.Parent;
            w = g.ColumnWidth{lab.Layout.Column};
            testCase.verifyGreaterThanOrEqual(w, 52);
        end

        function callsThatReadOrChangeTheWindowAreRefusedWhileBusy(testCase)
            [st, ~] = testCase.makeStudio(testCase.Slow);
            e = st.Ensembler;
            testCase.slowEnsemble(e);
            e.start();
            testCase.addTeardown(@() e.cancel());
            file = fullfile(tempname + ".tex");
            sess = fullfile(tempname + ".pcsession.json");
            testCase.verifyError(@() st.exportLatex(file, Model = true, Digits = 4), "phasecont:app:busy");
            testCase.verifyError(@() st.replaySession(sess), "phasecont:app:busy");
            testCase.verifyError(@() st.scriptText(), "phasecont:app:busy");
            testCase.verifyError(@() st.saveSession(sess), "phasecont:app:busy");
            testCase.verifyError(@() st.Plane.setParameter("d", 0.2), "phasecont:app:busy");
            testCase.verifyEqual(st.Plane.Params, 0.001);
            testCase.verifyFalse(isfile(file));
            testCase.verifyFalse(isfile(sess));
            e.cancel();
            testCase.assertTrue(e.waitRun(60));
            % Idle again: the same calls work.
            st.Plane.setParameter("d", 0.2);
            testCase.verifyEqual(st.Plane.Params, 0.2);
            testCase.verifyNotEmpty(st.scriptText());
        end

        function theScriptSilencesTheIgnoredOptionWarningAndSaysEquilibriaEqualToRounding(testCase)
            src = "par a=1" + newline + "x'=-a*x" + newline + "y'=-y" + newline + ...
                "init x=1,y=1" + newline + "@ total=5, meth=rk4, dt=0.1" + newline + "done" + newline;
            [st, ~] = testCase.makeStudio(src);
            st.Plane.addTrajectory(0.5, 0.5);
            st.Plane.findEquilibrium(0.2, 0.2);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "phasecont:simulate:ignoredOption");
            testCase.verifySubstring(txt, "phasecont:simulate:stoppedEarly");
            testCase.verifySubstring(lower(txt), "equal to rounding");
            % The head of the class help says the same.
            h = help("phasecont.app.StudioScript");
            testCase.verifySubstring(lower(string(h)), "equal to rounding");
        end

        function aCancelledBranchIsWrittenAsAComment(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            [st, ~] = testCase.makeStudio(m);
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(50000000);
            % No step of the timer between the start and the cancel.
            r.FirstTick = 1000;
            r.start();
            % Cancel at once, so that a fast machine does not reach MaxSteps first
            % (CI run 50751292802, macOS arm).
            r.cancel();
            testCase.assertTrue(r.waitRun(60));
            testCase.assertEqual(r.Branches{1}.Stop, "Cancelled", ...
                "the run ended before the cancel reached it");
            txt = st.scriptText();
            lines = strtrim(splitlines(txt));
            call = lines(contains(lines, "phasecont.continuation("));
            testCase.assertNotEmpty(call);
            testCase.verifyTrue(all(startsWith(call, "%")));
            testCase.verifySubstring(lower(txt), "cancelled");
            % The script still runs and leaves the entry empty.
            testCase.applyFixture(fixtures.HiddenFigures);
            out = StudioScriptTest.evalText(txt);
            testCase.addTeardown(@() delete(out.m));
            testCase.verifyEmpty(out.branches{1});
        end

        function theRunClassHelpCoversEnsembles(testCase)
            h = string(help("phasecont.Run"));
            testCase.verifyTrue(contains(h, "ensemble"));
            kind = regexp(h, "Kind {2,}[^\n]*", "match", "once");
            testCase.verifySubstring(kind, "continuation");
            testCase.verifySubstring(kind, "ensemble");
            testCase.verifySubstring(h, "EnsembleResult");
        end

        function theLatexButtonsAreLabeledApart(testCase)
            [st, ~] = testCase.makeStudio(testCase.Sink);
            b = findobj(st.Panels.LaTeX, "Type", "uibutton");
            texts = string({b.Text});
            ins = texts(startsWith(texts, "Insert"));
            testCase.verifyEqual(numel(texts), numel(unique(texts)), "two buttons share a label");
            testCase.verifyGreaterThanOrEqual(numel(ins), 5);
        end

        function theSpecListsTheFixedChoicesOfTheEnsembleAndTheFit(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            spec = string(fileread(fullfile(root, "docs", "SPEC.md")));
            i = strfind(spec, "**M6: sessions, LaTeX, ensembles, fits and scripts.**");
            testCase.assertNotEmpty(i);
            tail = extractAfter(spec, i(1));
            owner = regexp(tail, "- Owner items[^\n]*", "match", "once");
            testCase.assertNotEmpty(owner);
            testCase.verifySubstring(owner, "start time of an ensemble is 0");
            testCase.verifySubstring(owner, "Precision ""double"" and Backend ""cpu""");
            testCase.verifySubstring(owner, "Grid = 1");
            testCase.verifySubstring(owner, "phasecont:app:busy");
        end
    end
end
