classdef EaseRhsTest < matlab.unittest.TestCase
    % rhs names the variable, and the column, that gave NaN or infinity.
    % Needs the MEX binary.

    properties (TestParameter)
        Evaluator = {"jit", "fallback"}
    end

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
        function onePointNamesTheComponent(testCase, Evaluator)
            m = phasecont.Model.fromSource("u'=1/u" + newline + "vv'=ln(vv)", ...
                Evaluator = Evaluator);
            said = testCase.message(@() m.rhs([1; -1]));
            testCase.verifyEqual(said, "NaN or infinity in F: component vv (2)");
        end

        function manyPointsNameTheColumnToo(testCase, Evaluator)
            m = phasecont.Model.fromSource("u'=1/u" + newline + "vv'=ln(vv)", ...
                Evaluator = Evaluator);
            said = testCase.message(@() m.rhs([1 1 1 0; 1 2 -1 1]));
            testCase.verifyEqual(said, "NaN or infinity in F: component vv (2), column 3");
        end

        function oneVariableWithARowOfPoints(testCase)
            m = phasecont.Model.fromSource("x'=sqrt(x)");
            said = testCase.message(@() m.rhs([1 -1 4]));
            testCase.verifyEqual(said, "NaN or infinity in F: component x (1), column 2");
        end
    end

    methods
        function said = message(testCase, call)
            said = "";
            try
                call();
                testCase.verifyFail("no error raised");
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:engine:numeric");
                said = string(err.message);
            end
        end
    end
end
