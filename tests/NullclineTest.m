classdef NullclineTest < matlab.unittest.TestCase
    % Tests the nullclines and the direction field of the phase plane app
    % (the nullcline refinement bullet of the P7b list in docs/SPEC.md,
    % and Section 8z for maps): every drawn vertex is refined by bisection
    % on the true right-hand side, a sign change through a pole or a jump
    % is dropped, and the known limits are pinned.
    %
    % Notation. The grid has 101 nodes per axis, so a cell is h = W/100.
    % The bisection takes K = 34 steps. The last midpoint is an end of the
    % final bracket, whose length is h * 2^-34 = 5.8e-11 h, and the root
    % is inside that bracket, so the vertex is within E = h * 2^-34 of the
    % root along its edge. The residual is then |f| <= G * E, where G is
    % the largest |df/ds| along the edge direction at the root. Every
    % bound below is MARGIN * G * h * 2^-34 with MARGIN = 1.5, which
    % covers the rounding of f (1e-16 times the size of its terms, below
    % 1e-3 of the bound in every case here) and the gap between G and the
    % true slope on the bracket. A vertex that is a node with f = 0
    % exactly has residual 0.

    properties (Constant)
        Err34 = 2^-34
        Margin = 1.5
        Win2 = "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline
        Win1 = "@ xlo=-1, xhi=1, ylo=-1, yhi=1" + newline
        Orange = [0.85 0.33 0.10]
        Blue = [0 0.45 0.74]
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

    methods
        function app = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.showNullclines(true);
        end

        function b = bound(testCase, G, h)
            % The residual bound MARGIN * G * h * 2^-34 for a slope G along
            % the edge and a cell h.
            b = testCase.Margin * G * h * testCase.Err34;
        end

        function n = rays(testCase, app, name, p, tol)
            % The number of directions in which the nullcline of NAME
            % leaves the point P.
            [~, line] = testCase.verts(app, name);
            V = [line.XData(:) line.YData(:)];
            d = max(abs(V - p), [], 2);
            i = find(d <= tol);
            testCase.assertNotEmpty(i, "no vertex at the crossing");
            Q = [V(max(i - 1, 1), :); V(min(i + 1, size(V, 1)), :)] - p;
            Q = Q(max(abs(Q), [], 2) > tol, :);        % drops the breaks too
            a = atan2(Q(:, 2), Q(:, 1));
            n = size(uniquetol([cos(a), sin(a)], 0.03, ByRows = true, DataScale = 1), 1);
        end

        function [V, h] = verts(~, app, name)
            % The finite vertices of the nullcline of variable NAME, one
            % row each, and its line.
            h = findobj(app.Axes, "Tag", "pc-nullcline");
            names = string(arrayfun(@(g) string(g.UserData), h));
            h = h(names == name);
            V = [h.XData(:) h.YData(:)];
            V = V(all(isfinite(V), 2), :);
        end

        function p = parts(~, h)
            % The NaN-separated polylines of the line H, as a cell array.
            xy = [h.XData(:) h.YData(:)];
            brk = [0; find(isnan(xy(:, 1))); size(xy, 1) + 1];
            p = {};
            for k = 1:numel(brk) - 1
                seg = xy(brk(k)+1:brk(k+1)-1, :);
                if ~isempty(seg)
                    p{end+1} = seg; %#ok<AGROW>
                end
            end
        end
    end

    methods (Test)
        function cubicNullclineIsOnTheCurve(testCase)
            % x' = x^3 - x - y, y' = -y on [-2,2]^2, h = 0.04.
            % x' = 0 is y = x^3 - x. y = x^3 - x reaches y = +-2 at
            % |x| = 1.5214, so on the curve f_y = -1 and
            % f_x = 3x^2 - 1 <= 3 * 1.5214^2 - 1 = 5.94. The vertex
            % residual is |y - (x^3 - x)| = |f| <= 5.94 * 0.04 * 2^-34 =
            % 1.4e-11, bound 1.5 times that (2.1e-11); rounding of f is
            % 1e-15. Before the refinement the linear interpolation leaves
            % up to h^2/8 * 6 |x| = 1.8e-3 * 9.1 ~ 1e-2 at the extremes.
            % The vertices must come within one cell of x = +-1.5214.
            % y' = 0 is the line y = 0 (f = -y is linear, node row
            % y = 0, so every vertex is a node with f = 0 exactly, and
            % at most 1.5 * 0.04 * 2^-34 = 3.5e-12 in general).
            app = testCase.open(testCase.Win2 + "x'=x^3-x-y" + newline + ...
                "y'=-y" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 2) - (V(:, 1).^3 - V(:, 1)))), ...
                testCase.bound(5.94, 0.04));
            testCase.verifyLessThan(min(V(:, 1)), -1.5214 + 0.04);
            testCase.verifyGreaterThan(max(V(:, 1)), 1.5214 - 0.04);
            W = testCase.verts(app, "y");
            testCase.assertNotEmpty(W);
            testCase.verifyLessThan(max(abs(W(:, 2))), testCase.bound(1, 0.04));
            testCase.verifyLessThan(min(W(:, 1)), -2 + 0.04 + 1e-9);
            testCase.verifyGreaterThan(max(W(:, 1)), 2 - 0.04 - 1e-9);
        end

        function circleNullclineClosesOnTheCircle(testCase, Window)
            % x' = x^2 + y^2 - 1, y' = -y. The zero set is the circle
            % r = 1. Along an edge f_x = 2x or f_y = 2y, at most 2 in
            % size, so |f| <= 2 E and |r - 1| = |f| / (r + 1) <= E, with
            % E = h 2^-34 (r + 1 >= 2 on the circle up to E): 2.3e-12 for
            % h = 0.04 and 2.4e-12 for the offset window (h = 0.04013).
            % The bound is 1.5 E with the larger h. The window [-2,2] has
            % nodes on the circle (x = 1 is node 76, 1 / 0.04 = 25; those
            % vertices have f = 0 exactly), the offset window [-2.013, 2]
            % has none.
            app = testCase.open(Window + "x'=x^2+y^2-1" + newline + ...
                "y'=-y" + newline + "init x=0,y=0" + newline + "done" + newline);
            [V, h] = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(hypot(V(:, 1), V(:, 2)) - 1)), ...
                testCase.bound(1, 4.013 / 100));
            p = testCase.parts(h);
            testCase.verifyNumElements(p, 1);
            % The first and last vertex are the same edge, refined twice
            % with the same arithmetic; at worst they land in the same
            % final bracket, 2 E apart.
            testCase.verifyLessThan(norm(p{1}(1, :) - p{1}(end, :)), ...
                testCase.bound(2, 4.013 / 100));
            % The circle is covered: every quadrant has vertices.
            for q = [1 1; 1 -1; -1 1; -1 -1].'
                testCase.verifyTrue(any(sign(V(:, 1)) == q(1) & sign(V(:, 2)) == q(2)));
            end
        end

        function crossingLinesAreBothDrawn(testCase)
            % x' = x*y, y' = 1 on [-1,1]^2, h = 0.02, with a node at the
            % origin. The zero set is both axes, and both are node lines
            % (the middle node of linspace(-1, 1, 101) is 0), so every
            % vertex is a node with f = 0 exactly and the residual is 0.
            % For an edge crossing an axis f = x*y is linear with slope
            % |x| <= 1 and the vertex would be within E = 0.02 * 2^-34 =
            % 1.2e-12 of the axis: bound 1.5 E = 1.7e-12.
            app = testCase.open(testCase.Win1 + "x'=x*y" + newline + ...
                "y'=1" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            onX = abs(V(:, 2)) <= testCase.bound(1, 0.02);
            onY = abs(V(:, 1)) <= testCase.bound(1, 0.02);
            testCase.verifyTrue(all(onX | onY));
            % Each axis is covered over at least 95 percent of 2.
            testCase.verifyGreaterThanOrEqual(max(V(onX, 1)) - min(V(onX, 1)), 1.9);
            testCase.verifyGreaterThanOrEqual(max(V(onY, 2)) - min(V(onY, 2)), 1.9);
        end

        function crossingDiagonalsAreBothDrawn(testCase)
            % x' = x^2 - y^2 on [-1,1]^2, h = 0.02: the zero set is y = x
            % and y = -x. They pass through nodes (x_i = +-y_j exactly),
            % so every vertex is a node with f = 0 exactly (residual 0).
            % For an edge, f_x = 2x or f_y = -2y has size at most 2, so a
            % crossing would leave |f| <= 2 * 0.02 * 2^-34 = 2.3e-12:
            % bound 1.5 times that. Each diagonal is covered over at
            % least 95 percent of its extent 2 in x.
            app = testCase.open(testCase.Win1 + "x'=x^2-y^2" + newline + ...
                "y'=1" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 1).^2 - V(:, 2).^2)), ...
                testCase.bound(2, 0.02));
            up = abs(V(:, 1) - V(:, 2)) <= 1e-9;
            dn = abs(V(:, 1) + V(:, 2)) <= 1e-9;
            testCase.verifyGreaterThanOrEqual(max(V(up, 1)) - min(V(up, 1)), 1.9);
            testCase.verifyGreaterThanOrEqual(max(V(dn, 1)) - min(V(dn, 1)), 1.9);
        end

        function poleIsNotANullcline(testCase)
            % x' = 1/x - y, y' = -y on [-2.01,1.99]^2, h = 0.04, nodes at
            % x = -0.01 and 0.03. f(-0.01, y) = -100 - y < 0 and
            % f(0.03, y) = 33.3 - y > 0 for |y| < 2: a sign change, which
            % the linear interpolation draws as a vertical line near
            % x = 0.02. The true zero set is y = 1/x, which has |y| >= 2
            % for |x| <= 0.5 and so lies outside the window there: the
            % window has -2.01 <= y <= 1.99, hence |x| >= 1/2.01 = 0.4975
            % on the curve. On the curve |f_x| = 1/x^2 <= 1 / 0.4975^2 =
            % 4.04 and |f_y| = 1, so |y - 1/x| = |f| <= 4.04 * 0.04 *
            % 2^-34 = 9.4e-12, bound 1.5 times that (1.4e-11).
            app = testCase.open("@ xlo=-2.01, xhi=1.99, ylo=-2.01, yhi=1.99" + ...
                newline + "x'=1/x-y" + newline + "y'=-y" + newline + ...
                "init x=1,y=1" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyGreaterThan(min(abs(V(:, 1))), 0.49);
            testCase.verifyLessThan(max(abs(V(:, 2) - 1 ./ V(:, 1))), ...
                testCase.bound(4.04, 0.04));
            % Both branches of the hyperbola are there.
            testCase.verifyTrue(any(V(:, 1) > 0) && any(V(:, 1) < 0));
        end

        function shiftedPoleHasNoXNullcline(testCase)
            % x' = 1/(x - 0.003) is never 0, y' = -y vanishes on y = 0.
            % f(0) = -333.3 and f(0.02) = 58.8 on [-1,1]^2: the linear
            % interpolation drew a line at x = 0.017 for all y. The y
            % nullcline is the node row y = 0 (f = 0 exactly, residual 0);
            % an edge crossing it would leave |y| <= 0.02 * 2^-34 = 1.2e-12,
            % bound 1.5 times that.
            app = testCase.open(testCase.Win1 + "x'=1/(x-0.003)" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            W = testCase.verts(app, "y");
            testCase.assertNotEmpty(W);
            testCase.verifyLessThan(max(abs(W(:, 2))), testCase.bound(1, 0.02));
        end

        function jumpHasNoXNullcline(testCase)
            % x' = heav(x - 0.505) - 0.3 is -0.3 for x < 0.505 and 0.7
            % above, never 0. The nodes 0.50 and 0.52 straddle the jump.
            app = testCase.open(testCase.Win1 + "x'=heav(x-0.505)-0.3" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            testCase.assertNotEmpty(testCase.verts(app, "y"));
        end

        function steepSmoothRootsKeepTheirLine(testCase, Slope)
            % x' = tanh(S * (x - 0.013)), y' = -y on [-1,1]^2, h = 0.02,
            % S = 2e6, 3e6 and 1e9. The zero set is the vertical line x = 0.013,
            % which crosses the 101 rows once each (0.013 lies in the cell
            % [0, 0.02] of every row, not on a node), so the line has 101
            % vertices. On a row the edge is [0, 0.02] and f goes from
            % tanh(-0.013 S) = -1 to tanh(0.007 S) = 1 (saturated, M_0 = 1).
            % The bracket reaches the transition zone |x - 0.013| ~ 1/S =
            % 5e-7 at step k with 0.02 * 2^-k ~ 5e-7, k = 15; the last
            % window starts at step 26 with a bracket of 3e-10, inside the
            % zone (S * 3e-10 = 6e-4), where f is linear to 1e-7, so M_k
            % halves: M_34 / M_26 <= 2^-7 < 2^-6. The final residual is
            % |f| <= S * 0.02 * 2^-34 = 2.3e-6 (S = 2e6), about 2.3e-6 of
            % M_0, which is above the fixed ratio 1e-6 the old test used,
            % so that test dropped all 101 vertices. The position error is
            % h 2^-34 (bound 1.5 times that, 1.7e-12).
            app = testCase.open(testCase.Win1 + "x'=tanh(" + Slope + "*(x-0.013))" + ...
                newline + "y'=-y" + newline + "init x=0.5,y=0.5" + newline + ...
                "done" + newline);
            V = testCase.verts(app, "x");
            testCase.verifyEqual(size(V, 1), 101);
            testCase.verifyLessThan(max(abs(V(:, 1) - 0.013)), testCase.bound(1, 0.02));
            testCase.verifyEqual(numel(unique(V(:, 2))), 101);
        end

        function steepCurveKeepsEveryRow(testCase)
            % x' = tanh(1e6 x) - y on [-2,2]^2, h = 0.04. The zero set is
            % y = tanh(1e6 x): for |y| < 1 the root of row y_j is
            % x = atanh(y_j) / 1e6, between 0 and 0.04 for y_j > 0 (and the
            % mirror image), and for |y| >= 1 the curve is y = +-1 to
            % rounding. On the edge [0, 0.04] of the row y_j = 0.96 the
            % ends have f = -0.96 and 0.04 (M_0 = 0.96) and the root is at
            % x = 1.9459e-6. The last midpoint has
            % |f| = |f'| * (error) <= 1e6 * sech^2(1.9459) * 0.04 * 2^-34
            % = 1e6 * 0.078 * 2.3e-12 = 1.8e-7, which is 4.5e-6 of the
            % smaller end value 0.04 of the edge, above the old fixed
            % ratio 1e-6, so the old test dropped the rows near |y| = 1.
            % The bracket is inside the transition zone from step 16 on,
            % so M halves. All 49 rows |y_j| <= 0.96 must have a vertex at
            % (atanh(y_j) / 1e6, y_j), the x error at most 1.5 * 0.04 *
            % 2^-34 = 3.5e-12 and the y coordinate a node value.
            app = testCase.open(testCase.Win2 + "x'=tanh(1e6*x)-y" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            ys = linspace(-2, 2, 101);
            ys = ys(abs(ys) <= 0.96 + 1e-9);
            testCase.verifyNumElements(ys, 49);
            for yj = ys
                on = abs(V(:, 2) - yj) <= 1e-12;
                testCase.assertTrue(any(on), "row y = " + yj + " has no vertex");
                testCase.verifyLessThan(min(abs(V(on, 1) - atanh(yj) / 1e6)), ...
                    testCase.bound(1, 0.04), "row y = " + yj);
            end
        end

        function tangentPolesStayOut(testCase)
            % x' = tan(x) - y, y' = -y on [-2,2]^2, h = 0.04. tan has poles
            % at x = +-pi/2 = +-1.5708, between the nodes 1.56 and 1.60,
            % where f flips from +large to -large for every y: a vertical
            % line of 101 vertices at each pole before the refinement. At a
            % pole the end values of the bracket only grow, so no vertex
            % there is kept. The zero set is y = tan x, |y| <= 2, so
            % |x| <= atan 2 = 1.1071. On it f_y = -1 and f_x = 1 + y^2
            % <= 5, so |y - tan x| = |f| <= 5 * 0.04 * 2^-34 = 1.2e-11,
            % bound 1.5 times that.
            app = testCase.open(testCase.Win2 + "x'=tan(x)-y" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 2) - tan(V(:, 1)))), ...
                testCase.bound(5, 0.04));
            testCase.verifyLessThan(max(abs(V(:, 1))), atan(2) + 1e-9);
            testCase.verifyLessThan(min(V(:, 1)), -atan(2) + 0.04);
            testCase.verifyGreaterThan(max(V(:, 1)), atan(2) - 0.04);
        end

        function poleNearANodeIsDroppedBeyondTheNodeTolerance(testCase)
            % x' = 1/(x - 1e-10) - y, y' = -y on [-2,2]^2, h = 0.04. The
            % pole is 1e-10 = 2.5e-9 h from the node A at x = 0, with
            % f(A) = -1e10 - y and f(B) = 25 - y at the node B at
            % x = 0.04. contourc interpolates the zero between them at
            % h |f_B| / (|f_A| + |f_B|) = d from B, with d = 1e-10 the
            % distance of the pole to A (for c / (x - p): f_A = c / d,
            % f_B = c / (h - d), and h f_B / (f_A + f_B) = d). That is
            % 2.5e-9 cells, beyond the 1e-9 cells within which a vertex
            % counts as a node, so it is an edge vertex and the bisection
            % sees the pole. The end A has |f| = 1e10 and stays the larger
            % end until the bracket is shorter than d (step 19), then the
            % other end grows, so M never decreases and M_34 / M_26 >= 1 >
            % 2^-6. The pole is dropped for every distance of the node to
            % the pole, not only for a tiny one (the old SPEC text said a
            % node within 1e-12 h lets it through). The curve
            % y = 1/(x - 1e-10) is in the window only for |x| >= 0.5.
            app = testCase.open(testCase.Win2 + "x'=1/(x-1e-10)-y" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyGreaterThan(min(abs(V(:, 1))), 0.49);
        end

        function poleWithinTheNodeToleranceLeavesALine(testCase)
            % KNOWN LIMIT. x' = 1/(x - 1e-13) - y, y' = -y on [-2,2]^2,
            % h = 0.04. The pole is 1e-13 = 2.5e-12 h from the node A at
            % x = 0. As in the test above the interpolated vertex lies d =
            % 1e-13 = 2.5e-12 cells from the far node B at x = 0.04, which
            % is inside the 1e-9 cells that make a vertex a node. The node
            % rule keeps a node whose |f| (25 - y, at most 27) is at most
            % 1e-6 times the largest neighbour (|f_A| = 1e13), so the
            % vertex is kept at the node B (0.04, y_j) and a vertical line
            % of 101 vertices is drawn at x = 0.04 although x' has no zero
            % there. A pole is therefore drawn when its distance d to a
            % node is at most 1e-9 h (the node rule alone needs only
            % 1e-6 h).
            app = testCase.open(testCase.Win2 + "x'=1/(x-1e-13)-y" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            on = abs(V(:, 1) - 0.04) < 1e-15;
            testCase.verifyEqual(nnz(on), 101);
            % The hyperbola y = 1/x is still there, with every other
            % vertex on it.
            testCase.verifyLessThan(max(abs(V(~on, 2) - 1 ./ (V(~on, 1) - 1e-13))), ...
                testCase.bound(4.04, 0.04));
        end

        function signJumpHasNoXNullcline(testCase)
            % x' = sign(x - 0.013) is -1 below and 1 above, never 0. The
            % nodes 0 and 0.02 straddle the jump. At a jump both end
            % values stay at +-1 for all 34 steps, so M_34 / M_26 = 1 >
            % 2^-6, and the last midpoint has |f| = 1 = M_0.
            app = testCase.open(testCase.Win1 + "x'=sign(x-0.013)" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            testCase.assertNotEmpty(testCase.verts(app, "y"));
        end

        function veryNarrowTransitionLooksLikeAJump(testCase)
            % KNOWN LIMIT. x' = tanh(1e12 (x - 0.013)) is a root with a
            % transition zone of w = 1e-12. A smooth root is kept when
            % M_34 <= M_26 / 64, and with f' ~ A / w (A = 1 the size of f)
            % M_34 ~ A t L_34 / w with L_34 = 0.02 * 2^-34 = 1.2e-12 and
            % t between 1/2 and 1 (the place of the root in the final
            % bracket), so it needs w >= 64 t L_34 = 3.7e-9 h t, 3.7e-11
            % to 7.4e-11 here. w = 1e-12 is below that: M stays near 1
            % through the last window, the refinement reads a jump and no
            % vertex is drawn. (The root is kept up to S = 2e10 and lost
            % at 3e10 in this window, t between 0.5 and 0.7; at S = 1e9 it is kept, and
            % that is the third row of steepSmoothRootsKeepTheirLine.)
            app = testCase.open(testCase.Win1 + "x'=tanh(1e12*(x-0.013))" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
        end

        function rootWithAVerticalTangentIsNotKept(testCase)
            % KNOWN LIMIT. x' = sign(x - 0.013) * sqrt(|x - 0.013|) is a
            % continuous root with an infinite slope. Near the root
            % M_k = sqrt(d) with d the larger distance, so one step lowers
            % M by 2^-1/2 and eight steps by 2^-4 = 1/16, above the
            % threshold 2^-6; the residual path needs M_34 <= 1e-6 M_0,
            % but M_34 / M_0 = 2^-17 = 7.6e-6 (M_0 ~ sqrt(0.02)). Both fail,
            % so no vertex is drawn. The first refinement (fixed ratio
            % 1e-6, same M_34 / M_0) drew none either.
            app = testCase.open(testCase.Win1 + ...
                "x'=sign(x-0.013)*sqrt(abs(x-0.013))" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
        end

        function rootBelowTheRoundingOfFIsKept(testCase)
            % x' = (1e6 + x) - 1e6 - 0.37, y' = -y on [-1,1]^2, h = 0.02.
            % The sum 1e6 + x rounds once to a multiple of ulp(1e6) =
            % 2^-33 = 1.16e-10, so f has an absolute error of up to
            % 5.8e-11 while its slope is 1: M_k = 0.02 * 2^-k falls to the
            % noise (1e-10) at step 27 and stops halving, so the trend
            % test alone would drop the line. The residual rule keeps it:
            % M_34 ~ 1.2e-10 <= 1e-6 * M_0 with M_0 >= 0.01 (1e-8). The
            % sign change of the noisy f is within 5.8e-11 of x = 0.37 and
            % the bracket adds 0.02 * 2^-34 = 1.2e-12: bound 1.5 times the
            % sum, 9.1e-11.
            app = testCase.open(testCase.Win1 + "x'=(1e6+x)-1e6-0.37" + newline + ...
                "y'=-y" + newline + "init x=0.5,y=0.5" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.verifyEqual(size(V, 1), 101);
            testCase.verifyLessThan(max(abs(V(:, 1) - 0.37)), 1.5 * (5.8e-11 + 1.2e-12));
        end

        function rootFarFromZeroIsKept(testCase)
            % x' = x - 1000000.3712, y' = -y on [1e6, 1e6 + 1] x [-1,1],
            % h = 0.01 in x. The root is inside the cell [0.37, 0.38] (not
            % on a node). The spacing of doubles at 1e6 is eps(1e6) =
            % 2^-33 = 1.16e-10, so the bracket h * 2^-k stops shrinking at
            % k = 26 (0.01 * 2^-26 = 1.5e-10) and M_k stops halving there:
            % M_34 ~ eps and M_26 ~ 1.5e-10, a ratio near 1 > 2^-6, so the
            % trend test alone drops every vertex. The residual path keeps
            % them: M_34 ~ 1.2e-10 <= 1e-6 * M_0 with M_0 >= 0.005 (5e-9).
            % The 101 rows each have a vertex, within the quantization of
            % x: the root and the bracket ends are doubles, so the vertex
            % is within 2 eps of the double nearest the root plus the half
            % eps of that double (bound 4 eps = 4.6e-10).
            app = testCase.open("@ xlo=1000000, xhi=1000001, ylo=-1, yhi=1" + ...
                newline + "x'=x-1000000.3712" + newline + "y'=-y" + newline + ...
                "init x=1000000.5,y=0.5" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.verifyEqual(size(V, 1), 101);
            testCase.verifyLessThan(max(abs(V(:, 1) - 1000000.3712)), 4 * eps(1e6));
        end

        function tinyClosedCurveNeedsANodeInside(testCase)
            % x' = x^2 + y^2 - 1e-4 on [-1,1]^2, h = 0.02. The zero set is
            % the circle r = 0.01, inside one cell. Window A has a node at
            % the origin where f = -1e-4, and its four neighbours at
            % distance 0.02 have f = 3e-4: four sign changes on the axes,
            % refined to x = +-0.01 and y = +-0.01 (f = x^2 - 1e-4 is 0
            % there). On the edges |f_x| = 2|x| <= 0.02 (the root is at
            % x = 0.01), so |f| <= 0.02 * E with E = 0.02 * 2^-34 =
            % 1.2e-12 and |r - 0.01| = |f| / (r + 0.01) <= E: bound 1.5 E =
            % 1.7e-12 (the rounding of f is 1e-20). Window B is offset by 0.01: its nodes
            % nearest the origin, (+-0.01, +-0.01), have f = 1e-4 > 0 and
            % no sign change exists. KNOWN LIMIT: the curve is missed.
            txt = "x'=x^2+y^2-1e-4" + newline + "y'=-y" + newline + ...
                "init x=1,y=1" + newline + "done" + newline;
            app = testCase.open(testCase.Win1 + txt);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(hypot(V(:, 1), V(:, 2)) - 0.01)), ...
                testCase.bound(1, 0.02));
            testCase.verifyGreaterThanOrEqual(size(uniquetol(V, 1e-9, ByRows = true), 1), 4);
            app = testCase.open("@ xlo=-1.01, xhi=0.99, ylo=-1.01, yhi=0.99" + ...
                newline + txt);
            testCase.verifyEmpty(testCase.verts(app, "x"));
        end

        function tangentZerosAreNotFound(testCase)
            % KNOWN LIMIT. x' = (y - 0.3)^2 is >= 0 with zero set y = 0.3
            % and x' = (y - x^2)^2 vanishes on the parabola y = x^2, but
            % f never changes sign, so no grid edge holds a sign change.
            % 0.3 / 0.04 = 7.5, so no node lies on y = 0.3 and nothing is
            % drawn. The parabola passes through the nodes (x, y) = (0.2 j,
            % 0.04 j^2), where f is exactly 0 (0.2 = 5 * 0.04 and
            % 0.04 j^2 is a multiple of 0.04): the nodes with |y| <= 2
            % have |j| <= 7, so 15 isolated vertices at most, each at a
            % node, and no line. Every vertex is on the parabola: f = 0
            % exactly means fl(y - fl(x^2)) = 0, so |y - x^2| is 0 or, if
            % the JIT fuses the multiply, at most half an ulp of x^2 <= 4,
            % 4.4e-16: bound 1e-15.
            app = testCase.open(testCase.Win2 + "x'=(y-0.3)^2" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            app = testCase.open(testCase.Win2 + "x'=(y-x^2)^2" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            [V, h] = testCase.verts(app, "x");
            testCase.verifyLessThanOrEqual(size(V, 1), 15);
            testCase.verifyLessThan(max(abs(V(:, 2) - V(:, 1).^2)), 1e-15);
            testCase.verifyTrue(all(cellfun(@(p) size(p, 1) == 1, testCase.parts(h))));
        end

        function threeStatesAreSlicedAndColoured(testCase)
            % x' = z - x, y' = x - y, z' = -z, axes x and y, slice z = 0.7.
            % x' = 0 is x = 0.7, y' = 0 is y = x, both linear with slope 1
            % in x and y, h = 0.02, so every vertex is on its line to
            % E = 0.02 * 2^-34 = 1.2e-12 (bound 1.5 E; the nodes near
            % 0.7 carry 2e-16 of rounding, which the margin covers).
            % They cross at (0.7, 0.7),
            % not an equilibrium of the system, because z' = -0.7. With
            % z = 0 the vertical line is x = 0 and (0,0) is the
            % equilibrium. A click from the slice z = 0.7 finds (0,0,0)
            % since Newton uses all three variables.
            app = testCase.open(testCase.Win1 + "x'=z-x" + newline + "y'=x-y" + ...
                newline + "z'=-z" + newline + "init x=0,y=0,z=0.7" + newline + ...
                "done" + newline);
            [V, hx] = testCase.verts(app, "x");
            [W, hy] = testCase.verts(app, "y");
            testCase.assertNotEmpty(V);
            testCase.assertNotEmpty(W);
            testCase.verifyLessThan(max(abs(V(:, 1) - 0.7)), testCase.bound(1, 0.02));
            testCase.verifyLessThan(max(abs(W(:, 2) - W(:, 1))), testCase.bound(1, 0.02));
            testCase.verifyEqual(hx.Color, testCase.Orange);
            testCase.verifyEqual(hy.Color, testCase.Blue);
            app.setSlice("z", 0);
            V = testCase.verts(app, "x");
            testCase.verifyLessThan(max(abs(V(:, 1))), testCase.bound(1, 0.02));
            app.setSlice("z", 0.7);
            pt = app.findEquilibrium(0.7, 0.7);
            testCase.verifyEqual(pt.U(:), zeros(3, 1), AbsTol = 1e-8);
        end

        function morrisLecarNullclinesPassThroughTheEquilibrium(testCase)
            % Both nullclines pass through the equilibrium. Every vertex
            % of the v nullcline satisfies v' = 0 and of the w nullcline
            % w' = 0 to the bisection error E = G h 2^-34, with h = 1.4
            % in v and 0.01 in w.
            % v' = (I - gL (v - vL) - gK w (v - vK) - gCa minf (v - vCa)) / C:
            % along w the slope is gK |v - vK| / C = 0.4 |v + 84| <= 57.6
            % (v <= 60), so G h <= 0.576. Along v the slope is
            % |gL + gK w + gCa minf + gCa (v - vCa) minf'| / C, where the
            % sum of the first three is at most 2 + 7.2 + 4.4 = 13.6 and
            % the last is at most 4.4 * 121 * 0.5 / 18 = 14.8 (|v - vCa| sech^2
            % is largest, 121, near v = v1); they have opposite sign, so the
            % slope is at most 14.8 / 20 = 0.74 and G h <= 0.74 * 1.4 = 1.04.
            % The bound for v' is 1.5 * 1.04 * 2^-34 = 9.1e-11.
            % w' = phi (winf - w) cosh((v - v3) / 60) vanishes at winf = w,
            % so on the curve the slope along v is phi winf' cosh <=
            % 0.04 * 0.0167 * 2.1 = 1.4e-3 (cosh(82/60) = 2.1 at v = -80)
            % and G h <= 2.0e-3; along w it is phi cosh <= 0.084, G h <=
            % 8.4e-4. The bound for w' is 1.5 * 2.0e-3 * 2^-34 = 1.8e-13.
            % The rounding of f is 1e-14 for v' (terms up to 30) and
            % 1e-16 for w'.
            % The equilibrium E is the Newton root of the same right-hand
            % side; the nearest vertex of each curve is within two cells
            % (scaled by the window) of it.
            text = "@ xlo=-80, xhi=60, ylo=-0.1, yhi=0.9" + newline + ...
                AppTest.MorrisLecar;
            app = testCase.open(text);
            pt = app.findEquilibrium(-20, 0.1);
            E = pt.U(:);
            testCase.verifyLessThan(norm(app.Model.rhs(E, app.Params)), 1e-8);
            GH = [1.04 2.0e-3];
            for k = 1:2
                name = app.Model.Variables(k);
                V = testCase.verts(app, name);
                testCase.assertNotEmpty(V);
                F = app.Model.rhs(V.', app.Params);
                testCase.verifyLessThan(max(abs(F(k, :))), ...
                    testCase.bound(GH(k), 1));
                d = hypot((V(:, 1) - E(1)) / 140, (V(:, 2) - E(2)) / 1);
                testCase.verifyLessThan(min(d), 2 / 100);
            end
        end

        function rabbitsAndSheepBoundaryLinesAreDrawn(testCase)
            % x' = x(3 - x - 2y), y' = y(2 - x - y) on [0,3.5] x [0,2.5].
            % x' = 0 on the axis x = 0 (a window edge) and on the line
            % x = 3 - 2y; y' = 0 on y = 0 and on y = 2 - x. All four are
            % linear in the refined direction (x = 3 - 2y is not exactly
            % linear in f, but the bracket bounds the position), so the
            % vertices are on them to E = h 2^-34 along the edge: h_x =
            % 0.035, h_y = 0.025. For x' the line residual is |dx| <=
            % 0.035 * 2^-34 on an x edge and 2 |dy| <= 0.05 * 2^-34 on a
            % y edge (x = 3 - 2y): bound 1.5 * 0.05 * 2^-34 = 4.4e-12. For
            % y' the residual is |dx| or |dy|, at most 0.035 * 2^-34:
            % bound 1.5 * 0.035 * 2^-34 = 3.1e-12. The x = 0 and y = 0
            % lines lie on grid columns/rows of the window boundary, and
            % their vertices are nodes with f = 0 exactly.
            app = testCase.open("@ xlo=0, xhi=3.5, ylo=0, yhi=2.5" + newline + ...
                "x'=x*(3-x-2*y)" + newline + "y'=y*(2-x-y)" + newline + ...
                "init x=0.1,y=0.1" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            tolX = testCase.bound(1, 0.05);
            onAxis = abs(V(:, 1)) <= tolX;
            onLine = abs(V(:, 1) - (3 - 2 * V(:, 2))) <= tolX;
            testCase.verifyTrue(all(onAxis | onLine));
            testCase.verifyTrue(any(onLine));
            testCase.verifyGreaterThanOrEqual(max(V(onLine, 2)) - min(V(onLine, 2)), 0.95 * 1.5);
            % The axis x = 0 is the window boundary: record the outcome.
            testCase.verifyTrue(any(onAxis), "x = 0 on the window edge is not drawn");
            W = testCase.verts(app, "y");
            tolY = testCase.bound(1, 0.035);
            onAxis = abs(W(:, 2)) <= tolY;
            onLine = abs(W(:, 2) - (2 - W(:, 1))) <= tolY;
            testCase.verifyTrue(all(onAxis | onLine));
            testCase.verifyTrue(any(onLine));
            testCase.verifyTrue(any(onAxis), "y = 0 on the window edge is not drawn");
        end

        function linesThatCrossInsideACellMeetThere(testCase)
            % x' = x(3 - x - 2y) is 0 on x = 0 and on x = 3 - 2y, which cross
            % at (0, 1.5); y' = y(2 - x - y) is 0 on y = 0 and on x = 2 - y,
            % which cross at (2, 0). The functions are quadratic, so the
            % stencils give the crossing itself up to rounding, and all four
            % rays that leave it start there. The windows move the crossing
            % over its cell: near the middle, a side and a corner, where one
            % edge is cut twice and shows no sign change.
            for s = [0.003 0.011 0.019 0.027 0.035]
                lim = [-0.5 - s, 3.15, -0.5 - 0.7 * s, 2.1];
                app = testCase.open(sprintf("@ xlo=%g, xhi=%g, ylo=%g, yhi=%g", lim) + newline + ...
                    "x'=x*(3-x-2*y)" + newline + "y'=y*(2-x-y)" + newline + ...
                    "init x=0.1,y=0.1" + newline + "done" + newline);
                for c = {"x", [0 1.5]; "y", [2 0]}.'
                    testCase.verifyEqual(testCase.rays(app, c{1}, c{2}, 1e-9), 4, ...
                        sprintf("the two lines of %s do not meet at their crossing, s = %g", c{1}, s));
                end
            end
        end

        function linesThatCrossAtASmallAngleMeet(testCase)
            % (y - 0.013)(y - 0.05 x - 0.013) is 0 on two lines through
            % (0, 0.013) with an angle of 3 degrees, which stay less than a
            % cell apart for 19 cells on either side. A curved pair:
            % (y - x^2)(y - 0.02 - 2 x + x^2) at the crossing with
            % 2 x^2 - 2 x - 0.02 = 0, x = (1 - sqrt(1.04)) / 2. Both of its
            % lines pass through nodes, (0, 0) and (0, 0.02), next to it.
            app = testCase.open(testCase.Win1 + ...
                "x'=(y-0.013)*(y-0.05*x-0.013)" + newline + "y'=(y-x^2)*(y-0.02-2*x+x^2)" + newline + ...
                "init x=0.1,y=0.1" + newline + "done" + newline);
            testCase.verifyEqual(testCase.rays(app, "x", [0 0.013], 1e-9), 4);
            x = (1 - sqrt(1.04)) / 2;
            testCase.verifyEqual(testCase.rays(app, "y", [x x^2], 1e-6), 4);
        end

        function aCrossingThatOnlyTheGridSeesIsLeftOut(testCase)
            % sin(50 pi x)^2 is 0 at every node (h = 0.02), so the grid shows
            % the crossing of (x - 0.007)(y - 0.009), while the function is
            % about 0.08 there. The finer stencil refuses the candidate.
            app = testCase.open(testCase.Win1 + ...
                "x'=(x-0.007)*(y-0.009)+0.1*sin(50*pi*x)^2" + newline + "y'=y-0.5" + newline + ...
                "init x=0.1,y=0.1" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.verifyFalse(any(max(abs(V - [0.007 0.009]), [], 2) <= 1e-3));
            testCase.verifyNotEmpty(testCase.verts(app, "y"));
        end

        function linesThatPassEachOtherInsideACellStayApart(testCase)
            % (x - 0.007)(y - 0.009) = e^2 with e = 0.3 h, h = 0.02: the two
            % branches of the hyperbola pass through the cell of the
            % center and never meet. At the saddle point |f| = e^2 and both
            % curvatures are h^2, so their ratio is 0.09, far above the
            % limit 1e-3, and no vertex is added.
            app = testCase.open(testCase.Win1 + ...
                "x'=(x-0.007)*(y-0.009)-3.6e-5" + newline + "y'=y-0.5" + newline + ...
                "init x=0.1,y=0.1" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            onEdge = min(abs(V / 0.02 - round(V / 0.02)), [], 2) <= 1e-9;
            testCase.verifyTrue(all(onEdge), "a vertex inside a cell");
            f = (V(:, 1) - 0.007) .* (V(:, 2) - 0.009) - 3.6e-5;
            testCase.verifyLessThanOrEqual(max(abs(f)), testCase.bound(1.1, 0.02));
        end

        function mapNullclinesAreRefined(testCase)
            % The map x(t+1) = x + y^3 + 0.1, y(t+1) = y + x^2 on
            % [-1,1]^2: the x nullcline is where F_1 - x = y^3 + 0.1 = 0
            % (y = -0.1^(1/3) = -0.46416) and the y nullcline x^2 = 0 is
            % tangent (not found, known limit). F_1 - x does not depend on
            % x, so the vertices lie on edges in y, h = 0.02, with slope
            % 3 y^2 = 0.646. The residual |y^3 + 0.1| <= 0.646 * 0.02 *
            % 2^-34 = 7.5e-13, bound 1.5 times that (1.1e-12). F_1 - x has
            % a rounding error of 2e-16 (x + y^3 + 0.1 near 1, minus x),
            % which the margin covers.
            app = testCase.open(testCase.Win1 + "x(t+1)=x+y^3+0.1" + newline + ...
                "y(t+1)=y+x^2" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 2).^3 + 0.1)), ...
                testCase.bound(0.646, 0.02));
        end

        function fieldOnANonSquareWindowIsAlongTheField(testCase)
            % x' = y + x^3, y' = -x on [-2,2] x [-1,1] (W = 4, H = 2).
            % The data-space arrow is (U, V) = s * (fx, fy) with s > 0,
            % so U*fy - V*fx = 0 to rounding: the products are at most
            % 0.2 * 10 = 2, rounding 4e-16 (bound 1e-12). In window
            % fractions hypot(U/W, V/H) = 0.8/19 = 0.0421053 (bound 1e-12).
            m = phasecont.Model.fromSource("@ xlo=-2, xhi=2, ylo=-1, yhi=1" + ...
                newline + "x'=y+x^3" + newline + "y'=-x" + newline + ...
                "init x=1,y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.showField(true);
            h = findobj(app.Axes, "Tag", "pc-field");
            X = h.XData; Y = h.YData; U = h.UData; V = h.VData;
            fx = Y + X.^3;
            fy = -X;
            testCase.verifyLessThan(max(abs(U .* fy - V .* fx), [], "all"), 1e-12);
            testCase.verifyGreaterThanOrEqual(min(U .* fx + V .* fy, [], "all"), 0);
            testCase.verifyEqual(hypot(U / 4, V / 2), (0.8 / 19) * ones(size(U)), AbsTol = 1e-12);
        end

        function fieldHasNoArrowAtAnEquilibriumNode(testCase)
            % x' = y, y' = -x on [0,1]^2: the node (0,0) is an equilibrium
            % and gets no arrow (f = 0); every other node does.
            m = phasecont.Model.fromSource("@ xlo=0, xhi=1, ylo=0, yhi=1" + ...
                newline + "x'=y" + newline + "y'=-x" + newline + ...
                "init x=1,y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.showField(true);
            h = findobj(app.Axes, "Tag", "pc-field");
            len = hypot(h.UData, h.VData);
            testCase.verifyEqual(len(1, 1), 0);
            len(1, 1) = 1;
            testCase.verifyGreaterThan(min(len, [], "all"), 0);
        end

        function eigenvectorLinesPerType(testCase)
            % Pins the current drawing: a click on an equilibrium draws
            % two pc-eigenvector lines for a 2D saddle and none for a
            % node, a spiral, a star or a centre. A 3D saddle (x' = x,
            % y' = -y, z' = -z) draws none either.
            rows = {
                "x'=-x" + newline + "y'=-2*y", 0, "node"
                "x'=-x+y" + newline + "y'=-x-y", 0, "spiral"
                "x'=-x" + newline + "y'=-y", 0, "star"
                "x'=y" + newline + "y'=-x", 0, "center"
                "x'=x" + newline + "y'=-y", 2, "saddle"
                "x'=x" + newline + "y'=-y" + newline + "z'=-z", 0, "3D saddle"};
            for k = 1:size(rows, 1)
                ini = "init x=0.1,y=0.1";
                if contains(rows{k, 1}, "z'")
                    ini = ini + ",z=0.1";
                end
                app = testCase.open(rows{k, 1} + newline + ini + newline + "done" + newline);
                app.showNullclines(false);
                app.setClickMode("Equilibrium");
                app.findEquilibrium(0.1, 0.1);
                testCase.verifyEqual(numel(findobj(app.Axes, "Tag", "pc-eigenvector")), ...
                    rows{k, 2}, rows{k, 3});
            end
        end
    end

    properties (TestParameter)
        Slope = struct("two_e6", "2e6", "three_e6", "3e6", "one_e9", "1e9")
        Window = struct("onNodes", "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline, ...
            "offset", "@ xlo=-2.013, xhi=2, ylo=-2.013, yhi=2" + newline)
    end
end
