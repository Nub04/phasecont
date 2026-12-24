//! Greek letters in labels come out as math commands, which pdflatex and lualatex print.

use pc_latex::{Kind, render};

const FIGURE: &str = r#"{"digits":3,"xlabel":"λ","ylabel":"µ of x_1, ω","title":"α φ Γ Ο",
  "series":[{"class":"stable","name":"β","x":[0,1],"y":[0,1]}],
  "marks":[{"label":"ε ϵ","x":0,"y":0}]}"#;

#[test]
fn a_figure_writes_greek_letters_as_math_commands() {
    let tex = render(Kind::Pgfplots, FIGURE).unwrap().tex;
    for want in [
        r"xlabel={\ensuremath{\lambda}}",
        r"ylabel={µ of x\_1, \ensuremath{\omega}}",
        r"title={\ensuremath{\alpha} \ensuremath{\varphi} \ensuremath{\Gamma} O}",
        r"\addlegendentry{\ensuremath{\beta}}",
        r"{\ensuremath{\varepsilon} \ensuremath{\epsilon}};",
    ] {
        assert!(tex.contains(want), "{want} is not in\n{tex}");
    }
    assert!(tex.chars().all(|c| !('\u{370}'..='\u{3ff}').contains(&c)));
}

#[test]
fn a_table_writes_greek_letters_as_math_commands() {
    let tex = render(
        Kind::Table,
        r#"{"digits":3,"columns":["μ"],"rows":[{"label":"H λ","type":"σ","values":[1]}]}"#,
    )
    .unwrap()
    .tex;
    for want in [
        r"\ensuremath{\mu}",
        r"H \ensuremath{\lambda}",
        r"\ensuremath{\sigma}",
    ] {
        assert!(tex.contains(want), "{want} is not in\n{tex}");
    }
}
