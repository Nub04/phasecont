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
