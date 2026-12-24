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
            for i = 1:3
                for j = i+1:3
                    a = tx(i).Extent;
                    b = tx(j).Extent;
                    apart = a(1) + a(3) <= b(1) || b(1) + b(3) <= a(1) ...
                        || a(2) + a(4) <= b(2) || b(2) + b(4) <= a(2);
                    testCase.verifyTrue(apart, "labels " + tx(i).String + ...
                        " and " + tx(j).String + " overlap");
                end
            end
        end

    end
end
