//! PROBE (branch probe-intel only): which plain models give the CPU's bits on Metal.

mod common;

use std::sync::atomic::AtomicBool;

use common::*;
use pc_ensemble::device::{Backend, list_devices};
use pc_ensemble::run::run_on;
use pc_ensemble::{Method, Precision};

#[test]
#[ignore = "probe"]
fn metal_bits_of_plain_models() {
    let list = list_devices();
    let Some(dev) = list.devices.iter().find(|d| d.backend == Backend::Metal) else {
        eprintln!("PROBE no metal device");
        return;
    };
    eprintln!("PROBE device {} ({})", dev.name, dev.driver);
    let cases: [(&str, &str, Method, f64, usize); 7] = [
        ("div", "x'=-x/3\ndone\n", Method::Rk4 { dt: 0.01 }, 3.0, 1),
        (
            "div7",
            "x'=x/7-x/3\ndone\n",
            Method::Rk4 { dt: 0.01 },
            3.0,
            1,
        ),
        ("mul", "x'=-x*0.7\ndone\n", Method::Rk4 { dt: 0.01 }, 3.0, 1),
        (
            "muladd",
            "par a=0.7\nx'=-a*x+0.3\ndone\n",
            Method::Rk4 { dt: 0.01 },
            3.0,
            1,
        ),
        (
            "vdp",
            "par mu=1.5\nx'=v\nv'=mu*(1-x*x)*v-x\ndone\n",
            Method::Rk4 { dt: 0.01 },
            3.0,
            2,
        ),
        (
            "henon",
            "x(t+1)=1-0.2*x^2+y\ny(t+1)=0.3*x\ndone\n",
            Method::Iter,
            50.0,
            2,
        ),
        ("mapdiv", "x(t+1)=x/3+1/7\ndone\n", Method::Iter, 50.0, 1),
    ];
    for (name, src, method, t1, n) in cases {
        let m = build_model(src);
        let members = 16;
        let x0: Vec<f64> = (0..members * n)
            .map(|k| 0.1 + 0.07 * (k / n) as f64 + 0.03 * (k % n) as f64)
            .collect();
        let par: &[f64] = if src.contains("par mu") {
            &[1.5]
        } else if src.contains("par a") {
            &[0.7]
        } else {
            &[]
        };
        let j = job(&m, members, &x0, par, t1, method, Precision::Single);
        let want = run(&j);
        let got = run_on(dev, &j, &AtomicBool::new(false)).expect("device run");
        let (w, g) = (bits(&want.states), bits(&got.states));
        let bad: Vec<usize> = (0..w.len()).filter(|&i| w[i] != g[i]).collect();
        eprintln!(
            "PROBE {name}: {} of {} states differ; first {:?}",
            bad.len(),
            w.len(),
            bad.first().map(|&i| (i, want.states[i], got.states[i]))
        );
    }
}
