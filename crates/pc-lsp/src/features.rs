//! What the server answers besides diagnostics: hover, completion, document
//! symbols, go to definition, find references, the links of include lines and
//! code actions.
//!
//! All of them work on one [`Analysis`] and on the file of the request.
//! The name at a position is the one the lexer reads there, so a comment and
//! the text after `done` have none. Inside a function definition a name that
//! is one of its parameters stands for that parameter. Any other name is looked
//! up in the declared symbols of the model first and then in the builtin table
//! of `pc-ode`. The name an array is written with, `x` in `x[j]`, stands for
//! the names its lines declare. A name that the model builds from an array
//! template (`x1` from `x[1..3]`) is found, and its definition is the
//! template line.

use std::collections::HashMap;

use lsp_types::{
    CodeAction, CodeActionKind, CodeActionOrCommand, CompletionItem, CompletionItemKind,
    Diagnostic, DocumentLink, DocumentSymbol, Hover, HoverContents, Location, MarkupContent,
    MarkupKind, Position, Range, SymbolKind as LspKind, TextEdit, Uri, WorkspaceEdit,
};
use pc_ode::builtins::{BUILTINS, Builtin, builtin, yields_to_model};
use pc_ode::options::{NAMES, NUMBERED};
use pc_ode::refs::{self, NoTarget, Target};
use pc_ode::{FileId, Ident, ModelKind, Span, StateKind, StmtKind, Symbol, SymbolKind, TokenKind};

use crate::analysis::Analysis;
use crate::convert::LineIndex;
use crate::diagnostics::SOURCE;
use crate::overlay::OverlayLoader;

/// The byte range of the identifier that touches `offset`: the one the
/// offset is inside, or the one that ends at it. Identifiers are ASCII
/// letters, digits and `_`. An offset past the end or inside a character is
/// moved back to a character start first.
pub fn word_at(text: &str, offset: usize) -> Option<(usize, usize)> {
    let mut offset = offset.min(text.len());
    while !text.is_char_boundary(offset) {
        offset -= 1;
    }
    let is_word = |b: u8| b.is_ascii_alphanumeric() || b == b'_';
    let bytes = text.as_bytes();
    let mut start = offset;
    while start > 0 && is_word(bytes[start - 1]) {
        start -= 1;
    }
    let mut end = offset;
    while end < bytes.len() && is_word(bytes[end]) {
        end += 1;
    }
    (start < end).then_some((start, end))
}

/// The text of `file` and the byte range of the name the reader reads at
/// `pos`: the one the position is inside, or the one that ends there. A comment
/// and the text after `done` hold none.
fn name_at(a: &Analysis, file: FileId, pos: Position) -> Option<(&str, usize, usize)> {
    if file.0 as usize >= a.map.file_count() {
        return None;
    }
    let text = a.map.text(file);
    let offset = LineIndex::new(text).offset(pos);
    let (tokens, _) = pc_ode::lex(file, text);
    let after = tokens.partition_point(|t| t.span.start() <= offset);
    // Two names never touch, so at most one of the last two tokens is one.
    let at = (after.saturating_sub(2)..after)
        .rev()
        .find(|&i| tokens[i].kind == TokenKind::Name && offset <= tokens[i].span.end())?;
    let (start, end) = (tokens[at].span.start(), tokens[at].span.end());
    // A line that starts with `"` is a comment whose words are still tokens.
    let first = tokens[..at]
        .iter()
        .rposition(|t| t.kind == TokenKind::Newline)
        .map_or(0, |i| i + 1);
    if text[tokens[first].span.start()..].starts_with('"') {
        return None;
    }
    // `done` ends the file, so nothing after it is read. An included file's
    // own `done` is not kept.
    let done = a
        .loaded
        .expanded
        .statements
        .iter()
        .rfind(|s| s.kind == StmtKind::Done && s.span.file == file);
    if done.is_some_and(|s| start >= s.span.end()) {
        return None;
    }
    Some((text, start, end))
}

fn symbol_of<'a>(a: &'a Analysis, word: &str) -> Option<&'a Symbol> {
    a.loaded.info.symbol(&word.to_ascii_lowercase())
}

