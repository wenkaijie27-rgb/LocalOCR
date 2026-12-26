#!/usr/bin/env python3
"""Unified AI translation hub supporting Google, Microsoft Edge, Local MLX-LM, BYOK OpenAI-compat,
Personas, Glossaries, Sliding-Window Subtitle Context, ASS Dual-Style export, and SQLite TM Cache."""

from __future__ import annotations

import gc
import hashlib
import os
import re
import sqlite3
import sys
import threading
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple
import importlib.util
import urllib.request
from urllib.parse import urlparse

import httpx

from mlx_memory import BUDGET as _MEMORY_BUDGET
from mlx_memory import weight_bytes
from lexicon import (
    hymt_target_name,
    missing_terms,
    parse_lexicon,
    presubstitute,
    render_hymt_terms,
    render_llm_glossary,
)

BASE_DIR = Path(__file__).resolve().parent  # used by _resolve_local_hf_snapshot (was undefined → NameError)

DEFAULT_TRANSLATION_MODEL = "mlx-community/HY-MT1.5-1.8B-4bit"
DEFAULT_BYOK_BASE_URL = "https://api.deepseek.com/v1"
DEFAULT_BYOK_MODEL = "deepseek-chat"

_LANG_NAMES = {
    "zh-hans": "Simplified Chinese",
    "zh-cn": "Simplified Chinese",
    "zh": "Simplified Chinese",
    "zh-hant": "Traditional Chinese",
    "zh-tw": "Traditional Chinese",
    "en": "English",
    "en-us": "English",
    "ja": "Japanese",
    "ko": "Korean",
    "fr": "French",
    "de": "German",
    "es": "Spanish",
}

_GOOGLE_CODES = {
    "zh-hans": "zh-CN",
    "zh-cn": "zh-CN",
    "zh": "zh-CN",
    "zh-hant": "zh-TW",
    "zh-tw": "zh-TW",
    "en": "en",
    "en-us": "en",
    "ja": "ja",
    "ko": "ko",
    "fr": "fr",
    "de": "de",
    "es": "es",
}

_MS_CODES = {
    "zh-hans": "zh-Hans",
    "zh-cn": "zh-Hans",
    "zh": "zh-Hans",
    "zh-hant": "zh-Hant",
    "zh-tw": "zh-Hant",
    "en": "en",
    "en-us": "en",
    "ja": "ja",
    "ko": "ko",
    "fr": "fr",
    "de": "de",
    "es": "es",
}

PERSONA_PROMPTS = {
    "general": "You are a professional translator. Translate accurately and naturally while preserving formatting, punctuation, and line breaks.",
    "comic": "You are a senior manga/comic localization translator. Translate dialogue vividly to match speaker tone, slang, and conversational rhythm, and localize sound effects (SFX) or cultural idioms naturally instead of literal stiffness.",
    "academic": "You are a bilingual academic researcher. Translate scholarly papers with rigorous, formal terminology, keeping LaTeX math, citations, variables, and structural markers intact.",
    "subtitle": "You are a film and video subtitle translator. Deliver concise, spoken, natural lines that fit on-screen reading pace, keeping pronouns and tone coherent across dialogue context.",
    "technical": "You are a senior software engineer translating technical documentation. Keep code identifiers, CLI flags, API symbols, URLs, and Markdown code blocks untouched.",
}

_mt_cache: dict[tuple[str, str], tuple] = {}
_mt_lock = threading.Lock()
_runtime_compute_device = "cpu" if os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto").strip().lower() == "cpu" else "auto"
_ms_token_lock = threading.Lock()
_ms_token_cache: tuple[Optional[str], float] = (None, 0.0)

_BROWSER_UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


def _detect_system_proxy() -> Optional[str]:
    """Return an explicit env proxy or macOS system proxy (normalizing socks:// to socks5://)."""
    for env_key in ("HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy"):
        raw = os.environ.get(env_key, "").strip()
        if raw:
            return raw.replace("socks://", "socks5://", 1) if raw.startswith("socks://") else raw
    try:
        proxies = urllib.request.getproxies()
    except Exception:
        proxies = {}
    candidate = (proxies.get("https") or proxies.get("all") or proxies.get("http") or "").strip()
    if not candidate:
        return None
    if candidate.startswith("socks://"):
        candidate = "socks5://" + candidate[len("socks://"):]
    if candidate.startswith("socks") and importlib.util.find_spec("socksio") is None:
        return None
    return candidate


def _build_http_client(proxy: Optional[str]) -> httpx.Client:
    kwargs: Dict[str, Any] = {
        "timeout": 25.0,
        "follow_redirects": True,
        "limits": httpx.Limits(max_connections=16, max_keepalive_connections=10),
        "headers": {
            "User-Agent": _BROWSER_UA,
            "Accept": "application/json, text/plain, */*",
        },
        "trust_env": False,
    }
    if proxy:
        kwargs["proxy"] = proxy
    return httpx.Client(**kwargs)


_http_client_lock = threading.Lock()
_http_client_proxy: Optional[str] = _detect_system_proxy()
_http_client = _build_http_client(_http_client_proxy)


def _get_http_client(force_refresh: bool = False) -> httpx.Client:
    global _http_client, _http_client_proxy
    detected = _detect_system_proxy()
    with _http_client_lock:
        if force_refresh or detected != _http_client_proxy:
            old = _http_client
            _http_client_proxy = detected
            _http_client = _build_http_client(detected)
            try:
                old.close()
            except Exception:
                pass
        return _http_client

_MAX_CACHE_ENTRIES = 4096
_tr_cache_lock = threading.Lock()
_tr_cache: OrderedDict[str, str] = OrderedDict()

_MARKER_RE = re.compile(r"⟦\s*(\d+)\s*⟧")
_TM_DB_MAX_ROWS = 50000


def _default_tm_db_path() -> Path:
    return Path.home() / "Library" / "Application Support" / "LocalOCR" / "translation_memory.sqlite3"


class _SQLiteTMStore:
    def __init__(self, db_path: Optional[Path] = None) -> None:
        self._db_path = db_path or _default_tm_db_path()
        self._lock = threading.Lock()
        self._conn: Optional[sqlite3.Connection] = None

    def _ensure_conn(self) -> sqlite3.Connection:
        if self._conn is not None:
            return self._conn
        self._db_path.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(self._db_path), check_same_thread=False)
        conn.execute("PRAGMA journal_mode=WAL;")
        conn.execute("PRAGMA synchronous=NORMAL;")
        conn.execute(
            "CREATE TABLE IF NOT EXISTS tm_cache ("
            "k TEXT PRIMARY KEY, "
            "v TEXT NOT NULL, "
            "updated_at INTEGER NOT NULL"
            ")"
        )
        conn.execute("CREATE INDEX IF NOT EXISTS idx_tm_updated ON tm_cache(updated_at)")
        conn.commit()
        self._conn = conn
        return conn

    def get(self, key: str) -> Optional[str]:
        with self._lock:
            try:
                conn = self._ensure_conn()
                row = conn.execute("SELECT v FROM tm_cache WHERE k = ?", (key,)).fetchone()
                return row[0] if row else None
            except Exception:
                return None

    def put(self, key: str, value: str) -> None:
        if not value:
            return
        with self._lock:
            try:
                conn = self._ensure_conn()
                now = int(time.time())
                conn.execute(
                    "INSERT INTO tm_cache(k, v, updated_at) VALUES(?, ?, ?) "
                    "ON CONFLICT(k) DO UPDATE SET v = excluded.v, updated_at = excluded.updated_at",
                    (key, value, now),
                )
                cnt_row = conn.execute("SELECT COUNT(*) FROM tm_cache").fetchone()
                if cnt_row and cnt_row[0] > _TM_DB_MAX_ROWS:
                    excess = cnt_row[0] - _TM_DB_MAX_ROWS + 500
                    conn.execute(
                        "DELETE FROM tm_cache WHERE k IN ("
                        "SELECT k FROM tm_cache ORDER BY updated_at ASC LIMIT ?"
                        ")",
                        (excess,),
                    )
                conn.commit()
            except Exception:
                pass

    def stats(self) -> dict:
        with self._lock:
            try:
                conn = self._ensure_conn()
                cnt_row = conn.execute("SELECT COUNT(*) FROM tm_cache").fetchone()
                count = int(cnt_row[0]) if cnt_row else 0
                size_bytes = self._db_path.stat().st_size if self._db_path.is_file() else 0
                return {
                    "entries": count,
                    "size_kb": round(size_bytes / 1024.0, 1),
                    "path": str(self._db_path),
                }
            except Exception:
                return {"entries": 0, "size_kb": 0.0, "path": str(self._db_path)}

    def clear(self) -> int:
        with self._lock:
            try:
                conn = self._ensure_conn()
                cnt_row = conn.execute("SELECT COUNT(*) FROM tm_cache").fetchone()
                count = int(cnt_row[0]) if cnt_row else 0
                conn.execute("DELETE FROM tm_cache")
                conn.commit()
                return count
            except Exception:
                return 0


_tm_store = _SQLiteTMStore()


def get_tm_stats() -> dict:
    return _tm_store.stats()


def clear_tm_cache() -> int:
    with _tr_cache_lock:
        _tr_cache.clear()
    return _tm_store.clear()


def _safe_output_path(target_dir: Path, stem: str, suffix: str, max_filename_bytes: int = 240) -> Path:
    raw_name = f"{stem}{suffix}"
    if len(raw_name.encode("utf-8")) <= max_filename_bytes:
        return target_dir / raw_name
    digest = hashlib.sha1(stem.encode("utf-8", errors="ignore")).hexdigest()[:6]
    tail = f"_{digest}{suffix}"
    budget = max(16, max_filename_bytes - len(tail.encode("utf-8")))
    truncated = stem.encode("utf-8")[:budget].decode("utf-8", errors="ignore").rstrip(" ._-") or "output"
    return target_dir / f"{truncated}{tail}"


