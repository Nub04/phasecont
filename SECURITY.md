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
2. **`pc-cli` and `#include`.** `pc-cli` confines `#include`, and the
   `model` key of a `dde-*` problem file, to the folder tree of the top file
   (the problem file for `dde-*`), judged by canonical path so `..` and
   symbolic links cannot leave it. Files inside that tree stay readable, and a
   file in it can show lines of other files in the tree in its diagnostics, so
   keep an untrusted model in its own folder. `--allow-outside-includes` lifts
   the limit. On Windows it also refuses network, device, mapped-drive and
   reparse-point paths in the part of an include path that the file supplies,
   and it does not check the folder of the including file; a link inside the
   tree that points to a network share is refused only after a metadata call
   on it. The MATLAB toolbox refuses `#include`.
3. **AOT compiler resources.** With `Codegen` set to `"aot"`, a model file,
   MAT file or session can make `mex` build a large C file. PhaseCont limits
   the emitted C to 16 MiB, the compiler time to 120 seconds per MATLAB process
   and the cache to 512 MiB, and the resident memory of the compiler process
   tree to 2048 MiB, checked by sampling (about once a second, every 5 seconds
   on Windows), so a compiler that allocates faster than that can pass the
   limit before it is stopped. If the memory cannot be read, the limit is not
   in force and PhaseCont warns with `phasecont:aot:memoryUnknown`. When the cache would pass 512 MiB it deletes the
   least recently used libraries, and it deletes staging folders older than 24
   hours that a killed MATLAB, or a compiler that cannot be stopped after a
   timeout, leaves behind. Both run under the cache lock and delete only
   folders whose canonical path is directly inside the cache root. A symbolic
   link that points elsewhere is skipped and not followed; junctions rely on
   the canonical path check and have not been tested on Windows. The cache
   root itself is not used, and the model runs on the JIT, when it is a link or
   a junction to another place or belongs to another user. The default
   evaluator is the JIT and is not affected.
4. **Included text in lines.** The loader caps included text at 16 MiB in
   total, counted in bytes. A file of 16 MiB of newlines passes that cap and
   makes the source map hold one entry per line, which takes a few hundred MiB
   of memory.
5. **`.mat` files.** A `.mat` file from somebody else can run code in MATLAB
   when MATLAB loads it, with or without PhaseCont, so open only `.mat` files
   of people you trust. `.ode`, `.pcsession.json`, `.xml` and `.csv` files are
   data. Of a `.mat` file the Fit panel takes only real, full arrays of
   numbers, which it finds in the bytes of the file before it loads anything.
   From a version 7.3 file it reads them without `load`, and every other
   variable stays unread. From an older file it gives `load` the name of the
   number, or for more than one a temporary copy that holds them alone.
   When such a file also holds a table, a string, another object, a figure or
   a function handle, `load` gets a temporary copy of the file that holds the
   numbers alone, since MATLAB reads the data of those when it opens the
   file. It refuses a file that does not read as a MAT-file. This holds for
   the Fit panel only, and MATLAB, not PhaseCont, reads the numbers of an
   older file, so the check is no reason to open a file you do not trust. A
   saved PhaseCont object in a `.mat` file that you load yourself builds no
   model from a file or network path named in that file.

## MATLAB current folder

Keep MATLAB in a folder you control when inspecting files from elsewhere.
Pass their paths to PhaseCont instead of making their folder current or adding
it to the MATLAB path. MATLAB can resolve functions, including toolbox and MEX
entry points, from the current folder before reaching the installed toolbox.
