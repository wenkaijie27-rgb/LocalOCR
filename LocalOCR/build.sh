#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
ROOT_DIR="$(CDPATH='' cd -- "$APP_DIR/.." && pwd)"
RESOURCES="$APP_DIR/Resources"
ICNS="$RESOURCES/AppIcon.icns"
SIGN_CN="LocalOCR Local Dev"

RUN_AFTER_BUILD=false
ADHOC_ONLY=false
RELEASE_DIR=""
RELEASE_VERSION="v1.0.0"

while [ $# -gt 0 ]; do
    case "$1" in
        --run)
            RUN_AFTER_BUILD=true
            shift
            ;;
        --adhoc)
            ADHOC_ONLY=true
            shift
            ;;
        --release-dir)
            RELEASE_DIR="${2:-}"
            ADHOC_ONLY=true
            shift 2
            ;;
        --version)
            RELEASE_VERSION="${2:-v1.0.0}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [ ! -f "$ICNS" ]; then
    echo "Generating AppIcon.icns..."
    swift "$RESOURCES/generate_icon.swift" "$ICNS"
fi

ensure_helper_binaries() {
    local bin_dir="$ROOT_DIR/bin"
    local swift_dir="$ROOT_DIR/swift"
    mkdir -p "$bin_dir"

    if [ ! -x "$bin_dir/vision-ocr" ] || [ "$swift_dir/vision_ocr.swift" -nt "$bin_dir/vision-ocr" ]; then
        echo "Compiling vision-ocr..."
        swiftc -O "$swift_dir/vision_ocr.swift" -o "$bin_dir/vision-ocr" \
            -framework Vision -framework AppKit -framework PDFKit -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers
    fi
    if [ ! -x "$bin_dir/searchable-pdf" ] || [ "$swift_dir/searchable_pdf.swift" -nt "$bin_dir/searchable-pdf" ]; then
        echo "Compiling searchable-pdf..."
        swiftc -O "$swift_dir/searchable_pdf.swift" -o "$bin_dir/searchable-pdf" \
            -framework AppKit -framework CoreGraphics -framework CoreText -framework ImageIO -framework PDFKit
    fi
    if [ ! -x "$bin_dir/translated-pdf" ] || [ "$swift_dir/translated_pdf.swift" -nt "$bin_dir/translated-pdf" ]; then
        echo "Compiling translated-pdf..."
        swiftc -O "$swift_dir/translated_pdf.swift" -o "$bin_dir/translated-pdf" \
            -framework AppKit -framework CoreGraphics -framework CoreText -framework ImageIO -framework PDFKit -framework UniformTypeIdentifiers -framework CoreML -framework CoreVideo
    fi
}

stage_runtime_bundle() {
    local target_runtime="$1/Contents/Resources/runtime"
    local target_bin="$target_runtime/bin"
    mkdir -p "$target_runtime" "$target_bin"

    for f in ocr_server.py ocr_mlx.py translator.py comic_translator.py pdf_translator.py subtitle_worker.py download_model.py web_ui.html requirements.txt; do
        cp -X "$ROOT_DIR/$f" "$target_runtime/$f"
    done
    for tool in vision-ocr searchable-pdf translated-pdf; do
        cp -X "$ROOT_DIR/bin/$tool" "$target_bin/$tool"
        chmod 755 "$target_bin/$tool"
    done
}

resolve_signing_identity() {
    local hash
    hash="$(security find-identity -v -p codesigning 2>/dev/null | awk -v cn="$SIGN_CN" '$0 ~ cn { print $2; exit }')"
    if [ -n "$hash" ]; then
        printf '%s\n' "$hash"
        return 0
    fi

    hash="$(security find-certificate -c "$SIGN_CN" -Z "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | awk '/SHA-1 hash:/ { print $3; exit }')"
    if [ -n "$hash" ]; then
        printf '%s\n' "$hash"
        return 0
    fi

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

sign_app_bundle() {
    local app_bundle="$1"
    local identity="$2"
    if [ -d "$app_bundle/Contents/Resources/runtime/bin" ]; then
        for tool in "$app_bundle/Contents/Resources/runtime/bin/"*; do
            [ -f "$tool" ] && codesign --force --sign "$identity" "$tool"
        done
    fi
    codesign --force --sign "$identity" "$app_bundle/Contents/MacOS/LocalOCR"
    codesign --force --sign "$identity" "$app_bundle"
}

ensure_helper_binaries

echo "Building LocalOCR (release)..."
swift build --package-path "$APP_DIR" -c release --product LocalOCR
BIN_DIR="$(swift build --package-path "$APP_DIR" -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/LocalOCR"

if [ ! -x "$BIN_PATH" ]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/.localocr.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

APP_BUNDLE="$STAGING/LocalOCR.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp -X "$RESOURCES/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp -X "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/LocalOCR"
cp -X "$ICNS" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
stage_runtime_bundle "$APP_BUNDLE"

xattr -cr "$APP_BUNDLE"

SIGN_TARGET="-"
if [ "$ADHOC_ONLY" = false ]; then
    if CERT_HASH="$(resolve_signing_identity)"; then
        SIGN_TARGET="$CERT_HASH"
        echo "Signing with persistent certificate: $SIGN_CN ($SIGN_TARGET)"
    else
        echo "Warning: persistent signing cert unavailable; falling back to ad-hoc '-'." >&2
    fi
else
    echo "Signing release bundle with ad-hoc '-'..."
fi

if ! sign_app_bundle "$APP_BUNDLE" "$SIGN_TARGET" 2>/dev/null; then
    echo "Warning: signing with '$SIGN_TARGET' failed, falling back to ad-hoc '-'." >&2
    sign_app_bundle "$APP_BUNDLE" "-"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

if [ -n "$RELEASE_DIR" ]; then
    mkdir -p "$RELEASE_DIR"
    ZIP_OUT="$RELEASE_DIR/LocalOCR-${RELEASE_VERSION}-arm64.zip"
    DMG_OUT="$RELEASE_DIR/LocalOCR-${RELEASE_VERSION}-arm64.dmg"
    DMG_STAGE="$STAGING/dmg_root"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_BUNDLE" "$DMG_STAGE/LocalOCR.app"
    ln -s /Applications "$DMG_STAGE/Applications"

    rm -f "$ZIP_OUT" "$DMG_OUT"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_OUT"
    hdiutil create -volname "LocalOCR ${RELEASE_VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
    echo "Release artifacts created:"
    ls -lh "$DMG_OUT" "$ZIP_OUT"
    exit 0
fi

OUT_DIR="$HOME/Applications"
INSTALLED="$OUT_DIR/LocalOCR.app"
mkdir -p "$OUT_DIR"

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
