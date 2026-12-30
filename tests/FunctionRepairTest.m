classdef FunctionRepairTest < matlab.unittest.TestCase
    % Tests of the short names of MaxSteps, the warnings of phasecont.fit,
    % the merging of equilibria, delay models in ensemble, a wrong Var in
    % Branch.plot, the cobweb graph after a theme change and the bad input
    % of scanModel.

    properties (Constant)
        Line = "par a=1, b=2" + newline + "x'=-a*x+b" + newline + ...
            "init x=0" + newline + "done" + newline
        Two = "par a=1, c=2" + newline + "x'=-a*x" + newline + "y'=-c*y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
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

        function [m, Y] = pulse(testCase, s, w, t)
            % x' = -x + 2 while the pulse from s to s + w is on, x(0) = 1.
            e = s + w;
            m = testCase.model("par a=2" + newline + "x'=-x+a*heav(t-" + compose("%.17g", s) ...
                + ")*heav(" + compose("%.17g", e) + "-t)" + newline + "init x=1" + newline ...
                + "done" + newline);
            Y = exp(-t) + 2 * (exp(-max(t - e, 0)) - exp(-max(t - s, 0)));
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

        function r = fitOf(~, m, x0, P, t, Y, names, varargin)
            r = phasecont.fit(m, x0, P, t, Y, varargin{:}, "Fit", names, "T0", 0, "FdStep", 1e-7, ...
                "FdScale", 1, "Tau", 1e-3, "GradTol", 1e-10, "StepTol", 1e-10, "MaxIter", 100);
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

        function theShorterNamesThatSimulateAndEnsembleTookStillWork(testCase)
            % MaxSteps was the only option of the two that starts with M in
            % 1.1.0, so M, Ma and Max were names of it.
            m = testCase.model(testCase.Line);
            testCase.quiet("phasecont:simulate:stoppedEarly");
            testCase.quiet("phasecont:ensemble:memberStopped");
            testCase.quiet("phasecont:ensemble:stepLimit");
            tr = phasecont.simulate(m, 1, [0 10], "MaxSteps", 3);
            for name = ["M" "m" "Ma" "Max" "MAX"]
                testCase.verifyEqual(phasecont.simulate(m, 1, [0 10], name, 3).X, tr.X);
                r = phasecont.ensemble(m, 1, [], [0 10], "Precision", "double", "Dt", 0.1, name, 3);
                testCase.verifyEqual(r.Status, "maxSteps");
            end
            testCase.verifyError(@() phasecont.simulate(m, 1, [0 1], "Max", 5, "MaxSteps", 7), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() phasecont.ensemble(m, 1, [], [0 1], "Precision", "double", ...
                "Dt", 0.1, "M", 5, "MaxS", 7), "phasecont:ensemble:badOption");
        end

        % ---- a parameter without effect ----

        function aParameterWithoutEffectIsNamed(testCase)
            m = testCase.model(testCase.Two);
            t = (0.1:0.1:3).';
            Y = exp(-t);
            for rtol = [1e-6 1e-9]
                args = {"Observe", "x", "Rtol", rtol, "Atol", rtol / 1000};
                r = testCase.verifyWarning(@() testCase.fitOf(m, [1; 1], struct(a = 1.3, c = 3.3), ...
                    t, Y, ["a" "c"], args{:}), "phasecont:fit:notIdentifiable");
                testCase.verifyNumElements(r.Warnings, 1);
                testCase.verifySubstring(r.Warnings, "do not depend on c ");
                testCase.verifyFalse(contains(r.Warnings, "combination"), r.Warnings);
                testCase.verifyEqual(r.Estimate(1), 1, "RelTol", 1e-4);
                % The same with one fitted parameter.
                r = testCase.verifyWarning(@() testCase.fitOf(m, [1; 1], struct(a = 1, c = 3.3), ...
                    t, Y * 1.01, "c", args{:}), "phasecont:fit:notIdentifiable");
                testCase.verifySubstring(r.Warnings, "do not depend on c ");
            end
        end

        function aRealParameterOfASmallStateStaysSilent(testCase)
            m = testCase.model(testCase.Two);
            t = (0.1:0.1:3).';
            for y0 = [1 1e-3]
                r = testCase.verifyWarningFree(@() testCase.fitOf(m, [1; y0], struct(a = 1.3, c = 2.5), ...
                    t, [exp(-t) y0 * exp(-2 * t)], ["a" "c"], "Observe", ["x" "y"], ...
                    "Rtol", 1e-6, "Atol", 1e-9 * y0));
                testCase.verifyEqual(r.Estimate, [1; 2], "RelTol", 1e-3);
            end
        end

        function aShortPulseIsNotCalledWithoutEffect(testCase)
            % c acts through a pulse of 1e-3 in a span of 3.
            m = testCase.model("par a=1, c=2" + newline + "x'=-a*x+c*heav(t-1)*heav(1.001-t)" + ...
                newline + "init x=1" + newline + "done" + newline);
            t = (0.1:0.1:3).';
            % The closed form of the pulse from 1 to 1.001, with a = 1 and c = 2.
            Y = exp(-t) + 2 * (exp(-max(t - 1.001, 0)) - exp(-max(t - 1, 0)));
            % The fit ends at c = 1.7 here, where the data still move it.
            testCase.quiet("phasecont:fit:inaccurate");
            r = testCase.fitOf(m, 1, struct(a = 1.3, c = 1.5), ...
                t, Y, ["a" "c"], "Observe", "x", "Rtol", 1e-9, "Atol", 1e-12);
            testCase.verifyEqual(r.Estimate(1), 1, "RelTol", 1e-2);
            testCase.verifyGreaterThan(abs(r.Estimate(2) - 2), 0.2);
            testCase.verifySubstring(strjoin(r.Warnings), "far from the best ones for c.");
            testCase.verifyFalse(contains(strjoin(r.Warnings), "do not depend"));
        end

        function aPulseThatFixedStepsStepOverIsNotCalledWithoutEffect(testCase)
            % c acts through a pulse of 2e-4 between two nodes of the
            % fixed-step run, so the data do depend on c. Whether a step of the
            % fit's solver lands in the pulse is decided by the step sizes, which
            % rounding can change from one processor to another. So the fit gives
            % c = 2, or it says that c may be far off. It never calls c without
            % effect and never gives a wrong value without a word.
            s = 1.00013;
            w = 2e-4;
            m = testCase.model("par a=1, c=2" + newline + "x'=-a*x+c*heav(t-1.00013)*heav(1.00033-t)" ...
                + newline + "init x=1" + newline + "done" + newline);
            t = (0.1:0.1:3).';
            Y = exp(-t) + 2 * (exp(-max(t - (s + w), 0)) - exp(-max(t - s, 0)));
            lastwarn("", "");
            r = testCase.fitOf(m, 1, struct(a = 1.3, c = 1.5), ...
                t, Y, ["a" "c"], "Observe", "x", "Rtol", 1e-12, "Atol", 1e-15);
            [~, id] = lastwarn;
            if isempty(r.Warnings)
                testCase.verifyEmpty(id);
                testCase.verifyEqual(r.Estimate, [1; 2], "RelTol", 1e-4);
            else
                testCase.verifyEqual(id, 'phasecont:fit:inaccurate');
                testCase.verifyNumElements(r.Warnings, 1);
                testCase.verifySubstring(r.Warnings, "may be far from the best ones for c.");
                % The warning names c only, so a is still right.
                testCase.verifyEqual(r.Estimate(1), 1, "RelTol", 1e-3);
                testCase.verifyTrue(isfinite(r.Estimate(2)));
            end
        end

        function aPulseThatLeavesTheHeightWrongIsSaid(testCase)
            % The solver sees the jump of a short pulse at one stage of a
            % step, so the fit ended far from the height, without a word.
            t = (0.1:0.1:3).';
            cases = [5e-5 1e-6; 1e-3 1e-10; 5e-5 1e-4];   % width, Rtol
            for i = 1:size(cases, 1)
                [m, Y] = testCase.pulse(1, cases(i, 1), t);
                rtol = cases(i, 2);
                fit = @(a, tol) testCase.fitOf(m, 1, struct(a = a), t, Y, "a", ...
                    "Observe", "x", "Rtol", tol, "Atol", tol * 1e-3);
                testCase.quiet("phasecont:fit:stoppedShort");
                r = testCase.verifyWarning(@() fit(1.5, rtol), "phasecont:fit:inaccurate");
                testCase.verifyGreaterThan(abs(r.Estimate - 2), 0.2, "case " + i);
                % What the warning says to do ends at the height.
                for k = 1:4
                    said = regexp(strjoin(r.Warnings), "Set Rtol = ([^ ]+) and Atol = ", ...
                        "tokens", "once");
                    if isempty(said)
                        break
                    end
                    rtol = str2double(said{1});
                    lastwarn("");
                    r = fit(r.Estimate, rtol);
                end
                testCase.verifyEmpty(r.Warnings, "case " + i);
                testCase.verifyEqual(r.Estimate, 2, "RelTol", 1e-2, "case " + i);
            end
        end

        function aPulseThatIsSteppedOverSaysToGiveDt(testCase)
            t = (0.1:0.1:3).';
            [m, Y] = testCase.pulse(1.00013, 3e-4, t);
            fit = @(varargin) testCase.fitOf(m, 1, struct(a = 1.5), t, Y, "a", "Observe", "x", varargin{:});
            err = testCase.errorOf(@() fit("Rtol", 1e-6, "Atol", 1e-9));
            testCase.verifyEqual(string(err.identifier), "phasecont:fit:unidentifiable");
            testCase.verifySubstring(err.message, "give Dt instead");
            r = testCase.verifyWarningFree(@() fit("Dt", 3e-5, "MaxSteps", 2e5));
            testCase.verifyEqual(r.Estimate, 2, "RelTol", 1e-3);
        end

        function aPulseThatDtStepsOverSaysToGiveASmallerDt(testCase)
            % With fixed steps the error said only that the data do not
            % depend on the height.
            t = (0.1:0.1:3).';
            [m, Y] = testCase.pulse(1.0537, 1e-4, t);
            fit = @(dt) testCase.fitOf(m, 1, struct(a = 1.5), t, Y, "a", "Observe", "x", ...
                "Dt", dt, "MaxSteps", 5e5);
            err = testCase.errorOf(@() fit(1e-3));
            testCase.verifyEqual(string(err.identifier), "phasecont:fit:unidentifiable");
            testCase.verifySubstring(err.message, "give a smaller Dt");
            r = fit(1e-5);
            testCase.verifyEqual(r.Estimate, 2, "RelTol", 5e-2);
        end

        function aPulseBetweenTheDataTimesThatIsSteppedOverIsSaid(testCase)
            % No step of the fit ends at the start of the pulse, so the check
            % with tighter tolerances can step over it too. The fit kept a
            % wrong height, its start value even, without a word.
            t = (0.1:0.1:3).';
            cases = [1e-4 1.5; 1e-4 3; 3e-4 1.5; 3e-4 3];   % width, start
            for i = 1:size(cases, 1)
                [m, Y] = testCase.pulse(1.0537, cases(i, 1), t);
                fit = @(varargin) testCase.fitOf(m, 1, struct(a = cases(i, 2)), t, Y, "a", ...
                    "Observe", "x", varargin{:});
                testCase.quiet("phasecont:fit:stoppedShort");
                r = testCase.verifyWarning(@() fit("Rtol", 1e-6, "Atol", 1e-9), ...
                    "phasecont:fit:inaccurate", "case " + i);
                testCase.verifyGreaterThan(abs(r.Estimate - 2), 0.2, "case " + i);
                testCase.verifySubstring(strjoin(r.Warnings), "Give Dt instead", "case " + i);
                % What the warning says to do finds the height.
                r = testCase.verifyWarningFree(@() fit("Dt", 1e-5, "MaxSteps", 5e5), "case " + i);
                testCase.verifyEqual(r.Estimate, 2, "RelTol", 5e-2, "case " + i);
            end
            % Here the fit saw the pulse and its estimate is right, but the
            % check with tighter tolerances stepped over it.
            for right = [1.0537 5e-4 1.5; 1.2345 3e-4 2.6].'    % start, width, a0
                [m, Y] = testCase.pulse(right(1), right(2), t);
                r = testCase.verifyWarningFree(@() testCase.fitOf(m, 1, struct(a = right(3)), ...
                    t, Y, "a", "Observe", "x", "Rtol", 1e-6, "Atol", 1e-9), "width " + right(2));
                testCase.verifyEqual(r.Estimate, 2, "RelTol", 1e-2, "width " + right(2));
            end
        end

        function anEarlyStopOfARightSolutionIsNotBlamedOnTheSolver(testCase)
            % The solver is accurate here: a fit that stops early because of
            % MaxIter, GradTol or StepTol must not ask for tighter tolerances.
            m = testCase.model("par a=1, c=2" + newline + "x'=-a*x+c*heav(t-1)" + newline ...
                + "init x=1" + newline + "done" + newline);
            t = (0.25:0.25:6).';
            Y = (t <= 1) .* exp(-t) + (t > 1) .* (2 + (exp(-1) - 2) * exp(-(t - 1)));
            fit = @(gradTol, stepTol, maxIter) phasecont.fit(m, 1, struct(a = 1.6, c = 1), t, Y, ...
                Fit = ["a" "c"], Observe = "x", T0 = 0, Rtol = 1e-8, Atol = 1e-11, FdStep = 1e-7, ...
                FdScale = 1, Tau = 1e-3, GradTol = gradTol, StepTol = stepTol, MaxIter = maxIter);
            for maxIter = [1 3]
                r = testCase.verifyWarningFree(@() fit(1e-8, 1e-8, maxIter), "MaxIter " + maxIter);
                testCase.verifyEqual(r.Stop, "maxIter");
            end
            for tols = [1 1e-8; 1e-8 0.01].'
                r = testCase.verifyWarning(@() fit(tols(1), tols(2), 100), ...
                    "phasecont:fit:stoppedShort", mat2str(tols.'));
                testCase.verifyFalse(contains(strjoin(r.Warnings), "far from the best ones for"), ...
                    mat2str(tols.'));
            end
        end

        function aShortTrianglePulseMadeWithMaxThatLeavesTheHeightWrongIsSaid(testCase)
            % max makes a corner, which the solver can step over as a jump.
            % The fit ended at a = 2.97 and a = 2.14 without a word.
            t = (0.1:0.1:3).';
            for w = [3e-4 1e-3]                % half width
                c = 1.0537 + w;
                m = testCase.model("par a=2" + newline + "x'=-x+a*max(0,1-abs(t-" ...
                    + compose("%.17g", c) + ")/" + compose("%.17g", w) + ")" + newline ...
                    + "init x=1" + newline + "done" + newline);
                % After the pulse; no data time is inside it.
                Y = exp(-t) + 2 * (2 * cosh(w) - 2) / w * exp(-(t - c)) .* (t > c);
                r = testCase.verifyWarning(@() testCase.fitOf(m, 1, struct(a = 3), t, Y, "a", ...
                    "Observe", "x", "Rtol", 1e-6, "Atol", 1e-9), "phasecont:fit:inaccurate", ...
                    "width " + w);
                testCase.verifyGreaterThan(abs(r.Estimate - 2), 0.1, "width " + w);
            end
        end

        function aRightFitOfAParameterFarBelowFdScaleStaysSilent(testCase)
            % The check moved k by 1e-3 of FdScale, ten times its value, so
            % its column was no derivative and the best fit of noisy data was
            % named as stopped short.
            m = testCase.model("par k=1e-4" + newline + "x'=-10000*k*x+heav(t-1)" + newline ...
                + "init x=1" + newline + "done" + newline);
            t = (0.1:0.1:6).';
            curve = @(a) (t <= 1) .* exp(-a * t) ...
                + (t > 1) .* (1 / a + (exp(-a) - 1 / a) * exp(-a * (t - 1)));
            for c = [0.05 2; 0.2 2; 0.2 3].'          % noise, seed
                rng(c(2));
                Y = curve(1) + c(1) * randn(size(t));
                best = fminbnd(@(a) sum((curve(a) - Y) .^ 2), 0.5, 2, optimset("TolX", 1e-10));
                r = testCase.verifyWarningFree(@() testCase.fitOf(m, 1, struct(k = 1.5e-4), t, Y, ...
                    "k", "Observe", "x", "Rtol", 1e-8, "Atol", 1e-11), mat2str(c.'));
                testCase.verifyEqual(r.Estimate * 1e4, best, "RelTol", 1e-4, mat2str(c.'));
            end
        end

        function aRightSwitchTimeWhoseCheckStepsOverThePulseStaysSilent(testCase)
            % The check steps over this pulse at the estimate, so its column
            % was noise and it named a right switch time. What it said to do
            % ended in an error.
            s = 1.0537;
            t = (0.1:0.1:3).';
            m = testCase.model("par s=1.05" + newline + "x'=-x+2*heav(t-s)*heav(s+0.0005-t)" ...
                + newline + "init x=1" + newline + "done" + newline);
            Y = exp(-t) + 2 * (exp(-max(t - s - 5e-4, 0)) - exp(-max(t - s, 0)));
            for rtol = [1e-7 1e-8]
                r = testCase.verifyWarningFree(@() phasecont.fit(m, 1, struct(s = 1.0536), t, Y, ...
                    Fit = "s", Observe = "x", T0 = 0, Rtol = rtol, Atol = rtol * 1e-3, FdStep = 1e-5, ...
                    FdScale = 1, Tau = 1e-3, GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100), ...
                    "Rtol " + rtol);
                testCase.verifyEqual(r.Estimate, s, "RelTol", 1e-3, "Rtol " + rtol);
            end
        end

        function goodFitsOfModelsWithASwitchStaySilent(testCase)
            t = (0.25:0.25:6).';
            switches = ["heav(t-1)", "heav(sin(2*t))", "heav(t-1)*heav(1.5-t)", ...
                "if(mod(t,2)<1)then(1)else(0)", "heav(t-1.2345)", "abs(sin(t))", "max(0,sin(t))"];
            for i = 1:numel(switches)
                m = testCase.model("par a=1, c=2" + newline + "x'=-a*x+c*" + switches(i) ...
                    + newline + "init x=1" + newline + "done" + newline);
                R = phasecont.ensemble(m, 1, m.ParameterValues, [0; t].', "Backend", "cpu", ...
                    "Precision", "double", "Rtol", 1e-12, "Atol", 1e-14);
                Y = reshape(R.States(1, end - numel(t) + 1:end, 1), [], 1);
                for noise = [0 0.01]
                    rng(i);
                    data = Y + noise * randn(size(Y));
                    for rtol = [1e-4 1e-8]
                        for start = [1.5 1.5; 1 2].'
                            testCase.verifyWarningFree(@() testCase.fitOf(m, 1, ...
                                struct(a = start(1), c = start(2)), t, data, ["a" "c"], ...
                                "Observe", "x", "Rtol", rtol, "Atol", rtol * 1e-3), ...
                                switches(i) + " noise " + noise + " rtol " + rtol);
                        end
                    end
                end
            end
        end

        function aParameterOfASmallStateThatStayedIsNamed(testCase)
            % GradTol is compared with the gradient as it is, and with Rtol
            % and Atol the column of c is noise of the large state.
            m = testCase.model(testCase.Two);
            t = (0.1:0.1:3).';
            cases = {
                [1; 1e-6], {"Dt", 0.01}, "gradient"
                [1; 1e-6], {"Rtol", 1e-9, "Atol", 1e-15}, "gradient"
                [1e6; 1e-6], {"Rtol", 1e-9, "Atol", 1e-18}, "step"
                };
            for i = 1:size(cases, 1)
                [x0, method, test] = cases{i, :};
                Y = x0.' .* exp(-t * [1 2]);
                r = testCase.verifyWarning(@() testCase.fitOf(m, x0, struct(a = 1.3, c = 2.5), ...
                    t, Y, ["a" "c"], "Observe", ["x" "y"], method{:}), ...
                    "phasecont:fit:stoppedShort", "case " + i);
                testCase.verifyEqual(r.Estimate(2), 2.5, "RelTol", 1e-2, "case " + i);
                testCase.verifySubstring(strjoin(r.Warnings), ...
                    "its " + test + " test, but the data still move c", "case " + i);
                if test == "step"
                    testCase.verifySubstring(strjoin(r.Warnings), ...
                        "If the warning stays, rescale the model and the data", "case " + i);
                end
            end
            % A smaller StepTol is enough for states 1e7 apart.
            small = [1e5; 1e-2];
            far = (0.5:0.5:3).';
            fit = @(stepTol) phasecont.fit(m, small, [1; 1], far, small.' .* exp(-far * [0.5 2]), ...
                Fit = ["a" "c"], Observe = ["x" "y"], T0 = 0, Dt = 0.01, FdStep = 1e-7, ...
                FdScale = 1, Tau = 1e-3, GradTol = 1e-8, StepTol = stepTol, MaxIter = 200);
            testCase.verifyWarning(@() fit(1e-8), "phasecont:fit:stoppedShort");
            r = testCase.verifyWarningFree(@() fit(1e-14));
            testCase.verifyEqual(r.Estimate, [0.5; 2], "RelTol", 1e-6);
            % What the warnings say works: a smaller GradTol, or a model
            % whose states are of one size.
            Y = [exp(-t) 1e-6 * exp(-2 * t)];
            r = testCase.verifyWarningFree(@() phasecont.fit(m, [1; 1e-6], struct(a = 1.3, c = 2.5), ...
                t, Y, Fit = ["a" "c"], Observe = ["x" "y"], T0 = 0, Dt = 0.01, FdStep = 1e-7, ...
                FdScale = 1, Tau = 1e-3, GradTol = 1e-30, StepTol = 1e-10, MaxIter = 100));
            testCase.verifyEqual(r.Estimate, [1; 2], "RelTol", 1e-6);
            r = testCase.verifyWarningFree(@() testCase.fitOf(m, [1; 1], struct(a = 1.3, c = 2.5), ...
                t, exp(-t * [1 2]), ["a" "c"], "Observe", ["x" "y"], "Rtol", 1e-9, "Atol", 1e-12));
            testCase.verifyEqual(r.Estimate, [1; 2], "RelTol", 1e-6);
        end

        function theWarningForParametersOfASmallSizeSaysToRescale(testCase)
            % One observed variable of size 1e-9: no tolerance reaches the
            % values, and the text spoke of the sizes of observed variables.
            S = 1e-9;
            m = testCase.model("par a=1.2, b=7e-10" + newline + "x'=-a*x+b" + newline ...
                + "init x=1e-9" + newline + "done" + newline);
            t = (0.1:0.1:3).';
            Y = 0.7 * S / 1.2 + (S - 0.7 * S / 1.2) * exp(-1.2 * t);
            r = testCase.verifyWarning(@() phasecont.fit(m, S, struct(a = 1, b = 0.3 * S), t, Y, ...
                Fit = ["a" "b"], Observe = "x", T0 = 0, Rtol = 1e-9, Atol = 1e-12 * S, FdStep = 1e-7, ...
                FdScale = [1; S], Tau = 1e-3, GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100), ...
                "phasecont:fit:stoppedShort");
            testCase.verifySubstring(strjoin(r.Warnings), "the fitted parameters are near 1");
            % What it says to do finds the values.
            n = testCase.model("par a=1.2, b=0.7" + newline + "x'=-a*x+b" + newline ...
                + "init x=1" + newline + "done" + newline);
            r = testCase.verifyWarningFree(@() testCase.fitOf(n, 1, struct(a = 1, b = 0.3), t, ...
                Y / S, ["a" "b"], "Observe", "x", "Rtol", 1e-9, "Atol", 1e-12));
            testCase.verifyEqual(r.Estimate, [1.2; 0.7], "RelTol", 1e-6);
        end

        function rightFitsOfStatesOfDifferentSizeStaySilent(testCase)
            m = testCase.model(testCase.Two);
            t = (0.1:0.1:3).';
            for x0 = [1 1; 1 1e-3; 1e4 1; 1e6 1e-6; 1e-6 1e-6].'
                Y = x0.' .* exp(-t * [1 2]);
                for method = {{"Dt", 0.01}, {"Rtol", 1e-9, "Atol", 1e-12 * min(x0)}}
                    how = method{1};
                    r = testCase.verifyWarningFree(@() testCase.fitOf(m, x0, struct(a = 1, c = 2), ...
                        t, Y, ["a" "c"], "Observe", ["x" "y"], how{:}), ...
                        mat2str(x0) + " " + how{1});
                    testCase.verifyEqual(r.Estimate, [1; 2], "RelTol", 1e-6);
                end
            end
        end

        function theFitTabSaysThatTheEstimatesMayBeFar(testCase)
            t = (0.1:0.1:3).';
            m = testCase.model("par a=1.5" + newline + "x'=-x+a*heav(t-1)*heav(1.001-t)" + ...
                newline + "init x=1" + newline + "done" + newline);
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            assignin("base", "pcPulseData", ...
                [t exp(-t) + 2 * (exp(-max(t - 1.001, 0)) - exp(-max(t - 1, 0)))]);
            testCase.addTeardown(@() evalin("base", "clear pcPulseData"));
            f = st.Fitter;
            f.setData("pcPulseData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0(1);
            f.setOptions("T0 = 0, Rtol = 1e-10, Atol = 1e-13, FdStep = 1e-7, FdScale = 1, " ...
                + "Tau = 1e-3, GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100");
            testCase.quiet("phasecont:fit:inaccurate");
            f.run();
            testCase.verifySubstring(st.Status, "The estimates may be far from the best ones");
            testCase.verifySubstring(st.Status, "press Use estimates and then Fit");
        end

        function everyStartHasTheWarningsOfAFitFromItAlone(testCase)
            % The runs of the two checks are one call for all starts.
            two = testCase.model(testCase.Two);
            product = testCase.model("par a=1, b=1" + newline + "x'=-a*b*x" + newline + ...
                "init x=1" + newline + "done" + newline);
            t = (0.1:0.1:3).';
            jobs = {two, [1; 1], exp(-t), ["a" "c"], {"Rtol", 1e-6, "Atol", 1e-9}, [1.3 1.25; 3.3 3.1], "do not depend on c "
                product, 1, exp(-0.5 * t), ["a" "b"], {"Dt", 0.01}, [100 90; 0.01 0.006], "a, b apart"};
            for k = 1:size(jobs, 1)
                [m, x0, Y, names, method, starts, text] = jobs{k, :};
                args = [{"Observe", "x"}, method];
                testCase.quiet("phasecont:fit:notIdentifiable");
                all = testCase.fitOf(m, x0, [], t, Y, names, args{:}, "Starts", starts);
                for i = 1:size(starts, 2)
                    one = testCase.fitOf(m, x0, [], t, Y, names, args{:}, "Starts", starts(:, i));
                    testCase.verifyEqual(all.Starts(i).Warnings, one.Warnings);
                    testCase.verifyEqual(all.Starts(i).Estimate, one.Estimate);
                    testCase.verifySubstring(one.Warnings, text);
                end
            end
        end

        % ---- only a combination is fixed ----

        function aProductIsNamedWhenTheFactorsDifferInSize(testCase)
            m = testCase.model("par a=1, b=1" + newline + "x'=-a*b*x" + newline + ...
                "init x=1" + newline + "done" + newline);
            for p = [100 1e6 1e-6; 0.005 1e-6 1e6]
                rate = p(1) * p(2);
                t = linspace(0.1, 2, 20).' / rate;
                for how = {{"Dt", 0.005 / rate}, {"Rtol", 1e-9, "Atol", 1e-12}}
                    r = testCase.verifyWarning(@() testCase.fitOf(m, 1, struct(a = p(1), b = 2 * p(2)), ...
                        t, exp(-rate * t), ["a" "b"], "Observe", "x", how{1}{:}), ...
                        "phasecont:fit:notIdentifiable");
                    testCase.verifySubstring(r.Warnings, "a, b apart");
                end
            end
        end

        function determinedFitsWithParametersOfVerySmallSizeStaySilent(testCase)
            % Two parameters that the data fix, one far below FdScale = 1,
            % and two that are nearly but not quite one over a short span.
            m = testCase.model("par a=1, c=1" + newline + "x'=-a*x+c" + newline + ...
                "init x=2" + newline + "done" + newline);
            for p = [1e-6 1 1; 1e-5 1 1; 2 0.01 1e-3].'
                % Columns: a, c, last data time.
                [a, c, last] = deal(p(1), p(2), p(3));
                t = linspace(last / 20, last, 20).';
                Y = c / a + (2 - c / a) * exp(-a * t);
                testCase.verifyWarningFree(@() testCase.fitOf(m, 2, struct(a = a, c = c), ...
                    t, Y, ["a" "c"], "Observe", "x", "Dt", last / 400));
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

        % ---- a wrong Var in Branch.plot ----

        function aWrongVarLeavesTheAxesAsTheyWere(testCase)
            m = testCase.model("par a=0, b=1" + newline + "x'=a+b*x-x^3" + newline + ...
                "init x=1.3" + newline + "done" + newline);
            eq = phasecont.equilibrium(m, 1.3);
            br = phasecont.continuation(m, eq, "Free", "a", "Direction", -1, "Bounds", [-1 1]);
            lp = br.Specials(string({br.Specials.Label}) == "LP");
            testCase.assertNotEmpty(lp);
            curve = phasecont.continuation(m, lp(1), "Type", "LP", "Free", ["a" "b"], "MaxSteps", 5);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            h = plot(ax, 1:3);
            old = groot().CurrentFigure;
            set(groot, "CurrentFigure", f);
            testCase.addTeardown(@() set(groot, "CurrentFigure", old));
            cases = {br, "nope", "phasecont:model:unknownVariable"
                [br br], 7, "phasecont:model:unknownVariable"
                [br curve], "x", "phasecont:model:badOption"};
            for k = 1:size(cases, 1)
                testCase.verifyError(@() plot(cases{k, 1}, Var = cases{k, 2}), cases{k, 3});
                testCase.verifyTrue(isvalid(h), "the axes were cleared");
                testCase.verifyNumElements(ax.Children, 1);
                testCase.verifyError(@() plot(cases{k, 1}, Var = cases{k, 2}, Parent = ax), cases{k, 3});
                testCase.verifyNumElements(ax.Children, 1);
            end
        end

        function aWrongVarOpensNoFigure(testCase)
            m = testCase.model(testCase.Line);
            br = phasecont.continuation(m, phasecont.equilibrium(m, 2), "Free", "a", "MaxSteps", 3);
            before = numel(findall(groot, "Type", "figure"));
            testCase.verifyError(@() plot(br, Var = "nope"), "phasecont:model:unknownVariable");
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before);
        end

        function aWrongVarOfATrajectoryLeavesTheAxesAsTheyWere(testCase)
            m = testCase.model(testCase.Two);
            tr = phasecont.simulate(m, [1; 1], [0 1]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            h = plot(ax, 1:3);
            old = groot().CurrentFigure;
            set(groot, "CurrentFigure", f);
            testCase.addTeardown(@() set(groot, "CurrentFigure", old));
            for var = {"nope", 7, ["x" "x" "y"]}
                testCase.verifyError(@() plot(tr, Var = var{1}), "phasecont:model:unknownVariable");
                testCase.verifyError(@() plot([tr tr], Var = var{1}, Parent = ax), ...
                    "phasecont:model:unknownVariable");
                testCase.assertTrue(isvalid(h), "the axes were cleared");
                testCase.verifyNumElements(ax.Children, 1);
            end
            testCase.verifyNotEmpty(plot(tr, Var = "y", Parent = ax));
        end

        % ---- the cobweb graph and the theme ----

        function theCobwebGraphFollowsALaterTheme(testCase)
            m = testCase.model("par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
                "init x=0.1" + newline + "done" + newline);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            theme(f, "light");
            drawnow;
            one = phasecont.cobweb(m, 0.1, 10, Parent = subplot(1, 2, 1, Parent = f));
            two = phasecont.cobweb(m, 0.2, 10, Parent = subplot(1, 2, 2, Parent = f));
            testCase.verifyEqual(one.Graph.Color, [0 0 0]);
            theme(f, "dark");
            drawnow;
            testCase.verifyEqual(one.Graph.Color, [1 1 1]);
            testCase.verifyEqual(two.Graph.Color, [1 1 1]);
            theme(f, "light");
            drawnow;
            testCase.verifyEqual(one.Graph.Color, [0 0 0]);
            % A color the user gave the graph stays.
            one.Graph.Color = [1 0 0];
            theme(f, "dark");
            drawnow;
            testCase.verifyEqual(one.Graph.Color, [1 0 0]);
            testCase.verifyEqual(two.Graph.Color, [1 1 1]);
            % A saved figure opens again without a warning.
            file = fullfile(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "c.fig");
            testCase.verifyWarningFree(@() savefig(f, file));
            g = testCase.verifyWarningFree(@() openfig(file, "invisible"));
            testCase.addTeardown(@() close(g));
        end

        function cobwebKeepsTheThemeCallbackOfTheFigure(testCase)
            m = testCase.model("par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
                "init x=0.1" + newline + "done" + newline);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            theme(f, "light");
            drawnow;
            f.ThemeChangedFcn = @(src, ~) set(src, "UserData", "called");
            h = phasecont.cobweb(m, 0.1, 10, Parent = axes(f));
            theme(f, "dark");
            drawnow;
            testCase.verifyEqual(h.Graph.Color, [1 1 1]);
            testCase.verifyEqual(string(f.UserData), "called");
        end

        % ---- bad input of scanModel ----

        function scanModelRefusesNoInputAndTwoInputs(testCase)
            none = "Give a file name or Text = model text.";
            both = "Give a file or Text, not both.";
            file = fullfile(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "a.ode");
            writelines("x'=-x", file);
            cases = {
                {}, none
                {""}, none
                {''}, none
                {string(missing)}, none
                {"Text", missing}, none
                {"", "Text", missing}, none
                {file, "Text", "x'=-x"}, both
                {"nofile.ode", "Text", "x'=-x"}, both
                {"s.json", "Text", "x'=-x"}, both
                {file, "Text", ""}, both
                };
            for k = 1:size(cases, 1)
                a = cases{k, 1};
                err = testCase.errorOf(@() phasecont.scanModel(a{:}));
                testCase.verifyEqual(string(err.identifier), "phasecont:scan:badInput", "case " + k);
                testCase.verifyEqual(string(err.message), cases{k, 2}, "case " + k);
            end
        end
    end
end
