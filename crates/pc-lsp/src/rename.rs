//! Rename of a name of a model, in all the files the model reads.
//!
//! A rename that changes what a model means is worse than none, so it is
//! refused unless every part of it is certain: [`pc_ode::refs`] gives the
//! places and refuses a spelling it cannot read, the edited files are loaded
//! again and must give the same model with the new name, and no other model
//! may read a file that the rename changes.

use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{ErrorKind, Read as _};
use std::path::Path;

use lsp_types::{Position, Range, TextEdit};
use pc_ode::refs::{self, NoTarget, Target};
use pc_ode::{FileId, SymbolKind};

use crate::analysis::{Analysis, analyze};
use crate::convert::LineIndex;
use crate::features::target_at;
use crate::overlay::{MAX_FILE_BYTES, Overlay, normalize_path, read_shown};

/// The most files of one folder that are searched for `#include` lines.
const MAX_SEARCHED: usize = 1000;

/// What a rename is asked on.
pub(crate) struct Request<'a> {
    /// The analysis of the model, its file that the request is about and the
    /// folder of its document.
    pub model: &'a Analysis,
    pub file: FileId,
    pub dir: Option<&'a str>,
    pub overlay: &'a Overlay,
    /// The analyses of the other open documents.
    pub others: Vec<&'a Analysis>,
    /// Whether two display names are one file.
    pub same: fn(&str, &str) -> bool,
}

/// The edits of one file, by its display name.
pub(crate) type Edits = Vec<(String, Vec<TextEdit>)>;

fn refusal(no: NoTarget) -> String {
    match no {
        NoTarget::Builtin => "this word is part of the language and cannot be renamed",
        NoTarget::Nothing => "there is no name of the model here to rename",
        NoTarget::Unsure => {
            "this value may be a name of the model or something else, so it cannot be renamed here"
        }
    }
    .to_string()
}

fn short(name: &str) -> &str {
    name.rsplit(['/', '\\']).next().unwrap_or(name)
}

/// The files that the `#include` lines of `text`, a file called `name`, name.
fn includes_of(name: &str, text: &str) -> Vec<String> {
    let folder = name.rsplit_once('/').map_or("", |(dir, _)| dir);
    text.trim_start_matches('\u{feff}')
        .split(['\n', '\r'])
        .filter_map(|line| {
            let rest = line.trim_start().strip_prefix("#include")?;
            // As the reader takes it: a blank and then `#` starts a comment.
            let rest = rest.split(" #").next()?.split("\t#").next()?;
            let path = rest.trim().trim_matches(['"', '\'']).replace('\\', "/");
            if path.is_empty() {
                return None;
            }
            let absolute = path.starts_with('/') || path.as_bytes().get(1) == Some(&b':');
            Some(normalize_path(&if absolute {
                path
            } else {
                format!("{folder}/{path}")
            }))
        })
        .collect()
}

