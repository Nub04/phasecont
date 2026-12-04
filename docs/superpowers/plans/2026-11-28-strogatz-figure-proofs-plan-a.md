# Strogatz figure proofs, plan A (MATLAB) implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the twelve hand-written `check_*` methods of `tests/StrogatzFigureTest.m` with one shared verifier package, `tests/+figproof/`, that checks each figure against a general theorem (T1 to T7 in `books/strogatz/PROOFS.md`), add a sampled test that applies the same verifiers to random parameters, and record which theorem backs each figure in the manifest.

**Architecture:** Each figure gets an instance file (`tests/+figproof/+inst/fig_*.m`) that holds the model equations `f` and `J` written by hand, the parameter box and a list of claims. `figproof.tieRhs` ties the hand-written `f` and `J` to the engine's compiled model on random points, so the verifiers can use them as an independent oracle. Eight theorem verifiers, covering T1 to T7 (`equilibrium1d`, `linearType`, `equilibria`, `trajectory`, `locus`, `cycle`, `homoclinic`, `map`) check the engine's output against the theorem and then run the figure's claims. A moved-claim test proves each figure's checks can fail.

**Tech Stack:** MATLAB R2026b through `scripts/matlab-win`, `matlab.unittest` (`TestCase`, `IsEqualTo`, `AbsoluteTolerance`, `RelativeTolerance`, `IsLessThan`), base MATLAB `fzero`, `eig`, `svd` and `ode45` as oracles, `RandStream("twister")` for sampling and `RandStream("twister")` for the tie draws as well, the existing PhaseCont API.

**Spec:** `docs/superpowers/specs/2026-11-28-strogatz-figure-proofs-design.md` as of commit d56291f. Read it before Task 1. The spec wins over this plan except for the rulings listed below.

## Global Constraints

- Plan A is MATLAB only. Lean is plan B: every `proof.lean` field is `[]`, and a claim whose target label is L carries H until plan B.
- Labels: L (Lean, no `sorry`, audited), H (by hand in `PROOFS.md`), C (cited by book and section), N (numeric against an independent oracle). Plan A uses H, C and N.
- No book text: no captions, no book sentences, no printed data tables in scripts, manifest, gaps, comments or commit messages. Never commit, quote or upload the PDF, and send no book content to any outside tool or search.
- Citations in `PROOFS.md` name book and section only.
- Rule 9: every closed form is derived in `PROOFS.md` from the model equations, or the claim uses a numeric oracle. A formula that cannot be confirmed stops that claim and goes to the owner; work on the other claims goes on.
- Tolerances: the twelve figure checks keep their old values. A new tolerance (`tieF`, `tieJ`, `f`, `test`, `cusp`) is frozen once by the freeze rule and never loosened afterwards. A failure after the freeze is a finding, recorded and stopped, with no retry and no tolerance change.
- Freeze rule (spec L167): keep the starting value if the worst residual is under it; otherwise use the smallest power of ten at or above 10 times the worst residual. The owner confirms each frozen value.
- Timing: the figure class has a 90 s budget, measured cold before and after the migration. Going over is an owner finding. Never run timing alongside other work on the machine.
- Out of scope: toolbox, engine, C ABI and `.mltbx` changes. No public API change, no C ABI change, no new dependency, no install.
- No GPL code, no XPPAUT `.ode` files, no Python in the repo. Base MATLAB only.
- Writing: no em dashes, plain verbs, nub-humanizer in embedded mode for comments and commit messages.
- Commits: local only, on `strogatz-figures`, `git add` by path (never `CLAUDE.md`), identity `git -c user.name=Nubayat commit`, imperative subject of 72 characters or fewer, no AI attribution of any kind. No push from a task; the controller pushes only a commit that passed the four checks and a full MATLAB run with 0 failed, never with force.
- Before every commit, in the worktree: `export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""` then `cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check` (baseline 2995 passed, 0 failed, 26 ignored; no Rust changes are expected).
- Subagents, if used: set `model` to `sonnet` or `haiku` on every one. Give them no book content.

## Rulings (where this plan departs from or fills in the spec)

Each line: what was decided, why, and what it costs if wrong.

1. The tie freeze is the first step of the migration (Task 3), not part of the skeleton as the spec's Order says. The tie needs the twelve instance files, which the skeleton does not have. Cost if wrong: one extra MATLAB run.
2. The spec's six Order steps become nine tasks: PROOFS.md, skeleton, instances and tie freeze, three migration tasks by verifier family, sampled test, manifest, docs. Each migration task writes its own mapping rows into `PROOFS.md` instead of one mapping step at the end. Cost if wrong: mapping rows spread over three commits.
3. `locus` takes kind `EP` for "every row is an equilibrium" on top of LP, BP, CP and H. When `curve.Type` equals the kind, `locus` checks every row against it. The wrong-kind tests need the `EP` kind.
4. A verifier called with `Group = ""` runs no claims. Used when the claims sit on a different object than the theorem check (10.3.4 doubling, 12.2.2).
5. `claims` treats an empty or NaN `actual` as a failure, and `bound` fails on an empty or NaN value. `verifyLessThan` would pass an empty array.
6. A claim can be moved only if it is a `check` with finite `AbsTol > 0` and `RelTol < 0.8`. The shift `10 (a + r |e|)` then always lands outside the tolerance. No moved claim gains an AbsTol to meet this: all twelve keep today's AbsTol (root 1e-9, end time 1e-12, equilibria 1e-9, BP r 1e-6, LP h 1e-6, H b 1e-6, H r 1e-6, H mu 1e-6, fixed point 1e-12, PD r 1e-6, image 1e-14, T 1e-8). A RelTol-only claim is refused; if one is ever needed, the condition becomes a + r|e| > 0 entry by entry, which the proof in `moveClaim`'s header covers.
7. `tieRhs` runs once per sampled row, not once per draw, because `f` and `J` do not change with the drawn values beyond the parameters, which the tie already draws from `pbox`.
8. Oracles live in the claims (`fzero`, `ode45`, `homOracle`), not in the verifiers. Verifiers check the theorem only. One exception: 2.2.6 (`xs = fzero(@(x) x - cos(x), v.x0)`) and 10.1.3 (`fzero(..., v.guess)`) compute their root when the instance is built, because `moveClaim` needs a numeric expected value. The root depends only on `v`, never on engine output, so the claim still compares the engine with an independent value.
9. 8.4.3 checks no `Cycles` claim in the book row (the old check had none); the sampled row checks the first period.
10. On a map, `Model.rhs` returns `F(x)`, so the tie compares `inst.f` with `F` directly.
11. Hopf curves carry no per-row omega; `locus` checks omega only at specials that carry `Data.omega`.
12. Logical claims replace `verifyNotEmpty` and `verifyGreaterThan` (for example `"both sides"` compares `any(o.U < 0) && any(o.U > 0)` with `true`).
13. The tdplot claims and the cobweb claims are merged into a few claims each, drawn on a hidden figure through `figproof.internal.hidden`.
14. The logistic 2-cycle uses `Iterate = 2`. The sampled 2-cycle guess is `x+ + 0.01`, not `x+ + 0.05`, because a guess 0.05 away can converge to the fixed point at r = 3.1. These are two different quantities: the spec gives no 2-cycle guess offset, and its 0.05 is the T2 row margin of the damped oscillator (|c| ≥ 0.05 and |c² − 4k| ≥ 0.05·4k), which this plan keeps as written.
15. Sampled rows call the engine directly with the drawn values; they do not run the figure scripts.
16. Closed forms are computed from `v` (the values struct), never typed as literals, so a manifest edit moves them.
17. Each sampled row needs at least one converged draw. Task 7 reports converged/total for every row, and a row below total goes to the advisor with the parameters of its unconverged draws. A skipped draw (ruling 30) is a FAIL and never counts as converged.
18. 12.2.2 takes `X0` from `out.Result` and adds a direct check that `out.Result.X0` equals `out.Start`. Superseded by ruling 24.
19. The 6.4.7 eigenvalue oracle is `eig(inst.J)` inside `equilibria`, plus the closed-form claim.
20. `RecordingCase` has only `verifyTrue`, because every verification in `+figproof` goes through `tc.verifyTrue`.
21. A sampled failure at book tolerance is stopped and recorded, never loosened.
22. No email address in the commit identity.
23. The tie passes when the worst gap is strictly below the tolerance, through `bound`, where the spec says "at most". The strict test is the stricter one, never looser. Cost if wrong: a gap exactly equal to the tolerance fails, which a freeze at a power of ten above 10 times the worst gap never meets.
24. 12.2.2 rebuilds the grid `X0` from `v` the way the figure script builds it, and drops the check against `out.Start`. This supersedes ruling 18, because a claim that reads `out.Start` compares the output with itself. Cost if wrong: a script that builds a different grid from the manifest values fails the claim, which is the intent.
25. `trajectory` checks only the form of each orbit (T strictly increasing with at least two samples, X of size numel(T) by n, finite entries, fixed parameters) and refuses a group with no claim whose label contains `ode45`. T4 says the orbit is unique, and that claim is the one that compares it with an independent solver. Cost if wrong: a trajectory figure must carry an `ode45` claim even where a closed form would do.
26. The package copy `figproof.internal.cdJacobian` stays when Task 4 deletes the local one. The local `splitDistance` and `yZero` stay until Task 6 deletes them, when the last figures that call them migrate. Cost if wrong: two copies of each live for one or two tasks.
27. `fixedParams` compares the fixed parameters with `pbase` by position, because a branch carries the parameter names in order. Cost if wrong: a model that reorders its parameters fails the check.
28. In the migration tasks, `PROOFS.md` changes only in its `## Mapping` rows; Task 6 also freezes `f`, `test` and `cusp` in `tol.m`; if one of them FAILs in Task 5, Task 5 stops BLOCKED under ruling 34. The theorem sections stay as Task 1 wrote them. Cost if wrong: an error in a theorem section found during a migration waits for Task 9.
29. Verifiers run the group claims on the original object: `equilibria` passes the original `pts` and `trajectory` the original `traj`, not the cell it wraps them in, because the claims were written against the figure's output. Cost if wrong: none found.
30. `linearType` skips a row's type check when |Δ| ≤ b·s2, or when Δ > 0 and either |τ² − 4Δ| ≤ b·s2 or |τ| ≤ b·√s2, with s2 = ‖J‖_F² and a fixed band b = 5e-7. Δ and τ² − 4Δ scale as λ² and τ as λ, which is why the bands use s2 and √s2. b is fixed and is not one of the tolerances the freeze rule moves. On 5.2.8 it skips |c ∓ 2| ≤ 7.5e-7 and |c| ≤ 7.1e-7, no wider than the 1e-6 exclusions of today's check (StrogatzFigureTest L493-525). It contains classify's own band (1e-9, the same scaling with s = ‖J‖_F), so a mismatch at a boundary can only cause a false fail. Skipped rows are counted on a `figproof-skip` line. A skipped row FAILs by default; `AllowSkip = true` is passed only on the book 5.2.8 call, because today's check skips the rows within 1e-6 of c = −2, 0 and 2 on purpose. Sampled calls keep the default, so a skipped draw FAILs and goes to the advisor with its draw parameters. A check with every row skipped fails. `equilibria` has no skip allowance, because today's 6.4.7 check excludes no point: a point with min |Re λ| ≤ `t.test`·(1 + max |λ|) fails its stability check. The coverage of the four regions and the tdplot stays in the 5.2.8 "types by region" and "tdplot" claims. Cost if wrong: a book row inside the band goes unchecked for type, though it is still checked for f = 0, its eigenvalues, T and D.
31. The eight `check_fig_*` functions that later tasks migrate return `inst = []` until then, set by a sed run that puts `inst = [];` on the line after each signature, so the harness prints `skipped (not migrated)` for them. Cost if wrong: the count lines in Tasks 4 and 5 differ.
32. Each migration run expects exactly one FAIL line per moved claim and no other: four in Task 4, eight in Task 5 and twelve in Task 6. Any other FAIL line, or a `missed` line, is a bug. Cost if wrong: none, since the expected lists are exact.
33. The `FigproofTest` cases build mimic objects as structs, with function handles for the methods a verifier calls, such as `classify()`, so they need no engine. The helpers go after `setClaim`, and `toy()` stays a Static method. Cost if wrong: a verifier that reads a property the mimic lacks fails in the unit test instead of in a figure.
34. `[tol f]`, `[tol test]` and `[tol cusp]` are project tolerances. Task 6 freezes them once, when every figure runs a verifier, over the real figures (the toy figures are left out), and writes the worst residual and the frozen value into its report and the ledger. The freeze rule covers that first freeze only. If one FAILs at its first measurement in Task 5, Task 5 does not raise it: it stops BLOCKED with the worst residual and the value the rule would give, for the advisor. A worst residual of 0 is safe, because the freeze keeps the start value whenever the worst residual is under it. Task 7 does not move them: a sampled failure of one is recorded and stopped. Cost if wrong: a value frozen on the book rows that is too tight for a sampled row stops Task 7 for an owner decision.
35. `locus` with a kind the curve does not carry fails once, with `<figure> T5 <kind> points found`, instead of once per row. Cost if wrong: none.
36. `cycle` and `homoclinic` raise `figproof:badInstance` unless the group holds a claim whose label contains `closure` or `oracle`, which `figproof.internal.requireClaim` checks. The verifiers check only structure, such as finite positive periods; the closure, midpoint and oracle claims are what tie the orbit to the flow. Cost if wrong: a new cycle figure must name its claim that way.
37. In R2026b a test that errors outside `verifyError` counts as both Failed and Incomplete, and a verify failure counts as Failed only (probed in this session). The expected counts of the red runs use this. Cost if wrong: an expected count line is off by the number of errors.
38. `linearType` accepts an EP branch (rows from `br.classify()`, used by 5.2.8) or a Point (`pt.classify()`), where the spec names only branches. Cost if wrong: one more input form to test.
39. The row harness ties each instance to its model with `figproof.tieRhs(testCase, inst, strogatzModel(string(row.model)))`, because most figure output structs carry no Model. Cost if wrong: a script that loads another model than its manifest row names ties against the manifest model, which is the authority.
40. Instances are called with `feval` on `"figproof.inst." + script`, because a package function cannot be reached through a dynamic field. Cost if wrong: none.
41. A `lean` name passes when its file holds `theorem <theorem>` or `theorem <full name>` as a whole token: no word character, dot or prime may touch either end, so `root` does not match `root_two` (D-R41). Plan A uses only the figure files `F<a>_<b>_<c>`; theorems about a whole class of figures are plan B. Cost if wrong: plan B may need a second name form.
42. `leanSources` is its own internal function, and `proofProblems` takes its result as a struct, so the schema tests run on sources built in memory with no files. Cost if wrong: none.
43. A single test runs as `runtests('Class/method')` with `tests` on the path. Cost if wrong: none.
44. Task 9 measures the after time and reruns the sampled class cold, each in a fresh MATLAB with nothing else running. If the Task 3 before time is lost, the report says "not recorded" and cites slice 0 (42.9 s, 2026-11-26) instead of rerunning the old code. Cost if wrong: the before and after times come from different sessions.
45. The theorem map in `PROOFS.md` goes just before `## Mapping`, so the Mapping table stays the last section and later rows can still be appended to it. Its heading does not start with `## T`. Cost if wrong: none.
46. Task 9 compares the Mapping rows of each figure with the old verify calls at d56291f, and every difference has a named reason: the merged tdplot claims of 5.2.8 (ruling 13), the 10.1.3 trajectory and tag checks merged into the cobweb claims, the 6.4.7 marker counts merged into one claim, and the two 8.4.3 rows that Task 7 adds. Cost if wrong: a dropped old check hides behind a count that matches by chance.
47. The figure class expects 28 tests with 1 incomplete, the 6.4.7 app row with Plot = true, which `assumeFalse` skips by design, as in slice 0. Cost if wrong: none.
48. The sampled rows draw from `RandStream("twister", Seed = k)`, one seed per row, and the tie draws from `RandStream("twister", Seed = 0)`, as the spec says. In R2026b `RandStream("twister")` has Type `mt19937ar` and gives the same draws (checked in R2026b on 2026-11-28). Both seeds are fixed, so a run repeats exactly. Cost if wrong: none.
49. The 6.4.7 `ode45` oracle uses RelTol 1e-12 and AbsTol 1e-14, as today's `check_fig_6_4_7` does (L281-282), where the spec's table says 1e-12. The smaller AbsTol makes the oracle stricter, never looser. Cost if wrong: none.
50. 8.4.3 checks μ at AbsTol 1e-4 on the first row and on the last row with μ ≥ bracket(1) + 1e-4, exactly as today's check does (L412-423). The last HOM row (c = 1.1, μ ≈ −0.95268) lies outside the bracket, so nothing is looser than today. Cost if wrong: none.
51. Lorenz draws give r_H up to 36 (σ = 6, b = 3), so a drawn r reaches about 40 against `pbox` r [5 35]. The tie draws only from `pbox`, so a drawn r above 35 runs at parameters the tie never drew. Cost if wrong: a sampled Lorenz row runs at an r the tie never drew.
52. A MATLAB log from `scripts/matlab-win` ends every line with CR LF, and `runtests` prints its progress dots, sometimes with a space, at the start of the first line a test prints. Every grep over a MATLAB log in this plan reads the log through the filter in Commands, so a `$` anchor, a `^figproof-` anchor and awk's `$2` all see the line as the test printed it. Found in Task 3: the anchored grep skipped the 2.2.6 tie line, and the worst gaps were unchanged once it was read. Cost if wrong: none, the filter only removes the CR and the leading dots and spaces.

## Review Focus

1. **A claim that cannot fail.** A check whose expected value is computed from the same output it checks passes on any engine output. Every migrated figure runs its moved claim and must print `figproof-moved <figure> <claim> caught` (the harness in Task 4, used in Tasks 4 to 6).
2. **A model with no parameters.** `cosine_flow`, `cosine_map` and `rabbits_sheep` have `pbase = zeros(0,1)`. `tieRhs` must call `rhs(x)` without a parameter argument and `rowParams` must return an empty column (FigproofTest cases in Task 2).
3. **Fixed parameters that drift from `pbase`.** An engine bug that changes a fixed parameter along a branch would pass every theorem check. `fixedParams` compares the fixed parameters of every row and special point with `pbase` (drift test in Task 4).
4. **A sampled equilibrium that does not converge.** The engine raises `phasecont:engine:numeric`; the draw is counted as not converged and logged, not failed, and the row needs at least one converged draw (Task 7). Task 7 reports converged/total per row; a row below total goes to the advisor with its draw parameters, and a skipped draw (ruling 30) is a FAIL, not converged.
5. **A manifest theorem missing from `PROOFS.md`.** A `proof.theorems` entry with no matching `## T<n>` heading must fail the schema test (`proofProblems`, Task 8).

---

## Local paths

The commands use these placeholders. Each stands for a folder on the developer's machine and none is in the repo.

| Placeholder | Folder |
|---|---|
| `<worktree>` | the checkout of branch `strogatz-figures` |
| `<scratch>` | a throwaway folder outside the repo, for logs |
| `<stage>` | the Windows folder (under `/mnt/c`) that holds the staged win64 binaries |
| `<texbin>` | the Windows folder with the TeX programs the LaTeX tests need |

## File structure

| File | Responsibility |
|---|---|
| `books/strogatz/PROOFS.md` | T1 to T7: statement, conditions, derivations per figure, labels, citations; mapping of old assertions |
| `tests/+figproof/claims.m` | runs an instance's claims of one group on an output object |
| `tests/+figproof/tieRhs.m` | ties `inst.f` and `inst.J` to the compiled model on random points |
| `tests/+figproof/equilibrium1d.m`, `linearType.m`, `equilibria.m`, `trajectory.m`, `locus.m`, `cycle.m`, `homoclinic.m`, `map.m` | theorem verifiers |
| `tests/+figproof/+internal/claim.m` | builds one claim struct |
| `tests/+figproof/+internal/check.m`, `bound.m` | the two comparison primitives; print residuals |
| `tests/+figproof/+internal/tol.m` | the named tolerances and their freeze comments |
| `tests/+figproof/+internal/rowParams.m`, `fixedParams.m` | parameter vector of a row; fixed-parameter check |
| `tests/+figproof/+internal/RecordingCase.m`, `ContextCase.m` | test-case stand-ins that record or prefix failures |
| `tests/+figproof/+internal/moveClaim.m`, `validateInstance.m` | moved-claim mutation; instance shape check |
| `tests/+figproof/+internal/hidden.m`, `countedSolve.m`, `iterateMap.m`, `cycleClosure.m`, `homRows.m`, `homOracle.m`, `eigGap.m`, `requireClaim.m`, `specials.m` | small helpers |
| `tests/+figproof/+internal/cdJacobian.m`, `splitDistance.m`, `yZero.m` | moved verbatim from `StrogatzFigureTest.m` |
| `tests/+figproof/+internal/proofProblems.m` | manifest proof field check (pure) |
| `tests/+figproof/+internal/leanSources.m` | the `.lean` files and their texts, for `proofProblems` |
| `tests/+figproof/+inst/fig_*.m` | one instance per figure (12) |
| `tests/StrogatzFigureTest.m` | row tests call the verifiers; `check_*` methods return the instance |
| `tests/FigproofTest.m` | unit tests of the package and the tests of checks |
| `tests/StrogatzProofSampleTest.m` | sampled test, 11 rows |
| `books/strogatz/manifest.json` | gains a `proof` field per row |
| `tests/PackageTest.m` | `books` added to the excluded folders |
| `docs/STATUS.md` | plan A report |

## Commands

Restage after a fresh checkout or a WSL restart (the MEX and DLL must match the tree):

```bash
cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"
```

Single figure row plus the schema tests (replace the parameter name):

```bash
cd <worktree> && \
scripts/matlab-win "import matlab.unittest.selectors.*; import matlab.unittest.constraints.ContainsSubstring; s = matlab.unittest.TestSuite.fromFile('tests/StrogatzFigureTest.m', HasParameter(Name = 'f2_2_6') | HasName(ContainsSubstring('Schema'))); disp(table(run(s)))" 2>&1 | tee <scratch>/row.log
```

One test class:

```bash
cd <worktree> && scripts/matlab-win "disp(table(runtests('tests/FigproofTest.m')))" 2>&1 | tee <scratch>/figproof.log
```

Cold timing of the figure class (run in a fresh MATLAB, nothing else running on the machine):

```bash
cd <worktree> && \
scripts/matlab-win "results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/cold.log
```

Full MATLAB suite (baseline 1080 total, 1068 passed, 0 failed, 12 incomplete):

```bash
cd <worktree> && scripts/matlab-win "setenv('PATH',[getenv('PATH') ';<texbin>']); buildtool test" 2>&1 | tee <scratch>/matlab-full.log
```

Cargo count from a log of the four checks:

```bash
/usr/bin/grep -E "^test result" LOG | awk '{p+=$4; f+=$6; i+=$8} END {print p,f,i}'
```

A MATLAB log ends every line with CR LF, and `runtests` prints its progress dots (sometimes with a space) at the start of the first line a test prints. Read a log through this filter before any grep or awk on `figproof-` lines (ruling 52):

```bash
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' LOG
```

Worst residual for one tolerance name, from a MATLAB log (replace `f` by `test`, `cusp`, and so on):

```bash
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' LOG | /usr/bin/grep -E '^figproof-(check|bound) .*\[tol f\]' | awk '{for(i=1;i<=NF;i++) if($i=="residual"||$i=="max") print $(i+1)}' | sort -g | tail -1
```

Claim labels contain neither the word `residual` nor the word `max`, so this awk stays unambiguous. A `bound` line reports its value after `max`, a `check` line after `residual`.

Print formats the logs rely on (all start at column 1):

| Line | Printed by |
|---|---|
| `figproof-check <label> pass\|FAIL residual <r> at <k> tol abs <a> rel <b>` | `check` |
| `figproof-bound <label> pass\|FAIL max <m> limit <l>` | `bound` |
| `figproof-tie <figure> f <gap> at <x p> J <gap> at <x p>` | `tieRhs` |
| `figproof-params <label> pass\|FAIL` | `fixedParams` |
| `figproof-skip <label> <k> of <n> rows near a type boundary` | `linearType`, `equilibria` |
| `figproof-moved <figure> <claim> caught` | the row harness |
| `figproof-sample-time <row> <s> s, <c> converged, <n> not converged, <r> rejected` | the sampled test |
| `figproof-sample-skip <figure> <what>: <reason>` | the sampled test |

---

### Task 1: PROOFS.md

**Files:**
- Create: `books/strogatz/PROOFS.md`

**Interfaces:**
- Consumes: nothing.
- Produces: the headings `## T1:` to `## T7:` (Task 8's `proofProblems` reads them with the pattern `^## (T\d+):`), and the heading `## Mapping` with its table header, which Tasks 4, 5 and 6 append rows to.

Citations below were confirmed by the controller on 2026-11-28 against the section titles and theorem headings of the two books on the developer's machine (Strogatz 3rd edition, Kuznetsov 4th edition). Do not open the books again, and never give them to a subagent. Two earlier citations were wrong and are fixed here: the cusp is Kuznetsov 8.2 (8.3 is the Bautin point), and the cycle and homoclinic results are Strogatz 8.2 and 8.4 (7.2 and 7.3 are about ruling out closed orbits). The citation "Govaerts et al. 2007, Table 2.3" is dropped because no copy is on the machine; Kuznetsov 10.2.2 and 10.2.4 cover test functions and branch points. No figure in plan A needs the n-dimensional fold theorem (Sotomayor), so it stays an owner item for later figures.

- [ ] **Step 1: Write `books/strogatz/PROOFS.md`** with exactly this content:

````markdown
# Theorems behind the Strogatz figures

The figure tests check each figure against a general result, T1 to T7 below, and against closed forms derived here from the model equations. Each claim carries one label:

- **L**: proved in Lean (plan B; no claim has it yet).
- **H**: proved by hand in this file.
- **C**: cited to a book, by book and section or theorem number.
- **N**: checked against an independent numerical oracle (a base MATLAB solver at tight tolerance).

Books: **S** is Strogatz, Nonlinear Dynamics and Chaos, 3rd edition. **K** is Kuznetsov, Elements of Applied Bifurcation Theory, 4th edition.

The book rows run in `tests/StrogatzFigureTest.m` and the random-parameter rows in `tests/StrogatzProofSampleTest.m`. Both call the verifiers in `tests/+figproof`. Each figure's model equations are written by hand in `tests/+figproof/+inst/fig_*.m` and tied to the compiled model by `figproof.tieRhs` on 50 random points, so they are an oracle that does not come from the engine.

## T1: Stability of a fixed point of a one-dimensional flow

**Statement.** Let x' = f(x) with f continuously differentiable, and let f(x*) = 0. If f′(x*) < 0, x* is asymptotically stable. If f′(x*) > 0, x* is unstable. The linearization at x* has the single eigenvalue f′(x*).

**Proof (H).** Put η = x − x* and a = f′(x*). Then η' = aη + o(η). Pick δ > 0 with |o(η)| ≤ |a| |η| / 2 for |η| < δ. If a < 0, then (η²)' = 2ηη' ≤ −|a| η² while |η| < δ, so η decays to 0. If a > 0, then (η²)' ≥ a η² while |η| < δ, so every η ≠ 0 leaves the interval. **Citation (C):** S 2.4.

**Verifier.** `figproof.equilibrium1d`: f = 0 at the point (tolerance `f`), f′ is nonzero (tolerance `test`), the engine's eigenvalue equals f′ (tolerance `eig`), and the stability flag equals f′ < 0.

**Figure 2.2.6.** f(x) = x − cos x, f′(x) = 1 + sin x. f(0) = −1 < 0 and f(1) = 1 − cos 1 > 0, so f has a zero in (0, 1). f′ ≥ 0 with zeros only at the isolated points x = −π/2 + 2kπ, so f is strictly increasing and the zero x* is the only one. In (0, 1), sin x* > 0, so f′(x*) = 1 + sin x* > 1 and x* is unstable. Oracle (N): `fzero` from the manifest's start value. Labels: H (root, uniqueness, eigenvalue, stability), N (the root's value).

## T2: Classification of linear planar systems

**Statement.** For x' = Ax with A a real 2×2 matrix, let τ = tr A and Δ = det A. The eigenvalues are the roots of λ² − τλ + Δ. If Δ < 0 the origin is a saddle. If Δ > 0 and τ² − 4Δ > 0 it is a node, stable when τ < 0 and unstable when τ > 0. If Δ > 0, τ² − 4Δ < 0 and τ ≠ 0 it is a spiral, stable when τ < 0 and unstable when τ > 0. The boundary cases Δ = 0, τ = 0 with Δ > 0, and τ² = 4Δ are not classified by the verifier.

**Proof (H).** For A = [a b; c d], det(A − λI) = (a − λ)(d − λ) − bc = λ² − τλ + Δ. The roots are λ± = (τ ± √(τ² − 4Δ))/2, with λ+ λ− = Δ and λ+ + λ− = τ. If Δ < 0 the roots are real with opposite signs. If Δ > 0 and τ² > 4Δ they are real with the sign of τ. If τ² < 4Δ they are a complex pair with real part τ/2. Every solution is a combination of e^(λt) times eigenvectors, or of e^(τt/2) times a rotation, so the signs of the real parts decide stability. **Citation (C):** S 5.2.

**Verifier.** `figproof.linearType`: the engine's T and D equal the trace and determinant of J (tolerance `test`), its eigenvalues equal `eig(J)` up to order (tolerance `eig`), and its type equals the type from the signs of Δ, τ and τ² − 4Δ. Rows within a fixed band of 5e-7 of a boundary (relative to ‖J‖_F² for Δ and τ² − 4Δ, to ‖J‖_F for τ) are logged and fail the type check, except on the book 5.2.8 branch, which passes `AllowSkip = true` (ruling 30 in the rulings list of docs/superpowers/plans/2026-11-28-strogatz-figure-proofs-plan-a.md).

**Figure 5.2.8.** x'' + cx' + kx = 0 as x' = y, y' = −kx − cy, so A = [0 1; −k −c], τ = −c and Δ = k. With k = 1, τ² − 4Δ = c² − 4. Hence c < −2 is an unstable node, −2 < c < 0 an unstable spiral, 0 < c < 2 a stable spiral and c > 2 a stable node. The trace-determinant plot draws the path (τ, Δ) = (−c, k), the parabola Δ = τ²/4 and the two axes. Labels: H.

## T3: Equilibria of planar flows and linearization

**Statement.** For x' = f(x) with f continuously differentiable on the plane, an equilibrium x* solves f(x*) = 0, and its linearization is A = Df(x*). If no eigenvalue of A has zero real part, the flow near x* is topologically equivalent to the flow of x' = Ax (Hartman-Grobman). So x* is a saddle, a sink or a source of the nonlinear flow exactly as it is for x' = Ax, and it is asymptotically stable when both real parts are negative. Node and spiral name the type of A from T2. Topological equivalence does not separate them, so no claim about the nonlinear flow rests on them.

**Proof.** The equilibria and Jacobians of each figure are derived by hand (H). The topological equivalence is cited (C): S 6.3.

**Verifier.** `figproof.equilibria`: f = 0 at each point (tolerance `f`), the engine's eigenvalues equal `eig(J)` up to order (tolerance `eig`), and the stability flag equals "all real parts negative". A point with an eigenvalue whose real part is within tolerance `test` of 0 (relative to 1 + max |λ|) fails the stability check and is logged (ruling 30 in the rulings list of docs/superpowers/plans/2026-11-28-strogatz-figure-proofs-plan-a.md).

**Figure 6.4.7.** f = [x(3 − x − 2y); y(2 − x − y)]. The nullclines are x = 0 or x = 3 − 2y, and y = 0 or y = 2 − x. Their four crossings are (0,0), (0,2), (3,0), and (1,1) from x + 2y = 3 with x + y = 2. The Jacobian is J = [3 − 2x − 2y, −2x; −y, 2 − x − 2y].

- (0,0): J = diag(3, 2), eigenvalues 2 and 3, unstable node.
- (0,2): J = [−1 0; −2 −2], eigenvalues −2 and −1, stable node.
- (3,0): J = [−3 −6; 0 −1], eigenvalues −3 and −1, stable node.
- (1,1): J = [−1 −2; −1 −1], τ = −2, Δ = −1, eigenvalues −1 ± √2, saddle.

All four are hyperbolic, so T3 applies: (0,0) is a source, (0,2) and (3,0) are sinks and (1,1) is a saddle of the nonlinear flow. Labels: H (points, eigenvalues), C (Hartman-Grobman), N (trajectories, see T4).

## T4: Existence and uniqueness of solutions

**Statement.** If f is continuously differentiable on an open set U in Rⁿ, then for every x0 in U the problem x' = f(x), x(0) = x0 has a solution on an open interval around 0, and two solutions with the same x0, defined on a common interval containing 0, agree on that interval.

**Proof.** Uniqueness (H): let x and y be two solutions on a common interval containing 0 and take t1 > 0 in it (t1 < 0 is the same with time reversed). The two arcs over [0, t1] form a compact subset of U, and a C^1 field is Lipschitz on a compact subset of U with some constant K. If it were not, there would be pairs x_n, y_n in that set with |f(x_n) − f(y_n)| > n|x_n − y_n|. Since f is bounded there, |x_n − y_n| → 0, so a subsequence of both closes in on one point z, and that contradicts ‖Df‖ ≤ M on a closed ball around z inside U. With e(t) = |x(t) − y(t)|, e(t) ≤ ∫ from 0 to t of K e(s) ds, so e = 0 by Gronwall's inequality. Existence is cited (C): S 6.2.

Continuation (H): let a solution stay in a compact subset of U for t in [0, t*) with t* finite. Then |x'| is bounded there, so x(t) has a limit in that set as t → t*, and existence from that limit with uniqueness continues the solution past t*. So a solution that stays in a compact subset of U for t ≥ 0 exists for all t ≥ 0.

**Use in the tests (N).** The engine and `ode45` at RelTol = AbsTol = 1e-12 both approximate the same unique solution, so their difference measures only the two integration errors.

**Verifier.** `figproof.trajectory`: checks the form of each trajectory (T strictly increasing with at least two samples, X of size numel(T) by n, every entry of X finite, the parameters equal to `pbase`) and requires a claim in the same group whose label names `ode45`. That claim integrates `inst.f` with `ode45` from the same start and compares.

**Figure 9.3.2.** The Lorenz field f = [σ(y − x); rx − y − xz; xy − bz] is polynomial, so T4 gives local existence and uniqueness on all of R³. With σ, b > 0 and V = x² + y² + (z − σ − r)², V'/2 = −σx² − y² − bz² + b(σ + r)z, so V' ≤ −2mV + b(σ + r)² with m = min(σ, 1, b/2) > 0. Comparison with u' = −2mu + b(σ + r)² gives V(t) ≤ max(V(0), b(σ + r)²/(2m)) for t ≥ 0, so V stays bounded and by the continuation step the solution exists for all t ≥ 0. Every check runs forward from t = 0. Its Jacobian is J = [−σ σ 0; r − z −1 −x; y x −b]. The check runs to the first output time at or after t = 1, because nearby solutions of a chaotic flow separate fast and a longer horizon would measure that separation instead of the integration errors. Labels: H (uniqueness, existence for t ≥ 0), C (local existence), N (`ode45`).

**Figure 6.4.7, trajectories.** The rabbits and sheep field is polynomial, so T4 gives local existence and uniqueness on all of R². Every start point lies in the open first quadrant and every run goes forward. Since x(t) = x0 exp(∫ from 0 to t of (3 − x − 2y) ds) and y(t) = y0 exp(∫ from 0 to t of (2 − x − y) ds), x and y keep the signs of x0 and y0. With x, y ≥ 0, x' ≤ x(3 − x) and y' ≤ y(2 − y), so x ≤ max(x0, 3) and y ≤ max(y0, 2) for t ≥ 0, and by the continuation step the solution exists on [0, T]. Labels: H (existence on [0, T]), N (`ode45`).
````
````markdown
## T5: Loci of codimension-one bifurcations of equilibria

**Statement.** Let x' = f(x, α) with f smooth, x in Rⁿ and α a parameter, and let A = f_x at a point with f = 0.

- **Branch point (BP).** If the n × (n + 1) matrix [f_x f_α] has full rank n at a zero of f, the zeros near that point form one smooth curve. So a point where two branches cross needs rank < n, that is, the smallest singular value of [f_x f_α] is 0.
- **Fold (LP).** A fold of a branch, where α turns back, needs det A = 0. In one dimension that is f = f_x = 0.
- **Cusp (CP).** In one dimension with two parameters, the fold curve has a cusp where f = f_x = f_xx = 0.
- **Hopf (H), n = 2.** A has a pair ±iω with ω > 0 exactly when τ = tr A = 0 and Δ = det A > 0, and then ω² = Δ.
- **Hopf (H), n = 3.** Write the characteristic polynomial as λ³ + pλ² + qλ + s, with p = −tr A, q = ((tr A)² − tr(A²))/2 and s = −det A. A has a pair ±iω with ω > 0 exactly when q > 0 and pq = s, and then ω² = q and the third root is −p. The third root is off the imaginary axis when p ≠ 0, which a Hopf point also needs, since p = 0 gives s = 0 and a zero root.

These conditions are necessary. That the bifurcation is generic (a nonzero quadratic coefficient at a fold, a nonzero cubic coefficient at a cusp, a nonzero first Lyapunov coefficient and a nonzero crossing speed at a Hopf point) is cited, not proved here.

**Proof (H).**

- BP: if [f_x f_α] has rank n at a zero of f, the implicit function theorem gives n of the n + 1 variables (x, α) as smooth functions of the remaining one near that point, so the zero set is one smooth curve there and no second branch can cross it.
- LP: if det A ≠ 0, the implicit function theorem gives x as a smooth function of α, so α cannot turn back. Hence a fold needs det A = 0.
- CP: write the two parameters as (h, r). Along the fold curve f = f_x = 0, differentiating gives f_h dh + f_r dr = 0 (since f_x = 0) and f_xx dx + f_xh dh + f_xr dr = 0. Where f_xx = 0 and the matrix [f_h f_r; f_xh f_xr] is invertible, the 2 × 3 Jacobian of (f, f_x) in (x, h, r) is [0 f_h f_r; 0 f_xh f_xr], of rank 2, so the fold set in (x, h, r) is a smooth curve with a nonzero tangent there. The two equations force dh = dr = 0, so that tangent points along x only, and the projection of the fold set to the (h, r) plane has zero tangent there. That is the necessary condition for a cusp. For 3.6.2 that matrix is [1 x; 0 1], which is always invertible.
- H, n = 2: by T2 the roots of λ² − τλ + Δ are ±iω with ω > 0 exactly when τ = 0 and Δ = ω² > 0.
- H, n = 3: if q > 0 and pq = s, then λ³ + pλ² + qλ + s = (λ² + q)(λ + p), so the roots are ±i√q and −p. Conversely, if λ = iω with ω > 0 is a root, the real part of the polynomial gives s − pω² = 0 and the imaginary part gives ω(q − ω²) = 0, so ω² = q > 0 and s = pq.

**Citations (C).** S 3.4 (pitchfork), S 3.6 (imperfect bifurcations and the cusp), S 8.1 (saddle-node, transcritical and pitchfork in two dimensions), S 8.2 (Hopf). K Theorem 3.1 (generic fold in one dimension), K Theorem 3.3 (generic Hopf in two dimensions), K 5.1 and 5.2 (center manifold reduction, which carries the two-dimensional Hopf result to n dimensions), K 8.2 (cusp), K 10.2.2 (test functions for codimension-one points) and K 10.2.4 (branch points). Owner item: the n-dimensional fold theorem (Sotomayor) is not cited, since no plan A figure needs it.

**Verifier.** `figproof.locus`: f = 0 on every checked row (tolerance `f`), plus the condition of the requested kind: det J (LP), the smallest singular value of [J f_α] (BP), f_x and f_xx (CP), or τ, Δ and ω (H, n = 2), or the pq = s residual, q and ω (H, n = 3), all at tolerance `test` except f_xx (`cusp`) and ω (`eig`).

**Figure 3.4.2.** f = rx − x³, f_x = r − 3x², f_r = x. On the branch x = 0, f_x = r and f_r = 0, so [f_x f_r] = [0 0] at r = 0, which is the BP. The other branch is x² = r (r > 0), where f_x = r − 3r = −2r. Labels: H (loci, eigenvalues), C (pitchfork normal form).

**Figure 3.6.2.** f = h + rx − x³. A fold needs f = 0 and f_x = r − 3x² = 0, so r = 3x² and h = −rx + x³ = −2x³. Then 27h² = 108x⁶ = 4r³. At r = 1 the folds are at x = ∓1/√3 with h = ±2/(3√3), that is, h = ±2(r/3)^(3/2). The cusp needs f_xx = −6x = 0 as well, so x = 0 and (h, r) = (0, 0), and there f_xxx = −6 ≠ 0. Labels: H (loci), C (cusp normal form).

**Figure 8.3.4.** x' = a − x − 4xy/u, y' = bx(1 − y/u), with u = 1 + x². With x > 0, y' = 0 gives y = u, and then x' = a − 5x = 0 gives x* = a/5 and y* = 1 + a²/25. With y = u at the equilibrium, the Jacobian entries are f_x = (3x² − 5)/u, f_y = −4x/u, g_x = 2bx²/u and g_y = −bx/u. Hence τ = (3x² − 5 − bx)/u and Δ = 5bx/u > 0. A Hopf point needs τ = 0, so b = 3x − 5/x = 3a/5 − 25/a. At a = 10, x* = 2, u = 5, b = 3.5 and ω² = Δ = 7. Solving 3a²/5 − ba − 25 = 0 for a > 0 gives a = (5b + √(25b² + 1500))/6, so over b in [0.5, 10] the Hopf curve runs from a ≈ 6.885 to a ≈ 18.87. Labels: H (equilibrium, Hopf locus, ω), C (that the Hopf point is generic).

**Figure 9.5.1.** For the Lorenz field with r > 1, the nonzero equilibria are C± = (±√(b(r − 1)), ±√(b(r − 1)), r − 1). The characteristic polynomial at C± is λ³ + (σ + b + 1)λ² + b(σ + r)λ + 2bσ(r − 1). So p = σ + b + 1, q = b(σ + r) and s = 2bσ(r − 1), and pq = s gives r_H = σ(σ + b + 3)/(σ − b − 1). With σ = 10 and b = 8/3, r_H = 470/19, ω² = q = 1760/19 and the third root is −p = −41/3. Labels: H (equilibria, Hopf locus, ω), C (that the Hopf point is generic).

## T6: Cycles born at a Hopf point, and homoclinic orbits

**Statement.** Near a generic Hopf point with eigenvalues ±iω, the periodic orbits that are born have periods close to 2π/ω. A periodic orbit closes: the flow from a point on it returns to that point after one period. In a planar family with a saddle, a branch of cycles can end at a homoclinic orbit, where the saddle's unstable and stable manifolds meet.

**Proof.** The period limit and the end of the cycle branch at a homoclinic orbit are cited (C): S 8.2 (period at onset), S 8.4 (homoclinic bifurcation), S 9.5 (the Lorenz cycles), K Theorem 6.1 (planar homoclinic bifurcation). The closure and the homoclinic parameter are checked numerically (N).

**Verifier.** `figproof.cycle` checks that each period is finite and positive. The closure and midpoint claims integrate `inst.f` with `ode45` (RelTol = AbsTol = 1e-12) from the first mesh point over one period. `figproof.homoclinic` checks that the parameter values are finite, and the homoclinic claims compare them with the oracle below.

**Figure 9.5.1, cycles.** The first period on the cycle branch from the Hopf point is compared with 2π/ω. The `ode45` flow from the first mesh point of a cycle returns to it after one period and passes the mesh midpoint at half the mesh time. Labels: C (period at onset), N (closure).

**Figure 8.4.3.** x' = y, y' = μy + x − x² + cxy. The equilibria are (0, 0) and (1, 0). At (1, 0), J = [0 1; −1 μ + c], so τ = μ + c and Δ = 1, and the Hopf point is at μ = −c with ω = 1 (μ = −1 when c = 1). At the origin J = [0 1; 1 μ], so Δ = −1 and the origin is a saddle whose saddle quantity (the sum of its eigenvalues) is tr J = μ. The planar homoclinic result needs it nonzero at μ_c. The manifest bracket for μ_c has both ends negative, and the oracle root lies in it, so μ_c < 0. The cycles born at the Hopf point grow until they reach the saddle at the origin at μ_c. Oracle (N): `fzero` of the signed split distance between the saddle's unstable and stable manifolds on y = 0, x > 1, over the manifest bracket. The last homoclinic point of the c sweep (c = 1.1, μ ≈ −0.95268) is outside the bracket, so the check uses the first row and the last row with μ ≥ bracket(1) + 1e-4. Labels: H (Hopf locus, ω), C (homoclinic end of the branch), N (μ_c).

## T7: Fixed points and cycles of maps

**Statement.** For a smooth map x ↦ F(x), a fixed point solves F(x*) = x* and its multipliers are the eigenvalues of DF(x*). A fixed point of the m-th iterate F^m is a point whose minimal period divides m. Its multipliers as a fixed point of F^m are the eigenvalues of the product of DF at x, F(x), ..., F^(m−1)(x), and a point of minimal period m lies on an m-cycle. A branch of fixed points of F^m in a one-parameter family can meet another such branch only where a multiplier equals 1 (a branch point), and it can lose stability to a cycle of twice its period where a multiplier equals −1 (period doubling).

**Proof (H).** g(x, α) = F^m(x, α) − x is zero exactly at the points whose minimal period divides m (fixed points included), and g_x = DF^m − I. Applying T5's BP argument to g shows that crossing branches need the smallest singular value of [DF^m − I, g_α] to be 0, so a multiplier is 1. By the chain rule, DF^m at x is the product of DF at x, F(x), ..., F^(m−1)(x). The flip condition det(DF^m + I) = 0 is the definition of a multiplier at −1. **Citations (C):** S 10.1 (fixed points and cobwebs), S 10.3 (logistic map), S 12.2 (Hénon map), K Theorem 4.1 (fold of maps), K Theorem 4.3 (flip of maps).

**Verifier.** `figproof.map`: each iterate equals F of the one before (orbit), each final point equals F applied to its start (image), F^m(x) − x = 0 and the multipliers equal `eig` of the product Jacobian (fixed), and the BP, LP and PD conditions on the special points.

**Figure 10.1.3.** F(x) = cos x, so each iterate is the cosine of the one before. The fixed point solves x = cos x (oracle: `fzero`) and its multiplier is −sin x*. The cobweb draws the same iterates as the simulation. Labels: H, N (the fixed point's value).

**Figure 10.3.4.** F(x) = rx(1 − x), F′(x) = r(1 − 2x). The fixed point x = 0 has multiplier r, and x* = 1 − 1/r has multiplier 2 − r. So the two branches cross at r = 1 (BP), and x* has multiplier −1 at r = 3, where x* = 2/3. The 2-cycle points p and q solve r²x² − r(r + 1)x + (r + 1) = 0, so p + q = (r + 1)/r and pq = (r + 1)/r². Its multiplier is r²(1 − 2p)(1 − 2q) = r²(1 − 2(p + q) + 4pq) = −r² + 2r + 4, which equals −1 at r = 1 + √6. Labels: H.

**Figure 12.2.2.** F(x, y) = (1 − ax² + y, bx), with DF = [−2ax 1; b 0]. The image of each start is one step of F, computed as array arithmetic. Labels: H.

## Mapping

Each row maps one assertion of the old check method to the claim or verifier step that replaced it.

| Figure | Old assertion | New claim or verifier | Theorem | Claim label |
|---|---|---|---|---|
````

- [ ] **Step 2: Check the file's form**

Run:
```bash
cd <worktree>
/usr/bin/grep -cE '^## T[1-7]:' books/strogatz/PROOFS.md
/usr/bin/grep -c '^## Mapping$' books/strogatz/PROOFS.md
/usr/bin/grep -nP '\x{2014}' books/strogatz/PROOFS.md || echo "no em dash"
```
Expected: `7`, `1`, `no em dash`.

- [ ] **Step 3 (controller only, never a subagent): re-check the citations**

The controller did this on 2026-11-29, and the result is in the ledger. Fetch only the publishers' public contents pages, by URL: the Routledge page of Strogatz, 3rd edition (ISBN 9780367026509), and the Springer front matter of Kuznetsov, 4th edition (DOI 10.1007/978-3-031-22007-4). Name nothing beyond author, title and edition in a fetch, compare locally, keep no copy, and do not open the local books.

Expected: each cited section number appears with the topic PROOFS.md gives it. A contents page lists sections, not theorem numbers, so a theorem number it does not settle becomes an owner item in `docs/STATUS.md` ("citation unconfirmed: <book> <number>"), with no replacement number guessed. A section that does not match becomes the same owner item, and its claim keeps label H or N only. The controller writes these entries under `## Open questions` in `docs/STATUS.md`, in its own commit before it dispatches Task 1, and Task 9 Step 5 reads them back.

- [ ] **Step 4: Run the four checks**

Run (in `<worktree>`):
```bash
export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""
cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast 2>&1 | tee <scratch>/cargo.log | tail -3 && cargo deny check
awk '/^test result:/{p+=$4; f+=$6; i+=$8} END{print p" passed, "f" failed, "i" ignored"}' <scratch>/cargo.log
```
Expected: `2995 passed, 0 failed, 26 ignored`, and `cargo deny` prints `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 5: Commit**

```bash
git add books/strogatz/PROOFS.md
git -c user.name=Nubayat commit -m "Add the theorems and derivations behind the Strogatz figures"
```

---

### Task 2: Package skeleton and its unit tests

**Files:**
- Create: `tests/+figproof/claims.m`, `tests/+figproof/tieRhs.m`
- Create in `tests/+figproof/+internal/`: `claim.m`, `check.m`, `bound.m`, `tol.m`, `rowParams.m`, `RecordingCase.m`, `ContextCase.m`, `validateInstance.m`, `moveClaim.m`, `cdJacobian.m`, `splitDistance.m`, `yZero.m`, `countedSolve.m`, `hidden.m`, `iterateMap.m`
- Create: `tests/FigproofTest.m`

**Interfaces:**
- Consumes: `phasecont.Model.rhs(x)` for a model without parameters and `rhs(x, p)` otherwise (a column `x` gives a column); `Model.Parameters` (string row); `strogatzModel(file)` in `books/strogatz/figures` (for example `strogatzModel("imperfect.ode")`); `fixtures.BinFixture` with property `Bin`.
- Produces, used by every later task:
  - `c = figproof.internal.claim(label, group, actual, expected, AbsTol = NaN, RelTol = NaN, Kind = "check"|"bound")`, a struct with fields `Label Group Actual Expected AbsTol RelTol Kind`. `actual` is a handle of the output object; `expected` is a value or a handle of the same object.
  - `figproof.claims(tc, inst, obj, group, Only = labels)` runs the claims of one group on `obj`. An empty pick raises `figproof:badInstance`.
  - `figproof.internal.check(tc, actual, expected, AbsTol = a, RelTol = r, Label = s)` and `figproof.internal.bound(tc, value, limit, Label = s)`. Both print one line (see Print formats) and call only `tc.verifyTrue(ok, diag)`.
  - `t = figproof.internal.tol()` with fields `tieF tieJ f test cusp eig iterate image`.
  - `p = figproof.internal.rowParams(inst, free, alpha)`.
  - `figproof.internal.RecordingCase` (property `Failures`, string row) and `figproof.internal.ContextCase(inner, context)`. Both have only `verifyTrue(ok, diag)`. Every helper and verifier in this plan calls nothing on `tc` except `verifyTrue`, so both stand-ins work everywhere.
  - `figproof.internal.validateInstance(inst)` raises `figproof:badInstance` on a bad instance.
  - `inst2 = figproof.internal.moveClaim(inst, label)` shifts the expected value of one check claim by 10 times its tolerance.
  - `figproof.tieRhs(tc, inst, model)` checks `inst.f` and `inst.J` against the model.
  - `J = figproof.internal.cdJacobian(m, u, varargin)`, `d = figproof.internal.splitDistance(mu, c)`, `[value, isterminal, direction] = figproof.internal.yZero(u, dir)`: copies of the local functions of `StrogatzFigureTest.m`. Task 4 removes the local `cdJacobian`; the local `splitDistance` and `yZero` stay until Task 6 removes them (ruling 26).
  - `[ok, value, id] = figproof.internal.countedSolve(fn)`, `out = figproof.internal.hidden(fn)`, `[x, Jm] = figproof.internal.iterateMap(inst, x, p, m)`.
- An instance is a scalar struct with exactly the fields `figure` (string, `"2.2.6"`), `theorems` (string row, `"T5"`), `f` and `J` (handles `@(x, p)`, `x` a column, `p` a column of `pbase` size), `pbase` (np-by-1 double), `pnames` (1-by-np string, 1-by-0 when the model has no parameters), `box` (n-by-2, lo < hi), `pbox` (np-by-2), `isMap` (logical), `claims` (struct row from `claim`), `move` (label of one check claim with a finite `AbsTol > 0`).

- [ ] **Step 1: Write the failing test class**

Create `tests/FigproofTest.m`:

```matlab
classdef FigproofTest < matlab.unittest.TestCase
    % Unit tests of the figproof package in tests/+figproof: the check
    % helpers, the instance rules, the moved-claim probe and the tie to the
    % compiled model. The tests that compile a model skip when pckern is
    % not built.

    properties
        HasEngine (1,1) logical = false
    end

    methods (TestClassSetup)
        function setup(testCase)
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.HasEngine = isfile(fullfile(f.Bin, "pckern." + mexext));
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "books", "strogatz", "figures")));
        end
    end

    methods (Static)
        function inst = toy()
            % A valid instance of x' = r x - x^3 with two Point claims. It
            % needs no engine.
            import figproof.internal.claim
            inst = struct("figure", "0.0.1", "theorems", "T1", ...
                "f", @(x, p) p(1)*x - x.^3, "J", @(x, p) p(1) - 3*x.^2, ...
                "pbase", 1, "pnames", "r", "box", [-2 2], "pbox", [0.5 1.5], ...
                "isMap", false, "claims", [], "move", "root");
            inst.claims = [ ...
                claim("root", "Point", @(pt) pt.U, 1, AbsTol = 1e-9), ...
                claim("stable", "Point", @(pt) pt.Stable, true)];
        end

        function inst = flat(figure, f, J, pbase, pnames, box, pbox)
            % An instance with one Point claim, for the tieRhs tests.
            import figproof.internal.claim
            inst = struct("figure", figure, "theorems", "T1", "f", f, "J", J, ...
                "pbase", pbase, "pnames", pnames, "box", box, "pbox", pbox, ...
                "isMap", false, ...
                "claims", claim("x", "Point", @(pt) pt.U, 0, AbsTol = 1e-9), ...
                "move", "x");
        end
    end

    methods (Test)
        function checkAgreesWithVerifyEqual(testCase)
            cases = { ...
                {1 + 1e-10, 1, 1e-9, NaN}, {1 + 1e-8, 1, 1e-9, NaN}, ...
                {100 + 1e-6, 100, NaN, 1e-7}, {100 + 1e-4, 100, NaN, 1e-7}, ...
                {[1 2 3] + 1e-7, [1 2 3], 1e-9, 1e-6}, {[1 2 3] + 1e-5, [1 2 3], 1e-9, 1e-6}, ...
                {1, 1, NaN, NaN}, {1 + eps, 1, NaN, NaN}, {true, true, NaN, NaN}, ...
                {[1 2], [1 2 3], 1e-3, NaN}, {"a", "a", NaN, NaN}, {"a", "b", NaN, NaN}};
            for k = 1:numel(cases)
                [a, e, absTol, relTol] = cases{k}{:};
                rec = figproof.internal.RecordingCase;
                figproof.internal.check(rec, a, e, AbsTol = absTol, RelTol = relTol, ...
                    Label = "case " + k);
                testCase.verifyEqual(isempty(rec.Failures), ...
                    verifyEqualPasses(a, e, absTol, relTol), ...
                    "check and verifyEqual disagree on case " + k);
            end
        end

        function boundFailsOnEmptyNanEqualOrOver(testCase)
            vals = {[], [1 NaN], [0.1 0.2], [0.1 0.6], 0.5};
            want = [false false true false false];
            for k = 1:numel(vals)
                rec = figproof.internal.RecordingCase;
                figproof.internal.bound(rec, vals{k}, 0.5, Label = "case " + k);
                testCase.verifyEqual(isempty(rec.Failures), want(k), "case " + k);
            end
        end

        function claimsPicksByGroupAndLabel(testCase)
            inst = FigproofTest.toy();
            pt = struct("U", 1, "Stable", false);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(startsWith(rec.Failures(1), "0.0.1 stable"));
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point", Only = "root");
            testCase.verifyEmpty(rec.Failures);
        end

        function claimsRaisesOnAnEmptyPick(testCase)
            inst = FigproofTest.toy();
            testCase.verifyError(@() figproof.claims(figproof.internal.RecordingCase, ...
                inst, struct(), "Branch"), "figproof:badInstance");
            testCase.verifyError(@() figproof.claims(figproof.internal.RecordingCase, ...
                inst, struct(), "Point", Only = "absent"), "figproof:badInstance");
        end

        function claimsRecordsAThrowOnceAndGoesOn(testCase)
            inst = FigproofTest.toy();
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, struct("Stable", true), "Point");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(contains(rec.Failures(1), " threw "));
        end

        function claimsFailsOnEmptyOrNanActual(testCase)
            inst = FigproofTest.toy();
            for u = {[], NaN}
                rec = figproof.internal.RecordingCase;
                figproof.claims(rec, inst, struct("U", u{1}, "Stable", true), "Point", ...
                    Only = "root");
                testCase.verifyNumElements(rec.Failures, 1);
                testCase.verifyTrue(contains(rec.Failures(1), "empty or NaN"));
            end
        end

        function moveClaimRefusesWhatItCannotShift(testCase)
            import figproof.internal.claim
            inst = FigproofTest.toy();
            bad = { ...
                claim("root", "Point", @(pt) pt.U, 1, Kind = "bound"), ...
                claim("root", "Point", @(pt) pt.U, 1), ...
                claim("root", "Point", @(pt) pt.U, 1, AbsTol = 1e-9, RelTol = 0.8), ...
                claim("root", "Point", @(pt) pt.U, true, AbsTol = 1e-9), ...
                claim("root", "Point", @(pt) pt.U, @(pt) true, AbsTol = 1e-9)};
            pt = struct("U", 1, "Stable", true);
            for k = 1:numel(bad)
                inst.claims(1) = bad{k};
                if k < numel(bad)
                    testCase.verifyError(@() figproof.internal.moveClaim(inst, "root"), ...
                        "figproof:badInstance", "case " + k);
                else
                    moved = figproof.internal.moveClaim(inst, "root");
                    rec = figproof.internal.RecordingCase;
                    figproof.claims(rec, moved, pt, "Point", Only = "root");
                    testCase.verifyTrue(contains(rec.Failures(1), "figproof:badInstance"), ...
                        "a handle with a logical value must fail when it runs");
                end
            end
            testCase.verifyError(@() figproof.internal.moveClaim(FigproofTest.toy(), "absent"), ...
                "figproof:badInstance");
        end

        function moveClaimMakesAPassingClaimFail(testCase)
            import figproof.internal.claim
            inst = FigproofTest.toy();
            pt = struct("U", 1, "Stable", true);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point");
            testCase.verifyEmpty(rec.Failures);
            moved = figproof.internal.moveClaim(inst, "root");
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, moved, pt, "Point", Only = "root");
            testCase.verifyNumElements(rec.Failures, 1);
            inst.claims(1) = claim("root", "Point", @(pt) pt.U, @(pt) 2*pt.U - 1, ...
                AbsTol = 1e-9, RelTol = 1e-6);
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, inst, pt, "Point", Only = "root");
            testCase.verifyEmpty(rec.Failures);
            moved = figproof.internal.moveClaim(inst, "root");
            rec = figproof.internal.RecordingCase;
            figproof.claims(rec, moved, pt, "Point", Only = "root");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyFalse(any(contains(rec.Failures, " threw ")));
        end

        function validateInstanceRejectsEachBadField(testCase)
            good = FigproofTest.toy();
            figproof.internal.validateInstance(good);
            extra = good; extra.extra = 1;
            noKind = good; noKind.claims = rmfield(good.claims, "Kind");
            bad = { ...
                rmfield(good, "move"), extra, ...
                setField(good, "figure", 226), setField(good, "theorems", "T8"), ...
                setField(good, "theorems", strings(1, 0)), setField(good, "f", 1), ...
                setField(good, "J", "J"), setField(good, "pbase", [1; 2]), ...
                setField(good, "pnames", 'r'), setField(good, "box", [2 -2]), ...
                setField(good, "box", [-2 0 2]), setField(good, "pbox", zeros(0, 2)), ...
                setField(good, "pbox", [1.5 0.5]), setField(good, "isMap", 0), ...
                setField(good, "claims", struct([])), setClaim(good, 2, "Label", "root"), ...
                setClaim(good, 1, "Group", "Pointz"), noKind, ...
                setField(good, "move", "absent"), setField(good, "move", "stable")};
            for k = 1:numel(bad)
                testCase.verifyError(@() figproof.internal.validateInstance(bad{k}), ...
                    "figproof:badInstance", "mutation " + k);
            end
        end

        function aParameterlessInstanceIsValid(testCase)
            inst = FigproofTest.flat("0.0.2", @(x, p) x - cos(x), @(x, p) 1 + sin(x), ...
                zeros(0, 1), strings(1, 0), [-2 2], zeros(0, 2));
            figproof.internal.validateInstance(inst);
            testCase.verifySize(figproof.internal.rowParams(inst, [], []), [0 1]);
            toy = FigproofTest.toy();
            testCase.verifyEqual(figproof.internal.rowParams(toy, 1, 1.25), 1.25);
            two = toy; two.pbase = [1; 2]; two.pnames = ["r" "s"]; two.pbox = [0 1; 1 3];
            testCase.verifyEqual(figproof.internal.rowParams(two, 2, 0.3), [1; 0.3]);
            testCase.verifyEqual(figproof.internal.rowParams(two, [], []), [1; 2]);
            testCase.verifyError(@() figproof.internal.rowParams(two, [1 2], 0.3), ...
                "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.rowParams(two, [1 1], [3 4]), ...
                "figproof:badInstance");
        end

        function recordingCaseKeepsOnlyFailures(testCase)
            rec = figproof.internal.RecordingCase;
            rec.verifyTrue(true, "a");
            rec.verifyTrue(false, "b");
            rec.verifyTrue(1, "c");
            rec.verifyTrue([true true], "d");
            rec.verifyTrue(false, ["e" "f"]);
            testCase.verifyEqual(rec.Failures, ["b" "c" "d" "e f"]);
        end

        function contextCasePrefixesTheDiagnostic(testCase)
            rec = figproof.internal.RecordingCase;
            ctx = figproof.internal.ContextCase(rec, "T1 cosine_flow row 1 draw 3");
            ctx.verifyTrue(true, "a");
            ctx.verifyTrue(false, "b");
            testCase.verifyEqual(rec.Failures, "T1 cosine_flow row 1 draw 3: b");
        end

        function claimRejectsAnUnknownGroupOrKind(testCase)
            testCase.verifyError(@() figproof.internal.claim("a", "Pointz", @(o) 1, 1), ...
                "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.claim("a", "Point", @(o) 1, 1, ...
                Kind = "maybe"), "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.claim("a", "Point", 1, 1), ...
                "figproof:badInstance");
            testCase.verifyError(@() figproof.internal.claim("", "Point", @(o) 1, 1), ...
                "figproof:badInstance");
            c = figproof.internal.claim("a", "Point", @(o) 1, 1);
            testCase.verifyEqual(string(fieldnames(c))', ...
                ["Label" "Group" "Actual" "Expected" "AbsTol" "RelTol" "Kind"]);
        end

        function countedSolveCatchesOnlyNumeric(testCase)
            [ok, value, id] = figproof.internal.countedSolve(@() 42);
            testCase.verifyEqual({ok, value, id}, {true, 42, ""});
            [ok, value, id] = figproof.internal.countedSolve( ...
                @() boom('phasecont:engine:numeric'));
            testCase.verifyEqual({ok, value, id}, {false, [], "phasecont:engine:numeric"});
            testCase.verifyError(@() figproof.internal.countedSolve( ...
                @() boom('phasecont:model:badOption')), "phasecont:model:badOption");
        end

        function hiddenLeavesNoFigure(testCase)
            before = numel(findall(groot, "Type", "figure"));
            out = figproof.internal.hidden(@(ax) class(ax));
            testCase.verifyEqual(out, 'matlab.graphics.axis.Axes');
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before);
            testCase.verifyError(@() figproof.internal.hidden(@(ax) boom('x:y')), 'x:y');
            testCase.verifyEqual(numel(findall(groot, "Type", "figure")), before);
        end

        function iterateMapComposesTheJacobian(testCase)
            inst = FigproofTest.toy();
            inst.isMap = true;
            inst.f = @(x, p) p(1)*x.*(1 - x);
            inst.J = @(x, p) p(1)*(1 - 2*x);
            r = 3.2; x0 = 0.3;
            [x2, J2] = figproof.internal.iterateMap(inst, x0, r, 2);
            x1 = r*x0*(1 - x0);
            testCase.verifyEqual(x2, r*x1*(1 - x1), AbsTol = 1e-15);
            testCase.verifyEqual(J2, r^2*(1 - 2*x0)*(1 - 2*x1), AbsTol = 1e-14);
            testCase.verifyError(@() figproof.internal.iterateMap(FigproofTest.toy(), x0, r, 2), ...
                "figproof:badInstance");
        end

        function tieRhsPassesAndCatchesAWrongF(testCase)
            % A NaN in one entry of a two-dimensional f or J must fail the
            % tie. The model is a struct stand-in, so this part needs no
            % engine.
            sm = struct("rhs", @(u, p) [p(1)*u(1); -u(2)], "Parameters", "a");
            g = @(x, p) [p(1)*x(1); -x(2)];
            G = @(x, p) [p(1) 0; 0 -1];
            plane = {1, "a", [-1 1; -1 1], [0.5 1.5]};
            figproof.tieRhs(testCase, FigproofTest.flat("0.0.15", g, G, plane{:}), sm);
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.15", @(x, p) [NaN; -x(2)], G, plane{:}), sm);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieF]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieJ]")));
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.15", g, @(x, p) [NaN 0; 0 -1], plane{:}), sm);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieJ]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieF]")));
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("imperfect.ode");
            f = @(x, p) p(1) + p(2)*x - x.^3;
            J = @(x, p) p(2) - 3*x.^2;
            args = {[0; 1], ["h" "r"], [-2 2], [-1 1; -0.5 1.5]};
            inst = FigproofTest.flat("0.0.3", f, J, args{:});
            figproof.tieRhs(testCase, inst, m);
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.3", @(x, p) f(x, p) + 1e-6*x, J, args{:}), m);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieF]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieJ]")));
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.3", f, @(x, p) J(x, p) + 1e-4, args{:}), m);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieJ]")));
            testCase.verifyFalse(any(contains(rec.Failures, "[tol tieF]")));
            swapped = inst; swapped.pnames = ["r" "h"];
            testCase.verifyError(@() figproof.tieRhs(rec, swapped, m), "figproof:badInstance");
        end

        function tieRhsHandlesAModelWithoutParameters(testCase)
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("cosine_flow.ode");
            none = {zeros(0, 1), strings(1, 0), [-2 2], zeros(0, 2)};
            inst = FigproofTest.flat("0.0.4", @(x, p) x - cos(x), @(x, p) 1 + sin(x), none{:});
            figproof.tieRhs(testCase, inst, m);
            rec = figproof.internal.RecordingCase;
            figproof.tieRhs(rec, FigproofTest.flat("0.0.4", @(x, p) x - cos(x) + 1e-6, ...
                @(x, p) 1 + sin(x), none{:}), m);
            testCase.verifyTrue(any(contains(rec.Failures, "[tol tieF]")));
        end
    end
end

function s = setField(s, name, value)
s.(name) = value;
end

function s = setClaim(s, k, name, value)
s.claims(k).(name) = value;
end

function ok = verifyEqualPasses(a, e, absTol, relTol)
% The pass or fail decision of verifyEqual(a, e) with the AbsTol and RelTol
% that are not NaN. verifyEqual applies IsEqualTo with these tolerances and
% passes when either one is met. A running test cannot make a second
% TestCase with forInteractiveUse, so the test asks the constraint directly.
import matlab.unittest.constraints.IsEqualTo
import matlab.unittest.constraints.AbsoluteTolerance
import matlab.unittest.constraints.RelativeTolerance
tols = {};
if ~isnan(absTol), tols{end + 1} = AbsoluteTolerance(absTol); end
if ~isnan(relTol), tols{end + 1} = RelativeTolerance(relTol); end
if isempty(tols)
    ok = IsEqualTo(e).satisfiedBy(a);
elseif isscalar(tols)
    ok = IsEqualTo(e, "Within", tols{1}).satisfiedBy(a);
else
    ok = IsEqualTo(e, "Within", tols{1} | tols{2}).satisfiedBy(a);
end
end

function v = boom(id) %#ok<STOUT>
% Raise ID from a function with one output. An anonymous function that
% calls error directly raises MATLAB:maxlhs instead when a caller asks for
% a value, as countedSolve and hidden do.
error(id, "boom");
end
```

The perturbation sizes in the two tie tests are far above the starting tolerances: `1e-6*x` gives a relative `f` gap of about `1e-7` to `1e-6` against `tieF = 1e-13`, and `J + 1e-4` gives a relative `J` gap of about `5e-5` to `1e-4` against `tieJ = 1e-7`. If the Task 3 freeze sets `tieJ` at or above `1e-4`, the wrong-`J` test no longer proves anything: stop and ask (the advisor answers for the owner).

- [ ] **Step 2: Run the test class and see it fail**

```bash
cd <worktree> && scripts/matlab-win "disp(table(runtests('tests/FigproofTest.m')))" 2>&1 | tee <scratch>/figproof.log
```

Expected: every test fails or errors with `Undefined function` or `Unable to resolve the name` for a `figproof` name, since the package does not exist yet. With no engine built, the two tie tests are Incomplete instead.

- [ ] **Step 3: Write the package**

Create each file below with exactly this content.

`tests/+figproof/+internal/claim.m`:

```matlab
function c = claim(label, group, actual, expected, options)
% CLAIM One checkable statement about a figure's output.
%   C = figproof.internal.claim(LABEL, GROUP, ACTUAL, EXPECTED) builds a
%   claim that ACTUAL(obj) equals EXPECTED, where EXPECTED is a value or a
%   handle of the same object. GROUP names the object the claim runs on.
%   AbsTol and RelTol set the tolerance; NaN leaves it out. Kind "bound"
%   means every entry of ACTUAL(obj) is less than EXPECTED.
arguments
    label (1,1) string
    group (1,1) string
    actual
    expected
    options.AbsTol (1,1) double = NaN
    options.RelTol (1,1) double = NaN
    options.Kind (1,1) string = "check"
end
groups = ["Point" "Points" "Trajectory" "Trajectories" "App" "Branch" ...
    "Branches" "Curve" "Curves" "Cycles" "Homoclinic" "Transcritical" ...
    "Doubling" "Result"];
if label == ""
    error("figproof:badInstance", "A claim needs a label.");
end
if ~ismember(group, groups)
    error("figproof:badInstance", "Claim %s: unknown group %s.", label, group);
end
if ~ismember(options.Kind, ["check" "bound"])
    error("figproof:badInstance", "Claim %s: unknown kind %s.", label, options.Kind);
end
if ~isa(actual, "function_handle")
    error("figproof:badInstance", "Claim %s: actual must be a function handle.", label);
end
if options.AbsTol < 0 || options.RelTol < 0
    error("figproof:badInstance", "Claim %s: a tolerance is negative.", label);
end
c = struct("Label", label, "Group", group, "Actual", {actual}, ...
    "Expected", {expected}, "AbsTol", options.AbsTol, "RelTol", options.RelTol, ...
    "Kind", options.Kind);
end
```

A NaN tolerance passes the negative check, since `NaN < 0` is false.

`tests/+figproof/claims.m`:

```matlab
function claims(tc, inst, obj, group, options)
% CLAIMS Run the claims of one group of an instance on an output object.
%   figproof.claims(TC, INST, OBJ, GROUP) runs every claim of INST whose
%   Group is GROUP on OBJ and reports through TC.verifyTrue. Only = labels
%   restricts the run to those labels. A pick that finds no claim, or names
%   a label the instance does not have, is an error in the test. A claim
%   whose actual throws, or is empty or NaN, fails once and the other
%   claims still run.
arguments
    tc
    inst (1,1) struct
    obj
    group (1,1) string
    options.Only (1,:) string = strings(1, 0)
end
figproof.internal.validateInstance(inst);
cs = inst.claims;
pick = [cs.Group] == group;
if ~isempty(options.Only)
    missing = setdiff(options.Only, [cs(pick).Label]);
    if ~isempty(missing)
        error("figproof:badInstance", "Figure %s has no %s claim %s.", ...
            inst.figure, group, join(missing, ", "));
    end
    pick = pick & ismember([cs.Label], options.Only);
end
if ~any(pick)
    error("figproof:badInstance", "Figure %s has no %s claim.", inst.figure, group);
end
for c = cs(pick)
    label = inst.figure + " " + c.Label;
    try
        a = c.Actual(obj);
        e = c.Expected;
        if isa(e, "function_handle")
            e = e(obj);
        end
        if isempty(a) || (isnumeric(a) && any(isnan(a), "all"))
            tc.verifyTrue(false, label + ": actual is empty or NaN");
            continue
        end
        if c.Kind == "bound"
            figproof.internal.bound(tc, a, e, Label = label);
        else
            figproof.internal.check(tc, a, e, AbsTol = c.AbsTol, RelTol = c.RelTol, ...
                Label = label);
        end
    catch err
        tc.verifyTrue(false, label + " threw " + err.identifier + ": " + err.message);
    end
end
end
```

`tests/+figproof/+internal/check.m`:

```matlab
function check(tc, actual, expected, options)
% CHECK Compare ACTUAL with EXPECTED the way verifyEqual does and print the residual.
%   figproof.internal.check(TC, ACTUAL, EXPECTED, AbsTol = a, RelTol = r,
%   Label = s) passes when IsEqualTo(EXPECTED) is satisfied by ACTUAL within
%   the tolerance (abs, rel, or either one when both are given; none when
%   both are NaN or a value is not floating point). It prints one
%   figproof-check line and reports through TC.verifyTrue.
arguments
    tc
    actual
    expected
    options.AbsTol (1,1) double = NaN
    options.RelTol (1,1) double = NaN
    options.Label (1,1) string = ""
end
import matlab.unittest.constraints.IsEqualTo
import matlab.unittest.constraints.AbsoluteTolerance
import matlab.unittest.constraints.RelativeTolerance
a = options.AbsTol;
r = options.RelTol;
tol = [];
if isfloat(actual) && isfloat(expected)
    if ~isnan(a) && ~isnan(r)
        tol = AbsoluteTolerance(a) | RelativeTolerance(r);
    elseif ~isnan(a)
        tol = AbsoluteTolerance(a);
    elseif ~isnan(r)
        tol = RelativeTolerance(r);
    end
end
if isempty(tol)
    ok = IsEqualTo(expected).satisfiedBy(actual);
else
    ok = IsEqualTo(expected, Within = tol).satisfiedBy(actual);
end
res = NaN;
at = NaN;
numericPair = (isnumeric(actual) || islogical(actual)) && ...
    (isnumeric(expected) || islogical(expected));
if numericPair && isequal(size(actual), size(expected)) && ~isempty(actual)
    [res, at] = max(abs(double(actual(:)) - double(expected(:))));
end
word = "FAIL";
if ok
    word = "pass";
end
fprintf("figproof-check %s %s residual %.3g at %d tol abs %.3g rel %.3g\n", ...
    options.Label, word, res, at, a, r);
tc.verifyTrue(ok, options.Label + ": actual " + show(actual) + ", expected " + ...
    show(expected) + sprintf(", residual %.3g at %d", res, at));
end

function s = show(v)
if islogical(v) && ismatrix(v) && numel(v) <= 6
    s = string(mat2str(v));
elseif isnumeric(v) && ismatrix(v) && numel(v) <= 6
    s = string(mat2str(v, 17));
elseif isstring(v) && ~isempty(v) && numel(v) <= 6
    s = """" + join(v(:)', """ """) + """";
else
    s = "[" + join(string(size(v)), "x") + " " + class(v) + "]";
end
end
```

`tests/+figproof/+internal/bound.m`:

```matlab
function bound(tc, value, limit, options)
% BOUND Pass when every entry of VALUE is less than LIMIT and print the maximum.
%   figproof.internal.bound(TC, VALUE, LIMIT, Label = s) fails on an empty,
%   complex, non-numeric or NaN VALUE (verifyLessThan lets an empty array
%   pass). The bound is strict: a value equal to LIMIT fails. It prints one
%   figproof-bound line and reports through TC.verifyTrue.
arguments
    tc
    value
    limit (1,1) double
    options.Label (1,1) string = ""
end
import matlab.unittest.constraints.IsLessThan
ok = isnumeric(value) && isreal(value) && ~isempty(value) && ...
    ~any(isnan(value), "all") && IsLessThan(limit).satisfiedBy(value);
m = NaN;
if isnumeric(value) && ~isempty(value)
    m = max(double(value), [], "all");
end
word = "FAIL";
if ok
    word = "pass";
end
fprintf("figproof-bound %s %s max %.3g limit %.3g\n", options.Label, word, m, limit);
tc.verifyTrue(ok, options.Label + sprintf(": max %.3g, limit %.3g", m, limit));
end
```

`tests/+figproof/+internal/tol.m`:

```matlab
function t = tol()
% TOL The named tolerances of the figure proofs.
%   Each value is an old value from tests/StrogatzFigureTest.m or one frozen
%   once by the freeze rule in
%   docs/superpowers/specs/2026-11-28-strogatz-figure-proofs-design.md, and
%   is never loosened afterwards. A claim label names the tolerance it uses
%   as [tol <name>], so a log can be searched by name.
t = struct();
t.tieF = 1e-13;     % Freeze: not measured yet (Task 3 freezes it).
t.tieJ = 1e-7;      % Freeze: not measured yet (Task 3 freezes it).
t.f = 1e-8;         % Start: old value from 3.6.2. Freeze: Task 6.
t.test = 1e-6;      % Start: old value from 3.6.2 and 8.3.4 (P at special points). Freeze: Task 6.
t.cusp = 1e-6;      % Start: old value from 3.6.2 (P of the CP point). Freeze: Task 6.
t.eig = 1e-6;       % Old value from 6.4.7, kept.
t.iterate = 1e-15;  % Old value from 10.1.3 (RelTol), kept.
t.image = 1e-14;    % Old value from 12.2.2 (AbsTol), kept.
end
```

`tests/+figproof/+internal/rowParams.m`:

```matlab
function p = rowParams(inst, free, alpha)
% ROWPARAMS The parameter vector of one row: pbase with the free entries set.
%   P = figproof.internal.rowParams(INST, FREE, ALPHA) returns INST.pbase
%   with P(FREE) = ALPHA. FREE holds distinct indices into pbase and ALPHA
%   one value per index. Both empty give pbase, a 0-by-1 column for a model
%   without parameters.
arguments
    inst (1,1) struct
    free double
    alpha double
end
if numel(free) ~= numel(alpha)
    error("figproof:badInstance", "Figure %s: %d free parameters but %d values.", ...
        inst.figure, numel(free), numel(alpha));
end
np = numel(inst.pbase);
if ~all(free == round(free) & free >= 1 & free <= np)
    error("figproof:badInstance", "Figure %s: a free index is not in 1 to %d.", ...
        inst.figure, np);
end
if numel(unique(free)) ~= numel(free)
    error("figproof:badInstance", "Figure %s: a free index appears twice.", ...
        inst.figure);
end
p = inst.pbase;
p(free) = alpha(:);
end
```

`tests/+figproof/+internal/RecordingCase.m`:

```matlab
classdef RecordingCase < handle
    % RECORDINGCASE A test-case stand-in that records failed verifications.
    %   Every figproof helper reports only through verifyTrue, so this class
    %   has no other method. Failures holds one diagnostic per failed call,
    %   in call order. A call passes only on a logical scalar true, as
    %   TestCase.verifyTrue does.
    properties
        Failures (1,:) string = strings(1, 0)
    end
    methods
        function verifyTrue(obj, ok, diag)
            arguments
                obj
                ok
                diag = ""
            end
            if ~(islogical(ok) && isscalar(ok) && ok)
                obj.Failures(end + 1) = join(string(diag), " ");
            end
        end
    end
end
```

`tests/+figproof/+internal/ContextCase.m`:

```matlab
classdef ContextCase < handle
    % CONTEXTCASE Forward verifications to another test case with a prefix.
    %   C = figproof.internal.ContextCase(INNER, CONTEXT) passes each
    %   verifyTrue on to INNER with CONTEXT and ": " in front of the
    %   diagnostic, so a sampled failure names its theorem, row and draw.
    properties (SetAccess = immutable)
        Inner
        Context (1,1) string
    end
    methods
        function obj = ContextCase(inner, context)
            obj.Inner = inner;
            obj.Context = context;
        end

        function verifyTrue(obj, ok, diag)
            arguments
                obj
                ok
                diag = ""
            end
            obj.Inner.verifyTrue(ok, obj.Context + ": " + join(string(diag), " "));
        end
    end
end
```

`tests/+figproof/+internal/validateInstance.m`:

```matlab
function validateInstance(inst)
% VALIDATEINSTANCE Raise figproof:badInstance unless INST has the instance shape.
%   An instance is a scalar struct with exactly these 11 fields:
%     figure    string scalar such as "2.2.6"
%     theorems  non-empty string row with entries "T1" to "T7"
%     f, J      function handles @(x, p): the vector field (or map) and its Jacobian
%     pbase     finite real np-by-1 double, the book parameter values
%     pnames    1-by-np string of unique names, in the model's parameter order
%     box       finite real n-by-2 double with lower < upper, the state box
%     pbox      finite real np-by-2 double with lower < upper, the parameter box
%     isMap     logical scalar
%     claims    non-empty struct row of claims built by figproof.internal.claim
%     move      label of the one claim the moved-claim test shifts; it must
%               be a check with finite AbsTol > 0 and RelTol < 0.8
%   A bad instance is a bug in the test, not a finding about the engine.
wanted = ["figure" "theorems" "f" "J" "pbase" "pnames" "box" "pbox" "isMap" ...
    "claims" "move"];
if ~(isstruct(inst) && isscalar(inst))
    error("figproof:badInstance", "An instance must be a scalar struct.");
end
name = figureName(inst);
odd = setxor(string(fieldnames(inst))', wanted);
if ~isempty(odd)
    fail(name, "fields " + join(odd, ", ") + " are missing or extra");
end
fig = inst.figure;
if ~(isstring(fig) && isscalar(fig) && matches(fig, regexpPattern("\d+\.\d+\.\d+")))
    fail(name, "figure must be a string such as ""2.2.6""");
end
th = inst.theorems;
if ~(isstring(th) && isrow(th) && ~isempty(th) && all(matches(th, regexpPattern("T[1-7]"))))
    fail(name, "theorems must be a non-empty string row of T1 to T7");
end
if ~(isa(inst.f, "function_handle") && isa(inst.J, "function_handle"))
    fail(name, "f and J must be function handles");
end
pn = inst.pnames;
np = numel(pn);
if ~(isstring(pn) && isequal(size(pn), [1 np]) && numel(unique(pn)) == np)
    fail(name, "pnames must be a string row of unique names");
end
pb = inst.pbase;
if ~(isa(pb, "double") && isreal(pb) && isequal(size(pb), [np 1]) && all(isfinite(pb)))
    fail(name, sprintf("pbase must be a finite real %d-by-1 double", np));
end
if ~(isBox(inst.box) && size(inst.box, 1) >= 1)
    fail(name, "box must be a finite real n-by-2 double with lower < upper");
end
if ~(isBox(inst.pbox) && size(inst.pbox, 1) == np)
    fail(name, sprintf("pbox must be a finite real %d-by-2 double with lower < upper", np));
end
if ~(islogical(inst.isMap) && isscalar(inst.isMap))
    fail(name, "isMap must be a logical scalar");
end
cs = inst.claims;
fields = ["Label" "Group" "Actual" "Expected" "AbsTol" "RelTol" "Kind"];
if ~(isstruct(cs) && isrow(cs) && isequal(string(fieldnames(cs))', fields))
    fail(name, "claims must be a non-empty struct row built by figproof.internal.claim");
end
for k = 1:numel(cs)
    c = cs(k);
    try
        figproof.internal.claim(c.Label, c.Group, c.Actual, c.Expected, ...
            AbsTol = c.AbsTol, RelTol = c.RelTol, Kind = c.Kind);
    catch err
        fail(name, sprintf("claim %d: %s", k, err.message));
    end
end
labels = string({cs.Label});
if numel(unique(labels)) ~= numel(labels)
    fail(name, "claim labels must be unique");
end
mv = inst.move;
if ~(isstring(mv) && isscalar(mv) && sum(labels == mv) == 1)
    fail(name, "move must name exactly one claim");
end
c = cs(labels == mv);
r = c.RelTol;
if isnan(r)
    r = 0;
end
if ~(c.Kind == "check" && isfinite(c.AbsTol) && c.AbsTol > 0 && r < 0.8)
    fail(name, "the move claim " + mv + " must be a check with AbsTol > 0 and RelTol < 0.8");
end
end

function ok = isBox(b)
ok = isa(b, "double") && isreal(b) && ismatrix(b) && size(b, 2) == 2 && ...
    all(isfinite(b), "all") && all(b(:, 1) < b(:, 2));
end

function s = figureName(inst)
s = "?";
if isfield(inst, "figure") && isstring(inst.figure) && isscalar(inst.figure)
    s = inst.figure;
end
end

function fail(name, msg)
error("figproof:badInstance", "Instance %s: %s.", name, msg);
end
```

`isrow` is true for a 1-by-0 array and `all` of an empty array is true, so the theorems check also tests `isempty` and `theorems = strings(1, 0)` fails. `struct([])` is 0-by-0, so `isrow` alone rejects `claims = struct([])`.

`tests/+figproof/+internal/moveClaim.m`:

```matlab
function inst = moveClaim(inst, label)
% MOVECLAIM Shift one claim's expected value so that a passing claim fails.
%   INST = figproof.internal.moveClaim(INST, LABEL) replaces the expected
%   value e of claim LABEL by e' = e + 10 (a + r |e|), entry by entry, where
%   a is the claim's AbsTol and r its RelTol (NaN taken as 0). Only a check
%   with finite a > 0 and r < 0.8 can be moved.
%
%   Why the moved claim fails: a passing entry x has |x - e| <= a + r |e|,
%   so |x - e'| >= 9 (a + r |e|). That exceeds a. It also exceeds r |e'|,
%   since |e'| <= (1 + 10 r) |e| + 10 a gives
%   9 (a + r |e|) - r |e'| >= a (9 - 10 r) + r |e| (8 - 10 r) > 0
%   when a > 0 and r < 0.8. So no entry is within either tolerance.
arguments
    inst (1,1) struct
    label (1,1) string
end
k = find([inst.claims.Label] == label);
if numel(k) ~= 1
    error("figproof:badInstance", "Figure %s: no single claim %s to move.", ...
        inst.figure, label);
end
c = inst.claims(k);
a = c.AbsTol;
r = c.RelTol;
if isnan(a)
    a = 0;
end
if isnan(r)
    r = 0;
end
if c.Kind ~= "check" || ~isfinite(a) || a <= 0 || r >= 0.8
    error("figproof:badInstance", "Figure %s: claim %s cannot be moved.", ...
        inst.figure, label);
end
e = c.Expected;
if isa(e, "function_handle")
    inst.claims(k).Expected = @(o) shifted(e(o), a, r);
else
    inst.claims(k).Expected = shifted(e, a, r);
end
end

function v = shifted(v, a, r)
if ~isfloat(v)
    error("figproof:badInstance", "Only a floating-point expected value can be moved.");
end
v = v + 10*(a + r*abs(v));
end
```

`tests/+figproof/+internal/countedSolve.m`:

```matlab
function [ok, value, id] = countedSolve(fn)
% COUNTEDSOLVE Run FN and turn a non-convergence error into a count.
%   [OK, VALUE, ID] = figproof.internal.countedSolve(FN) returns OK = true,
%   VALUE = FN() and ID = "" when FN returns. When FN raises
%   phasecont:engine:numeric it returns OK = false, VALUE = [] and that
%   identifier, so a sampled draw that does not converge is counted and
%   logged instead of failed. Any other error is rethrown.
try
    value = fn();
    ok = true;
    id = "";
catch err
    if ~strcmp(err.identifier, "phasecont:engine:numeric")
        rethrow(err);
    end
    ok = false;
    value = [];
    id = string(err.identifier);
end
end
```

`tests/+figproof/+internal/hidden.m`:

```matlab
function out = hidden(fn)
% HIDDEN Call FN on the axes of an invisible figure, then delete the figure.
%   OUT = figproof.internal.hidden(FN) returns FN(AX). The figure is deleted
%   when the call returns or throws, so no window is left open.
fig = figure(Visible = "off");
cleanup = onCleanup(@() delete(fig)); %#ok<NASGU>
out = fn(axes(fig));
end
```

`tests/+figproof/+internal/iterateMap.m`:

```matlab
function [x, Jm] = iterateMap(inst, x, p, m)
% ITERATEMAP The M-th iterate of a map instance and its Jacobian.
%   [XM, JM] = figproof.internal.iterateMap(INST, X, P, M) applies INST.f M
%   times from X and returns the product of INST.J along the orbit, by the
%   chain rule DF^m(x0) = DF(x_{m-1}) ... DF(x_1) DF(x_0).
arguments
    inst (1,1) struct
    x (:,1) double
    p (:,1) double
    m (1,1) double {mustBeInteger, mustBePositive}
end
if ~inst.isMap
    error("figproof:badInstance", "Figure %s is not a map.", inst.figure);
end
Jm = eye(numel(x));
for k = 1:m
    Jm = inst.J(x, p)*Jm;
    x = inst.f(x, p);
end
end
```

`tests/+figproof/tieRhs.m`:

```matlab
function tieRhs(tc, inst, model)
% TIERHS Check that an instance's f and J match the engine model.
%   figproof.tieRhs(TC, INST, MODEL) draws 50 points (x, p) uniformly from
%   INST.box and INST.pbox with RandStream("twister", Seed = 0) and
%   computes two relative gaps at each:
%     f gap  max |f(x, p) - rhs| ./ (1 + |rhs|), where rhs = MODEL.rhs(x, p)
%     J gap  max |J(x, p) - Jcd| ./ (1 + |J|), where Jcd is the central
%            difference Jacobian of MODEL.rhs (figproof.internal.cdJacobian)
%   A wrong size, or a NaN in any entry of f, J or the model, counts as the
%   worst gap. The worst f gap must be below tol().tieF and the worst J gap
%   below tol().tieJ. For a map, MODEL.rhs returns the image F(x), so the
%   same check ties the map.
%   INST.pnames must equal MODEL.Parameters, in order.
arguments
    tc
    inst (1,1) struct
    model
end
figproof.internal.validateInstance(inst);
names = reshape(string(model.Parameters), 1, []);
if ~isequal(inst.pnames, names)
    error("figproof:badInstance", ...
        "Figure %s: pnames %s do not match the model parameters %s.", ...
        inst.figure, list(inst.pnames), list(names));
end
t = figproof.internal.tol();
rs = RandStream("twister", Seed = 0);
n = size(inst.box, 1);
np = numel(inst.pbase);
draws = 50;
gF = zeros(1, draws);
gJ = zeros(1, draws);
pts = cell(1, draws);
for k = 1:draws
    x = inst.box(:, 1) + (inst.box(:, 2) - inst.box(:, 1)).*rand(rs, n, 1);
    p = inst.pbox(:, 1) + (inst.pbox(:, 2) - inst.pbox(:, 1)).*rand(rs, np, 1);
    if np == 0
        args = {};
    else
        args = {p};
    end
    rhs = model.rhs(x, args{:});
    fx = inst.f(x, p);
    if isequal(size(fx), size(rhs))
        gF(k) = max(abs(fx - rhs)./(1 + abs(rhs)), [], "all", "includenan");
    else
        gF(k) = NaN;
    end
    Ji = inst.J(x, p);
    if isequal(size(Ji), [n n])
        Jcd = figproof.internal.cdJacobian(model, x, args{:});
        gJ(k) = max(abs(Ji - Jcd)./(1 + abs(Ji)), [], "all", "includenan");
    else
        gJ(k) = NaN;
    end
    pts{k} = [x; p];
end
[worstF, iF] = worst(gF);
[worstJ, iJ] = worst(gJ);
fprintf("figproof-tie %s f %.3g at %s J %.3g at %s\n", inst.figure, ...
    worstF, mat2str(pts{iF}', 17), worstJ, mat2str(pts{iJ}', 17));
figproof.internal.bound(tc, worstF, t.tieF, Label = inst.figure + " tie f [tol tieF]");
figproof.internal.bound(tc, worstJ, t.tieJ, Label = inst.figure + " tie J [tol tieJ]");
end

function [w, i] = worst(g)
i = find(isnan(g), 1);
if isempty(i)
    [w, i] = max(g);
else
    w = NaN;
end
end

function s = list(names)
if isempty(names)
    s = "(none)";
else
    s = join(names, ", ");
end
end
```

`rand(rs, 0, 1)` returns a 0-by-1 double, so a model without parameters gets p = zeros(0, 1), the same shape as its pbase.

`tests/+figproof/+internal/cdJacobian.m` (moved from the local function in `tests/StrogatzFigureTest.m`; the local copy stays until Task 4 removes it):

```matlab
function J = cdJacobian(m, u, varargin)
% CDJACOBIAN The Jacobian of m.rhs at U by central differences with step 1e-6.
%   VARARGIN is the parameter argument of m.rhs, left out for a model
%   without parameters. It does not use the engine's symbolic Jacobian, so
%   it is an independent oracle for eigenvalues and for the tie check.
u = u(:);
n = numel(u);
J = zeros(n);
h = 1e-6;
for k = 1:n
    e = zeros(n, 1);
    e(k) = h;
    J(:, k) = (m.rhs(u + e, varargin{:}) - m.rhs(u - e, varargin{:})) / (2*h);
end
end
```

`tests/+figproof/+internal/splitDistance.m` (moved from `tests/StrogatzFigureTest.m`; the local copy stays until Task 6 removes it):

```matlab
function d = splitDistance(mu, c)
% SPLITDISTANCE Signed split of the saddle manifolds on y = 0, x > 1.
%   D = figproof.internal.splitDistance(MU, C) is the signed distance on
%   y = 0, x > 1, between the unstable and the stable manifold of the saddle
%   at the origin of x' = y, y' = mu y + x - x^2 + c x y. The Jacobian there
%   is [0 1; 1 mu], with eigenvalues (mu +- sqrt(mu^2 + 4))/2 and
%   eigenvectors (1, lambda). The unstable branch leaves into x > 0, y > 0,
%   passes above the focus at (1, 0) (the flow turns clockwise there, since
%   x' = y) and first meets y = 0 going down. The stable branch, followed
%   backward in time from (1, lambda_s) eps, meets y = 0 going up. The two
%   crossings coincide at a homoclinic orbit, so D changes sign at mu_c.
f = @(t, u) [u(2); mu*u(2) + u(1) - u(1)^2 + c*u(1)*u(2)];
lu = (mu + sqrt(mu^2 + 4))/2;
ls = (mu - sqrt(mu^2 + 4))/2;
e = 1e-6;
down = odeset(RelTol = 1e-12, AbsTol = 1e-14, ...
    Events = @(t, u) figproof.internal.yZero(u, -1));
up = odeset(RelTol = 1e-12, AbsTol = 1e-14, ...
    Events = @(t, u) figproof.internal.yZero(u, 1));
[~, ~, ~, uu] = ode45(f, [0 200], e*[1; lu], down);
[~, ~, ~, us] = ode45(@(t, u) -f(t, u), [0 200], e*[1; ls], up);
d = uu(1, 1) - us(1, 1);
end
```

`tests/+figproof/+internal/yZero.m`:

```matlab
function [value, isterminal, direction] = yZero(u, dir)
% YZERO Event function for ode45: stop when u(2) crosses 0 in direction DIR.
value = u(2);
isterminal = 1;
direction = dir;
end
```

- [ ] **Step 4: Restage the engine and run the new tests**

Run:

```bash
cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"
cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))"
```

Expected: `passed 18 failed 0 incomplete 0`. If the engine cannot load in this session, the two tie tests are Incomplete through `assumeTrue` and the line reads `passed 16 failed 0 incomplete 2`; that result does not finish the task. Restage and run again until it reads 18 passed.

- [ ] **Step 5: Run the four checks**

Run:

```bash
cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check
```

Expected: no Rust file changed, so the totals equal the baseline: 2995 passed, 0 failed, 26 ignored, and `cargo deny` prints `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 6: Commit**

```bash
cd <worktree> && git add tests/FigproofTest.m tests/+figproof
cd <worktree> && git -c user.name=Nubayat commit -m "Add the figproof check helpers and their unit tests"
```

Do not push. The push rule in Global Constraints applies: only the controller pushes, and only a commit that passed the four checks and a full MATLAB run with 0 failed.

---

### Task 3: Figure instances and the tie freeze

**Files:**
- Create in `tests/+figproof/+inst/`: `fig_2_2_6.m`, `fig_9_3_2.m`, `fig_6_4_7.m`, `fig_3_4_2.m`, `fig_3_6_2.m`, `fig_8_3_4.m`, `fig_9_5_1.m`, `fig_8_4_3.m`, `fig_10_1_3.m`, `fig_10_3_4.m`, `fig_12_2_2.m`, `fig_5_2_8.m`
- Create in `tests/+figproof/+internal/`: `specials.m`, `cycleClosure.m`, `homRows.m`, `homOracle.m`
- Modify: `tests/+figproof/+internal/tol.m` (the `tieF` and `tieJ` lines only)
- Modify: `tests/FigproofTest.m` (one new test, after `tieRhsHandlesAModelWithoutParameters`)

**Interfaces:**
- Consumes (Task 2): `figproof.internal.claim`, `figproof.tieRhs`, `figproof.internal.tol`, `figproof.internal.rowParams`, `figproof.internal.hidden`, `figproof.internal.iterateMap`, `figproof.internal.splitDistance`, `figproof.internal.validateInstance`. From the toolbox: `Branch.points(label)` (a Point array; `numel` counts it), `Point.P`, `Point.U`, `Point.Eigenvalues`, `Point.Stable`, `Point.Data.omega` (H points), `Branch.U`, `Branch.Alpha`, `Branch.Eigenvalues`, `Branch.FreeIndex`, `Branch.Period`, `Branch.Iterate`, `[t, x] = Branch.cycle(i)`, `tbl = Branch.classify()` (columns `Alpha T D Type`), `Branch.tdplot(Parent = ax)`, `Trajectory.T`, `Trajectory.X`, the PhasePlane app's `Axes`, `Result.Final`, `[~, tr] = phasecont.cobweb(m, x0, N, Parent = ax)`, and `strogatzModel(file)`.
- Produces, used by Tasks 4 to 7:
  - `inst = figproof.inst.fig_X_Y_Z(v)` for the twelve figures. `v` is the values struct, either `out.Values` of the figure script or `values` of the manifest row after `jsondecode`. A vector in `v` may be a row (script) or a column (`jsondecode`); every instance reshapes before it indexes.
  - `v = figproof.internal.specials(br, label, field)`: one row per special point of `label` on `br`; `field` is `"P"` (the free parameters), `"U"` or `"omega"`. No such point gives `[]`.
  - `d = figproof.internal.cycleClosure(inst, lc, i)`: a 1-by-2 row, the relative closure gap and the relative midpoint gap of cycle `i` under `ode45` on `inst.f`.
  - `k = figproof.internal.homRows(hom, v)`: a column of HOM rows the oracle can check.
  - `mu = figproof.internal.homOracle(hom, v)`: a column, the oracle mu at those rows.
- The group of each claim names the field of `out` it runs on:

| Figure | Theorems | Groups (field of `out`) | Move |
|---|---|---|---|
| 2.2.6 | T1 | Point | `root` |
| 9.3.2 | T4 | Trajectory | `end time` |
| 6.4.7 | T3 T4 | Points (cell), App, Trajectories (cell) | `equilibria` |
| 3.4.2 | T5 | Branches | `BP r` |
| 3.6.2 | T5 | Branch, Curve | `LP h` |
| 8.3.4 | T5 | Branch, Curves | `H b` |
| 9.5.1 | T5 T6 | Branch, Cycles | `H r` |
| 8.4.3 | T5 T6 | Branch, Homoclinic | `H mu` |
| 10.1.3 | T7 | Trajectory, Point | `fixed point` |
| 10.3.4 | T7 | Transcritical, Doubling | `PD r` |
| 12.2.2 | T7 | Result | `image [tol image]` |
| 5.2.8 | T2 | Branch | `T` |

Every claim keeps the tolerance of the old `check_*` assertion it replaces. Only the three claims that take a value from `tol()` (`eig`, `iterate`, `image`) carry a `[tol name]` tag. The tolerances `f`, `test` and `cusp` belong to the verifiers of Tasks 4 to 6, not to claims.

- [ ] **Step 1: Write the failing test**

Insert this test into `tests/FigproofTest.m` after the `end` of `tieRhsHandlesAModelWithoutParameters`, inside the same `methods (Test)` block:

```matlab
        function everyInstanceTiesToItsModel(testCase)
            % Each done row of the manifest has an instance, built from the
            % row's values, whose f and J match the row's compiled model.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            root = fileparts(fileparts(mfilename("fullpath")));
            rows = jsondecode(fileread(fullfile(root, "books", "strogatz", "manifest.json")));
            if isstruct(rows)
                rows = num2cell(rows);
            end
            done = 0;
            for k = 1:numel(rows)
                row = rows{k};
                if string(row.state) ~= "done"
                    continue
                end
                inst = feval(char("figproof.inst." + string(row.script)), row.values);
                testCase.verifyEqual(inst.figure, string(row.figure));
                figproof.tieRhs(testCase, inst, strogatzModel(string(row.model)));
                done = done + 1;
            end
            testCase.verifyEqual(done, 12, "The manifest has twelve done rows");
        end
```

- [ ] **Step 2: Run the test class and see the new test fail**

```bash
cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log
```

Expected: `passed 18 failed 1 incomplete 1`. A test that errors counts as both failed and incomplete (ruling 37). The failing test is `everyInstanceTiesToItsModel`, with `Unable to resolve the name 'figproof.inst.fig_2_2_6'` (or `Undefined function`) in its diagnostic.

- [ ] **Step 3: Write the helpers and the twelve instances**

Create each file below with exactly this content.

`tests/+figproof/+internal/specials.m`:

```matlab
function v = specials(br, label, field)
% SPECIALS One row per special point of one label on a branch.
%   V = figproof.internal.specials(BR, LABEL, FIELD) returns, for each
%   point of BR.points(LABEL), one row of V: the free parameters
%   P(BR.FreeIndex) for FIELD "P", the state U for "U", and Data.omega for
%   "omega". The refined point is read, not the grid row next to it. With
%   no such point V is empty, which a claim reports as a failure.
arguments
    br
    label (1,1) string
    field (1,1) string {mustBeMember(field, ["P" "U" "omega"])}
end
pts = br.points(label);
rows = cell(numel(pts), 1);
for k = 1:numel(pts)
    switch field
        case "P"
            rows{k} = reshape(pts(k).P(br.FreeIndex), 1, []);
        case "U"
            rows{k} = reshape(pts(k).U, 1, []);
        case "omega"
            rows{k} = pts(k).Data.omega;
    end
end
v = vertcat(rows{:});
end
```

`vertcat` of an empty cell returns `[]`, so a branch without the label gives an empty `V`.

`tests/+figproof/+internal/cycleClosure.m`:

```matlab
function d = cycleClosure(inst, lc, i)
% CYCLECLOSURE Closure and midpoint gaps of one cycle under ode45.
%   D = figproof.internal.cycleClosure(INST, LC, I) integrates INST.f with
%   ode45 (RelTol = AbsTol = 1e-12) from the first mesh point of cycle I of
%   the LC branch over one period, at the parameters of that row. D(1) is
%   the gap between the end state and the start, D(2) the gap at the mesh
%   midpoint, both divided by the norm of the start. A cycle of the flow
%   gives D near 0.
arguments
    inst (1,1) struct
    lc
    i (1,1) double {mustBeInteger, mustBePositive}
end
[t, x] = lc.cycle(i);
p = figproof.internal.rowParams(inst, lc.FreeIndex, lc.Alpha(i, :));
mid = ceil(numel(t)/2);
[~, U] = ode45(@(s, u) inst.f(u, p), [0 t(mid) t(end)], x(1, :)', ...
    odeset(RelTol = 1e-12, AbsTol = 1e-12));
d = [norm(U(end, :) - x(1, :)) norm(U(2, :) - x(mid, :))]/norm(x(1, :));
end
```

`tests/+figproof/+internal/homRows.m`:

```matlab
function k = homRows(hom, v)
% HOMROWS Rows of a HOM curve that the manifold-splitting oracle can check.
%   K = figproof.internal.homRows(HOM, V) returns, as a column, row 1 and
%   the last row whose mu is at least V.bracket(1) + 1e-4. The bracket in
%   V holds a sign change of splitDistance only for rows whose mu is inside
%   it, and the margin 1e-4 (the AbsTol of the claim) keeps the oracle root
%   off the bracket edge.
kLast = find(hom.Alpha(:, 1) >= v.bracket(1) + 1e-4, 1, "last");
k = unique([1; kLast]);
end
```

`tests/+figproof/+internal/homOracle.m`:

```matlab
function mu = homOracle(hom, v)
% HOMORACLE The homoclinic mu at the rows homRows picks, from the manifolds.
%   MU = figproof.internal.homOracle(HOM, V) returns a column with one entry
%   per row k of homRows(HOM, V): the root in V.bracket of
%   splitDistance(mu, c), c = HOM.Alpha(k, 2), found by fzero. It prints
%   one strogatz-err line per row.
k = figproof.internal.homRows(hom, v);
bracket = reshape(v.bracket, 1, []);
mu = zeros(numel(k), 1);
for j = 1:numel(k)
    c = hom.Alpha(k(j), 2);
    mu(j) = fzero(@(m) figproof.internal.splitDistance(m, c), bracket);
    fprintf("strogatz-err 8.4.3 c %.6g mu %.10g oracle %.10g\n", ...
        c, hom.Alpha(k(j), 1), mu(j));
end
end
```

Every instance below calls the package helpers it uses inside a claim handle through a local variable that holds a function handle (`specials = @figproof.internal.specials;`), so the handle does not depend on the import list of the file. `claim` is called directly and comes from `import figproof.internal.claim`.

`tests/+figproof/+inst/fig_2_2_6.m`:

```matlab
function inst = fig_2_2_6(v)
% FIG_2_2_6 Proof instance of figure 2.2.6, from cosine_flow.ode (T1).
%   INST = figproof.inst.fig_2_2_6(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   f(x) = x - cos x has f'(x) = 1 + sin x >= 0, zero only at isolated
%   points, so f is strictly increasing and has one root. Oracle: fzero.
%   The eigenvalue is f'(x*) = 1 + sin x* > 0, so the point is unstable.
import figproof.internal.claim
inst = struct("figure", "2.2.6", "theorems", "T1", ...
    "f", @(x, p) x - cos(x), "J", @(x, p) 1 + sin(x), ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-2 2], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "root");
xs = fzero(@(x) x - cos(x), v.x0);
inst.claims = [ ...
    claim("root", "Point", @(o) o.U, xs, AbsTol = 1e-9), ...
    claim("eigenvalue", "Point", @(o) o.Eigenvalues, 1 + sin(xs), AbsTol = 1e-8), ...
    claim("unstable", "Point", @(o) o.Stable, false)];
end
```

`tests/+figproof/+inst/fig_9_3_2.m`:

```matlab
function inst = fig_9_3_2(v)
% FIG_9_3_2 Proof instance of figure 9.3.2, from lorenz.ode (T4).
%   INST = figproof.inst.fig_9_3_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The Lorenz field is polynomial, so it is locally Lipschitz and the
%   solution from x0 is unique (T4). Oracle: ode45 at RelTol and AbsTol
%   1e-12 up to the first sample at or after t = 1, where the relative gap
%   must stay below 1e-6.
import figproof.internal.claim
J = @(x, p) [-p(1) p(1) 0; p(2) - x(3) -1 -x(1); x(2) x(1) -p(3)];
inst = struct("figure", "9.3.2", "theorems", "T4", "f", @lorenz, "J", J, ...
    "pbase", [v.sigma; v.r; v.b], "pnames", {["sigma" "r" "b"]}, ...
    "box", [-20 20; -25 25; 0 50], "pbox", [5 15; 5 35; 1 4], ...
    "isMap", false, "claims", [], "move", "end time");
base = inst;
tspan = reshape(v.tspan, 1, []);
inst.claims = [ ...
    claim("end time", "Trajectory", @(o) o.T(end), tspan(2), AbsTol = 1e-12), ...
    claim("ode45 at t = 1", "Trajectory", @(o) odeGap(base, v, o), 1e-6, Kind = "bound")];
end

function f = lorenz(x, p)
f = [p(1)*(x(2) - x(1)); p(2)*x(1) - x(2) - x(1)*x(3); x(1)*x(2) - p(3)*x(3)];
end

function err = odeGap(inst, v, tr)
% The relative gap between the trajectory and ode45 at the first sample at
% or after t = 1.
k = find(tr.T >= 1, 1);
[~, U] = ode45(@(t, u) inst.f(u, inst.pbase), [0 tr.T(k)], reshape(v.x0, [], 1), ...
    odeset(RelTol = 1e-12, AbsTol = 1e-12));
err = norm(tr.X(k, :) - U(end, :))/norm(U(end, :));
fprintf("strogatz-err 9.3.2 %.3g\n", err);
end
```

`tests/+figproof/+inst/fig_6_4_7.m`:

```matlab
function inst = fig_6_4_7(v)
% FIG_6_4_7 Proof instance of figure 6.4.7, from rabbits_sheep.ode (T3, T4).
%   INST = figproof.inst.fig_6_4_7(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria solve x(3 - x - 2y) = 0 and y(2 - x - y) = 0: (0,0),
%   (0,2), (3,0) and (1,1). J = [3 - 2x - 2y, -2x; -y, 2 - x - 2y] has
%   the eigenvalues 3, 2 at (0,0); -1, -2 at (0,2); -3, -1 at (3,0); and
%   -1 +- sqrt(2) at (1,1). So (0,2) and (3,0) are stable, (0,0) and the
%   saddle (1,1) are not (T3). The field is polynomial, so each orbit is
%   unique (T4). Oracle: ode45 at RelTol 1e-12 and AbsTol 1e-14.
%   V.points is 4-by-2 from both sources, one start per row.
import figproof.internal.claim
t = figproof.internal.tol();
f = @(x, p) [x(1)*(3 - x(1) - 2*x(2)); x(2)*(2 - x(1) - x(2))];
J = @(x, p) [3 - 2*x(1) - 2*x(2), -2*x(1); -x(2), 2 - x(1) - 2*x(2)];
inst = struct("figure", "6.4.7", "theorems", {["T3" "T4"]}, "f", f, "J", J, ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [0 3.5; 0 2.5], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "equilibria");
base = inst;
starts = v.points;
T = v.T;
inst.claims = [ ...
    claim("equilibria", "Points", @(o) pointRows(o, "U"), [0 0; 0 2; 3 0; 1 1], ...
        AbsTol = 1e-9), ...
    claim("imaginary parts", "Points", @(o) pointRows(o, "imag"), zeros(4, 2), ...
        AbsTol = 1e-9), ...
    claim("eigenvalues [tol eig]", "Points", @(o) pointRows(o, "real"), ...
        [2 3; -2 -1; -3 -1; -1 - sqrt(2) -1 + sqrt(2)], AbsTol = t.eig), ...
    claim("stability", "Points", @(o) cellfun(@(p) p.Stable, o(:)), ...
        [false; true; true; false]), ...
    claim("markers", "App", @markers, [2 2 2 4]), ...
    claim("starts", "Trajectories", @(o) trajRows(o, "start"), starts, AbsTol = 1e-12), ...
    claim("end time", "Trajectories", @(o) cellfun(@(tr) tr.T(end), o(:)), ...
        T*ones(size(starts, 1), 1), AbsTol = 1e-12), ...
    claim("ends against ode45", "Trajectories", @(o) trajRows(o, "end"), ...
        @(o) odeEnds(base, starts, T), AbsTol = 1e-3)];
end

function r = pointRows(pts, field)
% One row per point of the cell PTS: U', the sorted real parts or the
% imaginary parts of the eigenvalues.
r = zeros(numel(pts), 2);
for k = 1:numel(pts)
    p = pts{k};
    switch field
        case "U"
            r(k, :) = p.U';
        case "real"
            r(k, :) = sort(real(p.Eigenvalues))';
        case "imag"
            r(k, :) = imag(p.Eigenvalues)';
    end
end
end

function n = markers(app)
% Counts of stable and unstable equilibrium markers, nullclines and orbits.
tags = ["pc-equilibrium-stable" "pc-equilibrium-unstable" "pc-nullcline" "pc-trajectory"];
n = arrayfun(@(tag) numel(findall(app.Axes, "Tag", tag)), tags);
end

function r = trajRows(trs, which)
% One row per trajectory of the cell TRS: its first or its last state.
r = zeros(numel(trs), 2);
for k = 1:numel(trs)
    X = trs{k}.X;
    if which == "start"
        r(k, :) = X(1, :);
    else
        r(k, :) = X(end, :);
    end
end
end

function e = odeEnds(inst, starts, T)
% The ode45 state at time T from each row of STARTS.
e = zeros(size(starts));
for k = 1:size(starts, 1)
    [~, U] = ode45(@(t, u) inst.f(u, inst.pbase), [0 T], starts(k, :).', ...
        odeset(RelTol = 1e-12, AbsTol = 1e-14));
    e(k, :) = U(end, :);
end
end
```

`tests/+figproof/+inst/fig_3_4_2.m`:

```matlab
function inst = fig_3_4_2(v)
% FIG_3_4_2 Proof instance of figure 3.4.2, from pitchfork.ode (T5).
%   INST = figproof.inst.fig_3_4_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   f(x, r) = r x - x^3 has f = f_x = 0 only at (0, 0), where f_r = 0,
%   f_xr = 1 and f_xxx = -6: a pitchfork at r = 0. On x = 0 the
%   eigenvalue is r; on x^2 = r it is r - 3x^2 = -2r (T5). OUT.Branches(1)
%   is the trivial branch, the others the two halves of x^2 = r.
import figproof.internal.claim
specials = @figproof.internal.specials;
inst = struct("figure", "3.4.2", "theorems", "T5", ...
    "f", @(x, p) p(1)*x - x^3, "J", @(x, p) p(1) - 3*x^2, ...
    "pbase", v.r0, "pnames", "r", "box", [-1.5 1.5], "pbox", [-1 1.5], ...
    "isMap", false, "claims", [], "move", "BP r");
inst.claims = [ ...
    claim("BP count", "Branches", @(o) numel(o(1).points("BP")), 1), ...
    claim("BP r", "Branches", @(o) specials(o(1), "BP", "P"), 0, AbsTol = 1e-6), ...
    claim("trivial branch x", "Branches", @(o) max(abs(o(1).U)), 1e-10, Kind = "bound"), ...
    claim("trivial eigenvalues", "Branches", @(o) o(1).Eigenvalues, @(o) o(1).Alpha, ...
        AbsTol = 1e-8), ...
    claim("x squared", "Branches", @(o) vertcat(o(2:end).U).^2, ...
        @(o) vertcat(o(2:end).Alpha), AbsTol = 1e-8), ...
    claim("pitchfork eigenvalues", "Branches", @(o) vertcat(o(2:end).Eigenvalues), ...
        @(o) -2*vertcat(o(2:end).Alpha), AbsTol = 1e-8), ...
    claim("both halves", "Branches", ...
        @(o) any(vertcat(o(2:end).U) < -0.9) && any(vertcat(o(2:end).U) > 0.9), true)];
end
```

`tests/+figproof/+inst/fig_3_6_2.m`:

```matlab
function inst = fig_3_6_2(v)
% FIG_3_6_2 Proof instance of figure 3.6.2, from imperfect.ode (T5).
%   INST = figproof.inst.fig_3_6_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   f(x, h, r) = h + r x - x^3. A fold has f = 0 and f_x = r - 3x^2 = 0, so
%   r = 3x^2 and h = -2x^3, and then 27h^2 = 4r^3. At a fixed r0 > 0 the
%   folds are at x = +-sqrt(r0/3), h = -+2(r0/3)^(3/2). On the fold curve
%   f_xx = -6x vanishes only at x = 0, the cusp at (h, r) = (0, 0) (T5).
%   OUT.Branch runs in h at r = r0, OUT.Curve is the fold curve in (h, r).
%   The r range of pbox starts above 0 so that every drawn r has two folds.
import figproof.internal.claim
specials = @figproof.internal.specials;
inst = struct("figure", "3.6.2", "theorems", "T5", ...
    "f", @(x, p) p(1) + p(2)*x - x^3, "J", @(x, p) p(2) - 3*x^2, ...
    "pbase", [v.h0; v.r0], "pnames", {["h" "r"]}, "box", [-2 2], ...
    "pbox", [-1 1; 0.3 2], "isMap", false, "claims", [], "move", "LP h");
inst.claims = [ ...
    claim("LP count", "Branch", @(o) numel(o.points("LP")), 2), ...
    claim("LP h", "Branch", @(o) sort(specials(o, "LP", "P")), ...
        [-1; 1]*2*(v.r0/3)^(3/2), AbsTol = 1e-6), ...
    claim("fold r", "Curve", @(o) o.Alpha(:, 2), @(o) 3*o.U.^2, AbsTol = 1e-8), ...
    claim("fold h", "Curve", @(o) o.Alpha(:, 1), @(o) -2*o.U.^3, AbsTol = 1e-8), ...
    claim("fold relation", "Curve", @(o) 27*o.Alpha(:, 1).^2, @(o) 4*o.Alpha(:, 2).^3, ...
        AbsTol = 1e-8), ...
    claim("CP count", "Curve", @(o) numel(o.points("CP")), 1), ...
    claim("CP origin", "Curve", @(o) specials(o, "CP", "P"), [0 0], AbsTol = 1e-6), ...
    claim("both sides", "Curve", @(o) any(o.U < 0) && any(o.U > 0), true)];
end
```

`tests/+figproof/+inst/fig_8_3_4.m`:

```matlab
function inst = fig_8_3_4(v)
% FIG_8_3_4 Proof instance of figure 8.3.4, from chemical_oscillator.ode (T5).
%   INST = figproof.inst.fig_8_3_4(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibrium is x* = a/5, y* = 1 + x*^2. With u = 1 + x*^2 the
%   Jacobian there has trace (3x*^2 - 5 - b x*)/u and determinant
%   5 b x*/u > 0, so the trace vanishes at b = 3a/5 - 25/a with
%   omega = sqrt(5 b x*/u) (T5). Solving the Hopf curve for a at a given
%   b gives a = (5b + sqrt(25b^2 + 1500))/6, so the curve, run in b over
%   V.curveBounds, ends at those two values of a.
import figproof.internal.claim
specials = @figproof.internal.specials;
inst = struct("figure", "8.3.4", "theorems", "T5", "f", @rhs, "J", @jac, ...
    "pbase", [v.a0; v.b0], "pnames", {["a" "b"]}, "box", [0.05 4; 0 15], ...
    "pbox", [0.5 18; 2 5], "isMap", false, "claims", [], "move", "H b");
xs = v.a0/5;
bH = 3*v.a0/5 - 25/v.a0;
cb = reshape(v.curveBounds, 1, []);
inst.claims = [ ...
    claim("H count", "Branch", @(o) numel(o.points("H")), 1), ...
    claim("H b", "Branch", @(o) specials(o, "H", "P"), bH, AbsTol = 1e-6), ...
    claim("H omega", "Branch", @(o) specials(o, "H", "omega"), ...
        sqrt(5*bH*xs/(1 + xs^2)), AbsTol = 1e-6), ...
    claim("Hopf curve b", "Curves", @(o) curveCol(o, "Alpha", 2), ...
        @(o) 3*curveCol(o, "Alpha", 1)/5 - 25./curveCol(o, "Alpha", 1), AbsTol = 1e-8), ...
    claim("Hopf curve x", "Curves", @(o) curveCol(o, "U", 1), ...
        @(o) curveCol(o, "Alpha", 1)/5, AbsTol = 1e-8), ...
    claim("Hopf curve y", "Curves", @(o) curveCol(o, "U", 2), ...
        @(o) 1 + curveCol(o, "Alpha", 1).^2/25, AbsTol = 1e-8), ...
    claim("curve ends", "Curves", ...
        @(o) [min(curveCol(o, "Alpha", 1)) max(curveCol(o, "Alpha", 1))], ...
        (5*cb + sqrt(25*cb.^2 + 1500))/6, AbsTol = 1e-3)];
end

function f = rhs(x, p)
u = 1 + x(1)^2;
f = [p(1) - x(1) - 4*x(1)*x(2)/u; p(2)*x(1)*(1 - x(2)/u)];
end

function J = jac(x, p)
u = 1 + x(1)^2;
J = [-1 - 4*x(2)*(1 - x(1)^2)/u^2, -4*x(1)/u; ...
    p(2) - p(2)*x(2)*(1 - x(1)^2)/u^2, -p(2)*x(1)/u];
end

function c = curveCol(curves, field, j)
% Column J of FIELD ("Alpha" or "U") over all the curves, stacked.
a = vertcat(curves.(field));
c = a(:, j);
end
```

`tests/+figproof/+inst/fig_9_5_1.m`:

```matlab
function inst = fig_9_5_1(v)
% FIG_9_5_1 Proof instance of figure 9.5.1, from lorenz.ode (T5, T6).
%   INST = figproof.inst.fig_9_5_1(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria C+- = (+-s, +-s, r - 1), s = sqrt(b(r - 1)), have a
%   pair of eigenvalues +-i omega at r_H = sigma(sigma + b + 3)/(sigma - b - 1)
%   with omega^2 = b(sigma + r_H) (T5): at the book values 470/19 and
%   1760/19. The LC branch from that point starts with period near
%   2 pi/omega, and a cycle of the branch below r_H - 1 must close under
%   ode45 (T6).
import figproof.internal.claim
specials = @figproof.internal.specials;
J = @(x, p) [-p(1) p(1) 0; p(2) - x(3) -1 -x(1); x(2) x(1) -p(3)];
inst = struct("figure", "9.5.1", "theorems", {["T5" "T6"]}, "f", @lorenz, "J", J, ...
    "pbase", [v.sigma; v.r0; v.b], "pnames", {["sigma" "r" "b"]}, ...
    "box", [-20 20; -25 25; 0 50], "pbox", [5 15; 5 35; 1 4], ...
    "isMap", false, "claims", [], "move", "H r");
base = inst;
rH = v.sigma*(v.sigma + v.b + 3)/(v.sigma - v.b - 1);
omega = sqrt(v.b*(v.sigma + rH));
inst.claims = [ ...
    claim("H count", "Branch", @(o) numel(o.points("H")), 1), ...
    claim("H r", "Branch", @(o) specials(o, "H", "P"), rH, AbsTol = 1e-6), ...
    claim("H omega", "Branch", @(o) specials(o, "H", "omega"), omega, AbsTol = 1e-6), ...
    claim("first period", "Cycles", @(o) o.Period(1), 2*pi/omega, RelTol = 1e-3), ...
    claim("below rH - 1", "Cycles", @(o) any(o.Alpha < rH - 1), true), ...
    claim("closure and midpoint", "Cycles", @(o) closureGap(base, o, rH), 1e-5, ...
        Kind = "bound")];
end

function f = lorenz(x, p)
f = [p(1)*(x(2) - x(1)); p(2)*x(1) - x(2) - x(1)*x(3); x(1)*x(2) - p(3)*x(3)];
end

function g = closureGap(inst, lc, rH)
% The larger of the closure and midpoint gaps of the first cycle below
% rH - 1. It prints the info line of the old check.
fprintf("strogatz-info 9.5.1 lowest r %.6g, largest period %.6g\n", ...
    min(lc.Alpha), max(lc.Period));
i = find(lc.Alpha < rH - 1, 1);
g = max(figproof.internal.cycleClosure(inst, lc, i));
end
```

`tests/+figproof/+inst/fig_8_4_3.m`:

```matlab
function inst = fig_8_4_3(v)
% FIG_8_4_3 Proof instance of figure 8.4.3, from homoclinic.ode (T5, T6).
%   INST = figproof.inst.fig_8_4_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria are (0, 0), a saddle (det J = -1), and (1, 0), where
%   J = [0 1; -1, mu + c] has trace mu + c and determinant 1: a Hopf point
%   at mu = -c with omega = 1 (T5). The cycles from it grow until they
%   meet the saddle at the homoclinic mu_c. Oracle for mu_c: fzero on the
%   ode45 manifold-splitting distance in V.bracket, at row 1 and the last
%   row whose mu is inside the bracket (T6).
import figproof.internal.claim
specials = @figproof.internal.specials;
homRows = @figproof.internal.homRows;
homOracle = @figproof.internal.homOracle;
f = @(x, p) [x(2); p(1)*x(2) + x(1) - x(1)^2 + p(2)*x(1)*x(2)];
J = @(x, p) [0 1; 1 - 2*x(1) + p(2)*x(2), p(1) + p(2)*x(1)];
inst = struct("figure", "8.4.3", "theorems", {["T5" "T6"]}, "f", f, "J", J, ...
    "pbase", [v.mu0; v.c], "pnames", {["mu" "c"]}, "box", [-1 2; -1.5 1.5], ...
    "pbox", [-1.5 -0.5; 0.5 1.5], "isMap", false, "claims", [], "move", "H mu");
inst.claims = [ ...
    claim("H count", "Branch", @(o) numel(o.points("H")), 1), ...
    claim("H mu", "Branch", @(o) specials(o, "H", "P"), -v.c, AbsTol = 1e-6), ...
    claim("H omega", "Branch", @(o) specials(o, "H", "omega"), 1, AbsTol = 1e-6), ...
    claim("c at start", "Homoclinic", @(o) o.Alpha(1, 2), v.c, AbsTol = 1e-8), ...
    claim("mu against the oracle", "Homoclinic", @(o) o.Alpha(homRows(o, v), 1), ...
        @(o) homOracle(o, v), AbsTol = 1e-4)];
end
```

`tests/+figproof/+inst/fig_10_1_3.m`:

```matlab
function inst = fig_10_1_3(v)
% FIG_10_1_3 Proof instance of figure 10.1.3, from cosine_map.ode (T7).
%   INST = figproof.inst.fig_10_1_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   x(n+1) = cos x(n). Each iterate of OUT.Trajectory must be cos of the one
%   before. The fixed point solves x = cos x (oracle: fzero from V.guess)
%   and its multiplier is f'(x*) = -sin x*, of modulus below 1, so the
%   point is stable (T7). The cobweb claim draws the same orbit with
%   phasecont.cobweb on a hidden axes and checks the orbit and its four
%   tagged parts.
import figproof.internal.claim
hidden = @figproof.internal.hidden;
t = figproof.internal.tol();
xs = fzero(@(x) x - cos(x), v.guess);
inst = struct("figure", "10.1.3", "theorems", "T7", ...
    "f", @(x, p) cos(x), "J", @(x, p) -sin(x), ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-1.5 1.5], ...
    "pbox", zeros(0, 2), "isMap", true, "claims", [], "move", "fixed point");
inst.claims = [ ...
    claim("iterate count", "Trajectory", @(o) numel(o.X(:, 1)), v.N + 1), ...
    claim("iterates [tol iterate]", "Trajectory", @(o) o.X(2:end, 1), ...
        @(o) cos(o.X(1:end-1, 1)), RelTol = t.iterate), ...
    claim("cobweb", "Trajectory", @(o) hidden(@(ax) cobwebOn(ax, o, v)), true(1, 5)), ...
    claim("fixed point", "Point", @(o) o.U, xs, AbsTol = 1e-12), ...
    claim("multiplier", "Point", @(o) o.Eigenvalues, -sin(xs), AbsTol = 1e-12)];
end

function r = cobwebOn(ax, tr, v)
% Draw the cobweb of the figure on AX and report, as a logical row, whether
% its orbit equals TR.X and whether each of the four tags is present.
m = strogatzModel("cosine_map.ode");
[~, tc] = phasecont.cobweb(m, v.x0, v.N, Parent = ax);
tags = ["pc-cobweb-graph" "pc-cobweb-diagonal" "pc-cobweb" "pc-start"];
r = [isequal(tc.X, tr.X), arrayfun(@(tag) ~isempty(findall(ax, "Tag", tag)), tags)];
end
```

`tests/+figproof/+inst/fig_10_3_4.m`:

```matlab
function inst = fig_10_3_4(v)
% FIG_10_3_4 Proof instance of figure 10.3.4, from logistic_map.ode (T7).
%   INST = figproof.inst.fig_10_3_4(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   f(x) = r x (1 - x) has the fixed points 0 and x* = 1 - 1/r, with
%   multipliers r and 2 - r. They cross at r = 1 (transcritical, BP), and
%   2 - r = -1 at r = 3 (period doubling at x* = 2/3). The 2-cycle born at
%   r = 3 has multiplier 4 + 2r - r^2, which is -1 at r = 1 + sqrt(6) (T7).
%   OUT.Transcritical(2) is the x* branch after the switch at BP1, and
%   OUT.Doubling(2) the 2-cycle branch after the switch at PD1.
import figproof.internal.claim
specials = @figproof.internal.specials;
bounds = reshape(v.bounds, 1, []);
inst = struct("figure", "10.3.4", "theorems", "T7", ...
    "f", @(x, p) p(1)*x*(1 - x), "J", @(x, p) p(1)*(1 - 2*x), ...
    "pbase", v.r0, "pnames", "r", "box", [0 1], "pbox", [0.3 3.6], ...
    "isMap", true, "claims", [], "move", "PD r");
inst.claims = [ ...
    claim("BP count", "Transcritical", @(o) numel(o(1).points("BP")), 1), ...
    claim("BP r", "Transcritical", @(o) specials(o(1), "BP", "P"), 1, AbsTol = 1e-6), ...
    claim("x* branch", "Transcritical", @(o) o(2).U, @(o) 1 - 1./o(2).Alpha, ...
        AbsTol = 1e-9), ...
    claim("x* multiplier", "Transcritical", @(o) o(2).Eigenvalues, ...
        @(o) 2 - o(2).Alpha, AbsTol = 1e-8), ...
    claim("reaches r", "Transcritical", @(o) max(o(2).Alpha) > bounds(2) - 0.1, true), ...
    claim("PD count", "Doubling", @(o) numel(o(1).points("PD")), 1), ...
    claim("PD r", "Doubling", @(o) specials(o(1), "PD", "P"), 3, AbsTol = 1e-6), ...
    claim("PD x", "Doubling", @(o) specials(o(1), "PD", "U"), 2/3, AbsTol = 1e-6), ...
    claim("fixed branch", "Doubling", @(o) o(1).U, @(o) 1 - 1./o(1).Alpha, ...
        AbsTol = 1e-9), ...
    claim("iterate", "Doubling", @(o) o(2).Iterate, 2), ...
    claim("2-cycle closure", "Doubling", @(o) twoCycle(o(2)), @(o) o(2).U, ...
        AbsTol = 1e-9), ...
    claim("PD2 count", "Doubling", @(o) numel(o(2).points("PD")), 1), ...
    claim("PD2 r", "Doubling", @(o) specials(o(2), "PD", "P"), 1 + sqrt(6), ...
        AbsTol = 1e-6)];
end

function x2 = twoCycle(br)
% Two steps of the map from each row of the 2-cycle branch BR.
r = br.Alpha;
x1 = r.*br.U.*(1 - br.U);
x2 = r.*x1.*(1 - x1);
end
```

`tests/+figproof/+inst/fig_12_2_2.m`:

```matlab
function inst = fig_12_2_2(v)
% FIG_12_2_2 Proof instance of figure 12.2.2, from henon_map.ode (T7).
%   INST = figproof.inst.fig_12_2_2(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   One step of the Henon map (x, y) -> (1 - a x^2 + y, b x) applied to the
%   V.n-by-V.n start grid over V.box must equal OUT.Result.Final. The grid
%   is rebuilt from V the way the figure script builds it, so the claim does
%   not read OUT.Start.
import figproof.internal.claim
t = figproof.internal.tol();
box = reshape(v.box, 1, []);
[X, Y] = meshgrid(linspace(box(1), box(2), v.n), linspace(box(3), box(4), v.n));
X0 = [X(:)'; Y(:)'];
F = [1 - v.a*X0(1, :).^2 + X0(2, :); v.b*X0(1, :)];
inst = struct("figure", "12.2.2", "theorems", "T7", ...
    "f", @(x, p) [1 - p(1)*x(1)^2 + x(2); p(2)*x(1)], ...
    "J", @(x, p) [-2*p(1)*x(1) 1; p(2) 0], ...
    "pbase", [v.a; v.b], "pnames", {["a" "b"]}, "box", reshape(box, 2, []).', ...
    "pbox", [0.5 1.5; 0.1 0.5], "isMap", true, "claims", [], ...
    "move", "image [tol image]");
inst.claims = [ ...
    claim("final size", "Result", @(o) size(o.Final), [2 v.n^2]), ...
    claim("image [tol image]", "Result", @(o) o.Final, F, AbsTol = t.image)];
end
```

`tests/+figproof/+inst/fig_5_2_8.m`:

```matlab
function inst = fig_5_2_8(v)
% FIG_5_2_8 Proof instance of figure 5.2.8, from damped_oscillator.ode (T2).
%   INST = figproof.inst.fig_5_2_8(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   x' = y, y' = -k x - c y has J = [0 1; -k -c], so T = -c and D = k (T2).
%   With s = 2 sqrt(k), T^2 - 4D = c^2 - s^2: c < -s unstable node,
%   -s < c < 0 unstable spiral, 0 < c < s stable spiral, c > s stable node.
%   Rows in linearType's skip band around c = -s, 0, s (under 7.5e-7 at
%   k = 1, inside the old 1e-6) are not checked for type; the book call
%   passes AllowSkip = true (ruling 30). tdplot must draw one path at
%   (T, D), one parabola D = T^2/4 and two axis lines.
import figproof.internal.claim
hidden = @figproof.internal.hidden;
inst = struct("figure", "5.2.8", "theorems", "T2", ...
    "f", @(x, p) [x(2); -p(1)*x(1) - p(2)*x(2)], "J", @(x, p) [0 1; -p(1) -p(2)], ...
    "pbase", [v.k; v.c0], "pnames", {["k" "c"]}, "box", [-2 2; -2 2], ...
    "pbox", [0.1 10; -6 6], "isMap", false, "claims", [], "move", "T");
inst.claims = [ ...
    claim("T", "Branch", @(o) classifyColumn(o, "T"), @(o) -classifyColumn(o, "Alpha"), ...
        AbsTol = 1e-8), ...
    claim("D", "Branch", @(o) classifyColumn(o, "D"), ...
        @(o) v.k*ones(size(classifyColumn(o, "Alpha"))), AbsTol = 1e-8), ...
    claim("types by region", "Branch", @(o) typesByRegion(o, v.k), true(1, 8)), ...
    claim("tdplot", "Branch", @(o) hidden(@(ax) tdOn(ax, o)), [1 1 2 0 0 0], ...
        AbsTol = 1e-12)];
end

function c = classifyColumn(br, name)
tbl = br.classify();
c = tbl.(name);
end

function ok = typesByRegion(br, k)
% For each of the four regions of c, whether it holds a row (odd entries)
% and whether every row in it has the expected type (even entries).
tbl = br.classify();
c = tbl.Alpha;
type = string(tbl.Type);
s = 2*sqrt(k);
region = {c < -s - 1e-6, abs(c + s/2) < s/2 - 1e-6, abs(c - s/2) < s/2 - 1e-6, ...
    c > s + 1e-6};
names = ["unstable node" "unstable spiral" "stable spiral" "stable node"];
ok = false(1, 8);
for j = 1:4
    ok(2*j - 1) = any(region{j});
    ok(2*j) = all(type(region{j}) == names(j));
end
end

function r = tdOn(ax, br)
% Draw tdplot on AX. R = [paths parabolas axes dT dD dP]: the counts of the
% three tags, then the largest gaps of the path from (T, D) and of the
% parabola from D = T^2/4. A gap is NaN when its count is not 1.
br.tdplot(Parent = ax);
tbl = br.classify();
path = findall(ax, "Tag", "pc-td-path");
parabola = findall(ax, "Tag", "pc-td-parabola");
r = [numel(path) numel(parabola) numel(findall(ax, "Tag", "pc-td-axis")) NaN NaN NaN];
if isscalar(path)
    r(4) = max(abs(path.XData(:) - tbl.T));
    r(5) = max(abs(path.YData(:) - tbl.D));
end
if isscalar(parabola)
    r(6) = max(abs(parabola.YData - parabola.XData.^2/4));
end
end
```

- [ ] **Step 4: Run the tie on all twelve instances and freeze `tieF` and `tieJ`**

Restage, then run the class into a log:

```bash
cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"
cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log
```

`everyInstanceTiesToItsModel` may still fail here, but only on a `tie f [tol tieF]` or `tie J [tol tieJ]` bound. Any other failure (an error inside an instance, a wrong figure name, a count other than 12) is a bug in Step 3: fix the instance and rerun before going on.

Take the worst gaps of the twelve figures from the `figproof-tie` lines. The unit tests of Task 2 print tie lines under figures `0.0.x`, and one of them is wrong on purpose, so they are left out. The `at <x p>` part is a `mat2str` row with spaces, so the J gap is found as the field after `J`:

```bash
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figproof.log | /usr/bin/grep -E '^figproof-tie ' | awk '$2 !~ /^0\.0\./ {f = $4 + 0; for (i = 5; i <= NF; i++) if ($i == "J") j = $(i+1) + 0; if (f > wf) {wf = f; ff = $2} if (j > wj) {wj = j; fj = $2}} END {printf "tieF worst %.3g at %s\ntieJ worst %.3g at %s\n", wf, ff, wj, fj}'
```

Apply the freeze rule of the spec to each value:

- If the worst gap is under the starting value (`1e-13` for `tieF`, `1e-7` for `tieJ`), the starting value stays.
- If not, the value becomes the smallest power of ten at or above 10 times the worst gap.
- Stop and ask (the advisor answers for the owner) if the rule gives `tieF` of `1e-7` or more or `tieJ` of `1e-4` or more. At those values the wrong-f and wrong-J cases of `tieRhsPassesAndCatchesAWrongF` would pass, so the tie would no longer catch a wrong equation.

Edit the two lines of `tests/+figproof/+internal/tol.m` so each comment records the worst gap, its figure, the margin (tolerance over worst gap) and the date. Fill in the measured numbers; keep the layout:

```matlab
t.tieF = <value>;   % Frozen 2026-11-29: worst <gap> (<figure>), margin <m>.
t.tieJ = <value>;   % Frozen 2026-11-29: worst <gap> (<figure>), margin <m>.
```

If a value changed from its start, add one sentence to its comment that says why the start was too tight (for example, which term of `f` dominates the rounding).

- [ ] **Step 5: Rerun the class**

```bash
cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log
```

Expected: `passed 19 failed 0 incomplete 0`. If the engine does not load, the three tie tests are Incomplete and the line reads `passed 16 failed 0 incomplete 3`; restage and run again until it reads 19 passed.

- [ ] **Step 6: Record the cold "before" time of the figure class**

`StrogatzFigureTest` is unchanged so far, so this is the time the migration in Tasks 4 to 6 is measured against. Run the cold timing command from Commands in a fresh MATLAB with nothing else running on the machine, and keep the log:

```bash
cd <worktree> && \
scripts/matlab-win "results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/cold-before.log
```

Expected: 28 tests, 27 passed, 0 failed, 1 incomplete (the 6.4.7 app row with Plot = true, skipped by design, as in slice 0). Write the `total` line into the Task 3 report; Task 9 copies it into STATUS next to the "after" time.

- [ ] **Step 7: Run the four checks**

```bash
cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check
```

Expected: no Rust file changed, so the totals equal the baseline: 2995 passed, 0 failed, 26 ignored, and `cargo deny` prints `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 8: Commit**

```bash
cd <worktree> && git add tests/FigproofTest.m tests/+figproof
cd <worktree> && git -c user.name=Nubayat commit -m "Add the twelve figure instances and freeze the tie tolerances"
```

Do not push. The push rule in Global Constraints applies.

---

### Task 4: Verifiers T1 to T4 and the first four migrations

**Files:**
- Create: `tests/+figproof/equilibrium1d.m`, `tests/+figproof/linearType.m`, `tests/+figproof/equilibria.m`, `tests/+figproof/trajectory.m`, `tests/+figproof/+internal/eigGap.m`, `tests/+figproof/+internal/fixedParams.m`
- Modify: `tests/StrogatzFigureTest.m`: the harness line `testCase.("check_" + string(Row.script))(out);` (line 106 before this task), the bodies of `check_fig_2_2_6`, `check_fig_9_3_2`, `check_fig_6_4_7` and `check_fig_5_2_8` (lines 216, 228, 245 and 493), the signatures of the other eight check methods, and the local function `cdJacobian` (lines 529-543), which this task deletes
- Modify: `tests/FigproofTest.m`: eight tests after `everyInstanceTiesToItsModel`, and seven local helpers after `setClaim`
- Modify: `books/strogatz/PROOFS.md`: mapping rows only (ruling 28)

**Interfaces:**
- Consumes (Task 2): `figproof.claims(tc, inst, obj, group, Only = labels)`, `figproof.internal.check(tc, actual, expected, AbsTol =, RelTol =, Label =)`, `figproof.internal.bound(tc, value, limit, Label =)`, `figproof.internal.tol()` (fields `f`, `test`, `eig`), `figproof.internal.rowParams(inst, free, alpha)`, `figproof.internal.validateInstance(inst)`, `figproof.internal.moveClaim(inst, label)`, `figproof.internal.RecordingCase` (property `Failures`), `figproof.tieRhs(tc, inst, model)`. From Task 3: `figproof.inst.fig_2_2_6`, `fig_9_3_2`, `fig_6_4_7` and `fig_5_2_8`, each taking `out.Values`. From the toolbox: `Point.classify()` (a struct with `T`, `D`, `Type`), `Branch.classify()` (a table with `Alpha`, `T`, `D`, `Type`), `Branch.FreeIndex`, `Branch.Specials` (a column of `phasecont.Point`), `Trajectory.T`, `Trajectory.X`, `Trajectory.P`.
- Produces: the verifiers `figproof.equilibrium1d`, `figproof.linearType`, `figproof.equilibria` and `figproof.trajectory`, each `(tc, inst, obj, Group = "")`. With a nonempty `Group` the verifier ends by calling `figproof.claims(tc, inst, obj, Group)`; `trajectory` requires a group that holds a claim whose label contains `ode45`. `figproof.internal.eigGap(a, b)` returns a double. `figproof.internal.fixedParams(tc, inst, obj, Label = "")` records one pass or fail. The harness contract: every `check_<script>` method returns `inst`, or `[]` while it is not migrated, and the harness runs the moved-claim probe on every nonempty `inst`.

- [ ] **Step 1: Write the failing tests**

In `tests/FigproofTest.m`, insert these eight methods inside `methods (Test)`, after the `end` of `everyInstanceTiesToItsModel`. None of them needs the engine.

```matlab
        function eigGapPairsUpToOrder(testCase)
            g = @figproof.internal.eigGap;
            testCase.verifyEqual(g([1; 2], [2; 1]), 0);
            testCase.verifyEqual(g([1; 2], [1; 3]), 1);
            testCase.verifyEqual(g([1; 2], [1; 2; 3]), Inf);
            testCase.verifyEqual(g([], []), Inf);
            testCase.verifyTrue(isnan(g([1; NaN], [1; 2])));
            testCase.verifyEqual(g([1i; -1i], [-1i; 1i]), 0);
        end

        function fixedParamsCatchesADriftedParameter(testCase)
            inst = dampedInstance();
            rec = figproof.internal.RecordingCase;
            figproof.internal.fixedParams(rec, inst, dampedBranch(), Label = "branch");
            figproof.internal.fixedParams(rec, inst, dampedPoint(), Label = "point");
            testCase.verifyEmpty(rec.Failures);
            bad = {setField(dampedBranch(), "Specials", struct("P", {[1.2; -1]})), ...
                setField(dampedBranch(), "P", 1), ...
                setField(dampedBranch(), "P", zeros(0, 1)), ...
                setField(dampedPoint(), "P", [1; -2.9])};
            for k = 1:numel(bad)
                rec = figproof.internal.RecordingCase;
                figproof.internal.fixedParams(rec, inst, bad{k}, Label = "bad " + k);
                testCase.verifyNumElements(rec.Failures, 1, "bad case " + k);
            end
        end

        function equilibrium1dPassesAndCatchesAWrongPoint(testCase)
            inst = FigproofTest.toy();
            good = struct("U", 1, "P", 1, "Eigenvalues", -2, "Stable", true);
            rec = figproof.internal.RecordingCase;
            figproof.equilibrium1d(rec, inst, good, Group = "Point");
            testCase.verifyEmpty(rec.Failures);
            cases = {setField(good, "U", 1.1), "0.0.1 T1 f = 0"; ...
                setField(good, "Stable", false), "T1 stability"; ...
                setField(good, "Eigenvalues", 2), "T1 eigenvalue [tol eig]"; ...
                setField(good, "P", 1.5), "T1 parameters"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.equilibrium1d(rec, inst, cases{k, 1});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
        end

        function linearTypePassesAndCatchesAWrongType(testCase)
            inst = dampedInstance();
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, inst, dampedBranch(), Group = "Branch");
            figproof.linearType(rec, inst, dampedPoint());
            testCase.verifyEmpty(rec.Failures);
            br = dampedBranch();
            tbl = br.classify();
            tbl.Type(2) = "stable spiral";
            wrongType = setField(br, "classify", @() tbl);
            tbl = br.classify();
            tbl.T(1) = 0;
            wrongT = setField(br, "classify", @() tbl);
            wrongEig = br;
            wrongEig.Eigenvalues(3, :) = [0 0];
            cases = {wrongType, "T2 type"; wrongT, "T2 T and D"; ...
                wrongEig, "T2 eigenvalues"; setField(br, "P", [1.1; -3]), "T2 parameters"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.linearType(rec, inst, cases{k, 1});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
            % A row at c = 2 has tau^2 - 4 Delta = 0, so it lies in the skip band:
            % a FAIL by default, allowed with AllowSkip = true (ruling 30).
            edge = dampedBranch();
            tbl = edge.classify();
            tbl = [tbl; table(2, -2, 1, "stable spiral", VariableNames = tbl.Properties.VariableNames)];
            edge.Alpha = tbl.Alpha; edge.U = zeros(5, 2);
            edge.Eigenvalues = [edge.Eigenvalues; eig([0 1; -1 -2]).'];
            edge.classify = @() tbl;
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, inst, edge);
            testCase.verifyTrue(any(contains(rec.Failures, "T2 type")), "skip without AllowSkip");
            rec = figproof.internal.RecordingCase;
            figproof.linearType(rec, inst, edge, AllowSkip = true);
            testCase.verifyEmpty(rec.Failures);
        end

        function equilibriaPassesAndCatchesAWrongPoint(testCase)
            inst = logisticInstance();
            rec = figproof.internal.RecordingCase;
            figproof.equilibria(rec, inst, twoPoints(), Group = "Points");
            testCase.verifyEmpty(rec.Failures);
            flipped = twoPoints(); flipped{1}.Stable = true;
            moved = twoPoints(); moved{2}.U = [1.1; 0];
            wrongEig = twoPoints(); wrongEig{2}.Eigenvalues = [-1; -2];
            drifted = twoPoints(); drifted{1}.P = 0;
            cases = {flipped, "T3 stability"; moved, "T3 f = 0"; ...
                wrongEig, "T3 eigenvalues"; drifted, "T3 parameters 1"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.equilibria(rec, inst, cases{k, 1});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
        end

        function trajectoryPassesAndCatchesABadForm(testCase)
            inst = decayInstance();
            rec = figproof.internal.RecordingCase;
            figproof.trajectory(rec, inst, decayTrajectory(), Group = "Trajectory");
            testCase.verifyEmpty(rec.Failures);
            tied = decayTrajectory(); tied.T(3) = tied.T(2);
            gap = decayTrajectory(); gap.X(5) = NaN;
            wide = decayTrajectory(); wide.X = [wide.X wide.X];
            drifted = decayTrajectory(); drifted.P = 1.5;
            cases = {tied, "T4 time increases"; gap, "T4 finite"; ...
                wide, "T4 state size"; drifted, "T4 parameters 1"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.trajectory(rec, inst, cases{k, 1}, Group = "Trajectory");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
        end

        function trajectoryNeedsAnOde45Claim(testCase)
            rec = figproof.internal.RecordingCase;
            renamed = setClaim(decayInstance(), 1, "Label", "decay end");
            renamed.move = "decay end";
            testCase.verifyError(@() figproof.trajectory(rec, renamed, decayTrajectory(), ...
                Group = "Trajectory"), "figproof:badInstance");
            testCase.verifyError(@() figproof.trajectory(rec, decayInstance(), ...
                decayTrajectory()), "figproof:badInstance");
            testCase.verifyEmpty(rec.Failures);
        end

        function flowVerifiersRefuseAMap(testCase)
            inst = FigproofTest.toy();
            inst.isMap = true;
            rec = figproof.internal.RecordingCase;
            verifiers = {@figproof.equilibrium1d, @figproof.linearType, ...
                @figproof.equilibria, @figproof.trajectory};
            for k = 1:numel(verifiers)
                v = verifiers{k};
                testCase.verifyError(@() v(rec, inst, struct()), "figproof:badInstance", ...
                    func2str(v));
            end
        end
```

Append these local functions at the end of the file, after `setClaim` (ruling 33; `toy()` stays a Static method). They build mimic objects as structs, so the tests need no engine: a verifier reads only properties and calls `classify()`, which a struct field holding a function handle answers.

```matlab

function inst = dampedInstance()
% x' = y, y' = -k x - c y at k = 1, with c free (index 2) from c = -3.
import figproof.internal.claim
inst = struct("figure", "0.0.5", "theorems", "T2", ...
    "f", @(x, p) [x(2); -p(1)*x(1) - p(2)*x(2)], "J", @(x, p) [0 1; -p(1) -p(2)], ...
    "pbase", [1; -3], "pnames", {["k" "c"]}, "box", [-2 2; -2 2], ...
    "pbox", [0.5 2; -6 6], "isMap", false, "claims", [], "move", "rows");
inst.claims = claim("rows", "Branch", @(o) size(o.U, 1), 4, AbsTol = 0.5);
end

function br = dampedBranch()
% A mimic of an EP branch of dampedInstance at c = -3, -1, 1 and 3, one row
% per type region.
c = [-3; -1; 1; 3];
Type = ["unstable node"; "unstable spiral"; "stable spiral"; "stable node"];
tbl = table(c, -c, ones(4, 1), Type, VariableNames = ["Alpha" "T" "D" "Type"]);
ev = zeros(4, 2);
for i = 1:4
    ev(i, :) = eig([0 1; -1 -c(i)]).';
end
br = struct("Alpha", c, "FreeIndex", 2, "P", [1; -3], ...
    "Specials", struct("P", {[1; 0]}), "U", zeros(4, 2), "Eigenvalues", ev, ...
    "classify", @() tbl);
end

function pt = dampedPoint()
% A mimic of the equilibrium of dampedInstance at its pbase: an unstable node.
pt = struct("U", [0; 0], "P", [1; -3], "Eigenvalues", eig([0 1; -1 3]), ...
    "classify", @() struct("T", 3, "D", 1, "Type", "unstable node"));
end

function inst = decayInstance()
% x' = -p x at p = 1 from x(0) = 1, so x(1) = exp(-1).
import figproof.internal.claim
inst = struct("figure", "0.0.7", "theorems", "T4", "f", @(x, p) -p(1)*x, ...
    "J", @(x, p) -p(1), "pbase", 1, "pnames", "p", "box", [-2 2], ...
    "pbox", [0.5 2], "isMap", false, "claims", [], "move", "ode45 end");
inst.claims = claim("ode45 end", "Trajectory", @(o) o.X(end), exp(-1), AbsTol = 1e-12);
end

function tr = decayTrajectory()
% A mimic of the exact solution of decayInstance on [0 1].
T = linspace(0, 1, 11).';
tr = struct("T", T, "X", exp(-T), "P", 1);
end

function inst = logisticInstance()
% x' = x (1 - x), y' = -y, with no parameters: a saddle at (0, 0) and a
% stable node at (1, 0).
import figproof.internal.claim
inst = struct("figure", "0.0.6", "theorems", "T3", ...
    "f", @(x, p) [x(1).*(1 - x(1)); -x(2)], "J", @(x, p) [1 - 2*x(1) 0; 0 -1], ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [-1 2; -1 1], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Points", @(o) numel(o), 2, AbsTol = 0.5);
end

function pts = twoPoints()
% Mimics of the two equilibria of logisticInstance, as a cell like 6.4.7's.
pts = {struct("U", [0; 0], "P", zeros(0, 1), "Eigenvalues", [1; -1], "Stable", false), ...
    struct("U", [1; 0], "P", zeros(0, 1), "Eigenvalues", [-1; -1], "Stable", true)};
end
```

- [ ] **Step 2: Run the test class and see the new tests fail**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 19 failed 8` and `incomplete` from 0 to 8. A test that errors outside `verifyError` counts as both failed and incomplete (ruling 37). The eight new tests fail with `Undefined function` or `Unable to resolve the name` errors for the files Step 3 creates.

- [ ] **Step 3: Write the helpers and the verifiers**

Create `tests/+figproof/+internal/eigGap.m`:

```matlab
function g = eigGap(a, b)
% EIGGAP Distance between two eigenvalue lists up to order.
%   G = figproof.internal.eigGap(A, B) is the minimum over the orderings of
%   A of the largest |A(perm) - B|. Different lengths or an empty list give
%   Inf; a NaN gives NaN, which bound fails. Used for n <= 3.
a = a(:); b = b(:);
if numel(a) ~= numel(b) || isempty(a)
    g = Inf; return
end
P = perms(1:numel(a));
g = min(max(abs(a(P) - b.'), [], 2, "includenan"), [], 1, "includenan");
end
```

Create `tests/+figproof/+internal/fixedParams.m`:

```matlab
function fixedParams(tc, inst, obj, options)
% FIXEDPARAMS Check that the parameters OBJ ran at equal pbase off the free indices.
%   figproof.internal.fixedParams(TC, INST, OBJ, Label = L) compares OBJ.P
%   with INST.pbase by isequal. For an object with FreeIndex (a branch) it
%   compares the entries off FreeIndex, on OBJ.P and on the P of each of
%   its Specials; otherwise it compares every entry. A P of the wrong
%   length fails. tieRhs has already forced INST.pnames to equal the model's
%   parameter names in order, so the comparison is by position (ruling 27).
arguments
    tc
    inst (1,1) struct
    obj
    options.Label (1,1) string = ""
end
np = numel(inst.pbase);
pb = inst.pbase(:);
if isprop(obj, "FreeIndex") || (isstruct(obj) && isfield(obj, "FreeIndex"))
    other = setdiff(1:np, obj.FreeIndex);
    ps = [{obj.P}, arrayfun(@(s) s.P, reshape(obj.Specials, 1, []), UniformOutput = false)];
else
    other = 1:np;
    ps = {obj.P};
end
ok = true;
for k = 1:numel(ps)
    p = ps{k}(:);
    ok = ok && numel(p) == np && isequal(p(other), pb(other));
end
word = "FAIL"; if ok, word = "pass"; end
fprintf("figproof-params %s %s\n", options.Label, word);
tc.verifyTrue(ok, options.Label + ": the fixed parameters differ from pbase");
end
```

Create `tests/+figproof/equilibrium1d.m`:

```matlab
function equilibrium1d(tc, inst, pt, options)
% EQUILIBRIUM1D Verify T1 on an equilibrium of a 1D flow.
%   figproof.equilibrium1d(TC, INST, PT, Group = G) checks at x = PT.U and
%   INST.pbase that f(x) = 0, that f'(x) is nonzero, that PT.Stable is
%   f'(x) < 0 and that PT.Eigenvalues is f'(x). With a nonempty G it then
%   runs the claims of group G on PT.
arguments
    tc
    inst (1,1) struct
    pt
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap || size(inst.box, 1) ~= 1
    error("figproof:badInstance", "Figure %s: equilibrium1d needs a 1D flow.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T1 ";
figproof.internal.fixedParams(tc, inst, pt, Label = name + "parameters");
x = pt.U;
J = inst.J(x, inst.pbase);
figproof.internal.bound(tc, abs(inst.f(x, inst.pbase)), t.f, Label = name + "f = 0 [tol f]");
figproof.internal.check(tc, abs(J) > t.test, true, Label = name + "f' nonzero [tol test]");
figproof.internal.check(tc, logical(pt.Stable), J < 0, Label = name + "stability");
figproof.internal.bound(tc, figproof.internal.eigGap(pt.Eigenvalues, J), t.eig, ...
    Label = name + "eigenvalue [tol eig]");
if options.Group ~= ""
    figproof.claims(tc, inst, pt, options.Group);
end
end
```

Create `tests/+figproof/linearType.m`:

```matlab
function linearType(tc, inst, obj, options)
% LINEARTYPE Verify T2: the type of each equilibrium of a 2D flow from tau and Delta.
%   figproof.linearType(TC, INST, OBJ, Group = G) takes an EP branch or a
%   Point. On each row it evaluates J at the row's state and parameters and
%   checks f = 0, the eigenvalues against eig(J), classify's T and D against
%   trace(J) and det(J), and classify's type against the T2 rule: Delta < 0
%   saddle; else stable when tau < 0, unstable when tau > 0, and a node when
%   tau^2 - 4 Delta > 0, a spiral when it is < 0. Rows within a fixed band
%   of 5e-7 of a type boundary (Delta and tau^2 - 4 Delta relative to the
%   squared Frobenius norm s2 of J, tau relative to sqrt(s2)) are not
%   checked for type and are counted on a figproof-skip line. The band holds
%   classify's own band (1e-9), so a mismatch can only cause a false fail.
%   A skipped row fails the type check unless AllowSkip = true, and a check
%   with every row skipped fails (ruling 30).
arguments
    tc
    inst (1,1) struct
    obj
    options.Group (1,1) string = ""
    options.AllowSkip (1,1) logical = false
end
figproof.internal.validateInstance(inst);
if inst.isMap || size(inst.box, 1) ~= 2
    error("figproof:badInstance", "Figure %s: linearType needs a 2D flow.", inst.figure);
end
t = figproof.internal.tol();
band = 5e-7;    % fixed, not frozen; no wider than the old 1e-6 on 5.2.8 (ruling 30)
name = inst.figure + " T2 ";
figproof.internal.fixedParams(tc, inst, obj, Label = name + "parameters");
c = obj.classify();
if istable(c)                       % an EP branch
    X = obj.U; n = size(X, 1);
    P = zeros(numel(inst.pbase), n);
    for i = 1:n
        P(:, i) = figproof.internal.rowParams(inst, obj.FreeIndex, obj.Alpha(i, :));
    end
    Ev = obj.Eigenvalues;
else                                % a Point
    X = obj.U(:).'; n = 1; P = inst.pbase; Ev = obj.Eigenvalues(:).';
end
T = c.T; D = c.D; type = string(c.Type);
fGap = zeros(n, 1); eGap = fGap; tdGap = fGap; skip = false(n, 1); want = strings(n, 1);
for i = 1:n
    x = X(i, :).'; p = P(:, i); J = inst.J(x, p);
    tau = trace(J); del = det(J); disc = tau^2 - 4*del; s2 = norm(J, "fro")^2;
    fGap(i) = max(abs(inst.f(x, p)));
    eGap(i) = figproof.internal.eigGap(Ev(i, :), eig(J));
    tdGap(i) = max(abs(T(i) - tau)/(1 + abs(tau)), abs(D(i) - del)/(1 + abs(del)));
    skip(i) = abs(del) <= band*s2 || ...
        (del > 0 && (abs(disc) <= band*s2 || abs(tau) <= band*sqrt(s2)));
    if del < 0
        want(i) = "saddle";
    else
        sgn = "unstable "; if tau < 0, sgn = "stable "; end
        kind = "spiral"; if disc > 0, kind = "node"; end
        want(i) = sgn + kind;
    end
end
fprintf("figproof-skip %s %d of %d rows near a type boundary\n", name + "type", nnz(skip), n);
figproof.internal.bound(tc, fGap, t.f, Label = name + "f = 0 [tol f]");
figproof.internal.bound(tc, eGap, t.eig, Label = name + "eigenvalues [tol eig]");
figproof.internal.bound(tc, tdGap, t.test, Label = name + "T and D [tol test]");
ok = (options.AllowSkip || ~any(skip)) && any(~skip) && all(skip | type(:) == want);
figproof.internal.check(tc, ok, true, Label = name + "type");
if options.Group ~= ""
    figproof.claims(tc, inst, obj, options.Group);
end
end
```

Create `tests/+figproof/equilibria.m`:

```matlab
function equilibria(tc, inst, pts, options)
% EQUILIBRIA Verify T3 on equilibria of a flow: f = 0, eigenvalues, stability.
%   figproof.equilibria(TC, INST, PTS, Group = G) takes a cell or an array
%   of points. For each it checks the parameters, f = 0 at INST.pbase, the
%   eigenvalues against eig(J) up to order, and PT.Stable against "every
%   eigenvalue has negative real part". A point with an eigenvalue whose
%   real part is within t.test of 0 (relative to 1 + max |lambda|) fails
%   the stability check, because today's 6.4.7 check excludes no point
%   (ruling 30); the count still goes on a figproof-skip line. G's claims
%   get the original PTS (ruling 29).
arguments
    tc
    inst (1,1) struct
    pts
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: equilibria needs a flow.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T3 ";
obj = pts;
if ~iscell(pts)
    pts = arrayfun(@(p) p, pts, UniformOutput = false);
end
n = numel(pts);
fGap = zeros(n, 1); eGap = fGap; skip = false(n, 1); stOk = false(n, 1);
for k = 1:n
    pt = pts{k};
    figproof.internal.fixedParams(tc, inst, pt, Label = name + "parameters " + k);
    x = pt.U(:);
    J = inst.J(x, inst.pbase);
    lam = eig(J);
    fGap(k) = max(abs(inst.f(x, inst.pbase)));
    eGap(k) = figproof.internal.eigGap(pt.Eigenvalues, lam);
    skip(k) = min(abs(real(lam))) <= t.test*(1 + max(abs(lam)));
    stOk(k) = isequal(logical(pt.Stable), all(real(lam) < 0));
end
figproof.internal.bound(tc, fGap, t.f, Label = name + "f = 0 [tol f]");
figproof.internal.bound(tc, eGap, t.eig, Label = name + "eigenvalues [tol eig]");
fprintf("figproof-skip %s %d of %d rows near a type boundary\n", name + "stability", nnz(skip), n);
figproof.internal.check(tc, ~any(skip) && all(stOk), true, Label = name + "stability");
if options.Group ~= ""
    figproof.claims(tc, inst, obj, options.Group);
end
end
```

Create `tests/+figproof/trajectory.m`:

```matlab
function trajectory(tc, inst, traj, options)
% TRAJECTORY Verify the form of T4 solutions and run the group's ode45 claim.
%   figproof.trajectory(TC, INST, TRAJ, Group = G) takes a trajectory, an
%   array or a cell of them. For each it checks the parameters, that T has
%   at least two strictly increasing entries, that X is numel(T)-by-n and
%   that T and X are finite. Then it runs the claims of group G on the
%   original TRAJ. G must hold a claim whose label contains "ode45": T4
%   says the orbit is unique, and that claim is what compares it with an
%   independent solver (ruling 25).
arguments
    tc
    inst (1,1) struct
    traj
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: trajectory needs a flow.", inst.figure);
end
g = options.Group;
cs = inst.claims;
if g == "" || ~any([cs.Group] == g & contains([cs.Label], "ode45"))
    error("figproof:badInstance", ...
        "Figure %s: trajectory needs a group with an ode45 claim.", inst.figure);
end
name = inst.figure + " T4 ";
obj = traj;
if ~iscell(traj)
    traj = arrayfun(@(s) s, traj, UniformOutput = false);
end
n = size(inst.box, 1);
m = numel(traj);
inc = false(m, 1); sz = inc; fin = inc;
for k = 1:m
    tr = traj{k};
    figproof.internal.fixedParams(tc, inst, tr, Label = name + "parameters " + k);
    T = tr.T(:);
    inc(k) = numel(T) >= 2 && all(diff(T) > 0);
    sz(k) = isequal(size(tr.X), [numel(T) n]);
    fin(k) = all(isfinite(T)) && all(isfinite(tr.X), "all");
end
figproof.internal.check(tc, m >= 1 && all(inc), true, Label = name + "time increases");
figproof.internal.check(tc, m >= 1 && all(sz), true, Label = name + "state size");
figproof.internal.check(tc, m >= 1 && all(fin), true, Label = name + "finite");
figproof.claims(tc, inst, obj, g);
end
```

- [ ] **Step 4: Run the test class and see it pass**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 27 failed 0 incomplete 0` with pckern staged, or `passed 24 failed 0 incomplete 3` without it (the two `tieRhs` tests and `everyInstanceTiesToItsModel` skip).

- [ ] **Step 5: Change the check methods to return their instance**

The eight figures that later tasks migrate return `[]` for now, so the harness can tell them apart (ruling 31). The command puts `inst = [];` on the line after each signature, before the comment block:

```bash
cd <worktree> && for s in 3_4_2 3_6_2 8_3_4 9_5_1 8_4_3 10_1_3 10_3_4 12_2_2; do sed -i "s/^        function check_fig_${s}(testCase, out)$/        function inst = check_fig_${s}(testCase, out)\n            inst = [];/" tests/StrogatzFigureTest.m; done; grep -c "function inst = check_fig_" tests/StrogatzFigureTest.m
```

Expected: `8`.

- [ ] **Step 6: Run the moved-claim probe in the harness**

In `tests/StrogatzFigureTest.m`, replace the line

```matlab
            testCase.("check_" + string(Row.script))(out);
```

with

```matlab
            inst = testCase.("check_" + string(Row.script))(out);
            if isempty(inst)
                fprintf("figproof-moved %s skipped (not migrated)\n", Row.figure);
            else
                % Move the instance's chosen claim and run it alone: it must
                % fail exactly once, which shows the claim can see a wrong
                % answer (spec, moved-claim harness).
                g = inst.claims([inst.claims.Label] == inst.move).Group;
                rec = figproof.internal.RecordingCase;
                figproof.claims(rec, figproof.internal.moveClaim(inst, inst.move), out.(g), g, ...
                    Only = inst.move);
                testCase.verifyEqual(numel(rec.Failures), 1, ...
                    "The moved claim " + inst.move + " must fail exactly once");
                word = "missed"; if numel(rec.Failures) == 1, word = "caught"; end
                fprintf("figproof-moved %s %s %s\n", inst.figure, inst.move, word);
            end
```

- [ ] **Step 7: Migrate the four check methods**

Replace the whole method `check_fig_2_2_6` with:

```matlab
        function inst = check_fig_2_2_6(testCase, out)
            % f(x) = x - cos x has f'(x) = 1 + sin x >= 0, zero only at
            % isolated points, so f is strictly increasing and has one root.
            % Oracle: fzero. The eigenvalue is f'(x*) = 1 + sin x* > 0, so
            % the point is unstable.
            inst = figproof.inst.fig_2_2_6(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.equilibrium1d(testCase, inst, out.Point, Group = "Point");
        end
```

Replace the whole method `check_fig_9_3_2` with:

```matlab
        function inst = check_fig_9_3_2(testCase, out)
            % Oracle: ode45 on the same equations with RelTol = AbsTol =
            % 1e-12, up to the first output time at or after t = 1. The
            % horizon is short because the flow is chaotic: nearby orbits
            % separate, so a long comparison would measure the separation,
            % not the solver.
            inst = figproof.inst.fig_9_3_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.trajectory(testCase, inst, out.Trajectory, Group = "Trajectory");
        end
```

Replace the whole method `check_fig_6_4_7` with:

```matlab
        function inst = check_fig_6_4_7(testCase, out)
            % x' = x(3 - x - 2y), y' = y(2 - x - y). Equilibria: x = 0 or x = 3 - 2y,
            % and y = 0 or y = 2 - x, which gives (0,0), (0,2), (3,0) and (1,1).
            % J = [3 - 2x - 2y, -2x; -y, 2 - x - 2y]:
            %   (0,0): diag(3, 2), eigenvalues 3 and 2, unstable node;
            %   (0,2): [-1 0; -2 -2], eigenvalues -1 and -2, stable node;
            %   (3,0): [-3 -6; 0 -1], eigenvalues -3 and -1, stable node;
            %   (1,1): [-1 -2; -1 -1], eigenvalues -1 +- sqrt(2), a saddle.
            % The guesses in Values.points are listed in that order. The eigenvalues
            % are also checked against eig of the analytic J.
            inst = figproof.inst.fig_6_4_7(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.equilibria(testCase, inst, out.Points, Group = "Points");
            figproof.claims(testCase, inst, out.App, "App");
            figproof.trajectory(testCase, inst, out.Trajectories, Group = "Trajectories");
        end
```

Replace the whole method `check_fig_5_2_8` with:

```matlab
        function inst = check_fig_5_2_8(testCase, out)
            % x' = y, y' = -k x - c y has J = [0 1; -k -c], so tau = -c and
            % Delta = k = 1. The type follows from tau^2 - 4 Delta = c^2 - 4 and the
            % sign of tau: c < -2 unstable node, -2 < c < 0 unstable spiral,
            % 0 < c < 2 stable spiral, c > 2 stable node. Rows in linearType's
            % skip band (under 7.5e-7 of c = -2, 0, 2) are not checked for type,
            % which AllowSkip = true allows (ruling 30).
            % tdplot must draw the path at (tau, Delta), the parabola Delta = tau^2/4
            % and the two axis lines.
            inst = figproof.inst.fig_5_2_8(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.linearType(testCase, inst, out.Branch, Group = "Branch", AllowSkip = true);
        end
```

Delete the local function `cdJacobian`, from `function J = cdJacobian(m, u, varargin)` through its closing `end` and the blank line after it, so that `function d = splitDistance(mu, c)` follows the end of the classdef. The package copy `figproof.internal.cdJacobian` stays (ruling 26). `splitDistance` and `yZero` stay until Task 6.

Run: `cd <worktree> && grep -c "function inst = check_fig_" tests/StrogatzFigureTest.m; grep -n "cdJacobian" tests/StrogatzFigureTest.m`
Expected: `12`, and no line from the second grep.

- [ ] **Step 8: Run the figure tests**

Restage first, since the figure tests need the engine:

Run: `cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"`
Expected: the build ends without an error.

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/figure.log`
Expected: 28 tests, 27 passed, 0 failed, 1 incomplete (the 6.4.7 app row with Plot = true, skipped by design, as in slice 0).

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -cE '^figproof-moved .* caught$'; grep -c 'skipped (not migrated)' <scratch>/figure.log; sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -E '^figproof-(check|bound|params) .* FAIL'`
Expected: `4`, then `8`, then exactly four lines, one per moved claim: `2.2.6 root`, `9.3.2 end time`, `6.4.7 equilibria` and `5.2.8 T` (ruling 32). Any other FAIL line, or a `missed` line, is a bug to fix before going on. A verifier FAIL at book tolerance is stopped and recorded, never loosened (ruling 21 and rule 9 of CLAUDE.md).

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -E '^figproof-skip 5.2.8 T2 type '`
Expected: one line. Write its count (`<k> of <n>`) into the task report (ruling 30).

- [ ] **Step 9: Add the mapping rows**

Append to `books/strogatz/PROOFS.md`, under the Mapping table header:

```bash
cd <worktree> && cat >> books/strogatz/PROOFS.md <<'ROWS'
| 2.2.6 | `pt.U` against fzero, AbsTol 1e-9 | claim | T1 | `root` |
| 2.2.6 | `pt.Eigenvalues` against 1 + sin x*, AbsTol 1e-8 | claim, and the eigenvalue step of `equilibrium1d` | T1 | `eigenvalue` |
| 2.2.6 | `pt.Stable` is false | claim, and the stability step of `equilibrium1d` | T1 | `unstable` |
| 9.3.2 | `tr.T(end)` against tspan(2), AbsTol 1e-12 | claim | T4 | `end time` |
| 9.3.2 | relative error at the first t >= 1 against ode45, below 1e-6 | bound claim, run by `trajectory` after its form checks | T4 | `ode45 at t = 1` |
| 6.4.7 | `pt.U` against the four equilibria, AbsTol 1e-9 | claim | T3 | `equilibria` |
| 6.4.7 | imaginary parts of the eigenvalues are 0, AbsTol 1e-9 | claim | T3 | `imaginary parts` |
| 6.4.7 | sorted real parts against eig of a central-difference J, AbsTol 1e-6 | claim on the analytic J, and the eigenvalue step of `equilibria` | T3 | `eigenvalues [tol eig]` |
| 6.4.7 | `pt.Stable` per point | claim, and the stability step of `equilibria` | T3 | `stability` |
| 6.4.7 | marker, nullcline and trajectory counts on the app axes | claim | T3 | `markers` |
| 6.4.7 | `tr.X(1, :)` against Values.points, AbsTol 1e-12 | claim | T4 | `starts` |
| 6.4.7 | `tr.T(end)` against T, AbsTol 1e-12 | claim | T4 | `end time` |
| 6.4.7 | `tr.X(end, :)` against ode45, AbsTol 1e-3 | claim, run by `trajectory` after its form checks | T4 | `ends against ode45` |
| 5.2.8 | `tbl.T` against -c, AbsTol 1e-8 | claim, and the T and D step of `linearType` | T2 | `T` |
| 5.2.8 | `tbl.D` against 1, AbsTol 1e-8 | claim, and the T and D step of `linearType` | T2 | `D` |
| 5.2.8 | types in the four regions of c | claim, and the type step of `linearType` on every row outside its skip band (ruling 30) | T2 | `types by region` |
| 5.2.8 | tdplot path, parabola and axis lines | claim | T2 | `tdplot` |
ROWS
tail -3 books/strogatz/PROOFS.md
```

Expected: the last three rows printed, each starting with `| 6.4.7` or `| 5.2.8`.

- [ ] **Step 10: Run the four checks**

Run: `cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check`
Expected: 2995 passed, 0 failed, 26 ignored; `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 11: Commit**

```bash
cd <worktree> && git add tests/FigproofTest.m tests/+figproof tests/StrogatzFigureTest.m books/strogatz/PROOFS.md && git -c user.name=Nubayat commit -m "Add the T1 to T4 verifiers and migrate four figure checks"
```

Do not push. The push rule in Global Constraints applies.

---

### Task 5: The T5 locus verifier and four migrations

**Files:**
- Create: `tests/+figproof/locus.m`
- Modify: `tests/FigproofTest.m`: seven tests after `flowVerifiersRefuseAMap`, and seven local helpers after `twoPoints`
- Modify: `tests/StrogatzFigureTest.m`: the bodies of `check_fig_3_4_2`, `check_fig_3_6_2`, `check_fig_8_3_4` and `check_fig_9_5_1`
- Modify: `books/strogatz/PROOFS.md`: mapping rows only (ruling 28)

**Interfaces:**
- Consumes (Tasks 2 and 4): `figproof.claims(tc, inst, obj, group, Only = labels)`, `figproof.internal.check`, `figproof.internal.bound`, `figproof.internal.tol()` (fields `f`, `test`, `cusp`, `eig`), `figproof.internal.rowParams(inst, free, alpha)`, `figproof.internal.validateInstance(inst)`, `figproof.internal.fixedParams(tc, inst, obj, Label = s)`, `figproof.internal.RecordingCase`, `figproof.tieRhs(tc, inst, model)`. From Task 3: `figproof.inst.fig_3_4_2`, `fig_3_6_2`, `fig_8_3_4` and `fig_9_5_1`, each taking `out.Values`. From the toolbox: `Branch.Type` (`"EP"`, `"LP"` or `"H"` here), `Branch.U` (one row per grid point), `Branch.Alpha` (the free parameters per row), `Branch.FreeIndex`, `Branch.P`, `Branch.Specials`, `Branch.points(label)` (a column of `phasecont.Point`, scalar branch only), `Point.U`, `Point.P` (all parameters), `Point.Data` (a struct; an H point has `omega`).
- Produces: `figproof.locus(tc, inst, curve, kind, Group = "")` with `kind` one of `"EP"`, `"LP"`, `"BP"`, `"CP"`, `"H"`. When `curve.Type` equals `kind` it checks every row; otherwise it checks each point of `curve.points(kind)` and fails once with `<figure> T5 <kind> points found` when there is none (ruling 35). `kind = "EP"` is accepted only on an EP branch. With a nonempty `Group` it ends by calling `figproof.claims(tc, inst, curve, Group)`.

- [ ] **Step 1: Write the failing tests**

In `tests/FigproofTest.m`, insert these seven methods inside `methods (Test)`, after the `end` of `flowVerifiersRefuseAMap`. None of them needs the engine.

```matlab
        function locusChecksFoldPoints(testCase)
            inst = imperfectInstance();
            s = 1/sqrt(3); h = 2/(3*sqrt(3));
            good = [special("LP", s, [-h; 1], struct()); special("LP", -s, [h; 1], struct())];
            br = curveMimic("EP", 1, [0; 1], [-1; 0; 1], [-1; -0.5; 0], good);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "LP", Group = "Branch");
            testCase.verifyEmpty(rec.Failures);
            % x = 0.5, h = -0.375, r = 1 has f = 0 but f_x = 1 - 0.75 = 0.25.
            bad = curveMimic("EP", 1, [0; 1], [-1; 0; 1], [-1; -0.5; 0], ...
                [good(1); special("LP", 0.5, [-0.375; 1], struct())]);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, bad, "LP");
            testCase.verifyTrue(any(contains(rec.Failures, "LP points det J")), "LP points det J");
        end

        function locusChecksABranchPoint(testCase)
            inst = pitchforkInstance();
            bp = special("BP", 0, 0, struct());
            alpha = linspace(-1, 1, 5).';
            br = curveMimic("EP", 1, -1, alpha, zeros(5, 1), bp);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "BP", Group = "Branch");
            figproof.locus(rec, inst, br, "EP");
            testCase.verifyEmpty(rec.Failures);
            % A BP at r = 0.5 has [f_x, f_r] = [0.5, 0]; a row at x = 0.2,
            % r = 0 has f = -0.008.
            u = zeros(5, 1); u(3) = 0.2;
            cases = {curveMimic("EP", 1, -1, alpha, zeros(5, 1), special("BP", 0, 0.5, struct())), ...
                    "BP", "BP points sigma_min"; ...
                curveMimic("EP", 1, -1, alpha, u, bp), "EP", "EP rows f = 0"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, cases{k, 2});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 3})), cases{k, 3});
            end
        end

        function locusChecksACusp(testCase)
            inst = imperfectInstance();
            x = linspace(-1, 1, 9).';
            alpha = [-2*x.^3, 3*x.^2];
            cp = special("CP", 0, [0; 0], struct());
            curve = curveMimic("LP", [1 2], [0; 1], alpha, x, cp);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, curve, "LP");
            figproof.locus(rec, inst, curve, "CP");
            testCase.verifyEmpty(rec.Failures);
            % x = 0.1, h = -0.002, r = 0.03 has f = 0 and f_x = 0 but
            % f_xx = -0.6. Moving r on row 4 (x = -0.25) by 0.1 gives
            % f_x = 0.1.
            wrongR = alpha; wrongR(4, 2) = wrongR(4, 2) + 0.1;
            cases = {curveMimic("LP", [1 2], [0; 1], alpha, x, ...
                    special("CP", 0.1, [-0.002; 0.03], struct())), "CP", "CP points f_xx"; ...
                curveMimic("LP", [1 2], [0; 1], wrongR, x, cp), "LP", "LP rows det J"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, cases{k, 2});
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 3})), cases{k, 3});
            end
        end

        function locusChecksA2DHopf(testCase)
            inst = hopf2Instance();
            alpha = linspace(-1, 1, 5).';
            br = curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                special("H", [0; 0], 0, struct("omega", 1)));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "H", Group = "Branch");
            testCase.verifyEmpty(rec.Failures);
            % At mu = 0.2 the trace is 0.4.
            cases = {curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                    special("H", [0; 0], 0, struct("omega", 1.1))), "H points omega"; ...
                curveMimic("EP", 1, -1, alpha, zeros(5, 2), ...
                    special("H", [0; 0], 0.2, struct("omega", 1))), "H points trace"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, "H");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
        end

        function locusChecksA3DHopf(testCase)
            inst = lorenzInstance();
            rH = 470/19;
            omega = sqrt(8/3*(10 + rH));
            alpha = linspace(20, 30, 5).';
            u = repmat(lorenzPoint(rH).', 5, 1);
            br = curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                special("H", lorenzPoint(rH), [10; rH; 8/3], struct("omega", omega)));
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, inst, br, "H", Group = "Branch");
            testCase.verifyEmpty(rec.Failures);
            % At r = 24 the normalized p q - s is about 5e-3.
            cases = {curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                    special("H", lorenzPoint(24), [10; 24; 8/3], struct("omega", omega))), ...
                    "H points pq = s"; ...
                curveMimic("EP", 2, [10; 20; 8/3], alpha, u, ...
                    special("H", lorenzPoint(rH), [10; rH; 8/3], struct("omega", omega + 0.01))), ...
                    "H points omega"};
            for k = 1:size(cases, 1)
                rec = figproof.internal.RecordingCase;
                figproof.locus(rec, inst, cases{k, 1}, "H");
                testCase.verifyTrue(any(contains(rec.Failures, cases{k, 2})), cases{k, 2});
            end
        end

        function locusFailsWithoutPoints(testCase)
            none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
            br = curveMimic("EP", 1, -1, linspace(-1, 1, 5).', zeros(5, 1), none);
            rec = figproof.internal.RecordingCase;
            figproof.locus(rec, pitchforkInstance(), br, "BP");
            testCase.verifyNumElements(rec.Failures, 1);
            testCase.verifyTrue(contains(rec.Failures(1), "BP points found"));
        end

        function locusRefusesBadInstances(testCase)
            rec = figproof.internal.RecordingCase;
            map = pitchforkInstance(); map.isMap = true;
            testCase.verifyError(@() figproof.locus(rec, map, struct(), "BP"), ...
                "figproof:badInstance", "map");
            testCase.verifyError(@() figproof.locus(rec, hopf2Instance(), struct(), "CP"), ...
                "figproof:badInstance", "CP in 2D");
            testCase.verifyError(@() figproof.locus(rec, pitchforkInstance(), struct(), "H"), ...
                "figproof:badInstance", "H in 1D");
            x = linspace(-1, 1, 9).';
            lp = curveMimic("LP", [1 2], [0; 1], [-2*x.^3, 3*x.^2], x, ...
                special("CP", 0, [0; 0], struct()));
            testCase.verifyError(@() figproof.locus(rec, imperfectInstance(), lp, "EP"), ...
                "figproof:badInstance", "EP on an LP curve");
            testCase.verifyEmpty(rec.Failures);
        end
```

Append these local functions at the end of the file, after `twoPoints`. Each toy instance has one `count` claim on the group `Branch`, which is its moved claim; `validateInstance` needs a claim to move.

```matlab

function inst = imperfectInstance()
% x' = h + r x - x^3 at (h, r) = (0, 1).
import figproof.internal.claim
inst = struct("figure", "0.0.8", "theorems", "T5", ...
    "f", @(x, p) p(1) + p(2)*x - x^3, "J", @(x, p) p(2) - 3*x^2, ...
    "pbase", [0; 1], "pnames", {["h" "r"]}, "box", [-2 2], ...
    "pbox", [-1 1; -0.5 2], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 2, AbsTol = 0.5);
end

function inst = pitchforkInstance()
% x' = r x - x^3 at r = -1.
import figproof.internal.claim
inst = struct("figure", "0.0.9", "theorems", "T5", ...
    "f", @(x, p) p(1)*x - x^3, "J", @(x, p) p(1) - 3*x^2, ...
    "pbase", -1, "pnames", "r", "box", [-2 2], ...
    "pbox", [-1 1], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = hopf2Instance()
% The Hopf normal form x' = mu x - y - x r^2, y' = x + mu y - y r^2, with
% r^2 = x^2 + y^2, at mu = -1.
import figproof.internal.claim
f = @(x, p) [p(1)*x(1) - x(2) - x(1)*(x(1)^2 + x(2)^2); ...
    x(1) + p(1)*x(2) - x(2)*(x(1)^2 + x(2)^2)];
J = @(x, p) [p(1) - 3*x(1)^2 - x(2)^2, -1 - 2*x(1)*x(2); ...
    1 - 2*x(1)*x(2), p(1) - x(1)^2 - 3*x(2)^2];
inst = struct("figure", "0.0.10", "theorems", "T5", "f", f, "J", J, ...
    "pbase", -1, "pnames", "mu", "box", [-2 2; -2 2], ...
    "pbox", [-1 1], "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = lorenzInstance()
% The Lorenz equations at sigma = 10, r = 20, b = 8/3.
import figproof.internal.claim
f = @(x, p) [p(1)*(x(2) - x(1)); p(2)*x(1) - x(2) - x(1)*x(3); x(1)*x(2) - p(3)*x(3)];
J = @(x, p) [-p(1) p(1) 0; p(2) - x(3) -1 -x(1); x(2) x(1) -p(3)];
inst = struct("figure", "0.0.11", "theorems", "T5", "f", f, "J", J, ...
    "pbase", [10; 20; 8/3], "pnames", {["sigma" "r" "b"]}, ...
    "box", [-20 20; -25 25; 0 50], "pbox", [5 15; 5 35; 1 4], ...
    "isMap", false, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function u = lorenzPoint(r)
% The equilibrium C+ of the Lorenz equations at sigma = 10, b = 8/3.
s = sqrt(8/3*(r - 1));
u = [s; s; r - 1];
end

function br = curveMimic(type, free, p, alpha, u, sp)
% A struct with the Branch properties locus reads; points(label) filters SP.
br = struct("Type", type, "FreeIndex", free, "P", p, "Alpha", alpha, "U", u, ...
    "Specials", sp, "points", @(label) sp(string({sp.Label}) == label));
end

function s = special(label, u, p, data)
% A struct with the Point properties locus reads.
s = struct("Label", string(label), "U", u, "P", p, "Data", {data});
end
```

- [ ] **Step 2: Run the test class and see the new tests fail**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 27 failed 7` and `incomplete` from 0 to 7. A test that errors outside `verifyError` counts as both failed and incomplete (ruling 37). The seven new tests fail with `Undefined function` or `Unable to resolve the name` errors for `figproof.locus`.

- [ ] **Step 3: Write the verifier**

`tests/+figproof/locus.m`:

```matlab
function locus(tc, inst, curve, kind, options)
% LOCUS Verify T5 on an equilibrium locus or on its special points.
%   figproof.locus(TC, INST, CURVE, KIND, Group = G) checks the defining
%   equations of KIND ("EP", "LP", "BP", "CP" or "H") on CURVE with the
%   instance's own f and J. When CURVE.Type is KIND it checks every row,
%   at U(i, :) with the parameters from Alpha(i, :); otherwise it checks
%   each point of CURVE.points(KIND) at its own U and P, and fails once
%   when there is none. Every point needs f = 0. LP needs det J = 0. BP
%   needs the smallest singular value of [J, f_p] to vanish, with f_p a
%   central difference in the first free parameter. CP (1D) needs f_x = 0
%   and f_xx = 0, with f_xx a central difference of J. H needs trace J = 0
%   and det J > 0 in 2D, and in 3D p q = s and q > 0 for the
%   characteristic polynomial l^3 + p l^2 + q l + s; a point that carries
%   Data.omega must match sqrt(det J) or sqrt(q). With a nonempty G it
%   ends with figproof.claims(TC, INST, CURVE, G).
arguments
    tc
    inst (1,1) struct
    curve
    kind (1,1) string {mustBeMember(kind, ["EP" "LP" "BP" "CP" "H"])}
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
n = size(inst.box, 1);
if inst.isMap
    error("figproof:badInstance", "Figure %s: locus needs a flow.", inst.figure);
end
if kind == "CP" && n ~= 1
    error("figproof:badInstance", "Figure %s: locus CP needs a 1D flow.", inst.figure);
end
if kind == "H" && ~ismember(n, [2 3])
    error("figproof:badInstance", "Figure %s: locus H needs a 2D or 3D flow.", inst.figure);
end
rowMode = string(curve.Type) == kind;
if kind == "EP" && ~rowMode
    error("figproof:badInstance", "Figure %s: locus EP needs an EP branch.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T5 ";
figproof.internal.fixedParams(tc, inst, curve, Label = name + "parameters");
if rowMode
    what = kind + " rows ";
    m = size(curve.U, 1);
    X = cell(m, 1); P = cell(m, 1); W = nan(m, 1); has = false(m, 1);
    for i = 1:m
        X{i} = curve.U(i, :).';
        P{i} = figproof.internal.rowParams(inst, curve.FreeIndex, curve.Alpha(i, :));
    end
else
    what = kind + " points ";
    pts = curve.points(kind);
    m = numel(pts);
    figproof.internal.check(tc, m >= 1, true, Label = name + what + "found");
    X = cell(m, 1); P = cell(m, 1); W = nan(m, 1); has = false(m, 1);
    for i = 1:m
        X{i} = pts(i).U(:);
        P{i} = pts(i).P(:);
        d = pts(i).Data;
        if isstruct(d) && isfield(d, "omega")
            W(i) = d.omega;
            has(i) = true;
        end
    end
end
if m == 0 && ~rowMode
    % The "found" check above has failed; nothing else to check.
    return
end
fGap = zeros(m, 1); g1 = zeros(m, 1); g2 = zeros(m, 1); pos = true(m, 1); w = nan(m, 1);
for i = 1:m
    x = X{i};
    p = P{i};
    J = inst.J(x, p);
    fGap(i) = max(abs(inst.f(x, p)));
    switch kind
        case "LP"
            g1(i) = abs(det(J));
        case "BP"
            e = 1e-6;
            dp = zeros(size(p));
            dp(curve.FreeIndex(1)) = e;
            fp = (inst.f(x, p + dp) - inst.f(x, p - dp))/(2*e);
            g1(i) = min(svd([J, fp]));
        case "CP"
            h = 1e-6;
            g1(i) = abs(J);
            g2(i) = abs((inst.J(x + h, p) - inst.J(x - h, p))/(2*h));
        case "H"
            if n == 2
                g1(i) = abs(trace(J));
                pos(i) = det(J) > 0;
                w(i) = sqrt(max(det(J), 0));
            else
                c1 = -trace(J);
                c2 = J(1,1)*J(2,2) - J(1,2)*J(2,1) + J(1,1)*J(3,3) - J(1,3)*J(3,1) ...
                    + J(2,2)*J(3,3) - J(2,3)*J(3,2);
                c3 = -det(J);
                g1(i) = abs(c1*c2 - c3)/(1 + abs(c1*c2) + abs(c3));
                pos(i) = c2 > 0;
                w(i) = sqrt(max(c2, 0));
            end
    end
end
figproof.internal.bound(tc, fGap, t.f, Label = name + what + "f = 0 [tol f]");
switch kind
    case "LP"
        figproof.internal.bound(tc, g1, t.test, Label = name + what + "det J [tol test]");
    case "BP"
        figproof.internal.bound(tc, g1, t.test, Label = name + what + "sigma_min [tol test]");
    case "CP"
        figproof.internal.bound(tc, g1, t.test, Label = name + what + "f_x [tol test]");
        figproof.internal.bound(tc, g2, t.cusp, Label = name + what + "f_xx [tol cusp]");
    case "H"
        if n == 2
            figproof.internal.bound(tc, g1, t.test, Label = name + what + "trace [tol test]");
            figproof.internal.check(tc, all(pos), true, Label = name + what + "Delta positive");
        else
            figproof.internal.bound(tc, g1, t.test, Label = name + what + "pq = s [tol test]");
            figproof.internal.check(tc, all(pos), true, Label = name + what + "q positive");
        end
        if any(has)
            figproof.internal.bound(tc, abs(W(has) - w(has)), t.eig, ...
                Label = name + what + "omega [tol eig]");
        end
end
if options.Group ~= ""
    figproof.claims(tc, inst, curve, options.Group);
end
end
```

The 3D test is p q = s for p = -trace J, q = the sum of the principal 2-by-2 minors and s = -det J, since (l + p)(l^2 + q) = l^3 + p l^2 + q l + p q has roots +-i sqrt(q) exactly when q > 0. The residual is divided by 1 + |p q| + |s| so that its size does not depend on the scale of the parameters. The fixed parameters must still equal `pbase` on every row and point (`fixedParams`), so a curve that drifts in a parameter it does not free fails here, not in a claim.

- [ ] **Step 4: Run the test class and see it pass**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 34 failed 0 incomplete 0` with pckern staged, or `passed 31 failed 0 incomplete 3` without it (the two `tieRhs` tests and `everyInstanceTiesToItsModel` skip).

- [ ] **Step 5: Migrate the four check methods**

Replace the whole method `check_fig_3_4_2` (from its signature, which Task 4 changed to return `inst`, through its `end`) with:

```matlab
        function inst = check_fig_3_4_2(testCase, out)
            % f(x, r) = r x - x^3, f_x = r - 3x^2, f_r = x. On x = 0, f_x = r and
            % f_r = 0, so both vanish at (0, 0): a branch point at r = 0. The other
            % branch through it is r = x^2, where f_x = r - 3r = -2r.
            inst = figproof.inst.fig_3_4_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branches(1), "BP");
            for k = 1:numel(out.Branches)
                figproof.locus(testCase, inst, out.Branches(k), "EP");
            end
            figproof.claims(testCase, inst, out.Branches, "Branches");
        end
```

Replace the whole method `check_fig_3_6_2` with:

```matlab
        function inst = check_fig_3_6_2(testCase, out)
            % f(x) = h + r x - x^3. A fold has f = 0 and f_x = r - 3x^2 = 0, so
            % r = 3x^2 and h = -r x + x^3 = -2x^3. Then 27 h^2 = 108 x^6 = 4 r^3.
            % At r = 1 the folds of the h branch sit at x = -+1/sqrt(3), so
            % h = +-2/(3 sqrt(3)). The cusp has f_xx = -6x = 0 as well: x = 0, so
            % (h, r) = (0, 0).
            % The checks on the special points read the refined points (Point.P), since
            % Point.Index is the neighbouring grid row.
            inst = figproof.inst.fig_3_6_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "LP", Group = "Branch");
            figproof.locus(testCase, inst, out.Curve, "LP");
            figproof.locus(testCase, inst, out.Curve, "CP", Group = "Curve");
        end
```

Replace the whole method `check_fig_8_3_4` with:

```matlab
        function inst = check_fig_8_3_4(testCase, out)
            % f = a - x - 4xy/u, g = b x (1 - y/u), u = 1 + x^2. g = 0 with x > 0
            % gives y = u; then f = a - 5x = 0, so x* = a/5 and y* = 1 + a^2/25.
            % At the equilibrium:
            %   f_x = -1 - 4y(1 - x^2)/u^2 = (3x^2 - 5)/u,   f_y = -4x/u,
            %   g_x = b - b y (1 - x^2)/u^2 = 2b x^2/u,      g_y = -b x/u,
            % so tau = (3x^2 - 5 - b x)/u and Delta = 5 b x/u > 0. Hopf has tau = 0:
            % b = 3x - 5/x = 3a/5 - 25/a. At a = 10: x = 2, u = 5, b = 3.5 and
            % omega^2 = Delta = 7.
            % The checks on the special points read the refined points (Point.P), since
            % Point.Index is the neighbouring grid row.
            % b = 0.5 and b = 10 bound the curve: 3a^2/5 - b a - 25 = 0 gives
            % a = (5b + sqrt(25b^2 + 1500))/6, so a runs from 6.885 to 18.87.
            inst = figproof.inst.fig_8_3_4(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            for k = 1:numel(out.Curves)
                figproof.locus(testCase, inst, out.Curves(k), "H");
            end
            figproof.claims(testCase, inst, out.Curves, "Curves");
        end
```

Replace the whole method `check_fig_9_5_1` with the version below. The ode45 closure check and the `strogatz-info 9.5.1` line now live in the instance's `closureGap` (Task 3); Task 6 adds the cycle verifier.

```matlab
        function inst = check_fig_9_5_1(testCase, out)
            % At C+- = (+-sqrt(b(r-1)), +-sqrt(b(r-1)), r-1) the Jacobian of the
            % Lorenz equations has the characteristic polynomial
            %   lambda^3 + (sigma + b + 1) lambda^2 + b(sigma + r) lambda + 2 b sigma (r - 1).
            % A cubic l^3 + p l^2 + q l + s has roots +-i omega when p q = s, with
            % omega^2 = q. Here p q = s reads (sigma + b + 1)(sigma + r) = 2 sigma (r - 1),
            % so r_H = sigma (sigma + b + 3)/(sigma - b - 1). With sigma = 10 and
            % b = 8/3: r_H = 470/19, omega^2 = b (sigma + r_H) = 1760/19 and the third
            % root is -p = -41/3. The first cycles have period near 2 pi/omega.
            % Cycle oracle: ode45 from the first mesh point over one period must close
            % the orbit and pass the mesh midpoint.
            inst = figproof.inst.fig_9_5_1(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            figproof.claims(testCase, inst, out.Cycles, "Cycles");
        end
```

Run: `cd <worktree> && grep -c "inst = \[\];" tests/StrogatzFigureTest.m; grep -c "figproof.locus(" tests/StrogatzFigureTest.m`
Expected: `4` (8.4.3, 10.1.3, 10.3.4 and 12.2.2 still return `[]`), then `8`.

- [ ] **Step 6: Run the figure tests**

Restage first, since the figure tests need the engine:

Run: `cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"`
Expected: the build ends without an error.

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/figure.log`
Expected: 28 tests, 27 passed, 0 failed, 1 incomplete (the 6.4.7 app row with Plot = true, skipped by design, as in slice 0).

- [ ] **Step 7: Read the probe and the new tolerances**

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -cE '^figproof-moved .* caught$'; grep -c 'skipped (not migrated)' <scratch>/figure.log; sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -E '^figproof-(check|bound|params) .* FAIL'; sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -E '^figproof-bound .* T5 .*\[tol (f|test|cusp|eig)\]'`
Expected: `8`, then `4`, then exactly eight FAIL lines, one per moved claim: `2.2.6 root`, `9.3.2 end time`, `6.4.7 equilibria`, `5.2.8 T`, `3.4.2 BP r`, `3.6.2 LP h`, `8.3.4 H b` and `9.5.1 H r`, then one pass line per T5 bound with its worst residual. Any other FAIL line, or a `missed` line, is a bug to fix before going on. A FAIL at a book tolerance (a claim) is stopped and recorded, never loosened (ruling 21 and rule 9 of CLAUDE.md).

`[tol f]`, `[tol test]` and `[tol cusp]` are this project's values, not book tolerances (ruling 34). If one of them FAILs at its first measurement here, most likely the 3.4.2 BP `sigma_min` or the 3.6.2 CP `f_xx`, stop and report BLOCKED with the FAIL line, its worst residual and the value the freeze rule would give (the smallest power of ten at or above ten times that residual). Do not edit `tol.m` or any claim tolerance here (ruling 34). The freeze rule covers only Task 6 Step 7, which measures all three over every figure and writes the first frozen value.

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -E '^figproof-skip 5.2.8 T2 type '`
Expected: one line. Write its count (`<k> of <n>`) into the task report (ruling 30).

- [ ] **Step 8: Add the mapping rows**

Append to `books/strogatz/PROOFS.md`, under the Mapping table header:

```bash
cd <worktree> && cat >> books/strogatz/PROOFS.md <<'ROWS'
| 3.4.2 | one BP point on the branch x = 0 | claim, and the BP points step of `locus` | T5 | `BP count` |
| 3.4.2 | BP parameter against r = 0, AbsTol 1e-6 | claim | T5 | `BP r` |
| 3.4.2 | max abs U on x = 0 below 1e-10 | bound claim, and the EP rows step of `locus` | T5 | `trivial branch x` |
| 3.4.2 | eigenvalues on x = 0 against r, AbsTol 1e-8 | claim | T5 | `trivial eigenvalues` |
| 3.4.2 | x^2 against r on the other branches, AbsTol 1e-8 | claim, and the EP rows step of `locus` | T5 | `x squared` |
| 3.4.2 | eigenvalues there against -2r, AbsTol 1e-8 | claim | T5 | `pitchfork eigenvalues` |
| 3.4.2 | both halves of r = x^2 reached | claim | T5 | `both halves` |
| 3.6.2 | two LP points on the h branch | claim, and the LP points step of `locus` | T5 | `LP count` |
| 3.6.2 | sorted LP h against +-2/(3 sqrt(3)), AbsTol 1e-6 | claim | T5 | `LP h` |
| 3.6.2 | r against 3x^2 on the fold curve, AbsTol 1e-8 | claim, and the LP rows step of `locus` | T5 | `fold r` |
| 3.6.2 | h against -2x^3, AbsTol 1e-8 | claim, and the LP rows step of `locus` | T5 | `fold h` |
| 3.6.2 | 27h^2 against 4r^3, AbsTol 1e-8 | claim | T5 | `fold relation` |
| 3.6.2 | one CP point | claim, and the CP points step of `locus` | T5 | `CP count` |
| 3.6.2 | CP parameters against (0, 0), AbsTol 1e-6 | claim | T5 | `CP origin` |
| 3.6.2 | the curve passes the cusp | claim | T5 | `both sides` |
| 8.3.4 | one H point | claim, and the H points step of `locus` | T5 | `H count` |
| 8.3.4 | H parameter against b = 3.5, AbsTol 1e-6 | claim | T5 | `H b` |
| 8.3.4 | omega against sqrt(7), AbsTol 1e-6 | claim, and the omega step of `locus` | T5 | `H omega` |
| 8.3.4 | b against 3a/5 - 25/a on the Hopf curves, AbsTol 1e-8 | claim, and the H rows step of `locus` | T5 | `Hopf curve b` |
| 8.3.4 | U(:, 1) against a/5, AbsTol 1e-8 | claim | T5 | `Hopf curve x` |
| 8.3.4 | U(:, 2) against 1 + a^2/25, AbsTol 1e-8 | claim | T5 | `Hopf curve y` |
| 8.3.4 | range of a against the ends at b = 0.5 and 10, AbsTol 1e-3 | claim | T5 | `curve ends` |
| 9.5.1 | one H point | claim, and the H points step of `locus` | T5 | `H count` |
| 9.5.1 | H parameter against r_H = 470/19, AbsTol 1e-6 | claim, and the pq = s step of `locus` | T5 | `H r` |
| 9.5.1 | omega against sqrt(1760/19), AbsTol 1e-6 | claim, and the omega step of `locus` | T5 | `H omega` |
| 9.5.1 | Period(1) against 2 pi/omega, RelTol 1e-3 | claim | T6 | `first period` |
| 9.5.1 | the cycles reach r < r_H - 1 | claim | T6 | `below rH - 1` |
| 9.5.1 | ode45 orbit closes, below 1e-5 | bound claim | T6 | `closure and midpoint` |
| 9.5.1 | ode45 orbit passes the mesh midpoint, below 1e-5 | bound claim | T6 | `closure and midpoint` |
ROWS
tail -3 books/strogatz/PROOFS.md
```

Expected: the last three rows printed, each starting with `| 9.5.1`.

- [ ] **Step 9: Run the four checks**

Run: `cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check`
Expected: 2995 passed, 0 failed, 26 ignored; `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 10: Commit**

```bash
cd <worktree> && git add tests/FigproofTest.m tests/+figproof tests/StrogatzFigureTest.m books/strogatz/PROOFS.md && git -c user.name=Nubayat commit -m "Add the T5 locus verifier and migrate four figure checks"
```

If Step 7 froze a value, `tests/+figproof/+internal/tol.m` is inside `tests/+figproof` and goes into this commit.

Do not push. The push rule in Global Constraints applies.

---

### Task 6: The T6 and T7 verifiers and the last four migrations

**Files:**
- Create: `tests/+figproof/cycle.m`, `tests/+figproof/homoclinic.m`, `tests/+figproof/map.m` and `tests/+figproof/+internal/requireClaim.m`
- Modify: `tests/FigproofTest.m`: seven tests after `locusRefusesBadInstances`, and eight local helpers after `special`
- Modify: `tests/StrogatzFigureTest.m`: the bodies of `check_fig_9_5_1`, `check_fig_8_4_3`, `check_fig_10_1_3`, `check_fig_10_3_4` and `check_fig_12_2_2`; delete the local `splitDistance` and `yZero` (Task 4 already deleted the local `cdJacobian`)
- Modify: `tests/+figproof/+internal/tol.m`: freeze `f`, `test` and `cusp` (ruling 34)
- Modify: `books/strogatz/PROOFS.md`: mapping rows only (ruling 28)

**Interfaces:**
- Consumes (Tasks 2 to 5): `figproof.claims(tc, inst, obj, group)`, `figproof.internal.check`, `figproof.internal.bound`, `figproof.internal.tol()` (fields `f`, `test`, `cusp`, `eig`, `iterate`, `image`), `figproof.internal.rowParams(inst, free, alpha)`, `figproof.internal.validateInstance(inst)`, `figproof.internal.fixedParams(tc, inst, obj, Label = s)`, `figproof.internal.RecordingCase`, `figproof.tieRhs(tc, inst, model)`, `figproof.locus`, `figproof.internal.iterateMap(inst, x, p, m)` (returns `[x, Jm]`, raises `figproof:badInstance` on a flow), `figproof.internal.eigGap(a, b)`, `figproof.internal.splitDistance`. From Task 3: `figproof.inst.fig_9_5_1`, `fig_8_4_3`, `fig_10_1_3`, `fig_10_3_4` and `fig_12_2_2`, each taking `out.Values`. From Task 5: the local helper `special(label, u, p, data)` in `tests/FigproofTest.m`. From the toolbox: `Branch.Type`, `Branch.FreeIndex`, `Branch.P`, `Branch.Alpha`, `Branch.U`, `Branch.Eigenvalues` (on a map branch, the multipliers of F^k), `Branch.Period`, `Branch.X0` (HOM: one saddle per row), `Branch.Specials`, `Branch.Iterate` (default 1), `Branch.points(label)`; `Point.U`, `Point.P`, `Point.Eigenvalues`, `Point.Label` (`"EP"` for a map point from `equilibrium`), `Point.Data`, `Point.Iterate` (default 1); `Trajectory.T`, `Trajectory.X`, `Trajectory.P`; `EnsembleResult.X0`, `.P` (np-by-M), `.Final` and `.Job.TSpan`.
- Produces: `figproof.cycle(tc, inst, lc, Group = "")`, `figproof.homoclinic(tc, inst, hom, Group = "")`, `figproof.map(tc, inst, obj, kind, Group = "")` with `kind` one of `"orbit"`, `"image"`, `"fixed"`, `"LP"`, `"BP"`, `"PD"`, and `figproof.internal.requireClaim(inst, group, word, verifier)`. `cycle` and `homoclinic` raise `figproof:badInstance` unless `Group` holds a claim whose label contains `closure` or `oracle` (ruling 36). `map` with an empty `Group` checks only and calls no claims.

- [ ] **Step 1: Write the failing tests**

In `tests/FigproofTest.m`, insert these seven methods inside `methods (Test)`, after the `end` of `locusRefusesBadInstances`. None of them needs the engine.

```matlab
        function cycleChecksPeriods(testCase)
            inst = flow843Instance();
            lc = cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1]);
            rec = figproof.internal.RecordingCase;
            figproof.cycle(rec, inst, lc, Group = "Cycles");
            testCase.verifyEmpty(rec.Failures);
            bad = { ...
                cycleMimic("LC", [-0.95; -0.9], [6.3; -7], [-0.9; 1]), 1, "periods positive"; ...
                cycleMimic("EP", [-0.95; -0.9], [6.3; 7], [-0.9; 1]), 1, "type LC"; ...
                cycleMimic("LC", zeros(0, 1), zeros(0, 1), [-0.9; 1]), 1, "cycles found"; ...
                cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1.1]), 1, "parameters differ"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.cycle(rec, inst, bad{k, 1}, Group = "Cycles");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function homoclinicChecksRows(testCase)
            inst = flow843Instance();
            rec = figproof.internal.RecordingCase;
            figproof.homoclinic(rec, inst, homMimic(zeros(2, 2)), Group = "Homoclinic");
            testCase.verifyEmpty(rec.Failures);
            % (1, 0) is an equilibrium but a focus at mu = -0.9, c = 1. At (-0.5, 0)
            % f = (0, -0.75), and J there is still a saddle.
            bad = { ...
                [0 0; 1 0], 1, "saddle eigenvalues"; ...
                [0 0; -0.5 0], 1, "saddle f = 0"; ...
                zeros(1, 2), 1, "saddles per row"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.homoclinic(rec, inst, homMimic(bad{k, 1}), Group = "Homoclinic");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksAnOrbit(testCase)
            inst = logisticMapInstance();
            x = zeros(6, 1); x(1) = 0.2;
            for k = 1:5
                x(k + 1) = 0.5*x(k)*(1 - x(k));
            end
            tr = struct("T", (0:5).', "X", x, "P", 0.5);
            rec = figproof.internal.RecordingCase;
            figproof.map(rec, inst, tr, "orbit");
            testCase.verifyEmpty(rec.Failures);
            off = tr; off.X(4) = off.X(4) + 1e-9;
            short = tr; short.X = x(1); short.T = 0;
            moved = tr; moved.P = 0.6;
            bad = {off, 1, "orbit iterates"; short, 1, "orbit steps"; moved, 2, "parameters differ"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, "orbit");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksAnImage(testCase)
            inst = henonInstance();
            ens = henonImage();
            rec = figproof.internal.RecordingCase;
            figproof.map(rec, inst, ens, "image", Group = "Result");
            testCase.verifyEmpty(rec.Failures);
            off = ens; off.Final = off.Final + 1e-10;
            half = ens; half.Job.TSpan = [0 1.5];
            split = ens; split.P(1, 2) = 1.3;
            moved = ens; moved.P(1, :) = 1.3;
            bad = {off, 1, "image [tol image]"; half, 1, "image steps"; ...
                split, 2, "parameters shared"; moved, 2, "parameters differ"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, "image", Group = "Result");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksFixedPoints(testCase)
            inst = logisticMapInstance();
            none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
            r = linspace(1.5, 2.5, 5).';
            u = 1 - 1./r;
            rc = 3.2;
            xc = cyclePoint(rc);
            good = { ...
                mapMimic(1, 0.5, r, u, 2 - r, 1, none), ...
                struct("Label", "EP", "U", 0, "P", 0.5, "Eigenvalues", 0.5), ...
                mapMimic(1, 0.5, rc, xc, 4 + 2*rc - rc^2, 2, none)};
            for k = 1:numel(good)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, good{k}, "fixed");
                testCase.verifyEmpty(rec.Failures);
            end
            % The shifted U carries its own multipliers r (1 - 2u), so only the
            % fixed-point step fails.
            us = u + 1e-6;
            bad = { ...
                mapMimic(1, 0.5, r, us, r.*(1 - 2*us), 1, none), 1, "fixed F^k(x) = x"; ...
                mapMimic(1, 0.5, r, u, 2 - r + 0.1, 1, none), 1, "fixed multipliers"; ...
                mapMimic(1, 0.5, rc, xc, 4 + 2*rc - rc^2, 1, none), 2, "fixed F^k(x) = x"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, "fixed");
                testCase.verifyNumElements(rec.Failures, bad{k, 2}, bad{k, 3});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 3}), bad{k, 3});
            end
        end

        function mapChecksBifurcationPoints(testCase)
            inst = logisticMapInstance();
            none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
            r = linspace(0.5, 3.5, 7).';
            z = zeros(7, 1);
            rd = 1 + sqrt(6);
            s = special("PD", cyclePoint(rd), rd, struct());
            s.Iterate = 2;
            bare = special("PD", cyclePoint(rd), rd, struct());
            good = { ...
                mapMimic(1, 0.5, r, z, r, 1, special("BP", 0, 1, struct())), "BP"; ...
                mapMimic(1, 0.5, r, 1 - 1./r, 2 - r, 1, special("PD", 2/3, 3, struct())), "PD"; ...
                mapMimic(1, 0.5, 3.2, cyclePoint(3.2), 4 + 2*3.2 - 3.2^2, 2, s), "PD"; ...
                mapMimic(1, 0.5, r, z, r, 1, special("LP", 0, 1, struct())), "LP"};
            for k = 1:size(good, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, good{k, 1}, good{k, 2});
                testCase.verifyEmpty(rec.Failures);
            end
            % A point without Iterate is read with k = 1, so the 2-cycle point fails
            % F(x) = x as well as the PD test.
            bad = { ...
                mapMimic(1, 0.5, r, z, r, 1, special("LP", 0, 0.5, struct())), "LP", 1, "LP points det(DF^k - I)"; ...
                mapMimic(1, 0.5, r, z, r, 1, special("BP", 0, 0.5, struct())), "BP", 1, "BP points sigma_min"; ...
                mapMimic(1, 0.5, 3.2, cyclePoint(3.2), 4 + 2*3.2 - 3.2^2, 2, bare), "PD", 2, "PD points F^k(x) = x"; ...
                mapMimic(1, 0.5, r, z, r, 1, none), "BP", 1, "BP points found"};
            for k = 1:size(bad, 1)
                rec = figproof.internal.RecordingCase;
                figproof.map(rec, inst, bad{k, 1}, bad{k, 2});
                testCase.verifyNumElements(rec.Failures, bad{k, 3}, bad{k, 4});
                testCase.verifyTrue(contains(rec.Failures(1), bad{k, 4}), bad{k, 4});
            end
        end

        function mapAndCycleVerifiersRefuseBadInstances(testCase)
            flow = flow843Instance();
            logi = logisticMapInstance();
            lc = cycleMimic("LC", [-0.95; -0.9], [6.3; 7], [-0.9; 1]);
            rec = figproof.internal.RecordingCase;
            testCase.verifyError(@() figproof.map(rec, flow, struct(), "orbit"), ...
                "figproof:badInstance", "map on a flow");
            testCase.verifyError(@() figproof.cycle(rec, logi, lc, Group = "Cycles"), ...
                "figproof:badInstance", "cycle on a map");
            testCase.verifyError(@() figproof.homoclinic(rec, logi, homMimic(zeros(2, 2)), ...
                Group = "Homoclinic"), "figproof:badInstance", "homoclinic on a map");
            testCase.verifyError(@() figproof.cycle(rec, flow, lc), ...
                "figproof:badInstance", "cycle without a group");
            testCase.verifyError(@() figproof.cycle(rec, flow, lc, Group = "Homoclinic"), ...
                "figproof:badInstance", "cycle without a closure claim");
            testCase.verifyError(@() figproof.homoclinic(rec, flow, homMimic(zeros(2, 2)), ...
                Group = "Cycles"), "figproof:badInstance", "homoclinic without an oracle claim");
            testCase.verifyError(@() figproof.map(rec, logi, struct("Label", "H", "U", 0, "P", 0.5), ...
                "fixed"), "figproof:badInstance", "fixed on an H point");
            lp = mapMimic(1, 0.5, 1, 0, 1, 1, special("BP", 0, 1, struct()));
            lp.Type = "LP";
            testCase.verifyError(@() figproof.map(rec, logi, lp, "BP"), ...
                "figproof:badInstance", "BP on an LP branch");
            testCase.verifyEmpty(rec.Failures);
        end
```

At the end of the file, after the local function `special`, append these eight local helpers:

```matlab

function inst = logisticMapInstance()
% The logistic map x -> r x (1 - x) at r = 0.5.
import figproof.internal.claim
inst = struct("figure", "0.0.12", "theorems", "T7", ...
    "f", @(x, p) p(1)*x*(1 - x), "J", @(x, p) p(1)*(1 - 2*x), ...
    "pbase", 0.5, "pnames", "r", "box", [0 1], ...
    "pbox", [0.3 3.6], "isMap", true, "claims", [], "move", "count");
inst.claims = claim("count", "Branch", @(o) numel(o.Specials), 1, AbsTol = 0.5);
end

function inst = henonInstance()
% The Henon map (x, y) -> (1 - a x^2 + y, b x) at a = 1.4, b = 0.3.
import figproof.internal.claim
f = @(x, p) [1 - p(1)*x(1)^2 + x(2); p(2)*x(1)];
J = @(x, p) [-2*p(1)*x(1) 1; p(2) 0];
inst = struct("figure", "0.0.13", "theorems", "T7", "f", f, "J", J, ...
    "pbase", [1.4; 0.3], "pnames", {["a" "b"]}, "box", [-1.5 1.5; -0.4 0.4], ...
    "pbox", [0.5 1.5; 0.1 0.5], "isMap", true, "claims", [], "move", "count");
inst.claims = claim("count", "Result", @(o) size(o.Final, 2), 4, AbsTol = 0.5);
end

function inst = flow843Instance()
% x' = y, y' = mu y + x - x^2 + c x y at (mu, c) = (-0.9, 1).
import figproof.internal.claim
f = @(x, p) [x(2); p(1)*x(2) + x(1) - x(1)^2 + p(2)*x(1)*x(2)];
J = @(x, p) [0 1; 1 - 2*x(1) + p(2)*x(2), p(1) + p(2)*x(1)];
inst = struct("figure", "0.0.14", "theorems", "T6", "f", f, "J", J, ...
    "pbase", [-0.9; 1], "pnames", {["mu" "c"]}, "box", [-1 2; -1.5 1.5], ...
    "pbox", [-1.5 -0.5; 0.5 1.5], "isMap", false, "claims", [], "move", "closure count");
inst.claims = [ ...
    claim("closure count", "Cycles", @(o) numel(o.Period), 2, AbsTol = 0.5), ...
    claim("oracle rows", "Homoclinic", @(o) size(o.Alpha, 1), 2, AbsTol = 0.5)];
end

function lc = cycleMimic(type, alpha, period, p)
% A struct with the Branch properties cycle reads.
none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
lc = struct("Type", type, "FreeIndex", 1, "P", p, "Alpha", alpha, ...
    "Period", period, "Specials", none);
end

function hom = homMimic(x0)
% A struct with the Branch properties homoclinic reads, at (mu, c) = (-0.9, 1).
none = struct("Label", {}, "U", {}, "P", {}, "Data", {});
hom = struct("Type", "HOM", "FreeIndex", [1 2], "P", [-0.9; 1], ...
    "Alpha", [-0.9 1; -0.9 1], "X0", x0, "Specials", none);
end

function ens = henonImage()
% A struct with the EnsembleResult properties map "image" reads: one step
% of the Henon map at a = 1.4, b = 0.3 from four start points.
x0 = [0 0.5 -0.5 1; 0 0.1 -0.1 0.2];
ens = struct("X0", x0, "P", repmat([1.4; 0.3], 1, 4), "Job", struct("TSpan", [0 1]), ...
    "Final", [1 - 1.4*x0(1, :).^2 + x0(2, :); 0.3*x0(1, :)]);
end

function br = mapMimic(free, p, alpha, u, ev, k, sp)
% A struct with the Branch properties map reads; points(label) filters SP.
br = struct("Type", "EP", "FreeIndex", free, "P", p, "Alpha", alpha, "U", u, ...
    "Eigenvalues", ev, "Iterate", k, "Specials", sp, ...
    "points", @(label) sp(string({sp.Label}) == label));
end

function x = cyclePoint(r)
% One point of the 2-cycle of the logistic map, from
% r^2 x^2 - r (r + 1) x + (r + 1) = 0.
x = ((r + 1) + sqrt((r - 3)*(r + 1)))/(2*r);
end
```

Name-value arguments inside an anonymous function (`@() figproof.cycle(..., Group = "Cycles")`) need R2021a or later; R2026b is the floor here.

- [ ] **Step 2: Run the test class and see the new tests fail**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 34 failed 7` and `incomplete` from 0 to 7. A test that errors outside `verifyError` counts as both failed and incomplete (ruling 37). The seven new tests fail with `Undefined function` or `Unable to resolve the name` errors for `figproof.cycle`, `figproof.homoclinic` and `figproof.map`.

- [ ] **Step 3: Write the verifiers**

`tests/+figproof/+internal/requireClaim.m`:

```matlab
function requireClaim(inst, group, word, verifier)
% REQUIRECLAIM Refuse a verifier call whose group holds no claim naming WORD.
%   figproof.internal.requireClaim(INST, GROUP, WORD, VERIFIER) raises
%   figproof:badInstance unless GROUP is nonempty and a claim of INST on
%   GROUP has WORD in its label. A verifier that checks only structure uses
%   it so that the instance must carry the oracle claim (ruling 36).
arguments
    inst (1,1) struct
    group (1,1) string
    word (1,1) string
    verifier (1,1) string
end
cs = inst.claims;
if group == "" || ~any([cs.Group] == group & contains([cs.Label], word))
    error("figproof:badInstance", "Figure %s: %s needs a %s claim on a group.", ...
        inst.figure, verifier, word);
end
end
```

`tests/+figproof/cycle.m`:

```matlab
function cycle(tc, inst, lc, options)
% CYCLE Verify T6 on a branch of limit cycles of a flow.
%   figproof.cycle(TC, INST, LC, Group = G) checks the structure of the LC
%   branch: its type, at least one cycle, a finite positive period per row,
%   finite Alpha, and the fixed parameters at pbase. The orbit itself (ode45
%   closure and midpoint from the first mesh point, and the first period
%   against 2 pi/omega) is checked by the claims of group G, which must hold
%   a claim whose label names the closure (ruling 36). It ends with
%   figproof.claims(TC, INST, LC, G).
arguments
    tc
    inst (1,1) struct
    lc
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: cycle needs a flow.", inst.figure);
end
figproof.internal.requireClaim(inst, options.Group, "closure", "cycle");
name = inst.figure + " T6 ";
figproof.internal.fixedParams(tc, inst, lc, Label = name + "parameters");
figproof.internal.check(tc, string(lc.Type) == "LC", true, Label = name + "type LC");
m = size(lc.Alpha, 1);
figproof.internal.check(tc, m > 0, true, Label = name + "cycles found");
if m == 0
    return
end
T = lc.Period(:);
figproof.internal.check(tc, numel(T) == m && all(isfinite(T)) && all(T > 0), true, ...
    Label = name + "periods positive");
figproof.internal.check(tc, all(isfinite(lc.Alpha), "all"), true, Label = name + "Alpha finite");
figproof.claims(tc, inst, lc, options.Group);
end
```

`tests/+figproof/homoclinic.m`:

```matlab
function homoclinic(tc, inst, hom, options)
% HOMOCLINIC Verify T6 on a branch of homoclinic orbits of a flow.
%   figproof.homoclinic(TC, INST, HOM, Group = G) checks the structure of
%   the HOM branch: its type, at least one row, finite Alpha, one saddle
%   X0 per row, and at each row f = 0 at X0 with eigenvalues of J whose
%   real parts have both signs, at that row's parameters. The parameter
%   itself is checked against the manifold-splitting oracle by the claims
%   of group G, which must hold a claim whose label names the oracle
%   (ruling 36). It ends with figproof.claims(TC, INST, HOM, G).
arguments
    tc
    inst (1,1) struct
    hom
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if inst.isMap
    error("figproof:badInstance", "Figure %s: homoclinic needs a flow.", inst.figure);
end
figproof.internal.requireClaim(inst, options.Group, "oracle", "homoclinic");
t = figproof.internal.tol();
name = inst.figure + " T6 ";
figproof.internal.fixedParams(tc, inst, hom, Label = name + "parameters");
figproof.internal.check(tc, string(hom.Type) == "HOM", true, Label = name + "type HOM");
m = size(hom.Alpha, 1);
figproof.internal.check(tc, m > 0, true, Label = name + "rows found");
if m == 0
    return
end
figproof.internal.check(tc, all(isfinite(hom.Alpha), "all"), true, Label = name + "Alpha finite");
ok = size(hom.X0, 1) == m;
figproof.internal.check(tc, ok, true, Label = name + "saddles per row");
if ok
    fGap = zeros(1, m); saddle = false(1, m);
    for i = 1:m
        x = hom.X0(i, :).';
        p = figproof.internal.rowParams(inst, hom.FreeIndex, hom.Alpha(i, :));
        fGap(i) = max(abs(inst.f(x, p)));
        re = real(eig(inst.J(x, p)));
        saddle(i) = any(re > 0) && any(re < 0);
    end
    figproof.internal.bound(tc, max(fGap, [], "includenan"), t.f, ...
        Label = name + "saddle f = 0 [tol f]");
    figproof.internal.check(tc, all(saddle), true, Label = name + "saddle eigenvalues");
end
figproof.claims(tc, inst, hom, options.Group);
end
```

`tests/+figproof/map.m`:

```matlab
function map(tc, inst, obj, kind, options)
% MAP Verify T7 on an orbit, image, fixed points or special points of a map.
%   figproof.map(TC, INST, OBJ, KIND, Group = G) checks OBJ against the
%   instance's own map INST.f and Jacobian INST.J:
%     "orbit"  OBJ is a Trajectory: each row of X is f of the row before.
%     "image"  OBJ is an EnsembleResult: Final is F^s of X0, s the steps.
%     "fixed"  OBJ is an EP branch or an EP Point: F^k(x) = x on every row,
%              and the multipliers equal eig of DF^k, k = OBJ.Iterate.
%     "LP", "BP", "PD"  each special point of that label on an EP branch:
%              F^k(x) = x, and det(DF^k - I), the smallest singular value
%              of [DF^k - I, dF^k/dp] or det(DF^k + I) is zero.
%   The fixed parameters must equal pbase. With a nonempty G it ends with
%   figproof.claims(TC, INST, OBJ, G).
arguments
    tc
    inst (1,1) struct
    obj
    kind (1,1) string {mustBeMember(kind, ["orbit" "image" "fixed" "LP" "BP" "PD"])}
    options.Group (1,1) string = ""
end
figproof.internal.validateInstance(inst);
if ~inst.isMap
    error("figproof:badInstance", "Figure %s: map needs a map.", inst.figure);
end
t = figproof.internal.tol();
name = inst.figure + " T7 ";
switch kind
    case "orbit"
        ok = orbitOf(tc, inst, obj, t, name);
    case "image"
        ok = imageOf(tc, inst, obj, t, name);
    case "fixed"
        ok = fixedOf(tc, inst, obj, t, name);
    otherwise
        ok = specialOf(tc, inst, obj, t, name, kind);
end
if ok && options.Group ~= ""
    figproof.claims(tc, inst, obj, options.Group);
end
end

function ok = orbitOf(tc, inst, tr, t, name)
ok = false;
figproof.internal.fixedParams(tc, inst, tr, Label = name + "parameters");
X = tr.X;
m = size(X, 1);
figproof.internal.check(tc, m >= 2, true, Label = name + "orbit steps");
if m < 2
    return
end
F = zeros(m - 1, size(X, 2));
for i = 1:m - 1
    F(i, :) = reshape(inst.f(X(i, :).', tr.P(:)), 1, []);
end
figproof.internal.check(tc, X(2:end, :), F, RelTol = t.iterate, ...
    Label = name + "orbit iterates [tol iterate]");
ok = true;
end

function ok = imageOf(tc, inst, ens, t, name)
ok = false;
s = ens.Job.TSpan(2) - ens.Job.TSpan(1);
whole = s >= 1 && s == round(s);
figproof.internal.check(tc, whole, true, Label = name + "image steps");
if ~whole
    return
end
figproof.internal.fixedParams(tc, inst, struct("P", ens.P(:, 1)), Label = name + "parameters");
figproof.internal.check(tc, all(ens.P == ens.P(:, 1), "all"), true, ...
    Label = name + "parameters shared");
same = isequal(size(ens.Final), size(ens.X0));
figproof.internal.check(tc, same, true, Label = name + "image size");
if ~same
    return
end
gap = zeros(1, size(ens.X0, 2));
for j = 1:size(ens.X0, 2)
    y = figproof.internal.iterateMap(inst, ens.X0(:, j), ens.P(:, j), s);
    gap(j) = max(abs(y - ens.Final(:, j)));
end
figproof.internal.bound(tc, max(gap, [], "includenan"), t.image, ...
    Label = name + "image [tol image]");
ok = true;
end

function ok = fixedOf(tc, inst, obj, t, name)
ok = false;
if has(obj, "Alpha") && has(obj, "Type") && string(obj.Type) == "EP"
    m = size(obj.U, 1);
    X = cell(1, m); P = cell(1, m);
    for i = 1:m
        X{i} = obj.U(i, :).';
        P{i} = figproof.internal.rowParams(inst, obj.FreeIndex, obj.Alpha(i, :));
    end
    Ev = obj.Eigenvalues;
elseif has(obj, "Label") && string(obj.Label) == "EP"
    m = 1;
    X = {obj.U(:)};
    P = {obj.P(:)};
    Ev = reshape(obj.Eigenvalues, 1, []);
else
    error("figproof:badInstance", "Figure %s: map fixed needs an EP branch or an EP point.", ...
        inst.figure);
end
k = iterateOf(obj);
figproof.internal.fixedParams(tc, inst, obj, Label = name + "parameters");
figproof.internal.check(tc, m > 0, true, Label = name + "fixed rows found");
if m == 0
    return
end
evOk = size(Ev, 1) == m;
figproof.internal.check(tc, evOk, true, Label = name + "fixed multiplier rows");
fGap = zeros(1, m); eGap = zeros(1, m);
for i = 1:m
    [y, Jm] = figproof.internal.iterateMap(inst, X{i}, P{i}, k);
    fGap(i) = max(abs(y - X{i}));
    if evOk
        eGap(i) = figproof.internal.eigGap(eig(Jm), Ev(i, :));
    end
end
figproof.internal.bound(tc, max(fGap, [], "includenan"), t.f, ...
    Label = name + "fixed F^k(x) = x [tol f]");
if evOk
    figproof.internal.bound(tc, max(eGap, [], "includenan"), t.eig, ...
        Label = name + "fixed multipliers [tol eig]");
end
ok = true;
end

function ok = specialOf(tc, inst, br, t, name, kind)
ok = false;
if ~(has(br, "Type") && string(br.Type) == "EP")
    error("figproof:badInstance", "Figure %s: map %s needs an EP branch.", inst.figure, kind);
end
figproof.internal.fixedParams(tc, inst, br, Label = name + "parameters");
what = kind + " points ";
pts = br.points(kind);
figproof.internal.check(tc, numel(pts) > 0, true, Label = name + what + "found");
if isempty(pts)
    return
end
fGap = zeros(1, numel(pts)); g = zeros(1, numel(pts));
for i = 1:numel(pts)
    x = pts(i).U(:); p = pts(i).P(:); k = iterateOf(pts(i)); n = numel(x);
    [y, Jm] = figproof.internal.iterateMap(inst, x, p, k);
    fGap(i) = max(abs(y - x));
    switch kind
        case "LP"
            g(i) = abs(det(Jm - eye(n)));
        case "PD"
            g(i) = abs(det(Jm + eye(n)));
        otherwise
            e = 1e-6; dp = zeros(size(p)); dp(br.FreeIndex(1)) = e;
            gp = (figproof.internal.iterateMap(inst, x, p + dp, k) - ...
                figproof.internal.iterateMap(inst, x, p - dp, k))/(2*e);
            g(i) = min(svd([Jm - eye(n), gp]));
    end
end
figproof.internal.bound(tc, max(fGap, [], "includenan"), t.f, ...
    Label = name + what + "F^k(x) = x [tol f]");
test = struct("LP", "det(DF^k - I)", "BP", "sigma_min", "PD", "det(DF^k + I)");
figproof.internal.bound(tc, max(g, [], "includenan"), t.test, ...
    Label = name + what + test.(kind) + " [tol test]");
ok = true;
end

function tf = has(o, f)
% True when O has the property or struct field F.
tf = isprop(o, f) || (isstruct(o) && isfield(o, f));
end

function k = iterateOf(o)
% The iterate k of a map branch or point; 1 when O has none.
try
    k = o.Iterate;
catch
    k = 1;
end
end
```

The tests of T7 follow from the definitions. A fixed point of F^k has a multiplier at +1 exactly when det(DF^k - I) = 0, and at -1 exactly when det(DF^k + I) = 0, where DF^k is the chain-rule product of the Jacobians along the orbit that `iterateMap` returns. A branch point is a rank drop of the n-by-(n+1) matrix [DF^k - I, dF^k/dp], so its smallest singular value is zero; dF^k/dp is a central difference in the first free parameter with step 1e-6. A saddle of a flow has eigenvalues of J with real parts of both signs. `cycle` and `homoclinic` check only structure, since the orbit oracles (ode45 closure for 9.5.1, manifold splitting for 8.4.3) live in the claims; `requireClaim` makes the call fail unless the group holds that claim (ruling 36), and the labels `closure and midpoint` (9.5.1) and `mu against the oracle` (8.4.3) satisfy it. `map` with an empty `Group` runs no claims, so 10.3.4 calls `figproof.claims` once per group itself, because its claims index `o(1)` and `o(2)` of a branch array. A k-cycle branch stores the multipliers of F^k in `Eigenvalues`, and its points carry `Iterate`, so the 2-cycle PD point is checked with k = 2. `bound` takes the maximum with `"includenan"`, so a NaN residual fails.

- [ ] **Step 4: Run the test class and see it pass**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 41 failed 0 incomplete 0` with pckern staged, or `passed 38 failed 0 incomplete 3` without it (the two `tieRhs` tests and `everyInstanceTiesToItsModel` skip).

- [ ] **Step 5: Migrate the five check methods**

Replace the whole method `check_fig_9_5_1` (from its signature through its `end`, as Task 5 left it) with:

```matlab
        function inst = check_fig_9_5_1(testCase, out)
            % At C+- = (+-sqrt(b(r-1)), +-sqrt(b(r-1)), r-1) the Jacobian of the
            % Lorenz equations has the characteristic polynomial
            %   lambda^3 + (sigma + b + 1) lambda^2 + b(sigma + r) lambda + 2 b sigma (r - 1).
            % A cubic l^3 + p l^2 + q l + s has roots +-i omega when p q = s, with
            % omega^2 = q. Here p q = s reads (sigma + b + 1)(sigma + r) = 2 sigma (r - 1),
            % so r_H = sigma (sigma + b + 3)/(sigma - b - 1). With sigma = 10 and
            % b = 8/3: r_H = 470/19, omega^2 = b (sigma + r_H) = 1760/19 and the third
            % root is -p = -41/3. The first cycles have period near 2 pi/omega.
            % Cycle oracle: ode45 from the first mesh point over one period must close
            % the orbit and pass the mesh midpoint.
            inst = figproof.inst.fig_9_5_1(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            figproof.cycle(testCase, inst, out.Cycles, Group = "Cycles");
        end
```

Replace the whole method `check_fig_8_4_3` (from its signature, which Task 4 changed to return `inst`, through its `end`) with:

```matlab
        function inst = check_fig_8_4_3(testCase, out)
            % Equilibria: y = 0 and x - x^2 = 0, so (0, 0) and (1, 0). At (1, 0) the
            % Jacobian is [0 1; -1 mu + c]; with c = 1, tau = mu + 1 and Delta = 1, so
            % the Hopf point is at mu = -1 with omega = 1. The cycles grow from there
            % until they meet the saddle at the origin at mu_c. Oracle for mu_c: fzero
            % of figproof.internal.splitDistance over the bracket in Values.
            % The checks on the H point read the refined point (Point.P), since
            % Point.Index is the neighbouring grid row.
            % The bracket in Values holds a sign change only for rows whose mu is
            % inside it. The last HOM point (c = 1.1, mu about -0.95268) is outside,
            % so the oracle claim takes the first row and the last row whose mu is at
            % least bracket(1) + 1e-4, the asserted AbsTol, so the oracle root cannot
            % sit at the bracket edge (figproof.internal.homRows).
            inst = figproof.inst.fig_8_4_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.locus(testCase, inst, out.Branch, "H", Group = "Branch");
            figproof.homoclinic(testCase, inst, out.Homoclinic, Group = "Homoclinic");
            hom = out.Homoclinic;
            fprintf("strogatz-info 8.4.3 HOM points %d, last c %.6g mu %.6g, LC index %d\n", ...
                size(hom.Alpha, 1), hom.Alpha(end, 2), hom.Alpha(end, 1), out.Index);
        end
```

Replace the whole method `check_fig_10_1_3` (from its signature, which Task 4 changed to return `inst`, through its `end`) with:

```matlab
        function inst = check_fig_10_1_3(testCase, out)
            % The map is x(n+1) = cos x(n). Each returned iterate must be the cosine of
            % the one before. A fixed point solves x = cos x (oracle: fzero), and its
            % multiplier is the derivative -sin x*. cobweb must return the same
            % iterates as simulate over [0 N] and draw its four tagged parts.
            inst = figproof.inst.fig_10_1_3(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.map(testCase, inst, out.Trajectory, "orbit", Group = "Trajectory");
            figproof.map(testCase, inst, out.Point, "fixed", Group = "Point");
        end
```

Replace the whole method `check_fig_10_3_4` (from its signature, which Task 4 changed to return `inst`, through its `end`) with:

```matlab
        function inst = check_fig_10_3_4(testCase, out)
            % F(x) = r x (1 - x), F'(x) = r (1 - 2x). Fixed points: x = 0 with
            % multiplier r, and x* = 1 - 1/r with multiplier r (1 - 2 + 2/r) = 2 - r.
            % So the branch point (multiplier 1 on both) is at r = 1, and x* has a
            % multiplier of -1 at r = 3, where x* = 2/3.
            % A 2-cycle {p, q} solves F(F(x)) = x without F(x) = x; dividing out the
            % fixed points leaves r^2 x^2 - r (r + 1) x + (r + 1) = 0, so
            % p + q = (r + 1)/r and p q = (r + 1)/r^2. Its multiplier is
            % F'(p) F'(q) = r^2 (1 - 2(p + q) + 4 p q) = -r^2 + 2r + 4, which is -1 at
            % r^2 - 2r - 5 = 0, r = 1 + sqrt(6).
            % The claims read the refined parameters (Point.P), since Point.Index is
            % the grid row next to the point.
            inst = figproof.inst.fig_10_3_4(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            t = out.Transcritical;
            d = out.Doubling;
            figproof.map(testCase, inst, t(1), "BP");
            for k = 1:numel(t)
                figproof.map(testCase, inst, t(k), "fixed");
            end
            figproof.map(testCase, inst, d(1), "PD");
            figproof.map(testCase, inst, d(2), "PD");
            for k = 1:numel(d)
                figproof.map(testCase, inst, d(k), "fixed");
            end
            figproof.claims(testCase, inst, t, "Transcritical");
            figproof.claims(testCase, inst, d, "Doubling");
        end
```

Replace the whole method `check_fig_12_2_2` (from its signature, which Task 4 changed to return `inst`, through its `end`) with:

```matlab
        function inst = check_fig_12_2_2(testCase, out)
            % One step of the Henon map x' = 1 - a x^2 + y, y' = b x, applied to every
            % start point as array arithmetic, is the oracle for the ensemble image.
            inst = figproof.inst.fig_12_2_2(out.Values);
            figproof.tieRhs(testCase, inst, out.Model);
            figproof.map(testCase, inst, out.Result, "image", Group = "Result");
        end
```

Then delete the two local functions at the end of `tests/StrogatzFigureTest.m`: everything from the blank line before `function d = splitDistance(mu, c)` through the last `end` of `yZero`, which ends the file. The file then ends with the `end` of the classdef. The 8.4.3 instance calls `figproof.internal.splitDistance` (Task 3), so nothing in the file uses the local copies any more.

Run: `cd <worktree> && F=tests/StrogatzFigureTest.m; grep -c "inst = \[\];" $F; grep -c "figproof.locus(" $F; grep -c "figproof.cycle(" $F; grep -c "figproof.homoclinic(" $F; grep -c "figproof.map(" $F; grep -c '^function d = splitDistance\|^function \[value' $F`
Expected: `0`, `9`, `1`, `1`, `8`, `0`.

- [ ] **Step 6: Run the figure tests**

Restage first, since the figure tests need the engine:

Run: `cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"`
Expected: the build ends without an error.

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/figure.log`
Expected: 28 tests, 27 passed, 0 failed, 1 incomplete (the 6.4.7 app row with Plot = true, skipped by design, as in slice 0).

- [ ] **Step 7: Read the probe and freeze the project tolerances**

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -cE '^figproof-moved .* caught$'; grep -c 'skipped (not migrated)' <scratch>/figure.log; sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | grep -E '^figproof-(check|bound|params) .* FAIL'`
Expected: `12`, then `0`, then exactly twelve FAIL lines, one per moved claim: `2.2.6 root`, `9.3.2 end time`, `6.4.7 equilibria`, `5.2.8 T`, `3.4.2 BP r`, `3.6.2 LP h`, `8.3.4 H b`, `9.5.1 H r`, `8.4.3 H mu`, `10.1.3 fixed point`, `10.3.4 PD r` and `12.2.2 image [tol image]`. Any other FAIL line, or a `missed` line, is a bug to fix before going on. A FAIL at a book tolerance (a claim) is stopped and recorded, never loosened (ruling 21 and rule 9 of CLAUDE.md). The same holds for a FAIL of `10.3.4 T7 PD points F^k(x) = x` on `d(2)`: record it and stop.

Every figure now runs a verifier, so this is the one measurement of `[tol f]`, `[tol test]` and `[tol cusp]` over all of their inputs (spec L167, ruling 34). Read the worst residual of each over the real figures (the toy figures `0.0.*` are left out):

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/figure.log | /usr/bin/grep -E '^figproof-bound .*\[tol (f|test|cusp)\]' | awk '$2 !~ /^0\.0\./ { tag = $0; sub(/.*\[tol /, "", tag); sub(/\].*/, "", tag); for (i = 1; i < NF; i++) if ($i == "max") v = $(i + 1) + 0; if (!(tag in w) || v > w[tag]) { w[tag] = v; fig[tag] = $2 } } END { for (g in w) printf "%s worst %.3g (%s)\n", g, w[g], fig[g] }'`
Expected: three lines, `f worst ...`, `test worst ...` and `cusp worst ...`, each naming the figure that set it. The check `f' nonzero [tol test]` prints a check line, not a bound line, so it is not in this list.

Apply the freeze rule to each of the three fields in `tests/+figproof/+internal/tol.m`. If the worst residual is under the start value, the value stays. If not, set the value to the smallest power of ten at least 10 times the worst residual and add one sentence on why the start was too tight. Either way, replace the comment `% Start: ... Freeze: Task 6.` on that line with `% Frozen <date of the run>: worst <gap> (<figure>), margin <m>.`, where the margin is the value over the worst residual (`Inf` when the worst residual is 0). From then on the no-change rule applies to all three. Do not change `tieF` and `tieJ` (frozen in Task 3) or `eig`, `iterate` and `image` (old values, kept), and do not change any claim tolerance.

If a value rises above `1e-6`, the shifted-U case of `mapChecksFixedPoints` (its worst gap, |1 − r| times 1e-6 at r = 2.5, is 1.5e-6) no longer fails; stop and ask instead of changing the test (the advisor answers for the owner). Otherwise rerun Step 4 and then Step 6 with the frozen values; both must pass as before. Ask before the commit, with the three worst residuals and margins (the advisor answers for the owner); the owner confirms the frozen values.

- [ ] **Step 8: Add the mapping rows**

Append to `books/strogatz/PROOFS.md`, under the Mapping table header. The 9.5.1 rows from Task 5 already name its T6 claims, so they are not repeated:

```bash
cd <worktree> && cat >> books/strogatz/PROOFS.md <<'ROWS'
| 8.4.3 | one H point | claim, and the H points step of `locus` | T5 | `H count` |
| 8.4.3 | H parameter against mu = -c, AbsTol 1e-6 | claim, and the trace step of `locus` | T5 | `H mu` |
| 8.4.3 | omega against 1, AbsTol 1e-6 | claim, and the omega step of `locus` | T5 | `H omega` |
| 8.4.3 | c on the first HOM row against c, AbsTol 1e-8 | claim | T6 | `c at start` |
| 8.4.3 | mu on the first HOM row and the last HOM row with mu at least bracket(1) + 1e-4, against the ode45 manifold-splitting oracle, AbsTol 1e-4 (ruling 50) | claim, and the saddle steps of `homoclinic` | T6 | `mu against the oracle` |
| 10.1.3 | N + 1 iterates | claim | T7 | `iterate count` |
| 10.1.3 | each iterate against cos of the one before, RelTol 1e-15 | claim, and the orbit step of `map` | T7 | `iterates [tol iterate]` |
| 10.1.3 | cobweb orbit equals the trajectory, and its four tags drawn | claim | T7 | `cobweb` |
| 10.1.3 | fixed point against fzero of x - cos x, AbsTol 1e-12 | claim, and the fixed step of `map` | T7 | `fixed point` |
| 10.1.3 | multiplier against -sin x*, AbsTol 1e-12 | claim, and the fixed multipliers step of `map` | T7 | `multiplier` |
| 10.3.4 | one BP point on the branch x = 0 | claim, and the BP points step of `map` | T7 | `BP count` |
| 10.3.4 | BP parameter against r = 1, AbsTol 1e-6 | claim | T7 | `BP r` |
| 10.3.4 | U against 1 - 1/r on the x* branch, AbsTol 1e-9 | claim, and the fixed step of `map` | T7 | `x* branch` |
| 10.3.4 | multipliers there against 2 - r, AbsTol 1e-8 | claim, and the fixed multipliers step of `map` | T7 | `x* multiplier` |
| 10.3.4 | the x* branch reaches the end of its bounds | claim | T7 | `reaches r` |
| 10.3.4 | one PD point on the x* branch | claim, and the PD points step of `map` | T7 | `PD count` |
| 10.3.4 | PD parameter against r = 3, AbsTol 1e-6 | claim | T7 | `PD r` |
| 10.3.4 | PD point against x = 2/3, AbsTol 1e-6 | claim | T7 | `PD x` |
| 10.3.4 | U against 1 - 1/r on the doubling start branch, AbsTol 1e-9 | claim, and the fixed step of `map` | T7 | `fixed branch` |
| 10.3.4 | the switched branch has Iterate 2 | claim | T7 | `iterate` |
| 10.3.4 | the 2-cycle closes under F^2, AbsTol 1e-9 | claim, and the fixed step of `map` with k = 2 | T7 | `2-cycle closure` |
| 10.3.4 | one PD point on the 2-cycle branch | claim, and the PD points step of `map` with k = 2 | T7 | `PD2 count` |
| 10.3.4 | PD2 parameter against r = 1 + sqrt(6), AbsTol 1e-6 | claim | T7 | `PD2 r` |
| 12.2.2 | Final has size [2 n^2] | claim | T7 | `final size` |
| 12.2.2 | Final against one step of the map formula, AbsTol 1e-14 | claim, and the image step of `map` | T7 | `image [tol image]` |
ROWS
tail -3 books/strogatz/PROOFS.md
```

Expected: the `PD2 r` row of 10.3.4, then the two rows of 12.2.2.

- [ ] **Step 9: Run the four checks**

Run: `cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check`
Expected: 2995 passed, 0 failed, 26 ignored; `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 10: Commit**

```bash
cd <worktree> && git add tests/FigproofTest.m tests/+figproof tests/StrogatzFigureTest.m books/strogatz/PROOFS.md && git -c user.name=Nubayat commit -m "Add the T6 and T7 verifiers and migrate the last four figure checks"
```

`tests/+figproof/+internal/tol.m` changes in this task (Step 7 replaces the three Start comments even when no value moves); it is inside `tests/+figproof` and goes into this commit.

Do not push. The push rule in Global Constraints applies.

---

### Task 7: The sampled proof test

**Files:**
- Create: `tests/StrogatzProofSampleTest.m`
- Modify: `tests/+figproof/+inst/fig_5_2_8.m`, `tests/+figproof/+inst/fig_6_4_7.m` and `tests/+figproof/+inst/fig_8_4_3.m`: claims, header lines and local functions only
- Modify: `books/strogatz/PROOFS.md`: mapping rows only (ruling 28)

**Interfaces:**
- Consumes (Tasks 2 to 6): `figproof.internal.ContextCase(inner, context)` (forwards only `verifyTrue(ok, diag)`, as `context + ": " + diag`), `figproof.internal.countedSolve(fn)` (returns `[ok, value, id]`; catches only `phasecont:engine:numeric` and rethrows every other error), `figproof.tieRhs(tc, inst, model)`, `figproof.equilibrium1d`, `figproof.linearType`, `figproof.equilibria`, `figproof.trajectory`, `figproof.locus(tc, inst, curve, kind, Group = g)`, `figproof.cycle(tc, inst, lc, Group = g)` (raises `figproof:badInstance` with "Figure %s: cycle needs a closure claim on a group." when `g` holds no claim whose label contains `closure` or `oracle`), `figproof.map(tc, inst, obj, kind, Group = g)` (no claims when `g` is empty), `figproof.claims` (raises `figproof:badInstance` with "Figure %s has no %s claim." when the group is empty), `figproof.internal.claim(label, group, actual, expected, AbsTol =, RelTol =, Kind =)`, `figproof.internal.cycleClosure(inst, lc, i)` (a 1x2 row: the relative closure gap and the midpoint gap of cycle `i` under ode45 at 1e-12), and the twelve instances `figproof.inst.fig_*` with the value fields they read. From the toolbox: `phasecont.equilibrium(m, x0, Params =, Iterate =)`, `phasecont.simulate`, `phasecont.continuation`, `phasecont.ensemble`, `Branch.points(label)`, `Branch.Period`, `Branch.Alpha`, `Point.U`, `Point.Stable`, `Point.classify()` (a struct with fields `T`, `D` and `Type`). From `books/strogatz/figures`: `strogatzModel(name)`.
- Produces: the test class `StrogatzProofSampleTest` with eleven sampled tests named after their figures (`fig_2_2_6` and so on) and `notSampled`; the print line `figproof-sample-time <row> <s> s, <c> converged, <n> not converged, <r> rejected` per sampled test and `figproof-sample-skip <figure> <what>: <reason>` from `notSampled`. Task 9 reads the cold total for the STATUS budget.

Rows, seeds and draws (the seed is the row number):

| Row | Figure | Theorem | Model | Draws | Newton row |
|---|---|---|---|---|---|
| 1 | 2.2.6 | T1 | `cosine_flow.ode` | 20 | yes |
| 2 | 5.2.8 | T2 | `damped_oscillator.ode` | 20 | yes |
| 3 | 6.4.7 | T3 | `rabbits_sheep.ode` | 20 | yes |
| 4 | 9.3.2 | T4 | `lorenz.ode` | 20 | no |
| 5 | 3.6.2 | T5 | `imperfect.ode` | 7 | no |
| 6 | 8.3.4 | T5 | `chemical_oscillator.ode` | 7 | no |
| 7 | 9.5.1 | T5 | `lorenz.ode` | 6 | no |
| 8 | 8.4.3 | T6 | `homoclinic.ode` | 10 | no |
| 9 | 10.3.4 | T7 | `logistic_map.ode` | 20 | yes |
| 10 | 10.1.3 | T7 | `cosine_map.ode` | 10 | yes |
| 11 | 12.2.2 | T7 | `henon_map.ode` | 10 | no |

That is 150 draws. 3.4.2 and the 8.4.3 homoclinic curve are not sampled; `notSampled` prints why and checks that the eleven rows plus 3.4.2 are exactly the twelve manifest figures.

- [ ] **Step 1: Write the test class**

Create `tests/StrogatzProofSampleTest.m`:

```matlab
classdef StrogatzProofSampleTest < matlab.unittest.TestCase
    % STROGATZPROOFSAMPLETEST The general proofs on random members of each figure's family.
    %   Each test draws from RandStream("twister", Seed = k), where k is
    %   the row number 1 to 11, so every run draws the same 150 sets. On a
    %   Newton row (rows 1, 2, 3, 9 and 10) a solve that fails with
    %   phasecont:engine:numeric is counted as not converged. On the other
    %   rows that error fails the test, and any other engine error fails
    %   the test on every row. Draws refused by the row's reject test are
    %   counted as rejected. Each row needs at least one converged draw
    %   (ruling 17) and prints one figproof-sample-time line. A failure
    %   names the theorem, the model, the seed, the draw and the drawn
    %   values. A failure at book tolerance is recorded and never loosened
    %   (ruling 21).

    properties
        HasEngine (1,1) logical = false
    end

    methods (Static)
        function rows = readRows(name)
            % The rows of books/strogatz/NAME as a cell array of structs.
            root = fileparts(fileparts(mfilename("fullpath")));
            rows = jsondecode(fileread(fullfile(root, "books", "strogatz", name)));
            if isstruct(rows)
                rows = num2cell(rows);
            end
        end
    end

    methods (TestClassSetup)
        function setup(testCase)
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.HasEngine = isfile(fullfile(f.Bin, "pckern." + mexext));
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "books", "strogatz", "figures")));
        end
    end

    methods (Test)
        function fig_2_2_6(testCase)
            % Row 1, T1: one root of x - cos x from x0 in [-1, 2.5].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("cosine_flow.ode");
            v0 = manifestValues("2.2.6");
            rs = RandStream("twister", Seed = 1);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:20
                x0 = -1 + 3.5*rand(rs);
                v = v0; v.x0 = x0;
                inst = figproof.inst.fig_2_2_6(v);
                ctx = context(testCase, "T1", "cosine_flow.ode", 1, j, sprintf("x0 %.17g", x0));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, v.x0), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.equilibrium1d(ctx, inst, pt, Group = "Point");
            end
            finish(testCase, "2.2.6", toc(s), n);
        end

        function fig_5_2_8(testCase)
            % Row 2, T2: the type of the origin for k in [0.1, 10] and c in
            % [-6, 6], away from the three type boundaries.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("damped_oscillator.ode");
            v0 = manifestValues("5.2.8");
            rs = RandStream("twister", Seed = 2);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:20
                k = 10^(-1 + 2*rand(rs));
                c = -6 + 12*rand(rs);
                if abs(c) < 0.05 || abs(c^2 - 4*k) < 0.2*k
                    n(3) = n(3) + 1;
                    continue
                end
                v = v0; v.k = k; v.c0 = c;
                inst = figproof.inst.fig_5_2_8(v);
                ctx = context(testCase, "T2", "damped_oscillator.ode", 2, j, ...
                    sprintf("k %.17g c %.17g", k, c));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, [0; 0], ...
                    Params = struct("k", k, "c", c)), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.linearType(ctx, inst, pt, Group = "Point");
            end
            finish(testCase, "5.2.8", toc(s), n);
        end

        function fig_6_4_7(testCase)
            % Row 3, T3: Newton from a guess within 0.2 of one of the four
            % equilibria, taking them in turn.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("rabbits_sheep.ode");
            v0 = manifestValues("6.4.7");
            rs = RandStream("twister", Seed = 3);
            n = [0 0 0]; tied = false; s = tic;
            E = [0 0; 0 2; 3 0; 1 1];
            for j = 1:20
                i = mod(j - 1, 4) + 1;
                guess = E(i, :).' + 0.4*(rand(rs, 2, 1) - 0.5);
                v = v0;
                inst = figproof.inst.fig_6_4_7(v);
                ctx = context(testCase, "T3", "rabbits_sheep.ode", 3, j, ...
                    sprintf("guess %.17g %.17g", guess(1), guess(2)));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, guess), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.equilibria(ctx, inst, pt, Group = "Point");
            end
            finish(testCase, "6.4.7", toc(s), n);
        end

        function fig_9_3_2(testCase)
            % Row 4, T4: one Lorenz orbit to t = 1 at random parameters
            % and a random start in [-10, 10]^3.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("lorenz.ode");
            v0 = manifestValues("9.3.2");
            rs = RandStream("twister", Seed = 4);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:20
                sigma = 5 + 10*rand(rs);
                r = 5 + 30*rand(rs);
                b = 1 + 3*rand(rs);
                x0 = -10 + 20*rand(rs, 3, 1);
                v = v0; v.sigma = sigma; v.r = r; v.b = b; v.x0 = x0; v.tspan = [0; 1];
                inst = figproof.inst.fig_9_3_2(v);
                ctx = context(testCase, "T4", "lorenz.ode", 4, j, ...
                    sprintf("sigma %.17g r %.17g b %.17g x0 %.17g %.17g %.17g", ...
                    sigma, r, b, x0(1), x0(2), x0(3)));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, tr] = engineCall(ctx, @() phasecont.simulate(m, v.x0, v.tspan, ...
                    Params = struct("sigma", sigma, "r", r, "b", b), ...
                    RelTol = v.relTol, AbsTol = v.absTol), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.trajectory(ctx, inst, tr, Group = "Trajectory");
            end
            finish(testCase, "9.3.2", toc(s), n);
        end

        function fig_3_6_2(testCase)
            % Row 5, T5: the two folds of h + r x - x^3 for r in [0.3, 2].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("imperfect.ode");
            v0 = manifestValues("3.6.2");
            rs = RandStream("twister", Seed = 5);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:7
                r = 0.3 + 1.7*rand(rs);
                v = v0; v.r0 = r; v.h0 = 0; v.x0 = -sqrt(r);
                v.hBounds = [-1; 1]*(2*(r/3)^1.5 + 0.5);
                inst = figproof.inst.fig_3_6_2(v);
                ctx = context(testCase, "T5", "imperfect.ode", 5, j, sprintf("r %.17g", r));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() phasecont.continuation(m, v.x0, ...
                    Params = struct("h", v.h0, "r", v.r0), Free = "h", Bounds = v.hBounds), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.locus(ctx, inst, br, "LP", Group = "Branch");
            end
            finish(testCase, "3.6.2", toc(s), n);
        end

        function fig_8_3_4(testCase)
            % Row 6, T5: the Hopf point of the chemical oscillator for a in
            % [7, 18], with b running from bH/2 to 3 bH/2.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("chemical_oscillator.ode");
            v0 = manifestValues("8.3.4");
            rs = RandStream("twister", Seed = 6);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:7
                a = 7 + 11*rand(rs);
                bH = 3*a/5 - 25/a;
                v = v0; v.a0 = a; v.x0 = [a/5; 1 + (a/5)^2];
                v.b0 = 0.5*bH; v.bBounds = [0.5; 1.5]*bH;
                inst = figproof.inst.fig_8_3_4(v);
                ctx = context(testCase, "T5", "chemical_oscillator.ode", 6, j, sprintf("a %.17g", a));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() phasecont.continuation(m, v.x0, ...
                    Params = struct("a", v.a0, "b", v.b0), Free = "b", Bounds = v.bBounds), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.locus(ctx, inst, br, "H", Group = "Branch");
            end
            finish(testCase, "8.3.4", toc(s), n);
        end

        function fig_9_5_1(testCase)
            % Row 7, T5: the Hopf point of the Lorenz C+ branch for sigma in
            % [6, 15] and b in [1, 3], with r running from rH - 4 to rH + 4.
            % On these ranges sigma - b - 1 >= 2, so rH is finite and no
            % draw is rejected.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("lorenz.ode");
            v0 = manifestValues("9.5.1");
            rs = RandStream("twister", Seed = 7);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:6
                sigma = 6 + 9*rand(rs);
                b = 1 + 2*rand(rs);
                rH = sigma*(sigma + b + 3)/(sigma - b - 1);
                v = v0; v.sigma = sigma; v.b = b; v.r0 = rH - 4;
                v.epBounds = [v.r0; rH + 4];
                q = sqrt(b*(v.r0 - 1));
                v.guess = [q; q; v.r0 - 1];
                inst = figproof.inst.fig_9_5_1(v);
                ctx = context(testCase, "T5", "lorenz.ode", 7, j, ...
                    sprintf("sigma %.17g b %.17g", sigma, b));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() lorenzBranch(m, v), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.locus(ctx, inst, br, "H", Group = "Branch");
            end
            finish(testCase, "9.5.1", toc(s), n);
        end

        function fig_8_4_3(testCase)
            % Row 8, T5 and T6: the Hopf point at mu = -c for c in
            % [0.5, 1.5], then five cycle steps from it. A draw converges
            % when every engine call returns. With no H point the H count
            % claim of locus has already failed, so no cycle run follows.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("homoclinic.ode");
            v0 = manifestValues("8.4.3");
            rs = RandStream("twister", Seed = 8);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:10
                c = 0.5 + rand(rs);
                v = v0; v.c = c; v.mu0 = -c - 0.5; v.epBounds = [-c - 0.5; -c + 0.5];
                v.maxSteps = 5;
                inst = figproof.inst.fig_8_4_3(v);
                ctx = context(testCase, "T6", "homoclinic.ode", 8, j, sprintf("c %.17g", c));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, br] = engineCall(ctx, @() phasecont.continuation(m, v.x0(:), ...
                    Params = struct("mu", v.mu0, "c", v.c), Free = "mu", Bounds = v.epBounds), false);
                if ok
                    figproof.locus(ctx, inst, br, "H", Group = "Branch");
                    hp = br.points("H");
                    if ~isempty(hp)
                        [ok, lc] = engineCall(ctx, @() phasecont.continuation(m, hp(1), ...
                            Type = "LC", Free = "mu", NTST = v.ntst, NCOL = v.ncol, ...
                            Hmax = v.hmax, MaxNewton = v.maxNewton, MaxSteps = v.maxSteps), false);
                        if ok
                            figproof.cycle(ctx, inst, lc, Group = "Cycles");
                        end
                    end
                end
                n = n + [ok, ~ok, 0];
            end
            finish(testCase, "8.4.3", toc(s), n);
        end

        function fig_10_3_4(testCase)
            % Row 9, T7: fixed points of the logistic map. Draws 1 to 14
            % take r in [0.3, 0.9] or (1.1, 2.9], away from the
            % transcritical point r = 1, and start at x* (odd draws) or at
            % 0 (even draws). Draws 15 to 20 take r in [3.1, 3.4] and start
            % next to the upper 2-cycle point, solving F^2(x) = x.
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("logistic_map.ode");
            v0 = manifestValues("10.3.4");
            rs = RandStream("twister", Seed = 9);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:20
                if j <= 14
                    r = 0.3 + 2.4*rand(rs);
                    if r > 0.9
                        r = r + 0.2;
                    end
                    if mod(j, 2) == 1
                        guess = 1 - 1/r + 0.01;
                    else
                        guess = 0.01;
                    end
                    k = 1;
                else
                    r = 3.1 + 0.3*rand(rs);
                    guess = (r + 1 + sqrt((r - 3)*(r + 1)))/(2*r) + 0.01;
                    k = 2;
                end
                v = v0; v.r0 = r;
                inst = figproof.inst.fig_10_3_4(v);
                ctx = context(testCase, "T7", "logistic_map.ode", 9, j, ...
                    sprintf("r %.17g guess %.17g k %d", r, guess, k));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, guess, ...
                    Params = struct("r", r), Iterate = k), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.map(ctx, inst, pt, "fixed");
            end
            finish(testCase, "10.3.4", toc(s), n);
        end

        function fig_10_1_3(testCase)
            % Row 10, T7: the fixed point of cos x from a guess in [0.2, 1.4].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("cosine_map.ode");
            v0 = manifestValues("10.1.3");
            rs = RandStream("twister", Seed = 10);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:10
                guess = 0.2 + 1.2*rand(rs);
                v = v0; v.guess = guess;
                inst = figproof.inst.fig_10_1_3(v);
                ctx = context(testCase, "T7", "cosine_map.ode", 10, j, sprintf("guess %.17g", guess));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                [ok, pt] = engineCall(ctx, @() phasecont.equilibrium(m, v.guess), true);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.map(ctx, inst, pt, "fixed", Group = "Point");
            end
            finish(testCase, "10.1.3", toc(s), n);
        end

        function fig_12_2_2(testCase)
            % Row 11, T7: one Henon step of a 10-by-10 grid for a in
            % [0.5, 1.5] and b in [0.1, 0.5].
            testCase.assumeTrue(testCase.HasEngine, "pckern is not built");
            m = strogatzModel("henon_map.ode");
            v0 = manifestValues("12.2.2");
            rs = RandStream("twister", Seed = 11);
            n = [0 0 0]; tied = false; s = tic;
            for j = 1:10
                a = 0.5 + rand(rs);
                b = 0.1 + 0.4*rand(rs);
                v = v0; v.a = a; v.b = b; v.n = 10; v.steps = 1;
                inst = figproof.inst.fig_12_2_2(v);
                ctx = context(testCase, "T7", "henon_map.ode", 11, j, ...
                    sprintf("a %.17g b %.17g", a, b));
                if ~tied
                    figproof.tieRhs(ctx, inst, m);
                    tied = true;
                end
                box = reshape(v.box, 1, []);
                [X, Y] = meshgrid(linspace(box(1), box(2), v.n), linspace(box(3), box(4), v.n));
                X0 = [X(:)'; Y(:)'];
                [ok, res] = engineCall(ctx, @() phasecont.ensemble(m, X0, [v.a; v.b], ...
                    [0 v.steps], Precision = "double", Backend = "cpu"), false);
                if ~ok
                    n(2) = n(2) + 1;
                    continue
                end
                n(1) = n(1) + 1;
                figproof.map(ctx, inst, res, "image", Group = "Result");
            end
            finish(testCase, "12.2.2", toc(s), n);
        end

        function notSampled(testCase)
            % The two parts of the figures this class does not sample, and
            % a check that the eleven rows plus 3.4.2 cover the manifest.
            rows = StrogatzProofSampleTest.readRows("manifest.json");
            figures = sort(string(cellfun(@(r) r.figure, rows, UniformOutput = false)));
            sampled = ["2.2.6" "5.2.8" "6.4.7" "9.3.2" "3.6.2" "8.3.4" "9.5.1" ...
                "8.4.3" "10.3.4" "10.1.3" "12.2.2"];
            testCase.verifyEqual(figures, sort([sampled "3.4.2"]).');
            fprintf("figproof-sample-skip 3.4.2 pitchfork: its family is the book's single parameter, already swept by the branch\n");
            fprintf("figproof-sample-skip 8.4.3 homoclinic curve: one oracle solve per point is too slow for the budget\n");
        end
    end
end

function v = manifestValues(fig)
% The values struct of figure FIG in the manifest.
rows = StrogatzProofSampleTest.readRows("manifest.json");
k = find(cellfun(@(r) string(r.figure) == fig, rows), 1);
v = rows{k}.values;
end

function [ok, value] = engineCall(ctx, fn, newton)
% Run FN. A phasecont:engine:numeric error returns OK false; it fails the
% row unless NEWTON is true. Any other error propagates and fails the test.
[ok, value, id] = figproof.internal.countedSolve(fn);
if ~ok && ~newton
    ctx.verifyTrue(false, "engine error " + id);
end
end

function c = context(testCase, T, model, k, j, values)
% A ContextCase that names the theorem, the model, the seed, the draw and
% the drawn values in every failure.
c = figproof.internal.ContextCase(testCase, "StrogatzProofSampleTest " + T + " " + ...
    model + " seed " + k + " draw " + j + ", " + values);
end

function finish(testCase, row, s, n)
% Print the row's time and counts, and require one converged draw.
fprintf("figproof-sample-time %s %.1f s, %d converged, %d not converged, %d rejected\n", ...
    row, s, n(1), n(2), n(3));
testCase.verifyTrue(n(1) > 0, row + ": no draw converged (ruling 17)");
end

function b = lorenzBranch(m, v)
% The C+ equilibrium at r0, then its branch in r over V.epBounds.
pt = phasecont.equilibrium(m, v.guess, Params = struct("sigma", v.sigma, "r", v.r0, "b", v.b));
b = phasecont.continuation(m, pt, Free = "r", Bounds = v.epBounds);
end
```

- [ ] **Step 2: Run the class and see three tests fail**

Restage first, since the class needs the engine:

Run: `cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"`
Expected: the build ends without an error.

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzProofSampleTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/sample.log`
Expected: 12 tests, 9 passed and 3 failed. The three failures are errors with the identifier `figproof:badInstance`:
- `fig_5_2_8`: "Figure 5.2.8 has no Point claim."
- `fig_6_4_7`: "Figure 6.4.7 has no Point claim."
- `fig_8_4_3`: "Figure 8.4.3: cycle needs a closure claim on a group."

The other eight sampled tests and `notSampled` pass, and the log holds eight `figproof-sample-time` lines and the two `figproof-sample-skip` lines. Any other failure is a bug in Step 1 or a sampled failure; for a sampled failure, read Step 4 before going on.

- [ ] **Step 3: Add the three instances' claims**

Replace `tests/+figproof/+inst/fig_6_4_7.m` with:

```matlab
function inst = fig_6_4_7(v)
% FIG_6_4_7 Proof instance of figure 6.4.7, from rabbits_sheep.ode (T3, T4).
%   INST = figproof.inst.fig_6_4_7(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria solve x(3 - x - 2y) = 0 and y(2 - x - y) = 0: (0,0),
%   (0,2), (3,0) and (1,1). J = [3 - 2x - 2y, -2x; -y, 2 - x - 2y] has
%   the eigenvalues 3, 2 at (0,0); -1, -2 at (0,2); -3, -1 at (3,0); and
%   -1 +- sqrt(2) at (1,1). So (0,2) and (3,0) are stable, (0,0) and the
%   saddle (1,1) are not (T3). The field is polynomial, so each orbit is
%   unique (T4). Oracle: ode45 at RelTol 1e-12 and AbsTol 1e-14.
%   V.points is 4-by-2 from both sources, one start per row.
%   Only the sampled test reads the Point group: one point from Newton,
%   checked against the nearest of the four equilibria.
import figproof.internal.claim
t = figproof.internal.tol();
f = @(x, p) [x(1)*(3 - x(1) - 2*x(2)); x(2)*(2 - x(1) - x(2))];
J = @(x, p) [3 - 2*x(1) - 2*x(2), -2*x(1); -x(2), 2 - x(1) - 2*x(2)];
inst = struct("figure", "6.4.7", "theorems", {["T3" "T4"]}, "f", f, "J", J, ...
    "pbase", zeros(0, 1), "pnames", {strings(1, 0)}, "box", [0 3.5; 0 2.5], ...
    "pbox", zeros(0, 2), "isMap", false, "claims", [], "move", "equilibria");
base = inst;
starts = v.points;
T = v.T;
E = [0 0; 0 2; 3 0; 1 1]; S = [false; true; true; false];
inst.claims = [ ...
    claim("equilibria", "Points", @(o) pointRows(o, "U"), [0 0; 0 2; 3 0; 1 1], ...
        AbsTol = 1e-9), ...
    claim("imaginary parts", "Points", @(o) pointRows(o, "imag"), zeros(4, 2), ...
        AbsTol = 1e-9), ...
    claim("eigenvalues [tol eig]", "Points", @(o) pointRows(o, "real"), ...
        [2 3; -2 -1; -3 -1; -1 - sqrt(2) -1 + sqrt(2)], AbsTol = t.eig), ...
    claim("stability", "Points", @(o) cellfun(@(p) p.Stable, o(:)), ...
        [false; true; true; false]), ...
    claim("markers", "App", @markers, [2 2 2 4]), ...
    claim("starts", "Trajectories", @(o) trajRows(o, "start"), starts, AbsTol = 1e-12), ...
    claim("end time", "Trajectories", @(o) cellfun(@(tr) tr.T(end), o(:)), ...
        T*ones(size(starts, 1), 1), AbsTol = 1e-12), ...
    claim("ends against ode45", "Trajectories", @(o) trajRows(o, "end"), ...
        @(o) odeEnds(base, starts, T), AbsTol = 1e-3), ...
    claim("nearest equilibrium", "Point", @(o) min(vecnorm(E - o.U(:).', 2, 2)), 0, ...
        AbsTol = 1e-9), ...
    claim("nearest stability", "Point", @(o) logical(o.Stable), @(o) S(nearest(E, o.U)))];
end

function r = pointRows(pts, field)
% One row per point of the cell PTS: U', the sorted real parts or the
% imaginary parts of the eigenvalues.
r = zeros(numel(pts), 2);
for k = 1:numel(pts)
    p = pts{k};
    switch field
        case "U"
            r(k, :) = p.U';
        case "real"
            r(k, :) = sort(real(p.Eigenvalues))';
        case "imag"
            r(k, :) = imag(p.Eigenvalues)';
    end
end
end

function n = markers(app)
% Counts of stable and unstable equilibrium markers, nullclines and orbits.
tags = ["pc-equilibrium-stable" "pc-equilibrium-unstable" "pc-nullcline" "pc-trajectory"];
n = arrayfun(@(tag) numel(findall(app.Axes, "Tag", tag)), tags);
end

function r = trajRows(trs, which)
% One row per trajectory of the cell TRS: its first or its last state.
r = zeros(numel(trs), 2);
for k = 1:numel(trs)
    X = trs{k}.X;
    if which == "start"
        r(k, :) = X(1, :);
    else
        r(k, :) = X(end, :);
    end
end
end

function e = odeEnds(inst, starts, T)
% The ode45 state at time T from each row of STARTS.
e = zeros(size(starts));
for k = 1:size(starts, 1)
    [~, U] = ode45(@(t, u) inst.f(u, inst.pbase), [0 T], starts(k, :).', ...
        odeset(RelTol = 1e-12, AbsTol = 1e-14));
    e(k, :) = U(end, :);
end
end

function i = nearest(E, u)
% The row of E nearest to the point U.
[~, i] = min(vecnorm(E - u(:).', 2, 2));
end
```

Replace `tests/+figproof/+inst/fig_8_4_3.m` with:

```matlab
function inst = fig_8_4_3(v)
% FIG_8_4_3 Proof instance of figure 8.4.3, from homoclinic.ode (T5, T6).
%   INST = figproof.inst.fig_8_4_3(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   The equilibria are (0, 0), a saddle (det J = -1), and (1, 0), where
%   J = [0 1; -1, mu + c] has trace mu + c and determinant 1: a Hopf point
%   at mu = -c with omega = 1 (T5). The cycles from it grow until they
%   meet the saddle at the homoclinic mu_c. Oracle for mu_c: fzero on the
%   ode45 manifold-splitting distance in V.bracket, at row 1 and the last
%   row whose mu is inside the bracket (T6).
%   Only the sampled test reads the Cycles group; the book row checks no
%   cycle claim (ruling 9). The first period is 2 pi/omega = 2 pi. The
%   closure claim runs ode45 over the last cycle.
import figproof.internal.claim
specials = @figproof.internal.specials;
homRows = @figproof.internal.homRows;
homOracle = @figproof.internal.homOracle;
f = @(x, p) [x(2); p(1)*x(2) + x(1) - x(1)^2 + p(2)*x(1)*x(2)];
J = @(x, p) [0 1; 1 - 2*x(1) + p(2)*x(2), p(1) + p(2)*x(1)];
inst = struct("figure", "8.4.3", "theorems", {["T5" "T6"]}, "f", f, "J", J, ...
    "pbase", [v.mu0; v.c], "pnames", {["mu" "c"]}, "box", [-1 2; -1.5 1.5], ...
    "pbox", [-1.5 -0.5; 0.5 1.5], "isMap", false, "claims", [], "move", "H mu");
base = inst; cycleClosure = @figproof.internal.cycleClosure;
inst.claims = [ ...
    claim("H count", "Branch", @(o) numel(o.points("H")), 1), ...
    claim("H mu", "Branch", @(o) specials(o, "H", "P"), -v.c, AbsTol = 1e-6), ...
    claim("H omega", "Branch", @(o) specials(o, "H", "omega"), 1, AbsTol = 1e-6), ...
    claim("c at start", "Homoclinic", @(o) o.Alpha(1, 2), v.c, AbsTol = 1e-8), ...
    claim("mu against the oracle", "Homoclinic", @(o) o.Alpha(homRows(o, v), 1), ...
        @(o) homOracle(o, v), AbsTol = 1e-4), ...
    claim("first period", "Cycles", @(o) o.Period(1), 2*pi, RelTol = 1e-3), ...
    claim("closure and midpoint", "Cycles", ...
        @(o) max(cycleClosure(base, o, size(o.Alpha, 1))), 1e-5, Kind = "bound")];
end
```

Replace `tests/+figproof/+inst/fig_5_2_8.m` with:

```matlab
function inst = fig_5_2_8(v)
% FIG_5_2_8 Proof instance of figure 5.2.8, from damped_oscillator.ode (T2).
%   INST = figproof.inst.fig_5_2_8(V) builds the instance from the values
%   struct V of the figure script or of its manifest row.
%   x' = y, y' = -k x - c y has J = [0 1; -k -c], so T = -c and D = k (T2).
%   With s = 2 sqrt(k), T^2 - 4D = c^2 - s^2: c < -s unstable node,
%   -s < c < 0 unstable spiral, 0 < c < s stable spiral, c > s stable node.
%   Rows in linearType's skip band around c = -s, 0, s (under 7.5e-7 at
%   k = 1, inside the old 1e-6) are not checked for type; the book call
%   passes AllowSkip = true (ruling 30). tdplot must draw one path at
%   (T, D), one parabola D = T^2/4 and two axis lines.
%   Only the sampled test reads the Point group: the origin at k = V.k and
%   c = V.c0, which the test draws away from the three boundaries.
import figproof.internal.claim
hidden = @figproof.internal.hidden;
inst = struct("figure", "5.2.8", "theorems", "T2", ...
    "f", @(x, p) [x(2); -p(1)*x(1) - p(2)*x(2)], "J", @(x, p) [0 1; -p(1) -p(2)], ...
    "pbase", [v.k; v.c0], "pnames", {["k" "c"]}, "box", [-2 2; -2 2], ...
    "pbox", [0.1 10; -6 6], "isMap", false, "claims", [], "move", "T");
inst.claims = [ ...
    claim("T", "Branch", @(o) classifyColumn(o, "T"), @(o) -classifyColumn(o, "Alpha"), ...
        AbsTol = 1e-8), ...
    claim("D", "Branch", @(o) classifyColumn(o, "D"), ...
        @(o) v.k*ones(size(classifyColumn(o, "Alpha"))), AbsTol = 1e-8), ...
    claim("types by region", "Branch", @(o) typesByRegion(o, v.k), true(1, 8)), ...
    claim("tdplot", "Branch", @(o) hidden(@(ax) tdOn(ax, o)), [1 1 2 0 0 0], ...
        AbsTol = 1e-12), ...
    claim("point T", "Point", @(o) pointField(o, "T"), -v.c0, AbsTol = 1e-8), ...
    claim("point D", "Point", @(o) pointField(o, "D"), v.k, AbsTol = 1e-8), ...
    claim("point type", "Point", @(o) string(pointField(o, "Type")), regionType(v.k, v.c0))];
end

function c = classifyColumn(br, name)
tbl = br.classify();
c = tbl.(name);
end

function ok = typesByRegion(br, k)
% For each of the four regions of c, whether it holds a row (odd entries)
% and whether every row in it has the expected type (even entries).
tbl = br.classify();
c = tbl.Alpha;
type = string(tbl.Type);
s = 2*sqrt(k);
region = {c < -s - 1e-6, abs(c + s/2) < s/2 - 1e-6, abs(c - s/2) < s/2 - 1e-6, ...
    c > s + 1e-6};
names = ["unstable node" "unstable spiral" "stable spiral" "stable node"];
ok = false(1, 8);
for j = 1:4
    ok(2*j - 1) = any(region{j});
    ok(2*j) = all(type(region{j}) == names(j));
end
end

function r = tdOn(ax, br)
% Draw tdplot on AX. R = [paths parabolas axes dT dD dP]: the counts of the
% three tags, then the largest gaps of the path from (T, D) and of the
% parabola from D = T^2/4. A gap is NaN when its count is not 1.
br.tdplot(Parent = ax);
tbl = br.classify();
path = findall(ax, "Tag", "pc-td-path");
parabola = findall(ax, "Tag", "pc-td-parabola");
r = [numel(path) numel(parabola) numel(findall(ax, "Tag", "pc-td-axis")) NaN NaN NaN];
if isscalar(path)
    r(4) = max(abs(path.XData(:) - tbl.T));
    r(5) = max(abs(path.YData(:) - tbl.D));
end
if isscalar(parabola)
    r(6) = max(abs(parabola.YData - parabola.XData.^2/4));
end
end

function x = pointField(pt, name)
% One field of PT.classify().
s = pt.classify();
x = s.(name);
end

function t = regionType(k, c)
% The type of the origin at K and C, by the region of C.
s = 2*sqrt(k);
names = ["unstable node" "unstable spiral" "stable spiral" "stable node"];
t = names(1 + (c > -s) + (c > 0) + (c > s));
end
```

- [ ] **Step 4: Run the class and see it pass**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzProofSampleTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/sample.log`
Expected: 12 tests, 12 passed. The log holds eleven `figproof-sample-time` lines, each with at least 1 converged draw, and the two `figproof-sample-skip` lines:

Run: `cd <worktree> && sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/sample.log | /usr/bin/grep -E '^figproof-sample-(time|skip) '; sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/sample.log | /usr/bin/grep -cE '^figproof-(check|bound|params) .* FAIL'`
Expected: thirteen lines, then `0`.

A sampled failure at a book tolerance (a claim) is stopped and recorded, never loosened (ruling 21). Record the failure line with its seed, draw and values in the task report and in `docs/STATUS.md` under open questions, and stop the task there; the advisor decides what follows. Do not change a claim, a range or a draw count to make a row pass. These four are the known risks:
- `8.4.3 first period` at RelTol 1e-3: the first cycle step sits near, not on, the Hopf point.
- `10.1.3 fixed point` at AbsTol 1e-12: the engine's Newton tolerance is 1e-10.
- `9.3.2 ode45 at t = 1` below 1e-6 from a random start.
- `3.6.2 LP count` of 2: the count depends on the continuation direction, as in the book row. `LP h` is sorted, so the order of the two folds does not matter.

A failure of a project tolerance (`[tol f]`, `[tol eig]`, `[tol test]` and so on) is handled the same way: record and stop. Those values are frozen (ruling 34 and rule 9 of CLAUDE.md).

- [ ] **Step 5: Time the class cold and set the provisional budget**

Run nothing else on the machine while timing (no cargo, no GPU trace, no other MATLAB). Run Step 4's command once more and read the last line:

Run: `cd <worktree> && tail -1 <scratch>/sample.log`
Expected: `total <t> s`.

The provisional budget is twice `<t>`, rounded up to a multiple of 10 s. If the budget is over 30 s, ask before the commit (the advisor answers for the owner) and give `<t>` and the eleven sample-time lines. Write `<t>` and the budget into the task report; Task 9 puts them in STATUS.

- [ ] **Step 6: Add the mapping rows**

Append to `books/strogatz/PROOFS.md`, under the Mapping table header:

```bash
cd <worktree> && cat >> books/strogatz/PROOFS.md <<'ROWS'
| 5.2.8 | T at a sampled origin against -c, AbsTol 1e-8 | claim, sampled test only | T2 | `point T` |
| 5.2.8 | D at a sampled origin against k, AbsTol 1e-8 | claim, sampled test only | T2 | `point D` |
| 5.2.8 | type at a sampled origin against the region of c | claim, sampled test only | T2 | `point type` |
| 6.4.7 | a sampled Newton point within 1e-9 of one of the four equilibria | claim, sampled test only | T3 | `nearest equilibrium` |
| 6.4.7 | its stability equals that of the nearest equilibrium | claim, sampled test only | T3 | `nearest stability` |
| 8.4.3 | first cycle period against 2 pi, RelTol 1e-3 | claim, sampled test only | T6 | `first period` |
| 8.4.3 | closure and midpoint gaps of the last cycle under ode45 below 1e-5 | claim, and the closure rule of `cycle` | T6 | `closure and midpoint` |
ROWS
tail -3 books/strogatz/PROOFS.md
```

Expected: the `nearest stability` row of 6.4.7, then the two rows of 8.4.3.

- [ ] **Step 7: Run the four checks**

Run: `cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check`
Expected: 2995 passed, 0 failed, 26 ignored; `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 8: Commit**

```bash
cd <worktree> && git add tests/StrogatzProofSampleTest.m tests/+figproof/+inst books/strogatz/PROOFS.md && git -c user.name=Nubayat commit -m "Add the sampled proof test and its three instance claims"
```

Do not push. The push rule in Global Constraints applies.

---

### Task 8: The manifest proof field and its schema check

**Files:**
- Create: `tests/+figproof/+internal/proofProblems.m` and `tests/+figproof/+internal/leanSources.m`
- Modify: `tests/FigproofTest.m`: eight tests after `mapAndCycleVerifiersRefuseBadInstances`, and four local helpers at the end of the file, after `cyclePoint`
- Modify: `tests/StrogatzFigureTest.m`: `manifestRowsFollowTheSchema` only
- Modify: `books/strogatz/manifest.json`: one `proof` field per done row, after `state`
- Modify: `tests/PackageTest.m`: `excludesRepoFolders` only (the `"books"` prefix)

**Interfaces:**
- Consumes: the `## T1: ...` to `## T7: ...` headings of `books/strogatz/PROOFS.md` (Task 1) and the test class `FigproofTest` (Task 2). The manifest rows as `StrogatzFigureTest.readRows("manifest.json")` returns them: a cell array of structs.
- Produces: `figproof.internal.proofProblems(rows, proofs, lean)`, where `rows` is a cell array of manifest structs, `proofs` the text of `PROOFS.md` as a 1x1 string, and `lean` a struct with the string columns `paths` and `texts`; it returns a string column, one line per problem, empty when every row passes. `figproof.internal.leanSources(base)`, where `base` is the `books/strogatz/lean` folder; it returns that struct, empty in plan A. The manifest field `proof` with exactly the fields `theorems`, `lean` and `labels`, each a list of strings. Plan B adds the Lean files, the `lean` names and the label `L`; nothing in this task changes for it.

The proof field follows the spec's rules (spec section "The proof field"):
- A done row must have `proof`; a blocked row may omit it.
- `theorems` is a non-empty list, and each entry matches a `## T<n>:` heading of `PROOFS.md`. A `T<n>` that appears only in body text does not count (Review Focus 5).
- `labels` is a non-empty list of `L`, `H`, `C` and `N`.
- `L` needs a non-empty `lean` list, and a non-empty `lean` list needs `L`.
- Each `lean` name has the form `StrogatzProofs.F<a>_<b>_<c>.<theorem>`. Its file `StrogatzProofs/Figures/F<a>_<b>_<c>.lean` must exist under `books/strogatz/lean` and hold `theorem <theorem>` or `theorem <full name>`, and `StrogatzProofs/Audit.lean` must name it.

The twelve proof fields, from the Task 1 labels (`lean` is `[]` on every row in plan A):

| Figure | theorems | labels |
|---|---|---|
| 2.2.6 | T1 | H, N |
| 9.3.2 | T4 | H, C, N |
| 6.4.7 | T3, T4 | H, C, N |
| 3.4.2 | T5 | H, C |
| 3.6.2 | T5 | H, C |
| 8.3.4 | T5 | H, C |
| 9.5.1 | T5, T6 | H, C, N |
| 8.4.3 | T5, T6 | H, C, N |
| 10.1.3 | T7 | H, N |
| 10.3.4 | T7 | H |
| 12.2.2 | T7 | H |
| 5.2.8 | T2 | H |

- [ ] **Step 1: Write the failing tests**

In `tests/FigproofTest.m`, insert these eight methods inside `methods (Test)`, after the `end` of `mapAndCycleVerifiersRefuseBadInstances`. None of them needs the engine.

```matlab
        function proofProblemsNeedsAProofOnADoneRow(testCase)
            p = figproof.internal.proofProblems(manifestRow(""), proofsText(), noLean());
            testCase.verifyEqual(p, "manifest row 1 (figure 0.0.1): done row has no proof field");
        end

        function proofProblemsPassesGoodRows(testCase)
            blocked = {jsondecode('{"figure": "0.0.1", "state": "blocked: no engine"}')};
            testCase.verifyEmpty(figproof.internal.proofProblems(blocked, proofsText(), noLean()));
            good = manifestRow('{"theorems": ["T1", "T2"], "lean": [], "labels": ["H", "N"]}');
            testCase.verifyEmpty(figproof.internal.proofProblems(good, proofsText(), noLean()));
        end

        function proofProblemsCatchesAnUnknownTheorem(testCase)
            % T3 is named in the body of T1 but has no heading of its own.
            id = "manifest row 1 (figure 0.0.1): ";
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1", "T3"], "lean": [], "labels": ["H"]}'), proofsText(), noLean());
            testCase.verifyEqual(p, id + "unknown theorem T3");
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": [], "lean": [], "labels": ["H"]}'), proofsText(), noLean());
            testCase.verifyEqual(p, id + "theorems is empty");
        end

        function proofProblemsCatchesBadLabelsAndShapes(testCase)
            id = "manifest row 1 (figure 0.0.1): ";
            cases = { ...
                '{"theorems": ["T1"], "lean": [], "labels": ["H", "X"]}', "bad label X"; ...
                '{"theorems": ["T1"], "lean": [], "labels": []}', "labels is empty"; ...
                '{"theorems": ["T1"], "lean": [], "labels": ["H"], "note": "x"}', ...
                    "proof must have exactly the fields theorems, lean and labels"; ...
                '{"theorems": "T1", "lean": [], "labels": ["H"]}', ...
                    "theorems, lean and labels must be lists of strings"};
            for k = 1:size(cases, 1)
                p = figproof.internal.proofProblems(manifestRow(cases{k, 1}), proofsText(), noLean());
                testCase.verifyEqual(p, id + cases{k, 2}, cases{k, 2});
            end
        end

        function proofProblemsNeedsLeanForLabelL(testCase)
            id = "manifest row 1 (figure 0.0.1): ";
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1"], "lean": [], "labels": ["L", "H"]}'), proofsText(), noLean());
            testCase.verifyEqual(p, id + "label L needs a Lean theorem");
            lean = leanFiles(["StrogatzProofs/Audit.lean"; "StrogatzProofs/Figures/F0_0_1.lean"], ...
                ["#print axioms StrogatzProofs.F0_0_1.root"; "theorem root : True := trivial"]);
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.F0_0_1.root"], "labels": ["H"]}'), ...
                proofsText(), lean);
            testCase.verifyEqual(p, id + "a Lean theorem needs the label L");
        end

        function proofProblemsChecksEachLeanName(testCase)
            id = "manifest row 1 (figure 0.0.1): ";
            row = manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.F0_0_1.root"], "labels": ["L"]}');
            file = "StrogatzProofs/Figures/F0_0_1.lean";
            audit = "StrogatzProofs/Audit.lean";
            p = figproof.internal.proofProblems(row, proofsText(), noLean());
            testCase.verifyEqual(p, [id + "Lean file " + file + " is missing"; ...
                id + "StrogatzProofs.F0_0_1.root is not in " + audit]);
            % root_two is a different theorem, in the file and in the audit.
            p = figproof.internal.proofProblems(row, proofsText(), leanFiles([audit; file], ...
                ["#print axioms StrogatzProofs.F0_0_1.root"; "theorem root_two : True := trivial"]));
            testCase.verifyEqual(p, id + "no theorem root in " + file);
            p = figproof.internal.proofProblems(row, proofsText(), leanFiles([audit; file], ...
                ["#print axioms StrogatzProofs.F0_0_1.root_two"; "theorem root : True := trivial"]));
            testCase.verifyEqual(p, id + "StrogatzProofs.F0_0_1.root is not in " + audit);
            % Class theorems are left to plan B; only figure names are accepted.
            p = figproof.internal.proofProblems(manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.Classes.T1.root"], "labels": ["L"]}'), ...
                proofsText(), noLean());
            testCase.verifyEqual(p, id + "Lean name StrogatzProofs.Classes.T1.root is not " + ...
                "StrogatzProofs.F<a>_<b>_<c>.<theorem>");
        end

        function proofProblemsPassesAGoodLeanRow(testCase)
            row = manifestRow( ...
                '{"theorems": ["T1"], "lean": ["StrogatzProofs.F0_0_1.root"], "labels": ["L", "H"]}');
            paths = ["StrogatzProofs/Audit.lean"; "StrogatzProofs/Figures/F0_0_1.lean"];
            short = leanFiles(paths, ["#print axioms StrogatzProofs.F0_0_1.root"; ...
                sprintf("namespace StrogatzProofs.F0_0_1\n\ntheorem root : True := trivial\n\nend StrogatzProofs.F0_0_1\n")]);
            testCase.verifyEmpty(figproof.internal.proofProblems(row, proofsText(), short));
            full = leanFiles(paths, ["#print axioms StrogatzProofs.F0_0_1.root"; ...
                "theorem StrogatzProofs.F0_0_1.root : True := trivial"]);
            testCase.verifyEmpty(figproof.internal.proofProblems(row, proofsText(), full));
        end

        function leanSourcesListsTheLeanFiles(testCase)
            base = string(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            lean = figproof.internal.leanSources(base);
            testCase.verifyEqual(lean.paths, strings(0, 1));
            testCase.verifyEqual(lean.texts, strings(0, 1));
            mkdir(fullfile(base, "StrogatzProofs", "Figures"));
            writelines("theorem root : True := trivial", ...
                fullfile(base, "StrogatzProofs", "Figures", "F0_0_1.lean"));
            writelines("#print axioms StrogatzProofs.F0_0_1.root", ...
                fullfile(base, "StrogatzProofs", "Audit.lean"));
            writelines("not Lean", fullfile(base, "StrogatzProofs", "notes.txt"));
            lean = figproof.internal.leanSources(base);
            testCase.verifyEqual(lean.paths, ...
                ["StrogatzProofs/Audit.lean"; "StrogatzProofs/Figures/F0_0_1.lean"]);
            testCase.verifyEqual(strip(lean.texts), ...
                ["#print axioms StrogatzProofs.F0_0_1.root"; "theorem root : True := trivial"]);
        end
```

Append these four local functions at the end of `tests/FigproofTest.m`, after `cyclePoint`:

```matlab

function rows = manifestRow(proof)
% One done manifest row, figure 0.0.1, as readRows returns it. PROOF is the
% JSON text of its proof field, or "" for a row without one.
text = '{"figure": "0.0.1", "state": "done"';
if strlength(string(proof)) > 0
    text = [text ', "proof": ' char(proof)];
end
rows = {jsondecode([text '}'])};
end

function text = proofsText()
% A PROOFS.md with the headings T1 and T2; T3 appears only in body text.
text = sprintf("## T1: One\n\nUses T3.\n\n## T2: Two\n\nText.\n");
end

function lean = noLean()
% The Lean sources of plan A: none.
lean = struct("paths", strings(0, 1), "texts", strings(0, 1));
end

function lean = leanFiles(paths, texts)
% Lean sources as leanSources returns them, from string columns.
lean = struct("paths", paths(:), "texts", texts(:));
end
```

- [ ] **Step 2: Run the test class and see the new tests fail**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 41 failed 8 incomplete 8` with pckern staged, or `passed 38 failed 8 incomplete 11` without it. Each new test calls a missing function outside `verifyError`, so it counts as both failed and incomplete (ruling 37). The eight fail with `Undefined function` or `Unable to resolve the name` errors for `figproof.internal.proofProblems` and `figproof.internal.leanSources`.

- [ ] **Step 3: Write the two functions**

Create `tests/+figproof/+internal/proofProblems.m`:

```matlab
function problems = proofProblems(rows, proofs, lean)
% PROOFPROBLEMS The problems with the proof fields of the manifest rows.
%   P = figproof.internal.proofProblems(ROWS, PROOFS, LEAN) checks the proof
%   field of each row of ROWS (a cell array of manifest.json structs) against
%   PROOFS, the text of books/strogatz/PROOFS.md, and LEAN, a struct with the
%   string columns paths (relative to books/strogatz/lean, forward slashes)
%   and texts. P is a string column, one line per problem, empty when every
%   row passes. A done row must have proof; a blocked row may omit it.
arguments
    rows cell
    proofs (1,1) string
    lean (1,1) struct
end
problems = strings(0, 1);
tok = regexp(char(proofs), '^## (T\d+):', 'tokens', 'lineanchors');
known = string(cellfun(@(c) c{1}, tok, UniformOutput = false));
audit = lean.texts(lean.paths == "StrogatzProofs/Audit.lean");
for k = 1:numel(rows)
    r = rows{k};
    id = "manifest row " + k + " (figure " + string(r.figure) + "): ";
    if ~isfield(r, "proof")
        if string(r.state) == "done"
            problems(end + 1, 1) = id + "done row has no proof field"; %#ok<AGROW>
        end
        continue
    end
    p = r.proof;
    if ~isstruct(p) || ~isscalar(p) || ...
            ~isequal(sort(string(fieldnames(p)))', ["labels" "lean" "theorems"])
        problems(end + 1, 1) = id + "proof must have exactly the fields theorems, lean and labels"; %#ok<AGROW>
        continue
    end
    [theorems, ok1] = asStrings(p.theorems);
    [labels, ok2] = asStrings(p.labels);
    [names, ok3] = asStrings(p.lean);
    if ~(ok1 && ok2 && ok3)
        problems(end + 1, 1) = id + "theorems, lean and labels must be lists of strings"; %#ok<AGROW>
        continue
    end
    if isempty(theorems)
        problems(end + 1, 1) = id + "theorems is empty"; %#ok<AGROW>
    end
    for t = setdiff(theorems, known, "stable")'
        problems(end + 1, 1) = id + "unknown theorem " + t; %#ok<AGROW>
    end
    if isempty(labels)
        problems(end + 1, 1) = id + "labels is empty"; %#ok<AGROW>
    end
    for b = setdiff(labels, ["L" "H" "C" "N"], "stable")'
        problems(end + 1, 1) = id + "bad label " + b; %#ok<AGROW>
    end
    hasL = any(labels == "L");
    if hasL && isempty(names)
        problems(end + 1, 1) = id + "label L needs a Lean theorem"; %#ok<AGROW>
    elseif ~hasL && ~isempty(names)
        problems(end + 1, 1) = id + "a Lean theorem needs the label L"; %#ok<AGROW>
    end
    for n = names'
        problems = [problems; leanProblems(id, n, lean, audit)]; %#ok<AGROW>
    end
end
end

function problems = leanProblems(id, name, lean, audit)
% The problems with one Lean name: its form, its file, its theorem and its
% line in Audit.lean.
problems = strings(0, 1);
tok = regexp(char(name), '^StrogatzProofs\.(F\d+_\d+_\d+)\.([A-Za-z_][\w'']*)$', 'tokens', 'once');
if isempty(tok)
    problems(end + 1, 1) = id + "Lean name " + name + " is not StrogatzProofs.F<a>_<b>_<c>.<theorem>";
    return
end
path = "StrogatzProofs/Figures/" + tok{1} + ".lean";
short = string(tok{2});
file = lean.texts(lean.paths == path);
if isempty(file)
    problems(end + 1, 1) = id + "Lean file " + path + " is missing";
else
    pattern = "(?<![\w.'])theorem\s+(" + regexptranslate("escape", short) + "|" + ...
        regexptranslate("escape", name) + ")(?![\w.'])";
    if isempty(regexp(char(file), char(pattern), "once"))
        problems(end + 1, 1) = id + "no theorem " + short + " in " + path;
    end
end
pattern = "(?<![\w.'])" + regexptranslate("escape", name) + "(?![\w.'])";
if isempty(audit) || isempty(regexp(char(audit), char(pattern), "once"))
    problems(end + 1, 1) = id + name + " is not in StrogatzProofs/Audit.lean";
end
end

function [s, ok] = asStrings(x)
% X as a string column when it is a JSON list of strings. An empty list
% decodes as [], a list as a cell array; a JSON string decodes as char and
% is not a list.
ok = true;
if isnumeric(x) && isempty(x)
    s = strings(0, 1);
elseif iscellstr(x) || isstring(x)
    s = reshape(string(x), [], 1);
else
    s = strings(0, 1);
    ok = false;
end
end
```

Create `tests/+figproof/+internal/leanSources.m`:

```matlab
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
```

`dir(base)` gives the absolute form of `base` in `folder`, so a relative `base` still gives relative paths.

- [ ] **Step 4: Run the test class and see it pass**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('FigproofTest'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/figproof.log`
Expected: `passed 49 failed 0 incomplete 0` with pckern staged, or `passed 46 failed 0 incomplete 3` without it (the two `tieRhs` tests and `everyInstanceTiesToItsModel` skip); restage and run again until it reads 49 passed.

- [ ] **Step 5: Add the proof fields and the schema check**

In `tests/StrogatzFigureTest.m`, `manifestRowsFollowTheSchema`, replace the field check

```matlab
                testCase.verifyEqual(sort(string(fieldnames(r)))', sort(fields), id);
```

with

```matlab
                testCase.verifyEqual(sort(setdiff(string(fieldnames(r)), "proof"))', sort(fields), id);
```

and insert these lines just before the closing `testCase.verifyEqual(numel(unique(figures)), ...` line of the same method:

```matlab
            problems = figproof.internal.proofProblems(rows, ...
                string(fileread(fullfile(root, "books", "strogatz", "PROOFS.md"))), ...
                figproof.internal.leanSources(fullfile(root, "books", "strogatz", "lean")));
            testCase.verifyEmpty(problems, join([problems; ""], newline));
```

`[problems; ""]` keeps the diagnostic a string scalar when `problems` is empty.

In `tests/PackageTest.m`, `excludesRepoFolders`, change the prefix list to

```matlab
            for prefix = ["tests", ".git", "build", "target", "crates", "books"]
```

`scripts/packageToolbox.m` stages only `toolbox/`, so this pins what is already true.

Add the twelve proof fields to `books/strogatz/manifest.json`. Each done row ends with `    "state": "done"`; the edit puts a comma after it and the `proof` line under it:

```bash
cd <worktree> && cat > <scratch>/proof-fields.txt <<'EOF'
2.2.6	["T1"]	["H", "N"]
9.3.2	["T4"]	["H", "C", "N"]
6.4.7	["T3", "T4"]	["H", "C", "N"]
3.4.2	["T5"]	["H", "C"]
3.6.2	["T5"]	["H", "C"]
8.3.4	["T5"]	["H", "C"]
9.5.1	["T5", "T6"]	["H", "C", "N"]
8.4.3	["T5", "T6"]	["H", "C", "N"]
10.1.3	["T7"]	["H", "N"]
10.3.4	["T7"]	["H"]
12.2.2	["T7"]	["H"]
5.2.8	["T2"]	["H"]
EOF
awk -F'\t' 'NR == FNR { th[$1] = $2; lb[$1] = $3; next }
  /"figure": "/ { match($0, /"figure": "[^"]+"/); fig = substr($0, RSTART + 11, RLENGTH - 12) }
  /^    "state": "done"$/ && (fig in th) { print $0 ","; print "    \"proof\": {\"theorems\": " th[fig] ", \"lean\": [], \"labels\": " lb[fig] "}"; next }
  { print }' <scratch>/proof-fields.txt books/strogatz/manifest.json > <scratch>/manifest.new && mv <scratch>/manifest.new books/strogatz/manifest.json
/usr/bin/grep -c '"proof"' books/strogatz/manifest.json
git diff --stat books/strogatz/manifest.json
```

Expected: `12`, then `1 file changed, 24 insertions(+), 12 deletions(-)`. If the count is not 12, a row's `state` line is not in the form the edit expects; restore the file with `git checkout books/strogatz/manifest.json` and add the missing fields by hand.

- [ ] **Step 6: Run the schema and package tests**

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); r = [runtests('StrogatzFigureTest/manifestRowsFollowTheSchema'), runtests('StrogatzFigureTest/gapRowsFollowTheSchema'), runtests('tests/PackageTest.m')]; disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/schema.log`
Expected: `failed 0 incomplete 0`, with both schema tests and every `PackageTest` test passed.

Then run the whole figure class, which runs every figure script once:

Run: `cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/figure.log`
Expected: 28 tests, 27 passed, 0 failed, 1 incomplete. The incomplete test is the Plot = true run of the 6.4.7 app row, which `assumeFalse` skips by design, as in slice 0.

To see the check catch a real mistake, change `"T1"` to `"T9"` in the 2.2.6 row, run the two schema tests again and read the diagnostic, then restore the row:

Run: `cd <worktree> && sed -i '0,/"theorems": \["T1"\]/s//"theorems": ["T9"]/' books/strogatz/manifest.json && scripts/matlab-win "addpath('tests'); r = runtests('StrogatzFigureTest/manifestRowsFollowTheSchema'); disp(table(r))" 2>&1 | /usr/bin/grep -m1 'unknown theorem'; sed -i '0,/"theorems": \["T9"\]/s//"theorems": ["T1"]/' books/strogatz/manifest.json && git diff --stat books/strogatz/manifest.json`
Expected: `manifest row 1 (figure 2.2.6): unknown theorem T9`, then the same `24 insertions(+), 12 deletions(-)` stat as Step 5.

- [ ] **Step 7: Run the four checks**

Run: `cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""; cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast && cargo deny check`
Expected: 2995 passed, 0 failed, 26 ignored; `advisories ok, bans ok, licenses ok, sources ok`.

- [ ] **Step 8: Commit**

```bash
cd <worktree> && git add tests/+figproof tests/FigproofTest.m tests/StrogatzFigureTest.m tests/PackageTest.m books/strogatz/manifest.json && git -c user.name=Nubayat commit -m "Add the manifest proof field and its schema check"
```

Do not push. The push rule in Global Constraints applies.

---

### Task 9: The theorem map and the plan A report

**Files:**
- Modify: `books/strogatz/PROOFS.md` (a new section, `## How the checks map to the theorems`, inserted just before `## Mapping`)
- Modify: `docs/STATUS.md` (a new `### Strogatz figure proofs, plan A report (<date>)` section just before `## Roadmap`, and one entry at the top of `## Open questions`)

**Interfaces:**
- Consumes:
  - the cold `total` of the figure class before the migration, which Task 3 Step 6 wrote into the Task 3 report;
  - the sampled `<t>` and the provisional budget, which Task 7 Step 5 wrote into the Task 7 report;
  - the `t.<name>` lines of `tests/+figproof/+internal/tol.m` and their comments (frozen in Task 3 for `tieF` and `tieJ` and in Task 6 for `f`, `test` and `cusp`; old values for `eig`, `iterate` and `image`);
  - the Mapping rows of `books/strogatz/PROOFS.md` (Tasks 4 to 7);
  - the `proof` field of every row of `books/strogatz/manifest.json` (Task 8);
  - any `citation unconfirmed` entry that Task 1 Step 3 wrote into `docs/STATUS.md`.
- Produces: no code. The STATUS report is what the owner reads to sign the budget and the tolerances.

The task reports live in the plan workspace that the `sdd-workspace` script prints (in a native run, in the controller's notes). Find the two values with `grep -rn '^total ' <workspace>` and `grep -rn 'budget' <workspace>`. If the Task 3 value cannot be found, write `not recorded` in the report and give the slice 0 value (42.9 s, 2026-11-26) as the older reference. Do not rerun the old class to recover it.

This task measures the "after" time. No earlier task does.

- [ ] **Step 1: Time the figure class and the sampled class cold**

Restage first if the tree changed since the last MATLAB run (Commands, "Restage"). Run nothing else on the machine while timing: no cargo, no GPU trace, no other MATLAB. Each `scripts/matlab-win` call starts a fresh MATLAB, so run the two classes as two calls, one after the other.

Run:
```bash
cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzFigureTest.m'); disp(table(results)); fprintf('passed %d failed %d incomplete %d\n', nnz([results.Passed]), nnz([results.Failed]), nnz([results.Incomplete])); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/cold-after.log
tail -2 <scratch>/cold-after.log
```
Expected: `passed 27 failed 0 incomplete 1` (the 6.4.7 app row with Plot = true, skipped by design, as in slice 0), then `total <after> s` with `<after>` at most 90. If the counts differ from slice 0's 28 tests, account for each difference in the report.

Run:
```bash
cd <worktree> && scripts/matlab-win "addpath('tests'); results = runtests('tests/StrogatzProofSampleTest.m'); disp(table(results)); fprintf('passed %d failed %d incomplete %d\n', nnz([results.Passed]), nnz([results.Failed]), nnz([results.Incomplete])); fprintf('total %.1f s\n', sum([results.Duration]))" 2>&1 | tee <scratch>/sample-after.log
tail -2 <scratch>/sample-after.log
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/sample-after.log | /usr/bin/grep -E '^figproof-sample-time '
```
Expected: `passed 12 failed 0 incomplete 0`, then `total <t2> s` with `<t2>` at most the provisional budget from Task 7, then eleven `figproof-sample-time` lines, each with at least one converged draw.

Either time over its budget is an owner finding. Do not change a test, a draw count or a budget to bring it under. Record both times, write the finding into the owner entry of Step 6, and ask before the commit (the advisor answers for the owner). A failed row is stopped and recorded, never loosened (ruling 21).

- [ ] **Step 2: Check the moved claims**

Run:
```bash
cd <worktree>
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/cold-after.log | /usr/bin/grep -cE '^figproof-moved .* caught$'
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/cold-after.log | /usr/bin/grep -cE '^figproof-moved .* missed$'
/usr/bin/grep -c 'skipped (not migrated)' <scratch>/cold-after.log
sed -E 's/\r$//; s/^[. ]+figproof-/figproof-/' <scratch>/cold-after.log | /usr/bin/grep -E '^figproof-moved ' | awk '{print $2}' | sort -u | wc -l
```
Expected: `12`, `0`, `0`, `12`. (`grep -c` exits with status 1 when it prints `0`; that is expected here.) Any `missed` line is a claim that cannot fail; fix it in the task that owns the figure before going on.

- [ ] **Step 3: Check the mapping against the old check methods**

The old methods are in `tests/StrogatzFigureTest.m` at d56291f, the commit this plan starts from. This prints, per figure, the number of `verify` calls in the old method, the number of Mapping rows, and how many of those rows are for the sampled test only:

Run:
```bash
cd <worktree>
git show d56291f:tests/StrogatzFigureTest.m | awk '/^        function check_fig_/ { f = $2; sub(/\(.*/, "", f); sub(/check_fig_/, "", f); gsub(/_/, ".", f) } /^        function / && !/check_fig_/ { f = "" } f != "" && /verify[A-Z]/ { n[f] += gsub(/verify[A-Z][a-zA-Z]*\(/, "&") } END { for (k in n) print k, n[k] }' | sort > <scratch>/old-calls.txt
awk '/^## Mapping$/ { m = 1; next } m && /^## / { m = 0 } m && /^\| [0-9]+\.[0-9]+\.[0-9]+ \|/ { split($0, c, "|"); f = c[2]; gsub(/ /, "", f); rows[f]++; if (c[4] ~ /sampled test only/) smp[f]++; for (i = 2; i <= 6; i++) { s = c[i]; gsub(/^ +| +$/, "", s); if (s == "") { print "empty cell " i - 1 ": " $0 > "/dev/stderr"; bad++ } } } END { for (k in rows) print k, rows[k], smp[k] + 0; if (bad) exit 1 }' books/strogatz/PROOFS.md | sort > <scratch>/map-rows.txt
join <scratch>/old-calls.txt <scratch>/map-rows.txt
```
Expected, with no `empty cell` line on stderr:
```
10.1.3 6 5 0
10.3.4 13 13 0
12.2.2 2 2 0
2.2.6 3 3 0
3.4.2 7 7 0
3.6.2 8 8 0
5.2.8 10 7 3
6.4.7 11 10 2
8.3.4 7 7 0
8.4.3 5 7 1
9.3.2 2 2 0
9.5.1 7 7 0
```
That is 78 rows over the 12 figures. Three figures have fewer book rows than old calls, and each gap is a merge, not a lost assertion: 5.2.8 merges its tdplot calls into one claim (ruling 13), 10.1.3 merges its trajectory equality and tag calls into `cobweb`, and 6.4.7 merges its four marker counts into `markers`. 8.4.3 has two more rows than old calls because Task 7 adds `first period` (sampled test only) and `closure and midpoint`. Any other difference means an old assertion has no row: read the old method with `git show d56291f:tests/StrogatzFigureTest.m`, find the call, and add its row in the form of Tasks 4 to 7 (with its theorem and label) before going on.

- [ ] **Step 4: Write the theorem map into `PROOFS.md`**

The section goes before `## Mapping`, so the Mapping table stays the last section and later rows can still be appended to it. Its heading must not start with `## T`, so `proofProblems` and the Task 1 form check count the same seven theorem headings as before.

Run:
```bash
cd <worktree> && cat > <scratch>/howto.md <<'SECTION'
## How the checks map to the theorems

Each figure has one instance file in `tests/+figproof/+inst/` and one row in `books/strogatz/manifest.json`. The row's `proof` field names the theorems and labels the figure uses, and the schema test in `tests/StrogatzFigureTest.m` fails if a theorem it names has no heading in this file. Each theorem has one verifier in `tests/+figproof`:

| Theorem | Verifier | Figures |
|---|---|---|
| T1 | `equilibrium1d` | 2.2.6 |
| T2 | `linearType` | 5.2.8 |
| T3 | `equilibria` | 6.4.7 |
| T4 | `trajectory` | 9.3.2, 6.4.7 |
| T5 | `locus` | 3.4.2, 3.6.2, 8.3.4, 9.5.1, 8.4.3 |
| T6 | `cycle`, `homoclinic` | 9.5.1, 8.4.3 |
| T7 | `map` | 10.1.3, 10.3.4, 12.2.2 |

A verifier checks the conditions of its theorem on the engine output. The claims of an instance compare engine values with the closed forms derived above or with a base MATLAB oracle (`fzero`, `ode45`, `eig`). The test log prints each claim under its label, the last column of the Mapping table, so a failed `figproof-check` or `figproof-bound` line can be looked up there.

Before the verifiers run, `figproof.tieRhs` compares the hand-written `f` and `J` of the instance with the compiled model on random points, under `[tol tieF]` and `[tol tieJ]`. The project tolerances are in `tests/+figproof/+internal/tol.m`, each with its worst measured residual and the date it was frozen.

Each book row also moves one claim by ten times its tolerance and checks that it then fails, and the log prints `figproof-moved <figure> <claim> caught`. So every figure has at least one claim that can fail.

`tests/StrogatzProofSampleTest.m` runs the same verifiers on random parameters inside each row's box, with the row number as the seed. 3.4.2 and the 8.4.3 homoclinic curve are not sampled, and its `notSampled` test prints why. No claim has label L yet; plan B adds the Lean proofs.

SECTION
awk -v f=<scratch>/howto.md '/^## Mapping$/ && !done { while ((getline l < f) > 0) print l; done = 1 } { print }' books/strogatz/PROOFS.md > <scratch>/PROOFS.new && cp <scratch>/PROOFS.new books/strogatz/PROOFS.md
/usr/bin/grep -cE '^## T[1-7]:' books/strogatz/PROOFS.md
/usr/bin/grep -c '^## Mapping$' books/strogatz/PROOFS.md
/usr/bin/grep -c '^## How the checks map to the theorems$' books/strogatz/PROOFS.md
awk '/^## How the checks/ { a = NR } /^## Mapping$/ { b = NR } END { print (a && a < b) ? "before Mapping" : "WRONG PLACE" }' books/strogatz/PROOFS.md
/usr/bin/grep -nP '\x{2014}' books/strogatz/PROOFS.md || echo "no em dash"
```
Expected: `7`, `1`, `1`, `before Mapping`, `no em dash`. The heredoc ends with a blank line, so one blank line separates the new section from `## Mapping`.

Run the schema test, which reads the headings of `PROOFS.md`:
```bash
cd <worktree> && scripts/matlab-win "addpath('tests'); r = runtests('StrogatzFigureTest/manifestRowsFollowTheSchema'); disp(table(r)); fprintf('passed %d failed %d incomplete %d\n', nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]))" 2>&1 | tee <scratch>/schema.log | tail -1
```
Expected: `passed 1 failed 0 incomplete 0`.

- [ ] **Step 5: Collect the report values**

Run:
```bash
cd <worktree>
/usr/bin/grep -nE '^t\.' tests/+figproof/+internal/tol.m
/usr/bin/grep -c '"proof"' books/strogatz/manifest.json
/usr/bin/grep -n 'citation unconfirmed\|formula unconfirmed' docs/STATUS.md || echo "none unconfirmed"
git log --oneline d56291f..HEAD
```
Expected: one line per tolerance (eight from Task 2, plus any later task added; each frozen line reads `% Frozen <date>: worst <gap> (<figure>), margin <m>.`), then `12`, then either the unconfirmed entries or `none unconfirmed`, then the commits of Tasks 1 to 8. A `Start:` or `not measured yet` comment left on `tieF`, `tieJ`, `f`, `test` or `cusp` means a freeze step was skipped: go back to Task 3 Step 4 or Task 6 Step 7 before writing the report.

- [ ] **Step 6: Write the STATUS report and the owner entry**

Write the report into a scratch file and replace every `<...>` with the measured value. Keep the sentences as given; add one sentence only where a value needs it (a time over budget, a count that differs from slice 0, a mapping gap that Step 3 explained).

```bash
cd <worktree> && cat > <scratch>/report.md <<'REPORT'
### Strogatz figure proofs, plan A report (<date>)

Branch `strogatz-figures`; plan `docs/superpowers/plans/2026-11-28-strogatz-figure-proofs-plan-a.md`; spec `docs/superpowers/specs/2026-11-28-strogatz-figure-proofs-design.md`. The twelve `check_*` methods of `tests/StrogatzFigureTest.m` now call the verifiers in `tests/+figproof`, one per theorem T1 to T7 of `books/strogatz/PROOFS.md`, and `tests/StrogatzProofSampleTest.m` runs the same verifiers on random parameters in eleven rows. No Rust, C ABI, public API or dependency change.

- Book rows: 12 of 12 pass with the tolerances of slice 0. Each figure's moved claim fails as it should (12 `caught` lines, 0 `missed`).
- Mapping: 78 rows in `PROOFS.md`, each with a theorem and a label. Every old assertion has a row; 5.2.8 (tdplot), 10.1.3 (cobweb) and 6.4.7 (counts on the app axes) merge several old calls into one claim.
- Manifest: 12 of 12 rows have a `proof` field, and the schema test checks it against `PROOFS.md`. No claim has label L yet (plan B).
- Cold time of the figure class (fresh MATLAB, nothing else running): <before> s before the migration (Task 3, <before date>) and <after> s after it (<date>), against the signed 90 s budget.
- Sampled test, cold: <t> s in Task 7 and <t2> s on <date>; <c> converged, <n> not converged and <r> rejected draws of 150. Provisional budget <b> s (twice <t>, rounded up to 10 s), waiting for the owner's signature.

Tolerances in `tests/+figproof/+internal/tol.m`. The margin is the tolerance over the worst residual.

| Name | Value | Worst residual | Figure | Margin | State |
|---|---|---|---|---|---|
| tieF | <v> | <gap> | <figure> | <m> | frozen <date> (Task 3) |
| tieJ | <v> | <gap> | <figure> | <m> | frozen <date> (Task 3) |
| f | <v> | <gap> | <figure> | <m> | frozen <date> (Task 6) |
| test | <v> | <gap> | <figure> | <m> | frozen <date> (Task 6) |
| cusp | <v> | <gap> | <figure> | <m> | frozen <date> (Task 6) |
| eig | 1e-6 | not measured | | | old value from 6.4.7, kept |
| iterate | 1e-15 | not measured | | | old value from 10.1.3, kept |
| image | 1e-14 | not measured | | | old value from 12.2.2, kept |

Full MATLAB suite (`buildtool test`, <date>): <total> total, <passed> passed, <failed> failed, <incomplete> incomplete. Cargo (`cargo test --no-fail-fast`): <p> passed, <f> failed, <i> ignored, the counts before plan A. Logs: `<scratch>/cold-after.log`, `<scratch>/sample-after.log`, `<scratch>/matlab-full.log`.

REPORT
cat > <scratch>/owner.md <<'OWNER'
- Strogatz figure proofs, plan A (<date>, branch `strogatz-figures`). Owner items from the spec:
  1. Add Lean to rule 4 of CLAUDE.md. Plan B writes `.lean` files, and rule 4 does not list Lean yet.
  2. Confirm the theorem list T1 to T7 in `books/strogatz/PROOFS.md`.
  3. Sign the sampled budget of <b> s for `tests/StrogatzProofSampleTest.m`.
  4. Confirm the five frozen tolerances in the plan A report (tieF, tieJ, f, test and cusp).
  5. <each unconfirmed citation or formula from Step 5, one sentence each with its section; or: No citation or formula is unconfirmed.>
  Nothing is merged, and main does not move.
OWNER
/usr/bin/grep -n '<[a-z]' <scratch>/report.md <scratch>/owner.md || echo "all filled"
```
Expected after filling the values: `all filled`. The two `.log` paths are the only paths that point outside the repo; write them as the real scratch paths. Add one numbered owner item for each finding of Step 1 (a time over its budget) and of Step 3 (a mapping difference that is not a merge).

The full-suite and cargo values come from Steps 7 and 8. Fill them after those steps, then insert the two files:
```bash
cd <worktree>
awk -v f=<scratch>/report.md '/^## Roadmap/ && !done { while ((getline l < f) > 0) print l; done = 1 } { print }' docs/STATUS.md > <scratch>/STATUS.new && cp <scratch>/STATUS.new docs/STATUS.md
awk -v f=<scratch>/owner.md '{ print } /^## Open questions$/ && !done { getline; print; while ((getline l < f) > 0) print l; print ""; done = 1 }' docs/STATUS.md > <scratch>/STATUS.new && cp <scratch>/STATUS.new docs/STATUS.md
awk '/^### Strogatz slice 0 report/ { a = NR } /^### Strogatz figure proofs, plan A report/ { b = NR } /^## Roadmap/ && !c { c = NR } END { print (a < b && b < c) ? "report in place" : "WRONG PLACE" }' docs/STATUS.md
/usr/bin/grep -A2 '^## Open questions$' docs/STATUS.md | tail -1
/usr/bin/grep -nP '\x{2014}' docs/STATUS.md || echo "no em dash"
git diff --stat
```
Expected: `report in place`, then the first line of the owner entry (`- Strogatz figure proofs, plan A ...`), then `no em dash`, then two files changed: `books/strogatz/PROOFS.md` and `docs/STATUS.md`, with insertions only.

- [ ] **Step 7: Run the full MATLAB suite**

Restage from this worktree first, so the suite runs this branch's DLL and MEX:

Run: `cd <worktree> && scripts/build-pckern win64 <stage>/bin/win64 && scripts/matlab-win "buildtool mex"`
Expected: the build ends without an error.

Run (Commands, "Full MATLAB suite"):
```bash
cd <worktree> && scripts/matlab-win "setenv('PATH',[getenv('PATH') ';<texbin>']); buildtool test" 2>&1 | tee <scratch>/matlab-full.log
/usr/bin/grep -A4 '^Test Summary:' <scratch>/matlab-full.log
/usr/bin/grep -oE '<testsuite [^>]*name="(FigproofTest|StrogatzProofSampleTest)"[^>]*>' build/test-results/junit.xml
```
Expected: `Total Tests: 1141`, `Passed: 1129`, `Failed: 0`, `Incomplete: 12`, then two `testsuite` lines: `FigproofTest` with `errors="0" failures="0" skipped="0" tests="49"` and `StrogatzProofSampleTest` with `errors="0" failures="0" skipped="0" tests="12"`. The gate is all of these: 0 failed, exactly 12 incomplete, 49 passed in `FigproofTest` and 12 passed in `StrogatzProofSampleTest`. That is the baseline (1080, 1068, 0, 12) plus 49 tests in `FigproofTest` and 12 in `StrogatzProofSampleTest`. `Failed` must be 0; an errored test counts as both failed and incomplete (ruling 37). If the total or the incomplete count differs, name each test behind the difference in the report.

- [ ] **Step 8: Run the four checks**

Run:
```bash
cd <worktree> && export CARGO_TARGET_DIR=$PWD/target CARGO_BUILD_JOBS=4 CUDA_VISIBLE_DEVICES=""
cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test --no-fail-fast 2>&1 | tee <scratch>/cargo.log | tail -3 && cargo deny check
awk '/^test result:/{p+=$4; f+=$6; i+=$8} END{print p" passed, "f" failed, "i" ignored"}' <scratch>/cargo.log
```
Expected: `2995 passed, 0 failed, 26 ignored`, and `cargo deny` prints `advisories ok, bans ok, licenses ok, sources ok`.

Fill the suite and cargo values into `<scratch>/report.md` and run the two inserts of Step 6 now.

- [ ] **Step 9: Commit**

Ask before the commit if Step 1 found a time over its budget or Step 3 found a mapping difference that is not a merge (the advisor answers for the owner). Otherwise:

```bash
cd <worktree> && git add books/strogatz/PROOFS.md docs/STATUS.md && git -c user.name=Nubayat commit -m "Add the theorem map and the plan A report"
```

Do not push. The push rule in Global Constraints applies.

---
