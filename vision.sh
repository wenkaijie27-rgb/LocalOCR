#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
VISION_BIN="$BASE_DIR/bin/vision-ocr"

if [ ! -x "$VISION_BIN" ]; then
  echo "未找到 vision-ocr 二进制文件，正在重新编译..." >&2
  swiftc -O "$BASE_DIR/swift/vision_ocr.swift" -o "$VISION_BIN" \
    -framework Vision -framework AppKit -framework PDFKit -framework CoreGraphics
fi

exec "$VISION_BIN" "$@"
