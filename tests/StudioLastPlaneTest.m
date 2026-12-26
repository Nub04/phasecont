classdef StudioLastPlaneTest < matlab.unittest.TestCase
    % Faults that the last review found in the phase plane and its sliders
    % (release 1.1.1). The windows are hidden.

    properties (Constant)
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + "done" + newline
        Forced = "par a=1" + newline + "x'=y" + newline + "y'=a-x-y" + newline ...
            + "init x=1,y=1" + newline + "done" + newline
        Damped = "par d=0.2" + newline + "x'=y" + newline + "y'=-x-d*y" + newline ...
            + "init x=1,y=0" + newline + "done" + newline
        Logistic = "par r=2.5" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.2" + newline + "done" + newline
        Line = "par a=1" + newline + "x'=a*x*(1-x)" + newline + "init x=0.2" + newline + "done" + newline
    end

    properties
        Temp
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

    methods (TestMethodSetup)
        function temporaryFolder(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function [st, p] = open(testCase, text)
            % The window of openModel, which draws no run.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(testCase.model(text));
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function enter(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function c = colorOfRun(testCase, p, k)
            % The color of the first line of the run that is item K.
            c = p.runColor(p.Items{k});
            testCase.assertNotEmpty(c, "run " + k + " is drawn");
        end

        function zoom(testCase, p, count, point)
            % A turn of the wheel, and the wait until it rests.
            before = p.Window;
            p.zoomAt(count, point);
            for k = 1:150
                pause(0.2);
                if ~isequal(p.Window, before)
                    return
                end
            end
            testCase.assertFail("the window did not follow the wheel");
        end

        function f = file(testCase, name)
            f = fullfile(testCase.Temp, name + ".pcsession.json");
        end
    end

    methods (Test)
        function aDecimalCommaInTheParameterTableIsRefused(testCase)
            [st, p] = testCase.open(testCase.Cubic);
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            tbl.CellEditCallback(tbl, struct("Indices", [1 2], "NewData", 5, "EditData", '0,5'));
            testCase.verifyEqual(p.Params, 1);
            testCase.verifyEqual(tbl.Data.Value, 1);
            testCase.verifyEqual(p.Status, "Type r with a point for decimals, not a comma.");
            tbl.CellEditCallback(tbl, struct("Indices", [1 2], "NewData", 0.5, "EditData", '0.5'));
            testCase.verifyEqual(p.Params, 0.5);
        end

        function aSessionWithoutSliderRowsOpensTheUsualRows(testCase)
            [st, p] = testCase.open(testCase.Forced);
            p.editParameter("a", 1.5);
            testCase.assertEqual(testCase.one(st, "pc-slider-to-1").Value, 2);
            st.saveSession(testCase.file("one"));
            app = phasecont.internal.sessionCodec.readApp(testCase.file("one"));
            testCase.assertFalse(isfield(app, "sliders"));
            [other, ~] = testCase.open(testCase.Forced);
            for w = [st other]
                w.openSession(testCase.file("one"));
                testCase.verifyEqual(testCase.one(w, "pc-slider-from-1").Value, 0);
                testCase.verifyEqual(testCase.one(w, "pc-slider-to-1").Value, 2);
                w.saveSession(testCase.file("two"));
                testCase.verifyEqual(phasecont.internal.sessionCodec.readApp(testCase.file("two")), app);
            end
        end

        function aHiddenVariableIsNotRoundedByThePlottedWindow(testCase)
            text = "x'=5e8-x" + newline + "y'=5e8-y" + newline + "z'=1e-4-z" + newline ...
                + "init x=5e8,y=5e8,z=0" + newline + "done" + newline;
            [st, p] = testCase.open(text);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            tbl = testCase.one(st, "pc-auto-table");
            testCase.verifySubstring(tbl.Data{1, 3}, 'z = 0.0001;');
            p.selectPoint(1);
            testCase.verifySubstring(p.Status, "z = 0.0001");
        end

        function aColumnHoldsANumberNextToAWholeOne(testCase)
            text = "x'=0.9999999999999999-x" + newline + "y'=-1.0000000000000002-y" ...
                + newline + "done" + newline;
            [st, p] = testCase.open(text);
            p.setWindow([-2 2 -2 2]);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            testCase.assertNotEqual(p.AutoEquilibria.U, [1; -1]);
            testCase.assertEqual(p.AutoEquilibria.U, [1; -1], AbsTol = 1e-12);
            tbl = testCase.one(st, "pc-auto-table");
            % "1.0000" and "-1.0000" are 6 and 7 characters.
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{1}, 7 * 6 + 12);
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{2}, 7 * 7 + 12);
        end

        function aRunKeepsItsColorOverARedraw(testCase)
            [st, p] = testCase.open(testCase.Damped);
            p.addTrajectory(1, 0);
            p.addTrajectory(0, 1);
            want = [testCase.colorOfRun(p, 1); testCase.colorOfRun(p, 2)];
            testCase.assertNotEqual(want(1, :), want(2, :));
            p.editParameter("d", 0.3);
            testCase.verifyEqual([testCase.colorOfRun(p, 1); testCase.colorOfRun(p, 2)], want);
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangedFcn(s, struct("Value", 0.25));
            testCase.verifyEqual([testCase.colorOfRun(p, 1); testCase.colorOfRun(p, 2)], want);
            % After Clear the next run has the color that follows, and keeps it.
            p.clear();
            p.addTrajectory(1, 0);
            later = testCase.colorOfRun(p, 1);
            testCase.assertNotEqual(later, want(1, :));
            p.editParameter("d", 0.2);
            testCase.verifyEqual(testCase.colorOfRun(p, 1), later);
            p.addTrajectory(0, 1);
            testCase.verifyNotEqual(testCase.colorOfRun(p, 2), later);
            % An edit of the model keeps them too.
            next = testCase.colorOfRun(p, 2);
            q = st.openEdited(testCase.model(testCase.Damped), false);
            testCase.verifyEqual(testCase.colorOfRun(q, 1), later);
            testCase.verifyEqual(testCase.colorOfRun(q, 2), next);
        end

        function aZoomOfThePhaseLineComputesItsYRangeAgain(testCase)
            [~, p] = testCase.open(testCase.Line);
            y = @() get(findobj(p.Axes, "Tag", "pc-line-graph"), "YData");
            p.editParameter("a", 2);
            testCase.zoom(p, 8, [0 0]);
            testCase.verifyLessThanOrEqual(p.Window(3), min(y()));
            testCase.verifyGreaterThanOrEqual(p.Window(4), max(y()));
            testCase.verifyEqual(p.Axes.YLim, p.Window(3:4));
            % A y range that the user gave stays.
            p.setWindow([-1 2 -3 3]);
            testCase.zoom(p, 2, [0 0]);
            testCase.verifyEqual(p.Window(3:4), [-3 3]);
        end

        function aZoomOfThePhaseLineKeepsTheYRangeOfTheModel(testCase)
            [~, p] = testCase.open("x'=x*(1-x)" + newline + "init x=0.2" + newline ...
                + "@ ylo=-2, yhi=2" + newline + "done" + newline);
            testCase.zoom(p, 4, [0 0]);
            testCase.verifyEqual(p.Window(3:4), [-2 2]);
        end

        function diagramSaysThatTheSearchIsOff(testCase)
            [st, p] = testCase.open("par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline + "done" + newline);
            p.showEquilibria(false);
            p.diagramFrom("a", [0 2]);
            testCase.verifyEqual(st.Status, "Turn on Find equilibria (under More), then press Diagram.");
        end

        function diagramNamesTheMissingStartValue(testCase)
            [st, p] = testCase.open("par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline ...
                + "z'=-z" + newline + "done" + newline);
            p.setStart("z", []);
            testCase.assertEmpty(p.AutoEquilibria);
            p.diagramFrom("a", [0 2]);
            testCase.verifySubstring(st.Status, "value for z");
        end

        function theStartSliderOfAMapWithoutNAsksForN(testCase)
            [st, p] = testCase.open(testCase.Logistic);
            testCase.enter(st, "pc-slider-target-1", 's:x');
            testCase.enter(st, "pc-slider-value-1", 0.7);
            testCase.verifyEqual(p.Status, "Start value x = 0.7. Enter the number of iterates N first.");
        end

        function theStartSliderOfADelayModelPointsToTheRunTab(testCase)
            [st, p] = testCase.open("par a=1" + newline + "x'=-a*delay(x,1)" + newline ...
                + "init x=1" + newline + "done" + newline);
            testCase.enter(st, "pc-slider-target-1", 's:x');
            testCase.enter(st, "pc-slider-value-1", 0.7);
            testCase.verifyEqual(p.Status, "Start value x = 0.7. A delay model: start runs in the Run tab.");
        end

        function openSessionFitsTheHeightOfTheSliderRows(testCase)
            [st, ~] = testCase.open(testCase.Forced);
            grid = testCase.one(st, "pc-plane-tabs").Parent;
            one = grid.RowHeight{2};
            st.saveSession(testCase.file("plain"));
            testCase.push(st, "pc-slider-add");
            testCase.push(st, "pc-slider-add");
            testCase.assertNotEqual(grid.RowHeight{2}, one);
            st.openSession(testCase.file("plain"));
            grid = testCase.one(st, "pc-plane-tabs").Parent;
            testCase.verifyEqual(grid.RowHeight{2}, one);
        end

        function theKeyUnderACobwebFollowsTheClickMode(testCase)
            [st, p] = testCase.open(testCase.Logistic);
            key = testCase.one(st, "pc-color-line");
            testCase.verifySubstring(key.Text, "iterating");
            testCase.verifyFalse(contains(key.Text, "stable"));
            p.setClickMode("Equilibrium");
            testCase.verifySubstring(key.Text, "click to find a fixed point");
            testCase.verifyFalse(contains(key.Text, "iterating"));
            p.findEquilibrium(0.6, 0.6);
            testCase.verifySubstring(key.Text, "stable");
            testCase.verifySubstring(key.Text, "unstable or marginal");
        end

        function anEmptiedNBoxSaysN(testCase)
            [~, p] = testCase.open(testCase.Logistic);
            p.editT([]);
            testCase.verifyEqual(p.Status, "No N is set.");
        end

        function theBoxesOfFitAndEnsembleFollowThePlane(testCase)
            [st, p] = testCase.open(testCase.Forced);
            x0 = testCase.one(st, "pc-fit-x0");
            t = testCase.one(st, "pc-ens-t");
            p.setStart("x", 3);
            testCase.verifyEqual(string(x0.Value), "3 1");
            p.setT(100);
            testCase.verifyEqual(string(t.Value), "100");
            testCase.enter(st, "pc-slider-target-1", 's:y');
            testCase.enter(st, "pc-slider-value-1", 1.5);
            testCase.verifyEqual(string(x0.Value), "3 1.5");
            testCase.enter(st, "pc-slider-target-1", 't');
            testCase.enter(st, "pc-slider-value-1", 40);
            testCase.verifyEqual(string(t.Value), "40");
            st.saveSession(testCase.file("boxes"));
            p.setStart("x", 2);
            p.setT(7);
            st.openSession(testCase.file("boxes"));
            testCase.verifyEqual(string(testCase.one(st, "pc-fit-x0").Value), "3 1.5");
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-t").Value), "40");
        end

        function theFitButtonFramesTheDataOfTheFitTab(testCase)
            [~, p] = testCase.open(testCase.Forced);
            line(p.Axes, [100 200], [5 6], Tag = "pc-fit-data", LineStyle = "none", Marker = "o");
            line(p.Axes, [150 300], [-40 7], Tag = "pc-fit-curve", LineStyle = "none", Marker = ".");
            p.fitWindow();
            w = p.Window;
            testCase.verifyLessThanOrEqual(w(1), 100);
            testCase.verifyGreaterThanOrEqual(w(2), 300);
            testCase.verifyLessThanOrEqual(w(3), -40);
            testCase.verifyGreaterThanOrEqual(w(4), 7);
        end

        function theWheelZoomsTheDiagramAboutThePointer(testCase)
            [st, p] = testCase.open("par r=1" + newline + "x'=r-x" + newline + "init x=0.5" + newline + "done" + newline);
            testCase.resize(st, 1400, 850);
            p.diagramFrom("r", [-1 2]);
            st.Runner.waitRun(120);
            drawnow;
            found = findobj(st.Panels.Diagram, "Type", "axes");
            testCase.assertNumElements(found, 1);
            testCase.assertNotEmpty(findobj(found, "Tag", "pc-diagram-stable"));
            box = getpixelposition(found, true);
            xl = found.XLim;
            yl = found.YLim;
            window = p.Window;
            % The limits shrink about the pointer, as those of the plane do.
            point = found.CurrentPoint(1, 1:2);
            p.wheelAt(-1, box(1:2) + box(3:4) / 2);
            testCase.verifyEqual(p.Window, window, "the plane stays");
            testCase.verifyEqual(found.XLim, point(1) + (xl - point(1)) / 1.2, AbsTol = 1e-9);
            testCase.verifyEqual(found.YLim, point(2) + (yl - point(2)) / 1.2, AbsTol = 1e-9);
            % A double click gives the whole diagram back.
            st.Figure.SelectionType = 'open';
            found.ButtonDownFcn(found, struct());
            testCase.verifyEqual(found.XLim, xl);
            testCase.verifyEqual(found.YLim, yl);
        end

        function theWheelReachesTheDiagramOfADelayModel(testCase)
            % The 2D plot of this model is one sentence, so nothing of
            % MATLAB's own zoom is lost there; its diagram needs the
            % callback.
            [st, ~] = testCase.open("par a=1" + newline + "x'=-a*delay(x,1)" + newline + "init x=0.5" + newline + "done" + newline);
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn);
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            tabs.SelectedTab = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.SelectedTab, "OldValue", old));
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
        end
    end

    methods
        function resize(~, st, w, h)
            % A hidden window lays out in passes: wait until it stops.
            st.Figure.Position = [20 40 w h];
            st.applyLayout();
            drawnow;
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            last = NaN;
            for k = 1:20
                pause(0.05);
                drawnow;
                now_ = getpixelposition(tabs, true);
                if k > 3 && isequal(now_, last)
                    break
                end
                last = now_;
            end
        end
    end
end
