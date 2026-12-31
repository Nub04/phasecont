//! The problem file and its options, read by hand from a `serde_json::Value` so that
//! every error can name the key that is wrong. Unknown keys are errors.
//!
//! `pc-cli` reads a whole problem file with [`Mode::Cli`]. The C ABI uses [`Mode::Abi`],
//! where the state and the parameters come as buffers and the keys `u0` and `params`
//! are errors.

use std::collections::HashSet;

use crate::error::MAP_MODEL;
use pc_engine::{
    CYCLE_LABELS, CurveSetup, CycleCurveStart, CycleSetup, CycleStart, EpSetup, Evaluator,
    HOM_CURVE_LABELS, HOPF_CURVE_LABELS, HomStart, HomStartKind, HopfStart, IvpOptions,
    LP_CURVE_LABELS, LPC_CURVE_LABELS, MAP_LP_CURVE_LABELS, MAP_NS_CURVE_LABELS,
    MAP_PD_CURVE_LABELS, ModelSource, NCOL_RANGE, NS_CURVE_LABELS, Options, PD_CURVE_LABELS,
    PdStart, RootOptions, RunKind, RunSpec, ThinRule,
};
use pc_engine::{DdeFloquetOptions, DdeHopfExtras, DdeMeshAdapt};
use pc_ir::IrModel;
use pc_ode::{ModelKind, Symbol, SymbolKind};
use serde_json::{Map, Value};

/// What a run follows: an equilibrium branch, the curve of fold (LP) or Hopf points of two
/// parameters, a branch of periodic orbits (LC), or the curve of LPC, PD or NS points of
/// cycles in two parameters, or the curve of orbits homoclinic to a saddle (HOM) in two
/// parameters. Cycles and homoclinic orbits live on N mesh intervals of m collocation
/// points. An initial value run (`Ivp`) integrates the model over a time span, and an
/// iteration run (`Iter`) iterates a map from one iterate to another (SPEC 8u).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Ep,
    /// The fixed point branch of a map (SPEC 8v). It reads as `"EP"` in the JSON, and its rows
    /// carry the four tests `[LP BP PD NS]`.
    MapEp,
    /// The equilibrium branch of a delay equation (SPEC 8s). It reads as `"EP"` in the JSON.
    DdeEp,
    /// The Hopf curve of a delay equilibrium (SPEC 8s, slice 2). It reads as `"H"` in the JSON.
    DdeHopf,
    /// The branch of periodic orbits of a delay equation from a Hopf point (SPEC 8s, slices 4
    /// and 5). It reads as `"LC"` in the JSON. `count` is the number of multipliers kept per
    /// point, 0 without `floquet`. `adapt` is true when `options.mesh_adapt` is above 0, and
    /// each row then ends with the mesh.
    DdeLc {
        ntst: usize,
        ncol: usize,
        count: usize,
        adapt: bool,
    },
    Lp,
    Hopf,
    Lc {
        ntst: usize,
        ncol: usize,
    },
    Lpc {
        ntst: usize,
        ncol: usize,
    },
    Pd {
        ntst: usize,
        ncol: usize,
    },
    Ns {
        ntst: usize,
        ncol: usize,
    },
    Hom {
        ntst: usize,
        ncol: usize,
    },
    Ivp,
    Iter,
    /// The LP curve of fixed points of a map in two parameters (SPEC 8w). It reads as `"LP"`
    /// in the JSON.
    MapLp,
    /// The PD curve of fixed points of a map in two parameters (SPEC 8w). It reads as `"PD"`
    /// in the JSON, without a cycle key.
    MapPd,
    /// The NS curve of fixed points of a map in two parameters (SPEC 8w). It reads as `"NS"`
    /// in the JSON, without a cycle key.
    MapNs,
}

/// The two test columns of a delay Hopf run: the first Lyapunov coefficient and the Hopf-Hopf
/// test (SPEC 8s, slice 2). They are also the labels that the run can add to `BT` and `ZH`.
const DDE_HOPF_LABELS: [&str; 2] = ["GH", "HH"];
/// The labels of a branch of delay cycles (SPEC 8s, slice 5): the three of an ODE cycle and the
/// branch point `BPC`, which appears only when the run sets `bpc`.
const DDE_CYCLE_LABELS: [&str; 4] = ["LPC", "PD", "NS", "BPC"];

impl Kind {
    /// The `type` string of the problem JSON.
    pub fn name(self) -> &'static str {
        match self {
            Kind::Ep | Kind::MapEp | Kind::DdeEp => "EP",
            Kind::Lp | Kind::MapLp => "LP",
            Kind::Hopf | Kind::DdeHopf => "H",
            Kind::Lc { .. } | Kind::DdeLc { .. } => "LC",
            Kind::Lpc { .. } => "LPC",
            Kind::Pd { .. } | Kind::MapPd => "PD",
            Kind::Ns { .. } | Kind::MapNs => "NS",
            Kind::Hom { .. } => "HOM",
            Kind::Ivp => "IVP",
            Kind::Iter => "ITER",
        }
    }

    /// Labels of the test values in `Point::codim2`, in order: the codim-2 points of a
    /// curve, the LPC, PD and NS points of a cycle branch, or the codim-2 points of a HOM
    /// curve. Empty for an equilibrium branch.
    pub fn labels(self) -> &'static [&'static str] {
        match self {
            Kind::Ep | Kind::MapEp | Kind::DdeEp | Kind::Ivp | Kind::Iter => &[],
            Kind::MapLp => &MAP_LP_CURVE_LABELS,
            Kind::MapPd => &MAP_PD_CURVE_LABELS,
            Kind::MapNs => &MAP_NS_CURVE_LABELS,
            Kind::Lp => &LP_CURVE_LABELS,
            Kind::Hopf => &HOPF_CURVE_LABELS,
            Kind::DdeHopf => &DDE_HOPF_LABELS,
            Kind::Lc { .. } => &CYCLE_LABELS,
            Kind::DdeLc { .. } => &DDE_CYCLE_LABELS,
            Kind::Lpc { .. } => &LPC_CURVE_LABELS,
            Kind::Pd { .. } => &PD_CURVE_LABELS,
            Kind::Ns { .. } => &NS_CURVE_LABELS,
            Kind::Hom { .. } => &HOM_CURVE_LABELS,
        }
    }

    /// (N, m) of a run of cycles or of a HOM curve, `None` for the other kinds.
    pub fn mesh_size(self) -> Option<(usize, usize)> {
        match self {
            Kind::Lc { ntst, ncol }
            | Kind::Lpc { ntst, ncol }
            | Kind::Pd { ntst, ncol }
            | Kind::Ns { ntst, ncol }
            | Kind::Hom { ntst, ncol } => Some((ntst, ncol)),
            _ => None,
        }
    }

    /// Values of `Point::u` after the profile in a run of cycles with `n` states: T on an
    /// LC branch, (T, a1) on an LPC or PD curve, (T, a1, κ) on an NS curve and (T, x0, a1)
    /// on a HOM curve, with x0 the saddle. 0 for the other kinds, and `None` when `n + 2`
    /// overflows.
    pub fn cycle_tail(self, n: usize) -> Option<usize> {
        match self {
            Kind::Lc { .. } => Some(1),
            Kind::Lpc { .. } | Kind::Pd { .. } => Some(2),
            Kind::Ns { .. } => Some(3),
            Kind::Hom { .. } => n.checked_add(2),
            _ => Some(0),
        }
    }
}

/// Where a run of cycles starts, and what its start state holds.
#[derive(Clone, Debug, PartialEq)]
pub enum CycleFrom {
    /// A Hopf point: the equilibrium there, `n` values.
    Hopf,
    /// A guessed orbit on the uniform mesh: the orbit at the N m + 1 base points,
    /// point-major, then the period. On a HOM curve the orbit is the homoclinic orbit and
    /// the period is the truncation time T.
    Orbit,
    /// A PD point of an earlier LC run: its orbit at the base points of `mesh`, then its
    /// period. The new run doubles the orbit onto its own N and m.
    Pd { mesh: Vec<f64> },
    /// The start of an LPC, PD or NS curve, a special point of an LC run: its orbit at the
    /// base points of `mesh`, then its period. The curve moves the orbit onto its own N
    /// and m. The start of a HOM curve from a long-period point of an LC run has the same
    /// layout.
    Point { mesh: Vec<f64> },
}

/// Keys that only a run of cycles takes.
const CYCLE_KEYS: [&str; 3] = ["ntst", "ncol", "mesh"];

/// Whether the problem `v` runs on a map (SPEC 8w): types `"ITER"` and `"EP"`, and `"LP"`,
/// `"PD"` and `"NS"` without a cycle key. `run_start` and `pc-cli cont` refuse every other
/// problem on a map with `MAP_MODEL` before they parse it, so both agree.
pub fn map_type_runs(v: &Value) -> bool {
    match v.get("type").and_then(Value::as_str) {
        Some("ITER" | "EP") => true,
        Some("LP" | "PD" | "NS") => !has_cycle_key(v),
        _ => false,
    }
}

/// Whether the problem object `v` has one of the keys that only a run of cycles takes.
fn has_cycle_key(v: &Value) -> bool {
    v.as_object()
        .is_some_and(|o| CYCLE_KEYS.iter().any(|k| o.contains_key(*k)))
}

/// Values in one row of a run of cycles or a HOM curve of `kind` with `n` states, or
/// `None` when that overflows or `kind` has no mesh: `n (N m + 1) + N + 2 n` plus 8 for
/// LC, LPC and PD, 13 for NS and `n + 18` for HOM. `pc-ffi`'s row layout documents the
/// parts. A delay LC row has no eigenvalues of a Jacobian and no mesh unless the run adapts
/// it: it is `n (N m + 1) + 5 + 2 c` with `c` multipliers, plus `N + 1` for the mesh of an
/// adapting run (SPEC 8s, slices 4 and 5).
pub fn cycle_stride(kind: Kind, n: usize) -> Option<usize> {
    if let Kind::DdeLc {
        ntst,
        ncol,
        count,
        adapt,
    } = kind
    {
        // alpha, the period, h, iters and trivial_error, then the real and imaginary parts,
        // then the mesh of N + 1 points on an adapting run
        return ntst
            .checked_mul(ncol)?
            .checked_add(1)?
            .checked_mul(n)?
            .checked_add(5)?
            .checked_add(count.checked_mul(2)?)?
            .checked_add(if adapt { ntst.checked_add(1)? } else { 0 });
    }
    let (ntst, ncol) = kind.mesh_size()?;
    // alpha, the tail of u, the last mesh point, the tests, h and iters
    let rest = kind
        .cycle_tail(n)?
        .checked_add(1 + 1 + kind.labels().len() + 2)?;
    ntst.checked_mul(ncol)?
        .checked_add(1)?
        .checked_mul(n)?
        .checked_add(ntst)?
        .checked_add(n.checked_mul(2)?)?
        .checked_add(rest)
}

/// A problem file after validation.
#[derive(Debug)]
pub struct Problem {
    /// The start of an `Ep` run. For a curve, `setup.u0` and `setup.params` are the start of
    /// the curve and `setup.free` is the first of its two parameters.
    pub setup: EpSetup,
    pub opts: Options,
    pub switch: Option<String>,
    pub kind: Kind,
    /// The two parameters of a curve run, `[a1, a2]`, as positions among the parameters.
    pub curve_free: Option<[usize; 2]>,
    /// The start of an LC run.
    pub cycle: Option<CycleFrom>,
    /// The time span and the solver options of an IVP run. The start state is `setup.u0` and
    /// the parameters are `setup.params`.
    pub ivp: Option<([f64; 2], IvpOptions)>,
    /// The first and last iterate of an ITER run, `Some` exactly when `kind` is `Iter`. The
    /// start state is `setup.u0` and the parameters are `setup.params`.
    pub iter: Option<[i64; 2]>,
    /// Whether a HOM run computes the inclination flip tests IFS and IFU (SPEC §8b-3). The key
    /// `inclination_flips` sets it and it is off when the key is missing.
    pub inclination_flips: bool,
    /// The characteristic-root count of a delay-equation run (SPEC 8s), `Some` exactly when
    /// `kind` is `DdeEp`. It sits here and not in `Kind`, which stays `Copy + Eq`.
    pub roots: Option<RootOptions>,
    /// The frequency of the start of a delay Hopf run, `Some` exactly when `kind` is `DdeHopf`.
    pub omega: Option<f64>,
    /// Whether a delay Hopf run computes `l1` and labels `GH`. Off when the key is missing.
    pub lyapunov: bool,
    /// Whether a delay Hopf run computes the coefficients at its `ZH` and `HH` specials
    /// (SPEC 8s, slice 3). Off when the key is missing.
    pub coefficients: bool,
    /// The size of the first guess of a delay cycle run, `Some` exactly when `kind` is
    /// `DdeLc`. The key `eps` has no default (SPEC 8s, slice 4).
    pub eps: Option<f64>,
    /// The Floquet options of a delay cycle run, `Some` when the key `floquet` is there. The
    /// count is also in `Kind::DdeLc`.
    pub floquet: Option<DdeFloquetOptions>,
    /// Whether a delay cycle run computes the BPC test and labels `BPC` (SPEC 8s, slice 5).
    /// Off when the key is missing.
    pub bpc: bool,
    /// The direction of the branch that a delay cycle switch follows, `+1` along the tangent
    /// and `-1` against it. `Some` exactly when `switch` is there on a delay cycle run, and it
    /// has no default.
    pub switch_direction: Option<i32>,
    /// The k of a run on the k-th iterate `F^k` of a map (SPEC 8y), from the key `iterate`.
    /// 1 when the key is missing, which every run that is not a map EP or curve run keeps.
    pub iterate: usize,
    /// The number of aux values an IVP or ITER row carries after the state: the model's aux
    /// count when the key `aux` is true, 0 when it is false or missing and for every other
    /// run (round E, SPEC 10).
    pub n_aux: usize,
    /// Whether a map EP run starts at a PD point of `F^{iterate/2}` (`"start":"pd"`, SPEC 8y).
    pub pd_start: bool,
    /// The tolerance of the `thin` key of an IVP run (SPEC 8af-2), `None` when it keeps
    /// every row.
    pub thin: Option<f64>,
    /// The split rule of the thinning, from the key `thin_rule` (SPEC 8af-2): 1 is the rule of
    /// 1.0.0 and 2 the rule of 1.0.1. 2 when the key is missing. It needs the key `thin`.
    pub thin_rule: ThinRule,
}

impl Problem {
    /// The engine's run kind, with the start taken from `setup` as it is now.
    pub fn run_kind(&self) -> RunKind {
        let curve = |free: [usize; 2]| {
            CurveSetup::new(free, self.setup.params.clone(), self.setup.u0.clone())
        };
        let point = |free: [usize; 2], mesh: &Vec<f64>| {
            let (orbit, period) = self.orbit_period();
            let (ntst, ncol) = self.kind.mesh_size().unwrap_or((0, 0));
            CycleCurveStart {
                free,
                params: self.setup.params.clone(),
                orbit,
                period,
                mesh: mesh.clone(),
                ntst,
                ncol,
            }
        };
        match (self.kind, self.curve_free, &self.cycle) {
            (Kind::Ivp, ..) if let Some((tspan, opts)) = &self.ivp => RunKind::Ivp {
                tspan: *tspan,
                opts: opts.clone(),
                n_aux: self.n_aux,
                thin: self.thin,
                thin_rule: self.thin_rule,
            },
            (Kind::Iter, ..) if let Some(n) = self.iter => RunKind::Iter {
                n,
                n_aux: self.n_aux,
            },
            (Kind::Lp, Some(free), _) => RunKind::LpCurve(curve(free)),
            (Kind::Hopf, Some(free), _) => RunKind::HopfCurve(curve(free)),
            (Kind::MapLp, Some(free), _) => RunKind::MapLpCurve(curve(free)),
            (Kind::MapPd, Some(free), _) => RunKind::MapPdCurve(curve(free)),
            (Kind::MapNs, Some(free), _) => RunKind::MapNsCurve(curve(free)),
            (Kind::Lc { ntst, ncol }, _, Some(from)) => {
                RunKind::Cycle(self.cycle_start(ntst, ncol, from))
            }
            (Kind::Lpc { .. }, Some(free), Some(CycleFrom::Point { mesh })) => {
                RunKind::LpcCurve(point(free, mesh))
            }
            (Kind::Pd { .. }, Some(free), Some(CycleFrom::Point { mesh })) => {
                RunKind::PdCurve(point(free, mesh))
            }
            (Kind::Ns { .. }, Some(free), Some(CycleFrom::Point { mesh })) => {
                RunKind::NsCurve(point(free, mesh))
            }
            (Kind::Hom { ntst, ncol }, Some(free), Some(from)) => {
                let (orbit, period) = self.orbit_period();
                let (kind, mesh) = match from {
                    CycleFrom::Point { mesh } => (HomStartKind::Cycle, Some(mesh.clone())),
                    // The parser gives a HOM run only `Orbit` or `Point` starts.
                    _ => (HomStartKind::Orbit, None),
                };
                RunKind::HomCurve(HomStart {
                    kind,
                    free,
                    params: self.setup.params.clone(),
                    orbit,
                    period,
                    mesh,
                    ntst,
                    ncol,
                    inclination_flips: self.inclination_flips,
                })
            }
            (Kind::DdeEp, ..) if let Some(roots) = self.roots => RunKind::DdeEq(roots),
            (Kind::DdeLc { ntst, ncol, .. }, ..)
                if let (Some(omega), Some(eps)) = (self.omega, self.eps) =>
            {
                RunKind::DdeCycle {
                    free: self.setup.free,
                    omega,
                    eps,
                    ntst,
                    ncol,
                    floquet: self.floquet.clone(),
                    adapt: (self.opts.mesh_adapt > 0).then_some(DdeMeshAdapt {
                        every: self.opts.mesh_adapt,
                    }),
                    bpc: self.bpc,
                    switch_direction: self.switch_direction,
                }
            }
            (Kind::DdeHopf, Some(free), _) if let Some(omega) = self.omega => RunKind::DdeHopf {
                free,
                omega,
                extras: DdeHopfExtras {
                    lyapunov: self.lyapunov,
                    hh: self.roots,
                    coefficients: self.coefficients,
                },
            },
            _ => RunKind::Ep,
        }
    }

