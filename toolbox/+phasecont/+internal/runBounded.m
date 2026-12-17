function r = runBounded(argv, folder, timeout, requireLimit, memoryLimit)
%RUNBOUNDED Run a program in a folder and stop it after a time limit.
%   R = phasecont.internal.runBounded(ARGV, FOLDER, TIMEOUT) runs the
%   program ARGV(1) with the arguments ARGV(2:end) in FOLDER. It waits at
%   most TIMEOUT seconds. When the limit passes it stops the program and
%   every process the program started, then returns.
%
%   R = phasecont.internal.runBounded(ARGV, FOLDER, TIMEOUT, REQUIRELIMIT,
%   MEMORYLIMIT) also stops the program, and what it started, when the sum
%   of their resident memory passes MEMORYLIMIT MiB (Inf, the default, sets
%   no limit). Only a caller inside the toolbox uses it (aotBuild, for the
%   compiler). The sum comes from phasecont.internal.processTreeMemory about
%   once a second, or every 5 s on Windows, where one query takes 1.4 to
%   2.1 s and the query is stopped after 10 s. It is a sample, so a program that allocates faster than that
%   passes the limit unseen, and a sample that cannot be read counts for
%   nothing. After 5 samples in a row that cannot be read (no ps, a blocked
%   PowerShell) the call warns once with phasecont:aot:memoryUnknown and
%   sets R.MemoryUnknown, since the limit is then not in force. The time
%   limit is checked as before, between samples (a Windows sample blocks it
%   for 10 s at most). The wait
%   loop and the stop are those of the time limit.
%
%   R has the fields Status (the exit code, -1 when the program had to be
%   stopped), Output (what the program printed, standard output and error
%   together), TimedOut (true when the limit stopped it), MemoryExceeded
%   (true when the memory limit stopped it), MemoryUnknown (true when 5
%   samples in a row could not be read), PeakMiB (the largest sum read,
%   NaN when none was), KillIncomplete
%   (true when the limit stopped it but the processes it started could not
%   be found and may still run, so a caller must not delete the files they
%   write to) and Command (the command line, for display).
%
%   Base MATLAB has no way to put a limit on SYSTEM, and SYSTEM cannot be
%   interrupted. So the program starts through java.lang.ProcessBuilder in
%   the JVM of MATLAB, for a finite TIMEOUT and for Inf alike. The wait loop
%   pauses between checks, so Ctrl-C still works, and it stops the program
%   and what it started when it unwinds. TIMEOUT of Inf only turns the
%   clock off. No text goes through a shell on that route. What the program
%   prints goes to a temporary file in FOLDER, which is deleted when the
%   program has stopped.
%
%   On Windows, Java adds ".exe" to a bare program name and nothing else, so
%   a program that is a .cmd or .bat wrapper is not found. The name is
%   looked up with phasecont.internal.findProgram first, with PATHEXT as cmd
%   does but never in the current folder or FOLDER, and both routes below
%   get the full path. A name that is not found raises
%   phasecont:internal:noProgram and starts nothing.
%
%   SYSTEM is the fallback when MATLAB has no JVM or Java cannot start the
%   program. It cannot be stopped from here, and it needs every argument
%   after the first to hold letters, digits and _ - . / \ : = + only, and
%   the program path to hold no " or %, else
%   phasecont:internal:badArgument. A finite TIMEOUT cannot be enforced
%   there, so the call warns with phasecont:latex:noTimeout. TIMEOUT of Inf
%   asks for no limit, so it falls back without a warning.
%
%   phasecont.internal.stopProcessTree stops the program and what it
%   started. On Java 8, the JVM of MATLAB R2025b, it finds those processes
%   from the operating system. When it cannot, only the main program is
%   stopped, the call warns with phasecont:latex:killIncomplete and
%   R.KillIncomplete is true. The helper programs of stopProcessTree write
%   their output in FOLDER, never in the shared tempdir.
arguments
    argv (1,:) string {mustBeNonempty, mustBeNonmissing}
    folder (1,1) string {mustBeNonmissing}
    timeout (1,1) double {mustBePositive}
    requireLimit (1,1) logical = false
    memoryLimit (1,1) double {mustBePositive} = Inf
end

