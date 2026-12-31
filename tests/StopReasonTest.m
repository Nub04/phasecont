classdef StopReasonTest < matlab.unittest.TestCase
    % A run that stops with "Error" says why, in the warning the caller reads.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function aTimeRunSaysWhyItStopped(testCase)
            % x reaches 0 at t = 2 - 2 log(2) and sqrt(x) is NaN after it.
            m = testCase.model("x'=-1-sqrt(x)", 1);
            [tr, msg] = testCase.stopped(m, 1, [0 5]);
            testCase.verifyEqual(tr.Stop, "Error");
            testCase.verifySubstring(msg, "before t = 5. The reason: NaN or infinity in ");
            testCase.verifySubstring(tr.Warnings, "the run stopped: NaN or infinity in ");
        end

        function aMapRunSaysWhyItStopped(testCase)
            m = testCase.model("x'=sqrt(x)-2" + newline + "@ meth=discrete", 10);
            [tr, msg] = testCase.stopped(m, 10, [0 20]);
            testCase.verifyEqual(tr.Stop, "Error");
            testCase.verifySubstring(msg, "before n = 20. The reason: NaN or infinity in ");
        end

        function aContinuationSaysWhyItStopped(testCase)
            % The bound a = 1.5 is a pole, so no step can compute the point on it.
            m = testCase.model("par a=0" + newline + "x'=a-x+1e-300/(a-1.5)", 0);
            lastwarn("");
            br = [];
            [~] = evalc("br = phasecont.continuation(m, 0, Free = ""a"", " ...
                + "Bounds = [-1 1.5], Hmax = 0.1, Direction = 1);");
            [msg, id] = lastwarn;
            testCase.verifyEqual(br.Stop, "Error");
            testCase.verifyEqual(string(id), "phasecont:continuation:checkBranch");
            testCase.verifySubstring(string(msg), "Newton failed after 6 iterations");
            testCase.verifyEqual(nnz(startsWith(br.Warnings, "the run stopped: ")), 1);
        end

        function aSingularStopSaysAMatrixBecameSingular(testCase)
            % The branch x = |a| has a corner at a = 0.
            m = testCase.model("par a=1" + newline + "x'=a-abs(x)", 1);
            lastwarn("");
            br = [];
            [~] = evalc("br = phasecont.continuation(m, 1, Free = ""a"", " ...
                + "Bounds = [-1 3], Hmax = 0.1, Direction = -1);");
            msg = lastwarn;
            testCase.verifyEqual(br.Stop, "Singular");
            testCase.verifySubstring(string(msg), "a matrix became singular");
        end

        function aWarningNamesTheOptionsAsMatlabDoes(testCase)
            % The small term breaks the branch point apart below TolF.
            m = phasecont.Model.fromSource("par r=1" + newline ...
                + "x'=9e-11+r*x-x^3" + newline + "init x=1" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            [~] = evalc("br = phasecont.continuation(m, 1, Free=""r"", Bounds=[-1 1.5], " ...
                + "Hmax=0.15, Direction=-1);");
            w = join(string(br.Warnings), newline);
            testCase.verifySubstring(w, "run again with TolF = 1e-");
            testCase.verifyFalse(contains(w, "tol_f"));
        end

        function anotherStopGivesNoReason(testCase)
            m = testCase.model("x'=-x", 1);
            lastwarn("");
            [~] = evalc("phasecont.simulate(m, 1, [0 100], MaxSteps = 3);");
            testCase.verifyFalse(contains(string(lastwarn), "The reason:"));
        end

        function aCurveWarningNamesTheOptionsAsMatlabDoes(testCase)
            % The two states differ by 24 orders of magnitude, so the curve
            % cannot leave its first point, and the warning names the
            % tolerances.
            m = phasecont.Model.fromSource("par a=2, d=0" + newline ...
                + "x(t+1)=(a*(x/1e-12)*(1-y/1e12)+d*(y/1e12))*1e-12" + newline ...
                + "y(t+1)=(x/1e-12)*1e12" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            br = [];
            [~] = evalc("br = phasecont.continuation(m, [5e-13 5e11], Type = ""NS"", " ...
                + "Free = [""a"" ""d""], Bounds = [-50 50], H0 = 0.01, Hmax = 0.1, " ...
                + "MaxSteps = 20);");
            w = join(string(br.Warnings), newline);
            testCase.assertSubstring(w, "units far from 1");
            testCase.verifySubstring(w, "lower TolX and TolF alone", ...
                "the curve warning does not name TolX and TolF");
            testCase.verifyFalse(contains(w, "tol_x") || contains(w, "tol_f"), ...
                "the curve warning keeps the names of the engine: " + w);
        end

        function aDelayHopfCurveWarningNamesTheOptionsAsMatlabDoes(testCase)
            % The text that the engine writes for a delay Hopf curve that
            % stops at its start, with one row [a2 x a1 kappa l1 hh].
            said = "the curve stopped at its start: its values reach 1e8, where the " ...
                + "last digit is too large for tol_x = 1e-10; raise tol_x and tol_f " ...
                + "to about 2e-7";
            pts = [1; 1e8; 1.5; 2.25; NaN; NaN];
            status = struct("points", 1, "stop", "StepTooSmall", ...
                "warnings", {{char(said)}}, "specials", []);
            br = phasecont.internal.rows2branch(phasecont.Model.empty, [1 2], ...
                [0; 0], 1, pts, zeros(6, 0), status, "DDEH");
            testCase.verifyEqual(br.Warnings, ...
                replace(said, ["tol_x" "tol_f"], ["TolX" "TolF"]), ...
                "the delay Hopf curve warning keeps the names of the engine");
        end
    end

    methods
        function m = model(testCase, f, x0)
            m = phasecont.Model.fromSource(f + newline + "init x=" + x0 + newline ...
                + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end

        function [tr, msg] = stopped(testCase, m, x0, tspan)
            lastwarn("");
            tr = [];
            [~] = evalc("tr = phasecont.simulate(m, x0, tspan);");
            [msg, id] = lastwarn;
            testCase.verifyEqual(string(id), "phasecont:simulate:stoppedEarly");
            msg = string(msg);
        end
    end
end
