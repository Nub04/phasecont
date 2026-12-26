classdef DeletedModelNamesTest < matlab.unittest.TestCase
    % A branch still knows the names of its variables after the model was
    % deleted; a wrong Var is answered with them.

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
