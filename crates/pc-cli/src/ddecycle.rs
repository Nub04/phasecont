//! The `dde-cycle` command: correct a periodic orbit of a model with `delay(x,tau)` calls
//! by collocation, from a given orbit or from a Hopf point (SPEC section 8l), and with the
//! optional `floquet` key print the leading Floquet multipliers of the result (section 8m).
//! With `"branch": true` the corrected orbit is instead continued in the free parameter and
//! the command prints the points of the branch (section 8n) and its special points, with the
//! multipliers of every point when `floquet` is given (section 8o). With `branch` the key
//! `adapt` also moves the collocation mesh along the branch and prints the mesh of every point
//! (section 8p). The key `bpc` adds the `BPC` label for branch points of cycles (section 8q).
//!
//! The problem file is read by hand from a `serde_json::Value`, as for `dde-hopf`, and the
//! model is loaded through the same `load_dde`. Without `branch` the corrector reads only
//! `max_newton`, `tol_x` and `tol_f` from `options`, so the other keys of the `cont` reader
//! are refused by name instead of being accepted and ignored. With `branch` the options go
//! through the `cont` reader, except `detect` and `mesh_adapt`, which the continuation does
//! not use. The mesh moves only through `adapt`.

use std::path::Path;
use std::process::ExitCode;
use std::sync::atomic::AtomicBool;

use pc_engine::{
    DdeCycle, DdeCycleBranch, DdeCyclePoint, DdeCycleSetup, DdeCycleStart, DdeFloquet,
    DdeFloquetOptions, DdeHopfCycle, DdeMeshAdapt, DdeModel, EngineError, Evaluator, Options,
    StopReason, build_dde, dde_check_cycle_floquet, dde_continue_cycle_adapt,
    dde_continue_cycle_bpc, dde_continue_cycle_floquet, dde_continue_cycle_from_hopf,
    dde_continue_cycle_switch, dde_correct_cycle, dde_floquet_multipliers, dde_hopf_cycle,
    dde_switch_cycle_bpc,
};
use pckern::json::problem::{parse_options, with_name_kind};
use serde_json::{Value, json};

use crate::cont::stop_name;
use crate::ddeeq::{
    BAD_PROBLEM, check_keys, count, engine_error, load_dde, number, required, to_stderr,
};
use crate::ddehopf::named_numbers;
use crate::out;

/// Where the corrector starts.
#[derive(Debug, PartialEq)]
enum Start {
    /// An orbit: `u` at the base points and the period.
    Orbit { profile: Vec<f64>, period: f64 },
    /// A Hopf point of an equilibrium.
    Hopf { x0: Vec<f64>, omega: f64, eps: f64 },
}

/// The `switch` key: leave the branch at one of its `BPC` points and follow the other branch.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Switch {
    /// Index into the specials of the first run, which must be a `BPC`.
    special: usize,
    /// 1 or -1: the orientation of the run along the other branch.
    direction: f64,
}

/// What the problem file says.
#[derive(Debug)]
struct Problem {
    /// The model file, as written in the problem.
    model: String,
    /// Declared parameters to set, by name, in file order.
    params: Vec<(String, f64)>,
    /// The declared parameter that is free.
    free: String,
    ntst: usize,
    ncol: usize,
    start: Start,
    opts: Options,
    /// The multipliers to print, when the problem asks for them.
    floquet: Option<DdeFloquetOptions>,
    /// Whether to continue the orbit in the free parameter instead of printing it.
    branch: bool,
    /// Whether the mesh moves along the branch, and how often (only with `branch`).
    adapt: Option<DdeMeshAdapt>,
    /// Whether the branch labels branch points of cycles, `BPC` (only with `branch`).
    bpc: bool,
    /// Whether to switch branches at a `BPC` of the first run (only with `branch`).
    switch: Option<Switch>,
}

