#![cfg(feature = "acp-wire")]

use std::{path::Path, process::Command};

fn exercise(mode: &str) {
    let fixture = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/rex_owner.py");
    let status = Command::new("python3")
        .args(["-I", "-S"])
        .arg(fixture)
        .arg(env!("CARGO_BIN_EXE_rat-rex-owner"))
        .arg(mode)
        .status()
        .unwrap();
    assert!(status.success(), "Rex owner fixture failed: {status}");
}

#[test]
fn rex_owner_launch_focus_attach_and_exact_resume() {
    exercise("lifecycle");
}

#[test]
fn rex_owner_exact_load_preserves_one_journal_for_both_observers() {
    exercise("lifecycle-load");
}
