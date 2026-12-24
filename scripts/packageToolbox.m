function outputFile = packageToolbox(opts)
% Stage the toolbox files and build a .mltbx with matlab.addons.toolbox.
%
%   outputFile = packageToolbox(Root = r, StageFolder = s, OutputFile = o, ...
%       Version = "1.0.0", Identifier = uuid, BinFolder = b, ...
%       Platforms = ["win64" "glnxa64" "maca64" "maci64"], LicensesFile = l)
%
% Every input is required. buildfile.m calls this from the package task, and
% tests/PackageTest.m calls it with temporary folders.
%
%   Root          repo root (holds toolbox/, LICENSE, THIRD_PARTY_NOTICES.md
%                 and, when present, CHANGELOG.md, which goes along)
%   StageFolder   folder to build the package tree in; deleted first. It must
%                 be an absolute path directly inside a folder named "package".
%   OutputFile    the .mltbx to write
%   Version       dotted number such as "1.0.0"
%   Identifier    fixed toolbox UUID
%   BinFolder     folder with one subfolder per platform, each holding the
%                 MEX file and the pckern library for that platform:
%                   win64/pckern.mexw64      win64/pckern.dll
%                   glnxa64/pckern.mexa64    glnxa64/libpckern.so
%                   maca64/pckern.mexmaca64  maca64/libpckern.dylib
%                   maci64/pckern.mexmaci64  maci64/libpckern.dylib
%   Platforms     the platforms to ship, a non-empty string array drawn from
%                 "win64", "glnxa64", "maca64" and "maci64". A release ships
%                 all four in one package and each alone in a package of its
%                 own; a local build ships the one it can make. Every
%                 package has MinimumMatlabRelease R2025b, the last MATLAB
%                 release for Intel Macs, so maci64 can be packaged with any
%                 other platform and one package installs everywhere.
%   LicensesFile  text file written into the package as THIRD_PARTY_LICENSES.txt
%
% Each platform goes to a private folder of its own package in the toolbox,
% +phasecont/+internal/+gw<platform>/private, which is not on the toolbox path.
% Only the call.m file next to that folder can call the MEX file, so a pckern
% file in the current folder cannot run in its place (see
% phasecont.internal.gateway). The gateway loads the library from the folder
% of its MEX file. The input BinFolder keeps one folder per platform.
arguments
    opts.Root
    opts.StageFolder
    opts.OutputFile
    opts.Version
    opts.Identifier
    opts.BinFolder
    opts.Platforms
    opts.LicensesFile
end

% Every input is required text. Check them all before anything is
% validated, created or deleted.
required = ["Root", "StageFolder", "OutputFile", "Version", "Identifier", ...
    "BinFolder", "LicensesFile"];
absent = strings(1, 0);
for name = required
    if ~isfield(opts, name) || ~isTextValue(opts.(name))
        absent(end+1) = name; %#ok<AGROW>
    else
        opts.(name) = string(opts.(name));
    end
end
if ~isfield(opts, "Platforms") || ~isPlatformList(opts.Platforms)
    absent(end+1) = "Platforms";
end
if ~isempty(absent)
    error("phasecont:package:missingInput", ...
        "Missing required input(s), each must be non-empty text: %s", ...
        strjoin(absent, ", "));
end
platforms = orderedPlatforms(string(opts.Platforms));

if isempty(regexp(opts.Version, ...
        '^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$', "once"))
    error("phasecont:package:badVersion", ...
        "Version must be a dotted number such as 1.0.0, got '%s'", opts.Version);
end
if isempty(regexp(opts.Identifier, ...
        '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', "once"))
    error("phasecont:package:badIdentifier", ...
        "Identifier must be a lower-case UUID, got '%s'", opts.Identifier);
end

