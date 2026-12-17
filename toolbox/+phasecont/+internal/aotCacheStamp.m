function aotCacheStamp(folder, now)
%AOTCACHESTAMP Record that a cache key folder was used just now.
%   phasecont.internal.aotCacheStamp(FOLDER) writes the current time, as
%   POSIX seconds, into the small file use.stamp of FOLDER. aotCacheTrim
%   reads it to find the least recently used folder; the access time of the
%   file system is not used, since many systems do not keep it. NOW is the
%   time to write and defaults to the clock. A folder that does not exist
%   (another process evicted it) or a file that cannot be written is
%   ignored: the stamp only orders evictions.
arguments
    folder (1,1) string
    now (1,1) double = posixtime(datetime("now", TimeZone = "UTC"))
end
if ~isfolder(folder)
    return
end
fid = fopen(fullfile(folder, "use.stamp"), "w");
if fid < 0
    return
end
fprintf(fid, "%.3f", now);
fclose(fid);
end
