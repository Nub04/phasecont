classdef EaseShortFormsTest < matlab.unittest.TestCase
    % Studio(m), plot(br, "x") and plot(tr, "x"), and the hint of
    % continuation(m, eq, "b").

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

    methods (TestMethodSetup)
        function hideFigures(testCase)
            old = get(groot, "DefaultFigureVisible");
            testCase.addTeardown(@() set(groot, "DefaultFigureVisible", old));
            set(groot, "DefaultFigureVisible", "off");
            before = findall(groot, "Type", "figure");
            testCase.addTeardown(@() delete( ...
                setdiff(findall(groot, "Type", "figure"), before)));
        end
    end

    methods (Test)
        function studioTakesAModel(testCase)
            m = testCase.brusselator();
            st = phasecont.app.Studio(m, Visible = "off");
            testCase.addTeardown(@() delete(st));
            testCase.verifyEqual(st.Model, m);
            testCase.verifyFalse(logical(st.Figure.Visible));
        end

        function studioRefusesOtherThings(testCase)
            m = testCase.brusselator();
            testCase.refused(@() phasecont.app.Studio(m, Model = m), ...
                "phasecont:app:badSource", "once");
            testCase.refused(@() phasecont.app.Studio("file.ode"), ...
                "phasecont:app:badSource", "phasecont.app.Studio(m)");
            testCase.refused(@() phasecont.app.Studio(m, m), ...
                "phasecont:app:badSource", "phasecont.app.Studio(m)");
        end

        function plotTakesAVariableByItsPlace(testCase)
            [m, eq] = testCase.brusselator();
            br = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3], MaxSteps = 20);
            tr = phasecont.simulate(m, [1 1], [0 2]);
            for item = {br, tr}
                want = axes(figure); plot(item{1}, Var = "y", Parent = want);
                named = axes(figure); plot(item{1}, "y", Parent = named);
                index = axes(figure); plot(item{1}, 2, "Parent", index);
                data = @(ax) get(flip(findobj(ax, "Type", "line")), "YData");
                testCase.verifyEqual(data(named), data(want));
                testCase.verifyEqual(data(index), data(want));
                testCase.verifyEqual(string(named.YLabel.String), "y");
            end
            pair = axes(figure); plot(tr, ["y" "x"], Parent = pair);
            testCase.verifyEqual(string(pair.XLabel.String), "y");
            figure;
            plot(br, "y");
            testCase.verifyEqual(string(get(gca, "YLabel").String), "y");
        end

        function plotSaysWhatIsWrong(testCase)
            [m, eq] = testCase.brusselator();
            br = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3], MaxSteps = 20);
            tr = phasecont.simulate(m, [1 1], [0 2]);
            ax = axes(figure);
            old = plot(ax, [0 1], [0 1]);
            for item = {br, tr}
                one = item{1};
                testCase.refused(@() plot(one, "x", Var = "y"), ...
                    "phasecont:model:badOption", "once");
                testCase.refused(@() plot(one, "x", "y"), ...
                    "phasecont:model:badOption", "Var =");
                testCase.refused(@() plot(one, "LineWidth", 2), ...
                    "phasecont:model:badOption", "Parent =");
                testCase.refused(@() plot(one, one), ...
                    "phasecont:model:badOption", "array");
                testCase.refused(@() plot(one, "z"), ...
                    "phasecont:model:unknownVariable", "x, y");
            end
            testCase.verifyTrue(isvalid(old));
        end

        function aVariableNamedLikeAnOption(testCase)
            m = phasecont.Model.fromSource("v'=-v" + newline + "p'=-2*p" + newline + ...
                "init v=1,p=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            tr = phasecont.simulate(m, [1 1], [0 1]);
            for name = ["v" "p"]
                ax = axes(figure);
                plot(tr, name, Parent = ax);
                testCase.verifyEqual(string(ax.YLabel.String), name);
            end
        end

        function continuationSaysToWriteFree(testCase)
            [m, eq] = testCase.brusselator();
            id = "phasecont:model:badOption";
            testCase.refused(@() phasecont.continuation(m, eq, "b"), id, "Free=""b""");
            testCase.refused(@() phasecont.continuation(m, eq, 'b', Bounds = [0.5 3]), ...
                id, "Free=""b""");
            testCase.refused(@() phasecont.continuation(m, eq, "a", "b"), id, ...
                "Free=[""a"" ""b""]");
            testCase.refused(@() phasecont.continuation(m, eq, "LC", Free = "b"), id, ...
                "Type=""LC""");
            testCase.refused(@() phasecont.continuation(m, eq, "Fre", "b", "Bogus", 1), ...
                id, "Bogus");
            testCase.refused(@() phasecont.continuation(m, eq, "Free"), id, "Free");
            testCase.refused(@() phasecont.Run.continuation(m, eq, "b"), id, "Free=""b""");
            testCase.refused(@() phasecont.continuationBatch({{m, eq, "b"}}), id, "Free=""b""");
        end

        function everyWayToCallStillWorks(testCase)
            [m, eq] = testCase.brusselator();
            want = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3], MaxSteps = 15);
            calls = {
                {"Free", "b", "Bounds", [0.5 3], "MaxSteps", 15}
                {"Fr", "b", "bounds", [0.5 3], "MaxS", 15}
                {'free', 'b', 'Bou', [0.5 3], 'M', 15}};
            for k = 1:2
                br = phasecont.continuation(m, eq, calls{k}{:});
                testCase.verifyEqual(br.Alpha, want.Alpha);
                testCase.verifyEqual(br.U, want.U);
            end
            run = phasecont.Run.continuation(m, eq, calls{2}{:});
            testCase.addTeardown(@() delete(run));
            br = run.result();
            testCase.verifyEqual(br.U, want.U);
            brs = phasecont.continuationBatch({[{m, eq}, calls{2}]});
            testCase.verifyEqual(brs{1}.U, want.U);
        end
        function axesOrAnotherObjectByItsPlaceSaysWhatToWrite(testCase)
            [m, eq] = testCase.brusselator();
            br = phasecont.continuation(m, eq, Free = "b", MaxSteps = 3);
            tr = phasecont.simulate(m, [1 1.5], [0 1]);
            r = phasecont.ensemble(m, [1; 1.5], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.1);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            ax = axes(fig);
            id = "phasecont:model:badOption";
            testCase.refused(@() plot(br, ax), id, "Parent =");
            testCase.refused(@() plot(tr, ax), id, "Parent =");
            testCase.refused(@() plot(r, ax), id, "Parent =");
            testCase.refused(@() plot(r, r), id, "hold on");
            testCase.verifyEmpty(ax.Children);
        end
    end

    methods
        function [m, eq] = brusselator(testCase)
            m = phasecont.Model.fromEquations( ...
                ["x' = a - (b + 1)*x + x^2*y" "y' = b*x - x^2*y"], ...
                Params = struct(a = 1, b = 1.5), Init = struct(x = 1, y = 1.5));
            testCase.addTeardown(@() delete(m));
            if nargout > 1
                eq = phasecont.equilibrium(m, [1 1.5]);
            end
        end

        function refused(testCase, f, id, part)
            try
                f();
                testCase.verifyFail("no error: " + func2str(f));
            catch err
                testCase.verifyEqual(string(err.identifier), id, err.message);
                testCase.verifySubstring(string(err.message), part);
            end
        end
    end
end
