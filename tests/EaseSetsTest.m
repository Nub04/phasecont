classdef EaseSetsTest < matlab.unittest.TestCase
    % Model.Sets, the set NAME {...} blocks of an .ode file. Needs the MEX
    % binary.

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
        function aModelWithoutSetsHasAnEmptyList(testCase)
            m = phasecont.Model.fromSource("x'=-x");
            testCase.verifySize(m.Sets, [1 0]);
            testCase.verifyEqual(sort(string(fieldnames(m.Sets))), ["Name"; "Values"]);
        end

        function theBlocksAreListedInFileOrder(testCase)
            text = join([
                "par Alpha=1, total=3"
                "X'=-alpha*x"
                "set Fast {ALPHA=5, x=2, total=4}"
                "set odd {alpha=pi, x = 7, dt=0.5}"
                "set none {}"
                "set Fast {alpha=8}"], newline);
            m = testCase.verifyWarningFree(@() phasecont.Model.fromSource(text));
            testCase.assertSize(m.Sets, [1 4]);
            testCase.verifyEqual([m.Sets.Name], ["Fast" "odd" "none" "Fast"]);
            v = m.Sets(1).Values;
            testCase.verifyEqual(string(v.Properties.VariableNames), ["Name" "Value" "Text"]);
            testCase.verifyEqual(v.Name, ["Alpha"; "X"; "total"]);
            testCase.verifyEqual(v.Value, [5; 2; 4]);
            testCase.verifyEqual(v.Text, ["5"; "2"; "4"]);
            testCase.verifyEqual(m.Sets(2).Values.Name, ["Alpha"; "X"; "dt"]);
            testCase.verifyEqual(m.Sets(2).Values.Value, [NaN; NaN; 0.5]);
            testCase.verifyEqual(m.Sets(2).Values.Text, ["pi"; "7"; "0.5"]);
            testCase.verifySize(m.Sets(3).Values, [0 3]);
            testCase.verifyEqual(m.Sets(4).Values.Value, 8);
            % No set is applied by loading the model.
            testCase.verifyEqual(m.ParameterValues, [1; 3]);
        end

        function theExampleOfTheHelpRuns(testCase)
            code = testCase.helpExample();
            evalc(code);
            testCase.verifyEqual(eval("f"), -5);
        end

        function theExampleOfTheHelpSkipsAnEntryWithoutAValue(testCase)
            % The blank next to "=" gives the entry the Value NaN.
            code = testCase.helpExample();
            testCase.assertSubstring(code, "{a=5, x=2}");
            code = replace(code, "{a=5, x=2}", "{a=5, x=2, a = 9}");
            evalc(code);
            testCase.verifyEqual(eval("f"), -5);
        end

        function aSavedModelComesBackWithItsSets(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=-a*x" + ...
                newline + "set s {a=2}");
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fullfile(folder, "m.mat");
            save(file, "m");
            back = load(file);
            testCase.verifyEqual(back.m.Sets, m.Sets);
        end
    end

    methods
        function code = helpExample(testCase)
            text = string(help("phasecont.Model.Sets"));
            first = "m = phasecont.Model.fromSource(";
            last = "f = m.rhs(1, p)";
            code = extractBetween(text, first, last, Boundaries = "inclusive");
            testCase.assertNumElements(code, 1);
            code = strjoin(strtrim(splitlines(code)), newline);
        end
    end
end
