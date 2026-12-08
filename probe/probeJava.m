function probeJava
% Throwaway probe: what this MATLAB's JVM offers for stopping a process tree.
say("MATLAB %s | %s", version, computer);
say("JAVA %s", version("-java"));
mpid = feature("getpid");
say("MATLABPID %d", mpid);
folder = string(tempname); mkdir(folder);
if ispc
    script = fullfile(folder, "pcprobe.cmd");
    write(script, "@ping -n 40 127.0.0.1" + sprintf("\r\n"));
else
    script = fullfile(folder, "pcprobe.sh");
    write(script, "#!/bin/sh" + newline + "sleep 40" + newline + "true" + newline);
    system("chmod +x '" + script + "'");
end

% Run A: control. destroyForcibly alone; does the grandchild survive?
proc = start(script);
pause(2);
say("CLASS %s", char(proc.getClass().getName()));
try, proc.toHandle(); say("TOHANDLE ok"); catch e, say("TOHANDLE err %s", firstLine(e.message)); end
try, say("PID() %d", proc.pid()); catch e, say("PID() err %s", firstLine(e.message)); end
fs = proc.getClass().getDeclaredFields();
for k = 1:numel(fs), say("FIELD %s", char(fs(k).toString())); end
for name = ["pid", "handle"]
    try
        f = proc.getClass().getDeclaredField(name); f.setAccessible(true);
        say("REFLECT %s = %s", name, char(f.get(proc).toString()));
    catch e
        say("REFLECT %s err %s", name, firstLine(e.message));
    end
end
tree = listTree(mpid, script);
say("TREE-A %s", strjoin(string(tree), " "));
proc.destroyForcibly(); pause(1);
say("ALIVE-AFTER-DESTROY %s", strjoin(string(alive(tree)), " "));
killPids(tree);   % clean up

% Run B: fallback. Find the root by parent pid and command line, stop the tree.
proc = start(script);
pause(2);
t = tic;
tree = listTree(mpid, script);
say("TREE-B %s (lookup %.2f s)", strjoin(string(tree), " "), toc(t));
t = tic;
if ~isempty(tree)
    if ispc
        [s, o] = system(sprintf("taskkill /PID %d /T /F", tree(1)));
    else
        [s, o] = system("kill -9 " + strjoin(string(tree), " "));
    end
    say("KILL status %d (%.2f s) %s", s, toc(t), strtrim(o));
end
pause(1);
say("ALIVE-AFTER-TREEKILL %s", strjoin(string(alive(tree)), " "));
try, proc.destroyForcibly(); catch, end

% Run C: .NET WMI on Windows, timing only.
if ispc
    try
        t = tic;
        NET.addAssembly("System.Management");
        q = System.Management.ManagementObjectSearcher( ...
            sprintf("SELECT ProcessId FROM Win32_Process WHERE ParentProcessId=%d", mpid));
        n = q.Get().Count;
        say("NETWMI ok, %d children of MATLAB (%.2f s)", n, toc(t));
    catch e
        say("NETWMI err %s", firstLine(e.message));
    end
end
try, rmdir(folder, "s"); catch, end
say("DONE");
end

function proc = start(script)
list = java.util.ArrayList(); list.add(char(script));
b = java.lang.ProcessBuilder(list);
b.redirectErrorStream(true);
b.redirectOutput(java.io.File(char(string(tempname) + ".txt")));
proc = b.start();
end

function tree = listTree(mpid, script)
% Root = child of MATLAB whose command line holds SCRIPT; then all descendants.
tree = [];
if ispc
    ps = sprintf(['$p = @(Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId,CommandLine);' ...
        '$p | ForEach-Object { "{0}`t{1}`t{2}" -f $_.ProcessId,$_.ParentProcessId,$_.CommandLine }']);
    enc = matlab.net.base64encode(unicode2native(ps, "UTF-16LE"));
    [s, o] = system("powershell -NoProfile -NonInteractive -EncodedCommand " + enc);
    if s ~= 0, say("PS status %d %s", s, o); return; end
else
    [s, o] = system("ps -A -o pid= -o ppid= -o args=");
    if s ~= 0, say("PS status %d %s", s, o); return; end
end
lines = splitlines(string(o)); lines(strtrim(lines) == "") = [];
pid = zeros(numel(lines), 1); ppid = pid; args = strings(numel(lines), 1);
for k = 1:numel(lines)
    if ispc
        parts = split(lines(k), sprintf("\t"));
        if numel(parts) < 2, continue; end
        pid(k) = str2double(parts(1)); ppid(k) = str2double(parts(2));
        if numel(parts) >= 3, args(k) = strjoin(parts(3:end), " "); end
    else
        tok = regexp(strtrim(lines(k)), "^(\d+)\s+(\d+)\s*(.*)$", "tokens", "once");
        if isempty(tok), continue; end
        pid(k) = str2double(tok{1}); ppid(k) = str2double(tok{2}); args(k) = tok{3};
    end
end
kids = find(ppid == mpid);
for k = kids.'
    say("CHILD-OF-MATLAB %d %s", pid(k), args(k));
end
root = kids(contains(args(kids), script, IgnoreCase = true));
if isempty(root), say("NO ROOT"); return; end
tree = pid(root(end));
frontier = tree;
while ~isempty(frontier)
    next = pid(ismember(ppid, frontier)).';
    next = setdiff(next, tree);
    tree = [tree, next]; %#ok<AGROW>
    frontier = next;
end
for k = find(ismember(pid, tree)).'
    say("NODE %d<-%d %s", pid(k), ppid(k), args(k));
end
end

function a = alive(pids)
a = [];
for p = pids(:).'
    if ispc
        [~, o] = system(sprintf('tasklist /FI "PID eq %d" /NH', p));
        if contains(o, string(p)), a(end+1) = p; end %#ok<AGROW>
    else
        if system(sprintf("kill -0 %d 2>/dev/null", p)) == 0, a(end+1) = p; end %#ok<AGROW>
    end
end
end

function killPids(pids)
for p = pids(:).'
    if ispc, system(sprintf("taskkill /PID %d /F >NUL 2>&1", p)); else, system(sprintf("kill -9 %d 2>/dev/null", p)); end
end
end

function write(file, text)
fid = fopen(file, "w"); fwrite(fid, char(text)); fclose(fid);
end

function s = firstLine(m)
s = splitlines(string(m)); s = s(1);
end

function say(varargin)
fprintf("PROBE " + varargin{1} + "\n", varargin{2:end});
end
