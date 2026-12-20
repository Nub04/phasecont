classdef RunEnsembleTest < matlab.unittest.TestCase
    % Tests phasecont.Run.ensemble, the ensemble that does not block: the
    % same EnsembleResult as phasecont.ensemble bit for bit on the CPU, the
    % state while it goes, cancel, delete, and the errors. The ensembles run
    % on the CPU in double precision, so no GPU is needed.

    properties (Constant)
        Decay = "par a=1" + newline + "x'=-a*x" + newline + ...
            "init x=1" + newline + "done" + newline
        Slow = "x'=y" + newline + "y'=-sin(x)-0.001*y" + newline + ...
            "init x=1,y=0" + newline + "done" + newline
        Map = "x(t+1)=a*x*(1-x)" + newline + "par a=3.2" + newline + ...
            "init x=0.3" + newline + "done" + newline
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

    methods (TestMethodTeardown)
        function clearHook(~)
            phasecont.internal.prepareEnsemble(false);
        end
    end

    methods
        function m = model(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
        end

        function same(testCase, a, b)
            for name = ["X0" "P" "Times" "States" "Status" "StatusCode" "TReached" ...
                    "Accepted" "Rejected" "Job"]
                testCase.verifyTrue(isequaln(a.(name), b.(name)), "property " + name);
            end
            % The label names the device, which is the same on one machine.
            testCase.verifyTrue(isequaln(a.Label, b.Label), "property Label");
        end
    end

    methods (Test)
        function aRunEqualsTheBlockingCall(testCase)
            m = testCase.model(testCase.Decay);
            x0 = [0.5 1 2 3];
            args = {"Precision", "double", "Rtol", 1e-8, "Atol", 1e-10, "Backend", "cpu"};
            blocking = phasecont.ensemble(m, x0, struct(a = 0.7), [0 2 5], args{:});
            r = phasecont.Run.ensemble(m, x0, struct(a = 0.7), [0 2 5], args{:});
            testCase.addTeardown(@() delete(r));
            testCase.verifyEqual(r.Kind, "ensemble");
            res = r.result();
            testCase.verifyClass(res, "phasecont.EnsembleResult");
            testCase.verifyEqual(r.State, "done");
            testCase.same(res, blocking);
            % A second result call gives the same object.
            testCase.verifyTrue(isequal(r.result(), res));
        end

        function aMapRunEqualsTheBlockingCall(testCase)
            m = testCase.model(testCase.Map);
            x0 = [0.2 0.3 0.4];
            args = {"Precision", "double", "Backend", "cpu"};
            blocking = phasecont.ensemble(m, x0, [], [0 50], args{:});
            r = phasecont.Run.ensemble(m, x0, [], [0 50], args{:});
            testCase.addTeardown(@() delete(r));
            testCase.same(r.result(), blocking);
        end

        function pollGivesTheStateAndEventsFire(testCase)
            m = testCase.model(testCase.Slow);
            r = phasecont.Run.ensemble(m, rand(2, 200), [], [0 40], Precision = "double", ...
                Dt = 0.001, Backend = "cpu");
            testCase.addTeardown(@() delete(r));
            lis = addlistener(r, "Finished", @(~, ~) assignin("base", "pcEnsFired", true));
            testCase.addTeardown(@() delete(lis));
            evalin("base", "pcEnsFired = false;");
            testCase.addTeardown(@() evalin("base", "clear pcEnsFired"));
            st = r.poll();
            testCase.verifyTrue(any(st.State == ["running" "done"]));
            testCase.verifyTrue(r.wait(120));
            testCase.verifyEqual(r.State, "done");
            testCase.verifyTrue(evalin("base", "pcEnsFired"));
        end

        function cancelStopsTheRunWithoutAResult(testCase)
            m = testCase.model(testCase.Slow);
            r = phasecont.Run.ensemble(m, rand(2, 2000), [], [0 2e4], Precision = "double", ...
                Dt = 1e-4, Backend = "cpu");
            testCase.addTeardown(@() delete(r));
            testCase.verifyTrue(r.EngineId ~= 0);
            r.cancel();
            testCase.verifyTrue(r.wait(60));
            testCase.verifyEqual(r.State, "cancelled");
            testCase.verifyEmpty(r.result());
            testCase.verifyEqual(r.EngineId, uint64(0));
        end

        function deleteFreesTheEngineRun(testCase)
            m = testCase.model(testCase.Slow);
            r = phasecont.Run.ensemble(m, rand(2, 2000), [], [0 2e4], Precision = "double", ...
                Dt = 1e-4, Backend = "cpu");
            id = r.EngineId;
            delete(r);
            testCase.verifyError(@() phasecont.internal.gateway("ens_poll", id), ...
                "phasecont:engine:badHandle");
        end

        function optionErrorsAreTheBlockingOnesAndLeavePrepareOff(testCase)
            m = testCase.model(testCase.Decay);
            testCase.verifyError(@() phasecont.Run.ensemble(m, 1, [], [0 1], Rtol = 1e-8, Atol = 1e-10), ...
                "phasecont:ensemble:missingPrecision");
            testCase.verifyFalse(phasecont.internal.prepareEnsemble());
            testCase.verifyError(@() phasecont.Run.ensemble(m, 1, [], [0 1], Precision = "double"), ...
                "phasecont:ensemble:missingMethod");
            testCase.verifyFalse(phasecont.internal.prepareEnsemble());
            % The blocking call is not changed by the hook being off.
            r = phasecont.ensemble(m, 1, [], [0 1], Precision = "double", Dt = 0.01, Backend = "cpu");
            testCase.verifyClass(r, "phasecont.EnsembleResult");
        end

        function aContinuationRunIsNotAnEnsemble(testCase)
            m = testCase.model(testCase.Decay);
            r = phasecont.Run.ensemble(m, 1, [], [0 1], Precision = "double", Dt = 0.01, Backend = "cpu");
            testCase.addTeardown(@() delete(r));
            testCase.verifyError(@() r.curve(), "phasecont:run:badKind");
            testCase.verifyEqual(r.Call{1}, m);
        end
    end
end
