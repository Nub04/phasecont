classdef RunBoundedTest < matlab.unittest.TestCase
    % Tests phasecont.internal.runBounded with small system programs, so
    % no TeX install is needed. Every test skips when MATLAB has no JVM.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.assumeTrue(usejava("jvm"), "MATLAB runs without a JVM");
        end
    end

    methods (Test)
        function finiteLimitStopsAProgramThatDoesNotEnd(testCase)
            clock = tic;
            r = phasecont.internal.runBounded(RunBoundedTest.sleeper(60), ...
                string(tempdir), 1);
            testCase.verifyLessThan(toc(clock), 30);
            testCase.verifyTrue(r.TimedOut);
            testCase.verifyEqual(r.Status, -1);
        end

        function finiteLimitLeavesAFastProgramAlone(testCase)
            r = phasecont.internal.runBounded(["whoami"], string(tempdir), 60);
            testCase.verifyFalse(r.TimedOut);
            testCase.verifyEqual(r.Status, 0);
            testCase.verifyNotEmpty(strtrim(r.Output));
        end

        function infiniteLimitRunsThroughTheJvmWithoutAWarning(testCase)
            testCase.verifyWarningFree(@() phasecont.internal.runBounded( ...
                ["whoami"], string(tempdir), Inf));
            r = phasecont.internal.runBounded(["whoami"], string(tempdir), Inf);
            testCase.verifyFalse(r.TimedOut);
            testCase.verifyEqual(r.Status, 0);
            testCase.verifyNotEmpty(strtrim(r.Output));
        end

        function infiniteLimitWaitsForAProgramThatTakesAWhile(testCase)
            clock = tic;
            r = phasecont.internal.runBounded(RunBoundedTest.sleeper(2), ...
                string(tempdir), Inf);
            testCase.verifyGreaterThanOrEqual(toc(clock), 1.5);
            testCase.verifyFalse(r.TimedOut);
            testCase.verifyEqual(r.Status, 0);
        end

        function infiniteLimitTakesTheJvmRouteNotSystem(testCase)
            % The system route refuses an argument with a space and raises
            % badArgument. The JVM route passes it on, whoami fails on it, and
            % the call returns that exit code.
            r = phasecont.internal.runBounded(["whoami", "a b"], ...
                string(tempdir), Inf);
            testCase.verifyNotEqual(r.Status, 0);
            testCase.verifyNotEqual(r.Status, -1);
            testCase.verifyFalse(r.TimedOut);
        end

        function aProgramThatIsNotFoundRaisesNoProgram(testCase)
            % No fallback to SYSTEM, for Inf and for a finite limit alike.
            name = "phasecont-no-such-program";
            testCase.verifyError(@() phasecont.internal.runBounded( ...
                name, string(tempdir), Inf), "phasecont:internal:noProgram");
            testCase.verifyError(@() phasecont.internal.runBounded( ...
                name, string(tempdir), 30), "phasecont:internal:noProgram");
        end

        function aProgramPlantedInTheFolderNeverRuns(testCase)
            % A file named like the program, in the folder the program runs
            % in but not on PATH, must not run on either route.
            folder = string(tempname(tempdir));
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            marker = fullfile(folder, "planted-ran.txt");
            name = "pcplanted";
            if ispc
                file = fullfile(folder, name + ".bat");
                body = "@echo ran> """ + marker + """" + newline;
            else
                file = fullfile(folder, name);
                body = "#!/bin/sh" + newline + "echo ran > '" + marker + "'" + newline;
            end
            fid = fopen(file, "w");
            fprintf(fid, "%s", body);
            fclose(fid);
            if ~ispc
                fileattrib(char(file), "+x");
            end
            for limit = [Inf, 30]
                testCase.verifyError(@() phasecont.internal.runBounded( ...
                    name, folder, limit), "phasecont:internal:noProgram");
            end
            testCase.verifyFalse(isfile(marker));
        end

        function everyExitLeavesNoOutputFileInTheTempFolder(testCase)
            % The output file is deleted after the program stops, on a normal
            % end, on a timeout and when the program cannot start.
            before = string({dir(fullfile(tempdir, "tp*.txt")).name});
            phasecont.internal.runBounded(["whoami"], string(tempdir), Inf);
            phasecont.internal.runBounded(RunBoundedTest.sleeper(60), ...
                string(tempdir), 1);
            try
                phasecont.internal.runBounded("pc-no-such-program-xyz", ...
                    string(tempdir), Inf);
            catch
                % noProgram is expected. Only the temp folder matters here.
            end
            after = string({dir(fullfile(tempdir, "tp*.txt")).name});
            testCase.verifyEmpty(setdiff(after, before));
        end

        function aCmdWrapperOnThePathStartsOnWindows(testCase)
            testCase.assumeTrue(ispc, "Only Windows needs the lookup");
            folder = string(tempname(tempdir));
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            fid = fopen(fullfile(folder, "pcwrapper.cmd"), "w");
            fprintf(fid, "@echo wrapper says hi\r\n");
            fclose(fid);
            oldPath = getenv("PATH");
            setenv("PATH", folder + ";" + oldPath);
            testCase.addTeardown(@() setenv("PATH", oldPath));
            testCase.verifyWarningFree(@() phasecont.internal.runBounded( ...
                ["pcwrapper"], string(tempdir), 60));
            r = phasecont.internal.runBounded(["pcwrapper"], string(tempdir), 60);
            testCase.verifyEqual(r.Status, 0);
            testCase.verifySubstring(r.Output, "wrapper says hi");
            testCase.verifyFalse(r.TimedOut);
        end

        function aTimeoutStopsTheChildOfACmdWrapper(testCase)
            % cmd.exe runs the wrapper and ping runs as its child. If the
            % child outlived the timeout it would hold the output file open,
            % so the delete would warn and leave the file behind.
            testCase.assumeTrue(ispc, "Only Windows runs .cmd wrappers");
            folder = string(tempname(tempdir));
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            fid = fopen(fullfile(folder, "pcsleeper.cmd"), "w");
            fprintf(fid, "@ping -n 61 127.0.0.1\r\n");
            fclose(fid);
            oldPath = getenv("PATH");
            setenv("PATH", folder + ";" + oldPath);
            testCase.addTeardown(@() setenv("PATH", oldPath));
            before = string({dir(fullfile(tempdir, "tp*.txt")).name});
            clock = tic;
            r = testCase.verifyWarningFree(@() phasecont.internal.runBounded( ...
                ["pcsleeper"], string(tempdir), 1));
            testCase.verifyLessThan(toc(clock), 30);
            testCase.verifyTrue(r.TimedOut);
            testCase.verifyEqual(r.Status, -1);
            after = string({dir(fullfile(tempdir, "tp*.txt")).name});
            testCase.verifyEmpty(setdiff(after, before));
        end

        function aTimeoutStopsTheChildOfAShellScript(testCase)
            % sh runs the script and sleep runs as its child. On Java 8 (the
            % JVM of R2025b) the child is found from ps; on later JVMs from
            % Process.toHandle.
            testCase.assumeFalse(ispc, "The Windows test above covers cmd");
            [folder, pidFile] = RunBoundedTest.treeScript(testCase, "pcshsleeper");
            oldPath = getenv("PATH");
            setenv("PATH", folder + ":" + oldPath);
            testCase.addTeardown(@() setenv("PATH", oldPath));
            clock = tic;
            r = testCase.verifyWarningFree(@() phasecont.internal.runBounded( ...
                ["pcshsleeper"], folder, 1));
            testCase.verifyLessThan(toc(clock), 30);
            testCase.verifyTrue(r.TimedOut);
            testCase.verifyEqual(r.Status, -1);
            testCase.verifyFalse(RunBoundedTest.childAlive(pidFile));
        end

        function aMemoryLimitStopsAProgramThatGrows(testCase)
            % The program holds over 100 MB and then sleeps for 60 s, as a
            % compiler that takes more memory than it is allowed. It fails on
            % 42d9577b, where runBounded has no memory limit (too many
            % arguments) and a compiler's memory was not limited.
            clock = tic;
            r = phasecont.internal.runBounded(RunBoundedTest.hog(), ...
                string(tempdir), 50, false, 100);
            testCase.verifyLessThan(toc(clock), 40);
            testCase.verifyTrue(r.MemoryExceeded);
            testCase.verifyFalse(r.TimedOut);
            testCase.verifyEqual(r.Status, -1);
            testCase.verifyGreaterThan(r.PeakMiB, 100);
        end

        function aMemoryLimitLeavesAProgramUnderItAlone(testCase)
            % The sampler must run and read a value: on Windows the first
            % sample is at 5 s, so the program lives 8 s there. It fails on
            % 42d9577b with "too many arguments".
            seconds = 3;
            if ispc
                seconds = 8;
            end
            r = phasecont.internal.runBounded(RunBoundedTest.sleeper(seconds), ...
                string(tempdir), 60, false, 4096);
            testCase.verifyFalse(r.MemoryUnknown);
            testCase.verifyFalse(isnan(r.PeakMiB));
            testCase.verifyFalse(r.MemoryExceeded);
            testCase.verifyFalse(r.TimedOut);
            testCase.verifyEqual(r.Status, 0);
        end

        function theTimeLimitStillWorksNextToAMemoryLimit(testCase)
            clock = tic;
            r = phasecont.internal.runBounded(RunBoundedTest.sleeper(60), ...
                string(tempdir), 2, false, 4096);
            testCase.verifyLessThan(toc(clock), 30);
            testCase.verifyTrue(r.TimedOut);
            testCase.verifyFalse(r.MemoryExceeded);
        end

        function processTreeMemoryReadsARunningProgram(testCase)
            list = java.util.ArrayList();
            argv = RunBoundedTest.sleeper(20);
            argv(1) = phasecont.internal.findProgram(argv(1));
            for k = 1:numel(argv)
                list.add(char(argv(k)));
            end
            proc = java.lang.ProcessBuilder(list).start();
            testCase.addTeardown(@() proc.destroyForcibly());
            scratch = string(tempname);
            mkdir(scratch);
            testCase.addTeardown(@() rmdir(scratch, "s"));
            mib = phasecont.internal.processTreeMemory(proc, argv(1), scratch);
            testCase.verifyGreaterThan(mib, 0);
            testCase.verifyLessThan(mib, 4096);
            proc.destroyForcibly();
            proc.waitFor(5, java.util.concurrent.TimeUnit.SECONDS);
            testCase.verifyTrue(isnan(phasecont.internal.processTreeMemory( ...
                proc, argv(1), scratch)));
        end

        function theFallbackRouteStopsTheChildToo(testCase)
            % Route="fallback" takes the operating-system route of Java 8 on
            % any JVM: Win32_Process and taskkill /T, or ps and kill.
            % The child runs for 20 s, so a failed stop leaves nothing behind
            % for long: the teardown waits for it to end before the folder
            % is removed (on Linux and macOS treeScript kills it).
            [folder, pidFile, program] = RunBoundedTest.treeScript(testCase, "pctree", 20);
            out = fullfile(folder, "out.txt");
            proc = RunBoundedTest.startJava(program, folder, out);
            testCase.addTeardown(@() proc.destroyForcibly());
            if ispc
                testCase.addTeardown(@() RunBoundedTest.waitUntilDeleted(out, 25));
            end
            RunBoundedTest.waitForChild(proc, pidFile);
            [complete, reason] = phasecont.internal.stopProcessTree(proc, program, ...
                Route = "fallback");
            testCase.verifyTrue(complete, reason);
            testCase.verifyTrue(proc.waitFor(5, java.util.concurrent.TimeUnit.SECONDS));
            if ispc
                % ping holds the output file while it runs.
                RunBoundedTest.waitUntilDeleted(out, 5);
                testCase.verifyFalse(isfile(out));
            else
                testCase.verifyFalse(RunBoundedTest.childAlive(pidFile));
            end
        end

        function theFallbackRouteSaysSoWhenItFindsNoTree(testCase)
            % On Windows the root is the child of MATLAB whose command line
            % holds the program. A program name that matches none stops only
            % the main program and returns false.
            testCase.assumeTrue(ispc, "Only Windows matches by command line");
            % ping runs for 5 s here, so the child it leaves ends by itself
            % before the folder is removed.
            [folder, ~, program] = RunBoundedTest.treeScript(testCase, "pclost", 5);
            out = fullfile(folder, "out.txt");
            proc = RunBoundedTest.startJava(program, folder, out);
            testCase.addTeardown(@() RunBoundedTest.waitUntilDeleted(out, 15));
            pause(1.5);
            [complete, reason] = phasecont.internal.stopProcessTree(proc, ...
                program + "-not-this-one", Route = "fallback");
            testCase.verifyFalse(complete);
            testCase.verifySubstring(reason, "no process started by this MATLAB runs");
            testCase.verifyTrue(proc.waitFor(5, java.util.concurrent.TimeUnit.SECONDS));
        end

        function anEndedProgramNeedsNoStopping(testCase)
            folder = string(tempname(tempdir));
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            program = phasecont.internal.findProgram("whoami");
            proc = RunBoundedTest.startJava(program, folder, fullfile(folder, "out.txt"));
            testCase.assertTrue(proc.waitFor(10, java.util.concurrent.TimeUnit.SECONDS));
            for route = ["auto", "fallback"]
                testCase.verifyTrue(phasecont.internal.stopProcessTree(proc, ...
                    program, Route = route));
            end
        end
    end

    methods (Static, Access = private)
        function [folder, pidFile, program] = treeScript(testCase, name, seconds)
            % A script that starts a child that runs for SECONDS (default 60).
            % On Linux and macOS the script writes the child's process id to
            % pidFile.
            arguments
                testCase
                name (1,1) string
                seconds (1,1) double = 60
            end
            folder = string(tempname(tempdir));
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            pidFile = fullfile(folder, "child.pid");
            if ispc
                program = fullfile(folder, name + ".cmd");
                body = "@ping -n " + (seconds + 1) + " 127.0.0.1" + sprintf("\r\n");
            else
                program = fullfile(folder, name);
                body = "#!/bin/sh" + newline + "sleep " + seconds + " &" + newline + ...
                    "echo $! > '" + pidFile + "'" + newline + "wait" + newline;
            end
            fid = fopen(program, "w");
            fprintf(fid, "%s", body);
            fclose(fid);
            if ~ispc
                fileattrib(char(program), "+x");
                testCase.addTeardown(@() RunBoundedTest.killChild(pidFile));
            end
        end

        function proc = startJava(program, folder, out)
            list = java.util.ArrayList();
            list.add(char(program));
            builder = java.lang.ProcessBuilder(list);
            builder.directory(java.io.File(char(folder)));
            builder.redirectErrorStream(true);
            builder.redirectOutput(java.io.File(char(out)));
            proc = builder.start();
        end

        function waitForChild(proc, pidFile)
            % Until the child runs: ping needs no file, so Windows waits a
            % fixed time.
            if ispc
                pause(1.5);
                return
            end
            clock = tic;
            while ~(isfile(pidFile) && strtrim(fileread(pidFile)) ~= "") && toc(clock) < 10
                pause(0.05);
            end
            assert(proc.isAlive(), "The script ended early.");
        end

        function alive = childAlive(pidFile)
            % True when the process in pidFile still runs 5 s after the stop.
            pid = str2double(strtrim(fileread(pidFile)));
            clock = tic;
            alive = true;
            while toc(clock) < 5
                if system(sprintf("kill -0 %d 2>/dev/null", pid)) ~= 0
                    alive = false;
                    return
                end
                pause(0.1);
            end
        end

        function killChild(pidFile)
            if isfile(pidFile)
                pid = str2double(strtrim(fileread(pidFile)));
                if ~isnan(pid)
                    system(sprintf("kill -9 %d 2>/dev/null", pid));
                end
            end
        end

        function waitUntilDeleted(file, seconds)
            % Delete FILE, trying for up to SECONDS while a process holds it.
            clock = tic;
            state = warning("off", "MATLAB:DELETE:Permission");
            restore = onCleanup(@() warning(state));
            while isfile(file) && toc(clock) < seconds
                delete(file);
                pause(0.1);
            end
        end

        function argv = hog()
            % A program that holds over 100 MB and then sleeps for 60 s. On Linux and
            % macOS the sleep is a child process; on Windows it is the same process.
            if ispc
                argv = ["powershell", "-NoProfile", "-NonInteractive", "-Command", ...
                    "$a = [string]::new([char]'x', 150000000); Start-Sleep -Seconds 60"];
            else
                argv = ["awk", "BEGIN { s = ""x""; while (length(s) < 100000000) s = s s; system(""sleep 60"") }"];
            end
        end

        function argv = sleeper(seconds)
            % A program that ends only after SECONDS, on every platform.
            if ispc
                argv = ["ping", "-n", string(seconds + 1), "127.0.0.1"];
            else
                argv = ["sleep", string(seconds)];
            end
        end
    end
end
