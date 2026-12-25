#!/usr/bin/env python3
"""Image inpainting with ONNX models (the 擦字补画 role when the selected model is an ONNX export).

Any image+mask model works without per-model code: LaMa and its manga/anime versions, MI-GAN, AOT-GAN, MAT and
similar exports. The layout is read from the model's inputs, and the value range and mask convention are found
by a one-time calibration on a known picture (see OnnxInpainter).

`--serve` keeps one model loaded and reads JSON lines {"image", "mask", "out"} (PNG paths) on stdin,
answering {"ok": true} or {"ok": false, "error"} per line; the PDF renderer drives it that way.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any, Dict, Optional

import numpy as np
from PIL import Image, ImageFilter


_VALID_COREML_UNITS = {"ALL", "CPU_AND_GPU", "CPU_AND_NE", "CPU_ONLY"}


def _session(path: Path, compute_device: str = "auto"):
    import onnxruntime as ort

    opts = ort.SessionOptions()
    opts.log_severity_level = 3
    units = os.environ.get("LOCALOCR_COREML_COMPUTE_UNITS", "ALL").strip().upper()
    if units not in _VALID_COREML_UNITS:
        units = "ALL"
    providers: list[Any] = ["CPUExecutionProvider"]
    if compute_device != "cpu" and units != "CPU_ONLY" and "CoreMLExecutionProvider" in ort.get_available_providers():
        providers = [("CoreMLExecutionProvider", {"ModelFormat": "MLProgram", "MLComputeUnits": units}), "CPUExecutionProvider"]
    try:
        return ort.InferenceSession(str(path), sess_options=opts, providers=providers)
    except Exception:
        return ort.InferenceSession(str(path), sess_options=opts, providers=["CPUExecutionProvider"])


def _dilate_mask(hole: np.ndarray, pixels: Optional[int] = None) -> np.ndarray:
    if pixels is None:
        try:
            pixels = int(os.environ.get("LOCALOCR_INPAINT_MASK_DILATE", "0") or 0)
        except ValueError:
            pixels = 0
    px = max(0, min(16, int(pixels)))
    if px <= 0:
        return hole
    mask_img = Image.fromarray(hole.astype(np.uint8) * 255, mode="L")
    dilated = mask_img.filter(ImageFilter.MaxFilter(2 * px + 1))
    return np.asarray(dilated) > 127


# One way of feeding an image+mask model. Exports differ in value range (0..1, -1..1, 0..255), in which mask
# value marks the hole, and in whether the image must already be blanked inside the hole.
_FLOAT_CONVENTIONS = [
    {"range": "01", "hole": 1, "premask": False},   # LaMa, big-lama, LaMa manga
    {"range": "pm1", "hole": 1, "premask": True},   # AOT-GAN
    {"range": "pm1", "hole": 1, "premask": False},
    {"range": "01", "hole": 1, "premask": True},
    {"range": "pm1", "hole": 0, "premask": False},  # MAT (mask 1 = keep)
    {"range": "pm1", "hole": 0, "premask": True},
    {"range": "01", "hole": 0, "premask": False},
    {"range": "0255", "hole": 1, "premask": False},
]
_UINT8_CONVENTIONS = [
    {"range": "0255", "hole": 0, "premask": False},  # MI-GAN pipeline (255 = keep)
    {"range": "0255", "hole": 1, "premask": False},
]


def _cache_path() -> Path:
    return Path.home() / "Library" / "Caches" / "LocalOCR" / "inpaint-conventions.json"


def _model_fingerprint(path: Path) -> Optional[str]:
    import hashlib

    try:
        size = path.stat().st_size
        with path.open("rb") as fh:
            head = fh.read(65536)
            fh.seek(max(0, size - 65536))
            tail = fh.read(65536)
    except OSError:
        return None
    return hashlib.sha1(str(size).encode() + head + tail).hexdigest()


def _calibration_image(side_h: int, side_w: int) -> tuple[np.ndarray, np.ndarray]:
    """A smooth picture with a hole in the middle: the right way of feeding a model fills it closest to the truth."""
    yy, xx = np.mgrid[0:side_h, 0:side_w].astype(np.float32)
    r = 120 + 80 * np.sin(xx / side_w * np.pi * 1.5)
    g = 90 + 100 * (yy / side_h)
    b = 160 + 60 * np.cos((xx + yy) / (side_w + side_h) * np.pi * 2)
    rgb = np.clip(np.stack([r, g, b], axis=-1), 0, 255).astype(np.uint8)
    hole = np.zeros((side_h, side_w), dtype=bool)
    hole[side_h * 3 // 8 : side_h * 5 // 8, side_w * 3 // 8 : side_w * 5 // 8] = True
    return rgb, hole


class OnnxInpainter:
    """Runs an ONNX image+mask inpainting model, whatever its layout.

    The inputs are read from the model: two inputs (image and mask) or one with four channels (image and mask
    stacked); NCHW or NHWC; uint8, float32 or float16; a fixed size or any size. The value range, which mask value
    marks the hole and whether the image must be blanked first are found once per model by filling a known
    picture each possible way and keeping the one closest to the truth; the answer is cached per model file.
    """

    def __init__(self, model_path: Path, compute_device: str = "auto", session: Any = None, calibrate: bool = True):
        self.path = Path(model_path)
        self.session = session if session is not None else _session(self.path, compute_device)
        inputs = [i for i in self.session.get_inputs()]
        if not 1 <= len(inputs) <= 2:
            raise ValueError("擦字模型需要图片和遮罩两个输入")
        self.single = len(inputs) == 1
        self.nhwc = self._is_nhwc(inputs[0].shape)
        if self.single:
            self.image_input = self.mask_input = inputs[0]
            if self._channels(inputs[0].shape) not in (4, None):
                raise ValueError("单输入的擦字模型应该是 4 个通道（图片 + 遮罩）")
        else:
            by_channels = sorted(inputs, key=lambda i: -(self._channels(i.shape) or 3))
            self.image_input, self.mask_input = by_channels[0], by_channels[1]
            for i in inputs:
                low = i.name.lower()
                if "mask" in low:
                    self.mask_input = i
                elif "image" in low or "img" in low:
                    self.image_input = i
        itype = self.image_input.type
        self.uint8 = "uint8" in itype
        self.np_dtype = np.uint8 if self.uint8 else (np.float16 if "float16" in itype else np.float32)
        h, w = self._spatial(self.image_input.shape)
        self.fixed: Optional[tuple[int, int]] = (h, w) if h and w else None
        self.family = "migan" if self.uint8 else "lama"
        self.convention = (_UINT8_CONVENTIONS if self.uint8 else _FLOAT_CONVENTIONS)[0]
        if calibrate and session is None:
            self.convention = self._load_or_calibrate()
        if not self.uint8 and self.convention["range"] == "pm1":
            self.family = "aot" if self.convention["hole"] == 1 else "mat"

    # Shapes

    @staticmethod
    def _is_nhwc(shape: list) -> bool:
        return len(shape) == 4 and isinstance(shape[-1], int) and shape[-1] in (1, 3, 4) and not (isinstance(shape[1], int) and shape[1] in (1, 3, 4))

    def _channels(self, shape: list) -> Optional[int]:
        if len(shape) != 4:
            return None
        c = shape[-1] if self._is_nhwc(shape) else shape[1]
        return c if isinstance(c, int) else None

    def _spatial(self, shape: list) -> tuple[Optional[int], Optional[int]]:
        if len(shape) != 4:
            return None, None
        h, w = (shape[1], shape[2]) if self.nhwc else (shape[2], shape[3])
        ok = lambda v: v if isinstance(v, int) and v > 0 else None  # noqa: E731
        return ok(h), ok(w)

    # Running

    def _encode_image(self, img: np.ndarray, hole: np.ndarray, conv: dict) -> np.ndarray:
        x = img.astype(np.float32)
        if conv["range"] == "01":
            x = x / 255.0
        elif conv["range"] == "pm1":
            x = x / 127.5 - 1.0
        if conv["premask"]:
            x = np.where(hole[..., None], 0.0, x)
        return x

    def _encode_mask(self, hole: np.ndarray, conv: dict) -> np.ndarray:
        top = 255.0 if self.uint8 or conv["range"] == "0255" else 1.0
        mark = hole if conv["hole"] == 1 else ~hole
        return np.where(mark, top, 0.0).astype(np.float32)

    def _layout(self, x: np.ndarray) -> np.ndarray:
        """[H,W,C] → [1,C,H,W] or [1,H,W,C]."""
        return x[None] if self.nhwc else np.transpose(x, (2, 0, 1))[None]

    def _run(self, img: np.ndarray, hole: np.ndarray, conv: dict) -> np.ndarray:
        """img uint8 [h,w,3] at the model's size, hole bool [h,w]. Returns uint8 [h,w,3]."""
        x = self._encode_image(img, hole, conv)
        m = self._encode_mask(hole, conv)[..., None]
        if self.single:
            feed = {self.image_input.name: self._layout(np.concatenate([x, m], axis=-1)).astype(self.np_dtype)}
        else:
            feed = {
                self.image_input.name: self._layout(x).astype(self.np_dtype),
                self.mask_input.name: self._layout(m).astype(self.np_dtype),
            }
        out = np.asarray(self.session.run(None, feed)[0]).astype(np.float32)
        out = out[0]
        if out.ndim == 3 and out.shape[0] in (1, 3, 4) and out.shape[-1] not in (1, 3, 4):
            out = np.transpose(out, (1, 2, 0))
        if out.shape[-1] == 1:
            out = np.repeat(out, 3, axis=-1)
        out = out[..., :3]
        lo, hi = float(out.min()), float(out.max())
        if self.uint8 or hi > 1.5:
            pass
        elif lo < -0.2:
            out = (out + 1.0) * 127.5
        else:
            out = out * 255.0
        return np.clip(out, 0, 255).astype(np.uint8)

    def _model_size(self, h: int, w: int) -> tuple[int, int]:
        if self.fixed:
            return self.fixed
        if self.uint8:
            # MI-GAN is trained at 512: larger crops are scaled down to it, smaller ones run as they are.
            return (512, 512) if max(h, w) > 512 else (h, w)
        # Free-size float models want sides divisible by 8.
        side = 512 if max(h, w) > 512 else max(64, ((max(h, w) + 7) // 8) * 8)
        return side, side

    # Calibration

    def _load_or_calibrate(self) -> dict:
        key = _model_fingerprint(self.path)
        cache: dict = {}
        if key:
            try:
                cache = json.loads(_cache_path().read_text())
            except Exception:
                cache = {}
            if key in cache:
                return cache[key]
        conv = self.calibrate()
        if key:
            cache[key] = conv
            try:
                _cache_path().parent.mkdir(parents=True, exist_ok=True)
                _cache_path().write_text(json.dumps(cache))
            except OSError:
                pass
        return conv

    def calibrate(self) -> dict:
        """Tries each way of feeding the model on a known picture and keeps the one that fills the hole best."""
        h, w = self.fixed or (256, 256)
        truth, hole = _calibration_image(h, w)
        candidates = _UINT8_CONVENTIONS if self.uint8 else _FLOAT_CONVENTIONS
        best, best_err = candidates[0], None
        # The hole is blacked out, so a model fed the wrong way cannot score well by copying the picture back.
        shown = truth.copy()
        shown[hole] = 0
        for conv in candidates:
            try:
                pred = self._run(shown, hole, conv)
            except Exception:
                continue
            err = float(np.abs(pred[hole].astype(np.int16) - truth[hole].astype(np.int16)).mean())
            if best_err is None or err < best_err - 0.5:
                best, best_err = conv, err
        if best_err is None:
            raise ValueError("这个模型不接受图片加遮罩的输入")
        return dict(best)

    def inpaint(self, rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
        """rgb uint8 [H,W,3], hole bool [H,W] (True = remove). Returns uint8 [H,W,3]; outside the hole is unchanged."""
        hole = _dilate_mask(hole)
        h, w = hole.shape
        mh, mw = self._model_size(h, w)
        img, mask = rgb, hole
        if (mh, mw) != (h, w):
            img = np.asarray(Image.fromarray(rgb).resize((mw, mh), Image.Resampling.BICUBIC))
            mask = np.asarray(Image.fromarray(hole.astype(np.uint8) * 255).resize((mw, mh), Image.Resampling.NEAREST)) > 127
        pred = self._run(img, mask, self.convention)
        if pred.shape[:2] != (h, w):
            pred = np.asarray(Image.fromarray(pred).resize((w, h), Image.Resampling.BICUBIC))
        known = rgb[~hole].astype(np.int16)
        if known.size and int(np.abs(known - known.mean(axis=1, keepdims=True)).max()) <= 8:
            # Black-and-white page: models trained on photos can tint the fill, so keep only its brightness.
            gray = pred.astype(np.float32) @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
            pred = np.repeat(np.clip(gray, 0, 255).astype(np.uint8)[..., None], 3, axis=2)
        result = rgb.copy()
        result[hole] = pred[hole]
        return result


def _load_pair(image_path: str, mask_path: str) -> tuple[np.ndarray, np.ndarray]:
    rgb = np.asarray(Image.open(image_path).convert("RGB"))
    hole = np.asarray(Image.open(mask_path).convert("L")) > 127
    return rgb, hole


def serve(model: Path, compute_device: str) -> int:
    try:
        inpainter = OnnxInpainter(model, compute_device)
    except Exception as exc:
        print(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}), flush=True)
        return 1
    print(json.dumps({"ok": True, "ready": True, "family": inpainter.family}), flush=True)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req: Dict[str, str] = json.loads(line)
            rgb, hole = _load_pair(req["image"], req["mask"])
            Image.fromarray(inpainter.inpaint(rgb, hole)).save(req["out"])
            print(json.dumps({"ok": True}), flush=True)
        except Exception as exc:
            print(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}), flush=True)
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--serve", action="store_true")
    parser.add_argument("--image")
    parser.add_argument("--mask")
    parser.add_argument("--out")
    parser.add_argument("--compute-device", default="auto")
    args = parser.parse_args()
    if args.serve:
        return serve(Path(args.model), args.compute_device)
    rgb, hole = _load_pair(args.image, args.mask)
    Image.fromarray(OnnxInpainter(Path(args.model), args.compute_device).inpaint(rgb, hole)).save(args.out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
