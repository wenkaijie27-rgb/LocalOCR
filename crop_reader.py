#!/usr/bin/env python3
"""Readers for small text crops (lettering, handwriting, sound effects): the recognizeText.crops role.

A reader takes one cropped image and returns the text with a confidence (mean probability of the chosen tokens).
Formats are recognized by their files, so another crop reader in a known format can replace the installed one:

  hayai   hayai_prefill*.onnx + hayai_decode*.onnx + tokenizer.json + pos_embedding.npy
          (Hayai OCR v2.7, a SigLIP2 NaFlex vision tower with a small decoder, exported to two ONNX graphs: the
          first decoder step with the image, then one step at a time with a key/value cache)

Only onnxruntime, numpy, Pillow and tokenizers are used; no code from the model's repository is run, and the
position table is read with allow_pickle=False. The NaFlex sizing below follows the model author's reference
inference script (Apache-2.0).
"""

from __future__ import annotations

import math
import threading
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import numpy as np
from PIL import Image


@dataclass
class CropReading:
    text: str
    confidence: float


# MARK: - Formats

def detect_format(path: str | Path) -> Optional[str]:
    """The reader format of a model folder (or of the folder holding a given file), or None."""
    p = Path(path)
    folder = p if p.is_dir() else p.parent
    names = {f.name for f in folder.iterdir()} if folder.is_dir() else set()
    if (any(n.startswith("hayai_prefill") and n.endswith(".onnx") for n in names)
            and any(n.startswith("hayai_decode") and n.endswith(".onnx") for n in names)
            and "tokenizer.json" in names and "pos_embedding.npy" in names):
        return "hayai"
    return None


_CACHE: Dict[str, "HayaiReader"] = {}
_CACHE_LOCK = threading.Lock()


def load_crop_reader(path: Optional[str]) -> Optional["HayaiReader"]:
    """The reader for an installed model folder, loaded once per process; None when the path is empty, missing or
    in no known format (the pipeline then reads as it did without one)."""
    if not path:
        return None
    p = Path(path).expanduser()
    if not p.exists():
        return None
    folder = p if p.is_dir() else p.parent
    key = str(folder.resolve())
    with _CACHE_LOCK:
        if key in _CACHE:
            return _CACHE[key]
        fmt = detect_format(folder)
        if fmt != "hayai":
            return None
        reader = HayaiReader(folder)
        _CACHE[key] = reader
        return reader


# MARK: - Hayai

PATCH = 16
MIN_PATCHES = 64
MAX_SCALE = 4.0
PAD_MULTIPLE = 8
BOS, EOS, PAD = 16001, 16002, 16000
# Patch budgets the model was trained with; crops pick one by shape (as the reference does), capped as Yomu does.
TIERS = (128, 192, 256, 384)
TIER_CAP = 192


