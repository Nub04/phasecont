classdef EaseTimeTest < matlab.unittest.TestCase
    % The additions to the Time tab of phasecont.app.Studio: data tips with
    % names, the period of the last run, lines at the equilibria of a
    % one-variable model, the slope field of a one-variable model and the
    % aux quantities of the file. The windows are hidden.

    properties (Constant)
        % A center: every orbit closes, and its period is 2 pi.
        Center = "x'=y" + newline + "y'=-x" + newline + "init x=1,y=0" + newline + ...
            "done" + newline
        % A slow spiral into the origin: it never closes.
        Spiral = "x'=-0.1*x+y" + newline + "y'=-x-0.1*y" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Forced2 = "x'=-x+sin(t)" + newline + "y'=x" + newline + "init x=0,y=0" + ...
            newline + "done" + newline
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Forced1 = "x'=-x+sin(t)" + newline + "init x=0.5" + newline + "done" + newline
        Aux = "par a=2" + newline + "x'=-x" + newline + "y'=-2*y" + newline + ...
            "aux q=a*x+y" + newline + "init x=1,y=1" + newline + "done" + newline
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

        function showTime(~, st)
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, tag);
        end

        function h = series(~, st, name)
            h = findobj(st.Figure, "Tag", "pc-time-series", "-and", "UserData", name);
        end

        function text = periodText(testCase, st)
            h = testCase.one(st, "pc-time-period");
            text = string(h.Text);
        end

        function choose(testCase, st, names)
            list = testCase.one(st, "pc-time-vars");
            list.Value = cellstr(names);
            list.ValueChangedFcn(list, struct());
        end

        function [st, ax] = farEquilibrium(testCase)
            % The Time tab with a run to the equilibrium x = 50, which lies
            % outside the window of the plane.
            [st, p] = testCase.open("x'=50-x" + newline + "init x=2" + newline + "done" + newline);
            p.setWindow([-1 5 p.Window(3:4)]);
            p.addTrajectory(2, 0);
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
        end

        function verifyComesToRest(testCase, ax)
            % The limits and what is drawn for them stay as they are for
            % 5 s, within 60 s.
            start = tic;
            since = tic;
            before = {};
            while toc(since) < 5 && toc(start) < 60
                pause(0.1);
                state = {[ax.XLim ax.YLim], ...
                    findobj(ax, "-regexp", "Tag", "^pc-time-(field|equilibrium)")};
                if ~isequal(state, before)
                    before = state;
                    since = tic;
                end
            end
            testCase.verifyGreaterThanOrEqual(toc(since), 5, ...
                "The limits still change: " + mat2str([ax.XLim ax.YLim], 5));
        end

        function c = fieldPoints(~, ax)
            % The points [t x] of the slope field, empty without one. Each
            % segment has its point in the middle; how long it is depends on
            % the size of the axes in pixels.
            c = zeros(0, 2);
            h = findobj(ax, "Tag", "pc-time-field");
            if ~isempty(h)
                c = [h.XData(1:3:end) + h.XData(2:3:end); ...
                    h.YData(1:3:end) + h.YData(2:3:end)].' / 2;
            end
        end

        function verifyLineAndWord(testCase, ax)
            % The limits hold the run and the equilibrium at 50, whose line
            % is there with its word at the right edge.
            testCase.verifyEqual(ax.XLim, [0 20]);
            testCase.verifyGreaterThan(ax.YLim(2), 50);
            testCase.verifyLessThan(ax.YLim, [2 60]);
            h = findobj(ax, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.Value, 50, AbsTol = 1e-8);
            w = findobj(ax, "Tag", "pc-time-equilibrium-word");
            testCase.assertNumElements(w, 1);
            testCase.verifyEqual(w.Position(1), 19.9, AbsTol = 1e-9);
        end
    end

    methods (Test)
        % ---- data tips ----

        function aCurveGivesTheTimeAndTheVariable(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            for name = ["x" "y"]
                h = testCase.series(st, name);
                testCase.assertNumElements(h, 1);
                testCase.verifyEqual(string(h.PickableParts), "visible");
                rows = h.DataTipTemplate.DataTipRows;
                testCase.assertNumElements(rows, 2);
                testCase.verifyEqual(string({rows.Label}), ["t" name]);
                testCase.verifyEqual(string(h.DataTipTemplate.Interpreter), "none");
            end
        end

        % ---- the period ----

        function thePeriodOfACenterIsShown(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            text = testCase.periodText(st);
            testCase.verifySubstring(text, "Period of the last run: T = ");
            value = str2double(extractAfter(text, "T = "));
            testCase.verifyEqual(value, 2 * pi, AbsTol = 1e-4);
        end

        function aSpiralGivesNoPeriod(testCase)
            [st, p] = testCase.open(testCase.Spiral);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifySubstring(testCase.periodText(st), "no period found");
        end

        function aForcedModelGivesNoPeriod(testCase)
            [st, p] = testCase.open(testCase.Forced2);
            p.addTrajectory(0, 0);
            testCase.showTime(st);
            testCase.verifySubstring(testCase.periodText(st), "uses t");
        end

        function aBackwardRunIsNotRead(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.setDirection("Backward");
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifySubstring(testCase.periodText(st), "backward");
        end

        function noRunGivesNoPeriodLine(testCase)
            st = testCase.open(testCase.Center);
            testCase.showTime(st);
            testCase.verifyEqual(testCase.periodText(st), "");
        end

        % ---- the lines at the equilibria ----

        function oneVariableShowsItsEquilibria(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.setWindow([-2 2 -2 2]);
            testCase.showTime(st);
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 3);
            values = arrayfun(@(l) l.Value, h);
            testCase.verifyEqual(sort(values(:)).', [-1 0 1], AbsTol = 1e-8);
            for k = 1:3
                stable = abs(h(k).Value) > 0.5;
                testCase.verifyEqual(string(h(k).LineStyle), ...
                    string(subsref(["--" "-"], substruct("()", {1 + stable}))));
            end
            % A new search moves them.
            p.setWindow([0.5 1.5 -1 1]);
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.Value, 1, AbsTol = 1e-8);
        end

        function theLinesReachAsFarAsThePlot(testCase)
            % The run goes to x = 2, which is outside the window of the plane.
            [st, p] = testCase.open("x'=x*(1-x/2)" + newline + "init x=3" + newline ...
                + "@ total=8" + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            p.addTrajectory(3, 0);
            testCase.showTime(st);
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 2);
            testCase.verifyEqual(sort(arrayfun(@(l) l.Value, h)).', [0 2], AbsTol = 1e-8);
            top = h(arrayfun(@(l) l.Value, h) > 1);
            testCase.verifyEqual(string(top.LineStyle), "-");
        end

        function aLineOutsideThePlaneComesBackAfterAZoomAway(testCase)
            [~, ax] = testCase.farEquilibrium();
            lines = @() findobj(ax, "Tag", "pc-time-equilibrium");
            ax.YLim = [2 60];
            testCase.verifyNumElements(lines(), 1);
            ax.YLim = [2 10];
            testCase.verifyEmpty(lines());
            ax.YLim = [2 60];
            testCase.assertNumElements(lines(), 1);
            testCase.verifyEqual(lines().Value, 50, AbsTol = 1e-8);
        end

        function aViewThatIsTakenBackHasItsLines(testCase)
            % With and without the slope field. MATLAB computes automatic
            % limits some time after the drawing; the plot does not wait.
            [st, ax] = testCase.farEquilibrium();
            box = testCase.one(st, "pc-time-slopes");
            for shown = [true false]
                box.Value = shown;
                box.ValueChangedFcn(box, struct());
                testCase.verifyLineAndWord(ax);
                ax.YLim = [2 10];
                testCase.verifyEmpty(findobj(ax, "Tag", "pc-time-equilibrium"));
                ax.YLimMode = "auto";
                testCase.verifyLineAndWord(ax);
                ax.XLim = [0 5];
                ax.XLimMode = "auto";
                testCase.verifyLineAndWord(ax);
                ax.XLim = [0 5];
                ax.YLim = [2 10];
                axis(ax, "auto");
                testCase.verifyLineAndWord(ax);
                testCase.verifyNumElements(findobj(ax, "Tag", "pc-time-field"), double(shown));
            end
        end

        function whatIsDrawnForTheViewDoesNotMoveTheLimits(testCase)
            % x' = sin(x) has an equilibrium in every stretch of x: lines
            % that widened the limits would bring in others without an end.
            st = testCase.open("x'=sin(x)" + newline + "init x=100" + newline + "done" + newline);
            st.Plane.addTrajectory(100, 0);
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
            box = testCase.one(st, "pc-time-slopes");
            box.Value = false;
            box.ValueChangedFcn(box, struct());
            testCase.verifyComesToRest(ax);
            % The slope field covers the view as well.
            st = testCase.open("x'=-x" + newline + "init x=2" + newline + "done" + newline);
            st.Plane.addTrajectory(2, 0);
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
            testCase.assertNumElements(findobj(ax, "Tag", "pc-time-field"), 1);
            ax.YLimMode = "auto";
            testCase.verifyComesToRest(ax);
            testCase.verifyLessThan(max(abs(ax.YLim)), 5);
            testCase.verifyNumElements(findobj(ax, "Tag", "pc-time-field"), 1);
        end

        function aZoomAfterTheModelIsGoneDoesNotWarn(testCase)
            [st, ax] = testCase.farEquilibrium();
            delete(st.Plane.Model);
            lastwarn("");
            ax.YLim = [2 60];
            ax.YLimMode = "auto";
            testCase.verifyEqual(string(lastwarn), "");
        end

        function aStoredViewThatIsRestoredHasItsLines(testCase)
            % MATLAB stores the view when a zoom begins, and a double click
            % brings it back, without a word from the limits.
            [st, ax] = testCase.farEquilibrium();
            box = testCase.one(st, "pc-time-slopes");
            for shown = [true false]
                box.Value = shown;
                box.ValueChangedFcn(box, struct());
                testCase.verifyComesToRest(ax);
                before = testCase.fieldPoints(ax);
                resetplotview(ax, "SaveCurrentView");
                ax.XLim = [0 5];
                ax.YLim = [2 10];
                % The zoomed view is seen before it is taken back.
                testCase.verifyComesToRest(ax);
                testCase.verifyEmpty(findobj(ax, "Tag", "pc-time-equilibrium"));
                resetplotview(ax, "ApplyStoredView");
                testCase.verifyComesToRest(ax);
                testCase.verifyLineAndWord(ax);
                testCase.verifyEqual(testCase.fieldPoints(ax), before, AbsTol = 1e-9);
            end
        end

        function aSmallRunIsNotAFlatLine(testCase)
            % A run of the size 1e-10, and one that varies by 1e-4 about
            % 1e6, with and without the slope field.
            for c = {["x'=-x" "init x=1e-10"], ["x'=-(x-1e6)" "init x=1000000.0001"]}
                st = testCase.open(strjoin([c{1} "done"], newline) + newline);
                run = st.Plane.addTrajectory(str2double(extractAfter(c{1}(2), "=")), 0);
                testCase.showTime(st);
                ax = testCase.one(st, "pc-time-axes");
                box = testCase.one(st, "pc-time-slopes");
                size = max(run.X) - min(run.X);
                for shown = [true false]
                    box.Value = shown;
                    box.ValueChangedFcn(box, struct());
                    testCase.verifyGreaterThan(diff(ax.YLim), size);
                    testCase.verifyLessThan(diff(ax.YLim), 2 * size);
                end
            end
        end

        function aRunThatStaysHasRoomAboveAndBelow(testCase)
            % The search finds a double or triple root of f with an error of
            % about 1e-10, which is not to become the height of the plot.
            for c = {{"0", 0}, {"-x^3", 0}, {"x^2", 0}, {"(x-1)^2", 1}, {"-(x-1)^3", 1}}
                [f, x] = c{1}{:};
                st = testCase.open("x'=" + f + newline + "init x=" + x + newline + "done" + newline);
                st.Plane.addTrajectory(x, 0);
                testCase.showTime(st);
                ax = testCase.one(st, "pc-time-axes");
                box = testCase.one(st, "pc-time-slopes");
                for shown = [true false]
                    box.Value = shown;
                    box.ValueChangedFcn(box, struct());
                    testCase.verifyEqual(ax.YLim, x + [-0.5 0.5], f);
                    testCase.verifyNumElements(findobj(ax, "Tag", "pc-time-equilibrium"), ...
                        double(f ~= "0"), f);
                end
            end
            % Also with a window that is not much wider than the error.
            st = testCase.open("x'=x^2" + newline + "init x=0" + newline + "done" + newline);
            st.Plane.setWindow([-1e-9 1e-9 st.Plane.Window(3:4)]);
            st.Plane.addTrajectory(0, 0);
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
            testCase.verifyEqual(ax.YLim, [-0.5 0.5]);
            testCase.verifyNotEmpty(findobj(ax, "Tag", "pc-time-equilibrium"));
        end

        function twoVariablesShowNoEquilibriumLine(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-equilibrium"));
        end

        % ---- the slope field ----

        function theSlopeFieldHasTheSlopesOfTheModel(testCase)
            for text = [testCase.Forced1 testCase.Cubic]
                [st, p] = testCase.open(text);
                p.addTrajectory(0.5, 0);
                testCase.showTime(st);
                box = testCase.one(st, "pc-time-slopes");
                testCase.verifyTrue(logical(box.Visible));
                testCase.verifyTrue(box.Value);
                h = testCase.one(st, "pc-time-field");
                x = reshape(h.XData, 3, []);
                y = reshape(h.YData, 3, []);
                testCase.verifyGreaterThan(size(x, 2), 100);
                t = mean(x(1:2, :), 1);
                u = mean(y(1:2, :), 1);
                slope = (y(2, :) - y(1, :)) ./ (x(2, :) - x(1, :));
                if p.Model.Autonomous
                    want = u - u.^3;
                else
                    want = -u + sin(t);
                end
                testCase.verifyEqual(atan(slope), atan(want), AbsTol = 1e-6);
                % The segments stay inside the limits of the runs.
                ax = testCase.one(st, "pc-time-axes");
                run = p.Items{1};
                testCase.verifyEqual(ax.XLim, [0 run.T(end)], AbsTol = 1e-9);
                testCase.verifyGreaterThanOrEqual(min(y(:)), ax.YLim(1));
                testCase.verifyLessThanOrEqual(max(y(:)), ax.YLim(2));
                % The box takes it away and brings it back.
                box.Value = false;
                box.ValueChangedFcn(box, struct());
                testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-field"));
                box.Value = true;
                box.ValueChangedFcn(box, struct());
                testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-time-field"), 1);
            end
        end

        function theSlopeFieldLeavesAGapWhereTheModelHasNoValue(testCase)
            % sqrt(x) has no value below 0, half of the first window. At 0 it
            % has one, and a mark may stand there.
            for text = ["x'=1-sqrt(x)" "x'=1-sqrt(x)+sin(t)"]
                [st, p] = testCase.open(text + newline + "init x=0.5" + newline ...
                    + "@ xlo=-1, xhi=1" + newline + "done" + newline);
                testCase.showTime(st);
                h = testCase.one(st, "pc-time-field");
                testCase.assertEqual(p.Window(1:2), [-1 1]);
                u = reshape(h.YData, 3, []);
                testCase.verifyGreaterThan(size(u, 2), 100);
                testCase.verifyGreaterThan(mean(u(1:2, :), 1), -1e-9);
                tr = p.addTrajectory(0.5, 0);
                testCase.verifyEqual(tr.Stop, "End");
                testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-time-field"), 1);
            end
        end

        function theSlopeFieldFollowsAZoom(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            p.addTrajectory(0.5, 0);
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
            ax.XLim = [100 110];
            h = testCase.one(st, "pc-time-field");
            testCase.verifyGreaterThanOrEqual(min(h.XData), 100);
            testCase.verifyLessThanOrEqual(max(h.XData), 110);
        end

        function twoVariablesHaveNoSlopeField(testCase)
            [st, p] = testCase.open(testCase.Center);
            p.addTrajectory(1, 0);
            testCase.showTime(st);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-field"));
            box = findobj(st.Figure, "Tag", "pc-time-slopes");
            testCase.verifyFalse(logical(box.Visible));
        end

        % ---- the aux quantities ----

        function anAuxQuantityIsDrawnAgainstTime(testCase)
            [st, p] = testCase.open(testCase.Aux);
            tr = p.addTrajectory(1, 1);
            testCase.showTime(st);
            list = testCase.one(st, "pc-time-vars");
            testCase.verifyEqual(string(list.Items), ["x" "y" "q (aux)"]);
            testCase.verifyEqual(string(list.Value), ["x" "y"]);
            testCase.choose(st, ["x" "q"]);
            h = testCase.series(st, "q");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.XData(:), tr.T);
            testCase.verifyEqual(h.YData(:), 2 * tr.X(:, 1) + tr.X(:, 2), AbsTol = 1e-12);
            % The run is as it was.
            testCase.verifyEmpty(tr.Output);
            testCase.verifyEqual(string(p.Items{1}.Record.Problem), string(tr.Record.Problem));
        end

        function theSlopeFieldWaitsWhileASliderMoves(testCase)
            [st, p] = testCase.open("par r=1" + newline + "x'=r*x*(1-x)" + newline ...
                + "init x=0.2" + newline + "done" + newline);
            p.addTrajectory(0.2, 0);
            testCase.showTime(st);
            testCase.assertNumElements(findobj(st.Figure, "Tag", "pc-time-field"), 1);
            xl = findobj(st.Figure, "Tag", "pc-time-axes").YLim;
            p.dragParameter("r", 1.1, false);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-field"));
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-time-equilibrium"));
            % The limits do not jump while the field is away.
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-time-axes").YLim, xl, AbsTol = 0.05);
            p.dragParameter("r", 1.1, true);
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-time-field"), 1);
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-time-equilibrium"), 2);
        end

        function anAuxQuantityFollowsAParameterAfterTheDrag(testCase)
            [st, p] = testCase.open(testCase.Aux);
            p.addTrajectory(1, 1);
            testCase.showTime(st);
            testCase.choose(st, "q");
            p.dragParameter("a", 5, false);
            p.dragParameter("a", 5, true);
            tr = p.Items{1};
            h = testCase.series(st, "q");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.YData(:), 5 * tr.X(:, 1) + tr.X(:, 2), AbsTol = 1e-12);
        end
    end
end
