# Theorems behind the Strogatz figures

The figure tests check each figure against a general result, T1 to T7 below, and against closed forms derived here from the model equations. Each claim carries one label:

- **L**: proved in Lean, in `books/strogatz/lean` (see "Lean proofs" below).
- **H**: proved by hand in this file.
- **C**: cited to a book, by book and section or theorem number.
- **N**: checked against an independent numerical oracle (a base MATLAB solver at tight tolerance).

Books: **S** is Strogatz, Nonlinear Dynamics and Chaos, 3rd edition. **K** is Kuznetsov, Elements of Applied Bifurcation Theory, 4th edition.

The book rows run in `tests/StrogatzFigureTest.m` and the random-parameter rows in `tests/StrogatzProofSampleTest.m`. Both call the verifiers in `tests/+figproof`. Each figure's model equations are written by hand in `tests/+figproof/+inst/fig_*.m` and tied to the compiled model by `figproof.tieRhs` on 50 random points, so they are an oracle that does not come from the engine.

## T1: Stability of a fixed point of a one-dimensional flow

**Statement.** Let x' = f(x) with f continuously differentiable, and let f(x*) = 0. If f′(x*) < 0, x* is asymptotically stable. If f′(x*) > 0, x* is unstable. The linearization at x* has the single eigenvalue f′(x*).

**Proof (H).** Put η = x − x* and a = f′(x*). Then η' = aη + o(η). Pick δ > 0 with |o(η)| ≤ |a| |η| / 2 for |η| < δ. If a < 0, then (η²)' = 2ηη' ≤ −|a| η² while |η| < δ, so η decays to 0. If a > 0, then (η²)' ≥ a η² while |η| < δ, so every η ≠ 0 leaves the interval. **Citation (C):** S 2.4.

**Verifier.** `figproof.equilibrium1d`: f = 0 at the point (tolerance `f`), f′ is nonzero (tolerance `test`), the engine's eigenvalue equals f′ (tolerance `eig`), and the stability flag equals f′ < 0.

**Figure 2.2.6.** f(x) = x − cos x, f′(x) = 1 + sin x. f(0) = −1 < 0 and f(1) = 1 − cos 1 > 0, so f has a zero in (0, 1). f′ ≥ 0 with zeros only at the isolated points x = −π/2 + 2kπ, so f is strictly increasing and the zero x* is the only one. In (0, 1), sin x* > 0, so f′(x*) = 1 + sin x* > 1 and x* is unstable. Oracle (N): `fzero` from the manifest's start value. Labels: L (a unique root exists, lies in (0, 1), and f has derivative 1 + sin x* > 0 there: `StrogatzProofs.F2_2_6.existsUnique_equilibrium`, `zero_mem_Ioo` and `deriv_pos_at_equilibrium`), H (all of the above, and the stability that follows from f′(x*) > 0 by T1), N (the root's value).

## T2: Classification of linear planar systems

**Statement.** For x' = Ax with A a real 2×2 matrix, let τ = tr A and Δ = det A. The eigenvalues are the roots of λ² − τλ + Δ. If Δ < 0 the origin is a saddle. If Δ > 0 and τ² − 4Δ > 0 it is a node, stable when τ < 0 and unstable when τ > 0. If Δ > 0, τ² − 4Δ < 0 and τ ≠ 0 it is a spiral, stable when τ < 0 and unstable when τ > 0. The boundary cases Δ = 0, τ = 0 with Δ > 0, and τ² = 4Δ are not classified by the verifier. The center and star cases are proved in the paragraphs of the figures that draw them.

**Proof (H).** For A = [a b; c d], det(A − λI) = (a − λ)(d − λ) − bc = λ² − τλ + Δ. The roots are λ± = (τ ± √(τ² − 4Δ))/2, with λ+ λ− = Δ and λ+ + λ− = τ. If Δ < 0 the roots are real with opposite signs. If Δ > 0 and τ² > 4Δ they are real with the sign of τ. If τ² < 4Δ they are a complex pair with real part τ/2. Every solution is a combination of e^(λt) times eigenvectors, or of e^(τt/2) times a rotation, so the signs of the real parts decide stability. **Citation (C):** S 5.2.

**Verifier.** `figproof.linearType`: f = 0 on every row (tolerance `f`), the engine's T and D equal the trace and determinant of J (tolerance `test`), its eigenvalues equal `eig(J)` up to order (tolerance `eig`), and its type equals the type from the signs of Δ, τ and τ² − 4Δ. A row is skipped by the type step when Δ is within a fixed band of 5e-7 of 0 (relative to ‖J‖_F²), or, only when Δ > 0, when τ² − 4Δ is within that band (relative to ‖J‖_F²) or τ is (relative to ‖J‖_F). Skipped rows are logged and fail the type check, except on the book 5.2.8 branch, which passes `AllowSkip = true` (ruling 30 in the rulings list of docs/superpowers/plans/2026-11-28-strogatz-figure-proofs-plan-a.md). A check in which every row is skipped fails.

**Figure 5.2.8.** x'' + cx' + kx = 0 as x' = y, y' = −kx − cy, so A = [0 1; −k −c], τ = −c and Δ = k. With k = 1, τ² − 4Δ = c² − 4. Hence c < −2 is an unstable node, −2 < c < 0 an unstable spiral, 0 < c < 2 a stable spiral and c > 2 a stable node. The trace-determinant plot draws the path (τ, Δ) = (−c, k), the parabola Δ = τ²/4 and the two axes. Labels: L (the matrix, τ and Δ, the characteristic polynomial, and the type of the eigenvalues in each region of c, see Lean proofs), H (that the signs of the real parts decide the stability of x' = Ax).

**Figure 5.1.2.** A = [0 1; −4 0], so τ = 0 and Δ = 4. On the app's square grid each arrow is a positive multiple of (y, −4x) (see `tieField`), so x·V − y·U is a positive multiple of −4x² − y², which is negative off the origin. So every arrow turns clockwise about the origin. Labels: H (the sign of the rotation).

**Figure 5.1.3.** A = [0 1; −4 0], τ = 0, Δ = 4, the center case that T2 leaves out. E = 4x² + y² has E' = 8xy + 2y(−4x) = 0, so every orbit stays on an ellipse E = E(0). The solution is x = x0 cos 2t + (y0/2) sin 2t, y = −2x0 sin 2t + y0 cos 2t, which returns to its start after the period π. The eigenvalues are ±2i. So the origin is a center: every other orbit is a closed curve around it. Labels: H (the energy, the closed form, the period and the eigenvalues).

**Figure 5.1.4.** The same A, from one start. The solution of 5.1.3 runs once around its ellipse in time π, and the k-th marked point is the state at time fractions(k)·π. No spring is drawn. Labels: H (the closed form, the energy and the marked points).

**Figure 5.3.1.** A = [0 1; −2 0], τ = 0, Δ = 2. E = 2x² + y² has E' = 4xy + 2y(−2x) = 0. The solution is x = x0 cos √2t + (y0/√2) sin √2t, y = −√2 x0 sin √2t + y0 cos √2t, with period 2π/√2 and eigenvalues ±i√2, so the origin is a center. Labels: H (the energy, the closed form, the period and the eigenvalues).

**Figure 5.2.2.** A = [1 1; 4 −2], τ = −1, Δ = −6 < 0, so by T2 the origin is a saddle. λ² + λ − 6 = (λ − 2)(λ + 3), with eigenvector [1 1] for λ = 2 and [1 −4] for λ = −3; the app draws these two lines. Labels: H (the eigenvalues, the eigenvectors and the type).

**Figure 5.3.2.** Two panels. [−2 1; 1 −2] has τ = −4, Δ = 3, τ² − 4Δ = 4 > 0 and eigenvalues −1 and −3, a stable node. [−1 2; 2 −1] has Δ = −3 < 0 and eigenvalues 1 and −3 with eigenvectors [1 1] and [1 −1], a saddle. Labels: H (the eigenvalues, the eigenvectors and the types).

**Figure 5.1.5.** Five panels of A = diag(a, −1), with solution x = x0 e^(at), y = y0 e^(−t). a = −2 (τ = −3, Δ = 2) and a = −0.5 (τ = −1.5, Δ = 0.5) have τ² − 4Δ > 0 and τ < 0, stable nodes. a = 1 has Δ = −1, a saddle with eigenvectors [1 0] and [0 1]. a = −1 is the star case that T2 leaves out: A = −I, every vector is an eigenvector for −1, so x(t) = e^(−t) x0 and every ray from the origin is invariant. a = 0 has Δ = 0: the x axis is a line of equilibria, x stays at x0 and y = y0 e^(−t), and the Jacobian is singular, so `findEquilibrium` raises `phasecont:engine:numeric` and the panel has no marked point. Labels: H (the closed form and the type of each panel).

## T3: Equilibria of planar flows and linearization

