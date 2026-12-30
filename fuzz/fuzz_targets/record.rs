//! Builds events from arbitrary text, and writes each event in every format that has a
//! form for it. `src/fuzzing.rs` lists the properties that must hold.
#![no_main]

libfuzzer_sys::fuzz_target!(|bytes: &[u8]| audit_log::fuzzing::check(bytes));