% Both routes get the absolute path. A bare name given to SYSTEM after the cd
% below would run a file of that name from FOLDER first on Windows.
program = phasecont.internal.findProgram(argv(1));
if program == ""
    error("phasecont:internal:noProgram", """%s"" is not on the path.", argv(1));
end
argv(1) = program;
command = quote(argv(1)) + strjoin(" " + argv(2:end), "");
r = struct("Status", -1, "Output", "", "TimedOut", false, ...
    "MemoryExceeded", false, "MemoryUnknown", false, "PeakMiB", NaN, ...
    "KillIncomplete", false, "Command", command);

if ~usejava("jvm")
    if requireLimit || ~isinf(memoryLimit)
        error("phasecont:internal:noTimeout", "Cannot enforce the process time limit without Java.");
    end
    if ~isinf(timeout)
        warning("phasecont:latex:noTimeout", ...
            "MATLAB runs without a JVM, so the time limit cannot be enforced.");
    end
    r = runUnbounded(r, argv, folder);
    return
end

% The output goes to a file in FOLDER and not in tempdir, which on Linux is a
% folder that all users share. A build folder is private to its user.
outFile = string(tempname(char(folder))) + ".txt";
try
    list = java.util.ArrayList();
    list.add(string(argv(1)));     % a one-character char would go in as a Character
    for k = 2:numel(argv)
        list.add(string(argv(k)));     % a one-character char would go in as a Character
    end
    builder = java.lang.ProcessBuilder(list);
    builder.directory(java.io.File(char(folder)));
    builder.redirectErrorStream(true);
    builder.redirectOutput(java.io.File(char(outFile)));
    proc = builder.start();
catch err
    if requireLimit || ~isinf(memoryLimit)
        deleteFile(outFile);
        rethrow(err);
    end
    if ~isinf(timeout)
        warning("phasecont:latex:noTimeout", ...
            "Java could not start ""%s"" (%s), so the time limit cannot be enforced.", ...
            argv(1), firstLine(err.message));
    end
    deleteFile(outFile);
    r = runUnbounded(r, argv, folder);
    return
end
% One handler, so that after Ctrl-C the program stops before its output file
% is deleted. Two handlers ran in the other order and left the file behind.
release = onCleanup(@() releaseRun(proc, argv(1), outFile, folder));
try
    proc.getOutputStream().close();     % no input is coming
catch
    % The program may already have ended.
end

clock = tic;
interval = 1;
if ispc
    interval = 5;
end
nextSample = interval;
sampleState = struct();
unreadable = 0;
while proc.isAlive()
    if toc(clock) >= timeout
        r.TimedOut = true;
        r.KillIncomplete = ~stopTree(proc, argv(1), folder);
        break
    end
    if ~isinf(memoryLimit) && toc(clock) >= nextSample
        [mib, sampleState] = phasecont.internal.processTreeMemory( ...
            proc, argv(1), folder, sampleState);
        nextSample = toc(clock) + interval;
        if isnan(mib)
            unreadable = unreadable + 1;
            if unreadable == 5
                r.MemoryUnknown = true;
                warning("phasecont:aot:memoryUnknown", ...
                    "The memory of ""%s"" could not be read 5 times in a row, so its memory limit is not in force.", ...
                    argv(1));
            end
        else
            unreadable = 0;
            r.PeakMiB = max([r.PeakMiB, mib]);
            if mib > memoryLimit
                r.MemoryExceeded = true;
                r.KillIncomplete = ~stopTree(proc, argv(1), folder);
                break
            end
        end
    end
    pause(0.05);
end
try
    proc.waitFor(5, java.util.concurrent.TimeUnit.SECONDS);
    if ~proc.isAlive() && ~r.TimedOut && ~r.MemoryExceeded
        r.Status = double(proc.exitValue());
    end
catch
    % Status stays -1.
end
r.Output = readOutput(outFile);
end

function r = runUnbounded(r, argv, folder)
if contains(argv(1), ["""", "%"])
    error("phasecont:internal:badArgument", ...
        "Without a time limit the program path may not hold "" or %%.");
end
for k = 2:numel(argv)
    if isempty(regexp(argv(k), "^[A-Za-z0-9_\-./\\:=+]+$", "once"))
        error("phasecont:internal:badArgument", ...
            "Without a time limit every argument after the first may hold letters, digits and _ - . / \\ : = + only.");
    end
end
here = pwd;
back = onCleanup(@() cd(here));
cd(folder);
command = r.Command;
if isunix
    command = "'" + replace(argv(1), "'", "'\''") + "'" + strjoin(" " + argv(2:end), "");
end
[status, out] = system(command);
clear back
r.Status = status;
r.Output = string(out);
end

function complete = stopTree(proc, program, folder)
% Stop the program and what it started. COMPLETE is false when the
% processes it started could not be found.
[complete, reason] = phasecont.internal.stopProcessTree(proc, program, Folder = folder);
if ~complete
    warning("phasecont:latex:killIncomplete", ...
        "Only ""%s"" was stopped, not the processes it started (%s).", ...
        program, reason);
end
end

function text = readOutput(file)
text = "";
if isfile(file)
    try
        text = string(fileread(file, Encoding = "UTF-8"));
    catch
        text = "";
    end
end
end

function releaseRun(proc, program, file, folder)
stopTree(proc, program, folder);
try
    proc.waitFor(5, java.util.concurrent.TimeUnit.SECONDS);
catch
    % The delete below warns if the program still holds the file.
end
deleteFile(file);
end

function deleteFile(file)
if ispc && usejava("jvm")
    % A compiler child can briefly retain the redirected output handle.
    path = java.io.File(char(file)).toPath();
    for attempt = 1:25
        try
            java.nio.file.Files.deleteIfExists(path);
            return
        catch
            pause(0.1);
        end
    end
end
if isfile(file)
    delete(file);
end
end

function s = quote(path)
s = """" + path + """";
end

function s = firstLine(message)
parts = splitlines(string(message));
s = parts(1);
end
