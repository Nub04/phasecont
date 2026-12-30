classdef StudioSessionTest < matlab.unittest.TestCase
    % Tests the sessions of phasecont.app.Studio (M6): Save session writes the
    % plane runs and the branches of the diagram, Open session brings both
    % back (same Branch data, same diagram), the file keeps its count through
    % save and open again, and Replay runs the stored runs again. The windows
    % are hidden. The Morris-Lecar runs are the ones of StudioRunTest.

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
            testCase.Temp = t.Folder;
        end
    end

    methods
        function st = makeStudio(testCase, varargin)
            st = phasecont.app.Studio("Visible", "off", varargin{:});
            testCase.addTeardown(@() delete(st));
        end

        function m = morrisLecar(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
        end

        function st = runTwoBranches(testCase)
            % An EP branch in I and the cycles from its H point, and one
            % trajectory in the plane.
            st = testCase.makeStudio(Model = testCase.morrisLecar());
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            testCase.assertTrue(r.waitRun(60));
            r.pickSpecial(1, find(string({r.Branches{1}.Specials.Label}) == "H", 1));
            r.setBounds([80 120]);
            r.setSteps(300);
            r.setMore("Hmax = 0.5, MaxNewton = 15");
            r.start();
            testCase.assertTrue(r.waitRun(120));
            testCase.assertNumElements(r.Branches, 2);
            st.Plane.clickAt(-20, 0.2);
        end

        function sameBranch(testCase, a, b)
            for name = string(properties(a))'
                if any(name == ["Model" "Specials"])
                    continue
                end
                testCase.verifyTrue(isequaln(a.(name), b.(name)), "property " + name);
            end
            testCase.verifyEqual(numel(a.Specials), numel(b.Specials));
            for k = 1:min(numel(a.Specials), numel(b.Specials))
                sa = a.Specials(k);
                sb = b.Specials(k);
                testCase.verifyTrue(sa.Label == sb.Label && isequaln(sa.U, sb.U) ...
                    && isequaln(sa.P, sb.P) && isequaln(sa.Eigenvalues, sb.Eigenvalues) ...
                    && isequaln(sa.Index, sb.Index) && isequaln(sa.Data, sb.Data), ...
                    "special point " + k);
            end
        end

        function d = diagramData(~, st)
            % Tag, x and y of every drawn line of the diagram except the
            % ring of the seed, in drawing order.
            h = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-");
            d = struct("Tag", {}, "X", {}, "Y", {});
            for k = numel(h):-1:1
                if ~isprop(h(k), "XData") || string(h(k).Tag) == "pc-diagram-seed"
                    continue
                end
                d(end+1) = struct("Tag", string(h(k).Tag), "X", h(k).XData, "Y", h(k).YData); %#ok<AGROW>
            end
        end
    end

    methods (Test)
        function theSessionHoldsThePlaneRunsAndTheBranches(testCase)
            st = testCase.runTwoBranches();
            file = fullfile(testCase.Temp, "both.pcsession.json");
            st.saveSession(file);
            S = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(S.Model));
            testCase.verifyNumElements(S.Items, 3);
            testCase.verifyClass(S.Items{1}, "phasecont.Trajectory");
            testCase.verifyEqual(string(cellfun(@(c) c.Type, S.Items(2:3))), ["EP" "LC"]);
        end

        function aSessionRoundTripKeepsTheBranchesAndTheDiagram(testCase)
            st = testCase.runTwoBranches();
            file = fullfile(testCase.Temp, "round.pcsession.json");
            st.saveSession(file);
            before = testCase.diagramData(st);
            testCase.assertNotEmpty(before);

            st2 = testCase.makeStudio();
            st2.openSession(file);
            r2 = st2.Runner;
            testCase.verifyClass(r2, "phasecont.app.RunPanel");
            testCase.assertNumElements(r2.Branches, 2);
            for k = 1:2
                testCase.sameBranch(r2.Branches{k}, st.Runner.Branches{k});
            end
            testCase.verifyNumElements(st2.Plane.Items, 1);
            testCase.verifyTrue(isequal(st2.Plane.Params, st.Plane.Params));
            after = testCase.diagramData(st2);
            testCase.assertEqual(numel(after), numel(before));
            for k = 1:numel(before)
                testCase.verifyEqual(after(k).Tag, before(k).Tag);
                testCase.verifyTrue(isequaln(after(k).X, before(k).X), "x of line " + k);
                testCase.verifyTrue(isequaln(after(k).Y, before(k).Y), "y of line " + k);
            end
            testCase.verifyFalse(st2.Busy);
            testCase.verifyEqual(r2.Model, st2.Model);
        end

        function aStateWithoutAnInitialValueSurvivesTheStudio(testCase)
            % z is not plotted and has no value. The plane saves its own
            % settings into the same "app" object of the file.
            m = phasecont.Model.fromEquationsOpen( ...
                ["x' = -y"; "y' = x"; "z' = -z"], Init = struct(x = 1, y = 0));
            testCase.addTeardown(@() delete(m));
            st = testCase.makeStudio(Model = m);
            st.Plane.setCoordinates("polar");
            file = fullfile(testCase.Temp, "open.pcsession.json");
            st.saveSession(file);
            st2 = testCase.makeStudio();
            st2.openSession(file);
            testCase.verifyEqual(st2.Model.Init, [1; 0; NaN]);
            testCase.verifyEqual(st2.Plane.Slice, [1; 0; NaN]);
            testCase.verifyEqual(st2.Plane.Coordinates, "polar");
        end

        function savingAndOpeningAgainKeepsTheCount(testCase)
            st = testCase.runTwoBranches();
            f1 = fullfile(testCase.Temp, "one.pcsession.json");
            f2 = fullfile(testCase.Temp, "two.pcsession.json");
            st.saveSession(f1);
            st2 = testCase.makeStudio();
            st2.openSession(f1);
            st2.saveSession(f2);
            st3 = testCase.makeStudio();
            st3.openSession(f2);
            testCase.verifyNumElements(st3.Runner.Branches, 2);
            testCase.verifyNumElements(st3.Plane.Items, 1);
            % Opening into a window that has a run panel replaces its branches.
            st3.openSession(f1);
            testCase.verifyNumElements(st3.Runner.Branches, 2);
            testCase.verifyNumElements(st3.Plane.Items, 1);
            testCase.sameBranch(st3.Runner.Branches{2}, st.Runner.Branches{2});
        end

        function aSessionOpenedByTheCommandHasItsBranches(testCase)
            st = testCase.runTwoBranches();
            file = fullfile(testCase.Temp, "cmd.pcsession.json");
            st.saveSession(file);
            pp = phasecont.app.PhasePlane(file, Visible = "off");
            testCase.addTeardown(@() delete(pp));
            testCase.verifyNumElements(pp.Items, 1);
            testCase.verifyTrue(contains(pp.Status, "2 branches"));
            % The plane saves them again.
            again = fullfile(testCase.Temp, "cmd2.pcsession.json");
            pp.saveSession(again);
            S = phasecont.Session.load(again);
            testCase.addTeardown(@() delete(S.Model));
            testCase.verifyNumElements(S.Items, 3);
        end

        function clearingTheDiagramLeavesThemOutOfTheSession(testCase)
            st = testCase.runTwoBranches();
            st.Runner.clearDiagram();
            file = fullfile(testCase.Temp, "cleared.pcsession.json");
            st.saveSession(file);
            S = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(S.Model));
            testCase.verifyNumElements(S.Items, 1);
        end

        function aLoadedBranchPointStartsNoSwitch(testCase)
            st = testCase.runTwoBranches();
            file = fullfile(testCase.Temp, "pick.pcsession.json");
            st.saveSession(file);
            st2 = testCase.makeStudio();
            st2.openSession(file);
            r = st2.Runner;
            % A point of a loaded EP branch can still be the seed of a new run.
            sp = r.Branches{1}.Specials;
            k = find(string({sp.Label}) == "H", 1);
            r.pickSpecial(1, k);
            testCase.verifyEqual(r.Type, "LC");
            testCase.verifyEqual(r.Seed.Label, "H");
        end

        function openingIsRefusedWhileARunGoes(testCase)
            st = testCase.runTwoBranches();
            file = fullfile(testCase.Temp, "busy.pcsession.json");
            st.saveSession(file);
            r = st.Runner;
            st.Plane.selectPoint(1);
            r.setBounds([-1e6 1e6]);
            r.setMore("Hmax = 0.001, H0 = 0.001");
            r.setSteps(5000000);
            % No step of the timer: one could end the run before the open.
            r.FirstTick = 1000;
            r.start();
            testCase.addTeardown(@() r.cancel());
            testCase.verifyError(@() st.openSession(file), "phasecont:app:busy");
            r.cancel();
            testCase.verifyTrue(r.waitRun(60));
        end

        function replayRunsTheStoredRunsAgain(testCase)
            st = testCase.runTwoBranches();
            file = fullfile(testCase.Temp, "replay.pcsession.json");
            st.saveSession(file);
            res = st.replaySession(file);
            testCase.verifyNumElements(res, 3);
            testCase.verifyTrue(all([res.Pass]));
            testCase.verifyTrue(contains(st.Status, "3 runs"));
            testCase.verifyTrue(contains(st.Status, "3 passed"));
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-tool-replay").Enable), "on");
        end

        function theToolbarButtonsFollowThePlane(testCase)
            st = testCase.makeStudio();
            for t = ["open" "save-session" "replay"]
                b = findobj(st.Figure, "Tag", "pc-tool-" + t);
                testCase.verifyNotEmpty(b.ButtonPushedFcn, t);
            end
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-tool-replay").Enable), "off");
            st.openModel(testCase.morrisLecar());
            testCase.verifyEqual(string(findobj(st.Figure, "Tag", "pc-tool-replay").Enable), "on");
        end
    end
end
