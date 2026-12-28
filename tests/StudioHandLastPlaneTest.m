classdef StudioHandLastPlaneTest < matlab.unittest.TestCase
    % Faults that the last check of release 1.1.1 left open in the phase
    % plane and the window. The windows are hidden.

    properties (Constant)
        Logistic = "par r=2.5" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.2" ...
            + newline + "done" + newline
        Close = "par r=1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" ...
            + newline + "done" + newline
        % The origin is a saddle for b > 0 and a stable node for b < 0.
        Turns = "par b=1" + newline + "x'=x*(b-x)" + newline + "y'=-y" + newline ...
            + "init x=0.5, y=1" + newline + "done" + newline
    end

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
        end
    end

    methods (TestMethodSetup)
        function temporaryFolder(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, p] = open(testCase, text)
            % A model as the window opens it: with its opening picture.
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.openEdited(m, true);
            p = st.Plane;
        end

        function waitForLayout(testCase, row)
            % A hidden window lays out in steps, some seconds after the
            % call. A row reports 100 pixels, its width when it was
            % made, until the first one. Wait until the row has then
            % stood still for 2 s.
            t = tic;
            last = [];
            same = 0;
            while same < 8 && toc(t) < 90
                pause(0.25);
                drawnow;
                place = getpixelposition(row, true);
                same = (same + 1) * (place(3) ~= 100 && isequal(place, last));
                last = place;
            end
            testCase.assertEqual(same, 8, "the window did not lay out");
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function pickAt(testCase, p, u)
            % Pick the row of the Points list that lies at U.
            d = arrayfun(@(q) norm(q.U(:) - u(:)), p.AutoEquilibria);
            [near, k] = min(d);
            testCase.assertLessThan(near, 1e-6);
            p.selectPoint(k);
        end

        function said = noSeed(testCase, st)
            said = "";
            try
                st.Runner.start();
            catch err
                said = string(err.message);
                testCase.verifyEqual(string(err.identifier), "phasecont:app:noSeed");
            end
            testCase.assertNotEqual(said, "", "Start did not ask for a seed");
        end
    end

    methods (Test)
        % ---- a saddle that turns into a node ----

        function aSaddleThatTurnedIntoANodeIsSaid(testCase)
            [~, p] = testCase.open(testCase.Turns);
            testCase.pickAt(p, [0; 0]);
            p.drawManifolds();
            testCase.assertNotEmpty(findobj(p.Axes, "Tag", "pc-manifold"), p.Status);
            p.editParameter("b", -0.5);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-manifold"));
            testCase.verifySubstring(p.Status, "The manifolds were removed: P1 is no longer " ...
                + "a saddle (now: stable node).");
            testCase.verifyFalse(contains(p.Status, "not in the new list"), p.Status);
            % The next change says nothing of it.
            p.editParameter("b", -0.7);
            testCase.verifyFalse(contains(p.Status, "saddle ("), p.Status);
        end

        function aSaddleThatTurnedWhileASliderIsHeldIsSaid(testCase)
            [~, p] = testCase.open(testCase.Turns);
            testCase.pickAt(p, [0; 0]);
            p.drawManifolds();
            p.dragParameter("b", -0.5, false);
            p.dragParameter("b", -0.5, true);
            testCase.verifySubstring(p.Status, "P1 is no longer a saddle (now: stable node).");
            testCase.verifyFalse(contains(p.Status, "not in the new list"), p.Status);
        end

        % ---- Start with no seed on a cobweb ----

        function aWindowCobwebDoesNotSayThatItHasNoList(testCase)
            [st, p] = testCase.open(testCase.Logistic);
            testCase.assertNotEmpty(p.AutoEquilibria);
            said = testCase.noSeed(st);
            testCase.verifyFalse(contains(said, "no Points list"), said);
            testCase.verifySubstring(said, "Pick a row of the Points list");
            p.setWindow([2 3 2 3]);
            testCase.assertEmpty(p.AutoEquilibria);
            testCase.verifySubstring(testCase.noSeed(st), "The Points list is empty");
            box = testCase.one(st, "pc-auto-box");
            box.Value = false;
            box.ValueChangedFcn(box, struct());
            testCase.verifySubstring(testCase.noSeed(st), "Find fixed points is off");
        end

        function aScriptCobwebStillHasNoList(testCase)
            m = phasecont.Model.fromSource(testCase.Logistic);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            testCase.assertEmpty(st.Plane.AutoEquilibria);
            testCase.verifySubstring(testCase.noSeed(st), "A cobweb has no Points list");
        end

        % ---- an empty model file ----

        function anEmptyFileSaysOnceWhatIsWrongAndWhatToDo(testCase)
            [st, ~] = testCase.open(testCase.Turns);
            empty = fullfile(testCase.Temp, "empty.ode");
            fclose(fopen(empty, "w"));
            testCase.verifyFalse(st.Editor.openAsked(empty));
            list = findobj(st.Panels.Model, "Type", "uilistbox");
            testCase.verifyEqual(string(list.Items), "empty.ode is empty.");
            testCase.verifyEqual(st.Editor.Status, ...
                "Open another file, or type a model here and press Check.");
            % The line of the window names the file.
            testCase.verifyEqual(st.Status, "empty.ode is empty.");
        end
    end
end
