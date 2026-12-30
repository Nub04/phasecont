classdef StudioPlaneCheckTest < matlab.unittest.TestCase
    % Cases of the phase plane of phasecont.app.Studio that are left when
    % the actions come in another order, or when the sizes of a model are
    % far from 1. The windows are hidden.

    methods (TestClassSetup)
        function addToolbox(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (Test)

        function aRefusedLeaveOfTheZViewLeavesTheNullclinesOff(testCase)
            [st, p] = testCase.open(["x'=y" "y'=-x" "z'=-z" "init x=1,y=0,z=1"]);
            p.showNullclines(true);
            testCase.pickZ(st, "z");
            p.setCoordinates("cylindrical");
            testCase.pickZ(st, "(none)");
            testCase.assertEqual(p.ZIndex, 3, "cylindrical coordinates keep the z axis");
            file = [tempname '.pcsession.json'];
            testCase.addTeardown(@() delete(file));
            p.saveSession(file);
            testCase.verifyFalse(contains(string(fileread(file)), """nullclines"""));
            p.setCoordinates("euclidean");
            testCase.pickZ(st, "(none)");
            button = findobj(st.Figure, "Tag", "pc-btn-nullclines");
            testCase.verifyTrue(logical(button.Value), "they come back with the 2D view");
        end

        function singlePointsOfSlowRatesAreNotCalledALine(testCase)
            [~, p] = testCase.open(["x'=1e-7*sin(x)" "y'=-1e-7*y" "init x=1,y=1"]);
            p.setWindow([-10 10 -2 2]);
            testCase.assertGreaterThanOrEqual(numel(p.AutoEquilibria), 5);
            testCase.verifyFalse(contains(p.Status, "not isolated"), p.Status);
        end

        function aLineOfSlowRatesIsStillCalledALine(testCase)
            [~, p] = testCase.open(["x'=1e-7*x*(1-x-y)" "y'=1e-7*y*(1-x-y)" "init x=0.3,y=0.2"]);
            testCase.verifySubstring(p.Status, "not isolated");
        end

        function aPickRoundsEachCoordinateByItsOwnAxis(testCase)
            [~, p] = testCase.open(["x'=x-500000" "y'=y-4e-7" "init x=1,y=0"]);
            p.setWindow([0 1e6 0 1e-6]);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            p.selectPoint(1);
            testCase.verifySubstring(p.Status, "x = 5e+05, y = 4e-07");
        end

        function theWheelWaitsUntilADragOfTheWindowEnds(testCase)
            [~, p] = testCase.open(["x'=y" "y'=-x-0.2*y" "init x=1,y=0"]);
            p.setWindow([-2 2 -1 1]);
            testCase.press(p, "alt");
            p.zoomAt(-1, [1 0.5]);
            testCase.verifyEqual([p.Axes.XLim p.Axes.YLim], [-2 2 -1 1]);
            p.Figure.WindowButtonUpFcn(p.Figure, struct());
        end

        function aSecondButtonDuringADragLeavesNoMouseCallback(testCase)
            [~, p] = testCase.open(["x'=y" "y'=-x-0.2*y" "init x=1,y=0"]);
            testCase.press(p, "alt");
            testCase.press(p, "extend");
            p.Figure.WindowButtonUpFcn(p.Figure, struct());
            testCase.verifyEmpty(p.Figure.WindowButtonMotionFcn);
            testCase.verifyEmpty(p.Figure.WindowButtonUpFcn);
        end

        function everyRunLineKeepsItsRunThroughARedraw(testCase)
            [~, p] = testCase.open(["x'=y" "y'=-x-0.2*y" "init x=1,y=0"]);
            p.addTrajectory(0.5, 0.5);
            p.addTrajectory(-1, 0.2);
            p.refreshTheme();
            lines = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.assertNumElements(lines, numel(p.Items));
            for h = reshape(lines, 1, [])
                run = getappdata(h, "pcRun");
                testCase.assertClass(run, "phasecont.Trajectory");
                testCase.verifyEqual([h.XData(1) h.YData(1)], run.X(1, :));
            end
        end

        function theWheelOfThePlaneLeavesTheOtherViewsTheirZoom(testCase)
            [st, p] = testCase.open(["x'=y" "y'=-x-0.2*y" "init x=1,y=0"]);
            testCase.assertNotEmpty(p.Figure.WindowScrollWheelFcn);
            % A wheel callback of the window stops the zoom of every axes.
            st.show("LaTeX");
            testCase.verifyEmpty(p.Figure.WindowScrollWheelFcn);
            % The narrow layout shows the diagram alone, and MATLAB gives its
            % axes no zoom: the callback is there for it.
            st.show("Diagram");
            testCase.verifyNotEmpty(p.Figure.WindowScrollWheelFcn);
            views = findobj(st.Figure, "Tag", "pc-view-tabs");
            views.SelectedTab = findobj(views, "Tag", "pc-view-workspace");
            testCase.verifyNotEmpty(p.Figure.WindowScrollWheelFcn);
        end

        function aValueWithDecimalsHasRoomInThePointsList(testCase)
            [st, p] = testCase.open(["x'=1.5*x-x*y" "y'=x*y-3*y" "init x=1,y=1"]);
            p.setWindow([-1 6 -1 4]);
            tbl = findobj(st.Figure, "Tag", "pc-auto-table");
            testCase.assertEqual(size(tbl.Data, 1), 2);
            testCase.assertTrue(any(abs([tbl.Data{:, 2}] - 1.5) < 1e-9));
            % The list shows 1.5 as 1.5000, six characters.
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{2}, 50);
        end

        function anExponentHasRoomInThePointsList(testCase)
            [st, p] = testCase.open(["x'=x-250000.5" "y'=y-4e-7" "init x=1,y=0"]);
            p.setWindow([0 5e5 0 1e-6]);
            tbl = findobj(st.Figure, "Tag", "pc-auto-table");
            testCase.assertEqual(size(tbl.Data, 1), 1);
            % The list shows these as 2.5000e+05 and 4.0000e-07.
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{1}, 75);
            testCase.verifyGreaterThanOrEqual(tbl.ColumnWidth{2}, 75);
        end

        function theTitleOfAPopOutOfALongModelIsBroken(testCase)
            [~, p] = testCase.open([ ...
                "membrane'=(current-sodium*(membrane-50)-potassium*(membrane+77))/capacity" ...
                "sodium'=(na_open-sodium)/na_time" ...
                "potassium'=(k_open-potassium)/k_time" ...
                "par current=10,capacity=1,na_open=0.5,na_time=1" ...
                "par k_open=0.5,k_time=1"]);
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig));
            ax = findobj(fig, "Type", "axes");
            lines = string(ax.Title.String);
            testCase.verifyLessThanOrEqual(max(strlength(lines)), 81, strjoin(lines, newline));
            testCase.verifyTrue(any(startsWith(lines, "sodium' =")), strjoin(lines, newline));
        end

    end

    methods (Access = private)

        function [st, p] = open(testCase, lines)
            m = phasecont.Model.fromSource(join([lines "done" ""], newline));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function pickZ(~, st, name)
            list = findobj(st.Figure, "Tag", "pc-z-axis");
            list.Value = char(name);
            list.ValueChangedFcn(list, struct());
        end

        function press(~, p, kind)
            p.Figure.SelectionType = char(kind);
            p.Axes.ButtonDownFcn(p.Axes, struct());
        end

    end
end
