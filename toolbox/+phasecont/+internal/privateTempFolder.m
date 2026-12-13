function folder = privateTempFolder(parent)
% Create a fresh directory without reusing an existing path.
if nargin == 0
    parent = tempdir;
end
folder = string(tempname(parent));
if ~isunix
    [ok, msg, id] = mkdir(folder);
    if ~ok || ~isempty(id)
        error("phasecont:temp:createFailed", "Cannot create private folder: %s", msg);
    end
    return
end
attempts = 3;
for k = 1:attempts
    [status, msg] = system("mkdir -m 700 -- '" + replace(folder, "'", "'\''") + "' 2>&1");
    if status == 0
        return
    end
    if k < attempts
        folder = string(tempname(parent));    % a fresh name, never the taken one
    end
end
error("phasecont:latex:writeFailed", ...
    "Cannot create the folder ""%s"": %s", folder, strtrim(string(msg)));
end

