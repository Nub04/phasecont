classdef StudioPlaneLooksTest < matlab.unittest.TestCase
    % Looks and mouse of the phase plane of phasecont.app.Studio: what is
    % drawn, how it can be read, what a click does, and zoom and pan with
    % the mouse. The windows are hidden.

    properties (Constant)
        Volterra = "x'=x*(1-y)" + newline + "y'=y*(x-1)" + newline + "init x=1,y=1.5" ...
            + newline + "done" + newline
        Pole = "x'=1/x-x" + newline + "init x=0.5" + newline + "done" + newline
        Charge = "v'=(5-v)/(1000*1e-6)" + newline + "init v=0" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-y" + newline + "z'=3-z" + newline + ...
            "init x=0.5,y=0.5,z=0" + newline + "done" + newline
        Cubic = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" + newline + "done" + newline
        Square = "x'=x^2" + newline + "init x=-0.5" + newline + "done" + newline
        Lorenz = "par s=10, r=28, b=2.6667" + newline + "x'=s*(y-x)" + newline + ...
            "y'=x*(r-z)-y" + newline + "z'=x*y-b*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline
        Long = "susceptible'=-infectious_group*susceptible" + newline + ...
            "infectious_group'=infectious_group*susceptible-infectious_group" + newline + ...
            "init susceptible=1,infectious_group=0.1" + newline + "par unused=1" + newline + "done" + newline
        Damped = "par d=0.2" + newline + "x'=y" + newline + "y'=-x-d*y" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Center = "x'=y" + newline + "y'=-x" + newline + "init x=1,y=0" + newline + "done" + newline
        Sink4 = "x'=-x+y" + newline + "y'=-y" + newline + "z'=-2*z" + newline + "w'=-3*w" + newline + "done" + newline
        Saddle4 = "x'=x" + newline + "y'=-y" + newline + "z'=-2*z" + newline + "w'=-3*w" + newline + "done" + newline
        Line = "x'=x*(1-x-y)" + newline + "y'=y*(1-x-y)" + newline + "init x=0.3,y=0.2" + newline + "done" + newline
        Axis = "x'=x+y" + newline + "y'=x+y" + newline + "init x=0.3,y=0.2" + newline + "done" + newline
        Henon = "x(t+1)=1-1.4*x^2+y" + newline + "y(t+1)=0.3*x" + newline + ...
            "init x=0.1,y=0.1" + newline + "done" + newline
        Logistic = "par r=2.8" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
            "init x=0.2" + newline + "@ total=20" + newline + "done" + newline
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

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function choose(testCase, st, title)
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function toggle(~, st, text, value)
            b = findobj(st.Figure, "Tag", text);
            b.Value = value;
            b.ValueChangedFcn(b, struct());
        end

        function resize(~, st, w, h)
            fixtures.resizeStudio(st, w, h);
            fixtures.waitForPlaced(findobj(st.Figure, "Tag", "pc-plane-tabs"));
        end

        function press(testCase, p, how)
            % A button press on the plane axes with the selection type HOW.
            p.Figure.SelectionType = char(how);
            testCase.assertEqual(string(p.Figure.SelectionType), how);
            p.Axes.ButtonDownFcn(p.Axes, struct());
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function part = covered(~, lines, points, within)
            % The part of POINTS (k-by-2) that lies within WITHIN of one of
            % the polylines LINES (NaN rows break them).
            d = inf(size(points, 1), 1);
            for h = reshape(lines, 1, [])
                P = [h.XData(:), h.YData(:)];
                for i = 1:size(P, 1) - 1
                    a = P(i, :);
                    b = P(i + 1, :);
                    if any(isnan([a b]))
                        continue
                    end
                    v = b - a;
                    t = ((points - a) * v.') ./ max(v * v.', realmin);
                    t = min(1, max(0, t));
                    d = min(d, vecnorm(points - a - t .* v, 2, 2));
                end
            end
            part = mean(d <= within);
        end

        function r = contrast(~, a, b)
            % The contrast ratio of two colors (WCAG 2.1, relative luminance).
            L = zeros(1, 2);
            c = {a, b};
            for k = 1:2
                v = c{k};
                lin = v / 12.92;
                hi = v > 0.04045;
                lin(hi) = ((v(hi) + 0.055) / 1.055) .^ 2.4;
                L(k) = lin * [0.2126; 0.7152; 0.0722];
            end
            r = (max(L) + 0.05) / (min(L) + 0.05);
        end

        function r = box(~, h)
            r = getpixelposition(h, true);
        end

        function verifyWordsInside(testCase, p, what)
            % Every type label and point name lies inside the axes, and the
            % two of one point do not cross.
            ax = p.Axes;
            slack = 0.004 * [diff(ax.XLim), diff(ax.YLim)];
            words = [findobj(ax, "Tag", "pc-auto-label"); findobj(ax, "Tag", "pc-point-name")];
            testCase.assertNotEmpty(words, what);
            for t = words.'
                e = t.Extent;
                said = sprintf("%s: ""%s"" at [%.3g %.3g %.3g %.3g]", what, t.String, e(1:4));
                testCase.verifyGreaterThanOrEqual(e(1), ax.XLim(1) - slack(1), said);
                testCase.verifyLessThanOrEqual(e(1) + e(3), ax.XLim(2) + slack(1), said);
                testCase.verifyGreaterThanOrEqual(e(2), ax.YLim(1) - slack(2), said);
                testCase.verifyLessThanOrEqual(e(2) + e(4), ax.YLim(2) + slack(2), said);
            end
            for t = findobj(ax, "Tag", "pc-auto-label").'
                for n = findobj(ax, "Tag", "pc-point-name").'
                    if isequal(t.UserData, n.UserData)
                        a = t.Extent;
                        b = n.Extent;
                        % The word starts after two spaces, about 1 % of this axes.
                        a(1) = a(1) + 0.01 * diff(ax.XLim);
                        a(3) = a(3) - 0.01 * diff(ax.XLim);
                        testCase.verifyFalse(a(1) < b(1) + b(3) && b(1) < a(1) + a(3) ...
                            && a(2) < b(2) + b(4) && b(2) < a(2) + a(4), what + ": " + n.String ...
                            + " crosses " + t.String);
                    end
                end
            end
        end

        function n = overlaps(~, labels)
            % Pairs of visible texts whose boxes cross.
            labels = labels(arrayfun(@(t) logical(t.Visible), labels));
            e = arrayfun(@(t) t.Extent, labels, UniformOutput = false);
            n = 0;
            for i = 1:numel(e)
                for j = i + 1:numel(e)
                    a = e{i};
                    b = e{j};
                    n = n + (a(1) < b(1) + b(3) && b(1) < a(1) + a(3) ...
                        && a(2) < b(2) + b(4) && b(2) < a(2) + a(4));
                end
            end
        end
    end

    methods (Test)
        function aNullclineOnTheWindowEdgeIsDrawnWhole(testCase)
            [~, p] = testCase.open(testCase.Volterra);
            p.setWindow([0 3 0 3]);
            p.showNullclines(true);
            x = findobj(p.Axes, "Tag", "pc-nullcline", "-and", "UserData", "x");
            y = findobj(p.Axes, "Tag", "pc-nullcline", "-and", "UserData", "y");
            s = linspace(0, 3, 121).';
            testCase.verifyGreaterThan(testCase.covered(x, [0 * s, s], 0.02), 0.98, "x = 0");
            testCase.verifyGreaterThan(testCase.covered(y, [s, 0 * s], 0.02), 0.98, "y = 0");
            % Nothing is added along an edge where neither is zero.
            testCase.verifyEqual(testCase.covered(x, [s, 3 + 0 * s], 0.001), ...
                mean(abs(s) <= 0.001), AbsTol = 0.01);
        end

        function theAxesSwapFromTheLists(testCase)
            [st, p] = testCase.open(testCase.Damped);
            drop = findobj(st.Figure, "Type", "uidropdown", "-and", "Value", "x");
            drop = drop(arrayfun(@(h) isequal(h.Items, {'x', 'y'}), drop));
            testCase.assertNumElements(drop, 1);
            drop.Value = 'y';
            drop.ValueChangedFcn(drop, struct());
            testCase.verifyEqual([p.XIndex p.YIndex], [2 1], p.Status);
            drop.Value = 'x';
            drop.ValueChangedFcn(drop, struct());
            testCase.verifyEqual([p.XIndex p.YIndex], [1 2], p.Status);
            testCase.verifyError(@() p.setAxes("x", "x"), "phasecont:app:sameAxes");
        end

        function aPoleDoesNotSetTheRangeOfThePhaseLine(testCase)
            [~, p] = testCase.open(testCase.Pole);
            testCase.verifyLessThan(diff(p.Window(3:4)), 50);
            testCase.verifyGreaterThan(diff(p.Window(3:4)), 1);
        end

        function theTimePlotHasRoomAboveTheCurve(testCase)
            [st, p] = testCase.open(testCase.Charge);
            p.clickAt(0, 0);
            testCase.choose(st, "Time");
            ax = testCase.one(st, "pc-time-axes");
            top = max(arrayfun(@(h) max(h.YData), findobj(ax, "Tag", "pc-time-series")));
            for k = 1:40
                drawnow;
                if ax.YLim(2) > top || k > 10 && ax.YLim(2) == top
                    break
                end
                pause(0.05);
            end
            testCase.verifyGreaterThan(ax.YLim(2), top + 0.01 * top);
        end

        function theNullclinesComeBackAfterThe3DView(testCase)
            [st, p] = testCase.open(testCase.Three);
            testCase.toggle(st, "pc-btn-nullclines", true);
            count = @() numel(findobj(p.Axes, "Tag", "pc-nullcline"));
            testCase.assertEqual(count(), 2);
            testCase.choose(st, "3D");
            testCase.assertEqual(count(), 0);
            testCase.choose(st, "2D");
            testCase.verifyEqual(count(), 2, "after the 3D tab");
            z = testCase.one(st, "pc-z-axis");
            z.Value = 'z';
            z.ValueChangedFcn(z, struct());
            z.Value = '(none)';
            z.ValueChangedFcn(z, struct());
            testCase.verifyEqual(count(), 2, "after the z list");
            % A script's setZAxis leaves them off, as before.
            p.setZAxis("z");
            p.setZAxis("(none)");
            testCase.verifyEqual(count(), 0);
        end

        function thePhaseLineHasArrowsThatPointWithTheFlow(testCase)
            [~, p] = testCase.open(testCase.Cubic);
            p.setWindow([-2 2 -3 3]);
            p.setWindow([-2 2 -3 3.5]);
            a = findobj(p.Axes, "Tag", "pc-line-arrow");
            testCase.assertNumElements(a, 4);
            [x, order] = sort(arrayfun(@(h) h.XData, a));
            a = a(order);
            testCase.verifyEqual(sign(x(:)).', [-1 -1 1 1]);
            testCase.verifyEqual(string(arrayfun(@(h) string(h.Marker), a)).', [">" "<" ">" "<"]);
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig));
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-line-arrow"), 4);
        end

        function arrowsAtATouchingZeroPointTheSameWay(testCase)
            [~, p] = testCase.open(testCase.Square);
            p.setWindow([-1.1 1 -0.2 1.3]);
            a = findobj(p.Axes, "Tag", "pc-line-arrow");
            testCase.assertNumElements(a, 2);
            testCase.verifyEqual(string(arrayfun(@(h) string(h.Marker), a)).', [">" ">"]);
            testCase.verifyEqual(sort(sign(arrayfun(@(h) h.XData, a))).', [-1 1]);
        end

        function aPopOutSaysTheModelAndItsParameters(testCase)
            [st, p] = testCase.open(testCase.Lorenz);
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig));
            text = strjoin(string(findobj(fig, "Type", "axes").Title.String), " ");
            testCase.verifySubstring(text, "r = 28");
            testCase.verifySubstring(text, "x' = s*(y-x)");
            testCase.choose(st, "Time");
            before = findall(groot, "Tag", "pc-pop-out-figure");
            b = testCase.one(st, "pc-pop-out-view");
            b.ButtonPushedFcn(b, struct());
            time = setdiff(findall(groot, "Tag", "pc-pop-out-figure"), before);
            testCase.assertNumElements(time, 1);
            testCase.addTeardown(@() delete(time));
            text = strjoin(string(findobj(time, "Type", "axes").Title.String), " ");
            testCase.verifySubstring(text, "r = 28");
        end

        function theSliderCanBeDraggedInANarrowWindow(testCase)
            [st, ~] = testCase.open(testCase.Long);
            testCase.resize(st, 900, 600);
            fixtures.waitForPlaced(testCase.one(st, "pc-buttons"), ...
                testCase.one(st, "pc-more"), testCase.one(st, "pc-run-initial"));
            slider = testCase.box(testCase.one(st, "pc-slider-1"));
            testCase.verifyGreaterThanOrEqual(slider(3), 60, "slider width");
            bar = testCase.box(testCase.one(st, "pc-buttons"));
            for tag = ["pc-btn-nullclines" "pc-more" "pc-pop-out-view" "pc-btn-reset"]
                b = testCase.box(testCase.one(st, tag));
                testCase.verifyLessThanOrEqual(b(1) + b(3), bar(1) + bar(3) + 1, tag);
                testCase.verifyGreaterThanOrEqual(b(2), bar(2) - 1, tag);
                testCase.verifyGreaterThan(b(3), 20, tag);
            end
            run = testCase.one(st, "pc-run-initial");
            r = testCase.box(run);
            row = testCase.box(run.Parent);
            testCase.verifyLessThanOrEqual(r(1) + r(3), row(1) + row(3) + 1, "Run");
            testCase.verifyGreaterThan(r(3), 30, "Run");
            % A wide window has one row of buttons again.
            testCase.resize(st, 1400, 850);
            a = testCase.box(testCase.one(st, "pc-btn-nullclines"));
            b = testCase.box(testCase.one(st, "pc-pop-out-view"));
            testCase.verifyEqual(a(2), b(2), AbsTol = 1);
        end

        function theColoredTextCanBeReadInBothThemes(testCase)
            [st, p] = testCase.open(testCase.Damped);
            testCase.toggle(st, "pc-btn-nullclines", true);
            for theme = ["light" "dark"]
                st.Figure.Theme = theme;
                p.refreshTheme();
                drawnow;
                key = testCase.one(st, "pc-color-line");
                hex = regexp(string(key.Text), "#([0-9a-f]{6})", "tokens");
                testCase.assertNumElements(hex, 2, theme);
                for k = 1:2
                    h = char(hex{k});
                    c = hex2dec([h(1:2); h(3:4); h(5:6)]).' / 255;
                    testCase.verifyGreaterThanOrEqual(testCase.contrast(c, st.Figure.Color), ...
                        4.5, theme + " key " + k);
                end
                words = findobj(st.Figure, "Tag", "pc-td-word", "-and", "Visible", "on");
                testCase.assertNotEmpty(words);
                for w = reshape(words, 1, [])
                    testCase.verifyGreaterThanOrEqual(testCase.contrast(w.Color, w.Parent.Color), ...
                        4.5, theme + " " + string(w.String));
                end
            end
        end

        function onlyAPlainLeftClickStartsARun(testCase)
            [~, p] = testCase.open(testCase.Damped);
            p.clear();
            testCase.press(p, "open");
            testCase.verifyEmpty(testCase.runs(p), "double click");
            testCase.press(p, "alt");
            p.Figure.WindowButtonUpFcn(p.Figure, struct());
            testCase.verifyEmpty(testCase.runs(p), "right click");
            testCase.press(p, "extend");
            p.Figure.WindowButtonUpFcn(p.Figure, struct());
            testCase.verifyEmpty(testCase.runs(p), "middle click");
            testCase.press(p, "normal");
            testCase.verifyNumElements(testCase.runs(p), 1);
        end

        function aPointOfFourStatesSaysWhetherItIsStable(testCase)
            want = ["stable" "saddle"];
            models = [testCase.Sink4 testCase.Saddle4];
            for k = 1:2
                [~, p] = testCase.open(models(k));
                word = findobj(p.Axes, "Tag", "pc-auto-label");
                testCase.assertNumElements(word, 1);
                testCase.verifyEqual(strtrim(string(word.String)), want(k));
            end
        end

        function aLineOfEquilibriaIsReadableAndSaysSo(testCase)
            testCase.verifyWarningFree(@() testCase.open(testCase.Line));
            [~, p] = testCase.open(testCase.Line);
            fixtures.waitForPlaced(p.Axes);
            labels = findobj(p.Axes, "Tag", "pc-auto-label");
            testCase.assertGreaterThan(numel(labels), 10);
            drawnow;
            testCase.verifyEqual(testCase.overlaps(labels), 0, "type labels");
            testCase.verifyEqual(testCase.overlaps(findobj(p.Axes, "Tag", "pc-point-name")), 0, "names");
            testCase.verifyTrue(any(arrayfun(@(t) logical(t.Visible), labels)));
            testCase.verifySubstring(p.Status, "not isolated");
        end

        function aClickOnALineOfEquilibriaGivesAdviceThatHelps(testCase)
            [~, p] = testCase.open(testCase.Axis);
            p.setClickMode("Equilibrium");
            testCase.press(p, "normal");
            testCase.verifySubstring(p.Status, "Points list");
            testCase.verifyFalse(contains(p.Status, "closer"), p.Status);
        end

        function aDulacFunctionOneOnAConservativeFieldIsInconclusive(testCase)
            m = phasecont.Model.fromSource("x'=3*x^3*y^2+x*cos(x*y)" + newline ...
                + "y'=-(3*x^2*y^3+y*cos(x*y))" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            r = phasecont.closedOrbitChecks(m, Region = [-2 2 -2 2], Grid = [41 41], Dulac = "1");
            testCase.verifyEqual(r.Dulac.Verdict, "inconclusive", r.Dulac.Reason);
        end

        function aClickOnAMapWithoutNNamesTheBox(testCase)
            [st, p] = testCase.open(testCase.Henon);
            testCase.press(p, "normal");
            testCase.verifyEqual(p.Status, "Enter the number of iterates N first.");
            b = testCase.one(st, "pc-run-initial");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(p.Status, "Enter the number of iterates N first.");
        end

        function aRightDragMovesTheWindow(testCase)
            [~, p] = testCase.open(testCase.Damped);
            p.setWindow([-2 2 -1 1]);
            n = numel(testCase.runs(p));
            searches = p.SearchCount;
            testCase.press(p, "alt");
            from = p.Figure.CurrentPoint;
            p.panTo(from + [40 -20]);
            moved = [p.Axes.XLim p.Axes.YLim];
            testCase.verifyLessThan(moved(1), -2);
            testCase.verifyGreaterThan(moved(3), -1);
            testCase.verifyEqual(diff(moved(1:2)), 4, AbsTol = 1e-12);
            testCase.verifyEqual(diff(moved(3:4)), 2, AbsTol = 1e-12);
            testCase.verifyEqual(p.Window, [-2 2 -1 1], "the window is set at release");
            p.Figure.WindowButtonUpFcn(p.Figure, struct());
            testCase.verifyEqual(p.Window, moved, AbsTol = 1e-12);
            testCase.verifyEqual(p.SearchCount, searches + 1);
            testCase.verifyNumElements(testCase.runs(p), n);
            testCase.verifyEmpty(p.Figure.WindowButtonMotionFcn);
            testCase.verifyEmpty(p.Figure.WindowButtonUpFcn);
        end

        function theWheelZoomsAboutThePointer(testCase)
            [st, p] = testCase.open(testCase.Damped);
            p.setWindow([-2 2 -1 1]);
            testCase.verifyNotEmpty(p.Figure.WindowScrollWheelFcn);
            f = 1.2 ^ -2;
            want = [1 + (-2 - 1) * f, 1 + (2 - 1) * f, 0.5 + (-1 - 0.5) * f, 0.5 + (1 - 0.5) * f];
            % Both notches and the reads must come before the wheel rests
            % (0.4 s). A slower try is made again, at most twice.
            for k = 1:3
                searches = p.SearchCount;
                clock = tic;
                p.zoomAt(-1, [1 0.5]);
                p.zoomAt(-1, [1 0.5]);
                limits = [p.Axes.XLim p.Axes.YLim];
                early = p.Window;
                if toc(clock) < 0.4 || k == 3
                    break
                end
                pause(1);
                p.setWindow([-2 2 -1 1]);
            end
            testCase.verifyEqual(limits, want, AbsTol = 1e-12);
            testCase.verifyEqual(early, [-2 2 -1 1], "the window waits for the wheel to rest");
            % A hidden window may hold the timer back while it draws.
            for k = 1:150
                pause(0.2);
                if ~isequal(p.Window, [-2 2 -1 1])
                    break
                end
            end
            testCase.verifyEqual(p.Window, want, AbsTol = 1e-12);
            testCase.verifyEqual(p.SearchCount, searches + 1, "one search for both notches");
            % The Time tab keeps the zoom of MATLAB, which this callback
            % would switch off.
            testCase.choose(st, "Time");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
            testCase.choose(st, "2D");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn);
            delete(p);
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
        end

        function theKeyOfTheMarksAndTheMouseIsSaid(testCase)
            [st, p] = testCase.open(testCase.Center);
            key = testCase.one(st, "pc-color-line");
            testCase.verifySubstring(string(key.Text), "&#9675; unstable or marginal");
            testCase.verifySubstring(string(key.Tooltip), "Wheel: zoom");
            fit = testCase.one(st, "pc-fit-window");
            testCase.verifySubstring(string(fit.Tooltip), "wheel");
            testCase.verifyNotEmpty(p.AutoEquilibria);
        end

        function eachRunHasItsColorInTheTimeTab(testCase)
            models = [testCase.Damped testCase.Henon];
            for k = 1:2
                [st, p] = testCase.open(models(k));
                if p.Model.IsMap
                    p.setT(10);
                end
                p.clear();
                p.clickAt(0.2, 0.1);
                testCase.choose(st, "Time");
                ax = testCase.one(st, "pc-time-axes");
                x = findobj(ax, "Tag", "pc-time-series", "-and", "UserData", "x");
                y = findobj(ax, "Tag", "pc-time-series", "-and", "UserData", "y");
                testCase.verifyNotEqual(x.Color, y.Color, "one run: a color per variable");
                p.clickAt(0.4, -0.1);
                drawnow;
                x = flip(findobj(ax, "Tag", "pc-time-series", "-and", "UserData", "x"));
                y = flip(findobj(ax, "Tag", "pc-time-series", "-and", "UserData", "y"));
                testCase.assertNumElements(x, 2);
                lines = flip(findobj(p.Axes, "Tag", "pc-trajectory"));
                testCase.assertNumElements(lines, 2);
                for i = 1:2
                    testCase.verifyEqual(x(i).Color, lines(i).Color, "run " + i);
                    testCase.verifyEqual(y(i).Color, lines(i).Color, "run " + i);
                end
                testCase.verifyNotEqual(x(1).Color, x(2).Color);
                testCase.verifyTrue(string(x(1).LineStyle) ~= string(y(1).LineStyle) ...
                    || string(x(1).Marker) ~= string(y(1).Marker), "variables differ");
                testCase.verifySubstring(string(ax.Legend.Title.String), "one per run");
                testCase.verifySubstring(string(testCase.one(st, "pc-color-line").Text), "run");
            end
        end

        function theNamesOfTheTDViewDoNotStack(testCase)
            [st, ~] = testCase.open(testCase.Line);
            % The names are placed again when the axes have their size.
            drawnow;
            pause(1);
            drawnow;
            ax = testCase.one(st, "pc-td-axes");
            names = findobj(ax, "Tag", "pc-td-name");
            testCase.assertGreaterThan(numel(names), 10);
            words = findobj(ax, "Tag", "pc-td-word");
            % Reading Extent draws a hidden figure, which places the names
            % again for the size that the axes have.
            arrayfun(@(h) h.Extent, [names; words], UniformOutput = false);
            drawnow;
            testCase.verifyEqual(testCase.overlaps([names; words]), 0);
            testCase.verifyTrue(any(arrayfun(@(t) logical(t.Visible), names)));
            % A name that shows stands beside its own marker.
            marks = findobj(ax, "Tag", "pc-td-point");
            pixels = ax.InnerPosition(3:4) ./ [diff(ax.XLim) diff(ax.YLim)];
            for t = names(arrayfun(@(h) logical(h.Visible), names)).'
                m = marks(arrayfun(@(h) h.UserData == t.UserData, marks));
                away = abs((t.Position(1:2) - [m.XData m.YData]) .* pixels);
                testCase.verifyLessThanOrEqual(away, [90 50], string(t.String));
            end
        end

        function noTypeLabelOrPointNameReachesOutsideTheAxes(testCase)
            [st, p] = testCase.open("par k=3, d=0.4" + newline + "x'=x*(1-x/k)-x*y/(1+x)" + newline ...
                + "y'=-d*y+x*y/(1+x)" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.resize(st, 1100, 700);
            fixtures.waitForPlaced(p.Axes);
            % (0, 0), (3, 0) and (2/3, 35/27), each near an edge or a corner.
            windows = [-0.5 3.05 -0.5 2; -0.5 4 -0.5 1.31; -0.5 3.02 -2 0.02; -0.5 3.02 -0.02 2; ...
                -0.02 4 -2 0.02; -0.02 4 -0.02 2; -0.5 0.68 -0.5 1.31];
            for k = 1:size(windows, 1)
                p.setWindow(windows(k, :));
                drawnow;
                testCase.verifyWordsInside(p, mat2str(windows(k, :)));
            end
            % After a zoom with the wheel.
            p.setWindow([-1 4 -1 2]);
            p.zoomAt(-3, [3 0]);
            t0 = tic;
            while p.Window(1) == -1 && toc(t0) < 30
                pause(0.05);
            end
            testCase.assertNotEqual(p.Window(1), -1);
            drawnow;
            testCase.verifyWordsInside(p, "zoomed");
        end

        function theDiagramTextsOfAMapSayFixedPoint(testCase)
            [~, p] = testCase.open("par c=1" + newline + "x(t+1)=x^2+c" + newline + "y(t+1)=0.5*y" ...
                + newline + "done" + newline);
            p.diagramFrom("c", [0 2]);
            testCase.verifyEqual(p.Status, "There is no fixed point in the window to start the " ...
                + "diagram from. Press Fit or widen the window, then press Diagram.");
            [st, p] = testCase.open("par c=-6" + newline + "x(t+1)=x^2+c" + newline + "y(t+1)=0.5*y" ...
                + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            p.diagramFrom("c", [-7 0]);
            testCase.verifyEqual(p.Status, "There is no fixed point in the window, and the box ten " ...
                + "times as large holds 2 fixed points. Widen the window, pick one in the Points " ...
                + "list, then press Diagram.");
            p.setWindow([-4 4 -1 1]);
            p.diagramFrom("c", [-7 0]);
            % With nothing picked one press follows both fixed points.
            testCase.assertTrue(st.Runner.waitRun(90));
            testCase.verifySubstring(st.Status, "Diagram: followed 2 fixed points of the window in c");
        end

        function aPickWritesRoundingResidueAsZeroAsTheListDoes(testCase)
            [~, p] = testCase.open("x'=1e-16-x" + newline + "y'=-3e-17-y" + newline + "done" + newline);
            p.showEquilibria(true);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            testCase.assertNotEqual(p.AutoEquilibria.U(1), 0);
            p.selectPoint(1);
            testCase.verifySubstring(p.Status, "at x = 0, y = 0.");
        end
    end
end
