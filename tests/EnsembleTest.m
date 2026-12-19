classdef EnsembleTest < matlab.unittest.TestCase
    % Tests phasecont.ensemble, EnsembleResult, gpuDevices and gpuSelfTest.
    % The CPU tests run on any machine that has the pckern binary. A GPU
    % test with no device of its backend prints SKIPPED and is filtered.
    % Set PC_REQUIRE_GPU=cuda,opencl (or metal on a Mac) to turn such a skip
    % into a failure, so a green run cannot hide that no GPU ran. Metal has
    % no double type, so its double precision cases are always filtered.

    properties (Constant)
        Rotation = "x'=y" + newline + "y'=-x" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Decay = "par a=1" + newline + "x'=-a*x" + newline + ...
            "init x=1" + newline + "done" + newline
        Blow = "x'=x^2" + newline + "init x=1" + newline + "done" + newline
        TwoPar = "par a=1, b=2" + newline + "x'=-a*x+b" + newline + ...
            "init x=0" + newline + "done" + newline
        % The StackLayout of a run that does not give one.
        DefaultStack = "auto"
    end

    properties (TestParameter)
        GpuBackend = {"cuda", "opencl", "metal"}
        GpuPrecision = {"single", "double"}
        % The GPU backends that run recursive calls (SPEC 8af-5).
        CallBackend = {"cuda", "opencl", "metal"}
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

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function skipUnlessDevice(testCase, backend, precision)
            % Filters the test when the machine has no such device, or
            % fails it when PC_REQUIRE_GPU names the backend.
            if backend == "metal" && precision == "double"
                % The engine refuses double precision on Metal, required or not.
                fprintf("SKIPPED: Metal has no double precision\n");
                testCase.assumeFail("Metal has no double precision");
            end
            devs = phasecont.gpuDevices();
            rows = devs(devs.Backend == backend, :);
            if precision == "double"
                rows = rows(rows.Fp64, :);
            end
            if ~isempty(rows)
                return
            end
            required = strtrim(split(string(getenv("PC_REQUIRE_GPU")), ","));
            if any(required == backend)
                testCase.verifyFail(sprintf( ...
                    "PC_REQUIRE_GPU names %s but no %s device runs %s precision.", ...
                    backend, backend, precision));
                testCase.assumeFail("required device missing");
            end
            fprintf("SKIPPED: no %s device for %s precision\n", backend, precision);
            testCase.assumeFail("no " + backend + " device");
        end
    end

    methods (Test)
        % ---- argument checks: nothing here has a default ----

        function precisionIsRequired(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Dt = 0.01), "phasecont:ensemble:missingPrecision");
        end

        function precisionMustBeSingleOrDouble(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "half", Dt = 0.01), "phasecont:ensemble:badOption");
        end

        function methodIsRequired(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double"), "phasecont:ensemble:missingMethod");
        end

        function bothToleranceValuesAreRequired(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Rtol = 1e-6), ...
                "phasecont:ensemble:missingTolerance");
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Atol = 1e-9), ...
                "phasecont:ensemble:missingTolerance");
        end

        function stepLengthAndToleranceTogetherAreRejected(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Dt = 0.01, Rtol = 1e-6, Atol = 1e-9), ...
                "phasecont:ensemble:ambiguousMethod");
        end

        function hmaxNeedsTolerances(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Dt = 0.01, Hmax = 0.1), ...
                "phasecont:ensemble:badOption");
        end

        function timesMustIncrease(testCase)
            m = testCase.model(testCase.Rotation);
            bad = {[0 0], [1 0], [0 2 1 3], [0 Inf], 5, [0 NaN 1]};
            for k = 1:numel(bad)
                testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], bad{k}, ...
                    Precision = "double", Dt = 0.01), ...
                    "phasecont:ensemble:badOption");
            end
        end

        function startStatesMustMatchTheModel(testCase)
            m = testCase.model(testCase.Rotation);
            for x0 = {zeros(3, 2), [1 NaN; 0 0], [], "ab", 1+2i}
                testCase.verifyError(@() phasecont.ensemble(m, x0{1}, [], [0 1], ...
                    Precision = "double", Dt = 0.01), "phasecont:model:badStart");
            end
        end

        function parametersMustMatchTheModel(testCase)
            m = testCase.model(testCase.Decay);
            x0 = ones(1, 4);
            for p = {ones(2, 4), ones(1, 3), NaN(1, 4), "a"}
                testCase.verifyError(@() phasecont.ensemble(m, x0, p{1}, [0 1], ...
                    Precision = "double", Dt = 0.01), ...
                    "phasecont:model:badParameter");
            end
            testCase.verifyError(@() phasecont.ensemble(m, x0, struct("nope", 1), ...
                [0 1], Precision = "double", Dt = 0.01), ...
                "phasecont:model:unknownParameter");
            r = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(r, [1; 0], 1, [0 1], ...
                Precision = "double", Dt = 0.01), "phasecont:model:badParameter");
        end

        function maxStepsAndBoundsAreChecked(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Dt = 0.01, MaxSteps = 0), ...
                "phasecont:ensemble:badOption");
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Dt = 0.01, MaxSteps = 1.5), ...
                "phasecont:ensemble:badOption");
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Dt = 0.01, Bounds = -1), ...
                "phasecont:ensemble:badOption");
        end

        function boundsAndMaxStepsRefuseWhatIsNotARealNumber(testCase)
            % A logical, a char, a string or a complex number used to be
            % converted to a double (traj D6).
            m = testCase.model(testCase.Rotation);
            go = @(varargin) phasecont.ensemble(m, [1; 0], [], [0 1], ...
                "Precision", "double", "Dt", 0.01, varargin{:});
            testCase.verifyError(@() go("Bounds", true), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("Bounds", 1 + 2i), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("Bounds", "5"), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("Bounds", 'a'), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("MaxSteps", "5"), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("MaxSteps", true), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("MaxSteps", 5 + 1i), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("MaxSteps", 'a'), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("MaxSteps", NaN), "phasecont:ensemble:badOption");
            testCase.verifyError(@() go("Bounds", NaN), "phasecont:ensemble:badOption");
            % Real numbers still go through: a rotation never leaves radius 2.
            r = go("Bounds", 2, "MaxSteps", 1000);
            testCase.verifyClass(r, "phasecont.EnsembleResult");
        end

        function deviceNeedsAnExplicitBackend(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Precision = "double", Dt = 0.01, Device = 0), ...
                "phasecont:ensemble:badOption");
        end

        function toleranceBelowThePrecisionIsAnError(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Backend = "cpu", Precision = "single", Rtol = 1e-8, Atol = 1e-10), ...
                "phasecont:ensemble:toleranceTooTight");
            % The same tolerance is fine in double precision.
            r = phasecont.ensemble(m, [1; 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", Rtol = 1e-8, Atol = 1e-10);
            testCase.verifyEqual(r.Status, "ok");
        end

        function missingDeviceIsAnEngineError(testCase)
            m = testCase.model(testCase.Rotation);
            testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                Backend = "opencl", Device = 99, Precision = "double", Dt = 0.01), ...
                "phasecont:engine:gpuUnavailable");
        end

        % ---- CPU results against closed forms ----

        function rotationMatchesTheExactSolutionInDouble(testCase)
            m = testCase.model(testCase.Rotation);
            x0 = [1 0 0.5; 0 1 -2];
            r = phasecont.ensemble(m, x0, [], [0 1 2.5 4], Backend = "cpu", ...
                Precision = "double", Dt = 1e-3);
            testCase.verifyClass(r, "phasecont.EnsembleResult");
            testCase.verifyEqual(r.Times, [1; 2.5; 4]);
            testCase.verifySize(r.States, [2 3 3]);
            testCase.verifyEqual(r.Members, 3);
            testCase.verifyEqual(r.Status, ["ok"; "ok"; "ok"]);
            t = reshape(r.Times, 1, [], 1);
            a = reshape(x0(1, :), 1, 1, []);
            b = reshape(x0(2, :), 1, 1, []);
            exact = [a .* cos(t) + b .* sin(t); -a .* sin(t) + b .* cos(t)];
            testCase.verifyLessThan(max(abs(r.States - exact), [], "all"), 1e-9);
            testCase.verifyEqual(r.Final, reshape(r.States(:, end, :), 2, 3), ...
                "AbsTol", 0);
            testCase.verifyEqual(r.TReached, [4; 4; 4], "AbsTol", 1e-12);
            % Each of the three segments rounds its step count up, so allow a few.
            testCase.verifyGreaterThanOrEqual(r.Accepted, [4000; 4000; 4000]);
            testCase.verifyLessThanOrEqual(r.Accepted, [4003; 4003; 4003]);
            testCase.verifyEqual(r.Rejected, [0; 0; 0]);
            testCase.verifyEqual(r.Label.Backend, "cpu");
            testCase.verifyEqual(r.Label.Precision, "double");
            testCase.verifyFalse(r.Label.SinglePrecision);
        end

        function adaptiveDecayWithOneRatePerMember(testCase)
            m = testCase.model(testCase.Decay);
            rates = [0.5 1 2 4];
            r = phasecont.ensemble(m, ones(1, 4), rates, [0 3], Backend = "cpu", ...
                Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            testCase.verifySize(r.States, [1 1 4]);
            testCase.verifyEqual(r.P, rates);
            testCase.verifyEqual(r.Final, exp(-3 * rates), ...
                "RelTol", 1e-8, "AbsTol", 1e-10);
            testCase.verifyGreaterThan(min(r.Accepted), 0);
        end

        function aSharedParameterSetIsRepeated(testCase)
            m = testCase.model(testCase.TwoPar);
            r = phasecont.ensemble(m, zeros(1, 3), [2; 4], [0 50], ...
                Backend = "cpu", Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            % A shared set is stored once, np-by-1 (F37).
            testCase.verifyEqual(r.P, [2; 4]);
            testCase.verifyEqual(r.Final, [2 2 2], "AbsTol", 1e-8);
        end

        function aSharedSetIsStoredOnceAndGivesTheSameBits(testCase)
            % F37: P is stored np-by-1 for a shared set and np-by-M for a
            % set per member, and the states are the same bits either way
            % (the engine already took one shared set).
            m = testCase.model(testCase.TwoPar);
            run = @(p) phasecont.ensemble(m, [0 0.5 1 1.5], p, [0 1 2], ...
                Backend = "cpu", Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            bits = @(r) typecast(r.States(:), "uint64");
            shared = run([2; 4]);
            each = run(repmat([2; 4], 1, 4));
            byStruct = run(struct("a", 2, "b", 4));
            testCase.verifySize(shared.P, [2 1]);
            testCase.verifySize(byStruct.P, [2 1]);
            testCase.verifySize(each.P, [2 4]);
            testCase.verifyEqual(each.P, repmat([2; 4], 1, 4));
            testCase.verifyTrue(isequal(bits(shared), bits(each)));
            testCase.verifyTrue(isequal(bits(shared), bits(byStruct)));
            % One member given as np-by-1 is shared too.
            one = phasecont.ensemble(m, 0.5, [2; 4], [0 2], Backend = "cpu", ...
                Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            testCase.verifySize(one.P, [2 1]);
            % refine of a subset of a shared run reruns it with that set, and of a
            % run with a set per member takes the columns of the members.
            f = shared.refine([2 4]);
            testCase.verifySize(f.P, [2 1]);
            testCase.verifyTrue(isequal(bits(f), ...
                typecast(reshape(shared.States(:, :, [2 4]), [], 1), "uint64")));
            sets = [1 2 3; 4 5 6];
            g = phasecont.ensemble(m, zeros(1, 3), sets, [0 1], Backend = "cpu", ...
                Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            h = g.refine([3 1]);
            testCase.verifyEqual(h.P, sets(:, [3 1]));
        end

        function aStructChangesNamedParametersOnly(testCase)
            m = testCase.model(testCase.TwoPar);
            r = phasecont.ensemble(m, zeros(1, 2), struct("b", 6), [0 50], ...
                Backend = "cpu", Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            testCase.verifyEqual(r.P, [1; 6]);
            testCase.verifyEqual(r.Final, [6 6], "AbsTol", 1e-8);
        end

        function emptyParametersUseTheModelValues(testCase)
            m = testCase.model(testCase.TwoPar);
            r = phasecont.ensemble(m, 0, [], [0 50], Backend = "cpu", ...
                Precision = "double", Rtol = 1e-10, Atol = 1e-12);
            testCase.verifyEqual(r.P, [1; 2]);
            testCase.verifyEqual(r.Final, 2, "AbsTol", 1e-8);
        end

        function aRowVectorIsOneMember(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.01);
            testCase.verifyEqual(r.Members, 1);
            testCase.verifyEqual(r.X0, [1; 0]);
        end

        function singlePrecisionIsLabelled(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1; 0], [], [0 5], Backend = "cpu", ...
                Precision = "single", Dt = 0.01);
            testCase.verifyTrue(r.Label.SinglePrecision);
            testCase.verifyEqual(r.Label.Precision, "single");
            testCase.verifyLessThan(abs(r.Final(1) - cos(5)), 1e-3);
        end

        function repeatedRunsAreIdentical(testCase)
            m = testCase.model(testCase.Rotation);
            x0 = [linspace(-1, 1, 40); linspace(2, -2, 40)];
            args = {"Backend", "cpu", "Precision", "double", "Rtol", 1e-8, "Atol", 1e-10};
            a = phasecont.ensemble(m, x0, [], [0 5], args{:});
            b = phasecont.ensemble(m, x0, [], [0 5], args{:});
            c = phasecont.ensemble(m, x0(:, 7:9), [], [0 5], args{:});
            testCase.verifyEqual(a.States, b.States, "AbsTol", 0);
            testCase.verifyEqual(c.States, a.States(:, :, 7:9), "AbsTol", 0);
        end

        % ---- stop reasons ----

        function boundsStopsAMemberWithoutAWarning(testCase)
            m = testCase.model(testCase.Blow);
            testCase.verifyWarningFree(@() phasecont.ensemble(m, [0 1], [], [0 2], ...
                Backend = "cpu", Precision = "double", Rtol = 1e-8, Atol = 1e-10, ...
                Bounds = 1e3));
            r = phasecont.ensemble(m, [0 1], [], [0 2], Backend = "cpu", ...
                Precision = "double", Rtol = 1e-8, Atol = 1e-10, Bounds = 1e3);
            testCase.verifyEqual(r.Status, ["ok"; "bounds"]);
            testCase.verifyEqual(r.StatusCode, uint8([0; 1]));
            testCase.verifyLessThan(r.TReached(2), 1);
            testCase.verifyEqual(r.TReached(1), 2);
        end

        function recursionDepthStopsOneMemberWithAWarning(testCase)
            % s(k) takes k + 1 frames, so k = 2e6 passes the cap of 1,000,000 frames
            % and only that member stops.
            m = testCase.model("par k=3" + newline + ...
                "s(n)=if(n<1)then(0)else(1+s(n-1))" + newline + ...
                "x'=-s(k)*x/k" + newline + "done" + newline);
            launch = @() phasecont.ensemble(m, [1 2], [3 2e6], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.01);
            testCase.verifyWarning(launch, "phasecont:ensemble:memberStopped");
            state = warning("off", "phasecont:ensemble:memberStopped");
            testCase.addTeardown(@() warning(state));
            r = launch();
            testCase.verifyEqual(r.Status, ["ok"; "recursionDepth"]);
            testCase.verifyEqual(r.StatusCode, uint8([0; 6]));
            testCase.verifyEqual(r.TReached, [1; 0]);
            testCase.verifyEqual(r.States(1, end, 1), exp(-1), "RelTol", 1e-8);
        end

        function aGpuBackendRefusesARecursiveModelTheTapeCannotRun(testCase)
            % A GPU kernel is emitted from the tape, which has no erf. The engine
            % refuses before it looks for a device, so the ID is the same on a
            % machine without the GPU.
            m = testCase.model("s(n)=if(n<1)then(0)else(1+s(n-1))" + newline + ...
                "x'=-s(1)*x+erf(x)" + newline + "done" + newline);
            for b = ["cuda", "opencl", "metal"]
                testCase.verifyError(@() phasecont.ensemble(m, 1, [], [0 1], ...
                    Backend = b, Precision = "single", Dt = 0.01), ...
                    "phasecont:engine:model", b);
            end
        end

        function aGpuStopsAMemberPastTheKernelStack(testCase, CallBackend)
            % The GPU kernel holds 4,096 call frames per member: s(4095) takes all
            % of them and s(4096) one more, so only the second member stops.
            testCase.skipUnlessDevice(CallBackend, "single");
            m = testCase.model("par k=3" + newline + ...
                "s(n)=if(n<1)then(0)else(1+s(n-1))" + newline + ...
                "x'=-s(k)*x/k" + newline + "done" + newline);
            launch = @() phasecont.ensemble(m, [1 2], [4095 4096], [0 1], ...
                Backend = CallBackend, Precision = "single", Dt = 0.01);
            testCase.verifyWarning(launch, "phasecont:ensemble:memberStopped");
            state = warning("off", "phasecont:ensemble:memberStopped");
            testCase.addTeardown(@() warning(state));
            r = launch();
            testCase.verifyEqual(r.Status, ["ok"; "recursionDepth"]);
            testCase.verifyEqual(r.StatusCode, uint8([0; 6]));
            testCase.verifyEqual(r.TReached, [1; 0]);
            testCase.verifyEqual(r.States(1, end, 1), exp(-1), "RelTol", 1e-5);
        end

        function maxStepsWarnsAndKeepsTheLastState(testCase)
            m = testCase.model(testCase.Rotation);
            launch = @() phasecont.ensemble(m, [1; 0], [], [0 10], Backend = "cpu", ...
                Precision = "double", Dt = 0.01, MaxSteps = 10);
            testCase.verifyWarning(launch, "phasecont:ensemble:memberStopped");
            state = warning("off", "phasecont:ensemble:memberStopped");
            testCase.addTeardown(@() warning(state));
            r = launch();
            testCase.verifyEqual(r.Status, "maxSteps");
            testCase.verifyEqual(r.TReached, 0.1, "AbsTol", 1e-12);
        end

        % ---- stack layout ----

        function stackLayoutIsLabelledOnTheCpu(testCase)
            % The CPU keeps its call frames in its own memory, so every layout runs
            % as member there and the label says so.
            m = testCase.model("par k=3" + newline + ...
                "s(n)=if(n<1)then(0)else(1+s(n-1))" + newline + ...
                "x'=-s(k)*x/k" + newline + "done" + newline);
            ref = [];
            for s = ["member", "warp", "auto"]
                r = phasecont.ensemble(m, [1 2], [3 5], [0 1], Backend = "cpu", ...
                    Precision = "double", Dt = 0.01, StackLayout = s);
                testCase.verifyEqual(r.Label.Stack, s);
                testCase.verifyEqual(r.Label.StackRan, "member", s);
                testCase.verifyEqual(r.Job.StackLayout, s);
                if isempty(ref)
                    ref = r.States;
                end
                testCase.verifyEqual(r.States, ref, s);
            end
        end

        function stackLayoutDefaultIsLabelled(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1; 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.01);
            testCase.verifyEqual(r.Label.Stack, testCase.DefaultStack);
            testCase.verifyEqual(r.Job.StackLayout, testCase.DefaultStack);
        end

        function aBadStackLayoutRaises(testCase)
            m = testCase.model(testCase.Rotation);
            for s = ["lane", "", "Member "]
                testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                    Backend = "cpu", Precision = "double", Dt = 0.01, ...
                    StackLayout = s), "phasecont:ensemble:badOption", s);
            end
        end

        function stackLayoutsGiveTheSameBitsOnAGpu(testCase, CallBackend)
            % Only addresses change between layouts, so the states are equal bit for
            % bit. On CUDA, auto picks warp or member for the batch; the other
            % backends run auto as member.
            testCase.skipUnlessDevice(CallBackend, "single");
            m = testCase.model("par k=3" + newline + ...
                "s(n)=if(n<1)then(0)else(1+s(n-1))" + newline + ...
                "x'=-s(k)*x/k" + newline + "done" + newline);
            k = 1 + mod((0:255) * 37, 600);
            x0 = 1 + (0:255) / 256;
            run = @(s) phasecont.ensemble(m, x0, k, [0 1], Backend = CallBackend, ...
                Precision = "single", Dt = 0.05, StackLayout = s);
            member = run("member");
            testCase.verifyEqual(member.Label.StackRan, "member");
            warp = run("warp");
            testCase.verifyEqual(warp.Label.StackRan, "warp");
            auto = run("auto");
            if CallBackend == "cuda"
                testCase.verifyTrue(any(auto.Label.StackRan == ["member" "warp" "mixed"]));
            else
                testCase.verifyEqual(auto.Label.StackRan, "member");
            end
            % verifyEqual without a tolerance compares exactly.
            testCase.verifyEqual(warp.States, member.States);
            testCase.verifyEqual(auto.States, member.States);
        end

        % ---- refine ----

        function refineRerunsOneMemberInDouble(testCase)
            m = testCase.model(testCase.Rotation);
            x0 = [1 0 0.5; 0 1 -2];
            r = phasecont.ensemble(m, x0, [], [0 1 4], Backend = "cpu", ...
                Precision = "single", Rtol = 1e-5, Atol = 1e-8);
            f = r.refine(3);
            testCase.verifyClass(f, "phasecont.EnsembleResult");
            testCase.verifyEqual(f.Members, 1);
            testCase.verifyFalse(f.Label.SinglePrecision);
            testCase.verifyEqual(f.Label.Backend, "cpu");
            testCase.verifyEqual(f.X0, x0(:, 3));
            testCase.verifyEqual(f.Times, r.Times);
            t = f.Times.';
            exact = [0.5 * cos(t) - 2 * sin(t); -0.5 * sin(t) - 2 * cos(t)];
            testCase.verifyLessThan(max(abs(squeeze(f.States) - exact), [], "all"), 1e-4);
        end

        function refineKeepsTheMethodOfTheRun(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1 0.5; 0 0], [], [0 2], Backend = "cpu", ...
                Precision = "single", Dt = 0.01, MaxSteps = 500);
            f = r.refine(2);
            testCase.verifyEqual(f.Job.Method, "rk4");
            testCase.verifyEqual(f.Job.Dt, 0.01);
            testCase.verifyEqual(f.Job.MaxSteps, 500);
            testCase.verifyEqual(f.Accepted, 200, "AbsTol", 1);
        end

        function refineChecksTheIndex(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1 0.5; 0 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.01);
            for k = {0, 3, 1.5, NaN, [1 3], -1}
                testCase.verifyError(@() r.refine(k{1}), "phasecont:ensemble:badIndex");
            end
        end

        % ---- devices and the self-test ----

        function theCpuIsAlwaysListed(testCase)
            [d, b] = phasecont.gpuDevices();
            testCase.verifyEqual(string(d.Properties.VariableNames), ...
                ["Backend" "Index" "Name" "Driver" "Fp32" "Fp64" "MemoryMiB"]);
            testCase.verifyEqual(string(b.Properties.VariableNames), ...
                ["Backend" "State" "Why"]);
            cpu = d(d.Backend == "cpu", :);
            testCase.verifyEqual(height(cpu), 1);
            testCase.verifyEqual(cpu.Index, 0);
            testCase.verifyTrue(cpu.Fp32 && cpu.Fp64);
            testCase.verifyTrue(any(b.Backend == "cpu" & b.State == "available"));
            testCase.verifyTrue(all(ismember(b.State, ...
                ["available" "not_built" "unavailable"])));
        end

        function autoPicksADeviceThatRunsThePrecision(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1; 0], [], [0 1], Backend = "auto", ...
                Precision = "double", Dt = 0.01);
            d = phasecont.gpuDevices();
            testCase.verifyTrue(any(d.Backend == r.Label.Backend & d.Fp64));
            testCase.verifyEqual(r.Label.Precision, "double");
        end

        function autoTriesMetalFirstOnMacOS(testCase)
            testCase.verifyEqual(phasecont.internal.autoBackendOrder(true), ...
                ["metal" "opencl" "cpu"]);
            testCase.verifyEqual(phasecont.internal.autoBackendOrder(false), ...
                ["cuda" "opencl" "metal" "cpu"]);
            testCase.verifyEqual(phasecont.internal.autoBackendOrder(), ...
                phasecont.internal.autoBackendOrder(ismac));
        end

        function selfTestPassesOnTheCpu(testCase, GpuPrecision)
            s = testCase.verifyWarningFree(@() ...
                phasecont.gpuSelfTest(Backend = "cpu", Precision = GpuPrecision));
            testCase.verifyTrue(s.Pass, evalc("disp(s.Checks)"));
            testCase.verifyEqual(s.Backend, "cpu");
            testCase.verifyEqual(s.Precision, GpuPrecision);
            testCase.verifyEqual(s.SinglePrecision, GpuPrecision == "single");
            testCase.verifyEqual(height(s.Checks), 4);
            testCase.verifyEqual(s.Checks.MaxError(3:4), [0; 0]);
            % The CPU does not take the fma tier, so there is no FastMath report.
            testCase.verifyEmpty(s.FastMath);
        end

        function selfTestNeedsAPrecision(testCase)
            testCase.verifyError(@() phasecont.gpuSelfTest(Backend = "cpu"), ...
                "phasecont:ensemble:missingPrecision");
        end

        function aShortCpuRunDoesNotWaitForTheFullPollInterval(testCase)
            % The poll loop used to pause 50 ms after the first poll, so no
            % call took less than that. The fastest of several warm runs
            % has a loose bound that the old loop could never meet.
            m = testCase.model(testCase.Rotation);
            t = zeros(1, 8);
            for k = 1:numel(t)
                t0 = tic;
                phasecont.ensemble(m, [1 0.5; 0 0], [], [0 3], Backend = "cpu", ...
                    Precision = "double", Rtol = 1e-9, Atol = 1e-12);
                t(k) = toc(t0);
            end
            testCase.verifyLessThan(min(t), 0.045);
        end

        function selfTestOnAGpu(testCase, GpuBackend, GpuPrecision)
            testCase.skipUnlessDevice(GpuBackend, GpuPrecision);
            s = phasecont.gpuSelfTest(Backend = GpuBackend, Precision = GpuPrecision);
            testCase.verifyTrue(s.Pass, string(evalc("disp(s)")) + string(evalc("disp(s.Checks)")));
            testCase.verifyEqual(s.Backend, GpuBackend);
            testCase.verifyEqual(s.Precision, GpuPrecision);
            testCase.verifyEqual(s.SinglePrecision, GpuPrecision == "single");
            testCase.verifyEqual(isempty(s.FastMath), ...
                ~(GpuBackend == "cuda" && GpuPrecision == "double"));
        end

        function selfTestReportsTheFmaTierOnCudaInDouble(testCase)
            % The fma tier reruns the rotation and the decay. The report has no
            % tolerance and does not count in Pass, and the FastMath warning stays
            % quiet inside the self-test and is back on afterwards.
            testCase.skipUnlessDevice("cuda", "double");
            id = "phasecont:ensemble:fastMath";
            old = warning("on", id);
            testCase.addTeardown(@() warning(old));
            s = testCase.verifyWarningFree(@() ...
                phasecont.gpuSelfTest(Backend = "cuda", Precision = "double"));
            testCase.verifyTrue(s.Pass, evalc("disp(s.Checks)"));
            testCase.verifyEqual(height(s.Checks), 4);
            f = s.FastMath;
            testCase.verifyEqual(sort(string(fieldnames(f)))', ["MaxDifference" "StatusDiffer"]);
            testCase.verifyTrue(isfinite(f.MaxDifference) && f.MaxDifference >= 0, ...
                string(f.MaxDifference));
            testCase.verifyEqual(f.StatusDiffer, 0);
            msg = sprintf("cuda double fma: MaxDifference %g, StatusDiffer %d", ...
                f.MaxDifference, f.StatusDiffer);
            testCase.log(1, msg);
            w = warning("query", id);
            testCase.verifyEqual(string(w.state), "on");
        end

        function aGpuResultCanBeRefinedOnTheCpu(testCase, GpuBackend)
            testCase.skipUnlessDevice(GpuBackend, "single");
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1 0.5; 0 0], [], [0 3], Backend = GpuBackend, ...
                Precision = "single", Rtol = 1e-5, Atol = 1e-8);
            testCase.verifyTrue(r.Label.SinglePrecision);
            f = r.refine(1);
            testCase.verifyFalse(f.Label.SinglePrecision);
            testCase.verifyEqual(f.Label.Backend, "cpu");
            testCase.verifyLessThan(abs(f.Final(1) - cos(3)), 1e-4);
        end

        function fastMathIsOffByDefault(testCase)
            m = testCase.model(testCase.Rotation);
            r = phasecont.ensemble(m, [1; 0], [], [0 1], Backend = "cpu", ...
                Precision = "double", Dt = 0.01);
            testCase.verifyEqual(r.Label.Math, "exact");
            testCase.verifyFalse(r.Job.FastMath);
        end

        function fastMathRunsOnlyOnCudaInDouble(testCase)
            % The refusal comes before any run starts, so it needs no GPU. Backend "auto"
            % picks its device first, but in single precision it picks either the CPU or
            % a GPU in single precision, and both are refused.
            m = testCase.model(testCase.Rotation);
            cases = {{"cpu", "double"}, {"cpu", "single"}, {"cuda", "single"}, ...
                {"opencl", "double"}, {"metal", "single"}, {"auto", "single"}};
            for k = 1:numel(cases)
                c = cases{k};
                testCase.verifyError(@() phasecont.ensemble(m, [1; 0], [], [0 1], ...
                    Backend = c{1}, Precision = c{2}, Dt = 0.01, FastMath = true), ...
                    "phasecont:ensemble:fastMathBackend", c{1} + " " + c{2});
            end
        end

        function fastMathOnCudaWarnsAndIsLabelled(testCase)
            testCase.skipUnlessDevice("cuda", "double");
            m = testCase.model(testCase.Rotation);
            run = @(fast) phasecont.ensemble(m, [1 0.5; 0 0], [], [0 3], ...
                Backend = "cuda", Precision = "double", Rtol = 1e-10, ...
                Atol = 1e-12, FastMath = fast);
            exact = run(false);
            testCase.verifyEqual(exact.Label.Math, "exact");
            fast = testCase.verifyWarning(@() run(true), "phasecont:ensemble:fastMath");
            testCase.verifyEqual(fast.Label.Math, "fma");
            testCase.verifyTrue(fast.Job.FastMath);
            testCase.verifyEqual(fast.Status, ["ok"; "ok"]);
            % Both tiers are checked against the closed form at 10 times Rtol, the rule
            % of the refine test above. That factor is this project's convention, not
            % a bound on fma: no source gives a bound on fused against unfused results.
            want = [cos(3) 0.5 * cos(3); -sin(3) -0.5 * sin(3)];
            testCase.verifyLessThan(max(abs(exact.Final - want), [], "all"), 1e-9);
            testCase.verifyLessThan(max(abs(fast.Final - want), [], "all"), 1e-9);
            f = testCase.verifyWarningFree(@() fast.refine(1));
            testCase.verifyEqual(f.Label.Math, "exact");
            testCase.verifyEqual(f.Label.Backend, "cpu");
        end

        % ---- cancel and hook errors (hardening item B5) ----

        % The hook fixture cancels the run at its second poll, as Ctrl+C
        % would. References: the call made before the cancelled run, and the
        % closed form cos(t) of the rotation (RK4 with Dt = 1e-3 has a global
        % error of order Dt^4 times t, far below 1e-9).
        function aCancelOnTheSecondPollRaisesCancelledAndFreesTheRun(testCase)
            m = testCase.model(testCase.Rotation);
            small = @() phasecont.ensemble(m, [1 0 0.5; 0 1 -2], [], [0 1], ...
                Backend = "cpu", Precision = "double", Dt = 1e-3);
            before = small();
            theta = linspace(0, 2 * pi, 20000);
            x0 = [cos(theta); sin(theta)];
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            polls = 0;
            cancelled = false;
            id = uint64(0);
            phasecont.internal.pollHook(@hook);
            testCase.verifyError(@() phasecont.ensemble(m, x0, [], [0 50], ...
                Backend = "cpu", Precision = "double", Dt = 1e-3), ...
                "phasecont:ensemble:cancelled");
            phasecont.internal.pollHook([]);
            testCase.assertTrue(cancelled, "the run ended before its second poll");
            testCase.assertNotEqual(id, uint64(0));
            testCase.verifyGreaterThanOrEqual(polls, 3);
            testCase.verifyError(@() pckern("ens_poll", id), ...
                "phasecont:engine:badHandle");

            after = small();
            testCase.verifyEqual(after.States, before.States, AbsTol = 0);
            testCase.verifyEqual(after.Times, before.Times, AbsTol = 0);
            testCase.verifyLessThan(abs(after.Final(1, 1) - cos(1)), 1e-9);
            testCase.verifyLessThan(abs(after.Final(2, 1) + sin(1)), 1e-9);
            testCase.verifyLessThan(abs(after.Final(1, 3) - (0.5 * cos(1) - 2 * sin(1))), 1e-9);
            testCase.verifyLessThan(abs(after.Final(2, 3) - (-0.5 * sin(1) - 2 * cos(1))), 1e-9);

            function hook(ens, st)
                polls = polls + 1;
                id = ens.Id;
                if polls == 2 && st.state == "running"
                    cancelled = true;
                    ens.cancel();
                end
            end
        end

        function aHookErrorInAnEnsembleRunKeepsItsIdAndFreesTheRun(testCase)
            m = testCase.model(testCase.Rotation);
            small = @() phasecont.ensemble(m, [1 0; 0 1], [], [0 1], ...
                Backend = "cpu", Precision = "double", Dt = 1e-3);
            before = small();
            testCase.addTeardown(@() phasecont.internal.pollHook([]));
            id = uint64(0);
            phasecont.internal.pollHook(@hook);
            testCase.verifyError(@() phasecont.ensemble(m, [1 0; 0 1], [], [0 50], ...
                Backend = "cpu", Precision = "double", Dt = 1e-3), ...
                "EnsembleTest:hookBoom");
            phasecont.internal.pollHook([]);
            testCase.assertNotEqual(id, uint64(0));
            testCase.verifyError(@() pckern("ens_poll", id), ...
                "phasecont:engine:badHandle");
            after = small();
            testCase.verifyEqual(after.States, before.States, AbsTol = 0);

            function hook(ens, ~)
                id = ens.Id;
                error("EnsembleTest:hookBoom", "hook boom");
            end
        end
    end
end
