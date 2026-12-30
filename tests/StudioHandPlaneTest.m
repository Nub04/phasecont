classdef StudioHandPlaneTest < matlab.unittest.TestCase
    % Faults that testers found by hand in the phase plane, the Time tab and
    % the sliders (release 1.1.1). The windows are hidden.

    properties (Constant)
        OneRun = "par mu=1" + newline + "x'=y" + newline + "y'=mu*(1-x^2)*y-x" + newline ...
            + "init x=0.5,y=0" + newline + "done" + newline
        Fold = "par a=1" + newline + "x'=a-x^2" + newline + "y'=-y" + newline ...
            + "init x=1, y=1" + newline + "done" + newline
        Logistic = "par r=2.5" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.2" ...
            + newline + "done" + newline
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
        end
    end

    methods (TestMethodSetup)
        function temporaryFolder(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, p] = open(testCase, text)
            % A model as the window opens it: with its opening picture.
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(m, true);
            p = st.Plane;
        end

        function [st, p] = typed(testCase, equations, parameters)
            % A model typed in the window with no initial value.
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(equations);
            st.Editor.setParameters(parameters);
            testCase.assertTrue(st.Editor.check(), st.Status);
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            testCase.assertTrue(logical(b.Enable), tag + ": " + string(b.Tooltip));
            b.ButtonPushedFcn(b, struct());
        end

        function choose(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            f.ValueChangedFcn(f, struct());
        end

        function runs = trajectories(~, p)
            runs = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function showTime(~, st)
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function variable(testCase, name)
            testCase.addTeardown(@() evalin("base", "clear " + name));
        end

        function words = timeWords(testCase, st)
            % The words at the equilibrium lines of the Time tab.
            ax = testCase.one(st, "pc-time-axes");
            words = strings(1, 0);
            for h = findobj(ax, "Tag", "pc-time-equilibrium").'
                words(end+1) = string(h.Label); %#ok<AGROW>
            end
            for h = findobj(ax, "Tag", "pc-time-equilibrium-word").'
                words(end+1) = string(h.String); %#ok<AGROW>
            end
            words = words(words ~= "");
        end

        function settle(testCase, st)
            t = tic;
            while st.Busy && toc(t) < 90
                pause(0.1);
            end
            testCase.assertFalse(logical(st.Busy), "the run did not end");
        end

        function [b, j] = hopfOf(testCase, r)
            % The first Hopf point of the branches of the run panel.
            for b = 1:numel(r.Branches)
                j = find(string({r.Branches{b}.Specials.Label}) == "H", 1);
                if ~isempty(j)
                    return
                end
            end
            testCase.assertFail("the diagram found no H point");
        end
    end

    methods (Test)
        % ---- Export numbers with one part ----

        function exportOfOneRunAndOfOneBranch(testCase)
            [st, p] = testCase.open(testCase.OneRun);
            runs = testCase.trajectories(p);
            testCase.assertNumElements(runs, 1);
            testCase.assertGreaterThan(numel(runs{1}.T), 1);
            testCase.variable("pcOneRun");
            testCase.variable("pcOneBranch");
            p.exportRunNumbers("workspace", "pcOneRun");
            testCase.assertEqual(evalin("base", "exist('pcOneRun', 'var')"), 1, st.Status);
            t = evalin("base", "pcOneRun");
            testCase.verifyEqual(height(t), numel(runs{1}.T));
            testCase.verifyEqual(t.run, ones(numel(runs{1}.T), 1));

            [st, p] = testCase.open(testCase.Fold);
            p.selectPoint(1);
            r = st.Runner;
            r.setFree("a");
            r.setBounds([0.5 2]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNumElements(r.Branches, 1);
            n = numel(r.Branches{1}.Alpha);
            testCase.assertGreaterThan(n, 1);
            r.exportNumbers("workspace", "pcOneBranch");
            t = evalin("base", "pcOneBranch");
            testCase.verifyEqual(height(t), n);
            testCase.verifyEqual(t.branch, ones(n, 1));
        end

        % ---- the Time tab names a point that is not hyperbolic ----

        function timeTabDoesNotCallAZeroEigenvalueUnstable(testCase)
            st = testCase.open("x'=-x^3" + newline + "init x=0.5" + newline + "done" + newline);
            testCase.showTime(st);
            h = findobj(st.Figure, "Tag", "pc-time-equilibrium");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(string(h.LineStyle), "--");
            words = testCase.timeWords(st);
            testCase.verifyFalse(any(words == "unstable"), strjoin(words, ", "));
            testCase.verifyEqual(words, "zero eigenvalue");
        end

        % ---- a pick stays when another point leaves ----

        function pickAndManifoldsStayWhenAnotherPointLeaves(testCase)
            [st, p] = testCase.open("par b=1" + newline + "x'=x*(b-x)" + newline ...
                + "y'=-y" + newline + "init x=0.5,y=1" + newline ...
                + "@ xlo=-1,xhi=2,ylo=-1,yhi=1" + newline + "done" + newline);
            p.setWindow([-1 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 2);
            u = [p.AutoEquilibria.U];
            p.selectPoint(find(abs(u(1, :)) < 1e-6, 1));
            tbl = testCase.one(st, "pc-auto-table");
            name = string(tbl.RowName{p.SelectedIndex});
            testCase.push(st, "pc-btn-manifolds");
            testCase.assertNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
            p.editParameter("b", 4);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            testCase.verifyEqual(p.SelectedIndex, 1, p.Status);
            testCase.verifyEqual(string(tbl.RowName{1}), name);
            testCase.verifySubstring(p.Status, name + " stays picked.");
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
            testCase.verifyFalse(contains(p.Status, "removed"), p.Status);
            % Back again: the list grows, and both stay.
            p.editParameter("b", 1);
            testCase.assertNumElements(p.AutoEquilibria, 2);
            testCase.verifyGreaterThan(p.SelectedIndex, 0, p.Status);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), 4);
        end

        function aPickOfAPointThatVanishesGoesToNoNeighbor(testCase)
            [~, p] = testCase.open("par a=1" + newline + "x'=a*x-x^3" + newline + "y'=-y" ...
                + newline + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 3);
            u = [p.AutoEquilibria.U];
            p.selectPoint(find(u(1, :) > 0.5, 1));
            p.editParameter("a", -1);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            testCase.verifyEqual(p.SelectedIndex, 0, p.Status);
            testCase.verifySubstring(p.Status, "is no longer picked.");
        end

        % ---- Diagram on a map with one variable ----

        function diagramFollowsAOneVariableMapInTheWindow(testCase)
            [st, p] = testCase.open(testCase.Logistic);
            testCase.verifyTrue(p.EquilibriaOn);
            testCase.assertNumElements(p.AutoEquilibria, 2, st.Status);
            testCase.verifySubstring(st.Status, "Points lists the fixed points inside the window.");
            tbl = testCase.one(st, "pc-auto-table");
            testCase.verifyTrue(logical(tbl.Visible));
            testCase.verifySize(tbl.Data, [2 2]);
            box = testCase.one(st, "pc-auto-box");
            testCase.verifyEqual(string(box.Enable), "on");
            testCase.verifyEqual(string(box.Text), "Find fixed points");
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-auto-equilibrium"), 2);
            testCase.push(st, "pc-slider-diagram-1");
            testCase.settle(st);
            found = zeros(1, 0);
            for k = 1:numel(st.Runner.Branches)
                br = st.Runner.Branches{k};
                for s = br.Specials(:).'
                    if s.Label == "PD"
                        found(end+1) = s.P(1); %#ok<AGROW>
                    end
                end
            end
            testCase.assertNotEmpty(found, st.Status);
            testCase.verifyEqual(found(1), 3, AbsTol = 1e-6);
            % A session of this window holds no new key.
            f = fullfile(testCase.Temp, "cobweb.pcsession.json");
            st.saveSession(f);
            s = jsondecode(fileread(f));
            testCase.verifyFalse(isfield(s, "app") && isfield(s.app, "equilibria"));
            % The list is there again when the window opens the session.
            testCase.assertTrue(st.openAsked(f), st.Status);
            testCase.verifyNumElements(st.Plane.AutoEquilibria, 2);
        end

        function aPlaneOfAScriptKeepsNoListOnACobweb(testCase)
            m = phasecont.Model.fromSource(testCase.Logistic);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.verifyFalse(app.EquilibriaOn);
            testCase.verifyEmpty(app.AutoEquilibria);
        end

        function aHeldSliderOnACobwebSearchesWhenLetGo(testCase)
            [~, p] = testCase.open(testCase.Logistic);
            p.selectPoint(2);
            searches = p.SearchCount;
            p.dragParameter("r", 2.7, false);
            testCase.verifyEqual(p.SearchCount, searches);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-auto-equilibrium"));
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-selected-point"));
            p.dragParameter("r", 2.7, true);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-auto-equilibrium"), 2);
            testCase.assertEqual(p.SelectedIndex, 2);
            testCase.verifyEqual(p.SelectedPoint.U, 1 - 1 / 2.7, AbsTol = 1e-9);
        end

        % ---- the pitchfork example ----

        function thePitchforkExampleShowsBothSides(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openExample(2);
            testCase.assertEqual(st.Model.ParameterValues, -1);
            testCase.verifyEqual(testCase.one(st, "pc-slider-from-1").Value, -2);
            testCase.verifyEqual(testCase.one(st, "pc-slider-to-1").Value, 1);
            testCase.push(st, "pc-slider-diagram-1");
            testCase.settle(st);
            alpha = cellfun(@(b) reshape(b.Alpha(:, 1), [], 1), st.Runner.Branches, UniformOutput = false);
            alpha = vertcat(alpha{:});
            testCase.verifyLessThan(min(alpha), -1.5, st.Status);
            testCase.verifyGreaterThan(max(alpha), 0.9, st.Status);
        end

        % ---- the range boxes under More ----

        function theAngleFromZeroShowsNoMinusZero(testCase)
            [st, p] = testCase.open("x'=y" + newline + "y'=-sin(x)-0.1*y" + newline ...
                + "init x=0,y=2.5" + newline + "done" + newline);
            testCase.choose(st, "pc-wrap-x", 1);
            testCase.assertEqual(p.Window(1), 0);
            testCase.verifyEqual(1 / p.Window(1), Inf);
        end

        function theRangeBoxesLeaveRoomForTheirNumbers(testCase)
            [st, p] = testCase.open(testCase.OneRun);
            fixtures.resizeStudio(st, 1100, 700);
            more = testCase.one(st, "pc-more");
            more.Value = true;
            more.ValueChangedFcn(more, struct());
            p.setWindow([-0.047423 2 -2 2]);
            drawnow;
            % The field in the row of a label "x from" that holds the value.
            field = gobjects(0, 1);
            for label = reshape(findobj(st.Figure, "Type", "uilabel", "Text", "x from"), 1, [])
                field = [field; findobj(label.Parent, "Type", "uinumericeditfield", "Value", -0.047423, "Tag", "")]; %#ok<AGROW>
            end
            testCase.assertNumElements(field, 1);
            % A hidden window lays out in steps, some seconds after the
            % call. A row reports 100 pixels, its width when it was made,
            % until the first one. Wait until it has then stood still for
            % 2 s.
            t = tic;
            last = [];
            same = 0;
            while same < 8 && toc(t) < 90
                pause(0.25);
                drawnow;
                row = getpixelposition(field.Parent, true);
                same = (same + 1) * (row(3) ~= 100 && isequal(row, last));
                last = row;
            end
            testCase.assertEqual(same, 8, "the window did not lay out");
            place = getpixelposition(field, true);
            % -0.04742 was cut in a box of 52.5 pixels.
            testCase.verifyGreaterThanOrEqual(place(3), 57);
        end

        % ---- a value that is zero within rounding ----

        function aRoundingZeroDoesNotWidenASlider(testCase)
            [st, p] = testCase.open(testCase.OneRun);
            p.moveTo("mu", -4.6e-15, [0; 0]);
            testCase.verifyEqual(p.Params, -4.6e-15);
            testCase.verifyEqual(testCase.one(st, "pc-slider-from-1").Value, 0);
            testCase.verifyEqual(testCase.one(st, "pc-slider-value-1").Value, 0);
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Limits, [0 2]);
            % A value outside the range by more than that widens it.
            p.moveTo("mu", -1e-6, [0; 0]);
            testCase.verifyEqual(testCase.one(st, "pc-slider-from-1").Value, -1e-6);
            testCase.verifyEqual(testCase.one(st, "pc-slider-value-1").Value, -1e-6);
        end

        function diagramRunsFromAValueThatIsPastAnEndByRounding(testCase)
            % The slider leaves its range for such a value, and Diagram
            % still starts there.
            [st, p] = testCase.open(testCase.OneRun);
            p.moveTo("mu", -4.6e-15, [0; 0]);
            testCase.assertEqual(testCase.one(st, "pc-slider-from-1").Value, 0);
            testCase.push(st, "pc-slider-diagram-1");
            testCase.settle(st);
            testCase.verifyFalse(contains(st.Status, "outside the range"), st.Status);
            testCase.verifyNotEmpty(st.Runner.Branches, st.Status);
        end

        % ---- the status names a point by its name ----

        function theStatusNamesThePointByItsName(testCase)
            [st, p] = testCase.open("par r=-1" + newline + "x'=r*x-x^3" + newline + "y'=-y" ...
                + newline + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            p.editParameter("r", 1);
            tbl = testCase.one(st, "pc-auto-table");
            names = string(tbl.RowName).';
            testCase.assertNumElements(names, 3);
            k = find(names ~= "P" + (1:3), 1);
            testCase.assertNotEmpty(k, strjoin(names, " "));
            p.selectPoint(k);
            testCase.verifySubstring(p.Status, "Point " + names(k) + ": ");
            testCase.verifyFalse(contains(p.Status, "of 3"), p.Status);
        end

        % ---- the hint and the words of the Time tab ----

        function theHintOfTheTimeTabIsClearOfTheEquilibria(testCase)
            st = testCase.typed("x' = r*x - x^3", "r = -1");
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
            hint = testCase.one(st, "pc-time-empty");
            fixtures.waitForPlaced(ax);
            drawnow;
            hint.Units = "normalized";
            e = hint.Extent;
            lines = findobj(ax, "Tag", "pc-time-equilibrium");
            testCase.assertNotEmpty(lines);
            for h = lines.'
                at = (h.Value - ax.YLim(1)) / diff(ax.YLim);
                testCase.verifyFalse(at >= e(2) && at <= e(2) + e(4), ...
                    "the hint lies on the line x = " + h.Value);
            end
            testCase.verifyGreaterThan(e(2), 0.75);
            testCase.verifyEqual(hint.BackgroundColor, ax.Color);
        end

        function theWordsAtTheLinesHaveABackgroundInBothThemes(testCase)
            st = testCase.open("par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" ...
                + newline + "done" + newline);
            testCase.showTime(st);
            for name = ["light" "dark" "light"]
                st.setTheme(name);
                drawnow;
                ax = testCase.one(st, "pc-time-axes");
                words = findobj(ax, "Tag", "pc-time-equilibrium-word");
                testCase.assertNumElements(words, 3, name);
                for w = words.'
                    testCase.verifyEqual(w.BackgroundColor, ax.Color, name);
                    testCase.verifyEqual(w.Color, ax.XColor, name);
                end
                testCase.verifyEqual(sort(testCase.timeWords(st)), ["stable" "stable" "unstable"]);
                testCase.verifyNumElements(findobj(ax, "Tag", "pc-time-equilibrium"), 3);
            end
        end

        function theWordsAtTheLinesCoverNoRun(testCase)
            % On a map there is no slope field under the words.
            st = testCase.open(testCase.Logistic);
            testCase.showTime(st);
            ax = testCase.one(st, "pc-time-axes");
            tags = arrayfun(@(h) string(h.Tag), ax.Children);
            words = find(tags == "pc-time-equilibrium-word");
            runs = find(tags == "pc-time-series");
            testCase.assertNotEmpty(words);
            testCase.assertNotEmpty(runs);
            % The first child is drawn on top.
            testCase.verifyGreaterThan(min(words), max(runs));
        end

        % ---- labels of two types that would overlap ----

        function typeLabelsOfTwoTypesDoNotOverlap(testCase)
            [~, p] = testCase.open("x'=x^2-0.01" + newline + "y'=-y" + newline ...
                + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.assertNumElements(p.AutoEquilibria, 2);
            fixtures.waitForPlaced(p.Axes);
            % A hidden uiaxes measures its texts late and gives [0 0 1 1]
            % until then.
            clock = tic;
            while toc(clock) < 30
                pause(0.1);
                drawnow;
                texts = [findobj(p.Axes, "Tag", "pc-auto-label"); ...
                    findobj(p.Axes, "Tag", "pc-point-name")];
                if ~any(arrayfun(@(t) isequal(t.Extent, [0 0 1 1]), texts))
                    break
                end
            end
            labels = findobj(p.Axes, "Tag", "pc-auto-label");
            testCase.assertNumElements(labels, 2);
            testCase.verifyTrue(all([labels.Visible] == "on"));
            pix = p.Axes.InnerPosition(3);
            blank = 13 / pix * diff(p.Axes.XLim);
            a = labels(1).Extent;
            b = labels(2).Extent;
            a = [a(1) + blank, a(1) + a(3), a(2), a(2) + a(4)];
            b = [b(1) + blank, b(1) + b(3), b(2), b(2) + b(4)];
            testCase.verifyFalse(a(1) < b(2) && a(2) > b(1) && a(3) < b(4) && a(4) > b(3), ...
                "the two type labels overlap");
            % Each word stands on the side of its own point: no word of one
            % lies over or under the marker of the other.
            for label = labels.'
                e = label.Extent;
                other = -label.UserData(1);
                testCase.verifyFalse(other > e(1) + blank && other < e(1) + e(3), ...
                    strtrim(string(label.String)) + " lies over the other point");
                word = [e(1) + blank, e(1) + e(3)];
                testCase.verifyGreaterThan(sign(label.UserData(1)) * (mean(word) - label.UserData(1)), 0);
            end
            for name = reshape(findobj(p.Axes, "Tag", "pc-point-name"), 1, [])
                n = name.Extent;
                n = [n(1), n(1) + n(3), n(2), n(2) + n(4)];
                for box = [a; b].'
                    testCase.verifyFalse(n(1) < box(2) && n(2) > box(1) && n(3) < box(4) ...
                        && n(4) > box(3), "the name " + name.String + " lies on a type label");
                end
            end
        end

        % ---- a run that is drawn is not brought back ----

        function aRunThatIsDrawnIsNotBroughtBack(testCase)
            [st, p] = testCase.open(testCase.OneRun);
            testCase.assertNumElements(testCase.trajectories(p), 1);
            % Clear, then Reset draws the opening run again.
            p.clear();
            testCase.push(st, "pc-btn-reset");
            testCase.assertNumElements(testCase.trajectories(p), 1);
            p.restoreRemovedRuns();
            testCase.verifyNumElements(testCase.trajectories(p), 1, p.Status);
            testCase.verifySubstring(p.Status, "Nothing is brought back");
            % A run of another start comes back beside the one that is drawn.
            p.addTrajectory(1, 1);
            p.clear();
            p.addTrajectory(0.5, 0);
            p.restoreRemovedRuns();
            testCase.verifyNumElements(testCase.trajectories(p), 2, p.Status);
        end

        % ---- what the status says of one variable ----

        function theStatusOfOneVariableNamesTheSlopeField(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x" + newline + "init x=0.5" ...
                + newline + "done" + newline);
            testCase.verifyFalse(contains(st.Status, "no direction field"), st.Status);
            testCase.verifySubstring(st.Status, "The Time tab draws the slope field");
        end

        % ---- another model after a cycle branch ----

        function anotherModelOpensAfterACycleBranch(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Confirm = @(~, ~) true;
            % FitzHugh-Nagumo, then a cycle branch from its Hopf point.
            st.openExample(8);
            testCase.push(st, "pc-slider-diagram-1");
            r = st.Runner;
            testCase.assertTrue(r.waitRun(300), "the diagram did not stop");
            [b, j] = testCase.hopfOf(r);
            r.pickSpecial(b, j);
            r.setSteps(20);
            r.start();
            testCase.assertTrue(r.waitRun(300), "the cycle branch did not stop");
            testCase.settle(st);
            st.openExample(4);
            testCase.settle(st);
            testCase.verifyFalse(contains(st.Status, "ItemsData"), st.Status);
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-run-initial"));
            testCase.verifyEqual(string(st.Model.Variables(:)), ["theta"; "omega"]);
        end

        % ---- every route to another model ----

        function everyRouteOpensAfterACycleBranch(testCase)
            testCase.everyRouteOpensAfter(@cycleBranchState);
        end

        function everyRouteOpensAfterACurveOnTheParameterPlane(testCase)
            testCase.everyRouteOpensAfter(@parameterPlaneState);
        end

        function aPanelThatCannotBeBuiltLeavesThePlane(testCase)
            for name = ["Run" "Ensemble" "Fit"]
                st = phasecont.app.Studio(Visible = "off");
                testCase.addTeardown(@() delete(st));
                % The tab that this panel is built into is gone.
                delete(st.Panels.(name));
                st.openExample(4);
                testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-run-initial"), name);
                testCase.verifySubstring(st.Status, "The " + name + " panel could not be built");
                st.Confirm = @(~, ~) true;
                st.openExample(1);
                testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-run-initial"), name);
                testCase.verifyEqual(string(st.Model.Variables(:)), ["x"; "y"], name);
                testCase.verifySubstring(st.Status, "The " + name + " panel could not be built");
            end
        end

        function theDiagramButtonSaysThatThereIsNoRunPanel(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            delete(st.Panels.Run);
            st.openExample(1);
            b = testCase.one(st, "pc-slider-diagram-1");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "Run panel");
        end

        % ---- keys and the control that has the keyboard ----

        function aButtonThatWasClickedGivesTheKeyboardBack(testCase)
            st = testCase.open(testCase.OneRun);
            pressed = ["pc-btn-arrows" "pc-btn-clear" "pc-run-initial" "pc-btn-backward" ...
                "pc-btn-fill" "pc-more" "pc-editor-check"];
            for tag = pressed
                testCase.verifyTrue(phasecont.app.Studio.pressedByEnter(testCase.one(st, tag)), tag);
            end
            for tag = ["pc-theme" "pc-editor-par" "pc-t-start" "pc-auto-table"]
                testCase.verifyFalse(phasecont.app.Studio.pressedByEnter(testCase.one(st, tag)), tag);
            end
            testCase.verifyFalse(phasecont.app.Studio.pressedByEnter([]));
        end

        function onlyABoxWithTypedTextIsLeftForAKey(testCase)
            st = testCase.open(testCase.OneRun);
            for tag = ["pc-editor-par" "pc-t-start" "pc-slider-value-1" "pc-editor-params" "pc-auto-table"]
                testCase.verifyTrue(phasecont.app.Studio.holdsTypedText(testCase.one(st, tag)), tag);
            end
            for tag = ["pc-btn-arrows" "pc-btn-clear" "pc-theme" "pc-slider-target-1" "pc-slider-1"]
                testCase.verifyFalse(phasecont.app.Studio.holdsTypedText(testCase.one(st, tag)), tag);
            end
            testCase.verifyFalse(phasecont.app.Studio.holdsTypedText([]));
        end

        % ---- the XPPAUT page ----

        function theXppautPageNamesThePanelsOfAWideWindow(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            page = string(fileread(fullfile(root, "docs", "xppaut.md")));
            page = regexprep(page, "\s+", " ");
            testCase.verifySubstring(page, "In a wide window there is no such tab: the " ...
                + "**Diagram**, **Run** and **Ensemble** panels stand beside the plane.");
        end

        % ---- the slider row of a model that gets a parameter ----

        function theSliderRowTakesTheFirstParameter(testCase)
            st = testCase.typed("x' = -x", "");
            st.Editor.setInitial("x = 1");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Value), "s:x");
            st.Editor.setEquations("x' = -a*x");
            st.Editor.setParameters("a = 2");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Value), "p:a");
            testCase.verifyTrue(logical(testCase.one(st, "pc-slider-diagram-1").Enable));
        end

        function aSliderRowThatTheUserChoseStays(testCase)
            st = testCase.typed("x' = y" + newline + "y' = -x", "");
            st.Editor.setInitial("x = 1" + newline + "y = 0");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.choose(st, "pc-slider-target-1", 's:y');
            st.Editor.setEquations("x' = y" + newline + "y' = -a*x");
            st.Editor.setParameters("a = 2");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Value), "s:y");
        end
        % ---- a file that holds no model ----

        function anEmptyModelFileIsNamed(testCase)
            st = testCase.open(testCase.OneRun);
            for name = ["empty.ode" "blank.xml"]
                file = fullfile(testCase.Temp, name);
                text = "";
                if name == "blank.xml"
                    text = "  " + newline + sprintf("\t") + newline;
                end
                writelines(text, file);
                testCase.verifyFalse(st.openAsked(file));
                testCase.verifyEqual(st.Status, name + " is empty.");
                % The button of the editor lists the same, and says what to do.
                testCase.verifyFalse(st.Editor.openAsked(file));
                testCase.verifyEqual(st.Editor.Status, ...
                    "Open another file, or type a model here and press Check.");
            end
            % A file with no byte at all.
            file = fullfile(testCase.Temp, "nothing.ode");
            fclose(fopen(file, "w"));
            testCase.verifyFalse(st.openAsked(file));
            testCase.verifyEqual(st.Status, "nothing.ode is empty.");
        end

        function anEmptyFileReplacesTheProblemsOfTheLast(testCase)
            st = testCase.open(testCase.OneRun);
            broken = fullfile(testCase.Temp, "broken.ode");
            writelines(["u'=-u+"; "done"], broken);
            st.openAsked(broken);
            list = findobj(st.Panels.Model, "Type", "uilistbox");
            testCase.assertNotEmpty(list.Items);
            empty = fullfile(testCase.Temp, "empty.ode");
            fclose(fopen(empty, "w"));
            testCase.verifyFalse(st.openAsked(empty));
            testCase.verifyEqual(string(list.Items), "empty.ode is empty.");
        end

        function aFileThatCannotBeReadIsNamed(testCase)
            st = testCase.open(testCase.OneRun);
            file = fullfile(testCase.Temp, "bad.xml");
            writelines("<sbml><model", file);
            testCase.verifyFalse(st.openAsked(file));
            testCase.verifySubstring(st.Editor.Status, "bad.xml could not be read: ");
        end

        function theStatusLineNamesTheFileThatFailedLast(testCase)
            st = testCase.open(testCase.OneRun);
            empty = fullfile(testCase.Temp, "empty.ode");
            fclose(fopen(empty, "w"));
            bad = fullfile(testCase.Temp, "bad.xml");
            writelines("<sbml><model", bad);
            testCase.verifyFalse(st.openAsked(empty));
            testCase.verifyFalse(st.openAsked(bad));
            testCase.verifySubstring(st.Status, "bad.xml could not be read: ");
        end

        % ---- the bars of the LaTeX tab ----

        function theLatexTabKeepsItsButtonsInANarrowWindow(testCase)
            st = testCase.open(testCase.OneRun);
            st.show("LaTeX");
            wide = max(1400, st.Figure.Position(3));
            for theme = ["dark" "light"]
                st.setTheme(theme);
                for size_ = [540 700; 700 800; 1100 700; wide 850; 540 700].'
                    st.Figure.Position(3:4) = size_.';
                    st.applyLayout();
                    testCase.settleLatexBars(st, sprintf("%s %d x %d", theme, size_));
                    testCase.checkLatexBars(st, sprintf("%s %d x %d", theme, size_));
                end
            end
        end

    end

    methods
        function everyRouteOpensAfter(testCase, prepare)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Confirm = @(~, ~) true;
            % The other models share no variable name with the one that
            % runs, which is what made the old list keys stick.
            session = fullfile(testCase.Temp, "pendulum.json");
            st.openExample(4);
            st.saveSession(session);
            recent = fullfile(testCase.Temp, "other.ode");
            writelines(["par c=1" "p'=q" "q'=-c*p" "init p=1,q=0" "done"], recent);
            routes = ["example" "recent file" "session" "check" "script"];
            for route = routes
                prepare(testCase, st);
                switch route
                    case "example"
                        st.openExample(4);
                    case "recent file"
                        st.openPicked(recent);
                    case "session"
                        st.openSession(session);
                    case "check"
                        st.Editor.setEquations("p' = q" + newline + "q' = -p");
                        st.Editor.setParameters("");
                        st.Editor.setInitial("p = 1" + newline + "q = 0");
                        testCase.verifyTrue(st.Editor.check(), route + ": " + st.Editor.Status);
                    case "script"
                        m = phasecont.Model.fromSource(string(fileread(recent)));
                        testCase.addTeardown(@() delete(m));
                        st.openModel(m);
                end
                testCase.settle(st);
                testCase.verifyFalse(contains(st.Status, "ItemsData"), route + ": " + st.Status);
                testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-run-initial"), route);
                testCase.verifyNotEmpty(st.Runner, route);
                testCase.verifyTrue(logical(testCase.one(st, "pc-diagram-var").Enable), route);
                testCase.checkLists(st, route);
            end
        end

        function cycleBranchState(testCase, st)
            st.openEdited(testCase.modelOf(["par mu=-1" "x'=mu*x-y-x*(x^2+y^2)" ...
                "y'=x+mu*y-y*(x^2+y^2)" "init x=0,y=0" "done"]), true);
            r = st.Runner;
            r.setState([0; 0]);
            r.setFree("mu");
            r.setBounds([-1 1]);
            r.start();
            testCase.assertTrue(r.waitRun(300), "the equilibrium branch did not stop");
            [b, j] = testCase.hopfOf(r);
            r.pickSpecial(b, j);
            r.setType("LC");
            r.setSteps(10);
            r.start();
            testCase.assertTrue(r.waitRun(300), "the cycle branch did not stop");
            testCase.settle(st);
            testCase.assertTrue(any(string(testCase.one(st, "pc-diagram-var").ItemsData) == "period"));
        end

        function parameterPlaneState(testCase, st)
            st.openEdited(testCase.modelOf(["par a=-1,b=1" "x'=a+b*x-x^3" "y'=-y" ...
                "init x=-1.3,y=0" "done"]), true);
            r = st.Runner;
            r.setState([-1.3; 0]);
            r.setFree("a");
            r.setBounds([-2 2]);
            r.start();
            testCase.assertTrue(r.waitRun(300), "the equilibrium branch did not stop");
            sp = r.Branches{1}.Specials;
            r.pickSpecial(1, find(string({sp.Label}) == "LP", 1));
            r.setType("LP");
            r.setFree2("b");
            r.setSteps(20);
            r.start();
            testCase.assertTrue(r.waitRun(300), "the fold curve did not stop");
            testCase.settle(st);
            testCase.assertEqual(string(testCase.one(st, "pc-diagram-view").Value), "a|b");
        end

        function m = modelOf(testCase, lines)
            m = phasecont.Model.fromSource(strjoin(lines, newline) + newline);
            testCase.addTeardown(@() delete(m));
        end

        function checkLists(testCase, st, route)
            % Every list of the window shows one of its own items.
            lists = [findall(st.Figure, "Type", "uidropdown"); findall(st.Figure, "Type", "uilistbox")];
            testCase.assertNotEmpty(lists);
            for h = lists.'
                if isempty(h.ItemsData)
                    have = h.Items;
                else
                    have = h.ItemsData;
                    testCase.verifyEqual(numel(h.ItemsData), numel(h.Items), ...
                        route + ": " + h.Tag);
                end
                value = h.Value;
                if isempty(value)
                    continue
                end
                if isnumeric(have)
                    ok = all(ismember(value, have));
                elseif iscell(have) && all(cellfun(@isnumeric, have))
                    ok = any(cellfun(@(c) isequal(c, value), have));
                else
                    ok = all(ismember(string(value), string(have)));
                end
                testCase.verifyTrue(ok, route + ": the list " + h.Tag + " shows no item of its own");
            end
        end

        function settleLatexBars(testCase, st, where)
            % A hidden window moves the controls of the tab one by one,
            % seconds after the resize on a busy machine. Wait until they
            % reach the right edge of the window and stand still for 1 s.
            h = [findall(st.Panels.LaTeX, "Type", "uibutton"); ...
                findall(st.Panels.LaTeX, "Type", "uidropdown"); ...
                findall(st.Panels.LaTeX, "Type", "uieditfield")];
            old = [];
            limit = tic;
            still = tic;
            settled = false;
            while ~settled && toc(limit) < 90
                pause(0.1);
                drawnow;
                now_ = zeros(numel(h), 4);
                for k = 1:numel(h)
                    now_(k, :) = getpixelposition(h(k), true);
                end
                gap = st.Figure.Position(3) - max(now_(:, 1) + now_(:, 3));
                if ~isequal(now_, old) || gap < -1 || gap > 60
                    still = tic;
                end
                old = now_;
                settled = toc(still) > 1;
            end
            % The first window that does not come to rest ends the test: each
            % wait is long.
            testCase.assertTrue(settled, where + ": the tab did not come to rest");
        end

        function checkLatexBars(testCase, st, where)
            fig = st.Figure.Position(3:4);
            h = [findall(st.Panels.LaTeX, "Type", "uibutton"); ...
                findall(st.Panels.LaTeX, "Type", "uidropdown"); ...
                findall(st.Panels.LaTeX, "Type", "uieditfield")];
            testCase.assertNumElements(h, 16);
            boxes = zeros(numel(h), 4);
            for k = 1:numel(h)
                p = getpixelposition(h(k), true);
                boxes(k, :) = p;
                name = where + ": " + class(h(k));
                if isa(h(k), "matlab.ui.control.Button")
                    name = where + ": " + h(k).Text;
                    % Room for the words of the button.
                    testCase.verifyGreaterThanOrEqual(p(3), 6 * strlength(string(h(k).Text)), name);
                end
                testCase.verifyGreaterThan(p(3), 40, name);
                testCase.verifyGreaterThan(p(4), 18, name);
                testCase.verifyGreaterThanOrEqual(p(1:2), [1 1], name);
                testCase.verifyLessThanOrEqual(p(1) + p(3) - 1, fig(1), name);
                testCase.verifyLessThanOrEqual(p(2) + p(4) - 1, fig(2), name);
                % No grid around it cuts it off.
                grid = h(k).Parent;
                while isa(grid, "matlab.ui.container.GridLayout")
                    g = getpixelposition(grid, true);
                    testCase.verifyGreaterThanOrEqual(p(1:2), g(1:2) - 1, name);
                    testCase.verifyLessThanOrEqual(p(1:2) + p(3:4), g(1:2) + g(3:4) + 1, name);
                    grid = grid.Parent;
                end
            end
            for i = 1:numel(h)
                for j = i+1:numel(h)
                    a = boxes(i, :);
                    b = boxes(j, :);
                    testCase.verifyFalse(a(1) + 1 < b(1) + b(3) && b(1) + 1 < a(1) + a(3) ...
                        && a(2) + 1 < b(2) + b(4) && b(2) + 1 < a(2) + a(4), ...
                        where + ": two controls overlap");
                end
            end
            src = findall(st.Panels.LaTeX, "Type", "uitextarea", "Editable", "on");
            testCase.assertNumElements(src, 1);
            p = getpixelposition(src, true);
            testCase.verifyGreaterThan(p(4), 100, where + ": the text has no room");
            % The two boxes beside the text stay readable.
            side = findall(st.Panels.LaTeX, "Type", "uitextarea", "Editable", "off");
            beside = 0;
            for k = 1:numel(side)
                if isa(side(k).Parent.Parent, "matlab.ui.container.GridLayout")
                    q = getpixelposition(side(k), true);
                    testCase.verifyGreaterThan(q(4), 40, where + ": a box beside the text is gone");
                    beside = beside + 1;
                end
            end
            testCase.verifyEqual(beside, 2, where);
        end
    end
end
