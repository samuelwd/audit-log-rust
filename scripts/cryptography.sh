# Finds cryptography in the dependencies, for check-fips.sh and check-fips-aws-lc.sh, which
# source this file.

# The known crates for cryptography or random numbers, except `openssl`. Each entry matches the
# exact name of a crate or a family of names.
others='aws-lc.*|bssl.*|boring.*|openssl-src|ring|rustls.*|native-tls|untrusted|webpki.*|graviola|libsodium.*|sodium.*|mbedtls.*|wolfssl.*|libcrux.*|orion|blake.*|sha[0-9-].*|sha1.*|sha2.*|keccak|tiny-keccak|md-?[0-9].*|md5|ripemd|digest|crypto.*|hmac.*|hkdf|pbkdf2|argon2|scrypt|bcrypt|ctutils|cmov|subtle.*|constant_time_eq|signature|rsa|dsa|ecdsa.*|ed25519.*|ed448.*|curve25519.*|x25519.*|elliptic-curve|primeorder|p[0-9]{3}|k256|secp256k1.*|ml-dsa|ml-kem|slh-dsa|pqcrypto.*|aes.*|chacha20.*|poly1305|ghash|jsonwebtoken|jose.*|rand|rand[_-].*|getrandom|fastrand|oorandom|nanorand|ahash|uuid'

# Prints the crates in the dependency tree that match $others, for the features in $1 and the
# target in $2.
cryptography() {
  crates=$(cargo tree --locked -p audit-log --no-default-features --features "$1" \
    -e normal,build --target "$2" --prefix none -f '{p}')
  printf '%s\n' "$crates" | sed 's/ .*//' | sort -u | grep -Ex "$others" || true
}