    /// `setup.u0` as an orbit followed by its period. An empty state gives a NaN period,
    /// which the engine rejects.
    fn orbit_period(&self) -> (Vec<f64>, f64) {
        match self.setup.u0.split_last() {
            Some((t, orbit)) => (orbit.to_vec(), *t),
            None => (Vec::new(), f64::NAN),
        }
    }

    fn cycle_start(&self, ntst: usize, ncol: usize, from: &CycleFrom) -> CycleStart {
        let free = self.setup.free;
        let params = self.setup.params.clone();
        let (orbit, period) = self.orbit_period();
        match from {
            CycleFrom::Hopf => CycleStart::Hopf(HopfStart {
                free,
                params,
                u0: self.setup.u0.clone(),
                ntst,
                ncol,
            }),
            CycleFrom::Orbit => {
                CycleStart::Orbit(CycleSetup::new(free, params, ntst, ncol, orbit, period))
            }
            // The parser gives an LC run no `Point` start; it reads as a PD start.
            CycleFrom::Pd { mesh } | CycleFrom::Point { mesh } => CycleStart::Pd(PdStart {
                free,
                params,
                orbit,
                period,
                mesh: mesh.clone(),
                ntst,
                ncol,
            }),
        }
    }

    /// Checks that a start state of `got` values fits the run: `n` values, except for an
    /// LC or HOM run from an orbit, an LC run from a PD point, a curve of cycles and a HOM
    /// curve from a cycle, where it is the orbit at the base points of its mesh followed by
    /// the period.
    pub fn check_u0_len(&self, n: usize, got: usize) -> Result<(), String> {
        let want = match (self.kind, &self.cycle) {
            (Kind::Lc { ntst, ncol } | Kind::Hom { ntst, ncol }, Some(CycleFrom::Orbit)) => {
                n * (ntst * ncol + 1) + 1
            }
            (_, Some(CycleFrom::Pd { mesh } | CycleFrom::Point { mesh })) => {
                // got = n (N m + 1) + 1, with N from the mesh and m in NCOL_RANGE.
                let old = mesh.len() - 1;
                let fits = n > 0 && got > 0 && (got - 1).is_multiple_of(n) && {
                    let k = (got - 1) / n;
                    k > 1 && (k - 1).is_multiple_of(old) && NCOL_RANGE.contains(&((k - 1) / old))
                };
                return if fits {
                    Ok(())
                } else {
                    Err(format!(
                        "u0: expected n (N m + 1) + 1 values with n = {n}, N = {old} from mesh \
                         and m from {} to {}, got {got}",
                        NCOL_RANGE.start(),
                        NCOL_RANGE.end()
                    ))
                };
            }
            _ => n,
        };
        if got == want {
            Ok(())
        } else {
            Err(format!("u0: expected {want} values, got {got}"))
        }
    }

    /// The run to start, with the start taken from `setup` as it is now.
    pub fn into_spec(self, source: ModelSource, evaluator: Evaluator) -> RunSpec {
        let kind = self.run_kind();
        match kind {
            RunKind::Ep => {
                let mut spec = RunSpec::from_source(source, evaluator, self.setup, self.opts);
                spec.switch_at = self.switch;
                spec.iterate = self.iterate;
                spec.pd_start = self.pd_start;
                spec
            }
            RunKind::DdeCycle { .. } => {
                // The special point to switch at stays in `switch_at`, as on an EP run.
                let mut spec = RunSpec::from_source(source, evaluator, self.setup, self.opts);
                spec.kind = kind;
                spec.switch_at = self.switch;
                spec
            }
            RunKind::Ivp { .. }
            | RunKind::Iter { .. }
            | RunKind::DdeEq(_)
            | RunKind::DdeHopf { .. } => {
                let mut spec = RunSpec::from_source(source, evaluator, self.setup, self.opts);
                spec.kind = kind;
                spec
            }
            curve => {
                let mut spec = RunSpec::curve_from_source(source, evaluator, curve, self.opts);
                spec.iterate = self.iterate;
                spec
            }
        }
    }
}

/// Who is reading the problem.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// The command line: `u0` and `params` may appear in the JSON.
    Cli,
    /// The C ABI: `u0` and `params` are passed as buffers, so the JSON must not have them.
    /// `setup.u0` and `setup.params` hold the model defaults until the caller overwrites them.
    Abi,
}

/// A number that is finite.
fn number(v: &Value, path: &str) -> Result<f64, String> {
    match v.as_f64() {
        Some(x) if x.is_finite() => Ok(x),
        _ => Err(format!("{path}: expected a number")),
    }
}

fn positive(v: &Value, path: &str) -> Result<f64, String> {
    let x = number(v, path)?;
    if x > 0.0 {
        Ok(x)
    } else {
        Err(format!("{path}: must be greater than 0"))
    }
}

/// A whole number of at least 1. `1e5` and `100000.0` are whole numbers too.
fn count(v: &Value, path: &str) -> Result<usize, String> {
    let whole = v.as_u64().or_else(|| {
        // 2^64. Below it a whole f64 converts to u64 exactly.
        let limit = 18_446_744_073_709_551_616.0;
        v.as_f64()
            .filter(|x| x.fract() == 0.0 && *x >= 0.0 && *x < limit)
            .map(|x| x as u64)
    });
    match whole.and_then(|n| usize::try_from(n).ok()) {
        Some(n) if n >= 1 => Ok(n),
        _ => Err(format!("{path}: expected an integer of at least 1")),
    }
}

/// The most iterates of `F` in one evaluation of `F^k` (SPEC 8y). It has no source: it
/// bounds the work of one evaluation.
pub const MAX_ITERATE: u64 = 1_000_000;

/// The `"start"` refusal on a map run that is not an EP run (SPEC 8y).
const MAP_START_REFUSAL: &str = "start: only an EP run of a map takes this key";

/// The key `iterate` of `obj` (SPEC 8y): a whole number from 1 to [`MAX_ITERATE`], 1 when the
/// key is missing. Only an integer token is read, so `2.0` is refused.
pub fn parse_iterate(obj: &Map<String, Value>) -> Result<usize, String> {
    match obj.get("iterate") {
        None => Ok(1),
        Some(v) => match v.as_u64() {
            Some(k) if (1..=MAX_ITERATE).contains(&k) => Ok(k as usize),
            _ => Err(format!(
                "iterate: expected a whole number from 1 to {MAX_ITERATE}"
            )),
        },
    }
}

fn object<'a>(v: &'a Value, path: &str) -> Result<&'a Map<String, Value>, String> {
    v.as_object()
        .ok_or_else(|| format!("{path}: expected an object"))
}

/// Errors on the first key of `map` that is not in `allowed`.
fn only_keys(map: &Map<String, Value>, allowed: &[&str], path: &str) -> Result<(), String> {
    for k in map.keys() {
        if !allowed.contains(&k.as_str()) {
            let at = if path.is_empty() {
                k.clone()
            } else {
                format!("{path}.{k}")
            };
            return Err(format!("{at}: unknown key"));
        }
    }
    Ok(())
}

/// Position of the parameter `name` (names match without regard to case).
fn param_index(ir: &IrModel, name: &str) -> Option<usize> {
    let key = name.to_lowercase();
    // The hidden delay slots of a delay model come after the user parameters and are not names.
    ir.param_names[..ir.n_user_params]
        .iter()
        .position(|p| p.to_lowercase() == key)
}

/// The message `msg`, which ends with `parameter "name"` for a name that is not a parameter,
/// with what the model declares that name as. A name the model does not have, and any other
/// message, is left as it was.
pub fn with_name_kind(mut msg: String, symbols: &[Symbol]) -> String {
    let name = msg
        .strip_suffix('"')
        .and_then(|m| m.rsplit_once("parameter \""))
        .map(|(_, name)| name.to_lowercase());
    let Some(s) = name.and_then(|n| symbols.iter().find(|s| s.name.text.to_lowercase() == n))
    else {
        return msg;
    };
    let what = match s.kind {
        SymbolKind::Parameter => return msg,
        SymbolKind::State(_) => "a state: its value is what a run computes",
        SymbolKind::Number => "a number, which is fixed when the model loads: declare it with par",
        SymbolKind::Derived => "a derived parameter: free or set a parameter it is computed from",
        SymbolKind::Fixed => "a fixed quantity: free or set a parameter that its formula uses",
        SymbolKind::Aux => "an aux quantity, which is output only",
        SymbolKind::Function { .. } => "a function",
        SymbolKind::Table => "a table",
        SymbolKind::Wiener => "a Wiener variable",
    };
    msg.push_str(&format!("; {} is {what}", s.name.text));
    msg
}

/// A label followed by a 1-based ordinal, for example `BP1`: the form that
/// `pc_engine::special_index` reads.
pub fn check_switch(name: &str) -> bool {
    match name.find(|c: char| c.is_ascii_digit()) {
        Some(cut) if cut > 0 => {
            let digits = &name[cut..];
            digits.bytes().all(|b| b.is_ascii_digit())
                && digits.parse::<usize>().is_ok_and(|n| n >= 1)
        }
        _ => false,
    }
}

/// Most repeated keys that get a warning of their own; the rest are counted.
const MAX_KEY_LINES: usize = 10;

/// One warning for each key that one object of the JSON `text` holds more than once, at most
/// [`MAX_KEY_LINES`] of them and one more with the count of the others. JSON readers keep the
/// last value, and the run uses it. `text` has already been read as JSON, so only its strings
/// and brackets need to be followed. `pc-cli` has its own copy, which names the file.
pub fn repeated_key_warnings(text: &str) -> Vec<String> {
    let bytes = text.as_bytes();
    let mut found = Vec::new();
    let mut named = HashSet::new();
    // The keys of each open object; an array has none.
    let mut open: Vec<Option<HashSet<String>>> = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'{' => open.push(Some(HashSet::new())),
            b'[' => open.push(None),
            b'}' | b']' => {
                open.pop();
            }
            b'"' => {
                let start = i;
                i += 1;
                while i < bytes.len() && bytes[i] != b'"' {
                    i += if bytes[i] == b'\\' { 2 } else { 1 };
                }
                // A string that a colon follows is a key.
                let next = bytes.iter().skip(i + 1).find(|b| !b.is_ascii_whitespace());
                if next == Some(&b':')
                    && let Some(Some(keys)) = open.last_mut()
                    && let Ok(key) = serde_json::from_str::<String>(&text[start..=i])
                    && let Some(key) = keys.replace(key)
                    && named.insert(key.clone())
                {
                    found.push(key);
                }
            }
            _ => {}
        }
        i += 1;
    }
    let more = found.len().saturating_sub(MAX_KEY_LINES);
    let mut lines: Vec<String> = found
        .iter()
        .take(MAX_KEY_LINES)
        .map(|key| format!("the key \"{key}\" is given more than once; the last value is used"))
        .collect();
    if more > 0 {
        lines.push(format!(
            "{more} more keys are given more than once; the last value of each is used"
        ));
    }
    lines
}

/// One warning for each key of a delay-equation cycle run that the run of `kind`, an IVP or
/// ITER run, takes without using it.
pub fn ignored_run_keys(v: &Value, kind: Kind) -> Vec<String> {
    if !matches!(kind, Kind::Ivp | Kind::Iter) {
        return Vec::new();
    }
    ["bpc", "switch_direction"]
        .into_iter()
        .filter(|key| v.get(key).is_some())
        .map(|key| {
            format!("the key \"{key}\" is ignored: only a delay-equation cycle run takes it")
        })
        .collect()
}

