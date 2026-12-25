//! A pgfplots `axis` with one line per series and one mark per special point.

use crate::error::{ErrorKind, LatexError};
use crate::escape::label;
use crate::input::{
    Object, as_object, number, number_array, reject_unknown, take_array, take_digits,
    take_opt_string, take_string,
};
use crate::num::format_significant;
use crate::{PGFPLOTS_COMPAT, Rendered, standalone_document, take_standalone};
use serde_json::Value;

/// pdflatex stops with "TeX capacity exceeded" when a picture holds too much data. The memory a
/// point takes grows with the length of its two numbers as written, so the file says that
/// pdflatex may run out of memory when `points * WORDS_PER_POINT + characters * WORDS_PER_CHAR`,
/// all series together, is above `PDFLATEX_WORDS`. Measured 2026-12-24 with TeX Live (main memory
/// 6000000 words): 24000 points of short numbers, 12000 of numbers with 17 digits and 11000 of
/// those with three-digit exponents do not compile; 22000, 16000 of 6 digits with three-digit
/// exponents and 10000 of the longest ones do. MiKTeX was not measured.
const PDFLATEX_WORDS: usize = 4_400_000;
const WORDS_PER_POINT: usize = 180;
const WORDS_PER_CHAR: usize = 6;

struct Series {
    name: Option<String>,
    /// The pgfplots line style: none (solid), `dashed` or `dotted`.
    style: Option<&'static str>,
    color: Option<(u8, u8, u8)>,
    x: Vec<f64>,
    y: Vec<f64>,
}

struct Mark {
    label: String,
    x: f64,
    y: f64,
}

/// Two marks are at one place when both of their drawn numbers differ by at most this share of
/// the range of the figure: about a quarter of a point on the default axis, where two labels
/// cover each other.
const SAME_PLACE: f64 = 1e-3;

/// The text of each mark's node: the labels of all the marks at its place, at the first of them,
/// and `None` for the others. Also whether any node names more than one label.
fn joined_labels(
    series: &[Series],
    marks: &[Mark],
    places: &[(String, String)],
) -> (Vec<Option<String>>, bool) {
    let reach = |all: &mut dyn Iterator<Item = f64>| {
        let (lo, hi) = all.fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), v| {
            (lo.min(v), hi.max(v))
        });
        // Scaled before the difference, which can overflow.
        hi * SAME_PLACE - lo * SAME_PLACE
    };
    let dx =
        reach(&mut (series.iter().flat_map(|s| &s.x).copied()).chain(marks.iter().map(|m| m.x)));
    let dy =
        reach(&mut (series.iter().flat_map(|s| &s.y).copied()).chain(marks.iter().map(|m| m.y)));
    // The numbers as the file writes them: that is where TeX draws.
    let drawn = |s: &str| s.parse::<f64>().unwrap_or(f64::NAN);
    // One entry per place: its numbers, its first mark and the labels it has so far.
    let mut firsts: Vec<(f64, f64, usize, Vec<&str>)> = Vec::new();
    for (i, (m, (x, y))) in marks.iter().zip(places).enumerate() {
        let (x, y) = (drawn(x), drawn(y));
        let near = firsts
            .iter_mut()
            .find(|f| (f.0 - x).abs() <= dx && (f.1 - y).abs() <= dy);
        match near {
            Some(f) => {
                // A label that was blanked leaves no comma behind.
                if !m.label.is_empty() && !f.3.contains(&m.label.as_str()) {
                    f.3.push(&m.label);
                }
            }
            None => firsts.push((x, y, i, vec![&m.label])),
        }
    }
    let mut out = vec![None; marks.len()];
    let mut joined = false;
    for (_, _, i, names) in firsts {
        let names: Vec<String> = names
            .into_iter()
            .filter(|n| !n.is_empty())
            .map(label)
            .collect();
        joined |= names.len() > 1;
        out[i] = Some(names.join(", "));
    }
    (out, joined)
}

