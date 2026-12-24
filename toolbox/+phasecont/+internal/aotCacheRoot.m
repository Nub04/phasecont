function root = aotCacheRoot()
%AOTCACHEROOT The folder that holds the compiled AOT libraries.
%   ROOT = phasecont.internal.aotCacheRoot() returns the cache folder and
%   creates it when it is missing. MATLAB loads the libraries in this
%   folder and removes folders in it, so it must be a folder of this user
%   and nobody else may be able to put a file there.
%
%   On Windows the folder is tempdir/phasecont-aot. It is refused when it
%   is a link or a junction to another place, or when its owner is not the
%   owner of a file that this MATLAB has just made in tempdir.
%
%   On macOS it is tempdir/phasecont-aot and on Linux, where tempdir is a
%   shared /tmp, it is tempdir/phasecont-aot-<uid>. On both it is created
%   with mode 700, and it is refused when it is a link, is not owned by the
%   current user or can be written by the group or others.
%
%   A refused folder raises phasecont:aot:cacheFolder, and the caller
%   falls back to the JIT.
if ispc
    root = windowsRoot();
    return
end
[status, uidText] = system("id -u");
uid = strtrim(string(uidText));
if status ~= 0 || isempty(regexp(uid, "^[0-9]+$", "once"))
    error("phasecont:aot:cacheFolder", "Cannot read the user id: %s", uidText);
end
if ismac
    name = "phasecont-aot";
    ownerAndMode = "stat -f '%u %Lp' '";
else
    name = "phasecont-aot-" + uid;
    ownerAndMode = "stat -c '%u %a' '";
end
root = string(fullfile(tempdir, name));
if contains(root, "'")
    error("phasecont:aot:cacheFolder", ...
        "The cache folder path contains a single quote: %s", root);
end
if ~isfolder(root)
    % One call sets the mode, so the folder is never visible with a looser
    % mode, and it fails if another user created the name first.
    system("mkdir -m 700 '" + root + "'");
end
[status, out] = system(ownerAndMode + root + "'");
if status ~= 0 || isLink(root) || ~phasecont.internal.aotCacheOwnerOk(out, uid)
    error("phasecont:aot:cacheFolder", ...
        "%s is a link, is not owned by user %s or can be written by others. Remove it.", ...
        root, uid);
end
end

function root = windowsRoot()
root = string(fullfile(tempdir, "phasecont-aot"));
if ~isfolder(root)
    mkdir(root);
end
% The canonical path follows a junction, which isSymbolicLink does not see.
canon = string(java.io.File(char(root)).getCanonicalPath());
want = string(fullfile(char(java.io.File(tempdir).getCanonicalPath()), ...
    'phasecont-aot'));
if ~strcmpi(canon, want) || isLink(root)
    error("phasecont:aot:cacheFolder", ...
        "%s is a link or a junction to another place. Remove it.", root);
end
probe = string(tempname);
fid = fopen(probe, "w");
if fid < 0
    error("phasecont:aot:cacheFolder", "Cannot write in %s.", tempdir);
end
fclose(fid);
removeProbe = onCleanup(@() delete(probe));
if owner(root) ~= owner(probe)
    error("phasecont:aot:cacheFolder", ...
        "%s is owned by another user. Remove it.", root);
end
end

function tf = isLink(folder)
tf = java.nio.file.Files.isSymbolicLink(java.io.File(char(folder)).toPath());
end

function name = owner(file)
path = java.io.File(char(file)).toPath();
options = javaArray('java.nio.file.LinkOption', 0);
name = string(java.nio.file.Files.getOwner(path, options).getName());
end
