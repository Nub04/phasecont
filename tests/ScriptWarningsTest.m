classdef ScriptWarningsTest < matlab.unittest.TestCase
    % What a script is told: the warnings of continuation and
    % continuationBatch, and none from phasecont.Run.

    properties (Constant)
        NotHopf = "phasecont:continuation:notHopf"
        Outside = "phasecont:continuation:startOutsideBounds"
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
        function [m, eq] = brusselator(testCase)
            % Hopf point at b = 1 + a^2 = 2.
            m = phasecont.Model.fromEquations( ...
                ["x' = a - (b + 1)*x + x^2*y" "y' = b*x - x^2*y"], ...
                Params = struct(a = 1, b = 1.5), Init = struct(x = 1, y = 1.5));
            testCase.addTeardown(@() delete(m));
            eq = phasecont.equilibrium(m, [1 1.5]);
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

        function aBatchWarnsOnceForEachKind(testCase)
            [m, eq] = testCase.brusselator();
            out = {m, eq, "Free", "b", "Bounds", [2 3]};
            fine = {m, eq, "Free", "b", "Bounds", [0.5 3], "MaxSteps", 2};
            off = {m, [1 2.01], "Type", "LC", "Free", "b", "NTST", 10, ...
                "NCOL", 3, "Params", struct("b", 2.01), "MaxSteps", 2};
            jobs = {out; fine; out; off};
            text = string(evalc("brs = phasecont.continuationBatch(jobs);"));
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
    end
end