pub(crate) fn render(mut obj: Object) -> Result<Rendered, LatexError> {
    let standalone = take_standalone(&mut obj)?;
    let digits = take_digits(&mut obj)?;
    let xlabel = take_string(&mut obj, "xlabel")?;
    let ylabel = take_string(&mut obj, "ylabel")?;
    let title = take_opt_string(&mut obj, "title")?;
    let external = take_data_mode(&mut obj)?;
    let basename = take_opt_string(&mut obj, "basename")?;
    let series = take_series(take_array(&mut obj, "series")?)?;
    let marks = match obj.remove("marks") {
        None => Vec::new(),
        Some(Value::Array(a)) => take_marks(&a)?,
        Some(_) => {
            return Err(LatexError::new(
                ErrorKind::BadInput,
                "`marks` must be an array",
            ));
        }
    };
    reject_unknown(&obj, "the figure")?;

    if series.is_empty() {
        return Err(LatexError::new(
            ErrorKind::EmptySeries,
            "the figure has no series",
        ));
    }
    let basename = match (external, basename) {
        (true, Some(b)) => {
            check_basename(&b)?;
            Some(b)
        }
        (true, None) => {
            return Err(LatexError::new(
                ErrorKind::BadName,
                "`basename` is required when `data` is \"external\"",
            ));
        }
        (false, Some(_)) => {
            return Err(LatexError::new(
                ErrorKind::BadInput,
                "`basename` is only used when `data` is \"external\"",
            ));
        }
        (false, None) => None,
    };

    let fmt = |x: f64| format_significant(x, digits);
    // Marks at one place get one node, "BP, LP": each label once, in the order of the marks, as
    // the diagram of Studio writes them.
    let places: Vec<(String, String)> = marks.iter().map(|m| (fmt(m.x), fmt(m.y))).collect();
    let (nodes, joined) = joined_labels(&series, &marks, &places);
    let mut nodes = nodes.into_iter();
    let data_name = |i: usize| format!("{}-s{}.dat", basename.as_deref().unwrap_or(""), i + 1);

    let mut body = String::new();
    body.push_str(&format!(
        "% PhaseCont figure. Needs \\usepackage{{pgfplots}} and \\pgfplotsset{{compat={PGFPLOTS_COMPAT}}}.\n"
    ));
    let mut data_files = Vec::new();
    if external {
        let names: Vec<String> = (0..series.len()).map(data_name).collect();
        body.push_str(&format!(
            "% Data files: {} (keep them next to the document that reads this file).\n",
            names.join(", ")
        ));
    }
    let points: usize = series.iter().map(|s| s.x.len()).sum();
    let note_at = body.len();
    let mut chars = 0usize;
    // With the default clip mode a label at the right edge is cut, so LPC would print as LP.
    body.push_str("\\begin{tikzpicture}\n\\begin{axis}[\n  clip mode=individual,\n");
    body.push_str(&format!("  xlabel={{{}}},\n", label(&xlabel)));
    body.push_str(&format!("  ylabel={{{}}},\n", label(&ylabel)));
    if let Some(t) = &title {
        body.push_str(&format!("  title={{{}}},\n", label(t)));
    }
    if joined {
        // Without it pgfplots cuts a node at the edge of the axis, and a joined label loses
        // whole names there.
        body.push_str("  clip mode=individual,\n");
    }
    body.push_str("]\n");

    for (i, s) in series.iter().enumerate() {
        // A line through one point draws nothing. A run of one point at the end of the run
        // before it is already drawn by that line, as in `Branch.plot`.
        let at_end =
            |p: &Series| p.x.len() > 1 && p.x.last() == s.x.last() && p.y.last() == s.y.last();
        let lone = s.x.len() == 1 && !(i > 0 && at_end(&series[i - 1]));
        let mark = if lone { "*" } else { "none" };
        let mut opts = vec![format!("mark={mark}")];
        if let Some(style) = s.style {
            opts.push(style.to_string());
        }
        if let Some((r, g, b)) = s.color {
            let color = format!("{{rgb,255:red,{r};green,{g};blue,{b}}}");
            opts.push(format!("color={color}"));
            // The cycle list of `addplot+` fills its marks in its own colour.
            if lone {
                opts.push(format!("mark options={{solid, fill={color}}}"));
            }
        }
        if s.name.is_none() {
            opts.push("forget plot".to_string());
        }
        body.push_str(&format!("\\addplot+[{}]", opts.join(", ")));
        if external {
            let file = data_name(i);
            body.push_str(&format!(" table[x=x, y=y] {{{file}}};\n"));
            let mut content = String::from("x y\n");
            for (x, y) in s.x.iter().zip(&s.y) {
                let (x, y) = (fmt(*x), fmt(*y));
                chars += x.len() + y.len();
                content.push_str(&format!("{x} {y}\n"));
            }
            data_files.push((file, content));
        } else {
            body.push_str(" coordinates {\n");
            for (x, y) in s.x.iter().zip(&s.y) {
                let (x, y) = (fmt(*x), fmt(*y));
                chars += x.len() + y.len();
                body.push_str(&format!("  ({x},{y})\n"));
            }
            body.push_str("};\n");
        }
        if let Some(name) = &s.name {
            body.push_str(&format!("\\addlegendentry{{{}}}\n", label(name)));
        }
    }
    if points * WORDS_PER_POINT + chars * WORDS_PER_CHAR > PDFLATEX_WORDS {
        body.insert_str(
            note_at,
            &format!(
                "% {points} points: pdflatex can run out of memory on a figure with this much data; compile with lualatex.\n"
            ),
        );
    }
    for (x, y) in &places {
        body.push_str(&format!(
            "\\addplot[only marks, mark=*, forget plot] coordinates {{({x},{y})}};\n"
        ));
        if let Some(Some(names)) = nodes.next() {
            body.push_str(&format!(
                "\\node[above right] at (axis cs:{x},{y}) {{{names}}};\n"
            ));
        }
    }
    body.push_str("\\end{axis}\n\\end{tikzpicture}\n");

    let tex = if standalone {
        standalone_document(
            &format!("\\usepackage{{pgfplots}}\n\\pgfplotsset{{compat={PGFPLOTS_COMPAT}}}\n"),
            &body,
        )
    } else {
        body
    };
    Ok(Rendered { tex, data_files })
}