impl Request<'_> {
    fn target(&self, pos: Position) -> Result<Target, String> {
        let target = target_at(self.model, self.file, pos).map_err(refusal)?;
        let info = &self.model.loaded.info;
        if !info
            .symbols
            .iter()
            .any(|s| matches!(s.kind, SymbolKind::State(_)))
        {
            return Err(
                "this file has no equations, so it is a part of a model; open the model that \
                 includes it and rename there"
                    .to_string(),
            );
        }
        refs::can_rename(&self.model.loaded, &self.model.map, &target)?;
        self.no_other_reader(&target)?;
        Ok(target)
    }

    fn files(&self) -> impl Iterator<Item = FileId> {
        (0..self.model.map.file_count() as u32).map(FileId)
    }

    /// Fails when a model other than this one reads a file that the rename of
    /// `target` changes, through any number of includes: it would see the new
    /// name in that file and keep the old one in its own. Open documents are
    /// searched, and the `.ode` and `.inc` files in the folders of the files
    /// that change.
    fn no_other_reader(&self, target: &Target) -> Result<(), String> {
        let map = &self.model.map;
        let ours = |name: &str| self.files().any(|f| (self.same)(map.name(f), name));
        // The files that change, then the files of the model that include one.
        let mut reach: HashSet<u32> = target.places.iter().map(|p| p.span.file.0).collect();
        let children: Vec<Vec<String>> = self
            .files()
            .map(|f| includes_of(map.name(f), map.text(f)))
            .collect();
        loop {
            let more: Vec<u32> = self
                .files()
                .filter(|f| !reach.contains(&f.0))
                .filter(|f| {
                    children[f.0 as usize]
                        .iter()
                        .any(|c| reach.iter().any(|&r| (self.same)(map.name(FileId(r)), c)))
                })
                .map(|f| f.0)
                .collect();
            if more.is_empty() {
                break;
            }
            reach.extend(more);
        }
        let reached = |name: &str| {
            reach
                .iter()
                .any(|&r| (self.same)(map.name(FileId(r)), name))
        };
        let refused = |reader: &str, file: &str| {
            Err(format!(
                "`{}` also includes `{}`, and this rename would not reach it, so nothing is \
                 changed",
                short(reader),
                short(file)
            ))
        };
        for other in &self.others {
            let top = other.map.name(other.top);
            if ours(top) {
                continue;
            }
            for i in 0..other.map.file_count() as u32 {
                let name = other.map.name(FileId(i));
                if FileId(i) != other.top && reached(name) {
                    return refused(top, name);
                }
            }
        }
        let folders: HashSet<&str> = reach
            .iter()
            .chain([&self.model.top.0])
            .filter_map(|&r| {
                let name = map.name(FileId(r));
                // With its slash, so that `/` and `C:/` stay whole.
                Some(&name[..=name.rfind('/')?])
            })
            .collect();
        for folder in folders {
            let entries = match std::fs::read_dir(folder) {
                Ok(entries) => entries,
                // A document that is not saved in a folder yet.
                Err(e) if e.kind() == ErrorKind::NotFound => continue,
                Err(_) => {
                    return Err(
                        "cannot look through the folder of the model for others that \
                                include its files, so nothing is changed"
                            .to_string(),
                    );
                }
            };
            let files: Vec<_> = entries
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.extension().is_some_and(|x| {
                        x.eq_ignore_ascii_case("ode") || x.eq_ignore_ascii_case("inc")
                    })
                })
                .take(MAX_SEARCHED + 1)
                .collect();
            if files.len() > MAX_SEARCHED {
                return Err(format!(
                    "this folder holds more than {MAX_SEARCHED} .ode and .inc files, too many to \
                     check that no other model includes a file that would change; move the model \
                     to a folder of its own to rename"
                ));
            }
            for path in files {
                let Some(name) = path.to_str().map(normalize_path) else {
                    continue;
                };
                // An open document was searched in its own analysis.
                if ours(&name) || self.overlay.buffer(&name).is_some() {
                    continue;
                }
                // A folder, or a link that leads nowhere, is no model.
                if !path.is_file() {
                    continue;
                }
                let mut bytes = Vec::new();
                let read =
                    File::open(&path).and_then(|f| f.take(MAX_FILE_BYTES).read_to_end(&mut bytes));
                if read.is_err() {
                    return Err(format!(
                        "cannot read `{}`, which may include a file that would change, so \
                         nothing is changed",
                        short(&name)
                    ));
                }
                let text = String::from_utf8_lossy(&bytes);
                if let Some(file) = includes_of(&name, &text).iter().find(|c| reached(c)) {
                    return refused(&name, file);
                }
            }
        }
        Ok(())
    }

    /// The range that a rename at `pos` starts from and the name as it is
    /// written there, or why there can be no rename.
    pub(crate) fn prepare(&self, pos: Position) -> Result<(Range, String), String> {
        let target = self.target(pos)?;
        let text = self.model.map.text(self.file);
        let index = LineIndex::new(text);
        let offset = index.offset(pos);
        let here = target
            .places
            .iter()
            .map(|p| p.span)
            .filter(|s| s.file == self.file)
            // The left side `dv` of `dv/dt` stands one byte before its place.
            .find(|s| s.start() <= offset + 1 && offset <= s.end())
            .ok_or_else(|| refusal(NoTarget::Nothing))?;
        Ok((
            index.range(here.start(), here.end()),
            text[here.start()..here.end()].to_string(),
        ))
    }

    /// The edits that rename the name at `pos` to `new`.
    pub(crate) fn edits(&self, pos: Position, new: &str) -> Result<Edits, String> {
        let target = self.target(pos)?;
        let map = &self.model.map;
        let spans = refs::rename(&self.model.loaded, map, &target, new)?;
        let mut overlay = self.overlay.clone();
        let mut top = String::new();
        let mut edits: HashMap<u32, Vec<TextEdit>> = HashMap::new();
        for file in self.files() {
            let (name, old) = (map.name(file), map.text(file));
            let index = LineIndex::new(old);
            let mut text = old.to_string();
            // From the end, so that the earlier places stay where they are.
            for span in spans.iter().rev().filter(|s| s.file == file) {
                text.replace_range(span.start()..span.end(), new);
                edits.entry(file.0).or_default().push(TextEdit::new(
                    index.range(span.start(), span.end()),
                    new.to_string(),
                ));
            }
            // A closed file is checked also without an edit: it can hold a new
            // place of the name by now.
            let closed = self.overlay.buffer(name).is_none() && file != self.model.top;
            if closed && read_shown(Path::new(name)).map_or(true, |disk| disk != old) {
                return Err(format!(
                    "`{}` changed on disk since it was read; try again",
                    short(name)
                ));
            }
            if file == self.model.top {
                top.clone_from(&text);
            }
            overlay.set_buffer(name, text);
        }
        let mut loader = overlay.loader(self.dir);
        let edited = analyze(map.name(self.model.top), top, &mut loader);
        if edited.file_names() != self.model.file_names() {
            return Err(
                "the model would read other files after this rename, so nothing is changed"
                    .to_string(),
            );
        }
        refs::check_renamed(
            &self.model.loaded,
            &edited.loaded,
            &edited.map,
            &target.key,
            new,
        )?;
        let mut out: Edits = edits
            .into_iter()
            .map(|(file, edits)| (map.name(FileId(file)).to_string(), edits))
            .collect();
        out.sort_by(|a, b| a.0.cmp(&b.0));
        Ok(out)
    }
}