**Statement.** For x' = f(x) with f continuously differentiable on the plane, an equilibrium x* solves f(x*) = 0, and its linearization is A = Df(x*). If no eigenvalue of A has zero real part, the flow near x* is topologically equivalent to the flow of x' = Ax (Hartman-Grobman). So x* is a saddle, a sink or a source of the nonlinear flow exactly as it is for x' = Ax, and it is asymptotically stable when both real parts are negative. Node and spiral name the type of A from T2. Topological equivalence does not separate them, so no claim about the nonlinear flow rests on them.

**Proof.** The equilibria and Jacobians of each figure are derived by hand (H). The topological equivalence is cited (C): S 6.3.

**Verifier.** `figproof.equilibria`: f = 0 at each point (tolerance `f`), the engine's eigenvalues equal `eig(J)` up to order (tolerance `eig`), and the stability flag equals "all real parts negative". A point with an eigenvalue whose real part is within tolerance `test` of 0 (relative to 1 + max |λ|) fails the stability check and is logged (ruling 30 in the rulings list of docs/superpowers/plans/2026-11-28-strogatz-figure-proofs-plan-a.md).

**Figure 6.4.7.** f = [x(3 − x − 2y); y(2 − x − y)]. The nullclines are x = 0 or x = 3 − 2y, and y = 0 or y = 2 − x. Their four crossings are (0,0), (0,2), (3,0), and (1,1) from x + 2y = 3 with x + y = 2. The Jacobian is J = [3 − 2x − 2y, −2x; −y, 2 − x − 2y].

- (0,0): J = diag(3, 2), eigenvalues 2 and 3, unstable node.
- (0,2): J = [−1 0; −2 −2], eigenvalues −2 and −1, stable node.
- (3,0): J = [−3 −6; 0 −1], eigenvalues −3 and −1, stable node.
- (1,1): J = [−1 −2; −1 −1], τ = −2, Δ = −1, eigenvalues −1 ± √2, saddle.

