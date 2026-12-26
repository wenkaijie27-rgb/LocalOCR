#!/usr/bin/env python3
"""Local FastAPI HTTP service wrapping MLX-VLM OCR and Apple Vision CLI."""

from __future__ import annotations

import asyncio
import atexit
import gc
import hmac
import json
import logging
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
import uuid
import zipfile
from dataclasses import asdict
from pathlib import Path
from typing import Dict, List, Optional

import anyio
from fastapi import FastAPI, File, HTTPException, Query, Request, UploadFile
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse, StreamingResponse
from pydantic import BaseModel

from mlx_memory import BUDGET as _MEMORY_BUDGET
from mlx_memory import device_info as _mlx_device_info
from mlx_memory import warm_imports_async, weight_bytes

BASE_DIR = Path(__file__).resolve().parent
os.environ.setdefault("HF_HOME", str(BASE_DIR / "models"))

from doc_parser import (
    parse_document_to_markdown,
    probe_doc_frameworks,
)
from ocr_mlx import (
    DEFAULT_LAYOUT_MODEL,
    DEFAULT_VLM_MODEL,
    SUPPORTED_FORMATS,
    DocumentResult,
    OcrEngine,
    PageResult,
    RegionResult,
    _markdown_to_html,
    _markdown_to_plain_text,
    collect_input_files,
    combine_pages_markdown,
    export_document,
    get_pdf_page_count,
    render_pdf_single_page,
    safe_output_path,
)
from subtitle_worker import (
    DEFAULT_TRANSCRIBE_DIR,
    DEFAULT_WHISPER_MODEL,
    SUPPORTED_SUBTITLE_INPUT_EXTS,
    find_ffmpeg,
    find_whisper_cli,
    probe_duration_sec,
    run_subtitle_single_file,
    sanitize_subtitle_formats,
    scan_whisper_models,
)
from translator import (
    DEFAULT_BYOK_BASE_URL,
    DEFAULT_BYOK_MODEL,
    DEFAULT_TRANSLATION_MODEL,
    clear_tm_cache,
    get_tm_stats,
    proofread_subtitle_lines,
    set_translation_compute_device,
    translate_subtitle_file,
    translate_text,
    unload_translation_models,
)

VISION_BIN = BASE_DIR / "bin" / "vision-ocr"
_runtime_compute_device = "cpu" if os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto").strip().lower() == "cpu" else "auto"

class _QuietPollingAccessFilter(logging.Filter):
    """Filter out high-frequency health & batch polling requests to reduce disk log churn."""

    def filter(self, record: logging.LogRecord) -> bool:
        msg = record.getMessage()
        if "GET /health " in msg or "GET /api/batch/" in msg or "GET /api/subtitles/" in msg:
            return " 200 " not in msg
        return True


logging.getLogger("uvicorn.access").addFilter(_QuietPollingAccessFilter())

app = FastAPI(title="Local Apple Silicon OCR Service", version="1.4.0")


# ---------------------------------------------------------------------------
# Backend access guard (LAN safety)
# ---------------------------------------------------------------------------
# The macOS app exposes this service to the LAN through a raw TCP relay
# (LANProxyServer.swift), so every request reaches us from 127.0.0.1 and the
# peer address cannot tell the local app apart from a phone on the same Wi-Fi.
# The app therefore sends a shared secret in BACKEND_TOKEN_HEADER. Requests
# without it are treated as untrusted LAN visitors and may only use the routes
# the bundled web UI needs. Everything else (/config, /ocr_local,
# /api/batch_local, /api/translate_srt, /unload, /docs ...) is app-only.
BACKEND_TOKEN_HEADER = "x-localocr-token"
BACKEND_TOKEN_FILE = Path.home() / "Library" / "Application Support" / "LocalOCR" / "backend_token"


def _load_backend_token() -> str:
    env_token = os.environ.get("LOCALOCR_BACKEND_TOKEN", "").strip()
    if env_token:
        return env_token
    try:
        return BACKEND_TOKEN_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        return ""


_BACKEND_TOKEN = _load_backend_token()

_LAN_PUBLIC_ROUTES = [
    ("GET", re.compile(r"^/$")),
    ("GET", re.compile(r"^/health$")),
    ("GET", re.compile(r"^/models$")),
    ("GET", re.compile(r"^/api/subtitles/models$")),
    ("POST", re.compile(r"^/api/batch$")),
    ("GET", re.compile(r"^/api/batch/[0-9a-f]{32}$")),
    ("GET", re.compile(r"^/api/batch/[0-9a-f]{32}/events$")),
    ("POST", re.compile(r"^/api/batch/[0-9a-f]{32}/cancel$")),
    ("GET", re.compile(r"^/api/batch/[0-9a-f]{32}/download$")),
    ("POST", re.compile(r"^/api/subtitles/upload$")),
    ("GET", re.compile(r"^/api/subtitles/[0-9a-f]{32}$")),
    ("POST", re.compile(r"^/api/subtitles/[0-9a-f]{32}/cancel$")),
    ("GET", re.compile(r"^/api/subtitles/[0-9a-f]{32}/download$")),
    ("POST", re.compile(r"^/api/translate$")),
]

# Query parameters an untrusted visitor must not control (they would let a LAN
# client choose where on the Mac files get written).
_LAN_FORBIDDEN_QUERY_PARAMS = {"save_dir"}


def is_trusted_request(request: Request) -> bool:
    if not _BACKEND_TOKEN:
        # No token configured (e.g. developer runs serve.sh by hand): keep the
        # legacy open behaviour. The app always configures a token.
        return True
    supplied = request.headers.get(BACKEND_TOKEN_HEADER, "")
    return hmac.compare_digest(supplied.encode("utf-8"), _BACKEND_TOKEN.encode("utf-8"))


def is_lan_public_route(method: str, path: str) -> bool:
    method = method.upper()
    if method == "HEAD":
        method = "GET"
    return any(m == method and rx.match(path) for m, rx in _LAN_PUBLIC_ROUTES)


@app.middleware("http")
async def _backend_access_guard(request: Request, call_next):
    if is_trusted_request(request):
        request.state.localocr_trusted = True
        return await call_next(request)
    request.state.localocr_trusted = False
    if not is_lan_public_route(request.method, request.url.path):
        return JSONResponse(status_code=403, content={"detail": "此接口仅限本机 LocalOCR 应用调用"})
    if _LAN_FORBIDDEN_QUERY_PARAMS.intersection(request.query_params.keys()):
        return JSONResponse(status_code=403, content={"detail": "局域网访问不允许指定保存目录"})
    return await call_next(request)


def _cleanup_on_exit() -> None:
    try:
        _engine_cache.clear()
        unload_translation_models()
        gc.collect()
    except Exception:
        pass


atexit.register(_cleanup_on_exit)
warm_imports_async()
_engine_cache: dict[tuple[str, Optional[str], str], OcrEngine] = {}
class _PriorityEngineLock:
    """MLX engine lock where interactive requests (screenshot upgrade, /ocr) jump ahead of batch pages.

    A plain threading.Lock is not fair: a batch worker releasing and immediately re-acquiring it between
    pages could keep a waiting screenshot request blocked for the whole batch. Batch pages now yield
    whenever an interactive request is waiting, so a screenshot waits for at most one page.
    `with _engine_lock:` keeps working and counts as interactive.
    """

    def __init__(self) -> None:
        self._cond = threading.Condition(threading.Lock())
        self._busy = False
        self._interactive_waiting = 0

    def _acquire(self, interactive: bool) -> None:
        with self._cond:
            if interactive:
                self._interactive_waiting += 1
                try:
                    while self._busy:
                        self._cond.wait()
                finally:
                    self._interactive_waiting -= 1
            else:
                while self._busy or self._interactive_waiting > 0:
                    self._cond.wait()
            self._busy = True

    def _release(self) -> None:
        with self._cond:
            self._busy = False
            self._cond.notify_all()

    def __enter__(self) -> "_PriorityEngineLock":
        self._acquire(True)
        return self

    def __exit__(self, *exc) -> None:
        self._release()

    class _Background:
        def __init__(self, owner: "_PriorityEngineLock") -> None:
            self._owner = owner

        def __enter__(self) -> None:
            self._owner._acquire(False)

        def __exit__(self, *exc) -> None:
            self._owner._release()

    def background(self) -> "_PriorityEngineLock._Background":
        return _PriorityEngineLock._Background(self)


_engine_lock = _PriorityEngineLock()
_COMPLEX_LABELS = {"table", "formula", "chart", "doc_title", "paragraph_title"}
_MD_TABLE_SEP_RE = re.compile(r"^\|\s*:?-{2,}:?\s*\|", re.MULTILINE)
_MD_HEADING_RE = re.compile(r"^#{1,2}\s+", re.MULTILINE)


def _detect_complex_layout(doc_res, md_text: str) -> bool:
    for page in doc_res.pages:
        for region in page.regions:
            if str(region.label).lower() in _COMPLEX_LABELS:
                return True
    if _MD_TABLE_SEP_RE.search(md_text):
        return True
    if "<table" in md_text.lower() or "$$" in md_text:
        return True
    if _MD_HEADING_RE.search(md_text):
        return True
    return False


def get_mlx_engine(
    model_id: str = DEFAULT_VLM_MODEL,
    layout_model_id: Optional[str] = DEFAULT_LAYOUT_MODEL,
    mode: str = "layout",
) -> OcrEngine:
    key = (model_id, layout_model_id if mode == "layout" else None, mode)
    budget_name = f"ocr:{key[0]}|{key[1] or ''}|{key[2]}"
    engine = _engine_cache.get(key)
    if engine is None:
        try:
            vlm_max_tokens = min(8192, max(512, int(os.environ.get("LOCALOCR_VLM_MAX_TOKENS", "4096") or 4096)))
        except ValueError:
            vlm_max_tokens = 4096
        engine = OcrEngine(model_id=model_id, layout_model_id=layout_model_id, mode=mode, max_tokens=vlm_max_tokens)
        engine.ensure_loaded()
        _engine_cache[key] = engine
        _MEMORY_BUDGET.register(
            budget_name,
            weight_bytes(engine._vlm_model, engine._layout_model),
            lambda k=key: _engine_cache.pop(k, None),
        )
    else:
        _MEMORY_BUDGET.touch(budget_name)
    return engine


