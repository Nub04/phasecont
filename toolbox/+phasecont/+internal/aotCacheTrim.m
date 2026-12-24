function [fits, report] = aotCacheTrim(root, cap, need, keep, clock)
%AOTCACHETRIM Reap old staging folders and evict old libraries.
%   [FITS, REPORT] = phasecont.internal.aotCacheTrim(ROOT, CAP, NEED, KEEP)
%   makes room in the AOT cache folder ROOT for a library of NEED bytes.
%   The caller holds the cache lock. It does two things.
%
%   Reaper. A folder of ROOT whose name is not a cache key (80 hex digits
%   and an underscore) is a staging folder of aotBuild. One whose last
%   change is 24 hours or more before the clock is deleted, since the
%   MATLAB that made it has died or could not stop its compiler. Younger
%   ones are left alone and count toward nothing.
%
%   A key folder with no library that is not in KEEP and has had no change
%   and no stamp for 24 hours is deleted the same way (REPORT.Reaped).
%
%   Eviction. The libraries of the key folders (files pcaot_*.<mexext>)
%   count toward CAP bytes. When they plus NEED pass CAP, key folders are
%   deleted oldest first, by the time in their use.stamp file (written by
%   aotCacheStamp; a folder without a stamp is the oldest; equal times go by
%   name), until NEED
%   fits. A folder named in KEEP (the key being admitted and the keys that
%   this process loaded) is never deleted. A folder that cannot be deleted,
%   such as one with a library that another Windows process has loaded, is
%   skipped. When the folders that may go would not free enough, nothing is
%   evicted. FITS tells whether NEED now fits under CAP.
%
%   Nothing outside ROOT is touched. An entry is used only when its
%   canonical path is ROOT/<name>, which refuses symbolic links and
%   junctions that lead elsewhere. CLOCK is a function handle that returns
%   POSIX seconds (default: the current time), so that tests do not wait.
%   REPORT has the string arrays Reaped, Evicted and Skipped (names).
arguments
    root (1,1) string
    cap (1,1) double
    need (1,1) double
    keep (1,:) string = strings(1, 0)
    clock (1,1) function_handle = @() posixtime(datetime("now", TimeZone = "UTC"))
end
keep = string(keep);
report = struct("Reaped", strings(1, 0), "Evicted", strings(1, 0), ...
    "Skipped", strings(1, 0));
rootCanon = string(java.io.File(char(root)).getCanonicalPath());
now = clock();
maxAge = 24 * 3600;
entries = dir(root);
entries = entries([entries.isdir]);
entries = entries(~ismember({entries.name}, {'.', '..'}));
isKey = ~cellfun(@isempty, regexp({entries.name}, '^[0-9a-f]{80}_', 'once'));

% Reaper: staging folders only.
for k = find(~isKey)
    name = string(entries(k).name);
    if ~insideRoot(rootCanon, name)
        report.Skipped(end + 1) = name;
        continue
    end
    if now - folderTime(entries(k)) >= maxAge
        if removeFolder(fullfile(root, name))
            report.Reaped(end + 1) = name;
        else
            report.Skipped(end + 1) = name;
        end
    end
end

% Eviction: key folders only.
names = strings(0, 1);
sizes = zeros(0, 1);
used = zeros(0, 1);
for k = find(isKey)
    name = string(entries(k).name);
    if ~insideRoot(rootCanon, name)
        report.Skipped(end + 1) = name;
        continue
    end
    libs = dir(fullfile(root, name, "pcaot_*." + mexext));
    stamp = readStamp(fullfile(root, name, "use.stamp"));
    if isempty(libs) && ~ismember(name, keep) ...
            && now - max(stamp, folderTime(entries(k))) >= maxAge
        % A key folder with no library (a leftover of a killed publish, or
        % only a stamp) counts toward nothing; remove it once it is old.
        if removeFolder(fullfile(root, name))
            report.Reaped(end + 1) = name;
        else
            report.Skipped(end + 1) = name;
        end
        continue
    end
    names(end + 1, 1) = name; %#ok<AGROW>
    sizes(end + 1, 1) = sum([libs.bytes]); %#ok<AGROW>
    used(end + 1, 1) = stamp; %#ok<AGROW>
end
total = sum(sizes);
fits = total + need <= cap;
if fits
    return
end
movable = ~ismember(names, keep);
if total - sum(sizes(movable)) + need > cap
    return      % evicting everything that may go would not be enough
end
% Oldest stamp first; equal stamps by name. sort is stable, so sorting the
% names first fixes the tie order whatever order dir returned.
[names, byName] = sort(names);
sizes = sizes(byName);
used = used(byName);
movable = movable(byName);
[~, order] = sort(used);
order = order(movable(order));
for k = order'
    if removeFolder(fullfile(root, names(k)))
        report.Evicted(end + 1) = names(k);
        total = total - sizes(k);
        if total + need <= cap
            break
        end
    else
        report.Skipped(end + 1) = names(k);
    end
end
fits = total + need <= cap;
end

function t = folderTime(entry)
% POSIX seconds of the last change of a dir entry.
t = posixtime(datetime(entry.datenum, ConvertFrom = "datenum", TimeZone = "local"));
end

function t = readStamp(file)
t = 0;
if isfile(file)
    try
        v = str2double(strtrim(fileread(file)));
        if isfinite(v)
            t = v;
        end
    catch
    end
end
end

function ok = insideRoot(rootCanon, name)
% True when root/name is a real folder of root: its canonical path is the
% canonical root and the name, and it is not a symbolic link.
p = java.io.File(char(fullfile(rootCanon, name)));
canon = string(p.getCanonicalPath());
want = string(fullfile(rootCanon, name));
if ispc
    same = strcmpi(canon, want);
else
    same = canon == want;
end
ok = same && ~java.nio.file.Files.isSymbolicLink(p.toPath());
end

function ok = removeFolder(folder)
% The libraries go first. One that cannot be deleted, as one that another
% Windows process has loaded, leaves the folder whole, so its record stays
% and the library is still used.
libs = dir(fullfile(folder, "pcaot_*." + mexext));
for k = 1:numel(libs)
    lib = fullfile(folder, libs(k).name);
    file = java.io.File(char(lib));
    file.setWritable(true);
    if ~file.delete() && isfile(lib)
        ok = false;
        return
    end
end
[ok, ~] = rmdir(folder, "s");
ok = ok && ~isfolder(folder);
end
