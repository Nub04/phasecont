classdef ProcessTempTest < matlab.unittest.TestCase
    % Tests the private-folder rules of the process helpers: where
    % stopProcessTree writes its helper output, the error id of
    % privateTempFolder, the KillIncomplete field of runBounded and the
    % copy route of aotPublish. No compiler and no engine are needed.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
        end
    end

    methods (Test)
        function privateTempFolderRaisesOneIdOnEveryPlatform(testCase)
            % A parent that is a file cannot hold a folder, on Windows and on
            % Unix. build.m documents phasecont:latex:writeFailed. On
            % c9fb04c3 the Windows branch raised phasecont:temp:createFailed.
            parent = string(tempname(tempdir)) + ".txt";
            fid = fopen(parent, "w");
            fclose(fid);
            testCase.addTeardown(@() delete(parent));
            testCase.verifyError(@() phasecont.internal.privateTempFolder(parent), ...
                "phasecont:latex:writeFailed");
            % A caller may name its own id (aotBuild uses phasecont:aot:compile).
            testCase.verifyError(@() phasecont.internal.privateTempFolder( ...
                parent, "phasecont:aot:compile"), "phasecont:aot:compile");
        end

        function privateTempFolderMakesAFreshFolder(testCase)
            folder = phasecont.internal.privateTempFolder();
            testCase.addTeardown(@() rmdir(folder, "s"));
            testCase.verifyTrue(isfolder(folder));
            testCase.verifyEmpty(setdiff(string({dir(folder).name}), [".", ".."]));
        end

        function helperOutputGoesToTheGivenFolderNotTempdir(testCase)
            % ps writes its table to a file in Folder. A Folder that does not
            % exist makes that impossible, so the stop reports that ps could
            % not start. Written to tempdir, ps would have worked. On
            % c9fb04c3 the Folder option does not exist, so the call errors.
            testCase.assumeTrue(isunix, "Unix route: ps and kill");
            testCase.assumeTrue(usejava("jvm"), "MATLAB runs without a JVM");
            proc = ProcessTempTest.startSleeper(30);
            testCase.addTeardown(@() proc.destroyForcibly());
            missing = fullfile(tempname(tempdir), "none");
            [complete, reason] = phasecont.internal.stopProcessTree(proc, "/bin/sleep", ...
                Route = "fallback", Folder = missing);
            testCase.verifyFalse(complete);
            testCase.verifySubstring(reason, "could not start");
            testCase.verifyTrue(proc.waitFor(5, java.util.concurrent.TimeUnit.SECONDS), ...
                "the main program is stopped even so");
        end

        function theGivenFolderIsLeftEmpty(testCase)
            testCase.assumeTrue(isunix, "Unix route: ps and kill");
            testCase.assumeTrue(usejava("jvm"), "MATLAB runs without a JVM");
            folder = phasecont.internal.privateTempFolder();
            testCase.addTeardown(@() rmdir(folder, "s"));
            proc = ProcessTempTest.startSleeper(30);
            testCase.addTeardown(@() proc.destroyForcibly());
            [complete, reason] = phasecont.internal.stopProcessTree(proc, "/bin/sleep", ...
                Route = "fallback", Folder = folder);
            testCase.verifyTrue(complete, reason);
            testCase.verifyFalse(proc.isAlive());
            testCase.verifyEmpty(setdiff(string({dir(folder).name}), [".", ".."]));
        end

        function aTimeoutResultTellsWhetherTheKillWasComplete(testCase)
            % On c9fb04c3 the result has no KillIncomplete field. Here the
            % tree is found, so it is false. A kill that cannot find the tree
            % sets it, and aotBuild then leaves its staging folder alone.
            testCase.assumeTrue(usejava("jvm"), "MATLAB runs without a JVM");
            folder = phasecont.internal.privateTempFolder();
            testCase.addTeardown(@() rmdir(folder, "s"));
            if ispc
                argv = ["ping", "-n", "60", "127.0.0.1"];
            else
                argv = ["sleep", "60"];
            end
            r = phasecont.internal.runBounded(argv, folder, 1);
            testCase.verifyTrue(r.TimedOut);
            testCase.verifyTrue(isfield(r, "KillIncomplete"));
            testCase.verifyFalse(r.KillIncomplete);
            r = phasecont.internal.runBounded(["whoami"], folder, 60);
            testCase.verifyFalse(r.TimedOut);
            testCase.verifyFalse(r.KillIncomplete);
        end

        function aotPublishCopiesWhenLinksAreNotUsed(testCase)
            % The route for a file system with no hard links. On c9fb04c3
            % aotPublish does not exist, and the link error was rethrown.
            [built, lib, dest] = ProcessTempTest.cacheFiles(testCase, "new");
            phasecont.internal.aotPublish(built, lib, UseLink = false);
            testCase.verifyEqual(ProcessTempTest.bytesOf(lib), uint8([1 2 3 4]));
            testCase.verifyTrue(isfile(built), "the built file stays");
            testCase.verifyEmpty(dir(fullfile(dest, "*.tmp")), "no temporary file is left");
        end

        function aotPublishLinksWhenItCan(testCase)
            [built, lib, dest] = ProcessTempTest.cacheFiles(testCase, "new");
            phasecont.internal.aotPublish(built, lib);
            testCase.verifyEqual(ProcessTempTest.bytesOf(lib), uint8([1 2 3 4]));
            testCase.verifyEmpty(dir(fullfile(dest, "*.tmp")));
        end

        function aotPublishNeverReplacesALibrary(testCase)
            for useLink = [false true]
                [built, lib, dest] = ProcessTempTest.cacheFiles(testCase, "old");
                phasecont.internal.aotPublish(built, lib, UseLink = useLink);
                testCase.verifyEqual(ProcessTempTest.bytesOf(lib), uint8([9 9]), ...
                    sprintf("UseLink = %d", useLink));
                testCase.verifyEmpty(dir(fullfile(dest, "*.tmp")));
            end
        end

        function aotPublishWrapsAFailedCopy(testCase)
            [~, lib, ~] = ProcessTempTest.cacheFiles(testCase, "new");
            gone = fullfile(fileparts(lib), "nothing-built.bin");
            testCase.verifyError(@() phasecont.internal.aotPublish(gone, lib, ...
                UseLink = false), "phasecont:aot:compile");
            testCase.verifyFalse(isfile(lib));
        end
    end

    methods (Static, Access = private)
        function proc = startSleeper(seconds)
            list = java.util.ArrayList();
            list.add("/bin/sleep");
            list.add(char(string(seconds)));
            builder = java.lang.ProcessBuilder(list);
            builder.redirectErrorStream(true);
            builder.redirectOutput(java.io.File("/dev/null"));
            proc = builder.start();
        end

        function [built, lib, dest] = cacheFiles(testCase, state)
            % A staging folder with a built file, and a cache folder that holds
            % a library already when STATE is "old".
            root = phasecont.internal.privateTempFolder();
            testCase.addTeardown(@() rmdir(root, "s"));
            staging = fullfile(root, "staging");
            dest = fullfile(root, "key");
            mkdir(staging);
            mkdir(dest);
            built = fullfile(staging, "pcaot_x." + mexext);
            lib = fullfile(dest, "pcaot_x." + mexext);
            ProcessTempTest.writeBytes(built, uint8([1 2 3 4]));
            if state == "old"
                ProcessTempTest.writeBytes(lib, uint8([9 9]));
            end
        end

        function writeBytes(file, bytes)
            fid = fopen(file, "w");
            fwrite(fid, bytes, "uint8");
            fclose(fid);
        end

        function bytes = bytesOf(file)
            fid = fopen(file, "r");
            bytes = fread(fid, Inf, "*uint8").';
            fclose(fid);
        end
    end
end
