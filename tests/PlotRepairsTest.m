classdef PlotRepairsTest < matlab.unittest.TestCase
    % What plot(BR) and phasecont.latex.figureFromBranch draw: the solid line
    % ends at the mark of the special point, one legend entry per branch,
    % labels that do not lie on each other, a dotted line where stability was
    % not computed, and every point of a cycle of a map.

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
        function m = model(testCase, eqs, varargin)
            m = phasecont.Model.fromEquations(eqs, varargin{:});
            testCase.addTeardown(@() delete(m));
        end

        function br = hopfBranch(testCase)
            % The origin of the Hopf normal form is unstable exactly for mu > 0.
            m = testCase.model(["x' = mu*x - y - x*(x^2 + y^2)" ...
                "y' = x + mu*y - y*(x^2 + y^2)"], Params = struct(mu = -0.5), ...
                Init = struct(x = 0, y = 0));
            br = phasecont.continuation(m, [0 0], Free = "mu", ...
                Bounds = [-0.6 0.5]);
        end

        function br = foldBranch(testCase, x0, direction)
            m = testCase.model("x' = a + x^2", Params = struct(a = -1), ...
                Init = struct(x = x0));
            br = phasecont.continuation(m, x0, Free = "a", ...
                Direction = direction, MaxSteps = 100, Bounds = [-5 1]);
        end

        function ax = newAxes(testCase)
            fig = figure(Visible = "off", Position = [100 100 700 500]);
            testCase.addTeardown(@() close(fig, "force"));
            ax = axes(fig);
        end

        function [st, un] = runs(~, ax)
            st = findobj(ax, "Tag", "pc-stable");
            un = findobj(ax, "Tag", "pc-unstable");
        end
    end

    methods (Test)
        function theSolidLineEndsAtTheHopfMark(testCase)
            br = testCase.hopfBranch();
            h = br.points("H");
            testCase.assertNumElements(h, 1);
            mu = h.P(br.FreeIndex);
            testCase.verifyEqual(mu, 0, AbsTol = 1e-8);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            [st, un] = testCase.runs(ax);
            testCase.assertNumElements(st, 1);
            testCase.assertNumElements(un, 1);
            testCase.verifyEqual(max(st.XData), mu);
            testCase.verifyEqual(min(un.XData), mu);
            % The vertex at the mark is not a row of the branch.
            testCase.verifyEqual(numel(st.UserData.PhaseContRows), numel(st.XData));
            testCase.verifyEqual(st.UserData.PhaseContRows(end), NaN);
            testCase.verifyEqual(un.UserData.PhaseContRows(1), NaN);
        end

        function theSolidLineEndsAtTheFoldMarkFromBothSides(testCase)
            for x0 = [-1 1]
                br = testCase.foldBranch(x0, 1);
                lp = br.points("LP");
                testCase.assertNumElements(lp, 1);
                ax = testCase.newAxes();
                plot(br, Parent = ax);
                [st, un] = testCase.runs(ax);
                % x = -sqrt(-a) is stable and x = sqrt(-a) is not.
                testCase.verifyEqual(max([st.YData]), lp.U(1));
                testCase.verifyEqual(min([un.YData]), lp.U(1));
            end
        end

        function theLatexFigureEndsTheSolidSeriesAtTheMark(testCase)
            br = testCase.hopfBranch();
            mu = br.points("H").P(br.FreeIndex);
            fig = phasecont.latex.figureFromBranch(br);
            st = fig.Series(string({fig.Series.Class}) == "stable");
            un = fig.Series(string({fig.Series.Class}) == "unstable");
            testCase.verifyEqual(max(vertcat(st.X)), mu);
            testCase.verifyEqual(min(vertcat(un.X)), mu);
        end

        function aMarkOnARowEndsTheRunThere(testCase)
            % The special point is row 2, the last stable row by rounding:
            % the solid part ends there and no vertex is doubled.
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", "FreeIndex", 1, ...
                "Alpha", (0:3).', "U", (1:4).', "Stable", [true; true; false; false], ...
                "Specials", phasecont.Point(U = 2, P = 1, Label = "LP", Index = 2)));
            fig = phasecont.latex.figureFromBranch(br);
            testCase.verifyEqual(fig.Series(1).X, [0; 1]);
            testCase.verifyEqual(fig.Series(2).X, [1; 2; 3]);
        end

        function aCurveNamesItsTypeWithTheRightArticle(testCase)
            types = ["LPC" "NS" "LP" "H" "HOM" "PD"];
            articles = ["An" "An" "An" "An" "An" "A"];
            for k = 1:numel(types)
                br = phasecont.Branch(struct("Type", types(k), "Free", ["a" "b"]));
                want = articles(k) + " " + types(k) + " curve";
                runs = {@() phasecont.latex.figureFromBranch(br, Var = 1), ...
                    @() plot(br, Var = 1, Parent = testCase.newAxes())};
                for f = runs
                    msg = "no error";
                    try
                        f{1}();
                    catch err
                        msg = string(err.message);
                    end
                    testCase.verifySubstring(msg, want);
                end
            end
        end

        function aLegendHasOneEntryPerBranch(testCase)
            m = testCase.model("x' = a*x - x^3", Params = struct(a = -1), ...
                Init = struct(x = 0));
            brs = phasecont.continuation(m, 0, Free = "a", Bounds = [-2 2], ...
                Switch = "BP1");
            testCase.assertNumElements(brs, 2);
            ax = testCase.newAxes();
            plot(brs(1), Parent = ax);
            hold(ax, "on");
            plot(brs(2), Parent = ax);
            lg = legend(ax, "trivial", "bifurcated");
            drawnow
            testCase.verifyEqual(string(lg.String), ["trivial" "bifurcated"]);
            colors = vertcat(lg.PlotChildren.Color);
            testCase.verifyEqual(size(unique(colors, "rows"), 1), 2);
            % The longest run of a branch stands for it: both branches of this
            % pitchfork are mainly solid, also the one that starts marginal.
            styles = string({lg.PlotChildren.LineStyle});
            testCase.verifyEqual(styles(2), "-");
            delete(lg);
            lg = legend(ax);
            testCase.verifyNumElements(lg.String, 2);
        end

        function labelsAtOnePlaceDoNotLieOnEachOther(testCase)
            sp = [phasecont.Point(U = 1, P = 1, Label = "PD")
                phasecont.Point(U = 1, P = 1, Label = "LPC")
                phasecont.Point(U = 1.001, P = 1.001, Label = "NS")];
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", "FreeIndex", 1, ...
                "Alpha", (0:3).', "U", (0:3).', "Stable", true(4, 1), ...
                "Specials", sp));
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            drawnow
            tx = findobj(ax, "Tag", "pc-label");
            testCase.assertNumElements(tx, 3);
            % A text box holds blank space around its letters.
            set(tx, "Units", "pixels");
            for i = 1:3
                for j = i+1:3
                    a = tx(i).Extent;
                    b = tx(j).Extent;
                    apart = a(1) + a(3) <= b(1) + 2 || b(1) + b(3) <= a(1) + 2 ...
                        || a(2) + a(4) <= b(2) + 2 || b(2) + b(4) <= a(2) + 2;
                    testCase.verifyTrue(apart, "labels " + tx(i).String + ...
                        " and " + tx(j).String + " overlap");
                end
            end
        end

        function aLabelBesideAnotherStaysAtItsMarkUnderZoom(testCase)
            % Two special points less than a pixel apart.
            sp = [phasecont.Point(U = 1, P = 1, Label = "LP")
                phasecont.Point(U = 1.001, P = 1.001, Label = "BP")];
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", "FreeIndex", 1, ...
                "Alpha", (0:3).', "U", (0:3).', "Stable", true(4, 1), ...
                "Specials", sp));
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            drawnow
            xlim(ax, [0.95 1.05]);
            ylim(ax, [0.95 1.05]);
            marks = findobj(ax, "Tag", "pc-special");
            tx = findobj(ax, "Tag", "pc-label");
            testCase.assertNumElements(tx, 2);
            drawnow
            p = getpixelposition(ax);
            for k = 1:2
                % A few pixels from the mark, not a part of the range.
                off = (tx(k).Position(1:2) - [marks(k).XData marks(k).YData]) ...
                    .* p(3:4) / 0.1;
                testCase.verifyLessThanOrEqual(abs(off), [9 25], mat2str(off, 3));
                testCase.verifyGreaterThanOrEqual(abs(off(1)), 3, mat2str(off, 3));
            end
        end

        function aDelayCycleIsDotted(testCase)
            m = phasecont.Model.fromSource("par r=1.3,tau=1" + newline + ...
                "x'=r*x*(1-delay(x,tau))" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            eq = phasecont.continuation(m, 1, Free = "r", ...
                Roots = struct(N = 30, ReMin = -0.5), Bounds = [1.2 2.0], ...
                Direction = 1, Hmax = 0.05);
            lc = phasecont.continuation(m, eq.points("H"), Type = "LC", ...
                Free = "r", NTST = 20, NCOL = 4, Eps = 0.1, MaxSteps = 5);
            ax = testCase.newAxes();
            plot(lc, Parent = ax);
            ln = [findobj(ax, "Tag", "pc-stable"); findobj(ax, "Tag", "pc-unstable")];
            testCase.assertNumElements(ln, 2);
            for k = 1:2
                testCase.verifyEqual(string(ln(k).Tag), "pc-unstable");
                testCase.verifyEqual(string(ln(k).LineStyle), ":");
            end
            fig = phasecont.latex.figureFromBranch(lc);
            testCase.verifyEqual(string({fig.Series.Class}), ["unknown" "unknown"]);
            r = phasecont.latex.pgfplots(fig, Digits = 6);
            testCase.verifyEqual(count(string(r.Tex), "dotted"), 2);
        end

        function aDoubledBranchOfAMapDrawsBothPoints(testCase)
            m = testCase.model("x(t+1) = r*x*(1 - x)", Params = struct(r = 2.8), ...
                Init = struct(x = 0.6));
            brs = phasecont.continuation(m, 1 - 1/2.8, Free = "r", ...
                Bounds = [2.5 3.6], Switch = "PD1", Hmax = 0.05);
            testCase.assertNumElements(brs, 2);
            br = brs(2);
            testCase.assertEqual(br.Iterate, 2);
            r = 3.6;
            low = (r + 1 - sqrt((r - 3)*(r + 1))) / (2*r);
            high = (r + 1 + sqrt((r - 3)*(r + 1))) / (2*r);
            ax = testCase.newAxes();
            plot(br, Parent = ax);
            ln = [findobj(ax, "Tag", "pc-stable"); findobj(ax, "Tag", "pc-unstable")];
            y = [ln.YData];
            testCase.verifyEqual(min(y), low, AbsTol = 1e-6);
            testCase.verifyEqual(max(y), high, AbsTol = 1e-6);
            fig = phasecont.latex.figureFromBranch(br);
            y = vertcat(fig.Series.Y);
            testCase.verifyEqual(min(y), low, AbsTol = 1e-6);
            testCase.verifyEqual(max(y), high, AbsTol = 1e-6);
        end
    end
end
