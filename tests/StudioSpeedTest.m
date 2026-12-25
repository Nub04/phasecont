classdef StudioSpeedTest < matlab.unittest.TestCase
    % Tests what the window must not do twice: read a session file again,
    % classify an equilibrium again, or draw the diagram again for a seed
    % that changes nothing on it. No test has a time limit; the profiler
    % counts the calls. The windows are hidden.

    properties (Constant)
        % Equilibria where sin(x) = -0.1 y and sin(y) = 0.1 x, many of them
        % in the window.
        Grid = "par a=0.1" + newline + "x'=sin(x)+a*y" + newline + "y'=sin(y)-a*x" + newline + ...
            "@ xlo=-10,xhi=10,ylo=-10,yhi=10" + newline + "init x=1,y=1" + newline + "done" + newline
    end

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
        function [st, p] = open(testCase, m)
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function m = morrisLecar(~)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model(fullfile(root, "toolbox", "examples", "morris_lecar.ode"));
        end

        function [st, p, r] = diagram(testCase)
            % The equilibrium branch of Morris-Lecar in I, both ways.
            [st, p] = testCase.open(testCase.morrisLecar());
            r = st.Runner;
            p.setParameter("I", 0);
            p.selectPoint(1);
            for d = [1 -1]
                r.setBounds([0 150]);
                r.setDirection(d);
                r.setSteps(400);
                r.setMore("Hmax = 2, H0 = 0.5");
                r.start();
                testCase.assertTrue(r.waitRun(60));
            end
            testCase.assertNotEmpty(r.Branches);
            drawnow;
            % A hidden window lays the diagram out only after it changed:
            % drawn once more, its labels are placed for the size it has.
            r.setYAxis(r.YAxis);
            drawnow;
            r.setYAxis(r.YAxis);
            drawnow;
        end

        function h = tagged(~, st, tag)
            h = findobj(st.Figure, "Tag", tag);
        end

        function s = picture(~, st)
            % The lines and texts of the diagram, as data, in their order.
            ax = ancestor(findobj(st.Figure, "Tag", "pc-diagram-stable"), "axes");
            if iscell(ax), ax = ax{1}; end
            all = findobj(ax, "-regexp", "Tag", "^pc-diagram-");
            s = cell(numel(all), 1);
            for k = 1:numel(all)
                o = all(k);
                if isprop(o, "XData")
                    s{k} = {string(o.Tag), o.XData, o.YData};
                elseif isprop(o, "String")
                    s{k} = {string(o.Tag), string(o.String), o.Position, ...
                        string(o.HorizontalAlignment), string(o.VerticalAlignment)};
                else
                    s{k} = {string(o.Tag), o.Value};
                end
            end
        end
    end

    methods (Static)
        function n = calls(action, name)
            % How often the function whose profiler name ends with NAME runs
            % during ACTION.
            profile("off");
            profile("clear");
            profile("on");
            stop = onCleanup(@() profile("off"));
            action();
            profile("off");
            info = profile("info");
            names = string({info.FunctionTable.FunctionName});
            n = sum([info.FunctionTable(endsWith(names, name)).NumCalls]);
        end
    end

    methods (Test)
        function aSessionFileIsReadOnceForTheSettings(testCase)
            [st, p] = testCase.open(testCase.morrisLecar());
            p.addTrajectory(-20, 0.1);
            p.setT(120);
            file = fullfile(testCase.Temp, "once.pcsession.json");
            p.saveSession(file);
            p.setT(50);
            n = testCase.calls(@() st.openSession(file), "sessionCodec.readApp");
            testCase.verifyEqual(n, 1);
            testCase.verifyEqual(string(testCase.tagged(st, "pc-t-field").Value), "120");
        end

        function eachPointIsClassifiedOnce(testCase)
            [st, p] = testCase.open(phasecont.Model.fromSource(testCase.Grid));
            n = testCase.calls(@() p.editParameter("a", 0.11), "Point.classify");
            points = size(testCase.tagged(st, "pc-auto-table").Data, 1);
            testCase.assertGreaterThan(points, 10);
            testCase.verifyEqual(n, points);
        end

        function aSeedPickKeepsTheDrawnBranches(testCase)
            [st, p, r] = testCase.diagram();
            was = testCase.tagged(st, "pc-diagram-stable");
            testCase.assertNotEmpty(was);
            p.selectPoint(1);
            drawnow;
            testCase.verifyNotEmpty(r.Seed);
            testCase.verifyTrue(all(isvalid(was)), "the branches were drawn again");
            testCase.verifyEmpty(testCase.tagged(st, "pc-diagram-seed"));
            kept = testCase.picture(st);
            ax = ancestor(was(1), "axes");
            order = ax.ColorOrderIndex;
            r.setYAxis(r.YAxis);
            drawnow;
            testCase.verifyEqual(kept, testCase.picture(st), "the kept picture is not a fresh one");
            testCase.verifyEqual(order, ax.ColorOrderIndex);
        end

        function theRingGoesWhenAnotherSeedIsPicked(testCase)
            [st, p, r] = testCase.diagram();
            k = find(string({r.Branches{1}.Specials.Label}) == "H", 1);
            testCase.assertNotEmpty(k, "the branch has a Hopf point");
            r.pickSpecial(1, k);
            drawnow;
            testCase.assertNumElements(testCase.tagged(st, "pc-diagram-seed"), 1);
            p.selectPoint(1);
            drawnow;
            testCase.verifyEmpty(testCase.tagged(st, "pc-diagram-seed"));
            after = testCase.picture(st);
            r.setYAxis(r.YAxis);
            drawnow;
            testCase.verifyEqual(after, testCase.picture(st));
        end

        function aSeedPickTakesAZoomBackAsBefore(testCase)
            [st, p] = testCase.diagram();
            ax = ancestor(testCase.tagged(st, "pc-diagram-stable"), "axes");
            if iscell(ax), ax = ax{1}; end
            full = [ax.XLim ax.YLim];
            ax.XLim = [20 90];
            p.selectPoint(1);
            drawnow;
            testCase.verifyEqual([ax.XLim ax.YLim], full);
        end
    end
end
