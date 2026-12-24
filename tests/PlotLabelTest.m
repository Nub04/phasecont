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
        function m = fold(testCase)
            m = phasecont.Model.fromEquations("x' = a + x^2", ...
                Params = struct(a = -1), Init = struct(x = -1));
            testCase.addTeardown(@() delete(m));
        end

        function ax = newAxes(testCase)
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig, "force"));
            ax = axes(fig);
        end

        function verifyLabelsAtMarks(testCase, ax)
            marks = findobj(ax, "Tag", "pc-special");
            labels = findobj(ax, "Tag", "pc-label");
            testCase.assertNotEmpty(labels);
            testCase.assertNumElements(labels, numel(marks));
            for k = 1:numel(labels)
                testCase.verifyEqual(string(labels(k).Clipping), "on");
                testCase.verifyEqual(labels(k).Position(1:2), ...
                    [marks(k).XData marks(k).YData]);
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