def _run_mlx_sync(
    tmp_path: Path,
    model_id: str,
    layout_model_id: Optional[str],
    mode: str,
    dpi: int,
    prompt: Optional[str],
    skip_headers_footers: bool,
    term_hints: Optional[List[str]] = None,
):
    with _engine_lock:
        mlx_engine = get_mlx_engine(model_id=model_id, layout_model_id=layout_model_id, mode=mode)
        return mlx_engine.process_file(
            tmp_path,
            dpi=dpi,
            custom_prompt=prompt,
            skip_headers_footers=skip_headers_footers,
            term_hints=term_hints,
        )


def _parse_term_hints(raw: Optional[str]) -> Optional[List[str]]:
    if not raw or not raw.strip():
        return None
    parts = [p.strip() for p in re.split(r"[\n,，;；]", raw) if p.strip()]
    return parts[:40] or None


@app.post("/unload")
def unload_models() -> dict:
    with _engine_lock:
        _engine_cache.clear()
        _MEMORY_BUDGET.unregister_prefix("ocr:")
        gc.collect()
        if "mlx.core" in sys.modules:
            sys.modules["mlx.core"].clear_cache()
    unload_translation_models()
    return {
        "status": "unloaded",
        "loaded_models": [],
    }


class ComputeDeviceRequest(BaseModel):
    compute_device: str = "auto"


@app.post("/api/runtime/compute_device")
def set_runtime_compute_device(req: ComputeDeviceRequest) -> dict:
    global _runtime_compute_device
    eff = "cpu" if req.compute_device.strip().lower() == "cpu" else "auto"
    if eff != _runtime_compute_device:
        _runtime_compute_device = eff
        os.environ["LOCALOCR_COMPUTE_DEVICE"] = eff
        unload_models()
        set_translation_compute_device(eff)
        try:
            from comic_translator import clear_comic_detector_cache
            clear_comic_detector_cache()
        except Exception:
            pass
    return {"compute_device": _runtime_compute_device}


_ALLOWED_RUNTIME_CONFIG_KEYS = {
    "LOCALOCR_RESIDENT_BUDGET_MB",
    "LOCALOCR_WIRED_LIMIT",
    "LOCALOCR_MLX_CACHE_MB",
    "LOCALOCR_CACHE_CLEAR_PAGES",
    "LOCALOCR_WARM_IMPORTS",
    "LOCALOCR_COREML_COMPUTE_UNITS",
    "LOCALOCR_COREML_CACHE",
    "LOCALOCR_VLM_MAX_TOKENS",
    "LOCALOCR_VLM_BATCH_SIZE",
    "LOCALOCR_TRANSLATION_TEMP",
    "LOCALOCR_TRANSLATION_TOP_P",
    "LOCALOCR_TRANSLATION_REP_PENALTY",
    "LOCALOCR_PREFIX_CACHE",
    "LOCALOCR_SPECULATIVE",
    "LOCALOCR_SPECULATIVE_DRAFT_TOKENS",
    "LOCALOCR_TEXT_REGION_THRESHOLD",
    "LOCALOCR_INPAINT_MASK_DILATE",
}


class RuntimeConfigRequest(BaseModel):
    env: Dict[str, str] = {}


@app.post("/api/runtime/config")
def set_runtime_config(req: RuntimeConfigRequest) -> dict:
    """Apply allowlisted advanced runtime env overrides live without restarting the worker."""
    applied: Dict[str, str] = {}
    coreml_changed = False
    vlm_tokens_changed = False
    cache_limit_changed = False
    for key, raw_val in (req.env or {}).items():
        if key not in _ALLOWED_RUNTIME_CONFIG_KEYS:
            continue
        val = str(raw_val).strip()
        prev = os.environ.get(key, "")
        if val == "":
            os.environ.pop(key, None)
        else:
            os.environ[key] = val
        applied[key] = val
        if val != prev:
            if key in ("LOCALOCR_COREML_COMPUTE_UNITS", "LOCALOCR_COREML_CACHE"):
                coreml_changed = True
            if key == "LOCALOCR_VLM_MAX_TOKENS":
                vlm_tokens_changed = True
            if key == "LOCALOCR_MLX_CACHE_MB":
                cache_limit_changed = True

    _MEMORY_BUDGET.apply_wired_limit()

    if cache_limit_changed and "mlx.core" in sys.modules:
        try:
            mx = sys.modules["mlx.core"]
            raw_mb = os.environ.get("LOCALOCR_MLX_CACHE_MB", "").strip()
            if raw_mb and hasattr(mx, "set_cache_limit"):
                mx.set_cache_limit(max(64, int(raw_mb)) * 1024 * 1024)
        except Exception:
            pass

    if vlm_tokens_changed:
        try:
            new_tokens = min(8192, max(512, int(os.environ.get("LOCALOCR_VLM_MAX_TOKENS", "4096") or 4096)))
        except ValueError:
            new_tokens = 4096
        for engine in _engine_cache.values():
            if hasattr(engine, "max_tokens"):
                engine.max_tokens = new_tokens

    if coreml_changed:
        try:
            from comic_translator import clear_comic_detector_cache
            clear_comic_detector_cache()
        except Exception:
            pass

    return {
        "ok": True,
        "applied": applied,
        "memory": _MEMORY_BUDGET.snapshot(),
        "wired_limit_mb": _MEMORY_BUDGET.wired_limit_bytes() // (1024 * 1024),
    }


@app.get("/health")
def health() -> dict:
    whisper_bin = find_whisper_cli(_runtime_transcribe_dir)
    return {
        "status": "ok",
        "compute_device": _runtime_compute_device,
        "hf_home": os.environ.get("HF_HOME"),
        "default_vlm_model": DEFAULT_VLM_MODEL,
        "default_layout_model": DEFAULT_LAYOUT_MODEL,
        "loaded_models": [f"{k[0]} ({k[2]})" for k in _engine_cache],
        "vision_bin_available": VISION_BIN.is_file() and os.access(VISION_BIN, os.X_OK),
        "whisper_available": whisper_bin is not None,
        "ffmpeg_available": find_ffmpeg("ffmpeg") is not None,
        "byok_configured": bool(_runtime_byok_api_key.strip()),
        "comic_vision": _get_comic_vision_status(),
        "memory": _MEMORY_BUDGET.snapshot(),
    }


@app.get("/api/runtime/diagnostics")
def runtime_diagnostics() -> dict:
    """MLX version, GPU architecture, whether M5+ GPU Neural Accelerators can be used, memory budget."""
    import platform

    info = _mlx_device_info()
    try:
        import mlx.core as mx

        mlx_version = getattr(mx, "__version__", "")
    except Exception:
        mlx_version = ""
    versions = {}
    for mod in ("mlx_vlm", "mlx_lm"):
        try:
            versions[mod] = __import__(mod).__version__
        except Exception:
            versions[mod] = ""
    arch = str(info.get("architecture", ""))
    macos = platform.mac_ver()[0]
    try:
        macos_tuple = tuple(int(x) for x in macos.split(".")[:2])
    except ValueError:
        macos_tuple = (0, 0)
    # GPU Neural Accelerators: M5-generation GPUs (applegpu_g17*) + macOS 26.2+ + MLX >= 0.30.
    try:
        mlx_tuple = tuple(int(x) for x in mlx_version.split(".")[:2])
    except ValueError:
        mlx_tuple = (0, 0)
    gpu_gen = 0
    if arch.startswith("applegpu_g"):
        try:
            gpu_gen = int("".join(ch for ch in arch[len("applegpu_g"):] if ch.isdigit())[:2] or 0)
        except ValueError:
            gpu_gen = 0
    return {
        "mlx": mlx_version,
        **versions,
        "macos": macos,
        "gpu_architecture": arch,
        "device_name": info.get("device_name", ""),
        "memory_gb": round(int(info.get("memory_size", 0) or 0) / (1024 ** 3), 1),
        "recommended_working_set_gb": round(int(info.get("max_recommended_working_set_size", 0) or 0) / (1024 ** 3), 1),
        "neural_accelerators": gpu_gen >= 17 and macos_tuple >= (26, 2) and mlx_tuple >= (0, 30),
        "memory": _MEMORY_BUDGET.snapshot(),
        "wired_limit_mb": _MEMORY_BUDGET.wired_limit_bytes() // (1024 * 1024),
    }


def _get_comic_vision_status() -> dict:
    try:
        from comic_translator import get_comic_vision_status
        return get_comic_vision_status(_runtime_text_regions_model, _runtime_inpaint_model)
    except Exception:
        return {"detector_installed": False, "lama_installed": False, "onnx_coreml_available": False}


def _has_weights(model_dir: Path) -> bool:
    if any(
        p.name.lower().endswith((".onnx", ".mlpackage", ".mlmodelc"))
        for p in model_dir.iterdir()
    ):
        return True
    if not (model_dir / "config.json").is_file():
        return False
    if (model_dir / "model.safetensors.index.json").is_file():
        return True
    return any(model_dir.glob("*.safetensors"))


def _dir_size_mb(root: Path) -> int:
    total = 0
    seen_real: set[str] = set()
    for p in root.rglob("*"):
        try:
            real = str(p.resolve())
            if real in seen_real:
                continue
            if p.is_file():
                seen_real.add(real)
                total += p.stat().st_size
        except OSError:
            continue
    return max(1, round(total / (1024 * 1024))) if total > 0 else 0


def _classify_model_dir(model_dir: Path, fallback_name: str) -> tuple[str, str]:
    model_type = ""
    archs: list[str] = []
    has_comic_bin = any(p.name.lower().endswith((".onnx", ".mlpackage", ".mlmodelc")) for p in model_dir.iterdir())
    try:
        cfg = json.loads((model_dir / "config.json").read_text(encoding="utf-8"))
        model_type = str(cfg.get("model_type", ""))
        archs = [str(a) for a in (cfg.get("architectures") or [])]
    except Exception:
        pass
    joined = f"{fallback_name} {model_type} {' '.join(archs)}".lower()
    if has_comic_bin or any(tok in joined for tok in ("comic-text", "bubble-detector", "lama")):
        return "comic_vision", model_type or "coreml-onnx"
    if any(tok in joined for tok in ("doclayout", "objectdetection", "layout")):
        return "layout", model_type
    if any(tok in joined for tok in ("hy-mt", "hy_mt", "hunyuan", "translategemma", "qwen3", "nllb", "mt-")):
        return "translation", model_type
    return "vlm", model_type


