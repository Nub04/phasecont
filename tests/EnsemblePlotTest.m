classdef EnsemblePlotTest < matlab.unittest.TestCase
    % plot of an EnsembleResult says what to plot in its place.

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
        function plotSaysWhatToPlot(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=-a*x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            r = phasecont.ensemble(m, [1 2], [], [0 0.5 1], ...
                Backend = "cpu", Precision = "double", Dt = 0.1);
            for f = {@() plot(r), @() plot(r, Var = "x")}
                try
                    f{1}();
                    testCase.verifyFail("plot drew an EnsembleResult");
                catch err
                    testCase.verifyEqual(string(err.identifier), ...
                        "phasecont:ensemble:noPlot");
                    testCase.verifySubstring(string(err.message), "r.States");
                    testCase.verifySubstring(string(err.message), "r.Final");
                    testCase.verifySubstring(string(err.message), "sample times");
                end
            end
            % The line that the message gives draws one line per member.
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            h = plot(r.Times, reshape(r.States(1, :, :), numel(r.Times), []), ...
                Parent = axes(fig));
            testCase.verifyNumElements(h, 2);
            testCase.verifyFalse(any(string(methods(r)) == "plot"));
        end
    end
end