/// The function and the parameter that `word`, at byte `start` of `file`,
/// stands for: the definition around it has a parameter of that name, or
/// `word` is `argK` and it has `K` parameters. A parameter hides a global name
/// of the same spelling inside the function body (language.md).
fn argument_of<'a>(
    a: &'a Analysis,
    file: FileId,
    word: &str,
    start: usize,
) -> Option<(&'a Ident, &'a Ident)> {
    let key = word.to_ascii_lowercase();
    let holds = |span: Span| span.file == file && (span.start()..span.end()).contains(&start);
    a.loaded.expanded.statements.iter().find_map(|s| {
        let StmtKind::Function { name, params, .. } = &s.kind else {
            return None;
        };
        if !holds(s.span) || holds(name.span) {
            return None;
        }
        let param = params
            .iter()
            .find(|p| p.key() == key)
            .or_else(|| match key.as_bytes() {
                [b'a', b'r', b'g', k @ b'1'..=b'9'] => params.get(usize::from(k - b'1')),
                _ => None,
            })?;
        Some((name, param))
    })
}

/// True when a `[` follows the name that ends at `end`.
fn is_indexed(text: &str, end: usize) -> bool {
    text[end..].trim_start_matches([' ', '\t']).starts_with('[')
}

/// Of the names that array lines declare for `root`, written `root[..]`,
/// those with the lowest and the highest index.
fn array_of<'a>(a: &'a Analysis, root: &str) -> Option<(&'a Symbol, &'a Symbol)> {
    let members = a.loaded.info.symbols.iter().filter_map(|s| {
        a.loaded.expanded.statements.get(s.stmt)?.array_template?;
        let index: i64 = s.name.key().get(root.len()..)?.parse().ok()?;
        // The line that declares the name has the root and then the index.
        let source = a.map.text(s.name.span.file).get(s.name.span.start()..)?;
        let written = source.get(..root.len())?.eq_ignore_ascii_case(root);
        (written && is_indexed(source, root.len())).then_some((index, s))
    });
    let low = members.clone().min_by_key(|m| m.0)?;
    let high = members.max_by_key(|m| m.0)?;
    Some((low.1, high.1))
}

fn plural(n: usize) -> String {
    if n == 1 {
        "1 argument".to_string()
    } else {
        format!("{n} arguments")
    }
}

/// What a declared name is, for hover, completion and the document symbols.
/// A state declared as `x'=...` in a map (`@ meth=discrete`, SPEC 8t) is a map
/// variable, since the model iterates it.
fn describe(a: &Analysis, kind: SymbolKind) -> String {
    match kind {
        SymbolKind::State(StateKind::Ode) if a.loaded.info.kind == ModelKind::Map => {
            "map variable".to_string()
        }
        SymbolKind::State(StateKind::Ode) => "ODE variable".to_string(),
        SymbolKind::State(StateKind::Map) => "map variable".to_string(),
        SymbolKind::State(StateKind::Markov) => "Markov variable".to_string(),
        SymbolKind::Parameter => "parameter".to_string(),
        SymbolKind::Number => "number".to_string(),
        SymbolKind::Derived => "derived parameter".to_string(),
        SymbolKind::Fixed => "fixed quantity".to_string(),
        SymbolKind::Aux => "aux quantity".to_string(),
        SymbolKind::Function { params } => format!("function of {}", plural(params)),
        SymbolKind::Table => "table".to_string(),
        SymbolKind::Wiener => "Wiener variable".to_string(),
    }
}

fn describe_builtin(b: &Builtin) -> String {
    let mut text = match b.arity {
        Some(n) => format!("builtin function of {}", plural(n)),
        None => "builtin function".to_string(),
    };
    // Every function that is not smooth has a derivative rule, except the random ones.
    if !b.smooth && !b.simulation_only {
        text.push_str(". It is not smooth: continuation uses the derivative of the active branch");
    } else if !b.smooth {
        text.push_str(". Continuation cannot use it, because it has no derivative");
    }
    if b.simulation_only {
        text.push_str(". A model that calls it can only be simulated");
    }
    text
}

fn symbol_kind(kind: SymbolKind) -> LspKind {
    match kind {
        SymbolKind::State(_) => LspKind::VARIABLE,
        SymbolKind::Parameter | SymbolKind::Derived => LspKind::CONSTANT,
        SymbolKind::Number => LspKind::NUMBER,
        SymbolKind::Fixed | SymbolKind::Aux => LspKind::FIELD,
        SymbolKind::Function { .. } => LspKind::FUNCTION,
        SymbolKind::Table => LspKind::ARRAY,
        SymbolKind::Wiener => LspKind::EVENT,
    }
}

