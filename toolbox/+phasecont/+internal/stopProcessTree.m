function [complete, reason] = stopProcessTree(proc, program, options)
%STOPPROCESSTREE Stop a program that Java started, and every process it started.
%   [COMPLETE, REASON] = phasecont.internal.stopProcessTree(PROC, PROGRAM) stops the
%   java.lang.Process PROC and its descendants. PROGRAM is the full path that
%   was the first argument of the java.lang.ProcessBuilder that started PROC.
%   COMPLETE is false when the descendants could not be found, so that only
%   PROC itself was stopped, and REASON then says why in a few words (it is
%   "" otherwise). A PROC that has already ended returns true.
%
%   With Java 9 or later the descendants come from Process.toHandle. The JVM
%   of MATLAB R2025b is Java 8, which has no such call, so the tree is taken
%   from the operating system instead:
%     Windows: the processes whose parent is this MATLAB are listed from
%       Win32_Process (Get-CimInstance in PowerShell). The newest one whose
%       command line holds PROGRAM is the root, and taskkill /T /F stops it
%       and everything below it.
%     Linux and macOS: the process id is read from Process.pid or, on Java 8,
%       from the private pid field of java.lang.UNIXProcess. The descendants
%       come from ps -A -o pid= -o ppid=, and kill -KILL stops the root and
%       then each descendant.
%   Each of these helper programs runs through ProcessBuilder, with no shell,
%   for at most 10 seconds, except PowerShell, which gets 30 seconds since
%   its first start in a session can take several. On Windows they run by
%   their full path in the system folder, since Windows would otherwise look
%   in the current folder first.
%
%   COMPLETE = phasecont.internal.stopProcessTree(..., Route="fallback")
%   skips Process.toHandle and takes the operating-system route on any JVM,
%   so that tests can run it on Java 9 or later too.
%
%   The output of the helper programs goes to a file in a private folder,
%   never in the shared tempdir. FOLDER, a folder the caller owns (runBounded
%   passes its build folder), is used for it when given. Otherwise a private
%   folder is made for the call and removed at the end.
arguments
    proc
    program (1,1) string {mustBeNonmissing}
    options.Route (1,1) string {mustBeMember(options.Route, ["auto", "fallback"])} = "auto"
    options.Folder (1,1) string {mustBeNonmissing} = ""
end

complete = true;
reason = "";
if ~isAlive(proc)
    return
end
if options.Route == "auto"
    [listed, descendants] = javaDescendants(proc);
    if listed
        % Descendants are listed first, because a program that has died no
        % longer has any.
        destroy(proc);
        for k = 1:numel(descendants)
            destroy(descendants{k});
        end
        return
    end
end
scratch = options.Folder;
if scratch == ""
    try
        scratch = phasecont.internal.privateTempFolder();
        removeScratch = onCleanup(@() removeFolder(scratch)); %#ok<NASGU>
    catch err
        destroy(proc);
        complete = false;
        reason = "no private folder for the helper output (" + firstLine(err.message) + ")";
        return
    end
end
if ispc
    [complete, reason] = stopOnWindows(program, scratch);
else
    [complete, reason] = stopOnUnix(proc, scratch);
end
destroy(proc);     % in case the tree route left the root running
end

function [listed, descendants] = javaDescendants(proc)
listed = false;
descendants = {};
try
    it = proc.toHandle().descendants().iterator();
    while it.hasNext()
        descendants{end+1} = it.next(); %#ok<AGROW>
    end
    listed = true;
catch
    % Java 8: no Process.toHandle.
end
end

function [ok, reason] = stopOnWindows(program, scratch)
ok = false;
[root, reason] = windowsRoot(program, scratch);
if isnan(root)
    return
end
% taskkill exits with 128 when the root has ended since it was listed.
status = runHelper([systemFile("taskkill.exe"), "/PID", string(root), "/T", "/F"], 10, scratch);
ok = status == 0 || status == 128;
if ~ok
    reason = describe("taskkill", status, 10);
end
end

