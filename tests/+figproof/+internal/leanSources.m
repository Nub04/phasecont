function lean = leanSources(base)
% LEANSOURCES The Lean files of the proof package as paths and texts.
%   LEAN = figproof.internal.leanSources(BASE) lists every .lean file under
%   BASE/StrogatzProofs, where BASE is the books/strogatz/lean folder. LEAN
%   has the string columns paths, relative to BASE with forward slashes and
%   sorted, and texts, each file's text. Both are empty when
%   BASE/StrogatzProofs does not exist, as in plan A.
arguments
    base (1,1) string
end
lean = struct("paths", strings(0, 1), "texts", strings(0, 1));
if ~isfolder(fullfile(base, "StrogatzProofs"))
    return
end
d = dir(fullfile(base, "StrogatzProofs", "**", "*.lean"));
b = dir(base);
prefix = string(b(1).folder) + filesep;
for k = 1:numel(d)
    full = string(fullfile(d(k).folder, d(k).name));
    lean.paths(end + 1, 1) = replace(extractAfter(full, prefix), "\", "/");
    lean.texts(end + 1, 1) = string(fileread(full));
end
[lean.paths, order] = sort(lean.paths);
lean.texts = lean.texts(order);
end
