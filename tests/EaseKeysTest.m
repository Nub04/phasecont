classdef EaseKeysTest < matlab.unittest.TestCase
    % Tests the keys of phasecont.app.Studio and the removal of runs that
    % can be taken back (docs/SPEC.md, section 8ao). The windows are
    % hidden, so no test types into a box; the keys are given to the
    % window as its WindowKeyPressFcn gets them.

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

    methods (Test)
        function theHelpNamesTheKeys(testCase)
            text = string(help("phasecont.app.Studio"));
            for key = ["Keys and mouse" "Ctrl+S" "Ctrl+O" "Ctrl+Enter" "F5" "F8" "Shift+F8"]
                testCase.verifySubstring(text, key);
            end
        end

        function ctrlSSavesAndCtrlOOpens(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            file = fullfile(testCase.Temp, "keys.pcsession.json");
            st.PutFile = @(varargin) deal('keys.pcsession.json', char(testCase.Temp + filesep));
            testCase.press(st, "s", "control");
            testCase.verifyTrue(isfile(file));
            testCase.verifySubstring(st.Status, "Saved the session to ");
            st.Plane.clear();
            st.GetFile = @(varargin) deal('keys.pcsession.json', char(testCase.Temp + filesep));
            testCase.press(st, "o", "command");
            testCase.verifyEqual(numel(st.Plane.Items), 1);
        end

        function aKeyThatCannotWorkSaysWhy(testCase)
            st = testCase.window();
            testCase.press(st, "s", "control");
            testCase.verifyEqual(st.Status, "Ctrl+S: there is nothing to save yet. Open a model first.");
            testCase.press(st, "f5");
            testCase.verifyEqual(st.Status, "F5: there is nothing to run yet. Open a model first.");
            testCase.press(st, "f8");
            testCase.verifyEqual(st.Status, "There is no phase plane yet. Open a model first.");
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            st.setBusy(true);
            testCase.addTeardown(@() st.setBusy(false));
            testCase.press(st, "f5");
            testCase.verifyEqual(st.Status, "A run is going, so the key does nothing. " ...
                + "Wait for it to end, or press Cancel.");
            testCase.verifyEqual(numel(st.Plane.Items), 1);
        end

        function otherKeysDoNothing(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            before = st.Status;
            items = numel(st.Plane.Items);
            testCase.press(st, "s");
            testCase.press(st, "return");
            testCase.press(st, "z", "control");
            testCase.press(st, "s", ["control" "alt"]);
            testCase.press(st, "f8", "control");
            testCase.verifyEqual(st.Status, before);
            testCase.verifyEqual(numel(st.Plane.Items), items);
        end

        function ctrlEnterChecks(testCase)
            st = testCase.window();
            st.Editor.setEquations("x' = -x");
            testCase.press(st, "return", "control");
            testCase.assertNotEmpty(st.Model);
            testCase.verifyEqual(st.Model.Variables, "x");
        end

        function f5Runs(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            n = numel(st.Plane.Items);
            testCase.press(st, "f5");
            testCase.verifyGreaterThan(numel(st.Plane.Items), n);
        end

        function f8RemovesTheLastRunAndShiftF8BringsItBack(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            st.Plane.clickAt(0.5, 0.5);
            all = st.Plane.Items;
            testCase.assertEqual(numel(all), 2);
            color = testCase.colors(st);
            testCase.press(st, "f8");
            testCase.verifyEqual(numel(st.Plane.Items), 1);
            testCase.verifySubstring(st.Status, "Removed the last run, from (0.5, 0.5)");
            testCase.verifySubstring(st.Status, "Shift+F8 brings it back.");
            testCase.press(st, "f8", "shift");
            testCase.verifyEqual(numel(st.Plane.Items), 2);
            testCase.verifyTrue(st.Plane.Items{2} == all{2}, "the same run, not a new one");
            testCase.verifyEqual(testCase.colors(st), color);
            testCase.verifyEqual(st.Status, "Brought back 1 item.");
            testCase.press(st, "f8", "shift");
            testCase.verifyEqual(st.Status, "There is nothing to bring back.");
        end

        function aRunOfBothDirectionsGoesAsOne(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clear();
            st.Plane.setDirection("Both");
            st.Plane.clickAt(0.5, 0.5);
            testCase.assertEqual(numel(st.Plane.Items), 2);
            testCase.press(st, "f8");
            testCase.verifyEmpty(st.Plane.Items);
            testCase.press(st, "f8");
            testCase.verifyEqual(st.Status, "There is no run to remove.");
            testCase.press(st, "f8", "shift");
            testCase.verifyEqual(numel(st.Plane.Items), 2);
        end

        function shiftF8BringsBackWhatClearRemoved(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            st.Plane.setClickMode("Equilibrium");
            st.Plane.clickAt(0.1, 0.1);
            n = numel(st.Plane.Items);
            testCase.assertEqual(n, 2);
            st.Plane.clear();
            testCase.press(st, "f8", "shift");
            testCase.verifyEqual(numel(st.Plane.Items), n);
            testCase.verifyEqual(st.Status, "Brought back 2 items.");
        end

        function nothingComesBackAtOtherParameters(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            st.Plane.clear();
            st.Plane.setParameter("a", 2);
            testCase.press(st, "f8", "shift");
            testCase.verifyEmpty(st.Plane.Items);
            testCase.verifySubstring(st.Status, "other parameter or slice values");
            st.Plane.setParameter("a", 1);
            testCase.press(st, "f8", "shift");
            testCase.verifyEqual(numel(st.Plane.Items), 1);
        end

        function aBroughtBackRunFollowsTheStartSlider(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            p = st.Plane;
            p.clear();
            p.runInitial();
            p.clear();
            testCase.press(st, "f8", "shift");
            p.dragStart("x", 1.3);
            testCase.verifyNumElements(p.Items, 1);
            testCase.verifyEqual(p.Items{1}.X0(1), 1.3);
            testCase.press(st, "f8");
            testCase.press(st, "f8", "shift");
            p.dragStart("x", 1.6);
            testCase.verifyNumElements(p.Items, 1);
            testCase.verifyEqual(p.Items{1}.X0(1), 1.6);
        end

        function aRunMadeSinceTheRemovalStaysTheStartRun(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            p = st.Plane;
            p.clear();
            p.runInitial();
            testCase.press(st, "f8");
            p.setStart("x", 2);
            p.runInitial();
            testCase.press(st, "f8", "shift");
            testCase.assertNumElements(p.Items, 2);
            p.dragStart("x", 1.2);
            x0 = sort(cellfun(@(c) c.X0(1), p.Items));
            testCase.verifyEqual(x0, [1 1.2]);
        end

        function aTypedStartValueDoesNotHoldBackTheRemovedRun(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            p = st.Plane;
            p.clear();
            p.runInitial();
            testCase.press(st, "f8");
            p.setStart("x", 2.2);
            testCase.press(st, "f8", "shift");
            testCase.verifyNumElements(p.Items, 1);
            testCase.verifyEqual(st.Status, "Brought back 1 item.");
        end

        function nothingComesBackAtOtherSliceValues(testCase)
            st = testCase.window();
            st.openModel(phasecont.Model.fromSource("x'=y" + newline + "y'=-x" + newline ...
                + "z'=-z" + newline + "init x=1,y=0,z=1" + newline + "done"));
            p = st.Plane;
            p.clear();
            p.runInitial();
            testCase.press(st, "f8");
            p.setStart("z", 3);
            testCase.press(st, "f8", "shift");
            testCase.verifyEmpty(p.Items);
            testCase.verifySubstring(st.Status, "other parameter or slice values");
        end

        function nothingComesBackForAnotherModel(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.Plane.clickAt(1, 0);
            st.Plane.clear();
            st.openModel(phasecont.Model.fromSource("u' = -u" + newline + "init u=1" + newline + "done"));
            testCase.press(st, "f8", "shift");
            testCase.verifyEqual(st.Status, "There is nothing to bring back.");
        end

        function onMapsOneVariableAndDelayModels(testCase)
            st = testCase.window();
            for src = ["x(t+1)=r*x*(1-x)" + newline + "par r=2.8" + newline + "init x=0.2" ...
                    "x'=1-x" + newline + "init x=0.2"]
                st.openModel(phasecont.Model.fromSource(src + newline + "done"));
                st.Plane.clear();
                if st.Model.IsMap
                    testCase.press(st, "f5");
                    testCase.verifyEqual(st.Status, "Enter the number of iterates N first.");
                    st.Plane.setT(10);
                end
                testCase.press(st, "f5");
                testCase.verifyNumElements(st.Plane.Items, 1, src);
                testCase.press(st, "f8");
                testCase.verifyEmpty(st.Plane.Items, src);
                testCase.press(st, "f8", "shift");
                testCase.verifyNumElements(st.Plane.Items, 1, src);
            end
            st.openModel(phasecont.Model.fromSource("par a=1" + newline ...
                + "x'=-a*delay(x,1)" + newline + "init x=1" + newline + "done"));
            testCase.press(st, "f5");
            testCase.verifyEqual(st.Status, "F5: A delay model starts runs in the Run tab.");
        end

        function onTheLatexTabCtrlSSavesTheDocument(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            st.show("LaTeX");
            file = fullfile(testCase.Temp, "doc.tex");
            st.PutFile = @(varargin) deal('doc.tex', char(testCase.Temp + filesep));
            testCase.press(st, "s", "control");
            testCase.verifyTrue(isfile(file));
            testCase.press(st, "f5");
            testCase.verifyEqual(st.Status, "F5: Run is on the Workspace tab.");
        end

        function aSavedPictureHasNoKeys(testCase)
            st = testCase.window();
            testCase.verifyNotEmpty(st.Figure.WindowKeyPressFcn);
            phasecont.app.Studio.savedPicture(st.Figure);
            testCase.verifyEmpty(st.Figure.WindowKeyPressFcn);
        end

        function theButtonsNameTheirKeys(testCase)
            st = testCase.window();
            st.openModel(testCase.oscillator());
            want = ["pc-tool-open" "Ctrl+O"; "pc-tool-save-session" "Ctrl+S"; ...
                "pc-editor-check" "Ctrl+Enter"; "pc-run-initial" "F5"];
            for k = 1:size(want, 1)
                b = findall(st.Figure, "Tag", want(k, 1));
                testCase.assertNumElements(b, 1, want(k, 1));
                testCase.verifySubstring(string(b.Tooltip), want(k, 2));
            end
        end
    end

    methods
        function st = window(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
        end


        function m = oscillator(~)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=y" + newline ...
                + "y'=-a*x" + newline + "init x=1,y=0" + newline + "done");
        end

        function press(~, st, key, held)
            if nargin < 4
                held = strings(1, 0);
            end
            act = st.Figure.WindowKeyPressFcn;
            act(st.Figure, struct("Key", char(key), "Modifier", {cellstr(held)}));
            drawnow;
        end

        function c = colors(~, st)
            h = findall(st.Figure, "Tag", "pc-trajectory");
            c = sortrows(vertcat(h.Color));
        end
    end
end