fn completion_kind(kind: SymbolKind) -> CompletionItemKind {
    match kind {
        SymbolKind::State(_) | SymbolKind::Fixed | SymbolKind::Aux | SymbolKind::Wiener => {
            CompletionItemKind::VARIABLE
        }
        SymbolKind::Parameter | SymbolKind::Number | SymbolKind::Derived => {
            CompletionItemKind::CONSTANT
        }
        SymbolKind::Function { .. } | SymbolKind::Table => CompletionItemKind::FUNCTION,
    }
}

/// The range of a span in its own file, or `None` for a span whose file the
/// source map does not have (a placeholder span).
fn span_range(a: &Analysis, span: Span) -> Option<Range> {
    if span.file.0 as usize >= a.map.file_count() {
        return None;
    }
    let text = a.map.text(span.file);
    Some(LineIndex::new(text).range(span.start(), span.end()))
}

/// The most bytes of a declaring statement that hover shows.
const HOVER_LINE_BYTES: usize = 200;

/// The lines that declare `symbol`, without their indentation. A statement longer than
/// [`HOVER_LINE_BYTES`] is cut to that many bytes around the name, with `...` at each cut.
fn declaring_lines(a: &Analysis, symbol: &Symbol) -> Option<String> {
    let stmt = a.loaded.expanded.statements.get(symbol.stmt)?;
    let name = symbol.name.span;
    if !stmt.span.contains(name) || name.file.0 as usize >= a.map.file_count() {
        return None;
    }
    let text = a.map.text(name.file);
    let from = text[..stmt.span.start()]
        .rfind(['\n', '\r'])
        .map_or(0, |i| i + 1);
    let to = text[stmt.span.end()..]
        .find(['\n', '\r'])
        .map_or(text.len(), |i| stmt.span.end() + i);
    let whole = text[from..to].trim();
    if whole.len() <= HOVER_LINE_BYTES {
        return Some(whole.to_string());
    }
    let mut start = name.start().saturating_sub(HOVER_LINE_BYTES / 2).max(from);
    while !text.is_char_boundary(start) {
        start -= 1;
    }
    let mut end = (start + HOVER_LINE_BYTES).min(to);
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    let before = if start > from { "... " } else { "" };
    let after = if end < to { " ..." } else { "" };
    Some(format!("{before}{}{after}", text[start..end].trim()))
}

/// Hover text for the name at `pos`: what a declared name is, with the line
/// that declares it unless it is a state or noise, or the signature of a
/// builtin.
pub fn hover(a: &Analysis, file: FileId, pos: Position) -> Option<Hover> {
    let (text, start, end) = name_at(a, file, pos)?;
    let word = &text[start..end];
    let value = if let Some((function, param)) = argument_of(a, file, word, start) {
        if param.key() == word.to_ascii_lowercase() {
            format!("`{}`: argument of `{}`", param.text, function.text)
        } else {
            format!(
                "`{word}`: argument of `{}`, declared as `{}`",
                function.text, param.text
            )
        }
    } else if let Some(symbol) = symbol_of(a, word) {
        let mut value = format!("`{}`: {}", symbol.name.text, describe(a, symbol.kind));
        // A name that one line declares also shows that line.
        if !matches!(symbol.kind, SymbolKind::State(_) | SymbolKind::Wiener)
            && let Some(lines) = declaring_lines(a, symbol)
        {
            value.push_str(&format!("\n\n```ode\n{lines}\n```"));
        }
        value
    } else if let Some((low, high)) = is_indexed(text, end).then(|| array_of(a, word)).flatten() {
        let kind = describe(a, low.kind);
        let (low, high) = (&low.name.text, &high.name.text);
        if low == high {
            format!("`{word}`: array, `{low}` ({kind})")
        } else {
            format!("`{word}`: array, `{low}` to `{high}` ({kind})")
        }
    } else {
        let b = builtin(&word.to_ascii_lowercase())?;
        format!("`{}`: {}", b.name, describe_builtin(b))
    };
    Some(Hover {
        contents: HoverContents::Markup(MarkupContent {
            kind: MarkupKind::Markdown,
            value,
        }),
        range: Some(LineIndex::new(text).range(start, end)),
    })
}

