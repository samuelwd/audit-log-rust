#!/bin/sh
# Runs a command with an OpenSSL FIPS module as the process's default provider:
#   scripts/fips-env.sh <module folder> <command> [arguments]
#
# The folder contains the module (fips.so), and the files to run it with:
# libcrypto.so.3, libssl.so.3, and openssl. The script writes only to a temporary folder
# in $CARGO_TARGET_DIR/fips (target/fips by default), and removes that folder at the end.
# The module runs its self-tests during fipsinstall, and each time a process
# loads it.
set -eu
module=$(cd "$1" && pwd)
shift
for file in fips.so libcrypto.so.3 libssl.so.3 openssl; do
  [ -f "$module/$file" ] || { echo "$module has no $file" >&2; exit 1; }
done
root=$(dirname "$(cd "$(dirname "$0")/.." && cargo locate-project --workspace --message-format plain)")
out=${CARGO_TARGET_DIR:-$root/target}/fips
mkdir -p "$out"
# Each run has its own folder, so that parallel runs don't write the same files.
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

# openssl.cnf: the module, and OpenSSL's `base` provider, which reads and writes keys and
# has no cryptography.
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
# default.cnf: only OpenSSL's `default` provider, without the module.
cat > "$conf/default.cnf" <<END
openssl_conf = init
[init]
providers = providers
[providers]
default = default_sect
[default_sect]
activate = 1
END
# loose.cnf: the module without `default_properties`, so OpenSSL also selects the module's
# algorithms that aren't approved.
grep -v '^default_properties' "$conf/openssl.cnf" > "$conf/loose.cnf"
# beside.cnf and both.cnf: the module and the `default` provider. beside.cnf has
# `default_properties`, and both.cnf doesn't.
sed 's/^base = base_sect/&\ndefault = base_sect/' "$conf/openssl.cnf" > "$conf/beside.cnf"
sed 's/^base = base_sect/&\ndefault = base_sect/' "$conf/loose.cnf" > "$conf/both.cnf"
# random.cnf: beside.cnf with OpenSSL's test generator for random numbers. It has no test
# data, so it returns an error. The checks of the module don't detect this setting.
sed 's/^\[init\]$/&\nrandom = random_sect/' "$conf/beside.cnf" > "$conf/random.cnf"
cat >> "$conf/random.cnf" <<END
[random_sect]
random_provider = none
random = TEST-RAND
properties = provider=default,fips=no
END
# acme-first.cnf and acme-last.cnf: a second provider that claims `fips=yes`, listed before
# or after the module. The tests compile it from tests/module/acme.c.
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
