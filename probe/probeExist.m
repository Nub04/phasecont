function probeExist
% Throwaway probe: exist() and which() of every identifier in toolbox/*.m on
% this release, written to exist-<release>-<arch>.tsv in the workspace.
root = string(getenv("GITHUB_WORKSPACE"));
files = dir(fullfile(root, "toolbox", "**", "*.m"));
ids = strings(0, 1);
for f = files'
    txt = string(fileread(fullfile(f.folder, f.name)));
    lines = splitlines(txt);
    keep = strings(size(lines));
    for k = 1:numel(lines)
        s = lines(k);
        s = regexprep(s, '"[^"]*"', '""');            % string literals
        s = regexprep(s, '(?<=[=(,;\s\[{])''[^'']*''', "''");  % char literals
        s = regexprep(s, '%.*$', '');                  % comments
        keep(k) = s;
    end
    code = strjoin(keep, newline);
    plain = regexp(code, '(?<![\.\w])[A-Za-z]\w*(?:\.[A-Za-z]\w*)*', 'match');
    ids = [ids; string(plain(:))]; %#ok<AGROW>
end
names = unique(ids);
% Also every prefix of a dotted name (matlab.net.base64encode -> matlab.net).
extra = strings(0, 1);
for n = names'
    parts = split(n, ".");
    for k = 1:numel(parts)
        extra(end+1, 1) = strjoin(parts(1:k), "."); %#ok<AGROW>
    end
end
names = unique([names; extra]);
out = fullfile(root, "exist-" + version("-release") + "-" + computer("arch") + ".tsv");
fid = fopen(out, "w");
mr = string(matlabroot);
for n = names'
    try
        e = exist(n);
    catch
        e = -1;
    end
    try
        w = string(which(n));
    catch
        w = "";
    end
    if startsWith(w, mr)
        w = "matlab:" + replace(extractAfter(w, strlength(mr)), "\", "/");
    elseif startsWith(w, "built-in")
        w = "built-in";
    elseif contains(w, "is a Java method") || contains(w, "method")
        w = "method";
    elseif w ~= ""
        w = "other";
    end
    fprintf(fid, "%s\t%d\t%s\n", n, e, w);
end
fclose(fid);
fprintf("PROBE wrote %d names to %s\n", numel(names), out);
end
