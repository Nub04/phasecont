//! The loader behind `#include`: open buffers first, then disk, and only
//! inside the folders the user opened.
//!
//! A downloaded model can say `#include /etc/passwd`. The engine's own
//! `FsLoader` would open it, which is right for a command line tool and wrong
//! for an editor that opens files on its own. This loader reads an include
//! only when the file lies under a workspace folder or under the folder of the
//! document that holds the `#include`. A symbolic link that leads out is
//! refused too, because the check runs on the canonical path.

use std::collections::HashMap;
use std::path::{Component, Path, PathBuf};

use pc_ode::{FileId, SourceLoader};

/// The largest included file the server reads from disk.
pub const MAX_FILE_BYTES: u64 = 4 * 1024 * 1024;

/// Open buffers and the workspace folders. Paths are in the text form that
/// [`crate::uri::path_from_uri`] gives, and compared after [`normalize_path`].
#[derive(Debug, Clone, Default)]
pub struct Overlay {
    buffers: HashMap<String, String>,
    roots: Vec<String>,
}

impl Overlay {
    pub fn new() -> Overlay {
        Overlay::default()
    }

    /// The text of the open buffer of the file `name`, which is normalized.
    pub(crate) fn buffer(&self, name: &str) -> Option<&str> {
        self.buffers.get(name).map(String::as_str)
    }

    /// Replaces the workspace folders.
    pub fn set_roots(&mut self, roots: impl IntoIterator<Item = String>) {
        self.roots = roots.into_iter().map(|r| normalize_path(&r)).collect();
    }

    /// Sets the text of an open buffer.
    pub fn set_buffer(&mut self, path: &str, text: String) {
        self.buffers.insert(normalize_path(path), text);
    }

    pub fn remove_buffer(&mut self, path: &str) {
        self.buffers.remove(&normalize_path(path));
    }

    /// A loader for a document in `top_dir` (the document's own folder).
    pub fn loader<'a>(&'a self, top_dir: Option<&str>) -> OverlayLoader<'a> {
        OverlayLoader {
            overlay: self,
            top_dir: top_dir.map(normalize_path),
            asked: Vec::new(),
        }
    }
}

/// Loads includes for one analysis. See the module comment.
#[derive(Debug)]
pub struct OverlayLoader<'a> {
    overlay: &'a Overlay,
    top_dir: Option<String>,
    asked: Vec<String>,
}

impl OverlayLoader<'_> {
    /// The names of the files this analysis asked for, whether they could be
    /// read or not.
    pub(crate) fn into_asked(self) -> Vec<String> {
        self.asked
    }

    fn allowed(&self, path: &str) -> bool {
        self.overlay
            .roots
            .iter()
            .chain(self.top_dir.iter())
            .any(|root| is_under(path, root))
    }

    /// True when the canonical form of `path` lies under a canonical allowed
    /// folder. A folder that cannot be resolved allows nothing.
    fn allowed_on_disk(&self, canonical: &Path) -> bool {
        self.overlay
            .roots
            .iter()
            .chain(self.top_dir.iter())
            .filter_map(|root| std::fs::canonicalize(root).ok())
            .any(|root| canonical.starts_with(root))
    }
}

