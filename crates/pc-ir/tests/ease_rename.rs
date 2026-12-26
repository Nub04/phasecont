//! A rename that `pc_ode::refs` accepts leaves every number of the model as it
//! was. Every `.ode` file of the repository and a few hostile models are
//! renamed, one name at a time, to fresh names and to names that could change
//! how a line reads; the renamed text is loaded and lowered again, and its
//! right sides, aux quantities, initial values and parameter values are
//! compared bit for bit.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use pc_ir::lower;
use pc_ode::{Expanded, FileId, SourceLoader, SourceMap, SymbolKind, load_expanded, refs};

/// Reads includes relative to the including file; `edited` comes first.
struct Files<'a> {
    edited: &'a HashMap<String, String>,
}

impl SourceLoader for Files<'_> {
    fn load(&mut self, _: FileId, from: &str, path: &str) -> Result<(String, String), String> {
        let folder = from.rsplit_once('/').map_or("", |(dir, _)| dir);
        let name = if folder.is_empty() {
            path.to_string()
        } else {
            format!("{folder}/{path}")
        };
        if let Some(text) = self.edited.get(&name) {
            return Ok((name, text.clone()));
        }
        match std::fs::read_to_string(&name) {
            Ok(text) => Ok((name, text)),
            Err(e) => Err(e.to_string()),
        }
    }
}

fn load(name: &str, text: &str, edited: &HashMap<String, String>) -> (Expanded, SourceMap) {
    let mut map = SourceMap::new();
    let file = map.add(name, text);
    let model = load_expanded(file, &mut map, &mut Files { edited });
    (model, map)
}

/// The names of a lowered model and the numbers it gives at three points.
struct Numbers {
    names: Vec<String>,
    bits: Vec<u64>,
}

fn numbers(model: &Expanded) -> Option<Numbers> {
    if model.info.simulation_only {
        return None;
    }
    let ir = lower(&model.expanded, &model.info).ok()?;
    let outputs: Vec<_> = ir.f.iter().chain(&ir.aux).copied().collect();
    let mut bits: Vec<u64> = ir
        .init
        .iter()
        .chain(&ir.par_values)
        .map(|v| v.to_bits())
        .collect();
    for point in 0..3 {
        let x: Vec<f64> = (0..ir.n())
            .map(|i| 0.3 + 0.41 * ((i * 7 + point * 3) % 11) as f64 - 1.7)
            .collect();
        let mut p = ir.par_values.clone();
        p.push(0.25 + point as f64);
        let mut out = vec![0.0; outputs.len()];
        pc_ir::eval::eval(&ir.dag, &outputs, &x, &p, &[], &mut out);
        bits.extend(out.iter().map(|v| v.to_bits()));
    }
    let names = ir
        .state_names
        .iter()
        .chain(&ir.param_names)
        .chain(&ir.aux_names)
        .cloned()
        .chain(model.info.only.iter().cloned())
        .collect();
    Some(Numbers { names, bits })
}

#[derive(Default, Debug)]
struct Count {
    models: usize,
    accepted: usize,
    refused: usize,
}

