classdef TraceDetViewTest < matlab.unittest.TestCase
    % Tests phasecont.internal.tdCurves and phasecont.app.TraceDetView, the
    % trace-determinant view of the Studio. The classify results come from
    % phasecont.internal.classifyJacobian, the core of Point.classify, so
    % the tests need no engine and no window on screen.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (Access = private)
        function [view, fig] = makeView(testCase, width, height)
            if nargin < 2
                width = 240;
                height = 450;
            end
            fig = uifigure(Visible = "off", Position = [100 100 width height]);
            fig.Theme = "light";
            testCase.addTeardown(@() delete(fig));
            host = uigridlayout(fig, [1 1], Padding = [0 0 0 0]);
            view = phasecont.app.TraceDetView(host);
        end
    end

    methods (Test)
        % ---- tdCurves ----

        function curvesOfAnOdeAreTheAxesAndTheParabola(testCase)
            [c, range] = phasecont.internal.tdCurves([-1; 3], [2; -1], false);
            testCase.verifyEqual(string({c.Tag}), ...
                ["pc-td-axis" "pc-td-axis" "pc-td-parabola"]);
            % T from -1 to 3 with 0: width 4, pad 0.4.
            testCase.verifyEqual(range(1:2), [-1.4 3.4], AbsTol = 1e-12);
            testCase.verifyEqual(c(1).X, range(1:2));
            testCase.verifyEqual(c(1).Y, [0 0]);
            testCase.verifyEqual(c(2).X, [0 0]);
            testCase.verifyEqual(c(2).Y, range(3:4));
            testCase.verifyEqual(c(3).Y, c(3).X.^2/4);
            testCase.verifyNumElements(c(3).X, 201);
            testCase.verifyEqual(string({c.LineStyle}), ["-" "-" ":"]);
        end

        function curvesOfAMapHaveTheTriangle(testCase)
            [c, range] = phasecont.internal.tdCurves(0, 0, true);
            testCase.verifyEqual(string(c(4).Tag), "pc-td-triangle");
            testCase.verifyEqual(c(4).X, [-2 2 0 -2]);
            testCase.verifyEqual(c(4).Y, [1 1 -1 1]);
            testCase.verifyLessThan(range(1), -2);
            testCase.verifyGreaterThan(range(2), 2);
        end

        function curvesSpanAGivenRange(testCase)
            [c, range] = phasecont.internal.tdCurves([], [], false, [-5 7 -2 9]);
            testCase.verifyEqual(range, [-5 7 -2 9]);
            testCase.verifyEqual(c(1).X, [-5 7]);
            testCase.verifyEqual(c(2).Y, [-2 9]);
            testCase.verifyEqual(c(3).X([1 end]), [-5 7]);
        end

        % ---- markers, names and table ----

        function nothingIsDrawnBeforeTheFirstShow(testCase)
            [~, fig] = testCase.makeView();
            testCase.verifyEmpty(findall(fig, "Type", "axes"));
            testCase.verifyEmpty(findall(fig, "Type", "uitable"));
        end

        function markersShowStability(testCase)
            [view, fig] = testCase.makeView();
            c = results({[-1 0; 0 -2], [1 0; 0 -2], [0 -1; 1 0]});
            view.show(["P1" "P2" "P3"], c, false);
            settle();
            ax = findall(fig, "Type", "axes");
            m = markers(fig);
            testCase.assertNumElements(m, 3);
            ink = ax.XColor;
            testCase.verifyEqual(m(1).MarkerFaceColor, ink, "stable is filled");
            testCase.verifyEqual(m(2).MarkerFaceColor, ax.Color, "unstable is open");
            gray = m(3).MarkerFaceColor;
            testCase.verifyEqual(gray, [0.55 0.55 0.55], "undecided is gray");
            testCase.verifyEqual([m(1).XData m(1).YData], [-3 2]);
            testCase.verifyEqual([m(2).XData m(2).YData], [-1 -2]);
            testCase.verifyEqual([m(3).XData m(3).YData], [0 1]);
            t = names(fig);
            testCase.verifyEqual(string({t.String}), ["P1" "P2" "P3"]);
        end

        function tableShowsFourDigitsAndTheDiscOfClassify(testCase)
            [view, fig] = testCase.makeView();
            c = results({[1.23456789 2; 3 -0.5]});
            view.show("P1", c, false);
            tbl = findall(fig, "Type", "uitable");
            testCase.verifyEqual(string(tbl.ColumnName(:)).', ...
                ["Point" "T" "D" "T^2-4D"]);
            testCase.verifyEqual(string(tbl.Data), ...
                ["P1" string(sprintf("%.4g", c.T)) string(sprintf("%.4g", c.D)) ...
                string(sprintf("%.4g", c.Disc))]);
        end

        function largeAndSmallNumbersAreWrittenShort(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({[0 -123456.7; 123456.7 0]}), false);
            tbl = findall(fig, "Type", "uitable");
            testCase.verifyEqual(string(tbl.Data), ...
                ["P1" "0" "1.524e10" "-6.097e10"]);
            view.show("P1", results({diag([-1.5e-7 2e-7])}), false);
            testCase.verifyEqual(string(tbl.Data), ...
                ["P1" "5e-8" "-3e-14" "1.225e-13"]);
        end

        function aZeroHasNoMinusSign(testCase)
            % D of diag([0 -1]) is -0, which a slider passes through.
            [view, fig] = testCase.makeView();
            view.show("P1", results({diag([0 -1])}), false);
            tbl = findall(fig, "Type", "uitable");
            testCase.verifyEqual(string(tbl.Data), ["P1" "-1" "0" "1"]);
        end

        function aPointWithoutTraceHasNoMarker(testCase)
            [view, fig] = testCase.makeView();
            c = results({[-1 0; 0 -2], -eye(3)});
            view.show(["P1" "P2"], c, false);
            m = markers(fig);
            testCase.verifyNumElements(m, 1);
            tbl = findall(fig, "Type", "uitable");
            testCase.verifyEqual(string(tbl.Data(2, :)), ["P2" "-" "-" "-"]);
        end

        function noPointsGiveAnEmptyPlot(testCase)
            [view, fig] = testCase.makeView();
            view.show(strings(1, 0), struct([]), false);
            testCase.verifyEmpty(markers(fig));
            testCase.verifyEmpty(names(fig));
            tbl = findall(fig, "Type", "uitable");
            testCase.verifyEqual(size(tbl.Data, 1), 0);
            testCase.verifyNotEmpty(findall(fig, "Tag", "pc-td-parabola"));
        end

        function regionWordsDependOnTheKind(testCase)
            [view, fig] = testCase.makeView();
            c = results({[-1 0; 0 -2]});
            view.show("P1", c, false);
            testCase.verifyEqual(sort(words(fig)), ["saddles" "stable" "unstable"]);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-td-triangle"));
            view.show("P1", results({[0.5 0; 0 0.2]}, true), true);
            testCase.verifyEqual(words(fig), "stable");
            tri = findall(fig, "Tag", "pc-td-triangle");
            testCase.verifyEqual(tri.XData, [-2 2 0 -2]);
            view.show("P1", c, false);
            testCase.verifyEmpty(findobj(fig, "Tag", "pc-td-triangle", "-and", "Visible", "on"));
        end

        function showUpdatesTheSameObjects(testCase)
            [view, fig] = testCase.makeView();
            view.show(["P1" "P2"], results({-eye(2), diag([1 -1])}), false);
            ax = findall(fig, "Type", "axes");
            tbl = findall(fig, "Type", "uitable");
            before = [markers(fig); names(fig)];
            curves = findall(fig, "Tag", "pc-td-parabola");
            view.show(["P1" "P2"], results({diag([-1.1 -1]), diag([1.1 -1])}), false);
            testCase.verifyEqual(findall(fig, "Type", "axes"), ax);
            testCase.verifyEqual(findall(fig, "Type", "uitable"), tbl);
            testCase.verifyEqual([markers(fig); names(fig)], before);
            testCase.verifyEqual(findall(fig, "Tag", "pc-td-parabola"), curves);
            m = markers(fig);
            testCase.verifyEqual([m(1).XData m(1).YData], [-2.1 1.1], AbsTol = 1e-12);
        end

        function thePointCountCanChange(testCase)
            [view, fig] = testCase.makeView();
            all4 = results({-eye(2), diag([1 -1]), eye(2), diag([-1 -2])});
            view.show(["P1" "P2" "P3"], all4(1:3), false);
            view.show("P1", all4(1), false);
            testCase.verifyNumElements(markers(fig), 1);
            testCase.verifyNumElements(names(fig), 1);
            tbl = findall(fig, "Type", "uitable");
            testCase.verifyEqual(size(tbl.Data, 1), 1);
            view.show(["P1" "P2" "P3" "P4"], all4, false);
            testCase.verifyNumElements(markers(fig), 4);
            t = names(fig);
            testCase.verifyEqual(string({t.String}), ["P1" "P2" "P3" "P4"]);
        end

        function namesMustMatchTheResults(testCase)
            view = testCase.makeView();
            testCase.verifyError(@() view.show(["P1" "P2"], results({-eye(2)}), false), ...
                "phasecont:app:badOption");
        end

        function aBadCallLeavesTheViewAsItWas(testCase)
            [view, fig] = testCase.makeView();
            good = results({-eye(2)});
            view.show("P1", good, false);
            tbl = findall(fig, "Type", "uitable");
            before = tbl.Data;
            testCase.verifyError(@() view.show("P1", struct("T", 1), false), ...
                "phasecont:app:badOption");
            testCase.verifyError(@() view.show(string(missing), good, false), ...
                "phasecont:app:badOption");
            testCase.verifyEqual(tbl.Data, before);
            % The view still draws what it had, on a resize too.
            lastwarn("");
            view.refreshTheme();
            testCase.verifyEmpty(lastwarn);
            testCase.verifyNumElements(markers(fig), 1);
        end

        % ---- the axis range ----

        function theRangeHoldsWhilePointsStayInside(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({diag([-4 -5])}), false);
            ax = findall(fig, "Type", "axes");
            x = ax.XLim;
            y = ax.YLim;
            view.show("P1", results({diag([-4 -5])}), false);
            testCase.verifyEqual([ax.XLim ax.YLim], [x y], "same input");
            view.show("P1", results({diag([-4.2 -5.1])}), false);
            testCase.verifyEqual([ax.XLim ax.YLim], [x y], "a small move");
            view.show("P1", results({diag([-3 -3])}), false);
            testCase.verifyEqual([ax.XLim ax.YLim], [x y], "still a large part of it");
        end

        function aDeepSaddleDoesNotMakeTheOtherPointsCountAsOutside(testCase)
            % A saddle far below sets the D range, so the point above it
            % lies close to the top of the range.
            [view, fig] = testCase.makeView();
            near = [-0.1 1; -1.01 -0.1];
            view.show(["P1" "P2"], results({[0 5; 5 0], near}), false);
            ax = findall(fig, "Type", "axes");
            y = ax.YLim;
            view.show(["P1" "P2"], results({[0 5.01; 5.01 0], near}), false);
            testCase.verifyEqual(ax.YLim, y);
        end

        function aPointOnTheEdgeOfTheRangeWidensIt(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({diag([-0.25 -0.25])}), false);
            ax = findall(fig, "Type", "axes");
            testCase.assertEqual(ax.XLim, [-1 1]);
            % T = -1 is on the left edge of that range.
            view.show("P1", results({diag([-0.5 -0.5])}), false);
            testCase.verifyLessThan(ax.XLim(1), -1.1);
        end

        function theRangeWidensAndShrinks(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({diag([-1 -1])}), false);
            ax = findall(fig, "Type", "axes");
            small = [ax.XLim ax.YLim];
            view.show("P1", results({diag([-20 -5])}), false);
            testCase.verifyLessThan(ax.XLim(1), -25);
            testCase.verifyGreaterThan(ax.YLim(2), 100);
            view.show("P1", results({diag([-1 -1])}), false);
            testCase.verifyEqual([ax.XLim ax.YLim], small);
            view.show("P1", results({diag([2 -12])}), false);
            testCase.verifyLessThan(ax.YLim(1), -24, "a saddle below the range");
            m = markers(fig);
            testCase.verifyTrue(m(1).YData > ax.YLim(1) && m(1).XData < ax.XLim(2));
        end

        % ---- names ----

        function namesDoNotCoverEachOther(testCase)
            sizes = [240 450; 240 300];
            for s = 1:height(sizes)
                [view, fig] = testCase.makeView(sizes(s, 1), sizes(s, 2));
                J = {diag([-1 -2]), diag([-1 -2]), diag([-1 -2.02]), ...
                    diag([1 -1]), diag([1 -1])};
                view.show("P" + (1:5), results(J), false);
                settle();
                testCase.verifyNoOverlap(names(fig), "size " + s);
                % Twelve points on one spot.
                view.show("P" + (1:12), results(repmat({diag([-1 -2])}, 1, 12)), false);
                settle();
                testCase.verifyNoOverlap(names(fig), "twelve, size " + s);
                % Clusters on the D axis, with one far point that sets the range.
                J = [repmat({diag([-1 -2])}, 1, 4), repmat({[0 -1; 1 0]}, 1, 4), ...
                    repmat({diag([1 -2])}, 1, 2), {[30 1; -2 25]}, {diag([-0.001234567 -123456.7])}];
                view.show("P" + (1:12), results(J), false);
                settle();
                testCase.verifyNoOverlap(names(fig), "clusters, size " + s);
            end
        end

        % ---- note, theme, delete ----

        function aNoteReplacesThePlotAndTheTable(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({-eye(2)}), false);
            view.showNote("T and D apply to models with two variables.");
            testCase.verifyEmpty(findall(fig, "Type", "axes"));
            testCase.verifyEmpty(findall(fig, "Type", "uitable"));
            note = findall(fig, "Tag", "pc-td-note");
            testCase.verifyEqual(string(note.Text), ...
                "T and D apply to models with two variables.");
            testCase.verifyEqual(string(note.Visible), "on");
            view.showNote("Another line.");
            view.show("P1", results({-eye(2)}), false);
            testCase.verifyEqual(string(note.Visible), "off");
            testCase.verifyNumElements(findall(fig, "Type", "axes"), 1);
            testCase.verifyNumElements(markers(fig), 1);
        end

        function theColorsFollowTheTheme(testCase)
            [view, fig] = testCase.makeView();
            fig.Theme = "light";
            view.show(["P1" "P2"], results({-eye(2), diag([1 -1])}), false);
            fig.Theme = "dark";
            settle();
            view.refreshTheme();
            ax = findall(fig, "Type", "axes");
            m = markers(fig);
            testCase.verifyEqual(m(1).MarkerFaceColor, ax.XColor);
            testCase.verifyEqual(m(2).MarkerFaceColor, ax.Color);
            testCase.verifyLessThan(mean(ax.Color), 0.5);
        end

        function aDeletedWindowRaisesNothing(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({-eye(2)}), false);
            delete(fig);
            view.show("P1", results({-eye(2)}), false);
            view.showNote("x");
            view.refreshTheme();
            delete(view);
            testCase.verifyFalse(isvalid(view));
        end

        function deleteRemovesTheWidgets(testCase)
            [view, fig] = testCase.makeView();
            view.show("P1", results({-eye(2)}), false);
            delete(view);
            testCase.verifyEmpty(findall(fig, "Tag", "pc-td-view"));
            testCase.verifyEmpty(findall(fig, "Type", "axes"));
        end
    end

    methods (Access = private)
        function verifyNoOverlap(testCase, texts, what)
            for i = 1:numel(texts)
                a = texts(i).Extent;
                for j = i+1:numel(texts)
                    b = texts(j).Extent;
                    lim = texts(i).Parent;
                    w = diff(lim.XLim);
                    h = diff(lim.YLim);
                    % Overlap in both directions, past 1 percent of the axes.
                    ox = min(a(1) + a(3), b(1) + b(3)) - max(a(1), b(1));
                    oy = min(a(2) + a(4), b(2) + b(4)) - max(a(2), b(2));
                    testCase.verifyFalse(ox > 0.01*w && oy > 0.01*h, ...
                        what + ": " + texts(i).String + " covers " + texts(j).String);
                end
            end
        end
    end
end

function settle()
% The window lays a new axes out a little after it is made.
for k = 1:4
    pause(0.25);
    drawnow
end
end

function c = results(J, isMap)
% The classify results of the Jacobians J, a cell array, as Point.classify
% returns them.
if nargin < 2
    isMap = false;
end
for k = 1:numel(J)
    c(k) = phasecont.internal.classifyJacobian(J{k}, isMap, []); %#ok<AGROW>
end
end

function h = markers(fig)
h = shown(fig, "pc-td-point");
end

function h = names(fig)
h = shown(fig, "pc-td-name");
end

function h = shown(fig, tag)
% The visible objects with TAG, in the order of the points.
h = findall(fig, "Tag", tag, "Visible", "on");
[~, order] = sort(arrayfun(@(o) o.UserData, h));
h = h(order);
h = h(:);
end

function w = words(fig)
h = findall(fig, "Tag", "pc-td-word", "Visible", "on");
w = string(reshape({h.String}, 1, []));
end
