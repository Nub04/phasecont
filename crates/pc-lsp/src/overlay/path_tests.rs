use super::*;

// `fold` reads names as this system does, so on Windows the form of the other
// systems cannot be asked for.
#[cfg(not(windows))]
#[test]
fn a_backslash_of_a_name_is_kept_off_windows() {
    assert_eq!(
        normalize_for(r"/w/a\..\..\m.ode", false),
        r"/w/a\..\..\m.ode"
    );
    assert_eq!(normalize_for(r"/w/my\models/../m.ode", false), "/w/m.ode");
}

#[test]
fn a_backslash_separates_names_in_a_windows_path() {
    assert_eq!(normalize_for(r"C:\w\a\..\m.ode", true), "C:/w/m.ode");
    assert_eq!(normalize_for(r"C:/w/sub\..\..\m.ode", true), "C:/m.ode");
}

#[cfg(not(windows))]
#[test]
fn a_folder_with_a_backslash_in_its_name_is_not_a_wider_root() {
    let name = normalize_for(r"/w/a\..\..", false);
    assert!(!is_under("/w/secret.ode", &name));
    assert!(!is_under("/secret.ode", &name));
}

#[cfg(windows)]
#[test]
fn a_windows_path_is_folded_as_before() {
    assert_eq!(normalize_path(r"C:\w\a\..\m.ode"), "C:/w/m.ode");
}