stage = char(opts.StageFolder);
checkStage(stage);
stagePath = normalizedPath(stage, "phasecont:package:badStage");
% pwd may name the current folder with links resolved (macOS reaches /var
% through /private/var), so the stage is compared in both forms.
here = normalizedPath(pwd, "phasecont:package:badStage");
if isUnder(here, stagePath) || (isfolder(stage) && isUnder(here, resolvedFolder(stage)))
    error("phasecont:package:badStage", ...
        "The current folder is inside the stage folder, which is deleted first: %s", pwd);
end
outPath = checkOutput(opts.OutputFile, stagePath);
rootPath = normalizedPath(opts.Root, "phasecont:package:missingFile");
binPath = normalizedPath(opts.BinFolder, "phasecont:package:missingFile");
licPath = normalizedPath(opts.LicensesFile, "phasecont:package:missingFile");
for pair = {"Root", rootPath; "BinFolder", binPath; "LicensesFile", licPath}'
    if isUnder(pair{2}, stagePath)
        error("phasecont:package:inputInsideStage", ...
            "%s lies inside the stage folder, which is deleted first: %s", ...
            pair{1}, pair{2});
    end
end
if ~isfolder(fullfile(opts.Root, "toolbox"))
    error("phasecont:package:missingFile", ...
        "Folder not found: %s", fullfile(opts.Root, "toolbox"));
end
if ~isfolder(fullfile(opts.Root, "toolbox", "examples"))
    error("phasecont:package:missingFile", ...
        "Folder not found: %s", fullfile(opts.Root, "toolbox", "examples"));
end
if ~hasPackageableFile(fullfile(opts.Root, "toolbox", "examples"))
    error("phasecont:package:missingFile", ...
        "No file to package in %s (dotfiles and dot-folders are left out)", ...
        fullfile(opts.Root, "toolbox", "examples"));
end

% Check every input before deleting or writing anything.
binaries = platformBinaries(opts.BinFolder, platforms);
for k = 1:numel(binaries)
    if ~isfile(binaries(k))
        error("phasecont:package:missingBinary", ...
            "Binary not found: %s", binaries(k));
    end
end
if ~isfile(opts.LicensesFile) || strlength(strtrim(string(fileread(opts.LicensesFile)))) == 0
    error("phasecont:package:licenses", ...
        "THIRD_PARTY_LICENSES.txt source is missing or empty: %s", opts.LicensesFile);
end
for name = ["LICENSE", "THIRD_PARTY_NOTICES.md"]
    if ~isfile(fullfile(opts.Root, name))
        error("phasecont:package:missingFile", ...
            "File not found: %s", fullfile(opts.Root, name));
    end
end

% Make sure the output folder exists now, so that a failure here cannot
% happen after the stage has been deleted.
outFolder = fileparts(outPath);
if ~isfolder(outFolder)
    [made, msg] = mkdir(outFolder);
    if ~made
        error("phasecont:package:badOutput", ...
            "Cannot create the output folder %s: %s", outFolder, msg);
    end
end

if isfolder(stage)
    rmdir(stage, "s");
end
[made, msg] = mkdir(stage);
if ~made
    error("phasecont:package:badStage", ...
        "Cannot create the stage folder %s: %s", stage, msg);
end

% toolbox/ goes to the stage root. toolbox/bin is skipped: binaries come
% from BinFolder only.
entries = dir(fullfile(opts.Root, "toolbox"));
for e = entries(:)'
    if startsWith(e.name, ".") || e.name == "bin"
        continue
    end
    copyfile(fullfile(e.folder, e.name), fullfile(stage, e.name));
end

% Dot-folders (with everything in them) and dotfiles such as .gitkeep stay
% out of the package, at any depth.
hidden = dir(fullfile(stage, "**", ".*"));
hidden = hidden(~ismember({hidden.name}, {'.', '..'}));
for h = hidden([hidden.isdir])'
    if isfolder(fullfile(h.folder, h.name))   % a parent may be gone already
        rmdir(fullfile(h.folder, h.name), "s");
    end
end
for h = hidden(~[hidden.isdir])'
    if isfile(fullfile(h.folder, h.name))
        delete(fullfile(h.folder, h.name));
    end
