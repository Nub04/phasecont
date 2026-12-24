classdef LatexMessageTest < matlab.unittest.TestCase
    % pgfplots and specialTable say what to pass when they get the other
    % kind of argument.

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

    methods
        function br = branch(testCase)
            m = phasecont.Model.fromEquations("x' = a + x^2", ...
                Params = struct(a = -1), Init = struct(x = -1));
            testCase.addTeardown(@() delete(m));
            br = phasecont.continuation(m, -1, Free = "a", MaxSteps = 60);
        end

        function msg = badInput(testCase, f)
            msg = "no error";
            got = "";
            lastwarn("");
            try
                f();
            catch err
                msg = string(err.message);
                got = string(err.identifier);
            end
            testCase.verifyEqual(got, "phasecont:latex:badInput", msg);
            testCase.verifyEqual(string(lastwarn), "", "a warning came first");
        end
    end

    methods (Test)
        function pgfplotsOfABranchNamesFigureFromBranch(testCase)
            br = testCase.branch();
            msg = testCase.badInput(@() phasecont.latex.pgfplots(br, Digits = 6));
            testCase.verifySubstring(msg, "phasecont.latex.figureFromBranch(br)");
            testCase.badInput(@() phasecont.latex.pgfplots(3, Digits = 6));
        end
        function specialTableOfAFigureSaysToPassTheBranch(testCase)
            fig = phasecont.latex.figureFromBranch(testCase.branch());
            msg = testCase.badInput(@() phasecont.latex.specialTable(fig, Digits = 6));
            testCase.verifySubstring(msg, "specialTable(br, Digits = 6)");
        end
    end
end
