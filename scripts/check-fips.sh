#!/bin/sh
# Checks the build with the feature `fips`:
#   scripts/check-fips.sh [module folder]
#
# Without a folder, it only checks the lists of features below, and that the
# dependencies contain no known crate for cryptography or random numbers except OpenSSL.
# With the folder of an OpenSSL FIPS module, it also builds and tests the crate. That
# needs the headers of OpenSSL 3.5 or later. `scripts/fips-env.sh` lists the files in
# the folder.
set -eu
cd "$(dirname "$0")/.."
root=$(dirname "$(cargo locate-project --workspace --message-format plain)")

# The features that can be combined with `fips`.
with=cef,decision,ecs,forward,leef,ocsf,syslog
# The features that can't be combined with `fips`.
without='digests elasticsearch http otlp splunk syslog-tls'
known=$(printf '%s\n' default fips $without $(echo $with | tr , ' ') | sort)
features=$(sed -n '/^\[features\]/,/^\[/s/^\([A-Za-z0-9_-][A-Za-z0-9_-]*\) *=.*/\1/p' Cargo.toml | sort)
[ "$features" = "$known" ] ||
  { echo "a feature is in neither list of this script:" "$features" >&2; exit 1; }
# The crates that a build with `fips` must not contain. Excludes matching crates by
# exact name or by family prefix.
others='aws-lc.*|bssl.*|boring.*|openssl-src|ring|rustls.*|native-tls|untrusted|webpki.*|graviola|libsodium.*|sodium.*|mbedtls.*|wolfssl.*|libcrux.*|orion|blake.*|sha[0-9-].*|sha1.*|sha2.*|keccak|tiny-keccak|md-?[0-9].*|md5|ripemd|digest|crypto.*|hmac.*|hkdf|pbkdf2|argon2|scrypt|bcrypt|ctutils|cmov|subtle.*|constant_time_eq|signature|rsa|dsa|ecdsa.*|ed25519.*|ed448.*|curve25519.*|x25519.*|elliptic-curve|primeorder|p[0-9]{3}|k256|secp256k1.*|ml-dsa|ml-kem|slh-dsa|pqcrypto.*|aes.*|chacha20.*|poly1305|ghash|jsonwebtoken|jose.*|rand|rand[_-].*|getrandom|fastrand|oorandom|nanorand|ahash|uuid'
# Prints the crates in the dependency tree that match $others, for the features in $1.
cryptography() {
  crates=$(cargo tree --locked -p audit-log --no-default-features --features "$1" \
    -e normal,build --target all --prefix none -f '{p}')
  printf '%s\n' "$crates" | sed 's/ .*//' | sort -u | grep -Ex "$others" || true
}
# Checks every combination of the features in $with.
sets=fips
for feature in $(echo $with | tr , ' '); do
  for set in $sets; do sets="$sets $set,$feature"; done
done
for set in $sets; do
  found=$(cryptography "$set")
  [ -z "$found" ] ||
    { echo "the build with $set has other cryptography:" "$found" >&2; exit 1; }
done
# Tests the search itself: it must find these crates in a build that contains them.
found=$(cryptography "digests,$with,elasticsearch,otlp,splunk,syslog-tls")
for crate in aws-lc-rs aws-lc-sys digest getrandom hmac rustls sha2 subtle; do
  printf '%s\n' "$found" | grep -qx "$crate" ||
    { echo "the search for other cryptography misses $crate" >&2; exit 1; }
done
echo "The FIPS build has no cryptography but OpenSSL's, in $(echo $sets | wc -w) combinations of features."

if [ -z "${1:-}" ]; then
  echo "SKIPPED: the tests of the FIPS build. To run them: scripts/check-fips.sh <module folder>"
  exit 0
fi
module=$(cd "$1" && pwd)
# A separate build folder, so that this build and the normal one don't invalidate
# each other's files.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}/fips-build"
build="-p audit-log --no-default-features --locked"

# Each excluded feature must fail to compile, with an error that names `fips`.
for feature in $without; do
  if said=$(cargo check $build --features "fips,$feature" --lib 2>&1); then
    echo "\`fips\` builds together with \`$feature\`" >&2
    exit 1
  fi
  printf '%s\n' "$said" | grep -q "^error: the feature \`fips\` " ||
    { printf '%s\n' "$said" >&2; exit 1; }
done
cargo clippy $build --features fips --all-targets -- -D warnings
cargo clippy $build --features "fips,$with" --all-targets -- -D warnings
sh scripts/fips-env.sh "$module" \
  cargo test $build --features "fips,$with" --no-fail-fast
sh scripts/fips-env.sh "$module" \
  cargo test $build --features "fips,$with" --release --test it --no-fail-fast
