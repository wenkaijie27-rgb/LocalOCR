#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
ROOT_DIR="$(CDPATH='' cd -- "$APP_DIR/.." && pwd)"
RESOURCES="$APP_DIR/Resources"
ICNS="$RESOURCES/AppIcon.icns"
ICNS_DARK="$RESOURCES/AppIconDark.icns"
ICON_COMPOSER_SRC="$RESOURCES/Picktype.icon"
PREBUILT_ASSETS_CAR="$RESOURCES/Assets.car"
SIGN_CN="LocalOCR Local Dev"

RUN_AFTER_BUILD=false
ADHOC_ONLY=false
LITE_INTEL=false
RELEASE_DIR=""
RELEASE_VERSION="v2.1.1"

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
        --lite-intel)
            LITE_INTEL=true
            shift
            ;;
        --release-dir)
            RELEASE_DIR="${2:-}"
            ADHOC_ONLY=true
            shift 2
            ;;
        --version)
            RELEASE_VERSION="${2:-v2.1.1}"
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
    # Speaker labels (FluidAudio, pinned in swift/speaker_diarize). Optional: without it subtitles get no labels.
    local diar_dir="$swift_dir/speaker_diarize"
    if [ ! -x "$bin_dir/speaker-diarize" ] || [ -n "$(find "$diar_dir/Sources" "$diar_dir/Package.swift" -newer "$bin_dir/speaker-diarize" 2>/dev/null | head -1)" ]; then
        echo "Building speaker-diarize (FluidAudio)..."
        if "$diar_dir/fetch_fluidaudio.sh" && swift build --package-path "$diar_dir" -c release --product speaker-diarize; then
            cp -X "$diar_dir/.build/release/speaker-diarize" "$bin_dir/speaker-diarize"
        else
            echo "Warning: speaker-diarize was not built; subtitles will have no speaker labels." >&2
        fi
    fi
}

stage_runtime_bundle() {
    local target_runtime="$1/Contents/Resources/runtime"
    local target_bin="$target_runtime/bin"
    mkdir -p "$target_runtime" "$target_bin"

    for f in ocr_server.py ocr_mlx.py doc_parser.py translator.py lexicon.py mlx_memory.py comic_translator.py pdf_translator.py subtitle_worker.py speech_worker.py download_model.py model_smoke.py onnx_inpaint.py crop_reader.py web_ui.html requirements.txt requirements.lock; do
        cp -X "$ROOT_DIR/$f" "$target_runtime/$f"
    done
    for tool in vision-ocr searchable-pdf translated-pdf; do
        cp -X "$ROOT_DIR/bin/$tool" "$target_bin/$tool"
        chmod 755 "$target_bin/$tool"
    done
    if [ -x "$ROOT_DIR/bin/speaker-diarize" ]; then
        cp -X "$ROOT_DIR/bin/speaker-diarize" "$target_bin/speaker-diarize"
        chmod 755 "$target_bin/speaker-diarize"
    fi
}

resolve_signing_identity() {
    local keychain="$HOME/Library/Keychains/login.keychain-db"
    local openssl_bin="/usr/bin/openssl"
    if [ ! -x "$openssl_bin" ]; then
        openssl_bin="$(command -v openssl || true)"
    fi
    local hash
    hash="$(security find-identity -p codesigning "$keychain" 2>/dev/null | awk -v cn="$SIGN_CN" '$0 ~ cn { print $2; exit }' || true)"
    if [ -n "$hash" ]; then
        printf '%s\n' "$hash"
        return 0
    fi

    hash="$(security find-certificate -c "$SIGN_CN" -Z "$keychain" 2>/dev/null | awk '/SHA-1 hash:/ { print $3; exit }' || true)"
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
    if [ -n "$openssl_bin" ] && "$openssl_bin" req -x509 -newkey rsa:2048 -nodes \
        -keyout "$cert_tmp/key.pem" -out "$cert_tmp/cert.pem" \
        -days 3650 -config "$cert_tmp/ext.cnf" >/dev/null 2>&1; then
        if "$openssl_bin" pkcs12 -export -out "$cert_tmp/dev.p12" \
            -inkey "$cert_tmp/key.pem" -in "$cert_tmp/cert.pem" \
            -passout pass:localocr >/dev/null 2>&1 || \
           "$openssl_bin" pkcs12 -export -legacy -out "$cert_tmp/dev.p12" \
            -inkey "$cert_tmp/key.pem" -in "$cert_tmp/cert.pem" \
            -passout pass:localocr >/dev/null 2>&1; then
            if security import "$cert_tmp/dev.p12" \
                -k "$keychain" \
                -P localocr -T /usr/bin/codesign -A >/dev/null 2>&1; then
                security add-trusted-cert -d -r trustRoot -p codeSign \
                    -k "$keychain" \
                    "$cert_tmp/cert.pem" >/dev/null 2>&1 || true
                hash="$(security find-identity -p codesigning "$keychain" 2>/dev/null | awk -v cn="$SIGN_CN" '$0 ~ cn { print $2; exit }' || true)"
                if [ -z "$hash" ]; then
                    hash="$(security find-certificate -c "$SIGN_CN" -Z "$keychain" 2>/dev/null | awk '/SHA-1 hash:/ { print $3; exit }' || true)"
                fi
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
    local exe_name="$3"
    if [ -d "$app_bundle/Contents/Resources/runtime/bin" ]; then
        for tool in "$app_bundle/Contents/Resources/runtime/bin/"*; do
            [ -f "$tool" ] && codesign --force --sign "$identity" "$tool"
        done
    fi
    codesign --force --sign "$identity" "$app_bundle/Contents/MacOS/$exe_name"
    codesign --force --sign "$identity" "$app_bundle"
}

