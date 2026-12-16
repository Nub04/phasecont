function folder = privateTempFolder(parent, errorId)
% Create a fresh directory without reusing an existing path. Both platforms
% raise the same ERRORID when it cannot be made: phasecont:latex:writeFailed
% unless the caller passes another, which is the id that phasecont.latex.build
% documents.
if nargin < 1
    parent = tempdir;
end
if nargin < 2
    errorId = "phasecont:latex:writeFailed";
end
folder = string(tempname(parent));
if ~isunix
    [ok, msg, id] = mkdir(folder);
    if ~ok || ~isempty(id)
        error(errorId, "Cannot create the folder ""%s"": %s", folder, strtrim(string(msg)));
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
error(errorId, "Cannot create the folder ""%s"": %s", folder, strtrim(string(msg)));
end
