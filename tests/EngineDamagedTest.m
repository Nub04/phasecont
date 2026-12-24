classdef EngineDamagedTest < matlab.unittest.TestCase
    % A damaged engine library is named, in place of the %1 of the Windows
    % text, with what to do.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            testCase.assumeTrue(ispc, "the text of Windows");
        end
    end

    methods (Test)
        function theTextNamesTheLibrary(testCase)
            old = path;
            folder = string(tempname);
            mkdir(folder);
            testCase.addTeardown(@() testCase.restore(old, folder));
            real = string(which("pckern"));
            copyfile(real, folder);
            fid = fopen(fullfile(folder, "pckern.dll"), "w");
            fwrite(fid, repmat('junk', 1, 1000), "char");
            fclose(fid);
            clear functions %#ok<CLFUNC>
            while exist("pckern", "file") == 3
                rmpath(fileparts(which("pckern")));
            end
            addpath(folder);
            try
                phasecont.internal.gateway("version");
                testCase.verifyFail("a damaged library was loaded");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:engine:load");
                text = string(err.message);
                testCase.verifyFalse(contains(text, "%1"));
                testCase.verifySubstring(text, "pckern.dll");
                testCase.verifySubstring(text, "(Windows error 193)");
                testCase.verifySubstring(text, "Reinstall the toolbox.");
            end
            testCase.restore(old, folder);
            testCase.verifyNotEmpty(phasecont.internal.gateway("version"));
        end
    end

    methods
        function restore(~, old, folder)
            clear functions %#ok<CLFUNC>
            path(old);
            if isfolder(folder)
                [~, ~] = rmdir(folder, "s");
            end
        end
    end
end
