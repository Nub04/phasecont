//! Normal form coefficients of cycle bifurcations by periodic normalization (SPEC §8a).
//!
//! The coefficient at a bifurcation of a limit cycle comes from linear boundary value
//! problems along the cycle, solved on the collocation mesh of the cycle itself, and from
//! integrals of the second and third derivatives of f over one period. No Poincaré map is
//! formed. The formulas are in SPEC §8a with their sources.
//!
//! Every problem is the same kind: g' = T (M(tau) g + r(tau) - Q(tau) s) on tau in [0, 1]
//! with g(1) = sigma g(0), sigma = 1 or -1, and one or two border rows over the profile
//! with as many unknowns s. [`Grid::solve`] assembles it in the block layout of
//! `pc-linalg` and solves it with the condensation solver, as the continuation does for
//! the cycle itself. No function is integrated forward from the monodromy matrix: along a
//! direction that contracts or expands strongly in the cycle that loses every digit.

use super::basis::{CollocationBasis, NCOL_RANGE};
use super::problem::{agrees, large_entry};
use crate::branch::{Branch, Point};
use crate::error::EngineError;
use crate::model::ModelEval;
use crate::normal::{At, Cv};
use pc_ir::EntryKind;
use pc_linalg::{BlockSystem, CondenseShape, Condenser, eigenvalues, product_eigenvalues};
use std::cell::{Cell, RefCell};
use std::f64::consts::{PI, SQRT_2};

/// The steps of the two Weyl sequences that give the generic borders, as on an NS curve.
pub(super) const GOLDEN: f64 = 0.618_033_988_749_894_9;

/// A bifurcation of a limit cycle that has a normal form coefficient.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CycleBifurcation {
    /// A fold of cycles (limit point of cycles).
    Lpc,
    /// A period doubling (flip).
    Pd,
    /// A torus bifurcation (Neimark-Sacker).
    Ns,
}

/// The normal form coefficient of a cycle bifurcation.
#[derive(Clone, Debug, PartialEq)]
pub struct CycleNormalForm {
    /// `b` of an LPC point, `c` of a PD point, the real part of `d` of an NS point.
    pub coefficient: f64,
    /// The imaginary part of the coefficient of an NS point; `None` otherwise.
    pub coefficient2: Option<f64>,
    /// The normalization the coefficient used.
    pub normalization: &'static str,
}

/// The normal form coefficient at `point`, a special point of a cycle branch (as in
/// [`continue_cycle`](super::continue_cycle)) in parameter `free`, with the other
/// parameters from `params` (all `n_p` values, without t). `ncol` is the number of
/// collocation points per interval of the point's mesh.
pub fn lc_point_normal_form(
    model: &mut dyn ModelEval,
    kind: CycleBifurcation,
    free: usize,
    params: &[f64],
    point: &Point,
    ncol: usize,
) -> Result<CycleNormalForm, EngineError> {
    let bad = |m: String| Err(EngineError::BadProblem(m));
    let (n, n_p) = (model.n(), model.n_p());
    if params.len() != n_p || free >= n_p {
        return bad("normal form: parameters or free index do not fit the model".into());
    }
    let Some((period, orbit)) = point.u.split_last() else {
        return bad("normal form: the point has no orbit".into());
    };
    let nint = point.mesh.len().saturating_sub(1);
    if nint == 0 || !NCOL_RANGE.contains(&ncol) || orbit.len() != n * (nint * ncol + 1) {
        return bad("normal form: the point does not match the mesh and NCOL".into());
    }
    let mut p = params.to_vec();
    p[free] = point.alpha;
    p.push(0.0);
    normal_form(
        model,
        kind,
        &p,
        orbit,
        *period,
        None,
        &point.mesh,
        ncol,
        None,
    )
}

/// The normal form coefficient at `point` of a curve of cycles in the parameters `free` =
/// [a1, a2] (as in [`continue_lpc_curve`](super::continue_lpc_curve)), with the other
/// parameters from `params`. The point holds the orbit, T and a1 in `Point::u`, followed by
/// kappa on an NS curve, and a2 in `Point::alpha`. `kind` is the bifurcation the curve
/// follows. `ncol` is the number of collocation points per interval of the point's mesh.
pub fn curve_point_normal_form(
    model: &mut dyn ModelEval,
    kind: CycleBifurcation,
    free: [usize; 2],
    params: &[f64],
    point: &Point,
    ncol: usize,
) -> Result<CycleNormalForm, EngineError> {
    let bad = |m: String| Err(EngineError::BadProblem(m));
    let (n, n_p) = (model.n(), model.n_p());
    if params.len() != n_p || free[0] >= n_p || free[1] >= n_p || free[0] == free[1] {
        return bad("normal form: parameters or free indices do not fit the model".into());
    }
    // An NS curve point carries kappa after a1, the cosine of the angle of the multiplier.
    let (kappa, x) = match kind {
        CycleBifurcation::Ns => point
            .u
            .split_last()
            .map_or((None, &[][..]), |(k, x)| (Some(*k), x)),
        _ => (None, &point.u[..]),
    };
    let [orbit @ .., period, a1] = x else {
        return bad("normal form: the curve point has no orbit".into());
    };
    let nint = point.mesh.len().saturating_sub(1);
    if nint == 0 || !NCOL_RANGE.contains(&ncol) || orbit.len() != n * (nint * ncol + 1) {
        return bad("normal form: the point does not match the mesh and NCOL".into());
    }
    let mut p = params.to_vec();
    p[free[0]] = *a1;
    p[free[1]] = point.alpha;
    p.push(0.0);
    normal_form(
        model,
        kind,
        &p,
        orbit,
        *period,
        kappa,
        &point.mesh,
        ncol,
        None,
    )
}

