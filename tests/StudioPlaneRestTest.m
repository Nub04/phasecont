classdef StudioPlaneRestTest < matlab.unittest.TestCase
    % Smaller repairs of the phase plane of the Studio window: the window of
    % an XPPAUT time plot, the T box of the Ensemble tab, status lines and the
    % colors of a popped out plot. The windows are hidden.

    properties (Constant)
        Line2 = "par a=0" + newline + "x'=a-x" + newline + "y'=-y" + newline + "done" + newline
        % No equilibrium: x' is 1 or more.
        None = "x'=1+x^2" + newline + "y'=-y" + newline + "done" + newline
        % The one equilibrium is far outside the window.
        Far = "x'=x-10" + newline + "y'=-y" + newline + "done" + newline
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

        function st = open(testCase, text)
            m = testCase.model(text);
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end
    end

    methods (Test)
        function theLimitsOfATimePlotAreNotStateLimits(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            text = string(fileread(fullfile(root, "toolbox", "examples", "fitzhugh_nagumo.ode")));
            testCase.assertSubstring(text, "xp=t");
            st = testCase.open(text);
            plain = testCase.open(erase(text, ",xlo=0,xhi=200,ylo=-2.5,yhi=2.5"));
            testCase.verifyEqual(st.Plane.Window, plain.Plane.Window);
            testCase.verifyLessThan(st.Plane.Window(2), 10);
        end

        function aPhaseLineOfATimePlotKeepsItsOwnRange(testCase)
            text = "x'=1-x" + newline + "init x=0.5" + newline;
            st = testCase.open(text + "@ xp=t,yp=x,xlo=0,xhi=200,ylo=0,yhi=2" + newline + "done" + newline);
            plain = testCase.open(text + "done" + newline);
            testCase.verifyEqual(st.Plane.Window, plain.Plane.Window);
        end

        function theTBoxOfTheEnsembleTabFollowsThePlane(testCase)
            st = testCase.open(testCase.Line2);
            box = testCase.one(st, "pc-ens-t");
            st.Plane.setT(7);
            testCase.verifyEqual(string(box.Value), "7");
            st.Plane.editT(8);
            testCase.verifyEqual(string(box.Value), "8");
            st.Plane.dragT(9, true);
            testCase.verifyEqual(string(box.Value), "9");
            % An edit of the model keeps the T of the plane.
            m = testCase.model("par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline + "done" + newline);
            st.openEdited(m, false);
            testCase.assertEqual(st.Plane.T, 9);
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-t").Value), "9");
        end

        function aTimePlotFileIsNotSaidToNameNoVariable(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            st = testCase.open(string(fileread(fullfile(root, "toolbox", "examples", "fitzhugh_nagumo.ode"))));
            notes = strjoin(st.Plane.Notes, " ");
            testCase.verifyFalse(contains(notes, "is not a variable"), notes);
            testCase.verifyFalse(contains(notes, "coincide"), notes);
            testCase.verifyEqual([st.Plane.XIndex st.Plane.YIndex], [1 2]);
        end

        function aNewTKeepsTheMarksOfAnEnsemble(testCase)
            % The marks do not depend on T: a step of the slider of T
            % must not draw them again.
            st = testCase.open(testCase.Line2);
            e = st.Ensembler;
            e.setGrid(3);
            e.start();
            testCase.assertTrue(e.waitRun(60));
            marks = findobj(st.Plane.Axes, "-regexp", "Tag", "^pc-ensemble-");
            testCase.assertNotEmpty(marks);
            st.Plane.dragT(9, false);
            st.Plane.setT(7);
            testCase.verifyTrue(all(isvalid(marks)));
            testCase.verifyEqual(string(testCase.one(st, "pc-ens-t").Value), "7");
        end

        function onePointIsSaidInTheSingular(testCase)
            st = testCase.open(testCase.Line2);
            st.Plane.showEquilibria(false);
            st.Plane.showEquilibria(true);
            testCase.verifySubstring(st.Plane.Status, "Found 1 equilibrium in the window.");
            testCase.verifySubstring(said(@() st.Plane.selectPoint(3)), "The list has 1 point,");
            testCase.verifySubstring(said(@() st.Runner.pickPoint(1, 1)), "There are 0 branches, not 1.");
            map = testCase.open("x(t+1)=0.5*x" + newline + "y(t+1)=0.5*y" + newline + "done" + newline);
            map.Plane.showEquilibria(false);
            map.Plane.showEquilibria(true);
            testCase.verifySubstring(map.Plane.Status, "Found 1 fixed point in the window.");
        end

        function oneStepValueAndBranchAreSaidInTheSingular(testCase)
            map = testCase.open("x(t+1)=0.5*x" + newline + "done" + newline);
            map.Plane.setT(1);
            map.Plane.addTrajectory(0.5, 0.5);
            testCase.verifySubstring(map.Plane.Status, "for 1 step.");
            st = testCase.open("par a=0" + newline + "x'=a-x" + newline + "done" + newline);
            testCase.verifySubstring(said(@() st.Plane.moveTo("a", 1, [1; 2])), "needs 1 value,");
            testCase.verifySubstring(said(@() st.exportLatex(tempname, Branch = 1)), "has 0 branches,");
            root = fileparts(fileparts(mfilename("fullpath")));
            st.openSession(fullfile(root, "tests", "+fixtures", "ml_small.pcsession.json"));
            testCase.assertNumElements(st.Runner.Branches, 1);
            testCase.verifySubstring(said(@() st.exportLatex(tempname, Branch = 2)), "has 1 branch,");
        end

        function aBranchWithOneSpecialPointSaysItInTheSingular(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x^2" + newline + "done" + newline);
            m = st.Plane.Model;
            eq = phasecont.equilibria(m, 1);
            br = phasecont.continuation(m, eq, Free = "a", ...
                Direction = -1, Bounds = [-0.5 2]);
            testCase.assertNumElements(br.Specials, 1);
            st.Runner.loadBranches({br});
            testCase.verifySubstring(said(@() st.Runner.pickSpecial(1, 2)), ...
                "has 1 special point, not 2.");
        end

        function aSearchThatConvergesFromNoStartSaysThatItCanMiss(testCase)
            st = testCase.open(testCase.None);
            testCase.verifySubstring(st.Plane.Status, "There may be none, or the search missed one: try a smaller window.");
            st.Plane.showEquilibria(false);
            st.Plane.showEquilibria(true);
            testCase.verifySubstring(st.Plane.Status, "Found 0 equilibria in the window.");
            testCase.verifySubstring(st.Plane.Status, "There may be none, or the search missed one: try a smaller window.");
            far = testCase.open(testCase.Far);
            far.Plane.setWindow([-1 1 -1 1]);
            far.Plane.showEquilibria(false);
            far.Plane.showEquilibria(true);
            testCase.verifySubstring(far.Plane.Status, "Found 0 equilibria in the window.");
            testCase.verifyFalse(contains(far.Plane.Status, "the search missed one"), far.Plane.Status);
        end

        function theSentenceOfAMissedSearchGoesWithItsWindow(testCase)
            % Newton does not converge on atan(x - 5) from the starts in [-1, 1].
            st = testCase.open("x'=atan(x-5)" + newline + "y'=-y" + newline + "done" + newline);
            st.Plane.setWindow([-1 1 -1 1]);
            testCase.assertSubstring(st.Plane.Status, "the search missed one");
            st.Plane.setWindow([4 6 -1 1]);
            testCase.assertNumElements(st.Plane.AutoEquilibria, 1);
            testCase.verifyFalse(contains(st.Plane.Status, "the search missed one"), st.Plane.Status);
        end

        function aModelThatIsOpenedSaysThatItsSearchCanMiss(testCase)
            % No equilibrium: the opening picture draws its run and says it.
            st = testCase.open(testCase.Line2);
            m = testCase.model("x'=2-sin(x)" + newline + "y'=-y" + newline + "init y=1" + newline + "done" + newline);
            st.openEdited(m, true);
            testCase.assertNotEmpty(st.Plane.Items);
            testCase.verifyEqual(count(st.Plane.Status, "the search missed one"), 1, st.Plane.Status);
            % The list is empty: the status does not say what it lists.
            testCase.verifyFalse(contains(st.Plane.Status, "Points lists"), st.Plane.Status);
            testCase.verifyEqual(st.Status, st.Plane.Status);
            st.openEdited(testCase.model(testCase.Line2), true);
            testCase.verifyFalse(contains(st.Status, "the search missed one"), st.Status);
        end

        function theSentenceOfAMissedSearchDoesNotReachTheNextModel(testCase)
            st = testCase.open(testCase.Line2);
            sine = testCase.model("x'=2-sin(x)" + newline + "y'=-y" + newline + "init y=1" + newline + "done" + newline);
            % A map with one variable, a model that uses t and a delay model.
            for text = ["x(t+1)=0.5*x", "x'=-x+cos(t)", "x'=-delay(x,1)"]
                st.openEdited(sine, true);
                testCase.assertSubstring(st.Status, "the search missed one");
                st.openEdited(testCase.model(text + newline + "init x=1" + newline + "done" + newline), true);
                testCase.verifyFalse(contains(st.Status, "the search missed one"), text + ": " + st.Status);
            end
        end

        function aCircleOfEquilibriaIsSaidOnce(testCase)
            st = testCase.open("x'=x*(1-x^2-y^2)" + newline + "y'=y*(1-x^2-y^2)" + newline + "done" + newline);
            testCase.verifySubstring(st.Plane.Status, "not isolated");
            labels = findobj(st.Plane.Axes, "Tag", "pc-auto-label", "Visible", "on");
            testCase.verifyLessThan(numel(labels), 30);
        end

        function thePlanesOwnHiddenWindowKeepsItsTheme(testCase)
            app = phasecont.app.PhasePlane(testCase.model(testCase.Line2), Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.assumeTrue(isprop(app.Figure, "ThemeMode"), "no ThemeMode in this release");
            testCase.verifyEqual(string(app.Figure.ThemeMode), "manual");
        end

        function aPoppedOutPlotFollowsItsOwnTheme(testCase)
            app = phasecont.app.PhasePlane(testCase.model(testCase.Line2), Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.assumeTrue(isprop(app.Figure, "Theme"), "no themes in this release");
            theme(app.Figure, "light"); drawnow
            app.findEquilibrium(0.1, 0.1);
            fig = app.popOut();
            testCase.addTeardown(@() delete(fig));
            ax = findobj(fig, "Type", "axes");
            for name = ["dark" "light" "dark"]
                theme(fig, name); drawnow
                ink = [0 0 0];
                if name == "dark"
                    ink = [1 1 1];
                end
                marks = findobj(ax, "Tag", "pc-equilibrium-stable");
                testCase.assertNotEmpty(marks);
                for h = marks.'
                    testCase.verifyEqual(h.Color, ink, name);
                    testCase.verifyEqual(h.MarkerFaceColor, ink, name);
                end
                for tag = ["pc-auto-equilibrium" "pc-auto-label" "pc-point-name"]
                    found = findobj(ax, "Tag", tag);
                    testCase.assertNotEmpty(found, tag);
                    for h = found.'
                        testCase.verifyEqual(h.Color, ax.XColor, name + " " + tag);
                    end
                end
            end
        end

        function theKeysOfAPoppedOutTimePlotFollowItsTheme(testCase)
            st = testCase.open(testCase.Line2);
            testCase.assumeTrue(isprop(st.Figure, "Theme"), "no themes in this release");
            st.setTheme("light");
            st.Plane.addTrajectory(0.1, 0.1);
            st.Plane.addTrajectory(0.5, 0.5);
            tabs = ancestor(st.Plane.Axes, "uitab").Parent;
            tabs.SelectedTab = findobj(tabs, "Title", "Time");
            drawnow
            button = testCase.one(st, "pc-pop-out-view");
            before = findall(groot, "Type", "figure", "Tag", "pc-pop-out-figure");
            button.ButtonPushedFcn(button, []);
            fig = setdiff(findall(groot, "Type", "figure", "Tag", "pc-pop-out-figure"), before);
            testCase.assertNumElements(fig, 1);
            testCase.addTeardown(@() delete(fig));
            ax = findobj(fig, "Type", "axes");
            for name = ["dark" "light"]
                theme(fig, name); drawnow
                keys = findobj(ax, "Tag", "pc-time-key");
                testCase.assertNotEmpty(keys);
                for h = keys.'
                    testCase.verifyEqual(h.Color, ax.XColor, name);
                end
            end
        end

        function theTypeOfAThreeVariableModelHasRoomInThePointsList(testCase)
            lorenz = "x'=10*(y-x)" + newline + "y'=28*x-y-x*z" + newline + "z'=x*y-2.667*z" ...
                + newline + "init x=1,y=1,z=20" + newline + "done" + newline;
            st = testCase.open(lorenz);
            testCase.verifyGreaterThanOrEqual(pointsColumn(st, [1400 800]), 400);
            testCase.verifyEqual(pointsColumn(st, [1100 700]), 240);
            two = testCase.open(testCase.Line2);
            testCase.verifyEqual(pointsColumn(two, [1400 800]), 240);
        end

        function aModelWithoutAPointsListKeepsTheNarrowColumn(testCase)
            % A model that uses t has no search: the list stays empty.
            st = testCase.open("x'=y" + newline + "y'=z" + newline + "z'=-x+cos(t)" + newline + "done" + newline);
            testCase.verifyEqual(pointsColumn(st, [1400 800]), 240);
        end

        function aModelOpenedLaterGetsItsColumnAtOnce(testCase)
            st = testCase.open(testCase.Line2);
            testCase.verifyEqual(pointsColumn(st, [1400 800]), 240);
            col = findobj(st.Figure, "Tag", "pc-side-tabs").Parent.Parent;
            st.openModel(testCase.model("x'=10*(y-x)" + newline + "y'=28*x-y-x*z" + newline ...
                + "z'=x*y-2.667*z" + newline + "init x=1,y=1,z=20" + newline + "done" + newline));
            drawnow;
            testCase.verifyGreaterThanOrEqual(col.ColumnWidth{2}, 400);
            st.openModel(testCase.model(testCase.Line2));
            drawnow;
            testCase.verifyEqual(col.ColumnWidth{2}, 240);
        end

        function theRowOfASingularPointStartsWithItsType(testCase)
            % r' = -r, theta' = 1 in polar coordinates.
            st = testCase.open("x'=-x" + newline + "y'=1" + newline + "done" + newline);
            st.Plane.setCoordinates("polar");
            data = testCase.one(st, "pc-auto-table").Data;
            testCase.assertSize(data, [1 3]);
            type = string(data{1, 3});
            testCase.verifyTrue(endsWith(type, " (singular point)"), type);
            testCase.verifyFalse(startsWith(type, "singular"), type);
        end

        function theMarksOfAOneVariableEnsembleAreShownOnThePhaseLine(testCase)
            st = testCase.open("x'=1-x" + newline + "init x=0" + newline + "done" + newline);
            testCase.assertEqual(shownTab(st), "Time");
            e = st.Ensembler;
            e.setGrid(3);
            e.start();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyEqual(shownTab(st), "2D");
        end

        function theOverlayOfAOneVariableFitIsShownOnThePhaseLine(testCase)
            st = testCase.open("par a=2" + newline + "x'=a-x" + newline + "init x=0" + newline + "done" + newline);
            testCase.assertEqual(shownTab(st), "Time");
            t = (0.5:0.5:3).';
            assignin("base", "pcPlaneRestData", [t, 1 - exp(-t)]);
            testCase.addTeardown(@() evalin("base", "clear pcPlaneRestData"));
            f = st.Fitter;
            f.setData("pcPlaneRestData");
            f.setFit("a");
            f.setObserve("x");
            f.setX0(0);
            f.run();
            testCase.verifyEqual(shownTab(st), "2D");
        end
    end
end

function w = pointsColumn(st, size_)
% The width of the column beside the plane at a window of SIZE_ pixels.
st.Figure.Position = [20 40 size_];
st.applyLayout();
drawnow;
col = findobj(st.Figure, "Tag", "pc-side-tabs").Parent.Parent;
w = col.ColumnWidth{2};
end

function t = shownTab(st)
tabs = ancestor(st.Plane.Axes, "uitab").Parent;
t = string(tabs.SelectedTab.Title);
end

function text = said(fn)
text = "";
try
    fn();
catch err
    text = string(err.message);
end
end
