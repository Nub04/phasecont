//! SBML (levels 2 and 3, core only) to `.ode` text.
//!
//! The reader keeps what an ODE model needs: compartments, species, parameters, reactions with
//! MathML kinetic laws, rate rules and assignment rules. Each reaction becomes a fixed quantity
//! named by the reaction id, and each species that reactions change becomes a state whose
//! right side is the signed sum of those reaction rates (divided by the compartment size for a
//! concentration). Nothing is inlined, so the text is about as large as the XML.
//!
//! These are refused by name, with their position: events, function definitions, initial
//! assignments, algebraic rules, delays, stoichiometry math, conversion factors, rules that
//! change a compartment size or a stoichiometry, and packages marked `required`. A species
//! quantity, a parameter value or a compartment size that the model needs and the file does not
//! give is an error. Nothing defaults to 0.

use std::cell::Cell;
use std::collections::{BTreeSet, HashMap, HashSet};
use std::hash::{BuildHasher, DefaultHasher, Hasher, RandomState};
use std::rc::Rc;

use roxmltree::{Document, Node as X, ParsingOptions};

use crate::emit::{Imported, MAX_OUTPUT, OdeModel, State, emit, too_long};
use crate::error::{ImportError, Kind, Result, line_col};
use crate::expr::{Expr, Op};
use crate::mathml;

/// Largest SBML file the reader accepts.
pub const MAX_XML: usize = 16 << 20;
/// Most XML nodes the reader parses.
const NODES_LIMIT: u32 = 1_000_000;

struct Src<'t> {
    text: &'t str,
}

fn local<'a>(n: X<'a, '_>) -> &'a str {
    n.tag_name().name()
}

/// Most kinds of ignored element that get a warning line of their own.
const MAX_UNREAD: usize = 20;

/// Records an element of SBML itself that the reader skips. Elements of packages, which have
/// another namespace, are left alone.
fn note_unread<'a>(unread: &mut BTreeSet<(&'a str, &'a str)>, parent: X<'a, '_>, n: X<'a, '_>) {
    if n.tag_name().namespace() == n.document().root_element().tag_name().namespace()
        && !matches!(local(n), "notes" | "annotation")
    {
        unread.insert((local(parent), local(n)));
    }
}

/// The elements of a reaction, of its species reference lists and of its kinetic law that the
/// reader skips.
fn unread_in_reaction<'a>(unread: &mut BTreeSet<(&'a str, &'a str)>, reaction: X<'a, '_>) {
    for part in reaction.children().filter(X::is_element) {
        match local(part) {
            "listOfReactants" | "listOfProducts" => {
                for r in part.children().filter(X::is_element) {
                    if local(r) != "speciesReference" {
                        note_unread(unread, part, r);
                    }
                }
            }
            "kineticLaw" => {
                for list in part.children().filter(X::is_element) {
                    match local(list) {
                        "math" => {}
                        "listOfParameters" | "listOfLocalParameters" => {
                            for p in list.children().filter(X::is_element) {
                                if !matches!(local(p), "parameter" | "localParameter") {
                                    note_unread(unread, list, p);
                                }
                            }
                        }
                        _ => note_unread(unread, part, list),
                    }
                }
            }
            "listOfModifiers" => {}
            _ => note_unread(unread, reaction, part),
        }
    }
}

impl Src<'_> {
    fn err(&self, at: usize, kind: Kind, msg: impl Into<String>) -> ImportError {
        let (l, c) = line_col(self.text, at);
        ImportError::at(kind, msg, l, c)
    }

    fn id(&self, n: X) -> Result<String> {
        match n.attribute("id") {
            Some(s) if !s.trim().is_empty() => Ok(s.trim().to_string()),
            _ => Err(self.err(
                n.range().start,
                Kind::Syntax,
                format!("a `{}` element has no `id`", local(n)),
            )),
        }
    }

    fn req(&self, n: X, attr: &str) -> Result<String> {
        match n.attribute(attr) {
            Some(s) if !s.trim().is_empty() => Ok(s.trim().to_string()),
            _ => Err(self.err(
                n.range().start,
                Kind::Syntax,
                format!("a `{}` element has no `{attr}`", local(n)),
            )),
        }
    }

    fn num(&self, n: X, attr: &str) -> Result<Option<f64>> {
        let Some(raw) = n.attribute(attr) else {
            return Ok(None);
        };
        let v: f64 = raw.trim().parse().map_err(|_| {
            self.err(
                n.range().start,
                Kind::Syntax,
                format!("`{attr}=\"{}\"` is not a number", raw.trim()),
            )
        })?;
        if !v.is_finite() {
            return Err(self.err(
                n.range().start,
                Kind::Unsupported,
                format!(
                    "`{attr}=\"{}\"` is not finite, and `.ode` has no literal for it",
                    raw.trim()
                ),
            ));
        }
        Ok(Some(v))
    }

    fn flag(&self, n: X, attr: &str) -> Result<Option<bool>> {
        match n.attribute(attr).map(str::trim) {
            None => Ok(None),
            Some("true" | "1") => Ok(Some(true)),
            Some("false" | "0") => Ok(Some(false)),
            Some(other) => Err(self.err(
                n.range().start,
                Kind::Syntax,
                format!("`{attr}=\"{other}\"` is not true or false"),
            )),
        }
    }
}

struct Compartment {
    id: String,
    size: Option<f64>,
}

struct Species {
    id: String,
    compartment: String,
    amount: Option<f64>,
    conc: Option<f64>,
    only_substance: bool,
    boundary: bool,
    constant: Option<bool>,
    at: usize,
}