# Layout and copy rules (.agents/rules/macos-swiftui-hig.md §5): no new problems may be added.
python3 "$APP_DIR/scripts/ui_lint.py" --check

# Every feature is reachable where it should be: menus, status bar, search, backup, docs (scripts/surface_map.json).
python3 "$APP_DIR/scripts/surface_check.py" --check

if [ "$LITE_INTEL" = true ]; then
    PRODUCT_NAME="LocalOCRLite"
    APP_DISPLAY_NAME="Picktype Lite.app"
    LEGACY_DISPLAY_NAME="LocalOCR Lite.app"
    INFO_PLIST_SRC="$RESOURCES/Info-Lite.plist"
    EXPECTED_BUNDLE_ID="local.wenkaijie.localocr.lite"
    ARTIFACT_STEM="Picktype-Lite-${RELEASE_VERSION}-Intel-macOS26"
    VOL_NAME="Picktype Lite ${RELEASE_VERSION}"

    echo "Building Picktype Lite / LocalOCRLite (x86_64 release for Intel macOS 26)..."
    swift build --package-path "$APP_DIR" -c release --arch x86_64 --product "$PRODUCT_NAME"
    BIN_DIR="$(swift build --package-path "$APP_DIR" -c release --arch x86_64 --show-bin-path)"
    BIN_PATH="$BIN_DIR/$PRODUCT_NAME"
    if [ ! -x "$BIN_PATH" ]; then
        echo "Error: compiled binary not found at $BIN_PATH" >&2
        exit 1
    fi
    file "$BIN_PATH"
else
    PRODUCT_NAME="LocalOCR"
    APP_DISPLAY_NAME="Picktype.app"
    LEGACY_DISPLAY_NAME="LocalOCR.app"
    INFO_PLIST_SRC="$RESOURCES/Info.plist"
    EXPECTED_BUNDLE_ID="local.wenkaijie.localocr"
    ARTIFACT_STEM="Picktype-AppleSilicon-${RELEASE_VERSION}-arm64"
    VOL_NAME="Picktype ${RELEASE_VERSION}"

    ensure_helper_binaries
    echo "Building Picktype / LocalOCR (arm64 release)..."
    swift build --package-path "$APP_DIR" -c release --product "$PRODUCT_NAME"
    BIN_DIR="$(swift build --package-path "$APP_DIR" -c release --show-bin-path)"
    BIN_PATH="$BIN_DIR/$PRODUCT_NAME"
    if [ ! -x "$BIN_PATH" ]; then
        echo "Error: compiled binary not found at $BIN_PATH" >&2
        exit 1
    fi
fi

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/.localocr.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

APP_BUNDLE="$STAGING/$APP_DISPLAY_NAME"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp -X "$INFO_PLIST_SRC" "$APP_BUNDLE/Contents/Info.plist"
GIT_COMMIT="$(git -C "$ROOT_DIR" rev-parse --short=12 HEAD 2>/dev/null || echo "unknown")"
/usr/libexec/PlistBuddy -c "Delete :PicktypeGitCommit" "$APP_BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :PicktypeGitCommit string $GIT_COMMIT" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :PicktypeGitRepoURL" "$APP_BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :PicktypeGitRepoURL string https://github.com/wenkaijie27-rgb/Picktype" "$APP_BUNDLE/Contents/Info.plist"
cp -X "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$PRODUCT_NAME"
cp -X "$ICNS" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
if [ -f "$ICNS_DARK" ]; then
    cp -X "$ICNS_DARK" "$APP_BUNDLE/Contents/Resources/AppIconDark.icns"