def scan_local_models(models_dir: Path) -> dict:
    vlm_models: list[dict] = []
    layout_models: list[dict] = []
    translation_models: list[dict] = []
    comic_vision_models: list[dict] = []
    custom_dir = models_dir / "custom"

    hub_dir = models_dir / "hub"
    if hub_dir.is_dir():
        for entry in sorted(hub_dir.iterdir()):
            if not entry.is_dir() or not entry.name.startswith("models--"):
                continue
            snapshots_dir = entry / "snapshots"
            if not snapshots_dir.is_dir():
                continue
            snaps = [s for s in snapshots_dir.iterdir() if s.is_dir() and _has_weights(s)]
            if not snaps:
                continue
            latest = max(snaps, key=lambda s: s.stat().st_mtime)
            repo_id = entry.name[len("models--"):].replace("--", "/", 1)
            display_name = repo_id.split("/", 1)[-1]
            kind, model_type = _classify_model_dir(latest, repo_id)
            record = {
                "id": repo_id,
                "display_name": display_name,
                "kind": kind,
                "source": "hub",
                "path": str(latest),
                "size_mb": _dir_size_mb(entry),
                "model_type": model_type,
            }
            if kind == "layout":
                layout_models.append(record)
            elif kind == "translation":
                translation_models.append(record)
            elif kind == "comic_vision":
                comic_vision_models.append(record)
            else:
                vlm_models.append(record)

    excluded = {"hub", "custom", "blobs", ".locks"}
    local_candidates: list[Path] = []
    if models_dir.is_dir():
        for child in sorted(models_dir.iterdir()):
            if child.is_dir() and not child.name.startswith(".") and child.name not in excluded:
                local_candidates.append(child)
    if custom_dir.is_dir():
        for child in sorted(custom_dir.iterdir()):
            if child.is_dir() and not child.name.startswith("."):
                local_candidates.append(child)

    for folder in local_candidates:
        if not _has_weights(folder):
            continue
        kind, model_type = _classify_model_dir(folder, folder.name)
        record = {
            "id": str(folder),
            "display_name": folder.name,
            "kind": kind,
            "source": "local",
            "path": str(folder),
            "size_mb": _dir_size_mb(folder),
            "model_type": model_type,
        }
        if kind == "layout":
            layout_models.append(record)
        elif kind == "translation":
            translation_models.append(record)
        elif kind == "comic_vision":
            comic_vision_models.append(record)
        else:
            vlm_models.append(record)

    return {
        "models_dir": str(models_dir),
        "custom_dir": str(custom_dir),
        "vlm_models": vlm_models,
        "layout_models": layout_models,
        "translation_models": translation_models,
        "comic_vision_models": comic_vision_models,
        "comic_vision_status": _get_comic_vision_status(),
    }


@app.get("/models")
def list_models() -> dict:
    models_dir = Path(os.environ.get("HF_HOME", str(BASE_DIR / "models"))).expanduser()
    return scan_local_models(models_dir)


def _normalize_mlx_args(mode: str, layout_model: Optional[str]) -> tuple[str, Optional[str]]:
    cleaned = layout_model.strip() if isinstance(layout_model, str) else None
    if not cleaned:
        return "fullpage", None
    return mode, cleaned


def _build_mlx_response(doc_res, filename: str, format: str) -> dict:
    md_text = combine_pages_markdown(doc_res)
    plain_text = _markdown_to_plain_text(md_text)
    has_complex_layout = _detect_complex_layout(doc_res, md_text)
    if format == "txt":
        content = plain_text
    elif format == "html":
        content = _markdown_to_html(md_text, Path(filename).stem)
    elif format == "json":
        content = asdict(doc_res)
    else:
        content = md_text

    return {
        "filename": filename,
        "engine": "mlx",
        "model": doc_res.model,
        "layout_model": doc_res.layout_model,
        "mode": doc_res.mode,
        "elapsed_sec": doc_res.elapsed_sec,
        "pages": len(doc_res.pages),
        "format": format,
        "content": content,
        "plain_text": plain_text,
        "markdown": md_text,
        "has_complex_layout": has_complex_layout,
        "regions": [
            {"page": p.page, "regions": [asdict(r) for r in p.regions]}
            for p in doc_res.pages
        ],
    }


@app.post("/ocr_local")
async def run_ocr_local(
    file_path: str = Query(...),
    mode: str = Query("layout", pattern="^(layout|fullpage)$"),
    format: str = Query("md", pattern="^(md|txt|json|html)$"),
    dpi: int = Query(200, ge=72, le=600),
    skip_headers_footers: bool = Query(False),
    model: str = Query(DEFAULT_VLM_MODEL),
    layout_model: Optional[str] = Query(DEFAULT_LAYOUT_MODEL),
    prompt: Optional[str] = Query(None),
    hints: Optional[str] = Query(None, max_length=4000),
) -> dict:
    target = Path(file_path).expanduser()
    if not target.is_file():
        raise HTTPException(status_code=404, detail=f"本地文件不存在: {target}")
    eff_mode, eff_layout = _normalize_mlx_args(mode, layout_model)
    doc_res = await anyio.to_thread.run_sync(
        _run_mlx_sync,
        target,
        model,
        eff_layout,
        eff_mode,
        dpi,
        prompt,
        skip_headers_footers,
        _parse_term_hints(hints),
    )
    return _build_mlx_response(doc_res, target.name, format)


@app.post("/ocr")
async def run_ocr(
    file: UploadFile = File(...),
    engine: str = Query("mlx", pattern="^(mlx|vision)$"),
    mode: str = Query("layout", pattern="^(layout|fullpage)$"),
    format: str = Query("md", pattern="^(md|txt|json|html)$"),
    dpi: int = Query(200, ge=72, le=600),
    skip_headers_footers: bool = Query(False),
    model: str = Query(DEFAULT_VLM_MODEL),
    layout_model: Optional[str] = Query(DEFAULT_LAYOUT_MODEL),
    prompt: Optional[str] = Query(None),
    hints: Optional[str] = Query(None, max_length=4000),
) -> dict:
    filename = file.filename or "upload.png"
    suffix = Path(filename).suffix or ".png"

    with tempfile.NamedTemporaryFile(suffix=suffix, delete=True) as tmp:
        data = await file.read()
        if not data:
            raise HTTPException(status_code=400, detail="上传文件为空")
        tmp.write(data)
        tmp.flush()
        tmp_path = Path(tmp.name)

        if engine == "vision":
            if not VISION_BIN.is_file():
                raise HTTPException(status_code=500, detail=f"未找到 vision-ocr: {VISION_BIN}")
            proc = subprocess.run(
                [str(VISION_BIN), str(tmp_path), "--dpi", str(dpi), "--json"],
                capture_output=True,
                text=True,
                check=False,
            )
            if proc.returncode != 0:
                raise HTTPException(status_code=500, detail=proc.stderr.strip() or "vision-ocr 执行失败")
            payload = json.loads(proc.stdout)
            pages = payload.get("pages", [])
            if format == "json":
                content = payload
            else:
                if len(pages) == 1:
                    content = pages[0].get("text", "")
                else:
                    content = "\n\n".join(
                        f"--- Page {p.get('page')} ---\n{p.get('text', '')}" for p in pages
                    )
            return {
                "filename": filename,
                "engine": "vision",
                "elapsed_sec": payload.get("elapsed_sec"),
                "pages": len(pages),
                "format": format,
                "content": content,
                "regions": pages if format == "json" else None,
            }

        eff_mode, eff_layout = _normalize_mlx_args(mode, layout_model)
        doc_res = await anyio.to_thread.run_sync(
            _run_mlx_sync,
            tmp_path,
            model,
            eff_layout,
            eff_mode,
            dpi,
            prompt,
            skip_headers_footers,
            _parse_term_hints(hints),
        )
        return _build_mlx_response(doc_res, filename, format)


# ---------------------------------------------------------------------------
# Batch OCR & LAN Web UI Endpoints
# ---------------------------------------------------------------------------

WEB_UI_HTML = BASE_DIR / "web_ui.html"
DEFAULT_WEB_SAVE_DIR = Path.home() / "Downloads" / "LocalOCR-Web"
_runtime_web_save_dir: Path = DEFAULT_WEB_SAVE_DIR
_runtime_transcribe_dir: Path = DEFAULT_TRANSCRIBE_DIR
_runtime_subtitle_prompt: Optional[str] = None
_runtime_translation_persona: str = "general"
_runtime_custom_persona_prompt: str = ""
_runtime_translation_glossary: Optional[str] = None
_runtime_byok_base_url: str = DEFAULT_BYOK_BASE_URL
_runtime_byok_model: str = DEFAULT_BYOK_MODEL
_runtime_byok_api_key: str = ""
_runtime_comic_sfx_strategy: str = "side_note"
_runtime_comic_vertical_typesetting: bool = True
_runtime_comic_pdf_compression: bool = True
# Files of the models selected for the text-region and inpaint roles ("" = step off), set by the app.
_runtime_text_regions_model: str = ""
_runtime_inpaint_model: str = ""
_runtime_crop_reader_model: str = ""
_runtime_second_text_regions_model: str = ""
_batch_jobs: dict[str, dict] = {}
_batch_lock = threading.Lock()
_subtitle_jobs: dict[str, dict] = {}
_subtitle_lock = threading.Lock()


class ServerConfigUpdate(BaseModel):
    web_save_dir: Optional[str] = None
    transcribe_base_dir: Optional[str] = None
    subtitle_prompt: Optional[str] = None
    translation_persona: Optional[str] = None
    custom_persona_prompt: Optional[str] = None
    translation_glossary: Optional[str] = None
    byok_base_url: Optional[str] = None
    byok_model: Optional[str] = None
    byok_api_key: Optional[str] = None
    comic_sfx_strategy: Optional[str] = None
    comic_vertical_typesetting: Optional[bool] = None
    comic_pdf_compression: Optional[bool] = None
    text_regions_model: Optional[str] = None
    inpaint_model: Optional[str] = None
    crop_reader_model: Optional[str] = None
    second_text_regions_model: Optional[str] = None


