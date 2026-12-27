classdef EaseFirstStepsTest < matlab.unittest.TestCase
    % Tests the card of first steps in an empty window of
    % phasecont.app.Studio (docs/SPEC.md, section 8ao). The windows are
    % hidden; the file dialog is the test hook GetFile.

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function st = window(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function push(testCase, st, tag)
            b = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(b, 1, "one control " + tag);
            b.ButtonPushedFcn(b, struct());
        end
    end

    methods (Test)
        function anEmptyWindowShowsTheFirstSteps(testCase)
            st = testCase.window();
            card = findobj(st.Figure, "Tag", "pc-first-steps");
            testCase.assertNumElements(card, 1);
            text = findobj(card, "Type", "uilabel");
            testCase.verifySubstring(string(text.Text), "Press Check");
            testCase.verifySubstring(string(text.Text), "Click in the plot");
            testCase.verifyNumElements(findobj(card, "Type", "uibutton"), 2);
        end

        function theCardGoesWithAModelAndComesBack(testCase)
            st = testCase.window();
            testCase.push(st, "pc-first-example");
            testCase.verifyEqual(st.Model.Variables, ["x" "y"]);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-first-steps"));
            st.Editor.setSource("x'=-x+" + newline + "done");
            testCase.verifyFalse(st.Editor.check());
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-first-steps"));
            delete(st.Plane);
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-first-steps"), 1);
        end

        function theFileButtonAsksForAFile(testCase)
            st = testCase.window();
            file = fullfile(testCase.Temp, "first.ode");
            writelines(["u'=-u"; "done"], file);
            [folder, name, ext] = fileparts(file);
            st.GetFile = @(varargin) deal(char(name + ext), [char(folder) filesep]);
            testCase.push(st, "pc-first-file");
            testCase.verifyEqual(st.Model.Variables, "u");
        end

        function aWindowWithoutTheEditorHasNoCard(testCase)
            st = testCase.window("Live", "Plane");
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-first-steps"));
        end
    end
end
