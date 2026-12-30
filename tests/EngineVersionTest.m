classdef EngineVersionTest < matlab.unittest.TestCase
    % The engine library that MATLAB loads is the one of this release: the
    % version that it reports, and that sessions store, is the number of the
    % toolbox in buildfile.m.

    methods (TestClassSetup)
        function addScriptsToPath(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "scripts")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (Test)
        function theLoadedEngineHasTheReleaseNumber(testCase)
            words = split(string(phasecont.internal.gateway("version")));
            testCase.verifyEqual(words(1), "pckern");
            testCase.verifyEqual(words(2), buildfileValue("toolboxVersion"), ...
                "The engine library was built from another version. Build it again.");
        end

        function aSessionStoresTheReleaseNumber(testCase)
            folder = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            m = phasecont.Model.fromSource("x' = -x" + newline + "init x = 1" + newline);
            testCase.addTeardown(@() delete(m));
            tr = phasecont.simulate(m, 1, [0 1]);
            file = fullfile(folder, "one.pcsession.json");
            save(phasecont.Session(m, {tr}), file);
            stored = jsondecode(fileread(file));
            testCase.verifyEqual(string(stored.engine.version), ...
                buildfileValue("toolboxVersion"));
        end
    end
end
