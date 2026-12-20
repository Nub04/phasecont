classdef RunTest < matlab.unittest.TestCase
    % Tests phasecont.Run, the continuation that does not block: the same
    % Branch as phasecont.continuation bit for bit (a branch of equilibria of
    % the Morris-Lecar model in I and the cycles from its Hopf point), the
    % state and progress while it goes, cancel, delete, the diagram rows of
    % curve, and the errors. Every test loads pckern.

    properties
        Source
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            testCase.Source = string(fileread(fullfile(root, "toolbox", "examples", "morris_lecar.ode")));
        end
    end

    methods (TestMethodTeardown)
        function clearHook(~)
            phasecont.internal.prepareOnly(false);
        end
    end

    methods
        function [m, eq] = morrisLecar(testCase)
            m = phasecont.Model.fromSource(testCase.Source);
            testCase.addTeardown(@() delete(m));
            eq = phasecont.equilibrium(m, [-60 0], Params = struct(I = 0, phi = 0.04));
        end

        function sameBranch(testCase, a, b)
            % Every data property of two branches is equal, NaN included.
            testCase.verifyEqual(numel(a), numel(b));
            for k = 1:numel(a)
                for name = string(properties(a(k)))'
                    if any(name == ["Model" "Specials"])
                        continue
                    end
                    testCase.verifyTrue(isequaln(a(k).(name), b(k).(name)), ...
                        "property " + name + " of branch " + k);
                end
                testCase.verifyEqual(numel(a(k).Specials), numel(b(k).Specials));
                for j = 1:numel(a(k).Specials)
                    sa = a(k).Specials(j);
                    sb = b(k).Specials(j);
                    testCase.verifyEqual(sa.Label, sb.Label);
                    testCase.verifyTrue(isequaln(sa.U, sb.U) && isequaln(sa.P, sb.P) ...
                        && isequaln(sa.Eigenvalues, sb.Eigenvalues) ...
                        && isequaln(sa.Index, sb.Index) && isequaln(sa.Data, sb.Data), ...
                        "special " + j);
                end
                testCase.verifyEqual(a(k).Record.Json, b(k).Record.Json);
                testCase.verifyEqual(a(k).Record.Problem, b(k).Record.Problem);
            end
        end

        function waitNoBlock(testCase, r)
            % Polls like a timer does, and counts how often the run was still going.
            n = 0;
            while ~r.isDone()
                n = n + 1;
                pause(0.005);
            end
            testCase.verifyEqual(r.State, "done");
        end
    end

    methods (Test)
        function equilibriumBranchEqualsContinuation(testCase)
            [m, eq] = testCase.morrisLecar();
            args = {"Free", "I", "Bounds", [0 150], "MaxSteps", 400, "Hmax", 2, "H0", 0.5};
            solo = phasecont.continuation(m, eq, args{:});
            r = phasecont.Run.continuation(m, eq, args{:});
            testCase.addTeardown(@() delete(r));
            testCase.verifyClass(r, "phasecont.Run");
            testCase.waitNoBlock(r);
            br = r.result();
            testCase.sameBranch(solo, br);
            testCase.verifyEqual(r.Points, numel(solo.Alpha));
            testCase.verifyEqual(string({br.Specials.Label}), string({solo.Specials.Label}));
            testCase.verifyNotEmpty(br.points("H"));
        end

        function cyclesFromTheHopfPointEqualContinuation(testCase)
            [m, eq] = testCase.morrisLecar();
            ep = phasecont.continuation(m, eq, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            h = ep.points("H");
            testCase.assertNotEmpty(h);
            args = {"Type", "LC", "Free", "I", "NTST", 40, "NCOL", 4, "Bounds", [80 120], ...
                "Hmax", 0.5, "MaxNewton", 15, "MaxSteps", 300};
            solo = phasecont.continuation(m, h(1), args{:});
            r = phasecont.Run.continuation(m, h(1), args{:});
            testCase.addTeardown(@() delete(r));
            br = r.result();
            testCase.sameBranch(solo, br);
            testCase.verifyEqual(br.Type, "LC");
            testCase.verifyNotEmpty(br.points("LPC"));
        end

        function resultWaitsAndCanBeAskedTwice(testCase)
            [m, eq] = testCase.morrisLecar();
            r = phasecont.Run.continuation(m, eq, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            testCase.addTeardown(@() delete(r));
            a = r.result();
            testCase.verifyEqual(r.State, "done");
            b = r.result();
            testCase.verifyEqual(a.Alpha, b.Alpha);
            testCase.verifyEqual(r.EngineId, uint64(0));
        end

        function pollReportsProgressWhileTheRunGoes(testCase)
            [m, eq] = testCase.morrisLecar();
            r = phasecont.Run.continuation(m, eq, Free = "I", Bounds = [-1e6 1e6], ...
                MaxSteps = 5e6, Hmax = 0.001, H0 = 0.001);
            testCase.addTeardown(@() delete(r));
            testCase.verifyEqual(r.State, "running");
            last = 0;
            seen = 0;
            t0 = tic;
            while seen < 3 && toc(t0) < 20
                st = r.poll();
                testCase.verifyEqual(st.State, "running");
                testCase.verifyGreaterThanOrEqual(st.Points, last);
                if st.Points > last
                    seen = seen + 1;
                end
                last = st.Points;
                pause(0.05);
            end
            testCase.verifyGreaterThanOrEqual(seen, 3);
            testCase.verifyGreaterThan(last, 0);
            c = r.curve();
            testCase.verifyEqual(numel(c(1).X), r.Points);
            testCase.verifyEqual(numel(c(1).Y), r.Points);
            r.cancel();
            testCase.verifyTrue(r.wait(20));
        end

        function cancelKeepsThePointsAndFreesTheEngineRun(testCase)
            [m, eq] = testCase.morrisLecar();
            r = phasecont.Run.continuation(m, eq, Free = "I", Bounds = [-1e6 1e6], ...
                MaxSteps = 5e6, Hmax = 0.001, H0 = 0.001);
            testCase.addTeardown(@() delete(r));
            id = r.EngineId;
            testCase.verifyNotEqual(id, uint64(0));
            pause(0.2);
            r.poll();
            r.cancel();
            testCase.verifyTrue(r.wait(20));
            testCase.verifyEqual(r.State, "cancelled");
            br = r.result();
            testCase.verifyEqual(br.Stop, "Cancelled");
            testCase.verifyGreaterThan(numel(br.Alpha), 0);
            testCase.verifyEqual(size(br.U, 1), numel(br.Alpha));
            testCase.verifyEqual(r.EngineId, uint64(0));
            testCase.verifyError(@() phasecont.internal.gateway("run_poll", id), ...
                "phasecont:engine:badHandle");
            r.cancel();
            testCase.verifyEqual(r.State, "cancelled");
        end

        function deletingARunningRunFreesTheEngineRun(testCase)
            [m, eq] = testCase.morrisLecar();
            r = phasecont.Run.continuation(m, eq, Free = "I", Bounds = [-1e6 1e6], ...
                MaxSteps = 5e6, Hmax = 0.001, H0 = 0.001);
            id = r.EngineId;
            pause(0.1);
            delete(r);
            testCase.verifyFalse(isvalid(r));
            testCase.verifyError(@() phasecont.internal.gateway("run_poll", id), ...
                "phasecont:engine:badHandle");
        end

        function curveGivesTheRowsOfADiagram(testCase)
            [m, eq] = testCase.morrisLecar();
            r = phasecont.Run.continuation(m, eq, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            testCase.addTeardown(@() delete(r));
            br = r.result();
            c = r.curve();
            testCase.verifyEqual(c(1).X, br.Alpha);
            testCase.verifyEqual(c(1).Y, br.U(:, 1));
            c = r.curve("w");
            testCase.verifyEqual(c(1).Y, br.U(:, 2));
            c = r.curve(2);
            testCase.verifyEqual(c(1).Y, br.U(:, 2));
            c = r.curve("norm");
            testCase.verifyEqual(c(1).Y, sqrt(sum(br.U .^ 2, 2)), AbsTol = 1e-12);
            testCase.verifyError(@() r.curve("zz"), "phasecont:model:unknownVariable");
        end

        function curveOfACycleBranchIsTheMaximumOverTheOrbit(testCase)
            [m, eq] = testCase.morrisLecar();
            ep = phasecont.continuation(m, eq, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            h = ep.points("H");
            r = phasecont.Run.continuation(m, h(1), Type = "LC", Free = "I", ...
                NTST = 40, NCOL = 4, Bounds = [80 120], Hmax = 0.5, ...
                MaxNewton = 15, MaxSteps = 300);
            testCase.addTeardown(@() delete(r));
            lc = r.result();
            c = r.curve("v");
            cols = 1 + 2 * (0:lc.NTST*lc.NCOL);
            testCase.verifyEqual(c(1).X, lc.Alpha);
            testCase.verifyEqual(c(1).Y, max(lc.U(:, cols), [], 2));
            c = r.curve("norm");
            orbit = reshape(lc.U.', 2, [], size(lc.U, 1));
            testCase.verifyEqual(c(1).Y, max(squeeze(sqrt(sum(orbit .^ 2, 1))), [], 1).', ...
                AbsTol = 1e-12);
        end

        function curveOfACurveIsTheParameterPlane(testCase)
            [m, eq] = testCase.morrisLecar();
            ep = phasecont.continuation(m, eq, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            h = ep.points("H");
            r = phasecont.Run.continuation(m, h(1), Type = "H", Free = ["I" "phi"], ...
                Bounds = [0.01 0.2], MaxSteps = 40);
            testCase.addTeardown(@() delete(r));
            hc = r.result();
            c = r.curve();
            testCase.verifyEqual(c(1).X, hc.Alpha(:, 1));
            testCase.verifyEqual(c(1).Y, hc.Alpha(:, 2));
            testCase.verifyError(@() r.curve("v"), "phasecont:model:badOption");
        end

        function eventsAnnounceNewDataAndTheEnd(testCase)
            [m, eq] = testCase.morrisLecar();
            r = phasecont.Run.continuation(m, eq, Free = "I", Bounds = [0 150], ...
                MaxSteps = 400, Hmax = 2, H0 = 0.5);
            testCase.addTeardown(@() delete(r));
            n = struct(New = 0, Done = 0);
            l1 = addlistener(r, "NewData", @(~, ~) bump("New"));
            l2 = addlistener(r, "Finished", @(~, ~) bump("Done"));
            testCase.addTeardown(@() delete([l1 l2]));
            r.result();
            testCase.verifyGreaterThanOrEqual(n.New, 1);
            testCase.verifyEqual(n.Done, 1);
            r.poll();
            testCase.verifyEqual(n.Done, 1);

            function bump(name)
                n.(name) = n.(name) + 1;
            end
        end

        function plotIsRefused(testCase)
            [m, eq] = testCase.morrisLecar();
            testCase.verifyError(@() phasecont.Run.continuation(m, eq, Free = "I", Plot = true), ...
                "phasecont:run:badOption");
        end

        function optionErrorsAreThoseOfContinuationAndLeaveNoState(testCase)
            [m, eq] = testCase.morrisLecar();
            testCase.verifyError(@() phasecont.Run.continuation(m, eq, Free = "zz"), ...
                "phasecont:model:unknownParameter");
            testCase.verifyError(@() phasecont.Run.continuation(m, eq), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() phasecont.Run.continuation(m, eq, Free = "I", Type = "LC"), ...
                "phasecont:model:badOption");
            testCase.verifyFalse(phasecont.internal.prepareOnly());
            % A blocking call still works.
            br = phasecont.continuation(m, eq, Free = "I", MaxSteps = 3);
            testCase.verifyNotEmpty(br.Alpha);
        end

        function anEngineErrorIsRaisedByThePollAndAgain(testCase)
            m = phasecont.Model.fromSource("par r=1" + newline + "x'=r-x" + newline + ...
                "init x=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            id = "phasecont:engine:badProblem";
            try
                r = phasecont.Run.continuation(m, 1, Type = "LC", Free = "r", NTST = 10, NCOL = 3);
            catch err
                % The engine refused at the start.
                testCase.verifyEqual(string(err.identifier), id);
                return
            end
            testCase.addTeardown(@() delete(r));
            testCase.verifyError(@() r.wait(20), id);
            testCase.verifyEqual(r.State, "failed");
            testCase.verifyError(@() r.poll(), id);
            testCase.verifyError(@() r.result(), id);
            testCase.verifyEqual(r.EngineId, uint64(0));
        end
    end
end
