classdef StudioFixesTest < matlab.unittest.TestCase
    % Tests the fixes to the Studio shell and panels that the review of M1
    % and M2 asked for: the layout at small windows, the editor that shows
    % the source of a model it did not build, the editor labels, the status
    % line that says how many runs a new model removed, pop-out figures that
    % close with the window, the toolbar Open and Save session buttons, and
    % the README text about the panels that are not built. The windows are
    % hidden. The tests that open a model load pckern.

    properties
        Root
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            testCase.Root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (TestMethodSetup)
        function makeTemp(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function m = morrisLecar(testCase)
            m = phasecont.Model(fullfile(testCase.Root, "toolbox", "examples", "morris_lecar.ode"));
            testCase.addTeardown(@() delete(m));
        end

        function st = makeStudio(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function resize(~, st, w, h)
            p = st.Figure.Position;
            st.Figure.Position = [p(1) p(2) w h];
            st.applyLayout();
            drawnow;
        end
    end

    methods (Test)
        % ---- 1 and 2: layout ----

        function narrowWindowKeepsTheRightColumnInATab(testCase)
            st = testCase.makeStudio(Model = testCase.morrisLecar());
            testCase.resize(st, 1100, 700);
            testCase.verifyEqual(st.LayoutMode, "narrow");
            tab = findobj(st.Figure, "Tag", "pc-view-diagram");
            testCase.assertNumElements(tab, 1);
            testCase.verifyTrue(isa(tab.Parent, "matlab.ui.container.TabGroup"));
            testCase.verifyEqual(string({tab.Parent.Children.Title}), ...
                ["Workspace" "Diagram and runs" "LaTeX"]);
            % The Diagram, Run, Ensemble and Fit panels are in that tab.
            for n = ["Diagram" "Run" "Ensemble" "Fit"]
                testCase.verifyTrue(isDescendant(st.Panels.(n), tab), n);
            end
            st.show("Fit");
            testCase.verifySameHandle(tab.Parent.SelectedTab, tab);
            st.show("Plane");
            testCase.verifyEqual(string(tab.Parent.SelectedTab.Title), "Workspace");
        end

        function wideWindowKeepsTheRightColumnBesideThePlane(testCase)
            st = testCase.makeStudio(Model = testCase.morrisLecar());
            testCase.resize(st, 1920, 1080);
            testCase.verifyEqual(st.LayoutMode, "wide");
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-view-diagram"));
            testCase.verifyTrue(isDescendant(st.Panels.Diagram, ...
                findobj(st.Figure, "Tag", "pc-view-workspace")));
            % Back to narrow and wide again: the panels survive both moves.
            testCase.resize(st, 1100, 700);
            testCase.resize(st, 1500, 900);
            testCase.verifyEqual(st.LayoutMode, "wide");
            testCase.verifyTrue(isvalid(st.Panels.Diagram));
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-view-diagram"));
        end

        function theSideColumnsAreProportionalWithMinimums(testCase)
            st = testCase.makeStudio(Model = testCase.morrisLecar());
            main = findobj(st.Figure, "Type", "uigridlayout", "-and", ...
                "Parent", findobj(st.Figure, "Tag", "pc-view-workspace"));
            testCase.assertNumElements(main, 1);
            testCase.resize(st, 1920, 1080);
            wideLeft = main.ColumnWidth{1};
            testCase.resize(st, 1500, 900);
            midLeft = main.ColumnWidth{1};
            testCase.resize(st, 1100, 700);
            narrowLeft = main.ColumnWidth{1};
            testCase.verifyGreaterThanOrEqual(wideLeft, midLeft);
            testCase.verifyGreaterThanOrEqual(midLeft, 250);
            testCase.verifyGreaterThanOrEqual(narrowLeft, 250);
            testCase.verifyLessThanOrEqual(wideLeft, 340);
            testCase.verifyEqual(main.ColumnWidth{3}, 0);
        end

        function planeAxesGetMostOfASmallWindow(testCase)
            % A hidden window does not lay out, so the widths come from the
            % column widths that the layout sets, less the paddings (24 px
            % around the workspace, 12 px of spacing, 24 px of tab and grid
            % padding). The rendered shots show the real window.
            st = testCase.makeStudio(Model = testCase.morrisLecar());
            testCase.resize(st, 1100, 700);
            main = findobj(st.Figure, "Type", "uigridlayout", "-and", ...
                "Parent", findobj(st.Figure, "Tag", "pc-view-workspace"));
            left = main.ColumnWidth{1};
            side = st.sideWidth();
            tabs = findobj(st.Figure, "Tag", "pc-plane-tabs");
            testCase.verifyEqual(tabs.Parent.ColumnWidth{1}, side);
            axesWidth = 1100 - 24 - left - 12 - side - 24;
            testCase.verifyGreaterThanOrEqual(axesWidth, 550);
        end

        function theControlColumnNeedsNoScrollAtNormalSizes(testCase)
            % The rows of the control column must fit the height that the
            % plane panel leaves: the window less 158 px of toolbar, status
            % line, tab header, paddings and panel title, and the Points
            % panel.
            st = testCase.makeStudio(Model = testCase.morrisLecar());
            for sz = [1100 700; 1500 900; 1920 1080]'
                testCase.resize(st, sz(1), sz(2));
                g = st.Plane.controlGrid();
                heights = [g.RowHeight{:}];
                need = sum(heights) + g.RowSpacing * (numel(heights) - 1) ...
                    + g.Padding(2) + g.Padding(4);
                points = findobj(st.Figure, "Tag", "pc-panel-Points").Parent.RowHeight{2};
                avail = sz(2) - 158 - points;
                testCase.verifyLessThanOrEqual(need, avail, ...
                    sprintf("controls need %d px of %d at %dx%d", need, avail, sz(1), sz(2)));
            end
        end

        % ---- 3: the editor shows the source of the model ----

        function editorShowsTheSourceOfAModelOfTheWindow(testCase)
            m = testCase.morrisLecar();
            st = testCase.makeStudio(Model = m);
            testCase.verifyEqual(st.Editor.Source, m.Source);
            src = findobj(st.Figure, "Type", "uitextarea");
            texts = arrayfun(@(a) strjoin(string(a.Value), newline), src);
            testCase.verifyTrue(any(startsWith(strtrim(texts), strtrim(extractBefore(m.Source, 20)))));
            testCase.verifyEqual(st.Editor.Tab, "Source");
        end

        function openModelShowsItsSourceInTheEditor(testCase)
            m = phasecont.Model.fromSource("par c=0.5" + newline + "x'=y" + newline + ...
                "y'=-x-c*y" + newline + "init x=1,y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = testCase.makeStudio();
            st.openModel(m);
            testCase.verifyEqual(st.Editor.Source, m.Source);
            testCase.verifyTrue(any(arrayfun(@(a) contains(strjoin(string(a.Value), newline), "y'=-x-c*y"), ...
                findobj(st.Figure, "Type", "uitextarea"))));
        end

        function aSessionShowsItsModelSourceInTheEditor(testCase)
            m = testCase.morrisLecar();
            st = testCase.makeStudio(Model = m);
            st.Plane.clickAt(-20, 0.2);
            file = fullfile(testCase.Temp, "s.pcsession.json");
            st.saveSession(file);
            st2 = testCase.makeStudio();
            st2.openSession(file);
            testCase.verifyEqual(st2.Editor.Source, m.Source);
            testCase.verifyEqual(st2.Editor.Tab, "Source");
        end

        function aCheckKeepsTheTabItWasOn(testCase)
            st = testCase.makeStudio();
            ed = st.Editor;
            ed.setEquations(["x' = y"; "y' = -x"]);
            ed.setInitial(["x = 1"; "y = 0"]);
            testCase.verifyTrue(ed.check());
            testCase.verifyEqual(ed.Tab, "Equations");
            testCase.verifyEqual(ed.Source, st.Model.Source);
        end

        % ---- 4: labels of the editor ----

        function editorLabelsAreShortAndHaveTooltips(testCase)
            st = testCase.makeStudio();
            eq = findobj(st.Figure, "Tag", "Equations");
            labels = findobj(eq, "Type", "uilabel");
            testCase.assertNotEmpty(labels);
            for k = 1:numel(labels)
                testCase.verifyLessThanOrEqual(strlength(string(labels(k).Text)), 12, labels(k).Text);
                testCase.verifyNotEmpty(labels(k).Tooltip, labels(k).Text);
            end
            tbl = findobj(st.Figure, "Tag", "Table");
            labels = findobj(tbl, "Type", "uilabel");
            for k = 1:numel(labels)
                testCase.verifyLessThanOrEqual(strlength(string(labels(k).Text)), 12, labels(k).Text);
            end
        end

        % ---- 5: an edit computes the runs again; other variables remove them ----

        function aCheckComputesTheRunsAgainAndOtherVariablesRemoveThem(testCase)
            st = testCase.makeStudio();
            ed = st.Editor;
            ed.setEquations(["x' = y"; "y' = -sin(x) - c*y"]);
            ed.setParameters("c = 0.25");
            ed.setInitial(["x = 1"; "y = 0"]);
            testCase.verifyTrue(ed.check());
            testCase.verifyFalse(contains(st.Status, "Removed"));
            st.Plane.setT(10);
            st.Plane.clickAt(1, 0);
            st.Plane.clickAt(-1, 0.5);
            n = numel(st.Plane.Items);
            testCase.assertGreaterThan(n, 0);
            ed.setParameters("c = 0.5");
            testCase.verifyTrue(ed.check());
            testCase.verifyTrue(contains(st.Status, "Computed " + n + " trajectories again."), st.Status);
            testCase.verifyFalse(contains(st.Status, "Removed"), st.Status);
            testCase.verifyNumElements(st.Plane.Items, n);
            testCase.verifyEqual(cellfun(@(c) c.P, st.Plane.Items), 0.5 * ones(1, n));
            % Other variables: the runs go. The run of the opening picture
            % is not counted.
            ed.setEquations(["u' = v"; "v' = -sin(u) - c*v"]);
            ed.setInitial(["u = 1"; "v = 0"]);
            testCase.verifyTrue(ed.check());
            testCase.verifyTrue(contains(st.Status, "Removed " + (n - 1) + " run"), st.Status);
            testCase.verifyTrue(contains(st.Status, "old model"), st.Status);
            testCase.verifyNumElements(st.Plane.Items, 1);
            testCase.verifyEqual(st.Plane.Items{1}.X0, [1; 0]);
        end

        function openInPhasePlaneComputesTheRunsAgain(testCase)
            st = testCase.makeStudio();
            ed = st.Editor;
            ed.setEquations(["x' = y"; "y' = -x"]);
            ed.setInitial(["x = 1"; "y = 0"]);
            ed.check();
            st.Plane.setT(10);
            st.Plane.clickAt(1, 0);
            ed.openPhasePlane(Visible = "off");
            testCase.verifyTrue(contains(st.Status, "Computed 2 trajectories again."), st.Status);
            testCase.verifyFalse(contains(st.Status, "Removed"), st.Status);
            testCase.verifyNumElements(st.Plane.Items, 2);
        end

        % ---- 6: pop-outs close with the window ----

        function deletingStudioClosesItsPopOutFigures(testCase)
            m = phasecont.Model.fromSource("par s=10,r=28,b=2.6666666666666665" + newline + ...
                "x'=s*(y-x)" + newline + "y'=r*x-y-x*z" + newline + "z'=x*y-b*z" + newline + ...
                "init x=1,y=1,z=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            st.Plane.setZAxis("z");
            f1 = st.Plane.popOut();
            f2 = st.Plane.popOut();
            testCase.addTeardown(@() deleteIfValid(f1));
            testCase.addTeardown(@() deleteIfValid(f2));
            testCase.verifyTrue(isvalid(f1) && isvalid(f2));
            delete(st);
            testCase.verifyFalse(isvalid(f1));
            testCase.verifyFalse(isvalid(f2));
        end

        function aPopOutThatTheUserClosedDoesNotBreakDelete(testCase)
            m = testCase.morrisLecar();
            st = phasecont.app.Studio(Visible = "off", Model = m);
            f = st.Plane.popOut();
            delete(f);
            testCase.verifyWarningFree(@() delete(st));
        end

        function theCommandThatOwnsTheWindowAlsoClosesItsPopOut(testCase)
            m = testCase.morrisLecar();
            pp = phasecont.app.PhasePlane(m, Visible = "off");
            f = pp.popOut();
            testCase.addTeardown(@() deleteIfValid(f));
            delete(pp);
            testCase.verifyFalse(isvalid(f));
        end

        % ---- 7: toolbar Open and Save session ----

        function toolbarSessionButtonsFollowThePlane(testCase)
            st = testCase.makeStudio();
            open = findobj(st.Figure, "Tag", "pc-tool-open");
            save = findobj(st.Figure, "Tag", "pc-tool-save-session");
            testCase.verifyEqual(string(open.Enable), "on");
            testCase.verifyEqual(string(save.Enable), "off");
            testCase.verifyNotEmpty(open.ButtonPushedFcn);
            testCase.verifyNotEmpty(save.ButtonPushedFcn);
            st.openModel(testCase.morrisLecar());
            testCase.verifyEqual(string(save.Enable), "on");
            delete(st.Plane);
            testCase.verifyEqual(string(save.Enable), "off");
            for t = ["replay" "export-latex"]
                testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-tool-" + t).Enable), "off");
            end
        end

        function toolbarButtonsStayOffWithoutALivePlane(testCase)
            st = testCase.makeStudio(Live = "Model");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-tool-open").Enable), "off");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-tool-save-session").Enable), "off");
            testCase.verifyError(@() st.openSession("x.json"), "phasecont:app:noPlane");
            testCase.verifyError(@() st.saveSession("x.json"), "phasecont:app:noPlane");
        end

        function sessionRoundTripThroughTheWindow(testCase)
            m = testCase.morrisLecar();
            st = testCase.makeStudio(Model = m);
            st.Plane.clickAt(-20, 0.2);
            st.Plane.setParameter("I", 90);
            n = numel(st.Plane.Items);
            file = fullfile(testCase.Temp, "round.pcsession.json");
            st.saveSession(file);
            testCase.verifyTrue(isfile(file));
            testCase.verifyTrue(contains(st.Status, "Saved"));
            % Into a window that has a plane, and into one that has none.
            st.Plane.clear();
            st.openSession(file);
            testCase.verifyEqual(numel(st.Plane.Items), n);
            st2 = testCase.makeStudio();
            st2.openSession(file);
            testCase.verifyEqual(numel(st2.Plane.Items), n);
            testCase.verifyEqual(st2.Plane.Params, st.Plane.Params);
            testCase.verifyEqual(string(findobj(st2.Figure, "Tag", "pc-tool-save-session").Enable), "on");
        end

        % ---- 8: README ----

        function readmeSaysWhatTheUnbuiltPanelsShow(testCase)
            text = fileread(fullfile(testCase.Root, "README.md"));
            testCase.verifyFalse(contains(text, "run, ensemble and fit panels are empty"));
            testCase.verifyTrue(contains(text, "hold a note"));
        end
    end
end

function tf = isDescendant(obj, ancestor)
tf = false;
while ~isempty(obj) && isa(obj, "handle") && isprop(obj, "Parent")
    if obj == ancestor
        tf = true;
        return
    end
    obj = obj.Parent;
end
end

function deleteIfValid(f)
if isvalid(f)
    delete(f);
end
end
