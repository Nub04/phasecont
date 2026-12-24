use super::*;

#[test]
fn a_backslash_of_a_name_is_written_as_percent_5c_off_windows() {
    let uri = uri_for(r"/w/..\m.ode", false).unwrap();
    assert_eq!(uri.as_str(), "file:///w/..%5Cm.ode");
    assert_eq!(path_from_uri(uri.as_str()).as_deref(), Some(r"/w/..\m.ode"));
}

#[test]
fn a_windows_path_keeps_its_uri() {
    let uri = uri_for(r"C:\Users\me\m.ode", true).unwrap();
    assert_eq!(uri.as_str(), "file:///C:/Users/me/m.ode");
    let uri = uri_for(r"C:\Users\me\m.ode", false).unwrap();
    assert_eq!(uri.as_str(), "file:///C:/Users/me/m.ode");
    let uri = uri_for(r"/w\m.ode", true).unwrap();
    assert_eq!(uri.as_str(), "file:///w/m.ode");
}
