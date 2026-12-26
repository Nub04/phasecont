classdef EaseNamesTest < matlab.unittest.TestCase
    % plot, the LaTeX helpers and toTable of a branch keep the names of its
    % variables after the model was deleted.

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
        function aBranchKeepsItsNames(testCase)
            [m, br] = testCase.branch();
            delete(m);
            ax = axes(figure);
            plot(br, Var = "y", Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "y");
            ax = axes(figure);
            plot(br, Var = 2, Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "y");
            ax = axes(figure);
            plot(br, Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "x");
            spec = phasecont.internal.latexTable(br);
            testCase.verifyEqual(spec.Columns, ["a" "x" "y"]);
            fig = phasecont.latex.figureFromBranch(br, Var = "y");
            testCase.verifyEqual(string(fig.YLabel), "y");
            testCase.verifyError(@() plot(br, Var = "z", Parent = ax), ...
                "phasecont:model:unknownVariable");
        end

        function aDelayBranchKeepsItsNames(testCase)
            m = phasecont.Model.fromSource("par r=1.3,tau=1" + newline + ...
                "x'=r*x*(1-delay(x,tau))" + newline + "done" + newline);
            eq = phasecont.Point(U = 1, P = [1.3; 1], Model = m);
            br = phasecont.continuation(m, eq, Free = "r", MaxSteps = 3, ...
                Roots = struct(N = 30, ReMin = -0.5));
            delete(m);
            ax = axes(figure);
            plot(br, Var = "x", Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "x");
        end

        function aRunThatEndsAfterTheModelKeepsTheNames(testCase)
            m = testCase.model();
            eq = phasecont.equilibrium(m, [1 1]);
            r = phasecont.Run.continuation(m, eq, Free = "a", MaxSteps = 5);
            delete(m);
            br = r.result();
            spec = phasecont.internal.latexTable(br(1));
            testCase.verifyEqual(spec.Columns, ["a" "x" "y"]);
        end

        function aBranchWithoutStoredNamesKeepsNumbers(testCase)
            % A branch built by hand, or from a MAT file of 1.1.0.
            br = phasecont.Branch(struct("Type", "EP", "Free", "a", ...
                "FreeIndex", 1, "Alpha", [0; 1], "U", [1 2; 3 4], ...
                "Stable", [true; true]));
            ax = axes(figure);
            plot(br, Var = 2, Parent = ax);
            testCase.verifyEqual(string(ax.YLabel.String), "u2");
            try
                plot(br, Var = "x", Parent = ax);
                testCase.verifyFail("plot took a name");
            catch err
                testCase.verifySubstring(string(err.message), "1 to 2");
            end
        end
    end

    methods
        function m = model(~)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1,y=1" + newline + "x'=a-x" + newline + ...
                "y'=x-y" + newline + "done" + newline);
        end

        function [m, br] = branch(testCase)
            m = testCase.model();
            eq = phasecont.equilibrium(m, [1 1]);
            br = phasecont.continuation(m, eq, Free = "a", MaxSteps = 5);
            br = br(1);
        end
    end
end
