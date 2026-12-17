# Security policy

## Reporting a problem

Please do not open a public issue for a security problem. Use the "Report a
vulnerability" button on the repository's Security tab, which sends a private
report to the maintainer. Include the PhaseCont version, the operating system,
the MATLAB release and the smallest model, session or folder that shows the
problem.

You should get an answer within 7 days. A fix goes into the next release, and
the release notes name the problem once the fix is out.

## Supported versions

Only the latest release gets security fixes. Code on `main` that is not yet
released is fixed on `main`.

## What counts

PhaseCont reads `.ode` model files and session files, compiles models to native
code inside MATLAB and loads GPU libraries. A problem is a security problem
when opening such a file, or running PhaseCont from a folder someone else
prepared (other than the current-folder limit below), can run code, write files outside the folders PhaseCont documents, or
send data off the machine. A crash or a wrong result from a hostile file is a
normal bug unless it corrupts memory.

## Known limitations

These limits are known. They are documented, and reports about them are not
handled as vulnerabilities, but a way around a stated mitigation is.

1. **Current folder.** MATLAB resolves a function or MEX file in the current
   folder before the installed toolbox. In the installed package the engine
   MEX file is in a private folder, so a file named `pckern` in your current
   folder does not run in its place. A planted `+phasecont` folder, or a file
   with the name of a toolbox or MATLAB function that the toolbox calls, in
   your current folder still runs. Keep MATLAB in a folder you control (see
   below). A repo checkout or a build that puts the MEX file on the path has
   no private folder and gets no protection.
2. **`pc-cli` and `#include`.** `pc-cli` follows `#include` to any local path,
   including absolute paths and `..`, so running it on an untrusted `.ode`
   file can show lines of other files on your machine in its diagnostics. On
   Windows it refuses network, device, mapped-drive and reparse-point paths in
   the part of an include path that the file supplies, and it does not check
   the folder of the including file. The MATLAB toolbox refuses `#include`.
   There is no restricted include mode yet.
3. **AOT compiler resources.** With `Codegen` set to `"aot"`, a model file,
   MAT file or session can make `mex` build a large C file. PhaseCont limits
   the emitted C to 16 MiB, the compiler time to 120 seconds per MATLAB process
   and the cache to 512 MiB, but it does not limit the memory the compiler
   uses. It never deletes from the cache: once the cache holds 512 MiB, later
   AOT builds fall back to the JIT until you clear the PhaseCont folder under
   `tempdir`. A killed MATLAB, or a compiler that cannot be stopped after a
   timeout, can leave a staging folder in that cache folder, which nothing
   counts or removes. The default evaluator is the JIT and is not affected.
4. **Included text in lines.** The loader caps included text at 16 MiB in
   total, counted in bytes. A file of 16 MiB of newlines passes that cap and
   makes the source map hold one entry per line, which takes a few hundred MiB
   of memory.

## MATLAB current folder

Keep MATLAB in a folder you control when inspecting files from elsewhere.
Pass their paths to PhaseCont instead of making their folder current or adding
it to the MATLAB path. MATLAB can resolve functions, including toolbox and MEX
entry points, from the current folder before reaching the installed toolbox.
