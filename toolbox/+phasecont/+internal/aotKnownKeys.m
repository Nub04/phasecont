function keep = aotKnownKeys(key, remember, windows)
%AOTKNOWNKEYS The cache keys that the eviction must not delete.
%   KEEP = phasecont.internal.aotKnownKeys(KEY) returns the key folders
%   that aotCacheTrim keeps: KEY (the one being admitted) and, on Windows,
%   every key this MATLAB process built or found, since Windows cannot
%   delete a library that is loaded. On Linux and macOS deleting a loaded
%   library only unlinks it and the mapping survives, so only KEY is kept
%   and the list does not grow. aotKnownKeys(KEY, true) also records KEY.
%   WINDOWS defaults to ispc and exists for tests.
arguments
    key (1,1) string
    remember (1,1) logical = false
    windows (1,1) logical = ispc
end
persistent seen
if isempty(seen)
    seen = strings(1, 0);
end
if windows && remember && ~any(seen == key)
    seen(end + 1) = key;
end
if windows
    keep = unique([seen, key], "stable");
else
    keep = key;
end
end
