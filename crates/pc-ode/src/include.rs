//! Pass that resolves `#include` lines.
//!
//! The parser keeps `#include name.ode` as a [`StmtKind::Include`] statement
//! and never reads files. [`resolve_includes`] replaces each one with the
//! statements of the named file, which it gets from a [`SourceLoader`]. The
//! loader decides where text comes from: [`FsLoader`] reads the file system
//! and [`MapLoader`] holds text in memory, for tests and for callers such as
//! MATLAB or the language server that already have the text.
//!
//! Each included file gets its own [`FileId`] in the [`SourceMap`], so its
//! diagnostics point into it. The rules are in `docs/language.md`,
//! section "Includes".

use std::collections::HashMap;
use std::path::{Component, Path, PathBuf};
use std::rc::Rc;

use crate::ast::{Model, Stmt, StmtKind};
use crate::diag::{Code, Diagnostic, FixIt, MAX_DIAGNOSTICS, Sink, with_summary};
use crate::lexer::{MAX_TOKENS, TOO_MANY_TOKENS};
use crate::parser::stmt::MALFORMED_STATEMENT;
use crate::parser::stmt::parse_bounded;
use crate::span::{FileId, SourceMap, Span};

/// An `#include` file name in quotes.
pub const INCLUDE_QUOTED: Code = Code(59);
/// An `#include` file the loader cannot read.
pub const INCLUDE_UNREADABLE: Code = Code(60);
/// An `#include` that includes a file already being included.
pub const INCLUDE_CYCLE: Code = Code(61);
/// An `#include` nested deeper than [`MAX_INCLUDE_DEPTH`].
pub const INCLUDE_TOO_DEEP: Code = Code(62);
/// An `#include` inside an array block.
pub const INCLUDE_IN_BLOCK: Code = Code(63);
/// More than [`MAX_INCLUDES`] includes in one model.
pub const INCLUDE_TOO_MANY: Code = Code(64);
/// Included files that add more than [`MAX_INCLUDED_STATEMENTS`] statements
/// or [`MAX_INCLUDED_BYTES`] bytes of statement text, or that the loader reads
/// more than [`MAX_LOADED_BYTES`] bytes of.
pub const INCLUDE_TOO_MUCH: Code = Code(72);

/// The deepest an included file may sit. The top file is at depth 0 and a
/// file it includes is at depth 1.
pub const MAX_INCLUDE_DEPTH: usize = 16;

/// The most includes one [`resolve_includes`] call resolves, counting every
/// `#include` line each time it is reached.
pub const MAX_INCLUDES: usize = 4096;

/// The most statements the included files of one [`resolve_includes`] call
/// add, counting each statement of an included file once per copy. A block
/// counts as 1 plus the statements of its body. The top file's own
/// statements are not counted.
pub const MAX_INCLUDED_STATEMENTS: usize = 100_000;

/// The most bytes of statement text the included files of one
/// [`resolve_includes`] call add, counted once per copy: from the start of
/// each statement to the end of its trailing comment. A statement count alone
/// does not bound the work, since one statement can be a megabyte long; the
/// syntax tree takes several hundred bytes of memory per byte of text.
pub const MAX_INCLUDED_BYTES: usize = 1024 * 1024;

/// The largest file [`FsLoader`] reads, top file or included file: 16 MiB,
/// the same cap as the model text that `pc-ffi` takes from MATLAB. With it,
/// [`crate::MAX_TOKENS`] bounds the memory of the syntax tree of a load from
/// disk too, since a file of long names would otherwise hold more text per
/// token. The tokens do not see the text itself (a file of blank lines has
/// none), so [`MAX_LOADED_BYTES`] bounds the text of the included files.
pub const MAX_FILE_BYTES: usize = 16 * 1024 * 1024;

/// The most bytes of file text the loader may give one [`resolve_includes`]
/// call in total, counted at full length as each file is read and whatever
/// the file holds: 16 MiB, the cap of one file ([`MAX_FILE_BYTES`]), so a
/// single included file at that cap still loads (PhaseCont choice, not
/// owner-confirmed). The statement and token budgets do not bound this, since
/// a file of blank lines, or one whose first line is `done`, adds no
/// statement and no token, yet the load keeps its text twice (in the source
/// map and in the cache of loaded files) and the source map keeps two
/// `usize` per line. The cache is keyed by the display name of the including
/// file and the path as written, so a file reached under another spelling of
/// its path (`a.ode`, `./a.ode`), or from another including file, is read,
/// and counted, again. The top file is not counted.
pub const MAX_LOADED_BYTES: usize = MAX_FILE_BYTES;

/// Supplies the text of included files.
pub trait SourceLoader {
    /// Loads `path`, as written after `#include` in the file `from`, whose
    /// display name in the source map is `from_name`. Returns the display
    /// name of the loaded file and its text. The error is a short reason
    /// shown to the user.
    fn load(
        &mut self,
        from: FileId,
        from_name: &str,
        path: &str,
    ) -> Result<(String, String), String>;

