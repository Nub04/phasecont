classdef EngineLoadTest < matlab.unittest.TestCase
    % Without the MEX file every call of the engine says that it was not
    % found, also a call that needs no Model.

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
        function theGatewayNamesTheMissingEngine(testCase)
            old = path;
            testCase.addTeardown(@() path(old));
            testCase.addTeardown(@() clear("functions"));
            clear functions %#ok<CLFUNC>
            while exist("pckern", "file") == 3
                rmpath(fileparts(which("pckern")));
            end
            testCase.verifyError(@() phasecont.gpuDevices(), "phasecont:engine:load");
            path(old);
            testCase.verifyNotEmpty(phasecont.internal.gateway("version"));
        end
    end
end
