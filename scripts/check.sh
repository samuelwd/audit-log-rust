#!/bin/sh
# Clippy without features and with each alone, then the documentation and every test with
# all of them but `fips`, and the checks of `fips`: scripts/check.sh [module folder]
set -eu
module=${1:+$(cd "$1" && pwd)}
cd "$(dirname "$0")/.."
all=cef,decision,ecs,elasticsearch,leef,ocsf,otlp,splunk,syslog-tls
# A library has no Cargo.lock in its repository: without one, the first step makes it.
root=$(dirname "$(cargo locate-project --workspace --message-format plain)")
[ -f "$root/Cargo.lock" ] || cargo generate-lockfile
cargo fmt --all --check
cargo clippy --locked --all-targets -- -D warnings
# Without an implementation of the hashes, one error says what is missing.
said=$(cargo check --locked --lib --no-default-features 2>&1) &&
  { echo "it builds without \`digests\` and \`fips\`" >&2; exit 1; }
[ "$(printf '%s\n' "$said" | grep '^error' | grep -v 'could not compile')" = \
  'error: audit-log needs the feature `digests`, which is a default one, or `fips`' ] ||
  { printf '%s\n' "$said" >&2; exit 1; }
for feature in decision ocsf ecs cef leef forward http splunk elasticsearch otlp syslog syslog-tls; do
  cargo clippy --locked --all-targets --features "$feature" -- -D warnings
done
cargo clippy --locked --all-targets --features "$all" -- -D warnings
RUSTDOCFLAGS="-D warnings" cargo doc --locked --features "$all" --no-deps
cargo test --locked --features "$all"
sh scripts/check-fips.sh ${module:+"$module"}
if [ -z "$module" ]; then
  echo "Everything passed. SKIPPED, because no OpenSSL FIPS module was given:"
  echo "  the FIPS build itself, its lints, and its tests (scripts/check-fips.sh <module folder>)"
fi