/// The words that start a statement PhaseCont reads.
const STATEMENT_WORDS: [&str; 12] = [
    "par", "init", "number", "aux", "table", "global", "markov", "wiener", "set", "only", "done",
    "#include",
];

/// The words that only a formula has.
const FORMULA_WORDS: [&str; 5] = ["pi", "t", "if", "then", "else"];

/// True when a formula can stand after `head`, the text of a line before the
/// word at the cursor, without its indentation. A line that starts with a
/// keyword and a blank is read by its first letter, as the parser reads it.
fn in_formula(head: &str) -> bool {
    // A comment, and the value of `x(0)=`, which is a number.
    if head.contains(['#', '"']) || head.contains("(0)=") {
        return false;
    }
    let word = head
        .find(|c: char| !c.is_ascii_alphabetic())
        .unwrap_or(head.len());
    let (first, rest) = head.split_at(word);
    let keyword = rest.starts_with([' ', '\t']) && !rest.trim_start().starts_with(['=', '(']);
    match first.bytes().next().map(|b| b.to_ascii_lowercase()) {
        // Lists of names and values.
        Some(b'p' | b'n' | b'i' | b'w' | b'o' | b's') if keyword => false,
        Some(b'a') if keyword => head.contains('='),
        Some(b't' | b'g' | b'm') if keyword => true,
        _ => head.contains([
            '=', '{', '(', '+', '-', '*', '/', '^', '<', '>', '&', '|', ',',
        ]),
    }
}

/// The keywords that can stand after `head`: the words that start a statement
/// at the start of a line, and in a formula the ones only a formula has.
fn keyword_items(head: &str) -> Vec<CompletionItem> {
    let (words, detail): (&[&str], &str) = match head {
        "" => (&STATEMENT_WORDS, "starts a line"),
        // The `#` is typed already.
        "#" => (&["include"], "starts a line"),
        _ if in_formula(head) => (&FORMULA_WORDS, "word of a formula"),
        _ => (&[], ""),
    };
    words
        .iter()
        .map(|&word| CompletionItem {
            label: word.to_string(),
            kind: Some(CompletionItemKind::KEYWORD),
            detail: Some(detail.to_string()),
            ..CompletionItem::default()
        })
        .collect()
}

/// Completion items at `pos`. On a line that starts with `@` they are the
/// option names. Elsewhere they are the builtins, the declared names and the
/// keywords that can stand there. The client filters them by the prefix it has.
pub fn completion(a: &Analysis, file: FileId, pos: Position) -> Vec<CompletionItem> {
    if file.0 as usize >= a.map.file_count() {
        return Vec::new();
    }
    let text = a.map.text(file);
    let offset = LineIndex::new(text).offset(pos);
    let word_start = word_at(text, offset).map_or(offset, |(s, _)| s);
    let line_start = text[..word_start].rfind(['\n', '\r']).map_or(0, |i| i + 1);
    let head = text[line_start..word_start].trim_start();
    if head.starts_with('@') {
        // After `=`, up to the next blank or comma, a value goes, and no option name does.
        let value = head.rsplit_once('=').is_some_and(|(_, after)| {
            !after
                .trim_start()
                .contains(|c: char| c == ',' || c.is_ascii_whitespace())
        });
        return if value { Vec::new() } else { option_items() };
    }
    let mut items: Vec<CompletionItem> = BUILTINS
        .iter()
        // A name that the model declares itself is listed as the model's. No formula can read an
        // aux quantity, so the builtin stays beside one.
        .filter(|b| {
            !(yields_to_model(b.name)
                && a.loaded
                    .info
                    .symbols
                    .iter()
                    .any(|s| s.name.key() == b.name && s.kind != SymbolKind::Aux))
        })
        .map(|b| CompletionItem {
            label: b.name.to_string(),
            kind: Some(CompletionItemKind::FUNCTION),
            detail: Some(describe_builtin(b)),
            ..CompletionItem::default()
        })
        .collect();
    items.extend(a.loaded.info.symbols.iter().map(|s| CompletionItem {
        label: s.name.text.to_string(),
        kind: Some(completion_kind(s.kind)),
        detail: Some(describe(a, s.kind)),
        ..CompletionItem::default()
    }));
    items.extend(keyword_items(head));
    items
}