/// Gives every LPC, PD and NS special point of the cycle branch `branch` its normal form
/// coefficient: `Extras::coefficient` is b, c or Re d, `coefficient2` is Im d of an NS
/// point and `normalization` names the conditions. A point whose coefficient cannot be
/// computed keeps empty extras and adds a warning, the run itself is not affected. A
/// recursion cap error is returned (SPEC 8af-5), and the points done before it keep their
/// coefficients.
pub(crate) fn attach_coefficients(
    model: &mut dyn ModelEval,
    branch: &mut Branch,
    free: usize,
    params: &[f64],
    ncol: usize,
) -> Result<(), EngineError> {
    for sp in branch.specials.iter_mut() {
        let kind = match sp.label.as_str() {
            "LPC" => CycleBifurcation::Lpc,
            "PD" => CycleBifurcation::Pd,
            "NS" => CycleBifurcation::Ns,
            _ => continue,
        };
        match lc_point_normal_form(model, kind, free, params, &sp.point, ncol) {
            Ok(nf) => {
                sp.extras.coefficient = Some(nf.coefficient);
                sp.extras.coefficient2 = nf.coefficient2;
                sp.extras.normalization = Some(nf.normalization.to_string());
            }
            Err(e) if e.is_call_limit() => return Err(e),
            Err(e) => branch.warnings.push(format!(
                "{} point at alpha = {}: no normal form coefficient: {e}",
                sp.label, sp.point.alpha
            )),
        }
    }
    Ok(())
}

/// The coefficient for the orbit at the base points of `mesh`, with `p` the parameters
/// and t = 0. `kappa` is the cosine of the angle of the critical pair on an NS curve.
#[allow(clippy::too_many_arguments)]
pub(crate) fn normal_form(
    model: &mut dyn ModelEval,
    kind: CycleBifurcation,
    p: &[f64],
    orbit: &[f64],
    period: f64,
    kappa: Option<f64>,
    mesh: &[f64],
    ncol: usize,
    mut kept: Option<&mut KeptCondensers>,
) -> Result<CycleNormalForm, EngineError> {
    let n = model.n();
    let nint = mesh.len().saturating_sub(1);
    let ok = nint > 0
        && mesh[0] == 0.0
        && mesh[nint] == 1.0
        && mesh.windows(2).all(|w| w[1] > w[0])
        && orbit.len() == n * (nint * ncol + 1)
        && orbit.iter().all(|v| v.is_finite())
        && period.is_finite()
        && period > 0.0;
    if !ok {
        return Err(EngineError::BadProblem(
            "normal form: the mesh, orbit or period is not valid".into(),
        ));
    }
    let grid = Grid {
        n,
        basis: CollocationBasis::new(ncol)?,
        mesh: mesh.to_vec(),
        period,
        across: kept.is_some(),
        condensers: RefCell::new(kept.as_deref_mut().map(std::mem::take).unwrap_or_default()),
        solves: Cell::new(0),
    };
    let result = grid.orbit(model, p, orbit).and_then(|orb| match kind {
        CycleBifurcation::Lpc => lpc(&grid, model, p, &orb),
        CycleBifurcation::Pd => pd(&grid, model, p, &orb),
        CycleBifurcation::Ns => ns(&grid, model, p, &orb, kappa),
    });
    if let Some(kept) = kept {
        *kept = grid.condensers.into_inner();
        kept.end_call();
    }
    result
}

/// The mesh of the cycle and its collocation basis.
struct Grid {
    n: usize,
    basis: CollocationBasis,
    mesh: Vec<f64>,
    period: f64,
    condensers: RefCell<KeptCondensers>,
    /// Whether the condensers outlive the call.
    across: bool,
    /// Calls of `with_condenser` so far.
    solves: Cell<usize>,
}

/// The heap that the condensers kept by one curve may take together, by
/// [`Condenser::heap_bytes`]. A larger mesh or system builds them again at each point.
const KEPT_BYTES: usize = 32 << 20;

/// About the heap that a new condenser of `shape` takes: the store of the interval
/// eliminations, and indices, values and factors for each entry of the reduced system.
/// The factors can take many times that, which [`KeptCondensers::used`] counts.
fn condenser_bytes(shape: CondenseShape) -> usize {
    let (n, k, nint) = (shape.n(), shape.k(), shape.nint());
    let stride = shape
        .block_rows()
        .saturating_mul(shape.block_cols() + n + 1)
        .saturating_add(k.saturating_mul(2 * n + k + 1));
    let entries = nint
        .saturating_mul(n)
        .saturating_mul(2 * n + k)
        .saturating_add(k.saturating_mul(shape.reduced_dim()));
    nint.saturating_mul(stride)
        .saturating_mul(8)
        .saturating_add(entries.saturating_mul(64))
}

/// The condensers of the normal form coefficients, so that the pattern of each reduced
/// system is built once. A curve of cycles keeps one per solve of a coefficient from point
/// to point, where each meets nearly the same system again and mostly the same pivots.
///
/// An entry holds the position of its solve within a call of [`normal_form`], or `None`
/// for one that serves every solve of its shape and is dropped when the call returns.
#[derive(Default)]
pub(super) struct KeptCondensers(Vec<(Option<usize>, Condenser)>);

impl KeptCondensers {
    /// The index of the condenser for solve number `solve` of a call, of shape `shape`,
    /// made on first use. `across` asks for one that stays after the call.
    fn find(
        &mut self,
        solve: usize,
        shape: CondenseShape,
        across: bool,
    ) -> Result<usize, EngineError> {
        let fits = |owner: Option<usize>, c: &Condenser| {
            c.shape() == shape && owner.is_none_or(|s| s == solve)
        };
        if let Some(at) = self.0.iter().position(|(o, c)| fits(*o, c)) {
            return Ok(at);
        }
        let mut owner = None;
        if across {
            // The mesh or the system of this solve changed.
            self.0.retain(|(o, _)| *o != Some(solve));
            if self.kept_bytes().saturating_add(condenser_bytes(shape)) <= KEPT_BYTES {
                owner = Some(solve);
            }
        }
        let condenser = Condenser::new(shape)?;
        self.0.push((owner, condenser));
        Ok(self.0.len() - 1)
    }

    /// The heap that the kept condensers hold now.
    fn kept_bytes(&self) -> usize {
        self.0
            .iter()
            .filter(|(owner, _)| owner.is_some())
            .map(|(_, c)| c.heap_bytes())
            .sum()
    }

    /// Called after each solve with condenser `at`. Its factorization may hold much more
    /// than the estimate from its shape said. Past the budget it serves every solve of its
    /// shape for the rest of the call, which then drops it.
    fn used(&mut self, at: usize) {
        if self.0[at].0.is_some() && self.kept_bytes() > KEPT_BYTES {
            self.0[at].0 = None;
        }
    }

