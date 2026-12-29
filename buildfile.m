function plan = buildfile
% Build plan for PhaseCont.
%
% In MATLAB, from the repo root:  buildtool <task>
% From WSL:                       scripts/matlab-win "buildtool <task>"
%
% "buildtool -tasks" lists the tasks. The cargo and mex tasks write to the
% folder that tests/+fixtures/binFolder.m names. The package task builds
% build/PhaseCont-<version>-<arch>.mltbx from those binaries for this
% platform, or packages from the folder PHASECONT_BINROOT names, by default
% all four platforms as build/PhaseCont-<version>.mltbx (see packageTask).
%
% PC_TEST_SHARD set to "k/n" makes the test task run part k of n of the suites,
% so that n CI jobs share them (see testFiles).

plan = buildplan(localfunctions);

plan("test") = matlab.buildtool.tasks.TestTask(testFiles(plan.RootFolder), ...
    Description = "Run the matlab.unittest suites in tests/", ...
    TestResults = fullfile("build", "test-results", "junit.xml"));
plan("test").Actions = [@requireEngine, plan("test").Actions];

plan("mex").Dependencies = "cargo";
plan("package").Dependencies = ["mex", "test"];
plan.DefaultTasks = "test";
end

function files = testFiles(root)
% What the test task runs: the tests folder or, with PC_TEST_SHARD "k/n", the
% files of part k. The largest file goes first, each to the part that holds the
% fewest bytes so far, which gives parts of about the same length. A folder with
% fewer than n suites is run whole, so that no part is empty.
files = "tests";
shard = string(getenv("PC_TEST_SHARD"));
if strlength(shard) == 0
    return
end
kn = regexp(shard, "^([1-9]\d*)/([1-9]\d*)$", "tokens", "once");
if isempty(kn) || double(kn(1)) > double(kn(2))
    error("phasecont:build:shard", ...
        "PC_TEST_SHARD is ""%s"". Use k/n with k from 1 to n, for example 2/4.", shard);
end
k = double(kn(1));
n = double(kn(2));
d = dir(fullfile(root, "tests", "*Test.m"));
if numel(d) < n
    return
end
[~, order] = sortrows([-[d.bytes]', (1:numel(d))']);
total = zeros(1, n);
part = zeros(1, numel(d));
for i = order'
    [~, j] = min(total);
    total(j) = total(j) + d(i).bytes;
    part(i) = j;
end
files = fullfile("tests", string({d(part == k).name}));
end

function requireEngine(context, varargin)
% Without pckern in the binary folder the engine tests skip themselves and
% "buildtool test" passes having tested little. Fail first and say why.
root = context.Plan.RootFolder;
cleanup = addHelpersToPath(root); %#ok<NASGU>
bin = fixtures.binFolder(root);
file = "pckern." + mexext;
if ~isfile(fullfile(bin, file))
    error("phasecont:build:noEngine", ...
        "There is no %s in %s, so every engine test would be skipped. " + ...
        "Run ""buildtool mex test"".", file, bin);
end
end

function cargoTask(context)
% Build pckern for this MATLAB and put the library in the binary folder.
%   PHASECONT_PREBUILT set:  copy the library from that folder.
%   Windows MATLAB, repo under \\wsl.localhost\:  run scripts/build-pckern in WSL.
%   Linux and macOS:  cargo build in the repo, then copy the library.
root = context.Plan.RootFolder;
cleanup = addHelpersToPath(root); %#ok<NASGU>
bin = fixtures.binFolder(root);
if ~isfolder(bin)
    mkdir(bin);
end
lib = libraryFileName();

prebuilt = string(getenv("PHASECONT_PREBUILT"));
if strlength(prebuilt) > 0
    src = fullfile(prebuilt, lib);
    if ~isfile(src)
        error("phasecont:build:prebuilt", ...
            "Prebuilt library not found: %s", src);
    end
    copyfile(src, bin);
    fprintf("Copied %s to %s\n", src, bin);
