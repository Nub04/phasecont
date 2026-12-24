classdef LpcWarningTest < matlab.unittest.TestCase
    % The warning of a normal form coefficient that could not be computed
    % names the parameter, with a short number and a plain reason.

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
        function theFoldOfCyclesNamesMu(testCase)
            m = phasecont.Model.fromSource("par mu=-0.4" + newline + ...
                "x'=mu*x-y+x*(x^2+y^2)-x*(x^2+y^2)^2" + newline + ...
                "y'=x+mu*y+y*(x^2+y^2)-y*(x^2+y^2)^2" + newline + ...
                "init x=0,y=0" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            eq = phasecont.continuation(m, [0 0], Free = "mu", ...
                Bounds = [-0.5 0.5]);
            br = []; %#ok<NASGU>
            evalc("br = phasecont.continuation(m, eq.points(""H""), " ...
                + "Type = ""LC"", Free = ""mu"", NTST = 40, NCOL = 4, " ...
                + "MaxSteps = 300, Bounds = [-0.5 0.5]);");
            w = br.Warnings(contains(br.Warnings, "no normal form coefficient"));
            testCase.assertNotEmpty(w);
            testCase.verifyEqual(w(1), "LPC point at mu = -0.25: no normal " ...
                + "form coefficient: a linear system it needs is singular");
            testCase.verifyFalse(any(contains(br.Warnings, "alpha")));
        end
    end
end