struct Param {
    id: String,
    value: Option<f64>,
    constant: Option<bool>,
    at: usize,
}

/// A local parameter of a reaction. Its name in the text is the reaction id, `_`, its own id
/// and `pad` more underscores. The name is built only where the text holds it, so a long
/// reaction id is not copied once per local parameter.
struct Local {
    reaction: Rc<str>,
    id: String,
    pad: usize,
    value: Option<f64>,
    at: usize,
}

impl Local {
    fn name_len(&self) -> usize {
        self.reaction.len() + 1 + self.id.len() + self.pad
    }

    fn name(&self) -> String {
        let mut s = String::with_capacity(self.name_len());
        s.push_str(&self.reaction);
        s.push('_');
        s.push_str(&self.id);
        s.extend(std::iter::repeat_n('_', self.pad));
        s
    }

    fn is_named(&self, name: &str) -> bool {
        name.strip_prefix(&*self.reaction)
            .and_then(|r| r.strip_prefix('_'))
            .and_then(|r| r.strip_prefix(self.id.as_str()))
            .is_some_and(|r| r.len() == self.pad && r.bytes().all(|b| b == b'_'))
    }
}

/// The lower-case names in use, each held as a head that many names share and a tail of its
/// own: the reaction id and the rest for a local parameter, nothing and the id for the rest.
/// Two names are the same when head and tail together read the same.
#[derive(Default)]
struct Taken {
    seed: RandomState,
    by_hash: HashMap<u64, Vec<TakenName>>,
}

struct TakenName {
    head: Rc<str>,
    tail: String,
    /// Index of the local parameter that has this name.
    local: Option<usize>,
}

impl Taken {
    /// The hash state after the bytes of `s`. Every name is fed byte by byte, so where it is
    /// split into head and tail does not change its hash.
    fn feed(mut state: DefaultHasher, s: &str) -> DefaultHasher {
        for b in s.bytes() {
            state.write_u8(b);
        }
        state
    }

    fn head_state(&self, head: &str) -> DefaultHasher {
        Self::feed(self.seed.build_hasher(), head)
    }

    /// The entry that reads `head` + `tail`, whose hash is `hash`.
    fn find(&self, hash: u64, head: &str, tail: &str) -> Option<&TakenName> {
        self.by_hash.get(&hash)?.iter().find(|n| {
            // A head is shared by the names of one reaction, so the same one needs no read.
            if std::ptr::eq(&*n.head, head) {
                return n.tail == tail;
            }
            n.head.len() + n.tail.len() == head.len() + tail.len()
                && n.head
                    .bytes()
                    .chain(n.tail.bytes())
                    .eq(head.bytes().chain(tail.bytes()))
        })
    }

    fn insert(&mut self, hash: u64, head: Rc<str>, tail: String, local: Option<usize>) {
        self.by_hash
            .entry(hash)
            .or_default()
            .push(TakenName { head, tail, local });
    }

    /// The local parameter whose name, in any case, reads as `lower`.
    fn local(&self, lower: &str) -> Option<usize> {
        let hash = self.head_state(lower).finish();
        self.find(hash, "", lower)?.local
    }
}

struct Reaction {
    id: String,
    /// Species and signed stoichiometry: negative for reactants, positive for products.
    terms: Vec<(String, f64)>,
    /// The species references that have an id, with their stoichiometry.
    srefs: Vec<(String, f64)>,
    math: Expr,
    at: usize,
}

struct RuleDef {
    target: String,
    rate: bool,
    math: Option<Expr>,
    at: usize,
}

/// A value-carrying name that may become a `par`.
struct Candidate {
    name: String,
    value: Option<f64>,
    what: &'static str,
    at: Option<usize>,
}

fn xml_error(e: &roxmltree::Error) -> ImportError {
    match e {
        roxmltree::Error::NodesLimitReached => ImportError::new(
            Kind::TooLarge,
            "the XML has more nodes than the importer reads",
        ),
        roxmltree::Error::DtdDetected => ImportError::new(
            Kind::Xml,
            "the file has a DOCTYPE, which the importer refuses",
        ),
        other => {
            let p = other.pos();
            ImportError::at(Kind::Xml, other.to_string(), p.row, p.col)
        }
    }
}

/// Most namespace declarations open at one element, and most attributes of one element. The
/// XML parser does work that grows faster than the file with either number.
const MAX_OPEN_XMLNS: usize = 1000;
const MAX_ATTRIBUTES: usize = 10_000;

/// The end of the next `c` from `from`; `find` of a `char` is a memchr.
fn past_byte(text: &str, from: usize, c: u8) -> Option<usize> {
    text[from..].find(char::from(c)).map(|i| from + i + 1)
}

/// The end of the next `mark` from `from`. Every mark ends in `>`, so this is a memchr for it,
/// which costs less per short tag than a search for the whole mark.
fn past(text: &str, from: usize, mark: &str) -> Option<usize> {
    let mut at = from;
    loop {
        at = past_byte(text, at, b'>')?;
        if text.as_bytes()[from..at].ends_with(mark.as_bytes()) {
            return Some(at);
        }
    }
}

/// The first position from `j` whose byte `keep` refuses.
fn skip(b: &[u8], mut j: usize, keep: impl Fn(u8) -> bool) -> usize {
    while j < b.len() && keep(b[j]) {
        j += 1;
    }
    j
}

