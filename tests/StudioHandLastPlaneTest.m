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
        % ---- an equilibrium between two close ones ----

        function theZeroBetweenTwoCloseOnesIsFound(testCase)
            [st, p] = testCase.open(testCase.Close);
            for r = [1e-4 0.001 0.00308]
                p.setParameter("r", r);
                p.setWindow([-1.2 0.9 -1.2 0.9]);
                u = sort(arrayfun(@(q) q.U(1), p.AutoEquilibria));
                testCase.verifyEqual(u, [-sqrt(r) 0 sqrt(r)], ...
                    sprintf("r = %g: %s", r, mat2str(u)), AbsTol = 1e-8);
                % The two of the search stay, bit for bit and first.
                pts = phasecont.equilibria(p.Model, Window = [-1.2 0.9], Params = r);
                testCase.assertNumElements(pts, 2);
                testCase.verifyEqual([p.AutoEquilibria(1:2).U], [pts.U]);
                testCase.verifyEqual([p.AutoEquilibria(1:2).Eigenvalues], [pts.Eigenvalues]);
            end
            % The point that was added is named after them.
            p.selectPoint(3);
            testCase.verifySubstring(st.Status, "Point P3: unstable at x = ");
        end

        function theFixedPointBetweenTwoCloseOnesIsFound(testCase)
            [~, p] = testCase.open("par r=0.001" + newline + "x(t+1)=x+r*x-x^3" + newline ...
                + "init x=0.5" + newline + "done" + newline);
            p.setWindow([-1.2 0.9 -1.2 0.9]);
            u = sort(arrayfun(@(q) q.U(1), p.AutoEquilibria));
            testCase.verifyEqual(u, [-sqrt(0.001) 0 sqrt(0.001)], AbsTol = 1e-8);
        end

        function aPoleAJumpAndADoubleZeroAddNothing(testCase)
            % Each has two zeros with the same sign of F' as neighbours, or a
            % double zero that the solve finds a little beside its place.
            cases = ["x'=1/x-x" "x'=x-1/x" "x'=x+1-2*heav(x)" "x'=x*(x-1)^2" ...
                "x'=x^3-2*x^2+x" "x(t+1)=x+x*(x-1)^2" "x(t+1)=x^3-2*x^2+2*x"];
            for c = cases
                [~, p] = testCase.open(c + newline + "init x=0.5" + newline + "done" + newline);
                for w = {[-2 2], [-1.2 3], [-1.5 1.7]}
                    p.setWindow([w{1} w{1}]);
                    testCase.verifyNumElements(p.AutoEquilibria, 2, ...
                        c + " over " + mat2str(w{1}) + ": " + mat2str([p.AutoEquilibria.U], 8));
                end
            end
        end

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

        % ---- the pick on a big step of a parameter ----

        function aPickedSidePointStaysOnABigStep(testCase)
            % The pitchfork: the side points move like sqrt(r), the point
            % between them stays.
            [st, p] = testCase.open("par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.pickAt(p, [1; 0]);
            name = extractBetween(st.Status, "Point ", ":");
            testCase.assertNotEmpty(name);
            for r = [0.1 1 0.001 2]
                p.editParameter("r", r);
                testCase.assertNotEmpty(p.SelectedPoint, sprintf("r = %g: %s", r, st.Status));
                testCase.verifyEqual(p.SelectedPoint.U, [sqrt(r); 0], AbsTol = 1e-8);
                testCase.verifySubstring(st.Status, name + " stays picked.");
            end
        end

        function whetherAPickIsFollowedDoesNotDependOnTheClock(testCase)
            % On a busy machine, or on the first change, a part can take
            % longer than a step of a slider may.
            [st, p] = testCase.open("par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.pickAt(p, [1; 0]);
            p.DragBudget = 0;
            p.editParameter("r", 0.1);
            testCase.assertNotEmpty(p.SelectedPoint, st.Status);
            testCase.verifyEqual(p.SelectedPoint.U, [sqrt(0.1); 0], AbsTol = 1e-8);
        end

        function aSaddleBesideAnotherPointKeepsItsManifoldsOnABigStep(testCase)
            % The transcritical: the saddle at x = m goes past the middle
            % between itself and the point at 0.
            [st, p] = testCase.open("par m=-0.5" + newline + "x'=m*x-x^2" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-1,xhi=1,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            testCase.pickAt(p, [-0.5; 0]);
            name = extractBetween(st.Status, "Point ", ":");
            p.drawManifolds();
            n = numel(findobj(p.Axes, "Tag", "pc-manifold"));
            testCase.assertGreaterThan(n, 0, p.Status);
            p.editParameter("m", -0.1);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), n, st.Status);
            testCase.assertNotEmpty(p.SelectedPoint, st.Status);
            testCase.verifyEqual(p.SelectedPoint.U, [-0.1; 0], AbsTol = 1e-8);
            testCase.verifySubstring(st.Status, name + " stays picked.");
            testCase.verifySubstring(st.Status, "The manifolds were drawn again");
        end

        function aBigStepInPolarCoordinatesKeepsTheName(testCase)
            [st, p] = testCase.open("par m=1" + newline + "x'=x*(m-x^2)" + newline + "y'=-y" ...
                + newline + "@ xlo=-2,xhi=2,ylo=-2,yhi=2" + newline + "done" + newline);
            p.setWindow([-2 2 -2 2]);
            p.setCoordinates("polar", "math");
            testCase.pickAt(p, [1; 0]);
            name = extractBetween(st.Status, "Point ", ":");
            testCase.assertNotEmpty(name);
            p.editParameter("m", 0.5);
            testCase.assertNotEmpty(p.SelectedPoint, st.Status);
            testCase.verifyEqual(p.SelectedPoint.U, [sqrt(0.5); 0], AbsTol = 1e-8);
            testCase.verifySubstring(st.Status, name + " stays picked.");
        end

        function aFollowedPickNeverGoesToTheOtherSideOfAFold(testCase)
            % The fold x' = r - (x - 3r)^2 in a window that leaves out one
            % side of it at r = 2.2: no other point says where that side is.
            [st, p] = testCase.open("par r=2.2" + newline + "x'=r-(x-3*r)^2" + newline ...
                + "y'=-y" + newline + "init x=0.5, y=1" + newline + "done" + newline);
            p.setWindow([-6 8 -2 2]);
            lower = @(r) [3*r - sqrt(r); 0];
            testCase.pickAt(p, lower(2.2));
            p.editParameter("r", 0.001);
            testCase.assertNotEmpty(p.SelectedPoint, st.Status);
            testCase.verifyEqual(p.SelectedPoint.U, lower(0.001), AbsTol = 1e-8);
            % The upper side leaves the window: nothing stays picked.
            p.setParameter("r", 0.8);
            testCase.pickAt(p, [3*0.8 + sqrt(0.8); 0]);
            p.editParameter("r", 2.2);
            testCase.verifyEmpty(p.SelectedPoint, st.Status);
            testCase.verifySubstring(st.Status, "is no longer picked");
        end

        function aPointThatVanishesOrMergesIsStillDropped(testCase)
            % Down through the pitchfork the side points end in the middle
            % one; across the transcritical they pass each other. Neither is
            % followed.
            [st, p] = testCase.open("par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.pickAt(p, [1; 0]);
            p.editParameter("r", -1);
            testCase.verifyEmpty(p.SelectedPoint);
            testCase.verifySubstring(st.Status, "is no longer picked");

            [st, p] = testCase.open("par m=-0.5" + newline + "x'=m*x-x^2" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-1,xhi=1,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            testCase.pickAt(p, [-0.5; 0]);
            p.editParameter("m", 0.5);
            testCase.verifyEmpty(p.SelectedPoint, st.Status);
            testCase.verifySubstring(st.Status, "is no longer picked");
        end

        % ---- a slider whose step jumps ----

        function aSliderStepThatJumpsKeepsThePickAndTheManifolds(testCase)
            % A click on the track of a slider sends the new value as a held
            % step and then as the release.
            [st, p] = testCase.open("par m=-0.5" + newline + "x'=m*x-x^2" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-1,xhi=1,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            testCase.pickAt(p, [-0.5; 0]);
            name = extractBetween(st.Status, "Point ", ":");
            p.drawManifolds();
            n = numel(findobj(p.Axes, "Tag", "pc-manifold"));
            testCase.assertGreaterThan(n, 0, p.Status);
            p.dragParameter("m", -0.1, false);
            p.dragParameter("m", -0.1, true);
            testCase.assertNotEmpty(p.SelectedPoint, st.Status);
            testCase.verifyEqual(p.SelectedPoint.U, [-0.1; 0], AbsTol = 1e-8);
            testCase.verifySubstring(st.Status, name + " stays picked.");
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-manifold"), n, st.Status);
            testCase.verifyFalse(contains(st.Status, "were removed"), st.Status);
        end

        function aPointThatMergesUnderAHeldSliderStaysDropped(testCase)
            % Across the transcritical the two points pass each other.
            [st, p] = testCase.open("par m=-0.5" + newline + "x'=m*x-x^2" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-1,xhi=1,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-1 1 -1 1]);
            testCase.pickAt(p, [-0.5; 0]);
            p.dragParameter("m", 0.5, false);
            p.dragParameter("m", 0.5, true);
            testCase.verifyEmpty(p.SelectedPoint, st.Status);
            testCase.verifySubstring(st.Status, "is no longer picked");
        end

        function aPickLostUnderAHeldSliderIsForgottenByAnotherChange(testCase)
            [~, p] = testCase.open("par r=1" + newline + "x'=r*x-x^3" + newline + "y'=-y" ...
                + newline + "init x=0.5, y=1" + newline + "@ xlo=-2,xhi=2,ylo=-1,yhi=1" ...
                + newline + "done" + newline);
            p.setWindow([-2 2 -1 1]);
            testCase.pickAt(p, [1; 0]);
            p.dragParameter("r", 0.1, false);
            testCase.assertEmpty(p.SelectedPoint);
            % A script sets the value: the drag is over.
            p.setParameter("r", 1);
            p.editParameter("r", 0.5);
            testCase.verifyEmpty(p.SelectedPoint);
        end

        % ---- the range boxes ----

        function theRangeBoxesHoldALongNumber(testCase)
            [st, p] = testCase.open(testCase.Turns);
            st.Figure.Position = [50 50 1100 700];
            st.applyLayout();
            more = testCase.one(st, "pc-more");
            more.Value = true;
            more.ValueChangedFcn(more, struct());
            p.setWindow([-0.0001235 0.0001235 -0.0001235 0.0001235]);
            % The boxes of the orbit panel have tags, those of the ranges none.
            fields = findobj(st.Figure, "Type", "uinumericeditfield", "Value", -0.0001235, "Tag", "");
            testCase.assertNumElements(fields, 2);
            testCase.waitForLayout(fields(1).Parent);
            for k = 1:2
                row = getpixelposition(fields(k).Parent, true);
                place = getpixelposition(fields(k), true);
                % -0.0001235 was cut in a box of 58 pixels.
                testCase.verifyGreaterThanOrEqual(place(3), 75);
                testCase.verifyLessThanOrEqual(place(1) + place(3), row(1) + row(3) + 1);
            end
            % The label of a row stands in the row, in front of its boxes.
            for k = 1:2
                words = findobj(fields(k).Parent, "Type", "uilabel");
                label = words(arrayfun(@(h) endsWith(string(h.Text), " from"), words));
                testCase.assertNumElements(label, 1);
                place = getpixelposition(fields(k), true);
                left = getpixelposition(label, true);
                testCase.verifyLessThanOrEqual(left(1) + left(3), place(1) + 1);
            end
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