@app.post("/config")
def update_server_config(cfg: ServerConfigUpdate) -> dict:
    global _runtime_web_save_dir, _runtime_transcribe_dir, _runtime_subtitle_prompt
    global _runtime_translation_persona, _runtime_custom_persona_prompt, _runtime_translation_glossary
    global _runtime_byok_base_url, _runtime_byok_model, _runtime_byok_api_key
    global _runtime_comic_sfx_strategy, _runtime_comic_vertical_typesetting, _runtime_comic_pdf_compression
    global _runtime_text_regions_model, _runtime_inpaint_model, _runtime_crop_reader_model, _runtime_second_text_regions_model
    if cfg.web_save_dir:
        _runtime_web_save_dir = Path(cfg.web_save_dir).expanduser().resolve()
    if cfg.transcribe_base_dir:
        _runtime_transcribe_dir = Path(cfg.transcribe_base_dir).expanduser().resolve()
    if cfg.subtitle_prompt is not None:
        _runtime_subtitle_prompt = cfg.subtitle_prompt
    if cfg.translation_persona is not None:
        _runtime_translation_persona = cfg.translation_persona
    if cfg.custom_persona_prompt is not None:
        _runtime_custom_persona_prompt = cfg.custom_persona_prompt
    if cfg.translation_glossary is not None:
        _runtime_translation_glossary = cfg.translation_glossary
    if cfg.byok_base_url is not None:
        _runtime_byok_base_url = cfg.byok_base_url
    if cfg.byok_model is not None:
        _runtime_byok_model = cfg.byok_model
    if cfg.byok_api_key is not None:
        _runtime_byok_api_key = cfg.byok_api_key
    if cfg.comic_sfx_strategy is not None and cfg.comic_sfx_strategy in {"side_note", "skip", "replace"}:
        _runtime_comic_sfx_strategy = cfg.comic_sfx_strategy
    if cfg.comic_vertical_typesetting is not None:
        _runtime_comic_vertical_typesetting = cfg.comic_vertical_typesetting
    if cfg.comic_pdf_compression is not None:
        _runtime_comic_pdf_compression = cfg.comic_pdf_compression
    if cfg.text_regions_model is not None:
        _runtime_text_regions_model = cfg.text_regions_model
    if cfg.inpaint_model is not None:
        _runtime_inpaint_model = cfg.inpaint_model
    if cfg.crop_reader_model is not None:
        _runtime_crop_reader_model = cfg.crop_reader_model
    if cfg.second_text_regions_model is not None:
        _runtime_second_text_regions_model = cfg.second_text_regions_model
    return {
        "web_save_dir": str(_runtime_web_save_dir),
        "transcribe_base_dir": str(_runtime_transcribe_dir),
        "byok_configured": bool(_runtime_byok_api_key.strip()),
    }


def _effective_glossary(override: Optional[str] = None) -> str:
    if override is not None:
        return override.strip()
    if _runtime_translation_glossary and _runtime_translation_glossary.strip():
        return _runtime_translation_glossary.strip()
    return ""


class BatchLocalRequest(BaseModel):
    inputs: List[str]
    formats: List[str] = ["searchable_pdf", "md"]
    out_dir: Optional[str] = None
    model: str = DEFAULT_VLM_MODEL
    layout_model: Optional[str] = DEFAULT_LAYOUT_MODEL
    mode: str = "layout"
    engine_mode: str = "auto"  # auto | vision | mlx
    dpi: int = 180
    recursive: bool = True
    translate_enabled: bool = False
    translate_target_lang: str = "zh-Hans"
    translate_engine: str = "google"
    translate_model: str = DEFAULT_TRANSLATION_MODEL
    translate_persona: Optional[str] = None
    custom_persona_prompt: Optional[str] = None
    glossary: Optional[str] = None
    api_base_url: Optional[str] = None
    api_key: Optional[str] = None
    api_model: Optional[str] = None
    comic_sfx_strategy: Optional[str] = None
    comic_vertical_typesetting: Optional[bool] = None
    comic_pdf_compression: Optional[bool] = None
    text_regions_model: Optional[str] = None
    inpaint_model: Optional[str] = None
    crop_reader_model: Optional[str] = None
    second_text_regions_model: Optional[str] = None


def _sanitize_formats(formats: List[str]) -> List[str]:
    cleaned = [f.strip().lower() for f in formats if f.strip()]
    valid = [f for f in cleaned if f in SUPPORTED_FORMATS]
    return valid or ["searchable_pdf", "md"]


def _sanitize_engine_mode(raw: Optional[str]) -> str:
    val = (raw or "auto").strip().lower()
    return val if val in {"auto", "vision", "mlx"} else "auto"


def _fine_ocr_crop_reader(model_id: str, layout_model_id: Optional[str], mode: str, engine_mode: str):
    """Reader for comic regions Apple Vision cannot read: the selected fine-OCR model on one crop.
    None when the user chose Vision only. The model loads on first use (the same instance pages use)."""
    if engine_mode == "vision" or not model_id:
        return None
    eff_mode, eff_layout = _normalize_mlx_args(mode, layout_model_id)

    def read(image) -> str:
        with _engine_lock.background():
            engine = get_mlx_engine(model_id=model_id, layout_model_id=eff_layout, mode=eff_mode)
            return engine.recognize_crop(image)

    return read


def _run_mlx_single_image(
    image_path: Path,
    page_num: int,
    model_id: str,
    layout_model_id: Optional[str],
    mode: str,
) -> PageResult:
    from PIL import Image

    with _engine_lock.background():  # batch pages yield to interactive requests
        mlx_engine = get_mlx_engine(model_id=model_id, layout_model_id=layout_model_id, mode=mode)
        with Image.open(image_path) as im:
            return mlx_engine.process_image(im, page_num=page_num)


def infer_batch_stage_id(stage_label: str, default: str = "batchRecognize") -> str:
    """Map human-readable batch progress text to a structured PipelineStageID string."""
    s = (stage_label or "").strip()
    if any(k in s for k in ("解包", "准备", "排队", "Prepar", "Queue")):
        return "batchIngest"
    if any(k in s for k in ("气泡", "版面", "文字区域", "Layout", "bubble")):
        return "batchLayout"
    if any(k in s for k in ("小字", "补读", "crop", "Crop")):
        return "batchCropText"
    if any(k in s for k in ("擦字", "补画", "合成", "inpaint", "Inpaint")):
        return "batchInpaint"
    if any(k in s for k in ("翻译", "精翻", "Translat")):
        return "batchTranslate"
    if any(k in s for k in ("导出", "打包", "ZIP", "已完成", "Export", "Complet")):
        return "batchExport"
    return default


def _bump_batch_job(job: dict, stage: Optional[str] = None, stage_id: Optional[str] = None) -> None:
    if stage is not None:
        job["stage"] = stage
    resolved = stage_id or infer_batch_stage_id(str(job.get("stage", "")))
    job["stage_id"] = resolved
    job["seq"] = int(job.get("seq", 0)) + 1


def _process_file_streaming(
    job_id: str,
    file_idx: int,
    total_files: int,
    file_path: Path,
    model_id: str,
    layout_model_id: Optional[str],
    mode: str,
    engine_mode: str,
    dpi: int,
    job_t0: float,
    formats: Optional[List[str]] = None,
    has_translation_phase: bool = False,
) -> Optional[DocumentResult]:
    eff_mode, eff_layout = _normalize_mlx_args(mode, layout_model_id)
    ext = file_path.suffix.lower()
    is_pdf = ext == ".pdf"
    file_t0 = time.perf_counter()
    ocr_pct_cap = 70.0 if has_translation_phase else 95.0
    translated_only_mode = bool(formats) and set(formats).issubset({"translated_pdf", "translated_cbz"})

    def update_page_progress(page_num: int, total_pages: int, current_engine: str, stage: str = "识别中", is_vision: bool = False, is_mlx: bool = False) -> None:
        elapsed = time.perf_counter() - job_t0
        file_frac = page_num / max(1, total_pages)
        overall_frac = (file_idx + file_frac) / max(1, total_files)
        overall_pct = min(int(ocr_pct_cap), max(1, int(round(overall_frac * ocr_pct_cap))))
        eta_sec: Optional[float] = None
        if overall_frac > 0.02:
            eta_sec = max(0.0, round(elapsed * (1.0 - overall_frac) / overall_frac, 1))
        with _batch_lock:
            j = _batch_jobs[job_id]
            j["current_file"] = file_path.name
            j["current_page"] = page_num
            j["total_pages"] = total_pages
            j["current_engine"] = current_engine
            j["overall_percent"] = overall_pct
            j["elapsed_sec"] = round(elapsed, 2)
            j["eta_sec"] = eta_sec
            if is_vision:
                j["vision_pages"] = j.get("vision_pages", 0) + 1
            if is_mlx:
                j["mlx_pages"] = j.get("mlx_pages", 0) + 1
            j["items"][file_idx]["current_page"] = page_num
            j["items"][file_idx]["total_pages"] = total_pages
            _bump_batch_job(j, stage=stage, stage_id="batchRecognize")

    if engine_mode == "mlx" or not VISION_BIN.is_file():
        total_pages = get_pdf_page_count(file_path) if is_pdf else 1
        pages_out: List[PageResult] = []
        with tempfile.TemporaryDirectory(prefix="mlx_batch_pg_") as tmp_str:
            tmp_dir = Path(tmp_str)
            for p_num in range(1, total_pages + 1):
                with _batch_lock:
                    if _batch_jobs[job_id].get("cancel_requested"):
                        return None
                update_page_progress(p_num - 1, total_pages, "mlx", stage="MLX 识别中")
                page_img = render_pdf_single_page(file_path, p_num, tmp_dir, dpi=dpi) if is_pdf else file_path
                page_res = _run_mlx_single_image(page_img, p_num, model_id, eff_layout, eff_mode)
                pages_out.append(page_res)
                update_page_progress(p_num, total_pages, "mlx", stage="MLX 识别中", is_mlx=True)
        return DocumentResult(
            file=str(file_path),
            model=model_id,
            layout_model=eff_layout,
            mode=eff_mode,
            elapsed_sec=round(time.perf_counter() - file_t0, 3),
            pages=pages_out,
        )

    # Hybrid / Vision streaming mode via native Apple Vision CLI
    cmd = [str(VISION_BIN), str(file_path), "--lang", "auto", "--dpi", str(dpi), "--stream-pages"]
    if _runtime_compute_device == "cpu":
        cmd.append("--cpu-only")
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1)
    pages_out = []
    used_mlx = False

    try:
        assert proc.stdout is not None
        with tempfile.TemporaryDirectory(prefix="hybrid_mlx_pg_") as tmp_str:
            tmp_dir = Path(tmp_str)
            for raw_line in proc.stdout:
                with _batch_lock:
                    if _batch_jobs[job_id].get("cancel_requested"):
                        proc.terminate()
                        return None

                line = raw_line.strip()
                if not line.startswith("{"):
                    continue
                evt = json.loads(line)
                page_num = int(evt.get("page", len(pages_out) + 1))
                total_pages = max(1, int(evt.get("total_pages", 1)))
                width = int(evt.get("width", 0))
                height = int(evt.get("height", 0))
                vision_text = str(evt.get("text", "")).strip()
                vision_lines = evt.get("lines") or []
                vision_blocks = evt.get("blocks") or []
                is_vertical = bool(evt.get("is_vertical", False))
                reason = evt.get("routing_reason") or "复杂版面"
                needs_mlx = bool(evt.get("needs_mlx", False)) and (engine_mode == "auto")
                if needs_mlx and translated_only_mode:
                    needs_mlx = (reason == "低置信度") or not vision_text

                if needs_mlx:
                    used_mlx = True
                    update_page_progress(page_num, total_pages, "mlx", stage=f"第 {page_num}/{total_pages} 页升级 MLX（{reason}）")
                    page_img = render_pdf_single_page(file_path, page_num, tmp_dir, dpi=max(dpi, 200)) if is_pdf else file_path
                    mlx_page = _run_mlx_single_image(page_img, page_num, model_id, eff_layout, eff_mode)
                    if vision_lines:
                        mlx_page.lines = vision_lines
                    if vision_blocks:
                        mlx_page.blocks = vision_blocks
                    mlx_page.is_vertical = is_vertical
                    pages_out.append(mlx_page)
                    update_page_progress(page_num, total_pages, "mlx", stage="识别中", is_mlx=True)
                else:
                    regions = [RegionResult(
                        label="text",
                        reading_order=1,
                        bbox=[0.0, 0.0, 1000.0, 1000.0],
                        score=1.0,
                        prompt="vision",
                        text=vision_text,
                    )] if vision_text else []
                    pages_out.append(PageResult(
                        page=page_num,
                        width=width,
                        height=height,
                        markdown=vision_text,
                        regions=regions,
                        lines=vision_lines,
                        blocks=vision_blocks,
                        is_vertical=is_vertical,
                        engine="vision",
                    ))
                    update_page_progress(page_num, total_pages, "vision", stage="识别中", is_vision=True)

        ret = proc.wait(timeout=10)
        if ret != 0:
            err_msg = (proc.stderr.read() if proc.stderr else "").strip()
            raise RuntimeError(err_msg or f"vision-ocr exited with code {ret}")
    finally:
        if proc.poll() is None:
            proc.terminate()

    return DocumentResult(
        file=str(file_path),
        model=model_id if used_mlx else "apple-vision",
        layout_model=eff_layout if used_mlx else None,
        mode=eff_mode if used_mlx else "vision",
        elapsed_sec=round(time.perf_counter() - file_t0, 3),
        pages=pages_out,
    )