end

binStages = strings(1, numel(platforms));
for p = 1:numel(platforms)
    binStages(p) = fullfile(stage, "+phasecont", "+internal", "+gw" + platforms(p), "private");
    mkdir(binStages(p));
    for f = platformBinaries(opts.BinFolder, platforms(p))
        copyfile(f, binStages(p));
    end
end
copyfile(fullfile(opts.Root, "LICENSE"), stage);
copyfile(fullfile(opts.Root, "THIRD_PARTY_NOTICES.md"), stage);
if isfile(fullfile(opts.Root, "CHANGELOG.md"))
    copyfile(fullfile(opts.Root, "CHANGELOG.md"), stage);
end
copyfile(opts.LicensesFile, fullfile(stage, "THIRD_PARTY_LICENSES.txt"));

o = matlab.addons.toolbox.ToolboxOptions(stage, opts.Identifier);
o.ToolboxName = "PhaseCont";
o.ToolboxVersion = opts.Version;
o.AuthorName = "Nubayat";
o.Summary = "Phase planes, continuation and bifurcation analysis of XPP .ode models.";
o.Description = "PhaseCont reads XPP and XPPAUT .ode files into MATLAB. " + ...
    "It follows equilibria and limit cycles in one parameter, detects fold, Hopf, " + ...
    "period-doubling and torus points, and follows those points in two parameters. " + ...
    "It also follows homoclinic orbits and the equilibria, Hopf points and cycles " + ...
    "of models with delays, integrates parameter ensembles on the CPU or a GPU, " + ...
    "draws phase planes with nullclines, and writes LaTeX figures and tables. " + ...
    "For maps it iterates the model, follows fixed points and period-k points in " + ...
    "one parameter, detects their fold, period-doubling and Neimark-Sacker points, " + ...
    "follows those points in two parameters, and draws cobweb plots. " + ...
    "The engine is written in Rust and compiles your model to native code inside " + ...
    "MATLAB, so no compiler is needed. " + ...
    "New in 1.1.1: PhaseCont Studio opens a model on a drawn phase plane, " + ...
    "with new buttons, sliders and a Time tab. " + ...
    "Its model editor no longer needs initial values. " + ...
    "Repairs in the engine change some results of 1.1.0, and the release notes list them. " + ...
    "Requires MATLAB R2025b or later and no add-on toolbox. " + ...
    "This package runs on " + platformText(platforms) + ".";
files = dir(fullfile(stage, "**", "*"));
files = files(~[files.isdir]);
o.ToolboxFiles = string(fullfile({files.folder}, {files.name}))';
% The Apps tab runs one launcher file; it must also be in ToolboxFiles, and
% it is, because every staged file is listed above. A root without the
% launcher (the small roots of tests/PackageTest.m) gets no gallery entry;
% tests/StudioTest.m checks that the repository package has it.
if isfile(fullfile(stage, "PhaseContStudio.m"))
    o.AppGalleryFiles = fullfile(stage, "PhaseContStudio.m");
end
o.ToolboxMatlabPath = [string(stage), string(fullfile(stage, "examples"))];
o.SupportedPlatforms.Win64 = any(platforms == "win64");
o.SupportedPlatforms.Glnxa64 = any(platforms == "glnxa64");
% R2026b names the Mac flag Mac; R2025b and earlier name it Maci64. Neither
% tells Intel from Apple silicon.
if isfield(o.SupportedPlatforms, "Mac")
    o.SupportedPlatforms.Mac = any(platforms == "maca64" | platforms == "maci64");
else
    o.SupportedPlatforms.Maci64 = any(platforms == "maca64" | platforms == "maci64");
end
o.SupportedPlatforms.MatlabOnline = false;
% R2025b is the last MATLAB release for Intel Macs, and a package has one
% minimum release, so every package starts there. The release workflow builds
% the MEX files on R2025b and installs the package on R2026b as well.
o.MinimumMatlabRelease = "R2025b";
o.OutputFile = outPath;