elseif ispc && isWslPath(root)
    [distro, linuxPath] = splitWslPath(root);
    % wsl.exe drops backslashes inside the quoted argument, so pass the
    % Windows path with forward slashes (wslpath -u accepts C:/Users/...).
    % It also takes a quoted -d value literally, so the distro name (which
    % has no spaces) is left unquoted.
    cmd = sprintf('wsl.exe -d %s --cd "%s" -- bash scripts/build-pckern win64 "%s"', ...
        distro, wslArg(linuxPath), wslArg(strrep(bin, "\", "/")));
    status = runFromLocalFolder(cmd);
    if status ~= 0
        error("phasecont:build:cargo", ...
            "scripts/build-pckern failed (exit %d); see the output above", status);
    end
elseif ispc
    error("phasecont:build:cargo", ...
        "Set PHASECONT_PREBUILT to a folder with pckern.dll, or build from a WSL checkout.");
else
    cmd = sprintf('cd "%s" && cargo build --release --locked -p pc-ffi', root);
    status = system(cmd, "-echo");
    if status ~= 0
        error("phasecont:build:cargo", ...
            "cargo build failed (exit %d); see the output above", status);
    end
    % Cargo writes to CARGO_TARGET_DIR when it is set; a relative value is
    % relative to the folder the build ran in, which is the repo root.
    targetDir = string(getenv("CARGO_TARGET_DIR"));
    if strlength(targetDir) == 0
        targetDir = fullfile(root, "target");
    elseif ~startsWith(targetDir, filesep)
        targetDir = fullfile(root, targetDir);
    end
    built = fullfile(targetDir, "release", lib);
    copyfile(built, bin);
    fprintf("Copied %s to %s\n", built, bin);
end
end

function mexTask(context)
% Build the MEX gateway from mex/pckern_gateway.c into the binary folder.
% mex works when the current folder is \\wsl.localhost\... (spike S1 checked
% this), but Windows MATLAB should load binaries from C:, so the output goes
% to the binary folder next to pckern.dll.
root = context.Plan.RootFolder;
src = fullfile(root, "mex", "pckern_gateway.c");
if ~isfile(src)
    error("phasecont:build:noGateway", ...
        "mex/pckern_gateway.c does not exist yet");
end
cleanup = addHelpersToPath(root); %#ok<NASGU>
bin = fixtures.binFolder(root);
if ~isfolder(bin)
    mkdir(bin);
end
inc = fullfile(root, "crates", "pc-ffi", "include");
args = {"-R2018a", "-I" + inc, "-outdir", char(bin), "-output", "pckern", src};
if isunix && ~ismac
    args{end+1} = "-ldl";
end
mex(args{:});
end

function packageTask(context)
% Package the toolbox as build/<name>, where scripts/packageFileName.m gives
% the name: PhaseCont-<version>-<platform>.mltbx for one platform and
% PhaseCont-<version>.mltbx for win64, glnxa64, maca64 and maci64 together.
% Every package has MinimumMatlabRelease R2025b.
% scripts/packageToolbox.m does the staging and packaging; this task gathers
% the inputs: the binaries and a THIRD_PARTY_LICENSES.txt (made by pc-cli
% licenses, or with PHASECONT_PREBUILT set, the file PHASECONT_LICENSES names).
%   PHASECONT_BINROOT set:  a folder holding win64/, glnxa64/, maca64/ and
%       maci64/, each with the MEX file and the library (the release job
%       sets it). PHASECONT_PLATFORMS picks the platforms: any of win64,
%       glnxa64, maca64 and maci64, separated by commas. Unset, it means
%       all four.
%   Otherwise:  the package covers this platform only and takes the outputs
%       of the cargo and mex tasks. PHASECONT_PLATFORMS must then be unset or
%       name this platform.
root = context.Plan.RootFolder;
oldPath = path;
restorePath = onCleanup(@() path(oldPath));
addpath(fullfile(root, "tests"), fullfile(root, "scripts"));

binRoot = string(getenv("PHASECONT_BINROOT"));
asked = strip(split(string(getenv("PHASECONT_PLATFORMS")), ","))';
asked = asked(strlength(asked) > 0);
if strlength(binRoot) > 0
    platforms = ["win64", "glnxa64", "maca64", "maci64"];
    if ~isempty(asked)
        platforms = asked;
    end
else
    platforms = string(computer("arch"));
    if ~any(platforms == ["win64", "glnxa64", "maca64", "maci64"])
        error("phasecont:package:platform", ...
            "PhaseCont packages win64, glnxa64, maca64 and maci64; this MATLAB is %s.", platforms);
    end
    if ~isempty(asked) && ~isequal(asked, platforms)
        error("phasecont:package:platform", ...
            "Without PHASECONT_BINROOT the package holds this platform (%s) only; PHASECONT_PLATFORMS is %s.", ...
            platforms, strjoin(asked, ","));
    end
    binRoot = localBinRoot(root, platforms);
end

pkgVersion = toolboxVersion();
outName = packageFileName(pkgVersion, platforms);
packageToolbox( ...
    Root = root, ...
    StageFolder = fullfile(root, "build", "package", "PhaseCont"), ...
    OutputFile = fullfile(root, "build", outName), ...
    Version = pkgVersion, ...
    Identifier = toolboxUuid(), ...
    BinFolder = binRoot, ...
    Platforms = platforms, ...
    LicensesFile = licensesFile(root, platforms));
end

function binRoot = localBinRoot(root, arch)
% Copy this platform's MEX file and library from the binary folder into
% build/binroot/<arch>/, the layout packageToolbox expects, and return
% build/binroot. A missing file is left for packageToolbox to report.
binRoot = fullfile(root, "build", "binroot");
dest = fullfile(binRoot, arch);
if isfolder(binRoot)
    rmdir(binRoot, "s");
end
mkdir(dest);
bin = fixtures.binFolder(root);
for f = ["pckern." + mexext, libraryFileName()]
    src = fullfile(bin, f);
    if isfile(src)
        copyfile(src, dest);
    end
end
end

function file = licensesFile(root, platforms)
% Path of the third-party license text to ship: the file that
% PHASECONT_LICENSES names (the release job and PHASECONT_PREBUILT builds set
% it), or else the output of pc-cli licenses for the Rust targets of the
% packaged platforms.
file = string(getenv("PHASECONT_LICENSES"));
if strlength(file) > 0 || strlength(string(getenv("PHASECONT_PREBUILT"))) > 0
    if strlength(file) == 0 || ~isfile(file) || dir(file).bytes == 0
        error("phasecont:package:licenses", ...
            "Set PHASECONT_LICENSES to a non-empty THIRD_PARTY_LICENSES.txt (the output of pc-cli licenses). It is required when PHASECONT_PREBUILT is set.");
    end
    return
end
outDir = fullfile(root, "build");
if ~isfolder(outDir)
    mkdir(outDir);
end
file = fullfile(outDir, "THIRD_PARTY_LICENSES.txt");
% Remove any old output so a failed run cannot leave a stale file in use.
if isfile(file)
    delete(file);
end
triples = dictionary(["win64", "glnxa64", "maca64", "maci64"], ...
    ["x86_64-pc-windows-gnu", "x86_64-unknown-linux-gnu", "aarch64-apple-darwin", ...
    "x86_64-apple-darwin"]);
args = "cargo run -q --locked -p pc-cli -- licenses" + ...
    join(" --target " + triples(platforms), "") + ...
    " --out build/THIRD_PARTY_LICENSES.txt --overrides licenses/overrides";
if ispc && isWslPath(root)
    [distro, linuxPath] = splitWslPath(root);
    cmd = sprintf('wsl.exe -d %s --cd "%s" -- %s', distro, wslArg(linuxPath), args);
    status = runFromLocalFolder(cmd);
else
    if ispc
        cdCmd = "cd /d";
    else
        cdCmd = "cd";
    end
    status = system(sprintf('%s "%s" && %s', cdCmd, root, args), "-echo");
end
if status ~= 0
    error("phasecont:package:licenses", ...
        "pc-cli licenses failed (exit %d); see the output above", status);
end
if ~isfile(file) || dir(file).bytes == 0
    error("phasecont:package:licenses", ...
        "pc-cli licenses exited 0 but %s is missing or empty", file);
end
end

function v = toolboxVersion
% Toolbox version, used for the package metadata and the .mltbx file name.
v = "1.1.1";
end

function id = toolboxUuid
% Fixed toolbox identifier, generated once with uuidgen. Every release must
% use the same value so that installing a new .mltbx replaces the old one.
id = "1abed604-32e4-4ec7-9cea-49389af763ff";
end

function cleanup = addHelpersToPath(root)
% Put tests/ (for +fixtures) and scripts/ (for wslArg) on the path until the
% returned object is cleared.
oldPath = path;
addpath(fullfile(root, "tests"), fullfile(root, "scripts"));
cleanup = onCleanup(@() path(oldPath));
end

function name = libraryFileName
% File name of the pckern library on this platform
switch computer("arch")
    case "win64"
        name = "pckern.dll";
    case "glnxa64"
        name = "libpckern.so";
    otherwise
        name = "libpckern.dylib";
end
end

function tf = isWslPath(folder)
tf = startsWith(string(folder), ["\\wsl.localhost\" "\\wsl$\"], IgnoreCase = true);
end

function [distro, linuxPath] = splitWslPath(folder)
% \\wsl.localhost\<distro>\home\u\repo gives <distro> and /home/u/repo
parts = split(extractAfter(string(folder), 2), "\");
distro = parts(2);
linuxPath = "/" + strjoin(parts(3:end), "/");
end

function status = runFromLocalFolder(cmd)
% cmd.exe cannot start in a \\wsl.localhost\ folder, so run from tempdir.
oldFolder = pwd;
cd(tempdir);
restore = onCleanup(@() cd(oldFolder));
status = system(cmd, "-echo");
clear restore
end