/// `dde-cycle`: reads the problem, runs the corrector and prints the orbit. See
/// `DDE_CYCLE_HELP` for the exit codes.
pub fn dde_cycle(problem_file: &Path) -> ExitCode {
    let shown = problem_file.display();
    let bad = |msg: String| {
        to_stderr(&format!("pc-cli: problem file {shown}: {msg}\n"));
        ExitCode::from(BAD_PROBLEM)
    };
    let text = match crate::text::read_input(problem_file) {
        Ok(t) => t,
        Err(e) => {
            to_stderr(&format!("pc-cli: cannot read problem file {shown}: {e}\n"));
            return ExitCode::from(BAD_PROBLEM);
        }
    };
    let value: Value = match serde_json::from_str(&text) {
        Ok(v) => v,
        Err(e) => return bad(format!("invalid JSON: {e}")),
    };
    crate::text::warn_repeated_keys(problem_file, &text);
    let problem = match read_problem(&value) {
        Ok(p) => p,
        Err(msg) => return bad(msg),
    };
    let (loaded, ir) = match load_dde(problem_file, &problem.model) {
        Ok(v) => v,
        Err(code) => return code,
    };
    // The declared parameters come first in `param_names`; the hidden slots follow.
    let n_user = ir.n_user_params;
    let find = |name: &str| {
        let key = name.to_lowercase();
        ir.param_names[..n_user]
            .iter()
            .position(|p| p.to_lowercase() == key)
    };
    let mut params = ir.par_values[..n_user].to_vec();
    crate::text::warn_same_parameter(&problem.params);
    for (name, value) in &problem.params {
        match find(name) {
            Some(i) => params[i] = *value,
            None => {
                return bad(with_name_kind(
                    format!("params: the model has no parameter \"{name}\""),
                    &loaded.info.symbols,
                ));
            }
        }
    }
    let Some(free) = find(&problem.free) else {
        return bad(with_name_kind(
            format!("free: the model has no parameter \"{}\"", problem.free),
            &loaded.info.symbols,
        ));
    };
    let mut model = match build_dde(&loaded.expanded, &loaded.info, Evaluator::Jit) {
        Ok(m) => m,
        Err(e) => return engine_error(&e, &shown.to_string()),
    };
    let setup = DdeCycleSetup {
        params,
        free,
        ntst: problem.ntst,
        ncol: problem.ncol,
    };
    let cancel = AtomicBool::new(false);
    if problem.branch {
        return run_branch(&mut model, setup, &problem, &cancel, &shown.to_string());
    }
    if let Some(f) = problem.floquet.as_ref()
        && let Err(e) = dde_check_cycle_floquet(&model, &setup, f)
    {
        return engine_error(&e, &shown.to_string());
    }
    let result = match &problem.start {
        Start::Orbit { profile, period } => {
            let start = DdeCycleStart {
                profile: profile.clone(),
                period: *period,
            };
            dde_correct_cycle(&mut model, &setup, &start, &problem.opts, &cancel)
        }
        Start::Hopf { x0, omega, eps } => {
            let hopf = DdeHopfCycle {
                x: x0.clone(),
                omega: *omega,
                eps: *eps,
            };
            dde_hopf_cycle(&mut model, &setup, &hopf, &problem.opts, &cancel)
        }
    };
    let cycle = match result {
        Ok(c) => c,
        Err(e) => return engine_error(&e, &shown.to_string()),
    };
    let mut value = cycle_json(&cycle, problem.ntst, problem.ncol);
    if let Some(options) = &problem.floquet {
        // The multipliers belong to the orbit that the corrector returned, at its parameter.
        let mut at = setup;
        at.params[free] = cycle.alpha;
        let orbit = DdeCycleStart {
            profile: cycle.profile.clone(),
            period: cycle.period,
        };
        match dde_floquet_multipliers(&mut model, &at, &orbit, options, &cancel) {
            Ok(f) => add_floquet(&mut value, &f),
            // The orbit passed the checks of the corrector, so what is left is the options.
            Err(EngineError::BadProblem(msg)) => {
                return engine_error(
                    &EngineError::BadProblem(format!("floquet: {msg}")),
                    &shown.to_string(),
                );
            }
            Err(e) => return engine_error(&e, &shown.to_string()),
        }
    }
    let mut text = value.to_string();
    text.push('\n');
    out(&text, 0)
}

/// `branch`: continues the orbit in the free parameter and prints the points. An orbit start
/// is corrected by the continuation at the value of `free` that `params` gives. A Hopf start
/// first goes through the Hopf corrector, which finds that value.
fn run_branch(
    model: &mut DdeModel,
    mut setup: DdeCycleSetup,
    problem: &Problem,
    cancel: &AtomicBool,
    shown: &str,
) -> ExitCode {
    // A bad `floquet` is refused before the Hopf corrector runs, as the engine refuses it
    // before it corrects an orbit start.
    if let Some(f) = problem.floquet.as_ref()
        && let Err(e) = dde_check_cycle_floquet(model, &setup, f)
    {
        return engine_error(&e, shown);
    }
    let orbit = match &problem.start {
        Start::Orbit { profile, period } => DdeCycleStart {
            profile: profile.clone(),
            period: *period,
        },
        Start::Hopf { x0, omega, eps } => {
            let hopf = DdeHopfCycle {
                x: x0.clone(),
                omega: *omega,
                eps: *eps,
            };
            match dde_hopf_cycle(model, &setup, &hopf, &problem.opts, cancel) {
                Ok(c) => {
                    setup.params[setup.free] = c.alpha;
                    DdeCycleStart {
                        profile: c.profile,
                        period: c.period,
                    }
                }
                Err(e) => return engine_error(&e, shown),
            }
        }
    };
    let floquet = problem.floquet.as_ref();
    if let Some(switch) = &problem.switch {
        return run_switch(model, &setup, &orbit, problem, switch, cancel, shown);
    }
    let from_hopf = matches!(problem.start, Start::Hopf { .. });
    let run = if from_hopf {
        let adapt = problem.adapt.as_ref();
        let (opts, bpc) = (&problem.opts, problem.bpc);
        dde_continue_cycle_from_hopf(model, &setup, &orbit, opts, floquet, adapt, bpc, cancel)
    } else if problem.bpc {
        let adapt = problem.adapt.as_ref();
        dde_continue_cycle_bpc(model, &setup, &orbit, &problem.opts, floquet, adapt, cancel)
    } else {
        match &problem.adapt {
            Some(adapt) => dde_continue_cycle_adapt(
                model,
                &setup,
                &orbit,
                &problem.opts,
                floquet,
                adapt,
                cancel,
            ),
            None => {
                dde_continue_cycle_floquet(model, &setup, &orbit, &problem.opts, floquet, cancel)
            }
        }
    };
    let branch = match run {
        Ok(b) => b,
        Err(e) => return engine_error(&e, shown),
    };
    report_stop(&branch);
    let with_floquet = problem.floquet.is_some();
    let with_mesh = problem.adapt.is_some();
    let mut text =
        branch_json(&branch, problem.ntst, problem.ncol, with_floquet, with_mesh).to_string();
    text.push('\n');
    out(&text, 0)
}

/// As `cont` does, a run that stops on an error still prints what it found, and the message
/// goes to stderr.
fn report_stop(branch: &DdeCycleBranch) {
    if let StopReason::Error(e) = &branch.stop
        && !matches!(e, EngineError::Cancelled)
    {
        to_stderr(&format!("pc-cli: {e}\n"));
    }
}

