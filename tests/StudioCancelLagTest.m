classdef StudioCancelLagTest < matlab.unittest.TestCase
    % Tests that the Studio stays responsive while a very fast run goes:
    % each timer tick takes a short time, so a click on Cancel lands soon,
    % and the run keeps the points computed before the cancel. The windows
    % are hidden and the real timer drives the run.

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

    methods (Test)
        function aRunWithAPullBudgetGivesTheSameBranchAsTheBlockingCall(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
            eq = phasecont.equilibrium(m, [-60 0], Params = struct(I = 0, phi = 0.04));
            args = {"Free", "I", "Bounds", [0 150], "MaxSteps", 120000, "Hmax", 0.002, "H0", 0.002};
            solo = phasecont.continuation(m, eq, args{:});
            r = phasecont.Run.continuation(m, eq, args{:});
            testCase.addTeardown(@() delete(r));
            r.PullBudget = 0;
            idxFcn = @(n) phasecont.app.RunPanel.strideIndex(n, 100);
            seen = false;
            t0 = tic;
            while ~r.isDone() && toc(t0) < 60
                full = r.curve("norm");
                part = r.liveCurve("norm", idxFcn);
                if ~isempty(full) && ~isempty(full(1).X)
                    k = idxFcn(numel(full(1).X));
                    testCase.verifyEqual(part(1).X, full(1).X(k));
                    testCase.verifyEqual(part(1).Y, full(1).Y(k));
                    seen = true;
                end
                pause(0.005);
            end
            testCase.verifyTrue(seen);
            br = r.result();
            % More rows than two pieces of the copy (RunRows.Piece, 25000),
            % so the sampled curve crossed the joins between pieces.
            testCase.verifyGreaterThan(numel(br.Alpha), 2 * 25000);
            testCase.verifyEqual(br.Alpha, solo.Alpha);
            testCase.verifyEqual(br.Stop, solo.Stop);
            testCase.verifyEqual(br.U, solo.U);
        end

        function theTicksOfALongRunStayShort(testCase)
            % A run of a million points that ends by itself (MaxSteps), so
            % no cancel can race it. Before the fix every tick joined all
            % the rows copied so far, so its cost grew with the run (a
            % median of 54 ms near a million points on the developer
            % machine, against 19 ms now). The ticks go on while the copy
            % catches up after the engine stops, and only the last one
            % builds the Branch, in proportion to its points.
            st = testCase.fastRunStudio();
            r = st.Runner;
            cap = 1000000;
            r.setSteps(cap);
            r.start();
            testCase.assertTrue(r.waitRun(300));
            br = r.Branches{end};
            testCase.verifyEqual(br.Stop, "MaxSteps");
            testCase.verifyEqual(numel(br.Alpha), cap + 1);
            ticks = r.TickLog(1:end-1);
            testCase.assertGreaterThanOrEqual(numel(ticks), 5);
            recent = ticks(end-4:end);
            % The median of the last five ticks before the end, not the
            % maximum, so one stall of a busy runner does not fail the
            % test; 0.2 s is ten times the median on the developer machine.
            testCase.verifyLessThan(median(recent), 0.2, "ticks: " + mat2str(recent, 3));
            testCase.verifyLessThan(max(ticks), 2, "longest tick");
        end

        function aCancelRightAfterStartKeepsThePoints(testCase)
            % Cancel at once, so a stall of a fresh window cannot let the
            % run reach its cap first (CI run 50751292802).
            st = testCase.fastRunStudio();
            r = st.Runner;
            cap = 5000000;
            r.setSteps(cap);
            r.start();
            r.cancel();
            testCase.verifyTrue(r.waitRun(60));
            br = r.Branches{end};
            testCase.verifyEqual(br.Stop, "Cancelled");
            testCase.verifyGreaterThan(numel(br.Alpha), 0);
            testCase.verifyLessThan(numel(br.Alpha), cap);
        end
    end

    methods
        function st = fastRunStudio(testCase)
            % A Studio with a fast EP run of the Morris-Lecar model set up
            % (about 400000 points a second on the developer machine).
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
        end
    end
end
