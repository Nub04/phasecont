function full = absolutePath(file)
%ABSOLUTEPATH The full path of a model file name. Internal.
%   FULL = phasecont.internal.absolutePath(FILE) keeps an absolute name and
%   takes any other against the current folder, never against the MATLAB
%   path. On Windows a name that starts with one \ or / is taken from the
%   root of the drive or share of the current folder, as fopen takes it.
f = char(file);
if ~ispc
    if startsWith(f, "/")
        full = string(file);
    else
        full = string(fullfile(pwd, f));
    end
    return
end
if ~isempty(regexp(f, '^([A-Za-z]:[\\/]|[\\/]{2})', 'once'))
    full = string(file);
elseif ~isempty(regexp(f, '^[\\/]', 'once'))
    full = string([regexp(pwd, '^([A-Za-z]:|\\\\[^\\]+\\[^\\]+)', 'match', 'once') f]);
else
    full = string(fullfile(pwd, f));
end
end