/// `switch` (SPEC section 8r): continues the orbit as `branch` does, with `BPC` labels and
/// without `floquet` and `adapt`, finds the other branch at the special point `switch.special`
/// and continues along it. The output is the second run with the key `switch`.
fn run_switch(
    model: &mut DdeModel,
    setup: &DdeCycleSetup,
    orbit: &DdeCycleStart,
    problem: &Problem,
    switch: &Switch,
    cancel: &AtomicBool,
    shown: &str,
) -> ExitCode {
    let opts = &problem.opts;
    let run = if matches!(problem.start, Start::Hopf { .. }) {
        dde_continue_cycle_from_hopf(model, setup, orbit, opts, None, None, true, cancel)
    } else {
        dde_continue_cycle_bpc(model, setup, orbit, opts, None, None, cancel)
    };
    let first = match run {
        Ok(b) => b,
        Err(e) => return engine_error(&e, shown),
    };
    report_stop(&first);
    let sw = match dde_switch_cycle_bpc(model, setup, &first, switch.special) {
        Ok(sw) => sw,
        Err(e) => return engine_error(&e, shown),
    };
    let mut opts = problem.opts.clone();
    opts.direction = switch.direction;
    let floquet = problem.floquet.as_ref();
    let second =
        match dde_continue_cycle_switch(model, setup, &sw, &opts, floquet, problem.bpc, cancel) {
            Ok(b) => b,
            Err(e) => return engine_error(&e, shown),
        };
    report_stop(&second);
    let mut value = branch_json(
        &second,
        problem.ntst,
        problem.ncol,
        problem.floquet.is_some(),
        false,
    );
    value["switch"] = json!({
        "special": switch.special,
        "alpha": sw.alpha,
        "period": sw.start.period,
    });
    let mut text = value.to_string();
    text.push('\n');
    out(&text, 0)
}

/// Adds `multipliers` (`[re, im]` pairs), `trivial_error` and their warning to the output object.
fn add_floquet(value: &mut Value, f: &DdeFloquet) {
    let pairs: Vec<Value> = f
        .multipliers
        .iter()
        .map(|&(re, im)| json!([re, im]))
        .collect();
    value["multipliers"] = Value::Array(pairs);
    value["trivial_error"] = json!(f.trivial_error);
    if let Some(warning) = &f.warning {
        value["warnings"] = json!([warning]);
    }
}

/// The output object of SPEC section 8l.
fn cycle_json(cycle: &DdeCycle, ntst: usize, ncol: usize) -> Value {
    json!({
        "alpha": cycle.alpha,
        "period": cycle.period,
        "iters": cycle.iters,
        "residual": cycle.residual,
        "ntst": ntst,
        "ncol": ncol,
        "profile": cycle.profile,
    })
}

/// Adds the multipliers of a point of a branch to its object.
fn add_point_multipliers(value: &mut Value, p: &DdeCyclePoint) {
    let pairs: Vec<Value> = p
        .multipliers
        .iter()
        .map(|&(re, im)| json!([re, im]))
        .collect();
    value["multipliers"] = Value::Array(pairs);
    value["trivial_error"] = json!(p.trivial_error);
}

/// The output object of SPEC sections 8n, 8o and 8p. The multipliers are printed only when the
/// problem asked for them, and the meshes only when it asked for `adapt`.
fn branch_json(
    branch: &DdeCycleBranch,
    ntst: usize,
    ncol: usize,
    with_floquet: bool,
    with_mesh: bool,
) -> Value {
    let points: Vec<Value> = branch
        .points
        .iter()
        .map(|p| {
            let mut v = json!({
                "alpha": p.alpha,
                "period": p.period,
                "profile": p.profile,
                "h": p.h,
                "iters": p.newton_iters,
            });
            if with_floquet {
                add_point_multipliers(&mut v, p);
            }
            if with_mesh {
                v["mesh"] = json!(p.mesh);
            }
            v
        })
        .collect();
    let specials: Vec<Value> = branch
        .specials
        .iter()
        .map(|s| {
            let mut v = json!({
                "label": s.label,
                "index": s.index,
                "alpha": s.point.alpha,
                "period": s.point.period,
                "profile": s.point.profile,
            });
            if with_floquet {
                add_point_multipliers(&mut v, &s.point);
            }
            if with_mesh {
                v["mesh"] = json!(s.point.mesh);
            }
            v
        })
        .collect();
    json!({
        "ntst": ntst,
        "ncol": ncol,
        "stop": stop_name(&branch.stop),
        "points": points,
        "specials": specials,
        "warnings": branch.warnings,
    })
}

/// The keys of `options` that the corrector reads.
const OPTION_KEYS: [&str; 3] = ["max_newton", "tol_x", "tol_f"];

/// Refuses every key of `options` that the corrector does not read, so that a key of the
/// `cont` reader is not accepted and then ignored.
fn check_options(options: &Value) -> Result<(), String> {
    let Some(map) = options.as_object() else {
        // `parse_options` names the type error.
        return Ok(());
    };
    match map.keys().find(|k| !OPTION_KEYS.contains(&k.as_str())) {
        Some(key) => Err(format!(
            "options.{key}: dde-cycle reads only max_newton, tol_x and tol_f"
        )),
        None => Ok(()),
    }
}

/// Refuses the keys of `options` that the continuation of a cycle does not use, so that they
/// are not accepted and then ignored. The rest goes to the `cont` reader.
fn check_branch_options(options: &Value) -> Result<(), String> {
    let Some(map) = options.as_object() else {
        // `parse_options` names the type error.
        return Ok(());
    };
    if map.contains_key("detect") {
        return Err("options.detect: the continuation of a cycle does not use it".to_string());
    }
    if map.contains_key("mesh_adapt") {
        return Err(
            "options.mesh_adapt: the continuation of a cycle does not use it; \
             the key \"adapt\" moves the mesh"
                .to_string(),
        );
    }
    Ok(())
}

