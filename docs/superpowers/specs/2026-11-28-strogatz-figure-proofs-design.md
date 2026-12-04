# Strogatz figure proofs: design

Date: 2026-11-28. State: the owner approved design sections 2 to 5 on 2026-11-28. The theorem list (section 1) follows the owner's "Theorem + verifier pkg" answer and awaits owner confirmation, as do the items under "Owner items". The owner handed later approvals to the advisor on 2026-11-28; the advisor's review before plan A asked for the amendments below, which the owner has not yet seen.

## Amendments after the advisor review (2026-11-28)

Each change below is for the owner to confirm.

1. **Claims are grouped by the object they read.** A claim names the `out` field it reads (`Group`), and every expected value is a closed form in `Values` instead of a book number. Without this the sampled test could not reuse the claims, since a draw has its own parameter values and no full script output. See "Claims".
2. **`p(alpha)` is replaced by `pbase` and `rowParams`.** The fixed parameters of a row come from `Values`, and a verifier checks that the branch kept them. See "Parameters of a row".
3. **New instance fields** `pnames`, `pbox`, `isMap` and `move`. `tieRhs` now samples the parameters too.
4. **Step 2 names its exact test functions**, and its tolerances (`f`, `test`, `cusp`) are added to "New tolerances", in one struct.
5. **`check` is built on `IsEqualTo` with `satisfiedBy`**, so it has the semantics of `verifyEqual` by construction.
6. **The moved-claim test moves from `FigproofTest` to `StrogatzFigureTest`**, since it needs each figure's real output, and "Done means" now asks for its 12 log lines.
7. **`splitDistance` calls `figproof.internal.yZero`.** The other moved helper bodies stay unchanged.
8. **Three instances gain claims only the sampled test reads** (5.2.8, 6.4.7 and 8.4.3).

## Goal

The owner asked: "lets see if we can write a general proof for the figures and then apply and test so it matches up", and then "if needed a lean coding proof can be used, make sure lean is up to date and usable".

Today each done row of `books/strogatz/manifest.json` has its own hand-written check in `tests/StrogatzFigureTest.m`. This part replaces those one-off checks with a small set of general theorems (T1 to T7). For each theorem we write down the math, prove what we can in Lean 4 with Mathlib, and write one MATLAB verifier. Each figure then becomes an instance of a theorem: the verifier checks PhaseCont's output against the theorem's conditions and the figure's closed forms. A sampled test runs the same verifiers on random parameter sets drawn from each model's family, so a check does not pass only at the book's values.

This part adds no public API, no Rust code, no C ABI change and no dependency of the toolbox. Lean and Mathlib are a dependency of the repo's CI only; the owner chose that ("In repo + own CI job").

## Owner answers (2026-11-28)

| Question | Answer |
|---|---|
| What a proof is here | Math plus a shared checker |
| Which values | Book values plus sampled values |
| Code shape | One theorem, one verifier package |
| Lean placement | In the repo, with its own CI job |
| Design sections 2 to 5 | Approved one at a time |
| Theorem list (section 1) | Follows the "Theorem + verifier pkg" answer; awaits owner confirmation |

## What "proof" means: labels

Every claim in PROOFS.md carries one label.

| Label | Meaning |
|---|---|
| L | Proved in Lean 4 with Mathlib, no `sorry`, axioms audited |
| H | Proved by hand in PROOFS.md |
| C | Cited from a textbook theorem, by book and section |
| N | Checked numerically against an independent oracle (`ode45`, `fzero`, `eig`) |

PROOFS.md first writes every algebraic claim as H, with its derivation. A claim becomes L in the commit that adds its Lean theorem and its `Audit.lean` entry, after `lake build` and the audit pass locally. `lean.yml` lands with the first Lean file, so CI checks every L from then on. If a Lean proof turns out to be too hard, the claim stays H, PROOFS.md says why, and the owner is told. A `sorry` is never committed.

The Labels column below gives each claim's target label. A claim whose target is L carries H until its Lean proof lands.

## The theorems

PROOFS.md lives at `books/strogatz/PROOFS.md`. It holds one heading per theorem (`## T1` to `## T7`). Each section states the theorem, its conditions, the claims each figure needs, and a label for each claim. Citations name the book and section only. No book text, captions or data tables go into the file (rule 5 of the figure scripts design).

