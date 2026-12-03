# Strogatz chapters 1, 2, 4 and 5 on the figproof verifiers, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

This plan was written after the work was done (2026-12-02 and 2026-12-03). It records the design, the rulings and what each task built, with its commit. The code lives in the committed files and is not repeated here. Each new tolerance was proposed in writing before it was measured; the proposed values are in the work ledger of the run, and this plan lists every tolerance with the proposed value first and the measured value after it.

**Goal:** Add fifteen figure rows from chapters 1, 2, 4 and 5 of Strogatz (1.1.1, 2.1.2, 2.1.3, 2.2.5, 2.3.4, 4.3.6, 2.8.2, 2.8.3, 5.1.2, 5.1.3, 5.1.4, 5.3.1, 5.2.2, 5.3.2 and 5.1.5) that use the `tests/+figproof` package from their first commit.

**Architecture:** No new theorem. Each row maps to T2 (linear planar systems) and T4 (existence and uniqueness of solutions) of `books/strogatz/PROOFS.md`. Two new shared verifiers carry the new rows: `figproof.closedForm` checks a trajectory against a closed-form solution at the solver's own time points, and `figproof.tieField` checks the arrows PhasePlane draws against the instance's own `f`. Internal helpers cover the linear system x' = A x: its flow, its type, the claims on its equilibrium and on the app. `figproof.trajectory` and `figproof.linearType` are not changed. Every row has a model, a script, a manifest row with a `proof` field, an instance, a `check_` method, a paragraph in `PROOFS.md` under each of its theorems, and Mapping rows.

**Tech Stack:** MATLAB R2026b through `scripts/matlab-win`, `matlab.unittest`, base MATLAB `expm`, `eig` and `ode45` as oracles, `RandStream("twister")` for the sampled draws, the PhaseCont API (`phasecont.simulate`, `phasecont.app.PhasePlane` built with `Visible = "off"`).

**Spec:** `docs/superpowers/specs/2026-11-28-strogatz-figure-proofs-design.md` as of commit e26cf9c. The spec wins over this plan except for the rulings below. The row values come from an earlier, uncommitted plan for the same fifteen rows; only its values are reused.

## Global Constraints

- Labels H (by hand in `PROOFS.md`), C (cited by book and section) and N (numeric against an independent oracle) only. Lean proofs for these rows are a separate follow-up, so every new `proof.lean` field is `[]`.
- No book text: no captions, no book sentences, no printed data tables in scripts, manifest, comments or commit messages. Every value in the fifteen rows carries source "chosen".
- Rule 9: every closed form is derived in `PROOFS.md` from the model equations.
- Tolerances: a new name in `tests/+figproof/+internal/tol.m` only for a value a shared verifier uses. A new value is proposed in writing before it is measured, measured once, frozen by the freeze rule of plan A (keep the proposed value if the worst residual is under it, else the smallest power of ten at or above 10 times the worst), and confirmed by the owner. A miss of more than 10 times the proposed value goes to the owner and is not retuned. Existing values are never loosened.
- Timing: the figure class keeps its 90 s cold budget and the sampled class its 20 s cold budget, measured with nothing else running.
- Out of scope: toolbox, engine, C ABI, public API and `.mltbx` changes, new dependencies, installs, Python in the repo. Base MATLAB only.
- Writing: no em dashes, plain verbs.
- Commits: local only, on `strogatz-figures`, `git add` by path (never `CLAUDE.md`), identity `git -c user.name=Nubayat commit`, imperative subject of 72 characters or fewer, no AI attribution of any kind.
- Subagents, if used: `model` set to `sonnet` or `haiku` on every one. No book content goes to them.

## Rulings (where this plan departs from or fills in the spec)

Each line: what was decided, why, and what it costs if wrong. "Not owner-confirmed" marks a ruling the owner has not seen yet; STATUS lists them for the owner.

