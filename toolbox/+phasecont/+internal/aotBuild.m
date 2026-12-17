function [lib, info] = aotBuild(id)
%AOTBUILD Compile the C text of a model into a library with mex.
%   [LIB, INFO] = phasecont.internal.aotBuild(ID) asks the engine for the C
%   text of model ID, compiles it together with a stub mexFunction and
%   returns the absolute path of the library. INFO has the fields Compiler,
%   Version, Flags and Library.
%
%   The library lives under the folder that aotCacheRoot returns (under
%   tempdir, private to the user). Its folder name joins the
%   SHA-256 of the C text, a hash of the build flags, the compiler name and
%   its version, so the same text built by the same compiler is compiled
%   once. The engine names the C file after the SHA-256 of its text, and
%   that digest is used as it is. A cached library is reused with no other
%   check, so the key must be collision resistant: two texts with one key
%   would share a library built for one of them. A hook that changes the
%   text (the test hook) makes this function hash the changed text.
%   Floating-point contraction
%   is turned off (/fp:strict on MSVC, -ffp-contract=off elsewhere) so the
%   results match the JIT. A failed compile raises phasecont:aot:compile.
arguments
    id (1,1) uint64
end
cfgs = mex.getCompilerConfigurations("C", "Selected");
if isempty(cfgs)
    error("phasecont:aot:compile", ...
        "No mex C compiler is selected; run mex -setup C.");
end
cfg = cfgs(1);
name = string(cfg.Name);
version = string(cfg.Version);
if contains(name, "Visual C++", IgnoreCase = true) ...
        || contains(string(cfg.Manufacturer), "Microsoft", IgnoreCase = true)
    flags = "/fp:strict";
    flagArgs = {"COMPFLAGS=$COMPFLAGS /fp:strict"};
else
    % mex links with an export list (a version script on Linux, an
    % exported-symbols list on macOS) that keeps only mexFunction, so the
    % engine could not find pc_aot_init. Empty export settings keep every
    % symbol that the C text marks with default visibility.
    flags = "-ffp-contract=off LINKEXPORT= LINKEXPORTVER=";
    flagArgs = {"CFLAGS=$CFLAGS -ffp-contract=off", "LINKEXPORT=", "LINKEXPORTVER="};
end

root = phasecont.internal.aotCacheRoot();
emitDir = phasecont.internal.privateTempFolder(root, "phasecont:aot:compile");
% The staging folder is removed at the end, unless a timed-out compiler could
% not be stopped: it may still write there, so the folder is left behind.
stage = containers.Map("KeyType", "char", "ValueType", "logical");
stage("keep") = false;
cleanStage = onCleanup(@() removeStage(emitDir, stage));
% "none" writes the C file and builds no evaluator, so no JIT is compiled
% for a library that is about to replace it.
phasecont.internal.gateway("model_compile", id, jsonencode(struct("emit_c", emitDir, "evaluator", "none")));
cfile = string(jsondecode(phasecont.internal.gateway("model_info", id)).c_file);
hook = phasecont.internal.aotHook();
[~, base] = fileparts(cfile);
textKey = extractAfter(string(base), "pc_model_");
if ~isempty(hook)
    text = string(hook(string(fileread(cfile, Encoding = "UTF-8"))));
    textKey = textHash(text);
elseif ismissing(textKey) || isempty(regexp(textKey, "^[0-9a-f]{64}$", "once"))
    % Not the SHA-256 name the engine writes. A weaker hash made here
    % would let two texts share a cached library, so build none.
    error("phasecont:aot:compile", ...
        "The C file %s is not named after the SHA-256 of its text.", cfile);
end

compilerKey = matlab.lang.makeValidName(name + "_" + version);
% The flags are part of the key, so a library built with other flags or
% link settings is never reused.
key = textKey + textHash(flags) + "_" + compilerKey;
dest = fullfile(root, key);
% The folder name holds the whole key. The file names take its first 16
% digits, which keeps the paths that mex writes short on Windows. Two
% texts whose digests share those digits still get two folders, and the
% engine opens the library by its absolute path, so they never share one.
output = "pcaot_" + extractBetween(textKey, 1, 16);
lib = string(fullfile(dest, output + "." + mexext));
info = struct("Compiler", name, "Version", version, "Flags", flags, ...
    "Library", lib);
if isfile(lib)
    phasecont.internal.aotCacheStamp(dest);
    phasecont.internal.aotKnownKeys(key, true);
    return
end

