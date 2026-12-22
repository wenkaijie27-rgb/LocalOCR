#!/usr/bin/env python3
"""Image inpainting with ONNX models (the 擦字补画 role when the selected model is an ONNX export).

Two input layouts are recognised from the model itself:
  * fixed-size float models such as LaMa ONNX: image [1,3,S,S] in 0..1, mask [1,1,S,S] with 1 = fill;
  * MI-GAN's pipeline export: uint8 image [1,3,H,W] and uint8 mask [1,1,H,W] at any size.

`--serve` keeps one model loaded and reads JSON lines {"image", "mask", "out"} (PNG paths) on stdin,
answering {"ok": true} or {"ok": false, "error"} per line; the PDF renderer drives it that way.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Dict, Optional

import numpy as np
from PIL import Image


def _session(path: Path, compute_device: str = "auto"):
    import onnxruntime as ort

    opts = ort.SessionOptions()
    opts.log_severity_level = 3
    providers: list[Any] = ["CPUExecutionProvider"]
    if compute_device != "cpu" and "CoreMLExecutionProvider" in ort.get_available_providers():
        providers = [("CoreMLExecutionProvider", {"ModelFormat": "MLProgram", "MLComputeUnits": "ALL"}), "CPUExecutionProvider"]
    try:
        return ort.InferenceSession(str(path), sess_options=opts, providers=providers)
    except Exception:
        return ort.InferenceSession(str(path), sess_options=opts, providers=["CPUExecutionProvider"])


class OnnxInpainter:
    # MI-GAN's pipeline expects 255 where the image is kept and 0 in the hole.
    MIGAN_MASK_KEEP_VALUE = 255

    def __init__(self, model_path: Path, compute_device: str = "auto", session: Any = None):
        self.path = Path(model_path)
        self.session = session if session is not None else _session(self.path, compute_device)
        inputs = self.session.get_inputs()
        if len(inputs) != 2:
            raise ValueError("擦字模型需要两个输入（图片和遮罩）")
        by_rank = sorted(inputs, key=lambda i: -(i.shape[1] if isinstance(i.shape[1], int) else 3))
        self.image_input, self.mask_input = by_rank[0], by_rank[1]
        for i in inputs:
            low = i.name.lower()
            if "mask" in low:
                self.mask_input = i
            elif "image" in low or "img" in low:
                self.image_input = i
        self.uint8 = "uint8" in self.image_input.type
        shape = self.image_input.shape
        self.fixed: Optional[int] = shape[2] if isinstance(shape[2], int) and shape[2] > 0 else None
        self.family = "migan" if self.uint8 else "lama"

    def inpaint(self, rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
        """rgb uint8 [H,W,3], hole bool [H,W] (True = remove). Returns uint8 [H,W,3]; outside the hole is unchanged."""
        h, w = hole.shape
        if self.uint8:
            img = rgb
            mask = np.where(hole, 255 - self.MIGAN_MASK_KEEP_VALUE, self.MIGAN_MASK_KEEP_VALUE).astype(np.uint8)
            # MI-GAN is trained at 512: larger crops are scaled down to it, smaller ones run as they are.
            side = self.fixed or (512 if max(h, w) > 512 else None)
            if side:
                img = np.asarray(Image.fromarray(rgb).resize((side, side), Image.Resampling.BICUBIC))
                mask = np.asarray(Image.fromarray(mask).resize((side, side), Image.Resampling.NEAREST))
            feed = {
                self.image_input.name: np.transpose(img, (2, 0, 1))[None].astype(np.uint8),
                self.mask_input.name: mask[None, None].astype(np.uint8),
            }
            out = np.asarray(self.session.run(None, feed)[0])[0]
            pred = np.transpose(out, (1, 2, 0)).astype(np.uint8)
        else:
            size = self.fixed or 512
            img = np.asarray(Image.fromarray(rgb).resize((size, size), Image.Resampling.BICUBIC), dtype=np.float32) / 255.0
            mask = np.asarray(Image.fromarray(hole.astype(np.uint8) * 255).resize((size, size), Image.Resampling.NEAREST)) > 127
            feed = {
                self.image_input.name: np.transpose(img, (2, 0, 1))[None].astype(np.float32),
                self.mask_input.name: mask[None, None].astype(np.float32),
            }
            out = np.asarray(self.session.run(None, feed)[0])[0]
            out = np.transpose(out, (1, 2, 0))
            if float(out.max()) <= 1.5:
                out = out * 255.0
            pred = np.clip(out, 0, 255).astype(np.uint8)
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