fn option_items() -> Vec<CompletionItem> {
    let numbered = NUMBERED
        .iter()
        .flat_map(|&(root, lo, hi)| (lo..=hi).map(move |n| format!("{root}{n}")));
    NAMES
        .iter()
        .map(|n| n.to_string())
        .chain(numbered)
        .map(|label| CompletionItem {
            label,
            kind: Some(CompletionItemKind::PROPERTY),
            detail: Some("option".to_string()),
            ..CompletionItem::default()
        })
        .collect()
}

/// The names declared in `file`, in declaration order, as a flat list.
#[allow(deprecated)] // `DocumentSymbol::deprecated` has no default in lsp-types.
pub fn document_symbols(a: &Analysis, file: FileId) -> Vec<DocumentSymbol> {
    if file.0 as usize >= a.map.file_count() {
        return Vec::new();
    }
    // One index for all of them: building it reads the whole file.
    let index = LineIndex::new(a.map.text(file));
    a.loaded
        .info
        .symbols
        .iter()
        .filter(|s| s.name.span.file == file)
        .map(|s| {
            let range = index.range(s.name.span.start(), s.name.span.end());
            DocumentSymbol {
                name: s.name.text.to_string(),
                detail: Some(describe(a, s.kind)),
                kind: symbol_kind(s.kind),
                tags: None,
                deprecated: None,
                range,
                selection_range: range,
                children: None,
            }
        })
        .collect()
}

/// One link for each `#include` line of the document whose file the loader may
/// read. A missing or refused file gives none; its diagnostic says why.
pub fn document_links(
    a: &Analysis,
    loader: &mut OverlayLoader<'_>,
    uri_of: &mut dyn FnMut(&str) -> Option<Uri>,
) -> Vec<DocumentLink> {
    let text = a.map.text(a.top);
    let Some(last) = text.rfind("#include") else {
        return Vec::new();
    };
    // Nothing after the last include line adds a link, so a long model is not
    // parsed to its end. A backslash may join that line to the next one.
    let end = text[last..]
        .find(['\n', '\r'])
        .map_or(text.len(), |n| last + n);
    let head = if text[last..end].contains('\\') {
        text
    } else {
        &text[..end]
    };
    // The analysis holds the statements of the included files instead of the
    // include lines, so the document is parsed again.
    let (model, _) = pc_ode::parse(head, a.top);
    let from = a.map.name(a.top);
    let index = LineIndex::new(text);
    model
        .statements
        .iter()
        .filter_map(|s| match &s.kind {
            StmtKind::Include { path, path_span } => Some((path, path_span)),
            _ => None,
        })
        .take(pc_ode::MAX_INCLUDES)
        .filter_map(|(path, span)| {
            // The include pass reads a name in quotes without them.
            let quoted = ['"', '\'']
                .iter()
                .find_map(|&q| path.strip_prefix(q)?.strip_suffix(q));
            let (name, _) = loader.resolve(from, quoted.unwrap_or(path)).ok()?;
            Some(DocumentLink {
                range: index.range(span.start(), span.end()),
                target: Some(uri_of(&name)?),
                tooltip: None,
                data: None,
            })
        })
        .collect()
}

/// Where the name at `pos` is declared. A builtin, an undeclared name and a
/// declaration whose file has no URI give `None`.
pub fn definition(
    a: &Analysis,
    file: FileId,
    pos: Position,
    uri_of: &mut dyn FnMut(&str) -> Option<Uri>,
) -> Option<Location> {
    let (text, start, end) = name_at(a, file, pos)?;
    let word = &text[start..end];
    let target = match argument_of(a, file, word, start) {
        Some((_, param)) => param.span,
        None => match symbol_of(a, word) {
            Some(symbol) => symbol.name.span,
            None if is_indexed(text, end) => array_of(a, word)?.0.name.span,
            None => return None,
        },
    };
    let range = span_range(a, target)?;
    let uri = uri_of(a.map.name(target.file))?;
    Some(Location::new(uri, range))
}

/// The name of the model at `pos` with every place it stands.
pub(crate) fn target_at(a: &Analysis, file: FileId, pos: Position) -> Result<Target, NoTarget> {
    let (text, start, end) = name_at(a, file, pos).ok_or(NoTarget::Nothing)?;
    refs::target(&a.loaded, file, start, &text[start..end])
}

