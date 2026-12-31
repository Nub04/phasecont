//! Limit cycles: orthogonal collocation on a moving mesh of N intervals with m Gauss
//! points each (SPEC §7).

mod basis;
mod bordered;
mod codim2;
mod continuation;
mod curve;
mod fast;
mod flat_fold;
mod hom;
mod hom_adjoint;
mod lpc;
mod mesh;
mod normal;
mod ns;
mod pd;
mod problem;
#[cfg(test)]
mod test_support;

pub use basis::{CollocationBasis, NCOL_RANGE};
pub use codim2::{LPC_CURVE_LABELS, NS_CURVE_LABELS, PD_CURVE_LABELS};
pub(crate) use codim2::{
    cycle_branch_scaled, kappa_roots, nearest_pair, nearest_pair_is_complex, nontrivial,
    pair_factors, pair_product, pair_product_scaled, remove_nearest, rest_product,
    rest_product_scaled, shifted_product, shifted_product_scaled, split_factors, times_two_500,
};
pub use continuation::{CycleStart, HopfStart, PdStart, continue_cycle};
pub(crate) use continuation::{jump_reason, switched, zero_amplitude_warning};
pub use curve::CycleCurveStart;
pub(crate) use flat_fold::vertical_warning;
pub use hom::{HOM_CURVE_LABELS, HomProblem, HomStart, HomStartKind, continue_hom_curve};
pub use hom_adjoint::{
    AdjointResidual, AdjointSetup, AdjointSolution, InclinationFlips, adjoint_residual,
    inclination_flips, orient_adjoint, solve_adjoint,
};
pub use lpc::{LpcProblem, continue_lpc_curve};
pub(crate) use mesh::{interpolate, new_mesh_floored};
pub use normal::{
    CycleBifurcation, CycleNormalForm, curve_point_normal_form, lc_point_normal_form,
};
pub use ns::{NsProblem, continue_ns_curve};
pub use pd::{PdProblem, continue_pd_curve};
pub(crate) use problem::{
    CROSSED, SHRUNK, mean_free_product, passed_through_zero, phase_row, try_zeros,
};
pub use problem::{CYCLE_LABELS, CycleProblem, CycleSetup, PeriodicOrbit, periodic_orbit};