/// Reads `branch`: a JSON boolean, false when the key is absent.
fn read_branch(obj: &serde_json::Map<String, Value>) -> Result<bool, String> {
    match obj.get("branch") {
        None => Ok(false),
        Some(Value::Bool(b)) => Ok(*b),
        Some(_) => Err("\"branch\" must be true or false".to_string()),
    }
}

/// Reads `bpc`: a JSON boolean, false when the key is absent.
fn read_bpc(obj: &serde_json::Map<String, Value>) -> Result<bool, String> {
    match obj.get("bpc") {
        None => Ok(false),
        Some(Value::Bool(b)) => Ok(*b),
        Some(_) => Err("\"bpc\" must be true or false".to_string()),
    }
}

/// Reads an array of numbers.
fn numbers(value: &Value, key: &str) -> Result<Vec<f64>, String> {
    value
        .as_array()
        .ok_or_else(|| format!("\"{key}\" must be an array of numbers"))?
        .iter()
        .map(|v| number(v, key))
        .collect()
}

/// Reads the `orbit` object: `profile` and `period`, both required.
fn read_orbit(value: &Value) -> Result<Start, String> {
    let obj = value.as_object().ok_or_else(|| {
        "\"orbit\" must be an object with the keys \"profile\" and \"period\"".to_string()
    })?;
    check_keys(obj, &["profile", "period"], "\"orbit\"")?;
    let named = |e: String| format!("\"orbit\": {e}");
    let profile = numbers(required(obj, "profile", "\"orbit\"")?, "profile").map_err(named)?;
    let period = number(required(obj, "period", "\"orbit\"")?, "period").map_err(named)?;
    Ok(Start::Orbit { profile, period })
}

/// Reads the `hopf` object: `x0`, `omega` and `eps`, all required. `eps` has no default.
fn read_hopf(value: &Value) -> Result<Start, String> {
    let obj = value.as_object().ok_or_else(|| {
        "\"hopf\" must be an object with the keys \"x0\", \"omega\" and \"eps\"".to_string()
    })?;
    check_keys(obj, &["x0", "omega", "eps"], "\"hopf\"")?;
    let named = |e: String| format!("\"hopf\": {e}");
    let x0 = numbers(required(obj, "x0", "\"hopf\"")?, "x0").map_err(named)?;
    let omega = number(required(obj, "omega", "\"hopf\"")?, "omega").map_err(named)?;
    let eps = number(required(obj, "eps", "\"hopf\"")?, "eps").map_err(named)?;
    Ok(Start::Hopf { x0, omega, eps })
}

/// Reads the `floquet` object: `nhist` and `count`, both required integers of at least 1.
/// Their upper limits depend on the model and are checked by the engine.
fn read_floquet(value: &Value) -> Result<DdeFloquetOptions, String> {
    let obj = value.as_object().ok_or_else(|| {
        "\"floquet\" must be an object with the keys \"nhist\" and \"count\"".to_string()
    })?;
    check_keys(obj, &["nhist", "count"], "\"floquet\"")?;
    let named = |e: String| format!("\"floquet\": {e}");
    let at_least_one = |key: &str| -> Result<usize, String> {
        let n = count(required(obj, key, "\"floquet\"")?, key).map_err(named)?;
        if n < 1 {
            return Err(named(format!("\"{key}\" must be at least 1")));
        }
        Ok(n)
    };
    Ok(DdeFloquetOptions {
        nhist: at_least_one("nhist")?,
        count: at_least_one("count")?,
    })
}

/// Reads the `adapt` object: `every`, a required integer of at least 1 with no default.
fn read_adapt(value: &Value) -> Result<DdeMeshAdapt, String> {
    let obj = value
        .as_object()
        .ok_or_else(|| "\"adapt\" must be an object with the key \"every\"".to_string())?;
    check_keys(obj, &["every"], "\"adapt\"")?;
    let named = |e: String| format!("\"adapt\": {e}");
    let every = count(required(obj, "every", "\"adapt\"")?, "every").map_err(named)?;
    if every < 1 {
        return Err(named("\"every\" must be at least 1".to_string()));
    }
    Ok(DdeMeshAdapt { every })
}

/// Reads the `switch` object: `special`, a non-negative integer, and `direction`, 1 or -1, both
/// required. Whether `special` is the index of a `BPC` is checked by the engine.
fn read_switch(value: &Value) -> Result<Switch, String> {
    let obj = value.as_object().ok_or_else(|| {
        "\"switch\" must be an object with the keys \"special\" and \"direction\"".to_string()
    })?;
    check_keys(obj, &["special", "direction"], "\"switch\"")?;
    let named = |e: String| format!("\"switch\": {e}");
    let special = count(required(obj, "special", "\"switch\"")?, "special").map_err(named)?;
    let direction =
        number(required(obj, "direction", "\"switch\"")?, "direction").map_err(named)?;
    if direction != 1.0 && direction != -1.0 {
        return Err(named("\"direction\" must be 1 or -1".to_string()));
    }
    Ok(Switch { special, direction })
}

