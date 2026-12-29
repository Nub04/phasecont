classdef StudioFirstPressTest < matlab.unittest.TestCase
    % The opening window, the first press, the session settings of the plane
    % and one-variable delay models (release 1.1.1).

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            here = fileparts(mfilename("fullpath"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(here, "..", "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (TestMethodSetup)
        function temporaryFolder(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = t.Folder;
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function st = window(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
        end

        function [p, st] = opened(testCase, text)
            % The opening picture of a model that the user typed or opened.
            st = testCase.window();
            p = st.openEdited(testCase.model(text), true);
        end

        function [p, st] = shown(testCase, text)
            % The window of openModel, which draws no run.
            st = testCase.window();
            st.openModel(testCase.model(text));
            p = st.Plane;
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

        function drop(testCase, st, tag, value)
            % The knob of a slider let go at VALUE.
            f = testCase.one(st, tag);
            f.ValueChangedFcn(f, struct("Value", value));
        end

        function pushWhenShown(testCase, st, tag)
            % A row may have no such button: then there is nothing to press.
            b = findobj(st.Figure, "Tag", tag, "Visible", "on", "Enable", "on");
            if ~isempty(b)
                testCase.push(st, tag);
            end
        end

        function choose(testCase, st, title)
            tabs = testCase.one(st, "pc-plane-tabs");
            old = tabs.SelectedTab;
            new = tabs.Children(string({tabs.Children.Title}) == title);
            tabs.SelectedTab = new;
            tabs.SelectionChangedFcn(tabs, struct("NewValue", new, "OldValue", old));
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function f = file(testCase, name)
            f = string(fullfile(testCase.Temp, name + ".pcsession.json"));
        end

        function part = inside(testCase, p, tr, columns)
            % The part of the rows of the run TR that the window holds.
            w = p.Window;
            X = tr.X(:, columns);
            ok = X(:, 1) >= w(1) & X(:, 1) <= w(2);
            if numel(columns) > 1
                ok = ok & X(:, 2) >= w(3) & X(:, 2) <= w(4);
            end
            part = nnz(ok) / numel(ok);
            testCase.assertNotEmpty(ok);
        end
    end

    methods (Test)
        % ---- the step of a model that uses t ----

        function aShortPulseIsNotSteppedOverByARunOfThePlane(testCase)
            m = testCase.model("par on=20" + newline + "v'=-v+heav(t-on)*heav(on+1-t)" + newline ...
                + "init v=0" + newline + "done" + newline);
            p = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(p));
            p.setT(4000);
            top = zeros(1, 20);
            onsets = 40.3 + (0:19) * 189.37;
            for k = 1:20
                p.setParameter("on", onsets(k));
                tr = p.clickAt(0, 0);
                top(k) = max(tr.X(:, 1));
            end
            testCase.verifyEqual(top, repmat(1 - exp(-1), 1, 20), AbsTol = 1e-3);
        end

        function aPulseFiresTheNeuronAtEveryStartTime(testCase)
            m = testCase.model("par on=200" + newline ...
                + "v'=v-v^3/3-w+1.5*heav(t-on)*heav(on+2-t)" + newline ...
                + "w'=0.08*(v+0.7-0.8*w)" + newline ...
                + "init v=-1.19940803524,w=-0.62426004405" + newline + "done" + newline);
            p = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(p));
            p.setT(4000);
            top = zeros(1, 20);
            onsets = 40.3 + (0:19) * 189.37;
            for k = 1:20
                p.setParameter("on", onsets(k));
                tr = p.clickAt(-1.19940803524, -0.62426004405);
                top(k) = max(tr.X(:, 1));
            end
            testCase.verifyGreaterThan(min(top), 2);
        end

        function aChangeOfTKeepsTheSmallStepOfAForcedModel(testCase)
            m = testCase.model("x'=-x+1e-9*t" + newline + "y'=-y" + newline + "done" + newline);
            p = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(p));
            p.setT(40);
            p.clickAt(1, 1);
            p.editT(400);
            r = testCase.runs(p);
            testCase.verifyLessThanOrEqual(max(diff(r{end}.T)), 400 / 2000 * (1 + 1e-9));
        end

        function aModelWithoutTKeepsTheStepOfTOver500(testCase)
            m = testCase.model("x'=-x" + newline + "y'=-y" + newline + "done" + newline);
            p = phasecont.app.PhasePlane(m, Visible = "off");
            testCase.addTeardown(@() delete(p));
            tr = p.clickAt(1, 1);
            step = max(diff(tr.T));
            testCase.verifyLessThanOrEqual(step, 20 / 500 * (1 + 1e-9));
            testCase.verifyGreaterThan(step, 20 / 2000 * 1.5);
        end

        % ---- the range of a slider of a negative parameter ----

        function theSliderOfANegativeParameterReachesPastZero(testCase)
            [~, st] = testCase.shown("par a=-3" + newline + "x'=a*x" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            testCase.verifyEqual(testCase.one(st, "pc-slider-from-1").Value, -6);
            testCase.verifyEqual(testCase.one(st, "pc-slider-to-1").Value, 3);
        end

        % ---- what Open session sets and shows ----

        function openSessionSetsForwardAndIntegrate(testCase)
            text = "x'=-x" + newline + "y'=-y" + newline + "init x=1,y=1" + newline + "done" + newline;
            [~, first] = testCase.shown(text);
            first.saveSession(testCase.file("fwd"));
            [p, st] = testCase.shown(text);
            p.setDirection("Backward");
            p.setClickMode("Equilibrium");
            st.openSession(testCase.file("fwd"));
            testCase.verifyEqual(st.Plane.Direction, "Forward");
            testCase.verifyEqual(st.Plane.ClickMode, "Integrate");
        end

        function openSessionShowsOnlyTheCasesOfItsFile(testCase)
            text = "par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline;
            [~, first] = testCase.shown(text);
            first.saveSession(testCase.file("none"));
            testCase.push(first, "pc-case-add");
            first.saveSession(testCase.file("one"));
            [~, st] = testCase.shown(text);
            testCase.push(st, "pc-case-add");
            st.openSession(testCase.file("none"));
            testCase.verifyEmpty(st.casesToSave());
            st.saveSession(testCase.file("again"));
            app = phasecont.internal.sessionCodec.readApp(testCase.file("again"));
            testCase.verifyFalse(isfield(app, "cases"));
            st.openSession(testCase.file("one"));
            testCase.verifyNumElements(st.casesToSave(), 1);
            % A window that had no plane opens the file the same way.
            other = testCase.window();
            testCase.push(other, "pc-case-add");
            other.openSession(testCase.file("none"));
            testCase.verifyEmpty(other.casesToSave());
        end

        % ---- slider ranges, Max steps and click mode in a session ----

        function aDefaultPlaneWritesNoSettings(testCase)
            [~, st] = testCase.shown("par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline);
            st.saveSession(testCase.file("plain"));
            testCase.verifyEmpty(phasecont.internal.sessionCodec.readApp(testCase.file("plain")));
        end

        function aSessionKeepsSliderRangesMaxStepsAndClickMode(testCase)
            text = "par a=1,b=2" + newline + "x'=a-x" + newline + "y'=b-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline;
            [p, st] = testCase.shown(text);
            testCase.enter(st, "pc-slider-from-1", -7);
            testCase.enter(st, "pc-slider-to-1", 9);
            testCase.push(st, "pc-slider-add");
            testCase.push(st, "pc-slider-add");
            testCase.enter(st, "pc-slider-target-2", 't');
            testCase.enter(st, "pc-slider-from-2", 2);
            testCase.enter(st, "pc-slider-to-2", 30);
            testCase.enter(st, "pc-slider-target-3", 's:y');
            p.editMaxSteps(5000);
            p.setClickMode("Equilibrium");
            st.saveSession(testCase.file("set"));
            [~, other] = testCase.shown(text);
            other.openSession(testCase.file("set"));
            q = other.Plane;
            testCase.verifyEqual(q.MaxSteps, 5000);
            testCase.verifyEqual(q.ClickMode, "Equilibrium");
            testCase.verifyEqual(string(testCase.one(other, "pc-max-steps").Value), "5000");
            testCase.verifyEqual(testCase.one(other, "pc-slider-from-1").Value, -7);
            testCase.verifyEqual(testCase.one(other, "pc-slider-to-1").Value, 9);
            testCase.verifyEqual(string(testCase.one(other, "pc-slider-target-2").Value), "t");
            testCase.verifyEqual(testCase.one(other, "pc-slider-to-2").Value, 30);
            testCase.verifyEqual(string(testCase.one(other, "pc-slider-target-3").Value), "s:y");
            other.saveSession(testCase.file("twice"));
            testCase.verifyEqual(phasecont.internal.sessionCodec.readApp(testCase.file("twice")), ...
                phasecont.internal.sessionCodec.readApp(testCase.file("set")));
            % The constructor reads the file the same way.
            r = phasecont.app.PhasePlane(testCase.file("set"), Visible = "off");
            testCase.addTeardown(@() delete(r));
            testCase.verifyEqual(r.MaxSteps, 5000);
            testCase.verifyEqual(r.ClickMode, "Equilibrium");
        end

        function settingsOfASessionThatDoNotFitAreLeftOut(testCase)
            text = "par a=1" + newline + "x'=a-x" + newline + "y'=-y" + newline ...
                + "init x=1,y=1" + newline + "done" + newline;
            [~, st] = testCase.shown(text);
            st.saveSession(testCase.file("bad"));
            phasecont.internal.sessionCodec.appendApp(testCase.file("bad"), ...
                struct("sliders", "wide", "maxSteps", -3, "clickMode", "Jump"));
            [~, other] = testCase.shown(text);
            other.openSession(testCase.file("bad"));
            q = other.Plane;
            testCase.verifyEmpty(q.MaxSteps);
            testCase.verifyEqual(q.ClickMode, "Integrate");
            testCase.verifySubstring(strjoin(q.Notes, " "), "sliders, maxSteps, clickMode");
        end

        % ---- a delay model with one variable ----

        function aDelayModelWithOneVariableOpens(testCase)
            [p, st] = testCase.shown("par a=1" + newline + "x'=-a*delay(x,1)" + newline ...
                + "init x=1" + newline + "done" + newline);
            testCase.verifyNotEmpty(st.Runner);
            testCase.verifySubstring(st.Status, "Run tab");
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-delay-note"), 1);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-field"));
            p.Axes.ButtonDownFcn(p.Axes, struct());
            testCase.verifyEmpty(p.Items);
            p.fitWindow();
            p.setParameter("a", 2);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-delay-note"), 1);
            testCase.choose(st, "Time");
            testCase.choose(st, "2D");
            fig = p.popOut();
            testCase.addTeardown(@() delete(fig));
            testCase.verifyNumElements(findobj(fig, "Tag", "pc-delay-note"), 1);
        end

        function theButtonsOfAOneVariableDelayModelStartNoRun(testCase)
            [p, st] = testCase.shown("par a=1" + newline + "x'=-a*delay(x,1)" + newline ...
                + "init x=1" + newline + "done" + newline);
            presses = {
                "backward on", @() testCase.enter(st, "pc-btn-backward", true)
                "backward off", @() testCase.enter(st, "pc-btn-backward", false)
                "more on", @() testCase.enter(st, "pc-more", true)
                "more off", @() testCase.enter(st, "pc-more", false)
                "clear", @() testCase.push(st, "pc-btn-clear")
                "reset", @() testCase.push(st, "pc-btn-reset")
                "fit", @() testCase.push(st, "pc-fit-window")
                "3D", @() testCase.choose(st, "3D")
                "time", @() testCase.choose(st, "Time")
                "2D", @() testCase.choose(st, "2D")
                "slider", @() testCase.drop(st, "pc-slider-1", 1.5)
                "value", @() testCase.enter(st, "pc-slider-value-1", 0.5)
                "add", @() testCase.push(st, "pc-slider-add")
                "diagram", @() testCase.pushWhenShown(st, "pc-slider-diagram-1")
                };
            for k = 1:size(presses, 1)
                presses{k, 2}();
                drawnow;
                testCase.log(1, presses{k, 1} + ": " + p.Status);
                testCase.verifyEmpty(p.Items, presses{k, 1});
                testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-field"), presses{k, 1});
                testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-delay-note"), 1, presses{k, 1});
                testCase.verifyFalse(st.Runner.Busy, presses{k, 1});
                testCase.verifyEmpty(st.Runner.Branches, presses{k, 1});
            end
        end

        function theRunTabFindsTheHopfPointOfAOneVariableDelayModel(testCase)
            [~, st] = testCase.shown("par a=1" + newline + "x'=-a*delay(x,1)" + newline ...
                + "done" + newline);
            r = st.Runner;
            r.setState(0);
            r.setType("EP");
            r.setRoots(6, -3);
            r.setBounds([0.5 2.5]);
            r.start();
            t0 = tic;
            while r.Busy && toc(t0) < 90
                pause(0.05);
            end
            testCase.assertFalse(r.Busy);
            testCase.assertNotEmpty(r.Branches);
            s = r.Branches{end}.Specials;
            h = s(arrayfun(@(q) q.Label == "H", s));
            testCase.assertNotEmpty(h);
            testCase.verifyEqual(h(1).P(1), pi / 2, AbsTol = 1e-4);
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-diagram-stable"));
            % A click on the point moves the parameter and draws no plane.
            r.pickSpecial(numel(r.Branches), 1);
            testCase.verifyNumElements(findobj(st.Plane.Axes, "Tag", "pc-delay-note"), 1);
            testCase.verifyEmpty(findobj(st.Plane.Axes, "Tag", "pc-moved-state"));
            % The session opens again with the diagram.
            st.saveSession(testCase.file("delay"));
            other = testCase.window();
            other.openSession(testCase.file("delay"));
            testCase.verifyNotEmpty(other.Runner.Branches);
        end

        function anEditBetweenADelayModelAndItsOdeKeepsTheWindow(testCase)
            [p, st] = testCase.opened("x'=-x" + newline + "init x=1" + newline + "done" + newline);
            testCase.verifyNotEmpty(p.Items);
            p = st.openEdited(testCase.model("x'=-delay(x,1)" + newline + "init x=1" + newline ...
                + "done" + newline), false);
            testCase.verifySubstring(p.Status, "Run tab");
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-delay-note"), 1);
            p = st.openEdited(testCase.model("x'=-2*x" + newline + "init x=1" + newline ...
                + "done" + newline), false);
            testCase.verifyEmpty(findobj(p.Axes, "Tag", "pc-delay-note"));
            testCase.verifyNotEmpty(findobj(p.Axes, "Tag", "pc-line-graph"));
        end

        % ---- Diagram with no equilibrium in the window ----

        function diagramSearchesOutsideTheWindow(testCase)
            [p, st] = testCase.shown("par i0=0.2" + newline + "v'=v-v^3/3-w+i0" + newline ...
                + "w'=0.08*(v+0.7-0.8*w)" + newline + "init v=-1,w=-0.5" + newline + "done" + newline);
            p.setWindow([0 2 0 1]);
            testCase.assertEmpty(p.AutoEquilibria);
            n = p.SearchCount;
            p.diagramFrom("i0", [0 1]);
            r = st.Runner;
            t0 = tic;
            while r.Busy && toc(t0) < 90
                pause(0.05);
            end
            testCase.verifyNotEmpty(r.Branches);
            testCase.verifyEqual(p.SearchCount, n);
        end

        function diagramWithSeveralEquilibriaOutsideAsksForOne(testCase)
            [p, st] = testCase.shown("par c=0" + newline + "x'=x-x^3+c" + newline + "y'=-y" + newline ...
                + "done" + newline);
            p.setWindow([2 3 -0.5 0.5]);
            testCase.assertEmpty(p.AutoEquilibria);
            p.diagramFrom("c", [-1 1]);
            testCase.verifyEmpty(st.Runner.Branches);
            testCase.verifySubstring(p.Status, "3 equilibria");
        end

        function diagramWithNoEquilibriumAtAllSaysSo(testCase)
            [p, st] = testCase.shown("par c=1" + newline + "x'=x^2+c" + newline + "y'=-y" + newline ...
                + "done" + newline);
            p.diagramFrom("c", [0 2]);
            testCase.verifyEmpty(st.Runner.Branches);
            testCase.verifySubstring(p.Status, "no equilibrium in the window");
        end

        function diagramWorksAtTheFirstPressForFitzHughNagumo(testCase)
            % No initial values: the equilibrium (-1.07, -0.46) lies just
            % outside [-1, 1].
            text = "par i0=0.2" + newline + "v'=v-v^3/3-w+i0" + newline ...
                + "w'=0.08*(v+0.7-0.8*w)" + newline + "done" + newline;
            for typed = [true false]
                if typed
                    [p, st] = testCase.opened(text);
                else
                    [p, st] = testCase.shown(text);
                    testCase.assertEmpty(p.AutoEquilibria);
                end
                testCase.push(st, "pc-slider-diagram-1");
                r = st.Runner;
                t0 = tic;
                while r.Busy && toc(t0) < 90
                    pause(0.05);
                end
                testCase.verifyNotEmpty(r.Branches, p.Status);
            end
        end

        % ---- the opening window ----

        function aRunThatSettlesIsShownWhole(testCase)
            p = testCase.opened("s'=-0.0005*s*i" + newline + "i'=0.0005*s*i-0.1*i" + newline ...
                + "init s=999,i=1" + newline + "@ total=40" + newline + "done" + newline);
            r = testCase.runs(p);
            testCase.verifyGreaterThanOrEqual(testCase.inside(p, r{1}, [1 2]), 0.95);
            p = testCase.opened("x'=0.5*x*(1-x/1000)" + newline + "init x=10" + newline + "done" + newline);
            r = testCase.runs(p);
            testCase.verifyEqual(testCase.inside(p, r{1}, 1), 1);
            p = testCase.opened("x'=y" + newline + "y'=(1-x^2)*y-x" + newline ...
                + "init x=0.1,y=0" + newline + "done" + newline);
            r = testCase.runs(p);
            testCase.verifyEqual(testCase.inside(p, r{1}, [1 2]), 1);
            p = testCase.opened("x'=10*(y-x)" + newline + "y'=x*(28-z)-y" + newline ...
                + "z'=x*y-8/3*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline);
            r = testCase.runs(p);
            testCase.verifyEqual(testCase.inside(p, r{1}, [1 2]), 1);
        end

        function aRunThatFliesOffDoesNotStretchTheWindow(testCase)
            p = testCase.opened("x'=x" + newline + "y'=-y" + newline + "init x=1,y=1" + newline ...
                + "done" + newline);
            testCase.verifyLessThanOrEqual(diff(p.Window(1:2)), 5);
            testCase.verifyNotEmpty(p.AutoEquilibria);
            p.fitWindow();
            testCase.verifyLessThanOrEqual(diff(p.Window(1:2)), 100);
            p = testCase.opened("x'=0.5*x-2*y" + newline + "y'=2*x+0.5*y" + newline ...
                + "init x=1,y=0" + newline + "done" + newline);
            testCase.verifyLessThanOrEqual(diff(p.Window(1:2)), 4.5);
            testCase.verifyLessThanOrEqual(diff(p.Window(3:4)), 4.5);
        end

        function theWindowNarrowsToSmallStates(testCase)
            p = testCase.opened("x'=y" + newline + "y'=-x-0.3*y" + newline + "init x=1e-6,y=0" ...
                + newline + "done" + newline);
            testCase.verifyLessThan(diff(p.Window(1:2)), 1e-5);
            testCase.verifyLessThan(diff(p.Window(3:4)), 1e-5);
            r = testCase.runs(p);
            testCase.verifyEqual(testCase.inside(p, r{1}, [1 2]), 1);
        end

        function aConstantRunKeepsTheDefaultWindow(testCase)
            p = testCase.opened("x'=-x" + newline + "y'=-y" + newline + "init x=0,y=0" + newline ...
                + "done" + newline);
            testCase.verifyEqual(p.Window, [-1 1 -1 1]);
        end

        function aRunAtRestAwayFromZeroKeepsTheDefaultWindow(testCase)
            % Zero counts: a state near (-1.2, -0.62) is not a small one.
            p = testCase.opened("v'=v-v^3/3-w" + newline + "w'=0.08*(v+0.7-0.8*w)" + newline ...
                + "init v=-1.1994,w=-0.6243" + newline + "done" + newline);
            testCase.verifyGreaterThanOrEqual(diff(p.Window(1:2)), 2);
            testCase.verifyGreaterThanOrEqual(diff(p.Window(3:4)), 2);
            r = testCase.runs(p);
            testCase.verifyEqual(testCase.inside(p, r{1}, [1 2]), 1);
            [p, st] = testCase.opened("par i0=0.2" + newline + "v'=v-v^3/3-w+i0" + newline ...
                + "w'=0.08*(v+0.7-0.8*w)" + newline + "init v=-1,w=-0.5" + newline + "done" + newline);
            testCase.verifyGreaterThanOrEqual(diff(p.Window(1:2)), 2);
            testCase.push(st, "pc-slider-diagram-1");
            r = st.Runner;
            t0 = tic;
            while r.Busy && toc(t0) < 90
                pause(0.05);
            end
            testCase.verifyNotEmpty(r.Branches, p.Status);
        end

        function aStateAtRestNearZeroIsShownWithZero(testCase)
            p = testCase.opened("x'=1e-3-x" + newline + "y'=1e-3-y" + newline ...
                + "init x=1e-3,y=1e-3" + newline + "done" + newline);
            testCase.verifyEqual(p.Window, [-5e-5 1.05e-3 -5e-5 1.05e-3], AbsTol = 1e-9);
        end

        function theOpeningShowsEquilibriaJustOutside(testCase)
            p = testCase.opened("x'=4/(1+y^2)-x" + newline + "y'=4/(1+x^2)-y" + newline ...
                + "init x=1,y=0.5" + newline + "done" + newline);
            testCase.verifyNumElements(p.AutoEquilibria, 3);
        end

        function aWindowOfTheModelStays(testCase)
            p = testCase.opened("x'=4/(1+y^2)-x" + newline + "y'=4/(1+x^2)-y" + newline ...
                + "init x=1,y=0.5" + newline + "@ xlo=0,xhi=2,ylo=0,yhi=2" + newline + "done" + newline);
            testCase.verifyEqual(p.Window, [0 2 0 2]);
        end

        function theFirstThreeDViewHoldsTheRun(testCase)
            text = "x'=10*(y-x)" + newline + "y'=x*(28-z)-y" + newline ...
                + "z'=x*y-8/3*z" + newline + "init x=1,y=1,z=1" + newline + "done" + newline;
            [p, st] = testCase.opened(text);
            r = testCase.runs(p);
            testCase.choose(st, "3D");
            testCase.verifyGreaterThanOrEqual(p.ZWindow(2), max(r{1}.X(:, 3)));
            testCase.verifyLessThanOrEqual(p.ZWindow(1), min(r{1}.X(:, 3)));
            % A range that the user set comes back.
            p.setZWindow([-5 60]);
            testCase.choose(st, "2D");
            testCase.choose(st, "3D");
            testCase.verifyEqual(p.ZWindow, [-5 60]);
            % A script keeps Init +/- max(1, |Init|).
            q = testCase.opened(text);
            q.setZAxis("z");
            testCase.verifyEqual(q.ZWindow, [0 2]);
        end

    end
end