| Id | Theorem | Figures | Labels |
|---|---|---|---|
| T1 | Equilibria of a 1D flow `x' = f(x)`: a zero `x*` with `f'(x*) > 0` is unstable, with `f'(x*) < 0` stable | 2.2.6 | L for the root (exactly one zero, in (0, 1)) and for `f'(x*) = 1 + sin x* > 0`; H for the stability statement |
| T2 | Linear 2D systems `x' = A x`: eigenvalues are the roots of `l^2 - tau l + Delta`; the type follows from the signs of `Delta`, `tau` and `tau^2 - 4 Delta` | 5.2.8 | L |
| T3 | Equilibria of a 2D flow and their linearization; a hyperbolic equilibrium has the type of its linearization (Hartman-Grobman) | 6.4.7 | L for the closed forms of the equilibria and their Jacobians; C for Hartman-Grobman |
| T4 | Trajectories: a locally Lipschitz right-hand side has a unique solution, so PhaseCont and `ode45` approximate the same curve | 9.3.2, the trajectories of 6.4.7 | L for uniqueness (Mathlib `ODE_solution_unique`), with the downgrade rule; N for the `ode45` comparison |
| T5 | Codimension-one loci of equilibria under one parameter: fold (`f = 0`, `f_x = 0`), symmetric branch point, cusp (`f = f_x = f_xx = 0`), Hopf (2D: `tau = 0`, `Delta > 0`; 3D: the cubic `l^3 + p l^2 + q l + s` has roots `+-i omega` exactly when `p q = s` and `q > 0`, with `omega^2 = q`) | 3.4.2, 3.6.2, 8.3.4, 9.5.1 (Hopf part) | L for the loci and closed forms; C for the nondegeneracy theorems (Sotomayor for folds and branch points, the Hopf theorem) |
| T6 | Cycles: near a Hopf point the cycle period tends to `2 pi/omega`; a computed cycle closes under the flow; a homoclinic orbit appears where the unstable manifold of the saddle meets its stable manifold | 9.5.1, 8.4.3 | C for the period at onset; N for closure and for the homoclinic parameter |
| T7 | Maps: fixed points `x = g(x)` and their multiplier `g'(x*)`; branch point at multiplier 1, period doubling at -1; the logistic 2-cycle; the Henon image | 10.1.3, 10.3.4, 12.2.2 | L |

Closed forms each figure uses, all derived from our own `.ode` files:

- 2.2.6: `f = x - cos x`, `f' = 1 + sin x`.
- 5.2.8: `A = [0 1; -k -c]`, `tau = -c`, `Delta = k`.
- 6.4.7: equilibria (0, 0), (0, 2), (3, 0), (1, 1).
- 3.4.2: branch point at `r = 0`; `x = 0` has eigenvalue `r`; `x^2 = r` has eigenvalue `-2r`.
- 3.6.2: the fold curve is `r = 3x^2`, `h = -2x^3`, so `27h^2 = 4r^3`, with the cusp at the origin.
- 8.3.4: `x* = a/5`, `y* = 1 + x*^2`, `Delta = 5 b x*/(1 + x*^2)`, Hopf curve `b = 3a/5 - 25/a`; at `a = 10`, Hopf at `b = 3.5` with `omega = sqrt 7`.
- 9.5.1: `r_H = sigma(sigma + b + 3)/(sigma - b - 1) = 470/19`, `omega^2 = b(sigma + r_H) = 1760/19`.
- 8.4.3: at (1, 0) the Jacobian is `[0 1; -1 mu + c]`, so Hopf at `mu = -c` with `omega = 1`.
- 10.1.3: the fixed point of `cos`, multiplier `-sin x*`.
- 10.3.4: branch point at `r = 1`, period doubling at `r = 3`, and of the 2-cycle at `r = 1 + sqrt 6`.
- 12.2.2: the image `(1 - a x^2 + y, b x)`.

Task 1 of the plan confirms every citation and every closed form against a reference or a derivation. A formula that cannot be confirmed stops that claim and goes to the owner (rule 9); work on the other claims goes on.

## The verifier package

