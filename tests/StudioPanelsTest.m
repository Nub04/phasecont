classdef StudioPanelsTest < matlab.unittest.TestCase
    % Tests the panels of phasecont.app.Studio that are the model editor,
    % the phase plane and the LaTeX studio: the link between them (one
    % model for the window), where each control sits, the 3D tab that
    % follows the z axis, the pop-out figure, and the commands that open
    % Studio on one panel. The windows are hidden. Every test loads pckern.

    properties (Constant)
        Equations = ["x' = y"; "dy/dt = -w^2*x - c*y"]
        Parameters = "w = 2" + newline + "c = 0.1"
        Initial = "x = 1" + newline + "y = 0"
        Lorenz = "par s=10,r=28,b=2.6666666666666665" + newline + ...
            "x'=s*(y-x)" + newline + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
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
        function st = makeStudio(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function fillEditor(testCase, ed)
            ed.setEquations(testCase.Equations);
            ed.setParameters(testCase.Parameters);
            ed.setInitial(testCase.Initial);
        end

        function m = lorenz(testCase)
            m = phasecont.Model.fromSource(testCase.Lorenz);
            testCase.addTeardown(@() delete(m));
        end
    end

    methods (Test)
        % ---- one model for the window ----

        function aWindowHasTheEditorAndTheLatexStudioLive(testCase)
            st = testCase.makeStudio();
            testCase.verifyClass(st.Editor, "phasecont.app.ModelEditor");
            testCase.verifyClass(st.Latex, "phasecont.app.LatexStudio");
            testCase.verifyEmpty(st.Plane);
            testCase.verifySameHandle(st.Editor.Figure, st.Figure);
            tabs = findobj(st.Figure, "Tag", "pc-model-tabs");
            testCase.verifyEqual(string({tabs.Children.Title}), ["Equations" "Table" "Source"]);
        end

        function checkOpensThePlaneOnTheModel(testCase)
            st = testCase.makeStudio();
            testCase.fillEditor(st.Editor);
            testCase.verifyTrue(st.Editor.check());
            testCase.verifyClass(st.Plane, "phasecont.app.PhasePlane");
            testCase.verifySameHandle(st.Plane.Model, st.Editor.Model);
            testCase.verifySameHandle(st.Model, st.Editor.Model);
            testCase.verifySameHandle(st.Plane.Figure, st.Figure);
            label = findobj(st.Figure, "Tag", "pc-model-name");
            testCase.verifyEqual(string(label.Text), "Model: equations.ode");
            axs = findall(st.Figure, "Type", "axes");
            testCase.verifyEqual(numel(axs), 3, ...
                "the plane axes, the diagram axes and the trace-determinant axes");
            testCase.verifyTrue(any(axs == st.Plane.Axes), "the phase plane");
            names = arrayfun(@(a) strjoin(string(a.Title.String), " "), axs);
            testCase.verifyEqual(nnz(names == "Bifurcation diagram"), 1, "the diagram");
            testCase.verifyEqual(nnz(string({axs.Tag}) == "pc-td-axes"), 1, ...
                "the trace-determinant plot");
        end

        function aNewCheckReplacesThePlane(testCase)
            st = testCase.makeStudio();
            testCase.fillEditor(st.Editor);
            testCase.verifyTrue(st.Editor.check());
            first = st.Plane;
            st.Editor.setParameters("w = 3" + newline + "c = 0.1");
            testCase.verifyTrue(st.Editor.check());
            testCase.verifyFalse(isvalid(first));
            testCase.verifyEqual(st.Plane.Params(1), 3);
            testCase.verifySameHandle(st.Plane.Model, st.Editor.Model);
        end

        function aModelTheplaneCannotShowGoesToTheStatusLine(testCase)
            st = testCase.makeStudio();
            st.Editor.setEquations("x' = -delay(x, 1)");   % a delay model has no plane
            st.Editor.setInitial("x = 1");
            testCase.verifyTrue(st.Editor.check());
            testCase.verifyEmpty(st.Plane);
            testCase.verifyNotEmpty(st.Status);
            testCase.verifyNotEqual(st.Status, "Studio is open.");
            testCase.verifyEqual(numel(findall(st.Figure, "Type", "axes")), 3, ...
                "the empty plane axes are back");
        end

        function modelOptionOpensThePlane(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            testCase.verifySameHandle(st.Plane.Model, m);
            testCase.verifyEqual(st.Plane.Status, "Click in the plot to start a run.");
        end

        function openInPhasePlaneGoesToTheSameWindow(testCase)
            st = testCase.makeStudio(Live = "Model");
            testCase.verifyEmpty(st.Plane);
            testCase.fillEditor(st.Editor);
            testCase.verifyTrue(st.Editor.check());
            testCase.verifyEmpty(st.Plane, "Check does not open the plane without it live");
            pp = st.Editor.openPhasePlane(Visible = "off");
            testCase.verifySameHandle(st.Plane, pp);
            testCase.verifySameHandle(pp.Figure, st.Editor.Figure);
            testCase.verifySameHandle(pp.Model, st.Editor.Model);
        end

        % ---- where the controls sit ----

        function theTablesAreInTheirPanels(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            inPanel = @(panel, type) findobj(st.Panels.(panel), "Type", type);
            testCase.verifyNumElements(inPanel("Parameters", "uitable"), 1);
            testCase.verifyEqual(height(inPanel("Parameters", "uitable").Data), 3);
            testCase.verifyNumElements(inPanel("Points", "uitable"), 1);
            testCase.verifyEqual(string(inPanel("Points", "uitable").Tag), "pc-auto-table");
            testCase.verifyNumElements(inPanel("Slice", "uitable"), 1);
            testCase.verifyEqual(string(inPanel("Slice", "uitable").Data.Slice), "z");
            testCase.verifyEmpty(findobj(st.Panels.Plane, "Type", "uitable"));
        end

        function theAxesStartInThe2DTab(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            pp = st.Plane;
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            testCase.verifyEqual(string({tabs.Children.Title}), ["2D" "3D" "Time"]);
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "2D");
            testCase.verifySameHandle(ancestor(pp.Axes, "uitab"), tabs.Children(1));
        end

        function theTabFollowsTheZAxis(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            pp = st.Plane;
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            hint = findobj(st.Figure, "Tag", "pc-3d-hint");
            testCase.verifyTrue(logical(hint.Visible));
            pp.setZAxis("z");
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "3D");
            testCase.verifySameHandle(ancestor(pp.Axes, "uitab"), tabs.Children(2));
            testCase.verifyFalse(logical(hint.Visible));
            pp.setZAxis("(none)");
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "2D");
            testCase.verifySameHandle(ancestor(pp.Axes, "uitab"), tabs.Children(1));
            testCase.verifyTrue(logical(hint.Visible));
        end

        function clickingTheTabsSetsTheZAxis(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            pp = st.Plane;
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            tabs.SelectedTab = tabs.Children(2);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(2), ...
                "OldValue", tabs.Children(1)));
            testCase.verifyEqual(pp.ZIndex, 3);
            tabs.SelectedTab = tabs.Children(1);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(1), ...
                "OldValue", tabs.Children(2)));
            testCase.verifyEqual(pp.ZIndex, 0);
        end

        function theThreeDTabOfATwoStateModelStaysOnThePlane(testCase)
            m = phasecont.Model.fromSource("x'=y" + newline + "y'=-x" + newline + ...
                "init x=1,y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = testCase.makeStudio(Model = m);
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            tabs.SelectedTab = tabs.Children(2);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(2), ...
                "OldValue", tabs.Children(1)));
            testCase.verifyEqual(st.Plane.ZIndex, 0);
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "2D");
            testCase.verifySubstring(st.Plane.Status, "three states");
        end

        function planeKeepsWorkingInTheWindow(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            pp = st.Plane;
            pp.setT(5);
            tr = pp.clickAt(1, 1);
            testCase.verifyClass(tr, "phasecont.Trajectory");
            testCase.verifyNotEmpty(findobj(pp.Axes, "Tag", "pc-trajectory"));
            pp.setParameter("r", 10);
            testCase.verifyEqual(st.Panels.Parameters.Children(1).Children(1).Data.Value(2), 10);
        end

        % ---- pop out ----

        function popOutCopiesTheView(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            pp = st.Plane;
            pp.setZAxis("z");
            pp.setT(5);
            pp.clickAt3(1, 1, 1);
            before = numel(findall(groot, "Type", "figure"));
            f = pp.popOut();
            testCase.addTeardown(@() delete(f(isvalid(f))));
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before + 1);
            testCase.verifyEqual(string(f.Visible), "off");
            ax = findobj(f, "Type", "axes");
            testCase.verifyNumElements(ax, 1);
            testCase.verifyEqual(numel(ax.Children), numel(pp.Axes.Children));
            testCase.verifyEqual(ax.XLim, pp.Axes.XLim);
            testCase.verifyEqual(ax.ZLim, pp.Axes.ZLim);
            testCase.verifyEqual(ax.View, pp.Axes.View);
            testCase.verifyEqual(string(ax.ZLabel.String), "z");
            % The copy has the same kinds of lines in the same order.
            kinds = @(c) arrayfun(@(h) string(class(h)), c);
            testCase.verifyEqual(kinds(ax.Children), kinds(pp.Axes.Children));
            % The copy does not follow the window.
            n = numel(ax.Children);
            pp.clickAt3(-1, 2, 3);
            testCase.verifyEqual(numel(ax.Children), n);
        end

        function popOutButtonCallsIt(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            pp = st.Plane;
            btn = findobj(st.Figure, "Tag", "pc-pop-out");
            testCase.verifyFalse(logical(btn.Enable), "off in the 2D view");
            pp.setZAxis("z");
            testCase.verifyTrue(logical(btn.Enable));
            before = findall(groot, "Tag", "pc-pop-out-figure");
            btn.ButtonPushedFcn(btn, struct());
            made = setdiff(findall(groot, "Tag", "pc-pop-out-figure"), before);
            testCase.addTeardown(@() delete(made(isvalid(made))));
            testCase.verifyNumElements(made, 1);
        end

        % ---- the commands open Studio on one panel ----

        function phasePlaneCommandOwnsAStudio(testCase)
            m = testCase.lorenz();
            before = findall(groot, "Type", "figure");
            pp = phasecont.app.PhasePlane(m, Visible = "off");
            made = setdiff(findall(groot, "Type", "figure"), before);
            testCase.verifyNumElements(made, 1);
            testCase.verifyEqual(string(made.Tag), "pc-studio");
            testCase.verifySameHandle(pp.Figure, made);
            testCase.verifyEmpty(findobj(made, "Type", "uilistbox"), "no editor or LaTeX panel");
            delete(pp);
            testCase.verifyFalse(isvalid(made));
        end

        function modelEditorCommandOwnsAStudio(testCase)
            before = findall(groot, "Type", "figure");
            ed = phasecont.app.ModelEditor(Visible = "off");
            made = setdiff(findall(groot, "Type", "figure"), before);
            testCase.verifyNumElements(made, 1);
            testCase.verifySameHandle(ed.Figure, made);
            delete(ed);
            testCase.verifyFalse(isvalid(made));
        end

        function latexStudioCommandShowsTheLatexTab(testCase)
            ls = phasecont.app.LatexStudio(Visible = "off");
            testCase.addTeardown(@() delete(ls(isvalid(ls))));
            views = findobj(ls.Figure, "Tag", "pc-view-tabs");
            testCase.verifyEqual(string(views.SelectedTab.Title), "LaTeX");
            testCase.verifySubstring(ls.Source, "\documentclass{article}");
            fig = ls.Figure;
            delete(ls);
            testCase.verifyFalse(isvalid(fig));
        end

        function showSelectsThePanel(testCase)
            st = testCase.makeStudio();
            views = findobj(st.Figure, "Tag", "pc-view-tabs");
            st.show("LaTeX");
            testCase.verifyEqual(string(views.SelectedTab.Title), "LaTeX");
            st.show("Plane");
            testCase.verifyEqual(string(views.SelectedTab.Title), "Workspace");
            st.show("Fit");
            runTabs = findobj(st.Figure, "Tag", "pc-run-tabs");
            testCase.verifyEqual(string(runTabs.SelectedTab.Title), "Fit");
            testCase.verifyError(@() st.show("Nothing"), "MATLAB:validators:mustBeMember");
        end

        % ---- deleting ----

        function deletingTheWindowFreesThePanels(testCase)
            m = testCase.lorenz();
            timersBefore = numel(timerfindall);
            figsBefore = numel(findall(groot, "Type", "figure"));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            pp = st.Plane;
            ed = st.Editor;
            la = st.Latex;
            pp.setZAxis("z");   % starts the limit watch of the 3D view
            delete(st);
            testCase.verifyFalse(isvalid(pp));
            testCase.verifyFalse(isvalid(ed));
            testCase.verifyFalse(isvalid(la));
            testCase.verifyTrue(isvalid(m), "a model the window did not make stays");
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), figsBefore);
            testCase.verifyEqual(numel(timerfindall), timersBefore);
        end

        function closingThePlaneGivesTheNotesBack(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m);
            delete(st.Plane);
            testCase.verifyEmpty(st.Plane);
            testCase.verifyEqual(numel(findall(st.Figure, "Type", "axes")), 3);
            testCase.verifyNotEmpty(findobj(st.Panels.Points, "Tag", "pc-note"));
            % A new plane can open in the same window.
            st.openModel(m);
            testCase.verifyEqual(numel(findall(st.Figure, "Type", "axes")), 2);
        end

        function aSessionFileOpensInTheStudioPlane(testCase)
            m = testCase.lorenz();
            src = testCase.makeStudio(Model = m).Plane;
            src.setT(2);
            src.clickAt(1, 1);
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(d.Folder, "s.pcsession.json");
            src.saveSession(file);
            pp = phasecont.app.PhasePlane(string(file), Visible = "off");
            testCase.addTeardown(@() delete(pp(isvalid(pp))));
            testCase.verifyNumElements(pp.Items, 1);
            fig = pp.Figure;
            delete(pp);
            testCase.verifyFalse(isvalid(fig));
        end

        function theThemeChangeRedrawsThePlane(testCase)
            m = testCase.lorenz();
            st = testCase.makeStudio(Model = m, Theme = "light");
            pp = st.Plane;
            pp.setZAxis("(none)");
            pp.setWindow([-30 30 -30 30]);
            pp.setClickMode("Equilibrium");
            pp.clickAt(0, 0);
            h = findobj(pp.Axes, "Tag", "pc-equilibrium-unstable");
            light = h(1).Color;
            st.setTheme("dark");
            drawnow;
            h = findobj(pp.Axes, "Tag", "pc-equilibrium-unstable");
            testCase.verifyNotEqual(h(1).Color, light);
        end
    end
end