/// Reads and checks a problem object against the model.
pub fn parse_problem(v: &Value, ir: &IrModel, mode: Mode) -> Result<Problem, String> {
    let top = v
        .as_object()
        .ok_or_else(|| "$: expected an object".to_string())?;
    only_keys(
        top,
        &[
            "type",
            "free",
            "u0",
            "params",
            "options",
            "switch",
            "start_is_special",
            "ntst",
            "ncol",
            "start",
            "mesh",
            "tspan",
            "inclination_flips",
            "roots",
            "omega",
            "lyapunov",
            "coefficients",
            "eps",
            "floquet",
            "bpc",
            "switch_direction",
            "iterate",
            "aux",
            "thin",
            "thin_rule",
        ],
        "",
    )?;
    // A delay model has hidden delay slots after its user parameters (SPEC 8s).
    let delay = !ir.delays.is_empty();
    let map = ir.kind == ModelKind::Map;
    let kind = match top.get("type") {
        None => return Err("type: missing".into()),
        // A map takes EP and ITER (SPEC 8v), and LP, PD and NS without a cycle key (SPEC 8w).
        // At the C ABI and in `pc-cli cont` the gate `map_type_runs` in front of the parser has
        // refused the other problems already.
        Some(Value::String(s)) if map && s == "EP" && !delay => Kind::MapEp,
        Some(Value::String(s)) if map && !delay && map_type_runs(v) && s == "LP" => Kind::MapLp,
        Some(Value::String(s)) if map && !delay && map_type_runs(v) && s == "PD" => Kind::MapPd,
        Some(Value::String(s)) if map && !delay && map_type_runs(v) && s == "NS" => Kind::MapNs,
        Some(Value::String(s)) if map && s != "ITER" => {
            return Err(format!("type: {MAP_MODEL}"));
        }
        // A delay equation takes no other run, whatever its other keys say (SPEC 8s).
        Some(Value::String(s))
            if delay && matches!(s.as_str(), "LP" | "LPC" | "PD" | "NS" | "HOM") =>
        {
            return Err(DELAY_TYPE_REFUSAL.into());
        }
        Some(Value::String(s)) if s == "EP" && delay => Kind::DdeEp,
        Some(Value::String(s)) if s == "EP" => Kind::Ep,
        Some(Value::String(s)) if s == "LP" => Kind::Lp,
        Some(Value::String(s)) if s == "H" && delay => Kind::DdeHopf,
        Some(Value::String(s)) if s == "H" => Kind::Hopf,
        Some(Value::String(s)) if s == "IVP" => return parse_ivp(top, ir, mode),
        Some(Value::String(s)) if s == "ITER" => return parse_iter(top, ir, mode),
        Some(Value::String(s)) if s == "LC" && delay => {
            cycle_size(top, ir.n(), |ntst, ncol| Kind::DdeLc {
                ntst,
                ncol,
                count: 0,
                adapt: false,
            })?
        }
        Some(Value::String(s)) if s == "LC" => {
            cycle_size(top, ir.n(), |ntst, ncol| Kind::Lc { ntst, ncol })?
        }
        Some(Value::String(s)) if s == "LPC" => {
            cycle_size(top, ir.n(), |ntst, ncol| Kind::Lpc { ntst, ncol })?
        }
        Some(Value::String(s)) if s == "PD" => {
            cycle_size(top, ir.n(), |ntst, ncol| Kind::Pd { ntst, ncol })?
        }
        Some(Value::String(s)) if s == "NS" => {
            cycle_size(top, ir.n(), |ntst, ncol| Kind::Ns { ntst, ncol })?
        }
        Some(Value::String(s)) if s == "HOM" => {
            cycle_size(top, ir.n(), |ntst, ncol| Kind::Hom { ntst, ncol })?
        }
        Some(_) => {
            return Err(
                "type: expected \"EP\", \"LP\", \"H\", \"LC\", \"LPC\", \"PD\", \
                        \"NS\", \"HOM\", \"IVP\" or \"ITER\""
                    .into(),
            );
        }
    };
    if top.contains_key("tspan") {
        return Err("tspan: only an IVP or ITER run takes this key".into());
    }
    if top.contains_key("aux") {
        return Err("aux: only an IVP or ITER run takes this key".into());
    }
    if top.contains_key("thin") {
        return Err(THIN_REFUSAL.into());
    }
    if top.contains_key("thin_rule") {
        return Err(THIN_RULE_REFUSAL.into());
    }
    let iterate = parse_iterate(top)?;
    let map_run = matches!(kind, Kind::MapEp | Kind::MapLp | Kind::MapPd | Kind::MapNs);
    if top.contains_key("iterate") && !map_run {
        // An ITER run returned above, so this is an ODE or a delay equation.
        return Err("iterate: only a map takes this key".into());
    }
    let roots = parse_roots(top, kind)?;
    let (omega, lyapunov, coefficients) = parse_hopf_keys(top, kind)?;
    let (eps, floquet) = parse_cycle_keys(top, kind)?;
    // The count of multipliers is part of the row layout, so the kind carries it.
    let kind = match (kind, &floquet) {
        (Kind::DdeLc { ntst, ncol, .. }, Some(f)) => {
            let kind = Kind::DdeLc {
                ntst,
                ncol,
                count: f.count,
                adapt: false,
            };
            if cycle_stride(kind, ir.n()).is_none() {
                return Err("floquet.count: too large".into());
            }
            kind
        }
        _ => kind,
    };
    let curve_of_cycles = matches!(kind, Kind::Lpc { .. } | Kind::Pd { .. } | Kind::Ns { .. });
    let one_free = matches!(
        kind,
        Kind::Ep | Kind::MapEp | Kind::DdeEp | Kind::Lc { .. } | Kind::DdeLc { .. }
    );
    let (free, curve_free) = match (one_free, top.get("free")) {
        (_, None) => return Err("free: missing".into()),
        (true, Some(Value::String(name))) => (
            param_index(ir, name).ok_or_else(|| format!("free: unknown parameter \"{name}\""))?,
            None,
        ),
        (true, Some(_)) => return Err("free: expected a string".into()),
        (_, Some(Value::Array(names))) if names.len() == 2 => {
            let mut at = [0; 2];
            for (i, name) in names.iter().enumerate() {
                let name = name
                    .as_str()
                    .ok_or_else(|| format!("free[{i}]: expected a string"))?;
                at[i] = param_index(ir, name)
                    .ok_or_else(|| format!("free[{i}]: unknown parameter \"{name}\""))?;
            }
            if at[0] == at[1] {
                return Err("free: the two parameters must differ".into());
            }
            (at[0], Some(at))
        }
        (_, Some(_)) => return Err("free: expected two parameter names".into()),
    };

    if mode == Mode::Abi {
        if top.contains_key("u0") {
            return Err("u0: not allowed here; pass the state as a buffer".into());
        }
        if top.contains_key("params") {
            return Err("params: not allowed here; pass the parameters as a buffer".into());
        }
    }

    let params = parse_params(top, ir)?;

    let cycle = match kind {
        Kind::Lc { .. } => Some(cycle_from(top)?),
        Kind::Hom { .. } => Some(hom_from(top)?),
        _ if curve_of_cycles => Some(point_from(top)?),
        _ => {
            if matches!(kind, Kind::DdeLc { .. }) {
                // A delay cycle run starts at a Hopf point on a uniform mesh (SPEC 8s, slice 4).
                for key in ["start", "mesh"] {
                    if top.contains_key(key) {
                        return Err(format!(
                            "{key}: a delay cycle run starts at a Hopf point on a uniform \
                             mesh and takes no {key}"
                        ));
                    }
                }
            } else {
                if let Some(key) = CYCLE_KEYS.iter().find(|k| top.contains_key(**k)) {
                    return Err(format!(
                        "{key}: only an LC, LPC, PD, NS or HOM run takes this key"
                    ));
                }
                match (kind, top.get("start")) {
                    (_, None) => {}
                    (Kind::MapEp, Some(Value::String(s))) if s == "pd" => {}
                    (Kind::MapEp, Some(_)) => {
                        return Err("start: an EP run of a map takes only \"pd\"".into());
                    }
                    (Kind::MapLp | Kind::MapPd | Kind::MapNs, Some(_)) => {
                        return Err(MAP_START_REFUSAL.into());
                    }
                    (_, Some(_)) => {
                        return Err("start: only an LC or HOM run takes this key".into());
                    }
                }
            }
            None
        }
    };
    let pd_start = kind == Kind::MapEp && top.contains_key("start");
    if pd_start && !iterate.is_multiple_of(2) {
        return Err(
            "start: a start at a PD point needs an even iterate, twice the iterate of the PD \
             point"
                .into(),
        );
    }

    let u0 = match top.get("u0") {
        // A start from an orbit has no default state.
        None if matches!(kind, Kind::Hom { .. }) && mode == Mode::Cli => {
            return Err(
                "u0: missing; a HOM curve needs the orbit and the period (or T) of its start"
                    .into(),
            );
        }
        None if matches!(cycle, Some(CycleFrom::Orbit | CycleFrom::Pd { .. }))
            && mode == Mode::Cli =>
        {
            return Err(
                "u0: missing; an LC run from an orbit or a PD point needs the orbit and the \
                 period"
                    .into(),
            );
        }
        None if curve_of_cycles && mode == Mode::Cli => {
            return Err(
                "u0: missing; a curve of cycles needs the orbit and the period of its start".into(),
            );
        }
        None if matches!(kind, Kind::DdeLc { .. }) && mode == Mode::Cli => {
            return Err(
                "u0: missing; a delay cycle run needs the equilibrium at its Hopf point".into(),
            );
        }
        None => ir.init.clone(),
        Some(v) => u0_values(v)?,
    };

    let mut opts = match top.get("options") {
        None => Options::default(),
        Some(o) => parse_options(o)?,
    };
    // A delay cycle run adapts its mesh only when `options.mesh_adapt` says so. The engine's
    // default of 3 belongs to the other cycle problems and would change slice 4 results.
    if matches!(kind, Kind::DdeLc { .. })
        && !top
            .get("options")
            .is_some_and(|o| o.get("mesh_adapt").is_some())
    {
        opts.mesh_adapt = 0;
    }
    // An adapting delay cycle run keeps its mesh in every row, so the kind carries the flag.
    let kind = match kind {
        Kind::DdeLc {
            ntst, ncol, count, ..
        } => {
            let kind = Kind::DdeLc {
                ntst,
                ncol,
                count,
                adapt: opts.mesh_adapt > 0,
            };
            if cycle_stride(kind, ir.n()).is_none() {
                return Err("ntst: ntst times ncol is too large".into());
            }
            kind
        }
        _ => kind,
    };
    let has_option = |key: &str| top.get("options").is_some_and(|o| o.get(key).is_some());
    let detect_has = |key: &str| {
        top.get("options")
            .and_then(|o| o.get("detect"))
            .and_then(Value::as_object)
            .is_some_and(|d| d.contains_key(key))
    };
    // A curve of fixed points of a map has no tests to switch on or off (SPEC 8w).
    if matches!(kind, Kind::MapLp | Kind::MapPd | Kind::MapNs) && has_option("detect") {
        return Err("options.detect: a curve of fixed points of a map takes no detect".into());
    }
    if kind == Kind::DdeEp && detect_has("h") {
        return Err(
            "options.detect.h: Hopf points come from the root count, not from detect".into(),
        );
    }
    // The PD and NS tests belong to the fixed points of a map, which have no Hopf test
    // (SPEC 8v).
    if kind == Kind::MapEp && detect_has("h") {
        return Err("options.detect.h: a map has no Hopf points; detect pd and ns".into());
    }
    if kind != Kind::MapEp
        && let Some(key) = ["pd", "ns"].into_iter().find(|k| detect_has(k))
    {
        return Err(format!(
            "options.detect.{key}: only an EP run of a map detects PD and NS"
        ));
    }
    match kind {
        Kind::Lc { .. } if has_option("detect") => {
            return Err("options.detect: an LC run always detects LPC, PD and NS".into());
        }
        Kind::Lc { .. } => {}
        _ if curve_of_cycles && has_option("detect") => {
            return Err("options.detect: a curve of cycles always runs its codim-2 tests".into());
        }
        _ if curve_of_cycles => {}
        Kind::Hom { .. } if has_option("detect") => {
            return Err("options.detect: a HOM curve always runs its codim-2 tests".into());
        }
        Kind::Hom { .. } => {}
        Kind::DdeHopf if has_option("detect") => {
            return Err(
                "options.detect: a delay Hopf run always looks for its codim-2 points \
                        and takes no detect"
                    .into(),
            );
        }
        Kind::DdeLc { .. } if has_option("detect") => {
            return Err(
                "options.detect: a delay cycle run labels LPC, PD and NS itself and takes no \
                 detect"
                    .into(),
            );
        }
        Kind::DdeLc { .. } => {}
        _ if has_option("mesh_adapt") => {
            return Err(
                "options.mesh_adapt: only an LC, LPC, PD, NS or HOM run adapts its mesh".into(),
            );
        }
        _ => {}
    }

    let switch = match top.get("switch") {
        None => None,
        Some(Value::String(s)) if check_switch(s) => Some(s.clone()),
        Some(Value::String(s)) => {
            return Err(format!(
                "switch: \"{s}\" is not a label followed by a number of at least 1, like \"BP1\""
            ));
        }
        Some(_) => return Err("switch: expected a string".into()),
    };

    let (bpc, switch_direction) = parse_switch_keys(top, kind, switch.as_deref(), &opts)?;

    let start_is_special = match top.get("start_is_special") {
        None => false,
        Some(Value::Bool(b)) => *b,
        Some(_) => return Err("start_is_special: expected true or false".into()),
    };

    let inclination_flips = match top.get("inclination_flips") {
        None => false,
        Some(Value::Bool(b)) => *b,
        Some(_) => return Err("inclination_flips: expected true or false".into()),
    };

    if top.contains_key("inclination_flips") && !matches!(kind, Kind::Hom { .. }) {
        return Err("inclination_flips: only a HOM run takes this key".into());
    }

    if !matches!(
        kind,
        Kind::Ep | Kind::MapEp | Kind::DdeEp | Kind::DdeLc { .. }
    ) {
        if switch.is_some() {
            return Err("switch: only an EP run can switch branches".into());
        }
        if top.contains_key("start_is_special") {
            return Err("start_is_special: only an EP run starts at a special point".into());
        }
    }

    if matches!(kind, Kind::DdeEp | Kind::DdeHopf | Kind::DdeLc { .. }) {
        if switch.is_some() && !matches!(kind, Kind::DdeLc { .. }) {
            return Err("switch: a delay-equation run cannot switch branches".into());
        }
        if top.contains_key("start_is_special") {
            return Err("start_is_special: a delay-equation run starts by Newton from u0".into());
        }
    }

    let mut setup = EpSetup::new(free, params, u0);
    // A start at a PD point is always a start at a special point (SPEC 8y).
    setup.start_is_special = start_is_special || pd_start;
    let problem = Problem {
        setup,
        opts,
        switch,
        kind,
        curve_free,
        cycle,
        ivp: None,
        iter: None,
        inclination_flips,
        roots,
        omega,
        lyapunov,
        coefficients,
        eps,
        floquet,
        bpc,
        switch_direction,
        iterate,
        pd_start,
        n_aux: 0,
        thin: None,
        thin_rule: ThinRule::default(),
    };
    if mode == Mode::Cli {
        problem.check_u0_len(ir.n(), problem.setup.u0.len())?;
    }
    Ok(problem)
}

/// The `roots` key of a delay-equation run (SPEC 8s), with `n` and `re_min` both given. It is
/// required for a delay `"EP"` run, optional for a delay `"H"` run (it turns the `HH` label on)
/// and an error for any other kind. `Some` exactly when the key is there.
fn parse_roots(top: &Map<String, Value>, kind: Kind) -> Result<Option<RootOptions>, String> {
    let Some(v) = top.get("roots") else {
        return if kind == Kind::DdeEp {
            Err("roots: missing; a delay-equation run needs n and re_min".into())
        } else {
            Ok(None)
        };
    };
    if !matches!(kind, Kind::DdeEp | Kind::DdeHopf) {
        return Err("roots: only a delay-equation run takes this key".into());
    }
    let map = object(v, "roots")?;
    only_keys(map, &["n", "re_min"], "roots")?;
    let n = count(map.get("n").ok_or("roots.n: missing")?, "roots.n")?;
    let re_min = number(
        map.get("re_min").ok_or("roots.re_min: missing")?,
        "roots.re_min",
    )?;
    if re_min >= 0.0 {
        return Err("roots.re_min: must be less than 0".into());
    }
    Ok(Some(RootOptions { n, re_min }))
}

/// The refusal of a type that a delay equation does not take (SPEC 8s). At the C ABI the types
/// `LP`, `LPC`, `PD`, `NS`, `HOM` and `IVP` are stopped by the delay gate before the parser
/// sees them, so this text is what `pc-cli` and a direct `parse_problem` call report.
const DELAY_TYPE_REFUSAL: &str = "type: a delay equation takes only \"EP\", \"H\" or \"LC\"";

/// The `omega`, `lyapunov` and `coefficients` keys of a delay Hopf run, and the `omega` key of a
/// delay cycle run (SPEC 8s, slices 2 to 4). `omega` is required there and has no default, and
/// it must be above the engine's floor, so a bad value is refused at the start. `lyapunov` and
/// `coefficients` are false when the key is left out and must be booleans otherwise, and only a
/// Hopf run takes them. Any other kind refuses all three.
fn parse_hopf_keys(
    top: &Map<String, Value>,
    kind: Kind,
) -> Result<(Option<f64>, bool, bool), String> {
    let cycle = matches!(kind, Kind::DdeLc { .. });
    if kind != Kind::DdeHopf {
        let keys: &[&str] = if cycle {
            &["lyapunov", "coefficients"]
        } else {
            &["omega", "lyapunov", "coefficients"]
        };
        for key in keys {
            if top.contains_key(*key) {
                return Err(format!(
                    "{key}: only a delay-equation Hopf run takes this key"
                ));
            }
        }
        if !cycle {
            return Ok((None, false, false));
        }
    }
    let what = if cycle { "cycle" } else { "Hopf" };
    let omega = number(
        top.get("omega").ok_or_else(|| {
            format!("omega: missing; a delay {what} run needs the frequency of its start")
        })?,
        "omega",
    )?;
    // The engine compares omega with the size of the matrices, so only the sign is checked here.
    if !omega.is_finite() || omega <= 0.0 {
        return Err("omega: must be finite and above 0".into());
    }
    if cycle {
        return Ok((Some(omega), false, false));
    }
    let flag = |key: &str| match top.get(key) {
        None => Ok(false),
        Some(Value::Bool(b)) => Ok(*b),
        Some(_) => Err(format!("{key}: expected true or false")),
    };
    Ok((Some(omega), flag("lyapunov")?, flag("coefficients")?))
}