def _build_cache_key(
    engine: str,
    model_tag: str,
    target_lang: str,
    source_lang: str,
    persona: str,
    glossary: Optional[str],
    text: str,
) -> str:
    g_hash = hashlib.sha1((glossary or "").encode("utf-8", errors="ignore")).hexdigest()[:8] if glossary else ""
    payload = f"v2|{engine}|{model_tag}|{target_lang}|{source_lang}|{persona}|{g_hash}|{text}"
    return hashlib.sha256(payload.encode("utf-8", errors="ignore")).hexdigest()


def _cache_get(key: str, use_tm: bool = True) -> Optional[str]:
    with _tr_cache_lock:
        val = _tr_cache.get(key)
        if val is not None:
            _tr_cache.move_to_end(key)
            return val
    if use_tm:
        disk_val = _tm_store.get(key)
        if disk_val is not None:
            with _tr_cache_lock:
                _tr_cache[key] = disk_val
                _tr_cache.move_to_end(key)
                while len(_tr_cache) > _MAX_CACHE_ENTRIES:
                    _tr_cache.popitem(last=False)
            return disk_val
    return None


def _cache_put(key: str, value: str, use_tm: bool = True) -> None:
    if not value:
        return
    with _tr_cache_lock:
        _tr_cache[key] = value
        _tr_cache.move_to_end(key)
        while len(_tr_cache) > _MAX_CACHE_ENTRIES:
            _tr_cache.popitem(last=False)
    if use_tm:
        _tm_store.put(key, value)


def unload_translation_models() -> None:
    """Release cached MLX translation models and Metal memory."""
    with _mt_lock:
        _mt_cache.clear()
        _MEMORY_BUDGET.unregister_prefix("mt:")
        _MEMORY_BUDGET.unregister_prefix("mt-draft:")
        _draft_models.clear()
        _prefix_cache.reset()
        gc.collect()
        if "mlx.core" in sys.modules:
            sys.modules["mlx.core"].clear_cache()


def set_translation_compute_device(device: str) -> str:
    """Switch MLX translation device ('auto' or 'cpu') and clear cached weights if changed."""
    global _runtime_compute_device
    eff = "cpu" if str(device).strip().lower() == "cpu" else "auto"
    os.environ["LOCALOCR_COMPUTE_DEVICE"] = eff
    if eff != _runtime_compute_device:
        _runtime_compute_device = eff
        unload_translation_models()
    return eff


def _google_code(lang: str) -> str:
    low = (lang or "zh-Hans").strip().lower()
    if low == "auto":
        return "auto"
    return _GOOGLE_CODES.get(low, lang)


def _ms_code(lang: str) -> str:
    low = (lang or "zh-Hans").strip().lower()
    return _MS_CODES.get(low, lang)


def _display_lang_name(lang: str) -> str:
    low = (lang or "zh-Hans").strip().lower()
    return _LANG_NAMES.get(low, lang)


def _resolve_persona_prompt(persona: str = "general", custom_persona_prompt: Optional[str] = None) -> str:
    p = (persona or "general").strip().lower()
    if p == "custom" and custom_persona_prompt and custom_persona_prompt.strip():
        return custom_persona_prompt.strip()[:1200]
    return PERSONA_PROMPTS.get(p, PERSONA_PROMPTS["general"])


def _chunk_text(text: str, max_chars: int = 3500) -> List[str]:
    if len(text) <= max_chars:
        return [text]
    chunks: List[str] = []
    cur: List[str] = []
    cur_len = 0
    for para in text.splitlines(keepends=True):
        if cur_len + len(para) > max_chars and cur:
            chunks.append("".join(cur))
            cur = []
            cur_len = 0
        if len(para) > max_chars:
            for i in range(0, len(para), max_chars):
                chunks.append(para[i : i + max_chars])
        else:
            cur.append(para)
            cur_len += len(para)
    if cur:
        chunks.append("".join(cur))
    return chunks or [text]


def _parse_google_single_payload(payload: Any) -> Optional[str]:
    if not isinstance(payload, list) or not payload or not isinstance(payload[0], list):
        return None
    parts = [seg[0] for seg in payload[0] if isinstance(seg, list) and seg and isinstance(seg[0], str)]
    joined = "".join(parts)
    return joined if joined else None


def _parse_google_clients5_payload(payload: Any) -> Optional[str]:
    if isinstance(payload, str) and payload:
        return payload
    if isinstance(payload, list) and payload:
        first = payload[0]
        if isinstance(first, list) and first and isinstance(first[0], str) and first[0]:
            return first[0]
        if isinstance(first, str) and first:
            return first
    return None


def _translate_google_chunk(text: str, target_lang: str, source_lang: str) -> str:
    tl = _google_code(target_lang)
    sl = "auto" if not source_lang or source_lang == "auto" else _google_code(source_lang)
    endpoints = [
        ("googleapis-gtx", "https://translate.googleapis.com/translate_a/single", {"client": "gtx", "sl": sl, "tl": tl, "dt": "t"}, False),
        ("clients5-chrome-ex", "https://clients5.google.com/translate_a/t", {"client": "dict-chrome-ex", "sl": sl, "tl": tl}, True),
        ("googleapis-gtx-retry", "https://translate.googleapis.com/translate_a/single", {"client": "gtx", "sl": sl, "tl": tl, "dt": "t"}, False),
    ]
    headers = {
        "User-Agent": _BROWSER_UA,
        "Content-Type": "application/x-www-form-urlencoded;charset=UTF-8",
        "Accept": "application/json, text/plain, */*",
    }
    last_detail = "unknown error"
    refreshed_on_transport = False
    for attempt, (label, url, params, is_clients5) in enumerate(endpoints):
        if attempt == 1:
            time.sleep(0.35)
        elif attempt >= 2:
            time.sleep(0.80)
        try:
            client = _get_http_client()
            resp = client.post(url, params=params, data={"q": text}, headers=headers)
            if resp.status_code < 200 or resp.status_code >= 300:
                last_detail = f"{label}: HTTP {resp.status_code}"
                continue
            payload = resp.json()
            parsed = _parse_google_clients5_payload(payload) if is_clients5 else _parse_google_single_payload(payload)
            if parsed is not None:
                return parsed
            last_detail = f"{label}: empty or unparseable response"
        except httpx.TransportError as exc:
            last_detail = f"{label}: {exc}"
            if not refreshed_on_transport:
                refreshed_on_transport = True
                _get_http_client(force_refresh=True)
        except Exception as exc:
            last_detail = f"{label}: {exc}"
    raise RuntimeError(f"Google 翻译失败（{last_detail}）")


def translate_google(text: str, target_lang: str = "zh-Hans", source_lang: str = "auto") -> str:
    if not text.strip():
        return text
    chunks = _chunk_text(text, max_chars=2400)
    if len(chunks) == 1:
        return _translate_google_chunk(chunks[0], target_lang, source_lang)
    results = [""] * len(chunks)
    with ThreadPoolExecutor(max_workers=min(2, len(chunks))) as pool:
        future_map = {
            pool.submit(_translate_google_chunk, chunk, target_lang, source_lang): idx
            for idx, chunk in enumerate(chunks)
        }
        for fut in as_completed(future_map):
            results[future_map[fut]] = fut.result()
    return "".join(results)


def _get_edge_ms_token(force_refresh: bool = False) -> str:
    global _ms_token_cache
    with _ms_token_lock:
        token, expires_at = _ms_token_cache
        if not force_refresh and token and time.time() < expires_at:
            return token
        resp = _get_http_client().get(
            "https://edge.microsoft.com/translate/auth",
            headers={"User-Agent": _BROWSER_UA},
        )
        resp.raise_for_status()
        tok = resp.text.strip()
        if len(tok) < 20:
            raise RuntimeError("Invalid Microsoft Edge translator token")
        _ms_token_cache = (tok, time.time() + 420)
        return tok


def _translate_microsoft_slice(
    batch: List[str],
    to_code: str,
    from_code: Optional[str],
) -> List[str]:
    params = {"api-version": "3.0", "to": to_code}
    if from_code:
        params["from"] = from_code
    body = [{"Text": t} for t in batch]

    for attempt in range(2):
        token = _get_edge_ms_token(force_refresh=(attempt > 0))
        headers = {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0",
        }
        resp = _get_http_client().post(
            "https://api-edge.cognitive.microsofttranslator.com/translate",
            params=params,
            headers=headers,
            json=body,
        )
        if resp.status_code == 401 and attempt == 0:
            continue
        resp.raise_for_status()
        arr = resp.json()
        out: List[str] = []
        for item, orig in zip(arr, batch):
            tr_list = item.get("translations") or []
            out.append(tr_list[0].get("text", orig) if tr_list else orig)
        return out
    raise RuntimeError("Microsoft translation unauthorized")


def translate_microsoft_batch(
    texts: List[str],
    target_lang: str = "zh-Hans",
    source_lang: str = "auto",
    progress_cb: Optional[Callable[[int, int], None]] = None,
    cancel_check: Optional[Callable[[], bool]] = None,
) -> List[str]:
    if not texts:
        return []
    to_code = _ms_code(target_lang)
    from_code = _ms_code(source_lang) if (source_lang and source_lang != "auto") else None

    slices: List[Tuple[int, List[str]]] = [
        (i, texts[i : i + 35])
        for i in range(0, len(texts), 35)
    ]
    results = list(texts)
    done = 0
    total = len(texts)

    if len(slices) == 1:
        res = _translate_microsoft_slice(slices[0][1], to_code, from_code)
        if progress_cb:
            progress_cb(total, total)
        return res

    with ThreadPoolExecutor(max_workers=min(4, len(slices))) as pool:
        fut_map = {
            pool.submit(_translate_microsoft_slice, slc, to_code, from_code): (start, len(slc))
            for start, slc in slices
        }
        for fut in as_completed(fut_map):
            if cancel_check and cancel_check():
                raise RuntimeError("任务已停止")
            start, count = fut_map[fut]
            translated_slice = fut.result()
            results[start : start + count] = translated_slice
            done += count
            if progress_cb:
                progress_cb(done, total)
    return results


