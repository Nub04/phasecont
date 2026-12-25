classdef LastRunTest < matlab.unittest.TestCase
    % What the Run tab, the model editor and the Fit and Ensemble tabs keep,
    % say and compute after a click, an edit, a session or a large model.
    % The windows are hidden unless a test needs the question of a shown one.

    properties (Constant)
        % A transcritical point at m = 0.
        Cross = "par m=-0.5, k=1" + newline + "x'=m*x-x^2" + newline ...
            + "y'=-k*y" + newline + "done" + newline
        % A logistic map with a 2-cycle.
        Logistic = "x(t+1)=r*x*(1-x)" + newline + "par r=3.2" + newline ...
            + "init x=0.5" + newline + "done" + newline
        % Two folds and two parameters.
        Fold = "par a=0, b=1" + newline + "x'=a+b*x-x^3" + newline ...
            + "init x=-1" + newline + "done" + newline
        Sir = "par beta=0.2, gam=0.1, mu=0.02, P=1e7" + newline ...
            + "S'=mu*P-beta*S*I/P-mu*S" + newline ...
            + "I'=beta*S*I/P-(gam+mu)*I" + newline ...
            + "init S=6e6, I=666666" + newline + "done" + newline
        Decay = "par a=1, c=1" + newline + "x'=-a*x" + newline + "y'=-c*y" ...
            + newline + "init x=1,y=1" + newline ...
            + "@ xlo=-0.5, xhi=1.5, ylo=-0.5, yhi=1.5" + newline + "done" + newline
        Line = "par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline ...
            + "init x=1,y=0" + newline + "done" + newline
        Four = "par a=1" + newline + "x1'=a-x1" + newline + "x2'=-x2" + newline ...
            + "x3'=-x3" + newline + "x4'=-x4" + newline + "done" + newline
        Delayed = "par a=0.6" + newline + "x'=-a*delay(x,10)" + newline ...
            + "init x=0" + newline + "done" + newline
        TimedMap = "x(t+1)=-x+t" + newline + "init x=1" + newline + "done" + newline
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
            st = phasecont.app.Studio(Visible = "off", Model = testCase.model(text));
            testCase.addTeardown(@() delete(st));
        end

        function st = window(testCase, varargin)
            st = phasecont.app.Studio(varargin{:}, Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Figure.Position(3:4) = [1100 700];
            st.applyLayout();
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function press(testCase, st, text)
            b = findobj(st.Figure, "Type", "uibutton", "Text", text);
            testCase.assertNotEmpty(b, text);
            b(1).ButtonPushedFcn(b(1), []);
        end

        function runIt(testCase, st)
            st.Runner.start();
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function k = special(testCase, st, branch, label)
            k = find(string({st.Runner.Branches{branch}.Specials.Label}) == label, 1);
            testCase.assertNotEmpty(k, "no " + label + " point");
        end

        function st = crossing(testCase)
            st = testCase.open(testCase.Cross);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("m");
            r.setBounds([-1 1]);
            testCase.runIt(st);
            testCase.assertNumElements(r.Branches, 1);
        end

        function [file, m] = tempSession(testCase, m, items)
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = string(fullfile(folder.Folder, "s.pcsession.json"));
            save(phasecont.Session(m, items), file);
        end

        function tf = answer(~, asked, value)
            asked('n') = asked('n') + 1;
            tf = value;
        end

        function says(testCase, fcn, id, part)
            % FCN raises ID and the message holds PART.
            try
                fcn();
                testCase.verifyFail("no error " + id);
            catch err
                testCase.verifyEqual(string(err.identifier), string(id), err.message);
                testCase.verifySubstring(err.message, part);
            end
        end

        function relabel(testCase, who)
            % Ensembles run on the CPU and report WHO(JOB), [backend device],
            % as the device that ran. Two fake cards of CUDA are listed.
            devices = table(["cuda"; "cuda"; "cpu"], [0; 1; 0], ...
                ["fake cuda 0"; "fake cuda 1"; "fake cpu"], true(3, 1), true(3, 1), ...
                VariableNames = ["Backend" "Index" "Name" "Fp32" "Fp64"]);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(fileparts(mfilename("fullpath")), "hook-fixtures")));
            phasecont.internal.ensembleHook(struct("Devices", devices, ...
                "Order", ["cuda" "cpu"], "Start", @(m, job, x0, p) ...
                fixtures.RelabelEns(phasecont.internal.Ens(m, string(regexprep(job, ...
                '"backend":"\w+","device":\d+', '"backend":"cpu","device":0')), x0, p), ...
                who(job))));
            testCase.addTeardown(@() phasecont.internal.ensembleHook([]));
        end
    end

    methods (Test)
        % ---- the Open in plane button ----

        function openInPlaneOfTheSameModelKeepsTheBranches(testCase)
            st = testCase.window();
            ed = st.Editor;
            ed.setParameters("r = 1");
            ed.setInitial("x = 0");
            ed.setEquations("x' = r*x - x^3");
            testCase.assertTrue(ed.check(), ed.Status);
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st);
            plane = st.Plane;
            n = numel(st.Runner.Branches);
            testCase.assertGreaterThan(n, 0);
            asked = containers.Map({'n'}, {0});
            st.Confirm = @(~, ~) testCase.answer(asked, false);
            st.Figure.Visible = "on";
            testCase.press(st, "Open in plane");
            testCase.verifyNumElements(st.Runner.Branches, n);
            testCase.verifySameHandle(st.Plane, plane);
            testCase.verifyEqual(asked('n'), 0);
        end

        function openInPlaneOfAnotherModelAsksFirst(testCase)
            st = testCase.window(Live = "Model");
            ed = st.Editor;
            ed.setParameters("r = 1");
            ed.setInitial("x = 0");
            ed.setEquations("x' = r*x - x^3");
            testCase.assertTrue(ed.check(), ed.Status);
            testCase.press(st, "Open in plane");
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st);
            n = numel(st.Runner.Branches);
            testCase.assertGreaterThan(n, 0);
            ed.setEquations("x' = r*x - x^5");
            testCase.assertTrue(ed.check(), ed.Status);
            asked = containers.Map({'n'}, {0});
            st.Confirm = @(~, ~) testCase.answer(asked, false);
            st.Figure.Visible = "on";
            testCase.press(st, "Open in plane");
            testCase.verifyEqual(asked('n'), 1);
            testCase.verifyNotEmpty(st.Runner);
            testCase.verifyNumElements(st.Runner.Branches, n);
        end

        % ---- the Switch box ----

        function clearAndATypedStateDropTheSwitchOfAClick(testCase)
            st = testCase.crossing();
            r = st.Runner;
            box = testCase.one(st, "pc-run-switch");
            r.pickSpecial(1, testCase.special(st, 1, "BP"));
            testCase.assertEqual(string(box.Value), "BP1");
            r.setState([0 0]);
            testCase.verifyEqual(string(box.Value), "", "a typed State");
            r.pickSpecial(1, testCase.special(st, 1, "BP"));
            r.loadBranches(r.Branches);
            testCase.verifyEqual(string(box.Value), "", "loaded branches");
            st.Plane.setParameter("m", -0.5);
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.runIt(st);
            r.pickSpecial(numel(r.Branches), testCase.special(st, numel(r.Branches), "BP"));
            testCase.assertEqual(string(box.Value), "BP1");
            r.clearDiagram();
            testCase.verifyEqual(string(box.Value), "", "Clear");
            st.Plane.setParameter("m", -0.5);
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.runIt(st);
            testCase.verifyFalse(any(cellfun(@(c) isequal(c, "Switch") || isequal(c, 'Switch'), r.LastCall)));
            testCase.verifyNumElements(r.Branches, 1);
            % A Switch that the user typed stays.
            r.setSwitch("BP1");
            r.setState([0 0]);
            testCase.verifyEqual(string(box.Value), "BP1");
        end

        % ---- a switch run follows its boxes ----

        function anEmptiedMoreBoxLeavesTheSwitchRun(testCase)
            st = testCase.open(testCase.Cross);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("m");
            r.setBounds([-1 1]);
            r.setMore("Hmax = 0.02");
            testCase.runIt(st);
            r.pickSpecial(1, testCase.special(st, 1, "BP"));
            more = testCase.one(st, "pc-run-more");
            testCase.assertEqual(string(more.Value), "Hmax = 0.02");
            r.setMore("");
            testCase.runIt(st);
            names = strings(1, 0);
            for k = 3:2:numel(r.LastCall)
                names(end+1) = string(r.LastCall{k}); %#ok<AGROW>
            end
            testCase.verifyTrue(any(names == "Switch"), strjoin(names));
            testCase.verifyFalse(any(names == "Hmax"), strjoin(names));
        end

        function otherOptionsInMoreLeaveTheSwitchRunItsOwn(testCase)
            st = testCase.open(testCase.Cross);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("m");
            r.setBounds([-1 1]);
            r.setMore("Hmax = 0.02, MaxNewton = 30");
            testCase.runIt(st);
            k = testCase.special(st, 1, "BP");
            % Only another option: it is added to those of the run.
            r.pickSpecial(1, k);
            r.setMore("H0 = 0.01");
            testCase.runIt(st);
            names = string(r.LastCall(3:2:end));
            testCase.verifyTrue(all(ismember(["Hmax" "MaxNewton" "H0"], names)), strjoin(names));
            % One of the two deleted: it does not go into the run.
            r.pickSpecial(1, k);
            r.setMore("MaxNewton = 30");
            testCase.runIt(st);
            names = string(r.LastCall(3:2:end));
            testCase.verifyTrue(any(names == "MaxNewton"), strjoin(names));
            testCase.verifyFalse(any(names == "Hmax"), strjoin(names));
        end

        function aChangedFreeDropsTheSwitchRun(testCase)
            st = testCase.crossing();
            r = st.Runner;
            r.pickSpecial(1, testCase.special(st, 1, "BP"));
            box = testCase.one(st, "pc-run-switch");
            testCase.assertEqual(string(box.Value), "BP1");
            r.setFree("m");
            testCase.verifyEqual(string(box.Value), "BP1", "the same Free");
            free = testCase.one(st, "pc-run-free");
            free.Value = 'k';
            free.ValueChangedFcn(free, struct("Value", 'k'));
            testCase.verifyEqual(string(box.Value), "");
            testCase.verifySubstring(st.Status, "switch at BP1 was dropped");
        end

        % ---- a BP of a loaded branch ----

        function aBranchPointOfALoadedBranchIsNoSeed(testCase)
            st = testCase.crossing();
            file = string(fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "b.pcsession.json"));
            st.saveSession(file);
            st2 = testCase.open(testCase.Cross);
            st2.openSession(file);
            r = st2.Runner;
            r.pickSpecial(1, testCase.special(st2, 1, "BP"));
            testCase.verifyEmpty(r.Seed);
            testCase.verifyFalse(contains(st2.Status, "seed of the next run"), st2.Status);
            testCase.verifySubstring(st2.Status, "from a point before the BP");
            testCase.verifyEmpty(findobj(st2.Figure, "Tag", "pc-diagram-seed"), "no ring");
        end

        function aBranchPointOfALoadedBranchDropsAPendingSwitch(testCase)
            st = testCase.crossing();
            r = st.Runner;
            r.loadBranches(r.Branches);
            r.setState([0 0]);
            r.setBounds([-1 1]);
            testCase.runIt(st);
            r.pickSpecial(2, testCase.special(st, 2, "BP"));
            box = testCase.one(st, "pc-run-switch");
            testCase.assertEqual(string(box.Value), "BP1");
            % The first branch is the loaded one: it has no stored run.
            r.pickSpecial(1, testCase.special(st, 1, "BP"));
            testCase.verifyEqual(string(box.Value), "", st.Status);
            testCase.verifyError(@() r.start(), "phasecont:app:noSeed");
            % Nor does a seed picked before: it would be solved again at the
            % values of the branch point, onto that point.
            r.pickPoint(1, 2);
            testCase.assertNotEmpty(r.Seed);
            r.pickSpecial(1, testCase.special(st, 1, "BP"));
            testCase.verifyEmpty(r.Seed, st.Status);
        end

        % ---- the y axis box ----

        function theYAxisBoxFollowsTheView(testCase)
            st = testCase.open(testCase.Fold);
            r = st.Runner;
            r.setState(-1.3247);
            r.setFree("a");
            r.setBounds([-2 2]);
            testCase.runIt(st);
            r.pickSpecial(1, testCase.special(st, 1, "LP"));
            r.setType("LP");
            r.setFree2("b");
            r.setBounds([0 2]);
            testCase.runIt(st);
            box = testCase.one(st, "pc-diagram-var");
            testCase.assertEqual(string(box.Enable), "off");
            r.setView("branches");
            testCase.verifyEqual(string(box.Enable), "on");
        end

        % ---- Copy as script ----

        function theScriptOfAPeriodPointKeepsIterate(testCase)
            m = testCase.model(testCase.Logistic);
            pt = phasecont.equilibrium(m, 0.5, Iterate = 2);
            file = testCase.tempSession(m, {pt});
            st = testCase.open(testCase.Logistic);
            st.openSession(file);
            txt = st.scriptText();
            line = regexp(txt, "equilibria\{1\} = [^\n]*", "match", "once");
            testCase.verifySubstring(line, "Iterate = 2");
        end

        % ---- the hints of the editor ----

        function aProductOfTwoStatesAndAFunctionWithoutBracketsAreSaid(testCase)
            app = phasecont.app.ModelEditor(Visible = "off");
            testCase.addTeardown(@() delete(app));
            app.setEquations(["x' = xy - x"; "y' = -y"]);
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "To multiply write x*y.");
            app.setEquations("x' = -sinx");
            testCase.verifyFalse(app.check());
            testCase.verifySubstring(app.Diagnostics(1).Message, "write sin(x).");
        end

        % ---- text that never built ----

        function textThatNeverBuiltStaysWhenAnotherModelComes(testCase)
            st = testCase.window();
            ed = st.Editor;
            ed.setEquations("x' = -k*x");
            testCase.assertFalse(ed.check());
            st.openModel(testCase.model(testCase.Decay));
            eq = testCase.one(st, "pc-editor-eq");
            testCase.verifyEqual(string(eq.Value{1}), "x' = -k*x");
            testCase.verifySubstring(ed.Status, "not the open model");
        end

        function tableRowsThatNeverBuiltStayWhenAnotherModelComes(testCase)
            st = testCase.window();
            ed = st.Editor;
            ed.setTable(States = table("z", "-z", 1, VariableNames = ["Name" "Rhs" "Init"]));
            st.openModel(testCase.model(testCase.Decay));
            states = testCase.one(st, "pc-editor-states");
            testCase.verifyEqual(height(states.Data), 1);
            testCase.verifySubstring(ed.Status, "not the open model");
        end

        % ---- a file that does not build ----

        function aBrokenFileKeepsTheRunsOfTheModel(testCase)
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            bad = string(fullfile(folder.Folder, "bad.ode"));
            writelines(["x' = y +"; "done"], bad);
            st = testCase.window();
            ed = st.Editor;
            ed.setEquations(["x' = y"; "y' = -x"]);
            testCase.assertTrue(ed.check(), ed.Status);
            st.Plane.addTrajectory(0.5, 0);
            n = st.Plane.userRunCount();
            testCase.assertEqual(n, 1);
            ed.openFile(bad);
            ed.openPhasePlane(Visible = "off");
            testCase.verifyEqual(st.Plane.userRunCount(), n, "Open in plane");
            ed.openFile(bad);
            ed.selectTab("Equations");
            ed.setEquations(["x' = 2*y"; "y' = -x"]);
            testCase.assertTrue(ed.check(), ed.Status);
            testCase.verifyEqual(st.Plane.userRunCount(), n, "an edit");
            % A file that builds is another model.
            good = string(fullfile(folder.Folder, "good.ode"));
            writelines(["x'=y"; "y'=-3*x"; "done"], good);
            ed.openFile(good);
            testCase.verifyEqual(st.Plane.userRunCount(), 0, ed.Status);
        end

        % ---- the boxes of the Ensemble and Fit tabs ----

        function anEditOfTheModelKeepsTheEnsembleAndFitBoxes(testCase)
            st = testCase.window();
            ed = st.Editor;
            ed.setEquations(["x' = -x"; "y' = -y"]);
            testCase.assertTrue(ed.check(), ed.Status);
            st.Ensembler.setGrid(5);
            st.Ensembler.setT(7);
            st.Ensembler.setRtol(1e-4);
            st.Fitter.setData("mydata");
            st.Fitter.setFit("x");
            st.Fitter.setX0([3 4]);
            st.Fitter.setOptions("T0 = 0, Dt = 0.5");
            tags = ["pc-fit-data-field" "pc-fit-names" "pc-fit-x0" "pc-fit-options"];
            was = arrayfun(@(t) string(testCase.one(st, t).Value), tags);
            old = st.Ensembler;
            boxes = ensembleTexts(st);
            ed.setEquations(["x' = -2*x"; "y' = -y"]);
            testCase.assertTrue(ed.check(), ed.Status);
            testCase.assertNotSameHandle(st.Ensembler, old);
            testCase.verifyEqual(arrayfun(@(t) string(testCase.one(st, t).Value), tags), was);
            testCase.verifyEqual(ensembleTexts(st), boxes);
        end

        % ---- a fit that lies outside the window ----

        function aFitOutsideTheWindowSaysSo(testCase)
            st = testCase.open(testCase.Decay);
            t = (0.5:0.5:3).';
            assignin("base", "pcLastFit", [t 100 * exp(-0.5 * t) exp(-2 * t)]);
            testCase.addTeardown(@() evalin("base", "clear pcLastFit"));
            f = st.Fitter;
            f.setData("pcLastFit");
            f.setFit(["a" "c"]);
            f.setObserve(["x" "y"]);
            f.setX0([100 1]);
            f.run();
            testCase.verifySubstring(st.Status, "outside the window: press Fit");
            assignin("base", "pcLastFit", [t exp(-0.5 * t) exp(-2 * t)]);
            f.setX0([1 1]);
            f.run();
            testCase.verifyFalse(contains(st.Status, "outside the window"), st.Status);
        end

        % ---- a fit that stopped short ----

        function aFitThatLeftAParameterUnmovedWarns(testCase)
            m = testCase.model(testCase.Decay);
            t = (0.5:0.5:3).';
            x0 = [1e5; 1e-2];
            Y = x0.' .* exp(-t * [0.5 2]);
            r = testCase.verifyWarning(@() decayFit(m, x0, t, Y), "phasecont:fit:stoppedShort");
            testCase.verifyNotEmpty(r.Warnings);
            testCase.verifySubstring(strjoin(r.Warnings), "c");
            x0 = [1e6; 1];
            Y = x0.' .* exp(-t * [0.5 2]);
            r = testCase.verifyWarningFree(@() decayFit(m, x0, t, Y));
            testCase.verifyEmpty(r.Warnings);
        end

        function aFitOfAParameterThatIsZeroGivesNoWarning(testCase)
            % The estimate of c is right to rounding, so it is no size to
            % compare the rest of its move with.
            m = testCase.model("par k=1, c=0" + newline + "x'=-k*x+c" + newline ...
                + "init x=1" + newline + "done" + newline);
            t = (0.25:0.25:4).';
            for run = [1e-8 1e-12 1e-12; 0.5 2 0.5]
                r = testCase.verifyWarningFree(@() phasecont.fit(m, 1, [run(2); 0.3], ...
                    t, exp(-t), Fit = ["k" "c"], Observe = "x", T0 = 0, Dt = 0.01, ...
                    FdStep = 1e-7, FdScale = 1, Tau = 1e-3, GradTol = 1e-14, ...
                    StepTol = run(1), MaxIter = 200));
                testCase.verifyEqual(r.Stop, "step");
                testCase.verifyEqual(r.Estimate, [1; 0], AbsTol = 1e-8);
            end
        end

        % ---- the words of the window ----

        function theNoteOnLyapunovNamesTheBox(testCase)
            said = "Lyapunov is not set, so this Hopf curve has no GH points and the l1 " ...
                + "column of Codim2 is NaN. Pass Lyapunov=true to compute them.";
            out = phasecont.app.RunPanel.groupWarnings(said);
            testCase.verifyFalse(contains(out, "Pass "), out);
            testCase.verifySubstring(out, "Lyapunov = true under More");
        end

        % ---- states of large size ----

        function theDiagramButtonCrossesTheRangeOfALargeModel(testCase)
            st = testCase.open(testCase.Sir);
            r = st.Runner;
            pt = phasecont.equilibrium(st.Model, [6e6; 666666]);
            r.follow(pt, "beta", [0.15 0.5]);
            testCase.assertTrue(r.waitRun(120));
            alpha = cellfun(@(b) [min(b.Alpha) max(b.Alpha)], r.Branches(:), UniformOutput = false);
            alpha = cell2mat(alpha);
            testCase.verifyNumElements(r.Branches, 2, st.Status);
            testCase.verifyEqual(min(alpha(:, 1)), 0.15, st.Status, AbsTol = 1e-6);
            testCase.verifyEqual(max(alpha(:, 2)), 0.5, st.Status, AbsTol = 1e-6);
            testCase.verifySubstring(st.Status, "Hmax = ");
            testCase.verifySubstring(st.scriptText(), "Hmax = ");
        end

        function aRunOfALargeModelNamesTheHmaxToType(testCase)
            st = testCase.open(testCase.Sir);
            r = st.Runner;
            pt = phasecont.equilibrium(st.Model, [6e6; 666666]);
            r.setSeed(pt);
            r.setFree("beta");
            r.setBounds([0.15 0.5]);
            testCase.runIt(st);
            said = regexp(st.Status, "Hmax = [0-9.e+]+", "match", "once");
            testCase.assertNotEqual(string(said), "", st.Status);
            testCase.verifyEqual(r.Branches{1}.Stop, "MaxSteps");
            r.setMore(said);
            testCase.runIt(st);
            testCase.verifyEqual(r.Branches{2}.Stop, "Bounds", st.Status);
            % An Hmax that the user gave is not replaced and not advised.
            r.setMore("Hmax = 0.1");
            testCase.runIt(st);
            testCase.verifyFalse(contains(st.Status, "type Hmax"), st.Status);
        end

        function aCycleRunThatUsesItsStepsGetsNoAdviceOnHmax(testCase)
            % The cycles run into a homoclinic orbit near mu = -0.86: a
            % larger step is no help there.
            st = testCase.open("par mu=-1.2" + newline + "x'=y" + newline ...
                + "y'=mu*y+x-x*x+x*y" + newline + "init x=1,y=0" + newline + "done" + newline);
            r = st.Runner;
            r.setSeed(phasecont.equilibrium(st.Model, [1; 0]));
            r.setFree("mu");
            r.setBounds([-2 2]);
            testCase.runIt(st);
            r.pickSpecial(1, testCase.special(st, 1, "H"));
            r.setType("LC");
            r.setBounds([-2 2]);
            testCase.runIt(st);
            testCase.assertEqual(r.Branches{2}.Stop, "MaxSteps");
            testCase.verifyFalse(contains(st.Status, "Hmax"), st.Status);
        end

        function aModelOfSizeOneKeepsItsRun(testCase)
            st = testCase.open(testCase.Cross);
            r = st.Runner;
            pt = phasecont.equilibrium(st.Model, [0; 0]);
            r.follow(pt, "m", [-1 1]);
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyFalse(any(cellfun(@(c) ischar(c) && strcmpi(c, "Hmax"), r.LastCall)));
            testCase.verifyFalse(contains(st.Status, "Hmax"), st.Status);
            % A run that a small Steps cut short gets no advice on Hmax when
            % Hmax would not be larger than the steps it took.
            r.setState([0 0]);
            r.setBounds([-1 1]);
            r.setSteps(3);
            testCase.runIt(st);
            testCase.verifyFalse(contains(st.Status, "Hmax"), st.Status);
        end

        % ---- the Diagram button and the box More ----

        function theDiagramButtonTakesTheOptionsOfMore(testCase)
            st = testCase.open(testCase.Line);
            r = st.Runner;
            typed = "Hmax = 0.5, h0 = 0.05, NTST = 30, Direction = -1";
            r.setMore(typed);
            st.Plane.diagramFrom("a", [0 3]);
            testCase.assertTrue(r.waitRun(90));
            testCase.assertNumElements(r.Branches, 2, st.Status);
            for k = 1:2
                testCase.verifyEqual(optionOf(r.BranchCalls{k}, "Hmax"), {0.5});
                testCase.verifyEqual(optionOf(r.BranchCalls{k}, "H0"), {0.05});
                testCase.verifyEmpty(optionOf(r.BranchCalls{k}, "NTST"));
                testCase.verifyEqual(optionOf(r.BranchCalls{k}, "Direction"), {3 - 2 * k});
            end
            testCase.verifySubstring(st.Status, "From More, Diagram used Hmax = 0.5, H0 = 0.05.");
            testCase.verifySubstring(st.Status, "It left out NTST, Direction.");
            testCase.verifySubstring(st.scriptText(), "Hmax = 0.5");
            testCase.verifyEqual(string(testCase.one(st, "pc-run-more").Value), typed);
            % Start reads the box as before; an empty box adds nothing.
            r.setMore("");
            st.Plane.diagramFrom("a", [0 3]);
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyEmpty(optionOf(r.LastCall, "Hmax"));
            testCase.verifyFalse(contains(st.Status, "More"), st.Status);
        end

        function stepsOfTheBoxWinOverMaxStepsOfMore(testCase)
            st = testCase.open(testCase.Line);
            r = st.Runner;
            r.setMore("MaxSteps = 7");
            st.Plane.diagramFrom("a", [0 30]);
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyEqual(optionOf(r.LastCall, "MaxSteps"), {7}, st.Status);
            r.setSteps(9);
            st.Plane.diagramFrom("a", [0 30]);
            testCase.assertTrue(r.waitRun(90));
            testCase.verifyEqual(optionOf(r.LastCall, "MaxSteps"), {9}, st.Status);
        end

        function theSecondTryOfALargeModelKeepsMore(testCase)
            st = testCase.open(testCase.Sir);
            r = st.Runner;
            pt = phasecont.equilibrium(st.Model, [6e6; 666666]);
            r.setMore("MaxNewton = 8");
            r.follow(pt, "beta", [0.15 0.5]);
            testCase.assertTrue(r.waitRun(120));
            testCase.assertNumElements(r.Branches, 2, st.Status);
            for k = 1:2
                testCase.verifyEqual(optionOf(r.BranchCalls{k}, "MaxNewton"), {8});
                testCase.verifyNumElements(optionOf(r.BranchCalls{k}, "Hmax"), 1, st.Status);
            end
            % A typed Hmax is not replaced.
            r.setMore("Hmax = 0.1");
            r.follow(pt, "beta", [0.15 0.5]);
            testCase.assertTrue(r.waitRun(120));
            testCase.verifyEqual(optionOf(r.LastCall, "Hmax"), {0.1});
            testCase.verifyFalse(contains(st.Status, "Ran again"), st.Status);
        end

        % ---- a block of numbers as initial values ----

        function aBlockOfInitialValuesIsRefused(testCase)
            testCase.says(@() phasecont.Model.fromFunction( ...
                @(t, x, p) [x(2); -x(1); x(4); -x(3)], Init = [1 2; 3 4]), ...
                "phasecont:model:badValue", "one row or one column");
            m = testCase.model(testCase.Four);
            x0 = [1 2; 3 4];
            testCase.verifyError(@() phasecont.simulate(m, x0, [0 1]), ...
                "phasecont:model:badStart");
            testCase.says(@() phasecont.continuation(m, x0, Free = "a"), ...
                "phasecont:model:badStart", "one row or one column");
            testCase.says(@() phasecont.fit(m, x0, 1, [1; 2], [1; 2], Fit = "a", ...
                Observe = "x1", T0 = 0, Dt = 0.1, FdStep = 1e-7, FdScale = 1, ...
                Tau = 1e-3, GradTol = 1e-8, StepTol = 1e-8, MaxIter = 5), ...
                "phasecont:model:badStart", "one row or one column");
            testCase.verifyError(@() phasecont.ensemble(m, x0, [], [0 1], ...
                Precision = "double", Dt = 0.1, Backend = "cpu"), ...
                "phasecont:model:badStart");
            % A matrix of two starts of a model with two states stays.
            two = testCase.model(testCase.Line);
            e = phasecont.ensemble(two, x0, [], [0 1], Precision = "double", ...
                Dt = 0.1, Backend = "cpu");
            testCase.verifyEqual(size(e.X0), [2 2]);
        end

        % ---- memory that runs out while the rows are copied ----

        function memoryThatRunsOutInAPullNamesTheSettings(testCase)
            lost = {MException("MATLAB:nomem", "Out of memory."), ...
                MException("MATLAB:array:SizeLimitExceeded", "Too large."), ...
                MException("MATLAB:unexpectedCPPexception", "%s", ...
                "Unexpected Standard exception from MEX file." + newline ...
                + "What() is: bad allocation")};
            st = struct("stride", 3, "branches", struct("points", 5, "specials", []));
            for k = 1:numel(lost)
                run = struct("copy", @(varargin) raise(lost{k}, varargin{:}));
                rows = phasecont.internal.RunRows(false);
                testCase.says(@() rows.pull(run, st), "phasecont:run:memory", "Lower MaxSteps");
                testCase.says(@() phasecont.internal.RunRows(false).collect(run, st), ...
                    "phasecont:run:memory", "use Thin");
            end
            other = {MException("phasecont:engine:badHandle", "gone"), ...
                MException("MATLAB:unexpectedCPPexception", "%s", "What() is: vector too long")};
            for k = 1:numel(other)
                run = struct("copy", @(varargin) raise(other{k}, varargin{:}));
                rows = phasecont.internal.RunRows(false);
                testCase.verifyError(@() rows.pull(run, st), other{k}.identifier);
            end
        end

        % ---- the self-test names the device that ran ----

        function theSelfTestFailsWhenAnotherDeviceRan(testCase)
            testCase.relabel(@(~) ["cpu" "rayon, 4 threads"]);
            [s, msg, id] = quietSelfTest(Backend = "cuda", Precision = "single");
            testCase.verifyFalse(s.Pass);
            testCase.verifyEqual(s.Backend, "cpu");
            testCase.verifyEqual(id, "phasecont:gpuSelfTest:otherDevice", msg);
            testCase.verifySubstring(msg, "rayon, 4 threads");
            testCase.verifySubstring(msg, "cuda");
            % Another card of the same backend.
            testCase.relabel(@(~) ["cuda" "fake cuda 0"]);
            [s, msg] = quietSelfTest(Backend = "cuda", Device = 1, Precision = "single");
            testCase.verifyFalse(s.Pass);
            testCase.verifySubstring(msg, "fake cuda 0");
            testCase.relabel(@(~) ["cuda" "fake cuda 1"]);
            [s, msg] = quietSelfTest(Backend = "cuda", Device = 1, Precision = "single");
            testCase.verifyTrue(s.Pass);
            testCase.verifyEqual(s.Device, "fake cuda 1");
            testCase.verifyEqual(msg, "");
        end

        function theSelfTestWithAutoNamesEveryDeviceThatRan(testCase)
            testCase.relabel(@(job) pick(contains(job, "dp5"), ...
                ["opencl" "fake opencl 0"], ["cuda" "fake cuda 0"]));
            [s, msg] = quietSelfTest(Precision = "single");
            testCase.verifyTrue(s.Pass);
            testCase.verifyEqual(msg, "");
            testCase.verifyEqual(s.Backend, "cuda, opencl");
            testCase.verifyEqual(s.Device, "fake cuda 0, fake opencl 0");
        end

        % ---- a delay model with one state opens without a second window ----

        function aOneStateDelayModelIsNotProbed(testCase)
            st = testCase.open(testCase.Line);
            m = testCase.model(testCase.Delayed);
            profile on
            stop = onCleanup(@() profile("off"));
            st.openModel(m);
            info = profile("info");
            clear stop
            made = endsWith({info.FunctionTable.FunctionName}, 'PhasePlane.PhasePlane');
            testCase.verifyEqual(sum([info.FunctionTable(made).NumCalls]), 1);
            % A map that depends on n is still asked first: the plane stands.
            p = st.Plane;
            testCase.verifyError(@() st.openModel(testCase.model(testCase.TimedMap)), ...
                "phasecont:app:nonAutonomous");
            testCase.verifyTrue(isvalid(p));
            testCase.verifySameHandle(st.Plane, p);
        end

        % ---- warnings count points from 1, as the rows do ----

        function theWarningsOfABranchCountPointsFromOne(testCase)
            in = ["could not refine H near point 3"
                "could not locate NS between points 7 and 8"
                "folds of cycles lie between points 1 and 2, between points 6 and 7 and between points 8 and 9"
                "the corrector failed at h = 0.5 inside the step from point 0 to point 1"
                "at 3 of 40 points (first: point 2) an end of the orbit lies far"
                "special point 1 and 2 others at 5 points, alpha = 0.5"];
            out = ["could not refine H near point 4"
                "could not locate NS between points 8 and 9"
                "folds of cycles lie between points 2 and 3, between points 7 and 8 and between points 9 and 10"
                "the corrector failed at h = 0.5 inside the step from point 1 to point 2"
                "at 3 of 40 points (first: point 3) an end of the orbit lies far"
                "special point 1 and 2 others at 5 points, alpha = 0.5"];
            status = struct("stop", "Bounds", "warnings", in, "specials", []);
            br = phasecont.internal.rows2branch(phasecont.Model.empty, "r", 1, 1, zeros(9, 2), zeros(9, 0), status);
            testCase.verifyEqual(br.Warnings, out);
            br = phasecont.internal.rows2branch(phasecont.Model.empty, "r", 1, 1, zeros(3, 2), zeros(3, 0), status, "DDE");
            testCase.verifyEqual(br.Warnings, out);
        end

        function aSessionKeepsTheEnginesCount(testCase)
            m = testCase.model(testCase.Delayed);
            br = phasecont.continuation(m, 0, Free = "a", Bounds = [0.5 4], ...
                Roots = struct(N = 3, ReMin = -1), Params = struct(a = 0.6), Hmax = 0.2);
            said = br.Warnings(contains(br.Warnings, "point "));
            testCase.assertNotEmpty(said, strjoin(br.Warnings, newline));
            file = [tempname '.json'];
            testCase.addTeardown(@() delete(file));
            save(phasecont.Session(m, br), file);
            back = phasecont.Session.load(file);
            testCase.verifyEqual(back.Items{1}.Warnings, br.Warnings);
            % The file holds the text of the engine, one below.
            raw = string(fileread(file));
            testCase.verifyFalse(contains(raw, said(1)), said(1));
        end
    end
