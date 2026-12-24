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
end