All MATLAB code for this part lives in `tests/+figproof/`. Nothing ships in the `.mltbx`.

### Instances

`tests/+figproof/+inst/fig_<chapter>_<section>_<n>.m` takes the figure's `Values` struct (from the script's `out.Values`, or a sampled set) and returns a struct:

| Field | Content |
|---|---|
| `figure` | the figure number, for example `"3.6.2"` |
| `theorems` | the theorem ids, for example `["T5"]` |
| `f` | handle `f(x, p)`: the right-hand side (flow) or the image (map), written by hand from the `.ode` file; column in, column out, `p` a numeric column in `model.Parameters` order |
| `J` | handle `J(x, p)`: the Jacobian, written by hand |
| `pbase` | the full parameter column at the instance's `Values`, in `model.Parameters` order (empty for a model without parameters) |
| `pnames` | the parameter names in that order; `tieRhs` requires them to equal `model.Parameters` |
| `box` | the state box `[lo hi]` per state variable that `tieRhs` samples; every verifier fails when a state it evaluates `f` or `J` at lies outside it (`figproof.internal.inTieBox`) |
| `pbox` | the parameter box `[lo hi]` per parameter that `tieRhs` samples (empty when there are no parameters); the same check applies to the parameters |
| `isMap` | true for a map model |
| `claims` | struct array of the figure's closed forms (see below) |
| `move` | the `Label` of one claim, which the moved-claim test shifts (see "Tests of the checks themselves") |

A missing or malformed field raises `figproof:badInstance`.

**Parameters of a row.** `figproof.internal.rowParams(inst, free, alpha)` returns `inst.pbase` with the entries at the indices `free` (a branch's `FreeIndex`) replaced by `alpha` (one row of the branch's `Alpha`). The fixed parameters therefore come from `Values`, never from a guess. A verifier on a branch also checks that the branch's `P` at the other indices equals `pbase` exactly.

**Claims.** Each claim is made by `figproof.internal.claim(label, group, actual, expected, AbsTol = a, RelTol = r, Kind = k)`:

| Field | Content |
|---|---|
| `Label` | the claim's name, unique within the instance |
| `Group` | the `out` field the claim reads, for example `"Branch"`, `"Curves"` or `"Point"` |
| `Actual` | handle `@(obj)` on that object |
| `Expected` | a number, or a handle `@(obj)` |
| `AbsTol`, `RelTol` | as in `check`; `NaN` means not given |
| `Kind` | `"check"` (through `check`) or `"bound"` (through `bound`, `Actual < Expected`) |

Every `Expected` is a closed form in `Values`, never a literal copied from the book's parameter values: for example `3a/5 - 25/a` (not 3.5) and `-c` (not -1). The sampled test can then build an instance from any draw and run the same claims. Groups use the `out` field names (`Point`, `Points`, `Trajectory`, `Trajectories`, `App`, `Branch`, `Branches`, `Curve`, `Curves`, `Cycles`, `Homoclinic`, `Transcritical`, `Doubling`, `Result`), and the sampled test builds structs with the same field names. A group that a verifier names but that holds no claim raises `figproof:badInstance`.

`figproof.claims(tc, inst, obj, group, Only = label)` runs the claims of one group on one object, or the one claim named by `Only`. This is step 3 of every verifier.

### Verifiers

| Verifier | Theorem | Checks |
|---|---|---|
| `tieRhs(tc, inst, model)` | all | see "Step 1" below |
| `equilibrium1d(tc, inst, pt)` | T1 | `f(x*) = 0`, the sign of `f'(x*)` and the reported stability |
| `linearType(tc, inst, pt)` | T2 | `tau`, `Delta`, the eigenvalues and `Point.classify` against the region |
| `equilibria(tc, inst, pts)` | T3 | each point solves `f = 0`, matches a claimed equilibrium, and has eigenvalues equal to `eig(inst.J)` |
| `trajectory(tc, inst, traj)` | T4 | the trajectory against `ode45` on `inst.f` at RelTol and AbsTol 1e-12 |
| `locus(tc, inst, curve, kind)` | T5 | `kind` is `"LP"`, `"BP"`, `"CP"` or `"H"`; the theorem's defining equations hold at every row, and the special points match the claims |
| `cycle(tc, inst, lc)` | T6 | the first period against `2 pi/omega`; closure and midpoint pass under `ode45`; the largest entry of `abs(f)` at the first mesh point above tolerance `f`, so the orbit is not constant |
| `homoclinic(tc, inst, hom)` | T6 | the parameter against the manifold-splitting oracle |
| `map(tc, inst, obj, kind)` | T7 | iterates, fixed points, multipliers, minimal period k of fixed points of F^k (rows at a period doubling of the k/2 orbit exempt), branch and period-doubling points, the 2-cycle, the image |

