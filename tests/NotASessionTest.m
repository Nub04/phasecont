classdef NotASessionTest < matlab.unittest.TestCase
    % The message for a file that is not a session names the file. A name
    % that reads as a link must not become one, and the call that the message
    % suggests must hold the whole name.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods (Test)
        function aModelFileGetsTheCallThatOpensIt(testCase)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            file = string(fullfile(f.Folder, "m.ode"));
            writelines("x'=-x" + newline + "done", file);
            try
                phasecont.app.PhasePlane(file, Visible = "off");
                err = MException.empty;
            catch err
            end
            testCase.assertNotEmpty(err);
            testCase.verifyEqual(string(err.identifier), "phasecont:session:badFile");
            testCase.verifySubstring(string(err.message), "is not a session file");
            testCase.verifySubstring(string(err.message), ...
                "phasecont.app.PhasePlane(phasecont.Model(""" + file + """))");
        end

        function aNameThatReadsAsALinkStaysText(testCase)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            writelines("x'=-x" + newline + "done", fullfile(f.Folder, "m.ode"));
            % A file name on Windows cannot hold these marks, and MATLAB there
            % does not open the file through such a path, so the test runs on
            % Linux and macOS.
            source = string(f.Folder) + "/<a href=""matlab:beep"">x</a>/../../m.ode";
            if ~ispc
                mkdir(extractBefore(source, "/../.."));
            end
            fid = -1;
            try
                fid = fopen(source, "r");
            catch
            end
            testCase.assumeTrue(isfile(source) && fid >= 0, ...
                "this system cannot read a file by such a path");
            fclose(fid);
            try
                phasecont.app.PhasePlane(source, Visible = "off");
                err = MException.empty;
            catch err
            end
            testCase.assertNotEmpty(err);
            testCase.verifyEqual(string(err.identifier), "phasecont:session:badFile");
            testCase.verifyFalse(contains(string(err.message), "<a "), err.message);
            testCase.verifyFalse(contains(string(err.message), "</a>"), err.message);
            testCase.verifySubstring(string(err.message), ...
                "phasecont.Model(""" + string(f.Folder));
            testCase.verifySubstring(string(err.message), "matlab:beep");
            testCase.verifySubstring(string(err.message), "href=""""matlab:beep""""");
        end
    end
end
