classdef DeletedModelNamesTest < matlab.unittest.TestCase
    % A branch and a trajectory still know the names of their variables after
    % the model was deleted: plot takes them, and a wrong Var is answered
    % with them.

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
        function closeNewFigures(testCase)
            % plot makes a figure before it reads Var. One left open takes
            % the focus of a later test.
            before = findall(groot, "Type", "figure");
            testCase.addTeardown(@() delete( ...
                setdiff(findall(groot, "Type", "figure"), before)));
        end
    end

    methods (Test)
        function aBranchKeepsItsNamesAfterTheModelIsDeleted(testCase)
            m = testCase.model();
            eq = phasecont.equilibrium(m, 1);
            br = phasecont.continuation(m, eq, Free = "a", MaxSteps = 3);
            delete(m);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            plot(br, Var = "x", Parent = axes(fig));
            testCase.check(@() plot(br, Var = "y"), "one of: x");
            testCase.check(@() plot(br, Var = 2), "one of: x");
        end

        function aTrajectoryKeepsItsNamesAfterTheModelIsDeleted(testCase)
            m = phasecont.Model.fromSource("init x=1" + newline + ...
                "x'=y" + newline + "y'=-x" + newline + "done" + newline);
            tr = phasecont.simulate(m, [1 0], [0 1]);
            delete(m);
            testCase.verifyLabels(tr, {}, "x", "y");
            testCase.verifyLabels(tr, {"y"}, "t", "y");
            testCase.verifyLabels(tr, {"Var", ["y" "x"]}, "y", "x");
            testCase.check(@() plot(tr, Var = "z"), "one, two or three of: x, y ");
        end

        function aMapTrajectoryKeepsItsNames(testCase)
            m = phasecont.Model.fromSource("u(t+1)=0.5*u" + newline + ...
                "v(t+1)=0.25*v" + newline + "init u=1,v=1" + newline + ...
                "done" + newline);
            tr = phasecont.simulate(m, [1 1], [0 3]);
            delete(m);
            testCase.verifyLabels(tr, {}, "u", "v");
            testCase.verifyLabels(tr, {"Var", "v"}, "n", "v");
        end

        function aTrajectoryWithoutKeptNamesCountsItsColumns(testCase)
            tr = phasecont.Trajectory(struct("T", [0; 1], "X", [1 2; 3 4]));
            testCase.verifyLabels(tr, {}, "x1", "x2");
            testCase.verifyLabels(tr, {"x2"}, "t", "x2");
        end

        function anEmptyBranchHasNoVariableToName(testCase)
            try
                plot(phasecont.Branch(), Var = "x");
                testCase.verifyFail("plot took a name");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:model:unknownVariable");
                testCase.verifyFalse(contains(err.message, "one of: ."));
            end
        end
    end

    methods
        function verifyLabels(testCase, tr, args, xlab, ylab)
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            ax = axes(fig);
            plot(tr, args{:}, Parent = ax);
            testCase.verifyEqual(string(ax.XLabel.String), xlab);
            testCase.verifyEqual(string(ax.YLabel.String), ylab);
        end

        function check(testCase, f, range)
            old = figure(Visible = "off");
            testCase.addTeardown(@() close(old));
            try
                f();
                testCase.verifyFail("plot took a name");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:model:unknownVariable");
                testCase.verifySubstring(string(err.message), range);
            end
        end

        function m = model(~)
            m = phasecont.Model.fromSource("par a=1" + newline + ...
                "init x=1" + newline + "x'=a-x" + newline + "done" + newline);
        end
    end
end
