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
            testCase.verifyEmpty(app.AutoSingular);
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
            D = reshape([app.AutoSingular.Display], 3, []).';
            testCase.verifyGreaterThan(min(vecnorm(D, 2, 2)), 0.5);
        end

        function theOriginOfTheCylinderIsAtZeroHeight(testCase)
            % r' = r (1 - r^2), theta' = 1, z' = -z: the axis point is (0, 0, 0).
            app = testCase.makeApp("r'=r*(1-r^2)" + newline + "theta'=1" + newline + "z'=-z", ...
                "r=0.5,theta=1,z=0.5", Coordinates = "cylindrical");
            app.showEquilibria(true);
            testCase.verifyNumElements(app.AutoSingular, 1);
            testCase.verifyEqual(app.AutoSingular.Display, [0 0 0], AbsTol = 1e-9);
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
    end
end
