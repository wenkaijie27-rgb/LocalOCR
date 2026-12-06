#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
export HF_HOME="${HF_HOME:-$BASE_DIR/models}"

HOST="${HOST:-127.0.0.1}"
PORT="${PORT:-8765}"
PYTHON_BIN="$BASE_DIR/.venv/bin/python"

if [ ! -x "$PYTHON_BIN" ]; then
  echo "未找到虚拟环境 Python: $PYTHON_BIN" >&2
  exit 1
fi

echo "正在启动本地 OCR HTTP 服务: http://${HOST}:${PORT} (模型缓存: $HF_HOME)"
exec "$PYTHON_BIN" -m uvicorn ocr_server:app --app-dir "$BASE_DIR" --host "$HOST" --port "$PORT"