Every verifier takes `Group = g` and ends by calling `figproof.claims(tc, inst, obj, g)`.

`cdJacobian`, `splitDistance` and `yZero` move from `StrogatzFigureTest.m` into `tests/+figproof/+internal/` with their bodies unchanged. The one edit is the package prefix: `splitDistance` calls `figproof.internal.yZero`, since a package function cannot see a local function of another file.

### The three steps of every verifier

1. **Step 1, the tie.** `tieRhs` draws 50 points in `inst.box`, each with a parameter column in `inst.pbox`, from a local `RandStream("twister", Seed = 0)`. At each point it requires `|inst.f - model.rhs| <= 1e-13 (1 + |model.rhs|)` element by element. It also requires `|inst.J - cdJacobian(model.rhs)| <= 1e-7 (1 + |inst.J|)`. This ties the hand-written `f` and `J`, which the other steps use, to the `.ode` file PhaseCont compiled.
2. **Step 2, the theorem's condition.** At every output row the verifier evaluates the theorem's defining equations with `inst.f` and `inst.J`, for example `f = 0` and `det J = 0` on a fold curve. The exact test functions:
   - every row: `|f| <= tol.f`;
   - fold (LP): `det J`;
   - branch point (BP): the smallest singular value of `[J, f_alpha]`, with `f_alpha` by a central difference of `inst.f` with step 1e-6;
   - cusp (CP, 1D only): `f_x` and `f_xx`, with `f_xx = (J(x + h) - J(x - h))/(2h)`, `h = 1e-6`;
   - Hopf in 2D: `tau = trace J = 0`, `Delta > 0`, and the reported `omega` against `sqrt(Delta)`;
   - Hopf in 3D: with `p = -trace J`, `q` the sum of the principal 2-by-2 minors and `s = -det J`, the residual `(p q - s)/(1 + |p q| + |s|)`, `q > 0`, and `omega` against `sqrt(q)`;
   - maps: the fixed-point residual `g^m(x) - x` with `m` the branch's `Iterate`, `det(J_m - I)` for a fold, the smallest singular value of `[J_m - I, g_alpha]` for a branch point, and `det(J_m + I)` for period doubling.

   The rows are every row when the branch's `Type` equals the kind, and otherwise the special points of that kind. Finding no points is a recorded failure.
3. **Step 3, the closed forms.** The verifier runs `figproof.claims` on the object for its group.

### New tolerances

The tolerances in the 12 checks today are fixed and move unchanged. The ones below are new, since nothing measured them yet:

- the `tieRhs` bound on `f`, proposed at `1e-13 (1 + |model.rhs|)` (rounding in `pow`, `cos` and the order of operations scales with the largest term, not with `f`);
- the `tieRhs` bound on `J`, proposed at `1e-7 (1 + |inst.J|)`;
- the step-2 tolerances, which live in one struct, `tests/+figproof/+internal/tol.m`: `f` (the residual of `f = 0`, proposed 1e-8), `test` (fold, branch point and Hopf test functions, proposed 1e-6) and `cusp` (the cusp `f_x` and `f_xx`, proposed 1e-6). The cusp value is expected to measure above 1e-6, because the engine locates `x` only to about the square root of its error in `(h, r)`, and `f_xx` is a second difference; that reason is recorded at the freeze. The struct also holds the old values the step-3 checks reuse (`eig` 1e-6 from 6.4.7, `iterate` RelTol 1e-15 from 10.1.3, `image` 1e-14 from 12.2.2), which are not new and do not change;
- every sampled check, which applies a book-value tolerance at new parameter values, in particular T4 at random Lorenz parameters and T6 on `homoclinic` (8.4.3 has no period check, so its period and closure tolerances come from 9.5.1, a different model, after 5 LC steps).

