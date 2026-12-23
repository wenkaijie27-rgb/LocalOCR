#!/usr/bin/env python3
"""Load a freshly downloaded model and run it once on a tiny input, before the app switches to it.

  model_smoke.py --role recognizeText.fineOCR --path <snapshot dir> [--image sample.png]
  model_smoke.py --role recognizeText.layout --path <snapshot dir>
  model_smoke.py --role translate.local --path <snapshot dir>
  model_smoke.py --role recognizeText.textRegions --path <file.onnx>
  model_smoke.py --role <any> --runtime onnx --path <file.onnx>

Prints one JSON line {"ok": true} or {"ok": false, "error": "..."}; the exit code is 0 either way unless the
arguments are wrong. The check runs on the CPU where it can so it does not compete with a running job.
"""

from __future__ import annotations

import argparse
import json
import sys
import traceback
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
if str(BASE_DIR) not in sys.path:
    sys.path.insert(0, str(BASE_DIR))


def _emit(ok: bool, error: str | None = None, **extra) -> None:
    payload = {"ok": ok, **extra}
    if error:
        payload["error"] = error[-600:]
    print(json.dumps(payload, ensure_ascii=False), flush=True)


def _sample_image(path: str | None):
    from PIL import Image, ImageDraw

    if path and Path(path).is_file():
        return Image.open(path).convert("RGB")
    img = Image.new("RGB", (256, 96), "white")
    ImageDraw.Draw(img).text((12, 36), "Test 123", fill="black")
    return img


def smoke_vlm(path: str, image_path: str | None) -> None:
    from mlx_vlm import generate, load
    from mlx_vlm.prompt_utils import apply_chat_template
    from mlx_vlm.utils import load_config

    model, processor = load(path)
    config = load_config(path)
    prompt = apply_chat_template(processor, config, "OCR:", num_images=1)
    img = _sample_image(image_path)
    import tempfile

    with tempfile.TemporaryDirectory(prefix="localocr_smoke_") as d:
        png = Path(d) / "sample.png"
        img.save(png)
        generate(model, processor, prompt, image=[str(png)], max_tokens=8, verbose=False)


def smoke_layout(path: str) -> None:
    from mlx_vlm.utils import load_model

    model = load_model(Path(path))
    if hasattr(model, "eval"):
        model.eval()


def smoke_text_model(path: str) -> None:
    from mlx_lm import generate, load

    model, tokenizer = load(path)
    generate(model, tokenizer, prompt="Hello", max_tokens=4, verbose=False)


def smoke_text_regions(path: str) -> None:
    from comic_translator import create_region_detector

    detector = create_region_detector(Path(path), compute_device="cpu")
    detector.detect(_sample_image(None), score_thresh=0.3)


def smoke_inpaint(path: str) -> None:
    import numpy as np

    from onnx_inpaint import OnnxInpainter

    rgb = np.asarray(_sample_image(None).convert("RGB").resize((256, 256)))
    hole = np.zeros(rgb.shape[:2], dtype=bool)
    hole[96:160, 64:192] = True
    out = OnnxInpainter(Path(path), compute_device="cpu").inpaint(rgb, hole)
    if out.shape != rgb.shape:
        raise ValueError("输出尺寸不对")


def smoke_onnx_generic(path: str) -> None:
    import numpy as np
    import onnxruntime as ort

    session = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
    feed = {}
    for inp in session.get_inputs():
        shape = [d if isinstance(d, int) and d > 0 else 64 for d in inp.shape]
        dtype = np.int64 if "int64" in inp.type else (np.int32 if "int32" in inp.type else np.float32)
        feed[inp.name] = np.zeros(shape, dtype=dtype)
    session.run(None, feed)