def _resolve_local_hf_snapshot(repo_or_path: str) -> str:
    raw = (repo_or_path or "").strip()
    if not raw:
        return raw
    direct = Path(raw).expanduser()
    if direct.is_dir():
        return str(direct)
    if "/" not in raw:
        return raw

    hf_home = Path(os.environ.get("HF_HOME", str(BASE_DIR / "models"))).expanduser()
    cache_dir = hf_home / "hub" / ("models--" + raw.replace("/", "--"))
    if not cache_dir.is_dir():
        return raw

    snapshots_dir = cache_dir / "snapshots"
    candidates: List[Path] = []
    ref_main = cache_dir / "refs" / "main"
    if ref_main.is_file():
        try:
            rev = ref_main.read_text(encoding="utf-8").strip()
            if rev:
                candidates.append(snapshots_dir / rev)
        except Exception:
            pass
    if snapshots_dir.is_dir():
        try:
            dirs = [p for p in snapshots_dir.iterdir() if p.is_dir()]
            dirs.sort(key=lambda p: p.stat().st_mtime, reverse=True)
            candidates.extend(dirs)
        except Exception:
            pass

    for cand in candidates:
        if (cand / "config.json").is_file():
            has_weights = any(cand.glob("*.safetensors")) or (cand / "model.safetensors.index.json").is_file()
            if has_weights:
                return str(cand)
    return raw


class _PrefixPromptCache:
    """Reuses the KV cache of the longest shared token prefix between consecutive MLX prompts.

    Batch subtitle / comic / document translation sends many prompts that start with the same
    system prompt + persona + glossary block. Re-running prefill over that block for every segment
    is pure waste (prefill is the compute-bound phase that M-series GPUs / M5 Neural Accelerators
    accelerate, but still the dominant cost for short segments). Any failure falls back to plain
    generation. Callers must already hold `_mt_lock`.
    """

    def __init__(self) -> None:
        self.model_ref: Optional[int] = None
        self.cache: Any = None
        self.tokens: List[int] = []

    def reset(self) -> None:
        self.model_ref = None
        self.cache = None
        self.tokens = []


_prefix_cache = _PrefixPromptCache()


def _prefix_cache_enabled() -> bool:
    return os.environ.get("LOCALOCR_PREFIX_CACHE", "1").strip() != "0"


def _speculative_draft_tokens() -> int:
    try:
        return max(1, min(8, int(os.environ.get("LOCALOCR_SPECULATIVE_DRAFT_TOKENS", "3") or 3)))
    except ValueError:
        return 3


def _translation_sampling_kwargs() -> Dict[str, Any]:
    """Optional sampling & repetition-penalty kwargs from LOCALOCR_TRANSLATION_* env vars."""
    kwargs: Dict[str, Any] = {}
    try:
        temp = max(0.0, min(1.0, float(os.environ.get("LOCALOCR_TRANSLATION_TEMP", "0") or 0)))
    except ValueError:
        temp = 0.0
    try:
        top_p = max(0.5, min(1.0, float(os.environ.get("LOCALOCR_TRANSLATION_TOP_P", "1") or 1)))
    except ValueError:
        top_p = 1.0
    try:
        rep_penalty = max(1.0, min(1.5, float(os.environ.get("LOCALOCR_TRANSLATION_REP_PENALTY", "1") or 1)))
    except ValueError:
        rep_penalty = 1.0

    if temp > 0.0 or top_p < 1.0:
        try:
            from mlx_lm.sample_utils import make_sampler
            kwargs["sampler"] = make_sampler(temp=temp, top_p=top_p)
        except Exception:
            pass
    if rep_penalty > 1.0:
        try:
            from mlx_lm.sample_utils import make_logits_processors
            kwargs["logits_processors"] = make_logits_processors(repetition_penalty=rep_penalty)
        except Exception:
            pass
    return kwargs


def _encode_like_mlx_lm(tokenizer: Any, prompt: str) -> List[int]:
    bos = getattr(tokenizer, "bos_token", None)
    add_special = bos is None or not prompt.startswith(bos)
    return list(tokenizer.encode(prompt, add_special_tokens=add_special))


def _trim_cache_to(cache: List[Any], length: int) -> None:
    """Trim every layer cache (main + draft halves alike) back to `length` tokens."""
    for c in cache:
        off = getattr(c, "offset", None)
        if off is not None and off > length:
            c.trim(off - length)


def _mlx_generate_cached(model: Any, tokenizer: Any, prompt: str, max_tokens: int) -> str:
    """Drop-in for `mlx_lm.generate(model, tokenizer, prompt=..., max_tokens=..., verbose=False)`.

    When speculative decoding is enabled and a same-family draft model is loaded for `model`,
    generation goes through mlx_lm's speculative path; the reusable prefix cache then holds the
    main model's layers followed by the draft model's layers (the layout mlx_lm expects).
    """
    from mlx_lm import generate

    draft = _draft_models.get(id(model))
    extra: Dict[str, Any] = {"draft_model": draft, "num_draft_tokens": _speculative_draft_tokens()} if draft is not None else {}
    extra.update(_translation_sampling_kwargs())

    if not _prefix_cache_enabled():
        return generate(model, tokenizer, prompt=prompt, max_tokens=max_tokens, verbose=False, **extra)
    try:
        from mlx_lm import stream_generate
        from mlx_lm.models.cache import can_trim_prompt_cache, make_prompt_cache

        tokens = _encode_like_mlx_lm(tokenizer, prompt)
        pc = _prefix_cache
        ref = (id(model), id(draft) if draft is not None else None)
        if pc.model_ref != ref or pc.cache is None or not can_trim_prompt_cache(pc.cache):
            pc.reset()
            cache = make_prompt_cache(model)
            if draft is not None:
                cache = cache + make_prompt_cache(draft)
            pc.cache = cache
            pc.model_ref = ref
            if not can_trim_prompt_cache(pc.cache):
                pc.reset()
                return generate(model, tokenizer, prompt=prompt, max_tokens=max_tokens, verbose=False, **extra)

        common = 0
        for a, b in zip(pc.tokens, tokens):
            if a != b:
                break
            common += 1
        if common >= len(tokens):
            common = len(tokens) - 1  # always leave >=1 token to prefill so generation has logits
        _trim_cache_to(pc.cache, common)

        pieces: List[str] = []
        for resp in stream_generate(
            model, tokenizer, prompt=tokens[common:], max_tokens=max_tokens, prompt_cache=pc.cache, **extra
        ):
            pieces.append(resp.text)

        # Keep only the prompt in the cache; generated tokens differ per segment and are not reusable.
        _trim_cache_to(pc.cache, len(tokens))
        pc.tokens = tokens
        return "".join(pieces)
    except Exception as exc:
        print(f"[Translator] prefix cache disabled for this call: {exc}", file=sys.stderr)
        _prefix_cache.reset()
        return generate(model, tokenizer, prompt=prompt, max_tokens=max_tokens, verbose=False, **extra)


# ---- Speculative decoding (opt-in, LOCALOCR_SPECULATIVE=1) ----
# A larger Hy-MT model (e.g. 7B) is paired with its installed 1.8B sibling as the draft model.
# Both share one tokenizer, so mlx_lm can verify draft tokens in a single batched forward pass.
_draft_models: Dict[int, Any] = {}


def _speculative_enabled() -> bool:
    return os.environ.get("LOCALOCR_SPECULATIVE", "0").strip().lower() in ("1", "true", "yes")


def _draft_sibling_id(model_id: str) -> Optional[str]:
    """Return the 1.8B sibling repo/path of a larger Hy-MT model, or None when there is none."""
    raw = (model_id or "").strip()
    name = raw.rstrip("/").split("/")[-1]
    low = name.lower()
    if "hy-mt" not in low and "hunyuan-mt" not in low:
        return None
    m = re.search(r"(?<![\d.])(\d+(?:\.\d+)?)B", name, flags=re.IGNORECASE)
    if not m or float(m.group(1)) <= 2.0:
        return None
    sibling_name = name[: m.start()] + "1.8B" + name[m.end():]
    stripped = raw.rstrip("/")
    parent = stripped.rsplit("/", 1)[0] + "/" if "/" in stripped else ""
    return parent + sibling_name


def _is_locally_available(model_id: str) -> bool:
    resolved = _resolve_local_hf_snapshot(model_id)
    return Path(resolved).expanduser().is_dir()


def _attach_draft_model(model_id: str, dev: str, model: Any, tokenizer: Any) -> None:
    if not _speculative_enabled() or dev == "cpu" or id(model) in _draft_models:
        return
    sibling = _draft_sibling_id(model_id)
    if not sibling or not _is_locally_available(sibling):
        return
    try:
        from mlx_lm import load

        draft, draft_tok = load(_resolve_local_hf_snapshot(sibling))
        if getattr(draft_tok, "vocab_size", None) != getattr(tokenizer, "vocab_size", None):
            print(f"[Translator] speculative draft {sibling} skipped: tokenizer mismatch", file=sys.stderr)
            return
        _draft_models[id(model)] = draft
        model_key = id(model)

        def _evict_draft(k=model_key) -> None:
            _draft_models.pop(k, None)
            _prefix_cache.reset()

        _MEMORY_BUDGET.register(f"mt-draft:{sibling}|{dev}", weight_bytes(draft), _evict_draft)
        print(f"[Translator] speculative decoding: {model_id} drafted by {sibling}", file=sys.stderr)
    except Exception as exc:
        print(f"[Translator] speculative draft load failed: {exc}", file=sys.stderr)


