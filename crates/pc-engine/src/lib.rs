//! Continuation core and problem types (EP, LP, H, LC, LPC, PD, NS).
//!
//! The model layer comes first: [`ModelEval`] evaluates the entries of a model in f64,
//! [`build`] makes one from a loaded `.ode` model, and [`EngineError`] is the error type
//! of the whole crate. On top of it, [`continue_ep`] follows an equilibrium branch with
//! pseudo-arclength continuation. [`Run`] does the same on a worker thread with poll and
//! cancel, and [`install_hook`] makes worker panics quiet and recoverable.

// Unit tests may compute references with the std functions; engine code may not (clippy.toml).
#![cfg_attr(test, allow(clippy::disallowed_methods))]

mod aot;
mod branch;
mod codim2;
mod curve2;
mod cycle;
mod dde;
mod ep;
mod error;
mod hopfcurve;
mod iterate;
mod ivp;
mod jumps;
mod locate;
mod lost;
mod lpcurve;
mod mapcurve;
mod mapfix;
mod mapiter;
mod model;
mod normal;
mod palc;
mod panic;
mod problem;
mod refine;
mod rows;
mod run;
mod switch;
mod tests_fn;

pub use aot::{AotEval, engine_kinds, entry_symbol};
pub use branch::{Branch, Extras, Options, Point, SpecialPoint, StopReason};
pub use curve2::CurveSetup;
pub use cycle::{
    AdjointResidual, AdjointSetup, AdjointSolution, CYCLE_LABELS, CollocationBasis,
    CycleBifurcation, CycleCurveStart, CycleNormalForm, CycleProblem, CycleSetup, CycleStart,
    HOM_CURVE_LABELS, HomProblem, HomStart, HomStartKind, HopfStart, InclinationFlips,
    LPC_CURVE_LABELS, LpcProblem, NCOL_RANGE, NS_CURVE_LABELS, NsProblem, PD_CURVE_LABELS,
    PdProblem, PdStart, PeriodicOrbit, adjoint_residual, continue_cycle, continue_hom_curve,
    continue_lpc_curve, continue_ns_curve, continue_pd_curve, curve_point_normal_form,
    inclination_flips, lc_point_normal_form, orient_adjoint, periodic_orbit, solve_adjoint,
};
pub use dde::{
    CharRoot, DdeBranch, DdeCycle, DdeCycleBranch, DdeCyclePoint, DdeCycleSetup, DdeCycleSpecial,
    DdeCycleStart, DdeCycleSwitch, DdeFloquet, DdeFloquetOptions, DdeHopfBranch, DdeHopfCycle,
    DdeHopfPoint, DdeHopfSpecial, DdeMeshAdapt, DdePoint, DdeSpecial, HhCase as DdeHhCase,
    HopfExtras as DdeHopfExtras, HopfHopf as DdeHopfHopf, HopfPairs as DdeHopfPairs,
    HopfSetup as DdeHopfSetup, LinearDde, Lyapunov as DdeLyapunov, Lyapunov2 as DdeLyapunov2,
    Missed as DdeMissed, OMEGA_MIN as DDE_HOPF_OMEGA_MIN, RootOptions, RootSet,
    ZeroHopf as DdeZeroHopf, characteristic_roots, check_cycle_floquet as dde_check_cycle_floquet,
    coefficient_warning as dde_coefficient_warning, continue_cycle as dde_continue_cycle,
    continue_cycle_adapt as dde_continue_cycle_adapt, continue_cycle_bpc as dde_continue_cycle_bpc,
    continue_cycle_floquet as dde_continue_cycle_floquet,
    continue_cycle_from_hopf as dde_continue_cycle_from_hopf,
    continue_cycle_switch as dde_continue_cycle_switch,
    continue_equilibrium as dde_continue_equilibrium, continue_hopf as dde_continue_hopf,
    continue_hopf_with as dde_continue_hopf_with,
    continue_hopf_with_lyapunov as dde_continue_hopf_with_lyapunov,
    correct_cycle as dde_correct_cycle, cycle_jacobian as dde_cycle_jacobian,
    cycle_residual as dde_cycle_residual, equilibrium as dde_equilibrium,
    floquet_multipliers as dde_floquet_multipliers, hopf_cycle as dde_hopf_cycle,
    hopf_hopf as dde_hopf_hopf, hopf_pairs as dde_hopf_pairs,
    kernel_in_doubt as dde_kernel_in_doubt, linearize as dde_linearize, lyapunov as dde_lyapunov,
    lyapunov2 as dde_lyapunov2, missed_unstable_roots as dde_missed_unstable_roots,
    residual as dde_residual, special_coefficients as dde_special_coefficients,
    stability as dde_stability, switch_cycle_bpc as dde_switch_cycle_bpc,
    unfolding_case as dde_unfolding_case, zero_hopf as dde_zero_hopf,
};
pub use ep::{EpProblem, EpSetup, continue_ep, equilibrium, equilibrium_degenerate};
pub use error::EngineError;
pub use hopfcurve::{HOPF_CURVE_LABELS, HopfCurveProblem, continue_hopf_curve};
pub use iterate::{IterSetup, iterate};
pub use ivp::{IvpOptions, IvpSetup, integrate};
pub use lpcurve::{LP_CURVE_LABELS, LpCurveProblem, continue_lp_curve};
pub use mapcurve::{
    CH_BRACKET_FLOOR, MAP_LP_CURVE_LABELS, MAP_NS_CURVE_LABELS, MAP_PD_CURVE_LABELS,
    MapLpPdProblem, MapNsProblem, START_RESIDUAL_MAX as MAP_CURVE_START_RESIDUAL_MAX,
    continue_map_lp_curve, continue_map_ns_curve, continue_map_pd_curve,
};
pub use mapfix::MapAsRoot;
pub use mapiter::IteratedMap;
pub use model::{
    DdeModel, Evaluator, Lowered, ModelEval, build, build_allowing_t, build_dde, check_tables,
    model_refusal,
};
pub use normal::{
    GH_NORMALIZATION, H_NORMALIZATION, LP_NORMALIZATION, first_lyapunov, fold_coefficient,
    hopf_eigenvectors, special_coefficient,
};
pub use palc::continue_branch;
pub use panic::{install_hook, payload_message, recording, take_last_panic};
pub use problem::Problem;
pub use refine::{
    BpSystem, DefiningSystem, HopfSystem, LpSystem, MAX_REFINE_ITERS, NewtonResult, NewtonStep,
    Refined, newton, refine_special, refine_specials,
};
pub use rows::ThinRule;
pub use run::{BranchRead, ModelSource, Run, RunKind, RunSpec, RunState, Status};
pub use switch::{special_index, switch_bp};
pub use tests_fn::{HopfZero, classify_h_zero};