/// The `eps` and `floquet` keys of a delay cycle run (SPEC 8s, slice 4). `eps` is required and
/// has no default. `floquet` is an object with the integers `nhist` and `count`, both of at
/// least 1 and both required, and no other member. The engine checks the values against the
/// model. Any other kind refuses both keys.
fn parse_cycle_keys(
    top: &Map<String, Value>,
    kind: Kind,
) -> Result<(Option<f64>, Option<DdeFloquetOptions>), String> {
    if !matches!(kind, Kind::DdeLc { .. }) {
        for key in ["eps", "floquet"] {
            if top.contains_key(key) {
                return Err(format!(
                    "{key}: only a delay-equation cycle run takes this key"
                ));
            }
        }
        return Ok((None, None));
    }
    let eps = match top.get("eps").and_then(Value::as_f64) {
        Some(x) if x.is_finite() && x > 0.0 => x,
        _ => return Err("eps: must be a number above 0".into()),
    };
    let floquet = match top.get("floquet") {
        None => None,
        Some(v) => {
            let map = object(v, "floquet")?;
            only_keys(map, &["nhist", "count"], "floquet")?;
            Some(DdeFloquetOptions {
                nhist: count(
                    map.get("nhist").ok_or("floquet.nhist: missing")?,
                    "floquet.nhist",
                )?,
                count: count(
                    map.get("count").ok_or("floquet.count: missing")?,
                    "floquet.count",
                )?,
            })
        }
    };
    Ok((Some(eps), floquet))
}

/// The `bpc` and `switch_direction` keys of a delay cycle run (SPEC 8s, slice 5). `bpc` is false
/// when the key is left out and must be a boolean otherwise. `switch_direction` is `1` or `-1`,
/// required with `switch` and refused without it, and has no default, because the two
/// directions give two different branches. A switch needs `bpc` (the label it names comes from
/// that test) and takes no mesh adaptation (the engine rejects an adapted mesh). Any other kind
/// refuses both keys.
fn parse_switch_keys(
    top: &Map<String, Value>,
    kind: Kind,
    switch: Option<&str>,
    opts: &Options,
) -> Result<(bool, Option<i32>), String> {
    if !matches!(kind, Kind::DdeLc { .. }) {
        for key in ["bpc", "switch_direction"] {
            if top.contains_key(key) {
                return Err(format!(
                    "{key}: only a delay-equation cycle run takes this key"
                ));
            }
        }
        return Ok((false, None));
    }
    let bpc = match top.get("bpc") {
        None => false,
        Some(Value::Bool(b)) => *b,
        Some(_) => return Err("bpc: expected true or false".into()),
    };
    let direction = match top.get("switch_direction") {
        None => None,
        Some(v) => match v.as_i64() {
            Some(1) => Some(1),
            Some(-1) => Some(-1),
            _ => return Err("switch_direction: expected 1 or -1".into()),
        },
    };
    match (switch, direction) {
        (None, Some(_)) => Err("switch_direction: only a run with switch takes this key".into()),
        (None, None) => Ok((bpc, None)),
        (Some(_), None) => Err(
            "switch_direction: missing; a switch needs 1 (along the tangent) or -1 (against it)"
                .into(),
        ),
        (Some(_), Some(_)) if !bpc => {
            Err("switch: a delay cycle switch needs \"bpc\": true".into())
        }
        (Some(_), Some(_)) if opts.mesh_adapt > 0 => {
            Err("switch: a delay cycle switch takes no options.mesh_adapt above 0".into())
        }
        (Some(_), Some(d)) => Ok((bpc, Some(d))),
    }
}

/// The model's parameter values with the ones that `params` sets.
fn parse_params(top: &Map<String, Value>, ir: &IrModel) -> Result<Vec<f64>, String> {
    // A delay model lists its user parameters only; the hidden slots are set by the engine.
    let mut params = ir.par_values[..ir.n_user_params].to_vec();
    if let Some(p) = top.get("params") {
        for (name, val) in object(p, "params")? {
            let path = format!("params.{name}");
            let i = param_index(ir, name)
                .ok_or_else(|| format!("{path}: unknown parameter \"{name}\""))?;
            params[i] = number(val, &path)?;
        }
    }
    Ok(params)
}

/// The numbers of a `u0` array.
fn u0_values(v: &Value) -> Result<Vec<f64>, String> {
    match v {
        Value::Array(a) => a
            .iter()
            .enumerate()
            .map(|(i, x)| number(x, &format!("u0[{i}]")))
            .collect(),
        _ => Err("u0: expected an array of numbers".into()),
    }
}

/// Refuses the keys of the runs that follow a branch, which an IVP run and an ITER run do not
/// take. `run` is "IVP" or "ITER", the run that the refusal of `free` names.
fn refuse_run_keys(top: &Map<String, Value>, run: &str) -> Result<(), String> {
    if top.contains_key("free") {
        return Err(format!("free: an {run} run has no free parameter"));
    }
    if let Some(key) = CYCLE_KEYS.iter().find(|k| top.contains_key(**k)) {
        return Err(format!(
            "{key}: only an LC, LPC, PD, NS or HOM run takes this key"
        ));
    }
    if top.contains_key("start") {
        return Err("start: only an LC or HOM run takes this key".into());
    }
    if top.contains_key("switch") {
        return Err("switch: only an EP run can switch branches".into());
    }
    if top.contains_key("start_is_special") {
        return Err("start_is_special: only an EP run starts at a special point".into());
    }
    if top.contains_key("inclination_flips") {
        return Err("inclination_flips: only a HOM run takes this key".into());
    }
    if top.contains_key("roots") {
        return Err("roots: only a delay-equation run takes this key".into());
    }
    for key in ["omega", "lyapunov", "coefficients", "eps", "floquet"] {
        if top.contains_key(key) {
            return Err(format!("{key}: only a delay-equation run takes this key"));
        }
    }
    Ok(())
}

/// The key `aux` of an IVP or ITER problem: the number of aux values each row carries after
/// the state. `true` gives every aux quantity of the model, `false` and a missing key give 0.
fn parse_aux(top: &Map<String, Value>, ir: &IrModel) -> Result<usize, String> {
    match top.get("aux") {
        None | Some(Value::Bool(false)) => Ok(0),
        Some(Value::Bool(true)) => Ok(ir.aux.len()),
        Some(_) => Err("aux: expected true or false".into()),
    }
}

/// An `IVP` problem: `tspan`, the solver options, and the start state and parameters.
fn parse_ivp(top: &Map<String, Value>, ir: &IrModel, mode: Mode) -> Result<Problem, String> {
    if !ir.delays.is_empty() {
        return Err(DELAY_TYPE_REFUSAL.into());
    }
    if top.contains_key("iterate") {
        return Err("iterate: only a map takes this key".into());
    }
    refuse_run_keys(top, "IVP")?;
    let tspan = match top.get("tspan") {
        None => return Err("tspan: missing".into()),
        Some(Value::Array(a)) if a.len() == 2 => {
            [number(&a[0], "tspan[0]")?, number(&a[1], "tspan[1]")?]
        }
        Some(_) => return Err("tspan: expected two numbers".into()),
    };
    if tspan[0] == tspan[1] {
        return Err("tspan: the two times must differ".into());
    }
    if mode == Mode::Abi {
        if top.contains_key("u0") {
            return Err("u0: not allowed here; pass the state as a buffer".into());
        }
        if top.contains_key("params") {
            return Err("params: not allowed here; pass the parameters as a buffer".into());
        }
    }
    let n_aux = parse_aux(top, ir)?;
    let params = parse_params(top, ir)?;
    let u0 = match top.get("u0") {
        None => ir.init.clone(),
        Some(v) => u0_values(v)?,
    };
    let opts = match top.get("options") {
        None => IvpOptions::default(),
        Some(o) => parse_ivp_options(o)?,
    };
    let thin = match top.get("thin") {
        None => None,
        Some(v) => Some(parse_thin(v)?),
    };
    let thin_rule = parse_thin_rule(top, thin.is_some())?;
    let problem = Problem {
        setup: EpSetup::new(0, params, u0),
        opts: Options::default(),
        switch: None,
        kind: Kind::Ivp,
        curve_free: None,
        cycle: None,
        ivp: Some((tspan, opts)),
        iter: None,
        inclination_flips: false,
        roots: None,
        omega: None,
        lyapunov: false,
        coefficients: false,
        eps: None,
        floquet: None,
        bpc: false,
        switch_direction: None,
        iterate: 1,
        pd_start: false,
        n_aux,
        thin,
        thin_rule,
    };
    if mode == Mode::Cli {
        problem.check_u0_len(ir.n(), problem.setup.u0.len())?;
    }
    Ok(problem)
}

/// The refusal of the `thin` key on every run but IVP (SPEC 8af-2).
const THIN_REFUSAL: &str = "thin: only an IVP run takes this key";

/// The refusal of the key `thin_rule` on every run but IVP (SPEC 8af-2).
const THIN_RULE_REFUSAL: &str = "thin_rule: only an IVP run takes this key";

/// The key `thin` of an IVP run: a finite number with 0 < tol < 1 (SPEC 8af-2).
fn parse_thin(v: &Value) -> Result<f64, String> {
    match v.as_f64() {
        Some(x) if x.is_finite() && x > 0.0 && x < 1.0 => Ok(x),
        _ => Err("thin: expected a number greater than 0 and less than 1".into()),
    }
}

/// The key `thin_rule` of an IVP run (SPEC 8af-2): the integer 1 (the split rule of 1.0.0) or 2
/// (the rule of 1.0.1). Missing is 2. It needs the key `thin`, since it changes nothing without it.
fn parse_thin_rule(top: &Map<String, Value>, thinned: bool) -> Result<ThinRule, String> {
    let Some(v) = top.get("thin_rule") else {
        return Ok(ThinRule::default());
    };
    if !thinned {
        return Err("thin_rule: needs the key thin".into());
    }
    match v.as_i64() {
        Some(1) => Ok(ThinRule::WorstRow),
        Some(2) => Ok(ThinRule::MiddleHalf),
        _ => Err("thin_rule: expected the integer 1 or 2".into()),
    }
}

/// The options of an IVP run: `rtol`, `atol`, `max_steps` and `hmax`. Missing ones keep
/// the defaults of `IvpOptions`.
fn parse_ivp_options(v: &Value) -> Result<IvpOptions, String> {
    let map = object(v, "options")?;
    only_keys(map, &["rtol", "atol", "max_steps", "hmax"], "options")?;
    let mut opts = IvpOptions::default();
    if let Some(x) = map.get("rtol") {
        opts.rtol = positive(x, "options.rtol")?;
    }
    if let Some(x) = map.get("atol") {
        opts.atol = positive(x, "options.atol")?;
    }
    if let Some(x) = map.get("max_steps") {
        opts.max_steps = count(x, "options.max_steps")?;
    }
    if let Some(x) = map.get("hmax") {
        opts.hmax = positive(x, "options.hmax")?;
    }
    Ok(opts)
}

/// The most iterates in one ITER run (SPEC 8u).
const MAX_ITERATES: i64 = 1_000_000;

/// An `ITER` problem: `tspan` as the first and last iterate, and the start state and
/// parameters. A map has no solver options (SPEC 8u).
fn parse_iter(top: &Map<String, Value>, ir: &IrModel, mode: Mode) -> Result<Problem, String> {
    if !ir.delays.is_empty() {
        return Err(DELAY_TYPE_REFUSAL.into());
    }
    if ir.kind != ModelKind::Map {
        return Err("type ITER: the model is not a map; integrate an ODE with type IVP".into());
    }
    if top.contains_key("iterate") {
        return Err("iterate: only an EP, LP, PD or NS run of a map takes this key".into());
    }
    if top.contains_key("start") {
        return Err(MAP_START_REFUSAL.into());
    }
    if top.contains_key("thin") {
        return Err(THIN_REFUSAL.into());
    }
    if top.contains_key("thin_rule") {
        return Err(THIN_RULE_REFUSAL.into());
    }
    refuse_run_keys(top, "ITER")?;
    if top.contains_key("options") {
        return Err(
            "options: not allowed for type ITER; a map has no tolerances or step limits".into(),
        );
    }
    let n = match top.get("tspan") {
        None => return Err("tspan: missing".into()),
        Some(Value::Array(a)) if a.len() == 2 => {
            match (iterate_number(&a[0]), iterate_number(&a[1])) {
                (Some(n0), Some(n1)) => [n0, n1],
                _ => return Err(TSPAN_ITER.into()),
            }
        }
        Some(_) => return Err(TSPAN_ITER.into()),
    };
    if n[1] <= n[0] {
        return Err("tspan: the second iterate must be greater than the first".into());
    }
    // iterate_number keeps both ends within 2^53, so the difference does not overflow.
    let count = n[1] - n[0];
    if count > MAX_ITERATES {
        return Err(format!(
            "tspan: at most {MAX_ITERATES} iterates in one run, got {count}; split the run \
             into shorter ones"
        ));
    }
    if mode == Mode::Abi {
        if top.contains_key("u0") {
            return Err("u0: not allowed here; pass the state as a buffer".into());
        }
        if top.contains_key("params") {
            return Err("params: not allowed here; pass the parameters as a buffer".into());
        }
    }
    let n_aux = parse_aux(top, ir)?;
    let params = parse_params(top, ir)?;
    let u0 = match top.get("u0") {
        None => ir.init.clone(),
        Some(v) => u0_values(v)?,
    };
    let problem = Problem {
        setup: EpSetup::new(0, params, u0),
        opts: Options::default(),
        switch: None,
        kind: Kind::Iter,
        curve_free: None,
        cycle: None,
        ivp: None,
        iter: Some(n),
        inclination_flips: false,
        roots: None,
        omega: None,
        lyapunov: false,
        coefficients: false,
        eps: None,
        floquet: None,
        bpc: false,
        switch_direction: None,
        iterate: 1,
        pd_start: false,
        n_aux,
        thin: None,
        thin_rule: ThinRule::default(),
    };
    if mode == Mode::Cli {
        problem.check_u0_len(ir.n(), problem.setup.u0.len())?;
    }
    Ok(problem)
}

const TSPAN_ITER: &str = "tspan: expected two integers of magnitude at most 2^53";

/// An iterate number: a JSON integer, or a number with an integer value, of magnitude at most
/// 2^53. An integer token is read exactly, so 2^53 + 1 is refused and not rounded to 2^53.
fn iterate_number(v: &Value) -> Option<i64> {
    const LIMIT: i64 = 1 << 53;
    let k = match v.as_i64() {
        Some(k) => k,
        None => {
            let x = v.as_f64()?;
            if x.fract() != 0.0 || x.abs() > LIMIT as f64 {
                return None;
            }
            x as i64
        }
    };
    (-LIMIT..=LIMIT).contains(&k).then_some(k)
}

/// Reads `ntst` and `ncol` of a problem of cycles and makes its kind with `make`.
fn cycle_size(
    top: &Map<String, Value>,
    n: usize,
    make: fn(usize, usize) -> Kind,
) -> Result<Kind, String> {
    let ntst = count(top.get("ntst").ok_or("ntst: missing")?, "ntst")?;
    let ncol = match top.get("ncol").ok_or("ncol: missing")?.as_u64() {
        Some(m) if usize::try_from(m).is_ok_and(|m| NCOL_RANGE.contains(&m)) => m as usize,
        _ => {
            return Err(format!(
                "ncol: expected an integer from {} to {}",
                NCOL_RANGE.start(),
                NCOL_RANGE.end()
            ));
        }
    };
    if n == 0 {
        return Err("type: a run of cycles needs at least one state variable".into());
    }
    let kind = make(ntst, ncol);
    if cycle_stride(kind, n).is_none() {
        return Err("ntst: ntst times ncol is too large".into());
    }
    Ok(kind)
}

/// Reads `start` and `mesh` of an LC problem.
fn cycle_from(top: &Map<String, Value>) -> Result<CycleFrom, String> {
    let from = match top.get("start") {
        None => return Err("start: missing".into()),
        Some(Value::String(s)) if s == "hopf" => CycleFrom::Hopf,
        Some(Value::String(s)) if s == "orbit" => CycleFrom::Orbit,
        Some(Value::String(s)) if s == "pd" => {
            let v = top
                .get("mesh")
                .ok_or("mesh: missing; a start from a PD point needs the mesh of its orbit")?;
            CycleFrom::Pd {
                mesh: parse_mesh(v)?,
            }
        }
        Some(_) => return Err("start: expected \"hopf\", \"orbit\" or \"pd\"".into()),
    };
    if !matches!(from, CycleFrom::Pd { .. }) && top.contains_key("mesh") {
        return Err("mesh: only a start from a PD point takes a mesh".into());
    }
    Ok(from)
}

/// Reads `mesh` of an LPC, PD or NS problem, whose start is a special point of an LC run.
fn point_from(top: &Map<String, Value>) -> Result<CycleFrom, String> {
    if top.contains_key("start") {
        return Err("start: only an LC or HOM run takes this key".into());
    }
    let v = top
        .get("mesh")
        .ok_or("mesh: missing; a curve of cycles needs the mesh of the orbit at its start")?;
    Ok(CycleFrom::Point {
        mesh: parse_mesh(v)?,
    })
}