def _get_mlx_mt(model_id: str):
    import mlx.core as mx
    from mlx_lm import load

    dev = "cpu" if os.environ.get("LOCALOCR_COMPUTE_DEVICE", _runtime_compute_device).strip().lower() == "cpu" else "auto"
    mx.set_default_device(mx.cpu if dev == "cpu" else mx.gpu)

    resolved = _resolve_local_hf_snapshot(model_id)
    key = (model_id, dev)
    budget_name = f"mt:{model_id}|{dev}"
    with _mt_lock:
        pair = _mt_cache.get(key)
        if pair is None:
            pair = load(resolved)
            _mt_cache[key] = pair

            def _evict(k=key, mref=id(pair[0])) -> None:
                _mt_cache.pop(k, None)
                _draft_models.pop(mref, None)
                _MEMORY_BUDGET.unregister_prefix("mt-draft:")
                _prefix_cache.reset()

            _MEMORY_BUDGET.register(budget_name, weight_bytes(pair[0]), _evict)
        else:
            _MEMORY_BUDGET.touch(budget_name)
        _attach_draft_model(model_id, dev, pair[0], pair[1])
        return pair


def _build_llm_messages(
    text: str,
    target_lang: str,
    persona: str = "general",
    custom_persona_prompt: Optional[str] = None,
    glossary: Optional[str] = None,
    batch_mode: bool = False,
    has_context_window: bool = False,
) -> Tuple[str, str]:
    tgt_name = _display_lang_name(target_lang)
    sys_prompt = _resolve_persona_prompt(persona, custom_persona_prompt)
    lines = [
        f"Translate the following content into natural, accurate {tgt_name}.",
        "Preserve all Markdown formatting, tables, LaTeX math, punctuation structure, and line breaks.",
        "Output ONLY the translation with zero explanations, no notes, and no surrounding quotes.",
    ]
    if batch_mode:
        lines.append("Output one line per target item keeping the exact [N] numbered marker prefix 1-to-1.")
    if has_context_window:
        lines.append("Use [PREV_CONTEXT] and [NEXT_CONTEXT] strictly as read-only plot/dialogue reference; do NOT translate or output lines from context blocks.")
    # Domain lexicon stage A: only the terms this text actually mentions (per-segment retrieval).
    lex = parse_lexicon(glossary)
    if lex is not None:
        block = render_llm_glossary(lex.match(text), target_lang)
        if block:
            lines.append(block)
    lines.append("")
    lines.append(text)
    return sys_prompt, "\n".join(lines)


def _strip_think_tags(raw: str) -> str:
    return re.sub(r"<think>.*?</think>", "", raw, flags=re.DOTALL).strip()


def _is_specialist_mt_model(model_id: Optional[str]) -> bool:
    low = (model_id or "").lower()
    return any(tok in low for tok in ("hy-mt", "hy_mt", "hunyuan", "translategemma"))


def _is_prompt_leakage(src: str, out: str) -> bool:
    clean_out = (out or "").strip()
    if not clean_out:
        return True
    src_low = src.lower()
    out_low = clean_out.lower()
    leak_markers = (
        "preferred terminology",
        "without any explanations",
        "preserve all markdown",
        "latex math",
        "请保留所有",
        "输出结果仅为",
        "不要额外解释",
        "推荐使用的术语",
        "terminology for this text",
        "参考下面的翻译",
    )
    for marker in leak_markers:
        if marker in out_low and marker not in src_low:
            return True
    if len(src.strip()) < 120 and len(clean_out) > max(96, len(src.strip()) * 5):
        return True
    return False


def _build_specialist_mt_prompt(text: str, target_lang: str, glossary: Optional[str] = None) -> str:
    """Official single-turn prompts for HY-MT / TranslateGemma (no system prompt).

    When the segment mentions lexicon terms, the official terminology-intervention template is used:
    "参考下面的翻译：\n{src} 翻译成 {tgt}\n\n将以下文本翻译为{lang}，注意只需要输出翻译后的结果，不要额外解释：\n{text}"
    with at most 12 hit terms of this segment.
    """
    lex = parse_lexicon(glossary)
    terms_block = render_hymt_terms(lex.match(text), target_lang) if lex is not None else ""
    if terms_block:
        return f"{terms_block}将以下文本翻译为{hymt_target_name(target_lang)}，注意只需要输出翻译后的结果，不要额外解释：\n{text}"
    if target_lang == "zh-Hans":
        return f"将以下文本翻译为简体中文，注意只需要输出翻译后的结果，不要额外解释：\n\n{text}"
    if target_lang == "zh-Hant":
        return f"將以下文本翻譯為繁體中文，注意只需要輸出翻譯後的結果，不要額外解釋：\n\n{text}"
    tgt_name = _display_lang_name(target_lang)
    return f"Translate the following segment into {tgt_name}, without additional explanation.\n\n{text}"


def _translate_mlx_single(
    text: str,
    target_lang: str,
    model_id: str,
    persona: str = "general",
    custom_persona_prompt: Optional[str] = None,
    glossary: Optional[str] = None,
) -> str:
    if not text.strip():
        return text
    from mlx_lm import generate

    model, tokenizer = _get_mlx_mt(model_id)
    specialist = _is_specialist_mt_model(model_id)

    def _run_once(eff_glossary: Optional[str]) -> str:
        if specialist:
            usr_prompt = _build_specialist_mt_prompt(text, target_lang, glossary=eff_glossary)
            messages = [{"role": "user", "content": usr_prompt}]
        else:
            sys_p, usr_p = _build_llm_messages(
                text,
                target_lang,
                persona=persona,
                custom_persona_prompt=custom_persona_prompt,
                glossary=eff_glossary,
                batch_mode=False,
            )
            messages = [{"role": "system", "content": sys_p}, {"role": "user", "content": usr_p}]

        if hasattr(tokenizer, "apply_chat_template"):
            try:
                prompt_str = tokenizer.apply_chat_template(
                    messages,
                    tokenize=False,
                    add_generation_prompt=True,
                    enable_thinking=False,
                )
            except TypeError:
                prompt_str = tokenizer.apply_chat_template(
                    messages,
                    tokenize=False,
                    add_generation_prompt=True,
                )
        else:
            prompt_str = "\n\n".join(m["content"] for m in messages)

        cap = 512 if len(text) < 200 else 4096
        max_toks = max(64, min(cap, int(len(text) * 2.4) + 48))
        with _mt_lock:
            out_raw = _mlx_generate_cached(model, tokenizer, prompt_str, max_toks)
        return _strip_think_tags(out_raw)

    result = _run_once(glossary)
    if _is_prompt_leakage(text, result):
        # Retry once with bare official prompt (zero glossary), then Google fallback if still corrupted
        if glossary and glossary.strip():
            result = _run_once(None)
        if _is_prompt_leakage(text, result):
            try:
                result = translate_google(text, target_lang=target_lang)
            except Exception:
                pass
    return result


def _normalize_openai_endpoint(base_url: Optional[str]) -> str:
    raw = (base_url or DEFAULT_BYOK_BASE_URL).strip().rstrip("/")
    if not raw:
        raw = DEFAULT_BYOK_BASE_URL
    if raw.endswith("/chat/completions"):
        return raw
    return f"{raw}/chat/completions"


def _is_loopback_url(url_str: str) -> bool:
    try:
        host = (urlparse(url_str).hostname or "").lower()
        return host in {"127.0.0.1", "localhost", "::1"}
    except Exception:
        return False


def _call_openai_compat(
    sys_prompt: str,
    user_prompt: str,
    api_base_url: Optional[str],
    api_key: Optional[str],
    api_model: Optional[str],
) -> str:
    endpoint = _normalize_openai_endpoint(api_base_url)
    eff_key = (api_key or "").strip()
    if not eff_key and not _is_loopback_url(endpoint):
        raise RuntimeError("尚未配置云端 AI API Key，请先在 设置 → 翻译引擎 中填写。")
    eff_model = (api_model or DEFAULT_BYOK_MODEL).strip() or DEFAULT_BYOK_MODEL

    headers = {"Content-Type": "application/json"}
    if eff_key:
        headers["Authorization"] = f"Bearer {eff_key}"

    try:
        raw_temp = float(os.environ.get("LOCALOCR_TRANSLATION_TEMP", "0") or 0)
        byok_temp = max(0.0, min(1.0, raw_temp)) if raw_temp > 0 else 0.2
    except ValueError:
        byok_temp = 0.2
    payload = {
        "model": eff_model,
        "messages": [
            {"role": "system", "content": sys_prompt},
            {"role": "user", "content": user_prompt},
        ],
        "temperature": byok_temp,
    }

    last_err: Optional[Exception] = None
    for attempt in range(3):
        try:
            resp = _get_http_client().post(endpoint, headers=headers, json=payload)
            if resp.status_code in (401, 403):
                raise RuntimeError("云端 AI 鉴权失败 (401/403)，请检查 API Key 是否有效。")
            if resp.status_code == 404:
                raise RuntimeError(f"云端 AI 接口或模型不存在 (404): {eff_model}")
            if resp.status_code == 429 or resp.status_code >= 500:
                raise RuntimeError(f"云端 AI HTTP {resp.status_code}: {resp.text[:160]}")
            resp.raise_for_status()
            data = resp.json()
            choices = data.get("choices") or []
            if not choices:
                raise RuntimeError("云端 AI 返回空响应 (no choices)")
            msg = choices[0].get("message") or {}
            content = str(msg.get("content", "")).strip()
            return _strip_think_tags(content)
        except Exception as exc:
            last_err = exc
            msg = str(exc)
            if "401" in msg or "403" in msg or "404" in msg or "API Key" in msg:
                raise
            if attempt < 2:
                time.sleep(0.45 * (2 ** attempt))
    raise RuntimeError(f"云端 AI 请求失败: {last_err}")