/// One pass over the tags that refuses a file over those limits, before the parser runs. Text in
/// comments, CDATA sections, processing instructions and quoted values does not count. Where the
/// XML is broken the pass stops and the parser says what is wrong.
fn check_tags(text: &str) -> Result<()> {
    let b = text.as_bytes();
    let space = |c: u8| matches!(c, b' ' | b'\t' | b'\n' | b'\r');
    // `open` holds (depth, declarations) of the open elements that declare any.
    let (mut open, mut depth, mut declared) = (Vec::<(usize, usize)>::new(), 0usize, 0usize);
    let mut at = 0;
    while let Some(tag) = past_byte(text, at, b'<') {
        let start = tag - 1;
        let rest = &text[start..];
        let next = if rest.starts_with("<!--") {
            past(text, start + 4, "-->")
        } else if rest.starts_with("<![CDATA[") {
            past(text, start + 9, "]]>")
        } else if rest.starts_with("<?") {
            past(text, start + 2, "?>")
        } else if rest.starts_with("<!") {
            None
        } else if rest.starts_with("</") {
            if let Some(&(d, n)) = open.last()
                && d == depth
            {
                declared -= n;
                open.pop();
            }
            depth = depth.saturating_sub(1);
            past_byte(text, tag, b'>')
        } else {
            let in_name = |c: u8| !space(c) && !matches!(c, b'/' | b'>' | b'=');
            let mut j = skip(b, tag, in_name);
            let (mut attributes, mut namespaces) = (0usize, 0usize);
            let next = loop {
                j = skip(b, j, space);
                match b.get(j) {
                    Some(b'>') => break Some((j + 1, false)),
                    Some(b'/') if b.get(j + 1) == Some(&b'>') => break Some((j + 2, true)),
                    _ => {}
                }
                let name_end = skip(b, j, in_name);
                let name = &b[j..name_end];
                j = skip(b, name_end, space);
                if name.is_empty() || b.get(j) != Some(&b'=') {
                    break None;
                }
                j = skip(b, j + 1, space);
                let Some(&quote @ (b'"' | b'\'')) = b.get(j) else {
                    break None;
                };
                // A byte loop: the values are short.
                let close = skip(b, j + 1, |c| c != quote);
                if close == b.len() {
                    break None;
                }
                j = close + 1;
                attributes += 1;
                namespaces += usize::from(name == b"xmlns" || name.starts_with(b"xmlns:"));
            };
            let refuse = |message: String| {
                let (l, c) = line_col(text, start);
                Err(ImportError::at(Kind::TooLarge, message, l, c))
            };
            if attributes > MAX_ATTRIBUTES {
                return refuse(format!(
                    "an element has {attributes} attributes; the importer reads at most \
                     {MAX_ATTRIBUTES} on one element"
                ));
            }
            if declared + namespaces > MAX_OPEN_XMLNS {
                return refuse(format!(
                    "{} XML namespace declarations are open at this element; the importer reads \
                     at most {MAX_OPEN_XMLNS}",
                    declared + namespaces
                ));
            }
            next.map(|(end, empty)| {
                if !empty {
                    depth += 1;
                    if namespaces > 0 {
                        open.push((depth, namespaces));
                        declared += namespaces;
                    }
                }
                end
            })
        };
        let Some(next) = next else {
            break;
        };
        at = next;
    }
    Ok(())
}

/// Translates an SBML file (UTF-8 bytes) to `.ode` text.
pub fn from_sbml(bytes: &[u8]) -> Result<Imported> {
    if bytes.len() > MAX_XML {
        return Err(ImportError::new(
            Kind::TooLarge,
            format!("the SBML file is longer than {MAX_XML} bytes"),
        ));
    }
    let text = std::str::from_utf8(bytes).map_err(|e| {
        ImportError::new(
            Kind::Xml,
            format!(
                "the file is not UTF-8 text (invalid byte after offset {})",
                e.valid_up_to()
            ),
        )
    })?;
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    check_tags(text)?;
    let opts = ParsingOptions {
        allow_dtd: false,
        nodes_limit: NODES_LIMIT,
        ..ParsingOptions::default()
    };
    let doc = Document::parse_with_options(text, opts).map_err(|e| xml_error(&e))?;
    let src = Src { text };
    Reader::new(&src).run(&doc)
}

struct Reader<'s, 't> {
    src: &'s Src<'t>,
    warnings: Vec<String>,
    /// Bytes of the names counted so far that the text will hold: a lower bound of its length.
    named: usize,
}

impl<'s, 't> Reader<'s, 't> {
    fn new(src: &'s Src<'t>) -> Self {
        Reader {
            src,
            warnings: Vec::new(),
            named: 0,
        }
    }

    fn run(mut self, doc: &Document) -> Result<Imported> {
        let src = self.src;
        let root = doc.root_element();
        if local(root) != "sbml" {
            return Err(src.err(
                root.range().start,
                Kind::Syntax,
                format!("the root element is `{}`, not `sbml`", local(root)),
            ));
        }
        let level = src.req(root, "level")?;
        match level.as_str() {
            "2" | "3" => {}
            "1" => {
                return Err(src.err(
                    root.range().start,
                    Kind::Unsupported,
                    "SBML level 1 is not translated; convert the file to level 2 or 3",
                ));
            }
            other => {
                return Err(src.err(
                    root.range().start,
                    Kind::Unsupported,
                    format!("SBML level `{other}` is not translated"),
                ));
            }
        }
        let l3 = level == "3";
        for a in root.attributes() {
            if a.namespace().is_some()
                && a.name() == "required"
                && matches!(a.value().trim(), "true" | "1")
            {
                return Err(src.err(
                    root.range().start,
                    Kind::Unsupported,
                    "the file requires an SBML package, which the importer does not translate",
                ));
            }
        }
        let Some(model) = root
            .children()
            .find(|c| c.is_element() && local(*c) == "model")
        else {
            return Err(src.err(root.range().start, Kind::Syntax, "the file has no `model`"));
        };
        if model.attribute("conversionFactor").is_some() {
            return Err(src.err(
                model.range().start,
                Kind::Unsupported,
                "a model `conversionFactor` is not translated",
            ));
        }
        let title = model
            .attribute("name")
            .or_else(|| model.attribute("id"))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "SBML model".to_string());

