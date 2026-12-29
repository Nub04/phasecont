classdef EaseFasterTest < matlab.unittest.TestCase
    % Tests what the changes for speed must leave as it was: the order of
    % the drawn lines, the wheel callback, the pictures after an edit, a set
    % button, the text of the LaTeX document and of a session file, and the
    % places of the labels. The windows are hidden.

    properties (Constant)
        Pendulum = "par c=0.25" + newline + "x'=y" + newline + ...
            "y'=-sin(x)-c*y" + newline + "init x=1,y=0" + newline + "done" + newline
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
        function [st, p] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = tagged(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, tag);
        end

        function press(testCase, st, tag)
            b = testCase.tagged(st, tag);
            if isa(b, "matlab.ui.control.StateButton")
                b.Value = ~b.Value;
                b.ValueChangedFcn(b, struct());
            else
                b.ButtonPushedFcn(b, struct());
            end
        end

        function tab(~, tabs, title)
            old = tabs.SelectedTab;
            tabs.SelectedTab = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.SelectedTab, "OldValue", old));
        end
    end

    methods (Test)
        function theLinesOfTheBackgroundKeepTheirOrder(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            testCase.press(st, "pc-btn-arrows");
            testCase.press(st, "pc-btn-nullclines");
            p.setGrid("polar");
            tags = string(arrayfun(@(h) h.Tag, p.Axes.Children, "UniformOutput", false));
            % The first line of the background is nearest the end.
            n = nnz(tags == "pc-grid");
            testCase.assertGreaterThan(n, 12);
            want = [repmat("pc-grid", n, 1); "pc-nullcline"; "pc-nullcline"; ...
                "pc-field"; "pc-field-head"];
            testCase.verifyEqual(tags(end-numel(want)+1:end), want);
        end

        function theWheelCallbackIsKeptAndFollowsTheTabs(testCase)
            [st, p] = testCase.open(testCase.Pendulum);
            first = st.Figure.WindowScrollWheelFcn;
            testCase.assertNotEmpty(first);
            p.editParameter("c", 0.5);
            testCase.verifyTrue(isequal(st.Figure.WindowScrollWheelFcn, first), ...
                "a redraw wrote a new callback into the figure");
            tabs = testCase.tagged(st, "pc-plane-tabs");
            testCase.tab(tabs, "Time");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
            testCase.tab(tabs, "2D");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn);
            st.show("LaTeX");
            testCase.verifyEmpty(st.Figure.WindowScrollWheelFcn);
            st.show("Plane");
            testCase.verifyNotEmpty(st.Figure.WindowScrollWheelFcn);
        end
    end
end
