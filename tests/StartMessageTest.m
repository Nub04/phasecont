classdef StartMessageTest < matlab.unittest.TestCase
    % The messages of start and option mistakes of continuation, equilibrium
    % and equilibria name what was given and what to do.

    properties (Constant)
        Brus = ["x' = a - (b + 1)*x + x^2*y" "y' = b*x - x^2*y"]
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

        function [m, eq] = brus(testCase)
            m = testCase.model(testCase.Brus, Params = struct(a = 1, b = 1.5), ...
                Init = struct(x = 1, y = 1.5));
            eq = phasecont.equilibrium(m, [1 1.5]);
        end

        function verifyMessage(testCase, f, id, parts)
            msg = "no error";
            got = "";
            try
                f();
            catch err
                msg = string(err.message);
                got = string(err.identifier);
            end
            testCase.verifyEqual(got, string(id), msg);
            for p = string(parts)
                testCase.verifySubstring(msg, p);
            end
        end
    end

    methods (Test)
        function aPointOfAnotherModelObjectSaysWhatToPass(testCase)
            m = testCase.fold();
            other = testCase.model("x' = a + 2*x^2", Params = struct(a = -1), ...
                Init = struct(x = -1));
            eq = phasecont.equilibrium(other, -1);
            testCase.verifyMessage(@() phasecont.continuation(m, eq, Free = "a"), ...
                "phasecont:model:badStart", ["br.Model" "p.U" "p.P"]);
            tr = phasecont.simulate(other, -0.5, [0 1]);
            testCase.verifyMessage(@() phasecont.continuation(m, tr, Type = "LC", ...
                Free = "a", NTST = 10, NCOL = 4), "phasecont:model:badStart", "tr.Model");
        end
        function aCurveStartSaysWhatWasGiven(testCase)
            m = testCase.model(testCase.Brus, Params = struct(a = 1, b = 1.5), ...
                Init = struct(x = 1, y = 1.5));
            p = phasecont.Point(U = [1; 2], P = [1; 1.5], Label = "PD", Model = m);
            run = @(start, type) phasecont.continuation(m, start, Type = type, ...
                Free = ["a" "b"]);
            testCase.verifyMessage(@() run([p p], "PD"), "phasecont:model:badStart", ...
                "got 2 (PD, PD)");
            testCase.verifyMessage(@() run(phasecont.Point.empty, "NS"), ...
                "phasecont:model:badStart", "got 0");
            testCase.verifyMessage(@() run(p, "NS"), "phasecont:model:badStart", ...
                ["An NS curve starts from an NS point" "not from a PD point"]);
            testCase.verifyMessage(@() run(p, "LPC"), "phasecont:model:badStart", ...
                ["An LPC curve starts from an LPC point" "not from a PD point"]);
        end
        function anOrbitAtRestSaysSo(testCase)
            m = testCase.fold();
            tr = phasecont.simulate(m, -0.5, [0 30]);
            w = warning("off", "phasecont:continuation:detectedPeriod");
            restore = onCleanup(@() warning(w));
            testCase.verifyMessage(@() phasecont.continuation(m, tr, Type = "LC", ...
                Free = "a", NTST = 20, NCOL = 4), "phasecont:engine:numeric", "at rest");
            s = testCase.model(["x' = y" "y' = -x - a*y"], Params = struct(a = 0.5), ...
                Init = struct(x = 1, y = 0));
            for T = [30 100]
                tr = phasecont.simulate(s, [1 0], [0 T]);
                testCase.verifyMessage(@() phasecont.continuation(s, tr, Type = "LC", ...
                    Free = "a", NTST = 20, NCOL = 4), "phasecont:engine:numeric", "at rest");
            end
        end
        function aCyclePointAsAStartIsNamed(testCase)
            [m, ~] = testCase.brus();
            data = struct("period", 6, "mesh", linspace(0, 1, 11), "ntst", 10, "ncol", 4);
            p = phasecont.Point(U = zeros(82, 1), P = [1; 1.5], Label = "NS", ...
                Data = data, Model = m);
            testCase.verifyMessage(@() phasecont.continuation(m, p, Free = "a"), ...
                "phasecont:model:badStart", ["NS point of a cycle branch" "Type = ""NS"""]);
        end

        function aSwitchAtAFoldNamesTheLabel(testCase)
            m = testCase.fold();
            testCase.verifyMessage(@() phasecont.continuation(m, -1, "Free", "a", ...
                Switch = "LP1", MaxSteps = 60), "phasecont:engine:badProblem", ...
                ["Switch = ""LP1""" "branch point"]);
        end

        function aHugeCountIsRefusedAsTooLarge(testCase)
            m = testCase.fold();
            for name = ["MaxSteps" "MaxNewton"]
                testCase.verifyMessage(@() phasecont.continuation(m, -1, "Free", "a", ...
                    name, 1e300), "phasecont:model:badOption", [name "at most"]);
            end
        end
        function anLcStartFarFromHopfSaysSo(testCase)
            [m, eq] = testCase.brus();
            testCase.verifyMessage(@() phasecont.continuation(m, eq, Type = "LC", ...
                Free = "b", NTST = 10, NCOL = 4), "phasecont:engine:numeric", ...
                ["singular matrix" "br.points(""H"")"]);
        end
        function twoFreeNamesForABranchSaySo(testCase)
            [m, eq] = testCase.brus();
            testCase.verifyMessage(@() phasecont.continuation(m, eq, Free = ["a" "b"]), ...
                "phasecont:model:unknownParameter", ["takes one parameter in Free" """LP"""]);
        end
        function aStartThatIsNotFiniteIsNamed(testCase)
            m = testCase.model(testCase.Brus, Params = struct(a = 1, b = 1.5), ...
                Init = struct(x = 1, y = 1.5));
            for x0 = {[NaN 1], [Inf 1]}
                testCase.verifyMessage(@() phasecont.equilibrium(m, x0{1}), ...
                    "phasecont:engine:numeric", "The start vector must be finite.");
                testCase.verifyMessage(@() phasecont.continuation(m, x0{1}, Free = "b"), ...
                    "phasecont:engine:numeric", "The start vector must be finite.");
            end
        end
        function equilibriaWithoutStartsNamesWindow(testCase)
            m = testCase.fold();
            testCase.verifyMessage(@() phasecont.equilibria(m), ...
                "phasecont:model:badOption", ["X0" "Window"]);
        end
        function aCurveFromTheWrongPointNamesItsLabel(testCase)
            [m, eq] = testCase.brus();
            br = phasecont.continuation(m, eq, Free = "b", Bounds = [0.5 3]);
            h = br.points("H");
            testCase.assertNumElements(h, 1);
            testCase.verifyMessage(@() phasecont.continuation(m, h, Type = "LP", ...
                Free = ["a" "b"]), "phasecont:engine:badProblem", "START is an H point");
        end
        function aStartOfTheWrongLengthIsNamed(testCase)
            m = testCase.model(testCase.Brus, Params = struct(a = 1, b = 1.5), ...
                Init = struct(x = 1, y = 1.5));
            testCase.verifyMessage(@() phasecont.equilibrium(m, [1 1 1]), ...
                "phasecont:engine:badArg", "The start vector needs 2 states, got 3.");
        end

        function aStepCountThatIsNotWholeNamesHmax(testCase)
            m = testCase.fold();
            testCase.verifyMessage(@() phasecont.continuation(m, -1, "Free", "a", ...
                MaxSteps = 0.5), "phasecont:model:badOption", ...
                ["MaxSteps must be an integer" "Hmax"]);
        end
        function aTooLargeEpsIsNamed(testCase)
            m = testCase.model("x' = r*x*(1-delay(x,tau))", ...
                Params = struct(r = 1.3, tau = 1), Init = struct(x = 1));
            br = phasecont.continuation(m, 1, Free = "r", ...
                Roots = struct(N = 20, ReMin = -0.5), Bounds = [1.2 2], Hmax = 0.05);
            h = br.points("H");
            testCase.assertNumElements(h, 1);
            testCase.verifyMessage(@() phasecont.continuation(m, h, Type = "LC", ...
                Free = "r", NTST = 20, NCOL = 4, Eps = 50), "phasecont:engine:numeric", ...
                ["Newton failed" "smaller Eps"]);
        end
        function smallStatesAreFoundWithSmallerTolerances(testCase)
            % c' = 1e6 (1e-9 - c)^2 - 1e-3 c has the roots (3 -+ sqrt 5)/2 e-9.
            m = testCase.model("c' = 1e6*(1e-9 - c)^2 - 1e-3*c", Init = struct(c = 1e-9));
            pts = phasecont.equilibria(m, Window = [0 4e-9], Tol = 1e-20, ...
                MergeTol = 1e-12);
            want = (3 + [-1 1]*sqrt(5))/2*1e-9;
            testCase.assertNumElements(pts, 2);
            testCase.verifyEqual(sort([pts.U]), want, RelTol = 1e-6);
            testCase.verifySubstring(string(help("phasecont.equilibria")), ...
                "far below 1");
        end
    end
end