/// Reads `start` and `mesh` of a HOM problem. The start has no default: `"orbit"` is an
/// orbit on the uniform mesh and takes no `mesh`, `"cycle"` is a long-period point of an
/// LC run and needs the mesh of its orbit.
fn hom_from(top: &Map<String, Value>) -> Result<CycleFrom, String> {
    match top.get("start") {
        None => Err("start: missing; a HOM run starts from \"orbit\" or \"cycle\"".into()),
        Some(Value::String(s)) if s == "orbit" => {
            if top.contains_key("mesh") {
                return Err("mesh: a HOM start from an orbit uses the uniform mesh".into());
            }
            Ok(CycleFrom::Orbit)
        }
        Some(Value::String(s)) if s == "cycle" => {
            let v = top
                .get("mesh")
                .ok_or("mesh: missing; a HOM start from a cycle needs the mesh of its orbit")?;
            Ok(CycleFrom::Point {
                mesh: parse_mesh(v)?,
            })
        }
        Some(_) => Err("start: expected \"orbit\" or \"cycle\"".into()),
    }
}

/// A mesh: at least two numbers that rise strictly from exactly 0 to exactly 1.
fn parse_mesh(v: &Value) -> Result<Vec<f64>, String> {
    let a = v
        .as_array()
        .filter(|a| a.len() >= 2)
        .ok_or("mesh: expected an array of at least 2 numbers")?;
    let mesh = a
        .iter()
        .enumerate()
        .map(|(i, x)| number(x, &format!("mesh[{i}]")))
        .collect::<Result<Vec<f64>, String>>()?;
    if mesh[0] != 0.0 || mesh[mesh.len() - 1] != 1.0 {
        return Err("mesh: must run from 0 to 1".into());
    }
    if mesh.windows(2).any(|w| w[0] >= w[1]) {
        return Err("mesh: must rise strictly".into());
    }
    Ok(mesh)
}

/// Reads the `options` object.
pub fn parse_options(v: &Value) -> Result<Options, String> {
    let map = object(v, "options")?;
    only_keys(
        map,
        &[
            "h0",
            "hmin",
            "hmax",
            "max_steps",
            "tol_x",
            "tol_f",
            "max_newton",
            "direction",
            "bounds",
            "detect",
            "mesh_adapt",
        ],
        "options",
    )?;
    let mut o = Options::default();
    for (key, val) in map {
        let path = format!("options.{key}");
        match key.as_str() {
            "h0" => {
                o.h0 = positive(val, &path)?;
                o.h0_given = true;
            }
            "hmin" => o.hmin = positive(val, &path)?,
            "hmax" => o.hmax = positive(val, &path)?,
            "tol_x" => o.tol_x = positive(val, &path)?,
            "tol_f" => o.tol_f = positive(val, &path)?,
            "max_steps" => o.max_steps = count(val, &path)?,
            "max_newton" => {
                o.max_newton = count(val, &path)?;
                // A caller that sets the cap sets it for the start solve too.
                o.start_newton = Some(o.max_newton);
            }
            "mesh_adapt" => {
                o.mesh_adapt = val
                    .as_u64()
                    .and_then(|k| usize::try_from(k).ok())
                    .ok_or_else(|| format!("{path}: expected an integer of at least 0"))?
            }
            "direction" => {
                let d = number(val, &path)?;
                if d == 0.0 {
                    return Err(format!("{path}: must not be 0"));
                }
                o.direction = d.signum();
            }
            "bounds" => {
                let a = val
                    .as_array()
                    .filter(|a| a.len() == 2)
                    .ok_or_else(|| format!("{path}: expected [lo, hi]"))?;
                let lo = number(&a[0], &format!("{path}[0]"))?;
                let hi = number(&a[1], &format!("{path}[1]"))?;
                if lo >= hi {
                    return Err(format!("{path}: lo must be less than hi"));
                }
                o.bounds = (lo, hi);
            }
            "detect" => {
                let d = object(val, &path)?;
                only_keys(d, &["lp", "bp", "h", "pd", "ns"], &path)?;
                for (k, flag) in d {
                    let p = format!("{path}.{k}");
                    let b = flag
                        .as_bool()
                        .ok_or_else(|| format!("{p}: expected true or false"))?;
                    match k.as_str() {
                        "lp" => o.detect_lp = b,
                        "bp" => o.detect_bp = b,
                        "pd" => o.detect_pd = b,
                        "ns" => o.detect_ns = b,
                        _ => o.detect_h = b,
                    }
                }
            }
            // `only_keys` has rejected every other key.
            _ => {}
        }
    }
    Ok(o)
}

#[cfg(test)]
mod tests {
    use super::*;
    use pc_ode::{MapLoader, SourceMap, load};
    use serde_json::json;