def _run_batch_worker(
    job_id: str,
    file_paths: List[Path],
    formats: List[str],
    out_dir: Optional[Path],
    model_id: str,
    layout_model_id: Optional[str],
    mode: str,
    engine_mode: str,
    dpi: int,
    create_zip: bool,
    zip_root: Optional[Path],
    translate_enabled: bool = False,
    translate_target_lang: str = "zh-Hans",
    translate_engine: str = "google",
    translate_model: str = DEFAULT_TRANSLATION_MODEL,
    translate_persona: Optional[str] = None,
    custom_persona_prompt: Optional[str] = None,
    glossary: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    comic_sfx_strategy: Optional[str] = None,
    comic_vertical_typesetting: Optional[bool] = None,
    comic_pdf_compression: Optional[bool] = None,
    text_regions_model: Optional[str] = None,
    inpaint_model: Optional[str] = None,
    crop_reader_model: Optional[str] = None,
    second_text_regions_model: Optional[str] = None,
) -> None:
    job_t0 = time.perf_counter()
    try:
        with _batch_lock:
            job = _batch_jobs[job_id]
            job["status"] = "running"
            _bump_batch_job(job, stage="准备中", stage_id="batchIngest")

        all_written: List[Path] = []
        preview_chunks: List[str] = []

        for idx, file_path in enumerate(file_paths):
            with _batch_lock:
                if _batch_jobs[job_id].get("cancel_requested"):
                    _batch_jobs[job_id]["status"] = "cancelled"
                    _batch_jobs[job_id]["stage"] = "已停止"
                    return
                _batch_jobs[job_id]["current_file"] = file_path.name
                _batch_jobs[job_id]["current_page"] = 0
                _batch_jobs[job_id]["total_pages"] = get_pdf_page_count(file_path) if file_path.suffix.lower() == ".pdf" else 1
                _batch_jobs[job_id]["items"][idx]["status"] = "running"

            try:
                cbz_tmp_ctx = tempfile.TemporaryDirectory(prefix="localocr_cbz_")
                ocr_source_path = file_path
                try:
                    if file_path.suffix.lower() == ".cbz":
                        from comic_translator import extract_cbz_to_temp_pdf
                        with _batch_lock:
                            _bump_batch_job(_batch_jobs[job_id], stage=f"正在解包漫画归档 {file_path.name}…", stage_id="batchIngest")
                        temp_pdf = Path(cbz_tmp_ctx.name) / f"{file_path.stem}.pdf"
                        n_pages = extract_cbz_to_temp_pdf(file_path, temp_pdf)
                        with _batch_lock:
                            _batch_jobs[job_id]["total_pages"] = n_pages
                        ocr_source_path = temp_pdf

                    has_tr_phase = ("translated_pdf" in formats or "translated_cbz" in formats or translate_enabled)
                    doc_res = _process_file_streaming(
                        job_id=job_id,
                        file_idx=idx,
                        total_files=len(file_paths),
                        file_path=ocr_source_path,
                        model_id=model_id,
                        layout_model_id=layout_model_id,
                        mode=mode,
                        engine_mode=engine_mode,
                        dpi=dpi,
                        job_t0=job_t0,
                        formats=formats,
                        has_translation_phase=has_tr_phase,
                    )
                    if doc_res is None:
                        with _batch_lock:
                            _batch_jobs[job_id]["status"] = "cancelled"
                            _batch_jobs[job_id]["stage"] = "已停止"
                        return

                    with _batch_lock:
                        _bump_batch_job(_batch_jobs[job_id], stage="正在生成导出文件…", stage_id="batchExport")

                    target_out = out_dir if out_dir is not None else file_path.parent
                    written = export_document(doc_res, formats=formats, out_dir=target_out)
                    md_text = combine_pages_markdown(doc_res)
                    glossary_prompt = _effective_glossary(glossary)
                    eff_persona = translate_persona or _runtime_translation_persona
                    eff_custom_persona = custom_persona_prompt if custom_persona_prompt is not None else _runtime_custom_persona_prompt
                    eff_api_base = api_base_url or _runtime_byok_base_url
                    eff_api_model = api_model or _runtime_byok_model
                    eff_api_key = api_key if api_key is not None else _runtime_byok_api_key
                    eff_sfx = comic_sfx_strategy if comic_sfx_strategy in {"side_note", "skip", "replace"} else _runtime_comic_sfx_strategy
                    eff_vert = comic_vertical_typesetting if comic_vertical_typesetting is not None else _runtime_comic_vertical_typesetting
                    eff_compress = comic_pdf_compression if comic_pdf_compression is not None else _runtime_comic_pdf_compression

                    want_tr_pdf = "translated_pdf" in formats
                    want_tr_cbz = "translated_cbz" in formats
                    if want_tr_pdf or want_tr_cbz:
                        from pdf_translator import export_translated_pdf

                        def _on_tr_pdf_progress(stage_label: str, done_units: int, total_units: int) -> None:
                            elapsed = time.perf_counter() - job_t0
                            frac = done_units / max(1, total_units)
                            pct = min(97, max(71, int(round(71.0 + frac * 25.0))))
                            with _batch_lock:
                                j = _batch_jobs[job_id]
                                j["overall_percent"] = pct
                                j["elapsed_sec"] = round(elapsed, 2)
                                _bump_batch_job(j, stage=f"{stage_label} ({done_units}/{total_units})")

                        def _tr_cancelled() -> bool:
                            with _batch_lock:
                                return bool(_batch_jobs[job_id].get("cancel_requested"))

                        with _batch_lock:
                            j = _batch_jobs[job_id]
                            j["overall_percent"] = max(70, j.get("overall_percent", 70))
                            _bump_batch_job(j, stage="正在批量翻译并合成漫画面板…", stage_id="batchTranslate")
                        safe_lang = re.sub(r"[^a-zA-Z0-9_-]", "", translate_target_lang) or "tr"
                        tr_pdf_path = safe_output_path(target_out, file_path.stem, f"_translated_{safe_lang}.pdf") if want_tr_pdf else None
                        tr_cbz_path = safe_output_path(target_out, file_path.stem, f"_translated_{safe_lang}.cbz") if want_tr_cbz else None
                        export_translated_pdf(
                            doc_res,
                            tr_pdf_path,
                            target_lang=translate_target_lang,
                            engine=translate_engine,
                            model_id=translate_model,
                            glossary=glossary_prompt,
                            persona=eff_persona,
                            custom_persona_prompt=eff_custom_persona,
                            api_base_url=eff_api_base,
                            api_key=eff_api_key,
                            api_model=eff_api_model,
                            sfx_strategy=eff_sfx,
                            vertical_typesetting=eff_vert,
                            compress_jpeg=eff_compress,
                            export_cbz_path=tr_cbz_path,
                            text_regions_model=text_regions_model if text_regions_model is not None else _runtime_text_regions_model,
                            inpaint_model=inpaint_model if inpaint_model is not None else _runtime_inpaint_model,
                            crop_reader_model=crop_reader_model if crop_reader_model is not None else _runtime_crop_reader_model,
                            second_text_regions_model=second_text_regions_model if second_text_regions_model is not None else _runtime_second_text_regions_model,
                            compute_device=_runtime_compute_device,
                            fine_ocr=_fine_ocr_crop_reader(model_id, layout_model_id, mode, engine_mode),
                            progress_cb=_on_tr_pdf_progress,
                            cancel_check=_tr_cancelled,
                        )
                        if tr_pdf_path is not None:
                            written.append(tr_pdf_path)
                        if tr_cbz_path is not None:
                            written.append(tr_cbz_path)
                finally:
                    cbz_tmp_ctx.cleanup()

                if translate_enabled and md_text.strip():
                    with _batch_lock:
                        _bump_batch_job(_batch_jobs[job_id], stage="正在翻译 Markdown 文档…", stage_id="batchTranslate")
                    tr_res = translate_text(
                        md_text,
                        target_lang=translate_target_lang,
                        engine=translate_engine,
                        model_id=translate_model,
                        glossary=glossary_prompt,
                        persona=eff_persona,
                        custom_persona_prompt=eff_custom_persona,
                        api_base_url=eff_api_base,
                        api_key=eff_api_key,
                        api_model=eff_api_model,
                    )
                    safe_lang = re.sub(r"[^a-zA-Z0-9_-]", "", translate_target_lang) or "tr"
                    tr_md_path = safe_output_path(target_out, file_path.stem, f"_{safe_lang}.md")
                    tr_md_path.write_text(tr_res["translated_text"] + "\n", encoding="utf-8")
                    written.append(tr_md_path)

                all_written.extend(written)
                if md_text and len(preview_chunks) < 2:
                    snippet = md_text[:12000] + ("\n\n…（内容较长，请下载完整文件查看）" if len(md_text) > 12000 else "")
                    preview_chunks.append(f"## {file_path.name}\n\n{snippet}")

                outputs_meta = []
                for p in written:
                    rel = str(p.relative_to(zip_root)) if (zip_root and p.is_relative_to(zip_root)) else p.name
                    outputs_meta.append({"name": p.name, "path": str(p), "rel_path": rel})

                with _batch_lock:
                    item = _batch_jobs[job_id]["items"][idx]
                    item["status"] = "done"
                    item["elapsed_sec"] = doc_res.elapsed_sec
                    item["outputs"] = outputs_meta
                    _batch_jobs[job_id]["completed"] = idx + 1
                    _batch_jobs[job_id]["elapsed_sec"] = round(time.perf_counter() - job_t0, 2)
                    _batch_jobs[job_id]["preview_markdown"] = "\n\n---\n\n".join(preview_chunks)
            except Exception as exc:
                with _batch_lock:
                    item = _batch_jobs[job_id]["items"][idx]
                    item["status"] = "error"
                    item["error"] = str(exc)
                    _batch_jobs[job_id]["completed"] = idx + 1

        zip_path: Optional[Path] = None
        if create_zip and zip_root is not None and all_written:
            with _batch_lock:
                _bump_batch_job(_batch_jobs[job_id], stage="正在打包 ZIP…", stage_id="batchExport")
            zip_path = zip_root / f"LocalOCR_Batch_{job_id[:8]}.zip"
            with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
                for out_p in all_written:
                    if out_p.is_file():
                        arcname = str(out_p.relative_to(zip_root)) if out_p.is_relative_to(zip_root) else out_p.name
                        zf.write(out_p, arcname=arcname)

        with _batch_lock:
            j = _batch_jobs[job_id]
            if j.get("cancel_requested"):
                j["status"] = "cancelled"
                _bump_batch_job(j, stage="已停止")
            else:
                j["status"] = "completed"
                j["current_file"] = ""
                j["overall_percent"] = 100
                j["eta_sec"] = 0.0
                j["elapsed_sec"] = round(time.perf_counter() - job_t0, 2)
                if zip_path and zip_path.is_file():
                    j["zip_path"] = str(zip_path)
                    j["zip_ready"] = True
                _bump_batch_job(j, stage="已完成", stage_id="batchExport")
    except Exception as exc:
        with _batch_lock:
            j = _batch_jobs[job_id]
            j["status"] = "error"
            j["error"] = str(exc)
            _bump_batch_job(j, stage="失败")


