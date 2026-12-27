classdef EasePickTest < matlab.unittest.TestCase
    % The picked equilibrium stays picked when a parameter moves, and a click
    % on a marked equilibrium picks it.

    properties (Constant)
        % Saddle node pair: x = +-sqrt(a), y = 0.
        Pair = "par a=1,b=0.5" + newline + "x'=x^2-a" + newline + "y'=-y*b" + ...
            newline + "init x=0,y=1" + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function theBoxOfTheTableKeepsThePick(testCase)
            st = testCase.studio();
            p = st.Plane;
            testCase.assertNumElements(p.AutoEquilibria, 2);
            k = testCase.at(p, 1);
            p.selectPoint(k);
            name = testCase.pickedName(p);
            testCase.edit(st, "a", 2);
            testCase.verifyEqual(p.SelectedPoint.U(1), sqrt(2), AbsTol = 1e-8);
            testCase.verifyEqual(testCase.pickedName(p), name);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-selected-point"), 1);
            testCase.verifyEqual(st.SelectedPoint.U, p.SelectedPoint.U);
            testCase.verifySubstring(p.Status, name + " stays picked");
        end

        function aSliderDragKeepsThePickAndSoDoesASliceValue(testCase)
            st = testCase.studio();
            p = st.Plane;
            p.selectPoint(testCase.at(p, -1));
            p.dragParameter("a", 1.5, false);
            testCase.verifyEqual(p.SelectedPoint.U(1), -sqrt(1.5), AbsTol = 1e-8);
            p.dragParameter("a", 2, false);
            p.dragParameter("a", 2, true);
            testCase.verifyEqual(p.SelectedPoint.U(1), -sqrt(2), AbsTol = 1e-8);
            p.dragStart("y", 0.25);
            testCase.verifyEqual(p.SelectedPoint.U(1), -sqrt(2), AbsTol = 1e-8);
        end

        function aPointThatGoesIsDroppedAndTheStatusSaysSo(testCase)
            st = testCase.studio();
            p = st.Plane;
            p.selectPoint(testCase.at(p, 1));
            testCase.edit(st, "a", -1);
            testCase.verifyEqual(p.SelectedIndex, 0);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-selected-point"));
            testCase.verifySubstring(p.Status, "is no longer picked");
        end

        function theScriptCallsClearThePickAsBefore(testCase)
            st = testCase.studio();
            p = st.Plane;
            p.selectPoint(1);
            p.setParameter("a", 2);
            testCase.verifyEqual(p.SelectedIndex, 0);
            p.selectPoint(1);
            p.setSlice("y", 0.5);
            testCase.verifyEqual(p.SelectedIndex, 0);
            p.selectPoint(1);
            p.setWindow([-3 3 -3 3]);
            testCase.verifyEqual(p.SelectedIndex, 0);
        end

        function aClickOnAMarkPicksAndStartsNoRun(testCase)
            st = testCase.studio();
            p = st.Plane;
            n = numel(p.Items);
            k = testCase.at(p, -1);
            u = p.AutoEquilibria(k).U;
            testCase.verifyTrue(p.pickNear([u(1) u(2)] + testCase.pixels(p, 7, 0)));
            testCase.verifyEqual(p.SelectedIndex, k);
            testCase.verifyEqual(numel(p.Items), n);
            testCase.verifySubstring(p.Status, "click more than 8 px");
            testCase.verifyEqual(st.SelectedPoint.U, u);
            p.selectPoint(0);
            testCase.verifyFalse(p.pickNear([u(1) u(2)] + testCase.pixels(p, 9, 0)));
            testCase.verifyFalse(p.pickNear([u(1) u(2)] + testCase.pixels(p, 6, 6)));
            testCase.verifyEqual(p.SelectedIndex, 0);
        end

        function scriptsAndOtherModesStillRunOnAMark(testCase)
            st = testCase.studio();
            p = st.Plane;
            u = p.AutoEquilibria(testCase.at(p, -1)).U;
            n = numel(p.Items);
            p.clickAt(u(1), u(2));
            testCase.verifyGreaterThan(numel(p.Items), n);
            testCase.verifyEqual(p.SelectedIndex, 0);
            p.setClickMode("Equilibrium");
            testCase.verifyFalse(p.pickNear([u(1) u(2)]));
            p.setClickMode("Integrate");
            testCase.verifyTrue(p.pickNear([u(1) u(2)]));
        end
    end

    methods
        function st = studio(testCase)
            file = string(tempname) + ".ode";
            writelines(testCase.Pair, file);
            testCase.addTeardown(@() delete(file));
            m = phasecont.Model(file);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            st.Plane.setWindow([-3 3 -2 2]);
            drawnow;
        end

        function k = at(~, p, sign)
            % The row of the point on the side SIGN of x.
            u = [p.AutoEquilibria.U];
            k = find(sign * u(1, :) > 0, 1);
        end

        function name = pickedName(~, p)
            h = findobj(p.Axes, "Tag", "pc-point-name");
            ring = findobj(p.Axes, "Tag", "pc-selected-point");
            d = arrayfun(@(t) hypot(t.UserData(1) - ring.XData, t.UserData(2) - ring.YData), h);
            [~, k] = min(d);
            name = string(h(k).String);
        end

        function edit(testCase, st, name, value)
            % The cell of the Parameters table, as a user types it.
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            row = find(string(tbl.Data.Parameter) == name, 1);
            tbl.Data.Value(row) = value;
            tbl.CellEditCallback(tbl, struct("Indices", [row 2], "NewData", value, ...
                "PreviousData", st.Plane.Params(row), "EditData", char(string(value))));
        end

        function d = pixels(~, p, dx, dy)
            % The data lengths of DX and DY pixels of the plot box.
            ax = p.Axes;
            ip = ax.InnerPosition;
            d = [dx * diff(ax.XLim) / ip(3), dy * diff(ax.YLim) / ip(4)];
        end
    end
end
