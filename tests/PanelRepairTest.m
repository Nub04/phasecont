classdef PanelRepairTest < matlab.unittest.TestCase
    % Tests of the Ensemble and Fit panels and of "Copy as script": the usual
    % values the boxes open with, what the panels draw and say, and what the
    % copied script writes and draws. The windows are hidden.

    properties (Constant)
        Sink = "par a=1, c=1" + newline + "x'=-a*x" + newline + "y'=-c*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Circle = "par w=1" + newline + "x'=y" + newline + "y'=-w*x" + newline + ...
            "init x=1,y=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Line = "par a=1" + newline + "x'=a*x*(1-x)" + newline + "init x=0.2" + newline + "done" + newline
        Logistic = "x(t+1)=a*x*(1-x)" + newline + "par a=3.2" + newline + ...
            "init x=0.3" + newline + "@ xlo=0, xhi=1, ylo=0, yhi=1" + newline + "done" + newline
        Delay = "x'=-delay(x,1)" + newline + "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline
        Options = "T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, " + ...
            "GradTol = 1e-8, StepTol = 1e-8, MaxIter = 200"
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
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end

        function v = box(~, st, tag)
            v = string(findobj(st.Figure, "Tag", tag).Value);
        end

        function type(~, st, tag, value)
            % What typing into a box does.
            h = findobj(st.Figure, "Tag", tag);
            h.Value = char(value);
            if ~isempty(h.ValueChangedFcn)
                h.ValueChangedFcn(h, struct());
            end
        end

        function press(~, st, tag)
            b = findobj(st.Figure, "Tag", tag);
            b.ButtonPushedFcn(b, []);
        end

        function runEnsemble(testCase, e)
            e.start();
            testCase.assertTrue(e.waitRun(60));
        end

        function data(testCase, D)
            assignin("base", "pcPanelData", D);
            testCase.addTeardown(@() evalin("base", "clear pcPanelData"));
        end

        function fitSink(testCase, st)
            % A fit of the sink on closed-form data at a = 0.5, c = 2.
            t = (0.5:0.5:3).';
            testCase.data([t exp(-0.5 * t) exp(-2 * t)]);
            f = st.Fitter;
            f.setData("pcPanelData");
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.run();
        end

        function tab = showTimeTab(testCase, st)
            % The tab of the phase line, after the Time tab was chosen.
            tab = ancestor(st.Plane.Axes, "uitab");
            time = findobj(tab.Parent, "Type", "uitab", "Title", "Time");
            tab.Parent.SelectedTab = time;
            testCase.assertNotEqual(tab.Parent.SelectedTab, tab);
        end

        function verifyLineTab(testCase, st, tab)
            % The phase line shows, and the line under the plot is its own.
            testCase.verifyEqual(tab.Parent.SelectedTab, tab);
            testCase.verifyEmpty(findobj(st.Figure, "Text", "Each variable against t."));
        end

        function out = runScript(testCase, txt)
            old = get(groot, "defaultFigureVisible");
            set(groot, "defaultFigureVisible", "off");
            testCase.addTeardown(@() set(groot, "defaultFigureVisible", old));
            before = findall(groot, "Type", "figure");
            out = StudioScriptTest.evalText(txt);
            testCase.addTeardown(@() delete(out.m));
            out.figures = setdiff(findall(groot, "Type", "figure"), before);
            testCase.addTeardown(@() delete(out.figures));
        end
    end

    methods (Test)
        % ---- the boxes open with usual values ----

        function theEnsembleBoxesOpenWithUsualValuesAndRun(testCase)
            st = testCase.makeStudio(testCase.Sink);
            testCase.verifyEqual(testCase.box(st, "pc-ens-t"), "20");
            testCase.verifyEqual(testCase.box(st, "pc-ens-precision"), "double");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "1e-6");
            testCase.verifyEqual(testCase.box(st, "pc-ens-atol"), "1e-9");
            testCase.verifyEqual(testCase.box(st, "pc-ens-dt"), "");
            testCase.press(st, "pc-ens-start");
            testCase.assertTrue(st.Ensembler.waitRun(60));
            testCase.verifyEqual(st.Ensembler.Members, 100);
            testCase.verifyEqual(st.Ensembler.Result.Job.Rtol, 1e-6);
            testCase.verifyEqual(st.Ensembler.Result.Job.TSpan, [0 20]);
        end

        function tComesFromThePlane(testCase)
            st = testCase.makeStudio(replace(testCase.Sink, "@ ", "@ total=7, "));
            testCase.verifyEqual(testCase.box(st, "pc-ens-t"), "7");
        end

        function aMapAsksForNoTolerance(testCase)
            st = testCase.makeStudio(testCase.Logistic);
            testCase.verifyEqual(testCase.box(st, "pc-ens-precision"), "double");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "");
            testCase.verifyEqual(testCase.box(st, "pc-ens-atol"), "");
        end

        function aStepOfItsOwnEmptiesTheFilledTolerances(testCase)
            st = testCase.makeStudio(testCase.Sink);
            testCase.type(st, "pc-ens-dt", "0.01");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "");
            testCase.verifyEqual(testCase.box(st, "pc-ens-atol"), "");
            testCase.type(st, "pc-ens-dt", "");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "1e-6");
            testCase.verifyEqual(testCase.box(st, "pc-ens-atol"), "1e-9");
            testCase.type(st, "pc-ens-more", "Dt = 0.02");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "");
            testCase.type(st, "pc-ens-more", "Rtol = 1e-4");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "");
            testCase.verifyEqual(testCase.box(st, "pc-ens-atol"), "1e-9");
            testCase.type(st, "pc-ens-more", "");
            % A tolerance that the user typed stays.
            testCase.type(st, "pc-ens-rtol", "1e-7");
            testCase.type(st, "pc-ens-dt", "0.01");
            testCase.verifyEqual(testCase.box(st, "pc-ens-rtol"), "1e-7");
            testCase.verifyEqual(testCase.box(st, "pc-ens-atol"), "");
        end

        function singlePrecisionSaysWhichToleranceToRaise(testCase)
            st = testCase.makeStudio(testCase.Sink);
            st.Ensembler.setPrecision("single");
            testCase.press(st, "pc-ens-start");
            testCase.verifySubstring(st.Status, "Rtol");
            testCase.verifySubstring(st.Status, "choose double");
        end

        function theFitBoxesOpenWithTheExampleOfTheHelp(testCase)
            st = testCase.makeStudio(testCase.Sink);
            testCase.verifyEqual(testCase.box(st, "pc-fit-options"), testCase.Options);
            testCase.verifyEqual(testCase.box(st, "pc-fit-x0"), "1 1");
            help1 = regexprep(string(help("phasecont.fit")), "[.\s]+", " ");
            testCase.verifySubstring(help1, "StepTol = 1e-8, MaxIter = 200)");
            testCase.fitSink(st);
            testCase.verifyEqual(st.Fitter.Result.Estimate, [0.5; 2], AbsTol = 1e-6);
        end

        function aMissingInitialValueLeavesX0Empty(testCase)
            % The model editor opens such a model: y has no start value.
            m = phasecont.Model.fromEquationsOpen(["x' = -x"; "y' = -y"], Init = struct(x = 1));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            testCase.verifyEqual(testCase.box(st, "pc-fit-x0"), "");
        end

        % ---- what the panels draw and say ----

        function trajectoriesWithoutSamplesDrawNoChords(testCase)
            st = testCase.makeStudio(testCase.Circle);
            e = st.Ensembler;
            e.setGrid(3);
            e.setShow("Trajectories");
            testCase.runEnsemble(e);
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-traj"));
            testCase.verifySubstring(st.Status, "Samples");
            e.setShow("End states");
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"));
            e.setShow("Trajectories");
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-traj"));
            testCase.verifySubstring(st.Status, "Samples");
        end

        function oneVariableSaysWhereItsMarksAre(testCase)
            st = testCase.makeStudio(testCase.Line);
            e = st.Ensembler;
            tab = testCase.showTimeTab(st);
            testCase.runEnsemble(e);
            testCase.verifyLineTab(st, tab);
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-ensemble-end"));
            testCase.verifySubstring(st.Status, "on the phase line");
            t = findobj(st.Figure, "Tag", "pc-ens-table");
            testCase.verifyEqual(string(t.ColumnName).', ["Status" "Members" "Mean x"]);
            testCase.verifyEqual(size(e.Summary, 2), 3);
        end

        function oneVariableSaysWhereItsFitIs(testCase)
            st = testCase.makeStudio(testCase.Line);
            t = (0.5:0.5:3).';
            testCase.data([t 0.2 * exp(2 * t) ./ (0.8 + 0.2 * exp(2 * t))]);
            f = st.Fitter;
            f.setData("pcPanelData");
            f.setFit("a");
            f.setObserve("x");
            tab = testCase.showTimeTab(st);
            f.run();
            testCase.verifyLineTab(st, tab);
            testCase.verifySubstring(st.Status, "on the phase line");
        end

        function theFittedCurveFollowsTheOrbit(testCase)
            st = testCase.makeStudio(testCase.Circle);
            t = (4:4:16).';
            testCase.data([t cos(t) -sin(t)]);
            f = st.Fitter;
            f.setData("pcPanelData");
            f.setFit("w");
            f.setObserve(["x" "y"]);
            f.run();
            path = findobj(st.Plane.Axes, "Tag", "pc-fit-path");
            testCase.assertNumElements(path, 1);
            x = path.XData(:);
            y = path.YData(:);
            testCase.verifyGreaterThan(numel(x), 200);
            testCase.verifyGreaterThan(min(hypot((x(1:end-1) + x(2:end)) / 2, ...
                (y(1:end-1) + y(2:end)) / 2)), 0.99);
            curve = findobj(st.Plane.Axes, "Tag", "pc-fit-curve");
            testCase.verifyEqual(string(curve.LineStyle), "none");
            testCase.verifySize(f.Overlay, [2 5]);
            f.clearOverlay();
            testCase.verifyEmpty(findobj(st.Plane.Axes, "-regexp", "Tag", "^pc-fit-"));
        end

        function useEstimatesSetsTheParametersAndKeepsTheTable(testCase)
            st = testCase.makeStudio(testCase.Sink);
            b = findobj(st.Figure, "Tag", "pc-fit-apply");
            testCase.verifyEqual(string(b.Enable), "off");
            testCase.fitSink(st);
            testCase.verifyEqual(string(b.Enable), "on");
            r = st.Fitter.Result;
            testCase.press(st, "pc-fit-apply");
            testCase.verifyEqual(st.Plane.Params, r.Estimate);
            testCase.verifySameHandle(st.Fitter.Result, r);
            testCase.verifyEqual(size(findobj(st.Figure, "Tag", "pc-fit-table").Data, 1), 2);
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-fit-curve"));
            testCase.verifySubstring(st.Status, "a = 0.5");
            st.Plane.setParameter("a", 3);
            testCase.verifyEmpty(st.Fitter.Result);
            testCase.verifyEqual(string(b.Enable), "off");
        end

        function aLargeMaxStepsStillDrawsTheFit(testCase)
            % The line of the fit takes more steps than the fit itself.
            st = testCase.makeStudio(testCase.Sink);
            st.Fitter.setOptions(testCase.Options + ", MaxSteps = 4294967295");
            testCase.fitSink(st);
            testCase.verifyEqual(st.Fitter.Result.Estimate, [0.5; 2], AbsTol = 1e-6);
            testCase.verifyNotEmpty(findobj(st.Plane.Axes, "Tag", "pc-fit-path"));
        end

        function aDelayModelIsRefusedAtOnce(testCase)
            st = testCase.makeStudio(testCase.Delay);
            testCase.press(st, "pc-ens-start");
            testCase.verifySubstring(st.Status, "press Start in the Run tab");
            testCase.verifyEqual(strfind(st.Status, "missing"), []);
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "press Start in the Run tab");
            testCase.verifyEqual(strfind(st.Status, "required"), []);
        end

        function badDataIsNamedByRowAndColumn(testCase)
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            eu = fullfile(folder, "eu.csv");
            writelines(["0,500000;0,778801;0,367879"; "1,000000;0,606531;0,135335"; ...
                "1,500000;0,472367;0,049787"], eu);
            st = testCase.makeStudio(testCase.Sink);
            f = st.Fitter;
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setData(eu);
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "comma");
            gap = fullfile(folder, "gap.csv");
            writelines(["0.5,0.7,0.3"; "1,,0.1"; "1.5,0.4,0.05"], gap);
            f.setData(gap);
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "row 2");
            testCase.verifySubstring(st.Status, "column 2");
            testCase.data([1 1 1; 2 1 1]);
            f.setData("pcPanelData");
            f.setObserve("x");
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "2 columns");
            testCase.verifySubstring(st.Status, "Observe");
        end

        function theOptionsBoxIsNamedInItsOwnError(testCase)
            st = testCase.makeStudio(testCase.Sink);
            f = st.Fitter;
            testCase.data([1 1; 2 1]);
            f.setData("pcPanelData");
            f.setFit("a");
            f.setObserve("x");
            f.setOptions(testCase.Options + ", FdStep = 1,5");
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "Options takes Name = value pairs");
            testCase.verifySubstring(st.Status, "decimal point");
            testCase.verifyEqual(strfind(st.Status, "More"), []);
        end

        function tooManySamplesNameTheBox(testCase)
            st = testCase.makeStudio(testCase.Sink);
            st.Ensembler.setSamples(1e11);
            testCase.press(st, "pc-ens-start");
            testCase.verifySubstring(st.Status, "Samples");
            testCase.verifyFalse(st.Busy);
        end

        function aFitThatCannotTellTwoApartSaysSoInTheTab(testCase)
            st = testCase.makeStudio("par a=1, b=1" + newline + "x'=-(a+b)*x" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            t = (0.25:0.25:5).';
            testCase.data([t exp(-0.5 * t)]);
            f = st.Fitter;
            f.setData("pcPanelData");
            f.setFit(["a" "b"]);
            f.setObserve("x");
            testCase.verifyWarning(@() f.run(), "phasecont:fit:notIdentifiable");
            testCase.verifySubstring(st.Status, "cannot tell a, b apart");
            testCase.verifySubstring(st.Status, "Leave one of them out of Fit");
        end

        % ---- Copy as script ----

        function aModelWithTabsIsWritten(testCase)
            src = "par" + char(9) + "a=1" + newline + "# a" + char(9) + "tab" + newline + ...
                char(9) + "x'=-a*x" + newline + "y'=-y" + newline + char(9) + newline + ...
                "init x=1,y=1" + newline + "done" + newline;
            [st, m] = testCase.makeStudio(src);
            txt = st.scriptText();
            out = testCase.runScript(txt);
            testCase.verifyEqual(out.m.Source, m.Source);
        end

        function theScriptTakesTheStepOfTheRun(testCase)
            m = phasecont.Model.fromSource("x'=-x+sin(t)" + newline + "y'=-y" + newline + ...
                "init x=0,y=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            tr = phasecont.simulate(m, [0 1], [0 10], Hmax = 0.0625);
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            session = phasecont.Session(m, {tr});
            session.save(file);
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openSession(file);
            out = testCase.runScript(st.scriptText());
            testCase.assertNumElements(out.trajectories, 1);
            testCase.verifyTrue(isequaln(out.trajectories{1}.X, tr.X));
        end

        function theScriptKeepsARunWithoutACap(testCase)
            m = phasecont.Model.fromSource("x'=-x+sin(t)" + newline + "y'=-y" + newline + ...
                "init x=0,y=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            tr = phasecont.simulate(m, [0 1], [0 10], Hmax = Inf);
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            session = phasecont.Session(m, {tr});
            session.save(file);
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openSession(file);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "Hmax = Inf");
            out = testCase.runScript(txt);
            testCase.verifyTrue(isequaln(out.trajectories{1}.X, tr.X));
        end

        function theFigureOfTheScriptHasTheWindow(testCase)
            st = testCase.makeStudio(testCase.Circle);
            st.Plane.setWindow([-3 3 -2 2]);
            st.Plane.clickAt(0.5, 0);
            out = testCase.runScript(st.scriptText());
            testCase.assertNumElements(out.figures, 1);
            ax = findobj(out.figures, "Type", "axes");
            testCase.verifyEqual([ax.XLim ax.YLim], [-3 3 -2 2]);
        end

        function aCobwebIsDrawnAsACobweb(testCase)
            st = testCase.makeStudio(testCase.Logistic);
            st.Plane.setT(20);
            st.Plane.clickAt(0.3, 0.3);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "phasecont.cobweb(");
            out = testCase.runScript(txt);
            testCase.verifyNotEmpty(findall(out.figures, "Tag", "pc-cobweb"));
            ax = findobj(out.figures, "Type", "axes");
            testCase.verifyEqual([ax.XLim ax.YLim], st.Plane.Window);
        end

        function theEquilibriaOfTheWindowAreDrawn(testCase)
            st = testCase.makeStudio("x'=x-x^3" + newline + "y'=-y" + newline + ...
                "init x=0.2,y=1" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline);
            auto = st.Plane.AutoEquilibria;
            testCase.assertNumElements(auto, 3);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "nullclines");
            out = testCase.runScript(txt);
            testCase.assertNumElements(out.figures, 1);
            marks = findobj(out.figures, "Type", "line", "Marker", "o", "LineStyle", "none", ...
                "-not", "Tag", "pc-start");
            xy = [[marks.XData]; [marks.YData]].';
            want = [auto.U].';
            testCase.verifyEqual(sortrows(xy), sortrows(want), AbsTol = 1e-12);
        end

        function theScriptSaysThatEnsembleAndFitAreNotInIt(testCase)
            st = testCase.makeStudio(testCase.Sink);
            txt = st.scriptText();
            testCase.verifyEqual(strfind(txt, "phasecont.ensemble"), []);
            testCase.runEnsemble(st.Ensembler);
            testCase.fitSink(st);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "% The ensemble of the Ensemble tab is not in this script");
            testCase.verifySubstring(txt, "% The fit of the Fit tab is not in this script");
        end
    end
end