@app.get("/", response_class=HTMLResponse)
def web_home() -> HTMLResponse:
    if not WEB_UI_HTML.is_file():
        return HTMLResponse("<h1>LocalOCR Web UI not found</h1>", status_code=404)
    return HTMLResponse(WEB_UI_HTML.read_text(encoding="utf-8"))


@app.post("/api/batch_local")
def start_batch_local(req: BatchLocalRequest) -> dict:
    files = collect_input_files(req.inputs, recursive=req.recursive)
    if not files:
        raise HTTPException(status_code=400, detail="未找到可识别的图片或 PDF 文件")

    formats = _sanitize_formats(req.formats)
    engine_mode = _sanitize_engine_mode(req.engine_mode)
    out_dir = Path(req.out_dir).expanduser().resolve() if req.out_dir else None
    job_id = uuid.uuid4().hex

    items = [
        {
            "name": f.name,
            "source_path": str(f),
            "status": "queued",
            "elapsed_sec": 0.0,
            "current_page": 0,
            "total_pages": get_pdf_page_count(f) if f.suffix.lower() == ".pdf" else 1,
            "outputs": [],
            "error": None,
        }
        for f in files
    ]
    with _batch_lock:
        _batch_jobs[job_id] = {
            "job_id": job_id,
            "status": "queued",
            "stage": "排队中",
            "stage_id": "batchIngest",
            "seq": 0,
            "total": len(files),
            "completed": 0,
            "current_file": files[0].name,
            "current_page": 0,
            "total_pages": items[0]["total_pages"],
            "overall_percent": 0,
            "current_engine": engine_mode,
            "vision_pages": 0,
            "mlx_pages": 0,
            "elapsed_sec": 0.0,
            "eta_sec": None,
            "output_dir": str(out_dir) if out_dir else "原文件所在目录",
            "items": items,
            "preview_markdown": "",
            "zip_ready": False,
            "cancel_requested": False,
        }

    t = threading.Thread(
        target=_run_batch_worker,
        args=(
            job_id,
            files,
            formats,
            out_dir,
            req.model,
            req.layout_model,
            req.mode,
            engine_mode,
            req.dpi,
            False,
            None,
            req.translate_enabled,
            req.translate_target_lang,
            req.translate_engine,
            req.translate_model,
            req.translate_persona,
            req.custom_persona_prompt,
            req.glossary,
            req.api_base_url,
            req.api_key,
            req.api_model,
            req.comic_sfx_strategy,
            req.comic_vertical_typesetting,
            req.comic_pdf_compression,
            req.text_regions_model,
            req.inpaint_model,
            req.crop_reader_model,
            req.second_text_regions_model,
        ),
        daemon=True,
    )
    t.start()
    return {"job_id": job_id, "total": len(files), "files": [str(f) for f in files]}


@app.post("/api/batch")
async def start_batch_upload(
    files: List[UploadFile] = File(...),
    formats: str = Query("searchable_pdf,md"),
    save_dir: Optional[str] = Query(None),
    model: str = Query(DEFAULT_VLM_MODEL),
    layout_model: Optional[str] = Query(DEFAULT_LAYOUT_MODEL),
    mode: str = Query("layout", pattern="^(layout|fullpage)$"),
    engine_mode: str = Query("auto", pattern="^(auto|vision|mlx)$"),
    dpi: int = Query(180, ge=72, le=600),
    translate_enabled: bool = Query(False),
    translate_target_lang: str = Query("zh-Hans"),
    translate_engine: str = Query("google"),
    translate_model: str = Query(DEFAULT_TRANSLATION_MODEL),
    translate_persona: Optional[str] = Query(None),
    comic_sfx_strategy: Optional[str] = Query(None),
    comic_vertical_typesetting: Optional[bool] = Query(None),
) -> dict:
    if not files:
        raise HTTPException(status_code=400, detail="请至少上传一个文件")

    job_id = uuid.uuid4().hex
    root_dir = Path(save_dir).expanduser().resolve() if save_dir else _runtime_web_save_dir
    stamp = time.strftime("%Y%m%d_%H%M%S")
    job_dir = root_dir / f"batch_{stamp}_{job_id[:6]}"
    uploads_dir = job_dir / "inputs"
    outputs_dir = job_dir / "outputs"
    uploads_dir.mkdir(parents=True, exist_ok=True)
    outputs_dir.mkdir(parents=True, exist_ok=True)

    saved_paths: List[Path] = []
    for up in files:
        raw_name = Path(up.filename or f"upload_{len(saved_paths)+1}.png").name
        dest = uploads_dir / raw_name
        if dest.exists():
            dest = uploads_dir / f"{dest.stem}_{len(saved_paths)+1}{dest.suffix}"
        content = await up.read()
        if not content:
            continue
        dest.write_bytes(content)
        saved_paths.append(dest)

    if not saved_paths:
        raise HTTPException(status_code=400, detail="上传文件均为空")

    fmt_list = _sanitize_formats(formats.split(","))
    eff_engine = _sanitize_engine_mode(engine_mode)
    items = [
        {
            "name": f.name,
            "source_path": str(f),
            "status": "queued",
            "elapsed_sec": 0.0,
            "current_page": 0,
            "total_pages": get_pdf_page_count(f) if f.suffix.lower() == ".pdf" else 1,
            "outputs": [],
            "error": None,
        }
        for f in saved_paths
    ]
    with _batch_lock:
        _batch_jobs[job_id] = {
            "job_id": job_id,
            "status": "queued",
            "stage": "排队中",
            "stage_id": "batchIngest",
            "seq": 0,
            "total": len(saved_paths),
            "completed": 0,
            "current_file": saved_paths[0].name,
            "current_page": 0,
            "total_pages": items[0]["total_pages"],
            "overall_percent": 0,
            "current_engine": eff_engine,
            "vision_pages": 0,
            "mlx_pages": 0,
            "elapsed_sec": 0.0,
            "eta_sec": None,
            "output_dir": str(outputs_dir),
            "items": items,
            "preview_markdown": "",
            "zip_ready": False,
            "cancel_requested": False,
        }

    t = threading.Thread(
        target=_run_batch_worker,
        args=(
            job_id,
            saved_paths,
            fmt_list,
            outputs_dir,
            model,
            layout_model,
            mode,
            eff_engine,
            dpi,
            True,
            outputs_dir,
            translate_enabled,
            translate_target_lang,
            translate_engine,
            translate_model,
            translate_persona,
            None,
            None,
            None,
            None,
            None,
            comic_sfx_strategy,
            comic_vertical_typesetting,
            None,
        ),
        daemon=True,
    )
    t.start()
    return {"job_id": job_id, "total": len(saved_paths), "output_dir": str(outputs_dir)}


@app.get("/api/batch/{job_id}")
def get_batch_status(job_id: str) -> dict:
    with _batch_lock:
        job = _batch_jobs.get(job_id)
        if not job:
            raise HTTPException(status_code=404, detail="未找到批量任务")
        return json.loads(json.dumps(job, ensure_ascii=False))