function [root, reason] = windowsRoot(program, scratch)
% The newest child of this MATLAB whose command line holds PROGRAM, leaving
% out this PowerShell query itself (also a child of MATLAB). Only a
% process id goes into the PowerShell text, and the match is made here.
root = NaN;
reason = "";
script = "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; " + ...
    "Get-CimInstance Win32_Process -Filter 'ParentProcessId=" + ...
    string(feature("getpid")) + "' | Where-Object { $_.ProcessId -ne $PID } | " + ...
    "ForEach-Object { [string]$_.ProcessId + " + ...
    "[char]9 + [string]$_.CreationDate.Ticks + [char]9 + [string]$_.CommandLine }";
encoded = matlab.net.base64encode(unicode2native(char(script), "UTF-16LE"));
powershell = systemFile(fullfile("WindowsPowerShell", "v1.0", "powershell.exe"));
[status, out] = runHelper([powershell, "-NoProfile", "-NonInteractive", ...
    "-EncodedCommand", string(encoded)], 30, scratch);
if status ~= 0
    reason = describe("PowerShell", status, 30);
    return
end
lines = splitlines(out);
pids = nan(numel(lines), 1);
ticks = -inf(numel(lines), 1);
commands = strings(numel(lines), 1);
for k = 1:numel(lines)
    parts = split(lines(k), char(9));
    if numel(parts) >= 3
        pids(k) = str2double(parts(1));
        ticks(k) = str2double(parts(2));
        commands(k) = strjoin(parts(3:end), char(9));
    end
end
ticks(isnan(ticks)) = -Inf;
% The path as given, then as Java spells it out (an 8.3 short name gets its
% long form), then the file name alone, which still only matches children of
% this MATLAB.
try
    canonical = string(java.io.File(char(program)).getCanonicalPath());
catch
    canonical = program;
end
[~, name, ext] = fileparts(program);
for needle = {[program, canonical], "\" + name + ext}
    hit = find(~isnan(pids) & contains(commands, needle{1}, IgnoreCase = true));
    if ~isempty(hit)
        [~, newest] = max(ticks(hit));
        root = pids(hit(newest));
        return
    end
end
reason = "no process started by this MATLAB runs " + name + ext;
end

function [ok, reason] = stopOnUnix(proc, scratch)
ok = false;
pid = unixPid(proc);
if isnan(pid)
    reason = "the process id is not readable";
    return
end
[status, out] = runHelper(["ps", "-A", "-o", "pid=", "-o", "ppid="], 10, scratch);
if status ~= 0
    reason = describe("ps", status, 10);
    return
end
table = sscanf(char(out), "%d");
if mod(numel(table), 2) ~= 0
    reason = "ps printed something other than pairs of process ids";
    return
end
table = reshape(table, 2, []);
tree = pid;
frontier = pid;
while ~isempty(frontier)
    next = setdiff(table(1, ismember(table(2, :), frontier)), tree);
    tree = [tree, next]; %#ok<AGROW>
    frontier = next;
end
% kill exits with 1 when one of the processes has ended since ps ran.
status = runHelper(["kill", "-KILL", string(tree)], 10, scratch);
ok = status == 0 || status == 1;
reason = "";
if ~ok
    reason = describe("kill", status, 10);
end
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

function reason = describe(name, status, limit)
switch status
    case -1
        reason = name + " could not start";
    case -2
        reason = name + " did not finish within " + limit + " s";
    otherwise
        reason = name + " exited with " + status;
end
end

function file = systemFile(name)
root = string(getenv("SystemRoot"));
if root == ""
    root = "C:\Windows";
end
file = fullfile(root, "System32", name);
end

function alive = isAlive(proc)
try
    alive = proc.isAlive();
catch
    alive = false;
end
end

function destroy(proc)
try
    proc.destroyForcibly();
catch
    % Already gone.
end
end

function deleteQuietly(file)
if isfile(file)
    state = warning("off", "MATLAB:DELETE:Permission");
    restore = onCleanup(@() warning(state));
    delete(file);
end
end

function removeFolder(folder)
if isfolder(folder)
    state = warning("off", "all");
    restore = onCleanup(@() warning(state));
    try
        rmdir(folder, "s");
    catch
        % A private, empty folder left behind is harmless.
    end
end
end

function s = firstLine(message)
parts = splitlines(string(message));
s = parts(1);
end
