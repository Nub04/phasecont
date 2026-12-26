classdef EaseArrowsTest < matlab.unittest.TestCase
    % Direction arrows on the runs of the 2D plane (Tag pc-run-head).

    properties (Constant)
        Spiral = "x'=-0.3*x+y" + newline + "y'=-x-0.3*y" + newline + ...
            "init x=1,y=0" + newline + "@ total=6" + newline + "done" + newline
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
        function aRunHasOneArrowThatPointsAlongTime(testCase)
            app = testCase.plane(testCase.Spiral);
            app.setWindow([-1.5 1.5 -1.5 1.5]);
            tr = app.addTrajectory(1, 0);
            h = findobj(app.Axes, "Tag", "pc-run-head");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(numel(h.XData), 3);
            line = findobj(app.Axes, "Tag", "pc-trajectory");
            testCase.verifyEqual(h.Color, line.Color);
            testCase.verifyPointsAlongTime(h, tr, [1 2]);
            % The head stands near the middle of the arc.
            L = [0; cumsum(hypot(diff(tr.X(:, 1)), diff(tr.X(:, 2))))];
            [~, k] = min(hypot(tr.X(:, 1) - h.XData(2), tr.X(:, 2) - h.YData(2)));
            testCase.verifyEqual(L(k) / L(end), 0.5, AbsTol = 0.1);
        end

        function aBackwardRunPointsTheSameWayAsTime(testCase)
            app = testCase.plane(testCase.Spiral);
            app.setWindow([-4 4 -4 4]);
            app.setDirection("Backward");
            app.setT(3);
            tr = app.addTrajectory(0.3, 0);
            testCase.verifyLessThan(tr.T(end), 0);
            h = findobj(app.Axes, "Tag", "pc-run-head");
            testCase.assertNumElements(h, 1);
            testCase.verifyPointsAlongTime(h, tr, [1 2]);
        end

        function theWindowSizesTheHead(testCase)
            app = testCase.plane(testCase.Spiral);
            app.setWindow([-1.5 1.5 -1.5 1.5]);
            app.addTrajectory(1, 0);
            h = findobj(app.Axes, "Tag", "pc-run-head");
            small = hypot(h.XData(1) - h.XData(2), h.YData(1) - h.YData(2));
            app.setWindow([-3 3 -3 3]);
            h = findobj(app.Axes, "Tag", "pc-run-head");
            testCase.assertNumElements(h, 1);
            big = hypot(h.XData(1) - h.XData(2), h.YData(1) - h.YData(2));
            testCase.verifyEqual(big / small, 2, RelTol = 0.05);
        end

        function noHeadWhereThereIsNoDirectionToShow(testCase)
            % A run that never moves, a map, a 3D view, a removed run.
            app = testCase.plane(testCase.Spiral);
            app.addTrajectory(0, 0);
            testCase.verifyEmpty(findobj(app.Axes, "Tag", "pc-run-head"));
            app.addTrajectory(1, 0);
            app.clear();
            testCase.verifyEmpty(findobj(app.Axes, "Tag", "pc-run-head"));
            m = phasecont.Model.fromEquations(["x(t+1) = 0.5*x" "y(t+1) = 0.5*y"], ...
                Init = struct(x = 1, y = 1));
            testCase.addTeardown(@() delete(m));
            map = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(map));
            map.setT(5);
            map.addTrajectory(1, 1);
            testCase.verifyEmpty(findobj(map.Axes, "Tag", "pc-run-head"));
            three = testCase.plane("x'=-y" + newline + "y'=x" + newline + "z'=-z" ...
                + newline + "init x=1,y=0,z=1" + newline + "done" + newline);
            three.addTrajectory(1, 0);
            testCase.verifyNumElements(findobj(three.Axes, "Tag", "pc-run-head"), 1);
            three.setZAxis("z");
            testCase.verifyEmpty(findobj(three.Axes, "Tag", "pc-run-head"));
            three.setZAxis("(none)");
            testCase.verifyNumElements(findobj(three.Axes, "Tag", "pc-run-head"), 1);
        end

        function theCopiesHaveTheArrowsAndThePlainPlotHasNone(testCase)
            app = testCase.plane(testCase.Spiral);
            tr = app.addTrajectory(1, 0);
            fig = app.popOut();
            testCase.addTeardown(@() delete(fig));
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-run-head"), 1);
            f = figure(Visible = "off");
            testCase.addTeardown(@() delete(f));
            plot(tr, Parent = axes(f));
            testCase.verifyEmpty(findobj(f, "Tag", "pc-run-head"));
        end
    end

    methods
        function app = plane(testCase, text)
            file = string(tempname) + ".ode";
            writelines(text, file);
            testCase.addTeardown(@() delete(file));
            m = phasecont.Model(file);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
        end

        function verifyPointsAlongTime(testCase, h, tr, idx)
            % The tip (row 2) lies ahead of the barbs in the direction of
            % increasing t.
            X = tr.X(:, idx);
            T = tr.T;
            if T(end) < T(1)
                X = flipud(X);
            end
            tip = [h.XData(2) h.YData(2)];
            back = [mean(h.XData([1 3])) mean(h.YData([1 3]))];
            [~, k] = min(sum((X - tip) .^ 2, 2));
            k = min(max(k, 2), size(X, 1) - 1);
            along = X(k + 1, :) - X(k - 1, :);
            testCase.verifyGreaterThan(dot(tip - back, along), 0);
        end
    end
end
