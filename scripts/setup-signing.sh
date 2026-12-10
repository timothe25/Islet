#!/usr/bin/env bash
# Creates a local, self-signed code signing certificate ("Islet Local Signing") in your
# login keychain, once. scripts/build.sh then signs with it automatically.
#
# Why: with ad hoc signing (-), macOS ties permissions (Accessibility, Automation…) to the
# exact binary hash, so every rebuild silently invalidates them. A stable certificate
# keeps the same identity across builds, so permissions survive.
#
# The certificate is only for building on this Mac. It is not trusted by anyone else and
# can't be used for distribution (use a Developer ID for public releases).
# Remove it any time: Keychain Access → login → My Certificates → "Islet Local Signing".
set -euo pipefail

NAME="Islet Local Signing"
if security find-identity -p codesigning | grep -q "$NAME"; then
    echo "✓ \"$NAME\" already exists."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
PASS="$(openssl rand -hex 16)"
LEGACY=""
openssl pkcs12 -help 2>&1 | grep -q -- "-legacy" && LEGACY="-legacy"
openssl pkcs12 -export $LEGACY -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/islet.p12" -passout "pass:$PASS"

# -T: let codesign use the private key without asking every build.
security import "$WORK/islet.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign

echo "✓ \"$NAME\" created. Rebuild with ./scripts/build.sh, then grant Accessibility one last time."