@lru_cache(maxsize=4096)
def naflex_size(height: int, width: int, max_patches: int) -> Tuple[int, int, int, int]:
    """Target height and width (multiples of the patch) and the patch grid for a crop, keeping its shape."""
    def grid(scale: float) -> Tuple[int, int]:
        th = max(PATCH, int(math.ceil(height * scale / PATCH)) * PATCH)
        tw = max(PATCH, int(math.ceil(width * scale / PATCH)) * PATCH)
        return th, tw

    lo, hi = 1e-5, MAX_SCALE
    while hi - lo >= 1e-5:
        mid = (lo + hi) / 2
        th, tw = grid(mid)
        if (th // PATCH) * (tw // PATCH) <= max_patches:
            lo = mid
        else:
            hi = mid
    th, tw = grid(lo)
    if (th // PATCH) * (tw // PATCH) < MIN_PATCHES:
        target = min(MIN_PATCHES, max_patches)
        lo2, hi2 = lo, 100.0
        while hi2 - lo2 >= 1e-5:
            mid = (lo2 + hi2) / 2
            th, tw = grid(mid)
            if (th // PATCH) * (tw // PATCH) <= target:
                lo2 = mid
            else:
                hi2 = mid
        th, tw = grid(lo2)
    return th, tw, th // PATCH, tw // PATCH


@lru_cache(maxsize=4096)
def pick_tier(height: int, width: int) -> int:
    """The patch budget for a crop's shape (the reference's rule), capped at TIER_CAP."""
    info = {}
    for mp in TIERS:
        th, tw, nh, nw = naflex_size(height, width, mp)
        info[mp] = (nh * nw, min(th / max(1, height), tw / max(1, width)))
    n128, s128 = info[128]
    n192, s192 = info[192]
    n256, s256 = info[256]
    n384, _ = info[384]
    choice = 256
    aspect = max(height, width) / max(1, min(height, width))
    w_over_h = width / max(1, height)
    square = 0.77 <= w_over_h <= 1.30
    horizontal = w_over_h > 1.30
    if n128 == n384:
        choice = 128
    elif not square and not horizontal and s128 >= 1.65 and aspect < 3.8:
        choice = 128
    elif not square and horizontal and s128 >= 2.35 and aspect < 3.2:
        choice = 128
    elif n384 > n256 and (s256 < 1.28 or (square and s256 < 2.20) or (horizontal and s256 < 1.45)
                          or (aspect >= 3.8 and s256 < 1.75) or (aspect >= 5.0 and s256 < 2.20)):
        choice = 384
    elif n192 == n128:
        choice = 128
    elif n256 == n192:
        choice = 192
    elif not square and not horizontal and s192 >= 1.55 and aspect < 3.6:
        choice = 192
    elif not square and horizontal and s192 >= 1.85 and aspect < 3.0:
        choice = 192
    return min(choice, TIER_CAP)


class HayaiReader:
    format = "hayai"

    def __init__(self, folder: Path, threads: int = 4):
        import onnxruntime as ort
        from tokenizers import Tokenizer

        def pick(prefix: str) -> Path:
            files = sorted(folder.glob(f"{prefix}*.onnx"))
            if not files:
                raise FileNotFoundError(f"{prefix}*.onnx")
            return files[0]

        opts = ort.SessionOptions()
        opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        opts.intra_op_num_threads = threads
        opts.inter_op_num_threads = 1
        self.prefill = ort.InferenceSession(str(pick("hayai_prefill")), opts, providers=["CPUExecutionProvider"])
        self.decode = ort.InferenceSession(str(pick("hayai_decode")), opts, providers=["CPUExecutionProvider"])
        self.tokenizer = Tokenizer.from_file(str(folder / "tokenizer.json"))
        table = np.load(folder / "pos_embedding.npy", allow_pickle=False).astype(np.float32)
        side = int(round(math.sqrt(table.shape[0])))
        if side * side != table.shape[0]:
            raise ValueError("pos_embedding.npy is not a square grid")
        self.pos_grid = table.reshape(side, side, -1)
        self.pos_side = side
        self._pos_cache: Dict[Tuple[int, int], np.ndarray] = {}
        self._lock = threading.Lock()

    def _pos(self, nh: int, nw: int) -> np.ndarray:
        """The 16x16 position table resampled (antialiased, linear) to the crop's patch grid."""
        key = (nh, nw)
        if key not in self._pos_cache:
            def weights(out_n: int, in_n: int) -> np.ndarray:
                scale = in_n / out_n
                inv = 1.0 / scale if scale > 1.0 else 1.0
                centers = scale * (np.arange(out_n, dtype=np.float32) + 0.5)
                j = np.arange(in_n, dtype=np.float32) + 0.5
                w = np.maximum(0.0, 1.0 - np.abs(j[None, :] - centers[:, None]) * inv)
                return w / np.maximum(w.sum(axis=1, keepdims=True), 1e-12)

            wh, ww = weights(nh, self.pos_side), weights(nw, self.pos_side)
            self._pos_cache[key] = np.einsum("ih,jw,hwd->ijd", wh, ww, self.pos_grid).reshape(nh * nw, -1)
        return self._pos_cache[key]

    def _inputs(self, image: Image.Image) -> Dict[str, np.ndarray]:
        rgb = image.convert("RGB")
        w, h = rgb.size
        th, tw, nh, nw = naflex_size(h, w, pick_tier(h, w))
        if (tw, th) != (w, h):
            rgb = rgb.resize((tw, th), resample=Image.Resampling.BILINEAR)
        arr = np.asarray(rgb, dtype=np.uint8)
        patches = arr.reshape(nh, PATCH, nw, PATCH, 3).transpose(0, 2, 1, 3, 4).reshape(nh * nw, PATCH * PATCH * 3)
        n = nh * nw
        keep = max(PAD_MULTIPLE, ((n + PAD_MULTIPLE - 1) // PAD_MULTIPLE) * PAD_MULTIPLE)
        pv = np.zeros((1, keep, PATCH * PATCH * 3), dtype=np.float32)
        pos = np.zeros((1, keep, self.pos_grid.shape[2]), dtype=np.float32)
        pv[0, :n] = patches.astype(np.float32) * (2.0 / 255.0) - 1.0
        pos[0, :n] = self._pos(nh, nw)
        vis = ((nh + 1) // 2) * ((nw + 1) // 2)
        return {
            "pixel_values": pv,
            "pos_embeds": pos,
            "spatial_shapes": np.array([[nh, nw]], dtype=np.int64),
            "bos_ids": np.array([[BOS]], dtype=np.int64),
            "l_vis_arange": np.arange(vis, dtype=np.int64),
        }

    @staticmethod
    def _softmax_max(logits: np.ndarray) -> Tuple[int, float]:
        row = logits[0].astype(np.float64)
        tok = int(np.argmax(row))
        z = row - row[tok]
        return tok, float(1.0 / np.exp(z).sum())

    def read(self, image: Image.Image, max_tokens: int = 96) -> CropReading:
        """Greedy reading of one crop. Stops at the end token, or when the last tokens start repeating."""
        w, h = image.size
        if w < 4 or h < 4:
            return CropReading("", 0.0)
        feeds = self._inputs(image)
        with self._lock:
            logits, k_cache, v_cache, vis_valid = self.prefill.run(None, feeds)
            tok, p = self._softmax_max(logits)
            tokens: List[int] = []
            probs: List[float] = []
            mask = np.concatenate([vis_valid, np.ones((1, 1), dtype=np.int64)], axis=1)
            step = 1
            while tok not in (EOS, PAD) and len(tokens) < max_tokens:
                tokens.append(tok)
                probs.append(p)
                if _looping(tokens):
                    break
                logits, k_cache, v_cache = self.decode.run(None, {
                    "input_ids": np.array([[tok]], dtype=np.int64),
                    "past_attention_mask": mask,
                    "position_id": np.array([step], dtype=np.int64),
                    "k_cache_in": k_cache,
                    "v_cache_in": v_cache,
                })
                mask = np.concatenate([mask, np.ones((1, 1), dtype=np.int64)], axis=1)
                tok, p = self._softmax_max(logits)
                step += 1
        text = self.tokenizer.decode([t for t in tokens if t not in (BOS, EOS, PAD)], skip_special_tokens=True)
        text = text.replace(" ", "") if _mostly_cjk(text) else text.strip()
        conf = float(np.exp(np.mean(np.log(np.maximum(probs, 1e-9))))) if probs else 0.0
        return CropReading(text.strip(), conf)


def _looping(tokens: List[int]) -> bool:
    """The same 1-4 tokens repeated at the end more often than lettering does (12 times for one token, which
    keeps long sound effects like ゴゴゴゴ, 6 times for longer runs): the decoder is stuck, not reading."""
    for n, times in ((1, 12), (2, 6), (3, 6), (4, 6)):
        if len(tokens) >= n * times:
            tail = tokens[-n * times:]
            unit = tail[:n]
            if all(tail[i * n:(i + 1) * n] == unit for i in range(times)):
                return True
    return False


def _mostly_cjk(text: str) -> bool:
    cjk = sum(1 for c in text if "\u3040" <= c <= "\u30ff" or "\u4e00" <= c <= "\u9fff" or "\u3400" <= c <= "\u4dbf")
    return cjk > 0 and cjk >= 0.5 * len(text.replace(" ", ""))


if __name__ == "__main__":
    import json
    import sys

    reader = load_crop_reader(sys.argv[1])
    if reader is None:
        print(json.dumps({"ok": False, "error": "unknown format"}))
        raise SystemExit(1)
    for f in sys.argv[2:]:
        r = reader.read(Image.open(f))
        print(json.dumps({"file": f, "text": r.text, "confidence": round(r.confidence, 3)}, ensure_ascii=False))
