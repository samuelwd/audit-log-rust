#!/bin/sh
# Clippy without features and with each alone, then the documentation and every test with
# all of them.
set -eu
cd "$(dirname "$0")/.."
# A library has no Cargo.lock in its repository: without one, the first step makes it.
root=$(dirname "$(cargo locate-project --workspace --message-format plain)")
[ -f "$root/Cargo.lock" ] || cargo generate-lockfile
cargo fmt --all --check
cargo clippy --locked --all-targets -- -D warnings
for feature in decision ocsf ecs cef leef forward http splunk elasticsearch otlp syslog syslog-tls; do
  cargo clippy --locked --all-targets --features "$feature" -- -D warnings
done
cargo clippy --locked --all-targets --all-features -- -D warnings
RUSTDOCFLAGS="-D warnings" cargo doc --locked --all-features --no-deps
cargo test --locked --all-features