impl OverlayLoader<'_> {
    /// The file that `#include path` in `from_name` names, if it may be read:
    /// its display name, and for a file without an open buffer the canonical
    /// path to read it from. No text is read. [`SourceLoader::load`] and the
    /// links of the include lines share it, so they cannot differ.
    pub(crate) fn resolve(
        &mut self,
        from_name: &str,
        path: &str,
    ) -> Result<(String, Option<PathBuf>), String> {
        if !from_name.starts_with('/') && !from_name.starts_with("//") && !is_drive(from_name) {
            return Err("save the file before it includes another file".to_string());
        }
        let from_dir = from_name.rsplit_once('/').map_or("", |(dir, _)| dir);
        let path = path.replace('\\', "/");
        let supplied = path.clone();
        let joined = if path.starts_with('/') || is_drive(&path) {
            path
        } else {
            format!("{from_dir}/{path}")
        };
        // The include text has no `\` left. The folder of the including
        // file is a path, which may hold one in a name.
        let name = normalize_path(&joined);
        self.asked.push(name.clone());
        if !self.allowed(&name) {
            return Err(format!(
                "{name}: the file is outside the workspace folders and the folder of the document"
            ));
        }
        if self.overlay.buffers.contains_key(&name) {
            return Ok((name, None));
        }
        pc_ode::include::check_referenced_path(std::path::Path::new(from_dir), &supplied)?;
        let canonical = std::fs::canonicalize(&name).map_err(|e| format!("{name}: {e}"))?;
        if !self.allowed_on_disk(&canonical) {
            return Err(format!(
                "{name}: the file is a link that leads outside the workspace folders"
            ));
        }
        let meta = std::fs::metadata(&canonical).map_err(|e| format!("{name}: {e}"))?;
        // A named pipe blocks in the open itself, which would stop the server.
        if !meta.is_file() {
            return Err(format!("{name}: not a regular file"));
        }
        if meta.len() > MAX_FILE_BYTES {
            return Err(format!(
                "{name}: the file is larger than {} MiB",
                MAX_FILE_BYTES / (1024 * 1024)
            ));
        }
        Ok((name, Some(canonical)))
    }
}

/// The text of the file at `path` as an editor shows it: without the byte order
/// mark, which the reader skips as well. Positions in the file count from there.
pub(crate) fn read_shown(path: &std::path::Path) -> std::io::Result<String> {
    let mut text = std::fs::read_to_string(path)?;
    // A second mark is a stray character for the reader and stays one.
    if text.starts_with('\u{feff}') && !text['\u{feff}'.len_utf8()..].starts_with('\u{feff}') {
        text.remove(0);
    }
    Ok(text)
}

impl SourceLoader for OverlayLoader<'_> {
    fn load(
        &mut self,
        _from: FileId,
        from_name: &str,
        path: &str,
    ) -> Result<(String, String), String> {
        let (name, on_disk) = self.resolve(from_name, path)?;
        let text = match on_disk {
            Some(canonical) => read_shown(&canonical).map_err(|e| format!("{name}: {e}"))?,
            None => self.overlay.buffers[&name].clone(),
        };
        Ok((name, text))
    }

    fn identity(&mut self, name: &str) -> String {
        match std::fs::canonicalize(name) {
            Ok(path) => path.display().to_string(),
            Err(_) => name.to_string(),
        }
    }
}

/// `path` with `.` removed, `dir/..` folded as text and every `\` read as a
/// separator and turned into `/`: for the text of an include.
pub fn normalize(path: &str) -> String {
    fold(&path.replace('\\', "/")).replace('\\', "/")
}

/// [`normalize`] for a path that came from a URI or is the name of a folder,
/// where `\` separates names only on Windows. Elsewhere it is an ordinary
/// character of a name. The text is the key for buffers and the display name
/// of files.
pub fn normalize_path(path: &str) -> String {
    normalize_for(path, cfg!(windows))
}

/// [`normalize_path`] for the system that `windows` names, so that a test sees
/// both forms.
fn normalize_for(path: &str, windows: bool) -> String {
    if windows { normalize(path) } else { fold(path) }
}

/// `path` with `.` removed and `dir/..` folded as text.
fn fold(path: &str) -> String {
    let mut out = PathBuf::new();
    let mut depth = 0usize;
    for part in Path::new(path).components() {
        match part {
            Component::CurDir => {}
            Component::ParentDir => {
                if depth > 0 {
                    out.pop();
                    depth -= 1;
                }
            }
            Component::Normal(name) => {
                out.push(name);
                depth += 1;
            }
            other => out.push(other.as_os_str()),
        }
    }
    out.display().to_string()
}

/// True when `path` is `root` or lies below it. Both are normalized.
fn is_under(path: &str, root: &str) -> bool {
    if root.is_empty() {
        return false;
    }
    let root = root.trim_end_matches('/');
    path == root
        || path
            .strip_prefix(root)
            .is_some_and(|rest| rest.starts_with('/'))
}

fn is_drive(path: &str) -> bool {
    let b = path.as_bytes();
    b.len() >= 2 && b[0].is_ascii_alphabetic() && b[1] == b':'
}

#[cfg(test)]
mod path_tests;
#[cfg(test)]
mod tests;
