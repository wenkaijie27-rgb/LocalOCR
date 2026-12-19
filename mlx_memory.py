"""Resident-model memory budget for Apple Silicon unified memory (research P1-2).

* Every MLX model the backend keeps resident (OCR VLM + layout, translation LLM) registers here
  with its weight size and an unload callback.
* The sum of resident weights is kept under a per-machine budget derived from Metal's
  ``max_recommended_working_set_size``; when a new model would overflow it, the least recently
  used *other* models are unloaded instead of letting macOS swap (8/16 GB Macs) — no more
  "everything resident or everything unloaded".
* ``mx.set_wired_limit`` is set to the resident weights (+ headroom) so weights are not paged out
  between requests ("the first request after a pause is slow"). Needs macOS 15+; ignored elsewhere.
"""

from __future__ import annotations

import gc
import os
import sys
import threading
from collections import OrderedDict
from typing import Any, Callable, Dict, Optional, Tuple

_MB = 1024 * 1024
_GB = 1024 * _MB


def _mx():
    import mlx.core as mx

    return mx


def device_info() -> Dict[str, Any]:
    try:
        mx = _mx()
        info = mx.device_info() if hasattr(mx, "device_info") else mx.metal.device_info()
        return dict(info)
    except Exception:
        return {}


def weight_bytes(*models: Any) -> int:
    """Total parameter bytes of MLX ``nn.Module`` objects (0 when unknown)."""
    total = 0
    try:
        from mlx.utils import tree_flatten
    except Exception:
        return 0
    for model in models:
        if model is None or not hasattr(model, "parameters"):
            continue
        try:
            total += sum(int(v.nbytes) for _, v in tree_flatten(model.parameters()))
        except Exception:
            continue
    return total


def budget_fraction(memory_bytes: int) -> float:
    """Share of the recommended working set that resident weights may occupy."""
    gb = memory_bytes / _GB if memory_bytes else 0
    if gb <= 0:
        return 0.6
    if gb <= 8.5:
        return 0.5
    if gb <= 16.5:
        return 0.6
    if gb <= 36.5:
        return 0.7
    return 0.75


class ResidentModelBudget:
    def __init__(self, info_provider: Callable[[], Dict[str, Any]] = device_info) -> None:
        self._info_provider = info_provider
        self._lock = threading.RLock()
        # name -> (bytes, unload callback)
        self._models: "OrderedDict[str, Tuple[int, Callable[[], None]]]" = OrderedDict()
        self.evictions = 0

    # -- budget -------------------------------------------------------------------------
    def budget_bytes(self) -> int:
        env = os.environ.get("LOCALOCR_RESIDENT_BUDGET_MB", "").strip()
        if env:
            try:
                return max(256, int(env)) * _MB
            except ValueError:
                pass
        info = self._info_provider()
        rec = int(info.get("max_recommended_working_set_size", 0) or 0)
        mem = int(info.get("memory_size", 0) or 0)
        if rec <= 0:
            rec = int(mem * 0.7) if mem else 0
        if rec <= 0:
            return 0  # unknown machine: no eviction
        return int(rec * budget_fraction(mem))

    @property
    def resident_bytes(self) -> int:
        with self._lock:
            return sum(b for b, _ in self._models.values())

    def snapshot(self) -> Dict[str, Any]:
        with self._lock:
            return {
                "budget_mb": self.budget_bytes() // _MB,
                "resident_mb": self.resident_bytes // _MB,
                "models": {k: b // _MB for k, (b, _) in self._models.items()},
                "evictions": self.evictions,
            }

    # -- lifecycle ----------------------------------------------------------------------
    def register(self, name: str, size_bytes: int, unload: Callable[[], None]) -> None:
        """Track a freshly loaded model; evict LRU others first if the budget would overflow."""
        with self._lock:
            self._models.pop(name, None)
            budget = self.budget_bytes()
            evicted = False
            if budget > 0:
                while self._models and self.resident_bytes + size_bytes > budget:
                    victim, (_, victim_unload) = self._models.popitem(last=False)
                    print(f"[MLX-Memory] 超出常驻预算，卸载最久未用模型: {victim}", file=sys.stderr)
                    try:
                        victim_unload()
                    except Exception:
                        pass
                    self.evictions += 1
                    evicted = True
            self._models[name] = (max(0, int(size_bytes)), unload)
        if evicted:
            gc.collect()
            try:
                _mx().clear_cache()
            except Exception:
                pass
        self.apply_wired_limit()

    def touch(self, name: str) -> None:
        with self._lock:
            if name in self._models:
                self._models.move_to_end(name)

    def unregister(self, name: str) -> None:
        with self._lock:
            self._models.pop(name, None)
        self.apply_wired_limit()

    def unregister_prefix(self, prefix: str) -> None:
        with self._lock:
            for key in [k for k in self._models if k.startswith(prefix)]:
                self._models.pop(key, None)
        self.apply_wired_limit()

    def clear(self) -> None:
        with self._lock:
            self._models.clear()
        self.apply_wired_limit()

    def wired_limit_bytes(self) -> int:
        info = self._info_provider()
        rec = int(info.get("max_recommended_working_set_size", 0) or 0)
        resident = self.resident_bytes
        if resident <= 0 or rec <= 0:
            return 0
        return int(min(rec * 0.9, resident * 1.1 + 256 * _MB))

    def apply_wired_limit(self) -> Optional[int]:
        if os.environ.get("LOCALOCR_WIRED_LIMIT", "1").strip() == "0":
            return None
        limit = self.wired_limit_bytes()
        try:
            mx = _mx()
            if hasattr(mx, "set_wired_limit"):
                mx.set_wired_limit(limit)
                return limit
        except Exception:
            return None
        return None


BUDGET = ResidentModelBudget()


def warm_imports_async() -> None:
    """Import the heavy MLX stacks in the background right after the backend starts, so the first
    OCR / translation request only pays for weight loading, not for Python imports."""
    if os.environ.get("LOCALOCR_WARM_IMPORTS", "1").strip() == "0":
        return

    def _run() -> None:
        for mod in ("mlx.core", "mlx.nn", "mlx_vlm", "mlx_lm"):
            try:
                __import__(mod)
            except Exception:
                pass

    threading.Thread(target=_run, name="localocr-warm-imports", daemon=True).start()