Rulings of plan A that hold here unchanged, by their plan A number: 4 (`Group = ""` runs no claims), 5 (an empty or NaN actual fails), 6 (only a `check` with finite AbsTol > 0 and RelTol < 0.8 can be moved), 7 (`tieRhs` once per sampled row), 8 (oracles live in the claims, not in the verifiers), 12 (logical claims replace `verifyNotEmpty` and `verifyGreaterThan`), 13 (drawn claims run on hidden figures), 15 (sampled rows call the engine directly), 16 (closed forms are computed from `v`, never typed as literals), 17 (each sampled row needs one converged draw), 21 (a sampled failure is stopped, never loosened), 22 (no email address in the commit identity), 25 (`trajectory` checks only the form of each orbit and needs an `ode45` claim), 29 (verifiers run the claims on the original object), 33 (`FigproofTest` mimics are structs with function handles) and 37 (an error outside `verifyError` counts as Failed and Incomplete in R2026b).

1. No T8. The rows map to T2 and T4, with a paragraph per figure in `PROOFS.md`. Two new shared verifiers (`closedForm`, `tieField`) need no spec change, since each checks a theorem the spec already lists. Cost if wrong: a later row that needs a new theorem class adds it then. Not owner-confirmed.
2. Labels H, C and N only; Lean for these rows is a listed follow-up. Cost if wrong: none, the labels say what is proved where. Not owner-confirmed.
3. `tol.m` gains `closed` (used by `closedForm`) and `field` (used by `tieField`). One-off claims keep literals in their instance, and their residual and margin go to STATUS. Cost if wrong: a literal that should be shared is repeated in a few instances. Not owner-confirmed.
4. `closedForm` takes the start of each trajectory from its first sample and compares the whole orbit with the closed form through that start, scaled by 1 + |closed form|, at the solver's own time points. A scaled or shifted orbit still passes "closed form" by construction, so `flowClaims` adds "starts" (the first samples against the row's starts, AbsTol 1e-12) and "end time" (AbsTol 1e-12); "end time" is the moved claim of the simulate rows. Comparing at the solver's own points needs no interpolant and no interpolation tolerance. Cost if wrong: none found.
5. `tieField` recomputes the arrows with PhasePlane's own drawing formula (unit field per window size, 0.8 of a grid cell) from the instance's `f`, checks that the grid is exactly the even grid of the window (the meshgrid of two linspace vectors), counts and excludes the grid points where the field is zero, fails when every point is excluded, and keeps a NaN arrow in the bound (`max` with "includenan"). It does not pin the grid size: PhasePlane's `FieldGrid` (20) is a private constant, so the check texts do not name a size. Cost if wrong: a change in how PhasePlane scales arrows fails the row, which is the intent; a change of grid size passes.
6. The sampled test samples the four simulate families whose closed form holds over the whole parameter box (2.1.2, 2.2.5, 2.3.4, 4.3.6), with seeds 12 to 15 and 20 draws each, right after the commit that adds those rows. 1.1.1, 2.1.3, 5.1.4 and the app rows are listed in `notSampled` with a printed reason. Cost if wrong: the app rows are checked at the manifest values only. Not owner-confirmed.
7. 5.1.4 draws the orbit and the marked points only; the manifest check text and the `PROOFS.md` paragraph say that the spring drawings are not produced. Cost if wrong: the figure is drawn in part. Not owner-confirmed.
8. 5.1.5 and 5.3.2 build one PhasePlane app per panel and check every panel. Cost if wrong: the class time grows by about 0.2 to 0.5 s per app after the first. Not owner-confirmed.
9. All fifteen rows mark every value "chosen". Four of them may be book values and are listed in STATUS for the owner to check: 2.1.2 x0 = pi/4, 2.2.5 q0 = 0, 2.8.2 window [0 10 0 2] and 5.2.2 abcd [1 1 4 -2]. Cost if wrong: a book value carries the wrong source label until the owner checks. Not owner-confirmed.
10. A manifest row becomes "done" only in the commit where its check passes and its moved claim prints `caught`. The done count in `tests/FigproofTest.m` changes in the same commit (18, 20, 24 and 27). Cost if wrong: none.
11. 5.1.2 has a field and no Point or trajectory. It lists T2 and T4: T4 for the field tie, T2 for the sense of rotation of the center. Cost if wrong: the theorem list of one row is wider than it needs to be. Not owner-confirmed.
12. 5.3.1 and 5.3.2 carry the matrix entries abcd only, not the book model's own parameters from which a matrix could be derived. Cost if wrong: a reader maps the model's parameters to abcd by hand.
13. `linearAppClaims(A, window, nTraj, HasPoint = true)` returns "window" (the moved claim of the app rows), "markers" (counts of the equilibrium, eigenvector and trajectory tags) and, at a saddle, "eigenvector lines" (`lineGap` of the drawn directions against `eigLines`, a bound of 1e-9). Each direction is read from the drawn geometry of a `pc-eigenvector` line (its first and last points), not from its `UserData`, so a line drawn in the wrong direction fails. A missing line gives a size mismatch, and a line of zero length a NaN row; `lineGap` returns Inf for both. Cost if wrong: none found.
14. 5.1.4 lists the api `["simulate", "Trajectory.plot"]`, since the marked points are its subject. The other simulate rows list `["simulate"]` and plot in their `Plot = true` branch, as 9.3.2 does. Cost if wrong: none.
15. The app rows list every PhasePlane method their script calls, `PhasePlane.setWindow` included. A check over the fifteen scripts compares the PhasePlane and `simulate` calls of each script with its api list. Cost if wrong: none.
16. For a center, "markers" counts the stable and unstable equilibrium tags together. PhasePlane picks the tag from the sign of the real parts of the computed eigenvalues, and at a center those are rounding noise of either sign. Cost if wrong: a center drawn with the stable tag passes. Not owner-confirmed.
17. Points at a type boundary (center, star) are checked with `figproof.claims` and `linearPointClaims` (parameters, f = 0, eigenvalues, T and D, type, and stability only where the type has one), because `linearType` skips a point near a boundary and an all-skip run fails. Other points use `linearType`. Cost if wrong: none found.
18. The zero-eigenvalue panel of 5.1.5 (abcd [0 0 0 -1]) has no Point: `findEquilibrium` raises `phasecont:engine:numeric` for a singular matrix, the script skips it when det(A) = 0, and the check asserts the error. Its trajectories and markers are still checked. Cost if wrong: one panel has no equilibrium check. Not owner-confirmed.
19. 1.1.1 has the 9.3.2 shape (`trajectory`, "end time" and "ode45 at t = 1"); the sign-change claim on x of the earlier plan is dropped. Cost if wrong: the figure's chaos is not asserted, only the orbit. Not owner-confirmed.
20. The T2 statement gains one sentence: the center and star cases are proved in the paragraphs of the figures that draw them. Cost if wrong: none. Not owner-confirmed.
21. A center's energy drift uses the relative form max |E - E(1)| / E(1) with E = -c x^2 + b y^2 + 2 a x y (d = -a), bound 1e-6, and the return after one period 2 pi / sqrt(Delta) uses AbsTol 1e-6. Cost if wrong: none found.
22. `sineFlow` picks its band of width 2 pi from x0 - 2 atan(tan(x0/2)), so a start on an equilibrium at an odd multiple of pi stays there (found by the review after Task 3). The value for every other start is unchanged. Cost if wrong: none.
23. The cargo checks ran at the base 9688d8d and once before the docs commit, not before every commit. No task changes Rust; at every commit `git diff --name-only 9688d8d | grep -vE '^(books/strogatz|tests|docs)/'` printed nothing. Cost if wrong: a Rust change would go unchecked until the end. Not owner-confirmed.
24. The full MATLAB suite ran after Tasks 3, 5 and 8 and at the end, not before every commit; each task ran `FigproofTest`, `StrogatzFigureTest` and `StrogatzProofSampleTest`. Cost if wrong: a break in another class shows up one or two tasks late. Not owner-confirmed.
25. Tasks ran in three batches (1 to 3, 4 and 5, 6 to 8) with one read-only review per batch instead of one per task, and this plan was written after the work instead of being reviewed before it. One whole-branch review ran at the end. Cost if wrong: a design error is found after its code is committed. Not owner-confirmed.