    /// Two states, one parameter, nonzero initial values.
    fn model() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", "x'=a-x\ny'=x-y\npar a=2\ninit x=0.5,y=1.5\ndone\n");
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower(&loaded.expanded, &loaded.info).expect("the test model lowers")
    }

    fn base() -> Value {
        json!({"type": "EP", "free": "a"})
    }

    fn with(key: &str, v: Value) -> Value {
        let mut b = base();
        b[key] = v;
        b
    }

    /// Two parameters, for curves.
    fn model2() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add(
            "t.ode",
            "x'=a-x\ny'=b*x-y\npar a=2,b=3\ninit x=0.5,y=1.5\ndone\n",
        );
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower(&loaded.expanded, &loaded.info).expect("the test model lowers")
    }

    #[test]
    fn curve_types_take_two_names_and_build_a_curve_run() {
        let ir = model2();
        for (ty, kind) in [("LP", Kind::Lp), ("H", Kind::Hopf)] {
            let v = json!({"type": ty, "free": ["B", "a"]});
            let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
            assert_eq!(p.kind, kind);
            assert_eq!(p.curve_free, Some([1, 0]));
            let run = p.run_kind();
            let (RunKind::LpCurve(cs) | RunKind::HopfCurve(cs)) = run else {
                panic!("expected a curve kind");
            };
            assert_eq!(cs.free, [1, 0]);
            assert_eq!(cs.u0, ir.init);
            assert_eq!(cs.params, ir.par_values);
        }
        let p = parse_problem(&json!({"type": "EP", "free": "a"}), &ir, Mode::Abi).unwrap();
        assert_eq!(p.kind, Kind::Ep);
        assert_eq!(p.curve_free, None);
        assert!(matches!(p.run_kind(), RunKind::Ep));
    }

    #[test]
    fn curve_types_check_free_switch_and_start_is_special() {
        let ir = model2();
        let cases = [
            (
                json!({"type": "LP", "free": "a"}),
                "free: expected two parameter names",
            ),
            (
                json!({"type": "LP", "free": ["a"]}),
                "free: expected two parameter names",
            ),
            (
                json!({"type": "LP", "free": ["a", 1]}),
                "free[1]: expected a string",
            ),
            (
                json!({"type": "LP", "free": ["a", "A"]}),
                "free: the two parameters must differ",
            ),
            (
                json!({"type": "H", "free": ["a", "zz"]}),
                "free[1]: unknown parameter \"zz\"",
            ),
            (
                json!({"type": "EP", "free": ["a", "b"]}),
                "free: expected a string",
            ),
            (
                json!({"type": "LP", "free": ["a", "b"], "switch": "BP1"}),
                "switch: only an EP run can switch branches",
            ),
            (
                json!({"type": "H", "free": ["a", "b"], "start_is_special": true}),
                "start_is_special: only an EP run starts at a special point",
            ),
            (
                json!({"type": "BP", "free": "a"}),
                "type: expected \"EP\", \"LP\", \"H\", \"LC\", \"LPC\", \"PD\", \"NS\", \"HOM\", \"IVP\" or \"ITER\"",
            ),
        ];
        for (v, msg) in cases {
            assert_eq!(parse_problem(&v, &ir, Mode::Abi).unwrap_err(), msg, "{v}");
        }
    }

    #[test]
    fn switch_names() {
        for ok in ["BP1", "H12", "LP3"] {
            assert!(check_switch(ok), "{ok}");
        }
        for bad in ["BP", "1", "BP0", "BP1x", "", "B1P2"] {
            assert!(!check_switch(bad), "{bad}");
        }
    }

    #[test]
    fn abi_rejects_u0_and_params() {
        let ir = model();
        let e = parse_problem(&with("u0", json!([1.0, 2.0])), &ir, Mode::Abi).unwrap_err();
        assert_eq!(e, "u0: not allowed here; pass the state as a buffer");
        let e = parse_problem(&with("params", json!({"a": 1.0})), &ir, Mode::Abi).unwrap_err();
        assert_eq!(
            e,
            "params: not allowed here; pass the parameters as a buffer"
        );
    }

    #[test]
    fn abi_defaults_match_cli_defaults() {
        let ir = model();
        let cli = parse_problem(&base(), &ir, Mode::Cli).unwrap();
        let abi = parse_problem(&base(), &ir, Mode::Abi).unwrap();
        assert_eq!(abi.setup.u0, cli.setup.u0);
        assert_eq!(abi.setup.params, cli.setup.params);
        assert_eq!(abi.setup.u0, ir.init);
        assert_eq!(abi.setup.params, ir.par_values);
    }

    #[test]
    fn cli_accepts_u0_and_params() {
        let ir = model();
        let mut v = with("u0", json!([3.0, 4.0]));
        v["params"] = json!({"a": 7.0});
        let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
        assert_eq!(p.setup.u0, vec![3.0, 4.0]);
        assert_eq!(p.setup.params, vec![7.0]);
    }

    #[test]
    fn start_is_special_is_a_bool() {
        let ir = model();
        for mode in [Mode::Cli, Mode::Abi] {
            let p = parse_problem(&base(), &ir, mode).unwrap();
            assert!(!p.setup.start_is_special);
            let p = parse_problem(&with("start_is_special", json!(true)), &ir, mode).unwrap();
            assert!(p.setup.start_is_special);
            let p = parse_problem(&with("start_is_special", json!(false)), &ir, mode).unwrap();
            assert!(!p.setup.start_is_special);
            let e = parse_problem(&with("start_is_special", json!("yes")), &ir, mode).unwrap_err();
            assert_eq!(e, "start_is_special: expected true or false");
        }
    }

    /// Doubles that MATLAB writes with `%.17g` must read back bit for bit.
    #[test]
    fn options_numbers_round_trip_bitwise() {
        let mut values: Vec<f64> = vec![
            1e-10,
            8.0 / 3.0,
            470.0 / 19.0,
            0.1,
            1.0 / 3.0,
            5e-324,
            f64::MAX,
            2.6666666666666665,
        ];
        let mut state: u64 = 0x9E37_79B9_7F4A_7C15;
        while values.len() < 1008 {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            let x = f64::from_bits(state);
            if x.is_finite() {
                values.push(x);
            }
        }
        for &v in &values {
            let text = format!("{v:.17e}");
            // bounds [v, MAX] or [-MAX, v]
            let b = if v < f64::MAX {
                format!("[{text}, {:.17e}]", f64::MAX)
            } else {
                format!("[{:.17e}, {text}]", -f64::MAX)
            };
            let json = format!("{{\"bounds\": {b}}}");
            let o = parse_options(&serde_json::from_str(&json).unwrap()).unwrap();
            let got = if v < f64::MAX { o.bounds.0 } else { o.bounds.1 };
            assert_eq!(got.to_bits(), v.to_bits(), "bounds {text}");
            if v != 5e-324 && v != 0.0 {
                let a = v.abs();
                let json = format!("{{\"h0\": {a:.17e}}}");
                let o = parse_options(&serde_json::from_str(&json).unwrap()).unwrap();
                assert_eq!(o.h0.to_bits(), a.to_bits(), "h0 {a:.17e}");
            }
        }
    }

    fn lc(start: &str) -> Value {
        json!({"type": "LC", "free": "a", "ntst": 2, "ncol": 3, "start": start})
    }

    #[test]
    fn an_lc_problem_builds_a_cycle_run_for_each_start() {
        let ir = model();
        let p = parse_problem(&lc("hopf"), &ir, Mode::Abi).unwrap();
        assert_eq!(p.kind, Kind::Lc { ntst: 2, ncol: 3 });
        assert_eq!(p.cycle, Some(CycleFrom::Hopf));
        let RunKind::Cycle(CycleStart::Hopf(h)) = p.run_kind() else {
            panic!("expected a Hopf start");
        };
        assert_eq!((h.free, h.ntst, h.ncol), (0, 2, 3));
        assert_eq!(h.u0, ir.init);
        assert_eq!(h.params, ir.par_values);

        // An orbit on the uniform mesh: 2 states at N m + 1 = 7 points, then T.
        let mut orbit: Vec<f64> = (0..14).map(f64::from).collect();
        orbit.push(6.5);
        let mut v = lc("orbit");
        v["u0"] = json!(orbit);
        let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
        let RunKind::Cycle(CycleStart::Orbit(c)) = p.run_kind() else {
            panic!("expected an orbit start");
        };
        assert_eq!(c.profile, orbit[..14]);
        assert_eq!(c.period, 6.5);
        assert_eq!((c.free, c.ntst, c.ncol), (0, 2, 3));

        // A PD point of a run on 1 interval of 2 points: 2 states at 3 points, then T.
        let mut v = lc("pd");
        v["mesh"] = json!([0.0, 1.0]);
        v["u0"] = json!([1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.5]);
        let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
        let RunKind::Cycle(CycleStart::Pd(d)) = p.run_kind() else {
            panic!("expected a PD start");
        };
        assert_eq!(d.orbit, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
        assert_eq!(d.period, 7.5);
        assert_eq!(d.mesh, [0.0, 1.0]);
        assert_eq!((d.ntst, d.ncol), (2, 3));
    }

    #[test]
    fn lc_keys_are_checked() {
        let ir = model();
        let put = |mut v: Value, key: &str, x: Value| {
            v[key] = x;
            v
        };
        let drop = |mut v: Value, key: &str| {
            v.as_object_mut().unwrap().remove(key);
            v
        };
        let cases = [
            (drop(lc("hopf"), "ntst"), "ntst: missing".to_string()),
            (
                put(lc("hopf"), "ntst", json!(0)),
                "ntst: expected an integer of at least 1".into(),
            ),
            (drop(lc("hopf"), "ncol"), "ncol: missing".into()),
            (
                put(lc("hopf"), "ncol", json!(8)),
                "ncol: expected an integer from 2 to 7".into(),
            ),
            (
                put(lc("hopf"), "ncol", json!(1)),
                "ncol: expected an integer from 2 to 7".into(),
            ),
            (
                put(lc("hopf"), "ntst", json!(u64::MAX / 2)),
                "ntst: ntst times ncol is too large".into(),
            ),
            (drop(lc("hopf"), "start"), "start: missing".into()),
            (
                lc("bp"),
                "start: expected \"hopf\", \"orbit\" or \"pd\"".into(),
            ),
            (
                put(lc("hopf"), "free", json!(["a", "a"])),
                "free: expected a string".into(),
            ),
            (
                put(lc("hopf"), "mesh", json!([0.0, 1.0])),
                "mesh: only a start from a PD point takes a mesh".into(),
            ),
            (
                lc("pd"),
                "mesh: missing; a start from a PD point needs the mesh of its orbit".into(),
            ),
            (
                put(lc("pd"), "mesh", json!([0.0])),
                "mesh: expected an array of at least 2 numbers".into(),
            ),
            (
                put(lc("pd"), "mesh", json!([0.0, "x", 1.0])),
                "mesh[1]: expected a number".into(),
            ),
            (
                put(lc("pd"), "mesh", json!([0.1, 1.0])),
                "mesh: must run from 0 to 1".into(),
            ),
            (
                put(lc("pd"), "mesh", json!([0.0, 0.5, 0.5, 1.0])),
                "mesh: must rise strictly".into(),
            ),
            (
                put(lc("hopf"), "switch", json!("BP1")),
                "switch: only an EP run can switch branches".into(),
            ),
            (
                put(lc("hopf"), "start_is_special", json!(true)),
                "start_is_special: only an EP run starts at a special point".into(),
            ),
            (
                put(lc("hopf"), "options", json!({"detect": {"lp": true}})),
                "options.detect: an LC run always detects LPC, PD and NS".into(),
            ),
            (
                put(lc("hopf"), "options", json!({"mesh_adapt": -1})),
                "options.mesh_adapt: expected an integer of at least 0".into(),
            ),
            (
                with("options", json!({"mesh_adapt": 3})),
                "options.mesh_adapt: only an LC, LPC, PD, NS or HOM run adapts its mesh".into(),
            ),
        ];
        for (v, msg) in cases {
            assert_eq!(parse_problem(&v, &ir, Mode::Abi).unwrap_err(), msg, "{v}");
        }
        for key in ["ntst", "ncol", "mesh"] {
            let e = parse_problem(&with(key, json!(2)), &ir, Mode::Abi).unwrap_err();
            assert_eq!(
                e,
                format!("{key}: only an LC, LPC, PD, NS or HOM run takes this key")
            );
        }
        let e = parse_problem(&with("start", json!(2)), &ir, Mode::Abi).unwrap_err();
        assert_eq!(e, "start: only an LC or HOM run takes this key");
        let p = parse_problem(
            &put(lc("hopf"), "options", json!({"mesh_adapt": 0})),
            &ir,
            Mode::Abi,
        )
        .unwrap();
        assert_eq!(p.opts.mesh_adapt, 0);
    }

    #[test]
    fn the_start_state_length_follows_the_start() {
        let ir = model();
        // A Hopf start takes the equilibrium, n values, with ir.init as the CLI default.
        let p = parse_problem(&lc("hopf"), &ir, Mode::Cli).unwrap();
        assert_eq!(p.setup.u0, ir.init);
        assert_eq!(p.check_u0_len(2, 2), Ok(()));
        assert_eq!(
            p.check_u0_len(2, 15),
            Err("u0: expected 2 values, got 15".into())
        );
        // An orbit start takes n (N m + 1) + 1 = 15 values and has no default.
        let p = parse_problem(&lc("orbit"), &ir, Mode::Abi).unwrap();
        assert_eq!(p.check_u0_len(2, 15), Ok(()));
        assert_eq!(
            p.check_u0_len(2, 14),
            Err("u0: expected 15 values, got 14".into())
        );
        let missing = "u0: missing; an LC run from an orbit or a PD point needs the orbit and \
                       the period";
        assert_eq!(
            parse_problem(&lc("orbit"), &ir, Mode::Cli).unwrap_err(),
            missing
        );
        let mut v = lc("orbit");
        v["u0"] = json!([1.0, 2.0]);
        assert_eq!(
            parse_problem(&v, &ir, Mode::Cli).unwrap_err(),
            "u0: expected 15 values, got 2"
        );
        // A PD start on a mesh of 2 intervals takes n (2 m + 1) + 1 values, m from 2 to 7.
        let mut v = lc("pd");
        v["mesh"] = json!([0.0, 0.25, 1.0]);
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        for m in 2..=7 {
            assert_eq!(p.check_u0_len(2, 2 * (2 * m + 1) + 1), Ok(()), "m = {m}");
        }
        let bad = "u0: expected n (N m + 1) + 1 values with n = 2, N = 2 from mesh and m from 2 \
                   to 7, got";
        // 7 is m = 1, 9 has an odd point count, 35 is m = 8.
        for got in [0, 1, 2, 3, 6, 7, 9, 35] {
            assert_eq!(
                p.check_u0_len(2, got),
                Err(format!("{bad} {got}")),
                "got = {got}"
            );
        }
        assert_eq!(parse_problem(&v, &ir, Mode::Cli).unwrap_err(), missing);
    }

    #[test]
    fn cycle_stride_checks_overflow() {
        let lc = Kind::Lc { ntst: 2, ncol: 3 };
        // [alpha, u(2 * 7), T, mesh(3), mult(4), tests(3), h, iters]
        assert_eq!(cycle_stride(lc, 2), Some(1 + 14 + 1 + 3 + 4 + 3 + 2));
        // [a2, u(2 * 7), T, a1, mesh(3), mult(4), LPPD, LPNS or PDNS, CPC or GPD, R1 or R2,
        // h, iters]
        for kind in [
            Kind::Lpc { ntst: 2, ncol: 3 },
            Kind::Pd { ntst: 2, ncol: 3 },
        ] {
            assert_eq!(cycle_stride(kind, 2), Some(1 + 14 + 2 + 3 + 4 + 4 + 2));
        }
        // [a2, u(2 * 7), T, a1, kappa, mesh(3), mult(4), R1 to R4, LPNS, PDNS, CH, h, iters]
        let ns = Kind::Ns { ntst: 2, ncol: 3 };
        assert_eq!(cycle_stride(ns, 2), Some(1 + 14 + 3 + 3 + 4 + 7 + 2));
        let huge = Kind::Lc {
            ntst: usize::MAX / 2,
            ncol: 3,
        };
        assert_eq!(cycle_stride(huge, 2), None);
        assert_eq!(
            cycle_stride(Kind::Lc { ntst: 1, ncol: 2 }, usize::MAX / 2),
            None
        );
        assert_eq!(cycle_stride(Kind::Ep, 2), None);
        // [a2, u(2 * 7), T, x0(2), a1, mesh(3), eig(4), codim2(14), h, iters]
        let hom = Kind::Hom { ntst: 2, ncol: 3 };
        assert_eq!(cycle_stride(hom, 2), Some(1 + 14 + 4 + 3 + 4 + 14 + 2));
    }

    /// A HOM problem on N = 2, m = 3, from an orbit on that mesh.
    fn hom_orbit() -> Value {
        let mut u0: Vec<f64> = (0..14).map(f64::from).collect();
        u0.push(20.0);
        json!({
            "type": "HOM",
            "free": ["b", "a"],
            "start": "orbit",
            "ntst": 2,
            "ncol": 3,
            "u0": u0,
        })
    }

    #[test]
    fn a_hom_problem_from_an_orbit_builds_a_hom_run() {
        let ir = model2();
        let p = parse_problem(&hom_orbit(), &ir, Mode::Cli).unwrap();
        assert_eq!(p.kind, Kind::Hom { ntst: 2, ncol: 3 });
        assert_eq!(p.curve_free, Some([1, 0]));
        assert_eq!(p.cycle, Some(CycleFrom::Orbit));
        let RunKind::HomCurve(h) = p.run_kind() else {
            panic!("expected a HOM run");
        };
        assert_eq!(h.kind, HomStartKind::Orbit);
        assert_eq!(h.free, [1, 0]);
        assert_eq!(h.params, [2.0, 3.0]);
        assert_eq!(h.orbit, (0..14).map(f64::from).collect::<Vec<_>>());
        assert_eq!(h.period, 20.0);
        assert_eq!(h.mesh, None);
        assert_eq!((h.ntst, h.ncol), (2, 3));
        assert!(!h.inclination_flips);
        // The orbit sits on the uniform mesh of the run, so u0 has n (N m + 1) + 1 values.
        let mut short = hom_orbit();
        short["u0"] = json!([1.0, 2.0]);
        assert_eq!(
            parse_problem(&short, &ir, Mode::Cli).unwrap_err(),
            "u0: expected 15 values, got 2"
        );
    }

    /// SPEC §8b-3: the key is a bool, off when missing, and only a HOM run takes it.
    #[test]
    fn inclination_flips_is_a_bool_that_only_a_hom_run_takes() {
        let ir = model2();
        let flips = |v: Value| {
            let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
            let RunKind::HomCurve(h) = p.run_kind() else {
                panic!("expected a HOM run");
            };
            h.inclination_flips
        };
        let mut v = hom_orbit();
        assert!(!flips(v.clone()));
        v["inclination_flips"] = json!(true);
        assert!(flips(v.clone()));
        v["inclination_flips"] = json!(false);
        assert!(!flips(v.clone()));
        v["inclination_flips"] = json!(1);
        assert_eq!(
            parse_problem(&v, &ir, Mode::Cli).unwrap_err(),
            "inclination_flips: expected true or false"
        );
        for other in [json!({"type": "EP", "free": "a"}), curve_of_cycles("LPC")] {
            let mut w = other;
            w["inclination_flips"] = json!(true);
            assert_eq!(
                parse_problem(&w, &ir, Mode::Cli).unwrap_err(),
                "inclination_flips: only a HOM run takes this key"
            );
        }
        let ivp = json!({"type": "IVP", "tspan": [0, 1], "inclination_flips": true});
        assert_eq!(
            parse_problem(&ivp, &ir, Mode::Cli).unwrap_err(),
            "inclination_flips: only a HOM run takes this key"
        );
    }

    #[test]
    fn a_hom_problem_from_a_cycle_takes_the_mesh_of_the_cycle() {
        let ir = model2();
        let mut v = curve_of_cycles("HOM");
        v["start"] = json!("cycle");
        let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
        assert_eq!(
            p.cycle,
            Some(CycleFrom::Point {
                mesh: vec![0.0, 1.0]
            })
        );
        let RunKind::HomCurve(h) = p.run_kind() else {
            panic!("expected a HOM run");
        };
        assert_eq!(h.kind, HomStartKind::Cycle);
        assert_eq!(h.orbit, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
        assert_eq!(h.period, 7.5);
        assert_eq!(h.mesh, Some(vec![0.0, 1.0]));
        assert_eq!((h.ntst, h.ncol), (2, 3));
    }

    #[test]
    fn hom_problems_reject_bad_starts_and_keys() {
        let ir = model2();
        let err = |edit: &dyn Fn(&mut Value)| {
            let mut v = hom_orbit();
            edit(&mut v);
            parse_problem(&v, &ir, Mode::Cli).unwrap_err()
        };
        // No default start.
        assert_eq!(
            err(&|v| {
                v.as_object_mut().unwrap().remove("start");
            }),
            "start: missing; a HOM run starts from \"orbit\" or \"cycle\""
        );
        assert_eq!(
            err(&|v| v["start"] = json!("hopf")),
            "start: expected \"orbit\" or \"cycle\""
        );
        assert_eq!(
            err(&|v| v["mesh"] = json!([0.0, 1.0])),
            "mesh: a HOM start from an orbit uses the uniform mesh"
        );
        assert_eq!(
            err(&|v| v["start"] = json!("cycle")),
            "mesh: missing; a HOM start from a cycle needs the mesh of its orbit"
        );
        assert_eq!(
            err(&|v| v["free"] = json!("a")),
            "free: expected two parameter names"
        );
        assert_eq!(
            err(&|v| v["options"] = json!({"detect": {"lp": false}})),
            "options.detect: a HOM curve always runs its codim-2 tests"
        );
        assert_eq!(
            err(&|v| {
                v.as_object_mut().unwrap().remove("u0");
            }),
            "u0: missing; a HOM curve needs the orbit and the period (or T) of its start"
        );
        assert_eq!(
            err(&|v| {
                v.as_object_mut().unwrap().remove("ntst");
            }),
            "ntst: missing"
        );
        // The C ABI passes the start as a buffer and adapts the mesh when asked.
        let mut v = hom_orbit();
        v.as_object_mut().unwrap().remove("u0");
        v["options"] = json!({"mesh_adapt": 3});
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert_eq!(p.opts.mesh_adapt, 3);
        assert!(p.check_u0_len(2, 15).is_ok());
        assert!(p.check_u0_len(2, 14).is_err());
    }

    /// An LPC, PD or NS problem on N = 2, m = 3 from a point of a run on 1 interval of 2
    /// points.
    fn curve_of_cycles(ty: &str) -> Value {
        json!({
            "type": ty,
            "free": ["b", "a"],
            "ntst": 2,
            "ncol": 3,
            "mesh": [0.0, 1.0],
            "u0": [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.5],
        })
    }

    #[test]
    fn curves_of_cycles_build_a_cycle_curve_run() {
        let ir = model2();
        for (ty, kind, name) in [
            ("LPC", Kind::Lpc { ntst: 2, ncol: 3 }, "LPC"),
            ("PD", Kind::Pd { ntst: 2, ncol: 3 }, "PD"),
            ("NS", Kind::Ns { ntst: 2, ncol: 3 }, "NS"),
        ] {
            let p = parse_problem(&curve_of_cycles(ty), &ir, Mode::Cli).unwrap();
            assert_eq!(p.kind, kind);
            assert_eq!(p.kind.name(), name);
            assert_eq!(p.kind.mesh_size(), Some((2, 3)));
            assert_eq!(p.curve_free, Some([1, 0]));
            assert_eq!(
                p.cycle,
                Some(CycleFrom::Point {
                    mesh: vec![0.0, 1.0]
                })
            );
            let s = match (kind, p.run_kind()) {
                (Kind::Lpc { .. }, RunKind::LpcCurve(s))
                | (Kind::Pd { .. }, RunKind::PdCurve(s))
                | (Kind::Ns { .. }, RunKind::NsCurve(s)) => s,
                (_, other) => panic!("{ty}: the wrong run kind {other:?}"),
            };
            assert_eq!(s.free, [1, 0]);
            assert_eq!(s.params, ir.par_values);
            assert_eq!(s.orbit, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
            assert_eq!(s.period, 7.5);
            assert_eq!(s.mesh, [0.0, 1.0]);
            assert_eq!((s.ntst, s.ncol), (2, 3));
        }
        assert_eq!(Kind::Lpc { ntst: 2, ncol: 3 }.labels(), LPC_CURVE_LABELS);
        assert_eq!(Kind::Pd { ntst: 2, ncol: 3 }.labels(), PD_CURVE_LABELS);
        assert_eq!(Kind::Ns { ntst: 2, ncol: 3 }.labels(), NS_CURVE_LABELS);
        // Through the C ABI the start comes as a buffer, so u0 is not in the JSON.
        let mut v = curve_of_cycles("NS");
        v.as_object_mut().unwrap().remove("u0");
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert_eq!(p.check_u0_len(2, 7), Ok(()));
        assert!(p.check_u0_len(2, 6).is_err());
        let p = parse_problem(
            &put(curve_of_cycles("PD"), "options", json!({"mesh_adapt": 2})),
            &ir,
            Mode::Cli,
        )
        .unwrap();
        assert_eq!(p.opts.mesh_adapt, 2);
    }

    fn put(mut v: Value, key: &str, x: Value) -> Value {
        v[key] = x;
        v
    }

    #[test]
    fn curve_of_cycles_keys_are_checked() {
        let ir = model2();
        let drop = |mut v: Value, key: &str| {
            v.as_object_mut().unwrap().remove(key);
            v
        };
        let bad_u0 = "u0: expected n (N m + 1) + 1 values with n = 2, N = 1 from mesh and m \
                      from 2 to 7, got 6";
        for ty in ["LPC", "PD", "NS"] {
            let c = || curve_of_cycles(ty);
            let cases = [
                (drop(c(), "ntst"), "ntst: missing"),
                (
                    put(c(), "ncol", json!(1)),
                    "ncol: expected an integer from 2 to 7",
                ),
                (
                    put(c(), "free", json!("a")),
                    "free: expected two parameter names",
                ),
                (
                    drop(c(), "mesh"),
                    "mesh: missing; a curve of cycles needs the mesh of the orbit at its start",
                ),
                (
                    put(c(), "mesh", json!([0.0, 0.5])),
                    "mesh: must run from 0 to 1",
                ),
                (
                    put(c(), "start", json!("pd")),
                    "start: only an LC or HOM run takes this key",
                ),
                (
                    drop(c(), "u0"),
                    "u0: missing; a curve of cycles needs the orbit and the period of its start",
                ),
                (
                    put(c(), "u0", json!([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])),
                    bad_u0,
                ),
                (
                    put(c(), "options", json!({"detect": {"lp": true}})),
                    "options.detect: a curve of cycles always runs its codim-2 tests",
                ),
                (
                    put(c(), "switch", json!("BP1")),
                    "switch: only an EP run can switch branches",
                ),
                (
                    put(c(), "start_is_special", json!(true)),
                    "start_is_special: only an EP run starts at a special point",
                ),
            ];
            for (v, msg) in cases {
                assert_eq!(parse_problem(&v, &ir, Mode::Cli).unwrap_err(), msg, "{v}");
            }
        }
    }

    fn ivp() -> Value {
        json!({"type": "IVP", "tspan": [0.0, 5.0]})
    }

    /// SPEC 8af-2: the key `thin_rule` is 1 or 2, 2 when it is missing, and it needs `thin`.
    #[test]
    fn thin_rule_is_one_or_two_and_needs_thin() {
        let ir = model();
        let run = |extra: Value| {
            let mut v = ivp();
            v.as_object_mut()
                .unwrap()
                .extend(extra.as_object().unwrap().clone());
            parse_problem(&v, &ir, Mode::Abi).map(|p| (p.thin, p.thin_rule))
        };
        assert_eq!(
            run(json!({"thin": 1e-3})),
            Ok((Some(1e-3), ThinRule::MiddleHalf))
        );
        assert_eq!(
            run(json!({"thin": 1e-3, "thin_rule": 2})),
            Ok((Some(1e-3), ThinRule::MiddleHalf))
        );
        assert_eq!(
            run(json!({"thin": 1e-3, "thin_rule": 1})),
            Ok((Some(1e-3), ThinRule::WorstRow))
        );
        // No thin key and no rule key is a plain run.
        assert_eq!(run(json!({})), Ok((None, ThinRule::MiddleHalf)));
        for bad in [
            json!(0),
            json!(3),
            json!(-1),
            json!(1.5),
            json!(2.0),
            json!("1"),
            json!(null),
            json!(true),
            json!([1]),
        ] {
            let e = run(json!({"thin": 1e-3, "thin_rule": bad})).unwrap_err();
            assert_eq!(e, "thin_rule: expected the integer 1 or 2", "{bad}");
        }
        assert_eq!(
            run(json!({"thin_rule": 1})).unwrap_err(),
            "thin_rule: needs the key thin"
        );
        let mut ep = json!({"type": "EP", "free": "a"});
        ep["thin_rule"] = json!(1);
        let e = parse_problem(&ep, &ir, Mode::Abi).unwrap_err();
        assert!(e.contains("thin_rule"), "{e}");
    }

    #[test]
    fn an_ivp_problem_takes_tspan_and_its_own_options() {
        let ir = model();
        let p = parse_problem(&ivp(), &ir, Mode::Abi).unwrap();
        assert_eq!(p.kind, Kind::Ivp);
        assert_eq!(Kind::Ivp.name(), "IVP");
        assert!(Kind::Ivp.labels().is_empty());
        let (tspan, opts) = p.ivp.clone().unwrap();
        assert_eq!(tspan, [0.0, 5.0]);
        assert_eq!(opts, pc_engine::IvpOptions::default());
        match p.run_kind() {
            RunKind::Ivp {
                tspan,
                opts,
                n_aux,
                thin,
                thin_rule,
            } => {
                assert_eq!(thin, None);
                assert_eq!(thin_rule, ThinRule::MiddleHalf);
                assert_eq!(tspan, [0.0, 5.0]);
                assert_eq!(opts, pc_engine::IvpOptions::default());
                assert_eq!(n_aux, 0);
            }
            other => panic!("{other:?}"),
        }
        let mut v = ivp();
        v["tspan"] = json!([3.0, -1.0]);
        v["options"] = json!({"rtol": 1e-6, "atol": 1e-9, "max_steps": 50, "hmax": 0.25});
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        let (tspan, opts) = p.ivp.unwrap();
        assert_eq!(tspan, [3.0, -1.0]);
        assert_eq!(opts.rtol, 1e-6);
        assert_eq!(opts.atol, 1e-9);
        assert_eq!(opts.max_steps, 50);
        assert_eq!(opts.hmax, 0.25);
    }

    #[test]
    fn an_ivp_problem_is_refused_when_it_is_malformed() {
        let ir = model();
        let put = |k: &str, x: Value| {
            let mut v = ivp();
            v[k] = x;
            v
        };
        let opt = |o: Value| put("options", o);
        let mut no_tspan = ivp();
        no_tspan.as_object_mut().unwrap().remove("tspan");
        let cases = [
            (no_tspan, "tspan: missing"),
            (put("tspan", json!([0.0])), "tspan: expected two numbers"),
            (
                put("tspan", json!([0.0, 1.0, 2.0])),
                "tspan: expected two numbers",
            ),
            (put("tspan", json!("0 5")), "tspan: expected two numbers"),
            (
                put("tspan", json!([0.0, "x"])),
                "tspan[1]: expected a number",
            ),
            (
                put("tspan", json!([2.0, 2.0])),
                "tspan: the two times must differ",
            ),
            (
                put("free", json!("a")),
                "free: an IVP run has no free parameter",
            ),
            (
                put("switch", json!("BP1")),
                "switch: only an EP run can switch branches",
            ),
            (
                put("ntst", json!(4)),
                "ntst: only an LC, LPC, PD, NS or HOM run takes this key",
            ),
            (
                opt(json!({"rtol": 0})),
                "options.rtol: must be greater than 0",
            ),
            (
                opt(json!({"rtol": -1e-3})),
                "options.rtol: must be greater than 0",
            ),
            (
                opt(json!({"atol": 0})),
                "options.atol: must be greater than 0",
            ),
            (
                opt(json!({"hmax": 0})),
                "options.hmax: must be greater than 0",
            ),
            (
                opt(json!({"max_steps": 0})),
                "options.max_steps: expected an integer of at least 1",
            ),
            (opt(json!({"hmin": 1e-9})), "options.hmin: unknown key"),
            (opt(json!({"h0": 0.1})), "options.h0: unknown key"),
            (
                opt(json!({"direction": 1})),
                "options.direction: unknown key",
            ),
            (opt(json!("fast")), "options: expected an object"),
        ];
        for (v, msg) in cases {
            assert_eq!(parse_problem(&v, &ir, Mode::Abi).unwrap_err(), msg, "{v}");
        }
        // The ABI passes the state and the parameters as buffers.
        let v = put("u0", json!([1.0, 2.0]));
        assert!(
            parse_problem(&v, &ir, Mode::Abi)
                .unwrap_err()
                .starts_with("u0:")
        );
    }

    #[test]
    fn the_command_line_reads_u0_and_params_of_an_ivp_problem() {
        let ir = model();
        let mut v = ivp();
        v["u0"] = json!([1.0, 2.0]);
        v["params"] = json!({"a": 7.0});
        let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
        assert_eq!(p.setup.u0, vec![1.0, 2.0]);
        assert_eq!(p.setup.params, vec![7.0]);
        // Without u0 the run starts at the model's initial values.
        let p = parse_problem(&ivp(), &ir, Mode::Cli).unwrap();
        assert_eq!(p.setup.u0, vec![0.5, 1.5]);
        let mut v = ivp();
        v["u0"] = json!([1.0]);
        assert_eq!(
            parse_problem(&v, &ir, Mode::Cli).unwrap_err(),
            "u0: expected 2 values, got 1"
        );
    }

    #[test]
    fn the_type_error_lists_ivp() {
        let ir = model();
        let msg = parse_problem(&json!({"type": "XX"}), &ir, Mode::Abi).unwrap_err();
        assert!(msg.contains("\"IVP\""), "{msg}");
    }

    /// The logistic map.
    fn map_model() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", "par r=2.5\ninit x=0.1\nx(t+1)=r*x*(1-x)\ndone\n");
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower(&loaded.expanded, &loaded.info).expect("the map lowers")
    }

    fn iter(n: Value) -> Value {
        json!({"type": "ITER", "tspan": n})
    }

    #[test]
    fn an_iter_problem_takes_two_iterate_numbers() {
        let ir = map_model();
        assert_eq!(ir.kind, ModelKind::Map);
        assert_eq!(Kind::Iter.name(), "ITER");
        assert!(Kind::Iter.labels().is_empty());
        let cases = [
            (json!([0, 4]), [0, 4]),
            (json!([0.0, 4.0]), [0, 4]),
            (
                json!([-9007199254740992_i64, -9007199254740991_i64]),
                [-9007199254740992, -9007199254740991],
            ),
            (json!([7, 1_000_007]), [7, 1_000_007]),
        ];
        for (tspan, n) in cases {
            let p = parse_problem(&iter(tspan.clone()), &ir, Mode::Abi).unwrap();
            assert_eq!(p.kind, Kind::Iter, "{tspan}");
            assert_eq!(p.iter, Some(n), "{tspan}");
            assert!(p.ivp.is_none());
            match p.run_kind() {
                RunKind::Iter { n: got, n_aux } => assert_eq!((got, n_aux), (n, 0)),
                other => panic!("{other:?}"),
            }
        }
        // The command line reads u0 and params, and u0 defaults to the initial values.
        let p = parse_problem(&iter(json!([0, 4])), &ir, Mode::Cli).unwrap();
        assert_eq!(p.setup.u0, vec![0.1]);
        assert_eq!(p.setup.params, vec![2.5]);
        let mut v = iter(json!([0, 4]));
        v["u0"] = json!([0.3]);
        v["params"] = json!({"r": 3.2});
        let p = parse_problem(&v, &ir, Mode::Cli).unwrap();
        assert_eq!(p.setup.u0, vec![0.3]);
        assert_eq!(p.setup.params, vec![3.2]);
    }

    /// A model with two aux quantities, for the key `aux`.
    fn aux_model() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add(
            "t.ode",
            "x'=a-x\npar a=2\naux e=x^2\naux f=a*x\ninit x=0.5\ndone\n",
        );
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower(&loaded.expanded, &loaded.info).expect("the aux model lowers")
    }

    /// A map with one aux quantity.
    fn aux_map_model() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add(
            "t.ode",
            "par r=2.5\ninit x=0.1\nx(t+1)=r*x*(1-x)\naux d=x-0.5\ndone\n",
        );
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower(&loaded.expanded, &loaded.info).expect("the aux map lowers")
    }

    fn n_aux_of(p: &Problem) -> usize {
        match p.run_kind() {
            RunKind::Ivp { n_aux, .. } | RunKind::Iter { n_aux, .. } => n_aux,
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn the_aux_key_gives_every_aux_quantity_or_none_in_every_mode() {
        for mode in [Mode::Abi, Mode::Cli] {
            let ir = aux_model();
            assert_eq!(ir.aux.len(), 2);
            for (key, want) in [(None, 0), (Some(false), 0), (Some(true), 2)] {
                let mut v = ivp();
                if let Some(b) = key {
                    v["aux"] = json!(b);
                }
                let p = parse_problem(&v, &ir, mode).unwrap();
                assert_eq!((p.n_aux, n_aux_of(&p)), (want, want), "{v}");
            }
            let ir = aux_map_model();
            for (key, want) in [(None, 0), (Some(false), 0), (Some(true), 1)] {
                let mut v = iter(json!([0, 4]));
                if let Some(b) = key {
                    v["aux"] = json!(b);
                }
                let p = parse_problem(&v, &ir, mode).unwrap();
                assert_eq!((p.n_aux, n_aux_of(&p)), (want, want), "{v}");
            }
            // A model without aux quantities has nothing to add.
            let mut v = ivp();
            v["aux"] = json!(true);
            assert_eq!(parse_problem(&v, &model(), mode).unwrap().n_aux, 0);
        }
    }

    #[test]
    fn the_aux_key_must_be_a_boolean_and_other_types_refuse_it() {
        let (ode, map) = (aux_model(), aux_map_model());
        for bad in [
            json!(1),
            json!("true"),
            json!(null),
            json!([true]),
            json!({}),
        ] {
            let mut v = ivp();
            v["aux"] = bad.clone();
            assert_eq!(
                parse_problem(&v, &ode, Mode::Abi).unwrap_err(),
                "aux: expected true or false",
                "{bad}"
            );
            let mut v = iter(json!([0, 4]));
            v["aux"] = bad.clone();
            assert_eq!(
                parse_problem(&v, &map, Mode::Abi).unwrap_err(),
                "aux: expected true or false",
                "{bad}"
            );
        }
        for kind in ["EP", "LP", "H", "LC", "LPC", "PD", "NS", "HOM"] {
            for mode in [Mode::Abi, Mode::Cli] {
                let mut v = json!({"type": kind, "free": "a", "aux": true});
                if matches!(kind, "LC" | "LPC" | "PD" | "NS" | "HOM") {
                    v["ntst"] = json!(4);
                    v["ncol"] = json!(3);
                }
                let err = parse_problem(&v, &ode, mode).unwrap_err();
                assert_eq!(err, "aux: only an IVP or ITER run takes this key", "{kind}");
            }
        }
    }

    #[test]
    fn an_iter_problem_is_refused_when_it_is_malformed() {
        let ir = map_model();
        let put = |k: &str, x: Value| {
            let mut v = iter(json!([0, 4]));
            v[k] = x;
            v
        };
        let mut no_tspan = iter(json!([0, 4]));
        no_tspan.as_object_mut().unwrap().remove("tspan");
        let bad = TSPAN_ITER;
        // 2^53 + 1 as a token; serde_json reads it exactly as an integer.
        let above: Value = serde_json::from_str("[0, 9007199254740993]").unwrap();
        // i64::MIN has no absolute value in i64, so it must not slip past the bound.
        let lowest: Value = serde_json::from_str("[-9223372036854775808, 0]").unwrap();
        let cases = [
            (no_tspan, "tspan: missing".to_owned()),
            (iter(json!([0])), bad.into()),
            (iter(json!([0, 1, 2])), bad.into()),
            (iter(json!("0 5")), bad.into()),
            (iter(json!([0, 0.5])), bad.into()),
            (iter(json!([0, "4"])), bad.into()),
            (iter(above), bad.into()),
            (iter(lowest), bad.into()),
            (iter(json!([0.0, 9007199254740994.0])), bad.into()),
            (
                iter(json!([3, 3])),
                "tspan: the second iterate must be greater than the first".into(),
            ),
            (
                iter(json!([4, 2])),
                "tspan: the second iterate must be greater than the first".into(),
            ),
            (
                iter(json!([0, 1_000_001])),
                "tspan: at most 1000000 iterates in one run, got 1000001; \
                 split the run into shorter ones"
                    .into(),
            ),
            (
                put("options", json!({})),
                "options: not allowed for type ITER; a map has no tolerances or step limits".into(),
            ),
            (
                put("free", json!("r")),
                "free: an ITER run has no free parameter".into(),
            ),
            (
                put("ntst", json!(4)),
                "ntst: only an LC, LPC, PD, NS or HOM run takes this key".into(),
            ),
            (put("start", json!(0)), MAP_START_REFUSAL.into()),
            (
                put("switch", json!("BP1")),
                "switch: only an EP run can switch branches".into(),
            ),
            (
                put("start_is_special", json!(true)),
                "start_is_special: only an EP run starts at a special point".into(),
            ),
            (
                put("inclination_flips", json!(true)),
                "inclination_flips: only a HOM run takes this key".into(),
            ),
            (
                put("roots", json!({})),
                "roots: only a delay-equation run takes this key".into(),
            ),
            (
                put("u0", json!([0.2])),
                "u0: not allowed here; pass the state as a buffer".into(),
            ),
            (
                put("params", json!({"r": 3.0})),
                "params: not allowed here; pass the parameters as a buffer".into(),
            ),
        ];
        for (v, msg) in cases {
            assert_eq!(parse_problem(&v, &ir, Mode::Abi).unwrap_err(), msg, "{v}");
        }
        for key in ["omega", "lyapunov", "coefficients", "eps", "floquet"] {
            assert_eq!(
                parse_problem(&put(key, json!(1)), &ir, Mode::Abi).unwrap_err(),
                format!("{key}: only a delay-equation run takes this key")
            );
        }
        for key in CYCLE_KEYS {
            assert!(
                parse_problem(&put(key, json!(1)), &ir, Mode::Abi)
                    .unwrap_err()
                    .starts_with(&format!("{key}: only an LC")),
                "{key}"
            );
        }
        // The command line checks the length of u0.
        let v = put("u0", json!([0.1, 0.2]));
        assert_eq!(
            parse_problem(&v, &ir, Mode::Cli).unwrap_err(),
            "u0: expected 1 values, got 2"
        );
    }

    #[test]
    fn iter_on_an_ode_is_refused_and_tspan_belongs_to_ivp_and_iter() {
        let ir = model();
        assert_eq!(
            parse_problem(&iter(json!([0, 4])), &ir, Mode::Abi).unwrap_err(),
            "type ITER: the model is not a map; integrate an ODE with type IVP"
        );
        let mut v = base();
        v["tspan"] = json!([0, 4]);
        assert_eq!(
            parse_problem(&v, &ir, Mode::Abi).unwrap_err(),
            "tspan: only an IVP or ITER run takes this key"
        );
    }

    #[test]
    fn an_ep_problem_on_a_map_reads_pd_and_ns() {
        let ir = map_model();
        let p = parse_problem(&json!({"type": "EP", "free": "r"}), &ir, Mode::Abi).unwrap();
        assert_eq!(p.kind, Kind::MapEp);
        assert_eq!(p.kind.name(), "EP");
        assert!(p.kind.labels().is_empty());
        assert!(matches!(p.run_kind(), RunKind::Ep));
        assert!(p.opts.detect_pd && p.opts.detect_ns);
        let v = json!({
            "type": "EP", "free": "r",
            "options": {"detect": {"lp": true, "bp": false, "pd": false, "ns": true}},
        });
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert!(p.opts.detect_lp && !p.opts.detect_bp);
        assert!(!p.opts.detect_pd && p.opts.detect_ns);
        // A map has no Hopf test, whatever the flag says.
        for flag in [true, false] {
            let v = json!({"type": "EP", "free": "r", "options": {"detect": {"h": flag}}});
            assert_eq!(
                parse_problem(&v, &ir, Mode::Abi).unwrap_err(),
                "options.detect.h: a map has no Hopf points; detect pd and ns"
            );
        }
        // Every other type is refused on a map with the text of SPEC 8w, and so are LP, PD
        // and NS with a key of a run of cycles.
        let mut refused: Vec<Value> = ["H", "LC", "LPC", "HOM", "IVP"]
            .iter()
            .map(|ty| json!({"type": ty, "free": "r"}))
            .collect();
        for ty in ["LP", "PD", "NS"] {
            for key in CYCLE_KEYS {
                let mut v = json!({"type": ty, "free": ["r", "r"]});
                v[key] = json!(4);
                refused.push(v);
            }
        }
        for v in refused {
            assert!(!map_type_runs(&v), "{v}");
            assert_eq!(
                parse_problem(&v, &ir, Mode::Abi).unwrap_err(),
                format!("type: {MAP_MODEL}"),
                "{v}"
            );
        }
    }

    /// The Henon map with two parameters.
    fn henon_model() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add(
            "t.ode",
            "par a=1.4, b=0.3\ninit x=0, y=0\nx(t+1)=1-a*x^2+y\ny(t+1)=b*x\ndone\n",
        );
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower(&loaded.expanded, &loaded.info).expect("the map lowers")
    }

    #[test]
    fn lp_pd_and_ns_on_a_map_are_curves_of_fixed_points() {
        let ir = henon_model();
        assert_eq!(ir.kind, ModelKind::Map);
        for (ty, kind) in [
            ("LP", Kind::MapLp),
            ("PD", Kind::MapPd),
            ("NS", Kind::MapNs),
        ] {
            let v = json!({"type": ty, "free": ["b", "a"]});
            assert!(map_type_runs(&v), "{ty}");
            let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
            assert_eq!(p.kind, kind, "{ty}");
            assert_eq!(kind.name(), ty);
            // The codim-2 labels of SPEC 8x.
            assert_eq!(kind.labels().len(), if ty == "NS" { 8 } else { 4 }, "{ty}");
            assert_eq!(p.curve_free, Some([1, 0]), "{ty}");
            assert!(p.switch.is_none() && p.cycle.is_none(), "{ty}");
            let free = match (kind, p.run_kind()) {
                (Kind::MapLp, RunKind::MapLpCurve(c))
                | (Kind::MapPd, RunKind::MapPdCurve(c))
                | (Kind::MapNs, RunKind::MapNsCurve(c)) => c.free,
                (_, other) => panic!("{ty}: {other:?}"),
            };
            assert_eq!(free, [1, 0], "{ty}");
            let cases = [
                (
                    json!({"type": ty, "free": ["a", "b"], "options": {"detect": {"lp": false}}}),
                    "options.detect: a curve of fixed points of a map takes no detect",
                ),
                (
                    json!({"type": ty, "free": "a"}),
                    "free: expected two parameter names",
                ),
                (
                    json!({"type": ty, "free": ["a", "b"], "switch": "BP1"}),
                    "switch: only an EP run can switch branches",
                ),
                (
                    json!({"type": ty, "free": ["a", "b"], "start_is_special": true}),
                    "start_is_special: only an EP run starts at a special point",
                ),
            ];
            for (v, msg) in cases {
                assert_eq!(parse_problem(&v, &ir, Mode::Abi).unwrap_err(), msg, "{v}");
            }
        }
        // ITER and EP run on a map, and so do the curves without a cycle key; a cycle key
        // on any other type does not matter, since those types are refused anyway.
        for v in [
            json!({"type": "ITER"}),
            json!({"type": "EP", "ntst": 4}),
            json!({"type": "LP"}),
        ] {
            assert!(map_type_runs(&v), "{v}");
        }
        for v in [
            json!({}),
            json!({"type": 1}),
            json!({"type": "H"}),
            json!("LP"),
        ] {
            assert!(!map_type_runs(&v), "{v}");
        }
    }

    #[test]
    fn detect_pd_and_ns_are_refused_off_a_map() {
        let ir = model();
        for key in ["pd", "ns"] {
            for flag in [true, false] {
                let v = with("options", json!({"detect": {key: flag}}));
                assert_eq!(
                    parse_problem(&v, &ir, Mode::Abi).unwrap_err(),
                    format!("options.detect.{key}: only an EP run of a map detects PD and NS")
                );
            }
        }
        let p = parse_problem(&base(), &ir, Mode::Abi).unwrap();
        assert_eq!(p.kind, Kind::Ep);
    }

    /// A scalar delay model.
    fn delay_model() -> IrModel {
        let mut map = SourceMap::new();
        let top = map.add("t.ode", "par r=1.3, tau=1\nx'=r*x*(1-delay(x,tau))\ndone\n");
        let loaded = load(top, &mut map, &mut MapLoader::new());
        pc_ir::lower_dde(&loaded.expanded, &loaded.info).expect("the delay model lowers")
    }

    #[test]
    fn a_delay_equation_takes_only_ep_h_and_lc() {
        let ir = delay_model();
        let text = "type: a delay equation takes only \"EP\", \"H\" or \"LC\"";
        for ty in ["LP", "LPC", "PD", "NS", "HOM", "IVP", "ITER"] {
            let v = json!({"type": ty, "free": "tau"});
            let msg = parse_problem(&v, &ir, Mode::Abi).unwrap_err();
            assert_eq!(msg, text, "type {ty}");
        }
        // A type that no run has gets the generic text.
        let msg = parse_problem(&json!({"type": "FOO"}), &ir, Mode::Abi).unwrap_err();
        assert!(msg.starts_with("type: expected"), "{msg}");
    }

    #[test]
    fn a_delay_cycle_run_reads_its_keys() {
        let ir = delay_model();
        let v = json!({
            "type": "LC", "free": "tau", "ntst": 8, "ncol": 3,
            "omega": 1.5, "eps": 0.05, "floquet": {"nhist": 6, "count": 2},
        });
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert_eq!(
            p.kind,
            Kind::DdeLc {
                ntst: 8,
                ncol: 3,
                count: 2,
                adapt: false
            }
        );
        assert_eq!(p.omega, Some(1.5));
        assert_eq!(p.eps, Some(0.05));
        assert_eq!(p.floquet, Some(DdeFloquetOptions { nhist: 6, count: 2 }));
        assert_eq!(p.kind.name(), "LC");
        assert_eq!(p.kind.labels(), ["LPC", "PD", "NS", "BPC"]);
        let RunKind::DdeCycle {
            free,
            omega,
            eps,
            ntst,
            ncol,
            floquet,
            adapt,
            bpc,
            switch_direction,
        } = p.run_kind()
        else {
            panic!("expected a delay cycle run");
        };
        assert_eq!((free, omega, eps, ntst, ncol), (1, 1.5, 0.05, 8, 3));
        assert_eq!(floquet, Some(DdeFloquetOptions { nhist: 6, count: 2 }));
        assert_eq!((adapt, bpc, switch_direction), (None, false, None));
        // Without `floquet` the count is 0.
        let v = json!({
            "type": "LC", "free": "tau", "ntst": 8, "ncol": 3, "omega": 1.5, "eps": 0.05,
        });
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert_eq!(
            p.kind,
            Kind::DdeLc {
                ntst: 8,
                ncol: 3,
                count: 0,
                adapt: false
            }
        );
        assert_eq!(p.floquet, None);
    }

    fn delay_lc() -> Value {
        json!({
            "type": "LC", "free": "tau", "ntst": 8, "ncol": 3,
            "omega": 1.5, "eps": 0.05,
        })
    }

    #[test]
    fn a_delay_cycle_run_reads_bpc_and_mesh_adapt() {
        let ir = delay_model();
        let mut v = delay_lc();
        v["bpc"] = json!(true);
        v["options"] = json!({"mesh_adapt": 3});
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert!(p.bpc);
        assert_eq!(
            p.kind,
            Kind::DdeLc {
                ntst: 8,
                ncol: 3,
                count: 0,
                adapt: true
            }
        );
        let RunKind::DdeCycle {
            adapt,
            bpc,
            switch_direction,
            ..
        } = p.run_kind()
        else {
            panic!("expected a delay cycle run");
        };
        assert_eq!(adapt, Some(DdeMeshAdapt { every: 3 }));
        assert!(bpc);
        assert_eq!(switch_direction, None);
        // `mesh_adapt` 0 is off and `bpc` false is the same as no key.
        let mut v = delay_lc();
        v["bpc"] = json!(false);
        v["options"] = json!({"mesh_adapt": 0});
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert!(!p.bpc);
        assert_eq!(p.kind.name(), "LC");
        assert!(matches!(p.kind, Kind::DdeLc { adapt: false, .. }));
        // Bad values name the key.
        for (key, value) in [
            ("bpc", json!(1)),
            ("bpc", json!("yes")),
            ("bpc", Value::Null),
        ] {
            let mut v = delay_lc();
            v[key] = value;
            let msg = parse_problem(&v, &ir, Mode::Abi).unwrap_err();
            assert!(msg.starts_with(key), "{msg}");
        }
        let mut v = delay_lc();
        v["options"] = json!({"mesh_adapt": -1});
        assert!(parse_problem(&v, &ir, Mode::Abi).is_err());
    }

    #[test]
    fn a_delay_cycle_run_reads_a_switch_at_a_bpc() {
        let ir = delay_model();
        let mut v = delay_lc();
        v["bpc"] = json!(true);
        v["switch"] = json!("BPC1");
        v["switch_direction"] = json!(-1);
        let p = parse_problem(&v, &ir, Mode::Abi).unwrap();
        assert_eq!(p.switch.as_deref(), Some("BPC1"));
        let RunKind::DdeCycle {
            bpc,
            switch_direction,
            ..
        } = p.run_kind()
        else {
            panic!("expected a delay cycle run");
        };
        assert!(bpc);
        assert_eq!(switch_direction, Some(-1));
        // A direction of +1 and a lower-case label are fine, and `floquet` goes with a switch.
        let mut v = delay_lc();
        v["bpc"] = json!(true);
        v["switch"] = json!("bpc2");
        v["switch_direction"] = json!(1);
        v["floquet"] = json!({"nhist": 6, "count": 2});
        assert!(parse_problem(&v, &ir, Mode::Abi).is_ok());
    }

    #[test]
    fn a_delay_cycle_switch_names_the_key_it_refuses() {
        let ir = delay_model();
        let run = |extra: Value| {
            let mut v = delay_lc();
            for (k, x) in extra.as_object().unwrap() {
                v[k] = x.clone();
            }
            parse_problem(&v, &ir, Mode::Abi).unwrap_err()
        };
        let msg = run(json!({"bpc": true, "switch": "BPC1"}));
        assert!(msg.starts_with("switch_direction"), "{msg}");
        let msg = run(json!({"bpc": true, "switch": "BPC1", "switch_direction": 2}));
        assert!(msg.starts_with("switch_direction"), "{msg}");
        let msg = run(json!({"bpc": true, "switch": "BPC1", "switch_direction": "up"}));
        assert!(msg.starts_with("switch_direction"), "{msg}");
        let msg = run(json!({"bpc": true, "switch_direction": 1}));
        assert!(msg.starts_with("switch_direction"), "{msg}");
        let msg = run(json!({"switch": "BPC1", "switch_direction": 1}));
        assert!(msg.contains("bpc"), "{msg}");
        let msg = run(json!({
            "bpc": true, "switch": "BPC1", "switch_direction": 1,
            "options": {"mesh_adapt": 2},
        }));
        assert!(msg.contains("mesh_adapt"), "{msg}");
        for name in ["", "BPC", "BPC0", "1", "BPC1x"] {
            let msg = run(json!({"bpc": true, "switch": name, "switch_direction": 1}));
            assert!(msg.starts_with("switch"), "{name}: {msg}");
        }
        // A switch that is not a string is refused, and so are `detect` and a special start.
        let msg = run(json!({"bpc": true, "switch": true, "switch_direction": 1}));
        assert!(msg.contains("switch"), "{msg}");
        let msg = run(json!({"bpc": true, "options": {"detect": 1}}));
        assert!(msg.contains("detect"), "{msg}");
    }

    #[test]
    fn bpc_and_switch_direction_are_errors_on_every_other_kind() {
        let ode = model2();
        let delay = delay_model();
        let cases: [(&IrModel, Value); 4] = [
            (
                &ode,
                json!({"type": "LC", "free": "a", "ntst": 8, "ncol": 3, "start": "hopf"}),
            ),
            (&ode, json!({"type": "EP", "free": "a"})),
            (
                &delay,
                json!({"type": "EP", "free": "tau", "roots": {"n": 4, "re_min": -1.0}}),
            ),
            (
                &delay,
                json!({"type": "H", "free": ["tau", "r"], "omega": 1.5, "roots": {"n": 4, "re_min": -1.0}}),
            ),
        ];
        for (ir, base) in cases {
            for (key, value) in [("bpc", json!(true)), ("switch_direction", json!(1))] {
                let mut v = base.clone();
                v[key] = value;
                let msg = parse_problem(&v, ir, Mode::Abi).unwrap_err();
                assert!(msg.starts_with(key), "{base}: {key}: {msg}");
            }
        }
    }

    #[test]
    fn a_delay_cycle_run_names_the_key_it_refuses() {
        let ir = delay_model();
        let ok = || {
            json!({
                "type": "LC", "free": "tau", "ntst": 8, "ncol": 3,
                "omega": 1.5, "eps": 0.05,
            })
        };
        let cases = [
            ("eps", json!(0.0), "eps: must be a number above 0"),
            ("eps", json!(-1.0), "eps: must be a number above 0"),
            ("eps", json!("x"), "eps: must be a number above 0"),
            ("eps", Value::Null, "eps: must be a number above 0"),
            ("omega", json!(0.0), "omega: must be finite and above 0"),
            ("floquet", json!({"nhist": 6}), "floquet.count"),
            ("floquet", json!({"count": 2}), "floquet.nhist"),
            ("floquet", json!({"nhist": 0, "count": 2}), "floquet.nhist"),
            (
                "floquet",
                json!({"nhist": 6, "count": 2, "x": 1}),
                "floquet",
            ),
            ("start", json!("orbit"), "start"),
            ("mesh", json!([0.0, 1.0]), "mesh"),
            ("roots", json!(1), "roots"),
            ("lyapunov", json!(true), "lyapunov"),
            ("coefficients", json!(true), "coefficients"),
            ("switch", json!(true), "switch"),
            ("switch", json!("BPC1"), "switch_direction"),
            ("tspan", json!([0.0, 1.0]), "tspan"),
        ];
        for (key, value, want) in cases {
            let mut v = ok();
            v[key] = value;
            let msg = parse_problem(&v, &ir, Mode::Abi).unwrap_err();
            assert!(msg.contains(want), "{key}: {msg}");
        }
        for key in ["eps", "omega"] {
            let mut v = ok();
            v.as_object_mut().unwrap().remove(key);
            let msg = parse_problem(&v, &ir, Mode::Abi).unwrap_err();
            assert!(msg.starts_with(key), "{key}: {msg}");
        }
        let mut v = ok();
        v["options"] = json!({"detect": 1});
        let msg = parse_problem(&v, &ir, Mode::Abi).unwrap_err();
        assert!(msg.contains("detect"), "{msg}");
        let mut v = ok();
        v["free"] = json!(["tau", "r"]);
        assert!(parse_problem(&v, &ir, Mode::Abi).is_err());
    }

    #[test]
    fn the_delay_cycle_keys_are_errors_on_an_ode_run() {
        let ir = model2();
        for (key, value) in [
            ("eps", json!(0.05)),
            ("floquet", json!({"nhist": 6, "count": 2})),
        ] {
            let mut v = json!({"type": "LC", "free": "a", "ntst": 8, "ncol": 3});
            v[key] = value;
            let msg = parse_problem(&v, &ir, Mode::Abi).unwrap_err();
            assert!(msg.starts_with(key), "{key}: {msg}");
        }
    }
}