end

function r = decayFit(m, x0, t, Y)
r = phasecont.fit(m, x0, [1; 1], t, Y, Fit = ["a" "c"], Observe = ["x" "y"], ...
    T0 = 0, Dt = 0.01, FdStep = 1e-7, FdScale = 1, Tau = 1e-3, GradTol = 1e-8, ...
    StepTol = 1e-8, MaxIter = 200);
end

function t = ensembleTexts(st)
tab = findobj(st.Figure, "Type", "uitab", "Title", "Ensemble");
assert(isscalar(tab));
h = findall(tab);
h = h(arrayfun(@(c) isprop(c, "Value"), h));
t = arrayfun(@(c) string(class(c)) + "=" + strjoin(string(c.Value)), h);
end

function v = optionOf(args, name)
% The values of the option NAME in the arguments of a call.
v = args(1 + find(cellfun(@(c) (ischar(c) || isstring(c)) && isscalar(string(c)) ...
    && strcmpi(c, name), args)));
end

function varargout = raise(err, varargin) %#ok<STOUT>
throw(err);
end

function [s, msg, id] = quietSelfTest(varargin)
% gpuSelfTest and its warning, without printing it.
lastwarn("");
[~, s] = evalc("phasecont.gpuSelfTest(varargin{:})");
[msg, id] = lastwarn;
msg = string(msg);
id = string(id);
end

function v = pick(first, a, b)
if first
    v = a;
else
    v = b;
end
end