        // Elements of SBML that no pass below reads, as (parent, name).
        let mut unread: BTreeSet<(&str, &str)> = BTreeSet::new();

        // Pass A: find the lists, and refuse what is not translated.
        let mut comp_nodes: Vec<X> = Vec::new();
        let mut species_nodes: Vec<X> = Vec::new();
        let mut param_nodes: Vec<X> = Vec::new();
        let mut rule_nodes: Vec<X> = Vec::new();
        let mut reaction_nodes: Vec<X> = Vec::new();
        for list in model.children().filter(X::is_element) {
            // SBML allows `notes` and `annotation` on every `listOf`; they are not items.
            let items = || {
                list.children()
                    .filter(|c| c.is_element() && !matches!(local(*c), "notes" | "annotation"))
            };
            match local(list) {
                "listOfFunctionDefinitions" => {
                    if let Some(f) = items().next() {
                        return Err(src.err(
                            f.range().start,
                            Kind::Unsupported,
                            "function definitions (`functionDefinition`) are not translated; \
                             write the function body into the kinetic law",
                        ));
                    }
                }
                "listOfInitialAssignments" => {
                    if let Some(f) = items().next() {
                        return Err(src.err(
                            f.range().start,
                            Kind::Unsupported,
                            "initial assignments (`initialAssignment`) are not translated; \
                             give the value in the element instead",
                        ));
                    }
                }
                "listOfEvents" => {
                    if let Some(f) = items().next() {
                        return Err(src.err(
                            f.range().start,
                            Kind::Unsupported,
                            "events (`event`) are not translated",
                        ));
                    }
                }
                "listOfConstraints" => {
                    if items().next().is_some() {
                        self.warnings
                            .push("the constraints in the file are ignored".to_string());
                    }
                }
                "listOfCompartments" => comp_nodes.extend(items()),
                "listOfSpecies" => species_nodes.extend(items()),
                "listOfParameters" => param_nodes.extend(items()),
                "listOfRules" => rule_nodes.extend(items()),
                "listOfReactions" => reaction_nodes.extend(items()),
                "notes"
                | "annotation"
                | "listOfUnitDefinitions"
                | "listOfCompartmentTypes"
                | "listOfSpeciesTypes" => {}
                _ => note_unread(&mut unread, model, list),
            }
        }