Every label of a check that uses a `tol` field carries the tag `[tol <name>]`, so the log can be searched for the worst residual of each field. Each frozen value gets a comment with its worst residual, its margin and the date.

The plan measures each one once over all of its inputs and records the worst residual and the margin (tolerance over worst residual). If the worst residual is under the proposed value, that value stays. If not, the plan sets the tolerance to the smallest power of ten at least 10 times the worst residual and records why. Either way the value is then frozen, the no-change rule applies to it from then on, and the owner confirms it.

### One check helper

Every comparison in the package goes through `figproof.internal.check(tc, actual, expected, AbsTol = a, RelTol = r, Label = s)`. It has the semantics of `verifyEqual`: element by element, and a value passes when it meets either tolerance that is given. It is built on `matlab.unittest.constraints.IsEqualTo(expected, Within = t)` and its `satisfiedBy` method, with `t` an `AbsoluteTolerance`, a `RelativeTolerance` or `AbsoluteTolerance | RelativeTolerance`, and no `Within` when neither is given (exact). The residual for the log is computed separately. `Label` names the figure, the theorem, the claim and the row. A one-sided bound (`verifyLessThan` in today's checks) goes through `figproof.internal.bound(tc, value, limit, Label = s)`, with the same strictness as the old call.

### Migration of the 12 checks

`StrogatzFigureTest` keeps one `check_<script>` method per done row, since `manifestRowsFollowTheSchema` requires them. Each method's body becomes: build the instance, call `tieRhs`, call the verifiers. The tolerances move unchanged. No tolerance is loosened and no check is dropped.

The plan carries a table that maps every assertion in today's 12 check methods (2.2.6, 9.3.2, 6.4.7, 3.4.2, 3.6.2, 8.3.4, 9.5.1, 8.4.3, 10.1.3, 10.3.4, 12.2.2, 5.2.8) to its `Label` in the new code. The migration is done when every row of that table names a label and the test log shows that label. The `strogatz-info` and `strogatz-err` lines stay.

The class's signed 90 s budget stays. The plan measures the cold run before and after the migration; if the migrated class goes over 90 s, that is a finding for the owner.

## The sampled test

`tests/StrogatzProofSampleTest.m` runs 150 seeded draws (the design estimate was about 160) through the same verifiers. Each draw makes one or a few small PhaseCont calls.

| Theorem | Model | Draws | Family and check |
|---|---|---|---|
| T1 | cosine_flow | 20 | guesses in [-1, 2.5]; a point `equilibrium` returns is the one root (T1 proves the root is unique, not that Newton reaches it, so a guess that does not converge is counted and logged, not failed) |
| T2 | damped_oscillator | 20 | `k` in [0.1, 10] (log-uniform), `c` in [-6, 6], with `|c| >= 0.05` and `|c^2 - 4k| >= 0.05 * 4k`; `equilibrium` plus `Point.classify` |
| T3 | rabbits_sheep | 20 | each equilibrium plus a uniform offset in [-0.2, 0.2]^2 as the guess |
| T4 | lorenz | 20 | `sigma` in [5, 15], `r` in [5, 35], `b` in [1, 4], start in [-10, 10]^3; `simulate` to t = 1 against `ode45` |
| T5 | imperfect | 7 | `r` in [0.3, 2]; folds at `h = +-2(r/3)^(3/2)` |
| T5 | chemical_oscillator | 7 | `a` in [7, 18]; Hopf at `b = 3a/5 - 25/a`, `omega^2 = 5 b x*/(1 + x*^2)` |
| T5 | lorenz | 6 | `sigma` in [6, 15], `b` in [1, 3], with `sigma - b - 1 >= 1`; Hopf at `r_H` |
| T6 | homoclinic | 10 | `c` in [0.5, 1.5]; Hopf at `mu = -c`, `omega = 1`; 5 LC steps, then the period and closure checks |
| T7 | logistic_map | 20 | `r` in [0.3, 0.9] or [1.1, 2.9] for the fixed points; `r` in [3.1, 3.4] for the 2-cycle |
| T7 | cosine_map | 10 | starts in a box around the fixed point |
| T7 | henon_map | 10 | `a` in [0.5, 1.5], `b` in [0.1, 0.5], 100 starts, one step |

- **Claims the book-value checks do not use.** A draw makes one small call, so some instances gain a group that only the sampled test reads: 5.2.8 gets `Point` claims (`T = -c`, `D = k` and the type from the region of `(c, k)`), 6.4.7 gets `Point` claims (the distance to the nearest closed-form equilibrium is 0, and `Stable` matches that equilibrium), and 8.4.3 gets `Cycles` claims (the first period against `2 pi`, RelTol 1e-3). They are written the same way as the other claims.
- **Not sampled.** pitchfork (its family is the book's single parameter, already swept by the branch) and the 8.4.3 homoclinic curve (one oracle solve per point is too slow for the budget). The test logs both as not sampled.
- **Seeds.** Row k of the table (1 to 11, top to bottom) draws from its own `RandStream("twister", Seed = k)`, so adding or changing a row leaves the other rows' draws unchanged. A margin condition is met by rejection sampling, with the number of rejections logged.
- **Tolerances.** A sampled check starts from the tolerance of the same claim in the book-value check, measured and frozen as in "New tolerances". After the freeze, a sampled case that cannot meet its tolerance is a finding. It is not retried and the tolerance is not changed.
- **Failure output.** The theorem, the model, the seed index and the sampled values.
- **Budget.** The plan times the cold run and proposes twice that, rounded up, with a target of 30 s or less. The budget is provisional until the owner signs it.

## The Lean project

Layout:

```
books/strogatz/lean/
  lean-toolchain          leanprover/lean4:v4.36.0
  lakefile.toml           mathlib rev "v4.36.0", lean_lib StrogatzProofs
  lake-manifest.json      committed
  StrogatzProofs.lean     imports every file below
  StrogatzProofs/Classes/T1.lean ... T7.lean
  StrogatzProofs/Figures/F2_2_6.lean, F3_4_2.lean, ...
  StrogatzProofs/Audit.lean
  test/SorryFixture.lean  outside the default target
```

- `books/strogatz/lean/.lake/` goes in `.gitignore`.
- `buildfile.m` packages `toolbox/` only, so `books/` stays out of the `.mltbx`. The plan checks the package file list to confirm it.
- Imports are narrow (the Mathlib files a proof uses, not `import Mathlib`), to keep builds short.
- The class files state the general theorems (the T2 case split, the T5 fold and Hopf conditions, the T7 fixed-point and 2-cycle facts). The figure files prove the closed forms, with `HasDerivAt`, `Matrix.det_fin_two`, `Matrix.det_fin_three`, `field_simp`, `ring` and `norm_num`.

Proof sketches the plan starts from:

- 2.2.6: `f(0) = -1 < 0` and `f(1) = 1 - cos 1 > 0`, so the IVT gives a root in (0, 1). There is no root for `x <= 0`: on [-1, 0], `cos x > 0 >= x`, and for `x < -1`, `x - cos x <= x + 1 < 0`. There is no root for `x >= 1`: `f(1) > 0`, and for `x > 1`, `x - cos x > 1 - cos x >= 0`. On [0, 1], `f' = 1 + sin x >= 1`, which gives uniqueness there and `f'(x*) > 0`.
- 5.2.8: the characteristic polynomial of a 2-by-2 matrix and the case split on its discriminant.
- 3.6.2: `f = 0` and `f_x = 0` hold exactly when `r = 3x^2` and `h = -2x^3`.
- 8.3.4: `field_simp` on the Hopf condition at `x* = a/5`.
- 9.5.1: `(l^2 + q)(l + p) = l^3 + p l^2 + q l + p q`, with the Jacobian's characteristic polynomial from `det_fin_three`.
- 10.3.4: the factorization of `g(g(x)) - x` by `ring`, and the 2-cycle multiplier `4 + 2r - r^2`, which equals -1 at `r = 1 + sqrt 6`.

### No gaps

- No `sorry`, `admit` or `axiom` in our files. CI greps `books/strogatz/lean/StrogatzProofs/` for the three as whole words, outside comments.
- `Audit.lean` lists every theorem the manifest names. For each, it runs `Lean.collectAxioms` and fails with an error if the result holds anything outside `propext`, `Classical.choice` and `Quot.sound`.
- `test/SorryFixture.lean` holds one theorem proved by `sorry` and runs the same audit on it. CI requires that this file fails, which shows the audit catches a `sorry`.

### Dependency licenses

Checked on 2026-11-28 in the smoke project `~/phasecont-wip/lean-check-2026-11-28`: mathlib, batteries, aesop, Qq, proofwidgets, plausible, LeanSearchClient and importGraph are Apache-2.0, and Cli is MIT. All are on the list in rule 2. `cargo deny` does not see them, so the CI job checks each `.lake/packages/*/LICENSE` and fails on anything outside Apache-2.0 and MIT. A Mathlib bump that brings a new package or license fails the job until the owner rules on it.

## CI job

A new workflow, `.github/workflows/lean.yml`:

- **Triggers.** Pushes and pull requests that touch `books/strogatz/**` or the workflow file, a weekly schedule, and `workflow_dispatch`.
- **Steps.**
  1. `actions/checkout`, pinned by full SHA as in `ci.yml`.
  2. Download the elan v4.4.0 release binary for x86_64 Linux and check its sha256 (recorded in the workflow when the plan writes it).
  3. `lake exe cache get`, which downloads about 900 MB of Mathlib build files.
  4. `lake build`.
  5. The audit: build `Audit.lean`, then require `test/SorryFixture.lean` to fail.
  6. The license check and the `sorry`/`admit`/`axiom` grep.
- **No `actions/cache`.** The unpacked Mathlib is 7.4 GB, which would crowd the repo's 10 GB cache limit. The expected run time is 3 to 5 min. The job does not count toward the MATLAB 90 s budget.
- The workflow uses no action beyond the ones `ci.yml` already pins. The elan binary is a download checked by hash, not an action. The owner's "In repo + own CI job" answer covers both.

## The manifest `proof` field

Every done row of `manifest.json` gets a `proof` field, for example:

```json
"proof": {"theorems": ["T5"], "lean": ["StrogatzProofs.F3_6_2.fold_locus"], "labels": ["L", "C"]}
```

`manifestRowsFollowTheSchema` changes:

- A done row must have `proof`; a blocked row may omit it.
- Each id in `theorems` must be a `## T<n>` heading in `books/strogatz/PROOFS.md`.
- Each label must be one of L, H, C and N.
- If `labels` holds L, `lean` must not be empty. Each Lean name must appear as `theorem <name>` in its file (the name `StrogatzProofs.F3_6_2.fold_locus` points to `StrogatzProofs/Figures/F3_6_2.lean`) and in the list in `Audit.lean`.

All of this is a text check, so MATLAB tests need no Lean install.

## Ties between the three copies of each model

Each model exists three times: the `.ode` file PhaseCont compiles, `inst.f` and `inst.J` in MATLAB, and the Lean definitions.

| Tie | How |
|---|---|
| `.ode` and MATLAB | `tieRhs`, numerically, in every check |
| `.ode` and Lean | each figure file with an L label starts with the `.ode` equation lines copied as comments (`-- ode: x'=h+r*x-x^3`). The equation lines are the lines of the `.ode` file that contain `'=` or `(t+1)=`. A MATLAB test reads them and requires the same lines, in the same order, as the file's `-- ode:` comments |
| Lean definitions and that header | review, citing the PROOFS.md section; this includes parameter values, since Lean writes exact values such as `8/3` where the `.ode` file has `2.6666666666666665` |
| Lean claims and `inst.claims` | review, citing the PROOFS.md section |

A change to an `.ode` file therefore fails a test until the Lean header changes too. A `pc-codegen` emitter for Lean would close the review-only ties; it is out of scope.

## Error handling

- A failed check prints its `Label`, the actual and expected values, the residual and the tolerance.
- A failed sampled check also prints the class, the seed index and the sampled values.
- A failed `tieRhs` prints the worst point and its `|Delta f|`.
- A bad instance raises `figproof:badInstance`.
- A failure in any of these is a finding. It is not retried, and no frozen tolerance changes.

## Tests of the checks themselves

- `figproof.internal.RecordingCase` is a small handle class with the methods `check` and `bound` call. It records failures instead of failing.
- **The moved-claim test runs in `StrogatzFigureTest`**, not in `FigproofTest`, since it needs each figure's real output. After the figure's own check passes, `figureMatchesItsOracle` takes the claim named by `inst.move`, shifts its `Expected` by 10 times its tolerance (`figproof.internal.moveClaim`), runs only that claim (`Only = inst.move`) on a `RecordingCase`, and requires exactly one recorded failure. It prints `figproof-moved <label> caught`. `moveClaim` raises an error for a claim of kind `"bound"` and for a claim with no tolerance. The row whose `state` is `"none"` is skipped, as today.
- `tests/FigproofTest.m` passes it to the verifiers:
  - `inst.f` plus `1e-6 x` must make `tieRhs` fail, and so must `inst.J` plus 1e-4; the unchanged instance must pass; a `pnames` that differs from `model.Parameters` raises an error;
  - `locus` with the wrong `kind` must fail, on the 3.6.2 output: a fold check on every row of the `h` branch, and a branch-point check on that branch, which has no branch points;
  - `check` with only AbsTol, only RelTol, both, and neither, must match `verifyEqual` on a small table of cases;
  - `bound`, `figproof.claims` on small structs, `moveClaim` and `figproof:badInstance` each have their own cases.
- A check that cannot fail is a defect and blocks that figure's migration.

## Order of work

The work splits into two plans.

**Plan A (MATLAB).**

1. PROOFS.md: T1 to T7, the claims per figure and the citations, each confirmed (rule 9). Labels are H, C and N only.
2. The `figproof` skeleton: `check`, `bound`, `RecordingCase`, `tieRhs`, the moved helpers, and their tests in `FigproofTest`. The `tieRhs` tolerances are measured and frozen here.
3. Migrate the 12 checks one figure at a time, with the mapping table; cold timing before and after.
4. `StrogatzProofSampleTest`: measure and freeze its tolerances, then its cold timing and the proposed budget.
5. The manifest `proof` field on every done row, with `lean` empty, and the new schema checks.
6. Docs: STATUS, and a short section in PROOFS.md on how the checks map to the theorems.

**Plan B (Lean).**

1. The Lean project and `lean.yml` (audit, fixture, license check, grep) together, with the first class file.
2. The other class files, then the figure files. Each claim flips from H to L in the commit that adds its theorem and its `Audit.lean` entry, with the manifest row's `lean` list and the header tie test in the same commit.
3. Docs: STATUS, and how to build the Lean project, in PROOFS.md.

The rework of the uncommitted chapters 1, 2, 4 and 5 plan (`docs/superpowers/plans/2026-11-27-strogatz-chapters-1-2-4-5.md`, with its 8 review findings), so new figures use the package from the start, is a follow-up after plan A.

## Done means

- All 12 book-value checks pass through the verifiers with unchanged tolerances, and the mapping table has a label for every old assertion.
- Every test in `FigproofTest` passes, which means every mutation is caught, and the log of `StrogatzFigureTest` has one `figproof-moved <label> caught` line for each of the 12 figures.
- `StrogatzProofSampleTest` passes every seed within its budget.
- Every new tolerance has a recorded worst residual and margin, and is frozen.
- Plan B: `lean.yml` is green on a pushed commit: `lake build` passes, the audit is clean, and the `sorry` fixture fails as required.
- The manifest has a `proof` field on every done row, and the schema test passes.
- The full MATLAB suite has 0 failures. The four cargo checks give the same counts as before, since no Rust code changes.

## Owner items

- Add Lean to rule 4 in CLAUDE.md (the owner's file; not edited by us).
- Confirm the theorem list (section 1).
- Sign the sampled test's budget.
- Confirm each new tolerance after its measurement.
- Rule on any formula that could not be confirmed.
- Nothing is merged and `main` does not move.

## Out of scope

- Figures beyond the 12 done rows, except through the chapters 1, 2, 4 and 5 follow-up.
- A Lean emitter in `pc-codegen`.
- Lean proofs of Hartman-Grobman, the Hopf theorem or Sotomayor's theorem, which Mathlib v4.36.0 lacks; they stay C.
- Any change to the toolbox, the engine, the C ABI or the `.mltbx` contents.
