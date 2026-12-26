classdef EaseColumnsTest < matlab.unittest.TestCase
    % Model.fromFunction reads and writes v(k,1) on a column vector. The
    % oracle is the MATLAB function itself. Needs the MEX binary.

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
        function aHandleWithTwoIndicesGivesTheSameValues(testCase)
            k = [5; 7];
            f = @(t, y) [k(1,1)*y(2,1); -k(2,1)*y(1,1) - y(end,1)];
            m = phasecont.Model.fromFunction(f, Init = [1; 2]);
            for x = [0.3 -1.2; 2 0.5]'
                testCase.verifyEqual(m.rhs(x), f(0, x), RelTol = 1e-14);
            end
        end

        function aPreallocatedColumnIsFilledWithTwoIndices(testCase)
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(folder));
            writelines([
                "function d = easeColumnsRhs(t, y)"
                "d = zeros(2,1);"
                "d(1,1) = y(2,1);"
                "d(2,1) = -y(1,1) - 0.1*d(1,1);"
                "end"], fullfile(folder, "easeColumnsRhs.m"));
            rehash
            f = @easeColumnsRhs;
            m = phasecont.Model.fromFunction(f, Init = [1; 0]);
            x = [0.7; -0.4];
            testCase.verifyEqual(m.rhs(x), f(0, x), RelTol = 1e-14);
        end

        function aSecondIndexOnARowStaysRefused(testCase)
            r = [1 2];
            testCase.verifyError(@() phasecont.Model.fromFunction( ...
                @(t, y) [r(1,2)*y(1); y(2)], Init = [1; 0]), ...
                "phasecont:import:unsupported");
        end
    end
end
