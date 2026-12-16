function aotPublish(built, lib, options)
%AOTPUBLISH Put a built library in the cache folder without overwriting one.
%   phasecont.internal.aotPublish(BUILT, LIB) makes LIB, a path in an existing
%   folder, hold the finished file BUILT. The caller holds the cache lock.
%   A library that exists at LIB is never replaced, since another MATLAB
%   process may have loaded it. LIB then stays as it is and the call returns.
%
%   The file is hard linked when the file system allows it. Otherwise (some
%   network, FAT and exFAT folders, some sandboxes) it is copied into a
%   unique temporary name in the folder of LIB and renamed. Any failure of
%   that last route raises phasecont:aot:compile.
%
%   UseLink = false skips the hard link, so that tests can run the copy route.
arguments
    built (1,1) string
    lib (1,1) string
    options.UseLink (1,1) logical = true
end
if options.UseLink
    try
        java.nio.file.Files.createLink(java.io.File(char(lib)).toPath(), ...
            java.io.File(char(built)).toPath());
        return
    catch
        % Another process may have published it, or links are not available.
    end
end
if isfile(lib)
    return
end
tmp = string(tempname(char(fileparts(lib)))) + ".tmp";
removeTmp = onCleanup(@() deleteIfThere(tmp));
[ok, msg] = copyfile(built, tmp);
if ~ok
    error("phasecont:aot:compile", ...
        "Cannot copy the compiled library into the cache: %s", string(msg));
end
if isfile(lib)       % checked again, so that the rename never replaces a file
    return
end
[ok, msg] = movefile(tmp, lib);
if ~ok
    error("phasecont:aot:compile", ...
        "Cannot publish the compiled library %s: %s", lib, string(msg));
end
end

function deleteIfThere(file)
if isfile(file)
    delete(file);
end
end
