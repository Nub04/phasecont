//! Delay equations, step 1 of phase E9a (SPEC section 8c): the characteristic roots of a
//! linear equation with discrete delays.

mod balance;
mod branch;
mod cycle;
mod eq;
mod floquet;
mod hopf;
mod hopfhopf;
mod lyap;
mod lyap2;
mod nodes;
mod roots;
mod unclear;
mod zerohopf;

pub use branch::{DdeBranch, DdePoint, DdeSpecial, continue_equilibrium};
pub use cycle::{
    DdeCycle, DdeCycleBranch, DdeCyclePoint, DdeCycleSetup, DdeCycleSpecial, DdeCycleStart,
    DdeCycleSwitch, DdeHopfCycle, DdeMeshAdapt, check_cycle_floquet, continue_cycle,
    continue_cycle_adapt, continue_cycle_bpc, continue_cycle_floquet, continue_cycle_from_hopf,
    continue_cycle_switch, correct_cycle, cycle_jacobian, cycle_residual, hopf_cycle,
    switch_cycle_bpc,
};
pub use eq::{equilibrium, linearize, residual, stability};
pub use floquet::{DdeFloquet, DdeFloquetOptions, floquet_multipliers};
pub use hopf::{
    DdeHopfBranch, DdeHopfPoint, DdeHopfSpecial, HopfExtras, HopfPairs, HopfSetup, OMEGA_MIN,
    coefficient_warning, continue_hopf, continue_hopf_with, continue_hopf_with_lyapunov,
    hopf_pairs, special_coefficients,
};
pub use hopfhopf::{HhCase, HopfHopf, hopf_hopf, unfolding_case};
pub(crate) use lyap::RESONANCE_MIN;
pub use lyap::{Lyapunov, kernel_in_doubt, lyapunov};
pub use lyap2::{Lyapunov2, lyapunov2};
pub use zerohopf::{ZeroHopf, zero_hopf};

pub use roots::{
    CharRoot, LinearDde, Missed, RootOptions, RootSet, characteristic_roots, missed_unstable_roots,
};
