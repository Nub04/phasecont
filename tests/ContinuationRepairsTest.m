classdef ContinuationRepairsTest < matlab.unittest.TestCase
    % continuation warns when a branch ends early or carries engine warnings,
    % accepts a start from a rebuilt model of the same text, one-sided Bounds
    % and a Type in lower case, and refuses MaxStep with a hint.

    properties (Constant)
        Check = "phasecont:continuation:checkBranch"
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods
        function m = model(testCase, eqs, varargin)
            m = phasecont.Model.fromEquations(eqs, varargin{:});
            testCase.addTeardown(@() delete(m));
        end

        function m = fold(testCase)
            m = testCase.model("x' = a + x^2", Params = struct(a = -1), ...
                Init = struct(x = -1));
        end

        function m = brus(testCase, b)
            if nargin < 2
                b = "b";
            end
            m = testCase.model(["x' = a - (b + 1)*x + x^2*y" "y' = " + b + "*x - x^2*y"], ...
                Params = struct(a = 1, b = 1.5), Init = struct(x = 1, y = 1.5));
        end

        function [m, h] = hopf(testCase)
            m = testCase.brus();
            br = phasecont.continuation(m, [1 1.5], Free = "b", Bounds = [0.5 3]);
            h = br.points("H");
        end

        function [br, id, msg] = runQuietly(~, f)
            % Run f with the warning kept off the screen and report it.
            old = warning("off", ContinuationRepairsTest.Check);
            restore = onCleanup(@() warning(old));
            lastwarn("");
            br = f();
            [msg, id] = lastwarn;
            msg = string(msg);
            id = string(id);
        end

        function verifySame(testCase, a, b)
            testCase.verifyEqual(a.Alpha, b.Alpha);
            testCase.verifyEqual(a.U, b.U);
            testCase.verifyEqual(a.Stop, b.Stop);
        end
    end

    methods (Test)
        % ---- the warning --------------------------------------------------

        function aBranchThatEndsWithStepTooSmallWarns(testCase)
            m = testCase.model("x' = sqrt(x) - a", Params = struct(a = 1), ...
                Init = struct(x = 1));
            [br, id, msg] = testCase.runQuietly( ...
                @() phasecont.continuation(m, 1, Free = "a", Direction = -1));
            testCase.verifyEqual(br.Stop, "StepTooSmall");
            testCase.verifyEqual(id, testCase.Check);
            testCase.verifySubstring(msg, "StepTooSmall");
            testCase.verifySubstring(msg, "br.Stop");
        end

        function aBranchThatEndsInAnErrorSaysWhyOnce(testCase)
            % The engine adds "the run stopped: <reason>" to Warnings. The
            % reason stands in the sentence about the stop and is no finding.
            reason = "NaN or infinity in f";
            stopped = "the run stopped: " + reason;
            say = @(w) testCase.runQuietly(@() warned(struct("Stop", "Error", "Warnings", {w})));
            [~, id, msg] = say(stopped);
            testCase.verifyEqual(id, testCase.Check);
            testCase.verifyEqual(msg, "The branch stopped early (br.Stop = ""Error""): " ...
                + reason + ". Look at its last points, or run again with a smaller Hmax.");
            [~, ~, msg] = say(["the matrix is nearly singular"; stopped]);
            testCase.verifyEqual(count(msg, reason), 1);
            testCase.verifyTrue(endsWith(msg, "br.Warnings holds a finding to read " ...
                + "before you use the points: the matrix is nearly singular"));
            [~, ~, msg] = say(strings(0, 1));
            testCase.verifyTrue(contains(msg, "an error ended it."));
        end

        function engineWarningsWarnOncePerCall(testCase)
            [m, h] = testCase.hopf();
            opts = {"Type", "LC", "Free", "b", "NTST", 10, "NCOL", 4, ...
                "MaxSteps", 3, "Direction", -1};
            [br, id, msg] = testCase.runQuietly( ...
                @() phasecont.continuation(m, h(1), opts{:}));
            testCase.assertNotEmpty(br.Warnings);
            testCase.verifyEqual(id, testCase.Check);
            testCase.verifySubstring(msg, "br.Warnings");
            testCase.verifySubstring(msg, br.Warnings(1));
            job = [{m, h(1)} opts];
            quiet = {m, [1 1.5], "Free", "b", "Bounds", [0.5 3]};
            [brs, id, msg] = testCase.runQuietly( ...
                @() phasecont.continuationBatch({job, quiet, job}));
            testCase.verifyNumElements(brs, 3);
            testCase.verifyEqual(id, testCase.Check);
            testCase.verifySubstring(msg, "In 2 of 3 runs (jobs 1, 3)");
        end

        function quietRunsStayQuiet(testCase)
            m = testCase.brus();
            testCase.verifyWarningFree(@() phasecont.continuation(m, [1 1.5], ...
                Free = "b", Bounds = [0.5 3]));
            testCase.verifyWarningFree(@() phasecont.continuation(m, [1 1.5], ...
                Free = "b", MaxSteps = 5));
            % The notice that Lyapunov is not set is not an engine warning.
            d = phasecont.Model.fromSource("par r=1.3,tau=1" + newline + ...
                "x'=r*x*(1-delay(x,tau))" + newline + "done" + newline);
            testCase.addTeardown(@() delete(d));
            eq = phasecont.continuation(d, 1, Free = "r", ...
                Roots = struct(N = 30, ReMin = -0.5), Bounds = [1.2 2.0], ...
                Direction = 1, Hmax = 0.05);
            c = testCase.verifyWarningFree(@() phasecont.continuation(d, ...
                eq.points("H"), Type = "H", Free = ["r" "tau"], ...
                Bounds = [0.5 3], Hmax = 0.05, Direction = 1));
            testCase.verifyNotEmpty(c.Warnings);
            run = phasecont.Run.continuation(m, [1 1.5], Free = "b", Direction = -1, ...
                MaxSteps = 3);
            testCase.verifyWarningFree(@() run.wait());
        end

        % ---- a model built again ------------------------------------------

        function aPointOfARebuiltModelIsAccepted(testCase)
            m = testCase.fold();
            br = phasecont.continuation(m, -1, Free = "a", Bounds = [-5 1]);
            lp = br.points("LP");
            testCase.assertNumElements(lp, 1);
            again = testCase.fold();
            a = phasecont.continuation(again, lp, Free = "a", MaxSteps = 10);
            b = phasecont.continuation(m, lp, Free = "a", MaxSteps = 10);
            testCase.verifySame(a, b);
            % A point that was saved and loaded has its own Model object.
            file = [tempname '.mat'];
            testCase.addTeardown(@() delete(file));
            save(file, "lp");
            l = load(file);
            c = phasecont.continuation(m, l.lp, Free = "a", MaxSteps = 10);
            testCase.verifySame(c, b);
            % Another text is another model.
            other = testCase.model("x' = a + x^2", Params = struct(a = -2), ...
                Init = struct(x = -1));
            testCase.verifyError(@() phasecont.continuation(other, lp, Free = "a"), ...
                "phasecont:model:badStart");
        end

        function aCyclePointOfARebuiltModelIsAccepted(testCase)
            % A HOM run from a cycle branch of the rebuilt model passes the
            % model check; the engine then refuses this orbit, which passes
            % no saddle.
            [m, h] = testCase.hopf();
            lc = phasecont.continuation(m, h(1), Type = "LC", Free = "b", ...
                NTST = 10, NCOL = 4, MaxSteps = 3);
            testCase.verifyError(@() phasecont.continuation(testCase.brus(), lc, ...
                Type = "HOM", Index = 3, Free = ["a" "b"], MaxSteps = 1), ...
                "phasecont:engine:badProblem");
            other = testCase.brus("a");   % another equation
            testCase.verifyError(@() phasecont.continuation(other, lc, ...
                Type = "HOM", Index = 3, Free = ["a" "b"], MaxSteps = 1), ...
                "phasecont:model:badStart");
        end

        % ---- Replay without the phase of a cycle --------------------------

        function aCycleOfAnotherPhaseReplaysAndADamagedOneDoesNot(testCase)
            file = fullfile(fileparts(fileparts(mfilename("fullpath"))), "crates", ...
                "pc-cli", "tests", "fixtures", "brus_lc_win64.pcsession.json");
            r = phasecont.session.replay(file);
            testCase.verifyTrue(r.Pass);
            % The file was written on 64-bit Windows. Another platform can give
            % the cycles with another phase and mesh, and replay then compares
            % the orbits (help phasecont.session.replay).
            if computer("arch") == "win64"
                testCase.verifyEqual(r.Comparison, "values");
            else
                testCase.verifyTrue(any(r.Comparison == ["values" "orbits"]), r.Comparison);
            end
            testCase.verifyTrue(r.LabelsMatch && r.StopMatch);
            if r.Comparison == "values"
                testCase.verifyLessThanOrEqual(r.MaxRelDiff, 1e-8);
            end
            S = phasecont.internal.sessionCodec.readFile(file);
            rec = S.Records{1};
            n = rec.N;
            ncol = rec.Grid(2);
            u = 1 + (1:n*(rec.Grid(1)*ncol + 1));
            other = rec.Points{1};
            mesh = u(end) + 1 + (1:rec.Grid(1) + 1);
            for k = 1:size(other, 2)
                % The same orbits, each started one mesh interval later: the
                % states and the interval widths move together.
                x = reshape(other(u, k), n, []);
                other(u, k) = reshape(x(:, [ncol+1:end, 2:ncol+1]), [], 1);
                widths = diff(other(mesh, k));
                other(mesh, k) = [0; cumsum(widths([2:end 1]))];
            end
            [applies, ok, why] = phasecont.internal.replayOrbits(rec, {other}, ...
                rec.Specials, 1e-8);
            testCase.verifyTrue(applies);
            testCase.verifyTrue(ok, why);
            parts = {1, "parameters and periods"; u(2*40), "orbits"; ...
                size(other, 1) - 6, "multipliers"};
            for k = 1:size(parts, 1)
                bad = other;
                bad(parts{k, 1}, 30) = bad(parts{k, 1}, 30) + 1e-1;
                [~, ok, why] = phasecont.internal.replayOrbits(rec, {bad}, ...
                    rec.Specials, 1e-8);
                testCase.verifyFalse(ok);
                testCase.verifySubstring(why, parts{k, 2});
            end
        end

        function smallQuantitiesAreComparedAtTheirOwnSize(testCase)
            % One state, a cycle in units 1e4 times as large as usual: a
            % parameter or a state changed by half of its size must fail.
            old = 1e-4 * testCase.oneStateRow(0);
            testCase.verifyReplayOrbits(old, 1e-4 * testCase.oneStateRow(0.4), "");
            moved = 1e-4 * testCase.oneStateRow(0.4);
            moved(1) = 1.5 * moved(1);
            testCase.verifyReplayOrbits(old, moved, "parameters and periods");
            bent = 1e-4 * testCase.oneStateRow(0);
            bent(2) = 1.5 * bent(2);
            testCase.verifyReplayOrbits(old, bent, "orbits");
        end

        function aChangedOrbitOfOneStateFails(testCase)
            % The orbit of one state as a curve is only its range, so a
            % point moved inside the range is seen by the mean and the root
            % mean square.
            old = testCase.oneStateRow(0);
            testCase.verifyReplayOrbits(old, testCase.oneStateRow(0.4), "");
            inside = old;
            inside(1 + 6) = -0.5;
            testCase.verifyReplayOrbits(old, inside, "orbits");
            meshed = old;
            meshed(43 + 3) = 0.29;
            testCase.verifyReplayOrbits(old, meshed, "orbits");
        end

        function aStoredValueThatIsNotFiniteDiffers(testCase)
            % A damaged file: a comparison by max passes over a NaN.
            good = testCase.oneStateRow(0);
            for bad = [NaN Inf]
                old = good;
                old(1) = bad;
                testCase.verifyReplayOrbits(old, good, "parameters and periods");
                old = good;
                old(43) = bad;               % the period
                testCase.verifyReplayOrbits(old, good, "parameters and periods");
                testCase.verifyReplayOrbits(old, old, "");
                old = good;
                old(8) = bad;                % a point of the orbit
                testCase.verifyReplayOrbits(old, good, "orbits");
                testCase.verifyReplayOrbits(good, old, "orbits");
                old = good;
                old(2:42) = bad;
                testCase.verifyReplayOrbits(old, good, "orbits");
                testCase.verifyReplayOrbits(good, old, "orbits");
                old = good;
                old(end-3) = bad;            % the multiplier
                testCase.verifyReplayOrbits(old, good, "multipliers");
                testCase.verifyReplayOrbits(good, old, "multipliers");
                testCase.verifyReplayOrbits(old, old, "");
            end
        end

        function delayCyclesWithoutMultipliersAreComparedByTheirOrbits(testCase)
            % Rows [alpha, u, T, h, iters, trivial_error] of a delay cycle of
            % one state on 3 intervals of 2, stored without Floquet.
            row = [0.5; cos(2*pi*(0:6)/6).'; 6.5; 0.01; 3; NaN];
            rec = struct("Json", '{"kind":"LC","state":"done","branches":[]}', "Grid", [3 2], "N", 1, ...
                "Points", {{row}}, "Specials", {{zeros(12, 0)}});
            none = {zeros(12, 0)};
            other = row;
            other(11) = 7;                  % another number of iterations
            [applies, ok, why] = phasecont.internal.replayOrbits(rec, {other}, none, 1e-8);
            testCase.verifyTrue(applies);
            testCase.verifyTrue(ok, why);
            other(1) = 0.6;
            [~, ok, why] = phasecont.internal.replayOrbits(rec, {other}, none, 1e-8);
            testCase.verifyFalse(ok);
            testCase.verifySubstring(why, "parameters and periods");
        end

        % ---- Bounds, Type, MaxStep ----------------------------------------

        function oneSidedBoundsAreAccepted(testCase)
            m = testCase.brus();
            a = phasecont.continuation(m, [1 1.5], Free = "b", Bounds = [-Inf 2.5]);
            testCase.verifyEqual(a.Stop, "Bounds");
            testCase.verifyEqual(a.Alpha(end), 2.5);
            b = phasecont.continuation(m, [1 1.5], Free = "b", Direction = -1, ...
                Bounds = [0.75 Inf]);
            testCase.verifyEqual(b.Stop, "Bounds");
            testCase.verifyEqual(b.Alpha(end), 0.75);
            c = phasecont.continuation(m, [1 1.5], Free = "b", MaxSteps = 20, ...
                Bounds = [-Inf Inf]);
            d = phasecont.continuation(m, [1 1.5], Free = "b", MaxSteps = 20);
            testCase.verifySame(c, d);
            for bad = {[1 -Inf], [Inf Inf], [NaN 1], [-Inf -Inf]}
                testCase.verifyError(@() phasecont.continuation(m, [1 1.5], ...
                    Free = "b", Bounds = bad{1}), "phasecont:model:badOption");
            end
        end

        function aTypeInLowerCaseIsAccepted(testCase)
            m = testCase.fold();
            br = phasecont.continuation(m, -1, Free = "a", Bounds = [-5 1], ...
                Type = "ep");
            testCase.verifyEqual(br.Type, "EP");
        end

        function maxStepIsRefusedWithAHint(testCase)
            m = testCase.brus();
            calls = {@() phasecont.continuation(m, [1 1.5], Free = "b", MaxStep = 10)
                @() phasecont.continuation(m, [1 1.5], Free = "b", MaxStep = 0.05)
                @() phasecont.continuationBatch({{m, [1 1.5], "Free", "b", "MaxStep", 1}})
                @() phasecont.Run.continuation(m, [1 1.5], Free = "b", MaxStep = 1)};
            for k = 1:numel(calls)
                msg = "no error";
                id = "";
                try
                    calls{k}();
                catch err
                    msg = string(err.message);
                    id = string(err.identifier);
                end
                testCase.verifyEqual(id, "phasecont:model:badOption", msg);
                testCase.verifySubstring(msg, "Hmax");
                testCase.verifySubstring(msg, "MaxSteps");
            end
            br = phasecont.continuation(m, [1 1.5], Free = "b", MaxSteps = 3);
            testCase.verifyEqual(br.Stop, "MaxSteps");
        end
    end

    methods (Access = private)
        function row = oneStateRow(~, phase)
            % A stored LC row of one state on 10 intervals of 4: p, the
            % orbit cos, T, the mesh, the multiplier and four more values.
            row = [0.5; cos(phase + 2*pi*(0:40).'/40); 6.25; (0:10).'/10; ...
                0.5; 0; 0.01; 2];
        end

        function verifyReplayOrbits(testCase, old, new, part)
            % Compare the row NEW with the stored row OLD; PART is what
            % differs, or "" for a pass. The size of each value is that of
            % OLD, so the two parameters 1e-4 apart keep their scale.
            rec = struct("Json", '{"state":"done","kind":"LC","branches":[]}', ...
                "N", 1, "Grid", [10 4], ...
                "Points", {{old}}, "Specials", {{zeros(numel(old), 0)}});
            [applies, ok, why] = phasecont.internal.replayOrbits(rec, {new}, ...
                rec.Specials, 1e-8);
            testCase.verifyTrue(applies);
            testCase.verifyEqual(ok, part == "", why);
            if part ~= ""
                testCase.verifySubstring(why, part);
            end
        end
    end
end

function br = warned(br)
phasecont.internal.warnEnd({br}, false);
end