    /// The key that says whether two display names are the same file. It
    /// is used to find cycles and to read and parse each file once per
    /// [`resolve_includes`] call. The default is the name itself.
    fn identity(&mut self, name: &str) -> String {
        name.to_string()
    }
}

/// A loader that holds file text in memory, keyed by the path as written.
/// The including file plays no part, so all files share one flat namespace.
#[derive(Debug, Clone, Default)]
pub struct MapLoader {
    files: HashMap<String, String>,
}

impl MapLoader {
    pub fn new() -> MapLoader {
        MapLoader::default()
    }

    /// Stores `text` under `path`, replacing any earlier text.
    pub fn insert(&mut self, path: impl Into<String>, text: impl Into<String>) {
        self.files.insert(path.into(), text.into());
    }
}

impl SourceLoader for MapLoader {
    fn load(
        &mut self,
        _from: FileId,
        _from_name: &str,
        path: &str,
    ) -> Result<(String, String), String> {
        match self.files.get(path) {
            Some(text) => Ok((path.to_string(), text.clone())),
            None => Err("there is no such file".to_string()),
        }
    }
}

/// A loader that reads files with `std::fs`. It holds no state.
///
/// A relative path is taken relative to the directory of the including
/// file's display name, never the working directory; an absolute path is
/// used as given. The joined path is opened as it is, so the system follows
/// symbolic links as it would for any program. The display name is the
/// joined path with only `.` components dropped; `..` is kept, since
/// folding it as text past a symbolic link would name a different file.
/// The display name therefore always names the opened file, and the file's
/// own includes are taken relative to it. The identity of a file is its
/// canonical path, where the system can give one.
///
/// A path that is not valid UTF-8 gets a lossy display name. The loader
/// remembers the real path of every such file, so the file's own includes
/// and its identity still use the real path.
#[derive(Debug, Clone, Default)]
pub struct FsLoader {
    real: HashMap<String, PathBuf>,
    /// When set, every file the loader opens must lie under this canonical folder.
    confine: Option<Confine>,
}

/// A folder tree that a confined [`FsLoader`] stays inside.
#[derive(Debug, Clone)]
struct Confine {
    /// The canonical folder.
    root: PathBuf,
    /// Text appended to the refusal, for example the name of the option that lifts it.
    hint: String,
}

impl FsLoader {
    pub fn new() -> FsLoader {
        FsLoader::default()
    }

    /// Confines the loader to the folder tree `root`: an include (and any file
    /// passed to [`FsLoader::check_inside`]) whose canonical path, after
    /// `..` and symbolic links, is not under the canonical `root` is refused.
    /// This is a PhaseCont choice, not part of the `.ode` language. `hint` is
    /// appended to the error (for example how to lift the limit). Fails when
    /// `root` cannot be resolved. The top file is not checked by
    /// [`FsLoader::load_top`], since the user names it.
    pub fn confine_to(&mut self, root: impl AsRef<Path>, hint: &str) -> Result<(), String> {
        let root = root.as_ref();
        let root = if root.as_os_str().is_empty() {
            Path::new(".")
        } else {
            root
        };
        let canonical = std::fs::canonicalize(root)
            .map_err(|e| format!("{}: {e}", show(&root.display().to_string())))?;
        self.confine = Some(Confine {
            root: canonical,
            hint: hint.to_string(),
        });
        Ok(())
    }

    /// Fails when the loader is confined and `path` leaves the folder tree,
    /// or is longer than the system opens. Passes when it is not confined.
    pub fn check_inside(&self, path: &Path) -> Result<(), String> {
        let Some(confine) = &self.confine else {
            return Ok(());
        };
        check_length(path)?;
        let inside = match std::fs::canonicalize(path) {
            Ok(real) => real.starts_with(&confine.root),
            // A file that cannot be resolved must not tell whether a file
            // outside the tree exists: judge the text of the path, and let the
            // read report a missing file inside the tree.
            Err(_) => {
                let full = std::path::absolute(path).unwrap_or_else(|_| path.to_path_buf());
                // A link with a missing target is judged by where it points.
                let Some(followed) = follow_links(&full) else {
                    return Err(too_long(path));
                };
                let full = normalize(&followed);
                // Resolve the longest part that exists, so a link in the
                // folder part is followed and the root compares like for like.
                let mut rest = PathBuf::new();
                let mut head = full.clone();
                let resolved = loop {
                    if let Ok(real) = std::fs::canonicalize(&head) {
                        break real.join(&rest);
                    }
                    let (Some(name), Some(parent)) = (
                        head.file_name().map(std::ffi::OsStr::to_owned),
                        head.parent().map(Path::to_path_buf),
                    ) else {
                        break full.clone();
                    };
                    rest = Path::new(&name).join(&rest);
                    head = parent;
                };
                normalize(&resolved).starts_with(&confine.root)
            }
        };
        if inside {
            Ok(())
        } else {
            Err(format!(
                "{}: the file is outside the folder tree {} that includes are limited to{}",
                show(&path.display().to_string()),
                show(&confine.root.display().to_string()),
                confine.hint
            ))
        }
    }