def _translate_text_core(
    text: str,
    target_lang: str = "zh-Hans",
    source_lang: str = "auto",
    engine: str = "google",
    model_id: Optional[str] = None,
    glossary: Optional[str] = None,
    persona: str = "general",
    custom_persona_prompt: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    use_tm: bool = True,
) -> dict:
    """Translate text using google | microsoft | mlx | openai_compat with SQLite TM cache."""
    t0 = time.perf_counter()
    eng = (engine or "google").strip().lower()
    if eng == "custom_api":
        eng = "openai_compat"
    if eng not in {"google", "microsoft", "mlx", "openai_compat"}:
        eng = "google"

    eff_model = (model_id or DEFAULT_TRANSLATION_MODEL).strip() or DEFAULT_TRANSLATION_MODEL
    eff_api_model = (api_model or DEFAULT_BYOK_MODEL).strip() or DEFAULT_BYOK_MODEL
    model_tag = eff_model if eng == "mlx" else (eff_api_model if eng == "openai_compat" else "")
    cache_key = _build_cache_key(eng, model_tag, target_lang, source_lang, persona, glossary, text)
    cached = _cache_get(cache_key, use_tm=use_tm)
    if cached is not None:
        if eng == "mlx":
            label = f"MLX ({Path(eff_model).name})"
        elif eng == "openai_compat":
            label = f"云端 AI ({eff_api_model})"
        else:
            label = eng.capitalize()
        return {
            "translated_text": cached,
            "engine_label": label,
            "target_lang": target_lang,
            "elapsed_ms": max(1, int(round((time.perf_counter() - t0) * 1000))),
        }

    if eng == "mlx":
        translated = _translate_mlx_single(
            text,
            target_lang=target_lang,
            model_id=eff_model,
            persona=persona,
            custom_persona_prompt=custom_persona_prompt,
            glossary=glossary,
        )
        used_engine = f"MLX ({Path(eff_model).name})"
    elif eng == "openai_compat":
        sys_p, usr_p = _build_llm_messages(
            text,
            target_lang=target_lang,
            persona=persona,
            custom_persona_prompt=custom_persona_prompt,
            glossary=glossary,
            batch_mode=False,
        )
        translated = _call_openai_compat(
            sys_prompt=sys_p,
            user_prompt=usr_p,
            api_base_url=api_base_url,
            api_key=api_key,
            api_model=eff_api_model,
        )
        used_engine = f"云端 AI ({eff_api_model})"
    elif eng == "microsoft":
        try:
            translated = translate_microsoft_batch([text], target_lang=target_lang, source_lang=source_lang)[0]
            used_engine = "Microsoft"
        except Exception:
            translated = translate_google(text, target_lang=target_lang, source_lang=source_lang)
            used_engine = "Google (兜底)"
    else:
        translated = translate_google(text, target_lang=target_lang, source_lang=source_lang)
        used_engine = "Google"

    _cache_put(cache_key, translated, use_tm=use_tm)
    return {
        "translated_text": translated,
        "engine_label": used_engine,
        "target_lang": target_lang,
        "elapsed_ms": max(1, int(round((time.perf_counter() - t0) * 1000))),
    }


def _parse_numbered_google_response(raw: str, count: int) -> Dict[int, str]:
    matches = list(_MARKER_RE.finditer(raw))
    if not matches:
        return {}
    parsed: Dict[int, str] = {}
    for idx, m in enumerate(matches):
        slot = int(m.group(1))
        if slot < 0 or slot >= count:
            continue
        start = m.end()
        end = matches[idx + 1].start() if idx + 1 < len(matches) else len(raw)
        segment = raw[start:end].strip()
        if segment:
            parsed[slot] = segment
    return parsed


def _translate_google_packed_chunk(
    chunk_items: List[str],
    target_lang: str,
    source_lang: str,
) -> List[str]:
    if len(chunk_items) == 1:
        return [_translate_google_chunk(chunk_items[0], target_lang, source_lang)]

    joined = "\n".join(f"⟦{i}⟧\n{txt}" for i, txt in enumerate(chunk_items))
    res = _translate_google_chunk(joined, target_lang, source_lang)
    parsed = _parse_numbered_google_response(res, len(chunk_items))

    if len(parsed) == len(chunk_items):
        return [parsed[i] for i in range(len(chunk_items))]

    out: List[str] = list(chunk_items)
    for i, orig in enumerate(chunk_items):
        if i in parsed:
            out[i] = parsed[i]
        else:
            out[i] = _translate_google_chunk(orig, target_lang, source_lang)
    return out


def _parse_bracket_numbered_lines(raw: str) -> dict[int, str]:
    parsed: dict[int, str] = {}
    for line in raw.splitlines():
        m = re.match(r"^\s*\[(\d+)\]\s*(.+)$", line)
        if m:
            parsed[int(m.group(1))] = m.group(2).strip()
    return parsed


def _format_sliding_window_batch(
    all_texts: List[str],
    window_indices: List[int],
) -> Tuple[str, bool]:
    first_i = window_indices[0]
    last_i = window_indices[-1]
    prev_ctx = [all_texts[i].strip().replace("\n", " ") for i in range(max(0, first_i - 3), first_i) if all_texts[i].strip()]
    next_ctx = [all_texts[i].strip().replace("\n", " ") for i in range(last_i + 1, min(len(all_texts), last_i + 3)) if all_texts[i].strip()]
    has_ctx = bool(prev_ctx or next_ctx)

    sections: List[str] = []
    if prev_ctx:
        sections.append("[PREV_CONTEXT]\n" + "\n".join(prev_ctx) + "\n[/PREV_CONTEXT]")
    target_lines = [
        f"[{pos + 1}] {all_texts[idx].strip().replace(chr(10), ' ')}"
        for pos, idx in enumerate(window_indices)
    ]
    sections.append("\n".join(target_lines))
    if next_ctx:
        sections.append("[NEXT_CONTEXT]\n" + "\n".join(next_ctx) + "\n[/NEXT_CONTEXT]")
    return "\n\n".join(sections), has_ctx


