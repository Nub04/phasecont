//! `pc-cli licenses`: collect the license texts of the crates a package links.

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};

use crate::text::to_stderr;
use serde_json::Value;

/// Prefixes of the file names that count as license files, lower case.
const PREFIXES: &[&str] = &["license", "licence", "copying", "notice"];

/// Titles of licenses that are not on the list in `deny.toml`, lower case. `cargo deny`
/// reads the `license` field of a crate and not its license files, so a crate that says
/// MIT and holds a part under another license passes there.
const UNLISTED: &[&str] = &[
    "mozilla public license",
    "general public license", // the GPL, the LGPL and the AGPL
    "common development and distribution license",
    "eclipse public license",
    "european union public licence",
];

/// The license files with such a title that were accepted: crate and file name. Each has
/// an entry with a link to its source in `THIRD_PARTY_NOTICES.md`.
const ACCEPTED: &[(&str, &str)] = &[("faer", "COPYING.EIGEN.MPL2")];

/// One crate of the closure.
struct Krate {
    name: String,
    version: String,
    license: String,
    dir: PathBuf,
    /// A workspace crate: only its `NOTICE*` files are written, for code it ports from
    /// other projects, and a member without one is left out.
    member: bool,
}

/// Writes the license texts of the closure of `package` to `out`. The closure
/// holds the dependencies of every triple in `targets`, each crate once.
///
/// Crates with several versions are ordered by name, then by version as plain
/// text, so 0.10.0 sorts before 0.9.0. With `overrides`, a crate that ships no
/// `LICENSE*` or `LICENCE*` file takes the `LICENSE*`, `LICENCE*`, `COPYING*` and
/// `NOTICE*` files and the `SOURCE` note from `overrides/<crate name>/`, before
/// the files it does ship. The override applies to every version of that crate that ships
/// no such file, and only for the versions listed in `overrides/<crate name>/VERSION`. A
/// missing, unreadable or empty `SOURCE` or `VERSION`, a version that `VERSION` does
/// not list, a license file that is not UTF-8, and an `overrides` path that is
/// not a folder are errors. Workspace crates add their `NOTICE*` files, which hold
/// the notices of the code they port (see `THIRD_PARTY_NOTICES.md`). A license file with
/// a title of `UNLISTED` that is not in `ACCEPTED` is an error.
pub fn licenses(
    targets: &[String],
    package: &str,
    out: &Path,
    overrides: Option<&Path>,
) -> ExitCode {
    match run(targets, package, out, overrides) {
        Ok(()) => ExitCode::SUCCESS,
        Err(msg) => {
            to_stderr(&format!("pc-cli: {msg}\n"));
            ExitCode::from(1)
        }
    }
}