    /// Drops what only served the call that ends here.
    fn end_call(&mut self) {
        self.0.retain(|(owner, _)| owner.is_some());
    }
}

/// F and F_u of the cycle at the Gauss nodes, node q = j m + i for interval j.
struct Orbit {
    u: Vec<Vec<f64>>,
    f: Vec<Vec<f64>>,
    a: Vec<Vec<f64>>,
}

/// A linear problem g' = T (M g + r - Q s) with g(1) = sigma g(0) and k border rows,
/// k = 1 or 2.
struct Lin<'a> {
    /// M at the Gauss nodes, nn by nn column-major.
    mat: &'a [Vec<f64>],
    rhs: Option<&'a [Vec<f64>]>,
    /// The columns of Q at the Gauss nodes, at most k; a missing one is zero.
    cols: &'a [&'a [Vec<f64>]],
    sigma: f64,
    /// The k border rows over the profile.
    rows: &'a [Vec<f64>],
    /// The weight of s_r in border row r.
    weight: f64,
    /// The right-hand side of the first border row; the others are 0.
    first: f64,
}

/// The first `len` values of the Weyl sequence of `step`, in [-1/2, 1/2): a border with a
/// part along any fixed vector.
pub(super) fn weyl(len: usize, step: f64) -> Vec<f64> {
    (1..=len).map(|q| (q as f64 * step).fract() - 0.5).collect()
}

impl Grid {
    fn m(&self) -> usize {
        self.basis.m()
    }

    fn nint(&self) -> usize {
        self.mesh.len() - 1
    }

    /// Number of base points N m + 1.
    fn points(&self) -> usize {
        self.nint() * self.m() + 1
    }

    /// Number of Gauss nodes N m.
    fn nodes(&self) -> usize {
        self.nint() * self.m()
    }

    fn h(&self, j: usize) -> f64 {
        self.mesh[j + 1] - self.mesh[j]
    }

    /// The profile of nn values per base point at the Gauss nodes.
    fn at_nodes(&self, nn: usize, profile: &[f64]) -> Vec<Vec<f64>> {
        let m = self.m();
        let mut out = Vec::with_capacity(self.nodes());
        for j in 0..self.nint() {
            for i in 0..m {
                out.push(
                    (0..nn)
                        .map(|c| {
                            (0..=m)
                                .map(|l| {
                                    self.basis.value_at_node(i, l) * profile[(j * m + l) * nn + c]
                                })
                                .sum()
                        })
                        .collect(),
                );
            }
        }
        out
    }

    fn orbit(
        &self,
        model: &mut dyn ModelEval,
        p: &[f64],
        profile: &[f64],
    ) -> Result<Orbit, EngineError> {
        let n = self.n;
        let u = self.at_nodes(n, profile);
        let (mut f, mut a) = (Vec::new(), Vec::new());
        for x in &u {
            let mut fx = vec![0.0; n];
            let mut ax = vec![0.0; n * n];
            model.eval(&EntryKind::F, x, p, &[], &mut fx)?;
            model.eval(&EntryKind::JacU, x, p, &[], &mut ax)?;
            f.push(fx);
            a.push(ax);
        }
        Ok(Orbit { u, f, a })
    }

    /// The integral over [0, T] of a function given at the Gauss nodes.
    fn integrate(&self, vals: &[f64]) -> f64 {
        let (m, w) = (self.m(), self.basis.weights());
        let mut s = 0.0;
        for j in 0..self.nint() {
            for i in 0..m {
                s += self.h(j) * w[i] * vals[j * m + i];
            }
        }
        self.period * s
    }

    /// The row ell over a profile of nn values per base point with ell . g equal to the
    /// integral over [0, T] of psi(t)^T g(t), for psi at the Gauss nodes.
    fn functional(&self, nn: usize, psi: &[Vec<f64>]) -> Vec<f64> {
        let (m, w) = (self.m(), self.basis.weights());
        let mut row = vec![0.0; nn * self.points()];
        for j in 0..self.nint() {
            for i in 0..m {
                let wt = self.period * self.h(j) * w[i];
                for l in 0..=m {
                    let c = wt * self.basis.value_at_node(i, l);
                    let at = (j * m + l) * nn;
                    for (r, v) in row[at..at + nn].iter_mut().zip(&psi[j * m + i]) {
                        *r += c * v;
                    }
                }
            }
        }
        row
    }

    /// The interval blocks of `lin` and the right-hand side of the interval rows.
    fn blocks(
        &self,
        nn: usize,
        k: usize,
        lin_mat: &[Vec<f64>],
        cols: &[&[Vec<f64>]],
        rhs: Option<&[Vec<f64>]>,
    ) -> (Vec<f64>, Vec<f64>) {
        let m = self.m();
        let nm = nn * m;
        let tcol = nn * (m + 1);
        let size = nm * (tcol + k);
        let mut blocks = vec![0.0; self.nint() * size];
        let mut r = vec![0.0; self.nint() * nm];
        for j in 0..self.nint() {
            let ht = self.h(j) * self.period;
            let blk = &mut blocks[j * size..(j + 1) * size];
            for i in 0..m {
                let mat = &lin_mat[j * m + i];
                for c in 0..nn {
                    let row = i * nn + c;
                    for l in 0..=m {
                        let d = self.basis.derivative_at_node(i, l);
                        let v = ht * self.basis.value_at_node(i, l);
                        for c2 in 0..nn {
                            let e = -v * mat[c + nn * c2];
                            blk[row + nm * (l * nn + c2)] = if c2 == c { e + d } else { e };
                        }
                    }
                    for (e, q) in cols.iter().enumerate() {
                        blk[row + nm * (tcol + e)] = ht * q[j * m + i][c];
                    }
                    if let Some(src) = rhs {
                        r[j * nm + row] = ht * src[j * m + i][c];
                    }
                }
            }
        }
        (blocks, r)
    }

    /// The boundary rows g(0) - sigma g(1), nn by 2 nn + k column-major.
    fn boundary(nn: usize, k: usize, sigma: f64) -> Vec<f64> {
        let mut bc = vec![0.0; nn * (2 * nn + k)];
        for c in 0..nn {
            bc[c + nn * c] = 1.0;
            bc[c + nn * (nn + c)] = -sigma;
        }
        bc
    }

