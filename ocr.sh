#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
BASE_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ $# -ge 1 ] && { [ "$1" = "--fast" ] || [ "$1" = "--vision" ]; }; then
  shift
  exec "$BASE_DIR/vision.sh" "$@"
fi

export HF_HOME="${HF_HOME:-$BASE_DIR/models}"
PYTHON_BIN="$BASE_DIR/.venv/bin/python"

if [ ! -x "$PYTHON_BIN" ]; then
  echo "未找到虚拟环境 Python: $PYTHON_BIN" >&2
  exit 1
fi

exec "$PYTHON_BIN" "$BASE_DIR/ocr_mlx.py" "$@"
