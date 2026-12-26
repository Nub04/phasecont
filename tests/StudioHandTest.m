classdef StudioHandTest < matlab.unittest.TestCase
    % Faults that a user finds with the mouse and the keyboard in
    % phasecont.app.Studio. The windows are hidden: a gesture is played by
    % the callbacks that the window runs for it.

    properties (Constant)
        Lorenz = "par s=10,r=28,b=2.667" + newline + "x'=s*(y-x)" + newline ...
            + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline ...
            + "init x=1,y=1,z=1" + newline + "done" + newline
        Predator = "par K=4,d=0.5" + newline + "x'=x*(1-x/K)-x*y/(1+x)" + newline ...
            + "y'=-d*y+x*y/(1+x)" + newline + "init x=1,y=1" + newline + "done" + newline
        Duffing = "par a=2" + newline + "x'=y" + newline + "y'=a*x-y-x^3" + newline ...
            + "done" + newline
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
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(m, true);
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function choose(testCase, st, title)
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function more(testCase, st)
            b = testCase.one(st, "pc-more");
            b.Value = ~b.Value;
            b.ValueChangedFcn(b, struct());
        end

        function s = pointNames(testCase, st)
            % The name in the Points list of each state, one "name x y" each.
            tbl = testCase.one(st, "pc-auto-table");
            s = strings(1, size(tbl.Data, 1));
            names = string(tbl.RowName);
            for k = 1:numel(s)
                s(k) = names(k) + sprintf(" %.4f %.4f", tbl.Data{k, 1}, tbl.Data{k, 2});
            end
            s = sort(s);
        end
    end

    methods (Test)
        % ---- the knob of a slider ----

        function aKnobLetGoWhereItStartedIsFree(testCase)
            % Out to 3 and back to 2 sends no ValueChanged: the release of
            % the mouse button ends the drag.
            [st, p] = testCase.open(testCase.Duffing);
            p.clickAt(0.5, 0.5);
            p.clickAt(-0.5, -0.5);
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangingFcn(s, struct("Value", 3));
            s.ValueChangingFcn(s, struct("Value", 2));
            p.releaseSliders();
            testCase.verifyFalse(contains(p.Status, "still to compute"), p.Status);
            p.setParameter("a", 1.5);
            testCase.verifyEqual(s.Value, 1.5, "the knob follows again");
        end

    end
end
