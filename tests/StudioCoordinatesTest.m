classdef StudioCoordinatesTest < matlab.unittest.TestCase
    % Tests the coordinate systems of the phase-plane app (1.0.2) with the
    % plane inside the Studio window (1.1.0): the Coordinates list works on
    % a 2D and a 3D model and back, the status line and the points list keep
    % working, the Ensemble panel runs on a non-Euclidean plane (a grid over
    % the display window, mapped by the inverse of the coordinates) and moves
    % its marks on a change of coordinates, the diagram
    % click draws a cycle in plot coordinates, and a session, a script and
    % a pop-out keep the coordinates. The windows are hidden and every
    % ensemble runs on the CPU.

    properties (Constant)
        PolarSrc = "par mu=1" + newline + "r'=mu*r*(1-r^2)" + newline + "theta'=1" + newline + ...
            "init r=0.5,theta=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Sink = "par a=1, b=2" + newline + "x'=-a*x" + newline + "y'=-b*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        ThreeSrc = "par mu=1" + newline + "r'=mu*r*(1-r^2)" + newline + "theta'=1" + newline + ...
            "z'=-z" + newline + "init r=0.5,theta=0,z=1" + newline + ...
            "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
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
        function [st, m] = makeStudio(testCase, src, varargin)
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m, varargin{:});
            testCase.addTeardown(@() delete(st));
            testCase.assertClass(st.Plane, "phasecont.app.PhasePlane");
        end

        function pick(~, dd, value)
            % Choose VALUE in a drop-down list and run its callback, as the
            % user does.
            dd.Value = char(value);
            dd.ValueChangedFcn(dd, struct("Value", char(value), "PreviousValue", ""));
        end
    end

    methods (Test)
        function everySystemSwitchesOnA2DModelAndBack(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            p = st.Plane;
            p.setT(10);
            p.showField(true);
            testCase.verifyEqual(p.Coordinates, "euclidean");
            p.setCoordinates("polar");
            testCase.verifyEqual(p.Coordinates, "polar");
            testCase.verifyEqual(p.ZIndex, 0);
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-field-head"));
            testCase.verifySubstring(p.Status, "Coordinates: " + p.Coordinates);
            % The unit circle of r' = r(1 - r^2) is the limit cycle; a click
            % at (0.5, 0) starts a run in model coordinates.
            tr = p.clickAt(0.5, 0);
            testCase.verifyNotEmpty(tr);
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-trajectory"));
            testCase.verifyError(@() p.setCoordinates("cylindrical"), "phasecont:app:coordinates");
            testCase.verifyEqual(p.Coordinates, "polar");
            p.setCoordinates("euclidean");
            testCase.verifyEqual(p.Coordinates, "euclidean");
            testCase.verifySubstring(p.Status, "Coordinates: " + p.Coordinates);
            p.setGrid("polar");
            testCase.verifyEqual(p.Grid, "polar");
            p.setGrid("none");
        end

        function everySystemSwitchesOnA3DModelAndBack(testCase)
            st = testCase.makeStudio(testCase.ThreeSrc);
            p = st.Plane;
            p.setT(10);
            p.showField(true);
            for sys = ["cylindrical" "spherical"]
                for conv = ["math" "iso"]
                    if sys == "cylindrical" && conv == "iso"
                        continue
                    end
                    p.setCoordinates(sys, conv);
                    testCase.verifyEqual(p.Coordinates, sys);
                    testCase.verifyGreaterThan(p.ZIndex, 0, sys + " " + conv);
                    testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-field-head"));
                    testCase.verifySubstring(p.Status, "Coordinates: " + p.Coordinates);
                    p.setCoordinates("euclidean");
                    testCase.verifyEqual(p.Coordinates, "euclidean");
                end
            end
            p.setCoordinates("polar");
            testCase.verifyEqual(p.Coordinates, "polar");
            testCase.verifyEqual(p.ZIndex, 0);
            % Back to the 3D view of a Euclidean plane.
            p.setCoordinates("euclidean");
            p.setZAxis("z");
            testCase.verifyGreaterThan(p.ZIndex, 0);
        end

        function theEnsembleStartsEqualTheInverseOfTheDisplayGrid(testCase)
            % On a polar plane the start grid is the grid the user sees,
            % over the display window; each point is mapped to model
            % coordinates by coordMap.inverse, as a click is.
            st = testCase.makeStudio(testCase.PolarSrc);
            e = st.Ensembler;
            p = st.Plane;
            e.setGrid(3);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
            p.setCoordinates("polar");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyFalse(st.Busy);
            w = p.Window;
            [gx, gy] = ndgrid(linspace(w(1), w(2), 3), linspace(w(3), w(4), 3));
            want = phasecont.internal.coordMap.inverse("polar", "math", [gx(:) gy(:)]).';
            testCase.verifyEqual(e.X0(1:2, :), want, AbsTol = 1e-14);
            testCase.verifyGreaterThan(min(e.X0(2, :)), -pi - 1e-12);
            testCase.verifyLessThanOrEqual(max(e.X0(2, :)), pi);
            testCase.verifyEqual(e.Dropped, 0);
            testCase.verifyEqual(e.Members, 9);
        end

        function gridPointsWithNoModelCoordinatesAreDroppedAndCounted(testCase)
            % A window of +-realmax on a polar plane: the four corners of a
            % 3 by 3 grid have hypot(x, y) = Inf, so the inverse gives no
            % model coordinates there. They are dropped and counted, the
            % other five points run, and the status line says so.
            src = "par mu=1" + newline + "r'=0" + newline + "theta'=mu" + newline + ...
                "init r=0.5,theta=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline;
            st = testCase.makeStudio(src);
            e = st.Ensembler;
            p = st.Plane;
            p.setCoordinates("polar");
            p.setWindow([-realmax realmax -realmax realmax]);
            e.setGrid(3);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
            e.start();
            testCase.verifySubstring(st.Status, "4 grid points of the window had no model coordinates and were dropped.");
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(e.Dropped, 4);
            testCase.verifyEqual(e.Members, 5);
            testCase.verifyEqual(size(e.X0, 2), 5);
            % The kept points are the ones on the axes and the origin, in
            % grid order (x runs fastest): (0, -R), (-R, 0), (0, 0), (R, 0), (0, R).
            testCase.verifyEqual(e.X0(1, :), [realmax realmax 0 realmax realmax]);
            testCase.verifyEqual(e.X0(2, :), [-pi/2 pi 0 0 pi/2], AbsTol = 1e-15);
            testCase.verifyTrue(all(isfinite(e.X0), "all"));
            testCase.verifyEqual(string(e.Result.Status(:)).', repmat("ok", 1, 5));
            % r' = 0: r is unchanged and theta' = 1 over T = 1.
            testCase.verifyEqual(e.Result.Final(1, :), e.X0(1, :));
            testCase.verifyEqual(e.Result.Final(2, :), e.X0(2, :) + 1, AbsTol = 1e-6);
            testCase.verifyEqual(e.Summary(:, 1:2), {'ok', 5});
            testCase.verifySubstring(st.Status, "5 members");
            testCase.verifySubstring(st.Status, "4 grid points of the window had no model coordinates and were dropped.");
            dots = findobj(p.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNumElements(dots, 1);
            testCase.verifyNumElements(dots.XData, 5);
            % A later run with every point mapped drops none.
            p.setWindow([-2 2 -2 2]);
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyEqual(e.Dropped, 0);
            testCase.verifyEqual(e.Members, 9);
            testCase.verifyEqual(strfind(st.Status, "dropped"), []);
        end

        function aWindowWhoseEveryGridPointIsDroppedIsRefused(testCase)
            % Every point of a 2 by 2 grid over [0.9 R, R] squared has
            % hypot(x, y) > realmax: nothing maps, so the start is refused
            % with phasecont:app:badOption and no run begins.
            src = "par mu=1" + newline + "r'=0" + newline + "theta'=mu" + newline + ...
                "init r=0.5,theta=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline;
            st = testCase.makeStudio(src);
            e = st.Ensembler;
            p = st.Plane;
            p.setCoordinates("polar");
            p.setWindow(0.9 * realmax * [1 1 1 1] + realmax * [0 0.1 0 0.1]);
            e.setGrid(2);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
            testCase.verifyError(@() e.start(), "phasecont:app:badOption");
            testCase.verifyFalse(st.Busy);
            testCase.verifyFalse(e.Busy);
            testCase.verifyEqual(e.Dropped, 4);
            testCase.verifyEmpty(e.Result);
        end

        function polarEndStatesOfTheLimitCycleLandOnTheUnitCircle(testCase)
            % r' = r(1 - r^2), theta' = 1: every start with r > 0 ends on
            % r = 1, which is the unit circle in the display.
            st = testCase.makeStudio(testCase.PolarSrc);
            e = st.Ensembler;
            e.setGrid(4);
            e.setT(8);
            e.setPrecision("double");
            e.setRtol(1e-10);
            e.setAtol(1e-12);
            e.setBackend("cpu");
            st.Plane.setCoordinates("polar");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            dots = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNotEmpty(dots);
            r = hypot(dots.XData(:), dots.YData(:));
            testCase.verifyEqual(numel(r), 16);
            testCase.verifyEqual(r, ones(16, 1), AbsTol = 1e-6);
            testCase.verifySubstring(st.Status, "16 members");
        end

        function aSphericalEnsembleRunsInThreeD(testCase)
            src = "par mu=1" + newline + "rho'=mu*rho*(1-rho^2)" + newline + "theta'=1" + newline + ...
                "phi'=0" + newline + "init rho=0.5,theta=0,phi=1" + newline + ...
                "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline;
            st = testCase.makeStudio(src);
            p = st.Plane;
            e = st.Ensembler;
            p.setCoordinates("spherical");
            e.setGrid(4);
            e.setT(8);
            e.setPrecision("double");
            e.setRtol(1e-10);
            e.setAtol(1e-12);
            e.setBackend("cpu");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(size(e.X0, 2) + e.Dropped, 64);
            dots = findobj(p.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNotEmpty(dots);
            rad = sqrt(dots.XData(:).^2 + dots.YData(:).^2 + dots.ZData(:).^2);
            % phi' = 0 and rho -> 1: the end states lie on the unit sphere.
            testCase.verifyEqual(rad, ones(numel(rad), 1), AbsTol = 1e-6);
            testCase.verifyGreaterThan(numel(rad), 0);
        end

        function switchingCoordinatesAfterARunRedrawsTheMarks(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            e = st.Ensembler;
            p = st.Plane;
            e.setGrid(3);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
            p.setCoordinates("polar");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            dots = findobj(p.Axes, "Tag", "pc-ensemble-end");
            polarXY = [dots.XData(:) dots.YData(:)];
            F = e.Result.Final.';
            testCase.verifyEqual(polarXY, [F(:, 1) .* cos(F(:, 2)), F(:, 1) .* sin(F(:, 2))], AbsTol = 1e-12);
            p.setCoordinates("euclidean");
            dots = findobj(p.Axes, "Tag", "pc-ensemble-end");
            testCase.verifyEqual([dots.XData(:) dots.YData(:)], F(:, 1:2), AbsTol = 1e-12);
            testCase.verifySubstring(st.Status, "The ensemble marks follow the new plane coordinates.");
            p.setCoordinates("polar");
            dots = findobj(p.Axes, "Tag", "pc-ensemble-end");
            testCase.verifyEqual([dots.XData(:) dots.YData(:)], polarXY, AbsTol = 1e-12);
        end

        function theEnsembleMarksFollowTheCoordinates(testCase)
            st = testCase.makeStudio(testCase.Sink);
            e = st.Ensembler;
            e.setGrid(3);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            dots = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNotEmpty(dots);
            raw = [dots.XData(:) dots.YData(:)];
            st.Plane.setCoordinates("polar");
            dots = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.assertNotEmpty(dots);
            % The end states are model states (r, theta); the marks sit at
            % (r cos(theta), r sin(theta)).
            testCase.verifyEqual([dots.XData(:) dots.YData(:)], ...
                [raw(:, 1) .* cos(raw(:, 2)), raw(:, 1) .* sin(raw(:, 2))], AbsTol = 1e-12);
            testCase.verifySubstring(st.Status, "The ensemble marks follow the new plane coordinates.");
            st.Plane.setCoordinates("euclidean");
            dots = findobj(st.Plane.Axes, "Tag", "pc-ensemble-end");
            testCase.verifyEqual([dots.XData(:) dots.YData(:)], raw, AbsTol = 1e-12);
        end

        function theListsOfThePlaneDriveTheCoordinatesInsideStudio(testCase)
            st = testCase.makeStudio(testCase.ThreeSrc);
            p = st.Plane;
            e = st.Ensembler;
            e.setGrid(2);
            e.setT(1);
            e.setPrecision("double");
            e.setRtol(1e-8);
            e.setAtol(1e-10);
            e.setBackend("cpu");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            coord = findobj(st.Figure, "Tag", "pc-coordinates");
            conv = findobj(st.Figure, "Tag", "pc-convention");
            grid = findobj(st.Figure, "Tag", "pc-grid-list");
            left = coord.Parent.Parent;
            testCase.verifyEqual(left.RowHeight{15}, 0);
            testCase.pick(coord, "spherical");
            testCase.verifyEqual(p.Coordinates, "spherical");
            testCase.verifyEqual(p.Convention, "math");
            testCase.verifyEqual(left.RowHeight{15}, 22);
            testCase.verifyTrue(logical(conv.Visible));
            testCase.verifySubstring(st.Status, "The ensemble marks follow the new plane coordinates.");
            e.start();
            testCase.verifyTrue(e.waitRun(60));
            testCase.pick(conv, "ISO 80000-2");
            testCase.verifyEqual(p.Convention, "iso");
            testCase.pick(coord, "cylindrical");
            testCase.verifyEqual(p.Coordinates, "cylindrical");
            testCase.verifyEqual(left.RowHeight{15}, 0);
            e.start();
            testCase.verifyTrue(e.waitRun(60));
            testCase.pick(grid, "spherical");
            testCase.verifyEqual(p.Grid, "spherical");
            testCase.verifyEqual(left.RowHeight{15}, 22);
            testCase.pick(grid, "none");
            testCase.pick(coord, "euclidean");
            testCase.verifyEqual(p.Coordinates, "euclidean");
            testCase.verifyFalse(st.Busy);
        end

        function aSystemTheModelCannotUseLandsInTheStatusLine(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            p = st.Plane;
            coord = findobj(st.Figure, "Tag", "pc-coordinates");
            testCase.pick(coord, "polar");
            testCase.pick(coord, "cylindrical");
            testCase.verifyEqual(p.Coordinates, "polar");
            testCase.verifyEqual(string(coord.Value), "polar");
            testCase.verifyNotEmpty(char(p.Status));
            testCase.verifyFalse(contains(p.Status, "Coordinates: cylindrical"));
        end

        function theDiagramClickMovesAPolarPlane(testCase)
            src = "par mu=0.5" + newline + "r'=mu*r*(1-r)" + newline + "theta'=sin(theta)" + newline + ...
                "init r=0.5,theta=0.5" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2, total=20" + newline + "done" + newline;
            st = testCase.makeStudio(src);
            p = st.Plane;
            p.setCoordinates("polar");
            testCase.assertNotEmpty(p.AutoEquilibria);
            [~, k] = min(arrayfun(@(q) abs(q.U(1) - 1) + abs(q.U(2)), p.AutoEquilibria));
            p.selectPoint(k);
            testCase.verifyEqual(p.SelectedPoint.U(:).', [1 0], AbsTol = 1e-8);
            r = st.Runner;
            r.setFree("mu");
            r.setBounds([0.2 2]);
            r.setSteps(40);
            r.setMore("Hmax = 0.5");
            r.start();
            testCase.assertTrue(r.waitRun(60));
            br = r.Branches{1};
            j = round(numel(br.Alpha) / 2);
            r.clickDiagram(br.Alpha(j), br.U(j, 1));
            testCase.verifyEqual(p.Params(1), br.Alpha(j), AbsTol = 1e-12);
            mark = findobj(p.Axes, "Tag", "pc-moved-state");
            testCase.assertNotEmpty(mark);
            u = br.U(j, 1:2);
            testCase.verifyEqual([mark.XData mark.YData], ...
                [u(1) * cos(u(2)) u(1) * sin(u(2))], AbsTol = 1e-10);
        end

        function theParametersPanelKeepsRoomForThreeRowsInAnyCoordinates(testCase)
            % In the 1.0.2 window the parameter table kept 88 px (a header
            % and three rows) whatever the other rows needed. In Studio the
            % table is in the Parameters panel, a fixed row of the left
            % column: the panel less its title and padding must keep 88 px,
            % and a change of coordinates must not change it.
            st = testCase.makeStudio(testCase.PolarSrc);
            panel = findobj(st.Figure, "Tag", "pc-panel-Parameters");
            grid = panel.Parent;
            for sz = [1100 700; 1440 860]'
                st.Figure.Position = [20 20 sz(1) sz(2)];
                st.applyLayout();
                for sys = ["euclidean" "polar"]
                    st.Plane.setCoordinates(sys);
                    h = grid.RowHeight{2};
                    testCase.verifyTrue(isnumeric(h), "the Parameters row has a fixed height");
                    testCase.verifyGreaterThanOrEqual(h - 8 - 28, 88, sys + " at " + sz(1));
                end
            end
            tbl = findobj(panel, "Type", "uitable");
            testCase.verifyEqual(height(tbl.Data), 1);
        end

        function theDiagramClickDrawsACycleInPlotCoordinates(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            p = st.Plane;
            p.setT(10);
            p.showField(true);
            p.setCoordinates("polar");
            orbit = [1 0; 1 pi/2; 2 pi];
            p.moveTo("mu", 1.5, [1 0], orbit);
            testCase.verifyEqual(p.Params(1), 1.5);
            cyc = findobj(p.Axes, "Tag", "pc-moved-cycle");
            testCase.verifyNotEmpty(cyc);
            testCase.verifyEqual([cyc.XData(:) cyc.YData(:)], ...
                [1 0; 0 1; -2 0], AbsTol = 1e-12);
            mark = findobj(p.Axes, "Tag", "pc-moved-state");
            testCase.verifyEqual([mark.XData mark.YData], [1 0], AbsTol = 1e-12);
        end

        function aPointOfTheSingularSetIsNotAStartOfARun(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            p = st.Plane;
            p.setT(10);
            p.showField(true);
            p.setCoordinates("polar");
            testCase.assertNotEmpty(p.AutoSingular, "the origin is on the singular set");
            tbl = findobj(st.Figure, "Tag", "pc-auto-table");
            k = numel(p.AutoEquilibria) + 1;
            tbl.CellSelectionCallback(tbl, struct("Indices", [k 1]));
            testCase.verifyEmpty(p.SelectedPoint);
            testCase.verifySubstring(p.Status, "singular set");
            testCase.verifyError(@() p.selectPoint(k), "phasecont:app:badPoint");
        end

        function aSessionAndAScriptKeepTheCoordinates(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            p = st.Plane;
            p.setT(10);
            p.showField(true);
            p.setCoordinates("polar");
            p.setGrid("polar");
            p.clickAt(0.5, 0);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "polar coordinates");
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            st.saveSession(file);
            st.Plane.setCoordinates("euclidean");
            st.Plane.setGrid("none");
            st.openSession(file);
            testCase.verifyEqual(st.Plane.Coordinates, "polar");
            testCase.verifyEqual(st.Plane.Grid, "polar");
            % A file without the settings opens as Euclidean.
            plain = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(plain));
            st.Plane.setCoordinates("euclidean");
            st.Plane.setGrid("none");
            st.saveSession(plain);
            st.Plane.setCoordinates("polar");
            st.openSession(plain);
            testCase.verifyEqual(st.Plane.Coordinates, "euclidean");
        end

        function aPopOutKeepsTheEqualScales(testCase)
            st = testCase.makeStudio(testCase.PolarSrc);
            p = st.Plane;
            p.setT(10);
            p.showField(true);
            p.setCoordinates("polar");
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            ax = findobj(fig, "Type", "axes");
            testCase.verifyEqual(ax.DataAspectRatio, p.Axes.DataAspectRatio);
        end

        function theConstructorOptionsReachTheStudioPlane(testCase)
            m = phasecont.Model.fromSource(testCase.PolarSrc);
            testCase.addTeardown(@() delete(m));
            p = phasecont.app.PhasePlane(m, Visible = "off", Coordinates = "polar", Grid = "polar");
            testCase.addTeardown(@() delete(p));
            testCase.verifyEqual(p.Coordinates, "polar");
            testCase.verifyEqual(p.Grid, "polar");
            testCase.verifyClass(p.Figure, "matlab.ui.Figure");
            testCase.verifyNotEmpty(p.AutoSingular);
        end
    end
end
