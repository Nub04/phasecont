# Model file limits and an opt-in safety report (design)

Date: 2026-12-03. Branch `ode-safety-scan`, cut from `strogatz-figures` at f4308cd. Status: the owner chose option 2 on 2026-12-03 ("have it do option 2"): an opt-in report of a model file before it loads, plus fixes for the gaps it finds. The design choices below and each cap value are not owner-confirmed.

## What loading a model can do today

A read-only map of the load path (three readers, 2026-12-03) and probes with `pc-cli` (release build of f4308cd, run under `timeout` and `ulimit -v`) found:

| Finding | Evidence | Reached from MATLAB |
|---|---|---|
| Tables have no count or total-size limit. One 40-byte line `table t[1..64] % 1000000 0 1 x` built 64 tables: 1.0 GB and 3.6 s in `pc-cli ir` (16 tables 255 MB and 0.6 s, 4 tables 60 MB). The array caps allow about 100000 copies of one line. `tabulate` also clones every earlier table into each new scratch DAG (`crates/pc-ir/src/lower.rs`). | probe | yes, `model_from_ode` lowers at load |
| Function-call inlining has no work limit. `f0(u)=u+1`, `fk(u)=f(k-1)(u)+f(k-1)(u)`, k = 1..L: L = 20 took 0.18 s, L = 24 2.7 s, L = 28 46 s, memory flat (hash-consing keeps the node count small). L = 40 would take days. The node cap is soft and checked only after lowering. | probe | yes |
| A long line of stray non-ASCII characters costs time that grows faster than the line. 160000 on one line: 2.0 s with `--json`, 7.2 s in text mode; the same characters 100 per line: 0.04 s. The lexer and statement parser keep every diagnostic before any cap. | probe | yes |
| NUL, BiDi controls (U+202A to U+202E, U+2066 to U+2069) and zero-width characters (U+200B to U+200F, U+FEFF after byte 0) inside a comment pass silently; diagnostics escape only control characters. Through MATLAB the gateway passes `strlen(text)`, so text after a NUL is never parsed and the SHA-256 covers the truncated text. | code reading | yes |
| `#include` is refused by the MATLAB front end (ODE0060). `pc-cli` follows includes to any path with no size cap on the read. | code reading | CLI only |
| `@ dll_lib`, `dll_fun`, `logfile`, `output` and `backimage` are recorded in `Model.Options` and never acted on, with no diagnostic. | code reading | yes |
| Loading a session file parses, lowers and JIT-compiles the stored source and evaluates it once before the hash check. | code reading | yes |
| State count: one range line `x[1..n]'=-x[j]` gives `pc-cli ir` (which builds every derivative entry) 0.6 s and 114 MB at n = 1000, 3.6 s and 439 MB at 2000, 18.7 s and 1.7 GB at 4000: memory grows like n squared. Not fixed here. | probe | through derivative entries |

Name cleaning (the option 2 audit, by reading only): no variable, parameter, function or comment text from a model reaches the generated C, CUDA, OpenCL or Metal source; the emitters write node ids, slot indices and hex-float constants, and compiler options come from the device and fixed flags. The LaTeX export escapes every TeX special character and removes control characters (`crates/pc-latex/src/escape.rs`, with a proptest), and `latexmk` runs with `-no-shell-escape`, `-norc`, a fixed document name and no shell. No toolbox code passes model or session text to `eval`, `feval`, `str2func` or `system`. Two loose ends, not fixed here: other Unicode characters pass through the LaTeX escaper unchanged (safe with the default template), and the doc line of `crates/pc-codegen/src/lib.rs` names LaTeX and MATLAB emitters that the crate does not contain.

## Scope

In, each its own commit, in this order:

1. **Table limits.** `MAX_TABLES` and `MAX_TABLE_POINTS` (total declared points over all tables after array expansion), checked in `lower_impl` from the headers before any table is built. Over either limit, lowering fails with `IrErrorKind::TooLarge` and a message that names the model's count and total and the limits. No table data is built.
2. **Inlining work budget.** Inlining walks the whole body of a user function at each call, so the cost is calls times body size: about 22 doubling levels over one function with a 100000-term body stay under any call-count limit and still walk about 4e11 nodes. The budget therefore counts `expr` visits made inside an inlined frame, and it is one budget per `lower_impl`, shared by the main lowering, `lower_bodies` and every table's scratch lowering (a per-scratch counter would give each table its own budget). Past `MAX_INLINE_WORK`, lowering fails with `TooLarge`, naming the limit. Lowering also stops early once the DAG has exceeded its node cap, instead of finishing and then reporting it. A budget, not memoisation: memoising calls could change the graph of an op that is not interned, which would break the 0 ulp results rule.
3. **Diagnostic cap in the lexer and the statement parser**, and removal of the cost that grows with the length of a line of stray characters. Up to the cap, every diagnostic stays exactly as today.
4. **`phasecont.scanModel`**, the opt-in report (below).