    /// Records the real path behind `shown` when the display name lost
    /// bytes, and returns `shown`.
    fn remember(&mut self, shown: PathBuf) -> String {
        let name = shown.display().to_string();
        if shown.to_str().is_none() {
            self.real.insert(name.clone(), shown);
        }
        name
    }

    /// The real path of the file shown as `name`.
    fn real_path(&self, name: &str) -> PathBuf {
        self.real
            .get(name)
            .cloned()
            .unwrap_or_else(|| PathBuf::from(name))
    }

    /// Reads the top file, stores it in `map` under its path with `.`
    /// components dropped and returns its id. Only this path may be relative to the working
    /// directory.
    pub fn load_top(
        &mut self,
        map: &mut SourceMap,
        path: impl AsRef<Path>,
    ) -> Result<FileId, String> {
        let path = path.as_ref();
        let text = read(path)?;
        let name = self.remember(display_name(path));
        Ok(map.add(name, text))
    }
}

impl SourceLoader for FsLoader {
    fn load(
        &mut self,
        _from: FileId,
        from_name: &str,
        path: &str,
    ) -> Result<(String, String), String> {
        let supplied = path;
        let path = Path::new(path);
        if let Some(message) = drive_relative(path) {
            return Err(message);
        }
        let from = self.real_path(from_name);
        let dir = from.parent().unwrap_or(Path::new(""));
        let full = dir.join(path);
        check_length(&full)?;
        check_referenced_path(dir, supplied)?;
        self.check_inside(&full)?;
        regular(&full)?;
        let text = read(&full)?;
        Ok((self.remember(display_name(&full)), text))
    }

    // Known limitation (P11): when `canonicalize` fails, the fallback folds `..`
    // textually, which differs from the file system if a link is in the path.
    fn identity(&mut self, name: &str) -> String {
        let real = self.real_path(name);
        match std::fs::canonicalize(&real) {
            Ok(path) => path.display().to_string(),
            Err(_) => normalize(&real).display().to_string(),
        }
    }
}

/// What the text of a path supplied by a file says about where it points.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SuppliedPath {
    /// A relative name, resolved against the folder of the file that wrote it.
    Relative,
    /// A path with a root but no drive (`\a.ode`, `/a.ode`).
    Rooted,
    /// An absolute path on the local disk with this drive letter (`C:\a.ode`
    /// or `\\?\C:\a.ode`).
    Disk(char),
}

/// Classifies the text of a path that a file supplied, treating `\` and `/`
/// as separators on every system. Refuses UNC (`\\host\share`, `//host/share`),
/// verbatim non-disk (`\\?\UNC\...`), device (`\\.\...`) and drive-relative
/// (`C:a.ode`) forms. The error is the message for the user.
pub fn classify_supplied_path(text: &str) -> Result<SuppliedPath, String> {
    let sep = |b: u8| b == b'/' || b == b'\\';
    let b = text.as_bytes();
    if b.len() >= 2 && sep(b[0]) && sep(b[1]) {
        // `\\?\C:\a` is a plain local disk path in verbatim form.
        if b.len() >= 7
            && b[0] == b'\\'
            && b[1] == b'\\'
            && b[2] == b'?'
            && b[3] == b'\\'
            && b[4].is_ascii_alphabetic()
            && b[5] == b':'
            && sep(b[6])
        {
            return Ok(SuppliedPath::Disk(char::from(b[4].to_ascii_uppercase())));
        }
        return Err("network and device paths are not allowed in referenced files".into());
    }
    if b.len() >= 2 && b[0].is_ascii_alphabetic() && b[1] == b':' {
        if b.len() >= 3 && sep(b[2]) {
            return Ok(SuppliedPath::Disk(char::from(b[0].to_ascii_uppercase())));
        }
        return Err(format!(
            "{}: the name gives a drive but no root folder, so it depends on the working \
             directory; write a full path or one relative to the including file",
            show(text)
        ));
    }
    if !b.is_empty() && sep(b[0]) {
        return Ok(SuppliedPath::Rooted);
    }
    Ok(SuppliedPath::Relative)
}