All four are hyperbolic, so T3 applies: (0,0) is a source, (0,2) and (3,0) are sinks and (1,1) is a saddle of the nonlinear flow. Labels: L (the four points, the Jacobian and the eigenvalues at each point, see Lean proofs), H (stability of x' = Ax from the signs), C (Hartman-Grobman), N (trajectories, see T4).

## T4: Existence and uniqueness of solutions

**Statement.** If f is continuously differentiable on an open set U in Rⁿ, then for every x0 in U the problem x' = f(x), x(0) = x0 has a solution on an open interval around 0, and two solutions with the same x0, defined on a common interval containing 0, agree on that interval.

**Proof.** Uniqueness (H): let x and y be two solutions on a common interval containing 0 and take t1 > 0 in it (t1 < 0 is the same with time reversed). The two arcs over [0, t1] form a compact subset of U, and a C^1 field is Lipschitz on a compact subset of U with some constant K. If it were not, there would be pairs x_n, y_n in that set with |f(x_n) − f(y_n)| > n|x_n − y_n|. Since f is bounded there, |x_n − y_n| → 0, so a subsequence of both closes in on one point z, and that contradicts ‖Df‖ ≤ M on a closed ball around z inside U. With e(t) = |x(t) − y(t)|, e(t) ≤ ∫ from 0 to t of K e(s) ds, so e = 0 by Gronwall's inequality. Existence is cited (C): S 6.2.

Continuation (H): let a solution stay in a compact subset of U for t in [0, t*) with t* finite. Then |x'| is bounded there, so x(t) has a limit in that set as t → t*, and existence from that limit with uniqueness continues the solution past t*. So a solution that stays in a compact subset of U for t ≥ 0 exists for all t ≥ 0.

**Use in the tests (N).** The engine and `ode45` (RelTol = 1e-12, with AbsTol = 1e-12 for 9.3.2 and 1e-14 for 6.4.7) both approximate the same unique solution, so their difference measures only the two integration errors.

**Verifier.** `figproof.trajectory`: checks the form of each trajectory (T strictly increasing with at least two samples and T(1) = 0, X of size numel(T) by n, every entry of T and X finite, the parameters equal to `pbase`) and requires a claim in the same group whose label names `ode45`. That claim integrates `inst.f` with `ode45` from the same start and compares.

**Verifier.** `figproof.closedForm`: checks the same form as `trajectory` (T strictly increasing with at least two samples and T(1) = 0, X of size numel(T) by n, every entry of T and X finite, the parameters equal to `pbase`) and that every state lies in the tie box. It then requires a claim in the same group whose label contains `closed form`. That claim compares each trajectory with the closed solution through its first sample at the solver's own output times (tolerance `closed`). By T4 that closed solution is the orbit, so the gap measures only the integration error.

**Verifier.** `figproof.tieField`: for a phase-plane app, checks that the app uses `pbase` and plots state 1 against state 2, that its axes hold one quiver tagged `pc-field` on the even grid of the window (the meshgrid of two linspace vectors) that lies in the tie box, and that every arrow equals the app's rule applied to `inst.f`: each component divided by the window width in its direction, the result made unit length and drawn 0.8 grid steps long, or a zero arrow where the field is zero or not finite (tolerance `field`). It prints how many grid points have a zero field and fails when no arrow is nonzero. Then it runs the claims of its group on the app. The window widths cancel: U = 0.8 f1/((nx − 1) L) and V = 0.8 f2/((ny − 1) L), with L the length of (f1/wx, f2/wy), wx and wy the window widths and nx, ny the grid sizes. So the signs of an arrow's components are the signs of f1 and f2, and on the app's square grid the arrow is a positive multiple of (f1, f2).

**Figure 9.3.2.** The Lorenz field f = [σ(y − x); rx − y − xz; xy − bz] is polynomial, so T4 gives local existence and uniqueness on all of R³. With σ, b > 0 and V = x² + y² + (z − σ − r)², V'/2 = −σx² − y² − bz² + b(σ + r)z, so V' ≤ −2mV + b(σ + r)² with m = min(σ, 1, b/2) > 0. Comparison with u' = −2mu + b(σ + r)² gives V(t) ≤ max(V(0), b(σ + r)²/(2m)) for t ≥ 0, so V stays bounded and by the continuation step the solution exists for all t ≥ 0. Every check runs forward from t = 0. Its Jacobian is J = [−σ σ 0; r − z −1 −x; y x −b]. The check runs to the first output time at or after t = 1, because nearby solutions of a chaotic flow separate fast and a longer horizon would measure that separation instead of the integration errors. Labels: L (the identity for V′ and the bound V′ ≤ −2mV + b(σ + r)² with m > 0: the `StrogatzProofs.F9_3_2` theorems), H (uniqueness, existence for t ≥ 0, with the comparison and continuation steps by hand), C (local existence), N (`ode45`).

**Figure 6.4.7, trajectories.** The rabbits and sheep field is polynomial, so T4 gives local existence and uniqueness on all of R². Every start point lies in the open first quadrant (the `starts positive` claim) and every run goes forward. Since x(t) = x0 exp(∫ from 0 to t of (3 − x − 2y) ds) and y(t) = y0 exp(∫ from 0 to t of (2 − x − y) ds), x and y keep the signs of x0 and y0. With x, y ≥ 0, x' ≤ x(3 − x) and y' ≤ y(2 − y), so x ≤ max(x0, 3) and y ≤ max(y0, 2) for t ≥ 0, and by the continuation step the solution exists on [0, T]. Labels: H (existence on [0, T]), N (`ode45`).

**Figure 2.1.2.** f(x) = sin x is Lipschitz with constant 1 and |f| ≤ 1, so T4 gives one solution, and it exists for all t. Separating dx/sin x = dt gives tan(x/2) = tan(x0/2) e^t. For x0 in (0, π), tan(x0/2) > 0, so x(t) = 2 arctan(tan(x0/2) e^t) lies in (0, π), increases and stays below π. Labels: H (the closed form, existence for all t, the increase and the bound).

**Figure 2.1.3.** The same field has equilibria at kπ. By uniqueness no orbit crosses one, so an orbit stays in the band (kπ, (k + 1)π) of its start and moves in the direction of sin x0. The closed form of 2.1.2 holds in each band after adding 2π·round(x0/2π), and none of the starts is an odd multiple of π. Labels: H (the closed form in each band, the bands and the monotone motion).

**Figure 2.2.5.** Q' = V0/R − Q/(RC) is linear with Lipschitz constant 1/(RC), so its solution is unique and exists for all t: Q(t) = CV0 + (Q0 − CV0) e^(−t/RC). With Q0 < CV0 it increases and stays below CV0. Labels: H (the closed form, the increase and the bound).

**Figure 2.3.4.** N' = rN(1 − N/K) with r, K > 0 has the solution N(t) = K N0 e^(rt)/(K + N0(e^(rt) − 1)), and for N0 > 0 and t ≥ 0 the denominator is at least K > 0, so it exists for all t ≥ 0. N = K is an equilibrium, so by uniqueness an orbit never crosses it. N' has the sign of K − N, so N moves monotonically toward K and stays between N0 and K. Labels: H (the closed form, existence for t ≥ 0, monotone motion and the bound).

**Figure 4.3.6.** θ' = ω − a sin θ with 0 < a < ω, so θ' ≥ ω − a > 0 and θ increases. With u = tan(θ/2), 2u' = ωu² − 2au + ω, whose solution is u = (a + W tan ψ)/ω with W = √(ω² − a²) and ψ = Wt/2 + arctan((ω tan(θ0/2) − a)/W), for θ0 in (−π, π). θ grows by 2π each time ψ grows by π, so the period is 2π/W and the run [0, T] holds floor(TW/2π) full turns. Labels: H (the closed form, the increase, the period and the count of turns).

**Figure 1.1.1.** The Lorenz field of 9.3.2 with the same σ, b > 0, so the V bound of 9.3.2 gives a unique solution for all t ≥ 0. The check runs to the first output time at or after t = 1, for the reason given there. Labels: H (uniqueness and existence for t ≥ 0, as in 9.3.2), C (local existence), N (`ode45`).

**Figure 2.8.2.** The field is s' = 1, x' = x(1 − x), so s is the time and x is logistic. On the app's square grid each arrow is a positive multiple of (1, x(1 − x)) (see `tieField`), so every nonzero arrow points right and its slope has the sign of x(1 − x): up for 0 < x < 1, down for x > 1 and flat on x = 0 and x = 1. Labels: H (the arrow directions from the signs of the field).

**Figure 2.8.3.** The same field. The field is polynomial, so T4 gives a unique solution: s = s0 + t and x = x0 e^t/(1 + x0(e^t − 1)), which exists for all t ≥ 0 when x0 > 0. Labels: H (the closed form and the time axis s = s0 + t).

**Figure 5.1.2, field.** The field is linear, so it is defined and smooth everywhere, and `tieField` ties every arrow to f at its grid point. Labels: H (the arrows are the field).

**Figure 5.1.3, trajectories.** The field is linear, so T4 gives one solution for all t: x(t) = e^(At) x0, the closed form above. Labels: H (existence and uniqueness for all t).

**Figure 5.1.4, trajectories.** As for 5.1.3. Labels: H (existence and uniqueness for all t).

**Figure 5.3.1, trajectories.** As for 5.1.3, with the A of 5.3.1. Labels: H (existence and uniqueness for all t).

**Figure 5.2.2, trajectories.** The field is linear, so T4 gives one solution for all t: x(t) = e^(At) x0, here c1 e^(2t)[1 1] + c2 e^(−3t)[1 −4]. Labels: H (existence and uniqueness for all t).

**Figure 5.3.2, trajectories.** As for 5.2.2, in each panel. Labels: H (existence and uniqueness for all t).

**Figure 5.1.5, trajectories.** As for 5.2.2, in each panel, with the solution above. Labels: H (existence and uniqueness for all t).

## T5: Loci of codimension-one bifurcations of equilibria

**Statement.** Let x' = f(x, α) with f smooth, x in Rⁿ and α a parameter, and let A = f_x at a point with f = 0.

- **Branch point (BP).** If the n × (n + 1) matrix [f_x f_α] has full rank n at a zero of f, the zeros near that point form one smooth curve. So a point where two branches cross needs rank < n, that is, the smallest singular value of [f_x f_α] is 0.
- **Fold (LP).** A fold of a branch, where α turns back, needs det A = 0. In one dimension that is f = f_x = 0.
- **Cusp (CP).** In one dimension with two parameters (h, r), at points where (f_h, f_r) ≠ 0, the fold curve has a cusp where f = f_x = f_xx = 0.
- **Hopf (H), n = 2.** A has a pair ±iω with ω > 0 exactly when τ = tr A = 0 and Δ = det A > 0, and then ω² = Δ.
- **Hopf (H), n = 3.** Write the characteristic polynomial as λ³ + pλ² + qλ + s, with p = −tr A, q = ((tr A)² − tr(A²))/2 and s = −det A. A has a pair ±iω with ω > 0 exactly when q > 0 and pq = s, and then ω² = q and the third root is −p. The third root is off the imaginary axis when p ≠ 0, which a Hopf point also needs, since p = 0 gives s = 0 and a zero root.

These conditions are necessary. That the bifurcation is generic (a nonzero quadratic coefficient at a fold, a nonzero cubic coefficient at a cusp, a nonzero first Lyapunov coefficient and a nonzero crossing speed at a Hopf point) is cited, not proved here.

**Proof (H).**

- BP: if [f_x f_α] has rank n at a zero of f, the implicit function theorem gives n of the n + 1 variables (x, α) as smooth functions of the remaining one near that point, so the zero set is one smooth curve there and no second branch can cross it.
- LP: if det A ≠ 0, the implicit function theorem gives x as a smooth function of α, so α cannot turn back. Hence a fold needs det A = 0.
- CP: take a point of the fold set f = f_x = 0 in (x, h, r) with (f_h, f_r) ≠ 0 and f_xx ≠ 0. The 2 × 3 Jacobian of (f, f_x) there is [0 f_h f_r; f_xx f_xh f_xr]. Its first row is nonzero and has 0 in the column where the second row has f_xx ≠ 0, so it has rank 2, and the fold set is a smooth curve near that point. A tangent (dx, dh, dr) of that curve satisfies f_h dh + f_r dr = 0 (the f_x dx term is zero) and f_xx dx + f_xh dh + f_xr dr = 0. If dh = dr = 0, the second equation gives f_xx dx = 0, so dx = 0 as well. So a nonzero tangent has a nonzero projection to the (h, r) plane, the projection of the curve is an immersion there, and the fold curve in the (h, r) plane is a smooth curve with no cusp at that point. Hence a cusp needs f_xx = 0. For 3.6.2, f_h = 1, so (f_h, f_r) ≠ 0 everywhere.
- H, n = 2: by T2 the roots of λ² − τλ + Δ are ±iω with ω > 0 exactly when τ = 0 and Δ = ω² > 0.
- H, n = 3: if q > 0 and pq = s, then λ³ + pλ² + qλ + s = (λ² + q)(λ + p), so the roots are ±i√q and −p. Conversely, if λ = iω with ω > 0 is a root, the real part of the polynomial gives s − pω² = 0 and the imaginary part gives ω(q − ω²) = 0, so ω² = q > 0 and s = pq.

**Citations (C).** S 3.4 (pitchfork), S 3.6 (imperfect bifurcations and the cusp), S 8.1 (saddle-node, transcritical and pitchfork in two dimensions), S 8.2 (Hopf). K Theorem 3.1 (generic fold in one dimension), K Theorem 3.3 (generic Hopf in two dimensions), K 5.1 and 5.2 (center manifold reduction, which carries the two-dimensional Hopf result to n dimensions), K 8.2 (cusp), K 10.2.2 (test functions for codimension-one points) and K 10.2.4 (branch points). Owner item: the n-dimensional fold theorem (Sotomayor) is not cited, since no plan A figure needs it.

**Verifier.** `figproof.locus`: f = 0 on every checked row (tolerance `f`), plus the condition of the requested kind: det J (LP), the smallest singular value of [J f_α] (BP), f_x and f_xx (CP), τ (H, n = 2), or the pq = s residual divided by 1 + |pq| + |s| (H, n = 3), all at tolerance `test` except f_x and f_xx (`cusp`). For H it also checks Δ > 0 (n = 2), or q > 0 and p ≠ 0 (n = 3). These are exact sign tests with no tolerance, so a p of 1e-12 passes. On special points that carry `Data.omega`, ω must equal √Δ or √q (tolerance `eig`). The rows of a Hopf curve carry no ω, so on those rows the τ or pq = s step is the check, and the `H omega` claims check ω at the H points.

**Figure 3.4.2.** f = rx − x³, f_x = r − 3x², f_r = x. On the branch x = 0, f_x = r and f_r = 0, so [f_x f_r] = [0 0] at r = 0, which is the BP. The other branch is x² = r (r > 0), where f_x = r − 3r = −2r. Labels: L (the two branches, f_x on each, and the BP at the origin: the `StrogatzProofs.F3_4_2` theorems under "Lean proofs"), H (loci, eigenvalues), C (pitchfork normal form).

**Figure 3.6.2.** f = h + rx − x³. A fold needs f = 0 and f_x = r − 3x² = 0, so r = 3x² and h = −rx + x³ = −2x³. Then 27h² = 108x⁶ = 4r³. At r = 1 the folds are at x = ∓1/√3 with h = ±2/(3√3), that is, h = ±2(r/3)^(3/2). The cusp needs f_xx = −6x = 0 as well, so x = 0 and (h, r) = (0, 0), and there f_xxx = −6 ≠ 0. Labels: L (the fold locus, 27h² = 4r³ and the cusp point: the `StrogatzProofs.F3_6_2` theorems), H (loci, the fold points at r = 1), C (cusp normal form).

**Figure 8.3.4.** x' = a − x − 4xy/u, y' = bx(1 − y/u), with u = 1 + x². With x > 0, y' = 0 gives y = u, and then x' = a − 5x = 0 gives x* = a/5 and y* = 1 + a²/25. With y = u at the equilibrium, the Jacobian entries are f_x = (3x² − 5)/u, f_y = −4x/u, g_x = 2bx²/u and g_y = −bx/u. Hence τ = (3x² − 5 − bx)/u and Δ = 5bx/u > 0. A Hopf point needs τ = 0, so b = 3x − 5/x = 3a/5 − 25/a. At a = 10, x* = 2, u = 5, b = 3.5 and ω² = Δ = 7. Solving 3a²/5 − ba − 25 = 0 for a > 0 gives a = (5b + √(25b² + 1500))/6, so over b in [0.5, 10] the Hopf curve runs from a ≈ 6.885 to a ≈ 18.87. Labels: L (equilibrium, Jacobian entries, τ and Δ, Hopf locus, and the point at a = 10: the `StrogatzProofs.F8_3_4` theorems), H (equilibrium, Hopf locus, ω, the range of a over b in [0.5, 10]), C (that the Hopf point is generic).

**Figure 9.5.1.** For the Lorenz field with r > 1, the nonzero equilibria are C± = (±√(b(r − 1)), ±√(b(r − 1)), r − 1). The characteristic polynomial at C± is λ³ + (σ + b + 1)λ² + b(σ + r)λ + 2bσ(r − 1). So p = σ + b + 1, q = b(σ + r) and s = 2bσ(r − 1), and pq = s gives r_H = σ(σ + b + 3)/(σ − b − 1). With σ = 10 and b = 8/3, r_H = 470/19, ω² = q = 1760/19 and the third root is −p = −41/3. Labels: L (J, the equilibria, the characteristic polynomial at C±, the Hopf locus and its value at σ = 10, b = 8/3: the `StrogatzProofs.F9_5_1` theorems), H (equilibria, Hopf locus, ω), C (that the Hopf point is generic).

## T6: Cycles born at a Hopf point, and homoclinic orbits

**Statement.** Near a generic Hopf point with eigenvalues ±iω, the periodic orbits that are born have periods close to 2π/ω. A periodic orbit closes: the flow from a point on it returns to that point after one period. A solution through a point x0 with f(x0) ≠ 0 is not constant, and if it returns to x0 at a time T > 0, it is a nonconstant periodic orbit of period T. T is then a period of the orbit, not necessarily its minimal period. In a planar family with a saddle, a branch of cycles can end at a homoclinic orbit, where the saddle's unstable and stable manifolds meet.

**Proof.** The period limit and the end of the cycle branch at a homoclinic orbit are cited (C): S 8.2 (period at onset), S 8.4 (homoclinic bifurcation), S 9.5 (the Lorenz cycles), K Theorem 6.1 and section 6.2 (planar homoclinic bifurcation, and the period of the cycle near it). The closure and the homoclinic parameter are checked numerically (N). The nonconstant periodic orbit follows from T4 (H): if f(x0) ≠ 0, then x′(0) = f(x0) ≠ 0, so the solution x is not constant. If x(T) = x0 with T > 0, then t ↦ x(t + T) solves the same initial value problem as x, so by T4 x(t + T) = x(t) wherever both are defined, and the solution extends to all t with period T.

**Verifier.** `figproof.cycle` checks that the branch has type LC and at least one cycle, that each period is finite and positive, that Alpha is finite, and that the largest entry of |f| at the first mesh point of every cycle is above the `f` tolerance. The EP verifiers count |f| at or below that tolerance as zero, so that point is not an equilibrium, and by the proof above an orbit that returns to it is not constant. The closure and midpoint claims integrate `inst.f` with `ode45` (RelTol = AbsTol = 1e-12) from the first mesh point over one period and divide both gaps by the norm of the start state. They run on every cycle below r_H − 1 for 9.5.1, and on the last cycle of the sampled 8.4.3 rows. The other cycles have only the `f` floor, and the first one the first-period claim. A small closure gap is numerical evidence (N) that the orbit returns to its start, and it is measured against the size of the state, not the size of the cycle. No step checks that the period is minimal beyond the first-period claim. `figproof.homoclinic` checks that the branch has type HOM and at least one row, that Alpha is finite, and that each row has one saddle X0 with f = 0 there (tolerance `f`), eigenvalues with real parts of both signs, and tr J ≠ 0, an exact test with no tolerance. The homoclinic claims compare the parameter values with the oracle below.

**Figure 9.5.1, cycles.** The first period on the cycle branch from the Hopf point is compared with 2π/ω. For every cycle below r_H - 1, the `ode45` flow from its first mesh point returns to it after one period and passes the middle base point of the mesh at the mesh time of that point. Labels: C (period at onset), N (closure).

**Figure 8.4.3.** x' = y, y' = μy + x − x² + cxy. The equilibria are (0, 0) and (1, 0). At (1, 0), J = [0 1; −1 μ + c], so τ = μ + c and Δ = 1, and the Hopf point is at μ = −c with ω = 1 (μ = −1 when c = 1). At the origin J = [0 1; 1 μ], so Δ = −1 and the origin is a saddle whose saddle quantity (the sum of its eigenvalues) is tr J = μ. The planar homoclinic result needs it nonzero at μ_c, and `figproof.homoclinic` checks tr J ≠ 0 at the saddle of every row. The manifest bracket for μ_c has both ends negative, and the oracle root lies in it, so μ_c < 0. That sign rests on the oracle (N). The cycles born at the Hopf point grow until they reach the saddle at the origin at μ_c. Oracle (N): `fzero` of the signed split distance between the saddle's unstable and stable manifolds on y = 0, x > 1, over the manifest bracket. The last homoclinic point of the c sweep (c = 1.1, μ ≈ −0.95268) is outside the bracket, so the check uses the first row and the last row with μ ≥ bracket(1) + 1e-4. Labels: L (the equilibria, J, τ and Δ at (1, 0), the Hopf point μ = −c with ω = 1, the origin a saddle with eigenvalue sum μ: the `StrogatzProofs.F8_4_3` theorems), H (Hopf locus, ω), C (homoclinic end of the branch), N (μ_c and its sign).

## T7: Fixed points and cycles of maps

**Statement.** For a smooth map x ↦ F(x), a fixed point solves F(x*) = x* and its multipliers are the eigenvalues of DF(x*). For a map of one variable, a fixed point with |F′(x*)| < 1 is asymptotically stable. A fixed point of the m-th iterate F^m is a point whose minimal period divides m, so if F^j(x) ≠ x for every proper divisor j of m, x has minimal period m. Its multipliers as a fixed point of F^m are the eigenvalues of the product of DF at x, F(x), ..., F^(m−1)(x), and a point of minimal period m lies on an m-cycle. A branch of fixed points of F^m in a one-parameter family can meet another such branch only where a multiplier equals 1 (a branch point), and it can lose stability to a cycle of twice its period where a multiplier equals −1 (period doubling). At a generic such point the branch of the cycle of twice the period is born and meets the branch it doubles.

**Proof (H).** Stability in one variable: if |F′(x*)| < 1, continuity of F′ gives δ > 0 and k < 1 with |F′| ≤ k on |x − x*| < δ. For such x the mean value theorem gives |F(x) − x*| = |F(x) − F(x*)| ≤ k|x − x*|, so the iterates stay in that interval and |F^j(x) − x*| ≤ k^j |x − x*| → 0.

Let F^m(x) = x and let d be the minimal period of x. Write m = qd + r with 0 ≤ r < d. Then x = F^m(x) = F^r(F^(qd)(x)) = F^r(x), so r = 0 and d divides m. So if F^j(x) ≠ x for every proper divisor j of m, then d = m. g(x, α) = F^m(x, α) − x is zero exactly at the points whose minimal period divides m (fixed points included), and g_x = DF^m − I. Applying T5's BP argument to g shows that crossing branches need the smallest singular value of [DF^m − I, g_α] to be 0, so a multiplier is 1. By the chain rule, DF^m at x is the product of DF at x, F(x), ..., F^(m−1)(x). The flip condition det(DF^m + I) = 0 is the definition of a multiplier at −1. The birth of the doubled cycle at a generic flip, and its meeting with the branch it doubles, are cited (C) to K section 4.4 and Theorems 4.3 and 4.4. **Citations (C):** S 10.1 (fixed points and cobwebs), S 10.3 (logistic map), S 12.2 (Hénon map), K Theorem 4.1 (fold of maps), K Theorems 4.3 and 4.4 (flip of maps).

**Verifier.** `figproof.map`: each iterate equals F of the one before (orbit), each final point equals F applied to its start (image), F^m(x) − x = 0 and the multipliers equal `eig` of the product Jacobian (fixed), with m > 1 that F^j(x) − x is above the `f` tolerance for every proper divisor j of m, so the point has minimal period m (fixed; with m even a row where F^(m/2)(x) = x and det(DF^(m/2) + I) = 0 at the `test` tolerance is exempt, since there the m-cycle is born from the period m/2 orbit and meets it, and at least one row must not be exempt), and on the BP, LP and PD special points F^m(x) = x and the BP, LP or PD condition. The special points get no minimal-period check. For 10.3.4, det(DF² + I) at x* is (2 − r)² + 1 ≥ 1, so the PD condition itself rules out a PD point of the 2-cycle branch on x*.

**Figure 10.1.3.** F(x) = cos x, so each iterate is the cosine of the one before. The fixed point solves x = cos x (oracle: `fzero`) and its multiplier is −sin x*. The root lies in (0, 1), since x − cos x is −1 at 0 and 1 − cos 1 > 0 at 1, so 0 < sin x* < 1, and x* is asymptotically stable by T7. The engine derives `pt.Stable` from the multipliers it reports, which the `multiplier` claim compares with −sin x*, and the `stable` claim checks that flag. The cobweb draws the same iterates as the simulation. Labels: L (exactly one fixed point, in (0, 1), multiplier −sin x* with 0 < sin x* < 1, and asymptotic stability: the `StrogatzProofs.F10_1_3` theorems), H (all of the above), N (the fixed point's value).

**Figure 10.3.4.** F(x) = rx(1 − x), F′(x) = r(1 − 2x). The fixed point x = 0 has multiplier r, and x* = 1 − 1/r has multiplier 2 − r. So the two branches cross at r = 1 (BP), and x* has multiplier −1 at r = 3, where x* = 2/3. The 2-cycle points p and q solve r²x² − r(r + 1)x + (r + 1) = 0, so p + q = (r + 1)/r and pq = (r + 1)/r². Its multiplier is r²(1 − 2p)(1 − 2q) = r²(1 − 2(p + q) + 4pq) = −r² + 2r + 4, which equals −1 at r = 1 + √6. F(F(x)) − x = −rx(x − x*)(r²x² − r(r + 1)x + (r + 1)), so the quadratic is zero on the 2-cycle and equals 3 − r at x*, and the `2-cycle quadratic` claim tells the 2-cycle branch from the x* branch away from r = 3. The discriminant of the quadratic is r²(r + 1)(r − 3), so for r > 3 the 2-cycle has two distinct real points, and at r = 3 both equal x* = 2/3. So for this map the birth of the 2-cycle at the flip, which T7 cites, is also shown by hand. Labels: L (the fixed points and their multipliers, the BP at r = 1, the PD at r = 3, F(F(x)) − x, the sum, product and multiplier of the 2-cycle, its value −1 at r = 1 + √6, the quadratic at x*, its discriminant, its two distinct real roots for r > 3 and its double root at r = 3, det(DF² + I) at x*, and that each root of the quadratic has minimal period 2 for r ∉ {−1, 0, 3}: the `StrogatzProofs.F10_3_4` theorems), H (all of the above).

**Figure 12.2.2.** F(x, y) = (1 − ax² + y, bx), with DF = [−2ax 1; b 0]. The image of each start is one step of F, computed as array arithmetic. Labels: H.

## Lean proofs

The Lean project in `books/strogatz/lean` proves some claims of the figures in Lean 4 with Mathlib. The toolchain is pinned in `lean-toolchain` (`leanprover/lean4:v4.36.0`) and Mathlib in `lakefile.toml` and `lake-manifest.json` (`v4.36.0`). The project is used only by CI and is not part of the toolbox.

To build it, install elan, then run these commands in `books/strogatz/lean`:

```
lake exe cache get
lake build
../../../scripts/lean-gates all
```

`lake build` also builds `StrogatzProofs/Audit.lean`, which runs `audit_axioms` on every theorem the manifest names. The build fails when one of them depends on an axiom other than `propext`, `Classical.choice` and `Quot.sound`, for example `sorryAx`. `scripts/lean-gates` checks that every package in `.lake/packages` is Apache-2.0 or MIT, that no file under `StrogatzProofs` contains `sorry`, `admit` or `axiom` outside comments, and that `test/SorryFixture.lean` fails the audit. `.github/workflows/lean.yml` runs the same steps.

Layout: `StrogatzProofs/Classes/T<n>.lean` holds general lemmas for a theorem class, and `StrogatzProofs/Figures/F<a>_<b>_<c>.lean` holds the statements for one figure. Each figure file starts with one `-- ode: ` line per equation line of the figure's model file, in order, and `tests/StrogatzFigureTest.m` (`leanHeadersMatchTheOdeFiles`) checks that they match. The functions in the figure file are written by hand from those lines.

Our files are plain Lean files, not files of the Lean module system. Mathlib's files are modules, so `lake build` prints one warning per import of ours that they are designed for the module system. The warnings are expected. A module would hide proof bodies from files that import it, and the axiom audit has to see them.

Claims with label L:

| Figure | Lean theorem | Statement |
|---|---|---|
| 2.2.6 | `StrogatzProofs.F2_2_6.existsUnique_equilibrium` | x − cos x = 0 has exactly one real solution. |
| 2.2.6 | `StrogatzProofs.F2_2_6.deriv_pos_at_equilibrium` | At that solution, f has derivative 1 + sin x, and 1 + sin x > 0. |
| 2.2.6 | `StrogatzProofs.F2_2_6.zero_mem_Ioo` | That solution lies in (0, 1). |
| 3.4.2 | `StrogatzProofs.F3_4_2.hasDerivAt_f_x` | f = rx − x³ has derivative f_x = r − 3x² in x. |
| 3.4.2 | `StrogatzProofs.F3_4_2.hasDerivAt_f_r` | f has derivative f_r = x in r. |
| 3.4.2 | `StrogatzProofs.F3_4_2.zeros` | f = 0 exactly on x = 0 or x² = r. |
| 3.4.2 | `StrogatzProofs.F3_4_2.fx_trivial` | f_x = r on x = 0. |
| 3.4.2 | `StrogatzProofs.F3_4_2.fx_nontrivial` | f_x = −2r on x² = r. |
| 3.4.2 | `StrogatzProofs.F3_4_2.bp_locus` | f = f_x = f_r = 0 only at (x, r) = (0, 0), so [f_x f_r] has rank 0 on the zero set only there. The genericity conditions of a BP stay under H. |
| 3.6.2 | `StrogatzProofs.F3_6_2.hasDerivAt_f` | f = h + rx − x³ has derivative f_x = r − 3x² in x. |
| 3.6.2 | `StrogatzProofs.F3_6_2.hasDerivAt_fx` | f_x has derivative f_xx = −6x in x. |
| 3.6.2 | `StrogatzProofs.F3_6_2.fold_locus` | f = f_x = 0 exactly when r = 3x² and h = −2x³. |
| 3.6.2 | `StrogatzProofs.F3_6_2.fold_curve` | On the fold curve, 27h² = 4r³. |
| 3.6.2 | `StrogatzProofs.F3_6_2.cusp` | f = f_x = f_xx = 0 only at (x, h, r) = (0, 0, 0). |
| 5.2.8 | `StrogatzProofs.F5_2_8.field` | The right-hand side of the model is A(x, y) with A = [0 1; −k −c]. |
| 5.2.8 | `StrogatzProofs.F5_2_8.trace_det` | τ = −c and Δ = k. |
| 5.2.8 | `StrogatzProofs.F5_2_8.charpoly` | Over ℂ, det(A − zI) = z² + cz + k. |
| 5.2.8 | `StrogatzProofs.F5_2_8.root_form` | With k = 1, z² + cz + 1 = 0 is z² − τz + Δ = 0 for τ = −c and Δ = 1. |
| 5.2.8 | `StrogatzProofs.F5_2_8.unstable_node` | With k = 1 and c < −2, every eigenvalue is real and positive. |
| 5.2.8 | `StrogatzProofs.F5_2_8.unstable_spiral` | With k = 1 and −2 < c < 0, every eigenvalue is not real and has real part −c/2 > 0. |
| 5.2.8 | `StrogatzProofs.F5_2_8.stable_spiral` | With k = 1 and 0 < c < 2, every eigenvalue is not real and has real part −c/2 < 0. |
| 5.2.8 | `StrogatzProofs.F5_2_8.stable_node` | With k = 1 and c > 2, every eigenvalue is real and negative. |
| 6.4.7 | `StrogatzProofs.F6_4_7.equilibria` | f = g = 0 exactly at (0,0), (0,2), (3,0) and (1,1). |
| 6.4.7 | `StrogatzProofs.F6_4_7.jacobian` | The partial derivatives of f and g are the entries of J = [3 − 2x − 2y, −2x; −y, 2 − x − 2y]. |
| 6.4.7 | `StrogatzProofs.F6_4_7.eig_00` | At (0,0), z is an eigenvalue of J exactly when z = 2 or z = 3. |
| 6.4.7 | `StrogatzProofs.F6_4_7.eig_02` | At (0,2), z is an eigenvalue of J exactly when z = −2 or z = −1. |
| 6.4.7 | `StrogatzProofs.F6_4_7.eig_30` | At (3,0), z is an eigenvalue of J exactly when z = −3 or z = −1. |
| 6.4.7 | `StrogatzProofs.F6_4_7.eig_11` | At (1,1), τ = −2, Δ = −1, z is an eigenvalue of J exactly when z = −1 ± √2, and −1 + √2 > 0 > −1 − √2. |
| 8.3.4 | `StrogatzProofs.F8_3_4.equilibrium` | With x > 0 and b ≠ 0, the only equilibrium is x = a/5, y = 1 + x². |
| 8.3.4 | `StrogatzProofs.F8_3_4.hasDerivAt_f_x` | With u = y = 1 + x², f has derivative (3x² − 5)/u in x. |
| 8.3.4 | `StrogatzProofs.F8_3_4.hasDerivAt_f_y` | f has derivative −4x/u in y. |
| 8.3.4 | `StrogatzProofs.F8_3_4.hasDerivAt_g_x` | With y = 1 + x², g has derivative 2bx²/u in x. |
| 8.3.4 | `StrogatzProofs.F8_3_4.hasDerivAt_g_y` | g has derivative −bx/u in y. |
| 8.3.4 | `StrogatzProofs.F8_3_4.tr_det` | The trace and determinant built from those four derivatives are (3x² − 5 − bx)/u and 5bx/u. |
| 8.3.4 | `StrogatzProofs.F8_3_4.hopf_curve` | With a > 0, τ = 0 at x = a/5 exactly when b = 3a/5 − 25/a. |
| 8.3.4 | `StrogatzProofs.F8_3_4.hopf_point` | At a = 10, (2, 5) is an equilibrium for b = 7/2, τ = 0, Δ = 7, and iω is an eigenvalue for ω² = 7. |
| 8.4.3 | `StrogatzProofs.F8_4_3.equilibria` | f = g = 0 exactly at (0, 0) and (1, 0), for every μ and c. |
| 8.4.3 | `StrogatzProofs.F8_4_3.jacobian` | The partial derivatives of f and g are the entries of J = [0 1; 1 − 2x + cy, μ + cx]. |
| 8.4.3 | `StrogatzProofs.F8_4_3.trace_det_10` | At (1, 0), τ = μ + c and Δ = 1. |
| 8.4.3 | `StrogatzProofs.F8_4_3.hopf_10` | With ω > 0, iω is an eigenvalue of J at (1, 0) exactly when μ = −c and ω = 1. |
| 8.4.3 | `StrogatzProofs.F8_4_3.saddle_00` | At (0, 0) the eigenvalues of J are p > 0 and q < 0 with p + q = μ. |
| 9.3.2 | `StrogatzProofs.F9_3_2.lyapunov_deriv` | Along a solution of the Lorenz field, V = x² + y² + (z − σ − r)² has V′ = 2(−σx² − y² − bz² + b(σ + r)z). |
| 9.3.2 | `StrogatzProofs.F9_3_2.lyapunov_bound` | With σ, b > 0 and m = min(σ, 1, b/2), m > 0 and 2(−σx² − y² − bz² + b(σ + r)z) ≤ −2mV + b(σ + r)² at every point. |
| 9.5.1 | `StrogatzProofs.F9_5_1.hasDerivAt_x` | The first column of J is the derivative of the Lorenz field in x. |
| 9.5.1 | `StrogatzProofs.F9_5_1.hasDerivAt_y` | The second column of J is the derivative in y. |
| 9.5.1 | `StrogatzProofs.F9_5_1.hasDerivAt_z` | The third column of J is the derivative in z. |
| 9.5.1 | `StrogatzProofs.F9_5_1.equilibria` | With σ ≠ 0 and b ≠ 0, the equilibria are the origin and (x, x, r − 1) with x² = b(r − 1). |
| 9.5.1 | `StrogatzProofs.F9_5_1.charpoly_at_C` | At those points det(λI − J) = λ³ + (σ + b + 1)λ² + b(σ + r)λ + 2bσ(r − 1). |
| 9.5.1 | `StrogatzProofs.F9_5_1.hopf_locus` | With b ≠ 0 and σ − b − 1 ≠ 0, pq = s exactly when r = σ(σ + b + 3)/(σ − b − 1). |
| 9.5.1 | `StrogatzProofs.F9_5_1.hopf_point` | With σ = 10, b = 8/3 and r = 470/19, pq = s and det(λI − J) = (λ² + 1760/19)(λ + 41/3). |
| 10.1.3 | `StrogatzProofs.F10_1_3.existsUnique_fixed` | cos x = x has exactly one real solution x*. |
| 10.1.3 | `StrogatzProofs.F10_1_3.fixed_mem_Ioo` | x* lies in (0, 1). |
| 10.1.3 | `StrogatzProofs.F10_1_3.multiplier` | At x*, F = cos has derivative −sin x*, and 0 < sin x* < 1. |
| 10.1.3 | `StrogatzProofs.F10_1_3.stable` | x* is asymptotically stable: there is δ > 0 such that for every x with \|x − x*\| < δ, each iterate is within \|x − x*\| of x*, and the iterates tend to x*. |
| 10.3.4 | `StrogatzProofs.F10_3_4.hasDerivAt_F` | F = rx(1 − x) has derivative F′ = r(1 − 2x). |
| 10.3.4 | `StrogatzProofs.F10_3_4.fixed_points` | With r ≠ 0, F(x) = x exactly when x = 0 or x = x* = 1 − 1/r. |
| 10.3.4 | `StrogatzProofs.F10_3_4.mult_zero` | F′(0) = r. |
| 10.3.4 | `StrogatzProofs.F10_3_4.mult_xs` | With r ≠ 0, F′(x*) = 2 − r. |
| 10.3.4 | `StrogatzProofs.F10_3_4.bp` | With r ≠ 0, x* = 0 exactly when r = 1, and at r = 1 both multipliers F′(0) and F′(x*) are 1. |
| 10.3.4 | `StrogatzProofs.F10_3_4.pd` | At r = 3, x* = 2/3 and F′(x*) = −1. |
| 10.3.4 | `StrogatzProofs.F10_3_4.second_iterate` | With r ≠ 0, F(F(x)) − x = −rx(x − x*)Q(x), Q(x) = r²x² − r(r + 1)x + (r + 1). |
| 10.3.4 | `StrogatzProofs.F10_3_4.Q_root_period_two` | With r ≠ 0, every root of Q is a fixed point of F². |
| 10.3.4 | `StrogatzProofs.F10_3_4.vieta` | With r ≠ 0, two distinct roots p, q of Q have p + q = (r + 1)/r and pq = (r + 1)/r². |
| 10.3.4 | `StrogatzProofs.F10_3_4.cycle_multiplier` | With r ≠ 0, F′(p)F′(q) = −r² + 2r + 4 for those roots. |
| 10.3.4 | `StrogatzProofs.F10_3_4.cycle_pd` | −r² + 2r + 4 = −1 at r = 1 + √6. |
| 10.3.4 | `StrogatzProofs.F10_3_4.Q_at_xs` | With r ≠ 0, Q(x*) = 3 − r. |
| 10.3.4 | `StrogatzProofs.F10_3_4.Q_discrim` | Q(x) = ax² + bx + c with a = r², b = −r(r + 1), c = r + 1, and b² − 4ac = r²(r + 1)(r − 3). |
| 10.3.4 | `StrogatzProofs.F10_3_4.two_roots` | For r > 3, Q has two distinct real roots. |
| 10.3.4 | `StrogatzProofs.F10_3_4.Q_at_three` | At r = 3, Q(x) = 0 exactly when x = 2/3. |
| 10.3.4 | `StrogatzProofs.F10_3_4.flip_test_xs` | With r ≠ 0, det(DF² + I) at x* is (2 − r)² + 1, so it is at least 1. |
| 10.3.4 | `StrogatzProofs.F10_3_4.hasDerivAt_F2` | F² has derivative F′(F(x))F′(x). |
| 10.3.4 | `StrogatzProofs.F10_3_4.Q_F` | Q(F(x)) = Q(x)(r²x² − r(r − 1)x + 1), so F maps the roots of Q to roots of Q. |
| 10.3.4 | `StrogatzProofs.F10_3_4.two_cycle` | For r ∉ {−1, 0, 3}, a root p of Q has minimal period 2 under F, and F² has derivative −r² + 2r + 4 at p. Q has real roots only for r > 3 or r < −1. |

The stability of the 2.2.6 equilibrium follows from f′(x*) > 0 by T1, which is proved by hand (H), not in Lean.

The 5.2.8 and 6.4.7 theorems use lemmas of `StrogatzProofs/Classes/T2.lean`: det(A − λI) = λ² − τλ + Δ for any 2×2 matrix over a commutative ring, the eigenvalues are exactly p and q when τ = p + q and Δ = pq, and the roots of λ² − τλ + Δ are real with the sign of τ when Δ > 0 and τ² > 4Δ, not real with real part τ/2 when τ² < 4Δ, and real with opposite signs when Δ < 0. That the signs of the real parts decide the stability of x' = Ax stays under H, and the step from x' = Ax to the nonlinear flow in 6.4.7 stays under C.

The 10.1.3 and 10.3.4 theorems use three lemmas of `StrogatzProofs/Classes/T7.lean`: a point whose orbit returns at m but at no proper divisor of m has minimal period m, the derivative of F^m is the product of F′ along the orbit, and a fixed point with |F′(x*)| < 1 and F′ continuous there is asymptotically stable: each iterate of a nearby point is at least as close to x* as the point, and the iterates tend to x*. 12.2.2 has no claim with label L. Its one checked claim, that each final point is one step of F, holds by the definition of F, and its verifier does not check DF.

## How the checks map to the theorems

Each figure has one instance file in `tests/+figproof/+inst/` and one row in `books/strogatz/manifest.json`. The row's `proof` field names the theorems and labels the figure uses, and the schema test in `tests/StrogatzFigureTest.m` fails if a theorem it names has no heading in this file. Each theorem has one verifier in `tests/+figproof`:

| Theorem | Verifier | Figures |
|---|---|---|
| T1 | `equilibrium1d` | 2.2.6 |
| T2 | `linearType`, and claims for the center and star cases | 5.2.8, 5.1.2, 5.1.3, 5.1.4, 5.1.5, 5.2.2, 5.3.1, 5.3.2 |
| T3 | `equilibria` | 6.4.7 |
| T4 | `trajectory`, `closedForm`, `tieField` | 9.3.2, 6.4.7, 1.1.1, 2.1.2, 2.1.3, 2.2.5, 2.3.4, 4.3.6, 2.8.2, 2.8.3, 5.1.2, 5.1.3, 5.1.4, 5.1.5, 5.2.2, 5.3.1, 5.3.2 |
| T5 | `locus` | 3.4.2, 3.6.2, 8.3.4, 9.5.1, 8.4.3 |
| T6 | `cycle`, `homoclinic` | 9.5.1, 8.4.3 |
| T7 | `map` | 10.1.3, 10.3.4, 12.2.2 |

A verifier checks the conditions of its theorem on the engine output. Every verifier also checks that the states and parameters where it evaluates the instance's `f` and `J` lie in the instance's tie box (`box` and `pbox`), the only region where `figproof.tieRhs` compares them with the compiled model. The points 1e-6 away that the central differences in `locus` (BP and CP) and `map` (BP) use are not checked. The claims of an instance compare engine values with the closed forms derived above or with a base MATLAB oracle (`fzero`, `ode45`, `eig`). The test log prints each claim under its label, the last column of the Mapping table, so a failed `figproof-check` or `figproof-bound` line can be looked up there.

Before the verifiers run, `figproof.tieRhs` compares the hand-written `f` and `J` of the instance with the compiled model on random points, under `[tol tieF]` and `[tol tieJ]`. The project tolerances are in `tests/+figproof/+internal/tol.m`, each with its worst measured residual and the date it was frozen.

Each book row also moves one claim by ten times its tolerance and checks that it then fails, and the log prints `figproof-moved <figure> <claim> caught`. So every figure has at least one claim that can fail.

`tests/StrogatzProofSampleTest.m` runs the same verifiers on random parameters inside each row's box, with a fixed seed per figure. 3.4.2, the 8.4.3 homoclinic curve, 1.1.1, 2.1.3, 5.1.4 and the phase-plane rows (2.8.2, 2.8.3, 5.1.2, 5.1.3, 5.1.5, 5.2.2, 5.3.1, 5.3.2) are not sampled, and its `notSampled` test prints why for each. The claims with label L are listed under "Lean proofs".

## Mapping

Each row maps one assertion of the old check method to the claim or verifier step that replaced it.

| Figure | Old assertion | New claim or verifier | Theorem | Claim label |
|---|---|---|---|---|
| 2.2.6 | `pt.U` against fzero, AbsTol 1e-9 | claim | T1 | `root` |
| 2.2.6 | `pt.Eigenvalues` against 1 + sin x*, AbsTol 1e-8 | claim, and the eigenvalue step of `equilibrium1d` | T1 | `eigenvalue` |
| 2.2.6 | `pt.Stable` is false | claim, and the stability step of `equilibrium1d` | T1 | `unstable` |
| 9.3.2 | `tr.T(end)` against tspan(2), AbsTol 1e-12 | claim | T4 | `end time` |
| 9.3.2 | relative error at the first t >= 1 against ode45, below 1e-6 | bound claim, run by `trajectory` after its form checks | T4 | `ode45 at t = 1` |
| 6.4.7 | `pt.U` against the four equilibria, AbsTol 1e-9 | claim | T3 | `equilibria` |
| 6.4.7 | imaginary parts of the eigenvalues are 0, AbsTol 1e-9 | claim | T3 | `imaginary parts` |
| 6.4.7 | sorted real parts against eig of a central-difference J, AbsTol 1e-6 | claim against the closed-form eigenvalues, and the eigenvalue step of `equilibria` against eig of the analytic J | T3 | `eigenvalues [tol eig]` |
| 6.4.7 | `pt.Stable` per point | claim, and the stability step of `equilibria` | T3 | `stability` |
| 6.4.7 | marker, nullcline and trajectory counts on the app axes | claim | T3 | `markers` |
| 6.4.7 | `tr.X(1, :)` against Values.points, AbsTol 1e-12 | claim | T4 | `starts` |
| 6.4.7 | none (new, for the existence argument) | claim, every entry of `tr.X(1, :)` is above 0 | T4 | `starts positive` |
| 6.4.7 | `tr.T(end)` against T, AbsTol 1e-12 | claim | T4 | `end time` |
| 6.4.7 | `tr.X(end, :)` against ode45, AbsTol 1e-3 | claim, run by `trajectory` after its form checks | T4 | `ends against ode45` |
| 5.2.8 | `tbl.T` against -c, AbsTol 1e-8 | claim, and the T and D step of `linearType` | T2 | `T` |
| 5.2.8 | `tbl.D` against 1, AbsTol 1e-8 | claim, and the T and D step of `linearType` | T2 | `D` |
| 5.2.8 | types in the four regions of c | claim, and the type step of `linearType` on every row outside its skip band (ruling 30) | T2 | `types by region` |
| 5.2.8 | tdplot path, parabola and axis lines | claim | T2 | `tdplot` |
| 3.4.2 | one BP point on the branch x = 0 | claim, and the BP points step of `locus` | T5 | `BP count` |
| 3.4.2 | BP parameter against r = 0, AbsTol 1e-6 | claim | T5 | `BP r` |
| 3.4.2 | max abs U on x = 0 below 1e-10 | bound claim, and the f = 0 step of the EP rows of `locus` | T5 | `trivial branch x` |
| 3.4.2 | eigenvalues on x = 0 against r, AbsTol 1e-8 | claim | T5 | `trivial eigenvalues` |
| 3.4.2 | x^2 against r on the other branches, AbsTol 1e-8 | claim, and the f = 0 step of the EP rows of `locus` | T5 | `x squared` |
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
| 10.1.3 | `pt.Stable` is true | claim | T7 | `stable` |
| 10.3.4 | one BP point on the branch x = 0 | claim, and the BP points step of `map` | T7 | `BP count` |
| 10.3.4 | BP parameter against r = 1, AbsTol 1e-6 | claim | T7 | `BP r` |
| 10.3.4 | U against 1 - 1/r on the x* branch, AbsTol 1e-9 | claim, and the fixed step of `map` | T7 | `x* branch` |
| 10.3.4 | multipliers there against 2 - r, AbsTol 1e-8 | claim, and the fixed multipliers step of `map` | T7 | `x* multiplier` |
| 10.3.4 | the largest r on the x* branch is above the upper bound minus 0.1 (NaN fails) | claim | T7 | `reaches r` |
| 10.3.4 | one PD point on the x* branch | claim, and the PD points step of `map` | T7 | `PD count` |
| 10.3.4 | PD parameter against r = 3, AbsTol 1e-6 | claim | T7 | `PD r` |
| 10.3.4 | PD point against x = 2/3, AbsTol 1e-6 | claim | T7 | `PD x` |
| 10.3.4 | U against 1 - 1/r on the doubling start branch, AbsTol 1e-9 | claim, and the fixed step of `map` | T7 | `fixed branch` |
| 10.3.4 | the switched branch has Iterate 2 | claim | T7 | `iterate` |
| 10.3.4 | the 2-cycle closes under F^2, AbsTol 1e-9 | claim, and the fixed step of `map` with k = 2 | T7 | `2-cycle closure` |
| 10.3.4 | r^2 x^2 - r (r + 1) x + (r + 1) on the 2-cycle branch against 0, AbsTol 1e-9 | claim | T7 | `2-cycle quadratic` |
| 10.3.4 | one PD point on the 2-cycle branch | claim, and the PD points step of `map` with k = 2 | T7 | `PD2 count` |
| 10.3.4 | PD2 parameter against r = 1 + sqrt(6), AbsTol 1e-6 | claim | T7 | `PD2 r` |
| 12.2.2 | Final has size [2 n^2] | claim | T7 | `final size` |
| 12.2.2 | Final against one step of the map formula, AbsTol 1e-14 | claim, and the image step of `map` | T7 | `image [tol image]` |
| 2.1.2 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 2.1.2 | none (new figure) | claim | T4 | `starts` |
| 2.1.2 | none (new figure) | claim | T4 | `end time` |
| 2.1.2 | none (new figure) | claim | T4 | `increasing` |
| 2.1.2 | none (new figure) | claim | T4 | `below pi` |
| 2.1.3 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 2.1.3 | none (new figure) | claim | T4 | `starts` |
| 2.1.3 | none (new figure) | claim | T4 | `end time` |
| 2.1.3 | none (new figure) | claim | T4 | `monotone` |
| 2.1.3 | none (new figure) | claim | T4 | `stays in its band` |
| 2.2.5 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 2.2.5 | none (new figure) | claim | T4 | `starts` |
| 2.2.5 | none (new figure) | claim | T4 | `end time` |
| 2.2.5 | none (new figure) | claim | T4 | `increasing` |
| 2.2.5 | none (new figure) | claim | T4 | `below the limit` |
| 2.3.4 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 2.3.4 | none (new figure) | claim | T4 | `starts` |
| 2.3.4 | none (new figure) | claim | T4 | `end time` |
| 2.3.4 | none (new figure) | claim | T4 | `monotone` |
| 2.3.4 | none (new figure) | claim | T4 | `between start and k` |
| 4.3.6 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 4.3.6 | none (new figure) | claim | T4 | `starts` |
| 4.3.6 | none (new figure) | claim | T4 | `end time` |
| 4.3.6 | none (new figure) | claim | T4 | `increasing` |
| 4.3.6 | none (new figure) | claim | T4 | `full turns` |
| 1.1.1 | none (new figure) | claim | T4 | `end time` |
| 1.1.1 | none (new figure) | bound claim, run by `trajectory` after its form checks | T4 | `ode45 at t = 1` |
| 2.8.2 | none (new figure) | bound, run by `tieField` after its checks of the parameters, the axes, the quiver, the even grid, the tie box and the zero arrows | T4 | `field arrows [tol field]` |
| 2.8.2 | none (new figure) | claim | T4 | `window` |
| 2.8.2 | none (new figure) | claim | T4 | `markers` |
| 2.8.2 | none (new figure) | claim | T4 | `arrows point right` |
| 2.8.2 | none (new figure) | claim | T4 | `slope sign` |
| 2.8.3 | none (new figure) | bound, run by `tieField` after its checks of the parameters, the axes, the quiver, the even grid, the tie box and the zero arrows | T4 | `field arrows [tol field]` |
| 2.8.3 | none (new figure) | claim | T4 | `window` |
| 2.8.3 | none (new figure) | claim | T4 | `markers` |
| 2.8.3 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 2.8.3 | none (new figure) | claim | T4 | `starts` |
| 2.8.3 | none (new figure) | claim | T4 | `end time` |
| 2.8.3 | none (new figure) | claim | T4 | `time axis` |
| 5.1.2 | none (new figure) | bound, run by `tieField` after its checks of the parameters, the axes, the quiver, the even grid, the tie box and the zero arrows | T4 | `field arrows [tol field]` |
| 5.1.2 | none (new figure) | claim | T2 | `window` |
| 5.1.2 | none (new figure) | claim | T2 | `markers` |
| 5.1.2 | none (new figure) | claim | T2 | `clockwise` |
| 5.1.3 | none (new figure) | claim | T2 | `parameters` |
| 5.1.3 | none (new figure) | claim | T2 | `f = 0 [tol f]` |
| 5.1.3 | none (new figure) | claim | T2 | `eigenvalues [tol eig]` |
| 5.1.3 | none (new figure) | claim | T2 | `T and D [tol test]` |
| 5.1.3 | none (new figure) | claim | T2 | `type` |
| 5.1.3 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 5.1.3 | none (new figure) | claim | T4 | `starts` |
| 5.1.3 | none (new figure) | claim | T4 | `end time` |
| 5.1.3 | none (new figure) | claim | T2 | `energy` |
| 5.1.3 | none (new figure) | claim | T2 | `returns to the start` |
| 5.1.3 | none (new figure) | claim | T2 | `window` |
| 5.1.3 | none (new figure) | claim | T2 | `markers` |
| 5.3.1 | none (new figure) | claim | T2 | `parameters` |
| 5.3.1 | none (new figure) | claim | T2 | `f = 0 [tol f]` |
| 5.3.1 | none (new figure) | claim | T2 | `eigenvalues [tol eig]` |
| 5.3.1 | none (new figure) | claim | T2 | `T and D [tol test]` |
| 5.3.1 | none (new figure) | claim | T2 | `type` |
| 5.3.1 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 5.3.1 | none (new figure) | claim | T4 | `starts` |
| 5.3.1 | none (new figure) | claim | T4 | `end time` |
| 5.3.1 | none (new figure) | claim | T2 | `energy` |
| 5.3.1 | none (new figure) | claim | T2 | `returns to the start` |
| 5.3.1 | none (new figure) | claim | T2 | `window` |
| 5.3.1 | none (new figure) | claim | T2 | `markers` |
| 5.1.4 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 5.1.4 | none (new figure) | claim | T4 | `starts` |
| 5.1.4 | none (new figure) | claim | T4 | `end time` |
| 5.1.4 | none (new figure) | claim | T2 | `marked points` |
| 5.1.4 | none (new figure) | claim | T2 | `energy` |
| 5.1.4 | none (new figure) | claim | T2 | `returns to the start` |
| 5.2.2 | none (new figure) | `linearType` on the point | T2 | `type` |
| 5.2.2 | none (new figure) | claim | T2 | `parameters` |
| 5.2.2 | none (new figure) | claim, run by `closedForm` after its form checks | T4 | `closed form [tol closed]` |
| 5.2.2 | none (new figure) | claim | T4 | `starts` |
| 5.2.2 | none (new figure) | claim | T4 | `end time` |
| 5.2.2 | none (new figure) | claim | T2 | `window` |
| 5.2.2 | none (new figure) | claim | T2 | `markers` |
| 5.2.2 | none (new figure) | claim | T2 | `eigenvector lines` |
| 5.3.2 | none (new figure) | `linearType` on each panel's point | T2 | `type` |
| 5.3.2 | none (new figure) | claim, each panel | T2 | `parameters` |
| 5.3.2 | none (new figure) | claim, run by `closedForm` after its form checks, each panel | T4 | `closed form [tol closed]` |
| 5.3.2 | none (new figure) | claim, each panel | T4 | `starts` |
| 5.3.2 | none (new figure) | claim, each panel | T4 | `end time` |
| 5.3.2 | none (new figure) | claim, each panel | T2 | `window` |
| 5.3.2 | none (new figure) | claim, each panel | T2 | `markers` |
| 5.3.2 | none (new figure) | claim, saddle panel | T2 | `eigenvector lines` |
| 5.1.5 | none (new figure) | `linearType` on the node and saddle panels | T2 | `type` |
| 5.1.5 | none (new figure) | claim, each panel but the zero panel | T2 | `parameters` |
| 5.1.5 | none (new figure) | claim, star panel | T2 | `f = 0 [tol f]` |
| 5.1.5 | none (new figure) | claim, star panel | T2 | `eigenvalues [tol eig]` |
| 5.1.5 | none (new figure) | claim, star panel | T2 | `T and D [tol test]` |
| 5.1.5 | none (new figure) | claim, star panel | T2 | `type` |
| 5.1.5 | none (new figure) | claim, star panel | T2 | `stability` |
| 5.1.5 | none (new figure) | claim, run by `closedForm` after its form checks, each panel | T4 | `closed form [tol closed]` |
| 5.1.5 | none (new figure) | claim, each panel | T4 | `starts` |
| 5.1.5 | none (new figure) | claim, each panel | T4 | `end time` |
| 5.1.5 | none (new figure) | claim, each panel | T2 | `window` |
| 5.1.5 | none (new figure) | claim, each panel | T2 | `markers` |
| 5.1.5 | none (new figure) | claim, saddle panel | T2 | `eigenvector lines` |
| 5.1.5 | none (new figure) | claim, zero panel | T2 | `no equilibrium found` |
| 5.2.8 | T at a sampled origin against -c, AbsTol 1e-8 | claim, sampled test only | T2 | `point T` |
| 5.2.8 | D at a sampled origin against k, AbsTol 1e-8 | claim, sampled test only | T2 | `point D` |
| 5.2.8 | type at a sampled origin against the region of c | claim, sampled test only | T2 | `point type` |
| 6.4.7 | a sampled Newton point within 1e-9 of one of the four equilibria | claim, sampled test only | T3 | `nearest equilibrium` |
| 6.4.7 | its stability equals that of the nearest equilibrium | claim, sampled test only | T3 | `nearest stability` |
| 8.4.3 | first cycle period against 2 pi, RelTol 1e-3 | claim, sampled test only | T6 | `first period` |
| 8.4.3 | closure and midpoint gaps of the last cycle under ode45 below 1e-5 | claim, sampled test only, and the closure rule of `cycle` | T6 | `closure and midpoint` |
