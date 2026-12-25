classdef FunctionRepairTest < matlab.unittest.TestCase
    % Tests of the short names of MaxSteps, the warnings of phasecont.fit,
    % the merging of equilibria, delay models in ensemble, a wrong Var in
    % Branch.plot, the cobweb graph after a theme change and the bad input
    % of scanModel.

    properties (Constant)
        Line = "par a=1, b=2" + newline + "x'=-a*x+b" + newline + ...
            "init x=0" + newline + "done" + newline
    end

    properties (TestParameter)
        short = {"MaxS", "MaxSt", "MaxSte", "maxs"}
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

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function quiet(testCase, id)
            saved = warning("query", id);
            warning("off", id);
            testCase.addTeardown(@() warning(saved));
        end

        function err = errorOf(testCase, f)
            err = MException.empty;
            try
                f();
                testCase.verifyFail("no error was raised");
            catch err
            end
        end
    end

    methods (Test)
        % ---- short names of MaxSteps ----

        function aShortNameOfMaxStepsWorks(testCase, short)
            m = testCase.model(testCase.Line);
            eq = phasecont.equilibrium(m, 2);
            br = phasecont.continuation(m, eq, "Free", "a", "MaxSteps", 3);
            testCase.verifyEqual(phasecont.continuation(m, eq, "Free", "a", short, 3).Alpha, br.Alpha);
            brs = phasecont.continuationBatch({{m, eq, "Free", "a", short, 3}});
            testCase.verifyEqual(brs{1}.Alpha, br.Alpha);

            testCase.quiet("phasecont:simulate:stoppedEarly");
            tr = phasecont.simulate(m, 1, [0 10], "MaxSteps", 3);
            testCase.verifyEqual(phasecont.simulate(m, 1, [0 10], short, 3).X, tr.X);

            testCase.quiet("phasecont:ensemble:memberStopped");
            testCase.quiet("phasecont:ensemble:stepLimit");
            r = phasecont.ensemble(m, 1, [], [0 10], "Precision", "double", "Dt", 0.1, short, 3);
            testCase.verifyEqual(r.Status, "maxSteps");

            args = {"Fit", "a", "Observe", "x", "T0", 0, "Dt", 0.1, "FdStep", 1e-7, ...
                "FdScale", 1, "Tau", 1e-3, "GradTol", 1e-8, "StepTol", 1e-8, "MaxIter", 3};
            err = testCase.errorOf(@() phasecont.fit(m, 0, [], [0.5; 1], [0.7; 1.2], args{:}, short, 2));
            testCase.verifyEqual(string(err.identifier), "phasecont:fit:startFailed");
            testCase.verifySubstring(err.message, "maxSteps");
        end

        function twoNamesOfMaxStepsAreRefused(testCase)
            m = testCase.model(testCase.Line);
            eq = phasecont.equilibrium(m, 2);
            calls = {
                @(varargin) phasecont.continuation(m, eq, "Free", "a", varargin{:}), "phasecont:model:badOption"
                @(varargin) phasecont.simulate(m, 1, [0 1], varargin{:}), "phasecont:model:badOption"
                @(varargin) phasecont.ensemble(m, 1, [], [0 1], "Precision", "double", "Dt", 0.1, varargin{:}), "phasecont:ensemble:badOption"
                @(varargin) phasecont.fit(m, 0, [], 1, 1, varargin{:}), "phasecont:fit:badOption"
                };
            for k = 1:size(calls, 1)
                f = calls{k, 1};
                for pair = {["MaxSteps" "MaxS"], ["MaxSt" "MaxSte"]}
                    names = pair{1};
                    err = testCase.errorOf(@() f(names(1), 5, names(2), 7));
                    testCase.verifyEqual(string(err.identifier), calls{k, 2});
                    testCase.verifySubstring(err.message, names(1) + " and " + names(2));
                    testCase.verifySubstring(err.message, "Give only one");
                end
            end
        end

        % ---- merging equilibria ----

        function aLargeStateDoesNotMergeDistinctEquilibria(testCase)
            m = testCase.model("x'=x*(x-0.3)*(1-x)" + newline + "y'=2e6-y" + newline + "done" + newline);
            [pts, raw] = phasecont.equilibria(m, [-0.5 0.3 1.5; 3e6 3e6 3e6]);
            testCase.assertTrue(all(raw.Converged));
            testCase.assertNumElements(pts, 3);
            U = [pts.U];
            testCase.verifyEqual(U(1, :), [0 0.3 1], "AbsTol", 1e-8);
            testCase.verifyEqual(U(2, :), [2e6 2e6 2e6], "RelTol", 1e-12);
        end

        function twoPointsThatAreCloseForTheirSizeStayOne(testCase)
            m = testCase.model("x'=(x-1e6)*(x-1e6-1)" + newline + "done" + newline);
            [pts, raw] = phasecont.equilibria(m, [1e6-3 1e6+4]);
            testCase.assertTrue(all(raw.Converged));
            testCase.verifyNumElements(pts, 1);
            testCase.verifyEqual(raw.Group, [1 1]);
        end

        % ---- ensemble and delay models ----

        function anEnsembleOfADelayModelSaysWhatRunsIt(testCase)
            m = testCase.model("par a=1" + newline + "x'=-a*delay(x,1)" + newline + ...
                "init x=1" + newline + "done" + newline);
            err = testCase.errorOf(@() phasecont.ensemble(m, 1, [], [0 1], Precision = "double", Dt = 0.1));
            testCase.verifyEqual(string(err.identifier), "phasecont:engine:badArg");
            testCase.verifySubstring(err.message, "delay terms");
            testCase.verifySubstring(err.message, "phasecont.continuation");
            testCase.verifyFalse(contains(err.message, "entry is for"), err.message);
        end
    end
end