    /// The multipliers of g' = T M g: the eigenvalues of its monodromy matrix, or those from
    /// the intervals where that matrix is too large to hold them and the two differ.
    fn multipliers(&self, nn: usize, mat: &[Vec<f64>]) -> Result<Vec<(f64, f64)>, EngineError> {
        let (blocks, _) = self.blocks(nn, 1, mat, &[], None);
        let shape = CondenseShape::new(nn, self.m(), self.nint(), 1)?;
        let bc = Grid::boundary(nn, 1, 1.0);
        let border = vec![0.0; shape.dim()];
        let sys = BlockSystem {
            blocks: &blocks,
            bc: &bc,
            border: &border,
        };
        self.with_condenser(shape, |cond| {
            cond.condense_intervals(&sys, shape.parallel_pays())?;
            let mono = cond.monodromy()?;
            let product = eigenvalues(&mono, nn)?;
            if large_entry(&mono)
                && let Ok(transfers) = cond.interval_transfers()
                && let Ok(own) = product_eigenvalues(&transfers, nn)
                && !agrees(&product, &own)
            {
                return Ok(own);
            }
            Ok(product)
        })
    }

    /// Runs `f` with a condenser for systems of this shape. A curve lends the one that the
    /// same solve of its last point used, as far as [`KeptCondensers`] has room; otherwise
    /// all solves of one shape within the call share one.
    fn with_condenser<T>(
        &self,
        shape: CondenseShape,
        f: impl FnOnce(&mut Condenser) -> Result<T, EngineError>,
    ) -> Result<T, EngineError> {
        let solve = self.solves.replace(self.solves.get() + 1);
        let mut kept = self.condensers.borrow_mut();
        let at = kept.find(solve, shape, self.across)?;
        let result = f(&mut kept.0[at].1);
        kept.used(at);
        result
    }

    /// Solves `lin` for the profile of nn values per base point.
    fn solve(&self, nn: usize, lin: &Lin<'_>) -> Result<Vec<f64>, EngineError> {
        let k = lin.rows.len();
        let (blocks, mut rhs) = self.blocks(nn, k, lin.mat, lin.cols, lin.rhs);
        let shape = CondenseShape::new(nn, self.m(), self.nint(), k)?;
        let bc = Grid::boundary(nn, k, lin.sigma);
        let ext = nn * self.points();
        let mut border = vec![0.0; k * shape.dim()];
        for (r, row) in lin.rows.iter().enumerate() {
            for (c, v) in row.iter().enumerate() {
                border[r + k * c] = *v;
            }
            border[r + k * (ext + r)] = lin.weight;
        }
        rhs.resize(rhs.len() + nn, 0.0);
        rhs.push(lin.first);
        rhs.resize(shape.dim(), 0.0);
        let sys = BlockSystem {
            blocks: &blocks,
            bc: &bc,
            border: &border,
        };
        let mut sol = vec![0.0; shape.dim()];
        self.with_condenser(shape, |cond| {
            Ok(cond.solve(&sys, &rhs, &mut sol, shape.parallel_pays())?)
        })?;
        sol.truncate(ext);
        Ok(sol)
    }

    /// The eigenfunction g' = T M g with g(1) = sigma g(0) at a bifurcation, scaled by
    /// <r, g> = 1: the bordered problem g' = T (M g - q s) with a generic column q and row
    /// r, in which s = 0 where the discrete problem is singular. `steps` picks q and r.
    fn kernel(
        &self,
        mat: &[Vec<f64>],
        sigma: f64,
        steps: [f64; 2],
    ) -> Result<Vec<f64>, EngineError> {
        let n = self.n;
        let col: Vec<Vec<f64>> = weyl(n * self.nodes(), steps[0])
            .chunks(n)
            .map(<[f64]>::to_vec)
            .collect();
        self.solve(
            n,
            &Lin {
                mat,
                rhs: None,
                cols: &[&col],
                sigma,
                rows: &[weyl(n * self.points(), steps[1])],
                weight: 0.0,
                first: 1.0,
            },
        )
    }

    /// The periodic eigenfunction of a complex problem given by its doubled real form
    /// `mat` of size 2 n, as (re, im) per base point. The column and the row are complex
    /// multiples of real generic ones, so the real system has two borders.
    fn kernel_complex(&self, mat: &[Vec<f64>], steps: [f64; 2]) -> Result<Vec<f64>, EngineError> {
        let n = self.n;
        let q = weyl(n * self.nodes(), steps[0]);
        let r = weyl(n * self.points(), steps[1]);
        let zero = vec![0.0; n];
        let re_col: Vec<Vec<f64>> = q.chunks(n).map(|c| [c, &zero].concat()).collect();
        let im_col: Vec<Vec<f64>> = q.chunks(n).map(|c| [&zero, c].concat()).collect();
        let re_row: Vec<f64> = r.chunks(n).flat_map(|c| [c, &zero].concat()).collect();
        let im_row: Vec<f64> = r.chunks(n).flat_map(|c| [&zero, c].concat()).collect();
        self.solve(
            2 * n,
            &Lin {
                mat,
                rhs: None,
                cols: &[&re_col, &im_col],
                sigma: 1.0,
                rows: &[re_row, im_row],
                weight: 0.0,
                first: 1.0,
            },
        )
    }
}

fn dot(a: &[f64], b: &[f64]) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

/// `-A^T` for each node.
fn minus_transpose(a: &[Vec<f64>], n: usize) -> Vec<Vec<f64>> {
    a.iter()
        .map(|m| {
            let mut t = vec![0.0; n * n];
            for c in 0..n {
                for c2 in 0..n {
                    t[c + n * c2] = -m[c2 + n * c];
                }
            }
            t
        })
        .collect()
}

/// The multilinear form of the real directions `dirs` at the state u: B(a, b) for two,
/// C(a, b, c) for three.
fn real_form(
    model: &mut dyn ModelEval,
    p: &[f64],
    u: &[f64],
    dirs: &[&[f64]],
) -> Result<Vec<f64>, EngineError> {
    let z = vec![0.0; u.len()];
    let cv: Vec<Cv> = dirs.iter().map(|d| (d.to_vec(), z.clone())).collect();
    let refs: Vec<&Cv> = cv.iter().collect();
    Ok(At::new(model, u.len(), u, p.to_vec()).form(&refs)?.0)
}

