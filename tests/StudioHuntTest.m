classdef StudioHuntTest < matlab.unittest.TestCase
    % Tests of the Run panel, the diagram, the messages and the points of
    % phasecont.app.Studio: the Run seed follows the parameters, a diagram
    % click sets every parameter, Start says why it cannot run, the plane
    % speaks in the status line of the window, and a field that is missing or
    % not finite is named. The windows are hidden.

    properties (Constant)
        Line = ["x' = y"; "y' = a - x - y"; "par a=1"; "init x=1,y=0"];
        Root = ["x' = a - x^2"; "y' = -y"; "par a=1"; "init x=1,y=0"];
        Two = ["x' = a - x"; "y' = c*x - y"; "par a=0.5, c=1"; "init x=0,y=0"];
        VdP = ["x' = y"; "y' = mu*(1-x^2)*y - x"; "par mu=1"; "init x=1,y=0"];
        % FitzHugh-Nagumo: its cycles grow within a very small range of I and
        % need a fine mesh.
        FHN = ["x' = x - x^3/3 - y + I"; "y' = 0.08*(x + 0.7 - 0.8*y)"; ...
            "par I=0"; "init x=-1.2,y=-0.62"];
        % A fold of cycles at mu = -c^2/4 = -1e-6, beside the Hopf point at 0.
        NearFold = ["x' = mu*x - y + c*x*(x^2+y^2) - x*(x^2+y^2)^2"; ...
            "y' = x + mu*y + c*y*(x^2+y^2) - y*(x^2+y^2)^2"; ...
            "par mu=-1, c=0.002"; "init x=0,y=0"];
        Forced = ["x' = y"; "y' = -x - a*y + sin(t)"; "par a=0.5"; "init x=1,y=0"];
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
        function [st, p] = open(testCase, lines)
            m = phasecont.Model.fromSource(strjoin([string(lines(:)); "done"], newline));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function press(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, []);
        end

        function type(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            if ~isempty(f.ValueChangedFcn)
                f.ValueChangedFcn(f, struct());
            end
        end

        function openMore(testCase, st)
            b = testCase.one(st, "pc-more");
            b.Value = true;
            b.ValueChangedFcn(b, []);
        end

        function d = folder(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            d = string(t.Folder);
        end

        function st = typed(testCase, equations, parameters, initial)
            % A model that the user types and checks: the opening picture.
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(equations);
            st.Editor.setParameters(parameters);
            st.Editor.setInitial(initial);
            testCase.assertTrue(st.Editor.check(), st.Status);
        end

        function verifySameView(testCase, a, b)
            for name = ["T" "Direction" "Window" "XIndex" "YIndex" "Params" "Slice"]
                testCase.verifyEqual(a.(name), b.(name), name);
            end
            testCase.verifyEqual(findobj(a.Figure, "Tag", "pc-btn-arrows").Value, ...
                findobj(b.Figure, "Tag", "pc-btn-arrows").Value, "arrows");
            testCase.verifyEqual(findobj(a.Figure, "Tag", "pc-btn-nullclines").Value, ...
                findobj(b.Figure, "Tag", "pc-btn-nullclines").Value, "nullclines");
        end

        function tf = answer(~, count, tf)
            count('n') = count('n') + 1;
        end

        function runIt(testCase, r)
            r.start();
            testCase.assertTrue(r.waitRun(60));
        end
    end

    methods (Static)
        function out = evalScript(txt) %#ok<INUSD>
            eval(txt);
            out = struct("branches", {branches});
        end
    end

    methods (Test)
        function theRunSeedFollowsTheParameters(testCase)
            [st, p] = testCase.open(testCase.Line);
            r = st.Runner;
            p.selectPoint(1);
            p.setParameter("a", 3);
            testCase.verifyEqual(r.Seed.P, 3);
            testCase.verifyEqual(r.Seed.U, [3; 0], AbsTol = 1e-9);
            testCase.verifySubstring(st.Status, "Run seed");
            p.editParameter("a", -2);
            testCase.verifyEqual(r.Seed.P, -2);
            testCase.verifyEqual(r.Seed.U, [-2; 0], AbsTol = 1e-9);
            % A step of a slider drag solves nothing; letting go does.
            p.dragParameter("a", 4, false);
            testCase.verifyEqual(r.Seed.P, -2);
            p.dragParameter("a", 4, true);
            testCase.verifyEqual(r.Seed.P, 4);
            % A run that starts in the middle of a drag takes the new values.
            p.dragParameter("a", 5, false);
            r.setBounds([0 6]);
            testCase.runIt(r);
            testCase.verifyEqual(r.LastCall{2}.P, 5);
            % Reset is a parameter change too.
            p.resetPlane();
            testCase.verifyEqual(r.Seed.P, 1);
        end

        function aSeedThatNewtonCannotSolveAgainIsCleared(testCase)
            [st, p] = testCase.open(testCase.Root);
            r = st.Runner;
            p.selectPoint(1);
            p.setSlice("y", 0.5);
            testCase.verifyNotEmpty(r.Seed);
            p.setParameter("a", -1);
            testCase.verifyEmpty(r.Seed);
            testCase.verifySubstring(st.Status, "Cleared the Run seed");
            testCase.verifyEqual(string(testCase.one(st, "pc-run-seed").Text), "none");
            % A fold point of the diagram is cleared by a parameter change.
            % A fold starts a curve, which needs a second parameter.
            [st, p] = testCase.open(["x' = a - x^2 + b"; "y' = -y"; "par a=1, b=0"; "init x=1,y=0"]);
            r = st.Runner;
            p.selectPoint(1);
            r.setFree("a");
            r.setBounds([-1 2]);
            r.setDirection(-1);
            testCase.runIt(r);
            k = find(string({r.Branches{1}.Specials.Label}) == "LP", 1);
            testCase.assertNotEmpty(k);
            r.pickSpecial(1, k);
            testCase.verifyEqual(r.Seed.Label, "LP");
            p.setParameter("a", 0.5);
            testCase.verifyEmpty(r.Seed);
        end

        function aDiagramPickSetsEveryParameter(testCase)
            [st, p] = testCase.open(testCase.Two);
            r = st.Runner;
            p.selectPoint(1);
            r.setBounds([0 1]);
            testCase.runIt(r);
            p.setParameter("c", 5);
            r.pickPoint(1, 3);
            a = r.Branches{1}.Alpha(3);
            testCase.verifyEqual(p.Params, [a; 1]);
            testCase.verifyLessThan(max(abs(p.Model.rhs(p.Slice, p.Params))), 1e-8);
            testCase.verifySubstring(st.Status, "c = 1");
            r.pickPoint(1, 2);
            testCase.verifyFalse(contains(st.Status, "c = 1"), st.Status);
        end

        function startSaysWhyThereIsNoSeed(testCase)
            st = testCase.open(["x(t+1) = r*x*(1-x)"; "par r=2.5"; "init x=0.2"]);
            testCase.verifyError(@() st.Runner.start(), "phasecont:app:noSeed");
            testCase.press(st, "pc-run-start");
            testCase.verifySubstring(st.Status, "cobweb");
            testCase.verifySubstring(st.Status, "Equilibrium");
            st = testCase.open(testCase.Forced);
            b = testCase.one(st, "pc-run-start");
            testCase.verifyEqual(string(b.Enable), "off");
            testCase.verifySubstring(string(b.Tooltip), "uses t");
            testCase.verifySubstring(string(testCase.one(st, "pc-run-seed").Text), "uses t");
            testCase.verifySubstring(st.Status, "A bifurcation run needs");
            testCase.verifyError(@() st.Runner.start(), "phasecont:app:noSeed");
            [st, p] = testCase.open(["x' = y"; "y' = -x - y"; "init x=1,y=0"]);
            b = testCase.one(st, "pc-run-start");
            testCase.verifyEqual(string(b.Enable), "off");
            testCase.verifySubstring(string(b.Tooltip), "parameter");
            testCase.verifySubstring(st.Status, "needs a parameter");
            p.selectPoint(1);
            testCase.verifySubstring(st.Status, "needs a parameter");
        end

        function theStartButtonTakesTheOnlyEquilibrium(testCase)
            st = testCase.open(testCase.VdP);
            r = st.Runner;
            testCase.verifyEmpty(r.Seed);
            r.setBounds([0.5 1.5]);
            testCase.press(st, "pc-run-start");
            testCase.assertTrue(r.waitRun(60));
            testCase.verifyNumElements(r.Branches, 1);
            testCase.verifySubstring(st.Status, "the only equilibrium");
            testCase.verifyEqual(r.Seed.Label, "EP");
        end

        function planeMessagesReachTheWindow(testCase)
            [st, p] = testCase.open(testCase.VdP);
            testCase.openMore(st);
            p.clickAt(0.4, 0.5);
            testCase.verifyEqual(st.Status, p.Status);
        end

        function engineFailuresAreSaidPlainly(testCase)
            say = @(id, text) phasecont.app.RunPanel.plainError(MException(id, "%s", text));
            t = say("phasecont:engine:numeric", "singular matrix: it is singular");
            testCase.verifySubstring(t, "equilibrium");
            testCase.verifySubstring(t, "singular matrix");
            testCase.verifySubstring(say("phasecont:engine:numeric", ...
                "Newton failed after 50 iterations, residual 1e0"), "did not converge");
            testCase.verifySubstring(say("phasecont:engine:nonAutonomous", ...
                "the model depends on t"), "uses t");
            testCase.verifyEqual(say("phasecont:app:noSeed", "as it is"), "as it is");
            [st, p] = testCase.open(["x' = y"; "y' = -x + 1/(x-x)"; "init x=1,y=0"]);
            p.clickAt(1, 0);
            testCase.verifySubstring(st.Status, "(Error): the model could not be evaluated");
        end

        function cycleWarningsAreShownAndLabelsStandApart(testCase)
            [st, p] = testCase.open(testCase.VdP);
            p.setParameter("mu", -1);
            p.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1 1]);
            testCase.runIt(r);
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "H", 1));
            % The ring of the seed does not hide the name of its point.
            h = findobj(st.Figure, "Tag", "pc-diagram-label", "String", "H");
            testCase.assertNumElements(h, 1);
            testCase.verifyGreaterThan(h.Position(2) - h.UserData(2), h.UserData(4));
            r.setType("LC");
            r.setBounds([]);
            testCase.runIt(r);
            % A vertical branch: no advice about steps.
            testCase.verifySubstring(st.Status, "mu stayed at 0 along the whole branch");
            testCase.verifySubstring(st.Status, "stopped after 1000 steps.");
            % The cycles of this model have no fold (the engine drops the one
            % that was rounding noise), so H stays the one label.
            labels = findobj(st.Figure, "Tag", "pc-diagram-label");
            testCase.assertNumElements(labels, 1);
            testCase.verifyEqual(string(labels.String), "H");
            % Two points on one place are named in one text.
            [st, p] = testCase.open(testCase.NearFold);
            p.selectPoint(1);
            r = st.Runner;
            r.setFree("mu");
            r.setBounds([-1 1]);
            testCase.runIt(r);
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "H", 1));
            r.setType("LC");
            r.setBounds([-1 1]);
            testCase.runIt(r);
            testCase.assertEqual(string({r.Branches{2}.Specials.Label}), "LPC");
            testCase.verifyEqual(r.Branches{2}.Specials(1).P(1), -1e-6, AbsTol = 1e-10);
            labels = findobj(st.Figure, "Tag", "pc-diagram-label");
            testCase.assertNumElements(labels, 1);
            testCase.verifyEqual(string(labels.String), "H, LPC");
            % A mesh of 10 intervals is too coarse, and the status line says so.
            [st, p] = testCase.open(testCase.FHN);
            p.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 0.7]);
            testCase.runIt(r);
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "H", 1));
            r.setType("LC");
            r.setMesh(10, 4);
            testCase.runIt(r);
            testCase.assertNotEmpty(r.Branches{2}.Warnings);
            testCase.verifySubstring(st.Status, "Warning: ");
            testCase.verifySubstring(st.Status, "NTST");
        end

        function eachParameterHasItsView(testCase)
            [st, p] = testCase.open(["x' = a - x"; "y' = b - y"; "par a=0, b=0"; "init x=0,y=0"]);
            r = st.Runner;
            box = testCase.one(st, "pc-diagram-view");
            p.selectPoint(1);
            r.setBounds([-1 1]);
            testCase.runIt(r);
            testCase.verifyEqual(string(box.Items), "Branches");
            r.setFree("b");
            testCase.runIt(r);
            testCase.verifyEqual(string(box.Items), ["Branches in a" "Branches in b"]);
            testCase.verifyEqual(string(box.Enable), "on");
            testCase.verifyEqual(r.views(), "branches");
            box.Value = box.ItemsData{1};
            box.ValueChangedFcn(box, struct());
            ax = findobj(st.Panels.Diagram, "Type", "axes");
            testCase.verifyEqual(string(ax.XLabel.String), "a");
            testCase.verifyNotEmpty(findobj(ax, "Tag", "pc-diagram-stable"));
            box.Value = box.ItemsData{2};
            box.ValueChangedFcn(box, struct());
            testCase.verifyEqual(string(ax.XLabel.String), "b");
        end

        function maxStepsIsShownAndUsedWhenTyped(testCase)
            [st, p] = testCase.open(["x' = y"; "y' = -10000*x"; "init x=1,y=0"]);
            f = testCase.one(st, "pc-max-steps");
            testCase.verifyEqual(string(f.Value), "100000");
            p.clickAt(1, 0);
            ref = phasecont.simulate(p.Model, [1; 0], [0 20], Hmax = 20 / 500);
            testCase.verifyTrue(isequaln(p.Items{1}.X, ref.X));
            testCase.type(st, "pc-max-steps", '50');
            testCase.verifyEqual(p.Items{1}.Stop, "MaxSteps");
            testCase.verifyEqual(size(p.Items{1}.X, 1), 51);
            testCase.verifySubstring(p.Status, "Max steps = 50");
            p.clickAt(1, 0);
            testCase.verifyEqual(size(p.Items{2}.X, 1), 51);
            testCase.verifySubstring(p.Status, "Max steps = 50");
            testCase.type(st, "pc-max-steps", 'many');
            testCase.verifySubstring(p.Status, "Max steps");
            testCase.verifyEqual(string(f.Value), "50");
            % A number past 2^53 is refused; the runs stay.
            testCase.type(st, "pc-max-steps", '1e20');
            testCase.verifySubstring(p.Status, "Max steps must be a whole number");
            testCase.verifyNumElements(p.Items, 2);
            testCase.verifyEqual(string(f.Value), "50");
            testCase.type(st, "pc-max-steps", '');
            testCase.verifyEqual(string(f.Value), "100000");
            testCase.verifyEqual(p.Items{1}.X, ref.X);
            st = testCase.open(["x(t+1) = r*x*(1-x)"; "par r=2.5"; "init x=0.2"]);
            testCase.verifyEqual(string(testCase.one(st, "pc-max-steps").Enable), "off");
        end

        function aFieldThatIsNotFiniteIsNamed(testCase)
            [st, p] = testCase.open(["x' = y"; "y' = -x - z"; "z' = -z"; "init x=1,y=0,z=0"]);
            testCase.openMore(st);
            w = p.Window;
            f = findobj(st.Figure, "Type", "uinumericeditfield", "-and", ...
                "Value", w(1), "-and", "Tag", "");
            f = f(1);
            f.Value = Inf;
            f.ValueChangedFcn(f, struct());
            testCase.verifySubstring(p.Status, "from must be a finite number");
            testCase.verifyEqual(p.Window, w);
            testCase.verifyTrue(isfinite(f.Value));
            zz = findobj(st.Panels.Slice, "Type", "uitable");
            zz.CellEditCallback(zz, struct("Indices", [1 2], "NewData", Inf));
            testCase.verifySubstring(p.Status, "finite number for z");
            testCase.verifyEqual(p.Slice(3), 0);
            testCase.type(st, "pc-ens-t", '1');
            testCase.type(st, "pc-ens-precision", 'double');
            testCase.type(st, "pc-ens-dt", '0.1');
            testCase.type(st, "pc-ens-grid", 'Inf');
            testCase.press(st, "pc-ens-start");
            testCase.verifySubstring(st.Status, "Grid must be a finite number");
            q = @phasecont.app.FitPanel.parseStarts;
            testCase.verifyError(@() q("1 Inf"), "phasecont:app:badOption");
            testCase.type(st, "pc-slider-value-1", Inf);
            testCase.verifySubstring(p.Status, "slider of x(0)");
        end

        function missingInputsAreListedTogether(testCase)
            st = testCase.open(testCase.Two);
            f = st.Fitter;
            % The panel opens with usual values; empty them first.
            f.setX0([]); f.setOptions("");
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "Data is required");
            testCase.verifySubstring(st.Status, "Also missing: Fit, Observe, X0 (or press Use slice), " ...
                + "T0, FdStep, FdScale, Tau, GradTol, StepTol, MaxIter, Rtol and Atol (or Dt).");
            assignin("base", "pcHuntData", [0 0 0; 1 0.3 0.1]);
            testCase.addTeardown(@() evalin("base", "clear pcHuntData"));
            f.setData("pcHuntData");
            f.setFit("a");
            f.setObserve(["x" "y"]);
            testCase.verifyError(@() f.run(), "phasecont:app:badOption");
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "X0 is empty");
            testCase.verifySubstring(st.Status, "Use slice");
            f.setX0([0 0]);
            f.setOptions("T0 = 0, Dt = 0.01");
            testCase.verifyError(@() f.run(), "phasecont:fit:missingFdStep");
            testCase.press(st, "pc-fit-run");
            testCase.verifySubstring(st.Status, "FdStep is required");
            testCase.verifySubstring(st.Status, "Also missing: FdScale, Tau, GradTol, StepTol, MaxIter.");
            e = st.Ensembler;
            e.setT(""); e.setPrecision(""); e.setRtol(""); e.setAtol("");
            testCase.verifyError(@() e.start(), "phasecont:app:badOption");
            testCase.press(st, "pc-ens-start");
            testCase.verifySubstring(st.Status, "T is required");
            testCase.verifySubstring(st.Status, "Also missing: Precision, Rtol and Atol (or Dt).");
        end

        function aModelFileIsNotASessionAndADelayModelSearchesNothing(testCase)
            d = tempname;
            mkdir(d);
            testCase.addTeardown(@() rmdir(d, "s"));
            file = fullfile(d, "m.ode");
            writelines(["x' = -x"; "init x=1"; "done"], file);
            testCase.verifyError(@() phasecont.app.PhasePlane(file, Visible = "off"), ...
                "phasecont:session:badFile");
            try
                phasecont.app.PhasePlane(file, Visible = "off");
            catch err
                testCase.verifySubstring(err.message, ...
                    "phasecont.app.PhasePlane(phasecont.Model(""" + file + """))");
            end
            st = testCase.open(["x' = -delay(x,1)"; "y' = -y"; "init x=1,y=0"]);
            box = testCase.one(st, "pc-auto-box");
            testCase.verifyEqual(string(box.Enable), "off");
            testCase.verifyFalse(logical(box.Value));
            testCase.verifySubstring(st.Plane.Status, "A delay model");
        end

        % ---- the session ----

        function aSessionKeepsTheViewItWasSavedWith(testCase)
            d = testCase.folder();
            [st, p] = testCase.open(["x' = y"; "y' = -x - a*y"; "z' = -z"; "par a=0.5"; "init x=1,y=0,z=0"]);
            p.setParameter("a", 0.1 + 0.2);
            p.setT(12);
            p.setDirection("Both");
            p.setAxes("y", "x");
            p.setWindow([-6 6 -4 4]);
            p.showField(true);
            p.showNullclines(true);
            p.setSlice("z", 1/3);
            file = fullfile(d, "view.pcsession.json");
            st.saveSession(file);
            back = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(back));
            testCase.verifySameView(back, p);
            testCase.verifyTrue(logical(findobj(back.Figure, "Tag", "pc-btn-arrows").Value));
            % Saved again it is the same file, but for the time it was made.
            again = fullfile(d, "again.pcsession.json");
            back.saveSession(again);
            stamp = @(f) regexprep(fileread(f), '"created": *"[^"]*"', "");
            testCase.verifyEqual(stamp(again), stamp(file));
            % Opening into a plane that is there restores the same.
            [st2, p2] = testCase.open(testCase.VdP);
            st2.openSession(file);
            testCase.verifySameView(p2, p);
            % Reset goes back to the view of the session.
            p2.setWindow([0 1 0 1]);
            p2.resetPlane();
            testCase.verifyEqual(p2.Window, [-6 6 -4 4]);
            % The 3D tab has its own button Pop out; the row shows none.
            tabs = testCase.one(st, "pc-plane-tabs");
            row = testCase.one(st, "pc-pop-out-view");
            testCase.verifyTrue(logical(row.Visible));
            for k = [2 3 2 1]
                tabs.SelectedTab = tabs.Children(k);
                tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(k)));
                testCase.verifyEqual(logical(row.Visible), k ~= 2, "tab " + k);
            end
            p.setZAxis("z");
            testCase.verifyFalse(logical(row.Visible));
            testCase.verifyTrue(logical(testCase.one(st, "pc-pop-out").Enable));
        end

        function aSessionKeepsTheSliceAndAValueThatIsNotGiven(testCase)
            d = testCase.folder();
            m = phasecont.Model.fromEquationsOpen(["x' = -y"; "y' = x"; "z' = -z"; "w' = -w"], ...
                Init = struct(x = 1, y = 0, z = 1));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
            p.setSlice("w", 2);
            file = fullfile(d, "z.pcsession.json");
            st.saveSession(file);
            back = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(back));
            testCase.verifyEqual(back.Slice, [1; 0; 1; 2]);
            % A value that is not given stays not given.
            p.setStart("x", []);
            st.saveSession(file);
            back.openSession(file);
            testCase.verifyEqual(back.Slice, [NaN; 0; 1; 2]);
        end

        function aSessionKeepsTheParametersWithoutRunsAndASettingThatDoesNotFitIsNoted(testCase)
            d = testCase.folder();
            [st, p] = testCase.open(testCase.VdP);
            file = fullfile(d, "plain.pcsession.json");
            st.saveSession(file);
            testCase.verifyFalse(contains(fileread(file), '"app"'));
            p.setParameter("mu", 0.7);
            p.setT(33);
            st.saveSession(file);
            back = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(back));
            testCase.verifyEqual(back.Params, 0.7);
            testCase.verifyEqual(back.T, 33);
            bad = fullfile(d, "bad.pcsession.json");
            st2 = testCase.open(testCase.VdP);
            st2.saveSession(bad);
            phasecont.internal.sessionCodec.appendApp(bad, struct("T", 'soon', "direction", 'up', ...
                "window", [1 0 0 1], "field", 1, "parameters", struct("names", {{'nope'}}, "values", 1), ...
                "slice", 3, "x", 'q', "y", 'x'));
            b = phasecont.app.PhasePlane(bad, Visible = "off");
            testCase.addTeardown(@() delete(b));
            testCase.verifyEmpty(b.T);
            testCase.verifyEqual(b.Direction, "Forward");
            testCase.verifyEqual(b.Params, 1);
            testCase.verifySubstring(strjoin(b.Notes, " "), "session");
        end

        % ---- closing and opening ----

        function closingOrOpeningAsksOnlyForUnsavedBranches(testCase)
            d = testCase.folder();
            file = fullfile(d, "s.pcsession.json");
            % A run alone is not asked about.
            [st, p] = testCase.open(testCase.Line);
            p.clickAt(0, 0);
            asked = containers.Map({'n'}, {0});
            st.Confirm = @(~, ~) testCase.answer(asked, false);
            st.Figure.Visible = "on";
            testCase.verifyTrue(st.mayDiscard("x"));
            testCase.verifyEqual(asked('n'), 0);
            p.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            % No: the window stays and keeps the branch.
            st.Figure.CloseRequestFcn(st.Figure, struct());
            testCase.verifyTrue(isvalid(st));
            testCase.verifyEqual(asked('n'), 1);
            st.saveSession(file);
            testCase.verifyTrue(st.mayDiscard("x"));
            testCase.verifyEqual(asked('n'), 1);
            % A new branch asks again, on the Open buttons too.
            testCase.runIt(st.Runner);
            st.openAsked(file);
            testCase.verifyEqual(asked('n'), 2);
            testCase.verifyNumElements(st.Runner.Branches, 2);
            st.Confirm = @(~, ~) testCase.answer(asked, true);
            st.openAsked(file);
            testCase.verifyNumElements(st.Runner.Branches, 1);
            % The branches of a session are saved ones.
            testCase.verifyTrue(st.mayDiscard("x"));
            testCase.verifyEqual(asked('n'), 3);
            % A hidden window closes without a question.
            st.Plane.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            st.Figure.Visible = "off";
            st.Figure.CloseRequestFcn(st.Figure, struct());
            testCase.verifyFalse(isvalid(st));
            testCase.verifyEqual(asked('n'), 3);
        end

        function nothingOfAnOldPlaneStaysInTheWindow(testCase)
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations(["x' = y"; "y' = -x"; "z' = -z"]);
            st.Editor.setInitial(["x = 1"; "y = 0"; "z = 0"]);
            testCase.assertTrue(st.Editor.check());
            testCase.assertTrue(st.Editor.check());
            n = numel(findall(st.Figure));
            for k = 1:3
                testCase.assertTrue(st.Editor.check());
            end
            testCase.verifyEqual(numel(findall(st.Figure)), n);
            testCase.verifyNumElements(findall(st.Figure, "Tag", "pc-z-axis"), 1);
        end

        % ---- script, pop out, export, names ----

        function copyAsScriptPlotsAndReadsTheLoadedBranches(testCase)
            d = testCase.folder();
            file = fullfile(d, "s.pcsession.json");
            [st, p] = testCase.open(testCase.Line);
            p.clickAt(0, 0);
            p.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            st.saveSession(file);
            st2 = testCase.open(testCase.VdP);
            st2.openSession(file);
            txt = st2.scriptText();
            testCase.verifySubstring(txt, "phasecont.Session.load(");
            testCase.verifySubstring(txt, "plot(branches{1})");
            testCase.verifySubstring(txt, "plot(trajectories{k}");
            before = findall(groot, "Type", "figure");
            testCase.applyFixture(fixtures.HiddenFigures);
            out = StudioHuntTest.evalScript(txt);
            made = setdiff(findall(groot, "Type", "figure"), before);
            testCase.addTeardown(@() delete(made(isvalid(made))));
            testCase.verifyEqual(out.branches{1}.Alpha, st.Runner.Branches{1}.Alpha);
            testCase.verifyNumElements(made, 2);
            testCase.verifyNotEmpty(findobj(made, "Type", "line"));
            % A typed Max steps goes into the script.
            testCase.type(st, "pc-max-steps", '400');
            testCase.verifySubstring(st.scriptText(), "MaxSteps = 400");
        end

        function popOutExportAndDigits(testCase)
            d = testCase.folder();
            [st, p] = testCase.open(testCase.Line);
            p.clickAt(0, 0);
            before = findall(groot, "Type", "figure");
            testCase.press(st, "pc-pop-out-view");
            tabs = testCase.one(st, "pc-plane-tabs");
            tabs.SelectedTab = tabs.Children(3);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(3)));
            testCase.press(st, "pc-pop-out-view");
            made = setdiff(findall(groot, "Tag", "pc-pop-out-figure"), before);
            testCase.addTeardown(@() delete(made(isvalid(made))));
            testCase.assertNumElements(made, 2);
            ax = findobj(made, "Type", "axes");
            testCase.verifyEqual(sort(arrayfun(@(a) string(a.XLabel.String), ax(:))), ["t"; "x"]);
            % Digits is asked for before a file is, when a branch goes out.
            testCase.verifyTrue(st.readyToExport());
            p.selectPoint(1);
            st.Runner.setBounds([0 2]);
            testCase.runIt(st.Runner);
            testCase.verifyFalse(st.readyToExport());
            testCase.verifySubstring(st.Status, "LaTeX tab");
            views = testCase.one(st, "pc-view-tabs");
            testCase.verifyEqual(views.SelectedTab.Tag, 'pc-panel-LaTeX');
            testCase.verifyError(@() st.exportLatexTo(fullfile(d, "a.tex")), "phasecont:latex:missingDigits");
            st.Latex.setDigits(5);
            testCase.verifyTrue(st.readyToExport());
            st.exportLatexTo(fullfile(d, "a.tex"));
            testCase.verifySubstring(st.Status, "phase plane is not in the file");
        end

        function namesAreNotDrawnAsSubscripts(testCase)
            [st, p] = testCase.open(["prey_n' = prey_n*(a_max - pred_n)"; "pred_n' = pred_n*(prey_n - 1)"; ...
                "par a_max=1"; "init prey_n=2,pred_n=1"]);
            p.showNullclines(true);
            p.clickAt(2, 1);
            p.selectPoint(numel(p.AutoEquilibria));
            st.Runner.setBounds([0.5 1.5]);
            testCase.runIt(st.Runner);
            tabs = testCase.one(st, "pc-plane-tabs");
            tabs.SelectedTab = tabs.Children(3);
            tabs.SelectionChangedFcn(tabs, struct("NewValue", tabs.Children(3)));
            before = findall(groot, "Type", "figure");
            f = p.popOut();
            testCase.addTeardown(@() delete(setdiff(findall(groot, "Type", "figure"), before)));
            axesList = [findall(st.Figure, "Type", "axes"); findall(f, "Type", "axes")];
            named = 0;
            for ax = axesList.'
                for h = [ax.XLabel ax.YLabel ax.ZLabel]
                    if contains(string(h.String), "_")
                        named = named + 1;
                        testCase.verifyEqual(string(h.Interpreter), "none", string(h.String));
                    end
                end
            end
            testCase.verifyGreaterThan(named, 5);
            for lg = [findall(st.Figure, "Type", "legend"); findall(f, "Type", "legend")].'
                testCase.verifyEqual(string(lg.Interpreter), "none");
            end
        end

        % ---- the opening picture ----

        function theOpeningWindowHoldsWhatItWouldCut(testCase)
            st = testCase.typed(["x' = y"; "y' = -x - a*y"], "a = 0.5", ["x = 1"; "y = 0"]);
            p = st.Plane;
            tr = p.Items{1};
            testCase.verifyLessThan(p.Window(1), min(tr.X(:, 1)));
            testCase.verifyEqual(p.Window(2), 2);
            testCase.verifyEqual(p.Window(3:4), [-1 1]);
            wide = p.Window;
            % Reset gives the window of the opening, also after an edit.
            p.setWindow([-9 9 -9 9]);
            p.resetPlane();
            testCase.verifyEqual(p.Window, wide);
            st.Editor.setParameters("a = 0.6");
            testCase.assertTrue(st.Editor.check());
            testCase.verifyEqual(st.Plane.Window, wide);
            st.Plane.setWindow([-9 9 -9 9]);
            st.Plane.resetPlane();
            testCase.verifyEqual(st.Plane.Window, wide);
            % A run that leaves counts only inside ten times the window.
            st = testCase.typed(["x' = x"; "y' = y"], "", ["x = 1"; "y = 1"]);
            w = st.Plane.Window;
            testCase.verifyGreaterThan(w(2), 2);
            testCase.verifyLessThan(w(2), 13);
            % A window of the model file, and openModel, stay.
            st = testCase.typed(["x' = y"; "y' = -x - y/2"; "@ xlo=0, xhi=2, ylo=-1, yhi=1"], "", ["x = 1"; "y = 0"]);
            testCase.verifyEqual(st.Plane.Window, [0 2 -1 1]);
            [~, p] = testCase.open(["x' = y"; "y' = -x - y/2"; "init x=1,y=0"]);
            testCase.verifyEqual(p.Window, [0 2 -1 1]);
        end

        function aPickOnATwoParameterCurveDoesNotKeepTheOldSeed(testCase)
            [st, p] = testCase.open(["x' = a - x^2 + b"; "y' = -y"; "par a=1, b=0"; "init x=1,y=0"]);
            r = st.Runner;
            p.selectPoint(numel(p.AutoEquilibria));
            r.setBounds([-1 2]);
            r.setDirection(-1);
            testCase.runIt(r);
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "LP", 1));
            r.setType("LP");
            r.setFree2("b");
            r.setBounds([]);
            r.setSteps(30);
            testCase.runIt(r);
            % One point of a curve is one row of Alpha, not one per parameter.
            n = size(r.Branches{2}.Alpha, 1);
            testCase.verifySubstring(st.Status, "LP curve in a, b: " + n + " points");
            testCase.verifyEqual(r.Progress, n);
            p.setParameter("a", 1);
            p.setParameter("b", 0);
            p.selectPoint(numel(p.AutoEquilibria));
            r.setType("EP");
            testCase.assertNotEmpty(r.Seed);
            r.pickPoint(2, 10);
            testCase.verifyNotEqual(p.Params, [1; 0]);
            testCase.verifyTrue(isempty(r.Seed) || isequal(r.Seed.P(:), p.Params), ...
                "the seed follows the parameters or is gone");
            testCase.verifySubstring(st.Status, "Run seed");
            testCase.verifyFalse(contains(st.Status, "picked before"), st.Status);
            % A codim-2 point starts nothing: the seed stays as it was, and
            % the status gives the values it has.
            old = r.Seed;
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "NSA", 1));
            testCase.verifyEqual(r.Seed, old);
            testCase.verifySubstring(st.Status, "stays the EP point picked before, at a = ");
        end

        function startWithTheSearchOffSaysSo(testCase)
            [st, p] = testCase.open(testCase.Line);
            p.showEquilibria(false);
            testCase.press(st, "pc-run-start");
            testCase.verifySubstring(st.Status, "Find equilibria");
        end

        function anEditThatStartsOutsideTheWindowSaysSo(testCase)
            st = testCase.typed(["x' = y"; "y' = -x - a*y"], "a = 0.5", ["x = 1"; "y = 0"]);
            testCase.verifyFalse(contains(st.Status, "outside the window"), st.Status);
            % A new start inside the widened window keeps it for Reset, also
            % when Clear (or a diagram click) removed the opening run.
            w = st.Plane.Window;
            st.Plane.clear();
            st.Editor.setInitial(["x = 0.5"; "y = 0"]);
            testCase.assertTrue(st.Editor.check());
            st.Plane.resetPlane();
            testCase.verifyEqual(st.Plane.Window, w, AbsTol = 1e-12);
            st.Editor.setInitial(["x = 40"; "y = 9"]);
            testCase.assertTrue(st.Editor.check());
            testCase.verifySubstring(st.Status, "(40, 9) is outside the window");
            % Reset does not go back to the window of the old start.
            st.Plane.resetPlane();
            testCase.verifyGreaterThanOrEqual(st.Plane.Window(2), 40);
            testCase.verifyGreaterThanOrEqual(st.Plane.Window(4), 9);
        end

        function theOpeningRunFollowsTheInitialValues(testCase)
            st = testCase.typed(["x' = y"; "y' = -x - y"], "", ["x = 1"; "y = 0"]);
            st.Plane.clickAt(0.5, 0.5);
            st.Editor.setInitial(["x = 0.25"; "y = 0.75"]);
            testCase.assertTrue(st.Editor.check());
            starts = cellfun(@(c) c.X0(:).', st.Plane.Items, "UniformOutput", false);
            testCase.verifyEqual(sortrows(vertcat(starts{:})), [0.25 0.75; 0.5 0.5]);
            testCase.verifyEqual(st.Plane.userRunCount(), 1);
            % A value that is taken away: the run is asked for, and made when it is back.
            st.Editor.setInitial("x = 0.25");
            testCase.assertTrue(st.Editor.check());
            testCase.verifyNumElements(st.Plane.Items, 1);
            testCase.verifySubstring(st.Status, "y");
            st.Editor.setInitial(["x = 0.3"; "y = 0.4"]);
            testCase.assertTrue(st.Editor.check());
            starts = cellfun(@(c) c.X0(:).', st.Plane.Items, "UniformOutput", false);
            testCase.verifyEqual(sortrows(vertcat(starts{:})), [0.3 0.4; 0.5 0.5]);
        end
    end
end
