#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
RESOURCES="$APP_DIR/Resources"
ICNS="$RESOURCES/AppIcon.icns"
SIGN_CN="LocalOCR Local Dev"

RUN_AFTER_BUILD=false
if [ "${1:-}" = "--run" ]; then
    RUN_AFTER_BUILD=true
fi

if [ ! -f "$ICNS" ]; then
    echo "Generating AppIcon.icns..."
    swift "$RESOURCES/generate_icon.swift" "$ICNS"
fi

resolve_signing_identity() {
    local hash
    hash="$(security find-identity -v -p codesigning 2>/dev/null | awk -v cn="$SIGN_CN" '$0 ~ cn { print $2; exit }')"
    if [ -n "$hash" ]; then
        printf '%s\n' "$hash"
        return 0
    fi

    # Fallback: check if certificate exists in login keychain even if not yet trusted
    hash="$(security find-certificate -c "$SIGN_CN" -Z "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | awk '/SHA-1 hash:/ { print $3; exit }')"
    if [ -n "$hash" ]; then
        printf '%s\n' "$hash"
        return 0
    fi

    # Attempt non-interactive generation + import of persistent self-signed Code Signing cert
    local cert_tmp
    cert_tmp="$(mktemp -d)"
    cat > "$cert_tmp/ext.cnf" <<EOF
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
    if openssl req -x509 -newkey rsa:2048 -nodes \
        -keyout "$cert_tmp/key.pem" -out "$cert_tmp/cert.pem" \
        -days 3650 -config "$cert_tmp/ext.cnf" >/dev/null 2>&1; then
        if openssl pkcs12 -export -legacy -out "$cert_tmp/dev.p12" \
            -inkey "$cert_tmp/key.pem" -in "$cert_tmp/cert.pem" \
            -passout pass:localocr >/dev/null 2>&1 || \
           openssl pkcs12 -export -out "$cert_tmp/dev.p12" \
            -inkey "$cert_tmp/key.pem" -in "$cert_tmp/cert.pem" \
            -passout pass:localocr >/dev/null 2>&1; then
            if security import "$cert_tmp/dev.p12" \
                -k "$HOME/Library/Keychains/login.keychain-db" \
                -P localocr -T /usr/bin/codesign -A >/dev/null 2>&1; then
                # Add cert trust for code signing in user trust settings (best effort)
                security add-trusted-cert -d -r trustRoot -p codeSign \
                    -k "$HOME/Library/Keychains/login.keychain-db" \
                    "$cert_tmp/cert.pem" >/dev/null 2>&1 || true
                hash="$(security find-certificate -c "$SIGN_CN" -Z "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | awk '/SHA-1 hash:/ { print $3; exit }')"
            fi
        fi
    fi
    rm -rf "$cert_tmp"

    if [ -n "$hash" ]; then
        printf '%s\n' "$hash"
        return 0
    fi
    return 1
}

echo "Building LocalOCR (release)..."
swift build --package-path "$APP_DIR" -c release --product LocalOCR
BIN_DIR="$(swift build --package-path "$APP_DIR" -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/LocalOCR"

if [ ! -x "$BIN_PATH" ]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

OUT_DIR="$HOME/Applications"
INSTALLED="$OUT_DIR/LocalOCR.app"
mkdir -p "$OUT_DIR"

STAGING="$(mktemp -d "$OUT_DIR/.localocr.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

APP_BUNDLE="$STAGING/LocalOCR.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp -X "$RESOURCES/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp -X "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/LocalOCR"
cp -X "$ICNS" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

xattr -cr "$APP_BUNDLE"

SIGN_TARGET="-"
if CERT_HASH="$(resolve_signing_identity)"; then
    SIGN_TARGET="$CERT_HASH"
    echo "Signing with persistent certificate: $SIGN_CN ($SIGN_TARGET)"
else
    echo "Warning: persistent signing cert unavailable; falling back to ad-hoc '-' (TCC Screen Recording may reset on rebuild)." >&2
fi

if ! codesign --force --sign "$SIGN_TARGET" "$APP_BUNDLE/Contents/MacOS/LocalOCR" 2>/dev/null || \
   ! codesign --force --sign "$SIGN_TARGET" "$APP_BUNDLE" 2>/dev/null; then
    echo "Warning: signing with '$SIGN_TARGET' failed, falling back to ad-hoc '-'." >&2
    codesign --force --sign - "$APP_BUNDLE/Contents/MacOS/LocalOCR"
    codesign --force --sign - "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

if [ -e "$INSTALLED" ]; then
    IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$INSTALLED/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$IDENTIFIER" = "local.wenkaijie.localocr" ]; then
        rm -rf "$INSTALLED"
    else
        echo "Refusing to overwrite unexpected app at $INSTALLED (CFBundleIdentifier=$IDENTIFIER)" >&2
        exit 1
    fi
fi

mv "$APP_BUNDLE" "$INSTALLED"
codesign --verify --deep --strict "$INSTALLED"

echo "Installed: $INSTALLED"
du -sh "$INSTALLED"

if [ "$RUN_AFTER_BUILD" = true ]; then
    open "$INSTALLED"
fi
