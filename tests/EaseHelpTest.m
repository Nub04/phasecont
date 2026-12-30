classdef EaseHelpTest < matlab.unittest.TestCase
    % The class help of the Studio window and of the LaTeX tab names their
    % public methods.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (Test)
        function theMethodListsNameThePublicMethods(testCase)
            % The methods that the panels call on the window to lay it out
            % are not for the user and are not listed.
            inside = ["diagramChanged" "settleLayout"];
            for cls = ["phasecont.app.Studio" "phasecont.app.LatexStudio"]
                mc = meta.class.fromName(cls);
                text = string(help(cls));
                text = extractAfter(text, "Methods");
                testCase.assertNotEmpty(char(text), cls);
                missing = strings(1, 0);
                for f = reshape(mc.MethodList, 1, [])
                    if f.DefiningClass ~= mc || ~isequal(f.Access, 'public') || f.Hidden ...
                            || f.Static || f.Name == extractAfter(cls, "app.") ...
                            || startsWith(f.Name, ["get." "set."]) || any(f.Name == inside)
                        continue
                    end
                    if isempty(regexp(text, "\<" + f.Name + "\>", "once"))
                        missing(end+1) = string(f.Name); %#ok<AGROW>
                    end
                end
                testCase.verifyEmpty(missing, cls + ": " + join(missing, ", "));
            end
        end
    end
end