Out, listed for the owner: the CLI include loader (any path, no read cap); session load compiling before an opt-in; the gateway's `strlen` (NUL truncation); new parser diagnostics for NUL, BiDi or zero-width characters or for the ignored options; any change to the existing limits (`MAX_NODES`, `MAX_DEPTH`, the array and include caps); a limit on the state count (the report shows it against a threshold); fuzzing (option 3).

## Cap values

Each cap is set from two numbers, both measured during the build and recorded with the value: the corpus maximum over the 572 tracked `.ode` files, and a bound of about 1 s and a few hundred MB on this machine (release build). The cap sits below the bound and at least 10 times above the corpus maximum. A corpus test keeps that true. Today's corpus uses at most 2 tables and 101 points per table (grep, 2026-12-03); inlining work is measured by the new counter. The corpus test walks the tracked source folders (`crates`, `books`, `references`, `tests`), never `target` or `.claude`.

## The report

`R = phasecont.scanModel(source)`, where `source` is an `.ode` file, a session file (`*.pcsession.json`) or model text passed as `phasecont.scanModel(Text=t)`. It never builds a `Model`, never compiles and never runs the model. For a session file it reads the stored source through the session codec's JSON reader only.

Steps:

1. Text checks in MATLAB: NUL characters (the finding says the engine reads only the text before the first NUL), BiDi and zero-width characters (with line numbers), the count of other non-ASCII characters, the longest line, `#include` lines (marked absolute, `..`, drive or UNC where so, and "refused by the MATLAB front end"), and `@` options in {`dll_lib`, `dll_fun`, `logfile`, `output`, `backimage`} ("recorded, not acted on").
2. Engine check: `pckern("model_from_ode", text)`, which parses and lowers but does not compile, under the new limits; the handle is freed at once. The call is wrapped in try/catch: any `phasecont:engine:*` error (a refusal, a `TooLarge` limit, text over 16 MiB, text that is not UTF-8, a panic) is a "refused" finding with its id and message. A state count over the threshold (1000, from the probe above) is a warning finding. Warnings for unsupported statements (ODE0028 to ODE0038) become findings. On success the summary gives states, parameters, functions and aux counts.

"ok" means the text checks found nothing and the model parses and lowers within the limits; it says nothing about compiling or running the model, and the printed report says so. `R` is a struct: `Source` (file name or "text"), `Verdict` ("ok", "warnings" or "refused"), `Findings` (a table with `Severity`, `Kind`, `Line`, `Message`), `Summary` (counts) and `Limits` (the caps in force). With no output argument it prints the report. It throws only for bad input (no such file, a session file that is not a session); a model the engine refuses is a finding, not an error.

## Checks

- **Over-cap inputs.** The corpus has no file over the new diagnostic cap, so the snapshot cannot see that change. Generated over-cap files (lexer only, parser only, mixed) are diffed between the saved base `pc-cli` and the new one with `parse --json`, the dropped count included; a non-empty diff stops that task.
- **No result change.** `pc-cli parse --json` and `pc-cli ir` over all 572 models are snapshotted at f4308cd (deterministic, two runs equal). After each Rust commit the snapshot diff must be empty. The existing 0 ulp and hash-pin tests run in `cargo test`.
- **Bounded red runs.** Each limit gets a test hook in the style of `IrModel::set_node_limit` / `lower_with_cap`, so the failing-first test runs against a small limit and cannot hang or allocate much. Any probe-style test runs under `timeout` and `ulimit -v`.
- **MATLAB.** The Windows DLL and MEX are rebuilt and restaged; one new MATLAB test is shown failing on the old DLL and passing on the new one.
- **Gates.** `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check`, and the full MATLAB suite run alone with 0 failed.

## Error text

Over a limit, the message names the limit and the model's own figure, for example "the model declares 70 tables with 7000000 points in all; the limits are 64 tables and 4000000 points". MATLAB raises it as `phasecont:engine:model`, as for every other lowering error.