/// Renames every name of the model of `name` to each of `new_names` and checks
/// the ones that are accepted.
fn check_model(name: &str, text: &str, count: &mut Count) {
    let none = HashMap::new();
    let (model, map) = load(name, text, &none);
    let Some(before) = numbers(&model) else {
        return;
    };
    count.models += 1;
    // Where each name is declared, and the parameters of the functions.
    let mut places: Vec<(pc_ode::Span, String)> = model
        .info
        .symbols
        .iter()
        .map(|s| (s.name.span, s.name.key().to_string()))
        .collect();
    for stmt in &model.expanded.statements {
        if let pc_ode::StmtKind::Function { params, .. } = &stmt.kind {
            places.extend(params.iter().map(|p| (p.span, p.key().to_string())));
        }
    }
    places.sort_by_key(|p| (p.0.file.0, p.0.start()));
    places.dedup();
    // A large model has many names; its first ones tell enough.
    places.truncate(40);
    let other = model
        .info
        .symbols
        .iter()
        .find(|s| matches!(s.kind, SymbolKind::State(_)))
        .map_or_else(|| "x".to_string(), |s| s.name.text.to_string());
    for (span, key) in places {
        let word = &map.text(span.file)[span.start()..span.end()];
        let Ok(target) = refs::target(&model, span.file, span.start(), word) else {
            continue;
        };
        let upper = key.to_ascii_uppercase();
        let fresh = "zq9x";
        for new in [
            fresh, &upper, &other, "e1", "done", "par", "init", "d", "p", "aux", "set", "total",
            "xp", "j", "arg2", "heav",
        ] {
            let Ok(spans) = refs::rename(&model, &map, &target, new) else {
                count.refused += 1;
                continue;
            };
            let mut edited = HashMap::new();
            for i in 0..map.file_count() as u32 {
                let file = FileId(i);
                let mut text = map.text(file).to_string();
                for s in spans.iter().rev().filter(|s| s.file == file) {
                    text.replace_range(s.start()..s.end(), new);
                }
                edited.insert(map.name(file).to_string(), text);
            }
            let (after, after_map) = load(name, &edited[name], &edited);
            let checked = refs::check_renamed(&model, &after, &after_map, &target.key, new);
            if let Err(why) = checked {
                // A fresh name reads like any other, so a refusal of the
                // loaded model means that a place was missed.
                assert!(
                    new != fresh && !new.eq_ignore_ascii_case(&key),
                    "{name}: {key} -> {new}: {why}\n{}",
                    edited[name]
                );
                count.refused += 1;
                continue;
            }
            count.accepted += 1;
            let after =
                numbers(&after).unwrap_or_else(|| panic!("{name}: {key} -> {new}: does not lower"));
            let shown = || format!("{name}: {key} -> {new}\n{}", edited[name]);
            assert_eq!(after.bits, before.bits, "{}", shown());
            assert_eq!(after.names.len(), before.names.len(), "{}", shown());
            for (a, b) in after.names.iter().zip(&before.names) {
                assert!(
                    a == b || (b.eq_ignore_ascii_case(&key) && a.eq_ignore_ascii_case(new)),
                    "{}: {b} became {a}",
                    shown()
                );
            }
        }
    }
}

fn ode_files(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for path in entries.flatten().map(|e| e.path()) {
        if path.is_dir() {
            let name = path.file_name().unwrap_or_default().to_string_lossy();
            if name != "target" && !name.starts_with('.') {
                ode_files(&path, out);
            }
        } else if path.extension().is_some_and(|x| x == "ode") {
            out.push(path);
        }
    }
}

#[test]
fn renaming_in_the_models_of_the_repository_keeps_every_number() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let mut files = Vec::new();
    ode_files(&root, &mut files);
    files.sort();
    let mut count = Count::default();
    for path in &files {
        let Ok(text) = std::fs::read_to_string(path) else {
            continue;
        };
        // The files that test the limits of the reader are long.
        if text.len() > 32 * 1024 {
            continue;
        }
        check_model(&path.to_string_lossy(), &text, &mut count);
    }
    println!("{count:?}");
    assert!(count.models > 100, "{count:?}");
    assert!(count.accepted > 2000, "{count:?}");
}

#[test]
fn renaming_in_hostile_models_keeps_every_number() {
    let models = [
        "par a=1, b=2\nx'=a*x+f(a)-2a+2e1*x\nf(a)=a*b\nx(0)=a\ndone\n",
        "par a=2\nf(u,v)=u*v+a+arg1\ng(u)=f(u,a)\nx'=-g(x)\n@ xp=x yp=x total=20\ndone\n",
        "number n=3\n!c=n*2\nv=x*c\naux v=v\naux w=2*v\nx'=-v*n\nset s {n=4, x=2}\nonly x v w\ndone\n",
        "par j=2\nx[1..3]'=-j*x[j]+x1\ny'=x2*j\ninit y=1\ndone\n",
        "par d=1\ndx/dt=-d*x+dy\nwiener q\npar dy=3\ndone\n",
        "table tb % 5 0 1 t*k\npar k=2\nx'=tb(x)*k\ndone\n",
        "par a=1\nx(t+1)=a*x*(1-x)\ny'=a\n@ meth=discrete\ndone\n",
        "par E=2.7, e1=4\nx'=2*E-2e1*x+2*e1\ndone\n",
    ];
    let mut count = Count::default();
    for (i, text) in models.iter().enumerate() {
        check_model(&format!("hostile{i}.ode"), text, &mut count);
    }
    println!("{count:?}");
    assert!(count.accepted > 100, "{count:?}");
}
