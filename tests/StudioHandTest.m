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

        function st = typedStudio(testCase)
            % A window with a model typed into its boxes and checked.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x' = y"; "y' = a*x - b*y - x^3"]);
            st.Editor.setParameters("a = 2" + newline + "b = 1");
            st.Editor.setInitial("x = 0.5" + newline + "y = 0.5");
            testCase.pressCheck(st);
            testCase.assertNotEmpty(st.Plane);
        end

        function pressCheck(~, st)
            b = findobj(st.Panels.Model, "Type", "uibutton", "Text", "Check");
            b.ButtonPushedFcn(b, struct());
        end

        function typeBox(testCase, st, tag, text)
            box = testCase.one(st, tag);
            box.Value = cellstr(splitlines(strjoin(string(text), newline)));
            box.ValueChangedFcn(box, struct());
        end

        function v = drawn(~, p)
            % The sorted coordinates of every line and arrow of the plane.
            h = [findobj(p.Axes, "Type", "line"); findobj(p.Axes, "Type", "quiver")];
            v = zeros(0, 1);
            for k = 1:numel(h)
                v = [v; h(k).XData(:); h(k).YData(:)]; %#ok<AGROW>
            end
            v = sort(v(isfinite(v)));
        end

        function t = tables(~, st)
            % The tables of the plane, without the boxes of the editor.
            tags = "pc-auto-table";
            t = cell(1, 0);
            h = findobj(st.Panels.Parameters, "Type", "uitable");
            h = [h; findobj(st.Figure, "Tag", tags(1))];
            for k = 1:numel(h)
                t{end+1} = h(k).Data; %#ok<AGROW>
            end
        end

        function resize(~, st, w, h)
            % A hidden window lays out in passes: wait until it stops.
            st.Figure.Position = [20 40 w h];
            st.applyLayout();
            drawnow;
            last = NaN;
            for k = 1:30
                pause(0.1);
                drawnow;
                c = findobj(st.Figure, "Tag", "pc-plane-tabs");
                now_ = getpixelposition(c, true);
                if k > 3 && isequal(now_, last)
                    break
                end
                last = now_;
            end
        end

        function note(~, seen, key, value)
            list = seen(char(key));
            value = string(value);
            if isempty(list) || list(end) ~= value
                seen(char(key)) = [list value]; %#ok<NASGU>
            end
        end


        function watch(testCase, st, seen)
            testCase.note(seen, "pointer", st.Figure.Pointer);
            if string(st.Figure.Pointer) == "watch"
                testCase.note(seen, "status", st.Status);
            end
        end

        function pressOnce(testCase, st, seen)
            if string(st.Figure.Pointer) == "watch"
                seen('built') = seen('built') + 1;
                if seen('n') == 0
                    seen('n') = 1; %#ok<NASGU>
                    testCase.pressCheck(st);
                end
            end
        end

        function yes = pressUnder(testCase, st, ed, seen)
            % The Check button, pressed while the question is open.
            seen('n') = seen('n') + 1;
            if seen('n') == 1
                testCase.pressCheck(st);
                d = ed.Diagnostics;
                if ~isempty(d)
                    seen('said') = char(strjoin(string({d.Message}), " ")); %#ok<NASGU>
                end
            end
            yes = false;
        end

        function yes = refuse(~, seen, message)
            seen('n') = seen('n') + 1;
            seen('said') = char(message); %#ok<NASGU>
            yes = false;
        end

        function varargout = noFile(~, seen)
            seen('n') = seen('n') + 1; %#ok<NASGU>
            varargout = {0, 0};
        end

        function r = panels(testCase, st)
            % What the plane and the panels of the window show for the model:
            % the drawing, the tables, a diagram, an ensemble, the closed
            % orbit check and the Time tab.
            p = st.Plane;
            r.Params = p.Params;
            r.Drawn = testCase.drawn(p);
            r.Tables = testCase.tables(st);
            p.selectPoint(1);
            st.Runner.setBounds([0 4]);
            st.Runner.start();
            testCase.assertTrue(st.Runner.waitRun(60));
            b = st.Runner.Branches{end};
            r.Branch = [b.Alpha b.U];
            st.Ensembler.setGrid(3);
            st.Ensembler.start();
            testCase.assertTrue(st.Ensembler.waitRun(60));
            r.Ensemble = st.Ensembler.Result.Final;
            testCase.push(st, "pc-orbit-check");
            r.Orbit = st.Status;
            testCase.choose(st, "Time");
            h = findobj(st.Figure, "Tag", "pc-time-series");
            r.Time = sort([h.YData]);
            testCase.choose(st, "2D");
        end

        function st = freshStudio(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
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
            % -8e-18 is rounding under the range 0 to 0.8 and shows as 0.
            for v = [-8.12252e-8 8.12252e-100 -0.000123456 -123456 0.4]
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

        function aNewPointDoesNotTakeANameAcrossTheScaleOfAnotherState(testCase)
            % x runs to 1e6 and y to 0.004: a point at y = 0.004 is not the
            % one that was at y = 0.001.
            [st, p] = testCase.open("x'=x*(1e6-x)/1e6" + newline ...
                + "y'=-(y-0.001)*(y-0.004)*1e3" + newline ...
                + "@ xlo=-1e5,xhi=1.1e6,ylo=0,yhi=0.002" + newline + "done" + newline);
            low = testCase.pointNames(st);
            testCase.assertNumElements(low, 2, join(low, ", "));
            p.setWindow([-1e5 1.1e6 0.003 0.005]);
            high = testCase.pointNames(st);
            testCase.assertNumElements(high, 2, join(high, ", "));
            testCase.verifyEmpty(intersect(extractBefore(low, " "), extractBefore(high, " ")), ...
                join(low, ", ") + " then " + join(high, ", "));
        end

        function anEmptyNarrowWindowShowsTheBoxesForAModel(testCase)
            % Half a screen with nothing typed yet: what the user needs are
            % the boxes, not an empty plane.
            st = testCase.freshStudio();
            tabs = testCase.one(st, "pc-view-tabs");
            testCase.resize(st, 720, 780);
            testCase.verifyEqual(string(tabs.SelectedTab.Tag), "pc-view-model");
            testCase.resize(st, 1400, 850);
            testCase.verifyEqual(string(tabs.SelectedTab.Tag), "pc-view-workspace");
            with = testCase.open(testCase.Duffing);
            testCase.resize(with, 720, 780);
            testCase.verifyEqual(string(testCase.one(with, "pc-view-tabs").SelectedTab.Tag), ...
                "pc-view-workspace");
        end

        function leavingABoxInTheModelTabStaysThere(testCase)
            % Half a screen: after the equations the user goes on to the
            % parameters, so the boxes must stay in sight. Check shows the
            % plane.
            st = testCase.typedStudio();
            testCase.resize(st, 720, 780);
            tabs = testCase.one(st, "pc-view-tabs");
            shownTab = @() string(tabs.SelectedTab.Tag);
            st.show("Model");
            testCase.assertEqual(shownTab(), "pc-view-model");
            before = st.Model;
            testCase.typeBox(st, "pc-editor-eq", ["x' = y" "y' = a*x - b*y - x^5"]);
            testCase.assertNotEqual(st.Model.Source, before.Source, st.Editor.Status);
            testCase.verifyEqual(shownTab(), "pc-view-model", "after an equation");
            testCase.typeBox(st, "pc-editor-par", "a = 3" + newline + "b = 1");
            testCase.verifyEqual(st.Plane.Params, [3; 1]);
            testCase.verifyEqual(shownTab(), "pc-view-model", "after a value");
            testCase.pressCheck(st);
            testCase.verifyEqual(shownTab(), "pc-view-workspace", "after Check");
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

        % ---- a Check of the model that stands ----

        function aCheckOfTheSameTextKeepsThePlane(testCase)
            st = testCase.typedStudio();
            p = st.Plane;
            p.clickAt(-0.5, -0.5);
            testCase.pressCheck(st);
            testCase.assertTrue(isvalid(p), "the plane was built again");
            testCase.verifySameHandle(st.Plane, p);
            testCase.verifyNumElements(p.Items, 2);
            testCase.verifySameHandle(st.Model, st.Editor.Model);
        end

        function newValuesFromABoxKeepThePlaneAsARebuildWouldLeaveIt(testCase)
            st = testCase.typedStudio();
            other = testCase.typedStudio();
            for s = [st other]
                s.Plane.clickAt(-0.5, -0.5);
                s.Plane.setParameter("b", 1.5);
                s.Plane.clickAt(1, -1);
            end
            p = st.Plane;
            % The window of the button keeps its plane; a script's check()
            % builds a new one. Both must show the same.
            testCase.typeBox(st, "pc-editor-par", "a = 3" + newline + "b = 1");
            testCase.typeBox(st, "pc-editor-ini", "x = 0.25" + newline + "y = 0.5");
            other.Editor.setParameters("a = 3" + newline + "b = 1");
            testCase.verifyTrue(other.Editor.check());
            other.Editor.setInitial("x = 0.25" + newline + "y = 0.5");
            testCase.verifyTrue(other.Editor.check());
            testCase.assertTrue(isvalid(p), "the plane was built again");
            testCase.verifySameHandle(st.Plane, p);
            testCase.verifySameHandle(p.Model, st.Editor.Model);
            q = other.Plane;
            testCase.verifyEqual(p.Params, q.Params);
            testCase.verifyEqual(p.Params, [3; 1.5], "the moved value stays");
            testCase.verifyEqual(p.Slice, q.Slice);
            testCase.verifyEqual(p.Window, q.Window, AbsTol = 1e-12);
            testCase.verifyEqual(testCase.drawn(p), testCase.drawn(q), AbsTol = 1e-9);
            testCase.verifyEqual(testCase.tables(st), testCase.tables(other));
            testCase.verifyEqual(testCase.pointNames(st), testCase.pointNames(other));
            testCase.verifyEqual(cellfun(@(c) c.P(1), p.Items), 3 * ones(1, numel(p.Items)));
            testCase.verifySubstring(st.Status, "Computed " + numel(p.Items) + " trajector");
            testCase.push(st, "pc-btn-reset");
            testCase.push(other, "pc-btn-reset");
            testCase.verifyEqual(st.Plane.Params, [3; 1]);
            testCase.verifyEqual(st.Plane.Params, other.Plane.Params);
            testCase.verifyEqual(st.Plane.Slice, other.Plane.Slice);
            testCase.verifyEqual(testCase.drawn(st.Plane), testCase.drawn(other.Plane), AbsTol = 1e-9);
        end

        function aChangedEquationBuildsThePlaneOnce(testCase)
            st = testCase.typedStudio();
            first = st.Plane;
            testCase.typeBox(st, "pc-editor-eq", ["x' = y"; "y' = a*x - b*y - x^5"]);
            second = st.Plane;
            testCase.verifyNotEqual(second, first);
            testCase.pressCheck(st);
            testCase.assertTrue(isvalid(second), "the Check built it a second time");
            testCase.verifySameHandle(st.Plane, second);
        end

        function theWindowSaysItIsBusyWhileThePlaneIsBuilt(testCase)
            st = testCase.typedStudio();
            seen = containers.Map({'pointer', 'status'}, {strings(1, 0), strings(1, 0)});
            a = addlistener(st.Figure, "Pointer", "PostSet", @(~, ~) testCase.watch(st, seen));
            testCase.addTeardown(@() delete(a));
            testCase.typeBox(st, "pc-editor-eq", ["x' = y"; "y' = a*x - b*y - x^5"]);
            testCase.verifyEqual(seen('pointer'), ["watch" "arrow"]);
            said = seen('status');
            testCase.assertNotEmpty(said);
            testCase.verifySubstring(said(1), "Building");
            testCase.verifyFalse(contains(st.Status, "Building"), st.Status);
        end

        function aCheckPressedWhileOneRunsDoesNotRunAgain(testCase)
            st = testCase.typedStudio();
            seen = containers.Map({'n', 'built'}, {0, 0});
            a = addlistener(st.Figure, "Pointer", "PostSet", @(~, ~) testCase.pressOnce(st, seen));
            testCase.addTeardown(@() delete(a));
            testCase.typeBox(st, "pc-editor-eq", ["x' = y"; "y' = a*x - b*y - x^5"]);
            testCase.assertEqual(seen('n'), 1, "the Check button was pressed during the build");
            testCase.verifyEqual(seen('built'), 1);
        end


        % ---- a step of a slider ----

        function theTablesFollowWhenTheKnobIsLetGo(testCase)
            st = testCase.typedStudio();
            other = testCase.typedStudio();
            p = st.Plane;
            s = testCase.one(st, "pc-slider-1");
            testCase.assertEqual(string(testCase.one(st, "pc-slider-target-1").Value), "p:a");
            box = testCase.one(st, "pc-slider-value-1");
            tip = string(box.Tooltip);
            before = testCase.tables(st);
            list = testCase.one(st, "pc-auto-table");
            rows = list.Data;
            s.ValueChangingFcn(s, struct("Value", 3));
            testCase.verifyEqual(p.Params(1), 3);
            testCase.verifyEqual(box.Value, 3);
            testCase.verifyEqual(testCase.tables(st), before, ...
                "a table was written while the knob was held");
            testCase.verifyEqual(list.Data, rows);
            testCase.verifyEqual(string(box.Tooltip), tip);
            s.ValueChangedFcn(s, struct("Value", 3));
            other.Plane.editParameter("a", 3);
            testCase.verifyEqual(testCase.tables(st), testCase.tables(other));
            testCase.verifyNotEqual(list.Data, rows);
            testCase.verifySubstring(string(box.Tooltip), "Now 3.");
            testCase.verifyEqual(testCase.drawn(p), testCase.drawn(other.Plane), AbsTol = 1e-9);
        end

        function aCheckPressedUnderTheDiscardQuestionWritesNothing(testCase)
            st = testCase.freshStudio();
            ed = st.Editor;
            ed.setEquations("x' = r*x - x^3");
            ed.setParameters("r = 1");
            ed.setInitial("x = 0");
            testCase.assertTrue(ed.check(), ed.Status);
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            st.Runner.start();
            st.Runner.waitRun(60);
            testCase.assertTrue(st.Runner.unsaved());
            seen = containers.Map({'n', 'said'}, {0, ''});
            st.Confirm = @(~, ~) testCase.pressUnder(st, ed, seen);
            st.Figure.Visible = "on";
            testCase.typeBox(st, "pc-editor-eq", "x' = r*x - x^5");
            testCase.verifyEqual(seen('n'), 1);
            testCase.verifyFalse(contains(string(seen('said')), "Not in use yet"), string(seen('said')));
            st.Confirm = @(~, ~) true;
        end

        function theQuestionAfterOpenFileNamesTheFile(testCase)
            st = testCase.freshStudio();
            ed = st.Editor;
            ed.setEquations("x' = r*x - x^3");
            ed.setParameters("r = 1");
            ed.setInitial("x = 0");
            testCase.assertTrue(ed.check(), ed.Status);
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            st.Runner.start();
            st.Runner.waitRun(60);
            testCase.assertTrue(st.Runner.unsaved());
            seen = containers.Map({'n', 'said'}, {0, ''});
            st.Confirm = @(~, message) testCase.refuse(seen, message);
            st.Figure.Visible = "on";
            ed.openAsked("other.ode");
            testCase.verifyEqual(string(seen('said')), "The diagram has branches that are " ...
                + "not in a saved session. Open the file and discard them?");
            st.Confirm = @(~, ~) true;
        end

        function theBottomLineSaysThatAModelWasNotTaken(testCase)
            st = testCase.typedStudio();
            p = st.Plane;
            testCase.typeBox(st, "pc-editor-eq", ["x' = y"; "y' = a*x - q*y"]);
            testCase.verifySubstring(st.Status, "The model was not taken");
            testCase.typeBox(st, "pc-editor-eq", ["x' = y"; "y' = a*x - b*y - x^3"]);
            testCase.verifySameHandle(st.Plane, p);
            testCase.verifyFalse(contains(st.Status, "not taken"), st.Status);
        end

        function theKeptPlaneServesEveryPanelLikeARebuiltOne(testCase)
            st = testCase.typedStudio();
            other = testCase.typedStudio();
            p = st.Plane;
            for a = [3 2.5]
                testCase.typeBox(st, "pc-editor-par", "a = " + a + newline + "b = 1");
                other.Editor.setParameters("a = " + a + newline + "b = 1");
                testCase.verifyTrue(other.Editor.check());
                testCase.assertSameHandle(st.Plane, p);
                testCase.verifyEqual(testCase.panels(st), testCase.panels(other), AbsTol = 1e-9);
                testCase.verifySubstring(st.scriptText(), "par a=" + a + ",");
            end
        end

        function aMapAndAThreeStateModelTakeNewValuesToo(testCase)
            cases = {["x(t+1) = a*x*(1-y)"; "y(t+1) = x"], "x = 0.2" + newline + "y = 0.3";
                "x(t+1) = a*x*(1-x)", "x = 0.2";
                "x' = a*x - x^3", "x = 0.5";
                ["x' = y"; "y' = z"; "z' = -a*z - y - x"], "x = 0.5" + newline + "y = 0" + newline + "z = 0"};
            for k = 1:size(cases, 1)
                about = strjoin(cases{k, 1}, "; ");
                st = testCase.freshStudio();
                other = testCase.freshStudio();
                for s = [st other]
                    s.Editor.setEquations(cases{k, 1});
                    s.Editor.setParameters("a = 2");
                    s.Editor.setInitial(cases{k, 2});
                    testCase.pressCheck(s);
                end
                p = st.Plane;
                testCase.typeBox(st, "pc-editor-par", "a = 1.5");
                other.Editor.setParameters("a = 1.5");
                testCase.verifyTrue(other.Editor.check(), about);
                testCase.assertTrue(isvalid(p), about);
                testCase.verifySameHandle(st.Plane, p, about);
                testCase.verifyEqual(p.Params, 1.5, about);
                testCase.verifyEqual(testCase.drawn(p), testCase.drawn(other.Plane), ...
                    about, AbsTol = 1e-9);
                testCase.verifyEqual(testCase.tables(st), testCase.tables(other), about);
                testCase.verifyEqual(st.scriptText(), other.scriptText(), about);
            end
        end

        function anEditOfAQuantityIsNotAnEditOfAValue(testCase)
            % p = ... and i = ... are quantities, not parameter lines.
            for name = ["p" "i"]
                st = testCase.freshStudio();
                st.Editor.setEquations(["x' = y"; name + " = a*x"; "y' = -" + name + " - y"]);
                st.Editor.setParameters("a = 2" + newline + "b = 1");
                st.Editor.setInitial("x = 0.5" + newline + "y = 0.5");
                testCase.pressCheck(st);
                testCase.assertNotEmpty(st.Plane, st.Editor.Status);
                p = st.Plane;
                testCase.typeBox(st, "pc-editor-eq", ["x' = y"; name + " = b*x"; "y' = -" + name + " - y"]);
                testCase.verifyFalse(isvalid(p), name + ": the equations changed");
            end
        end

        % ---- what the editor says ----

        function aForgottenPrimeSaysHowToWriteIt(testCase)
            st = testCase.freshStudio();
            ed = st.Editor;
            ed.setEquations("x = r*x - x^3");
            ed.setParameters("r = 1");
            ed.setInitial("x = 0.5");
            testCase.verifyFalse(ed.check());
            testCase.verifySubstring(ed.Diagnostics(1).Message, "write x' = ... there");
        end

        function saveAsOdeWithNoModelAsksForNoFileName(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            seen = containers.Map({'n', 'said'}, {0, ''});
            st.PutFile = @(varargin) testCase.noFile(seen);
            b = findobj(st.Figure, "Type", "uibutton", "Text", "Save as .ode");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(seen('n'), 0);
            testCase.verifyEqual(st.Editor.Status, "There is no model to save. Click Check first.");
        end

        function anotherFileClearsTheProblemsOfTheLast(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            empty = fullfile(d, "empty.ode");
            fclose(fopen(empty, "w"));
            text = fullfile(d, "notes.txt");
            writelines("hello", text);
            st.Editor.openAsked(empty);
            list = findobj(st.Panels.Model, "Type", "uilistbox");
            testCase.verifySubstring(strjoin(string(list.Items), " "), "empty.ode is empty");
            st.Editor.openAsked(text);
            testCase.verifySubstring(st.Editor.Status, ".txt");
            testCase.verifyEmpty(list.Items);
        end

        function oneWarningIsShownWholeAndStaysOutOfTheCommandWindow(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x' = 2x - x^3"; "y' = -y"]);
            st.Editor.setInitial("x = 1, y = 1");
            said = evalc("testCase.pressCheck(st)");
            testCase.verifyFalse(contains(said, "Warning"), said);
            hint = testCase.one(st, "pc-editor-hint");
            testCase.verifyEqual(string(hint.Visible), "on");
            testCase.verifySubstring(string(hint.Text), "write `2*x`");
        end

        % ---- a narrow window ----

        function halfAScreenKeepsTheSliderAndTheButtons(testCase)
            st = testCase.open(testCase.Duffing);
            for sz = [707 817; 700 470; 640 817]'
                testCase.resize(st, sz(1), sz(2));
                at = "at " + sz(1) + " by " + sz(2);
                s = getpixelposition(testCase.one(st, "pc-slider-1"), true);
                testCase.verifyGreaterThanOrEqual(s(3), 60, at);
                for tag = ["pc-run-initial" "pc-slider-diagram-1" "pc-theme"]
                    c = testCase.one(st, tag);
                    r = getpixelposition(c, true);
                    testCase.verifyTrue(shown(c), tag + " " + at);
                    testCase.verifyLessThanOrEqual(r(1) + r(3), sz(1) + 1, tag + " " + at);
                    testCase.verifyGreaterThan(r(3), 30, tag + " " + at);
                end
            end
            % What was folded is in a tab, and it comes back.
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-view-points"));
            st.show("Points");
            testCase.verifyEqual(string(testCase.one(st, "pc-view-tabs").SelectedTab.Tag), "pc-view-points");
            testCase.resize(st, 1400, 850);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-view-points"));
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-view-model"));
            testCase.verifyTrue(shown(testCase.one(st, "pc-auto-table")));
            testCase.verifyTrue(shown(testCase.one(st, "pc-editor-eq")));
        end

        function aWindowTooSmallSaysSo(testCase)
            st = testCase.open(testCase.Duffing);
            testCase.resize(st, 400, 320);
            testCase.verifySubstring(st.Status, "too small");
            testCase.resize(st, 540, 440);
            testCase.verifyFalse(contains(st.Status, "too small"), st.Status);
            testCase.resize(st, 539, 440);
            testCase.verifySubstring(st.Status, "too small");
            testCase.resize(st, 1100, 700);
            testCase.verifyFalse(contains(st.Status, "too small"), st.Status);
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
