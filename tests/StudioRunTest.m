classdef StudioRunTest < matlab.unittest.TestCase
    % Tests the Run panel and the bifurcation diagram of phasecont.app.Studio
    % (phasecont.app.RunPanel): a run from a Points row equals the scripted
    % call bit for bit (equilibria of Morris-Lecar in I, and the cycles from
    % its H point), cancel and delete leave no engine run and no timer, the
    % diagram labels are the special points of the branches, and a click on
    % the diagram moves the plane. The windows are hidden.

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
        function [st, m] = makeStudio(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
        end

        function r = epRun(testCase, st)
            % The EP branch in I from the rest state at I = 0.
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            testCase.verifyTrue(r.waitRun(60));
        end

        function sameBranch(testCase, a, b)
            for name = string(properties(a))'
                if any(name == ["Model" "Specials"])
                    continue
                end
                testCase.verifyTrue(isequaln(a.(name), b.(name)), "property " + name);
            end
            testCase.verifyEqual(string({a.Specials.Label}), string({b.Specials.Label}));
        end

        function n = engineTimers(~)
            t = timerfindall;
            n = numel(t);
        end
    end

    methods (Test)
        function theRunPanelIsBuiltWithThePlane(testCase)
            st = testCase.makeStudio();
            testCase.verifyClass(st.Runner, "phasecont.app.RunPanel");
            testCase.verifyFalse(st.Busy);
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-run-start"));
            delete(st.Plane);
            testCase.verifyEmpty(st.Runner);
            testCase.verifyNotEmpty(findobj(st.Panels.Run, "Tag", "pc-note"));
        end

        function aRunFromAPointsRowEqualsTheScriptedCall(testCase)
            [st, ~] = testCase.makeStudio();
            testCase.verifyEqual(testCase.engineTimers(), 0);
            r = testCase.epRun(st);
            testCase.verifyEqual(testCase.engineTimers(), 0);
            testCase.verifyNumElements(r.Branches, 1);
            solo = phasecont.continuation(r.LastCall{:});
            testCase.sameBranch(r.Branches{1}, solo);
            testCase.verifyEqual(r.Seed.Label, "EP");
            testCase.verifyEqual(string(r.LastCall{3}), "Type");
            testCase.verifyFalse(st.Busy);
        end

        function cyclesFromTheHopfPointEqualTheScriptedCall(testCase)
            [st, ~] = testCase.makeStudio();
            r = testCase.epRun(st);
            h = r.Branches{1}.points("H");
            testCase.assertNotEmpty(h);
            hit = r.clickDiagram(h(1).P(1), h(1).U(1));
            testCase.verifyEqual(hit.Label, "H");
            testCase.verifyEqual(r.Type, "LC");
            r.setBounds([80 120]);
            r.setSteps(300);
            r.setMore("Hmax = 0.5, MaxNewton = 15");
            r.start();
            testCase.verifyTrue(r.waitRun(120));
            testCase.verifyNumElements(r.Branches, 2);
            solo = phasecont.continuation(r.LastCall{:});
            testCase.sameBranch(r.Branches{2}, solo);
            testCase.verifyEqual(r.Branches{2}.Type, "LC");
        end

        function busyDisablesTheOtherControlsAndCancelKeepsThePoints(testCase)
            [st, ~] = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            before = testCase.engineTimers();
            r.start();
            testCase.verifyTrue(r.Busy);
            testCase.verifyTrue(st.Busy);
            testCase.verifyEqual(testCase.engineTimers(), before + 1);
            testCase.verifyError(@() r.start(), "phasecont:app:busy");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-start").Enable), "off");
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-cancel").Enable), "on");
            testCase.verifyEqual(string(findobj(st.Panels.Points, "Tag", "pc-auto-table").Enable), "off");
            % Cancel at once. A pause here runs timer ticks, which can hold
            % MATLAB for seconds while a fast machine reaches MaxSteps first
            % (CI run 50751292802, macOS arm).
            r.cancel();
            testCase.verifyTrue(r.waitRun(30));
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(testCase.engineTimers(), before);
            testCase.verifyNumElements(r.Branches, 1);
            br = r.Branches{1};
            testCase.verifyEqual(br.Stop, "Cancelled");
            testCase.verifyGreaterThan(numel(br.Alpha), 0);
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-start").Enable), "on");
            testCase.verifyEqual(string(findobj(st.Panels.Points, "Tag", "pc-auto-table").Enable), "on");
            testCase.verifyEmpty(r.engineIds());
        end

        function theRealTimerDrawsTheBranchAndFinishesTheRun(testCase)
            [st, ~] = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            t0 = tic;
            while r.Busy && toc(t0) < 60
                pause(0.1);
            end
            testCase.verifyFalse(r.Busy);
            testCase.verifyNumElements(r.Branches, 1);
            testCase.verifyEqual(testCase.engineTimers(), 0);
        end

        function deletingStudioMidRunCleansUp(testCase)
            [st, m] = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            r.start();
            id = r.engineIds();
            testCase.verifyNotEmpty(id);
            pause(0.2);
            delete(st);
            testCase.verifyEqual(testCase.engineTimers(), 0);
            testCase.verifyError(@() phasecont.internal.gateway("run_poll", id), ...
                "phasecont:engine:badHandle");
            testCase.verifyTrue(isvalid(m));
        end

        function diagramLabelsAreTheSpecialPointsOfTheBranch(testCase)
            [st, ~] = testCase.makeStudio();
            r = testCase.epRun(st);
            br = r.Branches{1};
            labels = findobj(st.Figure, "Tag", "pc-diagram-label");
            testCase.verifyEqual(sort(string({labels.String})), sort(string({br.Specials.Label})));
            marks = findobj(st.Figure, "Tag", "pc-diagram-special");
            testCase.verifyNumElements(marks, numel(br.Specials));
            lines = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            testCase.verifyNotEmpty(lines);
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-diagram-stable"));
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-diagram-unstable"));
            xl = findobj(st.Figure, "Tag", "pc-diagram-label");
            testCase.verifyEqual(sort(arrayfun(@(t) t.Position(1), xl)) > 0, true(numel(xl), 1));
        end

        function theNormAndAVariableCanBeDrawn(testCase)
            [st, ~] = testCase.makeStudio();
            r = testCase.epRun(st);
            br = r.Branches{1};
            r.setYAxis("norm");
            ln = findobj(st.Figure, "Tag", "pc-diagram-stable");
            y = vertcat(ln.YData);
            testCase.verifyLessThanOrEqual(max(y(:)), max(sqrt(sum(br.U .^ 2, 2))) + 1e-9);
            r.setYAxis("w");
            ln = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(un)?stable$");
            testCase.verifyLessThan(max(arrayfun(@(l) max(l.YData), ln)), 1.5);
            testCase.verifyError(@() r.setYAxis("zz"), "phasecont:model:unknownVariable");
        end

        function clickingAPointMovesThePlane(testCase)
            [st, ~] = testCase.makeStudio();
            r = testCase.epRun(st);
            br = r.Branches{1};
            k = 20;
            hit = r.clickDiagram(br.Alpha(k), br.U(k, 1));
            testCase.verifyEqual(hit.Index, k);
            testCase.verifyEqual(hit.Special, 0);
            testCase.verifyEqual(st.Plane.Params(1), br.Alpha(k), AbsTol = 0);
            testCase.verifyEqual(st.Plane.Slice, br.U(k, :).', AbsTol = 0);
            mark = findobj(st.Plane.Axes, "Tag", "pc-moved-state");
            testCase.verifyNumElements(mark, 1);
            testCase.verifyEqual([mark.XData mark.YData], br.U(k, 1:2), AbsTol = 0);
            testCase.verifyEqual(r.Seed.Label, "EP");
            testCase.verifyEqual(r.Seed.U, br.U(k, :).', AbsTol = 0);
            testCase.verifyEqual(r.Type, "EP");
            % A far click finds nothing.
            testCase.verifyEmpty(r.clickDiagram(1e6, 1e6));
        end

        function clickingAnHPointOffersCycles(testCase)
            [st, ~] = testCase.makeStudio();
            r = testCase.epRun(st);
            h = r.Branches{1}.points("H");
            hit = r.clickDiagram(h(1).P(1), h(1).U(1));
            testCase.verifyEqual(hit.Special, 1);
            testCase.verifyEqual(r.Seed.Label, "H");
            testCase.verifyEqual(r.Type, "LC");
            testCase.verifyEqual(st.Plane.Params(1), h(1).P(1), AbsTol = 0);
            testCase.verifyNotEmpty(findobj(st.Figure, "Tag", "pc-diagram-seed"));
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-run-ntst").Enable), "on");
        end

        function aCycleRunSeedNeedsAnHPoint(testCase)
            [st, ~] = testCase.makeStudio();
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setType("LC");
            testCase.verifyError(@() r.start(), "phasecont:app:badSeed");
            r.setType("EP");
            r.setBounds([1 2]);
            r.setMore("Hmax");
            testCase.verifyError(@() r.start(), "phasecont:app:badOption");
        end

        function noSeedIsAnError(testCase)
            [st, ~] = testCase.makeStudio();
            st.Plane.setParameter("I", 0);
            testCase.verifyError(@() st.Runner.start(), "phasecont:app:noSeed");
        end

        function moreOptionsParse(testCase)
            p = phasecont.app.RunPanel.parseMore("Hmax = 0.5, MaxNewton=15, Bounds = [1 2], Detect = [LP BP], Plot = false, Name = abc");
            testCase.verifyEqual(p, {'Hmax', 0.5, 'MaxNewton', 15, 'Bounds', [1 2], ...
                'Detect', ["LP" "BP"], 'Plot', false, 'Name', "abc"});
            testCase.verifyEmpty(phasecont.app.RunPanel.parseMore(""));
            testCase.verifyError(@() phasecont.app.RunPanel.parseMore("x"), "phasecont:app:badOption");
            testCase.verifyError(@() phasecont.app.RunPanel.parseMore("a = "), "phasecont:app:badOption");
        end

        function redrawsOnThemeChange(testCase)
            [st, ~] = testCase.makeStudio();
            testCase.epRun(st);
            n = numel(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-"));
            st.setTheme("dark");
            testCase.verifyEqual(numel(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-")), n);
            st.setTheme("light");
            testCase.verifyEqual(numel(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-")), n);
        end

        function aNewModelClearsTheDiagram(testCase)
            [st, m] = testCase.makeStudio();
            testCase.epRun(st);
            st.openModel(m);
            testCase.verifyEmpty(st.Runner.Branches);
            testCase.verifyEmpty(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable|special|label)$"));
        end

        function movingThePlaneKeepsAMarkerThroughARedraw(testCase)
            [st, ~] = testCase.makeStudio();
            pp = st.Plane;
            pp.moveTo("I", 50, [-30; 0.1]);
            testCase.verifyEqual(pp.Params(1), 50);
            testCase.verifyNumElements(findobj(pp.Axes, "Tag", "pc-moved-state"), 1);
            pp.setAxes("w", "v");
            m = findobj(pp.Axes, "Tag", "pc-moved-state");
            testCase.verifyEqual([m.XData m.YData], [0.1 -30]);
            pp.setParameter("I", 60);
            testCase.verifyEmpty(findobj(pp.Axes, "Tag", "pc-moved-state"));
            testCase.verifyError(@() pp.moveTo("zz", 1, [0; 0]), "phasecont:app:unknownParameter");
            testCase.verifyError(@() pp.moveTo("I", 1, [0; 0; 0]), "phasecont:app:badState");
        end
    end
end
