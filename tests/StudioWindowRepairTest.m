classdef StudioWindowRepairTest < matlab.unittest.TestCase
    % The Studio window itself: what a window without the editor says, the
    % size of the first window, the question about unsaved branches, what an
    % edit of the model removes, the theme Auto and the busy message.

    properties (Constant)
        One = "par a=1" + newline + "x'=a-x" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Two = "par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = open(testCase, text, varargin)
            st = phasecont.app.Studio(Visible = "off", Model = testCase.model(text), varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function branches(testCase, st, n)
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 3]);
            for k = 1:n
                r.start();
                testCase.assertTrue(r.waitRun(60));
            end
            testCase.assertNumElements(r.Branches, n);
        end
    end

    methods (Test)
        function aWindowWithoutTheEditorSaysHowToGetOne(testCase)
            pp = phasecont.app.PhasePlane(testCase.model(testCase.Two), Visible = "off");
            testCase.addTeardown(@() delete(pp));
            fig = findall(groot, "Type", "figure", "Tag", "pc-studio");
            testCase.assertNumElements(fig, 1);
            notes = findobj(fig, "Tag", "pc-note");
            texts = string(get(notes, "Text"));
            testCase.verifyFalse(any(contains(texts, "goes here")), join(texts, " | "));
            testCase.verifyTrue(any(contains(texts, "no equations editor") ...
                & contains(texts, "phasecont.app.Studio")), join(texts, " | "));
            open = findobj(fig, "Tag", "pc-tool-open");
            testCase.verifySubstring(string(open.Tooltip), "phasecont.app.Studio");
        end
    end
end
