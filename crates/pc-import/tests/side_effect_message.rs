//! A call with a side effect is refused with one message, as a statement and as a value.

use pc_import::{FunctionInput, from_function};

fn refusal(body: &str) -> String {
    let text = format!("function dx = f(t,x)\n{body}\ndx = -x;\nend\n");
    let state_names = ["u".to_string()];
    let result = from_function(&FunctionInput {
        text: &text,
        state_names: Some(&state_names),
        init: &[1.0],
        ..Default::default()
    });
    match result {
        Ok(_) => panic!("`{body}` was translated"),
        Err(e) => e.to_string(),
    }
}

#[test]
fn a_random_number_statement_says_it_draws_random_numbers() {
    for name in ["rand", "randn", "randi"] {
        let message = refusal(&format!("{name}(3);"));
        assert!(message.contains("draws random numbers"), "{message}");
    }
}

#[test]
fn a_statement_and_a_value_get_the_same_message() {
    // The message without the source position, which differs between the two forms.
    let text = |m: String| {
        let from = m.find('`').expect("a name");
        let to = m.find(" (line ").expect("a position");
        m[from..to].to_string()
    };
    for name in ["rand", "disp", "error"] {
        let statement = text(refusal(&format!("{name}(3);")));
        let value = text(refusal(&format!("r = {name}(3);")));
        assert_eq!(statement, value);
    }
}