def _translate_batch_core(
    texts: List[str],
    target_lang: str = "zh-Hans",
    source_lang: str = "auto",
    engine: str = "google",
    model_id: Optional[str] = None,
    glossary: Optional[str] = None,
    persona: str = "general",
    custom_persona_prompt: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    use_tm: bool = True,
    context_window: bool = False,
    progress_cb: Optional[Callable[[int, int], None]] = None,
    cancel_check: Optional[Callable[[], bool]] = None,
) -> Tuple[List[str], str]:
    """Translate a list of strings preserving exact 1-to-1 ordering."""
    if not texts:
        return [], engine

    eng = (engine or "google").strip().lower()
    if eng == "custom_api":
        eng = "openai_compat"
    if eng not in {"google", "microsoft", "mlx", "openai_compat"}:
        eng = "google"

    eff_model = (model_id or DEFAULT_TRANSLATION_MODEL).strip() or DEFAULT_TRANSLATION_MODEL
    eff_api_model = (api_model or DEFAULT_BYOK_MODEL).strip() or DEFAULT_BYOK_MODEL
    model_tag = eff_model if eng == "mlx" else (eff_api_model if eng == "openai_compat" else "")

    out = list(texts)

    # Contextual sliding-window mode for subtitle/dialogue sequences on general LLM engines
    if context_window and (eng == "openai_compat" or (eng == "mlx" and not _is_specialist_mt_model(eff_model))):
        non_empty_idxs = [i for i, t in enumerate(texts) if t.strip()]
        total_items = len(non_empty_idxs)
        if total_items == 0:
            return out, eng

        chunk_size = 15
        done_count = 0
        used_label = f"云端 AI ({eff_api_model})" if eng == "openai_compat" else f"MLX ({Path(eff_model).name})"

        windows: List[List[int]] = []
        for s in range(0, total_items, chunk_size):
            windows.append(non_empty_idxs[s : s + chunk_size])

        def _run_window(win_idxs: List[int]) -> List[Tuple[int, str]]:
            if cancel_check and cancel_check():
                raise RuntimeError("任务已停止")
            uncached_all_hit = True
            hits: dict[int, str] = {}
            for pos, orig_idx in enumerate(win_idxs):
                norm = texts[orig_idx].strip()
                k = _build_cache_key(eng, model_tag, target_lang, source_lang, persona, glossary, norm)
                cv = _cache_get(k, use_tm=use_tm)
                if cv is not None:
                    hits[orig_idx] = cv
                else:
                    uncached_all_hit = False
            if uncached_all_hit:
                return [(idx, hits[idx]) for idx in win_idxs]

            prompt_body, has_ctx = _format_sliding_window_batch(texts, win_idxs)
            sys_p, usr_p = _build_llm_messages(
                prompt_body,
                target_lang=target_lang,
                persona=persona,
                custom_persona_prompt=custom_persona_prompt,
                glossary=glossary,
                batch_mode=True,
                has_context_window=has_ctx,
            )
            if eng == "openai_compat":
                raw = _call_openai_compat(sys_p, usr_p, api_base_url, api_key, eff_api_model)
            else:
                from mlx_lm import generate
                model, tokenizer = _get_mlx_mt(eff_model)
                if hasattr(tokenizer, "apply_chat_template"):
                    msgs = [{"role": "system", "content": sys_p}, {"role": "user", "content": usr_p}]
                    try:
                        p_str = tokenizer.apply_chat_template(msgs, tokenize=False, add_generation_prompt=True, enable_thinking=False)
                    except TypeError:
                        p_str = tokenizer.apply_chat_template(msgs, tokenize=False, add_generation_prompt=True)
                else:
                    p_str = f"{sys_p}\n\n{usr_p}"
                max_toks = max(256, min(4096, int(len(prompt_body) * 2.0) + 128))
                with _mt_lock:
                    raw = _strip_think_tags(_mlx_generate_cached(model, tokenizer, p_str, max_toks))

            parsed = _parse_bracket_numbered_lines(raw)
            win_out: List[Tuple[int, str]] = []
            for pos, orig_idx in enumerate(win_idxs):
                norm = texts[orig_idx].strip()
                if orig_idx in hits:
                    win_out.append((orig_idx, hits[orig_idx]))
                    continue
                tr = parsed.get(pos + 1)
                if not tr:
                    tr_res = translate_text(
                        norm,
                        target_lang=target_lang,
                        source_lang=source_lang,
                        engine=eng,
                        model_id=eff_model,
                        glossary=glossary,
                        persona=persona,
                        custom_persona_prompt=custom_persona_prompt,
                        api_base_url=api_base_url,
                        api_key=api_key,
                        api_model=eff_api_model,
                        use_tm=use_tm,
                    )
                    tr = tr_res["translated_text"]
                else:
                    k = _build_cache_key(eng, model_tag, target_lang, source_lang, persona, glossary, norm)
                    _cache_put(k, tr, use_tm=use_tm)
                win_out.append((orig_idx, tr))
            return win_out

        if eng == "openai_compat" and len(windows) > 1:
            with ThreadPoolExecutor(max_workers=min(3, len(windows))) as pool:
                fut_map = {pool.submit(_run_window, w): w for w in windows}
                for fut in as_completed(fut_map):
                    if cancel_check and cancel_check():
                        raise RuntimeError("任务已停止")
                    for orig_idx, tr_val in fut.result():
                        out[orig_idx] = tr_val
                    done_count += len(fut_map[fut])
                    if progress_cb:
                        progress_cb(done_count, total_items)
        else:
            for w in windows:
                for orig_idx, tr_val in _run_window(w):
                    out[orig_idx] = tr_val
                done_count += len(w)
                if progress_cb:
                    progress_cb(done_count, total_items)
        return out, used_label

    # Deduplicated non-contextual batch mode
    unique_positions: Dict[str, List[int]] = {}
    uncached_unique: List[str] = []

    for idx, raw in enumerate(texts):
        norm = raw.strip()
        if not norm:
            continue
        if norm not in unique_positions:
            unique_positions[norm] = [idx]
            ck = _build_cache_key(eng, model_tag, target_lang, source_lang, persona, glossary, norm)
            cached = _cache_get(ck, use_tm=use_tm)
            if cached is not None:
                out[idx] = cached
            else:
                uncached_unique.append(norm)
        else:
            unique_positions[norm].append(idx)

    total_unique = len(unique_positions)
    already_cached = total_unique - len(uncached_unique)
    if progress_cb and total_unique > 0:
        progress_cb(already_cached, total_unique)

    if not uncached_unique:
        for norm, idxs in unique_positions.items():
            val = out[idxs[0]]
            for pos in idxs[1:]:
                out[pos] = val
        if eng == "mlx":
            label = f"MLX ({Path(eff_model).name})"
        elif eng == "openai_compat":
            label = f"云端 AI ({eff_api_model})"
        else:
            label = eng.capitalize()
        return out, label

    translated_unique: Dict[str, str] = {}
    used_label = eng

    if eng == "microsoft":
        try:
            def _ms_prog(done: int, _tot: int) -> None:
                if progress_cb:
                    progress_cb(already_cached + done, total_unique)

            ms_out = translate_microsoft_batch(
                uncached_unique,
                target_lang=target_lang,
                source_lang=source_lang,
                progress_cb=_ms_prog,
                cancel_check=cancel_check,
            )
            for orig, tr in zip(uncached_unique, ms_out):
                translated_unique[orig] = tr
                _cache_put(_build_cache_key("microsoft", "", target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
            used_label = "Microsoft"
            eng = "done"
        except Exception as exc:
            if "任务已停止" in str(exc):
                raise
            eng = "google"

    if eng == "google":
        used_label = "Google"
        chunks: List[List[str]] = []
        cur_chunk: List[str] = []
        cur_len = 0
        for txt in uncached_unique:
            est_len = len(txt) + 12
            if (cur_len + est_len > 2200 or len(cur_chunk) >= 35) and cur_chunk:
                chunks.append(cur_chunk)
                cur_chunk = []
                cur_len = 0
            cur_chunk.append(txt)
            cur_len += est_len
        if cur_chunk:
            chunks.append(cur_chunk)

        done_count = already_cached
        if len(chunks) == 1:
            if cancel_check and cancel_check():
                raise RuntimeError("任务已停止")
            chunk_res = _translate_google_packed_chunk(chunks[0], target_lang, source_lang)
            for orig, tr in zip(chunks[0], chunk_res):
                translated_unique[orig] = tr
                _cache_put(_build_cache_key("google", "", target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
            done_count += len(chunks[0])
            if progress_cb:
                progress_cb(done_count, total_unique)
        else:
            with ThreadPoolExecutor(max_workers=min(4, len(chunks))) as pool:
                fut_map = {
                    pool.submit(_translate_google_packed_chunk, ch, target_lang, source_lang): ch
                    for ch in chunks
                }
                for fut in as_completed(fut_map):
                    if cancel_check and cancel_check():
                        raise RuntimeError("任务已停止")
                    orig_chunk = fut_map[fut]
                    chunk_res = fut.result()
                    for orig, tr in zip(orig_chunk, chunk_res):
                        translated_unique[orig] = tr
                        _cache_put(_build_cache_key("google", "", target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
                    done_count += len(orig_chunk)
                    if progress_cb:
                        progress_cb(done_count, total_unique)

    elif eng == "openai_compat":
        used_label = f"云端 AI ({eff_api_model})"
        chunk_size = 15
        slices = [uncached_unique[i : i + chunk_size] for i in range(0, len(uncached_unique), chunk_size)]
        done_count = already_cached

        def _run_api_slice(batch_strs: List[str]) -> List[Tuple[str, str]]:
            if len(batch_strs) == 1:
                sys_p, usr_p = _build_llm_messages(
                    batch_strs[0], target_lang=target_lang, persona=persona, custom_persona_prompt=custom_persona_prompt, glossary=glossary, batch_mode=False
                )
                tr = _call_openai_compat(sys_p, usr_p, api_base_url, api_key, eff_api_model)
                return [(batch_strs[0], tr)]
            numbered = "\n".join(f"[{pos + 1}] {txt.replace(chr(10), ' ')}" for pos, txt in enumerate(batch_strs))
            sys_p, usr_p = _build_llm_messages(
                numbered, target_lang=target_lang, persona=persona, custom_persona_prompt=custom_persona_prompt, glossary=glossary, batch_mode=True
            )
            raw = _call_openai_compat(sys_p, usr_p, api_base_url, api_key, eff_api_model)
            parsed = _parse_bracket_numbered_lines(raw)
            res_pairs: List[Tuple[str, str]] = []
            for pos, orig in enumerate(batch_strs):
                tr = parsed.get(pos + 1)
                if not tr:
                    s_p, u_p = _build_llm_messages(
                        orig, target_lang=target_lang, persona=persona, custom_persona_prompt=custom_persona_prompt, glossary=glossary, batch_mode=False
                    )
                    tr = _call_openai_compat(s_p, u_p, api_base_url, api_key, eff_api_model)
                res_pairs.append((orig, tr))
            return res_pairs

        if len(slices) == 1:
            for orig, tr in _run_api_slice(slices[0]):
                translated_unique[orig] = tr
                _cache_put(_build_cache_key("openai_compat", eff_api_model, target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
            done_count += len(slices[0])
            if progress_cb:
                progress_cb(done_count, total_unique)
        else:
            with ThreadPoolExecutor(max_workers=min(3, len(slices))) as pool:
                fut_map = {pool.submit(_run_api_slice, slc): slc for slc in slices}
                for fut in as_completed(fut_map):
                    if cancel_check and cancel_check():
                        raise RuntimeError("任务已停止")
                    for orig, tr in fut.result():
                        translated_unique[orig] = tr
                        _cache_put(_build_cache_key("openai_compat", eff_api_model, target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
                    done_count += len(fut_map[fut])
                    if progress_cb:
                        progress_cb(done_count, total_unique)

    elif eng == "mlx":
        used_label = f"MLX ({Path(eff_model).name})"
        from mlx_lm import generate

        model, tokenizer = _get_mlx_mt(eff_model)
        specialist = _is_specialist_mt_model(eff_model)
        done_count = already_cached

        # Specialist MT models (e.g., HY-MT1.5-1.8B) run fastest & cleanest 1-by-1 with official prompt (zero numbering leak)
        if specialist:
            for orig in uncached_unique:
                if cancel_check and cancel_check():
                    raise RuntimeError("任务已停止")
                tr = _translate_mlx_single(
                    orig,
                    target_lang=target_lang,
                    model_id=eff_model,
                    persona=persona,
                    custom_persona_prompt=custom_persona_prompt,
                    glossary=glossary,
                )
                translated_unique[orig] = tr
                _cache_put(_build_cache_key("mlx", eff_model, target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
                done_count += 1
                if progress_cb:
                    progress_cb(done_count, total_unique)
        else:
            chunk_size = 12
            for start in range(0, len(uncached_unique), chunk_size):
                if cancel_check and cancel_check():
                    raise RuntimeError("任务已停止")
                batch_strs = uncached_unique[start : start + chunk_size]
                if len(batch_strs) == 1:
                    tr = _translate_mlx_single(
                        batch_strs[0],
                        target_lang=target_lang,
                        model_id=eff_model,
                        persona=persona,
                        custom_persona_prompt=custom_persona_prompt,
                        glossary=glossary,
                    )
                    translated_unique[batch_strs[0]] = tr
                    _cache_put(_build_cache_key("mlx", eff_model, target_lang, source_lang, persona, glossary, batch_strs[0]), tr, use_tm=use_tm)
                    done_count += 1
                    if progress_cb:
                        progress_cb(done_count, total_unique)
                    continue

                numbered = "\n".join(
                    f"[{pos + 1}] {txt.replace(chr(10), ' ')}"
                    for pos, txt in enumerate(batch_strs)
                )
                sys_p, usr_p = _build_llm_messages(
                    numbered, target_lang=target_lang, persona=persona, custom_persona_prompt=custom_persona_prompt, glossary=glossary, batch_mode=True
                )
                if hasattr(tokenizer, "apply_chat_template"):
                    msgs = [{"role": "system", "content": sys_p}, {"role": "user", "content": usr_p}]
                    try:
                        prompt_str = tokenizer.apply_chat_template(msgs, tokenize=False, add_generation_prompt=True, enable_thinking=False)
                    except TypeError:
                        prompt_str = tokenizer.apply_chat_template(msgs, tokenize=False, add_generation_prompt=True)
                else:
                    prompt_str = f"{sys_p}\n\n{usr_p}"

                max_toks = max(256, min(4096, int(len(numbered) * 2.2) + 128))
                with _mt_lock:
                    raw = _strip_think_tags(_mlx_generate_cached(model, tokenizer, prompt_str, max_toks))

                parsed = _parse_bracket_numbered_lines(raw)
                if len(parsed) == len(batch_strs):
                    for pos, orig in enumerate(batch_strs):
                        tr = parsed.get(pos + 1, orig)
                        translated_unique[orig] = tr
                        _cache_put(_build_cache_key("mlx", eff_model, target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
                else:
                    for orig in batch_strs:
                        tr = _translate_mlx_single(
                            orig,
                            target_lang=target_lang,
                            model_id=eff_model,
                            persona=persona,
                            custom_persona_prompt=custom_persona_prompt,
                            glossary=glossary,
                        )
                        translated_unique[orig] = tr
                        _cache_put(_build_cache_key("mlx", eff_model, target_lang, source_lang, persona, glossary, orig), tr, use_tm=use_tm)
                done_count += len(batch_strs)
                if progress_cb:
                    progress_cb(done_count, total_unique)

    for norm, idxs in unique_positions.items():
        val = translated_unique.get(norm, out[idxs[0]])
        for pos in idxs:
            out[pos] = val

    return out, used_label


_PRESUB_ENGINES = {"google", "microsoft"}
_MAX_TERM_RETRIES_PER_BATCH = 64


def _engine_key(engine: Optional[str]) -> str:
    eng = (engine or "google").strip().lower()
    return "openai_compat" if eng == "custom_api" else eng


def translate_text(
    text: str,
    target_lang: str = "zh-Hans",
    source_lang: str = "auto",
    engine: str = "google",
    model_id: Optional[str] = None,
    glossary: Optional[str] = None,
    persona: str = "general",
    custom_persona_prompt: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    use_tm: bool = True,
) -> dict:
    """Translate one text; domain-lexicon terms are enforced (stage B: compliance + pre-substitution)."""
    kwargs = dict(
        target_lang=target_lang,
        source_lang=source_lang,
        engine=engine,
        model_id=model_id,
        glossary=glossary,
        persona=persona,
        custom_persona_prompt=custom_persona_prompt,
        api_base_url=api_base_url,
        api_key=api_key,
        api_model=api_model,
        use_tm=use_tm,
    )
    lex = parse_lexicon(glossary)
    if lex is None or not text.strip():
        return _translate_text_core(text, **kwargs)
    eng = _engine_key(engine)
    if eng in _PRESUB_ENGINES:
        # Prompt-less engines: write the required targets into the source up front.
        return _translate_text_core(presubstitute(text, lex, target_lang), **kwargs)

    res = _translate_text_core(text, **kwargs)
    missing = missing_terms(text, res.get("translated_text", ""), lex, target_lang)
    if not missing:
        return res
    substituted = presubstitute(text, lex, target_lang)
    if substituted == text:
        return res
    retry = _translate_text_core(substituted, **kwargs)
    if len(missing_terms(text, retry.get("translated_text", ""), lex, target_lang)) < len(missing):
        retry["term_retry"] = True
        return retry
    return res


def translate_batch(
    texts: List[str],
    target_lang: str = "zh-Hans",
    source_lang: str = "auto",
    engine: str = "google",
    model_id: Optional[str] = None,
    glossary: Optional[str] = None,
    persona: str = "general",
    custom_persona_prompt: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    use_tm: bool = True,
    context_window: bool = False,
    progress_cb: Optional[Callable[[int, int], None]] = None,
    cancel_check: Optional[Callable[[], bool]] = None,
) -> Tuple[List[str], str]:
    """Translate a list of strings 1-to-1; lexicon terms are retrieved per segment and enforced."""
    lex = parse_lexicon(glossary)
    eng = _engine_key(engine)
    inputs = list(texts)
    if lex is not None and eng in _PRESUB_ENGINES:
        inputs = [presubstitute(t, lex, target_lang) if t.strip() else t for t in texts]

    out, label = _translate_batch_core(
        inputs,
        target_lang=target_lang,
        source_lang=source_lang,
        engine=engine,
        model_id=model_id,
        glossary=glossary,
        persona=persona,
        custom_persona_prompt=custom_persona_prompt,
        api_base_url=api_base_url,
        api_key=api_key,
        api_model=api_model,
        use_tm=use_tm,
        context_window=context_window,
        progress_cb=progress_cb,
        cancel_check=cancel_check,
    )
    if lex is None or eng in _PRESUB_ENGINES:
        return out, label

    retries = 0
    for i, src in enumerate(texts):
        if retries >= _MAX_TERM_RETRIES_PER_BATCH:
            break
        if not src.strip() or i >= len(out):
            continue
        missing = missing_terms(src, out[i], lex, target_lang)
        if not missing:
            continue
        substituted = presubstitute(src.strip(), lex, target_lang)
        if substituted == src.strip():
            continue
        if cancel_check and cancel_check():
            raise RuntimeError("任务已停止")
        retries += 1
        try:
            retry = _translate_text_core(
                substituted,
                target_lang=target_lang,
                source_lang=source_lang,
                engine=engine,
                model_id=model_id,
                glossary=glossary,
                persona=persona,
                custom_persona_prompt=custom_persona_prompt,
                api_base_url=api_base_url,
                api_key=api_key,
                api_model=api_model,
                use_tm=use_tm,
            )["translated_text"]
        except Exception:
            continue
        if len(missing_terms(src, retry, lex, target_lang)) < len(missing):
            out[i] = retry
    return out, label


@dataclass
class SrtCue:
    index: str
    timing: str
    text: str


def _normalize_vtt_timing(timing_line: str) -> str:
    # VTT uses '.' for ms and may omit hours (MM:SS.mmm -> 00:MM:SS,mmm)
    parts = [p.strip().split(" ")[0] for p in timing_line.split("-->")]
    if len(parts) != 2:
        return timing_line
    norm = []
    for p in parts:
        t = p.replace(".", ",")
        if t.count(":") == 1:
            t = "00:" + t
        norm.append(t)
    return f"{norm[0]} --> {norm[1]}"


def _ass_time_to_srt(ass_t: str) -> str:
    # H:MM:SS.cs -> 0H:MM:SS,cs0
    m = re.match(r"^\s*(\d+):(\d{2}):(\d{2})[.,](\d{1,3})\s*$", ass_t)
    if not m:
        return "00:00:00,000"
    h = int(m.group(1))
    mi = int(m.group(2))
    s = int(m.group(3))
    frac = m.group(4)
    ms = int(frac) * 10 if len(frac) == 2 else (int(frac) * 100 if len(frac) == 1 else int(frac[:3]))
    return f"{h:02d}:{mi:02d}:{s:02d},{ms:03d}"


def _srt_time_to_ass(srt_t: str) -> str:
    m = re.match(r"^\s*(\d+):(\d{2}):(\d{2})[,.](\d{1,3})\s*$", srt_t)
    if not m:
        return "0:00:00.00"
    h = int(m.group(1))
    mi = int(m.group(2))
    s = int(m.group(3))
    ms_raw = m.group(4).ljust(3, "0")[:3]
    cs = int(round(int(ms_raw) / 10.0))
    if cs >= 100:
        cs = 99
    return f"{h}:{mi:02d}:{s:02d}.{cs:02d}"


def _parse_srt(raw: str) -> List[SrtCue]:
    blocks = re.split(r"\r?\n\s*\r?\n", raw.strip())
    cues: List[SrtCue] = []
    for block in blocks:
        lines = [l.rstrip("\r") for l in block.splitlines()]
        if len(lines) >= 2 and "-->" in lines[1]:
            cues.append(SrtCue(index=lines[0].strip(), timing=lines[1].strip(), text="\n".join(lines[2:]).strip()))
        elif len(lines) >= 1 and "-->" in lines[0]:
            cues.append(SrtCue(index=str(len(cues) + 1), timing=lines[0].strip(), text="\n".join(lines[1:]).strip()))
    return cues


def _parse_vtt(raw: str) -> List[SrtCue]:
    cleaned = re.sub(r"^\ufeff?WEBVTT[^\n]*\n*", "", raw.strip(), flags=re.IGNORECASE)
    blocks = re.split(r"\r?\n\s*\r?\n", cleaned)
    cues: List[SrtCue] = []
    for block in blocks:
        lines = [l.rstrip("\r") for l in block.splitlines() if l.strip()]
        if not lines or lines[0].startswith(("NOTE", "STYLE", "REGION")):
            continue
        t_idx = next((i for i, l in enumerate(lines) if "-->" in l), None)
        if t_idx is None:
            continue
        timing = _normalize_vtt_timing(lines[t_idx])
        body = "\n".join(re.sub(r"<[^>]+>", "", l).strip() for l in lines[t_idx + 1 :]).strip()
        if body:
            cues.append(SrtCue(index=str(len(cues) + 1), timing=timing, text=body))
    return cues


def _parse_ass(raw: str) -> List[SrtCue]:
    cues: List[SrtCue] = []
    for line in raw.splitlines():
        if not line.lstrip().startswith("Dialogue:"):
            continue
        body = line.split(":", 1)[1].lstrip()
        parts = body.split(",", 9)
        if len(parts) < 10:
            continue
        start_srt = _ass_time_to_srt(parts[1])
        end_srt = _ass_time_to_srt(parts[2])
        txt = parts[9].replace("\\N", "\n").replace("\\n", "\n")
        txt = re.sub(r"\{[^}]*\}", "", txt).strip()
        if txt:
            cues.append(SrtCue(index=str(len(cues) + 1), timing=f"{start_srt} --> {end_srt}", text=txt))
    return cues


def parse_subtitle_cues(path: Path) -> List[SrtCue]:
    raw = path.read_text(encoding="utf-8", errors="replace")
    ext = path.suffix.lower()
    if ext == ".vtt":
        return _parse_vtt(raw)
    if ext == ".ass":
        return _parse_ass(raw)
    return _parse_srt(raw)


def _ass_escape(text: str) -> str:
    return text.replace("\r\n", "\n").replace("\n", "\\N")


def export_ass_file(
    cues: List[SrtCue],
    translated_list: Optional[List[str]],
    out_path: Path,
    mode: str = "bilingual",
) -> Path:
    """Export theater-grade ASS subtitle with Original above and Translation below."""
    header = "\n".join([
        "[Script Info]",
        "ScriptType: v4.00+",
        "PlayResX: 1920",
        "PlayResY: 1080",
        "ScaledBorderAndShadow: yes",
        "WrapStyle: 0",
        "",
        "[V4+ Styles]",
        "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        "Style: Translation,PingFang SC,54,&H00FFFFFF,&H000000FF,&H00141414,&H80000000,-1,0,0,0,100,100,0,0,1,2.6,1.2,2,48,48,46,1",
        "Style: Original,PingFang SC,38,&H28E6ECF5,&H000000FF,&H00181818,&H80000000,0,0,0,0,100,100,0,0,1,1.8,0.8,2,48,48,46,1",
        "",
        "[Events]",
        "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
    ])

    eff_mode = (mode or "bilingual").strip().lower()
    events: List[str] = []
    tr_seq = translated_list if translated_list is not None else [c.text for c in cues]

    for cue, tr in zip(cues, tr_seq):
        parts = [p.strip() for p in cue.timing.split("-->")]
        if len(parts) != 2:
            continue
        start_ass = _srt_time_to_ass(parts[0])
        end_ass = _srt_time_to_ass(parts[1])
        orig_esc = _ass_escape(cue.text.strip())
        tr_esc = _ass_escape((tr or "").strip())

        if eff_mode == "none" or translated_list is None:
            text_field = f"{{\\rOriginal}}{orig_esc}"
        elif eff_mode == "translated_only":
            text_field = f"{{\\rTranslation}}{tr_esc}"
        else:
            # Strict order: Original on top, Translation below
            text_field = f"{{\\rOriginal}}{orig_esc}\\N{{\\rTranslation}}{tr_esc}" if orig_esc else f"{{\\rTranslation}}{tr_esc}"

        events.append(f"Dialogue: 0,{start_ass},{end_ass},Translation,,0,0,0,,{text_field}")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(header + "\n" + "\n".join(events) + "\n", encoding="utf-8")
    return out_path


def translate_subtitle_file(
    sub_path: Path,
    out_dir: Optional[Path] = None,
    target_lang: str = "zh-Hans",
    engine: str = "google",
    model_id: Optional[str] = None,
    mode: str = "bilingual",
    glossary: Optional[str] = None,
    persona: str = "subtitle",
    custom_persona_prompt: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    export_srt: bool = True,
    export_ass: bool = False,
) -> List[Path]:
    """Translate .srt/.vtt/.ass subtitle file with sliding context window and Original-top / Translation-bottom ordering."""
    cues = parse_subtitle_cues(sub_path)
    if not cues:
        raise ValueError(f"未能从字幕文件解析出有效时间轴: {sub_path}")

    eff_mode = (mode or "bilingual").strip().lower()
    dest_dir = out_dir if out_dir is not None else sub_path.parent
    dest_dir.mkdir(parents=True, exist_ok=True)
    safe_lang = re.sub(r"[^a-zA-Z0-9_-]", "", target_lang) or "tr"

    if eff_mode == "none":
        written_none: List[Path] = []
        if export_ass:
            ass_out = _safe_output_path(dest_dir, sub_path.stem, ".ass")
            export_ass_file(cues, None, ass_out, mode="none")
            written_none.append(ass_out)
        if export_srt and sub_path.suffix.lower() != ".srt":
            srt_out = _safe_output_path(dest_dir, sub_path.stem, ".srt")
            srt_blocks = [f"{c.index}\n{c.timing}\n{c.text}" for c in cues]
            srt_out.write_text("\n\n".join(srt_blocks) + "\n", encoding="utf-8")
            written_none.append(srt_out)
        return written_none

    texts = [c.text for c in cues]
    eng_low = (engine or "google").strip().lower()
    use_ctx = eng_low in {"mlx", "openai_compat", "custom_api"}
    translated_list, _ = translate_batch(
        texts,
        target_lang=target_lang,
        engine=engine,
        model_id=model_id,
        glossary=glossary,
        persona=persona,
        custom_persona_prompt=custom_persona_prompt,
        api_base_url=api_base_url,
        api_key=api_key,
        api_model=api_model,
        context_window=use_ctx,
    )

    suffix_base = "_bilingual" if eff_mode == "bilingual" else f"_{safe_lang}"
    written: List[Path] = []

    if export_srt or not export_ass:
        out_blocks: List[str] = []
        for cue, tr in zip(cues, translated_list):
            if eff_mode == "translated_only":
                body = tr
            else:
                # Strict order: Original on top, Translation below
                body = f"{cue.text}\n{tr}" if cue.text else tr
            out_blocks.append(f"{cue.index}\n{cue.timing}\n{body}")
        srt_path = _safe_output_path(dest_dir, sub_path.stem, f"{suffix_base}.srt")
        srt_path.write_text("\n\n".join(out_blocks) + "\n", encoding="utf-8")
        written.append(srt_path)

    if export_ass:
        ass_path = _safe_output_path(dest_dir, sub_path.stem, f"{suffix_base}.ass")
        export_ass_file(cues, translated_list, ass_path, mode=eff_mode)
        written.append(ass_path)

    return written


def proofread_subtitle_lines(
    lines: List[str],
    terms: List[str],
    model_id: Optional[str] = None,
) -> List[str]:
    """Use local MLX LLM to proofread ASR homophone errors in subtitle lines using exact numbering."""
    if not lines:
        return lines
    clean_terms = [t.strip() for t in terms if t and t.strip()]
    if not clean_terms:
        return lines

    eff_model = (model_id or "").strip() or DEFAULT_TRANSLATION_MODEL
    if _is_specialist_mt_model(eff_model):
        # Specialist MT models only translate rather than proofread same-language ASR errors reliably.
        # Fall back cleanly unless an instruction LLM is chosen; skip destructive rewrites.
        return lines

    numbered_input = "\n".join(f"[{idx}] {text}" for idx, text in enumerate(lines))
    sys_prompt = (
        "You are a precise speech-to-text terminology & proper-noun proofreader. "
        "Fix ONLY homophone typos, personal names, brand names, and technical terms using the provided reference list. "
        "Do NOT translate, do NOT summarize, do NOT rewrite grammar unnecessarily, and preserve exact [N] line numbering 1-to-1."
    )
    user_prompt = (
        "Reference terminology & proper names (use when context matches phonetically or semantically):\n"
        + ", ".join(clean_terms[:120])
        + "\n\nOutput every line in exact `[N] text` format with zero extra commentary:\n"
        + numbered_input
    )

    try:
        from mlx_lm import generate
        model, tokenizer = _get_mlx_mt(eff_model)
        messages = [
            {"role": "system", "content": sys_prompt},
            {"role": "user", "content": user_prompt},
        ]
        if hasattr(tokenizer, "apply_chat_template"):
            try:
                prompt = tokenizer.apply_chat_template(
                    messages,
                    tokenize=False,
                    add_generation_prompt=True,
                    enable_thinking=False,
                )
            except TypeError:
                prompt = tokenizer.apply_chat_template(
                    messages,
                    tokenize=False,
                    add_generation_prompt=True,
                )
        else:
            prompt = f"{sys_prompt}\n\n{user_prompt}\n"

        max_tokens = min(4096, max(256, len(numbered_input) * 2))
        with _mt_lock:  # was unlocked: MLX generation must not interleave with other translations
            raw = _mlx_generate_cached(model, tokenizer, prompt, max_tokens)
        cleaned = _strip_think_tags(str(raw)).strip()

        parsed: dict[int, str] = {}
        for row in cleaned.splitlines():
            m = re.match(r"^\s*\[(\d+)\]\s*(.+?)\s*$", row)
            if m:
                parsed[int(m.group(1))] = m.group(2).strip()

        if not parsed:
            return lines
        result = list(lines)
        for idx, orig in enumerate(lines):
            if idx in parsed and parsed[idx]:
                result[idx] = parsed[idx]
        return result
    except Exception:
        return lines
