#!/bin/bash
# Creates the self-signed "Traple Dev" code-signing certificate in your login
# keychain, so ./build.sh can sign the app. Run once per Mac.
#
# Why it matters: macOS ties the Accessibility permission to the app's
# signature. Signing every build with the same certificate keeps the grant.
# Certificates do not sync between Macs (Dropbox included), so run this on
# each Mac that builds Traple. You re-grant Accessibility once per Mac.
#
# Usage: tools/make-cert.sh
# Test override: KEYCHAIN=/path/to/other.keychain-db tools/make-cert.sh
set -e

NAME="Traple Dev"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
OPENSSL=/usr/bin/openssl   # Apple's LibreSSL writes .p12 files macOS can import

if security find-identity -v -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\""; then
  echo "✓ \"$NAME\" already exists in $(basename "$KEYCHAIN"). Nothing to do."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS="traple-$$"

cat > "$TMP/openssl.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

echo "→ Generating certificate..."
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$TMP/openssl.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/cert.p12" -passout "pass:$PASS"

echo "→ Importing into $(basename "$KEYCHAIN")..."
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "→ Trusting it for code signing (macOS will ask for your password)..."
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

echo ""
security find-identity -v -p codesigning "$KEYCHAIN" | grep "\"$NAME\"" \
  || { echo "✗ Certificate was imported but isn't listed as a valid identity."; exit 1; }
echo ""
echo "✓ Done. Run ./build.sh. The first run may ask to let codesign use the key:"
echo "  choose Always Allow. Then grant Accessibility to Traple once on this Mac."