% Use the emitted file directly unless a test hook supplied different text.
sourceName = string(base) + ".c";
if ~isempty(hook)
    sourceName = output + ".c";
    writeText(fullfile(emitDir, sourceName), text);
end
stub = fullfile(emitDir, output + "_stub.c");
writeText(stub, "void mexFunction(int nlhs, void **plhs, int nrhs, " + ...
    "const void **prhs) { (void)nlhs; (void)plhs; (void)nrhs; (void)prhs; }" + newline);
driver = fullfile(matlabroot, "bin", "mex");
if ispc
    driver = fullfile(matlabroot, "bin", "win64", "mex.exe");
end
args = [driver, "-R2018a", "-silent", string(flagArgs), "-output", output, ...
    sourceName, output + "_stub.c"];
[timeout, account] = phasecont.internal.aotCompileBudget();
% The compiler tree gets MAX_COMPILER_MIB of resident memory (value not
% owner-confirmed). Normal models use well under 100 MiB, and gcc used
% about 1.4 GB for 1 MB of C text of the worst shape that was tried.
MAX_COMPILER_MIB = 1024;
job = phasecont.internal.runBounded(args, emitDir, timeout, true, MAX_COMPILER_MIB);
clear account
if job.TimedOut || job.MemoryExceeded
    if job.KillIncomplete
        stage("keep") = true;
    end
end
if job.TimedOut
    error("phasecont:aot:compile", ...
        "mex exhausted the remaining %.2f seconds of compiler time: %s", timeout, job.Output);
elseif job.MemoryExceeded
    error("phasecont:aot:compile", ...
        "The compiler used more than %d MiB (%.0f MiB seen) and was stopped: %s", ...
        MAX_COMPILER_MIB, job.PeakMiB, job.Output);
elseif job.Status ~= 0
    error("phasecont:aot:compile", "mex exited with status %d: %s", job.Status, job.Output);
end
% Serialize cache admission; two MATLAB processes may finish together.
lockFile = java.io.RandomAccessFile(char(fullfile(root, "publish.lock")), 'rw');
closeLock = onCleanup(@() lockFile.close());
channel = lockFile.getChannel();
lock = channel.lock(); %#ok<NASGU>
if isfile(lib)
    phasecont.internal.aotCacheStamp(dest);
    phasecont.internal.aotKnownKeys(key, true);
    return
end
built = fullfile(emitDir, output + "." + mexext);
candidate = dir(built);
if isempty(candidate)
    error("phasecont:aot:compile", "Compiled library missing.");
end
% Reap staging folders left by dead processes, then make room by deleting
% the least recently used libraries. The folder being admitted and the
% keys this process loaded (Windows only) are never deleted. When that frees too little,
% the library is not cached and the caller uses the JIT.
fits = phasecont.internal.aotCacheTrim(root, 512 * 1024^2, candidate.bytes, ...
    phasecont.internal.aotKnownKeys(key));
if ~fits
    error("phasecont:aot:compile", "Cache exceeds 512 MiB and no library can be evicted.");
end
if ~isfolder(dest)
    mkdir(dest);
end
% Publish the finished file without overwriting a library another MATLAB
% process may already have loaded. It is hard linked, or copied when the
% file system has no hard links.
phasecont.internal.aotPublish(built, lib);
if ~isfile(lib)
    error("phasecont:aot:compile", "mex did not produce %s.", lib);
end
phasecont.internal.aotCacheStamp(dest);
phasecont.internal.aotKnownKeys(key, true);
end

function writeText(file, text)
fid = fopen(file, "w", "n", "UTF-8");
if fid < 0
    error("phasecont:aot:compile", "Cannot write %s.", file);
end
cleanup = onCleanup(@() fclose(fid));
fwrite(fid, char(text), "char");
end

function h = textHash(text)
% Two 32-bit FNV-1a hashes with different seeds of the UTF-8 bytes, as 16
% hex digits. It names the cache folder, so it must be stable, not secret.
% It is not collision resistant, so it hashes only the build flags and a
% text that the test hook changed, never the text the engine wrote.
bytes = uint64(unicode2native(char(text), "UTF-8"));
a = uint64(2166136261);
b = uint64(3735928559);
mask = uint64(4294967295);
prime = uint64(16777619);
for k = 1:numel(bytes)
    a = bitand(bitxor(a, bytes(k)) * prime, mask);
    b = bitand(bitxor(b, bytes(k) + 31) * prime, mask);
end
h = string(sprintf("%08x%08x", a, b));
end

function removeStage(folder, stage)
if ~stage("keep") && isfolder(folder)
    rmdir(folder, "s");
end
end