/// Check a path that a file supplied (`supplied`, resolved against the folder
/// `base` of that file) before metadata or canonicalization can contact a
/// network server. This runs on Windows only: other systems read every such
/// name as a plain local file name, so there any path passes. The folder
/// `base` is where the user put the including file, so it may be a share, a
/// mapped drive, a junction or a synced folder.
/// Only the part below `base` is checked for reparse points. A supplied path
/// that is absolute on a local disk is walked from its root, and one on a
/// mapped network drive is refused.
pub fn check_referenced_path(base: &Path, supplied: &str) -> Result<(), String> {
    #[cfg(not(windows))]
    let _ = (base, supplied);
    #[cfg(windows)]
    {
        check_length(&base.join(supplied))?;
        let kind = classify_supplied_path(supplied)?;
        use std::os::windows::fs::MetadataExt;
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetDriveTypeW(root: *const u16) -> u32;
        }
        let reparse = |path: &Path| -> Result<(), String> {
            let meta = match std::fs::symlink_metadata(path) {
                Ok(meta) => meta,
                // A missing part is no link; the read reports the file by name.
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
                Err(e) => return Err(e.to_string()),
            };
            if meta.file_attributes() & 0x400 != 0 {
                return Err("referenced paths cannot traverse Windows reparse points".into());
            }
            Ok(())
        };
        match kind {
            SuppliedPath::Relative => {
                let mut current = base.to_path_buf();
                for part in Path::new(supplied).components() {
                    match part {
                        Component::Normal(name) => {
                            current.push(name);
                            reparse(&current)?;
                        }
                        Component::ParentDir if !current.pop() => break,
                        _ => (),
                    }
                }
            }
            SuppliedPath::Rooted | SuppliedPath::Disk(_) => {
                let full = std::path::absolute(base.join(supplied)).map_err(|e| e.to_string())?;
                let mut current = PathBuf::new();
                for part in full.components() {
                    current.push(part);
                    match part {
                        Component::Prefix(prefix) => {
                            use std::path::Prefix;
                            match prefix.kind() {
                                Prefix::Disk(letter) | Prefix::VerbatimDisk(letter) => {
                                    if matches!(kind, SuppliedPath::Rooted) {
                                        continue;
                                    }
                                    let root = [u16::from(letter), 58, 92, 0];
                                    // SAFETY: root is a live, NUL-terminated drive-root string.
                                    if unsafe { GetDriveTypeW(root.as_ptr()) } == 4 {
                                        return Err(
                                            "referenced files cannot use mapped network drives"
                                                .into(),
                                        );
                                    }
                                }
                                _ => {
                                    return Err("network and device paths are not allowed in \
                                                referenced files"
                                        .into());
                                }
                            }
                        }
                        Component::Normal(_) => reparse(&current)?,
                        _ => (),
                    }
                }
            }
        }
    }
    Ok(())
}

/// An error message when `path` names a drive but no root (`C:foo.ode` on
/// Windows), which the system reads relative to that drive's working
/// directory.
fn drive_relative(path: &Path) -> Option<String> {
    let mut parts = path.components();
    let Some(Component::Prefix(_)) = parts.next() else {
        return None;
    };
    if matches!(parts.next(), Some(Component::RootDir)) {
        return None;
    }
    Some(format!(
        "{}: the name gives a drive but no root folder, so it depends on the working \
         directory; write a full path or one relative to the including file",
        show(&path.display().to_string())
    ))
}

/// Fails unless `path`, after links, is a regular file. A named pipe blocks
/// in the open itself and a device can read without end, so an included file
/// is checked before it is opened. The top file is not checked: the user names
/// it, and may name `/dev/stdin`. The error names the path.
fn regular(path: &Path) -> Result<(), String> {
    let shown = || show(&path.display().to_string());
    let meta = std::fs::metadata(path).map_err(|e| format!("{}: {e}", shown()))?;
    if meta.is_file() {
        Ok(())
    } else {
        Err(format!("{}: not a regular file", shown()))
    }
}

/// Reads `path`, at most [`MAX_FILE_BYTES`] of it. The error names the path.
fn read(path: &Path) -> Result<String, String> {
    use std::io::Read as _;
    let failed = |e: std::io::Error| format!("{}: {e}", show(&path.display().to_string()));
    let mut bytes = Vec::new();
    std::fs::File::open(path)
        .and_then(|file| file.take(MAX_FILE_BYTES as u64 + 1).read_to_end(&mut bytes))
        .map_err(failed)?;
    if bytes.len() > MAX_FILE_BYTES {
        return Err(format!(
            "{}: the file is larger than {} MiB",
            show(&path.display().to_string()),
            MAX_FILE_BYTES / (1024 * 1024)
        ));
    }
    String::from_utf8(bytes).map_err(|e| {
        let line = line_of(e.as_bytes(), e.utf8_error().valid_up_to());
        failed(std::io::Error::new(
            std::io::ErrorKind::InvalidData,
            format!(
                "stream did not contain valid UTF-8; the first bad byte is on line {line}, so \
                 save the file as UTF-8"
            ),
        ))
    })
}