fi
if [ -d "$RESOURCES/brand" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/brand"
    cp -X "$RESOURCES/brand/Picktype-Light.png" "$APP_BUNDLE/Contents/Resources/brand/Picktype-Light.png"
    cp -X "$RESOURCES/brand/Picktype-Dark.png" "$APP_BUNDLE/Contents/Resources/brand/Picktype-Dark.png"
fi
# Prefer compiling Picktype.icon with full Xcode's actool when available; otherwise embed the CI-compiled Assets.car.
if [ -d "$ICON_COMPOSER_SRC" ] && xcrun --find actool >/dev/null 2>&1; then
    MIN_OS="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$INFO_PLIST_SRC")"
    ICON_CATALOG="$(mktemp -d "$STAGING/icons.XXXXXX")"
    if xcrun actool "$ICON_COMPOSER_SRC" --compile "$ICON_CATALOG" --platform macosx \
        --target-device mac --minimum-deployment-target "$MIN_OS" --app-icon Picktype \
        --output-partial-info-plist "$ICON_CATALOG/partial.plist" >/dev/null 2>&1 && [ -s "$ICON_CATALOG/Assets.car" ]; then
        cp -X "$ICON_CATALOG/Assets.car" "$APP_BUNDLE/Contents/Resources/Assets.car"
        /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP_BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
        /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string Picktype" "$APP_BUNDLE/Contents/Info.plist"
        echo "Embedded Icon Composer Assets.car for Picktype (compiled locally)."
    fi
    rm -rf "$ICON_CATALOG"
elif [ -s "$PREBUILT_ASSETS_CAR" ]; then
    cp -X "$PREBUILT_ASSETS_CAR" "$APP_BUNDLE/Contents/Resources/Assets.car"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP_BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string Picktype" "$APP_BUNDLE/Contents/Info.plist"
    echo "Embedded prebuilt macOS 26 Assets.car for Picktype."
fi
# Permission texts in both languages; the .lproj folders also tell macOS which languages the app speaks.
LOCALIZED="$RESOURCES/localized"
[ "$LITE_INTEL" = true ] && LOCALIZED="$RESOURCES/localized-lite"
for lproj in zh-Hans en; do
    mkdir -p "$APP_BUNDLE/Contents/Resources/$lproj.lproj"
    cp -X "$LOCALIZED/$lproj.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/$lproj.lproj/InfoPlist.strings"
done
mkdir -p "$APP_BUNDLE/Contents/Resources/lexicon"
cp -X "$RESOURCES/lexicon/common_words_zh.txt" "$APP_BUNDLE/Contents/Resources/lexicon/common_words_zh.txt"
cp -X "$RESOURCES/lexicon/term_sources.json" "$APP_BUNDLE/Contents/Resources/lexicon/term_sources.json"
# Curated model list and third-party benchmark metadata (data only); refreshed from the repository with bundled fallback.
mkdir -p "$APP_BUNDLE/Contents/Resources/models"
cp -X "$RESOURCES/models/catalog.json" "$APP_BUNDLE/Contents/Resources/models/catalog.json"
cp -X "$RESOURCES/models/benchmarks.json" "$APP_BUNDLE/Contents/Resources/models/benchmarks.json"

if [ "$LITE_INTEL" = false ]; then
    stage_runtime_bundle "$APP_BUNDLE"
fi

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

if ! sign_app_bundle "$APP_BUNDLE" "$SIGN_TARGET" "$PRODUCT_NAME" 2>/dev/null; then
    echo "Warning: signing with '$SIGN_TARGET' failed, falling back to ad-hoc '-'." >&2
    sign_app_bundle "$APP_BUNDLE" "-" "$PRODUCT_NAME"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

if [ -n "$RELEASE_DIR" ]; then
    mkdir -p "$RELEASE_DIR"
    ZIP_OUT="$RELEASE_DIR/${ARTIFACT_STEM}.zip"
    DMG_OUT="$RELEASE_DIR/${ARTIFACT_STEM}.dmg"
    DMG_STAGE="$STAGING/dmg_root"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_BUNDLE" "$DMG_STAGE/$APP_DISPLAY_NAME"
    ln -s /Applications "$DMG_STAGE/Applications"

    rm -f "$ZIP_OUT" "$DMG_OUT"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_OUT"
    hdiutil create -volname "$VOL_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
    # SHA-256 sidecars: upload these next to the .zip/.dmg on GitHub Releases.
    # The in-app updater refuses to install an update whose checksum it cannot verify
    # (it uses GitHub's asset digest when available, otherwise "<asset>.sha256").
    ( cd "$RELEASE_DIR" && shasum -a 256 "$(basename "$ZIP_OUT")" > "$(basename "$ZIP_OUT").sha256" \
        && shasum -a 256 "$(basename "$DMG_OUT")" > "$(basename "$DMG_OUT").sha256" )
    echo "Release artifacts created:"
    ls -lh "$DMG_OUT" "$ZIP_OUT" "$ZIP_OUT.sha256" "$DMG_OUT.sha256"
    exit 0
fi

OUT_DIR="$HOME/Applications"
INSTALLED="$OUT_DIR/$APP_DISPLAY_NAME"
mkdir -p "$OUT_DIR"

if [ -e "$INSTALLED" ]; then
    IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$INSTALLED/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$IDENTIFIER" = "$EXPECTED_BUNDLE_ID" ]; then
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

if [ -e "$OUT_DIR/$LEGACY_DISPLAY_NAME" ]; then
    echo "Note: legacy bundle still exists at $OUT_DIR/$LEGACY_DISPLAY_NAME — quit it and move it to Trash once Picktype is verified."
fi

if [ "$RUN_AFTER_BUILD" = true ]; then
    open "$INSTALLED"
fi
