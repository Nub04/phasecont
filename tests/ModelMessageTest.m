classdef ModelMessageTest < matlab.unittest.TestCase
    % Texts of Model that name the argument and show a right call.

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

    methods (Test)
        function rhsCountsTheStates(testCase)
            m = testCase.two();
            for x = {[1 2 3], 1}
                text = testCase.refusal(@() m.rhs(x{1}));
                testCase.verifySubstring(text, "2 rows");
                testCase.verifySubstring(text, "(x, y)");
            end
            testCase.verifyEqual(m.rhs([1 2]), [-1; -2]);
            testCase.verifyEqual(m.rhs([1; 2]), [-1; -2]);
            testCase.verifyEqual(m.rhs(eye(2)), -eye(2));
        end

        function oneRowIsNotCalledRows(testCase)
            m = phasecont.Model.fromSource("init x=1" + newline + ...
                "x'=-x" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            text = testCase.refusal(@() m.rhs([]));
            testCase.verifySubstring(text, "needs 1 row, one per variable (x)");
        end

        function equationsInPlaceOfAFileNameAreNamed(testCase)
            text = testCase.refusal(@() phasecont.Model("x'=-x"));
            testCase.verifySubstring(text, "does not exist");
            testCase.verifySubstring(text, "phasecont.Model.fromEquations");
            text = testCase.refusal(@() phasecont.Model("none.ode"));
            testCase.verifyFalse(contains(text, "fromEquations"));
        end

    end

    methods
        function text = refusal(testCase, f)
            text = "";
            try
                evalc("f();");
                testCase.verifyFail("the call was accepted");
            catch err
                text = string(err.message);
            end
        end

        function m = two(testCase)
            m = phasecont.Model.fromSource("init x=1,y=1" + newline + ...
                "x'=-x" + newline + "y'=-y" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
