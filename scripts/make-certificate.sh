#!/bin/bash
# Creates the self-signed certificate that AeroStrip is signed with. macOS ties permissions to it, so they survive an
# update for as long as the certificate stays the same.
# Usage: scripts/make-certificate.sh <new.p12> [keychain]
# The certificate and its key go to the keychain, the login one by default, and to the password-protected .p12 file.
# The password goes to the keychain only, see docs/releasing.md.
set -euo pipefail

p12="$1"
keychain="${2:-$HOME/Library/Keychains/login.keychain-db}"
name="aerostrip-codesign-certificate"

[[ ! -e "$p12" ]] || { echo "$p12 exists already" >&2; exit 1; }
if security find-certificate -c "$name" "$keychain" > /dev/null 2>&1; then
    echo "$name is already in $keychain" >&2
    exit 1
fi

umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/config" <<EOF
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = $name
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
# The system's openssl: `security` cannot read a .p12 that a newer one makes by default.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$work/config" \
    -keyout "$work/key.pem" -out "$work/certificate.pem" 2> /dev/null
uuidgen | tr -d '\n' > "$work/password"
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
    -passout "file:$work/password" -out "$work/certificate.p12"

security import "$work/certificate.p12" -k "$keychain" -P "$(cat "$work/password")" -T /usr/bin/codesign > /dev/null
security add-generic-password -a "$USER" -s "$name" -w "$(cat "$work/password")" "$keychain"
mkdir -p "$(dirname "$p12")"
mv "$work/certificate.p12" "$p12"
echo "Created $name in $keychain and $p12"
