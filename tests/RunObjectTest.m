classdef RunObjectTest < matlab.unittest.TestCase
    % phasecont.Run with a model that is deleted while it runs, and with an
    % abbreviated Plot option.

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
        function br = afterDelete(testCase, m, start, varargin)
            r = phasecont.Run.continuation(m, start, varargin{:});
            testCase.addTeardown(@() delete(r));
            delete(m);
            br = r.result();
            testCase.verifyEqual(r.State, "done");
        end
    end

    methods (Test)
    end
end
