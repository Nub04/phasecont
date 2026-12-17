function [mib, state] = processTreeMemory(proc, program, scratch, state)
%PROCESSTREEMEMORY Resident memory of a Java-started program and its descendants.
%   [MIB, STATE] = phasecont.internal.processTreeMemory(PROC, PROGRAM, SCRATCH, STATE)
%   returns the sum of the resident memory, in MiB, of the java.lang.Process
%   PROC and every process below it. PROGRAM is the full path that was the
%   first argument of the java.lang.ProcessBuilder that started PROC, and
%   SCRATCH is a folder the caller owns, where the output of the helper
%   programs goes (the caller passes a folder that only its user can write). Pass STATE = struct() on the
%   first call and the returned STATE on the next ones; it holds the process
%   id of the root once it is known. MIB is NaN when the tree cannot be read
%   (a helper failed, the process id is not readable, the program already
%   ended), and a caller must treat that as "unknown", not as zero.
%
%   Linux and macOS: ps -A -o pid= -o ppid= -o rss= (the resident set in
%   KiB), and the tree below the process id of PROC. The process id is read
%   as stopProcessTree reads it.
%   Windows: one PowerShell query of Win32_Process (WorkingSetSize), which
%   takes 1.4 to 2.1 s, so the caller should ask for it every few seconds
%   and not every second. A query that runs past 10 s is stopped and counts
%   as unknown, so one sample blocks the caller for 10 s at most. The root is the newest child of this MATLAB whose
%   command line holds PROGRAM, other than the query itself, as in stopProcessTree, and is remembered in
%   STATE.
%
%   This is a sample of the resident set, not a hard limit: a process that
%   allocates faster than the caller samples passes the limit unseen.
arguments
    proc
    program (1,1) string {mustBeNonmissing}
    scratch (1,1) string {mustBeNonmissing}
    state (1,1) struct = struct()
end
mib = NaN;
try
    if ~proc.isAlive()
        return
    end
catch
    return
end
if ispc
    [mib, state] = sampleWindows(program, scratch, state);
else
    mib = sampleUnix(proc, scratch);
end
end

function mib = sampleUnix(proc, scratch)
mib = NaN;
pid = unixPid(proc);
if isnan(pid)
    return
end
[status, out] = runHelper(["ps", "-A", "-o", "pid=", "-o", "ppid=", "-o", "rss="], 10, scratch);
if status ~= 0
    return
end
table = sscanf(char(out), "%d");
if isempty(table) || mod(numel(table), 3) ~= 0
    return
end
mib = treeSum(reshape(table, 3, []), pid) / 1024;     % KiB to MiB
end

function [mib, state] = sampleWindows(program, scratch, state)
mib = NaN;
script = "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; " + ...
    "$me = " + string(feature("getpid")) + "; " + ...
    "Get-CimInstance Win32_Process | ForEach-Object { [string]$_.ProcessId + [char]9 + " + ...
    "[string]$_.ParentProcessId + [char]9 + [string]$_.WorkingSetSize + [char]9 + " + ...
    "$(if ($_.ParentProcessId -eq $me -and $_.ProcessId -ne $PID) { [string]$_.CreationDate.Ticks + [char]9 + [string]$_.CommandLine } " + ...
    "else { '' }) }";
encoded = matlab.net.base64encode(unicode2native(char(script), "UTF-16LE"));
root = system32("WindowsPowerShell", "v1.0", "powershell.exe");
[status, out] = runHelper([root, "-NoProfile", "-NonInteractive", ...
    "-EncodedCommand", string(encoded)], 10, scratch);
if status ~= 0
    return
end
lines = splitlines(out);
n = numel(lines);
pids = nan(1, n);
ppids = nan(1, n);
bytes = nan(1, n);
ticks = -inf(1, n);
commands = strings(1, n);
for k = 1:n
    parts = split(lines(k), char(9));
    if numel(parts) >= 3
        pids(k) = str2double(parts(1));
        ppids(k) = str2double(parts(2));
        bytes(k) = str2double(parts(3));
    end
    if numel(parts) >= 5 && strlength(parts(4)) > 0
        ticks(k) = str2double(parts(4));
        commands(k) = strjoin(parts(5:end), char(9));
    end
end
ticks(isnan(ticks)) = -Inf;
valid = ~isnan(pids) & ~isnan(ppids);
% A remembered root counts only while a process with that id is still a
% child of this MATLAB, so a reused id is not taken for the compiler.
if isfield(state, "root") && any(pids(valid) == state.root & ppids(valid) == feature("getpid"))
    pid = state.root;
else
    try
        canonical = string(java.io.File(char(program)).getCanonicalPath());
    catch
        canonical = program;
    end
    [~, name, ext] = fileparts(program);
    pid = NaN;
    for needle = {[program, canonical], "\" + name + ext}
        hit = find(valid & contains(commands, needle{1}, IgnoreCase = true));
        if ~isempty(hit)
            [~, newest] = max(ticks(hit));
            pid = pids(hit(newest));
            break
        end
    end
    if isnan(pid)
        return
    end
    state.root = pid;
end
bytes(isnan(bytes)) = 0;
mib = treeSum([pids(valid); ppids(valid); bytes(valid)], pid) / 1024^2;
end

function total = treeSum(table, root)
% TABLE has the rows pid, ppid and size. The sum of the size over ROOT and
% every process below it.
tree = root;
frontier = root;
while ~isempty(frontier)
    next = setdiff(table(1, ismember(table(2, :), frontier)), tree);
    tree = [tree, next]; %#ok<AGROW>
    frontier = next;
end
total = sum(table(3, ismember(table(1, :), tree)));
end

function pid = unixPid(proc)
pid = NaN;
try
    pid = double(proc.pid());         % Java 9 or later
    return
catch
end
try
    field = proc.getClass().getDeclaredField("pid");   % Java 8 UNIXProcess
    field.setAccessible(true);
    pid = double(field.getInt(proc));
catch
end
end

function [status, out] = runHelper(argv, limit, scratch)
% Exit code and output of a short helper program, -1 and "" when it could not
% start, and -2 and "" when it ran past LIMIT seconds.
status = -1;
out = "";
file = string(tempname(char(scratch))) + ".txt";
cleanup = onCleanup(@() deleteQuietly(file));
try
    list = java.util.ArrayList();
    for k = 1:numel(argv)
        list.add(string(argv(k)));     % a one-character char would go in as a Character
    end
    builder = java.lang.ProcessBuilder(list);
    builder.redirectErrorStream(true);
    builder.redirectOutput(java.io.File(char(file)));
    helper = builder.start();
    helper.getOutputStream().close();
    if helper.waitFor(limit, java.util.concurrent.TimeUnit.SECONDS)
        status = double(helper.exitValue());
    else
        status = -2;
        helper.destroyForcibly();
        helper.waitFor(5, java.util.concurrent.TimeUnit.SECONDS);
        return
    end
    out = string(fileread(file, Encoding = "UTF-8"));
catch
    if status ~= -2
        status = -1;
    end
end
end

function file = system32(varargin)
root = string(getenv("SystemRoot"));
if root == ""
    root = "C:\Windows";
end
file = fullfile(root, "System32", varargin{:});
end

function deleteQuietly(file)
if isfile(file)
    state = warning("off", "MATLAB:DELETE:Permission");
    restore = onCleanup(@() warning(state));
    delete(file);
end
end
