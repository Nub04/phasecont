classdef ReadmePortraitTest < matlab.unittest.TestCase
    % The README block that draws a phase portrait from a script, run as it
    % stands.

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
        function theBlockGivesAFigure(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            text = readlines(fullfile(root, "README.md"), Encoding = "UTF-8");
            at = find(contains(text, "app.popOut()"), 1);
            testCase.assertNotEmpty(at, "README shows no popOut block");
            fence = find(startsWith(text, "```"));
            code = text(max(fence(fence < at)) + 1 : min(fence(fence > at)) - 1);
            % The last line shows the window; the test runs without it.
            code = join(code, newline);
            shows = "fig.Visible = ""on"";";
            testCase.assertSubstring(code, shows);
            [app, fig] = testCase.runBlock(erase(code, shows));
            testCase.addTeardown(@() delete(app));
            lines = findobj(fig, "Tag", "pc-nullcline");
            testCase.verifyNumElements( ...
                unique(string(arrayfun(@(h) h.UserData, lines, ...
                UniformOutput = false))), 2);
            testCase.verifyNotEmpty(findobj(fig, "Type", "quiver"));
            testCase.verifyNotEmpty(findobj(fig, "Tag", "pc-trajectory"));
        end
    end

    methods
        function [app, fig] = runBlock(~, pcCode)
            eval(pcCode);
        end
    end
end