fn run(
    targets: &[String],
    package: &str,
    out: &Path,
    overrides: Option<&Path>,
) -> Result<(), String> {
    if let Some(o) = overrides.filter(|o| !o.is_dir()) {
        return Err(if o.exists() {
            format!("overrides path is not a folder: {}", o.display())
        } else {
            format!("overrides folder not found: {}", o.display())
        });
    }
    let cargo = std::env::var_os("CARGO").unwrap_or_else(|| "cargo".into());
    let output = Command::new(&cargo)
        .args(["metadata", "--format-version", "1"])
        .args(
            targets
                .iter()
                .flat_map(|t| ["--filter-platform", t.as_str()]),
        )
        .arg("--locked")
        .output()
        .map_err(|e| format!("cannot run cargo: {e}"))?;
    if !output.status.success() {
        return Err(format!(
            "cargo metadata failed: {}",
            String::from_utf8_lossy(&output.stderr).trim_end()
        ));
    }
    let meta: Value = serde_json::from_slice(&output.stdout)
        .map_err(|e| format!("cannot read cargo metadata: {e}"))?;
    let krates = closure(&meta, package)?;
    let mut text = String::new();
    let mut missing: Vec<String> = Vec::new();
    for k in &krates {
        let mut files =
            license_files(&k.dir).map_err(|e| format!("{} {}: {e}", k.name, k.version))?;
        if k.member {
            files.retain(|(name, _)| name.to_ascii_lowercase().starts_with("notice"));
            if files.is_empty() {
                continue;
            }
        }
        let mut note = String::new();
        let fallback = overrides.map(|o| o.join(&k.name)).filter(|d| d.is_dir());
        // `LICENSE*` or `LICENCE*`: a crate with only `COPYING*` files may still lack its own text.
        let own = files.iter().any(|(name, _)| {
            let lower = name.to_ascii_lowercase();
            lower.starts_with("license") || lower.starts_with("licence")
        });
        if let (false, Some(dir)) = (own, fallback) {
            let given = license_files(&dir).map_err(|e| format!("{} override: {e}", k.name))?;
            let which = if files.is_empty() {
                "license files".to_string()
            } else if given.is_empty() {
                return Err(format!(
                    "{}: {} holds no license file",
                    k.name,
                    dir.display()
                ));
            } else {
                let names: Vec<&str> = given.iter().map(|(name, _)| name.as_str()).collect();
                names.join(", ")
            };
            files.splice(..0, given);
            let path = dir.join("SOURCE");
            let source = std::fs::read_to_string(&path)
                .map_err(|e| format!("{}: cannot read {}: {e}", k.name, path.display()))?;
            if source.trim().is_empty() {
                return Err(format!("{}: {} is empty", k.name, path.display()));
            }
            check_pin(&k.name, &k.version, &dir)?;
            note = format!(
                "({which} supplied by PhaseCont, taken from: {})\n",
                source.trim().replace("\r\n", "\n").replace('\n', "; ")
            );
        }
        if files.is_empty() {
            missing.push(format!("{} {}", k.name, k.version));
            continue;
        }
        for (file, body) in &files {
            if let Some(title) = unlisted(&k.name, file, body) {
                return Err(format!(
                    "{} {}: {file} names the {title}, which deny.toml does not allow. Ask before \
                     you use this crate. If it is accepted, add the file to ACCEPTED in \
                     crates/pc-cli/src/licenses.rs and an entry to THIRD_PARTY_NOTICES.md",
                    k.name, k.version
                ));
            }
        }
        text.push_str(&format!("== {} {} ({}) ==\n", k.name, k.version, k.license));
        text.push_str(&note);
        for (name, body) in files {
            text.push_str(&format!("--- {name} ---\n{body}"));
            if !body.ends_with('\n') {
                text.push('\n');
            }
            text.push('\n');
        }
    }
    if !missing.is_empty() {
        return Err(format!("no license file in: {}", missing.join(", ")));
    }
    std::fs::write(out, text).map_err(|e| format!("cannot write {}: {e}", out.display()))
}

/// The title of `UNLISTED` that a license file names, unless the file was accepted.
fn unlisted(krate: &str, file: &str, body: &str) -> Option<&'static str> {
    if ACCEPTED.contains(&(krate, file)) {
        return None;
    }
    let lower = body.to_ascii_lowercase();
    UNLISTED.iter().copied().find(|t| lower.contains(t))
}

/// An override holds the license text of one release. `dir/VERSION` lists the crate
/// versions that text was taken from, one per line, and the override is used only for
/// those. A `Cargo.lock` bump to another version fails here, so the text is checked
/// again before it is reused.
fn check_pin(name: &str, version: &str, dir: &Path) -> Result<(), String> {
    let path = dir.join("VERSION");
    let text = std::fs::read_to_string(&path)
        .map_err(|e| format!("{name}: cannot read {}: {e}", path.display()))?;
    let pinned: Vec<&str> = text
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect();
    if pinned.is_empty() {
        return Err(format!("{name}: {} is empty", path.display()));
    }
    if pinned.contains(&version) {
        return Ok(());
    }
    Err(format!(
        "{name} {version}: the override in {} is pinned to {}; check the license \
         text of this version, then add it to VERSION",
        dir.display(),
        pinned.join(", ")
    ))
}

fn str_of<'a>(v: &'a Value, key: &str) -> Option<&'a str> {
    v.get(key).and_then(Value::as_str)
}

