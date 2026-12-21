classdef PackageTest < matlab.unittest.TestCase
    % Builds a .mltbx with scripts/packageToolbox into a temp folder and
    % inspects it. The binaries are dummy files: the test checks packaging.

    properties
        Root
        Temp
        BinFolder
        LicensesFile
        Stage
        Output
        Identifier = "5b1f7c2e-9d34-4a6b-8e0f-123456789abc"
        Version = "9.8.7"
        % The all-platform set: what PHASECONT_BINROOT without
        % PHASECONT_PLATFORMS packages.
        Platforms = ["win64", "glnxa64", "maca64", "maci64"]
    end

    properties (Constant)
        % Dummy binaries per platform: file name and the bytes written.
        Binaries = struct( ...
            win64 = {{"pckern.mexw64", uint8(1:200); "pckern.dll", uint8(255:-1:100)}}, ...
            glnxa64 = {{"pckern.mexa64", uint8(3:90); "libpckern.so", uint8(7:150)}}, ...
            maca64 = {{"pckern.mexmaca64", uint8(11:60); "libpckern.dylib", uint8(20:240)}}, ...
            maci64 = {{"pckern.mexmaci64", uint8(5:70); "libpckern.dylib", uint8(30:250)}})
    end

    methods (TestClassSetup)
        function addScriptsToPath(testCase)
            testCase.Root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(testCase.Root, "scripts")));
        end
    end

    methods (TestMethodSetup)
        function makeInputs(testCase)
            tmp = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(tmp.Folder);
            testCase.BinFolder = fullfile(testCase.Temp, "bin");
            for p = string(fieldnames(testCase.Binaries))'
                mkdir(fullfile(testCase.BinFolder, p));
                files = testCase.Binaries.(p);
                for k = 1:size(files, 1)
                    writeBytes(fullfile(testCase.BinFolder, p, files{k, 1}), files{k, 2});
                end
            end
            testCase.LicensesFile = fullfile(testCase.Temp, "licenses.txt");
            writelines(["Made-up license text"; "line two"], testCase.LicensesFile);
            testCase.Stage = fullfile(testCase.Temp, "package", "PhaseCont");
            testCase.Output = fullfile(testCase.Temp, "out", "Test-9.8.7.mltbx");
        end
    end

    methods (Test)
        function buildsPackageWithRequiredFiles(testCase)
            file = testCase.build();
            testCase.verifyEqual(string(file), string(testCase.Output));
            testCase.verifyTrue(isfile(testCase.Output));
            [names, ~] = testCase.unpack();
            required = ["+phasecont/Model.m", "+phasecont/+internal/+gwwin64/private/pckern.mexw64", ...
                "+phasecont/+internal/+gwwin64/private/pckern.dll", "+phasecont/+internal/+gwglnxa64/private/pckern.mexa64", ...
                "+phasecont/+internal/+gwglnxa64/private/libpckern.so", "+phasecont/+internal/+gwmaca64/private/pckern.mexmaca64", ...
                "+phasecont/+internal/+gwmaca64/private/libpckern.dylib", "+phasecont/+internal/+gwmaci64/private/pckern.mexmaci64", ...
                "+phasecont/+internal/+gwmaci64/private/libpckern.dylib", "examples/fitzhugh_nagumo_example.m", ...
                "examples/fitzhugh_nagumo.ode", "LICENSE", ...
                "THIRD_PARTY_NOTICES.md", "THIRD_PARTY_LICENSES.txt"];
            for r = required
                testCase.verifyTrue(any(names == r), "missing from package: " + r);
            end
        end

        function excludesRepoFolders(testCase)
            testCase.build();
            names = testCase.unpack();
            testCase.verifyNotEmpty(names);
            for prefix = ["tests", ".git", "build", "target", "crates", "books"]
                testCase.verifyFalse(any(startsWith(names, prefix)), ...
                    "package contains a path starting with " + prefix);
            end
        end

        function recordsIdentifierVersionAndPlatform(testCase)
            testCase.build();
            [~, folder] = testCase.unpack();
            addon = readMetadata(folder, "addonProperties.xml");
            testCase.verifyEqual(tagText(addon, "identifier"), testCase.Identifier);
            core = readMetadata(folder, "coreProperties.xml");
            testCase.verifyEqual(tagText(core, "cp:version"), testCase.Version);
            testCase.verifyEqual(tagText(core, "dc:title"), "PhaseCont");
            req = readMetadata(folder, "systemRequirements.xml");
            testCase.verifyEqual(attribute(req, "win"), "true");
            testCase.verifyEqual(attribute(req, "linux"), "true");
            testCase.verifyEqual(attribute(req, "mac"), "true");
            testCase.verifyEqual(attribute(req, "MATLABOnline"), "false");
            % Every package starts at R2025b, the last release for Intel
            % Macs, so the one package installs on every platform.
            testCase.verifyEqual(attribute(req, "start"), "R2025b");
        end

        function maci64PackageHoldsIntelBinaries(testCase)
            bin = fullfile(testCase.Temp, "bin-maci64");
            mkdir(bin);
            copyfile(fullfile(testCase.BinFolder, "maci64"), fullfile(bin, "maci64"));
            testCase.Platforms = "maci64";
            testCase.build(strings(1, 0), struct(BinFolder = bin));
            [names, folder] = testCase.unpack();
            testCase.verifyTrue(any(names == "+phasecont/+internal/+gwmaci64/private/pckern.mexmaci64"));
            testCase.verifyTrue(any(names == "+phasecont/+internal/+gwmaci64/private/libpckern.dylib"));
            testCase.verifyFalse(any(startsWith(names, "+phasecont/+internal/+gw" + ["win64", "glnxa64", "maca64"] + "/private/")));
            req = readMetadata(folder, "systemRequirements.xml");
            testCase.verifyEqual([attribute(req, "win"), attribute(req, "linux"), ...
                attribute(req, "mac")], ["false", "false", "true"]);
            testCase.verifyEqual(attribute(req, "start"), "R2025b");
            addon = readMetadata(folder, "addonProperties.xml");
            testCase.verifyEqual(tagText(addon, "identifier"), testCase.Identifier);
            testCase.verifyTrue(endsWith(tagText(addon, "description"), ...
                "This package runs on macOS on Intel."));
        end

        function maci64CanBePackagedWithOtherPlatforms(testCase)
            % The platformMix refusal is gone: every package starts at
            % R2025b, so maci64 can sit next to any other platform.
            mixes = {["win64", "maci64"], ["maci64", "maca64"], ...
                ["glnxa64", "maca64", "maci64"]};
            for k = 1:numel(mixes)
                mix = mixes{k};
                testCase.Platforms = mix;
                testCase.build();
                [names, folder] = testCase.unpack();
                for p = ["win64", "glnxa64", "maca64", "maci64"]
                    held = any(startsWith(names, "+phasecont/+internal/+gw" + p + "/private/"));
                    testCase.verifyEqual(held, any(mix == p), "mix " + k + ", " + p);
                end
                req = readMetadata(folder, "systemRequirements.xml");
                testCase.verifyEqual(attribute(req, "start"), "R2025b", "mix " + k);
                testCase.verifyEqual(attribute(req, "mac"), "true", "mix " + k);
            end
            testCase.Platforms = ["maci64", "maca64"];
            testCase.build();
            [~, folder] = testCase.unpack();
            addon = readMetadata(folder, "addonProperties.xml");
            testCase.verifyTrue(endsWith(tagText(addon, "description"), ...
                "This package runs on macOS on Apple silicon and macOS on Intel."));
        end

        function putsOnlyRootAndExamplesOnThePath(testCase)
            testCase.build();
            [~, folder] = testCase.unpack();
            cfg = readMetadata(folder, "configuration.xml");
            nodes = getElementsByTagName(cfg, "matlabPath");
            paths = strings(1, getLength(nodes));
            for k = 1:numel(paths)
                paths(k) = string(getTextContent(item(nodes, k - 1)));
            end
            % The empty entry is the stage root itself, as packageToolbox
            % writes it. The R2026b on this laptop writes the root as "",
            % the R2026b that CI installed on 2026-12-07 writes it as "/";
            % both name the root. CI then installs the package and runs an
            % example from it, which checks that the root is on the path.
            paths(paths == "/") = "";
            testCase.verifyEqual(sort(paths), sort(["", "/examples"]));
        end

        function copiesBinariesByteForByte(testCase)
            testCase.build();
            [~, folder] = testCase.unpack();
            for p = testCase.Platforms
                files = testCase.Binaries.(p);
                for k = 1:size(files, 1)
                    f = files{k, 1};
                    testCase.verifyEqual( ...
                        readBytes(fullfile(folder, "fsroot", "+phasecont", "+internal", "+gw" + p, "private", f)), ...
                        readBytes(fullfile(testCase.BinFolder, p, f)), p + "/" + f);
                end
            end
        end

        function replacesAnExistingStage(testCase)
            mkdir(testCase.Stage);
            writelines("stale", fullfile(testCase.Stage, "stale.m"));
            testCase.build();
            names = testCase.unpack();
            testCase.verifyFalse(any(names == "stale.m"));
        end

        function missingBinaryRaisesError(testCase)
            for p = testCase.Platforms
                files = testCase.Binaries.(p);
                for k = 1:size(files, 1)
                    f = fullfile(testCase.BinFolder, p, files{k, 1});
                    moved = f + ".away";
                    movefile(f, moved);
                    try
                        testCase.build();
                        testCase.verifyFail("expected an error for " + f);
                    catch err
                        testCase.verifyEqual(string(err.identifier), ...
                            "phasecont:package:missingBinary");
                        testCase.verifySubstring(err.message, files{k, 1});
                    end
                    movefile(moved, f);
                end
            end
        end

        function onePlatformPackagesOnlyThatPlatform(testCase)
            % Each one-platform package holds only its own binaries, says so
            % in its metadata and keeps the identifier of the all-platform
            % package, so it installs over it.
            flags = struct(win64 = ["true", "false", "false"], ...
                glnxa64 = ["false", "true", "false"], maca64 = ["false", "false", "true"], ...
                maci64 = ["false", "false", "true"]);
            words = struct(win64 = "Windows", glnxa64 = "Linux", ...
                maca64 = "macOS on Apple silicon", maci64 = "macOS on Intel");
            every = testCase.Platforms;
            for p = every
                % A bin folder with this platform only, so packaging cannot
                % read the others.
                bin = fullfile(testCase.Temp, "bin-" + p);
                mkdir(bin);
                copyfile(fullfile(testCase.BinFolder, p), fullfile(bin, p));
                testCase.Platforms = p;
                testCase.build(strings(1, 0), struct(BinFolder = bin));
                [names, folder] = testCase.unpack();
                testCase.verifyFalse(any(startsWith(names, "+phasecont/+internal/+gw" + setdiff(every, p) + "/private/")), p);
                files = testCase.Binaries.(p);
                for k = 1:size(files, 1)
                    testCase.verifyTrue(any(names == "+phasecont/+internal/+gw" + p + "/private/" + files{k, 1}), ...
                        p + ": missing " + files{k, 1});
                end
                req = readMetadata(folder, "systemRequirements.xml");
                testCase.verifyEqual([attribute(req, "win"), attribute(req, "linux"), ...
                    attribute(req, "mac")], flags.(p), p);
                addon = readMetadata(folder, "addonProperties.xml");
                testCase.verifyEqual(tagText(addon, "identifier"), testCase.Identifier, p);
                testCase.verifyEqual(attribute(req, "start"), "R2025b", p);
                testCase.verifyTrue(endsWith(tagText(addon, "description"), ...
                    "This package runs on " + words.(p) + "."), p);
            end
        end

        function packageFileNameNamesEachPlatform(testCase)
            for p = ["win64", "glnxa64", "maca64", "maci64"]
                testCase.verifyEqual(packageFileName("1.2.3", p), ...
                    "PhaseCont-1.2.3-" + p + ".mltbx");
            end
            testCase.verifyEqual(packageFileName("1.2.3", ["win64", "glnxa64", "maca64", "maci64"]), ...
                "PhaseCont-1.2.3.mltbx");
            testCase.verifyEqual(packageFileName("10.0.11", ["maci64", "maca64", "win64", "glnxa64"]), ...
                "PhaseCont-10.0.11.mltbx");
        end

        function packageFileNameNamesTheFourPlatformsInAnyOrder(testCase)
            testCase.verifyEqual(packageFileName("1.2.3", "maci64"), ...
                "PhaseCont-1.2.3-maci64.mltbx");
            % The no-suffix name is the four platforms, in any order.
            testCase.verifyEqual(packageFileName("1.2.3", ["maca64", "maci64", "glnxa64", "win64"]), ...
                "PhaseCont-1.2.3.mltbx");
        end

        function packageFileNameRejectsOtherPlatformLists(testCase)
            values = {"maci32", "WIN64", ["win64", "glnxa64"], ["win64", "win64"], ...
                strings(1, 0), ["win64", "glnxa64", "maca64", "maci64", "win64"], "", ...
                ["win64", "maci64"], ["maca64", "maci64"], ...
                ["win64", "glnxa64", "maca64"]};
            for k = 1:numel(values)
                testCase.verifyError(@() packageFileName("1.2.3", values{k}), ...
                    "phasecont:package:platforms", "platforms value " + k);
            end
            for v = ["1.2", "1.2.3.4", "v1.2.3", "1.2.3-preview", ""]
                testCase.verifyError(@() packageFileName(v, "win64"), ...
                    "phasecont:package:badVersion", v);
            end
        end

        function checkPackageFileNameAcceptsMatchingFiles(testCase)
            every = ["win64", "glnxa64", "maca64", "maci64"];
            for arch = every
                testCase.verifyEqual(checkPackageFileName( ...
                    packageFileName("1.2.3", arch), "1.2.3", arch), arch);
                testCase.verifyEqual(checkPackageFileName( ...
                    packageFileName("1.2.3", every), "1.2.3", arch), "");
            end
        end

        function checkPackageFileNameHandlesMaci64(testCase)
            testCase.verifyEqual(checkPackageFileName( ...
                "PhaseCont-1.2.3-maci64.mltbx", "1.2.3", "maci64"), "maci64");
            for arch = ["win64", "glnxa64", "maca64"]
                testCase.verifyError(@() checkPackageFileName( ...
                    "PhaseCont-1.2.3-maci64.mltbx", "1.2.3", arch), ...
                    "phasecont:install:platform", arch);
            end
            testCase.verifyError(@() checkPackageFileName( ...
                "PhaseCont-1.2.3-maca64.mltbx", "1.2.3", "maci64"), ...
                "phasecont:install:platform");
        end

        function checkPackageFileNameRejectsMismatches(testCase)
            testCase.verifyError(@() checkPackageFileName( ...
                "PhaseCont-1.2.3-win64.mltbx", "1.2.3", "glnxa64"), ...
                "phasecont:install:platform");
            testCase.verifyError(@() checkPackageFileName( ...
                "PhaseCont-1.2.3-maca64.mltbx", "1.2.3", "win64"), ...
                "phasecont:install:platform");
            testCase.verifyError(@() checkPackageFileName( ...
                "PhaseCont-1.2.4-win64.mltbx", "1.2.3", "win64"), ...
                "phasecont:install:version");
            testCase.verifyError(@() checkPackageFileName( ...
                "PhaseCont-1.2.4.mltbx", "1.2.3", "win64"), ...
                "phasecont:install:version");
            for name = ["PhaseCont-1.2.3-maci32.mltbx", "PhaseCont.mltbx", ...
                    "Other-1.2.3.mltbx", "PhaseCont-1.2.3-win64.zip", ...
                    "PhaseCont-1.2.3-win64-glnxa64.mltbx", "PhaseCont-1.2.3 (1).mltbx", ...
                    "PhaseCont-1.2.3-WIN64.mltbx", "phasecont-1.2.3.mltbx"]
                testCase.verifyError(@() checkPackageFileName(name, "1.2.3", "win64"), ...
                    "phasecont:install:fileName", name);
            end
        end

        function platformOrderDoesNotMatter(testCase)
            testCase.Platforms = ["maci64", "maca64", "win64", "glnxa64"];
            testCase.build();
            [~, folder] = testCase.unpack();
            addon = readMetadata(folder, "addonProperties.xml");
            testCase.verifySubstring(tagText(addon, "description"), ...
                "This package runs on Windows, Linux, macOS on Apple silicon and macOS on Intel.");
        end

        function badPlatformsRaiseErrorAndKeepStage(testCase)
            work = testCase.prepareStage();
            values = {"maci32", ["win64", "win64"], strings(1, 0), ["win64", "x"], ...
                "WIN64", string(missing), 5, ["win64"; "glnxa64"; "maca64"; "win64"]};
            for k = 1:numel(values)
                testCase.verifyError(@() testCase.build(strings(1, 0), ...
                    struct(Platforms = {values{k}})), "phasecont:package:missingInput", ...
                    "platforms value " + k);
            end
            testCase.verifyIntact(work);
        end

        function emptyLicensesRaisesError(testCase)
            writelines(strings(0, 1), testCase.LicensesFile);
            testCase.verifyError(@() testCase.build(), "phasecont:package:licenses");
        end

        function missingLicensesRaisesError(testCase)
            delete(testCase.LicensesFile);
            testCase.verifyError(@() testCase.build(), "phasecont:package:licenses");
        end

        function badVersionRaisesError(testCase)
            for v = ["1.0", "v1.0.0", "1.0.0-beta", "a.b.c"]
                testCase.Version = v;
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badVersion", "version: '" + v + "'");
            end
        end

        function stageOutsideAllowedFolderRaisesError(testCase)
            keep = fullfile(testCase.Temp, "important");
            mkdir(keep);
            writelines("keep me", fullfile(keep, "data.txt"));
            testCase.Stage = keep;
            testCase.verifyError(@() testCase.build(), "phasecont:package:badStage");
            testCase.verifyTrue(isfile(fullfile(keep, "data.txt")));
        end

        function stageWithDotDotRaisesErrorAndKeepsFolder(testCase)
            keep = fullfile(testCase.Temp, "keepme");
            mkdir(fullfile(keep, "package"));
            writelines("marker", fullfile(keep, "marker.txt"));
            stages = [fullfile(keep, "package", ".."), ...
                fullfile(keep, "package", "."), ...
                fullfile(keep, "package") + filesep, ...
                fullfile(keep, "package", "PhaseCont") + filesep, ...
                fullfile(keep, "package", "..", "package", "PhaseCont"), ...
                "package/PhaseCont"];
            for s = stages
                testCase.Stage = s;
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badStage", "stage: " + s);
            end
            testCase.verifyTrue(isfile(fullfile(keep, "marker.txt")));
            testCase.verifyTrue(isfolder(fullfile(keep, "package")));
        end

        function missingInputsRaiseErrorAndKeepStage(testCase)
            mkdir(testCase.Stage);
            marker = fullfile(testCase.Stage, "marker.txt");
            writelines("marker", marker);
            try
                testCase.build(["Identifier", "OutputFile"]);
                testCase.verifyFail("expected an error");
            catch err
                testCase.verifyEqual(string(err.identifier), ...
                    "phasecont:package:missingInput");
                testCase.verifyTrue(contains(err.message, "Identifier") ...
                    && contains(err.message, "OutputFile"));
            end
            testCase.verifyTrue(isfile(marker));
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(Root = "")), "phasecont:package:missingInput");
            testCase.verifyTrue(isfile(marker));
        end

        function invalidInputsRaiseErrorAndKeepStage(testCase)
            mkdir(testCase.Stage);
            marker = fullfile(testCase.Stage, "marker.txt");
            writelines("marker", marker);
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(Identifier = "not-a-uuid")), "phasecont:package:badIdentifier");
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(OutputFile = fullfile(testCase.Temp, "out.txt"))), ...
                "phasecont:package:badOutput");
            noToolbox = fullfile(testCase.Temp, "noroot");
            mkdir(noToolbox);
            writelines("x", fullfile(noToolbox, "LICENSE"));
            writelines("x", fullfile(noToolbox, "THIRD_PARTY_NOTICES.md"));
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(Root = noToolbox)), "phasecont:package:missingFile");
            testCase.verifyTrue(isfile(marker));
        end

        function windowsAliasesOfStageSegmentsAreRejected(testCase)
            % Windows drops trailing dots and spaces, so ".. " means "..".
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            pkg = fullfile(work, "package");
            stages = [pkg + filesep + [".. ", "...", " ", ". ", " ..", ".. ."], ...
                string(work) + filesep + ["package ", "package."] + filesep + "PhaseCont"];
            for s = stages(:)'
                testCase.Stage = s;
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badStage", "stage: '" + s + "'");
            end
            testCase.Stage = origStage;
            testCase.verifyIntact(work);
        end

        function reservedDeviceNamesAreRejected(testCase)
            % NUL itself is not tested here: mkdir on it ends the MATLAB
            % process if the check ever regresses. It was checked by hand.
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            pkg = fullfile(work, "package");
            for n = ["CON", "con", "CON.txt", "nul.txt", "COM1", "lpt9", "AUX", "PRN.x"]
                testCase.Stage = fullfile(pkg, n);
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badStage", "stage leaf: " + n);
            end
            testCase.Stage = fullfile(work, "CON", "package", "PhaseCont");
            testCase.verifyError(@() testCase.build(), "phasecont:package:badStage");
            testCase.Stage = origStage;
            testCase.verifyIntact(work);
        end

        function inputsInsideTheStageAreRejected(testCase)
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            inStage = fullfile(testCase.Stage, "inner");
            mkdir(fullfile(inStage, "toolbox"));
            writelines("x", fullfile(inStage, "LICENSE"));
            writelines("x", fullfile(inStage, "THIRD_PARTY_NOTICES.md"));
            bin = fullfile(testCase.Stage, "bin");
            mkdir(fullfile(bin, "win64"));
            writeBytes(fullfile(bin, "win64", "pckern.mexw64"), uint8(1:9));
            writeBytes(fullfile(bin, "win64", "pckern.dll"), uint8(1:9));
            lic = fullfile(testCase.Stage, "lic.txt");
            writelines("license text", lic);
            cases = {struct(Root = inStage), struct(BinFolder = bin), ...
                struct(LicensesFile = lic), struct(Root = testCase.Stage), ...
                struct(Root = fullfile(testCase.Stage, "inner", ".."))};
            for k = 1:numel(cases)
                testCase.verifyError(@() testCase.build(strings(1, 0), cases{k}), ...
                    "phasecont:package:inputInsideStage");
            end
            testCase.verifyTrue(isfile(lic));
            testCase.verifyTrue(isfile(fullfile(bin, "win64", "pckern.dll")));
            testCase.verifyTrue(isfile(fullfile(inStage, "LICENSE")));
            testCase.verifyIntact(work);
        end

        function unusableOutputFilesAreRejectedBeforeDeleting(testCase)
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            asFile = fullfile(work, "afile.txt");
            writelines("x", asFile);
            readOnly = fullfile(work, "ro.mltbx");
            writelines("old", readOnly);
            fileattrib(readOnly, "-w");
            testCase.addTeardown(@() fileattrib(readOnly, "+w"));
            asFolder = fullfile(work, "dir.mltbx");
            mkdir(asFolder);
            outputs = [fullfile(asFile, "sub", "x.mltbx"), ...
                fullfile(work, "x<.mltbx"), fullfile(work, "a|b", "x.mltbx"), ...
                fullfile(work, ".mltbx"), readOnly, asFolder, ...
                fullfile(testCase.Stage, "out", "x.mltbx")];
            for o = outputs
                testCase.verifyError(@() testCase.build(strings(1, 0), ...
                    struct(OutputFile = o)), "phasecont:package:badOutput", ...
                    "output: " + o);
            end
            % An output path that equals the stage path.
            stage = fullfile(work, "package", "X.mltbx");
            mkdir(stage);
            writelines("m", fullfile(stage, "marker.txt"));
            testCase.Stage = stage;
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(OutputFile = stage)), "phasecont:package:badOutput");
            testCase.verifyTrue(isfile(fullfile(stage, "marker.txt")));
            testCase.Stage = origStage;
            testCase.verifyTrue(isfolder(asFolder));
            testCase.verifyIntact(work);
        end

        function nulLeafIsRejectedBeforeAnythingIsCreated(testCase)
            % mkdir on NUL ends the MATLAB process. A LicensesFile that does
            % not exist makes a regression fail at the licenses check, before
            % any mkdir, so the test cannot take MATLAB down.
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            pkg = fullfile(work, "package");
            for n = ["NUL", "nul"]
                testCase.Stage = fullfile(pkg, n);
                testCase.verifyError(@() testCase.build(strings(1, 0), ...
                    struct(LicensesFile = fullfile(work, "no-such-licenses.txt"))), ...
                    "phasecont:package:badStage", "stage leaf: " + n);
            end
            testCase.Stage = origStage;
            testCase.verifyIntact(work);
        end

        function uncAndMixedSeparatorsMatchTheStage(testCase)
            % The same stage written as \\localhost\C$\... must still catch
            % an input that uses forward slashes or a different case.
            testCase.assumeTrue(ispc, "Windows drive and UNC rules");
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            drive = extractBefore(string(work), 2);
            share = "\\localhost\" + drive + "$" + extractAfter(string(work), 2);
            if ~isfolder(share)
                testCase.assumeFail("admin share not available");
            end
            testCase.Stage = fullfile(share, "package", "PhaseCont");
            inner = fullfile(origStage, "inner");
            mkdir(fullfile(inner, "toolbox"));
            writelines("x", fullfile(inner, "LICENSE"));
            writelines("x", fullfile(inner, "THIRD_PARTY_NOTICES.md"));
            forward = replace(share, "\", "/");
            roots = [forward + "/package/PhaseCont/inner", ...
                upper(forward) + "/package/PhaseCont/inner", ...
                share + "/package/PhaseCont\inner"];
            for r = roots
                testCase.verifyError(@() testCase.build(strings(1, 0), ...
                    struct(Root = r)), "phasecont:package:inputInsideStage", ...
                    "root: " + r);
            end
            testCase.Stage = origStage;
            testCase.verifyTrue(isfile(fullfile(inner, "LICENSE")));
            testCase.verifyIntact(work);
        end

        function pathsWithoutDriveOrUncPrefixAreRejected(testCase)
            testCase.assumeTrue(ispc, "Windows drive and UNC rules");
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            drive = extractBefore(string(work), 2);
            % A leading separator names the root of the current drive, and
            % "C:x" is relative to a per-drive folder: neither is accepted.
            stages = ["\phasecont_r3_none\package\PhaseCont", ...
                "/phasecont_r3_none/package/PhaseCont", ...
                drive + ":package\PhaseCont"];
            for s = stages
                testCase.Stage = s;
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badStage", "stage: " + s);
            end
            testCase.Stage = origStage;
            outputs = ["\phasecont_r3_none\x.mltbx", "/phasecont_r3_none/x.mltbx", ...
                drive + ":x.mltbx"];
            for o = outputs
                testCase.verifyError(@() testCase.build(strings(1, 0), ...
                    struct(OutputFile = o)), "phasecont:package:badOutput", ...
                    "output: " + o);
            end
            for n = ["Root", "BinFolder", "LicensesFile"]
                for v = ["/tmp/phasecont_r3_none", "\tmp\phasecont_r3_none", ...
                        drive + ":tmp"]
                    o = struct();
                    o.(n) = v;
                    testCase.verifyError(@() testCase.build(strings(1, 0), o), ...
                        "phasecont:package:missingFile", n + ": " + v);
                end
            end
            testCase.verifyFalse(isfolder(fullfile(drive + ":\", "phasecont_r3_none")));
            testCase.verifyIntact(work);
        end

        function posixPathsMustBeAbsoluteWithoutBackslashes(testCase)
            % Off Windows a path is absolute when it starts with "/", and
            % "\" is a file name character, which the stage and the output
            % may not hold.
            testCase.assumeFalse(ispc, "POSIX path rules");
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            stages = ["package/PhaseCont", "~/package/PhaseCont", ...
                "C:\phasecont_r3_none\package\PhaseCont", ...
                string(work) + "/package\PhaseCont", ...
                string(work) + "/package/Phase\Cont"];
            for s = stages
                testCase.Stage = s;
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badStage", "stage: " + s);
            end
            testCase.Stage = origStage;
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(OutputFile = string(work) + "/out\x.mltbx")), ...
                "phasecont:package:badOutput");
            testCase.verifyIntact(work);
        end

        function shellCharactersAndHiddenLeafInTheStageAreRejected(testCase)
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            pkg = fullfile(work, "package");
            for n = ["a&b", "a;b", ".hidden"]
                testCase.Stage = fullfile(pkg, n);
                testCase.verifyError(@() testCase.build(), ...
                    "phasecont:package:badStage", "stage leaf: " + n);
            end
            testCase.Stage = fullfile(work, "x&y", "package", "PhaseCont");
            testCase.verifyError(@() testCase.build(), "phasecont:package:badStage");
            testCase.Stage = origStage;
            testCase.verifyFalse(isfolder(fullfile(pkg, "a&b")));
            testCase.verifyFalse(isfolder(fullfile(pkg, ".hidden")));
            testCase.verifyIntact(work);
        end

        function currentFolderInsideTheStageIsRejected(testCase)
            work = testCase.prepareStage();
            sub = fullfile(testCase.Stage, "sub");
            mkdir(sub);
            old = cd(sub);
            testCase.addTeardown(@() cd(old));
            testCase.verifyError(@() testCase.build(), "phasecont:package:badStage");
            cd(testCase.Stage);
            testCase.verifyError(@() testCase.build(), "phasecont:package:badStage");
            cd(old);
            testCase.verifyTrue(isfolder(sub));
            testCase.verifyIntact(work);
        end

        function missingExamplesFolderIsCaughtBeforeDeleting(testCase)
            work = testCase.prepareStage();
            root = fullfile(testCase.Temp, "noexamples");
            mkdir(fullfile(root, "toolbox", "+phasecont"));
            writelines("x", fullfile(root, "toolbox", "+phasecont", "f.m"));
            writelines("x", fullfile(root, "LICENSE"));
            writelines("x", fullfile(root, "THIRD_PARTY_NOTICES.md"));
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(Root = root)), "phasecont:package:missingFile");
            testCase.verifyIntact(work);
        end

        function examplesWithoutPackageableFileIsCaughtBeforeDeleting(testCase)
            work = testCase.prepareStage();
            root = testCase.makeRoot("noexamplefiles");
            delete(fullfile(root, "toolbox", "examples", "ex.m"));
            writelines("x", fullfile(root, "toolbox", "examples", ".gitkeep"));
            mkdir(fullfile(root, "toolbox", "examples", ".hidden"));
            writelines("x", fullfile(root, "toolbox", "examples", ".hidden", "h.m"));
            testCase.verifyError(@() testCase.build(strings(1, 0), ...
                struct(Root = root)), "phasecont:package:missingFile");
            testCase.verifyIntact(work);
        end

        function stageThatCannotBeCreatedGivesBadStage(testCase)
            % The parent "package" is a file, so mkdir of the stage fails.
            blocker = fullfile(testCase.Temp, "blocker");
            mkdir(blocker);
            writelines("x", fullfile(blocker, "package"));
            testCase.Stage = fullfile(blocker, "package", "PhaseCont");
            testCase.verifyError(@() testCase.build(), "phasecont:package:badStage");
            testCase.verifyTrue(isfile(fullfile(blocker, "package")));
        end

        function dotFoldersAndBinFolderAreLeftOut(testCase)
            root = testCase.makeRoot("dotfolders");
            mkdir(fullfile(root, "toolbox", "+phasecont", ".hidden", "deep"));
            writelines("x", fullfile(root, "toolbox", "+phasecont", ".hidden", "secret.m"));
            writelines("x", fullfile(root, "toolbox", "+phasecont", ".hidden", "deep", "d.m"));
            mkdir(fullfile(root, "toolbox", ".cache"));
            writelines("x", fullfile(root, "toolbox", ".cache", "c.m"));
            mkdir(fullfile(root, "toolbox", "bin", "win64"));
            writelines("x", fullfile(root, "toolbox", "bin", "win64", "stray.m"));
            testCase.build(strings(1, 0), struct(Root = root));
            names = testCase.unpack();
            testCase.verifyTrue(any(names == "+phasecont/f.m"));
            testCase.verifyTrue(any(names == "examples/ex.m"));
            testCase.verifyTrue(any(names == "+phasecont/+internal/+gwwin64/private/pckern.dll"));
            testCase.verifyFalse(any(contains(names, "/.") | startsWith(names, ".")), ...
                "a dot-folder or its files are in the package");
            testCase.verifyFalse(any(names == "bin/win64/stray.m"), ...
                "toolbox/bin was copied into the package");
        end

        function returnsTheNormalizedOutputPath(testCase)
            file = testCase.build(strings(1, 0), ...
                struct(OutputFile = testCase.Output + filesep));
            testCase.verifyEqual(string(file), string(testCase.Output));
            testCase.verifyTrue(isfile(file));
        end

        function strictVersionsAreEnforced(testCase)
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            arabic = string(char([1632 46 1635 46 1632]));
            for v = ["00.03.000", "1.2.4294967296", arabic, "0.3.0" + newline, ...
                    "99999999999.0.0"]
                testCase.verifyError(@() testCase.build(strings(1, 0), ...
                    struct(Version = v)), "phasecont:package:badVersion");
            end
            testCase.verifyIntact(work);
        end

        function nonTextInputsAreTreatedAsMissing(testCase)
            work = testCase.prepareStage();
            origStage = testCase.Stage;
            names = ["Root", "StageFolder", "OutputFile", "Version", ...
                "Identifier", "BinFolder", "LicensesFile"];
            for n = names
                for v = {NaN, string(missing), 5, ["a" "b"], {}}
                    o = struct();
                    o.(n) = v{1};
                    testCase.verifyError(@() testCase.build(strings(1, 0), o), ...
                        "phasecont:package:missingInput", n + " as " + class(v{1}));
                end
            end
            testCase.verifyIntact(work);
        end

        function summaryAndDescriptionMakeOnlyTrueClaims(testCase)
            testCase.build();
            [~, folder] = testCase.unpack();
            addon = readMetadata(folder, "addonProperties.xml");
            core = readMetadata(folder, "coreProperties.xml");
            summary = tagText(core, "dc:description");
            description = tagText(addon, "description");
            testCase.verifyEqual(summary, ...
                "Phase planes, continuation and bifurcation analysis of XPP .ode models.");
            testCase.verifySubstring(description, ...
                "This package runs on Windows, Linux, macOS on Apple silicon and macOS on Intel.");
            testCase.verifySubstring(description, ...
                "For maps it iterates the model, follows fixed points and period-k " + ...
                "points in one parameter, detects their fold, period-doubling and " + ...
                "Neimark-Sacker points, follows those points in two parameters, and " + ...
                "draws cobweb plots.");
            for text = [summary, description]
                testCase.verifyNotEmpty(char(text));
                testCase.verifyEmpty(regexpi(text, ...
                    'maci64|matcont', "once"));
                testCase.verifyTrue(all(double(char(text)) < 128), ...
                    "text must be ASCII (no em dashes): " + text);
            end
        end

        function packageHasNoDotfilesOrStrayBinaries(testCase)
            testCase.build();
            names = testCase.unpack();
            leafs = regexp(names, '[^/]*$', "match", "once");
            testCase.verifyFalse(any(startsWith(leafs, ".")), ...
                "package contains a dotfile");
            % Each platform folder holds its own two binaries and nothing else;
            % both Mac folders hold a .dylib.
            ext = ["dll", "mexw64", "so", "mexa64", "mexmaca64", "mexmaci64"];
            dirs = ["win64", "win64", "glnxa64", "glnxa64", "maca64", "maci64"];
            for k = 1:numel(ext)
                hits = names(endsWith(names, "." + ext(k)));
                testCase.verifyEqual(numel(hits), 1, "." + ext(k));
                testCase.verifyTrue(all(startsWith(hits, "+phasecont/+internal/+gw" + dirs(k) + "/private/")), ...
                    "." + ext(k) + " outside the private folder of " + dirs(k));
            end
            hits = sort(names(endsWith(names, ".dylib")));
            testCase.verifyEqual(hits, ["+phasecont/+internal/+gwmaca64/private/libpckern.dylib"; "+phasecont/+internal/+gwmaci64/private/libpckern.dylib"]);
        end

        function engineFilesSitOnlyInPrivateFolders(testCase)
            % A pckern file on the toolbox path could be shadowed from the
            % current folder; one in a private folder cannot (see
            % phasecont.internal.gateway). No engine file may sit anywhere else,
            % and each platform package holds the caller for its private folder.
            testCase.build();
            names = testCase.unpack();
            engine = names(contains(names, "pckern"));
            testCase.verifyNotEmpty(engine);
            testCase.verifyTrue(all(contains(engine, "/private/")), ...
                "an engine file is outside a private folder");
            testCase.verifyTrue(all(startsWith(engine, "+phasecont/+internal/+gw")), ...
                "an engine file is outside the platform packages");
            for p = ["win64", "glnxa64", "maca64", "maci64"]
                testCase.verifyTrue(any(names == "+phasecont/+internal/+gw" + p + "/call.m"), p);
            end
        end

        function licenseFilesMatchTheirSources(testCase)
            testCase.build();
            [~, folder] = testCase.unpack();
            pairs = {"LICENSE", fullfile(testCase.Root, "LICENSE"); ...
                "THIRD_PARTY_NOTICES.md", ...
                fullfile(testCase.Root, "THIRD_PARTY_NOTICES.md"); ...
                "THIRD_PARTY_LICENSES.txt", testCase.LicensesFile};
            for k = 1:size(pairs, 1)
                testCase.verifyEqual( ...
                    readBytes(fullfile(folder, "fsroot", pairs{k, 1})), ...
                    readBytes(pairs{k, 2}), pairs{k, 1});
            end
        end

        function buildfileDefinesVersionAndUuid(testCase)
            text = string(fileread(fullfile(testCase.Root, "buildfile.m")));
            testCase.verifyTrue(~isempty(regexp(text, ...
                'function\s+\w+\s*=\s*toolboxVersion[^\n]*\n(\s*%[^\n]*\n)*\s*\w+\s*=\s*"1\.1\.0"\s*;', ...
                "once")), "toolboxVersion must return ""1.1.0""");
            uuid = regexp(text, ...
                'function\s+\w+\s*=\s*toolboxUuid[^\n]*\n(?:\s*%[^\n]*\n)*\s*\w+\s*=\s*"([^"]*)"', ...
                "tokens", "once");
            testCase.verifyNotEmpty(uuid);
            testCase.verifyEqual(uuid(1), "1abed604-32e4-4ec7-9cea-49389af763ff");
            testCase.verifyTrue(~isempty(regexp(uuid(1), ...
                '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', "once")));
        end
    end

    methods
        function work = prepareStage(testCase)
            % Stage with a marker inside it and a sibling next to package/.
            % Returns the folder that holds package/.
            mkdir(testCase.Stage);
            writelines("m", fullfile(testCase.Stage, "marker.txt"));
            work = fullfile(testCase.Temp);
            writelines("s", fullfile(work, "sibling.txt"));
            writelines("s", fullfile(work, "package", "sibling.txt"));
        end

        function root = makeRoot(testCase, name)
            % Small repo root: one class file, one example, the two license
            % files packageToolbox needs.
            root = fullfile(testCase.Temp, name);
            mkdir(fullfile(root, "toolbox", "+phasecont"));
            mkdir(fullfile(root, "toolbox", "examples"));
            writelines("x", fullfile(root, "toolbox", "+phasecont", "f.m"));
            writelines("x", fullfile(root, "toolbox", "examples", "ex.m"));
            writelines("x", fullfile(root, "LICENSE"));
            writelines("x", fullfile(root, "THIRD_PARTY_NOTICES.md"));
        end

        function verifyIntact(testCase, work)
            testCase.verifyTrue(isfile(fullfile(testCase.Stage, "marker.txt")), ...
                "stage marker was deleted");
            testCase.verifyTrue(isfile(fullfile(work, "sibling.txt")), ...
                "sibling of package/ was deleted");
            testCase.verifyTrue(isfile(fullfile(work, "package", "sibling.txt")), ...
                "sibling inside package/ was deleted");
            testCase.verifyTrue(isfile(testCase.BinFolder + "/win64/pckern.dll"));
        end

        function file = build(testCase, omit, override)
            % Call packageToolbox with the test inputs. omit names inputs to
            % leave out; override is a struct of replacement values.
            arguments
                testCase
                omit (1,:) string = strings(1, 0)
                override (1,1) struct = struct()
            end
            args = struct(Root = testCase.Root, StageFolder = testCase.Stage, ...
                OutputFile = testCase.Output, Version = testCase.Version, ...
                Identifier = testCase.Identifier, BinFolder = testCase.BinFolder, ...
                Platforms = testCase.Platforms, LicensesFile = testCase.LicensesFile);
            for f = string(fieldnames(override))'
                args.(f) = override.(f);
            end
            args = rmfield(args, omit);
            nv = namedargs2cell(args);
            file = packageToolbox(nv{:});
        end

        function [names, folder] = unpack(testCase)
            % Copy to .zip (unzip wants that extension), extract, list files.
            zipFile = fullfile(testCase.Temp, "copy.zip");
            copyfile(testCase.Output, zipFile);
            folder = fullfile(testCase.Temp, "unpacked");
            if isfolder(folder)
                rmdir(folder, "s");
            end
            unzip(zipFile, folder);
            listing = dir(fullfile(folder, "**", "*"));
            listing = listing(~[listing.isdir]);
            full = string(fullfile({listing.folder}, {listing.name}));
            rel = extractAfter(full, strlength(folder) + 1);
            rel = replace(rel, "\", "/");
            names = rel(startsWith(rel, "fsroot/"));
            names = extractAfter(names, "fsroot/");
            names = names(:);
        end
    end
end

function writeBytes(file, bytes)
fid = fopen(file, "w");
fwrite(fid, bytes, "uint8");
fclose(fid);
end

function bytes = readBytes(file)
fid = fopen(file, "r");
bytes = fread(fid, Inf, "uint8=>uint8");
fclose(fid);
end

function doc = readMetadata(folder, name)
% Parse a metadata file, so the checks do not depend on how the XML is
% spelled (attribute order, quote style, white space).
doc = parseFile(matlab.io.xml.dom.Parser, fullfile(folder, "metadata", name));
end

function value = tagText(doc, tag)
% Text content of the first element with this tag name (a prefixed name such
% as cp:version is matched as written)
nodes = getElementsByTagName(doc, tag);
if getLength(nodes) == 0
    value = "<absent>";
else
    value = strtrim(string(getTextContent(item(nodes, 0))));
end
end

function value = attribute(doc, name)
% Value of this attribute on the first element that has it
nodes = getElementsByTagName(doc, "*");
value = "<absent>";
for k = 0:getLength(nodes) - 1
    el = item(nodes, k);
    if hasAttribute(el, name)
        value = string(getAttribute(el, name));
        return
    end
end
end
