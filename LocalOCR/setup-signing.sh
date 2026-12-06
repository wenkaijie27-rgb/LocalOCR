#!/usr/bin/env bash
set -euo pipefail

SIGN_CN="LocalOCR Local Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "$SIGN_CN"; then
    echo "Persistent signing identity '$SIGN_CN' is already trusted and ready."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/ext.cnf" <<EOF
[ req ]
default_bits = 2048
distinguished_name = dn
x509_extensions = codesign_ext
prompt = no

[ dn ]
CN = $SIGN_CN
O = LocalOCR

[ codesign_ext ]
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
basicConstraints = CA:false
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" -out "$TMP_DIR/cert.pem" \
    -days 3650 -config "$TMP_DIR/ext.cnf"

openssl pkcs12 -export -out "$TMP_DIR/dev.p12" \
    -inkey "$TMP_DIR/key.pem" -in "$TMP_DIR/cert.pem" \
    -passout pass:localocr

security import "$TMP_DIR/dev.p12" -k "$KEYCHAIN" -P localocr -T /usr/bin/codesign
echo "Imported '$SIGN_CN' into $KEYCHAIN. Adding trust for Code Signing (macOS may ask for your password)..."
security add-trusted-cert -d -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP_DIR/cert.pem"

echo "Done! Verify with:"
security find-identity -v -p codesigning
