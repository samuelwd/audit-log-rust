//! Any text in any place of an event, in every format. `src/fuzzing.rs` says what
//! must hold.
#![no_main]

libfuzzer_sys::fuzz_target!(|bytes: &[u8]| audit_log::fuzzing::check(bytes));
