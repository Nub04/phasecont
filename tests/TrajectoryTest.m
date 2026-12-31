classdef TrajectoryTest < matlab.unittest.TestCase
    % Tests phasecont.simulate and phasecont.Trajectory against exact
    % solutions, the stop reasons, the argument errors and the plot tags.
    % Every test loads pckern, so the suite needs the MEX binary.

    properties (Constant)
        Rotation = "x'=y" + newline + "y'=-x" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Decay = "par a=1" + newline + "x'=-a*x" + newline + ...
            "init x=1" + newline + "done" + newline
        Forced = "x'=-x+sin(t)" + newline + "init x=0" + newline + ...
            "done" + newline
        Blow = "x'=x^2" + newline + "init x=1" + newline + "done" + newline
        % x = a is the equilibrium, so a start there moves when a changes.
        Shifted = "par a=1" + newline + "x'=a-x" + newline + ...
            "init x=1" + newline + "done" + newline
        % Decay with @ options that simulate does not read.
        DecayOpts = "par a=1" + newline + "x'=-a*x" + newline + ...
            "init x=1" + newline + "@ meth=stiff, dt=0.05, total=20" + ...
            newline + "@ xp=x" + newline + "done" + newline
    end

    properties (Constant)
        % Models of the accuracy and edge tests (hardening item B4).
        Logistic = "x'=x*(1-x)" + newline + "init x=0.01" + newline + ...
            "done" + newline
        Lotka = "par a=1,b=1,c=1,d=1" + newline + "x'=a*x-b*x*y" + ...
            newline + "y'=-c*y+d*x*y" + newline + "init x=2,y=1" + ...
            newline + "done" + newline
        % Own model of the XPPAUT cross check, written for this test.
        Vdp = "par mu=1" + newline + "x'=y" + newline + ...
            "y'=mu*(1-x^2)*y-x" + newline + "init x=2,y=0" + newline + ...
            "done" + newline
        Growth = "x'=x" + newline + "init x=1" + newline + "done" + newline
        AuxInverse = "x'=-x" + newline + "aux w=1/x" + newline + ...
            "only t,x,w" + newline + "init x=0" + newline + "done" + newline
        % Three-unit ring with a 601-point table for the hill function.
        RingTable = "table hill % 601 0 8 6/(1+t^4)" + newline + ...
            "x1'=-x1+hill(x3)" + newline + "x2'=-x2+hill(x1)" + newline + ...
            "x3'=-x3+hill(x2)" + newline + "init x1=0.5,x2=1.5,x3=3" + ...
            newline + "done" + newline
    end

    properties
        Dir
    end

    properties (TestParameter)
        Evaluator = {"jit", "fallback"}
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods
        function m = model(testCase, text, ev)
            if nargin < 3
                ev = "jit";
            end
            m = phasecont.Model.fromSource(text, Evaluator = ev);
            testCase.addTeardown(@() delete(m));
        end
    end

    methods (Test)
        function rotationMatchesTheExactSolution(testCase, Evaluator)
            m = testCase.model(testCase.Rotation, Evaluator);
            tr = phasecont.simulate(m, [1 0], [0 10]);
            testCase.verifyEqual(tr.Stop, "End");
            testCase.verifyEqual(tr.T(1), 0);
            testCase.verifyEqual(tr.T(end), 10);
            testCase.verifyTrue(issorted(tr.T, "strictascend"));
            testCase.verifyEqual(size(tr.X, 2), 2);
            testCase.verifyEqual(size(tr.X, 1), numel(tr.T));
            exact = [cos(tr.T), -sin(tr.T)];
            testCase.verifyLessThan(max(abs(tr.X - exact), [], "all"), 1e-6);
            testCase.verifyEqual(tr.X0, [1; 0]);
            testCase.verifyEqual(tr.TSpan, [0 10]);
            testCase.verifyEqual(tr.Model, m);
        end

        function backwardIntegrationReturnsToTheStart(testCase)
            m = testCase.model(testCase.Rotation);
            fwd = phasecont.simulate(m, [1 0], [0 5]);
            back = phasecont.simulate(m, fwd.X(end, :), [5 0]);
            testCase.verifyEqual(back.Stop, "End");
            testCase.verifyEqual(back.T(1), 5);
            testCase.verifyEqual(back.T(end), 0);
            testCase.verifyTrue(issorted(back.T, "strictdescend"));
            testCase.verifyLessThan(norm(back.X(end, :) - [1 0]), 1e-6);
        end

        function aForcedModelSeesTheTime(testCase)
            m = testCase.model(testCase.Forced);
            testCase.verifyFalse(m.Autonomous);
            tr = phasecont.simulate(m, 0, [0 8]);
            exact = (sin(tr.T) - cos(tr.T) + exp(-tr.T)) / 2;
            testCase.verifyLessThan(max(abs(tr.X - exact)), 1e-6);
        end

        function aTimeShiftedStartSeesTheShiftedTime(testCase)
            m = testCase.model(testCase.Forced);
            x0 = (sin(3) - cos(3) + exp(-3)) / 2;
            tr = phasecont.simulate(m, x0, [3 9]);
            exact = (sin(tr.T) - cos(tr.T) + exp(-tr.T)) / 2;
            testCase.verifyLessThan(max(abs(tr.X - exact)), 1e-6);
        end

        function paramsOverrideTheModelValues(testCase)
            m = testCase.model(testCase.Decay);
            tr = phasecont.simulate(m, 1, [0 1], Params = struct("a", 2));
            testCase.verifyEqual(tr.P, 2);
            testCase.verifyEqual(tr.X(end), exp(-2), AbsTol = 1e-7);
            tr = phasecont.simulate(m, 1, [0 1], Params = 3);
            testCase.verifyEqual(tr.X(end), exp(-3), AbsTol = 1e-7);
            tr = phasecont.simulate(m, 1, [0 1]);
            testCase.verifyEqual(tr.P, 1);
        end

        function aPointStartsTheRunWithItsParameters(testCase)
            m = testCase.model(testCase.Decay);
            eq = phasecont.equilibrium(m, 0.5, Params = struct("a", 2));
            tr = phasecont.simulate(m, eq, [0 1]);
            testCase.verifyEqual(tr.P, 2);
            testCase.verifyEqual(tr.X0, eq.U);
            tr = phasecont.simulate(m, eq, [0 1], Params = struct("a", 4));
            testCase.verifyEqual(tr.P, 4);
        end

        function tolerancesControlTheError(testCase)
            m = testCase.model(testCase.Rotation);
            loose = phasecont.simulate(m, [1 0], [0 10], RelTol = 1e-4, AbsTol = 1e-6);
            tight = phasecont.simulate(m, [1 0], [0 10], RelTol = 1e-10, AbsTol = 1e-12);
            errLoose = abs(loose.X(end, 1) - cos(10));
            errTight = abs(tight.X(end, 1) - cos(10));
            testCase.verifyLessThan(errTight, errLoose);
            testCase.verifyLessThan(numel(loose.T), numel(tight.T));
        end

        function hmaxCapsTheStepLength(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 1], Hmax = 0.01);
            testCase.verifyLessThanOrEqual(max(diff(tr.T)), 0.01 * (1 + 1e-12));
            free = phasecont.simulate(m, [1 0], [0 1], Hmax = Inf);
            testCase.verifyLessThan(numel(free.T), numel(tr.T));
        end

        function maxStepsStopsAndWarns(testCase)
            m = testCase.model(testCase.Rotation);
            tr = testCase.verifyWarning( ...
                @() phasecont.simulate(m, [1 0], [0 100], MaxSteps = 5), ...
                "phasecont:simulate:stoppedEarly");
            testCase.verifyEqual(tr.Stop, "MaxSteps");
            testCase.verifyLessThan(tr.T(end), 100);
            testCase.verifyLessThanOrEqual(numel(tr.T), 6);
        end

        function aBlowUpStopsAtTheSingularity(testCase)
            m = testCase.model(testCase.Blow);
            tr = testCase.verifyWarning( ...
                @() phasecont.simulate(m, 1, [0 2]), ...
                "phasecont:simulate:stoppedEarly");
            testCase.verifyTrue(any(tr.Stop == ["Error" "StepTooSmall"]), tr.Stop);
            testCase.verifyEqual(tr.T(end), 1, AbsTol = 1e-6);
        end

        function theRecordHoldsTheRun(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 2], MaxSteps = 1000, Hmax = 0.5);
            rec = tr.Record;
            testCase.verifyEqual(rec.Kind, "simulate");
            testCase.verifyEqual(rec.Type, "IVP");
            testCase.verifyEqual(rec.U0, [1; 0]);
            testCase.verifyEqual(rec.ModelSha, m.SourceSha256);
            testCase.verifyEqual(rec.Stride, 3);
            testCase.verifyEqual(rec.Points{1}, [tr.T, tr.X].');
            problem = jsondecode(rec.Problem);
            testCase.verifyEqual(problem.type, 'IVP');
            testCase.verifyEqual(problem.tspan, [0; 2]);
            testCase.verifyEqual(problem.options.max_steps, 1000);
            testCase.verifyEqual(problem.options.hmax, 0.5);
            testCase.verifyFalse(isfield(problem.options, "rtol"));
        end

        function plotDrawsThePhasePlaneByDefault(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 6]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            h = plot(tr, Parent = ax);
            line = findobj(ax, "Tag", "pc-trajectory");
            testCase.verifyNumElements(line, 1);
            testCase.verifyEqual(line.XData(:), tr.X(:, 1));
            testCase.verifyEqual(line.YData(:), tr.X(:, 2));
            start = findobj(ax, "Tag", "pc-start");
            testCase.verifyNumElements(start, 1);
            testCase.verifyEqual([start.XData start.YData], [1 0]);
            testCase.verifyNumElements(h, 2);
            testCase.verifyEqual(string(ax.XLabel.String), "x");
            testCase.verifyEqual(string(ax.YLabel.String), "y");
        end

        function plotCanDrawOneVariableAgainstTime(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 6]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            plot(tr, Var = "y", Parent = ax);
            line = findobj(ax, "Tag", "pc-trajectory");
            testCase.verifyEqual(line.XData(:), tr.T);
            testCase.verifyEqual(line.YData(:), tr.X(:, 2));
            testCase.verifyEqual(string(ax.XLabel.String), "t");
            testCase.verifyEqual(string(ax.YLabel.String), "y");
            plot(tr, Var = [2 1], Parent = ax);
            lines = findobj(ax, "Tag", "pc-trajectory");
            testCase.verifyNumElements(lines, 2);
        end

        function aOneVariableModelPlotsAgainstTime(testCase)
            m = testCase.model(testCase.Decay);
            tr = phasecont.simulate(m, 1, [0 2]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            plot(tr, Parent = ax);
            line = findobj(ax, "Tag", "pc-trajectory");
            testCase.verifyEqual(line.XData(:), tr.T);
            testCase.verifyEqual(string(ax.XLabel.String), "t");
        end

        function plotRespectsHoldAndAnArrayOfTrajectories(testCase)
            m = testCase.model(testCase.Rotation);
            a = phasecont.simulate(m, [1 0], [0 3]);
            b = phasecont.simulate(m, [0.5 0], [0 3]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            plot([a b], Parent = ax);
            testCase.verifyNumElements(findobj(ax, "Tag", "pc-trajectory"), 2);
            testCase.verifyNotEqual( ...
                findobj(ax, "Tag", "pc-start", "-and", "Type", "line").Color, ...
                [0 0 0]);
            testCase.verifyFalse(ishold(ax));
        end

        function eachPlotTakesTheNextColor(testCase)
            % plot moves the color order index on for every line, also for
            % a line with a given Color, so Trajectory.plot puts the index
            % back to one past its own color.
            m = testCase.model(testCase.Rotation);
            a = phasecont.simulate(m, [1 0], [0 3]);
            b = phasecont.simulate(m, [0.5 0], [0 3]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            hold(ax, "on");
            ha = plot(a, Parent = ax);
            hb = plot(b, Parent = ax);
            testCase.verifyEqual(ha(1).Color, ax.ColorOrder(1, :));
            testCase.verifyEqual(ha(2).Color, ax.ColorOrder(1, :));
            testCase.verifyEqual(hb(1).Color, ax.ColorOrder(2, :));
            testCase.verifyEqual(ax.ColorOrderIndex, 3);
        end

        function plotDrawsAThreeDLineForThreeNames(testCase)
            m = testCase.model("x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" ...
                + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            tr = phasecont.simulate(m, [1 2 3], [0 2]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            h = plot(tr, Var = ["x" "y" "z"], Parent = ax);
            testCase.verifyNumElements(h, 2);
            line = findobj(ax, "Tag", "pc-trajectory");
            testCase.assertNumElements(line, 1);
            testCase.verifyEqual(line.XData(:), tr.X(:, 1));
            testCase.verifyEqual(line.YData(:), tr.X(:, 2));
            testCase.verifyEqual(line.ZData(:), tr.X(:, 3));
            start = findobj(ax, "Tag", "pc-start");
            testCase.assertNumElements(start, 1);
            testCase.verifyEqual([start.XData start.YData start.ZData], [1 2 3]);
            testCase.verifyEqual(string([ax.XLabel.String ax.YLabel.String ax.ZLabel.String]), "xyz");
            testCase.verifyEqual(ax.View, [-37.5 30]);
            % Indices work too, and the order picks the axes.
            delete(h);
            h = plot(tr, Var = [3 1 2], Parent = ax);
            line = findobj(ax, "Tag", "pc-trajectory");
            testCase.verifyEqual(line.XData(:), tr.X(:, 3));
            testCase.verifyEqual(line.ZData(:), tr.X(:, 2));
        end

        function plotRejectsThreeNamesThatAreNotThreeVariables(testCase)
            m = testCase.model("x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" ...
                + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            tr = phasecont.simulate(m, [1 2 3], [0 1]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            testCase.verifyError(@() plot(tr, Var = ["x" "y" "x"], Parent = ax), ...
                "phasecont:model:unknownVariable");
            testCase.verifyError(@() plot(tr, Var = ["x" "y" "z" "x"], Parent = ax), ...
                "phasecont:model:unknownVariable");
        end

        function plotRejectsAnUnknownVariable(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 1]);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            testCase.verifyError(@() plot(tr, Var = "z", Parent = ax), ...
                "phasecont:model:unknownVariable");
            testCase.verifyError(@() plot(tr, Var = 3, Parent = ax), ...
                "phasecont:model:unknownVariable");
            testCase.verifyError(@() plot(tr, Var = [1 2 1], Parent = ax), ...
                "phasecont:model:unknownVariable");
        end

        function aTrajectoryOutlivesItsModel(testCase)
            m = phasecont.Model.fromSource(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 1]);
            delete(m);
            testCase.verifyNotEmpty(tr.X);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            ax = axes(f);
            plot(tr, Parent = ax);
            testCase.verifyEqual(string(ax.XLabel.String), "x");
        end

        function badArgumentsRaiseNamedErrors(testCase)
            m = testCase.model(testCase.Rotation);
            bad = @(varargin) phasecont.simulate(m, varargin{:});
            testCase.verifyError(@() bad([1 0], [0 0]), "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], [0 Inf]), "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], 5), "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], [0 1 2]), "phasecont:model:badOption");
            testCase.verifyError(@() bad(1, [0 1]), "phasecont:model:badStart");
            testCase.verifyError(@() bad([1 NaN], [0 1]), "phasecont:model:badStart");
            testCase.verifyError(@() bad("x", [0 1]), "phasecont:model:badStart");
            testCase.verifyError(@() bad([1 0], [0 1], RelTol = 0), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], [0 1], AbsTol = -1), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], [0 1], MaxSteps = 2.5), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], [0 1], Hmax = NaN), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() bad([1 0], [0 1], Hmax = 0), ...
                "phasecont:model:badOption");
        end

        function atOptionsAreNamedInOneWarning(testCase)
            m = testCase.model(testCase.DecayOpts);
            testCase.verifyWarning(@() phasecont.simulate(m, 1, [0 1]), ...
                "phasecont:simulate:ignoredOption");
            m2 = testCase.model(testCase.DecayOpts);
            lastwarn("");
            [~] = evalc("phasecont.simulate(m2, 1, [0 1]);");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), "phasecont:simulate:ignoredOption");
            for name = ["meth" "dt" "total" "xp"]
                testCase.verifySubstring(string(msg), name);
            end
        end

        function aPrefixedOptionIsNamedInTheWarning(testCase)
            % XPPAUT reads totalx as total and dtx as dt (probes
            % opt-prefix-*). simulate ignores both and names each key as
            % the file spells it.
            m = testCase.model("x'=-x" + newline + "init x=1" + newline + ...
                "@ totalx=5, dtx=0.1" + newline + "done" + newline);
            lastwarn("");
            [~] = evalc("phasecont.simulate(m, 1, [0 1]);");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), "phasecont:simulate:ignoredOption");
            testCase.verifySubstring(string(msg), "totalx");
            testCase.verifySubstring(string(msg), "dtx");
        end

        function theOptionWarningComesOncePerModel(testCase)
            m = testCase.model(testCase.DecayOpts);
            testCase.verifyWarning(@() phasecont.simulate(m, 1, [0 1]), ...
                "phasecont:simulate:ignoredOption");
            testCase.verifyWarningFree(@() phasecont.simulate(m, 1, [0 2]));
        end

        function atOptionsDoNotChangeTheResult(testCase)
            plain = testCase.model(testCase.Decay);
            opts = testCase.model(testCase.DecayOpts);
            a = phasecont.simulate(plain, 1, [0 3]);
            b = testCase.verifyWarning(@() phasecont.simulate(opts, 1, [0 3]), ...
                "phasecont:simulate:ignoredOption");
            testCase.verifyEqual(b.T, a.T);
            testCase.verifyEqual(b.X, a.X);
        end

        function aModelWithoutOptionsSimulatesQuietly(testCase)
            m = testCase.model(testCase.Decay);
            testCase.verifyWarningFree(@() phasecont.simulate(m, 1, [0 1]));
        end

        function aSilencedOptionWarningIsNotUsedUp(testCase)
            m = testCase.model(testCase.DecayOpts);
            s = warning("off", "phasecont:simulate:ignoredOption");
            restore = onCleanup(@() warning(s));
            testCase.verifyWarningFree(@() phasecont.simulate(m, 1, [0 1]));
            warning(s);
            testCase.verifyWarning(@() phasecont.simulate(m, 1, [0 1]), ...
                "phasecont:simulate:ignoredOption");
            clear restore
        end

        function aPointOfAnotherModelIsRefused(testCase)
            a = testCase.model(testCase.Decay);
            eq = phasecont.equilibrium(a, 0.5);
            % Another right-hand side, parameter name or variable name, each
            % with as many states and parameters as Decay.
            for text = ["par a=1" + newline + "x'=-2*a*x", ...
                    "par b=1" + newline + "x'=-b*x", ...
                    "par a=1" + newline + "y'=-a*y"]
                b = testCase.model(text + newline + "done" + newline);
                testCase.verifyError(@() phasecont.simulate(b, eq, [0 1]), ...
                    "phasecont:model:badStart", text);
            end
        end

        function aPointOfADeletedModelIsRefused(testCase)
            a = phasecont.Model.fromSource(testCase.Decay);
            eq = phasecont.equilibrium(a, 0.5);
            delete(a);
            b = testCase.model(testCase.Decay);
            testCase.verifyError(@() phasecont.simulate(b, eq, [0 1]), ...
                "phasecont:model:badStart");
        end

        function aPointOfAModelBuiltAgainIsAccepted(testCase)
            a = testCase.model(testCase.Shifted);
            b = testCase.model(testCase.Shifted);
            eq = phasecont.equilibrium(a, 0.5);
            moved = struct("a", 2);
            want = phasecont.simulate(a, eq, [0 1], Params = moved);
            got = phasecont.simulate(b, eq, [0 1], Params = moved);
            testCase.verifyEqual(got.T, want.T);
            testCase.verifyEqual(got.X, want.X);
        end

        function aSavedPointIsAccepted(testCase)
            m = testCase.model(testCase.Shifted);
            eq = phasecont.equilibrium(m, 0.5);
            moved = struct("a", 2);
            want = phasecont.simulate(m, eq, [0 1], Params = moved);
            file = fullfile(testCase.Dir, "point.mat");
            save(file, "eq");
            s = load(file);
            testCase.addTeardown(@() delete(s.eq.Model));
            testCase.verifyTrue(s.eq.Model ~= m);
            % With the model of the session, and with the loaded one.
            for model = [m s.eq.Model]
                got = phasecont.simulate(model, s.eq, [0 1], Params = moved);
                testCase.verifyEqual(got.T, want.T);
                testCase.verifyEqual(got.X, want.X);
            end
        end

        % ---- Hardening B4: accuracy of the default tolerances ----

        function defaultToleranceRotationAtT10(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 10]);
            err = max(abs(tr.X - [cos(tr.T), -sin(tr.T)]), [], "all");
            testCase.verifyLessThan(err, 5e-8);
        end

        function defaultToleranceLogisticAtT20(testCase)
            m = testCase.model(testCase.Logistic);
            tr = phasecont.simulate(m, 0.01, [0 20]);
            exact = 1 ./ (1 + 99 * exp(-tr.T));
            testCase.verifyLessThan(max(abs(tr.X - exact)), 1e-8);
        end

        function logisticErrorFollowsRelTol(testCase)
            m = testCase.model(testCase.Logistic);
            for rt = [1e-4 1e-6 1e-8 1e-10 1e-12]
                tr = phasecont.simulate(m, 0.01, [0 20], RelTol = rt, ...
                    AbsTol = rt / 100);
                exact = 1 ./ (1 + 99 * exp(-tr.T));
                testCase.verifyLessThan(max(abs(tr.X - exact)), 20 * rt, ...
                    sprintf("RelTol %g", rt));
            end
        end

        % RelTol bounds the local error, so the global error grows with T.
        function theGlobalErrorGrowsWithTheSpan(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 1000]);
            err = max(abs(tr.X - [cos(tr.T), -sin(tr.T)]), [], "all");
            testCase.verifyLessThan(err, 2e-6);
            tight = phasecont.simulate(m, [1 0], [0 1000], RelTol = 1e-10, ...
                AbsTol = 1e-12);
            err = max(abs(tight.X - [cos(tight.T), -sin(tight.T)]), [], "all");
            testCase.verifyLessThan(err, 2e-8);
        end

        function lotkaVolterraInvariantDriftAtT200(testCase)
            m = testCase.model(testCase.Lotka);
            tr = phasecont.simulate(m, [2 1], [0 200]);
            h = tr.X(:, 1) - log(tr.X(:, 1)) + tr.X(:, 2) - log(tr.X(:, 2));
            testCase.verifyLessThan(max(abs(h - h(1))), 1e-7);
        end

        function aVeryLongRunAtDefaultStopsAtMaxSteps(testCase)
            m = testCase.model(testCase.Rotation);
            tr = testCase.verifyWarning( ...
                @() phasecont.simulate(m, [1 0], [0 10000]), ...
                "phasecont:simulate:stoppedEarly");
            testCase.verifyEqual(tr.Stop, "MaxSteps");
            testCase.verifyLessThan(tr.T(end), 10000);
        end

        % DP5 is the only integrator, so a stiff model ends at MaxSteps.
        function aStiffModelStopsAtMaxSteps(testCase)
            m = testCase.model(testCase.Vdp);
            tr = testCase.verifyWarning( ...
                @() phasecont.simulate(m, [2 0], [0 3000], ...
                Params = struct("mu", 1000)), ...
                "phasecont:simulate:stoppedEarly");
            testCase.verifyEqual(tr.Stop, "MaxSteps");
            testCase.verifyGreaterThan(tr.T(end), 116 / 2);
            testCase.verifyLessThan(tr.T(end), 116 * 2);
        end

        % XPPAUT 8.5.2, own .ode model, rungekutta dt=0.0005; the printed
        % single-precision values are the reference.
        function vanDerPolMatchesXppaut(testCase)
            m = testCase.model(testCase.Vdp);
            tr = phasecont.simulate(m, [2 0], [0 60], RelTol = 1e-12, ...
                AbsTol = 1e-14);
            testCase.verifyEqual(tr.X(end, :), [2.0069091 -0.079461351], ...
                AbsTol = 5e-7);
        end

        % ---- Hardening B4: span and option edges ----

        function aSingleSpanIsConvertedToDouble(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], single([0 0.1]));
            testCase.verifyEqual(tr.T(end), double(single(0.1)));
        end

        function anIntegerSpanGivesADoubleRun(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], int32([0 10]));
            testCase.verifyClass(tr.T, "double");
            testCase.verifyEqual(tr.T(end), 10);
        end

        function aNegativeZeroStartKeepsItsSign(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [-0 1]);
            testCase.verifyEqual(1 / tr.T(1), -Inf);
            testCase.verifyEqual(tr.T(end), 1);
        end

        function aSparseStartIsRefusedByTheEngine(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError( ...
                @() phasecont.simulate(m, sparse([1 0]), [0 1]), ...
                "phasecont:engine:badArg");
        end

        function anEmptyParamsStructChangesNothing(testCase)
            m = testCase.model(testCase.Decay);
            a = phasecont.simulate(m, 1, [0 1]);
            b = phasecont.simulate(m, 1, [0 1], Params = struct());
            testCase.verifyEqual(b.T, a.T);
            testCase.verifyEqual(b.X, a.X);
        end

        function aSpanBeyondTheTimeResolutionStopsAtOnce(testCase)
            m = testCase.model(testCase.Rotation);
            tr = testCase.verifyWarning( ...
                @() phasecont.simulate(m, [1 0], [1e16 1e16 + 2]), ...
                "phasecont:simulate:stoppedEarly");
            testCase.verifyEqual(tr.Stop, "StepTooSmall");
            testCase.verifyEqual(tr.T(1), 1e16);
        end

        function aHugeSpanStopsAtMaxSteps(testCase)
            m = testCase.model(testCase.Rotation);
            tr = testCase.verifyWarning( ...
                @() phasecont.simulate(m, [1 0], [0 1e300], MaxSteps = 1000), ...
                "phasecont:simulate:stoppedEarly");
            testCase.verifyEqual(tr.Stop, "MaxSteps");
        end

        function aNonFiniteAuxValueIsKeptAndDoesNotStopTheRun(testCase)
            m = testCase.model(testCase.AuxInverse);
            tr = phasecont.simulate(m, 0, [0 1]);
            testCase.verifyEqual(tr.Stop, "End");
            testCase.verifyTrue(all(isinf(tr.Output.w)));
            testCase.verifyEqual(tr.Output.w(1), Inf);
        end

        % AbsTol is an absolute tolerance, so a solution far below it is
        % not resolved. Documented behaviour; a warning for it waits for
        % OWNER-4 (harden/PLAN.md), which does not change these numbers.
        function absTolIsAbsolute(testCase)
            m = testCase.model(testCase.Growth);
            exact = 1e-300 * exp(100);
            coarse = phasecont.simulate(m, 1e-300, [0 100]);
            testCase.verifyGreaterThan(abs(coarse.X(end) - exact) / exact, 1e-3);
            fine = phasecont.simulate(m, 1e-300, [0 100], AbsTol = 1e-310);
            testCase.verifyEqual(fine.X(end), exact, RelTol = 1e-6);
        end

        % RelTol is only required to be positive. Values below roundoff and
        % above one are accepted; a floor waits for OWNER-3 (PLAN.md), and
        % this test then changes with that decision.
        function anExtremeRelTolIsAccepted(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 10], RelTol = 1e-20);
            testCase.verifyEqual(tr.Stop, "End");
            err = max(abs(tr.X - [cos(tr.T), -sin(tr.T)]), [], "all");
            testCase.verifyLessThan(err, 1e-8);
            tr = phasecont.simulate(m, [1 0], [0 10], RelTol = 5);
            testCase.verifyEqual(tr.Stop, "End");
        end

        % A piecewise-linear table limits the accuracy: 1e-3 is the contract
        % at the default tolerances. Reference: the same model at RelTol
        % 1e-13 (the table, not the analytic hill, defines the model).
        function aTableRightHandSideMeetsTheDocumentedBound(testCase)
            m = testCase.model(testCase.RingTable);
            x0 = [0.5 1.5 3];
            ref = phasecont.simulate(m, x0, [0 300], RelTol = 1e-13, ...
                AbsTol = 1e-15, MaxSteps = 1e7);
            tr = phasecont.simulate(m, x0, [0 300]);
            testCase.verifyEqual(tr.Stop, "End");
            testCase.verifyLessThan(norm(tr.X(end, :) - ref.X(end, :), Inf), 1e-3);
        end

        % ---- cancel and hook errors (hardening item B5) ----

        % The hook fixture cancels the run at the first running poll that has
        % 1000 rows, as Ctrl+C would (a cancel before the first row reaches
        % MATLAB is a separate defect, see the B5 notes).
        % References: the closed solution cos(t), -sin(t) for the next run,
        % and the same call made before the cancelled run.
        function aCancelledRunKeepsItsRowsAndTheNextRunIsUnchanged(testCase)
            m = testCase.model(testCase.Rotation);
            before = phasecont.simulate(m, [1 0], [0 20]);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            cancelled = false;
            tr = [];
            phasecont.internal.pollHook(@hook);
            testCase.verifyWarning(@runLong, "phasecont:simulate:stoppedEarly");
            phasecont.internal.pollHook([]);
            testCase.assertTrue(cancelled, "the run ended before the first poll");
            testCase.verifyEqual(tr.Stop, "Cancelled");
            testCase.verifyGreaterThanOrEqual(numel(tr.T), 1);
            testCase.verifyEqual(size(tr.X, 1), numel(tr.T));
            testCase.verifyLessThan(tr.T(end), 1e9);

            after = phasecont.simulate(m, [1 0], [0 20]);
            testCase.verifyEqual(after.Stop, "End");
            testCase.verifyEqual(after.T, before.T, AbsTol = 0);
            testCase.verifyEqual(after.X, before.X, AbsTol = 0);
            exact = [cos(after.T), -sin(after.T)];
            testCase.verifyLessThan(max(abs(after.X - exact), [], "all"), 1e-6);

            function runLong()
                tr = phasecont.simulate(m, [1 0], [0 1e9], RelTol = 1e-12, ...
                    AbsTol = 1e-14, MaxSteps = 1e9);
            end
            function hook(run, st)
                if ~cancelled && st.state == "running" && ~isempty(st.branches) ...
                        && st.branches(1).points >= 1000
                    cancelled = true;
                    run.cancel();
                end
            end
        end

        % A run cancelled before its first row comes back with the stoppedEarly
        % warning; 1.0.0 failed with MATLAB:badsubscript at tr.T(end). Whether
        % the engine has written a row when the first poll runs is a race, so
        % the run is repeated; each run must warn and give a consistent
        % trajectory, and a run that came back with no row is counted.
        function aRunCancelledBeforeItsFirstRowWarnsInsteadOfFailing(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            for k = 1:40
                cancelled = false;
                tr = [];
                phasecont.internal.pollHook(@hook);
                testCase.verifyWarning(@runLong, "phasecont:simulate:stoppedEarly");
                phasecont.internal.pollHook([]);
                testCase.assertTrue(cancelled, "the run ended before the first poll");
                testCase.verifyEqual(tr.Stop, "Cancelled");
                testCase.verifyEqual(size(tr.X, 1), numel(tr.T));
            end

            function runLong()
                tr = phasecont.simulate(m, [1 0], [0 1e9], RelTol = 1e-12, ...
                    AbsTol = 1e-14, MaxSteps = 1e9);
            end
            function hook(run, ~)
                if ~cancelled
                    cancelled = true;
                    run.cancel();
                end
            end
        end

        function aHookErrorKeepsItsIdentifierFreesTheRunAndTheNextRunIsUnchanged(testCase)
            m = testCase.model(testCase.Rotation);
            before = phasecont.simulate(m, [1 0], [0 20]);
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            id = uint64(0);
            phasecont.internal.pollHook(@hook);
            testCase.verifyError(@() phasecont.simulate(m, [1 0], [0 1e9], ...
                RelTol = 1e-12, AbsTol = 1e-14, MaxSteps = 1e9), ...
                "TrajectoryTest:hookBoom");
            phasecont.internal.pollHook([]);
            testCase.assertNotEqual(id, uint64(0));
            testCase.verifyError(@() pckern("run_poll", id), ...
                "phasecont:engine:badHandle");

            after = phasecont.simulate(m, [1 0], [0 20]);
            testCase.verifyEqual(after.T, before.T, AbsTol = 0);
            testCase.verifyEqual(after.X, before.X, AbsTol = 0);
            exact = [cos(after.T), -sin(after.T)];
            testCase.verifyLessThan(max(abs(after.X - exact), [], "all"), 1e-6);

            function hook(run, ~)
                id = run.Id;
                error("TrajectoryTest:hookBoom", "hook boom");
            end
        end
    end
end
