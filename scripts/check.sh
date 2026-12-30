#!/bin/sh
# Runs all checks: scripts/check.sh [module folder]
#
# Runs Clippy with the default features and with each feature added alone, builds the
# documentation and runs all tests with every feature except `fips` and `fips-aws-lc`, and then
# runs scripts/check-fips.sh and scripts/check-fips-aws-lc.sh.
set -eu
module=${1:+$(cd "$1" && pwd)}
cd "$(dirname "$0")/.."
all=cef,decision,ecs,elasticsearch,leef,ocsf,otlp,splunk,syslog-tls
# A library's repository has no Cargo.lock, so the first step creates one if it's missing.
root=$(dirname "$(cargo locate-project --workspace --message-format plain)")
[ -f "$root/Cargo.lock" ] || cargo generate-lockfile
cargo fmt --all --check
cargo clippy --locked --all-targets -- -D warnings
# A build without `digests`, `fips`, and `fips-aws-lc` must fail with exactly one error, which
# names them.
said=$(cargo check --locked --lib --no-default-features 2>&1) &&
  { echo "it builds without \`digests\`, \`fips\`, and \`fips-aws-lc\`" >&2; exit 1; }
[ "$(printf '%s\n' "$said" | grep '^error' | grep -v 'could not compile')" = \
  'error: audit-log needs the feature `digests`, which is a default one, `fips`, or `fips-aws-lc`' ] ||
  { printf '%s\n' "$said" >&2; exit 1; }
for feature in decision ocsf ecs cef leef forward http splunk elasticsearch otlp syslog syslog-tls; do
  cargo clippy --locked --all-targets --features "$feature" -- -D warnings
done
cargo clippy --locked --all-targets --features "$all" -- -D warnings
RUSTDOCFLAGS="-D warnings" cargo doc --locked --features "$all" --no-deps
cargo test --locked --features "$all"
sh scripts/check-fips.sh ${module:+"$module"}
sh scripts/check-fips-aws-lc.sh
if [ -z "$module" ]; then
  echo "Everything passed. SKIPPED, because no OpenSSL FIPS module was given:"
  echo "  the FIPS build itself, its lints, and its tests (scripts/check-fips.sh <module folder>)"
fi
