classdef NullclineTest < matlab.unittest.TestCase
    % Tests the nullclines and the direction field of the phase plane app
    % (SPEC 8ac and the refinement rule of SPEC 8ac-n): every drawn vertex
    % is refined by bisection on the true right-hand side, a sign change
    % through a pole or a jump is dropped, and the known limits are pinned.
    %
    % Notation. The grid has 101 nodes per axis, so a cell is h = W/100.
    % The bisection takes K = 34 steps, so the bracket of a refined vertex
    % is h * 2^-34 = 5.8e-11 h and the last midpoint is within half of
    % that of the root along its edge. For a simple root the residual |f|
    % is at most |grad f| * 2.9e-11 * h; with h <= 0.04 that is
    % <= 1.2e-12 * |grad f|. Every residual bound below is that product
    % with the largest |grad f| on the curve, rounded up to a power of ten
    % with room for the rounding of f.

    properties (Constant)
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
            % x' = 0 is y = x^3 - x. f_y = -1 and f_x = 3x^2 - 1 <= 11 on
            % the curve (|x| <= 1.52), so after the refinement
            % |y - (x^3 - x)| = |f| <= 11 * 2.9e-11 * 0.04 = 1.3e-11
            % (rounding of f is 1e-15): bound 1e-10. Before the
            % refinement the linear interpolation leaves up to
            % h^2/8 * 6 |x| = 1.8e-2 * ... about 1e-2.
            % y = x^3 - x reaches y = +-2 at |x| = 1.5214, so the vertices
            % must come within one cell of x = +-1.5214.
            % y' = 0 is the line y = 0 (f = -y is linear).
            app = testCase.open(testCase.Win2 + "x'=x^3-x-y" + newline + ...
                "y'=-y" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 2) - (V(:, 1).^3 - V(:, 1)))), 1e-10);
            testCase.verifyLessThan(min(V(:, 1)), -1.5214 + 0.04);
            testCase.verifyGreaterThan(max(V(:, 1)), 1.5214 - 0.04);
            W = testCase.verts(app, "y");
            testCase.assertNotEmpty(W);
            testCase.verifyLessThan(max(abs(W(:, 2))), 1e-10);
            testCase.verifyLessThan(min(W(:, 1)), -2 + 0.04 + 1e-9);
            testCase.verifyGreaterThan(max(W(:, 1)), 2 - 0.04 - 1e-9);
        end

        function circleNullclineClosesOnTheCircle(testCase, Window)
            % x' = x^2 + y^2 - 1, y' = -y. The zero set is the circle
            % r = 1. grad f = 2 (x, y), |grad f| = 2, so
            % |r - 1| = |f| / (r + 1) <= 2 * 2.9e-11 * 0.04 / 2 ~ 1e-12:
            % bound 1e-10. The window [-2,2] has nodes on the circle
            % (x = 1 is node 76, 1 / 0.04 = 25), the offset window
            % [-2.013, 2] has none.
            app = testCase.open(Window + "x'=x^2+y^2-1" + newline + ...
                "y'=-y" + newline + "init x=0,y=0" + newline + "done" + newline);
            [V, h] = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(hypot(V(:, 1), V(:, 2)) - 1)), 1e-10);
            p = testCase.parts(h);
            testCase.verifyNumElements(p, 1);
            testCase.verifyLessThan(norm(p{1}(1, :) - p{1}(end, :)), 1e-9);
            % The circle is covered: every quadrant has vertices.
            for q = [1 1; 1 -1; -1 1; -1 -1].'
                testCase.verifyTrue(any(sign(V(:, 1)) == q(1) & sign(V(:, 2)) == q(2)));
            end
        end

        function crossingLinesAreBothDrawn(testCase)
            % x' = x*y, y' = 1 on [-1,1]^2 with a node at the origin. The
            % zero set is both axes. On a grid edge f = x*y is linear, so
            % the refined vertex lies on an axis to 1e-11 (bound 1e-10).
            app = testCase.open(testCase.Win1 + "x'=x*y" + newline + ...
                "y'=1" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            onX = abs(V(:, 2)) <= 1e-10;
            onY = abs(V(:, 1)) <= 1e-10;
            testCase.verifyTrue(all(onX | onY));
            % Each axis is covered over at least 95 percent of 2.
            testCase.verifyGreaterThanOrEqual(range(V(onX, 1)), 1.9);
            testCase.verifyGreaterThanOrEqual(range(V(onY, 2)), 1.9);
        end

        function crossingDiagonalsAreBothDrawn(testCase)
            % x' = x^2 - y^2: the zero set is y = x and y = -x. |grad f|
            % <= 2 sqrt 2 so |f| <= 2.8 * 2.9e-11 * 0.02 < 1e-11 (bound
            % 1e-10). Each diagonal is covered over at least 95 percent
            % of its extent 2 in x.
            app = testCase.open(testCase.Win1 + "x'=x^2-y^2" + newline + ...
                "y'=1" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 1).^2 - V(:, 2).^2)), 1e-10);
            up = abs(V(:, 1) - V(:, 2)) <= 1e-9;
            dn = abs(V(:, 1) + V(:, 2)) <= 1e-9;
            testCase.verifyGreaterThanOrEqual(range(V(up, 1)), 1.9);
            testCase.verifyGreaterThanOrEqual(range(V(dn, 1)), 1.9);
        end

        function poleIsNotANullcline(testCase)
            % x' = 1/x - y, y' = -y on [-2.01,1.99]^2, h = 0.04, nodes at
            % x = -0.01 and 0.03. f(-0.01, y) = -100 - y < 0 and
            % f(0.03, y) = 33.3 - y > 0 for |y| < 2: a sign change, which
            % the linear interpolation draws as a vertical line near
            % x = 0.02. The true zero set is y = 1/x, which has |y| >= 2
            % for |x| <= 0.5 and so lies outside the window there: the
            % window has -2.01 <= y <= 1.99, hence |x| >= 1/2.01 = 0.4975
            % on the curve. On the curve |f_x| = 1/x^2 <= 4.04, so
            % |y - 1/x| = |f| <= 4.04 * 2.9e-11 * 0.04 < 1e-11 (bound 1e-10).
            app = testCase.open("@ xlo=-2.01, xhi=1.99, ylo=-2.01, yhi=1.99" + ...
                newline + "x'=1/x-y" + newline + "y'=-y" + newline + ...
                "init x=1,y=1" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyGreaterThan(min(abs(V(:, 1))), 0.49);
            testCase.verifyLessThan(max(abs(V(:, 2) - 1 ./ V(:, 1))), 1e-10);
            % Both branches of the hyperbola are there.
            testCase.verifyTrue(any(V(:, 1) > 0) && any(V(:, 1) < 0));
        end

        function shiftedPoleHasNoXNullcline(testCase)
            % x' = 1/(x - 0.003) is never 0, y' = -y vanishes on y = 0.
            % f(0) = -333.3 and f(0.02) = 58.8 on [-1,1]^2: the linear
            % interpolation drew a line at x = 0.017 for all y.
            app = testCase.open(testCase.Win1 + "x'=1/(x-0.003)" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            W = testCase.verts(app, "y");
            testCase.assertNotEmpty(W);
            testCase.verifyLessThan(max(abs(W(:, 2))), 1e-10);
        end

        function jumpHasNoXNullcline(testCase)
            % x' = heav(x - 0.505) - 0.3 is -0.3 for x < 0.505 and 0.7
            % above, never 0. The nodes 0.50 and 0.52 straddle the jump.
            app = testCase.open(testCase.Win1 + "x'=heav(x-0.505)-0.3" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            testCase.assertNotEmpty(testCase.verts(app, "y"));
        end

        function tinyClosedCurveNeedsANodeInside(testCase)
            % x' = x^2 + y^2 - 1e-4 on [-1,1]^2, h = 0.02. The zero set is
            % the circle r = 0.01, inside one cell. Window A has a node at
            % the origin where f = -1e-4, and its four neighbours at
            % distance 0.02 have f = 3e-4: four sign changes on the axes,
            % refined to x = +-0.01 and y = +-0.01 (f = x^2 - 1e-4 is 0
            % there). grad f = 0.02 so |r - 0.01| <= 0.02 * 5.8e-13 / 0.02
            % ~ 1e-12 (bound 1e-10). Window B is offset by 0.01: its nodes
            % nearest the origin, (+-0.01, +-0.01), have f = 1e-4 > 0 and
            % no sign change exists. KNOWN LIMIT: the curve is missed.
            txt = "x'=x^2+y^2-1e-4" + newline + "y'=-y" + newline + ...
                "init x=1,y=1" + newline + "done" + newline;
            app = testCase.open(testCase.Win1 + txt);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(hypot(V(:, 1), V(:, 2)) - 0.01)), 1e-10);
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
            % node, and no line. Every vertex is on the parabola.
            app = testCase.open(testCase.Win2 + "x'=(y-0.3)^2" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEmpty(testCase.verts(app, "x"));
            app = testCase.open(testCase.Win2 + "x'=(y-x^2)^2" + newline + ...
                "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline);
            [V, h] = testCase.verts(app, "x");
            testCase.verifyLessThanOrEqual(size(V, 1), 15);
            testCase.verifyLessThan(max(abs(V(:, 2) - V(:, 1).^2)), 1e-9);
            testCase.verifyTrue(all(cellfun(@(p) size(p, 1) == 1, testCase.parts(h))));
        end

        function threeStatesAreSlicedAndColoured(testCase)
            % x' = z - x, y' = x - y, z' = -z, axes x and y, slice z = 0.7.
            % x' = 0 is x = 0.7, y' = 0 is y = x, both linear, so every
            % vertex is on its line to 1e-10. They cross at (0.7, 0.7),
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
            testCase.verifyLessThan(max(abs(V(:, 1) - 0.7)), 1e-10);
            testCase.verifyLessThan(max(abs(W(:, 2) - W(:, 1))), 1e-10);
            testCase.verifyEqual(hx.Color, testCase.Orange);
            testCase.verifyEqual(hy.Color, testCase.Blue);
            app.setSlice("z", 0);
            V = testCase.verts(app, "x");
            testCase.verifyLessThan(max(abs(V(:, 1))), 1e-10);
            app.setSlice("z", 0.7);
            pt = app.findEquilibrium(0.7, 0.7);
            testCase.verifyEqual(pt.U(:), zeros(3, 1), AbsTol = 1e-8);
        end

        function morrisLecarNullclinesPassThroughTheEquilibrium(testCase)
            % Both nullclines pass through the equilibrium. Every vertex
            % of the v nullcline satisfies v' = 0 and of the w nullcline
            % w' = 0 to the bisection error: |grad| in the refined
            % direction is at most gK*|v - vK|/C = 26 for v' (w moves) and
            % |phi*winf'/tauw| <~ 1 for w'; the cell is at most 1.4 wide,
            % so |f| <= 26 * 2.9e-11 * 1.4 = 1.1e-9: bound 1e-8.
            % The equilibrium E is the Newton root of the same right-hand
            % side; the nearest vertex of each curve is within two cells
            % (scaled by the window) of it.
            text = "@ xlo=-80, xhi=60, ylo=-0.1, yhi=0.9" + newline + ...
                AppTest.MorrisLecar;
            app = testCase.open(text);
            pt = app.findEquilibrium(-20, 0.1);
            E = pt.U(:);
            testCase.verifyLessThan(norm(app.Model.rhs(E, app.Params)), 1e-8);
            for k = 1:2
                name = app.Model.Variables(k);
                V = testCase.verts(app, name);
                testCase.assertNotEmpty(V);
                F = app.Model.rhs(V.', app.Params);
                testCase.verifyLessThan(max(abs(F(k, :))), 1e-8);
                d = hypot((V(:, 1) - E(1)) / 140, (V(:, 2) - E(2)) / 1);
                testCase.verifyLessThan(min(d), 2 / 100);
            end
        end

        function rabbitsAndSheepBoundaryLinesAreDrawn(testCase)
            % x' = x(3 - x - 2y), y' = y(2 - x - y) on [0,3.5] x [0,2.5].
            % x' = 0 on the axis x = 0 (a window edge) and on the line
            % x = 3 - 2y; y' = 0 on y = 0 and on y = 2 - x. All four are
            % linear in the refined direction, so the vertices are on
            % them to 1e-10. The x = 0 and y = 0 lines lie on grid
            % columns/rows of the window boundary.
            app = testCase.open("@ xlo=0, xhi=3.5, ylo=0, yhi=2.5" + newline + ...
                "x'=x*(3-x-2*y)" + newline + "y'=y*(2-x-y)" + newline + ...
                "init x=0.1,y=0.1" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            onAxis = abs(V(:, 1)) <= 1e-10;
            onLine = abs(V(:, 1) - (3 - 2 * V(:, 2))) <= 1e-10;
            testCase.verifyTrue(all(onAxis | onLine));
            testCase.verifyTrue(any(onLine));
            testCase.verifyGreaterThanOrEqual(range(V(onLine, 2)), 0.95 * 1.5);
            % The axis x = 0 is the window boundary: record the outcome.
            testCase.verifyTrue(any(onAxis), "x = 0 on the window edge is not drawn");
            W = testCase.verts(app, "y");
            onAxis = abs(W(:, 2)) <= 1e-10;
            onLine = abs(W(:, 2) - (2 - W(:, 1))) <= 1e-10;
            testCase.verifyTrue(all(onAxis | onLine));
            testCase.verifyTrue(any(onLine));
            testCase.verifyTrue(any(onAxis), "y = 0 on the window edge is not drawn");
        end

        function mapNullclinesAreRefined(testCase)
            % The map x(t+1) = x + y^3 + 0.1, y(t+1) = y + x^2 on
            % [-1,1]^2: the x nullcline is where F_1 - x = y^3 + 0.1 = 0
            % (y = -0.1^(1/3) = -0.46416) and the y nullcline x^2 = 0 is
            % tangent (not found, known limit). grad = 3 y^2 = 0.646, so
            % |y + 0.46416| <= 0.646 ... the residual |y^3 + 0.1| <=
            % 0.646 * 5.8e-13 (bound 1e-10).
            app = testCase.open(testCase.Win1 + "x(t+1)=x+y^3+0.1" + newline + ...
                "y(t+1)=y+x^2" + newline + "init x=0,y=0" + newline + "done" + newline);
            V = testCase.verts(app, "x");
            testCase.assertNotEmpty(V);
            testCase.verifyLessThan(max(abs(V(:, 2).^3 + 0.1)), 1e-10);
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
        Window = struct("onNodes", "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline, ...
            "offset", "@ xlo=-2.013, xhi=2, ylo=-2.013, yhi=2" + newline)
    end
end
