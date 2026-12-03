# Model file limits and safety report: plan

Spec: `docs/superpowers/specs/2026-12-03-ode-safety-scan-design.md`. Branch `ode-safety-scan` from f4308cd, in the worktree of `strogatz-figures` (one `target`). Local commits only, `git -c user.name=Nubayat commit`, `git add` by path, imperative subjects of 72 characters or fewer, no attribution. The choices here and the cap values are not owner-confirmed. Status 2026-12-03 morning: T0 to T4 done and gated (d65de92); the false-positive fixes and the evaluation limit were added after the plan (aa2ac53 gated); after a branch review the scan also reads the options the engine recorded (196ab95, 94bec2f); the Bessel order weight landed (00e4d0e, 7d2c36a); call reuse is gated on the side branch `ode-safety-scan-memo` and not landed (owner item 16). See STATUS.

## Global constraints

- Tests first. Each limit gets a test hook (like `IrModel::set_node_limit` and `lower_with_cap`), and the failing-first run uses a small limit so it is quick and small. Every probe-style command runs under `timeout` and `ulimit -v`.
- No result change: after each Rust commit, `~/phasecont-wip/ode-safety-scan-2026-12-03/snapshot.sh <dir>` (built with `cargo build --release -p pc-cli`) gives no diff against `baseline/snap` (572 models, `pc-cli parse --json` and `pc-cli ir`).
- No C ABI change, no change to `tol.m`, `MAX_NODES`, `MAX_DEPTH` or the array and include caps.
- Cargo: `export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""`.
- MATLAB runs alone (check `Get-Process MATLAB` first, never kill one you did not start), with `PHASECONT_BIN` set to a separate stage folder (`%USERPROFILE%\phasecont-stage-scan\bin\win64` for the new build, `...-scan-old\...` for the base build), so other sessions' stage folder is not touched.

## Tasks

**T0 (done).** Branch, probes, baseline snapshot at f4308cd (two runs equal). The base `pc-cli` is saved as `baseline/pc-cli-base`, and the base DLL and MEX are staged in `%USERPROFILE%\phasecont-stage-scan-old\bin\win64`.

**T1. Table limits** (`crates/pc-ir/src/lower.rs`, tests next to the existing lowering tests).
1. Failing tests: over the count limit, over the points limit (after array expansion of `table t[1..N]`), exactly at both limits passes, and the message names the model's figures and the limits; with a hook that sets small limits.
2. Add `MAX_TABLES`, `MAX_TABLE_POINTS` and the check from the table headers in `lower_impl` before the tabulate loop; over a limit, `TooLarge` and no table built.
3. Add lowering statistics (tables, total points) to `IrModel` or a stats function, and a corpus test that lowers every `.ode` under `crates`, `books`, `references` and `tests` that lowers today and asserts each cap is at least 10 times the corpus maximum.
4. Measure the bound: time and peak memory of `pc-cli ir` on a model at the proposed caps (release). Record the corpus maximum, the bound and the value in the commit message and in STATUS. Proposed start: 64 tables and 4000000 points.

**T2. Inlining work budget** (same file).
1. Failing tests, each with a small budget through a hook: the doubling chain is refused with `TooLarge` and a message naming the limit; a chain of a few levels over one function with a large body is refused (work, not calls); many tables whose formulas each call a moderate chain are refused because the budget is shared; a model under the budget lowers unchanged; lowering stops early once the DAG is over its node cap.
2. Count `expr` visits made inside an inlined frame, in one counter per `lower_impl` shared with `lower_bodies` and every `tabulate` scratch lowering; past `MAX_INLINE_WORK`, fail once and stop expanding. Return early from `expr` and `call` once `dag.exceeded()` is true.
3. Extend the corpus test with the work count. Measure the bound (about 1 s of inlining work, release).
4. **Gate**: the four cargo checks, the snapshot diff, `buildtool mex` into `...-scan` and the full MATLAB suite alone with 0 failed. This is the commit to stop at if the night runs out.

**T3. Diagnostic cap and long stray lines** (`crates/pc-ode`).
1. Profile `pc-cli parse --json` on one line of 160000 stray characters to find the cost that grows with the line; fix it without changing any diagnostic.
2. Failing tests: a file of stray characters past the cap gives exactly the first `cap` diagnostics plus the existing count of the rest (the `TOO_MANY_DIAGNOSTICS` summary), and runs in bounded time; a file under the cap is unchanged.
3. Cap the lexer's and the statement parser's diagnostic vectors at the existing `MAX_DIAGNOSTICS`, counting the dropped ones into the summary the loader already makes. First check that each pass emits in position order, so per-pass caps keep the same final list.
4. Over-cap diff: generated files (lexer only, parser only, mixed) through `baseline/pc-cli-base parse --json` and the new `pc-cli parse --json`; any difference, the dropped count included, stops T3.

**T4. `phasecont.scanModel`** (`toolbox/+phasecont/scanModel.m`, `tests/ScanModelTest.m`, help and `docs/` mention).
1. Failing tests (MATLAB): a clean model gives "ok" and its counts; tables over the limit and a doubling chain give "refused" with the engine message and do not throw; a BiDi character in a comment, a NUL, an `#include` line and `@ dll_lib=x` each give a finding with its line; a session file is scanned from its stored source without building a model; a missing file throws `phasecont:scan:noFile`.
2. Implement the text checks and the engine check of the spec: try/catch around the engine call, every `phasecont:engine:*` error a "refused" finding with its id; the NUL finding says the engine reads only the text before the first NUL; the state count over 1000 is a warning; the printed report says "ok" covers parse and lowering, not compile. Free the handle. Never call `Model`, `model_compile` or `Session.load`. Before adding the file, grep for lists of public functions (package file lists, `functionSignatures.json`, API tests) and update them.
3. One test in `tests/ModelTest.m` (or the scan test) shows the table limit through `phasecont.Model`: it fails on the base DLL (staged at `...-scan-old`) and passes on the new one.

**T5. Gates and review.**
1. Cargo four checks; snapshot diff empty.
2. `scripts/matlab-win "setenv('PHASECONT_BIN', ...); buildtool mex"` for the new build; the new tests against the old and the new DLL; the full MATLAB suite alone with 0 failed (with the LaTeX PATH line).
3. One read-only review of the branch, fixes with failing-first tests, then STATUS (findings, caps with corpus maximum and bound, rulings, owner items) and this plan and the spec in one docs commit.

Stop rule: if morning comes first, stop at the last gated commit and report the rest as planned, not done.
