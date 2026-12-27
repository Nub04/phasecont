classdef EaseSetButtonsTest < matlab.unittest.TestCase
    % Tests the buttons of the set blocks of an .ode file in the case bar of
    % phasecont.app.Studio (docs/SPEC.md, section 8ao). The windows are
    % hidden.

    properties (Constant)
        Text = join([
            "par a=1, b=2, total=3"
            "x'=-a*x+y"
            "y'=-b*y"
            "init x=1, y=1"
            "set fast {a=5, x=2, total=9}"
            "set odd {a = 7, b=4, dt=0.5, x=nothing, y=0.25}"
            "set nothing {}"
            "done"], newline)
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
        function st = window(testCase, text)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(phasecont.Model.fromSource(text), true);
        end

        function b = buttons(testCase, st)
            b = findobj(st.Figure, "Tag", "pc-set");
            testCase.assertNotEmpty(b);
            [~, order] = sort(arrayfun(@(h) h.Text, b, "UniformOutput", false));
            b = b(order);
        end

        function press(testCase, st, text)
            b = findobj(st.Figure, "Tag", "pc-set", "Text", text);
            testCase.assertNumElements(b, 1, text);
            b.ButtonPushedFcn(b, struct());
        end
    end

    methods (Test)
        function aSetWorksOnAOneVariableModelAMapAndADelayModel(testCase)
            nl = newline;
            texts = {"par a=1" + nl + "x'=-a*x" + nl + "init x=1" + nl + "set s {a=2, x=0.5}" + nl + "done"
                "par a=0.5" + nl + "x(t+1)=a*x" + nl + "init x=1" + nl + "set s {a=2, x=0.5}" + nl + "done"
                "par a=1, tau=1" + nl + "x'=-a*delay(x,tau)" + nl + "init x=1" + nl ...
                    + "set s {a=2, x=0.5}" + nl + "@ delay=2" + nl + "done"};
            for k = 1:numel(texts)
                st = testCase.window(texts{k});
                testCase.press(st, "Set: s");
                testCase.verifyEqual(st.Plane.Params(1), 2, texts{k});
                testCase.verifySubstring(st.Status, ...
                    "Set s of the file: a = 2; start values x = 0.5.");
                delete(st);
            end
        end

        function aSetOfStartValuesAloneIsUsedByRun(testCase)
            nl = newline;
            st = testCase.window("par a=1" + nl + "x'=-a*x" + nl + "init x=1" + nl ...
                + "set ic {x=2}" + nl + "done");
            before = numel(st.Plane.Items);
            testCase.press(st, "Set: ic");
            testCase.verifyEqual(st.Plane.Slice, 2);
            testCase.verifySubstring(st.Status, "Set ic of the file: start values x = 2.");
            testCase.verifyNumElements(st.Plane.Items, before);
            b = findobj(st.Figure, "Tag", "pc-run-initial");
            b.ButtonPushedFcn(b, struct());
            testCase.assertNumElements(st.Plane.Items, before + 1);
            testCase.verifyEqual(st.Plane.Items{end}.X0, 2);
        end

        function eachSetBlockHasAButton(testCase)
            st = testCase.window(testCase.Text);
            b = testCase.buttons(st);
            testCase.verifyEqual(sort(string({b.Text})), sort(["Set: fast" "Set: odd" "Set: nothing"]));
            fast = findobj(st.Figure, "Tag", "pc-set", "Text", "Set: fast");
            testCase.verifySubstring(string(fast.Tooltip), "a = 5, x = 2, total = 9");
            testCase.verifySubstring(string(fast.Tooltip), "not saved");
        end

        function aPressSetsParametersAndStartValues(testCase)
            st = testCase.window(testCase.Text);
            testCase.press(st, "Set: fast");
            p = st.Plane;
            testCase.verifyEqual(p.Params, [5; 2; 9]);
            testCase.verifyEqual(p.Slice, [2; 1]);
            testCase.verifySubstring(st.Status, ...
                "Set fast of the file: a = 5, total = 9; start values x = 2.");
            % total is a parameter here, so the set sets it.
            testCase.verifyFalse(contains(st.Status, "Left out, being"));
        end

        function whatIsLeftOutIsNamed(testCase)
            st = testCase.window(testCase.Text);
            testCase.press(st, "Set: odd");
            p = st.Plane;
            testCase.verifyEqual(p.Params, [1; 4; 3]);
            testCase.verifyEqual(p.Slice, [1; 0.25]);
            testCase.verifySubstring(st.Status, "Left out, being no parameter or variable: dt.");
            testCase.verifySubstring(st.Status, "Left out, XPPAUT reading no number there: a, x.");
        end

        function anEmptySetSaysThatItChangesNothing(testCase)
            st = testCase.window(testCase.Text);
            testCase.press(st, "Set: nothing");
            testCase.verifyEqual(st.Plane.Params, [1; 2; 3]);
            testCase.verifySubstring(st.Status, "changes nothing");
        end

        function twoBlocksOfOneNameAreNumbered(testCase)
            st = testCase.window("par a=1" + newline + "x'=-a*x" + newline ...
                + "set s {a=2}" + newline + "set s {a=3}" + newline + "done" + newline);
            testCase.press(st, "Set: s (2)");
            testCase.verifyEqual(st.Plane.Params, 3);
        end

        function aModelWithoutParametersStillShowsItsSets(testCase)
            st = testCase.window("x'=-x" + newline + "init x=1" + newline ...
                + "set far {x=4}" + newline + "done" + newline);
            b = findobj(st.Figure, "Tag", "pc-set");
            testCase.verifyEqual(string(b.Visible), "on");
            testCase.press(st, "Set: far");
            testCase.verifyEqual(st.Plane.Slice, 4);
            add = findobj(st.Figure, "Tag", "pc-case-add");
            testCase.verifyEqual(string(add.Enable), "off");
            testCase.verifySubstring(string(add.Tooltip), "no parameter");
        end

        function aSetButtonIsNotACase(testCase)
            st = testCase.window(testCase.Text);
            testCase.verifyEmpty(st.casesToSave());
            b = testCase.buttons(st);
            testCase.verifyTrue(all(arrayfun(@(h) isempty(h.ContextMenu), b)));
            add = findobj(st.Figure, "Tag", "pc-case-add");
            add.ButtonPushedFcn(add, struct());
            testCase.verifyNumElements(st.casesToSave(), 1);
            % Another model takes the buttons of the old file with it, and
            % the cases stay.
            st.openEdited(phasecont.Model.fromSource("par a=1" + newline + "u'=-a*u"), true);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-set"));
            testCase.verifyNumElements(st.casesToSave(), 1);
        end

        function aSessionKeepsNoButtonAndReopensTheSetsFromItsModel(testCase)
            st = testCase.window(testCase.Text);
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            file = fullfile(folder, "s.json");
            st.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), "pc-set"));
            st2 = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st2));
            st2.openSession(file);
            testCase.verifyNumElements(findobj(st2.Figure, "Tag", "pc-set"), 3);
        end
    end
end
