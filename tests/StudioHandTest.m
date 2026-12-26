classdef StudioHandTest < matlab.unittest.TestCase
    % Faults that a user finds with the mouse and the keyboard in
    % phasecont.app.Studio. The windows are hidden: a gesture is played by
    % the callbacks that the window runs for it.

    properties (Constant)
        Lorenz = "par s=10,r=28,b=2.667" + newline + "x'=s*(y-x)" + newline ...
            + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline ...
            + "init x=1,y=1,z=1" + newline + "done" + newline
        Predator = "par K=4,d=0.5" + newline + "x'=x*(1-x/K)-x*y/(1+x)" + newline ...
            + "y'=-d*y+x*y/(1+x)" + newline + "init x=1,y=1" + newline + "done" + newline
        Duffing = "par a=2" + newline + "x'=y" + newline + "y'=a*x-y-x^3" + newline ...
            + "done" + newline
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
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(m, true);
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function choose(testCase, st, title)
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function more(testCase, st)
            b = testCase.one(st, "pc-more");
            b.Value = ~b.Value;
            b.ValueChangedFcn(b, struct());
        end

        function s = pointNames(testCase, st)
            % The name in the Points list of each state, one "name x y" each.
            tbl = testCase.one(st, "pc-auto-table");
            s = strings(1, size(tbl.Data, 1));
            names = string(tbl.RowName);
            for k = 1:numel(s)
                s(k) = names(k) + sprintf(" %.4f %.4f", tbl.Data{k, 1}, tbl.Data{k, 2});
            end
            s = sort(s);
        end
    end

    methods (Test)
        % ---- the knob of a slider ----

        function aKnobLetGoWhereItStartedIsFree(testCase)
            % Out to 3 and back to 2 sends no ValueChanged: the release of
            % the mouse button ends the drag.
            [st, p] = testCase.open(testCase.Duffing);
            p.clickAt(0.5, 0.5);
            p.clickAt(-0.5, -0.5);
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangingFcn(s, struct("Value", 3));
            s.ValueChangingFcn(s, struct("Value", 2));
            p.releaseSliders();
            testCase.verifyFalse(contains(p.Status, "still to compute"), p.Status);
            p.setParameter("a", 1.5);
            testCase.verifyEqual(s.Value, 1.5, "the knob follows again");
        end

        % ---- the 3D view and the mouse ----

        function a3DViewTurnsAndZoomsWithTheMouse(testCase)
            [st, p] = testCase.open(testCase.Lorenz);
            testCase.choose(st, "3D");
            testCase.assertGreaterThan(p.ZIndex, 0);
            drawnow
            before = p.Axes.View;
            runs = numel(p.Items);
            at = st.Figure.CurrentPoint(1, 1:2);
            p.Axes.ButtonDownFcn(p.Axes, struct());
            testCase.assertNotEmpty(st.Figure.WindowButtonMotionFcn, "a press follows the pointer");
            p.turnTo(at + [3 0]);
            testCase.verifyEqual(p.Axes.View, before, "4 pixels do not turn");
            p.turnTo(at + [60 30]);
            testCase.verifyNotEqual(p.Axes.View(1), before(1));
            testCase.verifyNotEqual(p.Axes.View(2), before(2));
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            testCase.verifyEmpty(st.Figure.WindowButtonMotionFcn);
            testCase.verifyEmpty(st.Figure.WindowButtonUpFcn);
            testCase.verifyNumElements(p.Items, runs, "a drag starts no run");
            % The wheel zooms all three axes.
            testCase.assertNotEmpty(st.Figure.WindowScrollWheelFcn);
            r = getpixelposition(p.Axes, true);
            width = [diff(p.Axes.XLim) diff(p.Axes.YLim) diff(p.Axes.ZLim)];
            p.wheelAt(2, r(1:2) + r(3:4) / 2);
            now = [diff(p.Axes.XLim) diff(p.Axes.YLim) diff(p.Axes.ZLim)];
            testCase.verifyGreaterThan(now, 1.1 * width);
            pause(1);
            drawnow
            testCase.verifyEqual(diff(p.Window(1:2)), now(1), RelTol = 1e-12);
            testCase.verifyEqual(diff(p.ZWindow), now(3), RelTol = 1e-12);
        end

        % ---- Reset in the 3D view ----

        function resetGivesTheZRangeOfTheFirst3DView(testCase)
            [st, p] = testCase.open(testCase.Lorenz);
            testCase.choose(st, "3D");
            first = p.ZWindow;
            points = numel(p.AutoEquilibria);
            testCase.assertEqual(points, 3);
            testCase.push(st, "pc-btn-reset");
            testCase.verifyEqual(p.ZWindow, first);
            testCase.verifyEqual(p.Axes.ZLim, first);
            testCase.verifyNumElements(p.AutoEquilibria, points);
        end

        % ---- the tables of the editor ----

        function theTablesRefuseACommaAndAWord(testCase)
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.selectTab("Table");
            tbl = findobj(app.Figure, "Tag", "pc-editor-params");
            app.setTable(Params = table("k", 1, VariableNames = ["Name" "Value"]));
            edit = @(typed, new) tbl.CellEditCallback(tbl, ...
                struct("Indices", [1 2], "NewData", new, "EditData", typed, "PreviousData", 1));
            % What a column of numbers makes of the text stands in the cell
            % when the callback runs.
            put = @(v) set(tbl, "Data", {'k', v});
            put(5); edit('0,5', 5);
            testCase.verifyEqual(tbl.Data{1, 2}, 1);
            testCase.verifyEqual(app.Status, "Type k with a point for decimals, not a comma.");
            put(NaN); edit('abc', NaN);
            testCase.verifyEqual(tbl.Data{1, 2}, 1);
            testCase.verifyEqual(app.Status, "Type a finite number for k.");
            put(NaN); edit('1/3', NaN);
            testCase.verifyEqual(tbl.Data{1, 2}, 1/3);
            testCase.verifyEqual(app.Status, "Not applied yet: click Check.");
            put(NaN); edit('2*pi', NaN);
            testCase.verifyEqual(tbl.Data{1, 2}, 2*pi);
            put(2); edit('+2', 2);
            testCase.verifyEqual(tbl.Data{1, 2}, 2);
            put(NaN); edit('', NaN);
            testCase.verifyEqual(app.Status, "Not applied yet: click Check.");
        end

        % ---- the value box of a slider ----

        function theValueBoxOfASliderShowsTheExponent(testCase)
            [st, p] = testCase.open("par mu=0.4" + newline + "x'=y" + newline ...
                + "y'=mu*(1-x^2)*y-x" + newline + "done" + newline);
            box = testCase.one(st, "pc-slider-value-1");
            for v = [-8.12252e-18 8.12252e-100 -0.000123456 -123456 0.4]
                p.setParameter("mu", v);
                shown = strtrim(string(sprintf(box.ValueDisplayFormat, box.Value)));
                testCase.verifyEqual(str2double(shown), v, shown, RelTol = 0.05);
                testCase.verifyLessThanOrEqual(strlength(shown), 10, shown);
                row = box.Parent;
                width = row.ColumnWidth{box.Layout.Column};
                testCase.verifyGreaterThanOrEqual(width, 7 * strlength(shown) + 8, shown);
                testCase.verifySubstring(string(box.Tooltip), sprintf("%.15g", v));
            end
        end

        % ---- the column of More ----

        function theClosedColumnIsOutOfTheTabOrder(testCase)
            [st, ~] = testCase.open(testCase.Duffing);
            z = testCase.one(st, "pc-z-axis");
            testCase.verifyFalse(shown(z), "More is closed");
            testCase.more(st);
            testCase.verifyTrue(shown(z), "More is open");
            testCase.more(st);
            testCase.verifyFalse(shown(z), "More is closed again");
        end

        % ---- the names of the points ----

        function aPointKeepsItsName(testCase)
            [st, p] = testCase.open(testCase.Predator);
            % No search has run since the opening named the points.
            testCase.assertNumElements(p.AutoEquilibria, 3);
            first = testCase.pointNames(st);
            for w = {[-1 5 -1 3], [0.5 6 -0.5 3], [-6 6 -4 4]}
                p.setWindow(w{1});
                for name = testCase.pointNames(st)
                    testCase.verifyTrue(any(name == first), name + " in " + mat2str(w{1}) ...
                        + ", first " + join(first, ", "));
                end
            end
            % Zooms that leave points out and bring them back.
            for w = {[2 6 -0.5 1], [0.5 1.6 1 2], [-1 5 -1 3]}
                p.setWindow(w{1});
                for name = testCase.pointNames(st)
                    testCase.verifyTrue(any(name == first), name + " in " + mat2str(w{1}) ...
                        + ", first " + join(first, ", "));
                end
            end
            p.setParameter("d", 0.52);
            testCase.verifyEqual(extractBefore(testCase.pointNames(st), " "), ...
                extractBefore(first, " "), join(testCase.pointNames(st), ", "));
            testCase.push(st, "pc-fit-window");
            testCase.verifyEqual(extractBefore(testCase.pointNames(st), " "), ...
                extractBefore(first, " "), join(testCase.pointNames(st), ", "));
            h = findobj(p.Axes, "Tag", "pc-point-name");
            testCase.verifyEqual(sort(string({h.String})), ["P1" "P2" "P3"]);
            testCase.push(st, "pc-btn-reset");
            testCase.verifyEqual(extractBefore(testCase.pointNames(st), " "), ["P1" "P2" "P3"]);
        end

        function aPointThatIsAloneStaysP1(testCase)
            [st, p] = testCase.open("par a=2" + newline + "x'=y" + newline ...
                + "y'=a-x-y" + newline + "done" + newline);
            testCase.assertEqual(extractBefore(testCase.pointNames(st), " "), "P1");
            % A jump as a click on the diagram makes it.
            p.setParameter("a", 0.4);
            testCase.verifyEqual(extractBefore(testCase.pointNames(st), " "), "P1");
        end

        % ---- polar names ----

        function polarAxesDoNotRepeatAVariableName(testCase)
            cm = phasecont.internal.coordMap;
            testCase.verifyEqual(cm.labels("polar", "math", ["x" "y"]), ...
                ["X = x cos(y)" "Y = x sin(y)"]);
            testCase.verifyEqual(cm.labels("cylindrical", "math", ["x" "y" "z"]), ...
                ["X = x cos(y)" "Y = x sin(y)" "z = z"]);
            testCase.verifyEqual(cm.labels("spherical", "math", ["x" "y" "z"]), ...
                ["X = x sin(z) cos(y)" "Y = x sin(z) sin(y)" "Z = x cos(z)"]);
            testCase.verifyEqual(cm.labels("polar", "math", ["r" "th"]), ...
                ["x = r cos(th)" "y = r sin(th)"]);
        end

        % ---- a delay model ----

        function theDelaySentenceHasNoEngineText(testCase)
            err = MException("phasecont:engine:badArg", "The model has delay terms, and " ...
                + "simulate is for ODE models and maps. For a delay model use " ...
                + "phasecont.continuation with Roots = struct(N = ..., ReMin = ...).");
            testCase.verifyEqual(string(phasecont.app.RunPanel.plainError(err)), ...
                "The model has delay terms, so the plane runs nothing for it: " ...
                + "start runs in the Run tab.");
        end
    end
end

function tf = shown(c)
% False when the control or one of its parents is not visible.
tf = true;
while ~isempty(c) && ~isa(c, "matlab.ui.Figure")
    if isprop(c, "Visible") && string(c.Visible) == "off"
        tf = false;
        return
    end
    c = c.Parent;
end
end