        // Pass B: compartments, species, parameters, and every id in the model.
        let mut ids: HashMap<String, &'static str> = HashMap::new();
        let mut claim = |id: &str, what: &'static str, at: usize| -> Result<()> {
            if let Some(prev) = ids.insert(id.to_string(), what) {
                return Err(src.err(
                    at,
                    Kind::NameCollision,
                    format!("the id `{id}` is used by a {prev} and by a {what}"),
                ));
            }
            Ok(())
        };

        let mut compartments: Vec<Compartment> = Vec::new();
        for n in &comp_nodes {
            if local(*n) != "compartment" {
                continue;
            }
            let id = src.id(*n)?;
            claim(&id, "compartment", n.range().start)?;
            if src.num(*n, "spatialDimensions")? == Some(0.0) {
                return Err(src.err(
                    n.range().start,
                    Kind::Unsupported,
                    format!("the compartment `{id}` has no spatial dimensions"),
                ));
            }
            compartments.push(Compartment {
                id,
                size: src.num(*n, "size")?,
            });
        }

        let mut species: Vec<Species> = Vec::new();
        for n in &species_nodes {
            if local(*n) != "species" {
                continue;
            }
            let id = src.id(*n)?;
            claim(&id, "species", n.range().start)?;
            if n.attribute("conversionFactor").is_some() {
                return Err(src.err(
                    n.range().start,
                    Kind::Unsupported,
                    format!("the `conversionFactor` of species `{id}` is not translated"),
                ));
            }
            let amount = src.num(*n, "initialAmount")?;
            let conc = src.num(*n, "initialConcentration")?;
            if amount.is_some() && conc.is_some() {
                return Err(src.err(
                    n.range().start,
                    Kind::Mismatch,
                    format!(
                        "the species `{id}` has both `initialAmount` and `initialConcentration`"
                    ),
                ));
            }
            species.push(Species {
                compartment: src.req(*n, "compartment")?,
                amount,
                conc,
                only_substance: src.flag(*n, "hasOnlySubstanceUnits")?.unwrap_or(false),
                boundary: src.flag(*n, "boundaryCondition")?.unwrap_or(false),
                constant: src.flag(*n, "constant")?,
                at: n.range().start,
                id,
            });
        }

        let mut params: Vec<Param> = Vec::new();
        for n in &param_nodes {
            if local(*n) != "parameter" {
                continue;
            }
            let id = src.id(*n)?;
            claim(&id, "parameter", n.range().start)?;
            params.push(Param {
                value: src.num(*n, "value")?,
                constant: src.flag(*n, "constant")?,
                at: n.range().start,
                id,
            });
        }

        let mut sref_ids: HashSet<String> = HashSet::new();
        for n in &reaction_nodes {
            if local(*n) != "reaction" {
                continue;
            }
            let id = src.id(*n)?;
            claim(&id, "reaction", n.range().start)?;
            for list in n.children().filter(X::is_element) {
                if matches!(local(list), "listOfReactants" | "listOfProducts") {
                    for r in list.children().filter(X::is_element) {
                        if let Some(rid) = r.attribute("id") {
                            claim(rid.trim(), "species reference", r.range().start)?;
                            sref_ids.insert(rid.trim().to_string());
                        }
                    }
                }
            }
        }

        for (items, kind) in [
            (&comp_nodes, "compartment"),
            (&species_nodes, "species"),
            (&param_nodes, "parameter"),
            (&reaction_nodes, "reaction"),
        ] {
            for n in items.iter().filter(|n| local(**n) != kind) {
                if let Some(list) = n.parent() {
                    note_unread(&mut unread, list, *n);
                }
            }
        }
        for n in &reaction_nodes {
            if local(*n) == "reaction" {
                unread_in_reaction(&mut unread, *n);
            }
        }
        let laws = |n: &X| {
            n.children()
                .filter(|c| c.is_element() && local(*c) == "kineticLaw")
                .count()
        };
        for n in reaction_nodes
            .iter()
            .filter(|n| local(**n) == "reaction" && laws(n) > 1)
        {
            self.warnings.push(format!(
                "the reaction `{}` has a second `kineticLaw`, which is ignored; only the first is read",
                n.attribute("id").unwrap_or("").trim()
            ));
        }
        for (parent, name) in unread.iter().take(MAX_UNREAD) {
            self.warnings.push(format!(
                "the element `{name}` in `{parent}` is ignored: the importer does not read it there; \
                 check its spelling"
            ));
        }
        if unread.len() > MAX_UNREAD {
            self.warnings.push(format!(
                "{} more kinds of element are ignored in the same way",
                unread.len() - MAX_UNREAD
            ));
        }

        // Pass C: reactions and rules.
        let mut taken = Taken::default();
        let none: Rc<str> = Rc::from("");
        for id in ids.keys() {
            let lower = id.to_ascii_lowercase();
            let hash = taken.head_state(&lower).finish();
            if taken.find(hash, "", &lower).is_none() {
                taken.insert(hash, Rc::clone(&none), lower, None);
            }
        }
        let mut locals: Vec<Local> = Vec::new();
        let mut reactions: Vec<Reaction> = Vec::new();
        for n in &reaction_nodes {
            if local(*n) != "reaction" {
                continue;
            }
            reactions.push(self.reaction(*n, l3, &mut taken, &mut locals)?);
        }

        let mut rules: Vec<RuleDef> = Vec::new();
        let mut rule_of: HashMap<String, usize> = HashMap::new();
        for n in &rule_nodes {
            let rate = match local(*n) {
                "assignmentRule" => false,
                "rateRule" => true,
                "algebraicRule" => {
                    return Err(src.err(
                        n.range().start,
                        Kind::Unsupported,
                        "algebraic rules (`algebraicRule`) are not translated",
                    ));
                }
                other => {
                    return Err(src.err(
                        n.range().start,
                        Kind::Unsupported,
                        format!("the rule `{other}` is not translated"),
                    ));
                }
            };
            let target = src.req(*n, "variable")?;
            let Some(m) = n.children().find(|c| c.is_element() && local(*c) == "math") else {
                return Err(src.err(
                    n.range().start,
                    Kind::MissingValue,
                    format!("the rule for `{target}` has no `math`"),
                ));
            };
            let math = mathml::convert(m, &|s: &str| s.to_string(), &mut self.warnings)?;
            if rule_of.insert(target.clone(), rules.len()).is_some() {
                return Err(src.err(
                    n.range().start,
                    Kind::Mismatch,
                    format!("two rules change `{target}`"),
                ));
            }
            rules.push(RuleDef {
                target,
                rate,
                math: Some(math),
                at: n.range().start,
            });
        }

        // Checks across the lists.
        let comp_ids: HashSet<&str> = compartments.iter().map(|c| c.id.as_str()).collect();
        let species_ids: HashSet<&str> = species.iter().map(|s| s.id.as_str()).collect();
        let param_ids: HashSet<&str> = params.iter().map(|p| p.id.as_str()).collect();
        for s in &species {
            if !comp_ids.contains(s.compartment.as_str()) {
                return Err(src.err(
                    s.at,
                    Kind::Undeclared,
                    format!(
                        "the species `{}` is in the compartment `{}`, which the file does not define",
                        s.id, s.compartment
                    ),
                ));
            }
        }
        for r in &reactions {
            for (sp, _) in &r.terms {
                if !species_ids.contains(sp.as_str()) {
                    return Err(src.err(
                        r.at,
                        Kind::Undeclared,
                        format!("the reaction `{}` uses the species `{sp}`, which the file does not define", r.id),
                    ));
                }
            }
        }
        for rule in &rules {
            let t = rule.target.as_str();
            if comp_ids.contains(t) {
                return Err(src.err(
                    rule.at,
                    Kind::Unsupported,
                    format!(
                        "a rule changes the size of the compartment `{t}`, which is not translated"
                    ),
                ));
            }
            if sref_ids.contains(t) {
                return Err(src.err(
                    rule.at,
                    Kind::Unsupported,
                    format!("a rule changes the stoichiometry `{t}`, which is not translated"),
                ));
            }
            if !species_ids.contains(t) && !param_ids.contains(t) {
                return Err(src.err(
                    rule.at,
                    Kind::Undeclared,
                    format!("a rule changes `{t}`, which is not a species or a parameter"),
                ));
            }
        }

        // Which species do reactions change, and by how much.
        let mut part: HashMap<&str, Vec<(&str, f64)>> = HashMap::new();
        for r in &reactions {
            for (sp, c) in &r.terms {
                part.entry(sp.as_str())
                    .or_default()
                    .push((r.id.as_str(), *c));
            }
        }

        let size_of: HashMap<&str, Option<f64>> = compartments
            .iter()
            .map(|c| (c.id.as_str(), c.size))
            .collect();

        let mut fixed: Vec<(String, Expr)> = Vec::new();
        let mut states: Vec<State> = Vec::new();
        let mut cands: Vec<Candidate> = Vec::new();
        let mut rate_params: Vec<(usize, Expr)> = Vec::new();

        for c in &compartments {
            cands.push(Candidate {
                name: c.id.clone(),
                value: c.size,
                what: "compartment size",
                at: None,
            });
        }
        // Parameters: assignment targets become fixed quantities, rate targets states.
        for (i, p) in params.iter().enumerate() {
            match rule_of.get(&p.id).copied() {
                None => cands.push(Candidate {
                    name: p.id.clone(),
                    value: p.value,
                    what: "parameter",
                    at: Some(p.at),
                }),
                Some(ri) => {
                    if p.constant == Some(true) {
                        return Err(src.err(
                            p.at,
                            Kind::Mismatch,
                            format!("the parameter `{}` is constant and has a rule", p.id),
                        ));
                    }
                    if rules[ri].rate {
                        let math = rules[ri].math.take().expect("each rule is used once");
                        rate_params.push((i, math));
                    }
                }
            }
        }

        // Species.
        for s in &species {
            let participates = part.contains_key(s.id.as_str());
            let in_reaction_as_variable = participates && !s.boundary;
            let rule = rule_of.get(&s.id).copied();
            if s.constant == Some(true) {
                if rule.is_some() {
                    return Err(src.err(
                        s.at,
                        Kind::Mismatch,
                        format!("the species `{}` is constant and has a rule", s.id),
                    ));
                }
                if in_reaction_as_variable {
                    return Err(src.err(
                        s.at,
                        Kind::Mismatch,
                        format!(
                            "the species `{}` is constant, not a boundary species, and takes part in a reaction",
                            s.id
                        ),
                    ));
                }
            }
            let size = size_of.get(s.compartment.as_str()).copied().flatten();
            match rule {
                Some(ri) => {
                    if in_reaction_as_variable {
                        return Err(src.err(
                            s.at,
                            Kind::Mismatch,
                            format!(
                                "the species `{}` has a rule and also takes part in a reaction; \
                                 SBML requires `boundaryCondition=\"true\"` for that",
                                s.id
                            ),
                        ));
                    }
                    let math = rules[ri].math.take().expect("each rule is used once");
                    if rules[ri].rate {
                        let init = self.species_value(s, size)?.ok_or_else(|| {
                            src.err(
                                s.at,
                                Kind::MissingValue,
                                format!(
                                    "the species `{}` has a rate rule and no initial value",
                                    s.id
                                ),
                            )
                        })?;
                        states.push(State {
                            name: s.id.clone(),
                            rhs: math,
                            init: Some(init),
                        });
                    } else {
                        fixed.push((s.id.clone(), math));
                    }
                }
                None if in_reaction_as_variable => {
                    let init = self.species_value(s, size)?.ok_or_else(|| {
                        src.err(
                            s.at,
                            Kind::MissingValue,
                            format!(
                                "the species `{}` has no initial amount or concentration",
                                s.id
                            ),
                        )
                    })?;
                    let mut terms: Vec<Expr> = Vec::new();
                    let mut net: Vec<(&str, f64)> = Vec::new();
                    for (rid, c) in &part[s.id.as_str()] {
                        match net.iter_mut().find(|(r, _)| r == rid) {
                            Some(slot) => slot.1 += c,
                            None => net.push((rid, *c)),
                        }
                    }
                    for (rid, c) in net {
                        if c == 0.0 {
                            continue;
                        }
                        // Every copy is written out, so this is a lower bound of the text:
                        // refuse before the copies use up the memory.
                        self.named = self.named.saturating_add(rid.len());
                        if self.named > MAX_OUTPUT {
                            return Err(too_long());
                        }
                        let v = Expr::var(rid);
                        terms.push(if c == 1.0 {
                            v
                        } else if c == -1.0 {
                            Expr::negate(v)?
                        } else {
                            Expr::bin(Op::Mul, Expr::num(c)?, v)?
                        });
                    }
                    let mut rhs = match mathml::balanced(Op::Add, terms)? {
                        Some(e) => e,
                        None => Expr::num(0.0)?,
                    };
                    if !s.only_substance {
                        rhs = Expr::bin(Op::Div, rhs, Expr::var(s.compartment.as_str()))?;
                    }
                    states.push(State {
                        name: s.id.clone(),
                        rhs,
                        init: Some(init),
                    });
                }
                None => {
                    if !s.boundary && s.constant != Some(true) && !participates {
                        self.warnings.push(format!(
                            "the species `{}` is in no reaction and has no rule, so it stays constant",
                            s.id
                        ));
                    }
                    cands.push(Candidate {
                        name: s.id.clone(),
                        value: self.species_value(s, size)?,
                        what: "species",
                        at: Some(s.at),
                    });
                }
            }
        }

        for (i, math) in rate_params {
            let p = &params[i];
            let Some(v) = p.value else {
                return Err(src.err(
                    p.at,
                    Kind::MissingValue,
                    format!("the parameter `{}` has a rate rule and no value", p.id),
                ));
            };
            states.push(State {
                name: p.id.clone(),
                rhs: math,
                init: Some(v),
            });
        }
        // Assignment rules on parameters.
        for p in &params {
            if let Some(&ri) = rule_of.get(&p.id)
                && !rules[ri].rate
            {
                let math = rules[ri].math.take().expect("each rule is used once");
                fixed.push((p.id.clone(), math));
            }
        }

        // Reactions become fixed quantities. Local parameters join the candidates.
        let srefs: Vec<(String, f64)> = reactions
            .iter()
            .flat_map(|r| r.srefs.iter().cloned())
            .collect();
        let mut reaction_fixed: Vec<(String, Expr)> = Vec::new();
        for r in reactions {
            reaction_fixed.push((r.id, r.math));
        }
        reaction_fixed.append(&mut fixed);
        let mut fixed = reaction_fixed;

        // Which names do the expressions read?
        let mut referenced: HashSet<String> = HashSet::new();
        for (_, e) in &fixed {
            e.visit_vars(&mut |v| {
                referenced.insert(v.to_string());
            });
        }
        for s in &states {
            s.rhs.visit_vars(&mut |v| {
                referenced.insert(v.to_string());
            });
        }
        // In level 3 the id of a species reference in math is its stoichiometry, a constant here
        // since rules, initial assignments and events that could change it are refused.
        for (id, v) in srefs {
            if !referenced.contains(&id) {
                continue;
            }
            if !l3 {
                return Err(ImportError::new(
                    Kind::Undeclared,
                    format!(
                        "`{id}` is the id of a species reference, which has no value in the math \
                         of an SBML level 2 file; write the stoichiometry as a number there"
                    ),
                ));
            }
            fixed.push((id, Expr::num(v)?));
        }

        // The locals that some expression reads by name; the others are never named.
        let mut read: Vec<Option<&String>> = vec![None; locals.len()];
        for name in &referenced {
            if let Some(i) = taken.local(&name.to_ascii_lowercase())
                && locals[i].is_named(name)
            {
                read[i] = Some(name);
            }
        }
        for (l, name) in locals.into_iter().zip(read) {
            if let Some(name) = name {
                cands.push(Candidate {
                    name: name.clone(),
                    value: l.value,
                    what: "local parameter",
                    at: Some(l.at),
                });
            }
        }

        let mut par: Vec<(String, f64)> = Vec::new();
        for c in cands {
            match c.value {
                Some(v) => par.push((c.name, v)),
                None if referenced.contains(&c.name) => {
                    let msg = format!(
                        "the {} `{}` has no value, and the model uses it",
                        c.what, c.name
                    );
                    return Err(match c.at {
                        Some(at) => src.err(at, Kind::MissingValue, msg),
                        None => ImportError::new(Kind::MissingValue, msg),
                    });
                }
                None => self.warnings.push(format!(
                    "the {} `{}` has no value and nothing uses it, so it is left out",
                    c.what, c.name
                )),
            }
        }

        let fixed = sort_fixed(fixed)?;
        let model = OdeModel {
            title,
            params: par,
            fixed,
            states,
            functions: Vec::new(),
        };
        let mut out = emit(&model)?;
        let mut all = self.warnings;
        all.append(&mut out.warnings);
        out.warnings = all;
        Ok(out)
    }

    /// The initial value of a species as the quantity the state holds (a concentration unless
    /// `hasOnlySubstanceUnits`). `None` when the file gives no value.
    fn species_value(&self, s: &Species, size: Option<f64>) -> Result<Option<f64>> {
        let need = || {
            size.ok_or_else(|| {
                self.src.err(
                    s.at,
                    Kind::MissingValue,
                    format!(
                        "the species `{}` needs the size of compartment `{}` to convert its \
                         initial value, and the file gives none",
                        s.id, s.compartment
                    ),
                )
            })
        };
        let v = match (s.only_substance, s.amount, s.conc) {
            (_, None, None) => return Ok(None),
            (false, Some(a), _) => a / need()?,
            (false, None, Some(c)) | (true, Some(c), _) => c,
            (true, None, Some(c)) => c * need()?,
        };
        if !v.is_finite() {
            return Err(self.src.err(
                s.at,
                Kind::Mismatch,
                format!(
                    "the initial value of `{}` is not finite (compartment size 0?)",
                    s.id
                ),
            ));
        }
        Ok(Some(v))
    }

    fn reaction(
        &mut self,
        n: X,
        l3: bool,
        taken: &mut Taken,
        locals: &mut Vec<Local>,
    ) -> Result<Reaction> {
        let src = self.src;
        let id = src.id(n)?;
        let at = n.range().start;
        if src.flag(n, "fast")? == Some(true) {
            return Err(src.err(
                at,
                Kind::Unsupported,
                format!("the reaction `{id}` is marked `fast`, which is not translated"),
            ));
        }
        let mut terms: Vec<(String, f64)> = Vec::new();
        let mut srefs: Vec<(String, f64)> = Vec::new();
        for list in n.children().filter(X::is_element) {
            let sign = match local(list) {
                "listOfReactants" => -1.0,
                "listOfProducts" => 1.0,
                _ => continue,
            };
            for r in list.children().filter(X::is_element) {
                if local(r) != "speciesReference" {
                    continue;
                }
                if r.children()
                    .any(|c| c.is_element() && local(c) == "stoichiometryMath")
                {
                    return Err(src.err(
                        r.range().start,
                        Kind::Unsupported,
                        "`stoichiometryMath` is not translated",
                    ));
                }
                if r.attribute("denominator").is_some() {
                    return Err(src.err(
                        r.range().start,
                        Kind::Unsupported,
                        "a `denominator` on a species reference is not translated",
                    ));
                }
                let species = src.req(r, "species")?;
                let stoich = match src.num(r, "stoichiometry")? {
                    Some(v) => v,
                    None if l3 => {
                        return Err(src.err(
                            r.range().start,
                            Kind::MissingValue,
                            format!(
                                "the species reference to `{species}` in reaction `{id}` has no stoichiometry"
                            ),
                        ));
                    }
                    None => 1.0,
                };
                if let Some(rid) = r.attribute("id") {
                    srefs.push((rid.trim().to_string(), stoich));
                }
                terms.push((species, sign * stoich));
            }
        }

        let Some(law) = n
            .children()
            .find(|c| c.is_element() && local(*c) == "kineticLaw")
        else {
            return Err(src.err(
                at,
                Kind::MissingValue,
                format!("the reaction `{id}` has no kinetic law"),
            ));
        };
        // Own id of a local parameter to its index in `locals`.
        let mut local_map: HashMap<String, usize> = HashMap::new();
        let reaction: Rc<str> = Rc::from(id.as_str());
        let head: Rc<str> = Rc::from(id.to_ascii_lowercase());
        let mut head_state = None;
        for list in law.children().filter(X::is_element) {
            if !matches!(local(list), "listOfParameters" | "listOfLocalParameters") {
                continue;
            }
            for p in list.children().filter(X::is_element) {
                if !matches!(local(p), "parameter" | "localParameter") {
                    continue;
                }
                let lid = src.id(p)?;
                if local_map.contains_key(&lid) {
                    return Err(src.err(
                        p.range().start,
                        Kind::NameCollision,
                        format!("the reaction `{id}` has two local parameters called `{lid}`"),
                    ));
                }
                let state = head_state.get_or_insert_with(|| taken.head_state(&head));
                let mut tail = format!("_{}", lid.to_ascii_lowercase());
                let mut pad = 0;
                let hash = loop {
                    let hash = Taken::feed(state.clone(), &tail).finish();
                    if taken.find(hash, &head, &tail).is_none() {
                        break hash;
                    }
                    tail.push('_');
                    pad += 1;
                };
                taken.insert(hash, Rc::clone(&head), tail, Some(locals.len()));
                local_map.insert(lid.clone(), locals.len());
                locals.push(Local {
                    reaction: Rc::clone(&reaction),
                    id: lid,
                    pad,
                    value: src.num(p, "value")?,
                    at: p.range().start,
                });
            }
        }
        let Some(m) = law
            .children()
            .find(|c| c.is_element() && local(*c) == "math")
        else {
            return Err(src.err(
                law.range().start,
                Kind::MissingValue,
                format!("the kinetic law of reaction `{id}` has no `math`"),
            ));
        };
        // Every name is written where it is read, so each read counts before it is built.
        let named = Cell::new(self.named);
        let rename = |s: &str| match local_map.get(s) {
            Some(&i) => {
                named.set(named.get().saturating_add(locals[i].name_len()));
                if named.get() > MAX_OUTPUT {
                    s.to_string()
                } else {
                    locals[i].name()
                }
            }
            None => s.to_string(),
        };
        let math = mathml::convert(m, &rename, &mut self.warnings)?;
        self.named = named.get();
        if self.named > MAX_OUTPUT {
            return Err(too_long());
        }
        Ok(Reaction {
            id,
            terms,
            srefs,
            math,
            at,
        })
    }
}