/// The crates in the normal and build dependency closure of `package`, itself
/// included, sorted by name, then version.
fn closure(meta: &Value, package: &str) -> Result<Vec<Krate>, String> {
    let bad = || "unexpected cargo metadata layout".to_string();
    let packages = meta
        .get("packages")
        .and_then(Value::as_array)
        .ok_or_else(bad)?;
    let nodes = meta
        .get("resolve")
        .and_then(|r| r.get("nodes"))
        .and_then(Value::as_array)
        .ok_or_else(bad)?;
    let members: BTreeSet<&str> = meta
        .get("workspace_members")
        .and_then(Value::as_array)
        .ok_or_else(bad)?
        .iter()
        .filter_map(Value::as_str)
        .collect();
    let by_id: BTreeMap<&str, &Value> = packages
        .iter()
        .filter_map(|p| str_of(p, "id").map(|id| (id, p)))
        .collect();
    let edges: BTreeMap<&str, &Value> = nodes
        .iter()
        .filter_map(|n| str_of(n, "id").map(|id| (id, n)))
        .collect();
    let root = packages
        .iter()
        .find(|p| {
            str_of(p, "name") == Some(package)
                && str_of(p, "id").is_some_and(|id| members.contains(id))
        })
        .and_then(|p| str_of(p, "id"))
        .ok_or_else(|| format!("package {package} is not in the workspace"))?;

    let mut seen: BTreeSet<&str> = BTreeSet::new();
    let mut stack = vec![root];
    while let Some(id) = stack.pop() {
        if !seen.insert(id) {
            continue;
        }
        let deps = edges
            .get(id)
            .and_then(|n| n.get("deps"))
            .and_then(Value::as_array)
            .ok_or_else(bad)?;
        for dep in deps {
            let Some(pkg) = str_of(dep, "pkg") else {
                continue;
            };
            // A dependency is kept when at least one edge kind is not `dev`.
            let kinds = dep.get("dep_kinds").and_then(Value::as_array);
            let linked = kinds.is_none_or(|ks| ks.iter().any(|k| str_of(k, "kind") != Some("dev")));
            if linked {
                stack.push(pkg);
            }
        }
    }

    let mut krates = Vec::new();
    for id in seen {
        let p = by_id.get(id).ok_or_else(bad)?;
        let manifest = str_of(p, "manifest_path").ok_or_else(bad)?;
        krates.push(Krate {
            name: str_of(p, "name").ok_or_else(bad)?.to_string(),
            version: str_of(p, "version").ok_or_else(bad)?.to_string(),
            license: str_of(p, "license")
                .unwrap_or("(none declared)")
                .to_string(),
            dir: Path::new(manifest).parent().ok_or_else(bad)?.to_path_buf(),
            member: members.contains(id),
        });
    }
    krates.sort_by(|a, b| (&a.name, &a.version).cmp(&(&b.name, &b.version)));
    Ok(krates)
}

/// Name and text of each license file in `dir`, sorted by name. Line endings
/// become LF. A file that is not UTF-8 is an error, so no byte is rewritten.
fn license_files(dir: &Path) -> Result<Vec<(String, String)>, String> {
    let io = |path: &Path, e: std::io::Error| format!("cannot read {}: {e}", path.display());
    let mut files = Vec::new();
    for entry in std::fs::read_dir(dir).map_err(|e| io(dir, e))? {
        let entry = entry.map_err(|e| io(dir, e))?;
        let name = entry.file_name().to_string_lossy().into_owned();
        let lower = name.to_ascii_lowercase();
        if entry.path().is_file() && PREFIXES.iter().any(|p| lower.starts_with(p)) {
            let bytes = std::fs::read(entry.path()).map_err(|e| io(&entry.path(), e))?;
            let body = String::from_utf8(bytes)
                .map_err(|_| format!("{} is not UTF-8 ({})", name, dir.display()))?
                .replace("\r\n", "\n");
            files.push((name, body));
        }
    }
    files.sort();
    Ok(files)
}
