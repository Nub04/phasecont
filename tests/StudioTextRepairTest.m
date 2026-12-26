classdef StudioTextRepairTest < matlab.unittest.TestCase
    % What the Studio window says in its status line and in the help, and
    % what its small windows keep and show. The windows are hidden.

    properties (Constant)
        Recursion = "f(n)=if(n>1)then(f(n-1))else(0)" + newline
        Decay = "par a=1, c=1" + newline + "x'=-a*x" + newline + "y'=-c*y" + newline ...
            + "init x=1,y=1" + newline + "@ xlo=-0.5, xhi=1.5, ylo=-0.5, yhi=1.5" + newline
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
            m = phasecont.Model.fromSource(text + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function st = open(testCase, text)
            st = phasecont.app.Studio(Visible = "off", Model = testCase.model(text));
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function press(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function startButton(testCase, st)
            testCase.press(st, "pc-run-start");
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function resize(~, st, wide, high)
            st.Figure.Position(3:4) = [wide high];
            st.applyLayout();
            drawnow;
        end

        function d = folder(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            d = string(t.Folder);
        end
    end

    methods (Test)
        % ---- a cycle that finds no first orbit ----

        function aCycleWithoutAFirstOrbitSaysTheBoxH0(testCase)
            st = testCase.open("par a=1, b=1.5, s=1e-6" + newline ...
                + "x'=s*a-(b+1)*x+x^2*y/s^2" + newline + "y'=b*x-x^2*y/s^2");
            r = st.Runner;
            r.setState([1e-6 1.5e-6]);
            r.setFree("b");
            r.setBounds([1 3]);
            testCase.startButton(st);
            k = find(string({r.Branches{1}.Specials.Label}) == "H", 1);
            testCase.assertNotEmpty(k, st.Status);
            r.pickSpecial(1, k);
            r.setType("LC");
            r.setBounds([1 3]);
            r.setMore("H0 = 0.009");
            testCase.startButton(st);
            testCase.verifySubstring(st.Status, "first orbit");
            testCase.verifySubstring(st.Status, "H0 under More");
            testCase.verifyFalse(contains(st.Status, "equilibrium was found"), st.Status);
            testCase.verifyFalse(contains(st.Status, "near it"), st.Status);
            testCase.verifyEqual(count(st.Status, "0.01 of their size"), 1, st.Status);
        end

        function bothFirstOrbitFailuresKeepTheHint(testCase)
            hint = "if the states are far from 1 in size, set H0 to about 0.01 of their size or rescale the model";
            for text = ["singular matrix: matrix is singular to working precision; " + hint
                    "Newton failed after 6 iterations, residual not available; " ...
                    + "the first orbit next to the Hopf point was not found: " + hint].'
                said = phasecont.app.RunPanel.plainError( ...
                    MException("phasecont:engine:numeric", "%s", text), true);
                testCase.verifySubstring(said, "first orbit");
                testCase.verifySubstring(said, "H0 under More");
                testCase.verifyFalse(contains(said, "equilibrium was found"), said);
                testCase.verifyFalse(contains(said, "no equilibrium near it"), said);
                testCase.verifyEqual(count(said, "far from 1 in size"), 1, said);
            end
        end

        % ---- why a run stopped, said once ----

        function aStepThatGotTooSmallIsNotGuessedAt(testCase)
            st = testCase.open("par al=9e5, c=1e6" + newline + "x'=al+1e-30*sqrt(c-al)-x");
            r = st.Runner;
            r.setState(9e5);
            r.setBounds([0 2e6]);
            r.setMore("H0 = 1e3, Hmax = 1e5");
            testCase.startButton(st);
            testCase.assertEqual(r.Branches{1}.Stop, "StepTooSmall");
            testCase.verifySubstring(st.Status, "The run stopped near al = ");
            testCase.verifyEqual(count(st.Status, "not a finite number"), 1, st.Status);
            testCase.verifyFalse(contains(st.Status, "may stop being defined"), st.Status);
        end

        function theEndWarningDoesNotAskForMoreOfWhatRanOut(testCase)
            br = struct("Stop", "Error", "Warnings", ...
                "the run stopped: bad problem: not enough memory to keep more points; ask for fewer steps");
            was = warning("error", "phasecont:continuation:checkBranch");
            testCase.addTeardown(@() warning(was));
            try
                phasecont.internal.warnEnd({br}, false);
                testCase.verifyFail("no warning");
            catch err
                testCase.verifySubstring(err.message, "(br.Stop = ""Error""): not enough memory");
                testCase.verifyFalse(contains(err.message, "Hmax"), err.message);
            end
        end

        % ---- why a run of the plane stopped ----

        function thePlaneNamesTheReasonOfTheTrajectory(testCase)
            said = phasecont.internal.planeErrorText(["the right-hand side uses if"
                "the run stopped: bad problem: not enough memory to keep more points; ask for fewer steps"]);
            testCase.verifyEqual(said, ": not enough memory to keep more points; ask for fewer steps.");
            model = ": the model could not be evaluated there (NaN or infinity, for example).";
            testCase.verifyEqual(phasecont.internal.planeErrorText("the run stopped: NaN or infinity in F"), model);
            testCase.verifyEqual(phasecont.internal.planeErrorText(strings(0, 1)), model);
            st = testCase.open("x'=y" + newline + "y'=-x+1/(x-x)" + newline + "init x=1,y=0");
            st.Plane.clickAt(1, 0);
            testCase.verifySubstring(st.Status, "(Error): the model could not be evaluated");
        end

        % ---- counts of one ----

        function oneStepIsOneStep(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x");
            r = st.Runner;
            r.setState(1);
            r.setSteps(1);
            testCase.startButton(st);
            testCase.verifySubstring(st.Status, "stopped after 1 step;");
            testCase.verifySubstring(st.Status, "2 points");
            testCase.verifyFalse(contains(st.Status, "1 steps"), st.Status);
        end

        function otherCountsOfOneReadAsOne(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x");
            r = st.Runner;
            r.setState(1);
            r.setSteps(3);
            testCase.startButton(st);
            testCase.verifyError(@() r.pickSpecial(7, 1), "phasecont:app:badPoint");
            try
                r.pickSpecial(7, 1);
            catch err
                testCase.verifySubstring(err.message, "There is 1 branch");
            end
            file = testCase.folder() + "/one.pcsession.json";
            st.saveSession(file);
            st.openSession(file);
            testCase.verifyFalse(contains(st.Status, "1 branches"), st.Status);
        end

        function oneMemberIsOneMember(testCase)
            st = testCase.open(testCase.Decay);
            E = st.Ensembler;
            E.setT(1);
            E.setGrid(1);
            E.setPrecision("double");
            E.start();
            testCase.verifyFalse(contains(st.Status, "1 members"), st.Status);
            testCase.assertTrue(E.waitRun(60));
            testCase.verifySubstring(st.Status, "1 member ");
            testCase.verifyFalse(contains(st.Status, "1 members"), st.Status);
        end

        % ---- a form that the Equations box does not read ----

        function theEquationsBoxNamesTheFormsItReads(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            box = testCase.one(st, "pc-editor-eq");
            for text = ["\dot{x} = -x" "f(x) = -x"]
                box.Value = char(text);
                testCase.verifyFalse(st.Editor.check(), st.Status);
                said = testCase.problems(st);
                testCase.verifyFalse(contains(said, ".ode"), said);
                testCase.verifySubstring(said, "x' = -x");
                testCase.verifySubstring(said, "dx/dt = -x");
            end
            testCase.verifySubstring(said, "f(x) = -x defines a function");
            box.Value = 'x'' = -x +';
            testCase.verifyFalse(st.Editor.check(), st.Status);
            said = testCase.problems(st);
            testCase.verifyFalse(contains(said, ".ode"), said);
        end

        % ---- the toolbar of a narrow window ----

        function theToolbarStaysInsideANarrowWindow(testCase)
            st = testCase.open(testCase.Decay);
            tags = ["pc-tool-open" "pc-tool-save-session" "pc-tool-replay" ...
                "pc-tool-export-latex" "pc-tool-copy-as-script" "pc-theme"];
            for wide = [640 720 1100 1440]
                testCase.resize(st, wide, 700);
                for tag = tags
                    q = getpixelposition(testCase.one(st, tag), true);
                    testCase.verifyLessThanOrEqual(q(1) + q(3), wide, tag + " at " + wide);
                    testCase.verifyGreaterThanOrEqual(q(3), 40, tag + " at " + wide);
                end
            end
        end

        % ---- Samples of a map ----

        function aSamplesNumberThatDoesNotDivideNIsSaidInTheTab(testCase)
            st = testCase.open("par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.2");
            E = st.Ensembler;
            E.setT(100);
            E.setGrid(3);
            E.setPrecision("double");
            pairs = {7, "5 or 10"; 30, "25 or 50"; 300, "100"};
            for k = 1:size(pairs, 1)
                E.setSamples(pairs{k, 1});
                testCase.verifyError(@() E.start(), "phasecont:app:badOption");
                try
                    E.start();
                catch err
                    testCase.verifySubstring(err.message, "Samples");
                    testCase.verifySubstring(err.message, pairs{k, 2});
                    testCase.verifyFalse(contains(err.message, "TSPAN"), err.message);
                end
            end
            % The box of the tab is T, for a map too.
            E.setSamples(7);
            try
                E.start();
                testCase.verifyFail("no error for 7 samples");
            catch err
                testCase.verifySubstring(err.message, "T = 100");
            end
            E.setSamples(20);
            E.start();
            testCase.assertTrue(E.waitRun(60));
            testCase.verifyFalse(contains(st.Status, "failed"), st.Status);
            for t1 = [0 7.5 -3]
                E.setT(t1);
                try
                    E.start();
                    testCase.verifyFail("no error for T = " + t1);
                catch err
                    testCase.verifySubstring(err.message, "whole number of 1 or more in T");
                end
            end
        end

        function theH0SentenceNamesFreeWhereTheEngineDoes(testCase)
            st = testCase.open("par mu=-1, c=0.3" + newline + "x'=mu*x-y-x*(x^2+y^2)" ...
                + newline + "y'=x+mu*y-y*(x^2+y^2)" + newline + "z'=c-z");
            r = st.Runner;
            r.setState([0 0 0.3]);
            r.setFree("mu");
            r.setBounds([-1 1]);
            testCase.startButton(st);
            k = find(string({r.Branches{1}.Specials.Label}) == "H", 1);
            testCase.assertNotEmpty(k);
            r.pickSpecial(1, k);
            r.setType("LC");
            r.setFree("c");
            r.setBounds([-1 1]);
            testCase.startButton(st);
            testCase.verifySubstring(st.Status, "First check that Free moves the Hopf point");
            testCase.verifySubstring(st.Status, "set H0 under More to about 0.01");
        end

        % ---- a singular matrix in a run of cycles or of a curve ----

        function aSingularMatrixSentenceFitsTheKindOfRun(testCase)
            say = @(type) phasecont.app.RunPanel.plainError(MException( ...
                "phasecont:engine:numeric", "%s", ...
                "singular matrix: matrix is singular to working precision"), true, type);
            for type = ["LC" "LP" "H" "PD" "NS" "LPC" "HOM"]
                said = say(type);
                testCase.verifyFalse(contains(said, "No equilibrium was found"), type + ": " + said);
                testCase.verifySubstring(said, "singular matrix");
                testCase.verifySubstring(said, "(Engine:");
            end
            testCase.verifySubstring(say("LC"), "cycle");
            testCase.verifySubstring(say("LP"), "curve");
            testCase.verifySubstring(say("EP"), "No equilibrium was found from this start");
            said = phasecont.app.RunPanel.plainError(MException("phasecont:engine:numeric", ...
                "%s", "Newton failed after 8 iterations, residual 1e0"), true, "LC");
            testCase.verifyFalse(contains(said, "equilibrium"), said);
        end

        % ---- labels at the edges of a branch plot ----

        function aLabelAtTheLeftEdgeStaysInsideTheAxes(testCase)
            m = testCase.model("par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline ...
                + "y'=x+mu*y-y*(x^2+y^2)");
            br = phasecont.continuation(m, [0; 0], Free = "mu", Bounds = [-1 1]);
            fig = figure(Visible = "off");
            testCase.addTeardown(@() close(fig));
            br.plot(Parent = axes(fig));
            ax = findobj(fig, "Type", "axes");
            mark = findobj(ax, "Tag", "pc-label");
            testCase.assertNumElements(mark, 1);
            at = mark.UserData;
            % Three more labels at the same point, and the point at the
            % left edge of the axes.
            for k = 1:3
                text(ax, at(1), at(2), "LP" + k, Tag = "pc-label", UserData = at);
            end
            ax.XLim = [at(1), at(1) + 1];
            drawnow;
            drawnow;
            box = getpixelposition(ax);
            labels = findobj(ax, "Tag", "pc-label");
            testCase.assertNumElements(labels, 4);
            for t = reshape(labels, 1, [])
                t.Units = "pixels";
                testCase.verifyGreaterThanOrEqual(t.Extent(1), -2, string(t.String));
                testCase.verifyLessThanOrEqual(t.Extent(1) + t.Extent(3), box(3) + 3, string(t.String));
                t.Units = "data";
            end
        end

        % ---- the help of H0 ----

        function theHelpOfH0SaysWhatIsTriedWithoutIt(testCase)
            text = string(help("phasecont.continuation"));
            testCase.verifySubstring(text, "When H0 is not given and no cycle");
        end

        % ---- a captured value under the name of a built-in function ----

        function aCapturedValueNamedAsABuiltInIsRefused(testCase)
            sin = [1 2; 3 4];
            h = @(t, x) sin(1) * x;
            testCase.verifyError(@() phasecont.Model.fromFunction(h, Init = 1), ...
                "phasecont:import:unsupported");
            try
                phasecont.Model.fromFunction(h, Init = 1);
            catch err
                testCase.verifySubstring(err.message, "sin");
                testCase.verifySubstring(err.message, "Rename");
            end
            % A captured handle whose own capture has such a name.
            cos = int32(2);
            g = @(x) cos(x);
            h = @(t, x) g(x);
            testCase.verifyError(@() phasecont.Model.fromFunction(h, Init = 1), ...
                "phasecont:import:unsupported");
            % A number under such a name is passed on and used.
            exp = 3;
            h = @(t, x) exp * x;
            m = phasecont.Model.fromFunction(h, Init = 1);
            testCase.addTeardown(@() delete(m));
            testCase.verifyEqual(m.rhs(2), 6);
        end

        % ---- the settings of the Run tab in a session ----

        function aSessionKeepsDirMeshAndTheSearchBox(testCase)
            st = testCase.open(testCase.Decay);
            r = st.Runner;
            d = testCase.folder();
            usual = d + "/usual.pcsession.json";
            st.saveSession(usual);
            said = string(fileread(usual));
            for key = ["""Dir""" """NTST""" """NCOL""" """equilibria"""]
                testCase.verifyFalse(contains(said, key), key);
            end
            r.setDirection(-1);
            r.setMesh(25, 3);
            st.Plane.showEquilibria(false);
            file = d + "/changed.pcsession.json";
            st.saveSession(file);
            st2 = testCase.open(testCase.Decay);
            st2.openSession(file);
            testCase.verifyEqual(testCase.one(st2, "pc-run-direction").Value, '-1');
            testCase.verifyEqual(testCase.one(st2, "pc-run-ntst").Value, '25');
            testCase.verifyEqual(testCase.one(st2, "pc-run-ncol").Value, '3');
            testCase.verifyFalse(st2.Plane.EquilibriaOn);
            testCase.verifyEmpty(st2.Plane.AutoEquilibria);
            % A file without them, as of 1.1.0, gives what the tab opens with.
            st2.openSession(usual);
            testCase.verifyEqual(testCase.one(st2, "pc-run-direction").Value, '+1');
            testCase.verifyEqual(testCase.one(st2, "pc-run-ntst").Value, '40');
            testCase.verifyEqual(testCase.one(st2, "pc-run-ncol").Value, '4');
            testCase.verifyTrue(st2.Plane.EquilibriaOn);
        end

        function aRunSettingThatDoesNotFitIsNamed(testCase)
            st = testCase.open(testCase.Decay);
            note = st.Runner.loadFields(struct("Dir", "2", "NTST", "30"));
            testCase.verifySubstring(note, "not read");
            testCase.verifyEqual(testCase.one(st, "pc-run-direction").Value, '+1');
            testCase.verifyEqual(testCase.one(st, "pc-run-ntst").Value, '30');
        end

        % ---- the LaTeX tab when the window gets narrow ----

        function narrowingKeepsTheLatexTab(testCase)
            st = testCase.open(testCase.Decay);
            testCase.resize(st, 1600, 850);
            tabs = testCase.one(st, "pc-view-tabs");
            st.show("LaTeX");
            drawnow;
            testCase.resize(st, 1100, 700);
            drawnow;
            pause(1);
            drawnow;
            testCase.verifyEqual(st.LayoutMode, "narrow");
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "LaTeX");
            testCase.resize(st, 1600, 850);
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "LaTeX");
            % The other tabs keep their place as before.
            st.show("Plane");
            testCase.resize(st, 1100, 700);
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "Workspace");
            st.show("Diagram");
            testCase.resize(st, 1600, 850);
            testCase.verifyEqual(string(tabs.SelectedTab.Title), "Workspace");
        end

        % ---- a .mat data file with more than one variable ----

        function theFitStatusNamesTheVariableItRead(testCase)
            st = testCase.open(testCase.Decay);
            f = st.Fitter;
            t = (0.5:0.5:3).';
            D = [t exp(-0.5 * t) exp(-2 * t)];
            T = table(t, t);
            d = testCase.folder();
            file = d + "/data.mat";
            save(file, "D", "T");
            f.setData(file);
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setX0([1 1]);
            f.setOptions("T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, " ...
                + "GradTol = 1e-10, StepTol = 1e-10, MaxIter = 100");
            r = f.run();
            testCase.verifyEqual(r.Estimate, [0.5; 2], AbsTol = 1e-6);
            testCase.verifySubstring(st.Status, "the variable D of data.mat");
            testCase.verifySubstring(st.Status, "left out");
            save(file, "D");
            f.run();
            testCase.verifySubstring(st.Status, "the variable D of data.mat");
            testCase.verifyFalse(contains(st.Status, "left out"), st.Status);
            f.setObserve("x");
            save(file, "D", "T");
            testCase.verifyError(@() f.run(), "phasecont:fit:badData");
            try
                f.run();
            catch err
                testCase.verifySubstring(err.message, "left out");
            end
        end

        % ---- the plane: labels, Reset, the phase line and Fit ----

        function theLabelsOfALineOfEquilibriaDoNotCoverEachOther(testCase)
            sir = "par beta=2, gamma=1" + newline + "s'=-beta*s*i" + newline ...
                + "i'=beta*s*i-gamma*i" + newline + "init s=0.9, i=0" + newline ...
                + "@ xlo=0, xhi=1, ylo=0, yhi=1";
            for text = ["x'=0" + newline + "y'=0", sir]
                st = testCase.open(text);
                testCase.resize(st, 1400, 850);
                % A hidden window may lay out the plot later.
                pause(1);
                drawnow;
                p = st.Plane;
                marks = findobj(p.Axes, "Tag", "pc-auto-equilibrium");
                testCase.assertGreaterThan(numel(p.AutoEquilibria), 5);
                testCase.verifyNotEmpty(marks);
                testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-auto-equilibrium", "Visible", "on"), numel(p.AutoEquilibria));
                testCase.verifyClearLabels(p.Axes, ["pc-auto-label" "pc-point-name"]);
                testCase.verifyClearLabels(testCase.one(st, "pc-td-axes"), "pc-td-name");
            end
        end

        function resetGivesTheOpeningRunItsColorAgain(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            file = testCase.folder() + "/decay.ode";
            writelines(testCase.Decay + "done", file);
            st.Editor.openFile(file);
            testCase.resize(st, 1400, 850);
            p = st.Plane;
            opening = testCase.runColors(p);
            testCase.assertNotEmpty(opening);
            p.clickAt(1, 0.5);
            p.clickAt(0.5, 1);
            testCase.press(st, "pc-btn-reset");
            testCase.verifyEqual(testCase.runColors(p), opening);
            p.clickAt(1, 0.5);
            testCase.press(st, "pc-btn-reset");
            testCase.verifyEqual(testCase.runColors(p), opening);
        end

        function aComputedYRangeOfThePhaseLineStaysComputedInASession(testCase)
            text = "par a=1" + newline + "x'=a-x^2" + newline + "init x=0.5";
            st = testCase.open(text);
            p = st.Plane;
            d = testCase.folder();
            usual = d + "/usual.pcsession.json";
            st.saveSession(usual);
            testCase.verifyFalse(contains(string(fileread(usual)), "yComputed"));
            p.setParameter("a", 4);
            w = p.Window;
            file = d + "/edited.pcsession.json";
            st.saveSession(file);
            testCase.zoomLine(p);
            z = p.Window;
            testCase.assertNotEqual(z(3:4), w(3:4), "the y range follows the zoom");
            st2 = testCase.open(text);
            st2.openSession(file);
            testCase.verifyEqual(st2.Plane.Window, w);
            testCase.zoomLine(st2.Plane);
            testCase.verifyEqual(st2.Plane.Window, z, "as without the session");
            % A y range that the user gave stays given.
            st2.openSession(usual);
            st2.Plane.setWindow([-1 1 -7 7]);
            given = d + "/given.pcsession.json";
            st2.saveSession(given);
            st2.openSession(given);
            testCase.zoomLine(st2.Plane);
            testCase.verifyEqual(st2.Plane.Window(3:4), [-7 7]);
        end

        function aFirstFitFromAZoomGivesTheSameWindow(testCase)
            st = testCase.open("x'=x-x^3");
            p = st.Plane;
            p.clickAt(0.1, 0);
            testCase.press(st, "pc-fit-window");
            usual = p.Window;
            testCase.verifyEqual(usual(1:2), [-1.1 1.1], AbsTol = 0.02);
            st = testCase.open("x'=x-x^3");
            p = st.Plane;
            p.clickAt(0.1, 0);
            p.setWindow([0.45 0.55 p.Window(3:4)]);
            testCase.press(st, "pc-fit-window");
            testCase.verifyEqual(p.Window(1:2), usual(1:2), AbsTol = 1e-9);
            first = p.Window;
            testCase.press(st, "pc-fit-window");
            testCase.verifyEqual(p.Window, first);
        end

        % ---- a step that was never taken ----

        function aFirstStepBelowHminIsNotGuessedAt(testCase)
            st = testCase.open("par a=1" + newline + "x'=a-x");
            r = st.Runner;
            r.setState(1);
            r.setBounds([0 2]);
            r.setMore("H0 = 1e-3, Hmin = 1e-2");
            testCase.startButton(st);
            testCase.assertEqual(r.Branches{1}.Stop, "StepTooSmall");
            testCase.verifyEqual(count(st.Status, "no step was taken"), 1, st.Status);
            testCase.verifySubstring(st.Status, "The run stopped near a = 1: no step was taken");
            testCase.verifyFalse(contains(st.Status, "may stop being defined"), st.Status);
        end

        % ---- one column of data ----

        function oneDataColumnIsOneColumn(testCase)
            st = testCase.open(testCase.Decay);
            f = st.Fitter;
            file = testCase.folder() + "/one.csv";
            writematrix([0 1; 1 0.5; 2 0.25], file);
            f.setData(file);
            f.setFit("a");
            f.setObserve("x, y");
            try
                f.run();
                testCase.verifyFail("no error");
            catch err
                testCase.verifySubstring(err.message, "1 column after");
                testCase.verifySubstring(err.message, "2 variables");
            end
        end

        % ---- a captured value that the importer refuses anyway ----

        function aRefusedCaptureKeepsTheAdviceOfTheImporter(testCase)
            gain.k = 2;
            h = @(t, x) gain.k * x;
            try
                phasecont.Model.fromFunction(h, Init = 1);
                testCase.verifyFail("no error");
            catch err
                testCase.verifySubstring(err.message, "by its position");
                testCase.verifyFalse(contains(err.message, "would use"), err.message);
            end
            step = int32(3);
            h = @(t, x) step * x;
            testCase.verifyError(@() phasecont.Model.fromFunction(h, Init = 1), ...
                "phasecont:import:undeclared");
        end

        function aCapturedValueThatWouldBeReplacedIsRefused(testCase)
            sin = [1 2; 3 4];
            h = @(t, x) sin(1) * x;
            testCase.verifyRefused(h, "sin");
            pi = int32(3);
            h = @(t, x) pi * x;
            testCase.verifyRefused(h, "pi");
        end

        % ---- the other buttons of a window whose model was deleted ----

        function noButtonBreaksAfterTheModelWasDeleted(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=y" + newline ...
                + "y'=-x+a" + newline + "done" + newline);
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            testCase.resize(st, 1400, 850);
            delete(m);
            gone = "The model of this window was deleted.";
            tags = ["pc-btn-clear" "pc-slider-add" "pc-slider-diagram-1" "pc-t-half" ...
                "pc-t-double" "pc-case-add" "pc-tool-copy-as-script"];
            % A callback of the plane says it once, so the line is not
            % cleared between these.
            for tag = tags
                b = testCase.one(st, tag);
                b.ButtonPushedFcn(b, struct());
                testCase.verifySubstring(st.Status, gone, tag);
            end
            for tag = ["pc-slider-from-1" "pc-slider-to-1" "pc-slider-target-1"]
                st.setStatus("");
                b = testCase.one(st, tag);
                b.ValueChangedFcn(b, struct("Value", b.Value));
                testCase.verifySubstring(st.Status, gone, tag);
            end
        end

        function aModelFileOpensAfterTheModelWasDeleted(testCase)
            file = testCase.folder() + "/decay.ode";
            writelines(testCase.Decay + "done", file);
            for way = ["file" "button"]
                m = phasecont.Model.fromSource("par b=1" + newline + "u'=-b*u" ...
                    + newline + "done" + newline);
                st = phasecont.app.Studio(Visible = "off", Model = m);
                testCase.addTeardown(@() delete(st));
                delete(m);
                if way == "file"
                    st.Editor.openFile(file);
                else
                    b = findobj(st.Figure, "Type", "uibutton", "Text", "Open in plane");
                    b.ButtonPushedFcn(b, struct());
                end
                testCase.assertNotEmpty(st.Plane, way);
                testCase.assertTrue(isvalid(st.Plane.Model), way + ": " + st.Status);
                testCase.verifyNotEmpty(st.Plane.clickAt(0.5, 0), way);
            end
        end

        % ---- the help of the equilibrium search ----

        function theHelpSaysWhatHoldsForRootsFarBelowOne(testCase)
            m = testCase.model("x'=(x-1e-9)*(x-3e-9)");
            X0 = linspace(0, 4e-9, 9);
            pts = phasecont.equilibria(m, X0, MergeTol = 1e-12);
            testCase.assertNumElements(pts, 2);
            testCase.verifyEqual(sort([pts.U]), [1e-9 3e-9], RelTol = 1e-6);
            testCase.verifyNumElements(phasecont.equilibria(m, X0), 1);
            pt = phasecont.equilibrium(m, 5e-9);
            testCase.verifyEqual(pt.U, 3e-9, RelTol = 1e-6);
            text = regexprep(string(help("phasecont.equilibria")), "[%\s]+", " ");
            testCase.verifySubstring(text, "Roots whose states are all far below 1 keep their digits");
            testCase.verifySubstring(text, "MergeTol = 1e-12 for states near 1e-9");
            testCase.verifyFalse(contains(text, "smaller Tol"), text);
            text = regexprep(string(help("phasecont.equilibrium")), "[%\s]+", " ");
            testCase.verifyFalse(contains(text, "smaller Tol"), text);
            testCase.verifySubstring(text, "keeps its digits");
        end

        % ---- a model that was deleted ----

        function aDeletedModelDoesNotBreakTheWindow(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=y" + newline ...
                + "y'=-x+a" + newline + "done" + newline);
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            testCase.resize(st, 1400, 850);
            lastwarn("");
            delete(m);
            testCase.resize(st, 1100, 700);
            testCase.verifyEqual(st.LayoutMode, "narrow");
            testCase.resize(st, 1600, 850);
            st.setTheme("dark");
            drawnow;
            st.setTheme("light");
            for name = ["Ensemble" "Fit" "Diagram" "Run" "LaTeX" "Points" "Plane" "Model"]
                st.show(name);
                drawnow;
            end
            testCase.resize(st, 900, 600);
            [~, id] = lastwarn();
            testCase.verifyFalse(contains(string(id), "Callback"), string(id));
        end

        % ---- the limit boxes of a slider ----

        function theLimitOfASliderIsWrittenWholeOrInTheTip(testCase)
            st = testCase.open("x'=sin(x)" + newline + "init x=0.7853981633974483");
            lo = 0.7853981633974483 - 1;
            for wide = [1400 1100]
                testCase.resize(st, wide, 700 + 150 * (wide > 1200));
                box = testCase.one(st, "pc-slider-from-1");
                testCase.verifyEqual(box.Value, lo, AbsTol = 1e-12);
                q = getpixelposition(box);
                shown = sprintf(box.ValueDisplayFormat, box.Value);
                % About 7 pixels a character, and 8 for the sides of the box.
                testCase.verifyGreaterThanOrEqual(q(3), 7 * strlength(strtrim(shown)) + 4, shown);
                testCase.verifySubstring(string(box.Tooltip), "-0.214601836602552");
            end
        end

        % ---- a type label at the right or upper edge of the plane ----

        function theTypeLabelAtAnEdgeStaysInsideThePlane(testCase)
            st = testCase.open("x'=1-x" + newline + "y'=1-y" + newline + "init x=0,y=0" ...
                + newline + "@ xlo=-1, xhi=1.02, ylo=-1, yhi=1.02");
            for wide = [1400 1100]
                testCase.resize(st, wide, 700 + 150 * (wide > 1200));
                ax = st.Plane.Axes;
                t = findobj(ax, "Tag", "pc-auto-label");
                testCase.assertNumElements(t, 1);
                drawnow;
                box = getpixelposition(ax);
                inner = ax.InnerPosition;
                t.Units = "pixels";
                e = t.Extent;
                t.Units = "data";
                testCase.verifyLessThanOrEqual(e(1) + e(3), inner(3) + 3, "right edge at " + wide);
                testCase.verifyLessThanOrEqual(e(2) + e(4), inner(4) + 3, "upper edge at " + wide);
                testCase.verifyGreaterThan(box(3), 0);
            end
        end

    end

    methods
        function said = problems(testCase, st)
            % The list of problems of the model editor and its hint.
            hint = testCase.one(st, "pc-editor-hint");
            list = findobj(hint.Parent, "Type", "uilistbox");
            testCase.assertNumElements(list, 1);
            said = strjoin([string(list.Items(:)); string(hint.Text)], " | ");
        end

        function verifyClearLabels(testCase, ax, tag)
            % No two labels of TAG that are shown cover each other.
            % Reading an Extent lays out the figure: a hidden window may
            % place its labels only then.
            first = findobj(ax, "Type", "text");
            if ~isempty(first)
                [~] = first(1).Extent;
                drawnow;
                pause(0.5);
                drawnow;
            end
            t = gobjects(0, 1);
            for name = tag
                t = [t; findobj(ax, "Tag", name, "Visible", "on")]; %#ok<AGROW>
            end
            boxes = zeros(numel(t), 4);
            for k = 1:numel(t)
                units = t(k).Units;
                t(k).Units = "pixels";
                boxes(k, :) = t(k).Extent;
                t(k).Units = units;
            end
            over = 0;
            for k = 1:size(boxes, 1)
                a = boxes(k, :);
                b = boxes(k+1:end, :);
                w = min(a(1) + a(3), b(:, 1) + b(:, 3)) - max(a(1), b(:, 1));
                h = min(a(2) + a(4), b(:, 2) + b(:, 4)) - max(a(2), b(:, 2));
                over = over + nnz(w > 6 & h > 6);
            end
            testCase.verifyEqual(over, 0, strjoin(tag, " and ") + ": pairs of labels on each other");
            testCase.verifyNotEmpty(t);
        end

        function verifyRefused(testCase, h, name)
            try
                phasecont.Model.fromFunction(h, Init = 1);
                testCase.verifyFail("a model was built with the function " + name);
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:import:unsupported", err.message);
                testCase.verifySubstring(err.message, name);
                testCase.verifySubstring(err.message, "Rename");
            end
        end

        function c = runColors(~, p)
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            c = unique(vertcat(h.Color), "rows");
        end

        function zoomLine(~, p)
            % A zoom of the phase line, as the wheel makes it; the window
            % follows when the wheel rests.
            w = p.Window(1:2);
            p.zoomAt(-1, [mean(w) 0]);
            t0 = tic;
            while isequal(p.Window(1:2), w) && toc(t0) < 10
                pause(0.05);
                drawnow;
            end
        end
    end
end