/// Orders fixed quantities so each follows the ones it reads. Ties keep the input order.
fn sort_fixed(fixed: Vec<(String, Expr)>) -> Result<Vec<(String, Expr)>> {
    let n = fixed.len();
    let index: HashMap<&str, usize> = fixed
        .iter()
        .enumerate()
        .map(|(i, (name, _))| (name.as_str(), i))
        .collect();
    let mut dependents: Vec<Vec<usize>> = vec![Vec::new(); n];
    let mut indeg = vec![0usize; n];
    for (i, (_, e)) in fixed.iter().enumerate() {
        let mut deps: BTreeSet<usize> = BTreeSet::new();
        e.visit_vars(&mut |v| {
            if let Some(&j) = index.get(v) {
                deps.insert(j);
            }
        });
        for j in deps {
            dependents[j].push(i);
            indeg[i] += 1;
        }
    }
    let mut ready: BTreeSet<usize> = (0..n).filter(|&i| indeg[i] == 0).collect();
    let mut order: Vec<usize> = Vec::with_capacity(n);
    while let Some(i) = ready.pop_first() {
        order.push(i);
        for &d in &dependents[i] {
            indeg[d] -= 1;
            if indeg[d] == 0 {
                ready.insert(d);
            }
        }
    }
    if order.len() < n {
        let stuck: Vec<&str> = (0..n)
            .filter(|&i| indeg[i] > 0)
            .take(5)
            .map(|i| fixed[i].0.as_str())
            .collect();
        return Err(ImportError::new(
            Kind::Mismatch,
            format!(
                "these quantities depend on each other in a cycle: {}",
                stuck.join(", ")
            ),
        ));
    }
    let mut slots: Vec<Option<(String, Expr)>> = fixed.into_iter().map(Some).collect();
    Ok(order
        .into_iter()
        .map(|i| slots[i].take().expect("each index appears once"))
        .collect())
}
