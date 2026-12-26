classdef EaseAnyCaseTest < matlab.unittest.TestCase
    % Detect of continuation and Method of phasecont.ee take any case, as
    % Type does.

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

    methods (Test)
        function detectOfAnEquilibriumBranch(testCase)
            m = testCase.model("par a=-1" + newline + "x'=a*x-x*x*x" + newline + "init x=0");
            run = @(d) phasecont.continuation(m, 0, Free = "a", Bounds = [-2 1], Detect = d);
            want = run(["LP" "BP"]);
            testCase.assertNotEmpty(want.Specials);
            for d = {["lp" "bp"], ["Lp" "bP"], {'lp', 'bp'}}
                br = run(d{1});
                testCase.verifyEqual(br.U, want.U);
                testCase.verifyEqual(br.Specials, want.Specials);
            end
            testCase.verifyError(@() run("nothing"), "phasecont:model:badOption");
        end

        function detectOfAMap(testCase)
            m = testCase.model("par r=2.8" + newline + "x(t+1)=r*x*(1-x)" + newline + "init x=0.6");
            run = @(d) phasecont.continuation(m, 1 - 1/2.8, Free = "r", Bounds = [2.5 3.2], Detect = d);
            want = run("PD");
            br = run("pd");
            testCase.verifyEqual(br.Specials, want.Specials);
            testCase.assertNotEmpty(br.Specials);
        end

        function detectOfADelayModel(testCase)
            m = testCase.model("par r=1,tau=1" + newline + "x'=r*x-x*x*x-0.2*delay(x,tau)" + newline + "init x=0");
            run = @(d) phasecont.continuation(m, 0, Free = "r", Bounds = [-1 1], ...
                Roots = struct(N = 16, ReMin = -1), Direction = -1, Detect = d);
            want = run("BP");
            br = run("bp");
            testCase.verifyEqual(br.U, want.U);
            testCase.verifyEqual(br.Specials, want.Specials);
        end

        function methodOfTheEeFunctions(testCase)
            A = [4 1; 2 3];
            b = [1; 2];
            testCase.verifyEqual(phasecont.ee.solve(A, b, Method = "Cramer"), ...
                phasecont.ee.solve(A, b, Method = "cramer"));
            testCase.verifyEqual(phasecont.ee.solve(A, b, Method = 'GaussJordan'), ...
                phasecont.ee.solve(A, b, Method = "gaussjordan"));
            [~, info] = phasecont.ee.solve(A, b, Method = "ADJUGATE");
            [~, want] = phasecont.ee.solve(A, b, Method = "adjugate");
            testCase.verifyEqual(info, want);
            testCase.verifyEqual(phasecont.ee.inverse(A, Method = "Adjugate"), ...
                phasecont.ee.inverse(A, Method = "adjugate"));
            testCase.verifyError(@() phasecont.ee.solve(A, b, Method = "LU"), ...
                "phasecont:model:badOption");
            testCase.verifyError(@() phasecont.ee.inverse(A, Method = "Cramer"), ...
                "phasecont:model:badOption");
        end
    end

    methods
        function m = model(testCase, src)
            m = phasecont.Model.fromSource(src + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
        end
    end
end