/// The text of the model at `span`, when the span lies in a file of it.
fn written(a: &Analysis, span: Span) -> Option<&str> {
    if span.file.0 as usize >= a.map.file_count() {
        return None;
    }
    a.map.text(span.file).get(span.start()..span.end())
}

/// Every place of the name at `pos` in the files of the model, with its
/// declaration when `declaration`. A place where an array line writes the name
/// with an index, such as `x[j]`, is not listed, and a name that the model
/// does not declare has none.
pub fn references(
    a: &Analysis,
    file: FileId,
    pos: Position,
    declaration: bool,
    uri_of: &mut dyn FnMut(&str) -> Option<Uri>,
) -> Vec<Location> {
    let Ok(target) = target_at(a, file, pos) else {
        return Vec::new();
    };
    let mut files: HashMap<FileId, Option<(Uri, LineIndex<'_>)>> = HashMap::new();
    target
        .places
        .iter()
        .filter(|p| declaration || !p.declaration)
        .filter(|p| written(a, p.span).is_some_and(|w| w.eq_ignore_ascii_case(&target.key)))
        .filter_map(|p| {
            let (uri, index) = files
                .entry(p.span.file)
                .or_insert_with(|| {
                    let uri = uri_of(a.map.name(p.span.file))?;
                    Some((uri, LineIndex::new(a.map.text(p.span.file))))
                })
                .as_ref()?;
            let range = index.range(p.span.start(), p.span.end());
            Some(Location::new(uri.clone(), range))
        })
        .collect()
}

/// One fix that the server put into a diagnostic's `data`.
struct DataFix {
    /// The title the server chose, if it gave one.
    title: Option<String>,
    range: Range,
    new_text: String,
}

fn read_fix(value: &serde_json::Value) -> Option<DataFix> {
    let range = serde_json::from_value(value.get("range")?.clone()).ok()?;
    let new_text = value.get("newText")?.as_str()?.to_string();
    let title = value
        .get("title")
        .and_then(serde_json::Value::as_str)
        .map(str::to_string);
    Some(DataFix {
        title,
        range,
        new_text,
    })
}

/// The fixes in a diagnostic's `data`, preferred first: the titled list
/// `fixes` when it reads as one, else the single `fix`. An entry that does
/// not read as a fix is left out.
fn fixes_of(d: &Diagnostic) -> Vec<DataFix> {
    let Some(data) = d.data.as_ref() else {
        return Vec::new();
    };
    let listed: Vec<DataFix> = data
        .get("fixes")
        .and_then(serde_json::Value::as_array)
        .map(|a| a.iter().filter_map(read_fix).collect())
        .unwrap_or_default();
    if !listed.is_empty() {
        return listed;
    }
    data.get("fix").and_then(read_fix).into_iter().collect()
}

/// Quick fixes for the diagnostics of `uri` that a code action request
/// echoes back, one action per fix. The first fix of a diagnostic is the
/// preferred one. A diagnostic from another source, one without a fix, and
/// one whose data does not read as a fix give nothing.
pub fn code_actions(uri: &Uri, diagnostics: &[Diagnostic]) -> Vec<CodeActionOrCommand> {
    diagnostics
        .iter()
        .filter(|d| d.source.as_deref() == Some(SOURCE))
        .flat_map(|d| {
            fixes_of(d)
                .into_iter()
                .enumerate()
                .map(move |(i, fix)| (d, i, fix))
        })
        .map(|(d, i, fix)| {
            let title = fix.title.unwrap_or_else(|| {
                if fix.new_text.is_empty() {
                    "Remove this text".to_string()
                } else {
                    format!("Replace with `{}`", fix.new_text)
                }
            });
            let edit = TextEdit::new(fix.range, fix.new_text);
            CodeActionOrCommand::CodeAction(CodeAction {
                title,
                kind: Some(CodeActionKind::QUICKFIX),
                diagnostics: Some(vec![d.clone()]),
                edit: Some(WorkspaceEdit {
                    changes: Some(HashMap::from([(uri.clone(), vec![edit])])),
                    ..WorkspaceEdit::default()
                }),
                is_preferred: Some(i == 0),
                ..CodeAction::default()
            })
        })
        .collect()
}

#[cfg(test)]
mod tests;