## Review Focus

1. **A closed form that matches by construction.** `closedForm` takes the start from the first sample, so "starts" and "end time" are what catch a scaled or cut orbit (FigproofTest cases on toy figure 0.0.18).
2. **A field tie that passes the wrong field.** `tieField` must fail on scaled arrows, a NaN arrow, other parameters, swapped axes, a shifted or uneven grid, a grid outside the tie box, a second quiver, a nonzero arrow where the field is zero, and an all-zero field (toy figure 0.0.19).
3. **Boundary points.** Centers and stars go through `linearPointClaims`, not `linearType`.
4. **Panels.** Each panel of 5.1.5 and 5.3.2 runs its own claims, and the extra apps are deleted in a teardown.
5. **Counts.** The done count, and the union of `sampled` and `skipped` in `notSampled`, must equal the manifest's figures.
6. **NaN dropped by max.** `max` skips NaN by default, so a bound taken over a vector that can hold NaN must use "includenan" or refuse non-finite input (`tieField`, `lineGap`).

## Local paths and commands

The placeholders (`<worktree>`, `<scratch>`, `<stage>`, `<texbin>`), the commands, the log filter and the print formats are those of plan A (`docs/superpowers/plans/2026-11-28-strogatz-figure-proofs-plan-a.md`, sections "Local paths" and "Commands"). Two print formats are new:

| Line | Printed by |
|---|---|
| `figproof-field <figure> <k> of <n> grid points have a zero field` | `tieField` |
| `figproof-sample-skip <figure> <reason>` | `notSampled`, for every row it does not sample |

## Tasks

Expected counts after each task:

| After | StrogatzFigureTest | FigproofTest | StrogatzProofSampleTest | Full suite |
|---|---|---|---|---|
| base 9688d8d | 30/29/0/1 | 49/49/0/0 | 12/12/0/0 | 1143/1131/0/12 |
| Task 1 | 30/29/0/1 | 52/52/0/0 | 12/12/0/0 | |
| Task 2 | 42/41/0/1 | 52/52/0/0 | 12/12/0/0 | |
| Task 3 | 42/41/0/1 | 52/52/0/0 | 16/16/0/0 | 1162/1150/0/12 |
| Task 4 | 42/41/0/1 | 55/55/0/0 | 16/16/0/0 | |
| Task 5 | 46/43/0/3 | 55/55/0/0 | 16/16/0/0 | 1169/1155/0/14 |
| Task 6 | 46/43/0/3 | 61/61/0/0 | 16/16/0/0 | |
| Task 7 | 54/48/0/6 | 61/61/0/0 | 16/16/0/0 | |
| Task 8 | 60/51/0/9 | 61/61/0/0 | 16/16/0/0 | 1189/1169/0/20 |
| Task 9 | 60/51/0/9 | 61/61/0/0 | 16/16/0/0 | 1189/1158/0/31 |

Counts read total/passed/failed/incomplete. In the Task 9 full run, 11 LaTeX tests were skipped because `latexmk -v` failed through the WSL wrapper on the developer machine; a rerun of the two LaTeX classes passed 61 of 61. No LaTeX code changed in this plan. Each done row adds two `StrogatzFigureTest` tests; each app row adds one incomplete, its `plotTrueDraws` test, which assumes away a visible window.

### Task 1: the closedForm verifier (08b9a7c)

**Files:** create `tests/+figproof/closedForm.m` and `tests/+figproof/+internal/{closedGap,trajCell,flowClaims,sineFlow}.m`; modify `tests/+figproof/+internal/tol.m` (`closed`), `tests/FigproofTest.m`, `books/strogatz/PROOFS.md` (the verifier line under T4).

