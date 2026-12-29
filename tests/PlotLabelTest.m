classdef PlotLabelTest < matlab.unittest.TestCase
    % Labels of special points stay inside the axes, and a live plot that
    % fails at its start leaves the current axes as they were.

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

    methods
        function br = twoPoints(~, u, p, labels)
            % A branch with a special point at each (p(k), u(k)).
            sp = phasecont.Point.empty;
            for k = 1:numel(u)
                sp = [sp; phasecont.Point(U = u(k), P = p(k), Label = labels(k))]; %#ok<AGROW>
            end
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", "FreeIndex", 1, ...
                "Alpha", (0:3).', "U", (0:3).', "Stable", true(4, 1), ...
                "Specials", sp));
        end

        function m = fold(testCase)
            m = phasecont.Model.fromEquations("x' = a + x^2", ...
                Params = struct(a = -1), Init = struct(x = -1));
            testCase.addTeardown(@() delete(m));
        end

        function verifyApart(testCase, ax, gap)
            % No two labels touch: GAP pixels side by side, or one above
            % the other.
            tx = findobj(ax, "Tag", "pc-label");
            set(tx, "Units", "pixels");
            for i = 1:numel(tx)
                for j = i+1:numel(tx)
                    a = tx(i).Extent;
                    b = tx(j).Extent;
                    apart = a(1) + a(3) + gap <= b(1) || b(1) + b(3) + gap <= a(1) ...
                        || a(2) + a(4) <= b(2) + 2 || b(2) + b(4) <= a(2) + 2;
                    testCase.verifyTrue(apart, tx(i).String + " and " + tx(j).String ...
                        + " " + mat2str([a; b], 4));
                end
            end
            set(tx, "Units", "data");
        end

        function verifyBesideMarks(testCase, ax, names)
            % The anchor of each label named stands a few pixels off the
            % point that the label holds, whatever the limits of AX say.
            for name = names
                t = findobj(ax, "Tag", "pc-label", "String", name);
                testCase.assertNumElements(t, 1);
                kept = t.Position;
                t.Units = "pixels";
                at = t.Position(1:2);
                t.Units = "data";
                t.Position = [t.UserData 0];
                t.Units = "pixels";
                off = at - t.Position(1:2);
                t.Units = "data";
                t.Position = kept;
                testCase.verifyTrue(abs(off(1)) >= 3 && abs(off(1)) <= 9 ...
                    && abs(off(2)) >= 1 && abs(off(2)) <= 6, name + " " + mat2str(off, 3));
            end
        end

        function ax = newAxes(testCase)
            % A fixed size: the default figure of a small screen gives so low
            % axes that a label has no room above its mark.
            fig = figure(Visible = "off", Position = [50 50 600 450]);
            testCase.addTeardown(@() close(fig, "force"));
            ax = axes(fig, Units = "pixels", Position = [70 50 440 340]);
        end

        function verifyLabelsAtMarks(testCase, ax)
            marks = findobj(ax, "Tag", "pc-special");
            labels = findobj(ax, "Tag", "pc-label");
            testCase.assertNotEmpty(labels);
            testCase.assertNumElements(labels, numel(marks));
            for k = 1:numel(labels)
                testCase.verifyEqual(string(labels(k).Clipping), "on");
                off = pixelsFrom(ax, labels(k), marks(k));
                testCase.verifyTrue(abs(off(1)) >= 3 && abs(off(1)) <= 9, mat2str(off, 3));
                testCase.verifyTrue(abs(off(2)) >= 1 && abs(off(2)) <= 6, mat2str(off, 3));
            end
        end
    end

    methods (Test)
        function aLabelGoesWithItsMarker(testCase)
            m = testCase.fold();
            br = phasecont.continuation(m, -1, Free = "a", MaxSteps = 60, ...
                Bounds = [-5 5]);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            testCase.verifyLabelsAtMarks(ax);
        end
        function theOffsetHoldsInPixelsAfterAZoom(testCase)
            ax = testCase.newAxes();
            plot(testCase.twoPoints([1 2], [1 2], ["BP" "H"]), Parent = ax);
            drawnow
            marks = findobj(ax, "Tag", "pc-special");
            labels = findobj(ax, "Tag", "pc-label");
            before = [pixelsFrom(ax, labels(1), marks(1)); pixelsFrom(ax, labels(2), marks(2))];
            xlim(ax, [0.9 2.1]);
            ylim(ax, [0.9 2.1]);
            drawnow
            testCase.verifyEqual(pixelsFrom(ax, labels(2), marks(2)), before(2, :), AbsTol = 1);
            testCase.verifyEqual(pixelsFrom(ax, labels(1), marks(1)), before(1, :), AbsTol = 1);
            testCase.verifyLabelsAtMarks(ax);
        end

        function labelsOfCloseMarksDoNotReadAsOneWord(testCase)
            ax = testCase.newAxes();
            plot(testCase.twoPoints([1 1 1.00001], [1 1.0001 1], ["LP" "NS" "PD"]), Parent = ax);
            drawnow
            testCase.verifyApart(ax, 6);

            % Two marks some pixels apart in a row, where one label would
            % end where the other begins.
            for side = [-1 1]
                for d = 12:2:28
                    ax = testCase.newAxes();
                    xlim(ax, [0 3]);
                    ylim(ax, [0 3]);
                    p = getpixelposition(ax);
                    plot(testCase.twoPoints([1.5 1.5], [1.5, 1.5 + side*3*d/p(3)], ...
                        ["BP" "H"]), Parent = ax);
                    drawnow
                    marks = findobj(ax, "Tag", "pc-special");
                    testCase.assertEqual(abs(diff([marks.XData])) / diff(ax.XLim) * p(3), ...
                        d, AbsTol = 1);
                    testCase.verifyApart(ax, 3);
                end
            end
        end

        function labelsThatMeetAfterAZoomMoveApart(testCase)
            ax = testCase.newAxes();
            plot(testCase.twoPoints([1 1.2], [1 1.2], ["BP" "H"]), Parent = ax);
            drawnow
            xlim(ax, [-50 50]);
            ylim(ax, [-50 50]);
            drawnow
            testCase.verifyApart(ax, 3);
        end

        function sixLabelsAtOnePlaceStayThereAfterAZoom(testCase)
            ax = testCase.newAxes();
            u = 1 + (0:5) * 1e-6;
            plot(testCase.twoPoints(u, u, ["BP" "H" "LP" "PD" "NS" "GH"]), Parent = ax);
            drawnow
            xlim(ax, [0.99 1.01]);
            ylim(ax, [0.99 1.01]);
            drawnow
            testCase.verifyApart(ax, 3);
            marks = findobj(ax, "Tag", "pc-special");
            for t = findobj(ax, "Tag", "pc-label").'
                % Six labels fit around one mark within a few lines.
                off = pixelsFrom(ax, t, marks(1));
                box = getpixelposition(ax);
                line = t.Extent(4) / diff(ax.YLim) * box(4);
                testCase.verifyLessThan(abs(off(2)), max(80, 5 * line), t.String);
                testCase.verifyLessThanOrEqual(t.Position(2), 1.01, t.String);
            end
        end

        function aLabelOfAMarkAtTheEdgeStaysInside(testCase)
            ax = testCase.newAxes();
            plot(testCase.twoPoints([1 2], [1 2], ["BP" "H"]), Parent = ax);
            xlim(ax, [1 2]);
            ylim(ax, [1 2]);
            drawnow
            for t = findobj(ax, "Tag", "pc-label").'
                testCase.verifyGreaterThanOrEqual(t.Position(1:2), [1 1], t.String);
                testCase.verifyLessThanOrEqual(t.Position(1:2), [2 2], t.String);
            end
        end

        function aLimitAtInfKeepsTheLabelsAtTheirMarks(testCase)
            ax = testCase.newAxes();
            plot(testCase.twoPoints([1 2 3], [1 2 3], ["BP" "H" "LP"]), Parent = ax);
            drawnow
            xlim(ax, [1.5 Inf]);
            drawnow
            testCase.verifyBesideMarks(ax, "H");
            ylim(ax, [-Inf Inf]);
            drawnow
            testCase.verifyBesideMarks(ax, "H");
        end

        function aSecondYAxisKeepsTheLabelsAtTheirMarks(testCase)
            ax = testCase.newAxes();
            plot(testCase.twoPoints([1 2 3], [1 2 3], ["BP" "H" "LP"]), Parent = ax);
            drawnow
            yyaxis(ax, "right");
            plot(ax, [1 3], [1000 2000]);
            drawnow
            testCase.verifyBesideMarks(ax, ["BP" "H"]);
        end

        function aFailedLivePlotKeepsTheAxes(testCase)
            m = testCase.fold();
            ax = testCase.newAxes();
            old = line(ax, [1 2 3], [1 2 3]);
            xlabel(ax, "mine");
            testCase.verifyError(@() phasecont.continuation(m, 1e200, ...
                Free = "a", Plot = true), "phasecont:engine:numeric");
            testCase.verifyTrue(isvalid(old));
            testCase.verifyEqual(string(ax.XLabel.String), "mine");
        end

        function aLivePlotStillDraws(testCase)
            m = testCase.fold();
            ax = testCase.newAxes();
            line(ax, [1 2 3], [1 2 3]);
            br = phasecont.continuation(m, -1, Free = "a", MaxSteps = 20, Plot = true);
            testCase.verifyEqual(string(ax.XLabel.String), "a");
            testCase.verifyEqual(string(ax.YLabel.String), "x");
            testCase.verifyEmpty(findobj(ax, "Type", "line", "XData", [1 2 3]));
            testCase.verifyNotEmpty(findobj(ax, "Tag", "pc-stable"));
            testCase.verifyGreaterThan(numel(br.Alpha), 1);
        end
    end
end

function off = pixelsFrom(ax, label, mark)
% The offset in pixels of the anchor of LABEL from the point of MARK.
p = getpixelposition(ax);
off = [(label.Position(1) - mark.XData) / diff(ax.XLim) * p(3), ...
    (label.Position(2) - mark.YData) / diff(ax.YLim) * p(4)];
end