/// The line, from 1, of byte `at`. A line ends at LF, or at a CR that no LF
/// follows, as the lexer counts them.
fn line_of(bytes: &[u8], at: usize) -> usize {
    let ends = (0..at.min(bytes.len()))
        .filter(|&i| bytes[i] == b'\n' || (bytes[i] == b'\r' && bytes.get(i + 1) != Some(&b'\n')));
    ends.count() + 1
}

/// The longest path an include may make, in bytes: the most Windows opens
/// (32767 characters) and Linux opens (4096 bytes; macOS opens less). The
/// checks below look at a path name by name, which takes a time that grows
/// with the square of its length.
const MAX_PATH_BYTES: usize = if cfg!(windows) { 32767 } else { 4096 };

fn check_length(path: &Path) -> Result<(), String> {
    if path.as_os_str().len() > MAX_PATH_BYTES {
        return Err(too_long(path));
    }
    Ok(())
}

/// The message for a path above the limit. Only its start is printed.
fn too_long(path: &Path) -> String {
    let start: String = path.display().to_string().chars().take(80).collect();
    format!(
        "{}...: the path is too long (more than {MAX_PATH_BYTES} bytes). Use a shorter include path.",
        show(&start)
    )
}

/// `path` with every symbolic link on it followed, one component at a time, so
/// that a link whose target is missing still shows where it points. After 40
/// links, as in a loop of links, the rest is kept as written. `None` when the
/// targets of the links make the path longer than the system opens.
fn follow_links(path: &Path) -> Option<PathBuf> {
    let mut todo: Vec<std::ffi::OsString> = Vec::new();
    let push = |todo: &mut Vec<std::ffi::OsString>, path: &Path| {
        todo.extend(path.components().rev().map(|c| c.as_os_str().to_owned()));
    };
    push(&mut todo, path);
    let mut done = PathBuf::new();
    let mut links = 0;
    while let Some(part) = todo.pop() {
        if part == ".." {
            done.pop();
            continue;
        }
        let next = done.join(&part);
        match std::fs::read_link(&next) {
            Ok(target) if links < 40 => {
                links += 1;
                if target.is_absolute() {
                    done = PathBuf::new();
                }
                push(&mut todo, &target);
                let left: usize = todo.iter().map(|part| part.len() + 1).sum();
                if done.as_os_str().len() + left > MAX_PATH_BYTES {
                    return None;
                }
            }
            _ => done = next,
        }
    }
    Some(done)
}

/// `path` without its `.` components. `..` is kept.
fn display_name(path: &Path) -> PathBuf {
    path.components()
        .filter(|part| *part != Component::CurDir)
        .collect()
}

/// Removes `.` components and folds `dir/..` pairs, as text. Only the
/// identity fallback uses it, when the system cannot give a canonical path. A `..` with
/// nothing left to fold stays in a relative path and is dropped after the
/// root of an absolute one.
fn normalize(path: &Path) -> PathBuf {
    let mut parts: Vec<Component> = Vec::new();
    for part in path.components() {
        match part {
            Component::CurDir => {}
            Component::ParentDir => match parts.last() {
                Some(Component::Normal(_)) => {
                    parts.pop();
                }
                Some(Component::RootDir | Component::Prefix(_)) => {}
                _ => parts.push(part),
            },
            _ => parts.push(part),
        }
    }
    parts.iter().collect()
}

/// What one copy of a file with `statements` adds, as (statements, bytes):
/// every statement except an `#include` (which is replaced by its file) plus
/// the body of each block, and the text those statements cover.
fn added_by(statements: &[Stmt]) -> (usize, usize) {
    let mut count = 0;
    let mut bytes = 0;
    for s in statements {
        if matches!(s.kind, StmtKind::Include { .. }) {
            continue;
        }
        count += match &s.kind {
            StmtKind::Block { body, .. } | StmtKind::BadBlock { body } => 1 + body.len(),
            _ => 1,
        };
        let end = s
            .comment
            .as_ref()
            .map_or(s.span.end(), |c| c.span.end().max(s.span.end()));
        bytes += end.saturating_sub(s.span.start());
    }
    (count, bytes)
}

/// `text` with control characters escaped (a tab shows as `\t`), so a
/// message stays on one line. Backslashes and quotes are left alone.
fn show(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        if c.is_control() {
            out.extend(c.escape_default());
        } else {
            out.push(c);
        }
    }
    out
}

