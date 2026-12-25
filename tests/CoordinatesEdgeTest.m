classdef CoordinatesEdgeTest < matlab.unittest.TestCase
    % Edge cases of the coordinate systems of phasecont.app.PhasePlane
    % (1.0.2): equilibria on the singular set, the nullclines across the
    % seam theta = +-pi, settings read from a session file, and the left
    % panel. Each expected value follows from the closed form stated in
    % the test.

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
        function [app, m] = makeApp(testCase, body, init, varargin)
            m = phasecont.Model.fromSource("@ total=3" + newline + body + newline + ...
                "init " + init + newline + "done" + newline, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, "Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(app));
        end
    end

    methods (Test)
        function aSmallPushOnTheOriginIsNoEquilibrium(testCase)
            % r' = c + r (1 - r), theta' = 0: at the origin the display field
            % is the constant push c in the direction of the point (radial),
            % and a field that does not go to zero is no equilibrium. c is
            % small against the field of the window (about 0.25).
            for c = [0.002 0.02]
                app = testCase.makeApp(sprintf("r'=%g+r*(1-r)\ntheta'=0", c), "r=0.5,theta=1", Coordinates = "polar");
                app.showEquilibria(true);
                testCase.verifyEmpty(app.AutoSingular, sprintf("c = %g", c));
                testCase.verifyEmpty(app.RoughPoints);
            end
            % Cylindrical: the same push on the axis at every height.
            app = testCase.makeApp("r'=0.002+r*(1-r)" + newline + "theta'=1" + newline + "z'=-z", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.showEquilibria(true);
            testCase.verifyEmpty(app.AutoSingular);
        end

        function aFieldThatGoesToZeroLinearlyStillIsFound(testCase)
            % r' = r (1 - r^2), theta' = 1: J = [1 -1; 1 1] at the origin.
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=1", "r=0.5,theta=0", Coordinates = "polar");
            app.showEquilibria(true);
            testCase.verifyNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Jacobian, [1 -1; 1 1], AbsTol = 1e-6);
            testCase.verifyEqual(app.AutoSingular.Type, "unstable spiral");
        end

        function aZeroWithoutALinearizationIsNotClassified(testCase)
            % r' = r (1 - r), theta' = sin(theta): the display field is
            % x' = x (1 - r) - y^2 / r, y' = y (1 - r) + x y / r. It is zero
            % at the origin and homogeneous of degree 1 but depends on the
            % direction (at 45 degrees it is not the product of a matrix and
            % the point), so there is no Jacobian there.
            app = testCase.makeApp("r'=r*(1-r)" + newline + "theta'=sin(theta)", "r=0.5,theta=1", Coordinates = "polar");
            app.showEquilibria(true);
            % Third pass: the point is an equilibrium and is marked, with no type.
            testCase.verifyNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Type, "equilibrium, not classified (coordinate singularity)");
            testCase.verifyEqual(app.RoughPoints, [0 0 0]);
            testCase.verifyTrue(any(contains(app.Notes, "not differentiable")));
        end

        function aSphericalOriginWithoutALinearizationIsNotClassified(testCase)
            % rho' = rho (1 - rho), theta' = 0, phi' = 0.5 sin(2 phi): the
            % angular speed depends on the direction, so the origin has no
            % linearization. Nothing is reported at a height next to it.
            app = testCase.makeApp("rho'=rho*(1-rho)" + newline + "theta'=0" + newline + "phi'=0.5*sin(2*phi)", ...
                "rho=0.5,theta=1,phi=1", Coordinates = "spherical");
            app.showEquilibria(true);
            testCase.verifyEqual(app.RoughPoints, [0 0 0]);
            % The poles (0, 0, +-1), where rho = 1 and phi = 0 or pi, are equilibria
            % of the model; nothing is reported at or next to the origin.
            % Third pass: the origin is marked and not classified; the poles are the other points.
            D = reshape([app.AutoSingular.Display], 3, []).';
            types = [app.AutoSingular.Type];
            testCase.verifyEqual(sum(vecnorm(D, 2, 2) < 1e-9), 1);
            testCase.verifyEqual(sum(types == "equilibrium, not classified (coordinate singularity)"), 1);
            testCase.verifyGreaterThan(min(vecnorm(D(vecnorm(D, 2, 2) > 1e-9, :), 2, 2)), 0.5);
        end

        function theOriginOfTheCylinderIsAtZeroHeight(testCase)
            % r' = r (1 - r^2), theta' = 1, z' = -z: the axis point is (0, 0, 0).
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=1" + newline + "z'=-z", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.showEquilibria(true);
            testCase.verifyNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Display, [0 0 0], AbsTol = 1e-9);
        end

        function aLargeHeightDoesNotMergeThePointsOfAPlane(testCase)
            % r' = r (r - 0.3) (1 - r), theta' = sin(theta), z' = 2e6 - z: the
            % equilibria off the axis are x = +-0.3 and x = +-1 with y = 0
            % at the height 2e6. The height is no part of the radius: the
            % starts of the search lie at radii inside the window, and the
            % point on the axis does not cover its neighbours.
            for h = ["2e6" "200" "1"]
                app = testCase.makeApp("r'=r*(r-0.3)*(1-r)" + newline + "theta'=sin(theta)" + newline + ...
                    "z'=" + h + "-z", "r=0.5,theta=1,z=" + h, Coordinates = "cylindrical");
                app.showEquilibria(true);
                U = [app.AutoEquilibria.U];
                testCase.assertSize(U, [3 4], h);
                testCase.verifyEqual(sort(U(1, :) .* cos(U(2, :))), [-1 -0.3 0.3 1], h, AbsTol = 1e-6);
            end
        end

        function theBoxOfACylinderIsAsTallAsItIsWide(testCase)
            % A long z range must not draw the box as a thin stick.
            for h = [0.01 1 200]
                app = testCase.makeApp("r'=r*(1-r)" + newline + "theta'=1" + newline ...
                    + "z'=-z", "r=0.5,theta=1,z=0", Coordinates = "cylindrical");
                app.setZWindow([0 h]);
                ax = app.Axes;
                span = [diff(ax.XLim) diff(ax.YLim) diff(ax.ZLim)] ./ ax.DataAspectRatio;
                testCase.verifyEqual(span(3), max(span(1:2)), "RelTol", 1e-9, "h = " + h);
                testCase.verifyEqual(ax.DataAspectRatio(1), ax.DataAspectRatio(2));
            end
        end

        function theHintNamesTheHeightOnce(testCase)
            for system = ["cylindrical" "spherical"]
                app = testCase.makeApp("r'=r*(1-r)" + newline + "u'=1" + newline ...
                    + "z'=-z", "r=0.5,u=1,z=0.5", Coordinates = system);
                h = string(findall(ancestor(app.Axes, "figure"), "Tag", "pc-color-line").Text);
                testCase.verifySubstring(h, "click to start a run on z = ");
                testCase.verifyEqual(count(extractAfter(h, "a run on"), "="), 1, h);
            end
        end

        function aViewWithoutItsEquilibriaSaysSo(testCase)
            % r' = r (1 - r) (3 - r), theta' = sin(theta), z' = 50 - z: every
            % equilibrium lies at z = 50, above the default window of z.
            % With z' = 5 - z the window holds them, and nothing is said.
            for z = [50 5]
                app = testCase.makeApp("r'=r*(1-r)*(3-r)" + newline + "theta'=sin(theta)" + newline ...
                    + "z'=" + z + "-z", "r=0.5,theta=1,z=10", Coordinates = "euclidean");
                app.setCoordinates("cylindrical");
                testCase.verifyEqual(isempty(app.AutoEquilibria), z == 50);
                testCase.verifyEqual(count(app.Status, "The search found no equilibrium inside the window."), ...
                    double(z == 50), app.Status);
            end
        end

        function pointsThatDifferInAnUnplottedVariableAreAllListed(testCase)
            % r' = r (1 - r), theta' = sin(theta), z' = sin(3 z) + r - 1 in the
            % polar plane: at each of (1, 0) and (-1, 0) every z = k pi / 3 is
            % an equilibrium. Newton's method from z = 0.6, where 3 cos(3 z)
            % is near 0, ends at different ones for different r.
            app = testCase.makeApp("r'=r*(1-r)" + newline + "theta'=sin(theta)" + newline + ...
                "z'=sin(3*z)+r-1", "r=0.5,theta=1,z=0.6", Coordinates = "polar");
            app.showEquilibria(true);
            U = [app.AutoEquilibria.U];
            testCase.verifyEqual(abs(U(1, :)), ones(1, size(U, 2)), AbsTol = 1e-6);
            Z = round(U(3, cos(U(2, :)) > 0), 6);
            testCase.verifyGreaterThan(numel(Z), 1);
            testCase.verifyNumElements(unique(Z), numel(Z));
        end

        function theNullclineOnTheSeamIsDrawn(testCase)
            % theta' = sin(theta) is zero at theta = 0 and theta = pi. The
            % branch theta = pi is the negative x axis, up to the corner
            % radius, so the line reaches x < -1 (the window is [-1 1]^2
            % scaled by the default of r' = r (1 - r), and R >= 1).
            app = testCase.makeApp("r'=r*(1-r)" + newline + "theta'=sin(theta)", "r=0.5,theta=1", Coordinates = "polar");
            app.setWindow([-2 2 -2 2]);
            app.showNullclines(true);
            lines = findobj(app.Axes, "Tag", "pc-nullcline", "-and", "DisplayName", "theta' = 0");
            testCase.assertNumElements(lines, 1);
            testCase.verifyLessThan(min(lines.XData), -1.5);
            testCase.verifyGreaterThan(max(lines.XData), 1.5);
            % All of it lies on the x axis (theta = 0 or pi, y = r sin(theta) = 0).
            testCase.verifyLessThan(max(abs(lines.YData), [], "omitnan"), 1e-6);
        end

        function aBadSessionSettingGivesANote(testCase)
            % The settings that do not fit are left out and the note says so.
            file = fullfile(testCase.Dir, "bad.pcsession.json");
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=1", "r=0.5,theta=0", Coordinates = "polar", Grid = "polar");
            app.clickAt(0.5, 0);
            app.saveSession(file);
            text = fileread(file);
            bad = replace(text, '"grid": "polar"', '"grid": "hexagonal"');
            bad = replace(bad, '"x": "r"', '"x": "nope"');
            testCase.assertNotEqual(bad, text);
            file2 = fullfile(testCase.Dir, "bad2.pcsession.json");
            fid = fopen(file2, "w");
            fwrite(fid, bad);
            fclose(fid);
            b = phasecont.app.PhasePlane(file2, Visible = "off");
            testCase.addTeardown(@() delete(b));
            testCase.verifyEqual(b.Grid, "none");
            testCase.verifyTrue(any(contains(b.Notes, "hexagonal")));
            testCase.verifyTrue(any(contains(b.Notes, "nope")));
        end

        function theSphericalRowShowsOnlyWhenItApplies(testCase)
            app = testCase.makeApp("x'=y" + newline + "y'=-x" + newline + "z'=0", "x=1,y=0,z=0");
            left = findobj(app.Figure, "Tag", "pc-convention").Parent;
            testCase.verifyEqual(left.RowHeight{15}, 0);
            testCase.verifyFalse(logical(findobj(app.Figure, "Tag", "pc-convention").Visible));
            app.setCoordinates("spherical");
            testCase.verifyEqual(left.RowHeight{15}, 22);
            testCase.verifyTrue(logical(findobj(app.Figure, "Tag", "pc-convention").Visible));
            app.setCoordinates("euclidean");
            testCase.verifyEqual(left.RowHeight{15}, 0);
        end

        function aConventionChangeSaysSo(testCase)
            app = testCase.makeApp("r'=0" + newline + "theta'=1" + newline + "z'=1", "r=1,theta=0,z=0", Coordinates = "cylindrical");
            app.setCoordinates("cylindrical", "iso");
            testCase.verifyTrue(contains(app.Status, "spherical convention is iso"));
        end

        function swappingPolarAxesSaysWhatIsShown(testCase)
            app = testCase.makeApp("r'=1" + newline + "theta'=1", "r=1,theta=0", Coordinates = "polar");
            app.setAxes("theta", "r");
            testCase.verifyTrue(contains(app.Status, "theta cos(r)"));
            testCase.verifyTrue(contains(app.Status, "reset to the default window"));
        end

        function anAxisLineWithRegularEquilibriaDoesNotFail(testCase)
            % r' = r (1 - r^2), theta' = sin(theta), z' = r (z - 1): on the
            % axis (r = 0) the display field is zero at every height, a line
            % of equilibria, with no point of it to report. The regular
            % equilibria are r = 1, sin(theta) = 0, z = 1: the display points
            % (1, 0, 1) and (-1, 0, 1). The search must not fail and must
            % keep them.
            % (Newton also reaches points of the axis, which belong to the line; they are left out here.)
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=sin(theta)" + newline + "z'=r*(z-1)", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.showEquilibria(true);
            testCase.verifyFalse(contains(app.Status, "failed"), app.Status);
            testCase.verifyTrue(any(contains(app.Notes, "line of equilibria")));
            testCase.verifyEmpty(app.AutoSingular);
            U = [app.AutoEquilibria.U];
            P = phasecont.internal.coordMap.forward("cylindrical", "math", U(1:3, :).');
            P = sortrows(round(P(hypot(P(:, 1), P(:, 2)) > 0.5, :), 6));
            testCase.verifyEqual(P, [-1 0 1; 1 0 1], AbsTol = 1e-6);
        end

        function aSphericalAxisLineDoesNotFail(testCase)
            % rho' = 0, theta' = 0, phi' = sin(phi): every point of the z axis
            % (phi = 0 or pi) is an equilibrium, a line, and the model has
            % no other equilibrium. The search must not fail.
            app = testCase.makeApp("rho'=0" + newline + "theta'=0" + newline + "phi'=sin(phi)", ...
                "rho=1,theta=0,phi=1", Coordinates = "spherical");
            app.showEquilibria(true);
            testCase.verifyFalse(contains(app.Status, "failed"), app.Status);
            testCase.verifyTrue(any(contains(app.Notes, "line of equilibria")));
            testCase.verifyEmpty(app.AutoSingular);
        end

        function aDegenerateOriginHasTheTrueJacobian(testCase)
            % The display field of r' = -r^2, theta' = 0 is x' = -|x| x
            % (degree 2): the Jacobian at the origin is 0, not a multiple
            % of the identity that grows with the step. The same holds for
            % r' = -r^3 (degree 3). Both are non-hyperbolic.
            bodies = ["r'=-r^2" "r'=-r^3"];
            for b = bodies
                app = testCase.makeApp(b + newline + "theta'=0", "r=0.5,theta=1", Coordinates = "polar");
                app.showEquilibria(true);
                testCase.assertNumElements(app.AutoSingular, 1, b);
                testCase.verifyEqual(app.AutoSingular.Jacobian, zeros(2), b, AbsTol = 1e-12);
                testCase.verifyTrue(contains(app.AutoSingular.Type, "non-hyperbolic") ...
                    || contains(app.AutoSingular.Type, "zero"), b + ": " + app.AutoSingular.Type);
            end
        end

        function theJacobianOfASlowlyGrowingFieldIsExact(testCase)
            % r' = r (1 - r), theta' = r: x' = x (1 - r) - y r, y' = y (1 - r) + x r.
            % The first-order terms are x and y: J = I (a star), not a spiral.
            app = testCase.makeApp("r'=r*(1-r)" + newline + "theta'=r", "r=0.5,theta=1", Coordinates = "polar");
            app.showEquilibria(true);
            testCase.assertNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Jacobian, eye(2), AbsTol = 1e-9);
            testCase.verifyFalse(contains(app.AutoSingular.Type, "spiral"), app.AutoSingular.Type);
            testCase.verifyTrue(contains(app.AutoSingular.Type, "star") || contains(app.AutoSingular.Type, "node"), ...
                app.AutoSingular.Type);
        end

        function theParameterTableKeepsThreeRowsInACoordinateMode(testCase)
            % In Studio the parameter table is in the Parameters panel, a
            % fixed row of the left column; the plane's own control column
            % holds the Coordinates, Grid and spherical-convention controls.
            % In every coordinate mode and at 1100 x 700 and 1440 x 860 the
            % panel, less its 8 px padding and 28 px title, must keep 88 px:
            % a header and three rows of the table.
            src = "@ total=3" + newline + "par mu=1" + newline + ...
                "r'=mu*r*(1-r^2)" + newline + "theta'=1" + newline + "z'=-z" + newline + ...
                "init r=0.5,theta=0,z=1" + newline + "done" + newline;
            m = phasecont.Model.fromSource(src, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            plane = st.Plane;
            panel = findobj(st.Figure, "Tag", "pc-panel-Parameters");
            testCase.assertNumElements(panel, 1);
            grid = panel.Parent;
            tbl = findobj(panel, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            coord = findobj(plane.controlGrid(), "Tag", "pc-coordinates");
            gridList = findobj(plane.controlGrid(), "Tag", "pc-grid-list");
            conv = findobj(plane.controlGrid(), "Tag", "pc-convention");
            testCase.assertNumElements(coord, 1);
            testCase.assertNumElements(gridList, 1);
            testCase.assertNumElements(conv, 1);
            for sz = [1100 700; 1440 860]'
                st.Figure.Position = [20 20 sz(1) sz(2)];
                st.applyLayout();
                drawnow;
                for sys = ["euclidean" "polar" "cylindrical" "spherical"]
                    plane.setCoordinates(sys);
                    drawnow;
                    where = sys + " at " + sz(1) + " x " + sz(2);
                    h = grid.RowHeight{2};
                    testCase.verifyTrue(isnumeric(h), where + ": the Parameters row has a fixed height");
                    testCase.verifyGreaterThanOrEqual(h - 8 - 28, 88, where);
                    testCase.verifyEqual(height(tbl.Data), 1, where);
                    testCase.verifyEqual(string(coord.Value), sys, where);
                    testCase.verifyEqual(logical(conv.Visible), sys == "spherical", where);
                end
            end
        end
    end
end
