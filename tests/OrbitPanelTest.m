classdef OrbitPanelTest < matlab.unittest.TestCase
    % Tests the closed-orbit checks panel phasecont.app.OrbitPanel and the
    % internal function phasecont.internal.orbitChecks that gives it the
    % values at the samples (docs/SPEC.md, section 8ag). The panel is built
    % in a hidden figure with its own axes. Controls are driven through
    % their tags and callbacks, as a user's click does.
    %
    % Known answers, checked by hand:
    %
    % 1. x' = x*(3-x-2*y), y' = y*(2-x-y) with g = 1/(x*y):
    %    g*f = ((3-x-2*y)/y, (2-x-y)/x), so div(g*f) = -1/y - 1/x, which is
    %    negative for x > 0 and y > 0. With g = 1 the divergence is
    %    (3-2*x-2*y) + (2-x-2*y) = 5 - 3*x - 4*y: 4.3 at (0.1, 0.1) and
    %    -19 at (4, 3), so both signs.
    % 2. x' = -x+4*y, y' = -x-y^3 with V = x^2+4*y^2 (Strogatz, Example
    %    7.2.3): Vdot = 2*x*(-x+4*y) + 8*y*(-x-y^3) = -2*x^2 - 8*y^4,
    %    negative away from the origin. With V = x^2+y^2:
    %    Vdot = -2*x^2 + 6*x*y - 2*y^4, which is 2 at (1, 1) and -10 at
    %    (-1, 1), so both signs.
    % 3. x' = y, y' = -x: J12 = 1 and J21 = -1 at every point, so J is not
    %    symmetric and the system is not a gradient system.
    % 4. x' = x, y' = -y on [-1 1 -1 1]: f.n is -x = 1 on the left side,
    %    x = 1 on the right, y = -1 on the bottom and -y = -1 on the top,
    %    so f points out on the left and right sides and in on the others.

    properties (Constant)
        Competition = ["x*(3-x-2*y)" "y*(2-x-y)"]
        Strogatz723 = ["-x+4*y" "-x-y^3"]
        Rotation = ["y" "-x"]
        Saddle = ["x" "-y"]
    end

    properties
        Figure
        Panel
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

    methods (Access = private)
        function m = fromText(testCase, text)
            m = phasecont.Model.fromSource(text, Evaluator = "jit");
            testCase.addTeardown(@() delete(m));
        end

        function m = model(testCase, rhs, params)
            if nargin < 3
                params = "";
            end
            states = ["x" "y" "z"];
            text = "";
            if params ~= ""
                text = "par " + params + newline;
            end
            for k = 1:numel(rhs)
                text = text + states(k) + "'=" + rhs(k) + newline;
            end
            m = testCase.fromText(text + "done" + newline);
        end

        function open(testCase, m, window)
            % A hidden figure with an axes and the panel for the model M.
            if nargin < 3
                window = [-2 2 -2 2];
            end
            fig = uifigure(Visible = "off", Position = [100 100 700 450]);
            testCase.addTeardown(@() delete(fig));
            g = uigridlayout(fig, [1 2]);
            g.ColumnWidth = {"1x", 240};
            ax = uiaxes(g);
            ax.XLim = window(1:2);
            ax.YLim = window(3:4);
            setappdata(fig, "model", m);
            setappdata(fig, "params", m.ParameterValues);
            setappdata(fig, "window", window);
            setappdata(fig, "axes", ax);
            setappdata(fig, "status", "");
            panel = phasecont.app.OrbitPanel(uipanel(g), ...
                Model = @() getappdata(fig, "model"), ...
                Params = @() getappdata(fig, "params"), ...
                Window = @() getappdata(fig, "window"), ...
                Axes = @() getappdata(fig, "axes"), ...
                Status = @(t) setappdata(fig, "status", string(t)));
            testCase.addTeardown(@() delete(panel));
            testCase.Figure = fig;
            testCase.Panel = panel;
        end

        function h = one(testCase, tag)
            h = findobj(testCase.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, tag)
            b = testCase.one(tag);
            b.ButtonPushedFcn(b, struct());
        end

        function choose(testCase, test)
            d = testCase.one("pc-orbit-test");
            d.Value = char(test);
            d.ValueChangedFcn(d, struct());
        end

        function type(testCase, tag, value)
            f = testCase.one(tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        function t = text(testCase)
            t = strjoin(string(testCase.one("pc-orbit-result").Value), newline);
        end

        function ax = axesOf(testCase)
            ax = getappdata(testCase.Figure, "axes");
        end

        function L = limitsAtRest(~, ax, want)
            % The limits of AX once they have been WANT for 2 s without a
            % break, or what they are after 30 s. The automatic limits of a
            % new uiaxes read right at first, then as [0 1 0 1] until
            % MATLAB has laid the axes out, which took up to 3 s.
            start = tic;
            since = tic;
            while true
                pause(0.05);
                L = [ax.XLim ax.YLim];
                if ~isequal(L, want)
                    since = tic;
                end
                if toc(since) >= 2 || toc(start) >= 30
                    return
                end
            end
        end

        function h = marks(testCase, type)
            h = findobj(testCase.axesOf(), "Tag", "pc-orbit-mark");
            if nargin > 1
                h = h(arrayfun(@(o) string(o.Type) == type, h));
            end
        end

        function n = faces(testCase)
            n = 0;
            for p = testCase.marks("patch")'
                n = n + size(p.Faces, 1);
            end
        end

        function [red, green] = arrowLines(testCase)
            % The two arrow lines of a trapping check, told apart by color:
            % red has more red than green. The rectangle has the tag too and
            % is told apart by its five vertices.
            lines = testCase.marks("line");
            isArrow = arrayfun(@(l) numel(l.XData) ~= 5, lines);
            lines = lines(isArrow);
            isRed = arrayfun(@(l) l.Color(1) > l.Color(2), lines);
            red = lines(isRed);
            green = lines(~isRed);
        end

        function verifyProofLine(testCase)
            testCase.verifySubstring(testCase.text(), "not a proof");
            testCase.verifyFalse(contains(testCase.text(), "closed orbit", ...
                IgnoreCase = true), testCase.text());
        end
    end

    methods (Test)
        % ---- the internal function ----

        function theInternalResultIsThePublicResult(testCase)
            m = testCase.model(testCase.Competition);
            args = {"Region", [0.1 4 0.1 3], "Grid", [7 9], "Gradient", true, ...
                "Lyapunov", "x^2+y^2", "Dulac", "1/(x*y)", "Trapping", true};
            public = phasecont.closedOrbitChecks(m, args{:});
            opt = struct("Region", [0.1 4 0.1 3], "Grid", [7 9], "Params", [], ...
                "Gradient", true, "Lyapunov", "x^2+y^2", "Dulac", "1/(x*y)", ...
                "Trapping", true, "Tol", 1e-9);
            [r, s] = phasecont.internal.orbitChecks(m, opt);
            testCase.verifyTrue(isequaln(r, public));
            testCase.verifyEqual(size(s.X), [2 63]);
            testCase.verifyEqual(size(s.F), [2 63]);
            testCase.verifyEqual(s.Grid, [7 9]);
            for name = ["Gradient" "Lyapunov" "Dulac"]
                v = s.(name);
                testCase.verifyClass(v.State, "uint8", name);
                testCase.verifySize(v.State, [1 63], name);
                testCase.verifyEqual(min(v.q), r.(name).Min, name);
                testCase.verifyEqual(max(v.q), r.(name).Max, name);
                testCase.verifyState(v.State, s.Bits, name);
            end
            testCase.verifyEqual(nnz(bitand(s.Dulac.State, s.Bits.Zero)), r.Dulac.ZeroSamples);
            testCase.verifyEqual(nnz(bitand(s.Lyapunov.State, s.Bits.Fixed)), ...
                r.Lyapunov.FixedPointSamples);
            t = s.Trapping;
            testCase.verifySize(t.q, [1 2*(7+9)]);
            testCase.verifyEqual(accumarray(double(t.Side(:)), 1)', [9 9 7 7]);
            normals = [-1 1 0 0; 0 0 -1 1];
            testCase.verifyEqual(t.Normal, normals(:, t.Side));
            testCase.verifyEqual(t.q, sum(t.F .* t.Normal, 1));
            testCase.verifyEqual(max(t.q), r.Trapping.Max);
            testCase.verifyEqual(min(t.q), r.Trapping.Min);
            testCase.verifyEqual(nnz(bitand(t.State, s.Bits.Zero)), r.Trapping.TangentSamples);
            testCase.verifyEqual(t.X(1, t.Side == 1), repmat(0.1, 1, 9));
            testCase.verifyEqual(t.X(2, t.Side == 4), repmat(3, 1, 7));
        end

        function fixedPointSamplesAreMarked(testCase)
            m = testCase.model(testCase.Strogatz723);
            opt = struct("Region", [-2 2 -2 2], "Grid", [21 21], "Params", [], ...
                "Gradient", false, "Lyapunov", "x^2 + 4*y^2", "Dulac", [], ...
                "Trapping", false, "Tol", 1e-9);
            [r, s] = phasecont.internal.orbitChecks(m, opt);
            fixed = find(bitand(s.Lyapunov.State, s.Bits.Fixed));
            testCase.verifyEqual(s.X(:, fixed), [0; 0], AbsTol = 1e-12);
            testCase.verifyEqual(nnz(bitand(s.Lyapunov.State, s.Bits.Negative)), 440);
            testCase.verifyEqual(r.Lyapunov.Sign, "negative");
            testCase.verifyEmpty(s.Gradient);
            testCase.verifyEmpty(s.Dulac);
            testCase.verifyEmpty(s.Trapping);
        end

        % ---- the controls ----

        function theControlsStartEmptyAndShowTheirValues(testCase)
            testCase.open(testCase.model(testCase.Rotation), [-3 3 -1 2]);
            testCase.verifyEqual(string(testCase.one("pc-orbit-test").Items), ...
                ["Gradient" "Lyapunov" "Dulac" "Trapping region"]);
            e = testCase.one("pc-orbit-expr");
            testCase.verifyEqual(string(e.Value), "");
            testCase.verifyEqual(testCase.one("pc-orbit-x0").Value, -3);
            testCase.verifyEqual(testCase.one("pc-orbit-x1").Value, 3);
            testCase.verifyEqual(testCase.one("pc-orbit-y0").Value, -1);
            testCase.verifyEqual(testCase.one("pc-orbit-y1").Value, 2);
            testCase.verifyEqual(testCase.one("pc-orbit-nx").Value, 41);
            testCase.verifyEqual(testCase.one("pc-orbit-ny").Value, 41);
            testCase.verifySubstring(testCase.text(), "1e-09");
            testCase.verifyProofLine();
            testCase.verifyEmpty(testCase.marks());
            % Regions are rectangles, and the tooltips say so.
            testCase.verifySubstring(string(testCase.one("pc-orbit-x0").Tooltip), "rectangle");
            testCase.verifySubstring(string(testCase.one("pc-orbit-y1").Tooltip), "rectangle");
        end

        function theExpressionBoxBelongsToTheTest(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            e = testCase.one("pc-orbit-expr");
            label = testCase.one("pc-orbit-expr-label");
            testCase.verifyEqual(string(e.Visible), "off");
            testCase.choose("Lyapunov");
            testCase.verifyEqual(string(e.Visible), "on");
            testCase.verifyEqual(string(label.Text), "V");
            testCase.verifyEqual(string(e.Placeholder), "e.g. x^2 + y^2");
            testCase.type("pc-orbit-expr", 'x^2');
            testCase.choose("Dulac");
            testCase.verifyEqual(string(label.Text), "g");
            testCase.verifyEqual(string(e.Placeholder), "e.g. 1/(x*y)");
            testCase.verifyEqual(string(e.Value), "");
            testCase.choose("Lyapunov");
            testCase.verifyEqual(string(e.Value), "x^2");
            testCase.choose("Trapping region");
            testCase.verifyEqual(string(e.Visible), "off");
        end

        function anEmptyExpressionIsAskedForByName(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.choose("Lyapunov");
            testCase.push("pc-orbit-check");
            testCase.verifySubstring(testCase.text(), "Type V");
            testCase.verifySubstring(getappdata(testCase.Figure, "status"), "Type V");
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyEmpty(testCase.Panel.Result);
            testCase.choose("Dulac");
            testCase.push("pc-orbit-check");
            testCase.verifySubstring(testCase.text(), "Type g");
        end

        function useWindowFillsTheRegionAgain(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.type("pc-orbit-x0", 0);
            setappdata(testCase.Figure, "window", [-5 5 -4 4]);
            testCase.verifyEqual(testCase.one("pc-orbit-x0").Value, 0);
            testCase.push("pc-orbit-use-window");
            testCase.verifyEqual(testCase.one("pc-orbit-x0").Value, -5);
            testCase.verifyEqual(testCase.one("pc-orbit-y1").Value, 4);
            % A window that the caller cannot give leaves the boxes.
            setappdata(testCase.Figure, "window", []);
            testCase.push("pc-orbit-use-window");
            testCase.verifyEqual(testCase.one("pc-orbit-x0").Value, -5);
            testCase.verifyNotEqual(getappdata(testCase.Figure, "status"), "");
        end

        % ---- the checks and their marks ----

        function dulacWithOneOverXyHolds(testCase)
            testCase.open(testCase.model(testCase.Competition), [0 4 0 3]);
            testCase.choose("Dulac");
            testCase.type("pc-orbit-x0", 0.1);
            testCase.type("pc-orbit-y0", 0.1);
            testCase.type("pc-orbit-expr", '1/(x*y)');
            testCase.push("pc-orbit-check");
            testCase.verifyEqual(testCase.Panel.Result.Dulac.Sign, "negative");
            testCase.verifyTrue(startsWith(testCase.text(), "holds on samples"), testCase.text());
            testCase.verifySubstring(testCase.text(), "div(g f) < 0 at every sample");
            testCase.verifyProofLine();
            p = testCase.marks("patch");
            testCase.assertNumElements(p, 1);
            testCase.verifyEqual(testCase.faces(), 41 * 41);
            % The cells stay in the region.
            testCase.verifyEqual(min(p.Vertices), [0.1 0.1], AbsTol = 1e-12);
            testCase.verifyEqual(max(p.Vertices), [4 3], AbsTol = 1e-12);
            % Negative is blue.
            testCase.verifyGreaterThan(p.FaceColor(3), p.FaceColor(1));
            testCase.verifyLessThan(p.FaceAlpha, 0.5);
        end

        function dulacWithOneHasBothSigns(testCase)
            testCase.open(testCase.model(testCase.Competition), [0.1 4 0.1 3]);
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1');
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
            testCase.verifyProofLine();
            p = testCase.marks("patch");
            testCase.assertNumElements(p, 2);
            testCase.verifyEqual(testCase.faces(), 41 * 41);
            testCase.verifyFalse(isequal(p(1).FaceColor, p(2).FaceColor));
        end

        function lyapunovKnownAnswers(testCase)
            testCase.open(testCase.model(testCase.Strogatz723));
            testCase.choose("Lyapunov");
            testCase.type("pc-orbit-expr", 'x^2+4*y^2');
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "holds on samples"), testCase.text());
            testCase.verifyEqual(testCase.Panel.Result.Lyapunov.Sign, "negative");
            % The fixed point at the origin is a zero cell, which is left out.
            testCase.verifyNumElements(testCase.marks("patch"), 1);
            testCase.verifyEqual(testCase.faces(), 41 * 41 - 1);
            testCase.verifyProofLine();
            testCase.type("pc-orbit-expr", 'x^2+y^2');
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
            testCase.verifyNumElements(testCase.marks("patch"), 2);
        end

        function aRotationIsNotAGradientSystem(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
            testCase.verifyNumElements(testCase.marks("patch"), 1);
            testCase.verifyEqual(testCase.faces(), 41 * 41);
            testCase.verifySubstring(testCase.text(), "J12");
            testCase.verifyProofLine();
        end

        function aGradientSystemHasNoCells(testCase)
            testCase.open(testCase.model(["sin(y)" "x*cos(y)"]));
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "holds on samples"), testCase.text());
            testCase.verifyEmpty(testCase.marks("patch"));
            testCase.verifyProofLine();
        end

        function theSaddleLeavesOnTheLeftAndRight(testCase)
            testCase.open(testCase.model(testCase.Saddle), [-1 1 -1 1]);
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
            testCase.verifyProofLine();
            testCase.verifyEmpty(testCase.marks("patch"));
            % The rectangle and one line per color.
            testCase.verifyNumElements(testCase.marks("line"), 3);
            [red, green] = testCase.arrowLines();
            testCase.assertNumElements(red, 1);
            testCase.assertNumElements(green, 1);
            % Each arrow is five numbers and two breaks: tail, head, break,
            % wing, head, wing, break. 11 arrows a side.
            testCase.verifyNumElements(red.XData, 22 * 7);
            testCase.verifyNumElements(green.XData, 22 * 7);
            % Red arrows end at the left or right side, from inside.
            head = [red.XData(2:7:end); red.YData(2:7:end)];
            tail = [red.XData(1:7:end); red.YData(1:7:end)];
            testCase.verifyEqual(abs(head(1, :)), ones(1, 22), AbsTol = 1e-12);
            testCase.verifyLessThan(abs(tail(1, :)), 1);
            % Green arrows start at the bottom or top side and go inside.
            tail = [green.XData(1:7:end); green.YData(1:7:end)];
            head = [green.XData(2:7:end); green.YData(2:7:end)];
            testCase.verifyEqual(abs(tail(2, :)), ones(1, 22), AbsTol = 1e-12);
            testCase.verifyLessThan(abs(head(2, :)), 1);
            % No arrow sticks out past a corner of the region.
            for h = [red green]
                testCase.verifyLessThanOrEqual(max(abs([h.XData h.YData])), 1 + 1e-12);
            end
        end

        function anOutwardSampleBetweenPlacesIsStillRed(testCase)
            % f points out of the right side only near y = 0.3 (samples of
            % a 2 by 101 grid): the arrow of that stretch must be red.
            m = testCase.model(["-x+2*exp(-10000*(y-0.3)^2)" "-y"]);
            testCase.open(m, [-1 1 -1 1]);
            testCase.choose("Trapping region");
            testCase.type("pc-orbit-ny", 101);
            testCase.type("pc-orbit-nx", 2);
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
            [red, ~] = testCase.arrowLines();
            testCase.assertNumElements(red, 1);
            testCase.verifyEqual(red.YData(2), 0.3, AbsTol = 1e-12);
        end

        function aTrappingSquareIsGreenOnly(testCase)
            m = testCase.model(["x-y-x*(x^2+y^2)" "x+y-y*(x^2+y^2)"]);
            testCase.open(m);
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "holds on samples"), testCase.text());
            testCase.verifySubstring(testCase.text(), "says nothing about fixed points");
            [red, green] = testCase.arrowLines();
            testCase.verifyEmpty(red);
            testCase.verifyNumElements(green, 1);
        end

        function aFieldThatIsZeroOnTheBoundaryIsMarkedWithDots(testCase)
            testCase.open(testCase.model(["0" "0"]));
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "holds on samples"), testCase.text());
            [red, green] = testCase.arrowLines();
            testCase.verifyEmpty(red);
            testCase.assertNumElements(green, 1);
            testCase.verifyEqual(string(green.Marker), "o");
        end

        function marksDoNotTakeClicksOrMoveTheLimits(testCase)
            testCase.open(testCase.model(testCase.Competition), [0.1 4 0.1 3]);
            ax = testCase.axesOf();
            ax.XLimMode = "auto";
            ax.YLimMode = "auto";
            run = line(ax, [1 2], [1 2], Tag = "pc-trajectory");
            limits = [1 2 1 2];
            testCase.assertEqual(testCase.limitsAtRest(ax, limits), limits);
            testCase.choose("Dulac");
            testCase.type("pc-orbit-x0", -100);
            testCase.type("pc-orbit-x1", 100);
            testCase.type("pc-orbit-y0", -50);
            testCase.type("pc-orbit-y1", 70);
            testCase.type("pc-orbit-expr", '1');
            testCase.push("pc-orbit-check");
            testCase.verifyEqual(testCase.limitsAtRest(ax, limits), limits);
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            testCase.verifyEqual(testCase.limitsAtRest(ax, limits), limits);
            testCase.verifyEqual(string(ax.XLimMode), "auto");
            kids = ax.Children;
            isMark = arrayfun(@(h) string(h.Tag) == "pc-orbit-mark", kids);
            testCase.verifyNotEmpty(find(isMark, 1));
            % The last child is drawn first: every mark is behind the run.
            testCase.verifyLessThan(find(kids == run), find(isMark, 1));
            for h = kids(isMark)'
                testCase.verifyEqual(string(h.HitTest), "off");
                testCase.verifyEqual(string(h.PickableParts), "none");
                % Out of the limit computation altogether.
                testCase.verifyEqual(string(h.XLimInclude), "off");
                testCase.verifyEqual(string(h.YLimInclude), "off");
            end
        end

        function aNewCheckReplacesTheMarksAndRemoveTakesThemAway(testCase)
            testCase.open(testCase.model(testCase.Competition), [0.1 4 0.1 3]);
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1');
            testCase.push("pc-orbit-check");
            testCase.push("pc-orbit-check");
            testCase.verifyNumElements(testCase.marks(), 2);
            testCase.push("pc-orbit-remove");
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
            testCase.Panel.redraw();
            testCase.verifyEmpty(testCase.marks());
        end

        function redrawFollowsTheTheme(testCase)
            testCase.open(testCase.model(testCase.Competition), [0.1 4 0.1 3]);
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1');
            ax = testCase.axesOf();
            ax.Color = [1 1 1];
            testCase.push("pc-orbit-check");
            before = testCase.marks("patch");
            color = before(1).FaceColor;
            ax.Color = [0.1 0.1 0.1];
            testCase.Panel.redraw();
            after = testCase.marks("patch");
            testCase.assertNumElements(after, 2);
            testCase.verifyNotEqual(after(1).FaceColor, color);
        end

        function toAxesMapsTheMarks(testCase)
            m = testCase.model(testCase.Competition);
            testCase.open(m, [0.1 3 0.1 4]);
            delete(testCase.Panel);
            fig = testCase.Figure;
            setappdata(fig, "window", [0.1 4 0.1 3]);
            panel = phasecont.app.OrbitPanel(uipanel(fig), ...
                Model = @() m, Params = @() m.ParameterValues, ...
                Window = @() getappdata(fig, "window"), ...
                Axes = @() getappdata(fig, "axes"), Status = @(~) [], ...
                ToAxes = @(P) P([2 1], :));
            testCase.addTeardown(@() delete(panel));
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1/(x*y)');
            testCase.push("pc-orbit-check");
            p = testCase.marks("patch");
            testCase.verifyEqual(max(p.Vertices), [3 4], AbsTol = 1e-12);
            testCase.choose("Trapping region");
            testCase.push("pc-orbit-check");
            lines = testCase.marks("line");
            box = lines(arrayfun(@(l) numel(l.XData) == 5, lines));
            testCase.verifyEqual([max(box.XData) max(box.YData)], [3 4], AbsTol = 1e-12);
        end

        function anErrorIsShownInItsOwnWords(testCase)
            testCase.open(testCase.model(testCase.Rotation), [-1 1 -1 1]);
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1');
            testCase.push("pc-orbit-check");
            testCase.type("pc-orbit-expr", '1/x');
            testCase.push("pc-orbit-check");
            want = "the Dulac function g is NaN or Inf at the sample (0, -1).";
            testCase.verifySubstring(testCase.text(), want);
            testCase.verifyEqual(getappdata(testCase.Figure, "status"), want);
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyEmpty(testCase.Panel.Result);
            testCase.type("pc-orbit-nx", 2.5);
            testCase.push("pc-orbit-check");
            testCase.verifySubstring(testCase.text(), "Grid must be two whole numbers");
        end

        function zeroDivergenceIsInconclusive(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1');
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "inconclusive"), testCase.text());
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyProofLine();
        end

        function theProofSentenceFollowsTheVerdict(testCase)
            % The text area is small: the sentence that samples are not a
            % proof stands right under the verdict and its reason, so it is
            % read without scrolling, also in an out-of-date result.
            testCase.open(testCase.model(testCase.Strogatz723));
            testCase.Panel.FastSeconds = 0;
            testCase.choose("Lyapunov");
            testCase.type("pc-orbit-expr", 'x^2+4*y^2');
            testCase.push("pc-orbit-check");
            lines = splitlines(testCase.text());
            testCase.verifyTrue(startsWith(lines(1), "holds on samples. "), lines(1));
            testCase.verifyEqual(lines(2), "Samples are not a proof.");
            testCase.Panel.refresh();
            lines = splitlines(testCase.text());
            testCase.verifyTrue(startsWith(lines(1), "Out of date"), lines(1));
            testCase.verifyTrue(startsWith(lines(2), "holds on samples. "), lines(2));
            testCase.verifyEqual(lines(3), "Samples are not a proof.");
        end

        % ---- refresh ----

        function aFastCheckIsMadeAgainByRefresh(testCase)
            m = testCase.model(["y" "mu*y-x"], "mu=1");
            testCase.open(m);
            testCase.Panel.FastSeconds = Inf;
            testCase.choose("Dulac");
            testCase.type("pc-orbit-expr", '1');
            testCase.push("pc-orbit-check");
            testCase.verifyEqual(testCase.Panel.Result.Dulac.Sign, "positive");
            setappdata(testCase.Figure, "params", -1);
            testCase.Panel.refresh();
            testCase.verifyEqual(testCase.Panel.Result.Dulac.Sign, "negative");
            testCase.verifyFalse(testCase.Panel.OutOfDate);
            testCase.verifyNumElements(testCase.marks("patch"), 1);
            testCase.verifyTrue(startsWith(testCase.text(), "holds on samples"), testCase.text());
        end

        function aSlowCheckIsMarkedOutOfDateByRefresh(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.Panel.FastSeconds = 0;
            testCase.push("pc-orbit-check");
            testCase.Panel.refresh();
            testCase.verifyTrue(testCase.Panel.OutOfDate);
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyTrue(startsWith(testCase.text(), "Out of date"), testCase.text());
            testCase.verifyProofLine();
            testCase.Panel.refresh();
            testCase.verifyEqual(count(testCase.text(), "Out of date"), 1);
            testCase.push("pc-orbit-check");
            testCase.verifyFalse(testCase.Panel.OutOfDate);
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
        end

        function changedBoxesAreNotCheckedByRefresh(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.Panel.FastSeconds = Inf;
            testCase.push("pc-orbit-check");
            testCase.type("pc-orbit-nx", 7);
            testCase.Panel.refresh();
            testCase.verifyTrue(testCase.Panel.OutOfDate);
            testCase.verifyEmpty(testCase.marks());
        end

        function removedMarksStayAwayAfterRefresh(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.Panel.FastSeconds = Inf;
            testCase.push("pc-orbit-check");
            testCase.push("pc-orbit-remove");
            testCase.Panel.refresh();
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyTrue(testCase.Panel.OutOfDate);
        end

        function refreshWithoutAResultChangesNothing(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            before = testCase.text();
            testCase.Panel.refresh();
            testCase.verifyEqual(testCase.text(), before);
            testCase.verifyFalse(testCase.Panel.OutOfDate);
        end

        function aModelThatCannotBeCheckedDisablesThePanel(testCase)
            cases = {
                "x(t+1)=y" + newline + "y(t+1)=x" + newline, "it is a map"
                "x'=-delay(x,1)+y" + newline + "y'=-x" + newline, "it has delay terms"
                "x'=y+t" + newline + "y'=-x" + newline, "it uses t"
                "x'=y" + newline + "y'=z" + newline + "z'=-x" + newline, "it has 3 variables"
                };
            testCase.open(testCase.model(testCase.Rotation));
            testCase.Panel.FastSeconds = Inf;
            testCase.push("pc-orbit-check");
            for k = 1:size(cases, 1)
                m = testCase.fromText(cases{k, 1} + "done" + newline);
                setappdata(testCase.Figure, "model", m);
                testCase.Panel.refresh();
                testCase.verifySubstring(testCase.text(), cases{k, 2});
                testCase.verifyEmpty(testCase.marks());
                testCase.verifyEmpty(testCase.Panel.Result);
                for tag = ["pc-orbit-test" "pc-orbit-expr" "pc-orbit-x0" ...
                        "pc-orbit-nx" "pc-orbit-use-window" "pc-orbit-check" ...
                        "pc-orbit-remove"]
                    testCase.verifyEqual(string(testCase.one(tag).Enable), "off", tag);
                end
            end
            % Back to a model that can be checked.
            setappdata(testCase.Figure, "model", testCase.model(testCase.Rotation));
            testCase.Panel.refresh();
            testCase.verifyEqual(string(testCase.one("pc-orbit-check").Enable), "on");
            testCase.push("pc-orbit-check");
            testCase.verifyTrue(startsWith(testCase.text(), "fails"), testCase.text());
        end

        function newVariableNamesStartAfresh(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.choose("Lyapunov");
            testCase.type("pc-orbit-expr", 'x^2');
            m = testCase.fromText("u'=v" + newline + "v'=-u" + newline + "done" + newline);
            setappdata(testCase.Figure, "model", m);
            setappdata(testCase.Figure, "window", [-7 7 -6 6]);
            testCase.Panel.refresh();
            testCase.verifyEqual(string(testCase.one("pc-orbit-expr").Value), "");
            testCase.verifyEqual(string(testCase.one("pc-orbit-expr").Placeholder), "e.g. u^2 + v^2");
            testCase.verifyEqual(testCase.one("pc-orbit-x0").Value, -7);
            labels = findobj(testCase.Figure, "Type", "uilabel");
            testCase.verifyTrue(any(string({labels.Text}) == "u from"));
        end

        % ---- robustness ----

        function aDeletedPanelDoesNotRaise(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            testCase.push("pc-orbit-check");
            check = testCase.one("pc-orbit-check");
            fcn = check.ButtonPushedFcn;
            panel = testCase.Panel;
            delete(panel);
            testCase.verifyEmpty(testCase.marks());
            testCase.verifyEmpty(findobj(testCase.Figure, "Tag", "pc-orbit-check"));
            fcn([], struct());
        end

        function aPanelWithoutAModelOrAxesDoesNotRaise(testCase)
            testCase.open(testCase.model(testCase.Rotation));
            delete(testCase.axesOf());
            testCase.push("pc-orbit-check");
            testCase.verifyEqual(testCase.Panel.Result.Gradient.Verdict, "fails");
            testCase.push("pc-orbit-remove");
            setappdata(testCase.Figure, "model", []);
            testCase.Panel.refresh();
            testCase.verifyEqual(string(testCase.one("pc-orbit-check").Enable), "off");
            testCase.verifySubstring(testCase.text(), "no model");
        end

        function aStatusCallbackThatFailsDoesNotStopTheCheck(testCase)
            m = testCase.model(testCase.Rotation);
            fig = uifigure(Visible = "off");
            testCase.addTeardown(@() delete(fig));
            ax = uiaxes(fig);
            panel = phasecont.app.OrbitPanel(uipanel(fig), Model = @() m, ...
                Params = @() m.ParameterValues, Window = @() error("a:b", "no window"), ...
                Axes = @() ax, Status = @(~) error("a:b", "no status"));
            testCase.addTeardown(@() delete(panel));
            testCase.Figure = fig;
            % No window: the region boxes are empty and the check says so.
            testCase.push("pc-orbit-check");
            testCase.verifySubstring(testCase.text(), "Region");
            testCase.push("pc-orbit-use-window");
            testCase.push("pc-orbit-remove");
        end

        function thePanelLeavesTheOlderControlPlacesFree(testCase)
            % Older tests find controls by row and column over the whole
            % window, and one looks for a single bold label.
            testCase.open(testCase.model(testCase.Rotation));
            for l = findobj(testCase.Figure, "Type", "uilabel")'
                testCase.verifyNotEqual(string(l.FontWeight), "bold");
                testCase.verifyFalse(isequal(l.Layout.Row, 3) && isequal(l.Layout.Column, 1));
                testCase.verifyNotEqual(string(l.Text), "Samples");
            end
            for d = findobj(testCase.Figure, "Type", "uidropdown")'
                testCase.verifyFalse(any(d.Layout.Row == [1 2 4]) ...
                    && isequal(d.Layout.Column, 2));
            end
        end
    end

    methods
        function verifyState(testCase, state, bits, name)
            % Each sample is exactly one of positive, negative and zero.
            sign = bitor(bitor(bits.Positive, bits.Negative), bits.Zero);
            n = bitand(state, sign);
            ok = n == bits.Positive | n == bits.Negative | n == bits.Zero;
            testCase.verifyTrue(all(ok), name);
        end
    end
end