- [x] Failing `FigproofTest` cases first: toy figure 0.0.18 (x' = -p x) passes; six form mutants fail on their named check; a faster decay fails "closed form" once, a scaled orbit fails "starts" once, a dropped last sample fails "end time" once; `closedGap` on known gaps and NaN cases; `closedForm` refuses an instance with no "closed form" claim; `flowVerifiersRefuseAMap` lists `@figproof.closedForm`.
- [x] `closedForm` validates the instance, refuses a map, needs a "closed form" claim, checks per trajectory the fixed parameters, increasing time, state size, finite entries, start at time 0 and the tie box, then runs the group's claims.

### Task 2: rows 1.1.1, 2.1.2, 2.1.3, 2.2.5, 2.3.4 and 4.3.6 (15350a9)

**Files:** models `sine_flow.ode`, `rc_circuit.ode`, `logistic_growth.ode`, `nonuniform_oscillator.ode` (1.1.1 uses the existing `lorenz.ode`); six scripts under `books/strogatz/figures`, six instances under `tests/+figproof/+inst`; modify `tests/StrogatzFigureTest.m` (six `check_` methods), `books/strogatz/manifest.json` (18 rows), `tests/FigproofTest.m` (done count 18), `tests/StrogatzProofSampleTest.m` (`notSampled` gains a `skipped` table), `books/strogatz/PROOFS.md`.

- [x] Closed forms (derived in the T4 paragraphs): sine flow `sineFlow`; RC circuit q = C V0 + (q0 - C V0) e^(-t/(RC)); logistic n = k / (1 + (k/n0 - 1) e^(-r t)); nonuniform oscillator through u = tan(theta/2), for theta0 in (-pi, pi).
- [x] Extra claims per row: "increasing" and "below pi" (2.1.2); "monotone" and "stays in its band" (2.1.3); "increasing" and "below the limit" (2.2.5); "monotone" and "between start and k" (2.3.4); "increasing" and "full turns" (4.3.6); "end time" and "ode45 at t = 1" through `trajectory` (1.1.1).

### Task 3: sampled tests for 2.1.2, 2.2.5, 2.3.4 and 4.3.6 (7a12858)

**Files:** modify `tests/StrogatzProofSampleTest.m`.

- [x] Seeds 12 to 15, 20 draws each (230 sets in all). 2.2.5 runs four time constants; 2.3.4 rejects a draw with k within 0.1 of a start; 4.3.6 rejects a draw whose run is within 1e-3 of a whole number of turns.

### Task 4: the tieField verifier (f802a6c)

**Files:** create `tests/+figproof/tieField.m` and `tests/+figproof/+internal/{tagCounts,quiverData}.m`; modify `tol.m` (`field`), `tests/FigproofTest.m`, `books/strogatz/PROOFS.md`.

- [x] Failing cases first on toy figure 0.0.19 (x' = p y, y' = -x on a 5 by 5 grid, so the origin is a grid point with a zero field), then the verifier as in ruling 5.

### Task 5: rows 2.8.2 and 2.8.3 (977eaa0)

**Files:** model `logistic_time_state.ode`; two scripts, two instances; modify `tests/StrogatzFigureTest.m`, `books/strogatz/manifest.json` (20 rows), `tests/FigproofTest.m` (20), `tests/StrogatzProofSampleTest.m`, `books/strogatz/PROOFS.md`.

- [x] 2.8.2: `tieField`, "window" (moved), "markers", "arrows point right", "slope sign". 2.8.3: `tieField` with "window" and "markers", and `closedForm` on the four solutions with the closed form [s0 + t, 1/(1 + (1/x0 - 1) e^(-t))] and "time axis" (AbsTol 1e-10).

### Fix after the review of Tasks 1 to 3 (f37960a)

- [x] `sineFlow` band (ruling 22), with a test that failed first; the theta0 range in the 4.3.6 paragraph.

### Fix after the review of Tasks 4 and 5 (4fcb7c7)

- [x] `tieField` keeps NaN arrows in its bound and needs the even grid (ruling 5), with two mutants that failed first; the `sineFlow` test gains starts at 3 pi and -3 pi; the missing 2.8.3 `tieField` Mapping row.

### Task 6: linear-system helpers (67fccad)

**Files:** create `tests/+figproof/+internal/{linearFlow,linearKind,linearPointClaims,eigLines,lineGap,linearInstance,linearAppClaims,energyDrift,returnGap}.m`; modify `tests/FigproofTest.m`.

- [x] Unit cases first: `linearFlow` against `expm` (scaled gap below 1e-12, over the rows' matrices plus spirals and a degenerate node), the `linearKind` table, `eigLines` and `lineGap` (sign and order free, infinite on a wrong size), `energyDrift` and `returnGap` on an exact center orbit and on a scaled one.

### Task 7: rows 5.1.2, 5.1.3, 5.1.4 and 5.3.1 (3ba70d8)

**Files:** model `linear2.ode`; four scripts, four instances; modify `tests/StrogatzFigureTest.m`, `books/strogatz/manifest.json` (24 rows), `tests/FigproofTest.m` (24), `tests/StrogatzProofSampleTest.m`, `books/strogatz/PROOFS.md` (the T2 sentence of ruling 20 and the paragraphs).

- [x] 5.1.2: `tieField`, "window", "markers", "clockwise". 5.1.3 and 5.3.1: the center Point through `linearPointClaims`, `closedForm` with `linearFlow`, "energy", "returns to the start", app claims. 5.1.4: four `simulate` calls over fractions of the period, "marked points" against `linearFlow`, "energy", "returns to the start".

### Task 8: rows 5.2.2, 5.3.2 and 5.1.5 (057f25e)

**Files:** three scripts, three instances; modify `tests/StrogatzFigureTest.m`, `books/strogatz/manifest.json` (27 rows), `tests/FigproofTest.m` (27), `tests/StrogatzProofSampleTest.m`, `books/strogatz/PROOFS.md`.

- [x] 5.2.2: `linearType` on the saddle Point, `closedForm`, app claims with "eigenvector lines". 5.3.2 and 5.1.5: one instance per panel (builders take the panel number, default 1), each panel checked inside a `ContextCase` that names it.

### Fix after the whole-branch review (e04ab24)

- [x] "eigenvector lines" reads the drawn geometry (ruling 13), with a mutant that turns a drawn line and failed first; `lineGap` returns Inf on an entry that is not finite; the arrow sentences of `PROOFS.md` say each arrow is a positive multiple of the field itself on the square grid.

### Task 9: freeze, timings, theorem map and report (d489462, and the docs commit)

**Files:** modify `tests/+figproof/+internal/tol.m` (freeze comments), `books/strogatz/PROOFS.md` (the table under "How the checks map to the theorems" and the sampled sentence), `docs/STATUS.md`; create this plan.

- [x] Freeze `closed` and `field` by the freeze rule over the figure and sampled logs; time both classes cold, each in a fresh MATLAB with nothing else running; run the full suite and the cargo checks; write the STATUS report.

## Tolerances

Proposed before any measurement on 2026-12-02, then measured. The margin is the tolerance over the worst residual.

| Name or claim | Proposed | Worst residual | Where | Margin | State |
|---|---|---|---|---|---|
| `closed` (tol.m), max abs(X - Xc)/(1 + abs(Xc)) at the solver's points | 1e-6 | 2.21e-11 | 2.3.4, sampled (book rows 1.65e-11, 4.3.6) | 4.5e+04 | frozen 2026-12-03 at the proposed value |
| `field` (tol.m), arrow gap over the grid cell | 1e-12 | 0 | 2.8.2, 2.8.3, 5.1.2 | Inf | frozen 2026-12-03 at the proposed value |
| time axis of 2.8.3, max abs(s - s0 - t) (literal) | AbsTol 1e-10 | 2.22e-16 | 2.8.3 | 4.5e+05 | literal |
| eigenvector lines, `lineGap` (literal) | bound 1e-9 | 1.57e-16 | 5.2.2, 5.3.2 | 6.4e+06 | literal |
| center energy drift, relative (literal) | bound 1e-6 | 1.1e-11 | 5.1.4 | 9.1e+04 | literal |
| return after one period (literal) | AbsTol 1e-6 | 5.51e-12 | 5.1.4 | 1.8e+05 | literal |
| marked points against `linearFlow` (literal) | AbsTol 1e-6 | 8.24e-12 | 5.1.4 | 1.2e+05 | literal |
| 1.1.1 against ode45 at the first sample at or after t = 1 (literal) | bound 1e-6 | 2.38e-11 | 1.1.1 | 4.2e+04 | literal |
| `linearFlow` against `expm`, scaled by 1 + abs (FigproofTest literal) | 1e-12 | 1.72e-15 | matrix [1 1 4 -2] | 581 | literal, measured once by a probe |

The probe of 2026-12-02 measured the worst closed-form residual at 1.65e-11 (4.3.6), the field gap at exactly 0, the time axis at 2.22e-16, the center drift at 1.09e-12 (app) and 1.1e-11 (simulate), the return gap at 8.27e-13 and 5.53e-12, and 1.1.1 against ode45 at 2.38e-11. Every one stayed under its proposed value, so every proposed value stands.
