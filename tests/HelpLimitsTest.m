classdef HelpLimitsTest < matlab.unittest.TestCase
    % Limits that a help text states.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "tests")));
        end
    end

    methods (Test)
        function singlePrecisionSaysWhichTimesItUses(testCase)
            testCase.says("phasecont.ensemble", ...
                "integrates between the times rounded to single");
        end

    end

    methods
        function says(testCase, name, sentence)
            text = join(split(strtrim(string(help(name)))), " ");
            testCase.verifySubstring(text, sentence);
        end
    end
end
