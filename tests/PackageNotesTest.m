classdef PackageNotesTest < matlab.unittest.TestCase
    % The package takes CHANGELOG.md along and Contents.m names the version.

    methods (TestClassSetup)
        function addScripts(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "scripts")));
        end
    end

    methods (Test)
        function contentsNamesTheVersionOfTheBuild(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            lines = readlines(fullfile(root, "toolbox", "Contents.m"));
            want = buildfileValue("toolboxVersion", ...
                fullfile(root, "buildfile.m"));
            % The date is needed: without one ver lists nothing.
            testCase.verifyNotEmpty(regexp(lines(2), "^% Version " ...
                + regexptranslate("escape", want) ...
                + " \d\d-[A-Z][a-z]{2}-\d{4}$", "once"), lines(2));
        end

        function verListsTheToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
            lines = readlines(fullfile(root, "toolbox", "Contents.m"));
            listed = ver;
            listed = listed(strcmp({listed.Name}, 'PhaseCont'));
            testCase.assertNotEmpty(listed, "ver does not list PhaseCont");
            testCase.verifySubstring(lines(2), string(listed(1).Version));
        end

        function theChangelogIsStaged(testCase)
            testCase.verifyTrue(isfile(testCase.stage(true)));
        end

        function aRootWithoutOneStillPackages(testCase)
            testCase.verifyFalse(isfile(testCase.stage(false)));
        end
    end

    methods
        function staged = stage(testCase, withNotes)
            % Packages a small root and returns the staged CHANGELOG.md.
            t = string(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            root = fullfile(t, "root");
            mkdir(fullfile(root, "toolbox", "examples"));
            mkdir(fullfile(t, "bin", "win64"));
            files = [fullfile(root, "toolbox", "examples", "a.m")
                fullfile(root, "LICENSE")
                fullfile(root, "THIRD_PARTY_NOTICES.md")
                fullfile(t, "licenses.txt")
                fullfile(t, "bin", "win64", "pckern.mexw64")
                fullfile(t, "bin", "win64", "pckern.dll")];
            if withNotes
                files(end+1) = fullfile(root, "CHANGELOG.md");
            end
            for f = files.'
                writelines("% text", f);
            end
            folder = fullfile(t, "build", "package", "PhaseCont");
            packageToolbox(Root = root, StageFolder = folder, ...
                OutputFile = fullfile(t, "build", "a.mltbx"), ...
                Version = "1.0.0", ...
                Identifier = "1abed604-32e4-4ec7-9cea-49389af763ff", ...
                BinFolder = fullfile(t, "bin"), Platforms = "win64", ...
                LicensesFile = fullfile(t, "licenses.txt"));
            staged = fullfile(folder, "CHANGELOG.md");
        end
    end
end
