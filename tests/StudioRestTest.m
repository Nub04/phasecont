classdef StudioRestTest < matlab.unittest.TestCase
    % Smaller repairs of the Studio window: what a session keeps, how the
    % number boxes read text, status lines, help texts and the labels of the
    % diagram. The windows are hidden unless a test says otherwise.

    properties (Constant)
        % A Hopf point at mu = 0.
        Hopf = "par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0.1,y=0" + newline + "done" + newline
        % Two delay states with a Hopf point at a = pi/2.
        Wright = "par a=1, tau=1" + newline + "x'=-a*delay(x,tau)" + newline + ...
            "y'=-y" + newline + "done" + newline
        Three = "par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline + "z'=-z" ...
            + newline + "done" + newline
        Line2 = "par a=0" + newline + "x'=a-x" + newline + "y'=-y" + newline + "done" + newline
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
        function st = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function st = window(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function file = temp(testCase, name)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = string(fullfile(f.Folder, name));
        end

        function file = write(testCase, name, text)
            file = testCase.temp(name);
            fid = fopen(file, "w");
            testCase.assertGreaterThan(fid, 0);
            fwrite(fid, unicode2native(char(text), "UTF-8"));
            fclose(fid);
        end

        function press(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function runNow(testCase, st)
            st.Runner.start();
            testCase.assertTrue(st.Runner.waitRun(90));
        end
    end

    methods (Test)
        function aCommaInABoxOfTheRunTabIsRefused(testCase)
            st = testCase.open(testCase.Hopf);
            from = testCase.one(st, "pc-run-from");
            to = testCase.one(st, "pc-run-to");
            from.Value = '0,5';
            to.Value = '2';
            testCase.verifyError(@() st.Runner.options(), "phasecont:app:badOption");
            testCase.verifySubstring(said(@() st.Runner.options()), "point for decimals");
            from.Value = '';
            to.Value = '';
            testCase.one(st, "pc-run-steps").Value = '1,000';
            testCase.verifyError(@() st.Runner.options(), "phasecont:app:badOption");
        end

        function aCommaInABoxOfTheEnsembleTabIsRefused(testCase)
            st = testCase.open(testCase.Hopf);
            st.Ensembler.setT("1,5");
            testCase.verifyError(@() st.Ensembler.start(), "phasecont:app:badOption");
            testCase.verifySubstring(said(@() st.Ensembler.start()), "point for decimals");
            st.Ensembler.setT("1");
            st.Ensembler.setGrid("2,0");
            testCase.verifyError(@() st.Ensembler.start(), "phasecont:app:badOption");
            testCase.verifySubstring(said(@() st.Ensembler.start()), "point for decimals");
        end

        function aCommaInTheSliceTableIsRefused(testCase)
            st = testCase.open(testCase.Three);
            t = findobj(st.Panels.Slice, "Type", "uitable");
            testCase.assertNumElements(t, 1);
            edit = t.CellEditCallback;
            % A column of numbers reads 0,5 as 5 and keeps what was typed.
            t.Data.Value(1) = 5;
            edit(t, struct("Indices", [1 2], "NewData", 5, "EditData", '0,5'));
            testCase.verifyEqual(st.Plane.Slice(3), 0);
            testCase.verifyEqual(t.Data.Value(1), 0, "the cell keeps what was refused");
            testCase.verifySubstring(st.Status, "point for decimals");
            edit(t, struct("Indices", [1 2], "NewData", '0,5', "EditData", '0,5'));
            testCase.verifyEqual(st.Plane.Slice(3), 0);
            edit(t, struct("Indices", [1 2], "NewData", 0.5, "EditData", '0.5'));
            testCase.verifyEqual(st.Plane.Slice(3), 0.5);
        end

        function aCommaInTheParameterTableIsRefused(testCase)
            st = testCase.open(testCase.Three);
            tables = findall(st.Figure, "Type", "uitable");
            t = tables(arrayfun(@(h) istable(h.Data) ...
                && any(string(h.Data.Properties.VariableNames) == "Parameter"), tables));
            testCase.assertNumElements(t, 1);
            edit = t.CellEditCallback;
            t.Data.Value(1) = 5;
            edit(t, struct("Indices", [1 2], "NewData", 5, "EditData", '0,5'));
            testCase.verifyEqual(st.Plane.Params(1), 1);
            testCase.verifyEqual(t.Data.Value(1), 1, "the cell keeps what was refused");
            testCase.verifySubstring(st.Status, "Type a with a point for decimals, not a comma.");
            t.Data.Value(1) = 0.5;
            edit(t, struct("Indices", [1 2], "NewData", 0.5, "EditData", '0.5'));
            testCase.verifyEqual(st.Plane.Params(1), 0.5);
        end

        function theDialogForAFunctionFileReadsArithmetic(testCase)
            f = testCase.write("two_rhs.m", "function dydt = two_rhs(t, y, p)" + newline ...
                + "dydt = zeros(2, 1);" + newline + "dydt(1) = -p(1)*y(1);" + newline ...
                + "dydt(2) = y(1) - y(2);" + newline + "end" + newline);
            st = testCase.window();
            st.Editor.openMatlabFile(f, {'1/3, pi', 'x y', 'a = 2'});
            testCase.assertNotEmpty(st.Editor.Model, st.Status);
            testCase.verifyEqual(st.Editor.Model.Init(:), [1/3; pi]);
            % A plus sign in front was taken before and still is.
            st.Editor.openMatlabFile(f, {'+1, -2', 'x y', 'a = 2'});
            testCase.verifyEqual(st.Editor.Model.Init(:), [1; -2], st.Status);
            testCase.verifyError(@() st.Editor.openMatlabFile(f, {'1 two', 'x y', ''}), ...
                "phasecont:app:badAssignment");
            testCase.verifySubstring(said(@() st.Editor.openMatlabFile(f, {'1 two', 'x y', ''})), ...
                """two""");
        end

        function aSavedSessionHasTheBytesOfTheRunsAndTheSettings(testCase)
            st = testCase.open(testCase.Line2);
            st.Plane.setDirection("Backward");
            st.Plane.addTrajectory(0.5, 0.5);
            a = testCase.temp("a.json");
            st.Plane.saveSession(a);
            S = phasecont.Session.load(a);
            testCase.addTeardown(@() delete(S.Model));
            b = testCase.temp("b.json");
            S.save(b);
            phasecont.internal.sessionCodec.appendApp(b, struct("direction", "Backward"));
            testCase.verifyEqual(noTime(a), noTime(b));
        end

        function aSessionKeepsTheBoxesOfTheRunTab(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            r.setBounds([-1 1]);
            r.setSteps(300);
            r.setMore("Hmax = 0.5");
            file = testCase.temp("s.json");
            st.Plane.saveSession(file);
            app = phasecont.internal.sessionCodec.readApp(file);
            testCase.assertTrue(isfield(app, "run"), "no key run");
            testCase.verifyEqual(app.run, struct("From", '-1', "To", '1', ...
                "Steps", '300', "More", 'Hmax = 0.5'));

            st2 = testCase.window();
            st2.openSession(file);
            testCase.verifyBoxes(st2, ["-1" "1" "300" "Hmax = 0.5"]);
            p = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(p));
            fig = p.Figure;
            testCase.verifyEqual(string(findobj(fig, "Tag", "pc-run-more").Value), "Hmax = 0.5");

            % Opened and saved again the file is the same but for its time.
            again = testCase.temp("t.json");
            st2.Plane.saveSession(again);
            testCase.verifyEqual(noTime(again), noTime(file));
        end

        function aSessionWithoutRunSettingsOpensWithEmptyBoxes(testCase)
            st = testCase.open(testCase.Hopf);
            file = testCase.temp("plain.json");
            st.Plane.saveSession(file);
            testCase.verifyFalse(contains(string(fileread(file)), """app"""));
            st2 = testCase.open(testCase.Hopf);
            st2.Runner.setBounds([-1 1]);
            st2.openSession(file);
            testCase.verifyBoxes(st2, ["" "" "" ""]);
            again = testCase.temp("again.json");
            st2.Plane.saveSession(again);
            testCase.verifyEqual(noTime(again), noTime(file));
        end

        function aReopenedSessionKeepsTheSliderRange(testCase)
            % The range of a slider is the range of the button Diagram.
            text = "par a=1" + newline + "x'=a-x" + newline + "done" + newline;
            st = testCase.open(text);
            range = @(w) [testCase.one(w, "pc-slider-from-1").Value, ...
                testCase.one(w, "pc-slider-to-1").Value];
            before = range(st);
            st.Plane.setParameter("a", 0.75);
            testCase.assertEqual(range(st), before);
            file = testCase.temp("range.json");
            st.Plane.saveSession(file);
            st2 = testCase.window();
            st2.openSession(file);
            testCase.verifyEqual(range(st2), before);
            again = testCase.temp("range2.json");
            st2.Plane.saveSession(again);
            testCase.verifyEqual(noTime(again), noTime(file));
        end

        function runSettingsThatCannotBeReadAreSaid(testCase)
            st = testCase.open(testCase.Hopf);
            file = testCase.temp("bad.json");
            st.Plane.saveSession(file);
            phasecont.internal.sessionCodec.appendApp(file, struct("run", 5));
            st2 = testCase.window();
            st2.openSession(file);
            testCase.verifySubstring(st2.Status, "Run settings");
        end

        function aDelaySessionRefillsTheRoots(testCase)
            st = testCase.open(testCase.Wright);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("a");
            r.setBounds([1 2]);
            r.setRoots(20, -1);
            testCase.runNow(st);
            file = testCase.temp("d.json");
            st.Plane.saveSession(file);
            st2 = testCase.window();
            st2.openSession(file);
            testCase.verifyEqual(string(testCase.one(st2, "pc-run-rootsn").Value), "20");
            testCase.verifyEqual(string(testCase.one(st2, "pc-run-remin").Value), "-1");
        end

        function aModelFileGivenToOpenIsOpenedAsAModel(testCase)
            st = testCase.open(testCase.Hopf);
            f = testCase.write("m.ode", "u'=-u" + newline + "done" + newline);
            testCase.verifyWarningFree(@() st.openAsked(f));
            testCase.verifyEqual(st.Model.Variables, "u");
            % The button passes a path of chars, as uigetfile gives it.
            g = testCase.write("n.ode", "v'=-v" + newline + "done" + newline);
            testCase.verifyWarningFree(@() st.openAsked(char(g)));
            testCase.verifyEqual(st.Model.Variables, "v");
        end

        function bothOpenButtonsOpenAModelFile(testCase)
            st = testCase.open(testCase.Hopf);
            f = testCase.write("m.ode", "u'=-u" + newline + "done" + newline);
            % No dialog comes up: GetFile of the window names the file for the
            % top bar, and a uigetfile of this test for the settings.
            [folder, name, ext] = fileparts(f);
            stand = testCase.write("uigetfile.m", ...
                "function [f, d] = uigetfile(varargin)" + newline ...
                + "f = '" + name + ext + "';" + newline ...
                + "d = ['" + folder + "' filesep];" + newline + "end" + newline);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fileparts(stand)));
            % The Open button of the LaTeX tab opens a .tex file, so it is not meant.
            buttons = [findall(st.Figure, "Tag", "pc-tool-open"); ...
                findall(st.Figure, "-isa", "matlab.ui.control.Button", "Tooltip", "Open session")];
            testCase.assertNumElements(buttons, 2, "one in the top bar, one in the settings");
            % The button of the top bar asks through GetFile, which tests set.
            st.GetFile = @(varargin) deal(char(name + ext), char(folder + filesep));
            top = buttons(1);
            top.ButtonPushedFcn(top, struct());
            testCase.verifyEqual(st.Model.Variables, "u");
            % The model of the window is another now, so put the first back.
            st.openModel(phasecont.Model.fromSource(testCase.Hopf));
            settings = findall(st.Figure, "-isa", "matlab.ui.control.Button", "Tooltip", "Open session");
            settings.ButtonPushedFcn(settings, struct());
            testCase.verifyEqual(st.Model.Variables, "u");
        end

        function aClickOutsideTheWindowOfThePlaneIsSaid(testCase)
            st = testCase.open(testCase.Line2);
            r = st.Runner;
            r.setState([0 0]);
            r.setBounds([0 10]);
            testCase.runNow(st);
            br = r.Branches{1};
            r.clickDiagram(br.Alpha(end), br.U(end, 1));
            testCase.verifyGreaterThan(st.Plane.Params(1), 5);
            testCase.verifySubstring(st.Status, "outside the window: press Fit.");
        end

        function oneItemIsSaidInTheSingular(testCase)
            st = testCase.open(testCase.Line2);
            st.Plane.addTrajectory(0.5, 0.5);
            n = numel(st.Plane.Items);
            testCase.assumeEqual(n, 1);
            file = testCase.temp("one.json");
            st.Plane.saveSession(file);
            testCase.verifySubstring(st.Status, "Saved 1 item to ");
            st.Plane.setParameter("a", 0.5);
            testCase.verifySubstring(st.Status, "Removed 1 trajectory or equilibrium ");
            st.Plane.addTrajectory(0.5, 0.5);
            st.Plane.clear();
            testCase.verifySubstring(st.Status, "Cleared 1 item.");
            st.openSession(file);
            testCase.verifySubstring(st.Status, "Loaded 1 trajectory and 0 equilibria.");
        end

        function oneReplayedRunIsSaidInTheSingular(testCase)
            st = testCase.open(testCase.Line2);
            st.Plane.addTrajectory(0.5, 0.5);
            file = testCase.temp("run.json");
            st.saveSession(file);
            res = st.replaySession(file);
            testCase.assertNumElements(res, 1);
            testCase.verifySubstring(st.Status, "Replayed 1 run: 1 passed");
        end

        function oneBranchIsSaidInTheSingular(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.runNow(st);
            testCase.assertNumElements(r.Branches, 1);
            r.loadBranches(r.Branches);
            testCase.verifySubstring(st.Status, "Loaded 1 branch into the diagram.");
            file = testCase.temp("br.json");
            st.Plane.saveSession(file);
            st2 = testCase.window();
            st2.openSession(file);
            testCase.verifySubstring(st2.Status, "1 branch is in the diagram.");
        end

        function theWarningOfAGrownPeriodDoesNotStartWithTheMesh(testCase)
            w = "7 of 40 points have no trivial multiplier within 1e-2 of 1 (largest " ...
                + "distance 3.000e-01); the mesh is too coarse, increase NTST or NCOL";
            grew = w + "; the period grew fourfold or more along the branch, as near a " ...
                + "homoclinic orbit, where a finer mesh may not help";
            plain = phasecont.app.RunPanel.groupWarnings(["could not locate LP between points 1 and 2"; w]);
            testCase.verifyTrue(startsWith(plain(1), "Increase NTST or NCOL"), plain(1));
            out = phasecont.app.RunPanel.groupWarnings(grew);
            testCase.verifyEqual(out, grew);
        end

        function aFailureThatNamesItsCauseIsShownAsItIs(testCase)
            say = @(text) phasecont.app.RunPanel.plainError( ...
                MException("phasecont:engine:numeric", "%s", text), true);
            for text = [ ...
                    "singular matrix: the Jacobian is singular in the Newton iteration for " ...
                        + "the first point; likely causes are a start on a fold"
                    "singular matrix: the bordered matrix at the start" + newline ...
                        + "START is a Hopf point, and Free = ""a"" may not move it."
                    "Newton failed after 8 iterations, residual 1e0" + newline ...
                        + "The first cycle at the Hopf point did not converge: try a smaller Eps."].'
                testCase.verifyEqual(say(text), text);
            end
            testCase.verifySubstring(say("singular matrix: matrix is singular to working precision"), ...
                "(Engine:");
        end

        function theKeyNamesTheRingAndTheLineOfNow(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.runNow(st);
            key = testCase.one(st, "pc-diagram-key");
            testCase.verifyEqual(string(key.Text), ...
                "solid stable, dashed not stable, pink: mu now");
            k = find(string({r.Branches{1}.Specials.Label}) == "H", 1);
            r.pickSpecial(1, k);
            testCase.verifyEqual(string(key.Text), ...
                "solid stable, dashed not stable, ring: next start, pink: mu now");
        end

        function awiderWindowStaysOnTheWorkspace(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.resize(st, 900, 700);
            testCase.assertEqual(st.LayoutMode, "narrow");
            st.show("Diagram");
            tabs = st.Panels.LaTeX.Parent;
            testCase.resize(st, 1700, 950);
            testCase.assertEqual(st.LayoutMode, "wide");
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "Workspace");
            % A tab that stays keeps the view.
            testCase.resize(st, 900, 700);
            st.show("LaTeX");
            testCase.resize(st, 1700, 950);
            testCase.verifyEqual(tabs.SelectedTab, st.Panels.LaTeX);
        end

        function theInitialValuesGiveRoomAfterAResize(testCase)
            st = testCase.window();
            st.Editor.setEquations(compose("x%d' = -x%d", (1:6).', (1:6).'));
            st.Editor.setInitial(compose("x%d = 1", (1:6).'));
            testCase.resize(st, 1400, 900);
            testCase.assertTrue(st.Editor.check(), st.Status);
            st.Editor.setSource("@ nonsense=1" + newline + strjoin( ...
                compose("x%d' = -x%d", (1:6).', (1:6).'), newline) + newline + "done");
            st.Editor.selectTab("Source");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.assertNotEmpty(st.Editor.Diagnostics, "no warning to show");
            left = st.Panels.Slice.Parent;
            tall = left.RowHeight{3};
            testCase.resize(st, 1400, 700);
            testCase.verifyLessThan(left.RowHeight{3}, tall);
            testCase.resize(st, 1400, 900);
            testCase.verifyEqual(left.RowHeight{3}, tall);
        end

        function aWindowShownByTheEditorFollowsTheThemeAuto(testCase)
            st = testCase.window();
            st.Editor.setEquations("x' = -x");
            st.Editor.setInitial("x = 1");
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.assumeTrue(isprop(st.Figure, "ThemeMode"));
            st.setTheme("auto");
            st.Editor.openPhasePlane();
            testCase.verifyTrue(logical(st.Figure.Visible));
            testCase.verifyEqual(string(st.Figure.ThemeMode), "auto");
        end

        function aSwitchRunTakesAnEditedDirection(testCase)
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0" ...
                + newline + "done" + newline);
            r = st.Runner;
            r.setState(0);
            r.setBounds([-1 1]);
            testCase.runNow(st);
            k = find(string({r.Branches{1}.Specials.Label}) == "BP", 1);
            r.pickSpecial(1, k);
            testCase.one(st, "pc-run-direction").Value = '-1';
            testCase.runNow(st);
            at = find(cellfun(@(c) (ischar(c) || isstring(c)) && isequal(string(c), "Direction"), r.LastCall), 1);
            testCase.assertNotEmpty(at);
            testCase.verifyEqual(r.LastCall{at + 1}, -1);
        end

        function labelsAtOnePlaceAreWrittenOnce(testCase)
            % The first tutorial of the README: at r = 0 the three runs give
            % a branch point each and a fold.
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" ...
                + newline + "done" + newline);
            testCase.press(st, "pc-slider-diagram-1");
            testCase.assertTrue(st.Runner.waitRun(90));
            st.Plane.setParameter("r", 0.25);
            k = find(arrayfun(@(p) abs(p.U(1) - 0.5) < 1e-6, st.Plane.AutoEquilibria), 1);
            testCase.assertNotEmpty(k);
            st.Plane.selectPoint(k);
            testCase.press(st, "pc-slider-diagram-1");
            testCase.assertTrue(st.Runner.waitRun(90));
            specials = cellfun(@(b) numel(b.Specials), st.Runner.Branches);
            testCase.verifyNumElements(findobj(st.Figure, "Tag", "pc-diagram-special"), ...
                sum(specials), "one mark per special point");
            labels = findobj(st.Figure, "Tag", "pc-diagram-label");
            at = vertcat(labels.UserData);
            testCase.verifyEqual(nnz(abs(at(:, 1)) < 0.02 & abs(at(:, 2)) < 0.02), 1, ...
                strjoin(string(get(labels, "String")), " | "));
            text = string(labels(abs(at(:, 1)) < 0.02 & abs(at(:, 2)) < 0.02).String);
            parts = split(text(1), ", ");
            testCase.verifyEqual(numel(unique(parts)), numel(parts), "each label once");
            testCase.verifyTrue(any(parts == "BP"), text(1));
            testCase.verifyEqual(unique(string(get(labels, "Clipping"))), "on");
        end

        function copyScriptPutsTheScriptOnTheClipboard(testCase)
            st = testCase.open(testCase.Line2);
            st.Plane.addTrajectory(0.5, 0.5);
            st.ClipboardWriter = @(text) setappdata(st.Figure, "clipped", text);
            out = st.copyScript();
            testCase.verifyEqual(string(getappdata(st.Figure, "clipped")), out);
            testCase.verifyEqual(out, st.scriptText());
            testCase.verifySubstring(out, "phasecont.simulate");
            testCase.verifySubstring(st.Status, "to the clipboard");
        end

        function aTickOfALongRunCopiesOnlyWhatItDraws(testCase)
            % StudioCancelLagTest bounds the time of a tick. This bounds its
            % work: the rows of the run that a tick puts together for the
            % drawing, however long the run is.
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            drawnow;
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            cap = 400000;
            r.setSteps(cap);
            r.start();
            testCase.assertTrue(r.waitRun(300));
            testCase.assertEqual(numel(r.Branches{end}.Alpha), cap + 1);
            testCase.assertNotEmpty(r.LiveRows);
            testCase.verifyLessThanOrEqual(max(r.LiveRows), 10000, mat2str(r.LiveRows));
        end

        function everyPublicMethodOfTheWindowsHasHelp(testCase)
            classes = "phasecont.app." + ["EnsemblePanel" "FitPanel" "RunPanel" "Studio"];
            none = strings(1, 0);
            for cls = classes
                mc = meta.class.fromName(cls);
                list = mc.MethodList;
                for k = 1:numel(list)
                    f = list(k);
                    if f.DefiningClass ~= mc || ~isequal(f.Access, 'public') || f.Hidden ...
                            || f.Static || f.Name == extractAfter(cls, "app.")
                        continue
                    end
                    text = string(help(cls + "." + f.Name));
                    if contains(text, "is a function") || strlength(strtrim(text)) == 0
                        none(end+1) = extractAfter(cls, "app.") + "." + f.Name; %#ok<AGROW>
                    end
                end
            end
            testCase.verifyEmpty(none, strjoin(none, ", "));
        end

        function theClassHelpNamesTheMethodsAndOptions(testCase)
            want = {
                "phasecont.app.Studio", ["scriptText" "copyScript" "exportLatex" "replaySession"]
                "phasecont.app.LatexStudio", ["insertModel" "insertDiagramFigure" ...
                    "insertDiagramTable" "Opener"]
                "phasecont.app.PhasePlane", "Visible = "
                "phasecont.Point", ["Index" "Iterate ="]
                };
            for k = 1:size(want, 1)
                text = string(help(want{k, 1}));
                for word = want{k, 2}
                    testCase.verifySubstring(text, word, want{k, 1});
                end
            end
        end
    end

    methods
        function verifyBoxes(testCase, st, want)
            have = arrayfun(@(t) string(testCase.one(st, t).Value), ...
                "pc-run-" + ["from" "to" "steps" "more"]);
            testCase.verifyEqual(have, want);
        end

        function resize(~, st, w, h)
            st.Figure.Position = [50 50 w h];
            st.applyLayout();
            drawnow;
        end
    end
end

function text = said(f)
text = "no error";
try
    f();
catch err
    text = string(err.message);
end
end

function text = noTime(file)
text = regexprep(string(fileread(file)), """created"": ""[^""]*""", """created"": """"");
end
