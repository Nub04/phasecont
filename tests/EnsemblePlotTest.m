classdef EnsemblePlotTest < matlab.unittest.TestCase
    % plot of an EnsembleResult draws it. The cases are in
    % EaseEnsemblePlotTest; this one is the plot by hand from r.Times and
    % r.States beside it.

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

    methods (Test)
        function plotDrawsWhatTheStatesHold(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=-a*x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            r = phasecont.ensemble(m, [1 2], [], [0 0.5 1], ...
                Backend = "cpu", Precision = "double", Dt = 0.1);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            h = plot(r.Times, reshape(r.States(1, :, :), numel(r.Times), []), ...
                Parent = axes(fig));
            testCase.verifyNumElements(h, 2);
            line = plot(r, Parent = axes(fig));
            Y = reshape(line.YData, 4, 2);
            testCase.verifyEqual(Y(2:3, :), reshape(r.States(1, :, :), 2, 2));
            testCase.verifyTrue(any(string(methods(r)) == "plot"));
        end
    end
end
