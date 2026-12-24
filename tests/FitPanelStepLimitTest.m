classdef FitPanelStepLimitTest < matlab.unittest.TestCase
    % The line that the Fit panel draws takes more steps than the fit. It
    % says nothing of the step limit, as it says nothing of a stopped member.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function theFittedLineGivesNoStepWarning(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "x'=-a*x" + newline + "y'=-y" + newline + "init x=1,y=1" + ...
                newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            f = st.Fitter;
            t = (0.5:0.5:3).';
            assignin("base", "pcStepData", [t exp(-0.5 * t)]);
            testCase.addTeardown(@() evalin("base", "clear pcStepData"));
            f.setData("pcStepData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0([1 1]);
            % 99996 steps to the data times, more than 100000 for the line.
            f.setOptions("T0 = 0, Dt = 3.0002e-5, FdStep = 1e-7, FdScale = 1, " ...
                + "Tau = 1e-3, GradTol = 1e-8, StepTol = 1e-8, MaxIter = 20");
            testCase.verifyWarningFree(@() f.run());
        end
    end
end