/// `A x` for A n by n column-major.
fn matvec(a: &[f64], n: usize, x: &[f64]) -> Vec<f64> {
    (0..n)
        .map(|r| (0..n).map(|c| a[r + n * c] * x[c]).sum())
        .collect()
}

/// The largest cosine between the adjoint phi* and F = u0' at which the coefficient of a
/// fold of cycles is computed. The cosine is taken state by state, |int <phi*, F>| against
/// the sum over the states of the norm of phi*_i times that of F_i, so that the unit of a
/// state does not enter it. It is 0 at a fold and near 1 on a fold of a family with one
/// period. Close to such a family it grows with the error of the adjoint: on circles that
/// turn at nearly one rate the coefficient was off by at most a few per cent up to 0.23,
/// and every meaningless one had 0.98 or more.
const NOT_A_FOLD: f64 = 0.5;

/// `b` of a fold of cycles, from BLSK eq. 60 (SPEC §8a): with F = u0', phi1 the periodic
/// solution of phi1' - A phi1 = -F with int <phi1, F> = 0, and phi* the periodic solution
/// of phi*' = -A^T phi* with int <phi*, phi1> = 1, b = 1/2 int <phi*, B(phi1, phi1) -
/// 2 A phi1>.
fn lpc(
    g: &Grid,
    model: &mut dyn ModelEval,
    p: &[f64],
    orb: &Orbit,
) -> Result<CycleNormalForm, EngineError> {
    let n = g.n;
    // phi* is the periodic adjoint with one dimension of solutions at the fold, scaled by
    // a generic row here and divided by int <phi*, phi1> below. The column F is outside the
    // range of the adjoint problem, so s = 0.
    let adj = minus_transpose(&orb.a, n);
    let ps = g.solve(
        n,
        &Lin {
            mat: &adj,
            rhs: None,
            cols: &[&orb.f],
            sigma: 1.0,
            rows: &[weyl(n * g.points(), SQRT_2)],
            weight: 0.0,
            first: 1.0,
        },
    )?;
    let ps_nodes = g.at_nodes(n, &ps);
    // phi1 exists only where <phi*, F> = 0. That fails where the two multipliers at 1 have
    // two eigenfunctions, as where all orbits nearby have the same period: the solve below
    // is then singular to rounding, and b would be rounding noise divided by rounding noise.
    let product = |i: usize, a: &[Vec<f64>], b: &[Vec<f64>]| {
        let at_nodes: Vec<f64> = a.iter().zip(b).map(|(a, b)| a[i] * b[i]).collect();
        g.integrate(&at_nodes)
    };
    let (mut inner, mut norms) = (0.0, 0.0);
    for i in 0..n {
        inner += product(i, &ps_nodes, &orb.f);
        norms += product(i, &ps_nodes, &ps_nodes).sqrt() * product(i, &orb.f, &orb.f).sqrt();
    }
    if inner.abs() > NOT_A_FOLD * norms {
        return Err(EngineError::Singular(
            "the fold is degenerate, as where all orbits nearby have the same period".into(),
        ));
    }
    let neg_f: Vec<Vec<f64>> = orb
        .f
        .iter()
        .map(|f| f.iter().map(|v| -v).collect())
        .collect();
    let phi1 = g.solve(
        n,
        &Lin {
            mat: &orb.a,
            rhs: Some(&neg_f),
            cols: &[&ps_nodes],
            sigma: 1.0,
            rows: &[g.functional(n, &orb.f)],
            weight: 0.0,
            first: 0.0,
        },
    )?;
    let phi1_nodes = g.at_nodes(n, &phi1);
    let overlap: Vec<f64> = (0..g.nodes())
        .map(|q| dot(&ps_nodes[q], &phi1_nodes[q]))
        .collect();
    let scale = g.integrate(&overlap);
    if !scale.is_finite() || scale == 0.0 {
        return Err(EngineError::Singular(
            "the adjoint eigenfunction is orthogonal to phi1".into(),
        ));
    }
    let mut total = Vec::with_capacity(g.nodes());
    for q in 0..g.nodes() {
        let bb = real_form(model, p, &orb.u[q], &[&phi1_nodes[q], &phi1_nodes[q]])?;
        let a_phi = matvec(&orb.a[q], n, &phi1_nodes[q]);
        let rhs: Vec<f64> = (0..n).map(|c| bb[c] - 2.0 * a_phi[c]).collect();
        total.push(dot(&ps_nodes[q], &rhs));
    }
    let b = 0.5 * g.integrate(&total) / scale;
    if !b.is_finite() {
        return Err(EngineError::NotFinite("the fold coefficient b".into()));
    }
    Ok(CycleNormalForm {
        coefficient: b,
        coefficient2: None,
        normalization: "periodic: int <phi*, phi1> = 1 over [0, T]",
    })
}

