classdef StudioOpenHuntTest < matlab.unittest.TestCase
    % The opening window of a typed model, the sentences and boxes of the
    % editor, the dialog of Open file for a .m function, a saved Studio
    % window, the Time tab, the Start boxes and Copy as script (release
    % 1.1.1). The windows are hidden. Controls are driven through their tags
    % and callbacks.

    properties (Constant)
        Orders = ["epi" "eip" "pei" "pie" "iep" "ipe"]
        Bautin = ["x' = -x + 1"; "y' = -y"]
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
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function st = window(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function enter(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function typeBox(testCase, st, key, text)
            % One box of the editor, typed as a user does: the box, then its
            % callback.
            tags = dictionary(["e" "p" "i"], ["pc-editor-eq" "pc-editor-par" "pc-editor-ini"]);
            testCase.enter(st, tags(key), cellstr(text));
        end

        function pressCheck(testCase, st)
            % The Closed orbits tab has a button Check of its own.
            b = findobj(st.Figure, "Type", "uibutton", "Text", "Check");
            mine = arrayfun(@(h) contains(func2str(h.ButtonPushedFcn), "onCheck"), b);
            testCase.assertEqual(nnz(mine), 1);
            b(mine).ButtonPushedFcn(b(mine), struct());
        end

        function st = typedInOrder(testCase, boxes, order, check)
            st = testCase.window();
            for key = string(num2cell(char(order)))
                testCase.typeBox(st, key, boxes.(key));
                if check
                    testCase.pressCheck(st);
                end
            end
        end

        function r = picture(testCase, st)
            testCase.assertNotEmpty(st.Plane, st.Status);
            p = st.Plane;
            r.Window = p.Window;
            t = testCase.one(st, "pc-auto-table");
            r.Points = size(t.Data, 1);
            r.Status = string(st.Status);
            testCase.push(st, "pc-btn-reset");
            r.Reset = st.Plane.Window;
        end

        function sameInEveryOrder(testCase, boxes, orders, checks)
            % The first order of ORDERS with the Initial box first gives the
            % picture that every other order has to give.
            ref = testCase.picture(testCase.typedInOrder(boxes, "iep", false));
            for order = orders
                for check = checks
                    r = testCase.picture(testCase.typedInOrder(boxes, order, check));
                    name = sprintf("order %s, check %d", order, check);
                    testCase.verifyEqual(r.Window, ref.Window, "window, " + name, AbsTol = 1e-9);
                    testCase.verifyEqual(r.Points, ref.Points, "points, " + name);
                    testCase.verifyEqual(r.Reset, ref.Reset, "Reset, " + name, AbsTol = 1e-9);
                    if r.Points > 0
                        testCase.verifyFalse(contains(r.Status, "found no"), ...
                            name + ": " + r.Status);
                    end
                end
            end
        end
    end

    methods
        function file = lv(testCase)
            file = testCase.Temp + "/lv.m";
            writelines(["function dx = lv(t, x, p)"; "% predator and prey, p(3) is not read"; ...
                "dx = [p(1)*x(1) - x(1)*x(2); x(1)*x(2) - p(2)*x(2)];"; "end"], file);
        end

        function said = dialogError(testCase, st, file, answer)
            said = "";
            try
                st.Editor.openMatlabFile(file, answer);
            catch err
                said = string(err.message);
            end
            testCase.assertNotEqual(said, "", "no error");
        end
    end

    methods (Static)
        function b = boxes(e, p, i)
            b = struct("e", e, "p", p, "i", i);
        end
    end

    methods (Test)
        % ---- 1: the opening window and the order of the boxes ----

        function aPendulumOpensTheSameInEveryOrder(testCase)
            b = testCase.boxes(["theta' = v"; "v' = -sin(theta) - b*v"], "b = 0.2", ...
                ["theta = 2"; "v = 0"]);
            testCase.sameInEveryOrder(b, testCase.Orders, [false true]);
        end

        function aMapOpensTheSameInEveryOrder(testCase)
            b = testCase.boxes("x(t+1) = r*x*(1-x)", "r = 3.2", "x = 0.3");
            testCase.sameInEveryOrder(b, ["epi" "eip"], false);
        end

        function aOneVariableModelOpensTheSameInEveryOrder(testCase)
            b = testCase.boxes("x' = r*x - x^3", "r = 1", "x = 3");
            testCase.sameInEveryOrder(b, ["epi" "eip"], false);
        end

        function aDelayModelOpensTheSameInEveryOrder(testCase)
            b = testCase.boxes("x' = -a*delay(x, 1)", "a = 1", "x = 2");
            testCase.sameInEveryOrder(b, ["epi" "eip"], false);
        end

        function aWindowOfTheUserStaysWhenTheStartValuesCome(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", ["x' = y"; "y' = -4*x"]);
            st.Plane.setWindow([-7 7 -8 8]);
            testCase.typeBox(st, "i", ["x = 3"; "y = 0"]);
            testCase.verifyEqual(st.Plane.Window, [-7 7 -8 8]);
        end

        function aWindowOfOtherAxesStaysWhenTheStartValuesCome(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", ["x' = y"; "y' = -x"; "z' = -z"]);
            st.Plane.setAxes("y", "z");
            w = st.Plane.Window;
            testCase.typeBox(st, "i", ["x = 5"; "y = 0"; "z = 0"]);
            testCase.verifyEqual(st.Plane.Window, w);
        end

        function aModelThatAlreadyRanKeepsItsWindow(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", ["x' = y"; "y' = -4*x"]);
            testCase.typeBox(st, "i", ["x = 1"; "y = 0"]);
            w = st.Plane.Window;
            testCase.typeBox(st, "i", ["x = 30"; "y = 0"]);
            testCase.verifyEqual(st.Plane.Window, w);
        end

        function aSessionWindowStaysWhenItsStartValuesAreEdited(testCase)
            st = testCase.typedInOrder(testCase.boxes(["x' = y"; "y' = -x"], "", ...
                ["x = 1"; "y = 0"]), "ei", false);
            st.Plane.clear();
            st.Plane.setWindow([-7 7 -8 8]);
            file = testCase.Temp + "/own.pcsession.json";
            st.saveSession(file);
            % The window that opens it held a typed model without its run.
            m = phasecont.Model.fromSource("x(t+1) = r*x" + newline + "par r=0.5" + newline ...
                + "init x=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = testCase.window();
            st.openEdited(m, true);
            st.openSession(file);
            testCase.assertEqual(st.Plane.Window, [-7 7 -8 8]);
            testCase.typeBox(st, "i", ["x = 0.5"; "y = 0"]);
            testCase.verifyEqual(st.Plane.Window, [-7 7 -8 8]);
        end

        function aFailedSearchIsSaidOnce(testCase)
            st = testCase.typedInOrder(testCase.boxes(["x' = y"; "y' = -x"; "z' = -z"], "", ...
                ["x = 1"; "y = 0"]), "ei", false);
            testCase.verifyEqual(count(st.Status, "Equilibrium search failed"), 1, st.Status);
        end

        function aChosenZAxisKeepsTheWindow(testCase)
            % A window opened again in x and y does not hold the run in z.
            st = testCase.window();
            testCase.typeBox(st, "e", ["x' = 10*(y - x)"; "y' = x*(28 - z) - y"; "z' = x*y - 8*z/3"]);
            st.Plane.setZAxis("z");
            w = st.Plane.Window;
            testCase.typeBox(st, "i", ["x = 8"; "y = 9"; "z = 25"]);
            testCase.verifyEqual(st.Plane.Window, w);
            testCase.verifySubstring(st.Status, "outside the window");
        end

        % ---- 2: the sentence fits the window of the end ----

        function theSentenceFitsTheWindowAtTheEndOfTheOpening(testCase)
            st = testCase.typedInOrder(testCase.boxes(testCase.Bautin, "", ...
                ["x = -4.955e-9"; "y = -1.234e-7"]), "ie", false);
            t = testCase.one(st, "pc-auto-table");
            testCase.assertNotEmpty(t.Data);
            testCase.verifyFalse(contains(st.Status, "found no"), st.Status);
            testCase.verifySubstring(st.Status, "Points lists the equilibria inside the window.");
        end

        % ---- 3: a missing prime ----

        function aMissingPrimeIsNamed(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", ["x' = y"; "y = -x"]);
            testCase.typeBox(st, "i", ["x = 1"; "y = 0"]);
            testCase.verifySubstring(st.Editor.Status, "problem");
            said = string(st.Editor.Diagnostics(1).Message);
            testCase.verifySubstring(said, "in the Equations box y is a formula and not a variable");
            testCase.verifySubstring(said, "write y' = ...");
            testCase.typeBox(st, "i", "x = 1");
            testCase.verifyFalse(contains(st.Editor.Status, "formula"), st.Editor.Status);
            testCase.verifySubstring(st.Editor.Status, "OK: 1 variable(s) (x)");
        end

        function aMissingStepOfAMapIsNamed(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", ["x(t+1) = y"; "y = -x"]);
            testCase.typeBox(st, "i", ["x = 1"; "y = 0"]);
            said = string(st.Editor.Diagnostics(1).Message);
            testCase.verifySubstring(said, "write y(t+1) = ...");
        end

        function aMissingPrimeThatUsesItselfIsNamed(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", ["x' = y"; "y = -x - 0.2*y"]);
            said = string(st.Editor.Diagnostics(1).Message);
            testCase.verifySubstring(said, "defined in terms of itself");
            testCase.verifySubstring(said, "In the Equations box y is a formula and not a variable");
            testCase.verifySubstring(said, "write y' = ...");
        end

        function aMissingPartOfTheOnlyEquationNamesBothForms(testCase)
            % x = r*x*(1 - x) alone can lack the prime or the (t+1).
            st = testCase.window();
            testCase.typeBox(st, "e", "x = 3.5*x*(1 - x)");
            said = string(st.Editor.Diagnostics(1).Message);
            testCase.verifySubstring(said, "write x' = ... there, or x(t+1) = ... for a map.");
        end

        function aNameThatNoLineDefinesKeepsItsSentence(testCase)
            st = testCase.window();
            testCase.typeBox(st, "e", "x' = -x");
            testCase.typeBox(st, "i", ["x = 1"; "q = 0"]);
            said = string(st.Editor.Diagnostics(1).Message);
            testCase.verifySubstring(said, "Change or empty that box.");
            testCase.verifyFalse(contains(said, "formula"), said);
        end

        % ---- 4: the tutorial of the README ----

        function theTutorialPromisesNoWarningThatDoesNotCome(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            text = string(fileread(fullfile(root, "README.md")));
            testCase.verifyFalse(contains(text, "status line warns that this LP point"));
        end

        % ---- 5: the dialog of Open file for a .m function ----

        function theDialogNamesTheFieldThatIsShort(testCase)
            st = testCase.window();
            file = testCase.lv();
            said = testCase.dialogError(st, file, {'', '', ''});
            testCase.verifySubstring(said, "Initial values holds 0 values and the function reads 2");
            testCase.verifySubstring(said, "Parameters holds 0 values and the function reads 2");
            testCase.verifyFalse(contains(said, "past the"), said);
            said = testCase.dialogError(st, file, {'2 0.5', '', ''});
            testCase.verifySubstring(said, "Parameters holds 0 values and the function reads 2");
            testCase.verifyFalse(contains(said, "Initial values"), said);
            said = testCase.dialogError(st, file, {'1', '', 'a=1, b=2'});
            testCase.verifySubstring(said, "Initial values holds 1 value and the function reads 2");
            testCase.verifyFalse(contains(said, "Parameters"), said);
            said = testCase.dialogError(st, file, {'2 0.5', '', 'a=1'});
            testCase.verifySubstring(said, "Parameters holds 1 value and the function reads 2");
            said = testCase.dialogError(st, file, {'2 0.5', 'u', 'a=1, b=2'});
            testCase.verifySubstring(said, "State names holds 1 name and the function reads 2");
        end

        function theDialogTakesBrackets(testCase)
            st = testCase.window();
            st.Editor.openMatlabFile(testCase.lv(), {'[2; 0.5]', '[u v]', '[a=1, b=2]'});
            testCase.verifySubstring(st.Editor.Status, "OK: 2 variable(s) (u, v), 2 parameter(s).");
        end

        function theDialogTakesATransposedVector(testCase)
            st = testCase.window();
            st.Editor.openMatlabFile(testCase.lv(), {'[2 0.5]''', '', 'a=1, b=2'});
            testCase.verifySubstring(st.Editor.Status, "OK: 2 variable(s)");
        end

        function theDialogDoesNotCountComments(testCase)
            st = testCase.window();
            file = testCase.Temp + "/old.m";
            writelines(["function dx = old(t, x, k)"; "%{"; "old form: k(7)*x(9)"; "%}"; ...
                "dx = [k(1)*x(2); ... was k(5)*x(5)"; "    -x(1)];"; "end"], file);
            said = testCase.dialogError(st, file, {'1 0', '', ''});
            testCase.verifySubstring(said, "Parameters holds 0 values and the function reads 1");
            testCase.verifyFalse(contains(said, "Initial values"), said);
        end

        function theDialogOpensAgainWithTheEarlierAnswers(testCase)
            st = testCase.window();
            file = testCase.lv();
            testCase.verifyEqual(st.Editor.matlabDefaults(file), {'', '', ''});
            testCase.dialogError(st, file, {'1', '', 'a=1, b=2'});
            testCase.verifyEqual(st.Editor.matlabDefaults(file), {'1', '', 'a=1, b=2'});
            testCase.verifyEqual(st.Editor.matlabDefaults(testCase.Temp + "/other.m"), {'', '', ''});
        end

        function anErrorOfTheFunctionItselfKeepsItsWords(testCase)
            st = testCase.window();
            file = testCase.Temp + "/own.m";
            writelines(["function dx = own(t, x)"; "a = [1 2];"; "dx = a(3)*x(1);"; "end"], file);
            said = testCase.dialogError(st, file, {'1', '', ''});
            testCase.verifySubstring(said, "`a(3)` is past the 2 elements");
        end

        function anErrorOfAHelperIsNotSaidAsAShortField(testCase)
            st = testCase.window();
            file = testCase.Temp + "/two.m";
            writelines(["function dx = two(t, x)"; "dx = [x(1) + h([1 2]); x(2)];"; "end"; ...
                "function r = h(x)"; "r = x(3);"; "end"], file);
            said = testCase.dialogError(st, file, {'1 2', '', ''});
            testCase.verifySubstring(said, "is past the 2 elements");
            testCase.verifyFalse(contains(said, "Initial values holds"), said);
        end

        % ---- 6: a saved Studio window ----

        function aSavedStudioWindowCanBeClosed(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            file = testCase.Temp + "/studio.fig";
            savefig(st.Figure, file);
            delete(st);
            g = openfig(file, "invisible");
            testCase.addTeardown(@() delete(g(isvalid(g))));
            close(g);
            testCase.verifyFalse(isvalid(g));
        end

        % ---- 7: a popped out plane that was saved ----

        function aSavedPopOutFollowsItsTheme(testCase)
            m = phasecont.Model.fromEquations(["x' = y"; "y' = -x - y"], Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.assumeTrue(isprop(app.Figure, "Theme"), "no themes in this release");
            theme(app.Figure, "light"); drawnow
            app.findEquilibrium(0.1, 0.1);
            fig = app.popOut();
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            file = testCase.Temp + "/pop.fig";
            savefig(fig, file);
            delete(fig);
            g = openfig(file, "invisible");
            testCase.addTeardown(@() delete(g(isvalid(g))));
            ax = findobj(g, "Type", "axes");
            for name = ["dark" "light"]
                theme(g, name); drawnow
                ink = [0 0 0];
                if name == "dark"
                    ink = [1 1 1];
                end
                marks = findobj(ax, "Tag", "pc-equilibrium-stable");
                testCase.assertNotEmpty(marks);
                for h = marks.'
                    testCase.verifyEqual(h.Color, ink, name);
                end
                for tag = ["pc-auto-label" "pc-point-name"]
                    for h = findobj(ax, "Tag", tag).'
                        testCase.verifyEqual(h.Color, ax.XColor, name + " " + tag);
                    end
                end
            end
        end

        function aSavedPopOutDoesNotDependOnTheToolboxFolder(testCase)
            % A function handle keeps the folder of the file that made it:
            % after an update a change of theme would end in an error.
            m = phasecont.Model.fromEquations(["x' = y"; "y' = -x - y"], Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.assumeTrue(isprop(app.Figure, "Theme"), "no themes in this release");
            fig = app.popOut();
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            file = testCase.Temp + "/pop.fig";
            savefig(fig, file);
            delete(fig);
            g = openfig(file, "invisible");
            testCase.addTeardown(@() delete(g(isvalid(g))));
            testCase.verifyClass(g.CreateFcn, "char");
            testCase.verifyClass(g.ThemeChangedFcn, "char");
        end

        function aPoppedOutPlotWithOtherAxesKeepsItsTheme(testCase)
            m = phasecont.Model.fromEquations(["x' = y"; "y' = -x - y"], Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(m));
            app = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(app));
            testCase.assumeTrue(isprop(app.Figure, "Theme"), "no themes in this release");
            fig = app.popOut();
            testCase.addTeardown(@() delete(fig(isvalid(fig))));
            follow = fig.ThemeChangedFcn;
            % Axes of the user beside the plane, then none at all.
            axes(fig, "Position", [0.7 0.7 0.2 0.2]);
            follow(fig, []);
            delete(findobj(fig, "Type", "axes"));
            follow(fig, []);
        end

        % ---- 8: the title of the Time tab ----

        function theTitleNamesTheMarkOnlyWhenOneShows(testCase)
            m = phasecont.Model.fromSource("x(t+1) = r*x*(1-x)" + newline ...
                + "par r=4.86" + newline + "init x=0.7" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = testCase.window();
            p = st.openEdited(m, true);
            % A map opened in the window draws a run of its own at once.
            p.clear();
            p.setT(30);
            testCase.push(st, "pc-run-initial");
            tabs = findobj(st.Figure, "Type", "uitabgroup");
            tab = findobj(st.Figure, "Type", "uitab", "Title", "Time");
            tab.Parent.SelectedTab = tab;
            fcn = tab.Parent.SelectionChangedFcn;
            fcn(tab.Parent, struct("NewValue", tab, "OldValue", tabs(1).Children(1)));
            marks = findobj(st.Figure, "Tag", "pc-time-stop");
            testCase.assertNotEmpty(marks);
            ax = marks(1).Parent;
            testCase.assertTrue(all(arrayfun(@(h) h.YData > ax.YLim(2) || h.YData < ax.YLim(1), marks)), ...
                "this run is meant to have its mark out of view");
            said = string(ax.Title.String);
            testCase.verifySubstring(said, "1 run stopped early");
            testCase.verifyFalse(contains(said, "(x)"), said);
        end

        % ---- 9: Find equilibria off ----

        function findEquilibriaOffIsSaid(testCase)
            st = testCase.typedInOrder(testCase.boxes(["x' = y"; "y' = -x - y"], "", ...
                ["x = 1"; "y = 0"]), "ie", false);
            testCase.assertSubstring(st.Status, "Points lists the equilibria");
            testCase.enter(st, "pc-auto-box", false);
            testCase.verifySubstring(st.Status, "Find equilibria is off");
            testCase.verifyFalse(contains(st.Status, "Points lists the"), st.Status);
            t = testCase.one(st, "pc-auto-table");
            testCase.verifyEmpty(t.Data);
            testCase.verifyFalse(contains(string(t.Tooltip), "Points lists the"), string(t.Tooltip));
            testCase.verifySubstring(string(t.Tooltip), "Find equilibria is off");
            testCase.enter(st, "pc-auto-box", true);
            testCase.verifySubstring(string(t.Tooltip), "Points lists the equilibria inside the window.");
            testCase.verifyFalse(contains(st.Status, "is off"), st.Status);
        end

        function turningFindEquilibriaOnTakesTheOffSentenceAway(testCase)
            % z has no value, so the search of the box turned on fails.
            st = testCase.typedInOrder(testCase.boxes(["x' = y"; "y' = -x"; "z' = -z"], "", ...
                ["x = 1"; "y = 0"]), "ei", false);
            testCase.enter(st, "pc-auto-box", false);
            testCase.assertSubstring(st.Status, "Find equilibria is off");
            testCase.enter(st, "pc-auto-box", true);
            testCase.verifyFalse(contains(st.Status, "is off"), st.Status);
            testCase.verifySubstring(st.Status, "Equilibrium search failed");
        end

        function findFixedPointsOffIsSaidForAMap(testCase)
            m = phasecont.Model.fromSource("x(t+1) = 1 - a*x^2 + y" + newline ...
                + "y(t+1) = 0.3*x" + newline + "par a=0.3" + newline + "init x=0,y=0" + newline ...
                + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = testCase.window();
            p = st.openEdited(m, true);
            p.showEquilibria(false);
            testCase.verifySubstring(st.Status, "Find fixed points is off");
        end

        % ---- 10: the Start boxes ----

        function aStartBoxHoldsItsWholeExponent(testCase)
            st = testCase.typedInOrder(testCase.boxes(testCase.Bautin, "", ...
                ["x = -4.955e-9"; "y = -1.234e-308"]), "iep", false);
            f = findobj(st.Figure, "Tag", "pc-init-value", "Visible", "on");
            testCase.assertNumElements(f, 2);
            for h = f.'
                widths = h.Parent.ColumnWidth;
                wide = widths{h.Layout.Column};
                % 7 pixels for a digit of the box and 10 for its edges.
                testCase.verifyGreaterThanOrEqual(wide, ...
                    7 * strlength(strtrim(sprintf("%.4g", h.Value))) + 10);
                testCase.verifySubstring(string(h.Tooltip), sprintf("%.15g", h.Value));
            end
            testCase.typeBox(st, "i", ["x = 0.5"; "y = -2"]);
            f = findobj(st.Figure, "Tag", "pc-init-value", "Visible", "on");
            for h = f.'
                testCase.verifyEqual(h.Parent.ColumnWidth{h.Layout.Column}, 54);
            end
        end

        % ---- 11: a run that starts at a loaded branch ----

        function copyAsScriptWritesARunFromALoadedBranch(testCase)
            text = "x' = y" + newline + "y' = b1 + b2*y + x^2 + x*y" + newline ...
                + "par b1=-1, b2=1.2" + newline + "init x=-1, y=0" + newline + "done" + newline;
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            r = st.Runner;
            r.setFree("b2");
            testCase.enter(st, "pc-run-from", '0.5');
            testCase.enter(st, "pc-run-to", '1.5');
            r.setDirection(-1);
            testCase.enter(st, "pc-run-state", '-1 0');
            r.start();
            testCase.assertTrue(r.waitRun(120));
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "H", 1));
            r.setType("LC");
            r.setDirection(1);
            r.setSteps(150);
            testCase.enter(st, "pc-run-from", '');
            testCase.enter(st, "pc-run-to", '');
            r.start();
            testCase.assertTrue(r.waitRun(200));
            file = testCase.Temp + "/bt.pcsession.json";
            st.saveSession(file);
            st2 = testCase.window();
            st2.openSession(file);
            r = st2.Runner;
            lc = r.Branches{2};
            [~, at] = max(lc.Period);
            r.pickPoint(2, at);
            r.setType("HOM");
            r.setFree("b2");
            r.setFree2("b1");
            r.setSteps(10);
            testCase.enter(st2, "pc-run-from", '');
            testCase.enter(st2, "pc-run-to", '');
            r.start();
            testCase.assertTrue(r.waitRun(200));
            testCase.assertNumElements(r.Branches, 3, st2.Status);
            txt = st2.scriptText();
            testCase.verifySubstring(txt, "branches{3} = phasecont.continuation(m, branches{2}");
            testCase.assertTrue(contains(txt, "branches{3} = phasecont.continuation"));
            testCase.applyFixture(fixtures.HiddenFigures);
            out = StudioScriptTest.evalText(txt);
            testCase.addTeardown(@() delete(out.m));
            testCase.verifyEqual(out.branches{3}.Alpha, r.Branches{3}.Alpha);
            testCase.verifyEqual(out.branches{3}.U, r.Branches{3}.U);
        end
    end
end