/// Reads the problem object. The parameter names, the length of the profile and `x0` and the
/// ranges of `ntst`, `ncol`, `omega`, `eps` and `period` are checked against the model by the
/// engine.
fn read_problem(value: &Value) -> Result<Problem, String> {
    let obj = value
        .as_object()
        .ok_or_else(|| "the problem must be a JSON object".to_string())?;
    check_keys(
        obj,
        &[
            "model", "params", "free", "ntst", "ncol", "orbit", "hopf", "options", "floquet",
            "branch", "adapt", "bpc", "switch",
        ],
        "problem",
    )?;
    let model = required(obj, "model", "problem")?
        .as_str()
        .ok_or_else(|| "\"model\" must be a string".to_string())?
        .to_string();
    let given = required(obj, "params", "problem")?
        .as_object()
        .ok_or_else(|| "\"params\" must be an object of numbers by parameter name".to_string())?;
    let params = named_numbers(given)?;
    let free = required(obj, "free", "problem")?
        .as_str()
        .ok_or_else(|| "\"free\" must be the name of one declared parameter".to_string())?
        .to_string();
    let ntst = count(required(obj, "ntst", "problem")?, "ntst")?;
    let ncol = count(required(obj, "ncol", "problem")?, "ncol")?;
    let start = match (obj.get("orbit"), obj.get("hopf")) {
        (Some(v), None) => read_orbit(v)?,
        (None, Some(v)) => read_hopf(v)?,
        (Some(_), Some(_)) => {
            return Err("problem: give one of \"orbit\" and \"hopf\", not both".to_string());
        }
        (None, None) => {
            return Err("problem: give one of \"orbit\" and \"hopf\"".to_string());
        }
    };
    let branch = read_branch(obj)?;
    let bpc = read_bpc(obj)?;
    if bpc && !branch {
        return Err(
            "\"bpc\" labels branch points along a branch and needs \"branch\": true".to_string(),
        );
    }
    let opts = match obj.get("options") {
        None => Options::default(),
        Some(v) => {
            if branch {
                check_branch_options(v)?;
            } else {
                check_options(v)?;
            }
            parse_options(v)?
        }
    };
    let floquet = obj.get("floquet").map(read_floquet).transpose()?;
    let adapt = obj.get("adapt").map(read_adapt).transpose()?;
    if adapt.is_some() && !branch {
        return Err(
            "\"adapt\" moves the mesh along a branch and needs \"branch\": true".to_string(),
        );
    }
    if adapt.is_some() && ntst < 2 {
        return Err("\"adapt\": the mesh needs \"ntst\" of at least 2".to_string());
    }
    let switch = obj.get("switch").map(read_switch).transpose()?;
    if switch.is_some() && !branch {
        return Err(
            "\"switch\" follows the other branch at a BPC of a branch and needs \"branch\": true"
                .to_string(),
        );
    }
    if switch.is_some() && adapt.is_some() {
        return Err(
            "\"switch\" cannot be combined with \"adapt\": the switch needs the uniform mesh"
                .to_string(),
        );
    }
    Ok(Problem {
        model,
        params,
        free,
        ntst,
        ncol,
        start,
        opts,
        floquet,
        branch,
        adapt,
        bpc,
        switch,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(text: &str) -> Result<Problem, String> {
        read_problem(&serde_json::from_str(text).unwrap())
    }

    const ORBIT: &str = r#"{"model":"m.ode","params":{"tau":1.5},"free":"tau","ntst":4,
        "ncol":3,"orbit":{"profile":[0.0,1.0],"period":6.0},
        "options":{"max_newton":30}}"#;

    const HOPF: &str = r#"{"model":"m.ode","params":{"tau":1.3},"free":"tau","ntst":4,
        "ncol":3,"hopf":{"x0":[0.0],"omega":0.95,"eps":0.01}}"#;

    #[test]
    fn a_good_orbit_problem_reads() {
        let p = read(ORBIT).unwrap();
        assert_eq!(p.model, "m.ode");
        assert_eq!(p.params, [("tau".to_string(), 1.5)]);
        assert_eq!(p.free, "tau");
        assert_eq!((p.ntst, p.ncol), (4, 3));
        assert_eq!(
            p.start,
            Start::Orbit {
                profile: vec![0.0, 1.0],
                period: 6.0
            }
        );
        assert_eq!(p.opts.max_newton, 30);
    }

    #[test]
    fn a_good_hopf_problem_reads() {
        let p = read(HOPF).unwrap();
        assert_eq!(
            p.start,
            Start::Hopf {
                x0: vec![0.0],
                omega: 0.95,
                eps: 0.01
            }
        );
        assert_eq!(p.opts.max_newton, Options::default().max_newton);
    }

    #[test]
    fn exactly_one_start_is_needed() {
        let both = ORBIT.replace(
            "\"options\"",
            "\"hopf\":{\"x0\":[0.0],\"omega\":1,\"eps\":0.1},\"options\"",
        );
        let msg = read(&both).unwrap_err();
        assert!(msg.contains("not both"), "{msg}");
        let neither = HOPF.replace(
            "\"hopf\":{\"x0\":[0.0],\"omega\":0.95,\"eps\":0.01}",
            "\"options\":{}",
        );
        let msg = read(&neither).unwrap_err();
        assert!(msg.contains("one of"), "{msg}");
    }

    #[test]
    fn missing_and_unknown_keys_name_the_key() {
        for key in ["model", "params", "free", "ntst", "ncol"] {
            let mut v: Value = serde_json::from_str(ORBIT).unwrap();
            v.as_object_mut().unwrap().remove(key);
            let msg = read_problem(&v).unwrap_err();
            assert!(msg.contains(&format!("missing key \"{key}\"")), "{msg}");
        }
        for key in ["profile", "period"] {
            let mut v: Value = serde_json::from_str(ORBIT).unwrap();
            v["orbit"].as_object_mut().unwrap().remove(key);
            let msg = read_problem(&v).unwrap_err();
            assert!(msg.contains(&format!("missing key \"{key}\"")), "{msg}");
        }
        for key in ["x0", "omega", "eps"] {
            let mut v: Value = serde_json::from_str(HOPF).unwrap();
            v["hopf"].as_object_mut().unwrap().remove(key);
            let msg = read_problem(&v).unwrap_err();
            assert!(msg.contains(&format!("missing key \"{key}\"")), "{msg}");
        }
        let extra = ORBIT.replace("\"ncol\":3,", "\"ncol\":3,\"nn\":3,");
        assert!(read(&extra).unwrap_err().contains("unknown key \"nn\""));
        let inner = ORBIT.replace("\"period\":6.0", "\"period\":6.0,\"eps\":1");
        assert!(read(&inner).unwrap_err().contains("unknown key \"eps\""));
    }

    #[test]
    fn the_floquet_key_is_optional_and_reads_both_members() {
        assert_eq!(read(ORBIT).unwrap().floquet, None);
        let with = ORBIT.replace(
            "\"options\"",
            "\"floquet\":{\"nhist\":16,\"count\":4},\"options\"",
        );
        assert_eq!(
            read(&with).unwrap().floquet,
            Some(DdeFloquetOptions {
                nhist: 16,
                count: 4
            })
        );
        // It also works next to a Hopf start.
        let hopf = HOPF.replace("\"hopf\"", "\"floquet\":{\"nhist\":8,\"count\":2},\"hopf\"");
        assert_eq!(read(&hopf).unwrap().floquet.map(|f| f.count), Some(2));
    }

    #[test]
    fn a_malformed_floquet_key_names_floquet() {
        let at =
            |body: &str| ORBIT.replace("\"options\"", &format!("\"floquet\":{body},\"options\""));
        let bad = [
            "true",
            "null",
            "[16,4]",
            "\"nhist\"",
            "{}",
            "{\"nhist\":16}",
            "{\"count\":4}",
            "{\"nhist\":16,\"count\":4,\"tol\":1}",
            "{\"nhist\":16.5,\"count\":4}",
            "{\"nhist\":16,\"count\":2.0e0}",
            "{\"nhist\":0,\"count\":4}",
            "{\"nhist\":16,\"count\":0}",
            "{\"nhist\":-1,\"count\":4}",
            "{\"nhist\":16,\"count\":\"4\"}",
        ];
        for body in bad {
            let msg = read(&at(body)).unwrap_err();
            assert!(msg.contains("\"floquet\""), "{body}: {msg}");
        }
    }

    #[test]
    fn the_adapt_key_is_optional_and_needs_branch() {
        assert_eq!(read(ORBIT).unwrap().adapt, None);
        let on = ORBIT.replace("\"options\"", "\"branch\":true,\"options\"");
        assert_eq!(read(&on).unwrap().adapt, None);
        let with = on.replace("\"options\"", "\"adapt\":{\"every\":3},\"options\"");
        assert_eq!(read(&with).unwrap().adapt, Some(DdeMeshAdapt { every: 3 }));
        // It also works next to a Hopf start and next to `floquet`.
        let hopf = HOPF.replace(
            "\"hopf\"",
            "\"branch\":true,\"adapt\":{\"every\":1},\"hopf\"",
        );
        assert_eq!(read(&hopf).unwrap().adapt, Some(DdeMeshAdapt { every: 1 }));
        let both = with.replace(
            "\"options\"",
            "\"floquet\":{\"nhist\":8,\"count\":2},\"options\"",
        );
        let p = read(&both).unwrap();
        assert!(p.adapt.is_some() && p.floquet.is_some());
        // Without `branch`, with `branch` false and with `ntst` 1 it is refused by name.
        let no_branch = ORBIT.replace("\"options\"", "\"adapt\":{\"every\":3},\"options\"");
        let off = ORBIT.replace(
            "\"options\"",
            "\"branch\":false,\"adapt\":{\"every\":3},\"options\"",
        );
        let one = with.replace("\"ntst\":4", "\"ntst\":1");
        let hopf_no_branch = HOPF.replace("\"hopf\"", "\"adapt\":{\"every\":3},\"hopf\"");
        for text in [no_branch, off, one, hopf_no_branch] {
            let msg = read(&text).unwrap_err();
            assert!(msg.contains("\"adapt\""), "{text}: {msg}");
        }
    }

    #[test]
    fn a_malformed_adapt_key_names_adapt() {
        let on = ORBIT.replace("\"options\"", "\"branch\":true,\"options\"");
        let at = |body: &str| on.replace("\"options\"", &format!("\"adapt\":{body},\"options\""));
        let bad = [
            "true",
            "null",
            "3",
            "[3]",
            "\"every\"",
            "{}",
            "{\"every\":3,\"tol\":1}",
            "{\"every\":3.5}",
            "{\"every\":2.0e0}",
            "{\"every\":0}",
            "{\"every\":-1}",
            "{\"every\":\"3\"}",
            "{\"every\":null}",
        ];
        for body in bad {
            let msg = read(&at(body)).unwrap_err();
            assert!(msg.contains("\"adapt\""), "{body}: {msg}");
        }
    }

    #[test]
    fn wrong_types_name_the_key() {
        let cases = [
            (
                ORBIT.replace("\"free\":\"tau\"", "\"free\":[\"tau\"]"),
                "\"free\"",
            ),
            (ORBIT.replace("\"ntst\":4", "\"ntst\":-1"), "\"ntst\""),
            (ORBIT.replace("\"ncol\":3", "\"ncol\":2.5"), "\"ncol\""),
            (ORBIT.replace("[0.0,1.0]", "1.0"), "\"profile\""),
            (ORBIT.replace("[0.0,1.0]", "[\"a\"]"), "\"profile\""),
            (ORBIT.replace("6.0", "\"long\""), "\"period\""),
            (
                ORBIT.replace("{\"profile\":[0.0,1.0],\"period\":6.0}", "[1]"),
                "\"orbit\"",
            ),
            (HOPF.replace("0.01", "\"small\""), "\"eps\""),
            (HOPF.replace("[0.0]", "0.0"), "\"x0\""),
            (HOPF.replace("0.95", "null"), "\"omega\""),
            (
                HOPF.replace("{\"x0\":[0.0],\"omega\":0.95,\"eps\":0.01}", "3"),
                "\"hopf\"",
            ),
            (ORBIT.replace("{\"tau\":1.5}", "[1]"), "\"params\""),
        ];
        for (text, key) in cases {
            let msg = read(&text).unwrap_err();
            assert!(msg.contains(key), "{text}: {msg}");
        }
        assert!(read("[1]").unwrap_err().contains("JSON object"));
    }

    #[test]
    fn options_the_corrector_does_not_read_are_refused() {
        for key in [
            "hmax",
            "h0",
            "hmin",
            "max_steps",
            "direction",
            "bounds",
            "detect",
            "mesh_adapt",
        ] {
            let text = ORBIT.replace("\"max_newton\":30", &format!("\"{key}\":1"));
            let msg = read(&text).unwrap_err();
            assert!(msg.contains(&format!("options.{key}")), "{key}: {msg}");
        }
        for key in OPTION_KEYS {
            let text = ORBIT.replace("\"max_newton\":30", &format!("\"{key}\":5"));
            assert!(read(&text).is_ok(), "{key}");
        }
        let unknown = ORBIT.replace("\"max_newton\":30", "\"nope\":1");
        assert!(read(&unknown).unwrap_err().contains("nope"));
    }

    #[test]
    fn the_branch_key_is_optional_and_a_boolean() {
        assert!(!read(ORBIT).unwrap().branch);
        let on = ORBIT.replace("\"options\"", "\"branch\":true,\"options\"");
        assert!(read(&on).unwrap().branch);
        let off = ORBIT.replace("\"options\"", "\"branch\":false,\"options\"");
        assert!(!read(&off).unwrap().branch);
        for body in ["null", "\"yes\"", "1", "[true]", "{}"] {
            let text = ORBIT.replace("\"options\"", &format!("\"branch\":{body},\"options\""));
            let msg = read(&text).unwrap_err();
            assert!(msg.contains("\"branch\""), "{body}: {msg}");
        }
        // It also works next to a Hopf start.
        let hopf = HOPF.replace("\"hopf\"", "\"branch\":true,\"hopf\"");
        assert!(read(&hopf).unwrap().branch);
    }

    #[test]
    fn the_bpc_key_is_optional_a_boolean_and_needs_branch() {
        let branch = ORBIT.replace("\"options\"", "\"branch\":true,\"options\"");
        assert!(!read(&branch).unwrap().bpc);
        let on = branch.replace("\"options\"", "\"bpc\":true,\"options\"");
        assert!(read(&on).unwrap().bpc);
        let off = branch.replace("\"options\"", "\"bpc\":false,\"options\"");
        assert!(!read(&off).unwrap().bpc);
        for body in ["null", "\"yes\"", "1", "[true]", "{}"] {
            let text = branch.replace("\"options\"", &format!("\"bpc\":{body},\"options\""));
            let msg = read(&text).unwrap_err();
            assert!(msg.contains("\"bpc\""), "{body}: {msg}");
        }
        // `bpc` labels points along a branch, so it needs `branch`; `false` is a no-op.
        let alone = ORBIT.replace("\"options\"", "\"bpc\":true,\"options\"");
        let msg = read(&alone).unwrap_err();
        assert!(
            msg.contains("\"bpc\"") && msg.contains("\"branch\""),
            "{msg}"
        );
        let alone_off = ORBIT.replace("\"options\"", "\"bpc\":false,\"options\"");
        assert!(!read(&alone_off).unwrap().bpc);
        // It also works next to a Hopf start.
        let hopf = HOPF.replace("\"hopf\"", "\"branch\":true,\"bpc\":true,\"hopf\"");
        assert!(read(&hopf).unwrap().bpc);
    }

    /// `ORBIT` with `branch` and the given text of the `switch` key.
    fn with_switch(body: &str) -> String {
        ORBIT.replace(
            "\"options\"",
            &format!("\"branch\":true,\"switch\":{body},\"options\""),
        )
    }

    #[test]
    fn the_switch_key_is_optional_and_reads_both_members() {
        let branch = ORBIT.replace("\"options\"", "\"branch\":true,\"options\"");
        assert!(read(&branch).unwrap().switch.is_none());
        let p = read(&with_switch("{\"special\":2,\"direction\":-1}")).unwrap();
        assert_eq!(
            p.switch,
            Some(Switch {
                special: 2,
                direction: -1.0
            })
        );
        let p = read(&with_switch("{\"special\":0,\"direction\":1}")).unwrap();
        assert_eq!(
            p.switch,
            Some(Switch {
                special: 0,
                direction: 1.0
            })
        );
        // `1.0` and `-1.0` are the same numbers as `1` and `-1`.
        let p = read(&with_switch("{\"special\":0,\"direction\":-1.0}")).unwrap();
        assert_eq!(p.switch.map(|s| s.direction), Some(-1.0));
        // It goes with `bpc`, `floquet` and a Hopf start.
        let both = ORBIT.replace(
            "\"options\"",
            "\"branch\":true,\"bpc\":true,\"floquet\":{\"nhist\":8,\"count\":2},\
             \"switch\":{\"special\":0,\"direction\":1},\"options\"",
        );
        let p = read(&both).unwrap();
        assert!(p.bpc && p.floquet.is_some() && p.switch.is_some());
        let hopf = HOPF.replace(
            "\"hopf\"",
            "\"branch\":true,\"switch\":{\"special\":0,\"direction\":1},\"hopf\"",
        );
        assert!(read(&hopf).unwrap().switch.is_some());
    }

    #[test]
    fn a_malformed_switch_key_names_switch() {
        for (what, body) in [
            ("null", "null"),
            ("a string", "\"BPC1\""),
            ("an array", "[0,1]"),
            ("a number", "1"),
            ("empty", "{}"),
            ("no direction", "{\"special\":0}"),
            ("no special", "{\"direction\":1}"),
            ("unknown key", "{\"special\":0,\"direction\":1,\"tol\":1}"),
            ("special negative", "{\"special\":-1,\"direction\":1}"),
            ("special fraction", "{\"special\":0.5,\"direction\":1}"),
            ("special string", "{\"special\":\"0\",\"direction\":1}"),
            ("special null", "{\"special\":null,\"direction\":1}"),
            ("direction zero", "{\"special\":0,\"direction\":0}"),
            ("direction two", "{\"special\":0,\"direction\":2}"),
            (
                "direction near one",
                "{\"special\":0,\"direction\":0.99999}",
            ),
            ("direction string", "{\"special\":0,\"direction\":\"1\"}"),
            ("direction null", "{\"special\":0,\"direction\":null}"),
            ("direction bool", "{\"special\":0,\"direction\":true}"),
        ] {
            let msg = read(&with_switch(body)).unwrap_err();
            assert!(msg.contains("\"switch\""), "{what}: {msg}");
        }
        // The member that is wrong is named too.
        let msg = read(&with_switch("{\"special\":0}")).unwrap_err();
        assert!(msg.contains("\"direction\""), "{msg}");
        let msg = read(&with_switch("{\"special\":0,\"direction\":2}")).unwrap_err();
        assert!(msg.contains("1 or -1"), "{msg}");
    }

    #[test]
    fn the_switch_key_needs_branch_and_refuses_adapt() {
        let good = "\"switch\":{\"special\":0,\"direction\":1}";
        let alone = ORBIT.replace("\"options\"", &format!("{good},\"options\""));
        let msg = read(&alone).unwrap_err();
        assert!(
            msg.contains("\"switch\"") && msg.contains("\"branch\""),
            "{msg}"
        );
        let off = ORBIT.replace(
            "\"options\"",
            &format!("\"branch\":false,{good},\"options\""),
        );
        let msg = read(&off).unwrap_err();
        assert!(
            msg.contains("\"switch\"") && msg.contains("\"branch\""),
            "{msg}"
        );
        let adapt = ORBIT.replace(
            "\"options\"",
            &format!("\"branch\":true,{good},\"adapt\":{{\"every\":2}},\"options\""),
        );
        let msg = read(&adapt).unwrap_err();
        assert!(
            msg.contains("\"switch\"") && msg.contains("\"adapt\""),
            "{msg}"
        );
    }

    #[test]
    fn a_branch_run_reads_the_continuation_options() {
        let text = ORBIT.replace(
            "\"max_newton\":30",
            "\"max_newton\":30,\"hmax\":0.2,\"max_steps\":50,\"bounds\":[0.5,2.0],\"direction\":-1",
        );
        // Without `branch` the extra keys are refused.
        assert!(read(&text).unwrap_err().contains("options."));
        let on = text.replace("\"options\"", "\"branch\":true,\"options\"");
        let p = read(&on).unwrap();
        assert_eq!(p.opts.hmax, 0.2);
        assert_eq!(p.opts.max_steps, 50);
        assert_eq!(p.opts.bounds, (0.5, 2.0));
        assert_eq!(p.opts.direction, -1.0);
        assert_eq!(p.opts.max_newton, 30);
    }

    #[test]
    fn a_branch_run_refuses_what_the_continuation_does_not_use() {
        let on = ORBIT.replace("\"options\"", "\"branch\":true,\"options\"");
        for (body, key) in [
            ("\"detect\":{\"lp\":true}", "options.detect"),
            ("\"detect\":{}", "options.detect"),
            ("\"mesh_adapt\":3", "options.mesh_adapt"),
        ] {
            let text = on.replace("\"max_newton\":30", body);
            let msg = read(&text).unwrap_err();
            assert!(msg.contains(key), "{body}: {msg}");
        }
        // The refusal of `mesh_adapt` points to the key that moves the mesh.
        let text = on.replace("\"max_newton\":30", "\"mesh_adapt\":3");
        assert!(read(&text).unwrap_err().contains("\"adapt\""));
        // `floquet` goes with `branch` (SPEC section 8o) and a bad value still names the key.
        let with_floquet = on.replace(
            "\"options\"",
            "\"floquet\":{\"nhist\":8,\"count\":2},\"options\"",
        );
        let p = read(&with_floquet).unwrap();
        assert!(p.branch);
        assert_eq!(p.floquet.map(|f| (f.nhist, f.count)), Some((8, 2)));
        let bad_floquet = on.replace("\"options\"", "\"floquet\":{\"nhist\":8},\"options\"");
        assert!(read(&bad_floquet).unwrap_err().contains("\"floquet\""));
        // The cont reader still checks the values.
        let bad = on.replace("\"max_newton\":30", "\"hmax\":-1");
        assert!(read(&bad).unwrap_err().contains("options.hmax"));
    }
}
