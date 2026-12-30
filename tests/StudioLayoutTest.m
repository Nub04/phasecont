classdef StudioLayoutTest < matlab.unittest.TestCase
    % Tests the layout of the Studio plane: one row of buttons and the
    % sliders above the plot, the settings behind More, T in the start row,
    % the side column with the trace-determinant view and the closed-orbit
    % checks, and the case bar (docs/SPEC.md, section 8ao). The windows are
    % hidden. Controls are driven through their tags and callbacks.

    properties (Constant)
        % Two states, two parameters: a focus at the origin.
        Damped = "par c=0.25,w=1" + newline + "x'=y" + newline + ...
            "y'=-w*sin(x)-c*y" + newline + "init x=1,y=0" + newline + "done" + newline
        % x(t) = x0 exp(a t), y(t) = y0 exp(b t).
        Two = "par a=-1,b=-2" + newline + "x'=a*x" + newline + "y'=b*y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
        One = "par a=1" + newline + "x'=a-x" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Delayed = "par a=1" + newline + "x'=-a*delay(x,1)" + newline + "init x=1" + ...
            newline + "done" + newline
        Other = "par q=1" + newline + "x'=-q*x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Henon = "par a=1.4" + newline + "x(t+1)=1-a*x^2+y" + newline + "y(t+1)=0.3*x" + newline + ...
            "init x=0.1,y=0.1" + newline + "done" + newline
        LongNames = "par gamma_membrane=0.25" + newline + ...
            "membrane_voltage'=recovery_variable-gamma_membrane*membrane_voltage*membrane_voltage*membrane_voltage" + newline + ...
            "recovery_variable'=-membrane_voltage-gamma_membrane*recovery_variable-gamma_membrane*membrane_voltage" + newline + ...
            "init membrane_voltage=1,recovery_variable=0" + newline + "done" + newline
    end

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function [st, p, m] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function resize(~, st, w, h)
            % A hidden window gets no SizeChangedFcn. On a busy machine a late
            % report of the size before can still come in after the new size was
            % asked for, so wait until the asked size has stayed for a moment.
            p = st.Figure.Position;
            st.Figure.Position = [p(1) p(2) w h];
            stayed = 0;
            clock = tic;
            while stayed < 4 && toc(clock) < 20
                pause(0.05);
                stayed = (stayed + 1) * isequal(st.Figure.Position(3:4), [w h]);
            end
            st.applyLayout();
            drawnow;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function toggle(testCase, st, tag, value)
            b = testCase.one(st, tag);
            b.Value = value;
            b.ValueChangedFcn(b, struct());
        end

        function type(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            f.ValueChangedFcn(f, struct());
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function n = count(~, p, tag)
            n = numel(findobj(p.Axes, "Tag", tag));
        end

        function w = column(testCase, st)
            % Pixel width of the column of the plot tabs, read once it
            % stops changing: a hidden window lays out in passes.
            tabs = testCase.one(st, "pc-plane-tabs");
            fixtures.waitForPlaced(tabs);
            w = NaN;
            for k = 1:20
                drawnow;
                p = getpixelposition(tabs, true);
                if k > 3 && p(3) == w
                    return
                end
                w = p(3);
                pause(0.05);
            end
        end

    end

    methods (Test)
        % ---- folded settings ----

        function theSettingsAreFoldedUntilMore(testCase)
            st = testCase.open(testCase.Damped);
            grid = testCase.one(st, "pc-plane-tabs").Parent;
            testCase.verifyEqual(st.sideWidth(), 0);
            testCase.verifyEqual(grid.ColumnWidth{1}, 0);
            testCase.verifyFalse(logical(testCase.one(st, "pc-more").Value));
            testCase.toggle(st, "pc-more", true);
            testCase.verifyGreaterThan(st.sideWidth(), 200);
            testCase.verifyEqual(grid.ColumnWidth{1}, st.sideWidth());
            testCase.toggle(st, "pc-more", false);
            testCase.verifyEqual(st.sideWidth(), 0);
            testCase.verifyEqual(grid.ColumnWidth{1}, 0);
        end

        function theFoldSurvivesAModelEdit(testCase)
            st = testCase.open(testCase.Damped);
            testCase.toggle(st, "pc-more", true);
            m = phasecont.Model.fromSource(testCase.Two);
            testCase.addTeardown(@() delete(m));
            st.openModel(m);
            testCase.verifyGreaterThan(st.sideWidth(), 200);
            testCase.verifyTrue(logical(testCase.one(st, "pc-more").Value));
        end

        function theStatusOfAFoldedPlaneIsOnTheStatusLine(testCase)
            [st, p] = testCase.open(testCase.Damped);
            p.setParameter("c", 0.5);
            testCase.verifySubstring(st.Status, "c = 0.5.");
            testCase.verifyEqual(st.Status, p.Status);
        end

        function moreTakesTheSideColumnInANarrowWindow(testCase)
            st = testCase.open(testCase.Damped);
            testCase.resize(st, 1100, 700);
            side = testCase.one(st, "pc-side-tabs").Parent;
            outer = side.Parent;
            testCase.verifyGreaterThan(outer.ColumnWidth{2}, 200);
            testCase.toggle(st, "pc-more", true);
            testCase.verifyEqual(outer.ColumnWidth{2}, 0);
            testCase.toggle(st, "pc-more", false);
            testCase.verifyEqual(outer.ColumnWidth{2}, 240);
            % A wide window has room for both. The screen limits a window (some
            % are 1024 pixels wide), so every width counts as wide instead.
            st.MinAxesWidth = -Inf;
            testCase.resize(st, 1440, 850);
            testCase.toggle(st, "pc-more", true);
            testCase.verifyEqual(outer.ColumnWidth{2}, 240);
        end

        % ---- the row of buttons ----

        function theButtonsMirrorTheSettings(testCase)
            [st, p] = testCase.open(testCase.Damped);
            nb = @() testCase.one(st, "pc-btn-nullclines");
            ab = @() testCase.one(st, "pc-btn-arrows");
            bb = @() testCase.one(st, "pc-btn-backward");
            box = @(text) findobj(st.Figure, "Type", "uicheckbox", "-and", "Text", text);
            testCase.toggle(st, "pc-btn-nullclines", true);
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-nullcline"));
            testCase.verifyTrue(logical(box("Nullclines").Value));
            testCase.toggle(st, "pc-btn-arrows", true);
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-field"));
            testCase.verifyTrue(logical(box("Direction field").Value));
            p.showNullclines(false);
            p.showField(false);
            testCase.verifyFalse(logical(nb().Value));
            testCase.verifyFalse(logical(ab().Value));
            testCase.verifyFalse(logical(bb().Value));
            testCase.toggle(st, "pc-btn-backward", true);
            testCase.verifyEqual(p.Direction, "Both");
            testCase.toggle(st, "pc-btn-backward", false);
            testCase.verifyEqual(p.Direction, "Forward");
            p.setDirection("Backward");
            testCase.verifyTrue(logical(bb().Value));
            p.setDirection("Forward");
            testCase.verifyFalse(logical(bb().Value));
        end

        function clearAndFitAreInTheButtonRow(testCase)
            [st, p] = testCase.open(testCase.Damped);
            p.setT(5);
            p.clickAt(1, 0.5);
            testCase.push(st, "pc-fit-window");
            testCase.verifySubstring(p.Status, "fitted");
            testCase.push(st, "pc-btn-clear");
            testCase.verifyEmpty(p.Items);
            tabs = testCase.one(st, "pc-plane-tabs");
            row = testCase.one(st, "pc-buttons");
            testCase.verifySameHandle(row.Parent, tabs.Parent);
            testCase.verifyLessThan(row.Layout.Row, tabs.Layout.Row);
        end

        function aMapHasNoArrowsOrBackward(testCase)
            st = testCase.open(testCase.Henon);
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-arrows").Enable));
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-backward").Enable));
            testCase.verifyTrue(logical(testCase.one(st, "pc-btn-nullclines").Enable));
        end

        function theEquationsStandAboveTheButtons(testCase)
            st = testCase.open(testCase.Damped);
            text = string(testCase.one(st, "pc-equations").Text);
            testCase.verifySubstring(text, "x' = y");
            testCase.verifySubstring(text, "y' = -w*sin(x)-c*y");
            m = phasecont.Model.fromSource(testCase.LongNames);
            testCase.addTeardown(@() delete(m));
            st.openModel(m);
            [~, stem, ext] = fileparts(m.File);
            testCase.verifyEqual(string(testCase.one(st, "pc-equations").Text), ...
                "Model: " + stem + ext);
        end

        % ---- T in the start row ----

        function tIsInTheStartRow(testCase)
            [st, p] = testCase.open(testCase.Two);
            start = @() string(testCase.one(st, "pc-t-start").Value);
            mark = @() logical(testCase.one(st, "pc-t-start-default").Visible);
            testCase.verifyEqual(start(), "20");
            testCase.verifyTrue(mark());
            testCase.type(st, "pc-t-start", '7');
            testCase.verifyEqual(p.T, 7);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "7");
            testCase.verifyFalse(mark());
            testCase.push(st, "pc-t-start-double");
            testCase.verifyEqual(start(), "14");
            testCase.push(st, "pc-t-start-half");
            testCase.verifyEqual(start(), "7");
            testCase.type(st, "pc-t-field", '3');
            testCase.verifyEqual(start(), "3");
        end

        function theStartRowTFollowsTheSliderAndAMapSaysN(testCase)
            [st, p] = testCase.open(testCase.Two);
            list = testCase.one(st, "pc-slider-target-1");
            list.Value = 't';
            list.ValueChangedFcn(list, struct());
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangedFcn(s, struct("Value", 10));
            testCase.verifyEqual(p.T, 10);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-start").Value), "10");
            st2 = testCase.open(testCase.Henon);
            testCase.verifyEqual(string(testCase.one(st2, "pc-t-start-label").Text), "N");
            testCase.verifyEqual(string(testCase.one(st2, "pc-t-start").Value), "");
            testCase.verifyFalse(logical(testCase.one(st2, "pc-t-start-half").Enable));
        end

        % ---- the side column ----

        function theTraceDeterminantViewNamesThePoints(testCase)
            [st, p] = testCase.open(testCase.Damped);
            tbl = testCase.one(st, "pc-td-table");
            testCase.verifyEqual(string(tbl.Data(:, 1)).', "P" + (1:numel(p.AutoEquilibria)));
            c = p.AutoEquilibria(1).classify();
            testCase.verifyEqual(string(tbl.Data{1, 2}), string(sprintf('%.4g', c.T)));
            testCase.verifyEqual(string(tbl.Data{1, 3}), string(sprintf('%.4g', c.D)));
            testCase.verifyNotEmpty(testCase.one(st, "pc-td-axes"));
            testCase.verifyTrue(isDescendant(tbl, testCase.one(st, "pc-side-td")));
            testCase.verifyEmpty(findobj(st.Panels.Plane, "Type", "uitable"));
            % It follows an edit and a drag of a parameter.
            list = testCase.one(st, "pc-slider-target-1");
            testCase.verifyEqual(string(list.Value), "p:c");
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangingFcn(s, struct("Value", 0.4));
            tbl = testCase.one(st, "pc-td-table");
            testCase.verifyEqual(string(tbl.Data{1, 2}), "-0.4", "during the drag");
            s.ValueChangedFcn(s, struct("Value", 0.5));
            tbl = testCase.one(st, "pc-td-table");
            testCase.verifyEqual(string(tbl.Data{1, 2}), "-0.5");
        end

        function theTraceDeterminantViewSaysWhyItIsEmpty(testCase)
            st = testCase.open(testCase.Three);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-td-axes"));
            testCase.verifySubstring(string(testCase.one(st, "pc-td-note").Text), "two variables");
            note = testCase.one(st, "pc-td-view");
            testCase.verifyGreaterThan(note.Padding(1), 0, "the note stands off the edge of the tab");
            [st2, p] = testCase.open(testCase.Damped);
            p.showEquilibria(false);
            testCase.verifyEmpty(findobj(st2.Figure, "Tag", "pc-td-axes"));
            testCase.verifySubstring(string(testCase.one(st2, "pc-td-note").Text), "Find equilibria");
            delete(st2.Plane);
            testCase.verifyEmpty(findobj(st2.Figure, "Tag", "pc-td-view"));
            testCase.verifyEmpty(findobj(st2.Figure, "Tag", "pc-orbit-panel"));
        end

        function theClosedOrbitPanelDrawsOnThePlane(testCase)
            [st, p] = testCase.open(testCase.Damped);
            testCase.verifyTrue(isDescendant(testCase.one(st, "pc-orbit-panel"), ...
                testCase.one(st, "pc-side-orbit")));
            testCase.push(st, "pc-orbit-check");
            testCase.verifyGreaterThan(testCase.count(p, "pc-orbit-mark"), 0);
            % The marks stay behind everything after a window change.
            p.showNullclines(true);
            p.setWindow([-2 2 -2 2]);
            kids = p.Axes.Children;
            tags = arrayfun(@(h) string(h.Tag), kids);
            testCase.verifyGreaterThan(find(tags == "pc-orbit-mark", 1), ...
                find(tags == "pc-nullcline", 1, "last"));
            p.setT(1);
            p.clickAt(1, 1);
            tags = arrayfun(@(h) string(h.Tag), p.Axes.Children);
            testCase.verifyGreaterThan(find(tags == "pc-orbit-mark", 1), ...
                find(tags == "pc-trajectory", 1, "last"));
        end

        function theOrbitRegionFollowsSwappedAxes(testCase)
            [st, p] = testCase.open(testCase.Damped);
            p.setWindow([-3 3 -1 1]);
            p.setAxes("y", "x");
            p.setWindow([-2 2 -3 3]);
            testCase.push(st, "pc-orbit-use-window");
            testCase.verifyEqual(testCase.one(st, "pc-orbit-x0").Value, -3);
            testCase.verifyEqual(testCase.one(st, "pc-orbit-y1").Value, 2);
            testCase.push(st, "pc-orbit-check");
            mark = findobj(p.Axes, "Tag", "pc-orbit-mark");
            testCase.assertNotEmpty(mark);
            testCase.verifyLessThanOrEqual(max(mark(1).Vertices(:, 1)), 2 + 1e-9);
        end

        function aPolarViewHasNoOrbitMarks(testCase)
            [st, p] = testCase.open(testCase.Damped);
            testCase.push(st, "pc-orbit-check");
            testCase.verifyGreaterThan(testCase.count(p, "pc-orbit-mark"), 0);
            p.setCoordinates("polar");
            testCase.verifyEqual(testCase.count(p, "pc-orbit-mark"), 0);
            testCase.push(st, "pc-orbit-check");
            testCase.verifyEqual(testCase.count(p, "pc-orbit-mark"), 0);
            testCase.verifySubstring(st.Status, "2D euclidean view only");
        end

        function theOrbitPanelFollowsAParameter(testCase)
            [st, p] = testCase.open(testCase.Damped);
            % A parameter change makes a quick check again and marks a slow one
            % out of date. How long the check takes is the machine's, so it counts
            % as quick here.
            b = testCase.one(st, "pc-orbit-check");
            made = functions(b.ButtonPushedFcn).workspace{1};
            made.obj.FastSeconds = Inf;
            testCase.push(st, "pc-orbit-check");
            box = testCase.one(st, "pc-orbit-result");
            p.setParameter("c", 0.5);
            testCase.verifyFalse(contains(strjoin(string(box.Value)), "Out of date"));
            testCase.verifyGreaterThan(testCase.count(p, "pc-orbit-mark"), 0);
        end

        % ---- cases ----

        function aCaseSetsItsParametersInOneRerun(testCase)
            [st, p] = testCase.open(testCase.Two);
            p.setT(2);
            p.clickAt(1, 1);
            testCase.push(st, "pc-case-add");
            p.setParameter("a", -3);
            p.setParameter("b", -4);
            testCase.push(st, "pc-case-add");
            p.clickAt(1, 1);
            cases = findobj(st.Figure, "Tag", "pc-case");
            testCase.assertNumElements(cases, 2);
            first = cases(arrayfun(@(b) b.UserData == 1, cases));
            solves = containers.Map({'n'}, {0});
            p.RerunHook = @() bump(solves);
            first.Value = true;
            first.ValueChangedFcn(first, struct());
            testCase.verifyEqual(p.Params, [-1; -2]);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.P(:), [-1; -2]);
            testCase.verifyEqual(solves('n'), 1);
            testCase.verifyTrue(logical(first.Value));
            testCase.verifySubstring(p.Status, "a = -1");
        end

        function theCaseBarBelongsToTheWindow(testCase)
            [st, p] = testCase.open(testCase.Two);
            testCase.push(st, "pc-case-add");
            bar = testCase.one(st, "pc-case-bar");
            p.setParameter("a", 5);
            testCase.verifyFalse(logical(testCase.one(st, "pc-case").Value));
            m = phasecont.Model.fromSource(testCase.Other);
            testCase.addTeardown(@() delete(m));
            st.openModel(m);
            testCase.verifySameHandle(testCase.one(st, "pc-case-bar"), bar);
            b = testCase.one(st, "pc-case");
            testCase.verifyEqual(b.FontColor, [0.5 0.5 0.5]);
            b.Value = true;
            b.ValueChangedFcn(b, struct());
            testCase.verifyEqual(st.Plane.Params, 1);
            testCase.verifySubstring(st.Status, "which this model does not have");
        end

        function casesAreSavedWithTheSession(testCase)
            [st, p] = testCase.open(testCase.Two);
            plain = fullfile(testCase.Temp, "plain.pcsession.json");
            st.saveSession(plain);
            testCase.verifyFalse(contains(fileread(plain), """app"""));
            testCase.push(st, "pc-case-add");
            p.setParameter("a", -3);
            testCase.push(st, "pc-case-add");
            file = fullfile(testCase.Temp, "cases.pcsession.json");
            st.saveSession(file);
            app = phasecont.internal.sessionCodec.readApp(file);
            testCase.verifyNumElements(app.cases, 2);
            st2 = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st2));
            st2.openSession(file);
            testCase.verifyNumElements(findobj(st2.Figure, "Tag", "pc-case"), 2);
            names = @(s) sort(arrayfun(@(b) string(b.Text), findobj(s.Figure, "Tag", "pc-case")));
            testCase.verifyEqual(names(st2), names(st));
            % The other readers of the file do not mind the cases.
            s = phasecont.Session.load(file);
            testCase.verifyNotEmpty(s.Model);
            delete(s.Model);
        end

        % ---- point names ----

        function thePointsAreNamedOnThePlaneAndInBothTables(testCase)
            % Two equilibria: a saddle and a spiral or node.
            [st, p] = testCase.open("x'=y" + newline + "y'=x-x^2-y" + newline + ...
                "init x=0.5,y=0" + newline + "done" + newline);
            p.setWindow([-1 2 -1 1]);
            n = numel(p.AutoEquilibria);
            testCase.assertEqual(n, 2);
            names = "P" + (1:n);
            h = findobj(p.Axes, "Tag", "pc-point-name");
            testCase.verifyEqual(sort(string({h.String})), names);
            tbl = testCase.one(st, "pc-auto-table");
            testCase.verifyEqual(string(tbl.RowName).', names);
            testCase.verifyEqual(string(tbl.ColumnName).', ["x" "y" "Type"]);
            td = testCase.one(st, "pc-td-table");
            testCase.verifyEqual(string(td.Data(:, 1)).', names);
            % The same name belongs to the same point.
            for k = 1:n
                text = h(string({h.String}) == "P" + k);
                testCase.verifyEqual(text.UserData, p.AutoEquilibria(k).U.', AbsTol = 1e-12);
            end
            % The type labels keep their words.
            labels = string({findobj(p.Axes, "Tag", "pc-auto-label").String});
            testCase.verifyFalse(any(contains(labels, "P1") | contains(labels, "P2")));
            % The names are below the markers and labels, above the rest.
            p.setT(2);
            p.clickAt(0.5, 0.5);
            tags = arrayfun(@(c) string(c.Tag), p.Axes.Children);
            marks = find(tags == "pc-auto-equilibrium" | tags == "pc-auto-label");
            named = find(tags == "pc-point-name");
            testCase.verifyEqual(marks, (1:numel(marks)).');
            testCase.verifyEqual(named, numel(marks) + (1:n).');
            p.showEquilibria(false);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-point-name"));
            testCase.verifyEmpty(testCase.one(st, "pc-auto-table").RowName);
        end

        % ---- the color line ----

        function theColorLineStandsUnderTheStartRow(testCase)
            [st, p] = testCase.open(testCase.Damped);
            line = testCase.one(st, "pc-color-line");
            strip = testCase.one(st, "pc-plane-strip");
            testCase.verifySameHandle(line.Parent, strip.Parent);
            testCase.verifyEqual(line.Layout.Column, strip.Layout.Column);
            testCase.verifyGreaterThan(line.Layout.Row, strip.Layout.Row);
            text = @() string(testCase.one(st, "pc-color-line").Text);
            testCase.verifySubstring(text(), "click to start a run");
            testCase.verifySubstring(text(), "stable");
            testCase.verifySubstring(text(), "unstable");
            testCase.verifyFalse(contains(text(), "x' = 0"), "no nullclines are drawn");
            p.showNullclines(true);
            testCase.verifySubstring(text(), "x' = 0");
            testCase.verifySubstring(text(), "y' = 0");
            h = findobj(p.Axes, "Tag", "pc-nullcline");
            for k = 1:2
                name = string(h(k).UserData);
                % The text takes a shade of the line color that can be read.
                shade = ["#b8450d" "#0073bd"];
                if string(st.Figure.Theme.BaseColorStyle) == "dark"
                    shade = ["#f28040" "#4da6f2"];
                end
                hex = shade(1 + (name == "y"));
                testCase.verifySubstring(text(), "color=""" + hex + """", name);
                style = "-";
                if name == "y"
                    style = "--";
                end
                testCase.verifyEqual(string(h(k).LineStyle), style, name);
            end
            p.setAxes("y", "x");
            testCase.verifyLessThan(strfind(text(), "y' = 0"), strfind(text(), "x' = 0"));
            p.setClickMode("Equilibrium");
            testCase.verifySubstring(text(), "click to find an equilibrium");
            p.showEquilibria(false);
            p.setClickMode("Integrate");
            testCase.verifyFalse(contains(text(), "stable"));
            m = phasecont.Model.fromSource(testCase.Two);
            testCase.addTeardown(@() delete(m));
            st.openModel(m);
            testCase.one(st, "pc-color-line");
            delete(st.Plane);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-color-line"));
        end

        function theColorLineSaysWhatFitsTheView(testCase)
            text = @(st) string(testCase.one(st, "pc-color-line").Text);
            st = testCase.open(testCase.Henon);
            p = st.Plane;
            p.showNullclines(true);
            testCase.verifySubstring(text(st), "x(n+1) = x");
            testCase.verifySubstring(text(st), "y(n+1) = y");
            testCase.verifySubstring(text(st), "click to iterate");
            st = testCase.open(testCase.One);
            tabs = testCase.one(st, "pc-plane-tabs");
            testCase.verifySubstring(text(st), "against t");
            tabs.SelectedTab = tabs.Children(1);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(1), ...
                "OldValue", tabs.Children(3)));
            testCase.verifySubstring(text(st), "x' against x");
            testCase.verifySubstring(text(st), "click to start a run");
            st = testCase.open(testCase.Three);
            st.Plane.setZAxis("z");
            testCase.verifySubstring(text(st), "drag to rotate");
        end

        % ---- the sizes ----

        function theFoldedPlaneGetsTheRoom(testCase)
            st = testCase.open(testCase.Damped);
            testCase.resize(st, 1100, 700);
            testCase.verifyGreaterThanOrEqual(testCase.column(st), 550);
            ax = st.Plane.Axes;
            fixtures.waitForPlaced(ax);
            for k = 1:20
                drawnow;
                if ax.InnerPosition(4) > 293
                    break
                end
                pause(0.1);
            end
            testCase.verifyGreaterThan(ax.InnerPosition(4), 293);
            testCase.log(1, sprintf("plot box at 1100x700: %.0f x %.0f", ...
                ax.InnerPosition(3), ax.InnerPosition(4)));
        end

        function theTButtonsAreNeverCutOff(testCase)
            % Short names keep T beside Run; long names give it a row.
            for text = [testCase.LongNames testCase.Damped]
                st = testCase.open(text);
                testCase.resize(st, 1100, 700);
                testCase.column(st);
                % The right edge of a control: its x plus its width.
                edge = @(h) sum(getpixelposition(h, true) .* [1 0 1 0]);
                strip = testCase.one(st, "pc-plane-strip");
                last = testCase.one(st, "pc-t-start-double");
                fixtures.waitForPlaced(strip, last, ...
                    testCase.one(st, "pc-run-initial"), testCase.one(st, "pc-t-start"));
                testCase.verifyLessThanOrEqual(edge(last), edge(strip) + 1);
                run = getpixelposition(testCase.one(st, "pc-run-initial"), true);
                box = getpixelposition(testCase.one(st, "pc-t-start"), true);
                testCase.verifyEqual(abs(run(2) - box(2)) < 4, text == testCase.Damped);
            end
        end

        function theRowButtonsAreNeverCutOff(testCase)
            % A narrow plane shrinks the buttons; More stays in reach.
            st = testCase.open(testCase.Damped);
            tags = ["pc-btn-nullclines" "pc-btn-arrows" "pc-btn-backward" "pc-btn-fill" ...
                "pc-btn-clear" "pc-btn-reset" "pc-fit-window" "pc-more"];
            edge = @(h) sum(getpixelposition(h, true) .* [1 0 1 0]);
            for size = [1100 900 1100; 700 600 700]
                testCase.resize(st, size(1), size(2));
                for open = [false true]
                    st.setSettingsOpen(open);
                    drawnow;
                    testCase.column(st);
                    bar = testCase.one(st, "pc-buttons");
                    buttons = arrayfun(@(tag) testCase.one(st, tag), tags, "UniformOutput", false);
                    fixtures.waitForPlaced(bar, buttons{:});
                    for tag = tags
                        b = getpixelposition(testCase.one(st, tag), true);
                        testCase.verifyLessThanOrEqual(edge(testCase.one(st, tag)), ...
                            edge(bar) + 1, tag + " at " + size(1) + " wide, open " + open);
                        testCase.verifyGreaterThan(b(3), 20, tag);
                    end
                end
            end
        end

        % ---- small texts ----

        function aDelayModelWithOneVariableSaysSo(testCase)
            m = phasecont.Model.fromSource(testCase.Delayed);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openModel(m);
            testCase.verifySubstring(st.Status, "has no phase plane");
            testCase.verifyNotEmpty(st.Runner);
        end

        function theHintOfAMapNamesAMapEquation(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x(t+1) = r*x"; "y(t+1) = y"]);
            st.Editor.setInitial(["x = 1"; "y = 1"]);
            testCase.verifyFalse(st.Editor.check());
            testCase.verifySubstring(st.Editor.Diagnostics(1).Message, ...
                "write an equation r(t+1) = ...");
        end

        function theDiagramButtonSaysTheEquilibriaAreOutsideTheWindow(testCase)
            [st, p] = testCase.open("par a=4" + newline + "x'=a-x^2" + newline + ...
                "init x=0" + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            testCase.verifyEmpty(p.AutoEquilibria);
            testCase.push(st, "pc-slider-diagram-1");
            testCase.verifySubstring(p.Status, "2 equilibria");
        end

        function theSliceTableShowsNoNaN(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x' = -x"; "y' = -y"; "z' = -z"]);
            st.Editor.setInitial(["x = 1"; "y = 1"]);
            testCase.verifyTrue(st.Editor.check());
            tbl = findobj(st.Panels.Slice, "Type", "uitable");
            testCase.verifyTrue(iscell(tbl.Data.Value));
            testCase.verifyEmpty(tbl.Data.Value{1});
            testCase.verifyTrue(all(isnan(st.Plane.Slice(3))));
            % An edit of the empty cell takes a number.
            tbl.CellEditCallback(tbl, struct("Indices", [1 2], "NewData", 2));
            testCase.verifyEqual(st.Plane.Slice(3), 2);
            testCase.verifyEqual(tbl.Data.Value, 2);
        end

        % ---- delay models, missing values and stale lines ----

        function aDelayModelGreysTheArrowAndNullclineButtons(testCase)
            st = testCase.open("par a=0.5" + newline + "x'=y" + newline + ...
                "y'=-delay(x,1)-a*y" + newline + "init x=1,y=0" + newline + "done" + newline);
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-nullclines").Enable));
            testCase.verifyFalse(logical(testCase.one(st, "pc-btn-arrows").Enable));
            testCase.verifyFalse(logical(testCase.one(st, "pc-run-initial").Enable));
            testCase.verifyFalse(contains(testCase.one(st, "pc-color-line").Text, "= 0"));
            testCase.verifySubstring(string(testCase.one(st, "pc-td-note").Text), "delay model");
        end

        function theColorLineNamesAMissingLength(testCase)
            st = testCase.open("x(t+1)=1-1.4*x^2+y" + newline + "y(t+1)=0.3*x" + newline ...
                + "init x=0.1,y=0.1" + newline + "done" + newline);
            text = string(testCase.one(st, "pc-color-line").Text);
            testCase.verifySubstring(text, "give N, then click");
            st2 = testCase.open("x'=y" + newline + "y'=-x" + newline + "@ total=0" + newline ...
                + "init x=1,y=0" + newline + "done" + newline);
            text = string(testCase.one(st2, "pc-color-line").Text);
            testCase.verifySubstring(text, "give T, then click");
        end

        function theColorLineFollowsASliderOfAStartValue(testCase)
            % From the editor: a .ode source would set z to 0.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x' = -x"; "y' = -2*y"; "z' = -3*z"]);
            st.Editor.setInitial(["x = 1"; "y = 1"]);
            testCase.assertTrue(st.Editor.check(), st.Status);
            line = testCase.one(st, "pc-color-line");
            testCase.assertSubstring(string(line.Text), "a click needs a value for z");
            list = testCase.one(st, "pc-slider-target-1");
            list.Value = 's:z';
            list.ValueChangedFcn(list, struct());
            s = testCase.one(st, "pc-slider-1");
            s.Value = 0.5;
            s.ValueChangedFcn(s, struct("Value", 0.5));
            testCase.verifyFalse(contains(line.Text, "needs a value"), line.Text);
        end

        function theColorLineFollowsAFoundPointAndClear(testCase)
            [st, p] = testCase.open(testCase.Two);
            p.showEquilibria(false);
            line = testCase.one(st, "pc-color-line");
            testCase.assertFalse(contains(line.Text, "stable"), line.Text);
            p.findEquilibrium(0.1, 0.1);
            testCase.verifySubstring(string(line.Text), "stable");
            testCase.push(st, "pc-btn-clear");
            testCase.verifyFalse(contains(line.Text, "stable"), line.Text);
        end

        function aTabClickAfterTheDeleteOfThePlaneDoesNothing(testCase)
            [st, p] = testCase.open(testCase.Two);
            tabs = testCase.one(st, "pc-plane-tabs");
            delete(p);
            testCase.verifyEmpty(tabs.SelectionChangedFcn);
        end

        function aCaseNamesTheParameterItCannotStore(testCase)
            st = testCase.open("par for=2,b=1" + newline + "x'=for-x*b" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            testCase.push(st, "pc-case-add");
            testCase.verifySubstring(st.Status, "not stored: for.");
        end

        function theNameAtALowerCornerIsClearOfTheType(testCase)
            [st, p] = testCase.open("x'=x*(1-y)" + newline + "y'=y*(x-1)" + newline ...
                + "init x=2,y=1" + newline + "done" + newline);
            testCase.resize(st, 1100, 700);
            fixtures.waitForPlaced(p.Axes);
            p.setWindow([0 4 0 4]);
            drawnow;
            names = findobj(p.Axes, "Tag", "pc-point-name");
            at = arrayfun(@(h) isequal(h.UserData, [0 0]), names);
            testCase.assertEqual(nnz(at), 1);
            name = extentOf(names(at));
            labels = findobj(p.Axes, "Tag", "pc-auto-label");
            at = arrayfun(@(h) isequal(h.UserData, [0 0]), labels);
            type = extentOf(labels(at));
            % The type label starts with two spaces, about 1 % of this axes.
            start = type(1) + 0.01 * diff(p.Axes.XLim);
            apart = name(1) + name(3) <= start || name(2) >= type(2) + type(4) ...
                || name(2) + name(4) <= type(2);
            testCase.verifyTrue(apart, sprintf("name %s, type %s", mat2str(name, 3), mat2str(type, 3)));
        end

        function aNameAtTheBottomOfThe3DViewIsDrawn(testCase)
            [~, p] = testCase.open("x'=10*(y-x)" + newline + "y'=x*(28-z)-y" + newline ...
                + "z'=x*y-2.667*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            p.setZAxis("z");
            p.setZWindow([0 50]);
            names = findobj(p.Axes, "Tag", "pc-point-name");
            testCase.assertNotEmpty(names);
            for h = names(:).'
                testCase.verifyGreaterThanOrEqual(h.Position(3), p.Axes.ZLim(1), string(h.String));
            end
        end

        % ---- the slider range ----

        function aParameterRangeRunsFromZeroToTwiceItsValue(testCase)
            st = testCase.open("par a=0.04,b=-3,c=0" + newline + "x'=a*x" + newline + ...
                "y'=b*y+c" + newline + "init x=1,y=1" + newline + "done" + newline);
            limits = @() testCase.one(st, "pc-slider-1").Limits;
            testCase.verifyEqual(limits(), [0 0.08], "AbsTol", 1e-15);
            list = testCase.one(st, "pc-slider-target-1");
            list.Value = 'p:b';
            list.ValueChangedFcn(list, struct());
            testCase.verifyEqual(limits(), [-6 3]);
            list = testCase.one(st, "pc-slider-target-1");
            list.Value = 'p:c';
            list.ValueChangedFcn(list, struct());
            testCase.verifyEqual(limits(), [-1 1]);
            list = testCase.one(st, "pc-slider-target-1");
            list.Value = 's:x';
            list.ValueChangedFcn(list, struct());
            testCase.verifyEqual(limits(), [0 2]);
        end
    end
end

function e = extentOf(h)
% The extent of a text. A hidden uiaxes measures its texts late and gives
% [0 0 1 1] until then.
start = tic;
e = h.Extent;
while isequal(e, [0 0 1 1]) && toc(start) < 30
    pause(0.1);
    drawnow;
    e = h.Extent;
end
end

function tf = isDescendant(obj, ancestor)
tf = false;
while ~isempty(obj) && isa(obj, "handle") && isprop(obj, "Parent")
    if obj == ancestor
        tf = true;
        return
    end
    obj = obj.Parent;
end
end

function bump(counter)
% Count the calls; a containers.Map is a handle.
counter('n') = counter('n') + 1;
end