/// `data` is `"inline"` (the default) or `"external"`. Returns true for external.
fn take_data_mode(obj: &mut Object) -> Result<bool, LatexError> {
    match obj.remove("data") {
        None => Ok(false),
        Some(Value::String(s)) if s == "inline" => Ok(false),
        Some(Value::String(s)) if s == "external" => Ok(true),
        Some(v) => Err(LatexError::new(
            ErrorKind::BadInput,
            format!("`data` must be \"inline\" or \"external\", got {v}"),
        )),
    }
}

fn check_basename(b: &str) -> Result<(), LatexError> {
    let ok = !b.is_empty()
        && b.len() <= 100
        && b.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-');
    if ok {
        Ok(())
    } else {
        Err(LatexError::new(
            ErrorKind::BadName,
            format!("`basename` must have 1 to 100 characters from A-Z a-z 0-9 _ -, got {b:?}"),
        ))
    }
}

fn take_series(items: Vec<Value>) -> Result<Vec<Series>, LatexError> {
    let mut out = Vec::with_capacity(items.len());
    for (i, item) in items.iter().enumerate() {
        let n = i + 1;
        let mut s = as_object(item, &format!("series {n}"))?.clone();
        let name = take_opt_string(&mut s, "name")?;
        let class = take_string(&mut s, "class")
            .map_err(|e| LatexError::new(e.kind(), format!("series {n}: {e}")))?;
        let style = match class.as_str() {
            "stable" => None,
            "unstable" => Some("dashed"),
            // Stability not computed (a delay cycle).
            "unknown" => Some("dotted"),
            other => {
                return Err(LatexError::new(
                    ErrorKind::BadInput,
                    format!(
                        "series {n}: `class` must be \"stable\", \"unstable\" or \"unknown\", got {other:?}"
                    ),
                ));
            }
        };
        let color = match take_opt_string(&mut s, "color")? {
            None => None,
            Some(c) => Some(parse_color(&c).ok_or_else(|| {
                LatexError::new(
                    ErrorKind::BadInput,
                    format!("series {n}: `color` must look like #RRGGBB, got {c:?}"),
                )
            })?),
        };
        let x = s.remove("x").ok_or_else(|| {
            LatexError::new(ErrorKind::BadInput, format!("series {n}: `x` is required"))
        })?;
        let y = s.remove("y").ok_or_else(|| {
            LatexError::new(ErrorKind::BadInput, format!("series {n}: `y` is required"))
        })?;
        reject_unknown(&s, &format!("series {n}"))?;
        let x = number_array(&x, &format!("series {n}, x"))?;
        let y = number_array(&y, &format!("series {n}, y"))?;
        if x.len() != y.len() {
            return Err(LatexError::new(
                ErrorKind::LengthMismatch,
                format!("series {n}: x has {} points and y has {}", x.len(), y.len()),
            ));
        }
        if x.is_empty() {
            return Err(LatexError::new(
                ErrorKind::EmptySeries,
                format!("series {n} has no points"),
            ));
        }
        out.push(Series {
            name,
            style,
            color,
            x,
            y,
        });
    }
    Ok(out)
}

fn take_marks(items: &[Value]) -> Result<Vec<Mark>, LatexError> {
    let mut out = Vec::with_capacity(items.len());
    for (i, item) in items.iter().enumerate() {
        let n = i + 1;
        let mut m = as_object(item, &format!("mark {n}"))?.clone();
        let label = take_string(&mut m, "label")
            .map_err(|e| LatexError::new(e.kind(), format!("mark {n}: {e}")))?;
        // `type` belongs to the table rows, which share this object. A figure ignores it.
        take_opt_string(&mut m, "type")?;
        let x = m.remove("x").ok_or_else(|| {
            LatexError::new(ErrorKind::BadInput, format!("mark {n}: `x` is required"))
        })?;
        let y = m.remove("y").ok_or_else(|| {
            LatexError::new(ErrorKind::BadInput, format!("mark {n}: `y` is required"))
        })?;
        reject_unknown(&m, &format!("mark {n}"))?;
        out.push(Mark {
            label,
            x: number(&x, &format!("mark {n}, x"))?,
            y: number(&y, &format!("mark {n}, y"))?,
        });
    }
    Ok(out)
}

fn parse_color(s: &str) -> Option<(u8, u8, u8)> {
    let hex = s.strip_prefix('#')?;
    if hex.len() != 6 || !hex.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let byte = |i: usize| u8::from_str_radix(&hex[i..i + 2], 16).ok();
    Some((byte(0)?, byte(2)?, byte(4)?))
}