/// `c` of a period doubling, from DWDGK eq. 28-35 (SPEC §8a): v is the antiperiodic
/// solution of v' = A v with int <v, v> = 1, v* the antiperiodic solution of v*' = -A^T v*
/// with int <v*, v> = 1, phi* the periodic adjoint with int <phi*, F> = 1, alpha1 =
/// 1/2 int <phi*, B(v, v)>, h2 the periodic solution of h2' = A h2 + B(v, v) - 2 alpha1 F
/// with int <phi*, h2> = 0, and c = 1/6 int <v*, C(v, v, v) + 3 B(v, h2) - 6 alpha1 A v>.
fn pd(
    g: &Grid,
    model: &mut dyn ModelEval,
    p: &[f64],
    orb: &Orbit,
) -> Result<CycleNormalForm, EngineError> {
    let n = g.n;
    let nodes = g.nodes();
    let adj = minus_transpose(&orb.a, n);
    let mut v = g.at_nodes(n, &g.kernel(&orb.a, -1.0, [GOLDEN, SQRT_2])?);
    let mut vs = g.at_nodes(n, &g.kernel(&adj, -1.0, [SQRT_2, GOLDEN])?);
    let norm: Vec<f64> = v.iter().map(|x| dot(x, x)).collect();
    let nv = g.integrate(&norm).sqrt();
    let overlap: Vec<f64> = (0..nodes).map(|q| dot(&vs[q], &v[q])).collect();
    let ov = g.integrate(&overlap);
    if !(nv.is_finite() && nv > 0.0 && ov.is_finite() && ov != 0.0) {
        return Err(EngineError::Singular(
            "the flip eigenfunctions are degenerate".into(),
        ));
    }
    v.iter_mut().flatten().for_each(|x| *x /= nv);
    vs.iter_mut().flatten().for_each(|x| *x *= nv / ov);
    // phi*: the periodic adjoint, with the column F and the border int <F, g> = 1.
    let phi = g.solve(
        n,
        &Lin {
            mat: &adj,
            rhs: None,
            cols: &[&orb.f],
            sigma: 1.0,
            rows: &[g.functional(n, &orb.f)],
            weight: 0.0,
            first: 1.0,
        },
    )?;
    let phi = g.at_nodes(n, &phi);
    let bvv = (0..nodes)
        .map(|q| real_form(model, p, &orb.u[q], &[&v[q], &v[q]]))
        .collect::<Result<Vec<_>, _>>()?;
    let weighted: Vec<f64> = (0..nodes).map(|q| dot(&phi[q], &bvv[q])).collect();
    let alpha1 = 0.5 * g.integrate(&weighted);
    let h2 = g.solve(
        n,
        &Lin {
            mat: &orb.a,
            rhs: Some(&bvv),
            cols: &[&orb.f],
            sigma: 1.0,
            rows: &[g.functional(n, &phi)],
            weight: 0.0,
            first: 0.0,
        },
    )?;
    let h2 = g.at_nodes(n, &h2);
    let mut total = Vec::with_capacity(nodes);
    for q in 0..nodes {
        let cvvv = real_form(model, p, &orb.u[q], &[&v[q], &v[q], &v[q]])?;
        let bvh = real_form(model, p, &orb.u[q], &[&v[q], &h2[q]])?;
        let av = matvec(&orb.a[q], n, &v[q]);
        let rhs: Vec<f64> = (0..n)
            .map(|c| cvvv[c] + 3.0 * bvh[c] - 6.0 * alpha1 * av[c])
            .collect();
        total.push(dot(&vs[q], &rhs));
    }
    let c = g.integrate(&total) / 6.0;
    if !c.is_finite() {
        return Err(EngineError::NotFinite("the flip coefficient c".into()));
    }
    Ok(CycleNormalForm {
        coefficient: c,
        coefficient2: None,
        normalization: "periodic: int <v, v> = 1, int <v*, v> = 1, int <phi*, F> = 1 over [0, T]",
    })
}

/// The complex vector of a doubled profile value, (re, im) with n entries each.
fn split(x: &[f64]) -> Cv {
    let n = x.len() / 2;
    (x[..n].to_vec(), x[n..].to_vec())
}

/// The doubled vector (re, im) of a complex vector.
fn join(c: &Cv) -> Vec<f64> {
    c.0.iter().chain(&c.1).copied().collect()
}

/// `<a, b> = conj(a)^T b` of two complex vectors.
fn herm(a: &Cv, b: &Cv) -> (f64, f64) {
    (
        dot(&a.0, &b.0) + dot(&a.1, &b.1),
        dot(&a.0, &b.1) - dot(&a.1, &b.0),
    )
}

/// The conjugate of a complex vector.
fn conj(a: &Cv) -> Cv {
    (a.0.clone(), a.1.iter().map(|x| -x).collect())
}

/// The real form of the complex matrix `Mr + i c I` at each node, 2n by 2n column-major:
/// `[[Mr, -c I], [c I, Mr]]` acting on (re; im).
fn doubled(mats: &[Vec<f64>], n: usize, c: f64) -> Vec<Vec<f64>> {
    let nn = 2 * n;
    mats.iter()
        .map(|m| {
            let mut d = vec![0.0; nn * nn];
            for col in 0..n {
                for row in 0..n {
                    let v = m[row + n * col];
                    d[row + nn * col] = v;
                    d[(row + n) + nn * (col + n)] = v;
                }
            }
            for k in 0..n {
                d[k + nn * (k + n)] = -c;
                d[(k + n) + nn * k] = c;
            }
            d
        })
        .collect()
}

/// The complex multilinear form of the complex directions `dirs` at the state u.
fn complex_form(
    model: &mut dyn ModelEval,
    p: &[f64],
    u: &[f64],
    dirs: &[&Cv],
) -> Result<Cv, EngineError> {
    At::new(model, u.len(), u, p.to_vec()).form(dirs)
}

