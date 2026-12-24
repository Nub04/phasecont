classdef ScriptWarningsTest < matlab.unittest.TestCase
    % What a script is told: the warnings of continuation and
    % continuationBatch, and Backend = "auto" going past a device that cannot
    % compile the model. No test needs a GPU: the device list and the failures
    % come from a test version of phasecont.internal.ensembleHook.

    properties (Constant)
        NotHopf = "phasecont:continuation:notHopf"
        Outside = "phasecont:continuation:startOutsideBounds"
        Skipped = "phasecont:ensemble:gpuSkipped"
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests", "hook-fixtures")));
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (TestMethodTeardown)
        function clearHook(~)
            phasecont.internal.ensembleHook([]);
        end
    end

    methods
        function [m, eq] = brusselator(testCase)
            % Hopf point at b = 1 + a^2 = 2.
            m = phasecont.Model.fromEquations( ...
                ["x' = a - (b + 1)*x + x^2*y" "y' = b*x - x^2*y"], ...
                Params = struct(a = 1, b = 1.5), Init = struct(x = 1, y = 1.5));
            testCase.addTeardown(@() delete(m));
            eq = phasecont.equilibrium(m, [1 1.5]);
        end

        function m = decay(testCase)
            m = phasecont.Model.fromEquations("x' = -x", Init = struct(x = 1));
            testCase.addTeardown(@() delete(m));
        end

        function log = fakeDevices(~, backends, fail, onMac)
            % Installs a device list with one device of every name in
            % BACKENDS (Metal runs single precision only). FAIL has one
            % field per device that fails, "cuda0" for device 0 of CUDA,
            % whose value is {WHEN, ID, TEXT} with WHEN "start" or "poll".
            % A CPU job that does not fail runs in the engine. LOG collects
            % the devices that were tried, in order. ONMAC picks the order of
            % "auto" (default false), so the test does not depend on the host.
            if nargin < 4
                onMac = false;
            end
            backends = backends(:);
            index = zeros(numel(backends), 1);
            for k = 1:numel(backends)
                index(k) = nnz(backends(1:k-1) == backends(k));
            end
            devices = table(backends, index, "fake " + backends + " " + index, ...
                true(numel(backends), 1), backends ~= "metal", ...
                VariableNames = ["Backend" "Index" "Name" "Fp32" "Fp64"]);
            log = containers.Map("KeyType", "double", "ValueType", "char");
            phasecont.internal.ensembleHook(struct("Devices", devices, ...
                "Order", phasecont.internal.autoBackendOrder(onMac), ...
                "Start", @(m, job, x0, p) startFake(fail, log, m, job, x0, p)));
        end

        function r = runAuto(~, m, varargin)
            r = phasecont.ensemble(m, [1 2], [], [0 1], "Precision", "double", ...
                "Dt", 0.1, varargin{:});
        end
    end

    methods (Test)
        % ---- continuation ----

        function aCycleRunAwayFromAHopfPointWarns(testCase)
            m = testCase.brusselator();
            args = {"Type", "LC", "Free", "b", "NTST", 10, "NCOL", 3, ...
                "Params", struct("b", 2.01), "MaxSteps", 2};
            % The engine's text is read by the toolbox, so this run fails the
            % test when the engine words it differently.
            br = testCase.verifyWarning( ...
                @() phasecont.continuation(m, [1 2.01], args{:}), testCase.NotHopf);
            testCase.verifyTrue(any(contains(br.Warnings, "not a Hopf point")));
            w = warning("off", testCase.NotHopf);
            restore = onCleanup(@() warning(w));
            lastwarn("");
            [~] = evalc("phasecont.continuation(m, [1 2.01], args{:});");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), testCase.NotHopf);
            % The pair of the start is (b - 2)/2 +- i.
            testCase.verifySubstring(msg, "0.005");
            testCase.verifySubstring(msg, "another point");
            testCase.verifySubstring(msg, "br.points(""H"")");
        end

        function aCycleRunFromAHopfPointDoesNotWarn(testCase)
            [m, eq] = testCase.brusselator();
            ep = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3]);
            h = ep.points("H");
            testCase.verifyWarningFree(@() phasecont.continuation(m, h(1), ...
                Type = "LC", Free = "b", NTST = 10, NCOL = 3, MaxSteps = 2));
        end

        function aStartOutsideBoundsWarns(testCase)
            [m, eq] = testCase.brusselator();
            br = testCase.verifyWarning(@() phasecont.continuation(m, eq, ...
                Free = "b", Bounds = [2 3]), testCase.Outside);
            testCase.verifyEqual(br.Stop, "Bounds");
            testCase.verifyEqual(br.Alpha, 1.5);
            testCase.verifyEmpty(br.Warnings);
            lastwarn("");
            [~] = evalc("phasecont.continuation(m, eq, Free = ""b"", Bounds = [2 3]);");
            testCase.verifyEqual(string(lastwarn), ...
                "The start lies outside Bounds: the first point has b = 1.5, outside " + ...
                "[2 3], so the branch has one point. Change Bounds or the start.");
        end

        function integerBoundsDoNotRoundTheStart(testCase)
            [m, eq] = testCase.brusselator();
            lastwarn("");
            [~] = evalc("phasecont.continuation(m, eq, Free = ""b"", Bounds = int32([2 3]));");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), testCase.Outside);
            testCase.verifySubstring(msg, "b = 1.5, outside [2 3]");
        end

        function aCurveNamesItsSecondParameter(testCase)
            [m, eq] = testCase.brusselator();
            ep = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3]);
            h = ep.points("H");
            lastwarn("");
            [~] = evalc("br = phasecont.continuation(m, h(1), Type = ""H"", " + ...
                "Free = [""a"" ""b""], Bounds = [3 4]);");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), testCase.Outside);
            testCase.verifySubstring(msg, "b = 2");
            testCase.verifySubstring(msg, "[3 4]");
        end

        function aStartOnABoundDoesNotWarn(testCase)
            % The run leaves the bounds at once, which gives one point too.
            [m, eq] = testCase.brusselator();
            br = testCase.verifyWarningFree(@() phasecont.continuation(m, eq, ...
                Free = "b", Bounds = [1.5 3], Direction = -1));
            testCase.verifyEqual(br.Stop, "Bounds");
            testCase.verifyEqual(br.Alpha, 1.5);
        end

        function aStartInsideBoundsDoesNotWarn(testCase)
            % The first orbit from the Hopf point at b = 2 has b above the
            % upper bound, so the branch has one point. The start itself
            % lies inside, so it is not reported.
            [m, eq] = testCase.brusselator();
            ep = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3]);
            h = ep.points("H");
            hi = h(1).P(2) + 1e-9;
            br = testCase.verifyWarningFree(@() phasecont.continuation(m, h(1), ...
                Type = "LC", Free = "b", NTST = 10, NCOL = 3, Bounds = [1 hi]));
            testCase.verifyEqual(br.Stop, "Bounds");
            testCase.assertSize(br.Alpha, [1 1]);
            testCase.verifyGreaterThan(br.Alpha, hi);
        end

        function aStartJustOutsideShowsTheDifference(testCase)
            % The start b = 1.5 is one rounding step below the lower bound.
            [m, eq] = testCase.brusselator();
            lastwarn("");
            [~] = evalc("phasecont.continuation(m, eq, Free = ""b"", Bounds = [1.5+eps(1.5) 3]);");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), testCase.Outside);
            testCase.verifySubstring(msg, "[1.5000000000000002 3]");
        end

        function aBatchWarnsOnceForEachKind(testCase)
            [m, eq] = testCase.brusselator();
            out = {m, eq, "Free", "b", "Bounds", [2 3]};
            fine = {m, eq, "Free", "b", "Bounds", [0.5 3], "MaxSteps", 2};
            off = {m, [1 2.01], "Type", "LC", "Free", "b", "NTST", 10, ...
                "NCOL", 3, "Params", struct("b", 2.01), "MaxSteps", 2};
            jobs = {out; fine; out; off};
            text = squash(evalc("brs = phasecont.continuationBatch(jobs);"));
            testCase.verifyEqual(count(text, "lies outside Bounds"), 1);
            testCase.verifyEqual(count(text, "not a Hopf point"), 1);
            testCase.verifySubstring(text, "2 of 4 runs (jobs 1, 3)");
            testCase.verifySubstring(text, "1 of 4 runs (job 4)");
            testCase.verifyEqual(brs{1}.Stop, "Bounds");
            testCase.verifyEqual(brs{3}.Stop, "Bounds");
            testCase.verifyWarning(@() phasecont.continuationBatch(jobs), testCase.Outside);
            testCase.verifyWarning(@() phasecont.continuationBatch(jobs), testCase.NotHopf);
        end

        function aRunObjectDoesNotWarn(testCase)
            % The Studio starts its runs through phasecont.Run and shows
            % Branch.Warnings on its status line.
            [m, eq] = testCase.brusselator();
            lastwarn("");
            r = phasecont.Run.continuation(m, eq, Free = "b", Bounds = [2 3]);
            br = r.result();
            testCase.verifyEqual(br.Stop, "Bounds");
            r = phasecont.Run.continuation(m, [1 2.01], Type = "LC", Free = "b", ...
                NTST = 10, NCOL = 3, Params = struct("b", 2.01), MaxSteps = 2);
            br = r.result();
            testCase.verifyTrue(any(contains(br.Warnings, "not a Hopf point")));
            testCase.verifyEqual(string(lastwarn), "");
        end

        % ---- Backend = "auto" ----

        function autoGoesPastDevicesThatCannotCompile(testCase)
            m = testCase.decay();
            bad = {"start", "phasecont:engine:gpuCompile", ...
                "GPU compile failed: first line" + newline + "second line"};
            late = {"poll", "phasecont:engine:gpuCompile", "GPU compile failed: late"};
            log = testCase.fakeDevices(["cpu" "opencl" "cuda" "metal" "cpu"], ...
                struct("cuda0", {bad}, "opencl0", {late}));
            text = squash(evalc("r = testCase.runAuto(m);"));
            testCase.verifyEqual(r.Label.Backend, "cpu");
            % Metal runs no double precision, and the CPU comes once, last.
            testCase.verifyEqual(string(values(log)), ["cuda0" "opencl0" "cpu0"]);
            testCase.verifyEqual(count(text, "Warning: Skipped"), 2);
            testCase.verifySubstring(text, "cuda device 0 (fake cuda 0): GPU compile failed: first line");
            testCase.verifyFalse(contains(text, "second line"));
            testCase.verifySubstring(text, "opencl device 0 (fake opencl 0): GPU compile failed: late");
            testCase.verifyWarning(@() testCase.runAuto(m), testCase.Skipped);
        end

        function aSecondDeviceOfABackendIsTried(testCase)
            m = testCase.decay();
            bad = {"start", "phasecont:engine:gpuCompile", "no"};
            log = testCase.fakeDevices(["cuda" "cuda" "cpu"], struct("cuda0", {bad}, "cuda1", {bad}));
            [~] = evalc("r = testCase.runAuto(m);");
            testCase.verifyEqual(r.Label.Backend, "cpu");
            testCase.verifyEqual(string(values(log)), ["cuda0" "cuda1" "cpu0"]);
        end

        function otherErrorsAndNamedBackendsStayErrors(testCase)
            m = testCase.decay();
            compile = {"start", "phasecont:engine:gpuCompile", "no"};
            log = testCase.fakeDevices(["cuda" "cpu"], struct("cuda0", {compile}));
            testCase.verifyError(@() testCase.runAuto(m, "Backend", "cuda"), ...
                "phasecont:engine:gpuCompile");
            testCase.verifyEqual(string(values(log)), "cuda0");
            for kind = ["gpuLaunch" "gpuTimeout"]
                for when = ["start" "poll"]
                    fail = {when, "phasecont:engine:" + kind, "no"};
                    testCase.fakeDevices(["cuda" "cpu"], struct("cuda0", {fail}));
                    testCase.verifyError(@() testCase.runAuto(m), "phasecont:engine:" + kind);
                end
            end
        end

        function theLastErrorIsRaisedWhenNoDeviceIsLeft(testCase)
            m = testCase.decay();
            testCase.fakeDevices(["cuda" "opencl"], struct( ...
                "cuda0", {{"start", "phasecont:engine:gpuCompile", "one"}}, ...
                "opencl0", {{"poll", "phasecont:engine:gpuCompile", "two"}}));
            text = squash(evalc("try, testCase.runAuto(m); catch err, end"));
            testCase.verifyEqual(string(err.identifier), "phasecont:engine:gpuCompile");
            testCase.verifyEqual(string(err.message), "two");
            testCase.verifyEqual(count(text, "Warning: Skipped"), 1);
        end

        function fastMathNeverLeavesCuda(testCase)
            m = testCase.decay();
            compile = {"start", "phasecont:engine:gpuCompile", "no"};
            log = testCase.fakeDevices(["cuda" "opencl" "cpu"], struct("cuda0", {compile}));
            testCase.verifyError(@() testCase.runAuto(m, "FastMath", true), ...
                "phasecont:engine:gpuCompile");
            testCase.verifyEqual(string(values(log)), "cuda0");
        end

        function theMacOrderStartsWithMetal(testCase)
            m = testCase.decay();
            compile = {"start", "phasecont:engine:gpuCompile", "no"};
            log = testCase.fakeDevices(["cpu" "cuda" "opencl" "metal"], ...
                struct("metal0", {compile}, "opencl0", {compile}), true);
            [~] = evalc("r = phasecont.ensemble(m, [1 2], [], [0 1], " + ...
                "Precision = ""single"", Dt = 0.1);");
            testCase.verifyEqual(r.Label.Backend, "cpu");
            testCase.verifyEqual(string(values(log)), ["metal0" "opencl0" "cpu0"]);
        end

        function aRunObjectGoesPastADeviceThatCannotCompile(testCase)
            m = testCase.decay();
            for when = ["start" "poll"]
                fail = {when, "phasecont:engine:gpuCompile", "no"};
                testCase.fakeDevices(["cuda" "cpu"], struct("cuda0", {fail}));
                [~] = evalc("h = phasecont.Run.ensemble(m, [1 2], [], [0 1], " + ...
                    "Precision = ""double"", Dt = 0.1); r = h.result();");
                testCase.verifyEqual(h.State, "done", when);
                testCase.verifyEqual(r.Label.Backend, "cpu", when);
            end
            testCase.verifyWarning(@() phasecont.Run.ensemble(m, [1 2], [], [0 1], ...
                Precision = "double", Dt = 0.1).result(), testCase.Skipped);
        end
    end
end

function text = squash(printed)
% What was printed, as one line, so that a wrapped warning still matches.
text = regexprep(string(printed), "\s+", " ");
end

function ens = startFake(fail, log, m, job, x0, p)
% The Start function of the ensemble hook of fakeDevices.
j = jsondecode(job);
key = string(j.backend) + j.device;
log(log.Count + 1) = char(key);
if ~isfield(fail, key)
    assert(j.backend == "cpu", "the fake %s device cannot run", key);
    ens = phasecont.internal.Ens(m, job, x0, p);
    return
end
f = fail.(key);
err = MException(f{2}, "%s", f{3});
if f{1} == "start"
    throw(err);
end
ens = fixtures.FailingEns(err);
end