def _speech_worker():
    """speech_worker.py from this folder (the app runs Python isolated, so the folder is not on the path)."""
    import importlib.util

    spec = importlib.util.spec_from_file_location("speech_worker", Path(__file__).with_name("speech_worker.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def smoke_crop_reader(path: str) -> None:
    """Loads the crop reader and reads a drawn word: it must come back right (not only run)."""
    from PIL import Image, ImageDraw, ImageFont

    from crop_reader import load_crop_reader

    reader = load_crop_reader(path)
    if reader is None:
        raise RuntimeError("不是 App 会运行的小块文字模型格式")
    font = None
    for name in ("/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc", "/System/Library/Fonts/Hiragino Sans GB.ttc"):
        if Path(name).exists():
            font = ImageFont.truetype(name, 40)
            break
    if font is None:
        reader.read(Image.new("RGB", (64, 64), "white"))
        return
    word = "テスト"
    img = Image.new("RGB", (60, 20 + 44 * len(word)), "white")
    draw = ImageDraw.Draw(img)
    for i, ch in enumerate(word):
        draw.text((10, 10 + 44 * i), ch, font=font, fill="black")
    got = reader.read(img).text
    if word not in got:
        raise RuntimeError(f"读错了测试字：{got!r}")


def smoke_aligner(path: str) -> None:
    """Loads a forced aligner and aligns a short text to two seconds of a voice-like sound."""
    import numpy as np

    worker = _speech_worker()
    t = np.arange(32000) / 16000
    clip = (0.2 * np.sin(2 * np.pi * 180 * t) * (1 + np.sin(2 * np.pi * 3 * t))).astype(np.float32)
    worker.Aligner(path, "zh").align(clip, "你好")


def smoke_speech(path: str) -> None:
    """Loads an MLX speech model and transcribes two seconds of a synthetic voice-like sound."""
    import numpy as np

    worker = _speech_worker()
    t = np.arange(32000) / 16000
    clip = (0.2 * np.sin(2 * np.pi * 180 * t) * (1 + np.sin(2 * np.pi * 3 * t))).astype(np.float32)
    flat = "".join(ch for ch in Path(path).name.lower() if ch.isalnum())
    if "forcedaligner" in flat or "forcealign" in flat:
        worker.Aligner(path, "zh").align(clip, "你好")
        return
    worker.Engine(path, None, "").transcribe(clip)


def list_architectures() -> dict:
    """Model types the installed mlx-vlm and mlx-lm can load, read from the packages themselves.

    The app compares a repository's config.json model_type with these, so the model list follows
    package updates without an app update. Nothing is imported beyond the packages' registries.
    """
    import importlib
    import importlib.metadata as meta
    import pkgutil

    def modules(package: str) -> list:
        try:
            pkg = importlib.import_module(package)
        except Exception:
            return []
        return sorted(m.name for m in pkgutil.iter_modules(pkg.__path__) if not m.name.startswith("_"))

    def remap(module: str) -> dict:
        try:
            mod = importlib.import_module(module)
        except Exception:
            return {}
        table = getattr(mod, "MODEL_REMAPPING", {}) or {}
        return {str(k).lower(): str(v) for k, v in table.items()}

    def version(dist: str) -> str:
        try:
            return meta.version(dist)
        except Exception:
            return ""

    vlm = modules("mlx_vlm.models")
    lm = modules("mlx_lm.models")
    # Shared helpers in the model folders are not architectures.
    helpers = {"base", "cache", "activations", "attention", "rope_utils", "switch_layers", "ssm", "pipeline", "mla", "linear",
               "kernels", "pooling", "interpolate", "quantized", "gated_delta", "bitlinear_layers", "mlp", "fast_ops"}
    return {
        "ok": True,
        "vlmTypes": [m for m in vlm if m not in helpers],
        "vlmRemap": remap("mlx_vlm.utils"),
        "lmTypes": [m for m in lm if m not in helpers],
        "lmRemap": remap("mlx_lm.utils"),
        "versions": f"mlx-vlm {version('mlx-vlm')} · mlx-lm {version('mlx-lm')}",
        **_speech_types(),
    }


def _speech_types() -> dict:
    try:
        info = _speech_worker().list_types(with_features=True)
    except Exception:
        return {}
    if not info.pop("ok", False):
        return {}
    return info


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--role")
    parser.add_argument("--path")
    parser.add_argument("--runtime", default="")
    parser.add_argument("--image", default=None)
    parser.add_argument("--list-architectures", action="store_true")
    args = parser.parse_args()

    if args.list_architectures:
        print(json.dumps(list_architectures()), flush=True)
        return 0
    if not args.role or not args.path:
        _emit(False, "需要 --role 和 --path")
        return 0

    if not Path(args.path).exists():
        _emit(False, f"找不到模型文件：{args.path}")
        return 0
    try:
        role = args.role
        if args.runtime == "onnx" and role == "imageRepair.inpaint":
            smoke_inpaint(args.path)
        elif role == "recognizeText.cropText":
            smoke_crop_reader(args.path)
        elif args.runtime == "onnx" and role != "recognizeText.textRegions":
            smoke_onnx_generic(args.path)
        elif role == "recognizeText.fineOCR":
            smoke_vlm(args.path, args.image)
        elif role == "recognizeText.layout":
            smoke_layout(args.path)
        elif role == "translate.local":
            smoke_text_model(args.path)
        elif role == "recognizeText.textRegions":
            smoke_text_regions(args.path)
        elif role == "speechToText.wordTimes":
            smoke_aligner(args.path)
        elif role == "speechToText.transcribe" and args.runtime == "mlx":
            smoke_speech(args.path)
        else:
            _emit(False, f"没有这个角色的检查：{role}")
            return 0
        _emit(True)
    except Exception as exc:  # report, the app decides
        _emit(False, f"{type(exc).__name__}: {exc}", trace=traceback.format_exc(limit=3)[-400:])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
