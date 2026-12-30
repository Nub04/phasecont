classdef StudioHandDiagramTest < matlab.unittest.TestCase
    % What testers found by hand in the Diagram, Run and Ensemble tabs: a
    % branch that runs off, a line of equilibria, a start at a bifurcation
    % value, models of one parameter, vertical cycles, From run, Basins and
    % closed loops. The windows are hidden.

    properties (Constant)
        % x = 1/k: the branch towards k = 0 leaves every window.
        Runaway = "par k=2" + newline + "x'=1-k*x" + newline + "y'=-y" + newline ...
            + "init x=0.5,y=0" + newline + "done" + newline
        % At a = 0 every point of the line y = 0 rests.
        PredPrey = "par a=1, b=1" + newline + "x'=a*x-x*y" + newline + "y'=-y+b*x*y" ...
            + newline + "init x=1,y=0.5" + newline + "done" + newline
        Pitchfork = "par r=0" + newline + "x'=r*x-x^3" + newline + "y'=-y" + newline ...
            + "init x=0.3,y=0" + newline + "done" + newline
        % The Jacobian is singular at every r.
        Flat = "par r=0" + newline + "x'=x^3+0*r" + newline + "y'=-y" + newline ...
            + "init x=0,y=0" + newline + "done" + newline
        % One parameter and one variable: LP and BP marks at r = 0.
        OneParameter = "par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" ...
            + newline + "done" + newline
        % Every cycle of the Hopf point at mu = 0 stands at mu = 0.
        Vdp = "par mu=1" + newline + "x'=y" + newline + "y'=mu*(1-x^2)*y-x" + newline ...
            + "init x=0.5,y=0" + newline + "done" + newline
        Spiral = "par c=0.5" + newline + "x'=y" + newline + "y'=-x-c*y" + newline ...
            + "init x=0.5,y=0" + newline + "done" + newline
        Bistable = "par a=1" + newline + "x'=x-x^3" + newline + "y'=-a*y" + newline ...
            + "init x=0.5,y=0.5" + newline + "@ xlo=-2,xhi=2,ylo=-2,yhi=2" + newline + "done" + newline
        % The equilibria x = +-sqrt(1 - r^2) are a circle in (r, x).
        Circle = "par r=0" + newline + "x'=1-r^2-x^2" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=0" + newline + "done" + newline
        Line = "par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.3" ...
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
            testCase.assertTrue(st.Runner.waitRun(120));
        end

        function start(testCase, st)
            b = testCase.one(st, "pc-run-start");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(120));
        end

        function ax = axesOf(testCase, st)
            h = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            testCase.assertNotEmpty(h);
            ax = ancestor(h(1), "axes");
        end

        function doubleClick(~, st, ax)
            st.Figure.SelectionType = 'open';
            ax.ButtonDownFcn(ax, struct());
        end

        function e = basins(testCase, st, T)
            e = st.Ensembler;
            e.setShow("Basins");
            e.setGrid(5);
            e.setT(T);
            e.start();
            testCase.assertTrue(e.waitRun(120));
        end
    end

    methods (Test)
        function aBranchThatRunsOffDoesNotFlattenTheDiagram(testCase)
            st = testCase.open(testCase.Runaway);
            testCase.range(st, 0, 4);
            testCase.press(st);
            ax = testCase.axesOf(st);
            testCase.verifyLessThan(ax.YLim(2), 30);
            testCase.verifySubstring(st.Status, "runs off without bound (k = 0.002");
            % Far enough in front that the line at 1100x700 shows it.
            testCase.verifyLessThan(strfind(st.Status, "runs off without bound"), 180);
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
            % Every point is drawn and a double click shows all.
            br = st.Runner.Branches{end};
            testCase.verifyGreaterThan(max(br.U(:, 1)), 100);
            testCase.doubleClick(st, ax);
            testCase.verifyGreaterThan(ax.YLim(2), 100);
        end

        function aRunThatRunsOffSaysItFromStartToo(testCase)
            st = testCase.open(testCase.Runaway);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setFree("k");
            r.setDirection(-1);
            testCase.start(st);
            testCase.assertEqual(r.Branches{end}.Stop, "MaxSteps");
            testCase.verifySubstring(st.Status, "runs off without bound (k = ");
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
            ax = testCase.axesOf(st);
            testCase.verifyLessThan(ax.YLim(2), 30);
        end

        function aLineOfEquilibriaDoesNotFlattenTheDiagram(testCase)
            st = testCase.open(testCase.PredPrey);
            testCase.press(st);
            ax = testCase.axesOf(st);
            testCase.verifyGreaterThan(ax.YLim(1), -5);
            testCase.verifyLessThan(ax.YLim(2), 5);
            testCase.verifySubstring(st.Status, "a = 0 is a line of equilibria");
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
            % A center is not unstable: the key says only that it is not stable.
            key = testCase.one(st, "pc-diagram-key");
            testCase.verifySubstring(string(key.Text), "dashed not stable");
        end

        function theSentenceAfterAFailedRunStartsAfterAFullStop(testCase)
            % The point at r = 0 is too flat to be located, so its switch fails.
            st = testCase.open("par r=-1" + newline + "x'=x*(r-x)^3" + newline ...
                + "init x=0.3" + newline + "done" + newline);
            testCase.press(st);
            testCase.assertSubstring(st.Status, "A run failed, ");
            testCase.verifySubstring(st.Status, "(hold the pointer on this line for more).");
            % The line of equilibria is said where the window still shows it.
            st = testCase.open(testCase.PredPrey);
            testCase.press(st);
            testCase.verifyLessThan(strfind(st.Status, ". a = 0 is a line of equilibria"), 180);
        end

        function onePressStartsBesideABifurcationValue(testCase)
            st = testCase.open(testCase.Pitchfork);
            % The press prints nothing about the singular matrix that it
            % goes past.
            printed = evalc("testCase.press(st)");
            printed = regexprep(printed, "\s+", " ");   % the command window wraps lines
            testCase.verifyFalse(contains(printed, "close to singular"), printed);
            r = st.Runner;
            testCase.verifyNotEmpty(r.Branches);
            testCase.verifySubstring(st.Status, ...
                "r = 0 is a bifurcation value: the branch was started at r = 0.01.");
            % The slider stays where it is.
            testCase.verifyEqual(st.Plane.Params(1), 0);
            testCase.verifyFalse(st.Busy);
            labels = cellfun(@(b) string({b.Specials.Label}), r.Branches, UniformOutput = false);
            testCase.verifyTrue(any([labels{:}] == "BP"));
        end

        function aSecondFailureAtABifurcationValueSaysToMoveTheSlider(testCase)
            st = testCase.open(testCase.Flat);
            testCase.press(st);
            testCase.verifySubstring(st.Status, ...
                "r = 0 is a bifurcation value: move the r slider off it and press Diagram again.");
            testCase.verifyEmpty(st.Runner.Branches);
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(st.Plane.Params(1), 0);
        end

        function aModelOfOneParameterOffersNoCurveOfTwo(testCase)
            st = testCase.open(testCase.OneParameter);
            f = @phasecont.app.RunPanel.typesFor;
            testCase.verifyEmpty(f(st.Plane.Model, "EP", "LP"));
            testCase.verifyEqual(f(st.Plane.Model, "EP", "H"), "LC");
            testCase.press(st);
            r = st.Runner;
            % The joined mark BP, LP: the first click takes the BP.
            hit = r.clickDiagram(0, 0);
            testCase.assertNotEmpty(hit);
            testCase.verifyEqual(string(hit.Label), "BP", st.Status);
            testCase.verifyFalse(contains(st.Status, "Free 2"), st.Status);
            % A second click there is the LP, which starts nothing here, and
            % a third the BP again.
            r.clickDiagram(0, 0);
            testCase.verifySubstring(st.Status, ...
                "LP point: no run starts from it, as an LP curve needs two parameters and this model has one.");
            r.clickDiagram(0, 0);
            testCase.start(st);
            testCase.verifyFalse(contains(st.Status, "Free 2"), st.Status);
            testCase.verifyFalse(contains(st.Status, "run failed"), st.Status);
        end

        function theStartOfACurveWithOneParameterSaysWhy(testCase)
            st = testCase.open(testCase.OneParameter);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setType("LP");
            testCase.start(st);
            testCase.verifySubstring(st.Status, ...
                "An LP curve needs two parameters, and this model has one.");
        end

        function theTypeBoxOfOneParameterHasNoCurve(testCase)
            st = testCase.open(testCase.OneParameter);
            box = testCase.one(st, "pc-run-type");
            testCase.verifyEqual(string(box.Items), ["EP" "LC"]);
        end

        function aVerticalCycleBranchIsNotPastTheSliderRange(testCase)
            st = testCase.open(testCase.Vdp);
            testCase.press(st);
            r = st.Runner;
            hopf = [];
            for k = 1:numel(r.Branches)
                j = find(string({r.Branches{k}.Specials.Label}) == "H", 1);
                if ~isempty(j)
                    hopf = [k j];
                end
            end
            testCase.assertNotEmpty(hopf);
            r.pickSpecial(hopf(1), hopf(2));
            testCase.start(st);
            testCase.assertEqual(r.Branches{end}.Type, "LC");
            testCase.verifyFalse(contains(st.Status, "past the slider range"), st.Status);
            testCase.verifyTrue(startsWith(st.Status, "mu stayed at 0 along the whole branch"), st.Status);
            testCase.verifyFalse(contains(st.Status, "raise Steps"), st.Status);
            testCase.verifyFalse(contains(st.Status, "From and To to limit"), st.Status);
        end

        function aSpiralIntoAPointIsNamedAsAPossibleCause(testCase)
            st = testCase.open(testCase.Spiral);
            st.Plane.clickAt(0.7, 0.5);
            st.Runner.fromRun();
            testCase.start(st);
            testCase.verifySubstring(st.Status, ...
                "may be spiralling into an equilibrium, which holds no cycle");
        end

        function theDetectedPeriodIsNotPrintedAsAWarning(testCase)
            st = testCase.open(testCase.Vdp);
            st.Plane.clickAt(0.5, 0.5);
            st.Runner.fromRun();
            was = warning("query", "phasecont:continuation:detectedPeriod");
            testCase.verifyWarningFree(@() testCase.start(st));
            testCase.verifySubstring(st.Status, "read from the run");
            now_ = warning("query", "phasecont:continuation:detectedPeriod");
            testCase.verifyEqual(now_.state, was.state);
        end

        function theBasinAdviceDependsOnFindEquilibria(testCase)
            st = testCase.open(testCase.Vdp);
            testCase.basins(st, 10);
            testCase.verifySubstring(st.Status, "No stable equilibrium lies in the window.");
            testCase.verifyFalse(contains(st.Status, "Find equilibria"), st.Status);
            st.Plane.showEquilibria(false);
            testCase.basins(st, 10);
            testCase.verifySubstring(st.Status, "Turn on Find equilibria (under More)");
            testCase.verifyFalse(contains(st.Status, "above the plane"), st.Status);
        end

        function greyStartsAreSaidToHaveNotReachedOneByT(testCase)
            st = testCase.open(testCase.Bistable);
            % Four starts per axis, so that none lies on the separatrix x = 0.
            e = st.Ensembler;
            e.setShow("Basins");
            e.setGrid(4);
            e.setT(0.1);
            e.start();
            testCase.assertTrue(e.waitRun(120));
            testCase.verifyTrue(startsWith(st.Status, "Basins: 0 of 16 starts"), st.Status);
            testCase.verifySubstring(st.Status, ...
                "the others are grey: they had not reached one by t = 0.1, and a larger T may help.");
            e.setT(20);
            e.start();
            testCase.assertTrue(e.waitRun(120));
            testCase.verifyFalse(contains(st.Status, "larger T"), st.Status);
        end

        function theRunIsSaidAgainWhenShowIsSetBack(testCase)
            st = testCase.open(testCase.Bistable);
            e = st.Ensembler;
            e.setGrid(4);
            e.setT(5);
            e.start();
            testCase.assertTrue(e.waitRun(120));
            said = st.Status;
            e.setShow("Trajectories");
            testCase.verifySubstring(st.Status, "No paths");
            e.setShow("End states");
            testCase.verifyFalse(contains(st.Status, "No paths"), st.Status);
            testCase.verifyEqual(st.Status, said);
        end

        function theListOfThePrecisionShowsItsWholeWord(testCase)
            st = testCase.open(testCase.Bistable);
            fixtures.resizeStudio(st, 1100, 700);
            st.show("Ensemble");
            drawnow;
            list = testCase.one(st, "pc-ens-precision");
            testCase.verifyEqual(string(list.Value), "double");
            box = getpixelposition(list);
            testCase.verifyGreaterThanOrEqual(box(3), 70);
        end

        function diagramSaysThatItFollowedTheEquilibriaOfTheWindow(testCase)
            st = testCase.open(testCase.Spiral);
            testCase.press(st);
            testCase.verifySubstring(st.Status, "followed 1 equilibrium of the window in c");
            st = testCase.open(testCase.PredPrey);
            testCase.press(st);
            testCase.verifySubstring(st.Status, "followed 2 equilibria of the window in a");
            st.Plane.selectPoint(1);
            testCase.press(st);
            testCase.verifyFalse(contains(st.Status, "of the window"), st.Status);
        end

        function aRunOneWaySaysWhichPartOfTheRangeItLeft(testCase)
            st = testCase.open(testCase.Line);
            r = st.Runner;
            r.setSeed(phasecont.equilibrium(st.Plane.Model, 0.69, Params = 3.2));
            r.setFree("r");
            r.setBounds([2.8 4]);
            testCase.start(st);
            br = r.Branches{end};
            testCase.assertGreaterThanOrEqual(min(br.Alpha), 3.2 - 1e-6);
            testCase.verifySubstring(st.Status, ...
                "r from 2.8 to 3.2 was not followed: Dir +1 goes one way from the start. " ...
                + "Set Dir to -1 and press Start for that part.");
            r.setDirection(-1);
            testCase.start(st);
            testCase.verifySubstring(st.Status, ...
                "r from 3.2 to 4 was not followed: Dir -1 goes one way from the start. " ...
                + "Set Dir to +1 and press Start for that part.");
            % A range that ends at the start has nothing left over.
            r.setDirection(1);
            r.setBounds([3.2 4]);
            testCase.start(st);
            testCase.verifyFalse(contains(st.Status, "was not followed"), st.Status);
        end

        function aCancelledPressLeavesNothingBehindTheNext(testCase)
            n = 120;
            eq = "v" + (2:n) + "'=v" + (1:n-1) + "-v" + (2:n);
            st = testCase.open("par a=1" + newline + "v1'=a-v1" + newline + strjoin(eq, newline) ...
                + newline + "init " + strjoin("v" + (1:n) + "=1", ",") + newline + "done" + newline);
            r = st.Runner;
            testCase.range(st, -2, 2);
            testCase.press(st);
            first = numel(r.Branches);
            testCase.assertGreaterThan(first, 0);
            testCase.range(st, -1e6, 1e6);
            % No step of the timer: several of them could end every run of
            % the press before the cancel.
            r.FirstTick = 1000;
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            % Wait for the engine to have points, so the cancel keeps a branch.
            id = r.engineIds();
            t0 = tic;
            while ~isempty(id) && toc(t0) < 60
                s = phasecont.internal.Run.decode( ...
                    string(phasecont.internal.gateway("run_poll", id)));
                if s.state ~= "running" ...
                        || (~isempty(s.branches) && sum([s.branches.points]) >= 5)
                    break
                end
                pause(0.05);
            end
            testCase.assertTrue(st.Busy);
            r.cancel();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertGreaterThan(numel(r.Branches), first, "the cancelled press left a branch");
            testCase.range(st, -2, 2);
            testCase.press(st);
            testCase.verifyNumElements(r.Branches, first, st.Status);
        end

        function aClosedLoopIsDrawnOnce(testCase)
            st = testCase.open(testCase.Circle);
            st.Plane.setWindow([-2 2 -1 1]);
            st.Plane.selectPoint(find(arrayfun(@(p) p.U(1) > 0, st.Plane.AutoEquilibria), 1));
            r = st.Runner;
            r.setFree("r");
            r.setSteps(300);
            testCase.start(st);
            br = r.Branches{1};
            testCase.assertNumElements(br.Alpha, 301);
            testCase.verifySubstring(st.Status, "a closed loop");
            long = 0;
            for h = reshape(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$"), 1, [])
                long = long + sum(hypot(diff(h.XData), diff(h.YData)), "omitnan");
            end
            % One lap of the circle of radius 1, and not more than the lap
            % and a step past the start.
            testCase.verifyGreaterThan(long, 0.95 * 2 * pi);
            testCase.verifyLessThan(long, 1.1 * 2 * pi);
        end

        function aBranchThatOnlyGrowsIsNotSaidToRunOff(testCase)
            % x = a^3 goes to infinity only as a does: more Steps reach the
            % end of the range, and the whole branch stays in the y limits.
            for f = ["a^3-x", "a^3+100-x"; "1", "101"; "-1 1", "90 120"]
                st = testCase.open("par a=1" + newline + "x'=" + f(1) + newline ...
                    + "y'=-y" + newline + "init x=" + f(2) + ",y=0" + newline + "done" + newline);
                st.Plane.setWindow([str2double(split(f(3))).' -1 1]);
                testCase.range(st, 0, 10);
                testCase.press(st);
                testCase.verifyFalse(contains(st.Status, "runs off"), st.Status);
                testCase.verifySubstring(st.Status, "raise Steps");
                ax = testCase.axesOf(st);
                top = max(cellfun(@(b) max(b.U(:, 1)), st.Runner.Branches));
                testCase.verifyGreaterThan(ax.YLim(2), 0.9 * top);
            end
        end

        function aParameterInSmallUnitsIsNotALineOfEquilibria(testCase)
            st = testCase.open("par k=1e-10" + newline + "x'=k*1e12-x" + newline ...
                + "y'=-y" + newline + "init x=100,y=0" + newline + "done" + newline);
            testCase.range(st, 0, 2e-9);
            testCase.press(st);
            br = st.Runner.Branches{1};
            testCase.assertEqual(br.Stop, "MaxSteps");
            testCase.verifyFalse(contains(st.Status, "line of equilibria"), st.Status);
            testCase.verifySubstring(st.Status, "raise Steps");
        end

        function aSmallRangeStartsBesideABifurcationValueInsideIt(testCase)
            st = testCase.open("par r=0" + newline + "x'=r*1e9*x-x^3" + newline ...
                + "y'=-y" + newline + "init x=0.3,y=0" + newline + "done" + newline);
            testCase.range(st, -2e-9, 2e-9);
            testCase.press(st);
            testCase.verifyNotEmpty(st.Runner.Branches);
            testCase.verifySubstring(st.Status, ...
                "r = 0 is a bifurcation value: the branch was started at r = 4e-11.");
        end

        function theMarkStaysWhenItCannotBePutUnderTheCurves(testCase)
            % A timer callback can change the children of the axes while
            % uistack reorders them; MATLAB then raises this error.
            st = testCase.open("par a=0, b=1" + newline + "x'=a+b*x-x^3" + newline ...
                + "y'=-y" + newline + "init x=1,y=0" + newline + "done" + newline);
            testCase.press(st);
            r = st.Runner;
            hit = [];
            for k = 1:numel(r.Branches)
                j = find(string({r.Branches{k}.Specials.Label}) == "LP", 1);
                if ~isempty(j)
                    hit = [k j];
                end
            end
            testCase.assertNotEmpty(hit);
            r.pickSpecial(hit(1), hit(2));
            r.setFree2("b");
            testCase.start(st);
            view = testCase.one(st, "pc-diagram-view");
            testCase.assertNotEqual(string(view.Value), "branches");
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            writelines(["function uistack(varargin)"
                "error(""MATLAB:hg:BadChildrenPermutation"", ""changed meanwhile"");"
                "end"], fullfile(folder.Folder, "uistack.m"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder.Folder));
            r.markNow();
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-diagram-now"), 1);
        end

        function startsThatLeftDoNotAskForALargerT(testCase)
            st = testCase.open("par a=1" + newline + "x'=x^3-x" + newline + "y'=-a*y" ...
                + newline + "init x=0.5,y=0.5" + newline ...
                + "@ xlo=-2,xhi=2,ylo=-2,yhi=2" + newline + "done" + newline);
            % Four starts per axis: none at the unstable points x = -1 and 1.
            e = st.Ensembler;
            e.setShow("Basins");
            e.setGrid(4);
            e.setT(30);
            e.start();
            testCase.assertTrue(e.waitRun(120));
            testCase.verifySubstring(st.Status, "the others are grey");
            testCase.verifyFalse(contains(st.Status, "larger T"), st.Status);
        end

        function startsThatWentElsewhereDoNotAskForALargerT(testCase)
            % x = 3 is stable and outside the window, so it is not listed: a
            % start that rests there has reached an equilibrium.
            st = testCase.open("par a=1" + newline + "x'=-(x+0.5)*(x-0.5)*(x-3)" + newline ...
                + "y'=-a*y" + newline + "init x=0,y=0.5" + newline ...
                + "@ xlo=-2,xhi=2,ylo=-2,yhi=2" + newline + "done" + newline);
            testCase.basins(st, 30);
            testCase.verifySubstring(st.Status, "the others are grey");
            testCase.verifyFalse(contains(st.Status, "larger T"), st.Status);
        end

        function thePointsOfTwiceThePeriodDoNotAskForTheOtherDir(testCase)
            % Both ways from a PD point go to the same side of it: no Dir
            % follows the part of the range before r = 3.
            st = testCase.open(testCase.Line);
            r = st.Runner;
            r.setSeed(phasecont.equilibrium(st.Plane.Model, 0.64, Params = 2.8));
            r.setFree("r");
            r.setBounds([2.5 3.4]);
            testCase.start(st);
            j = find(string({r.Branches{1}.Specials.Label}) == "PD", 1);
            testCase.assertNotEmpty(j);
            r.pickSpecial(1, j);
            r.setType("EP");
            testCase.start(st);
            testCase.assertEqual(r.Branches{end}.Iterate, 2);
            testCase.verifyFalse(contains(st.Status, "was not followed"), st.Status);
        end

        function aLoopFollowedBothWaysIsDrawnOnce(testCase)
            st = testCase.open(testCase.Circle);
            st.Plane.setWindow([-2 2 -1 1]);
            testCase.range(st, -2, 2);
            testCase.press(st);
            r = st.Runner;
            testCase.assertNumElements(r.Branches, 2);
            testCase.assertSubstring(st.Status, "2 branches are closed loops");
            % Two halves that draw the same circle fill each other's gaps
            % where it is dashed: one of them draws it.
            long = 0;
            for h = reshape(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$"), 1, [])
                long = long + sum(hypot(diff(h.XData), diff(h.YData)), "omitnan");
            end
            testCase.verifyGreaterThan(long, 0.95 * 2 * pi);
            testCase.verifyLessThan(long, 1.1 * 2 * pi);
            % The lower half, a saddle, is dashed only.
            solid = findobj(st.Figure, "Tag", "pc-diagram-stable");
            testCase.verifyGreaterThan(min(horzcat(solid.YData)), -0.05);
            % Both branches keep all their points.
            testCase.verifyGreaterThan(size(r.Branches{1}.Alpha, 1), 100);
            testCase.verifyGreaterThan(size(r.Branches{2}.Alpha, 1), 100);
        end

    end
end