/// Replaces every `#include` in `model` with the statements of the file it
/// names, recursively, and returns the result.
///
/// `model` is the template and is not changed; it keeps its `Include`
/// statements so the writer can write them back. `file` is the id of the
/// file `model` was parsed from. Each included file is read, added to `map`
/// and parsed once per call, however often it is included; its statements
/// are copied in at each include, and its parse diagnostics are part of the
/// returned list once, in the order the files are read. A `done` line ends
/// the included file only.
///
/// An include that cannot be resolved (unreadable file, cycle, depth over
/// [`MAX_INCLUDE_DEPTH`]) is reported at its line and dropped. An include
/// inside an array block is reported and left in place, unresolved.
///
/// Every `#include` statement reached counts toward [`MAX_INCLUDES`],
/// resolved or not, including those in array blocks and every repeat of a
/// file included more than once. The first one past the limit is reported
/// once; it and every later one are dropped with no other diagnostic and no
/// loader call.
///
/// The statements the included files add, and their text, are counted too,
/// once per copy ([`MAX_INCLUDED_STATEMENTS`], [`MAX_INCLUDED_BYTES`]). An include whose file would take the total
/// past the limit is reported once ([`INCLUDE_TOO_MUCH`]); it and every
/// later include are dropped, with no other diagnostic and no loader call.
///
/// The text the loader returns is counted at full length, each time it is
/// asked for a file, whatever the file holds ([`MAX_LOADED_BYTES`]). The
/// include whose file would take the total past that limit is reported with
/// the same code, once; its text is dropped, and it and every later include
/// are dropped with no other diagnostic and no loader call.
///
/// The included files share one token budget ([`crate::MAX_TOKENS`]): each
/// is read with what the files before it left, and takes the tokens before
/// its `done`. The file where the total passes the budget gets the error
/// ([`crate::lexer::TOO_MANY_TOKENS`]); every later include is dropped with
/// no other diagnostic and no loader call. [`crate::load`] counts the top
/// file in the same budget.
///
/// The list holds at most [`crate::diag::MAX_DIAGNOSTICS`] diagnostics; if there were
/// more, an error ends it that counts the rest.
pub fn resolve_includes(
    model: &Model,
    file: FileId,
    map: &mut SourceMap,
    loader: &mut dyn SourceLoader,
) -> (Model, Vec<Diagnostic>) {
    let (resolved, diags, dropped) = resolve_counted(model, file, map, loader);
    (resolved, with_summary(diags, dropped, file))
}

/// [`resolve_includes`] without the summary error; also returns the number
/// of diagnostics that were not stored.
pub(crate) fn resolve_counted(
    model: &Model,
    file: FileId,
    map: &mut SourceMap,
    loader: &mut dyn SourceLoader,
) -> (Model, Vec<Diagnostic>, usize) {
    let mut statements = Vec::with_capacity(model.statements.len());
    let (diags, dropped) = resolve_into(model, file, map, loader, Some(MAX_TOKENS), &mut |stmt| {
        statements.push(stmt.clone())
    });
    (
        Model {
            statements,
            suppressed: Vec::new(),
        },
        diags,
        dropped,
    )
}

/// [`resolve_counted`] that hands each statement of the result to `out`, in
/// order, instead of collecting copies. [`crate::load`] passes them straight
/// to the expand pass, so the resolved list is never held whole.
///
/// `tokens_left` is what the top file left of the token budget, or `None`
/// when the top file used it up and reported it: then no include is read.
pub(crate) fn resolve_into(
    model: &Model,
    file: FileId,
    map: &mut SourceMap,
    loader: &mut dyn SourceLoader,
    tokens_left: Option<usize>,
    out: &mut dyn FnMut(&Stmt),
) -> (Vec<Diagnostic>, usize) {
    let mut resolver = Resolver::new(file, map, loader, tokens_left);
    resolver.statements(&model.statements, out);
    resolver.diags.finish()
}

/// [`resolve_into`] that takes the top file's statements by value and drops
/// each one once `out` has seen it, so the statements already handed on are
/// not held twice. [`crate::load_expanded`] uses it.
pub(crate) fn resolve_into_owned(
    model: Model,
    file: FileId,
    map: &mut SourceMap,
    loader: &mut dyn SourceLoader,
    tokens_left: Option<usize>,
    out: &mut dyn FnMut(&Stmt),
) -> (Vec<Diagnostic>, usize) {
    let mut resolver = Resolver::new(file, map, loader, tokens_left);
    for stmt in model.statements {
        resolver.statement(&stmt, out);
    }
    resolver.diags.finish()
}

/// A file being included.
struct Open {
    file: FileId,
    name: String,
    key: String,
    /// The `#include` line that opened it; `None` for the top file.
    via: Option<Span>,
}

/// What loading one path from one file gave: the display name, identity
/// key and text, or the loader's error.
type Loaded = Result<(String, String, String), String>;

/// A parsed file: its id, its statements and what one copy adds (statements,
/// bytes).
type ParsedFile = (FileId, Rc<Model>, (usize, usize));

