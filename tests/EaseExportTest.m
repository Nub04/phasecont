classdef EaseExportTest < matlab.unittest.TestCase
    % The buttons Export numbers of the Run tab (the branches of the diagram)
    % and of the Time tab (the runs of the plane). The windows are hidden.

    properties (Constant)
        % Equilibria of x' = a - x^2 fold at a = 0; y decays.
        Fold = "par a=1" + newline + "x'=a-x^2" + newline + "y'=-y" + newline ...
            + "init x=1, y=1" + newline + "done" + newline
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
        function st = open(testCase)
            m = phasecont.Model.fromSource(testCase.Fold);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function branches(testCase, st)
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setFree("a");
            r.setBounds([0.5 2]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            r.setDirection(-1);
            r.setBounds([-0.5 2]);
            r.start();
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNumElements(r.Branches, 2);
        end

        function file = putTo(testCase, st, name)
            d = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = fullfile(d.Folder, name);
            st.PutFile = @(varargin) deal(name, d.Folder);
        end

        function variable(testCase, name)
            testCase.addTeardown(@() evalin("base", "clear " + name));
        end
    end

    methods (Test)
        function oneRowIsSaidInTheSingular(testCase)
            st = testCase.open();
            testCase.addTeardown(@() evalin("base", "clear pcOneRow"));
            said = phasecont.internal.exportNumbers(st, {table(1, VariableNames = "x")}, ...
                "run", "workspace", "pcOneRow");
            testCase.verifySubstring(said, "Put 1 row of 1 run into");
        end

        function theButtonsSayWhyTheyAreGrey(testCase)
            st = testCase.open();
            testCase.verifyEqual(string(testCase.one(st, "pc-diagram-export").Enable), "off");
            testCase.branches(st);
            testCase.verifyEqual(string(testCase.one(st, "pc-diagram-export").Enable), "on");
            d = testCase.one(st, "pc-diagram-export");
            testCase.verifySubstring(string(d.Tooltip), "as numbers");
            st.Runner.clearDiagram();
            testCase.verifySubstring(string(d.Tooltip), "press Start or Diagram first");
            tabs = testCase.one(st, "pc-plane-tabs");
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", new));
            t = testCase.one(st, "pc-time-export");
            testCase.verifyEqual(string(t.Enable), "off");
            testCase.verifySubstring(string(t.Tooltip), "click in the plot");
        end

        function everyBranchGoesIntoOneCsvFile(testCase)
            st = testCase.open();
            testCase.branches(st);
            file = testCase.putTo(st, "diagram.csv");
            st.Runner.exportNumbers("file");
            t = readtable(file, TextType = "string");
            br = st.Runner.Branches;
            n = cellfun(@(b) numel(b.Alpha), br);
            testCase.verifyEqual(height(t), sum(n));
            testCase.verifyEqual(string(t.Properties.VariableNames(1:2)), ["branch" "a"]);
            testCase.verifyEqual(t.branch, repelem((1:2).', n(:)));
            testCase.verifyEqual(t.a, [br{1}.Alpha; br{2}.Alpha], "RelTol", 1e-14);
            testCase.verifyEqual(t.x, [br{1}.U(:, 1); br{2}.U(:, 1)], "RelTol", 1e-14);
            testCase.verifySubstring(st.Status, "rows of 2 branches to ");
            testCase.verifySubstring(st.Status, "diagram.csv.");
        end

        function cancelInTheFileDialogWritesNothing(testCase)
            st = testCase.open();
            testCase.branches(st);
            st.PutFile = @(varargin) deal(0, 0);
            said = st.Status;
            st.Runner.exportNumbers("file");
            testCase.verifyEqual(st.Status, said);
        end

        function aFileThatCannotBeWrittenIsSaid(testCase)
            st = testCase.open();
            testCase.branches(st);
            bad = fullfile(tempdir, "no-such-folder-pc", "x.csv");
            testCase.verifyError(@() st.Runner.exportNumbers("file", bad), "phasecont:app:saveFailed");
        end

        function theWorkspaceNameIsAskedAboutWhenItIsThere(testCase)
            st = testCase.open();
            testCase.branches(st);
            testCase.variable("pcEaseNumbers");
            st.Runner.exportNumbers("workspace", "pcEaseNumbers");
            t = evalin("base", "pcEaseNumbers");
            testCase.verifyClass(t, "table");
            testCase.verifySubstring(st.Status, "into the workspace variable pcEaseNumbers.");
            assignin("base", "pcEaseNumbers", 5);
            st.Confirm = @(~, ~) false;
            st.Runner.exportNumbers("workspace", "pcEaseNumbers");
            testCase.verifyEqual(evalin("base", "pcEaseNumbers"), 5);
            testCase.verifySubstring(st.Status, "nothing was written");
            st.Confirm = @(~, ~) true;
            st.Runner.exportNumbers("workspace", "pcEaseNumbers");
            testCase.verifyClass(evalin("base", "pcEaseNumbers"), "table");
            testCase.verifyError(@() st.Runner.exportNumbers("workspace", "2 x"), "phasecont:app:badOption");
        end

        function aCycleBranchAndAnEquilibriumBranchShareTheFile(testCase)
            st = testCase.open();
            m = phasecont.Model.fromSource("par mu=1" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline ...
                + "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0, y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            br = phasecont.continuation(m, [0; 0], Free = "mu", Direction = -1, Bounds = [-1 2]);
            lc = phasecont.continuation(m, br.points("H"), Type = "LC", Free = "mu", ...
                Bounds = [-1 1], NTST = 10, NCOL = 4, MaxSteps = 5);
            st.Runner.loadBranches({br, lc});
            testCase.variable("pcEaseMixed");
            st.Runner.exportNumbers("workspace", "pcEaseMixed");
            t = evalin("base", "pcEaseMixed");
            testCase.verifyEqual(height(t), numel(br.Alpha) + numel(lc.Alpha));
            testCase.verifyTrue(all(isnan(t.period(t.branch == 1))));
            testCase.verifyTrue(all(isnan(t.x(t.branch == 2))));
            testCase.verifyEqual(t.period(t.branch == 2), lc.Period, "RelTol", 1e-14);
        end

        function theTimeTabExportsTheRuns(testCase)
            st = testCase.open();
            st.Plane.clickAt(1.5, 1);
            st.Plane.clickAt(0.5, -1);
            tabs = testCase.one(st, "pc-plane-tabs");
            new = tabs.Children(string({tabs.Children.Title}) == "Time");
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", new));
            b = testCase.one(st, "pc-time-export");
            testCase.assertEqual(string(b.Enable), "on");
            file = testCase.putTo(st, "runs.csv");
            testCase.variable("pcEaseRuns");
            st.Plane.exportRunNumbers("file");
            t = readtable(file);
            testCase.verifyEqual(string(t.Properties.VariableNames(1:4)), ["run" "t" "x" "y"]);
            testCase.verifyEqual(unique(t.run), [1; 2]);
            testCase.verifySubstring(st.Status, "of 2 runs to ");
        end
    end
end