matlab.addons.toolbox.packageToolbox(o);
outputFile = string(outPath);
end

function tf = hasPackageableFile(folder)
% True when folder holds a file that the package keeps: one whose name and
% whose folders below the given one do not start with a dot.
listing = dir(fullfile(folder, "**", "*"));
listing = listing(~[listing.isdir]);
tf = false;
prefix = strlength(string(folder)) + 1;
for f = listing(:)'
    below = extractAfter(string(f.folder), min(prefix, strlength(string(f.folder))));
    parts = [split(below, filesep); string(f.name)];
    if ~any(startsWith(parts(parts ~= ""), "."))
        tf = true;
        return
    end
end
end

function files = platformBinaries(binFolder, platforms)
% MEX file and library for each platform, under BinFolder/<platform>.
files = strings(1, 0);
for p = platforms
    switch p
        case "win64"
            names = ["pckern.mexw64", "pckern.dll"];
        case "glnxa64"
            names = ["pckern.mexa64", "libpckern.so"];
        case "maca64"
            names = ["pckern.mexmaca64", "libpckern.dylib"];
        case "maci64"
            names = ["pckern.mexmaci64", "libpckern.dylib"];
    end
    files = [files, string(fullfile(binFolder, p, names))]; %#ok<AGROW>
end
end

function tf = isPlatformList(v)
% True for a non-empty list of distinct known platform names.
known = ["win64", "glnxa64", "maca64", "maci64"];
if iscellstr(v) || ischar(v)
    v = string(v);
end
tf = isstring(v) && ~isempty(v) && isvector(v) && ~any(ismissing(v)) ...
    && all(ismember(v, known)) && numel(unique(v)) == numel(v);
end

function p = orderedPlatforms(v)
% Platforms in a fixed order, so the package does not depend on input order.
known = ["win64", "glnxa64", "maca64", "maci64"];
p = known(ismember(known, v));
end

function text = platformText(platforms)
% "Windows, Linux and macOS (Apple silicon)" for the platforms given.
names = dictionary(["win64", "glnxa64", "maca64", "maci64"], ...
    ["Windows", "Linux", "macOS on Apple silicon", "macOS on Intel"]);
words = names(platforms);
if isscalar(words)
    text = words;
else
    text = strjoin(words(1:end-1), ", ") + " and " + words(end);
end
end

function tf = isTextValue(v)
% True for a non-empty, non-missing text scalar (string or char row).
if isstring(v) && isscalar(v)
    tf = ~ismissing(v) && strlength(strtrim(v)) > 0;
elseif ischar(v) && isrow(v)
    tf = ~isempty(strtrim(v));
else
    tf = false;
end
end

