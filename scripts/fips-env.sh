#!/bin/sh
# Runs a command with an OpenSSL FIPS module as the process's default provider:
#   scripts/fips-env.sh <module folder> <command> [arguments]
#
# The folder holds the module (fips.so), and libcrypto.so.3, libssl.so.3, and
# openssl to run it with. The configuration is written to target/fips, which git
# ignores. Nothing outside it changes. The module runs its self-tests while
# fipsinstall writes its configuration, and again whenever a process loads it.
set -eu
module=$(cd "$1" && pwd)
shift
for file in fips.so libcrypto.so.3 libssl.so.3 openssl; do
  [ -f "$module/$file" ] || { echo "$module has no $file" >&2; exit 1; }
done
root=$(dirname "$(cd "$(dirname "$0")/.." && cargo locate-project --workspace --message-format plain)")
out=${CARGO_TARGET_DIR:-$root/target}/fips
mkdir -p "$out"
# One folder for each run, so that two at a time don't write the same file.
conf=$(mktemp -d "$out/conf.XXXXXX")
trap 'rm -rf "$conf"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

unset LD_PRELOAD OPENSSL_CONF_INCLUDE
export LD_LIBRARY_PATH="$module" OPENSSL_MODULES="$module"
OPENSSL_CONF=/dev/null "$module/openssl" fipsinstall -pedantic \
  -module "$module/fips.so" -out "$conf/module.cnf" >"$conf/install.log" 2>&1 ||
  { cat "$conf/install.log" >&2; exit 1; }

# The module and `base`, which reads keys and does no cryptography.
cat > "$conf/openssl.cnf" <<END
config_diagnostics = 1
openssl_conf = init
.include $conf/module.cnf
[init]
providers = providers
alg_section = algorithms
[providers]
fips = fips_sect
base = base_sect
[base_sect]
activate = 1
[algorithms]
default_properties = fips=yes
END
# What the tests of a process without the module use: OpenSSL's own provider.
cat > "$conf/default.cnf" <<END
openssl_conf = init
[init]
providers = providers
[providers]
default = default_sect
[default_sect]
activate = 1
END
# The module without the default property: its own unapproved algorithms answer.
grep -v '^default_properties' "$conf/openssl.cnf" > "$conf/loose.cnf"
# OpenSSL's own provider beside the module, with the property and without.
sed 's/^base = base_sect/&\ndefault = base_sect/' "$conf/openssl.cnf" > "$conf/beside.cnf"
sed 's/^base = base_sect/&\ndefault = base_sect/' "$conf/loose.cnf" > "$conf/both.cnf"
# Random numbers from outside the module, which the checks don't see: from a generator for
# tests that nobody has filled, so it gives none.
sed 's/^\[init\]$/&\nrandom = random_sect/' "$conf/beside.cnf" > "$conf/random.cnf"
cat >> "$conf/random.cnf" <<END
[random_sect]
random_provider = none
random = TEST-RAND
properties = provider=default,fips=no
END
# Another provider that says `fips=yes` too, which the tests build: before the module, and
# after it.
for place in 's/^fips = fips_sect/acme = acme_sect\n&/' 's/^base = base_sect/&\nacme = acme_sect/'; do
  case $place in *fips_sect*) name=first ;; *) name=last ;; esac
  sed "$place" "$conf/openssl.cnf" > "$conf/acme-$name.cnf"
  printf '[acme_sect]\nmodule = %s/acme.so\nactivate = 1\n' "$conf" >> "$conf/acme-$name.cnf"
done
export OPENSSL_CONF="$conf/openssl.cnf" AUDIT_LOG_FIPS="$conf"
"$module/openssl" list -providers >"$conf/providers.txt"
grep -q 'OpenSSL FIPS Provider' "$conf/providers.txt" ||
  { echo "the module isn't loaded" >&2; exit 1; }
"$@"
