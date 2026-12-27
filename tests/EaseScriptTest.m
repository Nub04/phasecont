classdef EaseScriptTest < matlab.unittest.TestCase
    % "Copy as script" writes the nullclines and arrows of the window for a
    % two-variable ODE in Euclidean coordinates, from a plain grid.

    properties (Constant)
        % x' = 0 on y = x^2, y' = 0 on y = 1 - x.
        Curves = "x' = y - x^2" + newline + "y' = 1 - x - y" + newline + "done" + newline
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
        function hideFigures(testCase)
            old = get(groot, "DefaultFigureVisible");
            before = findall(groot, "Type", "figure");
            set(groot, "DefaultFigureVisible", "off");
            testCase.addTeardown(@() set(groot, "DefaultFigureVisible", old));
            testCase.addTeardown(@() delete(setdiff(findall(groot, "Type", "figure"), before)));
        end
    end

    methods
        function st = studio(testCase, src)
            m = phasecont.Model.fromSource(src);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end

        function [out, ax] = runScript(testCase, st)
            before = findall(groot, "Type", "figure");
            out = StudioScriptTest.evalText(st.scriptText());
            testCase.addTeardown(@() delete(out.m));
            made = setdiff(findall(groot, "Type", "figure"), before);
            ax = findobj(made, "Type", "axes");
        end

        function onCurve(testCase, ax, style, f, what)
            % The points of the contour with this line style are zeros of f
            % up to the error of the grid.
            c = findobj(ax, "Type", "contour", "LineStyle", style);
            testCase.assertNumElements(c, 1, what);
            M = c.ContourMatrix;
            testCase.assertNotEmpty(M, what);
            k = 1;
            n = 0;
            while k < size(M, 2)
                p = M(:, k+1:k+M(2, k));
                testCase.verifyLessThan(max(abs(f(p(1, :), p(2, :)))), 0.01, what);
                n = n + size(p, 2);
                k = k + M(2, k) + 1;
            end
            testCase.verifyGreaterThan(n, 20, what);
        end

        function sameHeads(testCase, ax, shownAx, tol)
            % The heads of the script are those of the window.
            shown = findobj(shownAx, "Tag", "pc-field-head");
            mine = findobj(ax, "Type", "line", "Color", [0.55 0.55 0.55]);
            testCase.assertNumElements(mine, 1);
            testCase.verifyEqual(mine.XData(isfinite(mine.XData)), ...
                shown.XData(isfinite(shown.XData)), "AbsTol", tol);
            testCase.verifyEqual(mine.YData(isfinite(mine.YData)), ...
                shown.YData(isfinite(shown.YData)), "AbsTol", tol);
        end
    end

    methods (Test)
        function arrowHeadsStayShortOnUnequalAxes(testCase)
            st = testCase.studio("x' = x*(1 - x/1000) - 800*x*y/(x + 200)" + newline ...
                + "y' = 0.3*y*(x/(x + 200) - 0.5)" + newline + "done" + newline);
            st.Plane.setWindow([0 1000 0 1]);
            st.Plane.showField(true);
            [~, ax] = testCase.runScript(st);
            testCase.sameHeads(ax, st.Plane.Axes, 1e-9);
        end

        function theScriptDrawsTheNullclinesAndArrowsThatTheWindowShows(testCase)
            st = testCase.studio(testCase.Curves);
            st.Plane.showNullclines(true);
            st.Plane.showField(true);
            txt = st.scriptText();
            testCase.verifyThat(char(txt), ~matlab.unittest.constraints.ContainsSubstring( ...
                'arrows of the window are not'));
            testCase.verifySubstring(txt, "plain grid");
            [~, ax] = testCase.runScript(st);
            testCase.assertNumElements(ax, 1);
            testCase.onCurve(ax, "-", @(x, y) y - x.^2, "x nullcline");
            testCase.onCurve(ax, "--", @(x, y) 1 - x - y, "y nullcline");
            % The arrows are those of the window.
            mine = findobj(ax, "Type", "quiver");
            testCase.assertNumElements(mine, 1);
            shown = findobj(st.Plane.Axes, "Tag", "pc-field");
            testCase.verifyEqual(mine.UData(:), shown.UData(:), "AbsTol", 1e-12);
            testCase.verifyEqual(mine.VData(:), shown.VData(:), "AbsTol", 1e-12);
            testCase.verifyEqual(mine.XData(:), shown.XData(:), "AbsTol", 1e-12);
            testCase.sameHeads(ax, st.Plane.Axes, 1e-12);
            testCase.verifyEqual(ax.XLim, st.Plane.Window(1:2));
        end

        function swappedAxesPutTheFirstVariableUp(testCase)
            st = testCase.studio(testCase.Curves);
            st.Plane.setAxes("y", "x");
            st.Plane.showNullclines(true);
            [~, ax] = testCase.runScript(st);
            % Across is now y, up is x. As in the window, the solid curve is the
            % nullcline of the variable across.
            testCase.onCurve(ax, "-", @(y, x) 1 - x - y, "y nullcline");
            testCase.onCurve(ax, "--", @(y, x) y - x.^2, "x nullcline");
            testCase.verifyEmpty(findobj(ax, "Type", "quiver"));
        end

        function onlyWhatTheWindowShowsIsWritten(testCase)
            st = testCase.studio(testCase.Curves);
            st.Plane.addTrajectory(0.2, 0.3);
            txt = st.scriptText();
            testCase.verifySubstring(txt, ...
                "% The nullclines and arrows of the window are not in this script.");
            testCase.verifyThat(char(txt), ~matlab.unittest.constraints.ContainsSubstring('contour('));
            testCase.verifyThat(char(txt), ~matlab.unittest.constraints.ContainsSubstring('quiver('));
            st.Plane.showField(true);
            txt = st.scriptText();
            testCase.verifySubstring(txt, "quiver(");
            testCase.verifyThat(char(txt), ~matlab.unittest.constraints.ContainsSubstring('contour('));
            [~, ax] = testCase.runScript(st);
            testCase.verifyNumElements(findobj(ax, "Type", "quiver"), 1);
            testCase.verifyNotEmpty(findobj(ax, "Type", "line"), "the run");
        end

        function aPoleInTheWindowDoesNotStopTheScript(testCase)
            st = testCase.studio("x' = 1/x - y" + newline + "y' = x - y" + newline + "done" + newline);
            st.Plane.setWindow([-1 1 -1 1]);
            st.Plane.showNullclines(true);
            st.Plane.showField(true);
            [~, ax] = testCase.runScript(st);
            testCase.verifyNumElements(findobj(ax, "Type", "contour"), 2);
            testCase.verifyNumElements(findobj(ax, "Type", "quiver"), 1);
        end

        function aPoleOnTheArrowGridOnlyDoesNotStopTheScript(testCase)
            % x = 1 is a point of the 20 point grid of the arrows and not of
            % the 101 point grid of the nullclines.
            st = testCase.studio("x' = 1/(x - 1) - y" + newline + "y' = x - y" + newline + "done" + newline);
            st.Plane.setWindow([0 19 -1 1]);
            st.Plane.showNullclines(true);
            st.Plane.showField(true);
            [~, ax] = testCase.runScript(st);
            testCase.verifyNumElements(findobj(ax, "Type", "contour"), 2);
            testCase.verifyNumElements(findobj(ax, "Type", "quiver"), 1);
        end

        function anEditOfParamsMovesTheArrowsAroundAPoleToo(testCase)
            % x = 1 is a point of the arrow grid, so the script takes the
            % route around a pole; it has to read params like the other one.
            src = "x' = 1/(x - 1) - a*y" + newline + "y' = x - y" + newline ...
                + "par a=1" + newline + "done" + newline;
            st = testCase.studio(src);
            st.Plane.setWindow([0 19 -1 1]);
            st.Plane.showField(true);
            txt = st.scriptText();
            testCase.assertSubstring(txt, "rhsGaps");
            edited = regexprep(txt, "(params = [^\n]*;)", "$1" + newline + "params.a = 3;", "once");
            testCase.assertSubstring(edited, "params.a = 3;");
            other = testCase.studio(src);
            other.Plane.setParameter("a", 3);
            other.Plane.setWindow([0 19 -1 1]);
            other.Plane.showField(true);
            before = findall(groot, "Type", "figure");
            out = StudioScriptTest.evalText(edited);
            testCase.addTeardown(@() delete(out.m));
            made = setdiff(findall(groot, "Type", "figure"), before);
            mine = findobj(made, "Type", "quiver");
            testCase.assertNumElements(mine, 1);
            shown = findobj(other.Plane.Axes, "Tag", "pc-field");
            % At a pole the script leaves NaN where the window has 0: no arrow.
            gap = @(v) fillmissing(v(:), "constant", 0);
            testCase.verifyEqual(gap(mine.VData), gap(shown.VData), "AbsTol", 1e-12);
            testCase.verifyEqual(gap(mine.UData), gap(shown.UData), "AbsTol", 1e-12);
        end

        function parametersAreThoseOfThePlane(testCase)
            st = testCase.studio("x' = y - a*x^2" + newline + "y' = 1 - x - y" + newline ...
                + "par a=1" + newline + "done" + newline);
            st.Plane.setParameter("a", 0.5);
            st.Plane.showNullclines(true);
            [~, ax] = testCase.runScript(st);
            testCase.onCurve(ax, "-", @(x, y) y - 0.5 * x.^2, "x nullcline");
        end

        function threeVariablesAreLeftAsBefore(testCase)
            st = testCase.studio("x' = y" + newline + "y' = -x" + newline + "z' = -z" + newline ...
                + "init x=1" + newline + "done" + newline);
            st.Plane.addTrajectory(0.5, 0.5);
            st.Plane.showNullclines(true);
            txt = st.scriptText();
            testCase.verifySubstring(txt, ...
                "% The nullclines and arrows of the window are not in this script.");
            testCase.verifyThat(char(txt), ~matlab.unittest.constraints.ContainsSubstring('contour('));
        end
    end
end