struct Resolver<'a> {
    map: &'a mut SourceMap,
    loader: &'a mut dyn SourceLoader,
    diags: Sink,
    /// The chain of files from the top file to the one being read.
    stack: Vec<Open>,
    /// Load results by the including site's display name and the path as
    /// written, so each path is read once per including name. The name, not
    /// the file id, is the key: one file id can stand for two names whose
    /// relative paths lead to different files.
    loads: HashMap<(String, String), Loaded>,
    /// Each parsed file by identity key, with its `done` removed and the
    /// number of statements one copy of it adds.
    parsed: HashMap<String, ParsedFile>,
    /// `#include` statements reached so far, resolved or not.
    count: usize,
    /// Whether the include count limit was reported.
    too_many: bool,
    /// Statements and bytes of text added by included files so far.
    emitted: (usize, usize),
    /// Whether the statement, text or read limit was reached.
    too_much: bool,
    /// Bytes of text the loader has returned so far, each read counted once.
    loaded_bytes: usize,
    /// What is left of the token budget of the load, or `None` once a file
    /// passed it and reported it.
    tokens_left: Option<usize>,
}

impl<'a> Resolver<'a> {
    /// A resolver for the top file `file`.
    fn new(
        file: FileId,
        map: &'a mut SourceMap,
        loader: &'a mut dyn SourceLoader,
        tokens_left: Option<usize>,
    ) -> Resolver<'a> {
        let name = map.name(file).to_string();
        let key = loader.identity(&name);
        Resolver {
            map,
            loader,
            diags: Sink::default(),
            stack: vec![Open {
                file,
                name,
                key,
                via: None,
            }],
            loads: HashMap::new(),
            parsed: HashMap::new(),
            count: 0,
            too_many: false,
            emitted: (0, 0),
            too_much: false,
            loaded_bytes: 0,
            tokens_left,
        }
    }
}