function checkSegments(parts, what, shown)
% Reject segments that Windows would read differently from what they say.
% The same rules hold on every platform, so a name that works on one works
% on all. A segment never holds "\" on Windows, where it is a separator;
% elsewhere it is a file name character and is refused.
reserved = ["CON", "PRN", "AUX", "NUL", "COM" + (1:9), "LPT" + (1:9)];
for k = 1:numel(parts)
    seg = parts(k);
    bad = strlength(strtrim(seg)) == 0 || seg == "." || seg == ".." ...
        || endsWith(seg, [" ", "."]) || contains(seg, ["<", ">", """", "|", "*"]) ...
        || any(double(char(seg)) < 32) || contains(seg, "\") ...
        || ((k > 1 || ~ispc) && contains(seg, [":", "?"])) ...
        || any(upper(extractBefore(seg + ".", ".")) == reserved) ...
        || (what == "Stage" && (contains(seg, ["&", ";"]) ...
        || (k == numel(parts) && startsWith(seg, "."))));
    if bad
        error("phasecont:package:bad" + what, ...
            "Refusing '%s': the segment '%s' is empty, relative, ends in a dot or space, is a reserved device name, or has a character that is not allowed here", ...
            shown, seg);
    end
end
end

function checkStage(stage)
% Refuse any stage folder that is not an absolute path of the form
% <something>/package/<name>, with no suspicious segments, so that a typo
% cannot make the rmdir below delete real files.
parts = split(string(stage), separators());
if isAbsolutePath(stage) && numel(parts) >= 2 && parts(end) ~= "" && parts(end-1) == "package"
    % Empty segments come from doubled separators, the UNC prefix or the
    % leading "/".
    checkSegments(parts(parts ~= ""), "Stage", stage);
else
    error("phasecont:package:badStage", ...
        "Refusing to use '%s' as the stage folder: it must be an absolute path directly inside a folder named package", ...
        stage);
end
end

function outPath = checkOutput(output, stagePath)
% Validate OutputFile and return its absolute, normalized path.
outPath = normalizedPath(output, "phasecont:package:badOutput");
parts = split(string(outPath), filesep);
leaf = parts(end);
if ~endsWith(leaf, ".mltbx", IgnoreCase = true) || strlength(leaf) <= strlength(".mltbx")
    error("phasecont:package:badOutput", ...
        "OutputFile must be a name ending in .mltbx, got '%s'", output);
end
checkSegments(parts(parts ~= ""), "Output", output);
if isfolder(outPath) || isUnder(outPath, stagePath)
    error("phasecont:package:badOutput", ...
        "OutputFile is a folder or lies at or inside the stage folder: %s", output);
end
if isfile(outPath)
    [~, attrs] = fileattrib(outPath);
    if ~attrs.UserWrite
        error("phasecont:package:badOutput", ...
            "OutputFile exists and is read-only: %s", output);
    end
end
end

function p = normalizedPath(p, id)
% Absolute path with "." and ".." resolved, filesep separators and no
% trailing separator. Pure string work: the folder need not exist. On
% Windows a path must start with a drive letter and a separator, with two
% separators (UNC), or be relative to the current folder; a single leading
% separator or "C:x" is refused with the error id given in id. Elsewhere a
% path that starts with "/" is absolute and any other is relative.
p = char(p);
if ~isAbsolutePath(p)
    if ispc && ~isempty(regexp(p, '^([\\/]|[A-Za-z]:)', "once"))
        error(id, ...
            "Path '%s' must start with a drive letter and a separator, with a UNC prefix, or be relative to the current folder", p);
    end
    p = fullfile(pwd, p);
end
unc = ispc && ~isempty(regexp(p, '^[\\/]{2}', "once"));
parts = split(string(p), separators());
kept = strings(1, 0);
for part = parts(:)'
    if part == "" || part == "."
        continue
    elseif part == ".."
        if ~isempty(kept)
            kept(end) = [];
        end
    else
        kept(end+1) = part; %#ok<AGROW>
    end
end
p = char(strjoin(kept, filesep));
if unc
    p = ['\\' p];
elseif ~ispc
    p = ['/' p];
end
end

function tf = isAbsolutePath(p)
% Windows: a drive letter and a separator, or a UNC prefix. Elsewhere: a
% leading "/".
if ispc
    tf = ~isempty(regexp(p, '^([A-Za-z]:[\\/]|[\\/]{2})', "once"));
else
    tf = startsWith(p, "/");
end
end

function seps = separators()
% Path separators: "\" and "/" on Windows, only "/" elsewhere.
if ispc
    seps = ["\", "/"];
else
    seps = "/";
end
end

function p = resolvedFolder(folder)
% The normalized path of an existing folder as pwd reports it after cd,
% which resolves links on some systems.
old = cd(folder);
back = onCleanup(@() cd(old));
p = normalizedPath(pwd, "phasecont:package:badStage");
delete(back);
end

function tf = isUnder(p, folder)
% True when p equals folder or lies below it. The test ignores case on
% every platform, which can only refuse more, never less.
p = lower(string(p));
folder = lower(string(folder));
tf = p == folder || startsWith(p, folder + filesep);
end
