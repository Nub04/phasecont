classdef EaseXppautDocTest < matlab.unittest.TestCase
    % docs/xppaut.md names controls of the window in bold. Each name is a
    % label that the app code writes.

    methods (Test)
        function everyNamedControlIsALabelOfTheWindow(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            page = string(fileread(fullfile(root, "docs", "xppaut.md")));
            names = unique(string(regexp(page, "\*\*([^*\n]+)\*\*", "tokens")));
            testCase.verifyGreaterThan(numel(names), 30);
            files = dir(fullfile(root, "toolbox", "+phasecont", "+app", "*.m"));
            code = "";
            for f = files.'
                code = code + newline + string(fileread(fullfile(f.folder, f.name)));
            end
            for name = names(:).'
                found = contains(code, """" + name + """") || contains(code, "'" + name + "'");
                testCase.verifyTrue(found, "no label """ + name + """ in the app");
            end
        end

        function thePageSaysWhatHasNoCounterpart(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            page = string(fileread(fullfile(root, "docs", "xppaut.md")));
            for menu = ["Initial conds" "Continue" "Nullclines" "Dir.field/flow" ...
                    "Window/zoom" "phAse space" "Kinescope" "Graphic stuff" "nUmerics" ...
                    "File" "Parameters" "Erase" "Make window" "Text etc" "Sing pts" ...
                    "Viewaxes" "Xi vs t" "Restore" "3d params" "Bndry val" "Data Browser"]
                testCase.verifySubstring(page, "| " + menu);
            end
            testCase.verifySubstring(page, "No counterpart");
        end
    end
end
