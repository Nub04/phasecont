classdef CoordinatesTest < matlab.unittest.TestCase
    % Tests the coordinate systems of phasecont.app.PhasePlane (1.0.2):
    % polar, cylindrical and spherical (both conventions) model
    % coordinates, the guide grids and the click readout, and the session
    % settings. Every expected value is worked out in the test from a
    % closed form that the test states.

    properties (Constant)
        % r' = r (1 - r^2), theta' = 1: the unit circle is a stable limit
        % cycle, r(t) = 1 / sqrt(1 + (1/r0^2 - 1) exp(-2t)). In the
        % plane x = r cos(theta), y = r sin(theta) the field is
        % x' = x (1 - r^2) - y, y' = y (1 - r^2) + x, zero at the origin
        % with J = [1 -1; 1 1] (eigenvalues 1 +- i).
        Polar = "r'=r*(1-r^2)" + newline + "theta'=1" + newline + ...
            "init r=0.5,theta=0" + newline + "done" + newline
        % r' = 0, theta' = 1: rotation at the rate 1.
        PolarRotation = "r'=0" + newline + "theta'=1" + newline + ...
            "init r=1,theta=0" + newline + "done" + newline
        PolarSink = "r'=-r" + newline + "theta'=1" + newline + ...
            "init r=0.5,theta=0" + newline + "done" + newline
        PolarOut = "r'=1" + newline + "theta'=0" + newline + ...
            "init r=0.5,theta=0" + newline + "done" + newline
        Cylinder = "r'=0" + newline + "theta'=1" + newline + "z'=1" + newline + ...
            "init r=2,theta=0,z=0" + newline + "done" + newline
        SphereMath = "rho'=0" + newline + "theta'=1" + newline + "phi'=0" + newline + ...
            "init rho=2,theta=0,phi=1" + newline + "done" + newline
        % ISO 80000-2: (r, theta polar, phi azimuth); the azimuth turns.
        SphereIso = "r'=0" + newline + "theta'=0" + newline + "phi'=1" + newline + ...
            "init r=2,theta=1,phi=0" + newline + "done" + newline
        Rotation = "x'=y" + newline + "y'=-x" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Lorenz = "par s=10,r=28,b=2.6666666666666665" + newline + ...
            "x'=s*(y-x)" + newline + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
    end

    properties
        Dir
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods
        function [app, m] = makeApp(testCase, text, varargin)
            m = phasecont.Model.fromSource(text, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, "Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(app));
        end

        function h = linesOf(~, app, tag)
            h = findobj(app.Axes, "Tag", tag);
        end
    end

    methods (Test)
        % ---- polar, model coordinates ----

        function polarKeepsTheDefaultsOfEuclid(testCase)
            app = testCase.makeApp(testCase.Polar);
            testCase.verifyEqual(app.Coordinates, "euclidean");
            testCase.verifyEqual(app.Convention, "math");
            testCase.verifyEqual(app.Grid, "none");
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyEqual(string(app.Axes.XLabel.String), "r");
            testCase.verifyEqual(string(app.Axes.YLabel.String), "theta");
        end

        function polarWindowAndLabels(testCase)
            % The r range is Init +/- max(1, |Init|) = [-0.5 1.5]; the display
            % window is the square that holds r up to 1.5.
            app = testCase.makeApp(testCase.Polar, Coordinates = "polar");
            testCase.verifyEqual(app.Window, [-1.5 1.5 -1.5 1.5]);
            testCase.verifyEqual(string(app.Axes.XLabel.String), "x = r cos(theta)");
            testCase.verifyEqual(string(app.Axes.YLabel.String), "y = r sin(theta)");
            lab = findobj(app.Figure, "Type", "uilabel", "Text", "r");
            testCase.verifyNumElements(lab, 1);
        end

        function polarTrajectoryEndsOnTheUnitCircle(testCase)
            % From r0 = 0.5 the radius tends to 1, and theta = t, so the display
            % end point is (cos T, sin T) up to exp(-2T).
            app = testCase.makeApp("@ total=30" + newline + testCase.Polar, Coordinates = "polar");
            tr = app.clickAt(0.5, 0);
            testCase.verifyEqual(tr.X0(:).', [0.5 0], AbsTol = 1e-14);
            h = testCase.linesOf(app, "pc-trajectory");
            testCase.assertNumElements(h, 1);
            x = h.XData(:);
            y = h.YData(:);
            testCase.verifyEqual(x(1)^2 + y(1)^2, 0.25, AbsTol = 1e-14);
            testCase.verifyEqual(x(end)^2 + y(end)^2, 1, AbsTol = 1e-9);
            testCase.verifyEqual([x(end) y(end)], [cos(30) sin(30)], AbsTol = 1e-6);
            st = testCase.linesOf(app, "pc-start");
            testCase.verifyEqual([st.XData st.YData], [0.5 0], AbsTol = 1e-14);
        end

        function polarClickIsInverted(testCase)
            % The click (-1, 0) is r = 1, theta = pi (not -pi), (0.3, 0.4) is r = 0.5 and
            % theta = atan2(0.4, 0.3), (0, -2) is r = 2, theta = -pi/2.
            app = testCase.makeApp("@ total=1" + newline + testCase.PolarRotation, Coordinates = "polar");
            tr = app.clickAt(-1, 0);
            testCase.verifyEqual(tr.X0(:).', [1 pi], AbsTol = 1e-15);
            tr = app.clickAt(-1, -0);
            testCase.verifyEqual(tr.X0(:).', [1 pi], AbsTol = 1e-15);
            tr = app.clickAt(0.3, 0.4);
            testCase.verifyEqual(tr.X0(:).', [0.5 atan2(0.4, 0.3)], AbsTol = 1e-15);
            tr = app.clickAt(0, -2);
            testCase.verifyEqual(tr.X0(:).', [2 -pi/2], AbsTol = 1e-15);
            testCase.verifyTrue(contains(app.Status, "Click at display (0, -2)"));
        end

        function polarFieldIsPushedForward(testCase)
            % r' = 0, theta' = 1 at the display point (x, y) moves it along (-y, x).
            % The arrow is that vector normalized in the metric where each axis is
            % scaled by its range, times the cell size 0.8 range / 19.
            app = testCase.makeApp(testCase.PolarRotation, Coordinates = "polar");
            app.setWindow([-1 3 -2 2]);
            app.showField(true);
            q = testCase.linesOf(app, "pc-field");
            testCase.assertNumElements(q, 1);
            X = q.XData;
            Y = q.YData;
            for p = [3 5; 14 7; 19 19; 2 11]'
                i = p(1);
                j = p(2);
                x = X(j, i);
                y = Y(j, i);
                sx = -y / 4;
                sy = x / 4;
                len = hypot(sx, sy);
                testCase.verifyEqual(q.UData(j, i), sx / len * 0.8 * 4 / 19, AbsTol = 1e-12);
                testCase.verifyEqual(q.VData(j, i), sy / len * 0.8 * 4 / 19, AbsTol = 1e-12);
            end
        end

        function polarFieldIsMaskedOnTheSingularPoint(testCase)
            % The window [0 1 0 1] has the grid point (0, 0), where r = 0: no arrow there
            % and no NaN anywhere. At (1, 1) the field of the model is
            % (-1, 1)/sqrt(2) scaled by the metric.
            app = testCase.makeApp(testCase.PolarRotation, Coordinates = "polar");
            app.setWindow([0 1 0 1]);
            app.showField(true);
            q = testCase.linesOf(app, "pc-field");
            testCase.verifyEqual(q.UData(1, 1), 0);
            testCase.verifyEqual(q.VData(1, 1), 0);
            testCase.verifyTrue(all(isfinite(q.UData), "all") && all(isfinite(q.VData), "all"));
            testCase.verifyEqual(q.UData(20, 20), -0.8 / 19 / sqrt(2), AbsTol = 1e-12);
            testCase.verifyEqual(q.VData(20, 20), 0.8 / 19 / sqrt(2), AbsTol = 1e-12);
        end

        function polarFieldOfTheLimitCycleModel(testCase)
            % Display field (x (1 - r^2) - y, y (1 - r^2) + x) at (1.5, 0.5)... the grid
            % point of [-1.5 1.5]^2 with indices (i, j) = (20, 14): x = 1.5, y = -1.5 + 13*3/19.
            app = testCase.makeApp(testCase.Polar, Coordinates = "polar");
            app.showField(true);
            q = testCase.linesOf(app, "pc-field");
            i = 20;
            j = 14;
            x = q.XData(j, i);
            y = q.YData(j, i);
            r2 = x^2 + y^2;
            gx = x * (1 - r2) - y;
            gy = y * (1 - r2) + x;
            len = hypot(gx / 3, gy / 3);
            testCase.verifyEqual(q.UData(j, i), gx / 3 / len * 0.8 * 3 / 19, AbsTol = 1e-12);
            testCase.verifyEqual(q.VData(j, i), gy / 3 / len * 0.8 * 3 / 19, AbsTol = 1e-12);
        end

        function polarOriginIsAnUnstableSpiral(testCase)
            % The model has no equilibrium (theta' = 1), but the display field
            % vanishes at the origin with J = [1 -1; 1 1], eigenvalues 1 +- i.
            app = testCase.makeApp(testCase.Polar, Coordinates = "polar");
            testCase.verifyEmpty(app.AutoEquilibria);
            testCase.assertNumElements(app.AutoSingular, 1);
            s = app.AutoSingular;
            testCase.verifyEqual(s.Display, [0 0]);
            testCase.verifyEqual(s.Jacobian, [1 -1; 1 1], AbsTol = 1e-6);
            testCase.verifyEqual(sort(imag(s.Eigenvalues)), [-1; 1], AbsTol = 1e-6);
            testCase.verifyEqual(real(s.Eigenvalues), [1; 1], AbsTol = 1e-6);
            testCase.verifyTrue(contains(s.Type, "unstable spiral"));
            testCase.verifyFalse(s.Stable);
            testCase.verifyNumElements(testCase.linesOf(app, "pc-auto-equilibrium"), 1);
            tbl = findobj(app.Figure, "Tag", "pc-auto-table");
            testCase.verifyEqual(size(tbl.Data, 1), 1);
            testCase.verifyTrue(contains(string(tbl.Data{1, 3}), "unstable spiral"));
            testCase.verifyEqual(tbl.Data{1, 2}, '-');
        end

        function polarOriginOfASinkIsStable(testCase)
            % r' = -r, theta' = 1: x' = -x - y, y' = -y + x, J = [-1 -1; 1 -1].
            app = testCase.makeApp(testCase.PolarSink, Coordinates = "polar");
            testCase.assertNumElements(app.AutoSingular, 1);
            s = app.AutoSingular;
            testCase.verifyEqual(s.Jacobian, [-1 -1; 1 -1], AbsTol = 1e-6);
            testCase.verifyTrue(contains(s.Type, "stable spiral") && ~contains(s.Type, "unstable"));
            testCase.verifyTrue(s.Stable);
        end

        function polarOriginIsNotAnEquilibriumWhenTheFieldIsRadial(testCase)
            % r' = 1, theta' = 0 gives the display field (x, y)/r: unit length near
            % the origin, so there is no equilibrium there.
            app = testCase.makeApp(testCase.PolarOut, Coordinates = "polar");
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyEmpty(app.AutoEquilibria);
        end

        function polarRegularEquilibriaAreMergedInDisplaySpace(testCase)
            % r' = r (1 - r), theta' = sin(theta) / 3: equilibria at r = 1 with
            % sin(theta) = 0, theta = 0 and theta = pi, that is the display points
            % (1, 0) and (-1, 0); theta = -pi and pi are one point.
            src = "r'=r*(1-r)" + newline + "theta'=sin(theta)/3" + newline + ...
                "init r=0.5,theta=0.5" + newline + "done" + newline;
            app = testCase.makeApp(src, Coordinates = "polar");
            P = zeros(0, 2);
            for pt = app.AutoEquilibria
                P(end+1, :) = [pt.U(1) * cos(pt.U(2)), pt.U(1) * sin(pt.U(2))]; %#ok<AGROW>
            end
            P = sortrows(round(P * 1e6) / 1e6);
            testCase.verifyEqual(P, [-1 0; 1 0], AbsTol = 1e-6);
        end

        function polarNullclinesAreTheModelsOwn(testCase)
            % r' = r (1 - r^2) = 0 on the circle r = 1 (and at r = 0); theta' = 1 never.
            app = testCase.makeApp(testCase.Polar, Coordinates = "polar");
            app.showNullclines(true);
            h = testCase.linesOf(app, "pc-nullcline");
            testCase.assertNumElements(h, 2);
            names = arrayfun(@(l) string(l.DisplayName), h);
            testCase.verifyEqual(sort(names(:)), sort(["r' = 0"; "theta' = 0"]));
            lr = h(arrayfun(@(l) string(l.UserData) == "r", h));
            rr = hypot(lr.XData, lr.YData);
            rr = rr(isfinite(rr));
            testCase.verifyTrue(any(abs(rr - 1) < 1e-6));
            testCase.verifyNotEmpty(app.Axes.Legend);
            testCase.verifyTrue(contains(app.Status, "r' = 0"));
            app.showNullclines(false);
            testCase.verifyEmpty(app.Axes.Legend);
        end

        function polarRefusesAZAxisAndMaps(testCase)
            app = testCase.makeApp(testCase.Lorenz, Coordinates = "polar");
            testCase.verifyEqual(app.ZIndex, 0);
            testCase.verifyError(@() app.setZAxis("z"), "phasecont:app:coordinates");
            map = "x(t+1)=0.5*x" + newline + "y(t+1)=0.5*y" + newline + "init x=1,y=1" + newline + "done" + newline;
            m = phasecont.Model.fromSource(map, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
            a2 = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(a2));
            testCase.verifyError(@() a2.setCoordinates("polar"), "phasecont:app:mapModel");
        end

        function euclidKeepsItsViewAfterAChangeAndBack(testCase)
            app = testCase.makeApp("@ total=1" + newline + testCase.Rotation);
            w = app.Window;
            app.setCoordinates("polar");
            testCase.verifyEqual(string(app.Axes.XLabel.String), "x = x cos(y)");
            app.setCoordinates("euclidean");
            testCase.verifyEqual(app.Window, w);
            testCase.verifyEqual(string(app.Axes.XLabel.String), "x");
            testCase.verifyEqual(string(app.Axes.YLabel.String), "y");
            testCase.verifyEmpty(app.Axes.Legend);
        end

        % ---- cylindrical and spherical ----

        function cylindricalRunIsAHelix(testCase)
            % r' = 0, theta' = 1, z' = 1 from r0 = 3, theta = 0, z = 0.5 is the helix
            % (3 cos t, 3 sin t, 0.5 + t).
            app = testCase.makeApp("@ total=10" + newline + testCase.Cylinder, Coordinates = "cylindrical");
            testCase.verifyEqual(app.ZIndex, 3);
            testCase.verifyEqual(app.Window, [-4 4 -4 4]);
            tr = app.clickAt3(3, 0, 0.5);
            testCase.verifyEqual(tr.X0(:).', [3 0 0.5], AbsTol = 1e-15);
            h = testCase.linesOf(app, "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(hypot(h.XData, h.YData), 3 * ones(size(h.XData)), AbsTol = 1e-9);
            testCase.verifyEqual(h.ZData(end), 10.5, AbsTol = 1e-9);
            t = tr.T(:).';
            testCase.verifyEqual(h.XData, 3 * cos(t), AbsTol = 1e-7);
            testCase.verifyEqual(h.YData, 3 * sin(t), AbsTol = 1e-7);
            testCase.verifyEqual(string(app.Axes.ZLabel.String), "z = z");
        end

        function sphericalMathRunIsAHorizontalCircle(testCase)
            % rho' = 0, theta' = 1 (azimuth), phi' = 0: the circle of radius
            % rho sin(phi) at the height rho cos(phi), rho = 2, phi = 1.
            app = testCase.makeApp("@ total=7" + newline + testCase.SphereMath, ...
                Coordinates = "spherical", Convention = "math");
            P0 = [2 * sin(1), 0, 2 * cos(1)];
            tr = app.clickAt3(P0(1), P0(2), P0(3));
            testCase.verifyEqual(tr.X0(:).', [2 0 1], AbsTol = 1e-14);
            h = testCase.linesOf(app, "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(hypot(h.XData, h.YData), 2 * sin(1) * ones(size(h.XData)), AbsTol = 1e-9);
            testCase.verifyEqual(h.ZData, 2 * cos(1) * ones(size(h.ZData)), AbsTol = 1e-9);
            testCase.verifyEqual(string(app.Axes.XLabel.String), "x = rho sin(phi) cos(theta)");
            testCase.verifyEqual(string(app.Axes.ZLabel.String), "z = rho cos(phi)");
        end

        function sphericalIsoRunIsTheMatchingCircle(testCase)
            % ISO 80000-2: r = 2, theta (polar) = 1, phi (azimuth) turns: the same circle.
            app = testCase.makeApp("@ total=7" + newline + testCase.SphereIso, ...
                Coordinates = "spherical", Convention = "iso");
            P0 = [2 * sin(1), 0, 2 * cos(1)];
            tr = app.clickAt3(P0(1), P0(2), P0(3));
            testCase.verifyEqual(tr.X0(:).', [2 1 0], AbsTol = 1e-14);
            h = testCase.linesOf(app, "pc-trajectory");
            testCase.verifyEqual(hypot(h.XData, h.YData), 2 * sin(1) * ones(size(h.XData)), AbsTol = 1e-9);
            testCase.verifyEqual(h.ZData, 2 * cos(1) * ones(size(h.ZData)), AbsTol = 1e-9);
            testCase.verifyEqual(string(app.Axes.XLabel.String), "x = r sin(theta) cos(phi)");
        end

        function sphericalFieldIsPushedForwardInBothConventions(testCase)
            % The azimuth rate 1 moves a display point (x, y, z) along (-y, x, 0).
            for conv = ["math" "iso"]
                if conv == "math"
                    src = testCase.SphereMath;
                else
                    src = testCase.SphereIso;
                end
                app = testCase.makeApp(src, Coordinates = "spherical", Convention = conv);
                app.setWindow([-2 2 -2 2]);
                app.setZWindow([-2 2]);
                app.showField(true);
                q = testCase.linesOf(app, "pc-field");
                testCase.assertNumElements(q, 1);
                % The grid point (i, j, k) = (6, 3, 2) of the 7-by-7-by-7 grid, off both axes.
                x = q.XData(3, 6, 2);
                y = q.YData(3, 6, 2);
                v = [-y x 0] / 4;
                v = v / norm(v);
                L = 0.8 / 6;
                testCase.verifyEqual([q.UData(3, 6, 2) q.VData(3, 6, 2) q.WData(3, 6, 2)], ...
                    v * L * 4, AbsTol = 1e-12);
                % On the polar axis (x = y = 0) the coordinates are singular: no arrow.
                testCase.verifyEqual([q.UData(4, 4, 2) q.VData(4, 4, 2) q.WData(4, 4, 2)], [0 0 0]);
            end
        end

        function threeDSystemsNeedTheZAxisAndPolarNotTheGrid(testCase)
            app = testCase.makeApp(testCase.Lorenz);
            app.setCoordinates("cylindrical");
            testCase.verifyEqual(app.ZIndex, 3);
            testCase.verifyError(@() app.setZAxis("(none)"), "phasecont:app:coordinates");
            app.setCoordinates("polar");
            testCase.verifyEqual(app.ZIndex, 0);
            app.setCoordinates("spherical", "iso");
            testCase.verifyEqual(app.ZIndex, 3);
            testCase.verifyEqual(app.Convention, "iso");
            % Choosing the axes again keeps a z variable.
            app.setAxes("y", "z");
            testCase.verifyEqual(app.ZIndex, 1);
            two = testCase.makeApp(testCase.Rotation);
            testCase.verifyError(@() two.setCoordinates("cylindrical"), "phasecont:app:coordinates");
        end

        function cylindricalClickOnTheSlicePlane(testCase)
            % clickRay meets the plane Z = z of the slice state: for the cylinder it is the slice
            % value of z, 0 here (Init z = 0). The ray from (1, 2, 5) to (1, 2, -5) meets
            % Z = 0 at (1, 2, 0), that is r = sqrt(5), theta = atan2(2, 1).
            app = testCase.makeApp("@ total=1" + newline + testCase.Cylinder, Coordinates = "cylindrical");
            tr = app.clickRay([1 2 5; 1 2 -5]);
            testCase.verifyEqual(tr.X0(:).', [sqrt(5) atan2(2, 1) 0], AbsTol = 1e-12);
        end

        function aWholePolarAxisOfEquilibriaIsReportedNotMarked(testCase)
            % rho' = 0, theta' = 1, phi' = 0 turns every point about the z axis, so the speed rho sin(phi)
            % is 0 along the whole axis: a line of equilibria. No point of it is marked, and a
            % note says so.
            app = testCase.makeApp(testCase.SphereMath, Coordinates = "spherical");
            testCase.verifyEmpty(app.AutoSingular);
            testCase.verifyTrue(any(contains(app.Notes, "line of equilibria")));
        end

        function sphericalAxisEquilibriumIsFound(testCase)
            % rho' = -rho + rho * 0, theta' = 1, phi' = 0 is the display field
            % (-x - y, -y + x, -z), with the origin as a stable spiral-node (J has
            % eigenvalues -1 +- i and -1).
            src = "rho'=-rho" + newline + "theta'=1" + newline + "phi'=0" + newline + ...
                "init rho=1,theta=0,phi=1" + newline + "done" + newline;
            app = testCase.makeApp(src, Coordinates = "spherical");
            testCase.assertGreaterThanOrEqual(numel(app.AutoSingular), 1);
            s = app.AutoSingular(1);
            testCase.verifyEqual(s.Display, [0 0 0]);
            testCase.verifyEqual(sort(real(s.Eigenvalues)), [-1; -1; -1], AbsTol = 1e-5);
            testCase.verifyTrue(s.Stable);
        end

        % ---- guide grid and readout (B) ----

        function polarGridOnACartesianModel(testCase)
            % The window of the rotation model is x in [0, 2], y in [-1, 1]; the corner
            % distance is hypot(2, 1) = 2.236, the step 0.5 gives 5 rings (0.5 to 2.5) and
            % there are 12 spokes.
            app = testCase.makeApp("@ total=1" + newline + testCase.Rotation);
            testCase.verifyEqual(testCase.count(app, "pc-grid"), 0);
            app.setGrid("polar");
            g = testCase.linesOf(app, "pc-grid");
            testCase.verifyNumElements(g, 17);
            radii = [];
            for k = 1:numel(g)
                rr = hypot(g(k).XData, g(k).YData);
                if numel(g(k).XData) > 2 && max(abs(rr - rr(1))) < 1e-12
                    radii(end+1) = rr(1); %#ok<AGROW>
                end
            end
            testCase.verifyEqual(sort(radii), 0.5 * (1:5), AbsTol = 1e-12);
            testCase.verifyEqual(string(app.Axes.XGrid), "off");
            app.setGrid("none");
            testCase.verifyEqual(testCase.count(app, "pc-grid"), 0);
            testCase.verifyEqual(string(app.Axes.XGrid), "on");
        end

        function polarReadoutOfAClick(testCase)
            % A click at (3, 4) is r = 5, theta = atan2(4, 3) = 0.9273.
            app = testCase.makeApp("@ total=1" + newline + testCase.Rotation);
            app.clickAt(3, 4);
            testCase.verifyFalse(contains(app.Status, "Click in"));
            app.setGrid("polar");
            app.clickAt(3, 4);
            testCase.verifyTrue(contains(app.Status, "Click in polar coordinates: r = 5, theta = " ...
                + compose("%.4g", atan2(4, 3))));
            testCase.verifyError(@() app.setGrid("cylindrical"), "phasecont:app:coordinates");
        end

        function cylindricalAndSphericalReadoutsOfAClick(testCase)
            % The point (3, 4, 5): r = 5, theta = 0.9273, z = 5; rho = sqrt(50) = 7.071, the azimuth
            % 0.9273 and the polar angle acos(5 / sqrt(50)) = pi/4 = 0.7854.
            app = testCase.makeApp("@ total=0.1" + newline + testCase.Lorenz);
            app.setZAxis("z");
            testCase.verifyError(@() app.setGrid("polar"), "phasecont:app:coordinates");
            app.setGrid("cylindrical");
            testCase.verifyGreaterThan(testCase.count(app, "pc-grid"), 10);
            app.clickAt3(3, 4, 5);
            testCase.verifyTrue(contains(app.Status, "Click in cylindrical coordinates: r = 5, theta = 0.9273, z = 5."));
            app.setGrid("spherical");
            app.clickAt3(3, 4, 5);
            testCase.verifyTrue(contains(app.Status, "rho = 7.071, theta (azimuth) = 0.9273, phi (polar) = 0.7854"));
            app.setCoordinates("euclidean", "iso");
            app.clickAt3(3, 4, 5);
            testCase.verifyTrue(contains(app.Status, "r = 7.071, theta (polar) = 0.7854, phi (azimuth) = 0.9273"));
            % Back to the 2D view drops the 3D grid and says so.
            app.setZAxis("(none)");
            testCase.verifyEqual(app.Grid, "none");
            testCase.verifyTrue(contains(app.Status, "grid is off"));
        end

        function gridOnAModelWithItsOwnCoordinates(testCase)
            % Both at once: the model is polar and the grid shows rings. A click at
            % (0.3, 0.4) gives the model coordinates in the status and the same
            % readout from the grid.
            app = testCase.makeApp("@ total=1" + newline + testCase.PolarRotation, ...
                Coordinates = "polar", Grid = "polar");
            testCase.verifyGreaterThan(testCase.count(app, "pc-grid"), 12);
            app.clickAt(0.3, 0.4);
            testCase.verifyTrue(contains(app.Status, "r = 0.5, theta = " + compose("%.4g", atan2(0.4, 0.3))));
        end

        % ---- sessions ----

        function sessionKeepsTheCoordinateSettings(testCase)
            file = fullfile(testCase.Dir, "polar.pcsession.json");
            app = testCase.makeApp("@ total=2" + newline + testCase.Polar, Coordinates = "polar", Grid = "polar");
            app.clickAt(0.5, 0);
            app.saveSession(file);
            text = fileread(file);
            testCase.verifyTrue(contains(text, '"app"') && contains(text, '"coordinates": "polar"'));
            b = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(b));
            testCase.verifyEqual(b.Coordinates, "polar");
            testCase.verifyEqual(b.Grid, "polar");
            testCase.verifyEqual(b.Window, app.Window);
            testCase.verifyNumElements(testCase.linesOf(b, "pc-trajectory"), 1);
            testCase.verifyNotEmpty(testCase.linesOf(b, "pc-grid"));
            % The same through openSession.
            c = testCase.makeApp(testCase.Rotation);
            c.openSession(file);
            testCase.verifyEqual(c.Coordinates, "polar");
        end

        function sessionKeepsASphericalConventionAndZAxis(testCase)
            file = fullfile(testCase.Dir, "iso.pcsession.json");
            app = testCase.makeApp("@ total=2" + newline + testCase.SphereIso, ...
                Coordinates = "spherical", Convention = "iso");
            app.setZWindow([-3 3]);
            app.saveSession(file);
            b = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(b));
            testCase.verifyEqual(b.Coordinates, "spherical");
            testCase.verifyEqual(b.Convention, "iso");
            testCase.verifyEqual(b.ZIndex, 3);
            testCase.verifyEqual(b.ZWindow, [-3 3]);
        end

        function aSessionWithoutSettingsOpensEuclidean(testCase)
            % A session of the app in its default settings has no "app" field, as
            % every file written before 1.0.2, and opens as Euclidean.
            file = fullfile(testCase.Dir, "plain.pcsession.json");
            app = testCase.makeApp("@ total=1" + newline + testCase.Polar);
            app.clickAt(0.5, 0);
            app.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), '"app"'));
            b = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(b));
            testCase.verifyEqual(b.Coordinates, "euclidean");
            testCase.verifyEqual(b.Grid, "none");
            % The settings do not stop the file from loading with the session reader.
            S = phasecont.Session.load(file);
            testCase.verifyNumElements(S.Items, 1);
            delete(S.Model);
        end

        function aSessionWithSettingsStillLoadsAsASession(testCase)
            file = fullfile(testCase.Dir, "setting.pcsession.json");
            app = testCase.makeApp("@ total=1" + newline + testCase.Polar, Coordinates = "polar");
            app.clickAt(0.5, 0);
            app.saveSession(file);
            S = phasecont.Session.load(file);
            testCase.verifyNumElements(S.Items, 1);
            delete(S.Model);
        end
    end

    methods
        function n = count(~, app, tag)
            n = numel(findobj(app.Axes, "Tag", tag));
        end
    end
end
