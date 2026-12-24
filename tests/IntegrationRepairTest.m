classdef IntegrationRepairTest < matlab.unittest.TestCase
    % Tests of simulate, ensemble, fit, cobweb, EnsembleResult and the line
    % thinning: the largest step of a model that uses t, the messages that
    % say what to type, and a saved figure that opens again.

    properties (Constant)
        % v' = -v + 1 on [s, s+1] and -v elsewhere, v(0) = 0: the largest
        % value is 1 - exp(-1), at t = s + 1.
        Pulse = "par s=20" + newline + "v'=-v+heav(t-s)*heav(s+1-t)" + newline + ...
            "init v=0" + newline + "done" + newline
        Fhn = "par i0=1.5,ton=200,dur=2" + newline + ...
            "v'=v-v^3/3-w+i0*heav(t-ton)*heav(ton+dur-t)" + newline + ...
            "w'=0.08*(v+0.7-0.8*w)" + newline + ...
            "init v=-1.19940803524,w=-0.62426004405" + newline + "done" + newline
        Rotation = "x'=y" + newline + "y'=-x" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        TwoPar = "par a=1, b=2" + newline + "x'=-a*x+b" + newline + ...
            "y'=-y" + newline + "init x=0,y=1" + newline + "done" + newline
        Sum = "par a=1, b=1" + newline + "x'=-(a+b)*x" + newline + ...
            "init x=1" + newline + "done" + newline
        Lotka = "par a=1, b=0.4, c=0.4, d=0.1" + newline + ...
            "x'=a*x-b*x*y" + newline + "y'=d*x*y-c*y" + newline + ...
            "init x=10,y=5" + newline + "done" + newline
    end

    properties (TestParameter)
        Onset = num2cell(3 + 1.21 * (0:19))
        FhnOnset = num2cell(37 + 11 * (0:19))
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

        function text = messageOf(testCase, f, id)
            % The message of the error ID that F raises.
            text = "";
            try
                f();
                testCase.verifyFail("no error was raised");
            catch err
                testCase.verifyEqual(string(err.identifier), id);
                text = string(err.message);
            end
        end
    end

    methods (Test)
        % ---- the largest step of a model that uses t ----

        function aPulseIsNotSteppedOver(testCase, Onset)
            m = testCase.model(testCase.Pulse);
            tr = phasecont.simulate(m, 0, [0 30], Params = struct(s = Onset));
            testCase.verifyEqual(max(tr.X), 1 - exp(-1), AbsTol = 1e-3);
        end

        function aFitzHughNagumoPulseFires(testCase, FhnOnset)
            m = testCase.model(testCase.Fhn);
            tr = phasecont.simulate(m, m.Init, [0 300], Params = struct(ton = FhnOnset));
            testCase.verifyGreaterThan(max(tr.X(:, 1)), 2);
        end

        function aGivenHmaxStillWins(testCase)
            m = testCase.model(testCase.Pulse);
            tr = phasecont.simulate(m, 0, [0 30], Hmax = Inf);
            % The step that grows without a cap still passes over the pulse.
            testCase.verifyEqual(max(tr.X), 0);
        end

        function aModelThatDoesNotUseTKeepsItsSteps(testCase)
            m = testCase.model(testCase.Rotation);
            a = phasecont.simulate(m, [1 0], [0 30]);
            b = phasecont.simulate(m, [1 0], [0 30], Hmax = Inf);
            testCase.verifyTrue(isequaln(a.X, b.X));
            testCase.verifyTrue(isequaln(a.T, b.T));
            r = phasecont.ensemble(m, [1; 0], [], [0 30], Precision = "double", ...
                Rtol = 1e-8, Atol = 1e-10, Backend = "cpu");
            testCase.verifyEqual(r.Job.Hmax, Inf);
        end

        function aMemberOfAnEnsembleEqualsSimulate(testCase)
            m = testCase.model(testCase.Pulse);
            r = phasecont.ensemble(m, 0, [], [0 20.5 30], Precision = "double", ...
                Rtol = 1e-8, Atol = 1e-10, Backend = "cpu");
            testCase.verifyEqual(r.Job.Hmax, 30 / 2000);
            testCase.verifyEqual(r.States(1, 1, 1), 1 - exp(-0.5), AbsTol = 1e-6);
            one = phasecont.ensemble(m, 0, [], [0 30], Precision = "double", ...
                Rtol = 1e-8, Atol = 1e-10, Backend = "cpu");
            tr = phasecont.simulate(m, 0, [0 30], RelTol = 1e-8, AbsTol = 1e-10);
            testCase.verifyEqual(one.Final, tr.X(end));
            again = r.refine(1);
            testCase.verifyTrue(isequaln(again.States, r.States));
            free = phasecont.ensemble(m, 0, [], [0 30], Precision = "double", ...
                Rtol = 1e-8, Atol = 1e-10, Backend = "cpu", Hmax = Inf);
            testCase.verifyEqual(free.Job.Hmax, Inf);
        end

        function aFitSeesAPulseThatIsShortBesideItsData(testCase)
            % The pulse ends long before the first data time.
            m = testCase.model("par b=1" + newline + ...
                "v'=-0.1*v+b*heav(t-7.3)*heav(8.3-t)" + newline + "init v=0" + newline + "done" + newline);
            t = (20:2:28).';
            Y = 2 * (1 - exp(-0.1)) / 0.1 * exp(-0.1 * (t - 8.3));
            r = phasecont.fit(m, 0, [], t, Y, Fit = "b", Observe = "v", T0 = 0, ...
                Rtol = 1e-9, Atol = 1e-12, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, ...
                GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100);
            testCase.verifyEqual(r.Estimate, 2, AbsTol = 1e-5);
        end

        % ---- messages that say what to type ----

        function maxStepIsRefused(testCase)
            m = testCase.model(testCase.TwoPar);
            text = testCase.messageOf(@() phasecont.simulate(m, [0 1], [0 1], MaxStep = 0.1), ...
                "phasecont:model:badOption");
            testCase.verifySubstring(text, "Hmax");
            testCase.verifySubstring(text, "MaxSteps");
            text = testCase.messageOf(@() phasecont.ensemble(m, [0; 1], [], [0 1], ...
                Precision = "double", Dt = 0.1, MaxStep = 10), "phasecont:ensemble:badOption");
            testCase.verifySubstring(text, "Hmax");
            text = testCase.messageOf(@() phasecont.fit(m, [0 1], [], 1, 1, Fit = "a", ...
                Observe = "x", T0 = 0, Dt = 0.1, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, ...
                GradTol = 1e-8, StepTol = 1e-8, MaxIter = 5, MaxStep = 10), ...
                "phasecont:fit:badOption");
            testCase.verifySubstring(text, "Hmax");
            % MaxSteps and Hmax are taken as before.
            phasecont.simulate(m, [0 1], [0 1], MaxSteps = 1000, Hmax = 0.5);
        end

        function aMaskIsNotAnIndex(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1 2 3 4; 0 0 0 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.01);
            for mask = {r.Status == "ok", logical([0 1 0 1]), true}
                text = testCase.messageOf(@() r.refine(mask{1}), "phasecont:ensemble:badIndex");
                testCase.verifySubstring(text, "find(");
            end
            testCase.verifyEqual(r.refine(find(r.Status == "ok")).X0, r.X0);
        end

        function aSweepByNameSaysTheMatrixForm(testCase)
            m = testCase.model(testCase.TwoPar);
            run = @(p) phasecont.ensemble(m, [0; 1], p, [0 1], Precision = "double", Dt = 0.1);
            for p = {struct(a = [1 2 3]), struct("a", {1, 2})}
                text = testCase.messageOf(@() run(p{1}), "phasecont:model:badParameter");
                testCase.verifySubstring(text, "2-by-M");
                testCase.verifySubstring(text, "a, b");
            end
        end

        function aStartByNameSaysTheOrderOfTheStates(testCase)
            m = testCase.model(testCase.Rotation);
            text = testCase.messageOf(@() phasecont.simulate(m, struct(x = 1, y = 0), [0 1]), ...
                "phasecont:model:badStart");
            testCase.verifySubstring(text, "x, y");
            text = testCase.messageOf(@() phasecont.ensemble(m, struct(x = 1, y = 0), [], [0 1], ...
                Precision = "double", Dt = 0.1), "phasecont:model:badStart");
            testCase.verifySubstring(text, "x, y");
        end

        function aMissingTimeSpanIsNamed(testCase)
            m = testCase.model(testCase.TwoPar);
            text = testCase.messageOf(@() phasecont.simulate(m, [0 1]), ...
                "phasecont:model:badOption");
            testCase.verifySubstring(text, "TSPAN");
            text = testCase.messageOf(@() phasecont.ensemble(m, [0; 1], []), ...
                "phasecont:ensemble:badOption");
            testCase.verifySubstring(text, "TSPAN");
            text = testCase.messageOf(@() phasecont.ensemble(m, [0; 1], [0 1], ...
                Precision = "double", Dt = 0.1), "phasecont:ensemble:badOption");
            testCase.verifySubstring(text, "TSPAN");
            testCase.verifySubstring(text, "[]");
            text = testCase.messageOf(@() phasecont.ensemble(m, [0; 1], [0 1]), ...
                "phasecont:ensemble:badOption");
            testCase.verifySubstring(text, "[]");
            text = testCase.messageOf(@() phasecont.ensemble(m, [0; 1]), ...
                "phasecont:ensemble:badOption");
            testCase.verifySubstring(text, "TSPAN");
        end

        function aTooTightToleranceIsNamed(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyWarning(@() phasecont.simulate(m, [1 0], [0 1], ...
                RelTol = 1e-30, AbsTol = 1e-300), "phasecont:simulate:stoppedEarly");
            text = lastwarn;
            testCase.verifySubstring(text, "RelTol = 1e-30");
            testCase.verifySubstring(text, "AbsTol = 1e-300");
        end

        function sampleTimesReachTheEngineToTheLastBit(testCase)
            m = testCase.model(testCase.Rotation);
            times = [0 4.9e-324 1e-17 1/3 0.5 pi/4 1 - eps 1 + eps 2];
            r = phasecont.ensemble(m, [1; 0], [], times, Precision = "double", ...
                Dt = 0.01, Backend = "cpu");
            testCase.verifyEqual(typecast(r.Times, "uint64"), typecast(times(2:end).', "uint64"));
        end

        % ---- what a fit says about its data ----

        function dataAtTheStartAndBadDataAreNamed(testCase)
            m = testCase.model(testCase.TwoPar);
            fit = @(t, Y) phasecont.fit(m, [0 1], [], t, Y, Fit = "a", Observe = "x", ...
                T0 = 0, Dt = 0.1, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, ...
                GradTol = 1e-8, StepTol = 1e-8, MaxIter = 5);
            text = testCase.messageOf(@() fit([0; 1], [1; 1]), "phasecont:fit:badTime");
            testCase.verifySubstring(text, "Remove the row at T0");
            text = testCase.messageOf(@() fit(zeros(0, 1), zeros(0, 1)), "phasecont:fit:badTime");
            testCase.verifySubstring(text, "no times");
            text = testCase.messageOf(@() fit([], []), "phasecont:fit:badTime");
            testCase.verifySubstring(text, "no times");
            text = testCase.messageOf(@() fit([1; 2; 3; 4], [1; 1; NaN; 1]), "phasecont:fit:badData");
            testCase.verifySubstring(text, "row 3");
            testCase.verifySubstring(text, "remove that time");
            text = testCase.messageOf(@() fit([1; 2], [1 1; 1 1]), "phasecont:fit:badData");
            testCase.verifySubstring(text, "2-by-2");
        end

        function parametersThatOnlyActTogetherAreWarnedAbout(testCase)
            m = testCase.model(testCase.Sum);
            t = (0.25:0.25:5).';
            fit = @(step) phasecont.fit(m, 1, [], t, exp(-0.5 * t), step{:}, Fit = ["a" "b"], ...
                Observe = "x", T0 = 0, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, ...
                GradTol = 1e-8, StepTol = 1e-8, MaxIter = 200);
            for step = {{"Dt", 0.01}, {"Rtol", 1e-3, "Atol", 1e-6}}
                lastwarn("");
                r = testCase.verifyWarning(@() fit(step{1}), "phasecont:fit:notIdentifiable");
                text = lastwarn;
                testCase.verifySubstring(text, "a, b");
                testCase.verifySubstring(text, "Leave one of them out of Fit");
                testCase.verifyEqual(sum(r.Estimate), 0.5, AbsTol = 1e-2);
            end
        end

        function aFitThatCanTellItsParametersApartDoesNotWarn(testCase)
            m = testCase.model(testCase.Lotka);
            t = (0.5:0.5:20).';
            tr = phasecont.ensemble(m, [10; 5], [], [0; t].', Precision = "double", ...
                Dt = 0.01, Backend = "cpu");
            Y = reshape(tr.States, 2, []).';
            testCase.verifyWarningFree(@() phasecont.fit(m, [10 5], ...
                struct(a = 1.1, b = 0.45, c = 0.35, d = 0.11), t, Y, ...
                Fit = ["a" "b" "c" "d"], Observe = ["x" "y"], T0 = 0, Dt = 0.01, ...
                FdStep = 1e-7, FdScale = 1, Tau = 1e-3, GradTol = 1e-8, StepTol = 1e-8, ...
                MaxIter = 200));
        end

        function theExampleModelsFitWithoutTheWarning(testCase)
            folder = fullfile(fileparts(fileparts(mfilename("fullpath"))), "toolbox", "examples");
            cases = {"fitzhugh_nagumo.ode", ["a" "b" "tau" "I"], 100; ...
                "morris_lecar.ode", ["I" "gL" "gK" "gCa" "phi"], 300};
            for k = 1:size(cases, 1)
                m = phasecont.Model(fullfile(folder, cases{k, 1}));
                testCase.addTeardown(@() delete(m));
                names = cases{k, 2};
                t = linspace(cases{k, 3} / 100, cases{k, 3}, 100).';
                e = phasecont.ensemble(m, m.Init, [], [0; t].', Precision = "double", ...
                    Dt = 0.05, Backend = "cpu");
                Y = reshape(e.States, numel(m.Variables), []).';
                P = struct();
                for name = names
                    P.(name) = 1.02 * m.ParameterValues(m.Parameters == name);
                end
                testCase.verifyWarningFree(@() phasecont.fit(m, m.Init, P, t, Y, ...
                    Fit = names, Observe = m.Variables, T0 = 0, Dt = 0.05, FdStep = 1e-7, ...
                    FdScale = 1, Tau = 1e-3, GradTol = 1e-8, StepTol = 1e-8, MaxIter = 200));
            end
        end

        function theCheckOfAFitWithManyDataPointsFits(testCase)
            % Two columns that only differ in length, then two that differ.
            t = linspace(0, 1, 2e5).';
            testCase.verifyEqual(phasecont.internal.weakParameters([t 2 * t]), [true; true]);
            testCase.verifyEqual(phasecont.internal.weakParameters([t t.^2]), [false; false]);
            % Fewer rows than columns: the last two only act together.
            testCase.verifyEqual(phasecont.internal.weakParameters([1 0 0; 0 1 1]), ...
                [false; true; true]);
        end

        % ---- figures ----

        function theCobwebGraphIsReadableOnADarkAxes(testCase)
            m = testCase.model("par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
                "init x=0.1" + newline + "done" + newline);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            theme(f, "dark");
            drawnow;
            h = phasecont.cobweb(m, 0.1, 30, Parent = axes(f));
            testCase.verifyEqual(h.Graph.Color, [1 1 1]);
            g = figure(Visible = "off");
            testCase.addTeardown(@() close(g));
            theme(g, "light");
            drawnow;
            h = phasecont.cobweb(m, 0.1, 30, Parent = axes(g));
            testCase.verifyEqual(h.Graph.Color, [0 0 0]);
        end

        function aSavedFigureOpensAgainAndThinsAgain(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 100], Hmax = 0.001, MaxSteps = 2e5);
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fullfile(folder, "a.fig");
            f = figure(Visible = "off");
            plot(tr, Var = "x", Parent = axes(f));
            drawnow;
            savefig(f, file);
            close(f);
            lastwarn("");
            g = openfig(file, "invisible");
            testCase.addTeardown(@() close(g));
            drawnow;
            testCase.verifyEqual(string(lastwarn), "");
            ax = findobj(g, "Type", "axes");
            ax.XLim = [50 50.2];
            drawnow;
            drawnow;
            h = findobj(ax, "Tag", "pc-trajectory");
            want = nnz(tr.T >= 50 & tr.T <= 50.2);
            testCase.verifyEqual(nnz(h.XData >= 50 & h.XData <= 50.2), want);
            % The line still lets go of its listener when it is deleted.
            delete(h);
            drawnow;
        end

        function aCopiedLineIsLeftAsItIs(testCase)
            m = testCase.model(testCase.Rotation);
            tr = phasecont.simulate(m, [1 0], [0 100], Hmax = 0.001, MaxSteps = 2e5);
            f = figure(Visible = "off");
            testCase.addTeardown(@() close(f));
            h = plot(tr, Var = "x", Parent = axes(f));
            drawnow;
            g = figure(Visible = "off");
            testCase.addTeardown(@() close(g));
            ax = axes(g);
            c = copyobj(h(1), ax);
            drawnow;
            ax.XLim = [50 50.2];
            drawnow;
            testCase.verifyEqual(c.XData, h(1).XData);
            testCase.verifyEqual(c.YData, h(1).YData);
        end

        function theLinesOfTheExampleFitAPage(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            lines = readlines(fullfile(root, "toolbox", "examples", "fitzhugh_nagumo.ode"));
            testCase.verifyLessThanOrEqual(max(strlength(lines)), 90);
        end
    end
end
