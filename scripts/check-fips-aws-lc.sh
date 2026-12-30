#!/bin/sh
# Checks the build with the feature `fips-aws-lc`: scripts/check-fips-aws-lc.sh
#
# Checks that the dependencies contain no known crate for cryptography or random numbers except
# those of AWS-LC and rustls. Then builds and tests the crate, which needs Linux, `nm`, and one of
# these:
#
# - A build of the module in AWS_LC_FIPS_SYS_SYSTEM_DIR, with its bindings in
#   AWS_LC_FIPS_SYS_SYSTEM_BINDINGS (docs/fips.md)
# - Go and CMake, with which `aws-lc-fips-sys` builds the module from its own copy
#
# The tests with receivers of the program `openssl` need its version 3.5 or later.
set -eu
cd "$(dirname "$0")/.."
root=$(dirname "$(cargo locate-project --workspace --message-format plain)")
. scripts/cryptography.sh

with='cef decision ecs elasticsearch forward http leef ocsf otlp splunk syslog syslog-tls'
all=fips-aws-lc,$(echo $with | tr ' ' ,)
known=$(printf '%s\n' default digests fips fips-aws-lc $with | sort)
features=$(sed -n '/^\[features\]/,/^\[/s/^\([A-Za-z0-9_-][A-Za-z0-9_-]*\) *=.*/\1/p' Cargo.toml | sort)
[ "$features" = "$known" ] ||
  { echo "a feature is missing in this script:" "$features" >&2; exit 1; }

# The crates that the build can contain. `aws-lc-sys` is AWS-LC without the FIPS module: rustls
# always depends on it, and the check with `nm` below shows that programs don't contain it.
# `subtle` compares bytes in constant time, and `untrusted` reads DER.
expected='aws-lc-fips-sys|aws-lc-rs|aws-lc-sys|rustls|rustls-native-certs|rustls-pki-types|rustls-platform-verifier|rustls-webpki|subtle|untrusted'
unexpected() { cryptography "$1" "$2" | grep -Evx "$expected" || true; }
for target in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu; do
  for set in fips-aws-lc "$all" $(printf 'fips-aws-lc,%s\n' $with); do
    found=$(unexpected "$set" $target)
    [ -z "$found" ] ||
      { echo "the build with $set has other cryptography:" "$found" >&2; exit 1; }
  done
  found=$(cryptography "$all" $target)
  for crate in aws-lc-fips-sys aws-lc-rs rustls; do
    printf '%s\n' "$found" | grep -qx "$crate" ||
      { echo "the search for cryptography misses $crate" >&2; exit 1; }
  done
  [ "$(cryptography fips-aws-lc $target | tr '\n' ' ')" = 'aws-lc-fips-sys aws-lc-rs ' ] ||
    { echo "the build without TLS has more than the module" >&2; exit 1; }
done
# Tests the search itself: it must find the RustCrypto crates in a build that contains them.
found=$(unexpected digests x86_64-unknown-linux-gnu)
for crate in digest hmac sha2; do
  printf '%s\n' "$found" | grep -qx "$crate" ||
    { echo "the search for other cryptography misses $crate" >&2; exit 1; }
done
echo "The build with \`fips-aws-lc\` has no cryptography but that of AWS-LC and rustls."

if [ "$(uname -s)" != Linux ] ||
  { [ -z "${AWS_LC_FIPS_SYS_SYSTEM_DIR:-}" ] && ! command -v go >/dev/null; }; then
  echo "SKIPPED: the tests of the build with \`fips-aws-lc\`. They need Linux, and a build of the"
  echo "  module in AWS_LC_FIPS_SYS_SYSTEM_DIR, or Go and CMake."
  exit 0
fi
target=${CARGO_TARGET_DIR:-$root/target}
own=$target/fips-aws-lc
build="-p audit-log --no-default-features --locked"

for feature in digests fips; do
  if said=$(CARGO_TARGET_DIR=$own cargo check $build --features "fips-aws-lc,$feature" --lib 2>&1); then
    echo "\`fips-aws-lc\` builds together with \`$feature\`" >&2
    exit 1
  fi
  printf '%s\n' "$said" | grep -q "^error: the feature \`fips-aws-lc\` " ||
    { printf '%s\n' "$said" >&2; exit 1; }
done
for set in fips-aws-lc fips-aws-lc,http fips-aws-lc,syslog-tls "$all"; do
  CARGO_TARGET_DIR=$own cargo clippy $build --features "$set" --all-targets -- -D warnings
done
CARGO_TARGET_DIR=$own cargo test $build --features "$all" --no-fail-fast
CARGO_TARGET_DIR=$own cargo test $build --features "$all" --release --test it --no-fail-fast

# Prints the path of the integration tests' program, built with the features in $1.
program() {
  said=$(cargo test $build --features "$1" --test it --no-run 2>&1) ||
    { printf '%s\n' "$said" >&2; exit 1; }
  path=$(printf '%s\n' "$said" | sed -n 's/.*Executable.*(\(.*\))$/\1/p')
  case $path in /*) echo "$path" ;; *) echo "$root/$path" ;; esac
}
normal=$(CARGO_TARGET_DIR=$target program "digests,${all#*,}")
fips=$(CARGO_TARGET_DIR=$own program "$all")
# The names of the functions in `aws-lc-sys` begin with `aws_lc_0_`. The program without the
# feature must have some, which shows that the search finds them.
others() { nm "$1" | grep -c ' [Tt] aws_lc_0_' || true; }
[ "$(others "$normal")" -gt 0 ] || { echo "the search with nm finds nothing" >&2; exit 1; }
[ "$(others "$fips")" = 0 ] ||
  { echo "the program has functions of AWS-LC without the FIPS module" >&2; exit 1; }
# The FIPS build must reach only OpenSSL receivers with approved algorithms, and the normal build
# must reach all of them.
case $(openssl version) in
  "OpenSSL 3."[0-4].* | "OpenSSL "[012].* | LibreSSL*)
    echo "SKIPPED: the tests with receivers of \`openssl\`. They need its version 3.5 or later." ;;
  *)
    "$normal" --ignored --exact peers::openssl_as_the_receiver
    "$fips" --ignored --exact peers::openssl_as_the_receiver ;;
esac
# Each build must also reach the receivers of the other build.
AUDIT_LOG_PEER=$fips "$normal" --ignored --exact peers::another_build_as_the_receiver
AUDIT_LOG_PEER=$normal "$fips" --ignored --exact peers::another_build_as_the_receiver