/// `d` of a torus bifurcation, from DWDGK eq. 42-45 (SPEC §8a). With the multiplier
/// exp(i theta) of the monodromy matrix, theta in (0, pi), and omega = theta / T: v and v*
/// are the periodic solutions of v' = (A - i omega) v and v*' = -(A^T + i omega) v* with
/// int <v, v> = 1 and int <v*, v> = 1, phi* is the periodic adjoint with int <phi*, F> = 1,
/// alpha1 = int <phi*, B(v, conj v)>, h11 is the periodic solution of h11' = A h11 +
/// B(v, conj v) - alpha1 F with int <phi*, h11> = 0, h20 the periodic solution of
/// h20' = (A - 2 i omega) h20 + B(v, v), and d = 1/2 int <v*, B(h20, conj v) + 2 B(h11, v) +
/// C(v, v, conj v) - 2 alpha1 A v> + i alpha1 omega. The complex problems are solved as
/// real ones of twice the size.
fn ns(
    g: &Grid,
    model: &mut dyn ModelEval,
    p: &[f64],
    orb: &Orbit,
    kappa: Option<f64>,
) -> Result<CycleNormalForm, EngineError> {
    let (n, nn) = (g.n, 2 * g.n);
    let (nodes, pts) = (g.nodes(), g.points());
    let theta = match kappa.filter(|k| k.abs() < 1.0) {
        // An NS curve solves for cos theta, which holds where a multiplier is too large
        // for the eigenvalues of the monodromy matrix to give the pair.
        Some(k) => ((1.0 - k) * (1.0 + k)).sqrt().atan2(k),
        None => {
            // The multiplier of the pair with the argument in (0, pi) that is closest to
            // the unit circle.
            let mu = g
                .multipliers(n, &orb.a)?
                .into_iter()
                .filter(|&(_, im)| im > 0.0)
                .min_by(|a, b| {
                    (a.0.hypot(a.1) - 1.0)
                        .abs()
                        .total_cmp(&(b.0.hypot(b.1) - 1.0).abs())
                })
                .ok_or_else(|| {
                    EngineError::Singular("the monodromy matrix has no complex pair".into())
                })?;
            mu.1.atan2(mu.0)
        }
    };
    if !(theta > 1e-6 && theta < PI - 1e-6) {
        return Err(EngineError::Singular(
            "the multiplier is too close to 1 or -1 (strong resonance R1 or R2)".into(),
        ));
    }
    let omega = theta / g.period;
    let adj = minus_transpose(&orb.a, n);
    let mut v = g.at_nodes(
        nn,
        &g.kernel_complex(&doubled(&orb.a, n, -omega), [GOLDEN, SQRT_2])?,
    );
    let mut vs = g.at_nodes(
        nn,
        &g.kernel_complex(&doubled(&adj, n, -omega), [SQRT_2, GOLDEN])?,
    );
    let norm: Vec<f64> = v.iter().map(|x| dot(x, x)).collect();
    let nv = g.integrate(&norm).sqrt();
    if !(nv.is_finite() && nv > 0.0) {
        return Err(EngineError::Singular(
            "the torus eigenfunction is degenerate".into(),
        ));
    }
    v.iter_mut().flatten().for_each(|x| *x /= nv);
    let (mut ov_re, mut ov_im) = (Vec::with_capacity(nodes), Vec::with_capacity(nodes));
    for q in 0..nodes {
        let (re, im) = herm(&split(&vs[q]), &split(&v[q]));
        ov_re.push(re);
        ov_im.push(im);
    }
    let (ov_re, ov_im) = (g.integrate(&ov_re), g.integrate(&ov_im));
    let ov2 = ov_re * ov_re + ov_im * ov_im;
    if !(ov2.is_finite() && ov2 > 0.0) {
        return Err(EngineError::Singular(
            "the torus eigenfunctions are degenerate".into(),
        ));
    }
    // <a v*, v> = conj(a) <v*, v> = 1 for a = <v*, v> / |<v*, v>|^2.
    let (ar, ai) = (ov_re / ov2, ov_im / ov2);
    for x in &mut vs {
        let c = split(x);
        let (re, im): (Vec<f64>, Vec<f64>) = (0..n)
            .map(|k| (ar * c.0[k] - ai * c.1[k], ar * c.1[k] + ai * c.0[k]))
            .unzip();
        *x = join(&(re, im));
    }
    let vc: Vec<Cv> = v.iter().map(|x| split(x)).collect();
    let vsc: Vec<Cv> = vs.iter().map(|x| split(x)).collect();
    let vbar: Vec<Cv> = vc.iter().map(conj).collect();
    // phi*: the periodic adjoint, with the column F and the border int <F, g> = 1.
    let phi = g.solve(
        n,
        &Lin {
            mat: &adj,
            rhs: None,
            cols: &[&orb.f],
            sigma: 1.0,
            rows: &[g.functional(n, &orb.f)],
            weight: 0.0,
            first: 1.0,
        },
    )?;
    let phi = g.at_nodes(n, &phi);
    let mut b11 = Vec::with_capacity(nodes);
    let mut b20 = Vec::with_capacity(nodes);
    for q in 0..nodes {
        b11.push(complex_form(model, p, &orb.u[q], &[&vc[q], &vbar[q]])?.0);
        b20.push(join(&complex_form(model, p, &orb.u[q], &[&vc[q], &vc[q]])?));
    }
    let weighted: Vec<f64> = (0..nodes).map(|q| dot(&phi[q], &b11[q])).collect();
    let alpha1 = g.integrate(&weighted);
    let h11 = g.solve(
        n,
        &Lin {
            mat: &orb.a,
            rhs: Some(&b11),
            cols: &[&orb.f],
            sigma: 1.0,
            rows: &[g.functional(n, &phi)],
            weight: 0.0,
            first: 0.0,
        },
    )?;
    let h11 = g.at_nodes(n, &h11);
    // h20 has no border: zero rows with weight 1 only set s = 0. Two of them give the shape
    // of the kernel solves above, whose condenser and symbolic analysis this one reuses.
    let h20 = g.solve(
        nn,
        &Lin {
            mat: &doubled(&orb.a, n, -2.0 * omega),
            rhs: Some(&b20),
            cols: &[],
            sigma: 1.0,
            rows: &[vec![0.0; nn * pts], vec![0.0; nn * pts]],
            weight: 1.0,
            first: 0.0,
        },
    )?;
    let h20 = g.at_nodes(nn, &h20);
    let (mut tot_re, mut tot_im) = (Vec::with_capacity(nodes), Vec::with_capacity(nodes));
    let zero = vec![0.0; n];
    for q in 0..nodes {
        let u = &orb.u[q];
        let h20q = split(&h20[q]);
        let h11q = (h11[q].clone(), zero.clone());
        let b_h20 = complex_form(model, p, u, &[&h20q, &vbar[q]])?;
        let b_h11 = complex_form(model, p, u, &[&h11q, &vc[q]])?;
        let c_vvv = complex_form(model, p, u, &[&vc[q], &vc[q], &vbar[q]])?;
        let (av_re, av_im) = (
            matvec(&orb.a[q], n, &vc[q].0),
            matvec(&orb.a[q], n, &vc[q].1),
        );
        let rhs: Cv = (
            (0..n)
                .map(|k| b_h20.0[k] + 2.0 * b_h11.0[k] + c_vvv.0[k] - 2.0 * alpha1 * av_re[k])
                .collect(),
            (0..n)
                .map(|k| b_h20.1[k] + 2.0 * b_h11.1[k] + c_vvv.1[k] - 2.0 * alpha1 * av_im[k])
                .collect(),
        );
        let (re, im) = herm(&vsc[q], &rhs);
        tot_re.push(re);
        tot_im.push(im);
    }
    let d_re = 0.5 * g.integrate(&tot_re);
    let d_im = 0.5 * g.integrate(&tot_im) + alpha1 * omega;
    if !(d_re.is_finite() && d_im.is_finite()) {
        return Err(EngineError::NotFinite("the torus coefficient d".into()));
    }
    Ok(CycleNormalForm {
        coefficient: d_re,
        coefficient2: Some(d_im),
        normalization: "periodic: int <v, v> = 1, int <v*, v> = 1, int <phi*, F> = 1 over [0, T], theta in (0, pi)",
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cycle::test_support::{model, ns_start, pd_start};

    fn bits(nf: &CycleNormalForm) -> (u64, Option<u64>) {
        (nf.coefficient.to_bits(), nf.coefficient2.map(f64::to_bits))
    }

    /// The parameters with t, orbit, period, mesh and kappa of a point near the
    /// bifurcation of `kind`, a little further along at each `step`.
    fn point_near(
        kind: CycleBifurcation,
        ntst: usize,
        step: usize,
    ) -> (Vec<f64>, Vec<f64>, f64, Vec<f64>, Option<f64>) {
        let shift = 1.0 + 1e-6 * step as f64;
        let (s, kappa) = match kind {
            CycleBifurcation::Pd => (pd_start(0.09 * shift, 0.3, ntst, 3), None),
            CycleBifurcation::Ns => (ns_start(0.2 * shift, -0.1, ntst, 3), Some(0.3)),
            CycleBifurcation::Lpc => {
                // The unit circle of cyc_lpc at its fold, where mu = -1 and T = pi.
                let mesh: Vec<f64> = (0..=ntst).map(|j| j as f64 / ntst as f64).collect();
                let orbit = (0..=3 * ntst)
                    .flat_map(|k| {
                        let a = 2.0 * PI * k as f64 / (3 * ntst) as f64;
                        let (sin, cos) = a.sin_cos();
                        [cos, sin]
                    })
                    .collect();
                return (vec![-shift, 0.0], orbit, PI, mesh, None);
            }
        };
        let mut p = s.params;
        p.push(0.0);
        (p, s.orbit, s.period, s.mesh, kappa)
    }

    /// Condensers that are kept from point to point give the coefficients of new ones, also
    /// after a mesh of another size and after a point whose call fails.
    #[test]
    fn kept_condensers_give_the_bits_of_new_ones() {
        for (name, kind) in [
            ("pd_twist", CycleBifurcation::Pd),
            ("cyc_lpc", CycleBifurcation::Lpc),
            ("ns4", CycleBifurcation::Ns),
        ] {
            let mut m = model(name);
            let mut kept = KeptCondensers::default();
            let mut good = 0;
            for (step, ntst) in [10, 10, 10, 12, 12, 10, 10, 10].into_iter().enumerate() {
                let (p, mut orbit, period, mesh, kappa) = point_near(kind, ntst, step);
                // The sixth point has no orbit to work on.
                if step == 5 {
                    orbit[1] = f64::NAN;
                }
                let mut call = |kept: Option<&mut KeptCondensers>| {
                    normal_form(m.as_mut(), kind, &p, &orbit, period, kappa, &mesh, 3, kept)
                };
                match (call(Some(&mut kept)), call(None)) {
                    (Ok(a), Ok(b)) => {
                        assert_eq!(bits(&a), bits(&b), "{name} point {step}");
                        good += 1;
                    }
                    (Err(a), Err(b)) => assert_eq!(a.to_string(), b.to_string()),
                    (a, b) => panic!("{name} point {step}: {a:?} and {b:?}"),
                }
                assert!(kept.0.iter().all(|(owner, _)| owner.is_some()));
            }
            assert_eq!(good, 7, "{name}");
            // The solves of the last call, each with its own condenser.
            assert!(kept.0.len() > 1, "{name}: {}", kept.0.len());
        }
    }

    /// The entries of L and U can be many times those of the shape: what the factorization
    /// takes in fact counts against the budget.
    #[test]
    fn a_condenser_that_fills_past_the_budget_is_not_kept() {
        // 17 MB by the shape, about 90 MB with what random values fill in.
        let shape = CondenseShape::new(8, 7, 400, 2).unwrap();
        assert!(condenser_bytes(shape) < KEPT_BYTES);
        let mut x = 12345_u64;
        let mut values = |len: usize| -> Vec<f64> {
            (0..len)
                .map(|_| {
                    x ^= x << 13;
                    x ^= x >> 7;
                    x ^= x << 17;
                    (x % 20001) as f64 / 10000.0 - 1.0
                })
                .collect()
        };
        let (n, k) = (shape.n(), shape.k());
        let blocks = values(shape.nint() * shape.block_rows() * shape.block_cols());
        let (bc, border) = (values(n * (2 * n + k)), values(k * shape.dim()));
        let sys = BlockSystem {
            blocks: &blocks,
            bc: &bc,
            border: &border,
        };
        let mut sol = vec![0.0; shape.dim()];
        let mut kept = KeptCondensers::default();
        for solve in 0..2 {
            let at = kept.find(solve, shape, true).unwrap();
            let rhs = values(shape.dim());
            kept.0[at].1.solve(&sys, &rhs, &mut sol, false).unwrap();
            kept.used(at);
        }
        kept.end_call();
        let held: usize = kept.0.iter().map(|(_, c)| c.heap_bytes()).sum();
        assert!(held <= KEPT_BYTES, "{held}");
    }

    #[test]
    fn a_condenser_above_the_budget_is_not_kept() {
        let mut kept = KeptCondensers::default();
        let small = CondenseShape::new(2, 4, 10, 1).unwrap();
        let large = CondenseShape::new(40, 4, 100, 1).unwrap();
        assert!(condenser_bytes(small) < KEPT_BYTES / 100);
        assert!(condenser_bytes(large) > KEPT_BYTES);
        let huge = CondenseShape::new(1 << 16, 7, 1 << 16, 2).unwrap();
        assert!(condenser_bytes(huge) > KEPT_BYTES);
        // One per solve of a call while they are small, one for all solves of a large shape.
        let at: Vec<usize> = [small, small, large, large]
            .into_iter()
            .enumerate()
            .map(|(solve, shape)| kept.find(solve, shape, true).unwrap())
            .collect();
        assert_eq!(at, [0, 1, 2, 2]);
        assert_eq!(kept.find(0, small, true).unwrap(), 0);
        kept.end_call();
        assert_eq!(kept.0.len(), 2);
        // Without a curve all solves of one shape share a condenser.
        let mut once = KeptCondensers::default();
        assert_eq!(once.find(0, small, false).unwrap(), 0);
        assert_eq!(once.find(1, small, false).unwrap(), 0);
        once.end_call();
        assert!(once.0.is_empty());
    }
}