impl Resolver<'_> {
    fn statements(&mut self, input: &[Stmt], out: &mut dyn FnMut(&Stmt)) {
        for stmt in input {
            self.statement(stmt, out);
        }
    }

    fn statement(&mut self, stmt: &Stmt, out: &mut dyn FnMut(&Stmt)) {
        match &stmt.kind {
            StmtKind::Include { path, path_span } => self.include(stmt, path, *path_span, out),
            StmtKind::Block { body, .. } | StmtKind::BadBlock { body } => {
                for inner in body {
                    if matches!(inner.kind, StmtKind::Include { .. }) && self.counted(inner) {
                        let message = "`#include` cannot be used inside an array block, \
                                       since the block would copy the file once per index; \
                                       move it outside the block"
                            .to_string();
                        self.report(INCLUDE_IN_BLOCK, inner.span, message, None);
                    }
                }
                out(stmt);
            }
            _ => out(stmt),
        }
    }

    /// Counts the `#include` statement `stmt` and returns whether it is
    /// within [`MAX_INCLUDES`]. The first one past the limit is reported;
    /// it and every later one get no other diagnostic and no loader call.
    fn counted(&mut self, stmt: &Stmt) -> bool {
        if self.too_much {
            return false;
        }
        self.count += 1;
        if self.count <= MAX_INCLUDES {
            return true;
        }
        if !self.too_many {
            self.too_many = true;
            let message = format!(
                "more than {MAX_INCLUDES} includes in total; this `#include` and every \
                 later one are not resolved"
            );
            self.report(INCLUDE_TOO_MANY, stmt.span, message, None);
        }
        false
    }

    fn include(&mut self, stmt: &Stmt, path: &str, path_span: Span, out: &mut dyn FnMut(&Stmt)) {
        if !self.counted(stmt) {
            return;
        }
        // A file passed the token budget, so the model is refused: read no
        // more files.
        let Some(tokens_left) = self.tokens_left else {
            return;
        };
        let Some(path) = self.unquote(path, path_span) else {
            return;
        };
        if self.stack.len() > MAX_INCLUDE_DEPTH {
            let message = format!(
                "includes are nested more than {MAX_INCLUDE_DEPTH} deep: {}",
                self.chain(path)
            );
            self.report(INCLUDE_TOO_DEEP, stmt.span, message, None);
            return;
        }
        let Some(loaded) = self.load(path) else {
            let message = format!(
                "the loader read more than {MAX_LOADED_BYTES} bytes of included files in \
                 total; this `#include` and every later one are not resolved"
            );
            self.report(INCLUDE_TOO_MUCH, stmt.span, message, None);
            return;
        };
        let (name, key, text) = match loaded {
            Ok(loaded) => loaded,
            Err(reason) => {
                let message = format!(
                    "cannot read the included file `{}`: {} (include chain {})",
                    show(path),
                    show(&reason),
                    self.chain(path)
                );
                self.report(INCLUDE_UNREADABLE, stmt.span, message, None);
                return;
            }
        };
        if self.stack.iter().any(|open| open.key == key) {
            let message = format!(
                "`{}` includes itself through the chain {}",
                show(&name),
                self.chain(&name)
            );
            self.report(INCLUDE_CYCLE, stmt.span, message, None);
            return;
        }
        if !self.parsed.contains_key(&key) {
            let id = self.map.add(name.clone(), text);
            let (mut model, diags, dropped, used) =
                parse_bounded(self.map.text(id), id, false, MAX_DIAGNOSTICS, tokens_left);
            self.tokens_left = if diags.iter().any(|d| d.code == TOO_MANY_TOKENS) {
                None
            } else {
                Some(tokens_left - used)
            };
            for d in diags {
                self.diags.push(d);
            }
            self.diags.add_dropped(dropped);
            // `done` ends this file only (the parser stops there).
            if model
                .statements
                .last()
                .is_some_and(|s| s.kind == StmtKind::Done)
            {
                model.statements.pop();
            }
            let weight = added_by(&model.statements);
            self.parsed
                .insert(key.clone(), (id, Rc::new(model), weight));
        }
        let (id, model, weight) = self.parsed[&key].clone();
        if weight.0 > MAX_INCLUDED_STATEMENTS - self.emitted.0
            || weight.1 > MAX_INCLUDED_BYTES - self.emitted.1
        {
            self.too_much = true;
            let message = format!(
                "the included files add more than {MAX_INCLUDED_STATEMENTS} statements or \
                 {MAX_INCLUDED_BYTES} bytes of text in total; this `#include` and every later one are not resolved"
            );
            self.report(INCLUDE_TOO_MUCH, stmt.span, message, None);
            return;
        }
        self.emitted.0 += weight.0;
        self.emitted.1 += weight.1;
        // The stack keeps this site's own display name, even when the parse
        // is shared with another name for the same file, so nested includes
        // resolve against this site's directory.
        self.stack.push(Open {
            file: id,
            name,
            key,
            via: Some(stmt.span),
        });
        self.statements(&model.statements, out);
        self.stack.pop();
    }

    /// Loads `path` from the file on top of the stack, once per including
    /// display name (the cache key is the name of the including file and the
    /// path as written). Returns `None`, with the text dropped and not
    /// cached, when the text would take the bytes read past
    /// [`MAX_LOADED_BYTES`]; `too_much` is then set, so no later include
    /// reaches the loader.
    fn load(&mut self, path: &str) -> Option<Loaded> {
        let open = self.stack.last().expect("the top file is on the stack");
        let slot = (open.name.clone(), path.to_string());
        if let Some(loaded) = self.loads.get(&slot) {
            return Some(loaded.clone());
        }
        let loaded = self
            .loader
            .load(open.file, &open.name, path)
            .map(|(name, text)| {
                let key = self.loader.identity(&name);
                (name, key, text)
            });
        if let Ok((_, _, text)) = &loaded {
            if text.len() > MAX_LOADED_BYTES - self.loaded_bytes {
                self.too_much = true;
                return None;
            }
            self.loaded_bytes += text.len();
        }
        self.loads.insert(slot, loaded.clone());
        Some(loaded)
    }

    /// `path` without matching quotes around it. Quotes are reported with a
    /// fix-it that removes them: XPPAUT would not load the file. Returns
    /// `None` after reporting a quoted name that is empty or blank.
    fn unquote<'p>(&mut self, path: &'p str, path_span: Span) -> Option<&'p str> {
        let quoted = path.len() >= 2
            && ((path.starts_with('"') && path.ends_with('"'))
                || (path.starts_with('\'') && path.ends_with('\'')));
        if !quoted {
            return Some(path);
        }
        let inner = &path[1..path.len() - 1];
        if inner.trim().is_empty() {
            let message = "this `#include` names no file; write a file name, as in \
                           `#include other.ode`"
                .to_string();
            self.report(MALFORMED_STATEMENT, path_span, message, None);
            return None;
        }
        let message = format!(
            "XPPAUT 8.5.2 does not load a file name in quotes; remove the quotes, as in \
             `#include {}`",
            show(inner)
        );
        let fix = FixIt {
            span: path_span,
            replacement: inner.to_string(),
        };
        self.report(INCLUDE_QUOTED, path_span, message, Some(fix));
        Some(inner)
    }

    /// The file names from the top file down, then `last`, with control
    /// characters escaped.
    fn chain(&self, last: &str) -> String {
        let mut names: Vec<String> = self.stack.iter().map(|o| show(&o.name)).collect();
        names.push(show(last));
        names.join(" -> ")
    }

    /// Reports at `span`, with a note at each `#include` line that led to
    /// the current file.
    fn report(&mut self, code: Code, span: Span, message: String, fix_it: Option<FixIt>) {
        let mut d = Diagnostic::new(code, span, message);
        d.fix_it = fix_it;
        d.notes = self
            .stack
            .iter()
            .filter_map(|o| o.via)
            .map(|via| (via, "included here".to_string()))
            .collect();
        self.diags.push(d);
    }
}

#[cfg(test)]
mod tests;