@app.get("/api/batch/{job_id}/events")
async def stream_batch_events(job_id: str, request: Request):
    with _batch_lock:
        if job_id not in _batch_jobs:
            raise HTTPException(status_code=404, detail="未找到批量任务")

    async def _stream():
        last_seq = -1
        last_status = None
        idle_ticks = 0
        while True:
            with _batch_lock:
                job = _batch_jobs.get(job_id)
                if job is None:
                    break
                cur_seq = int(job.get("seq", 0))
                cur_status = job.get("status")
                payload = json.dumps(job, ensure_ascii=False) if (cur_seq != last_seq or cur_status != last_status) else None
            if payload is not None:
                last_seq = cur_seq
                last_status = cur_status
                idle_ticks = 0
                yield f"data: {payload}\n\n"
                if cur_status in {"completed", "cancelled", "error"}:
                    break
            else:
                idle_ticks += 1
                if idle_ticks >= 200:
                    idle_ticks = 0
                    yield ": ping\n\n"
            if await request.is_disconnected():
                break
            await asyncio.sleep(0.05)

    return StreamingResponse(
        _stream(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )


@app.post("/api/batch/{job_id}/cancel")
def cancel_batch(job_id: str) -> dict:
    with _batch_lock:
        job = _batch_jobs.get(job_id)
        if not job:
            raise HTTPException(status_code=404, detail="未找到批量任务")
        job["cancel_requested"] = True
    return {"status": "cancelling", "job_id": job_id}


@app.get("/api/batch/{job_id}/download")
def download_batch_result(job_id: str, file: Optional[str] = Query(None)):
    with _batch_lock:
        job = _batch_jobs.get(job_id)
        if not job:
            raise HTTPException(status_code=404, detail="未找到批量任务")
        zip_path_str = job.get("zip_path")
        output_dir_str = job.get("output_dir")

    if file:
        base_out = Path(output_dir_str).resolve()
        candidate = (base_out / file).resolve()
        if not candidate.is_relative_to(base_out) or not candidate.is_file():
            raise HTTPException(status_code=404, detail="文件不存在")
        return FileResponse(path=str(candidate), filename=candidate.name)

    if not zip_path_str or not Path(zip_path_str).is_file():
        raise HTTPException(status_code=404, detail="打包文件尚未就绪")
    zip_path = Path(zip_path_str)
    return FileResponse(path=str(zip_path), filename=zip_path.name, media_type="application/zip")


class ProofreadSubtitlesRequest(BaseModel):
    lines: List[str]
    terms: List[str]
    model_id: Optional[str] = None


@app.post("/api/proofread_subtitles")
async def api_proofread_subtitles(req: ProofreadSubtitlesRequest) -> dict:
    updated = await anyio.to_thread.run_sync(
        proofread_subtitle_lines,
        req.lines,
        req.terms,
        req.model_id,
    )
    return {"lines": updated}


# ---------------------------------------------------------------------------
# Phase 3 / M1 Unified Translation Hub Endpoints
# ---------------------------------------------------------------------------

class TranslateRequest(BaseModel):
    text: str
    target_lang: str = "zh-Hans"
    source_lang: str = "auto"
    engine: str = "google"
    model: Optional[str] = DEFAULT_TRANSLATION_MODEL
    glossary: Optional[str] = None
    persona: Optional[str] = None
    custom_persona_prompt: Optional[str] = None
    api_base_url: Optional[str] = None
    api_key: Optional[str] = None
    api_model: Optional[str] = None
    comic_sfx_strategy: Optional[str] = None
    comic_vertical_typesetting: Optional[bool] = None
    comic_pdf_compression: Optional[bool] = None


class TranslateSRTRequest(BaseModel):
    srt_path: str
    out_dir: Optional[str] = None
    target_lang: str = "zh-Hans"
    engine: str = "google"
    model: Optional[str] = DEFAULT_TRANSLATION_MODEL
    mode: str = "bilingual"
    glossary: Optional[str] = None
    persona: Optional[str] = "subtitle"
    custom_persona_prompt: Optional[str] = None
    api_base_url: Optional[str] = None
    api_key: Optional[str] = None
    api_model: Optional[str] = None
    comic_sfx_strategy: Optional[str] = None
    comic_vertical_typesetting: Optional[bool] = None
    comic_pdf_compression: Optional[bool] = None
    export_srt: bool = True
    export_ass: bool = False


@app.get("/api/translation_cache/stats")
def api_translation_cache_stats() -> dict:
    return get_tm_stats()


@app.post("/api/translation_cache/clear")
def api_translation_cache_clear() -> dict:
    cleared = clear_tm_cache()
    return {"cleared": cleared, **get_tm_stats()}


@app.post("/api/translate")
async def api_translate(req: TranslateRequest, request: Request) -> dict:
    if not getattr(request.state, "localocr_trusted", True):
        # LAN visitors may use the owner's configured engines, but must never
        # point the stored BYOK API key at a server of their choosing.
        req.api_base_url = None
        req.api_key = None
        req.api_model = None
    if not req.text.strip():
        return {"translated_text": "", "engine_label": req.engine, "target_lang": req.target_lang, "elapsed_ms": 0}
    glossary = _effective_glossary(req.glossary)
    eff_persona = req.persona or _runtime_translation_persona
    eff_custom_persona = req.custom_persona_prompt if req.custom_persona_prompt is not None else _runtime_custom_persona_prompt
    eff_base = req.api_base_url or _runtime_byok_base_url
    eff_model = req.api_model or _runtime_byok_model
    eff_key = req.api_key if req.api_key is not None else _runtime_byok_api_key
    return await anyio.to_thread.run_sync(
        translate_text,
        req.text,
        req.target_lang,
        req.source_lang,
        req.engine,
        req.model,
        glossary or None,
        eff_persona,
        eff_custom_persona,
        eff_base,
        eff_key,
        eff_model,
    )


@app.post("/api/translate_srt")
async def api_translate_srt(req: TranslateSRTRequest) -> dict:
    src = Path(req.srt_path).expanduser()
    if not src.is_file():
        raise HTTPException(status_code=404, detail=f"未找到字幕文件: {src}")
    out_dir = Path(req.out_dir).expanduser().resolve() if req.out_dir else src.parent
    glossary = _effective_glossary(req.glossary)
    eff_persona = req.persona or "subtitle"
    eff_custom_persona = req.custom_persona_prompt if req.custom_persona_prompt is not None else _runtime_custom_persona_prompt
    eff_base = req.api_base_url or _runtime_byok_base_url
    eff_model = req.api_model or _runtime_byok_model
    eff_key = req.api_key if req.api_key is not None else _runtime_byok_api_key
    outs = await anyio.to_thread.run_sync(
        translate_subtitle_file,
        src,
        out_dir,
        req.target_lang,
        req.engine,
        req.model,
        req.mode,
        glossary or None,
        eff_persona,
        eff_custom_persona,
        eff_base,
        eff_key,
        eff_model,
        req.export_srt,
        req.export_ass,
    )
    return {
        "output_path": str(outs[0]),
        "filename": outs[0].name,
        "outputs": [str(p) for p in outs],
    }


# ---------------------------------------------------------------------------
# Video & Audio Subtitle Endpoints (whisper.cpp + CoreML + Metal)
# ---------------------------------------------------------------------------

def _run_subtitle_worker(
    job_id: str,
    file_paths: List[Path],
    outputs_dir: Path,
    transcribe_dir: Path,
    model_name: str,
    language: str,
    formats: List[str],
    prompt: Optional[str],
    translate_enabled: bool = False,
    translate_target_lang: str = "zh-Hans",
    translate_engine: str = "google",
    translate_model: str = DEFAULT_TRANSLATION_MODEL,
    translate_mode: str = "none",
    translate_persona: str = "subtitle",
) -> None:
    job_t0 = time.perf_counter()
    try:
        with _subtitle_lock:
            _subtitle_jobs[job_id]["status"] = "running"
            _subtitle_jobs[job_id]["stage"] = "准备中"

        all_written: List[Path] = []
        preview_chunks: List[str] = []
        total = len(file_paths)

        for idx, media_path in enumerate(file_paths):
            with _subtitle_lock:
                if _subtitle_jobs[job_id].get("cancel_requested"):
                    _subtitle_jobs[job_id]["status"] = "cancelled"
                    _subtitle_jobs[job_id]["stage"] = "已停止"
                    return
                _subtitle_jobs[job_id]["current_file"] = media_path.name
                _subtitle_jobs[job_id]["items"][idx]["status"] = "running"
                _subtitle_jobs[job_id]["items"][idx]["percent"] = 0

            def _is_cancelled() -> bool:
                with _subtitle_lock:
                    return bool(_subtitle_jobs[job_id].get("cancel_requested"))

            def _on_progress(file_pct: int, stage_label: str) -> None:
                elapsed = time.perf_counter() - job_t0
                overall_frac = (idx + file_pct / 100.0) / max(1, total)
                overall_pct = min(98, max(1, int(round(overall_frac * 96))))
                eta_sec: Optional[float] = None
                if overall_frac > 0.04:
                    eta_sec = max(0.0, round(elapsed * (1.0 - overall_frac) / overall_frac, 1))
                with _subtitle_lock:
                    j = _subtitle_jobs[job_id]
                    j["current_file"] = media_path.name
                    j["stage"] = stage_label
                    j["overall_percent"] = overall_pct
                    j["elapsed_sec"] = round(elapsed, 2)
                    j["eta_sec"] = eta_sec
                    j["items"][idx]["percent"] = file_pct

            try:
                is_sub_input = media_path.suffix.lower() in SUPPORTED_SUBTITLE_INPUT_EXTS
                eff_mode = (translate_mode or ("bilingual" if translate_enabled else "none")).strip().lower()
                if is_sub_input and eff_mode == "none":
                    eff_mode = "bilingual"

                if is_sub_input:
                    _on_progress(15, f"直接翻译字幕 -> {translate_target_lang}")
                    written = translate_subtitle_file(
                        media_path,
                        out_dir=outputs_dir,
                        target_lang=translate_target_lang,
                        engine=translate_engine,
                        model_id=translate_model,
                        mode=eff_mode,
                        glossary=_effective_glossary(prompt) or None,
                        persona=translate_persona or "subtitle",
                        custom_persona_prompt=_runtime_custom_persona_prompt,
                        api_base_url=_runtime_byok_base_url,
                        api_key=_runtime_byok_api_key,
                        api_model=_runtime_byok_model,
                        export_srt=("srt" in formats or "ass" not in formats),
                        export_ass=("ass" in formats),
                    )
                    res = {
                        "outputs": written,
                        "elapsed_sec": round(time.perf_counter() - job_t0, 2),
                        "preview_text": written[0].read_text(encoding="utf-8", errors="replace")[:12000] if written else "",
                    }
                else:
                    res = run_subtitle_single_file(
                        media_path=media_path,
                        out_dir=outputs_dir,
                        transcribe_dir=transcribe_dir,
                        model_name=model_name,
                        language=language,
                        formats=formats,
                        prompt=prompt,
                        cpu_only=(_runtime_compute_device == "cpu"),
                        progress_cb=_on_progress,
                        cancel_check=_is_cancelled,
                    )
                    if res is None:
                        with _subtitle_lock:
                            _subtitle_jobs[job_id]["status"] = "cancelled"
                            _subtitle_jobs[job_id]["stage"] = "已停止"
                        return

                    written = list(res["outputs"])
                    srt_src = res.get("internal_srt") or next((p for p in written if p.suffix.lower() == ".srt"), None)
                    if eff_mode != "none" and srt_src is not None:
                        with _subtitle_lock:
                            _subtitle_jobs[job_id]["stage"] = f"正在翻译字幕 -> {translate_target_lang}…"
                        tr_outs = translate_subtitle_file(
                            srt_src,
                            out_dir=outputs_dir,
                            target_lang=translate_target_lang,
                            engine=translate_engine,
                            model_id=translate_model,
                            mode=eff_mode,
                            glossary=_effective_glossary(prompt) or None,
                            persona=translate_persona or "subtitle",
                            custom_persona_prompt=_runtime_custom_persona_prompt,
                            api_base_url=_runtime_byok_base_url,
                            api_key=_runtime_byok_api_key,
                            api_model=_runtime_byok_model,
                            export_srt=("srt" in formats or "ass" not in formats),
                            export_ass=("ass" in formats),
                        )
                        written.extend(tr_outs)
                        if "srt" not in formats and srt_src.is_file():
                            srt_src.unlink(missing_ok=True)
                        if tr_outs:
                            try:
                                res["preview_text"] = tr_outs[0].read_text(encoding="utf-8", errors="replace")[:12000]
                            except Exception:
                                pass
                    elif "srt" not in formats and srt_src is not None and srt_src.is_file():
                        srt_src.unlink(missing_ok=True)
                all_written.extend(written)
                if res.get("preview_text") and len(preview_chunks) < 2:
                    preview_chunks.append(f"## {media_path.name}\n\n{res['preview_text']}")

                outputs_meta = [
                    {"name": p.name, "path": str(p), "rel_path": p.name}
                    for p in written
                ]
                with _subtitle_lock:
                    item = _subtitle_jobs[job_id]["items"][idx]
                    item["status"] = "done"
                    item["percent"] = 100
                    item["elapsed_sec"] = res["elapsed_sec"]
                    item["outputs"] = outputs_meta
                    _subtitle_jobs[job_id]["completed"] = idx + 1
                    _subtitle_jobs[job_id]["elapsed_sec"] = round(time.perf_counter() - job_t0, 2)
                    _subtitle_jobs[job_id]["preview_text"] = "\n\n---\n\n".join(preview_chunks)
            except Exception as exc:
                with _subtitle_lock:
                    item = _subtitle_jobs[job_id]["items"][idx]
                    item["status"] = "error"
                    item["error"] = str(exc)
                    _subtitle_jobs[job_id]["completed"] = idx + 1

        zip_path: Optional[Path] = None
        if all_written:
            with _subtitle_lock:
                _subtitle_jobs[job_id]["stage"] = "正在打包 ZIP…"
            zip_path = outputs_dir / f"LocalOCR_Subtitles_{job_id[:8]}.zip"
            with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
                for out_p in all_written:
                    if out_p.is_file():
                        zf.write(out_p, arcname=out_p.name)

        with _subtitle_lock:
            if _subtitle_jobs[job_id].get("cancel_requested"):
                _subtitle_jobs[job_id]["status"] = "cancelled"
                _subtitle_jobs[job_id]["stage"] = "已停止"
            else:
                _subtitle_jobs[job_id]["status"] = "completed"
                _subtitle_jobs[job_id]["stage"] = "已完成"
                _subtitle_jobs[job_id]["current_file"] = ""
                _subtitle_jobs[job_id]["overall_percent"] = 100
                _subtitle_jobs[job_id]["eta_sec"] = 0.0
                _subtitle_jobs[job_id]["elapsed_sec"] = round(time.perf_counter() - job_t0, 2)
                if zip_path and zip_path.is_file():
                    _subtitle_jobs[job_id]["zip_path"] = str(zip_path)
                    _subtitle_jobs[job_id]["zip_ready"] = True
    except Exception as exc:
        with _subtitle_lock:
            _subtitle_jobs[job_id]["status"] = "error"
            _subtitle_jobs[job_id]["stage"] = "失败"
            _subtitle_jobs[job_id]["error"] = str(exc)


@app.get("/api/subtitles/models")
def list_subtitle_models() -> dict:
    whisper_bin = find_whisper_cli(_runtime_transcribe_dir)
    default_prompt = _runtime_subtitle_prompt or ""
    return {
        "transcribe_dir": str(_runtime_transcribe_dir),
        "whisper_available": whisper_bin is not None,
        "ffmpeg_available": find_ffmpeg("ffmpeg") is not None,
        "default_prompt": default_prompt,
        "byok_configured": bool(_runtime_byok_api_key.strip()),
        "models": scan_whisper_models(_runtime_transcribe_dir),
    }


@app.post("/api/subtitles/upload")
async def start_subtitle_upload(
    files: List[UploadFile] = File(...),
    language: str = Query("zh"),
    model: str = Query(DEFAULT_WHISPER_MODEL),
    formats: str = Query("srt"),
    prompt: Optional[str] = Query(None),
    save_dir: Optional[str] = Query(None),
    translate_enabled: bool = Query(False),
    translate_target_lang: str = Query("zh-Hans"),
    translate_engine: str = Query("google"),
    translate_model: str = Query(DEFAULT_TRANSLATION_MODEL),
    translate_mode: str = Query("none"),
    translate_persona: str = Query("subtitle"),
) -> dict:
    if not files:
        raise HTTPException(status_code=400, detail="请至少上传一个视频或音频文件")

    job_id = uuid.uuid4().hex
    root_dir = Path(save_dir).expanduser().resolve() if save_dir else _runtime_web_save_dir
    stamp = time.strftime("%Y%m%d_%H%M%S")
    job_dir = root_dir / f"subtitles_{stamp}_{job_id[:6]}"
    uploads_dir = job_dir / "inputs"
    outputs_dir = job_dir / "outputs"
    uploads_dir.mkdir(parents=True, exist_ok=True)
    outputs_dir.mkdir(parents=True, exist_ok=True)

    saved_paths: List[Path] = []
    for up in files:
        raw_name = Path(up.filename or f"media_{len(saved_paths)+1}.mp4").name
        dest = uploads_dir / raw_name
        if dest.exists():
            dest = uploads_dir / f"{dest.stem}_{len(saved_paths)+1}{dest.suffix}"
        total_bytes = 0
        with dest.open("wb") as out_fh:
            while True:
                chunk = await up.read(1024 * 1024)
                if not chunk:
                    break
                out_fh.write(chunk)
                total_bytes += len(chunk)
        if total_bytes == 0:
            dest.unlink(missing_ok=True)
            continue
        saved_paths.append(dest)

    if not saved_paths:
        raise HTTPException(status_code=400, detail="上传媒体文件均为空")

    fmt_list = sanitize_subtitle_formats(formats.split(","))
    eff_prompt = prompt if prompt is not None else (_runtime_subtitle_prompt or "")
    items = [
        {
            "name": f.name,
            "source_path": str(f),
            "status": "queued",
            "percent": 0,
            "elapsed_sec": 0.0,
            "duration_sec": probe_duration_sec(f),
            "outputs": [],
            "error": None,
        }
        for f in saved_paths
    ]
    with _subtitle_lock:
        _subtitle_jobs[job_id] = {
            "job_id": job_id,
            "status": "queued",
            "stage": "排队中",
            "stage_id": "batchIngest",
            "seq": 0,
            "total": len(saved_paths),
            "completed": 0,
            "current_file": saved_paths[0].name,
            "overall_percent": 0,
            "elapsed_sec": 0.0,
            "eta_sec": None,
            "output_dir": str(outputs_dir),
            "items": items,
            "preview_text": "",
            "zip_ready": False,
            "cancel_requested": False,
        }

    t = threading.Thread(
        target=_run_subtitle_worker,
        args=(
            job_id,
            saved_paths,
            outputs_dir,
            _runtime_transcribe_dir,
            model,
            language,
            fmt_list,
            eff_prompt,
            translate_enabled,
            translate_target_lang,
            translate_engine,
            translate_model,
            translate_mode if translate_mode != "none" else ("bilingual" if translate_enabled else "none"),
            translate_persona,
        ),
        daemon=True,
    )
    t.start()
    return {"job_id": job_id, "total": len(saved_paths), "output_dir": str(outputs_dir)}


@app.get("/api/subtitles/{job_id}")
def get_subtitle_status(job_id: str) -> dict:
    with _subtitle_lock:
        job = _subtitle_jobs.get(job_id)
        if not job:
            raise HTTPException(status_code=404, detail="未找到字幕任务")
        return json.loads(json.dumps(job, ensure_ascii=False))


@app.post("/api/subtitles/{job_id}/cancel")
def cancel_subtitle_job(job_id: str) -> dict:
    with _subtitle_lock:
        job = _subtitle_jobs.get(job_id)
        if not job:
            raise HTTPException(status_code=404, detail="未找到字幕任务")
        job["cancel_requested"] = True
    return {"status": "cancelling", "job_id": job_id}


@app.get("/api/subtitles/{job_id}/download")
def download_subtitle_result(job_id: str, file: Optional[str] = Query(None)):
    with _subtitle_lock:
        job = _subtitle_jobs.get(job_id)
        if not job:
            raise HTTPException(status_code=404, detail="未找到字幕任务")
        zip_path_str = job.get("zip_path")
        output_dir_str = job.get("output_dir")

    if file:
        base_out = Path(output_dir_str).resolve()
        candidate = (base_out / file).resolve()
        if not candidate.is_relative_to(base_out) or not candidate.is_file():
            raise HTTPException(status_code=404, detail="文件不存在")
        return FileResponse(path=str(candidate), filename=candidate.name)

    if not zip_path_str or not Path(zip_path_str).is_file():
        raise HTTPException(status_code=404, detail="打包文件尚未就绪")
    zip_path = Path(zip_path_str)
    return FileResponse(path=str(zip_path), filename=zip_path.name, media_type="application/zip")


# ---------------------------------------------------------------------------
# Layer 3 Document Parsing Frameworks (app-only, not exposed on LAN)
# ---------------------------------------------------------------------------


@app.get("/api/doc/frameworks")
def get_doc_frameworks() -> dict:
    return probe_doc_frameworks()


@app.post("/api/doc/parse_local")
async def parse_doc_local(
    file_path: str = Query(...),
    framework: str = Query("markitdown", pattern="^(markitdown|docling)$"),
) -> dict:
    try:
        return await anyio.to_thread.run_sync(parse_document_to_markdown, file_path, framework)
    except FileNotFoundError as exc:
        raise HTTPException(status_code=404, detail=str(exc))
    except ImportError as exc:
        raise HTTPException(status_code=503, detail=str(exc))
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
