classdef PoleWarningTest < matlab.unittest.TestCase
    % A coefficient refused at a pole keeps the reason the engine gives.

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
        function theFoldFlipPointIsNamed(testCase)
            m = phasecont.Model.fromSource("par a=-0.5" + newline + ...
                "x(t+1)=-(1+a)*x+x^3" + newline + ...
                "y(t+1)=0.9999999999*y" + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            br = []; %#ok<NASGU>
            evalc("br = phasecont.continuation(m, [0 0], Free = ""a"", " ...
                + "Bounds = [-1 1]);");
            w = br.Warnings(contains(br.Warnings, "no normal form coefficient"));
            testCase.assertNotEmpty(w);
            testCase.verifySubstring(w(1), "fold-flip point");
            testCase.verifyFalse(contains(w(1), "singular matrix"));
        end
    end
end
