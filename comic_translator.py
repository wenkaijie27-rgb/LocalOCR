#!/usr/bin/env python3
"""Comic/Manga Translation Pipeline 2.0 (text-region detection + inpainting + CBZ + SFX strategies)."""

from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
import threading
import zipfile
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

from translator import (
    _build_cache_key,
    _cache_put,
    _call_openai_compat,
    _display_lang_name,
    translate_batch,
    translate_text,
)
from lexicon import missing_terms, parse_lexicon, presubstitute, render_llm_glossary

BASE_DIR = Path(__file__).resolve().parent
DEFAULT_MODELS_DIR = Path(os.environ.get("HF_HOME", str(BASE_DIR / "models"))).expanduser()

SUPPORTED_CBZ_IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}
SUPPORTED_CBZ_IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}
SUPPORTED_FORMATS = {"md", "txt", "json", "html", "docx", "searchable_pdf", "translated_pdf", "translated_cbz"}
_KATAKANA_RE = re.compile(r"^[\u30A0-\u30FF\u30FC\s!！?？…・ー]+$")
_EN_SFX_RE = re.compile(r"^[A-Z0-9\s!*~.\-]{1,16}$")
_CJK_RE = re.compile(r"[\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF]")
_PUNCT_ONLY_RE = re.compile(r"^[\s.,;:!?'\u201c\u201d\u2018\u2019_=+*~·•\-]+$")
_NOISE_BULLET_PREFIX_RE = re.compile(r"^[•·°*]+\s*")
_VALID_OCR_CHAR_RE = re.compile(r"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF\uAC00-\uD7AF\s.,;:!?'\u201c\u201d\u2018\u2019_=+*~·•…—–/()\[\]\-]")
_VISION_BIN = BASE_DIR / "bin" / "vision-ocr"

_DETECTOR_LOCK = threading.Lock()
_DETECTOR_CACHE: dict[tuple[str, str], Any] = {}


def _natural_sort_key(name: str) -> List[Any]:
    return [int(tok) if tok.isdigit() else tok.lower() for tok in re.split(r"(\d+)", name)]


def _existing(path: Optional[str]) -> Optional[Path]:
    """The app passes the file of the model selected for each role; "" or a missing path means the step is off."""
    if not path:
        return None
    p = Path(path).expanduser()
    return p if p.exists() else None


def get_comic_vision_status(text_regions_model: Optional[str] = None, inpaint_model: Optional[str] = None) -> dict:
    det = _existing(text_regions_model)
    lama = _existing(inpaint_model)
    coreml_ort = False
    try:
        import onnxruntime as ort
        coreml_ort = "CoreMLExecutionProvider" in ort.get_available_providers()
    except Exception:
        coreml_ort = False
    return {
        "detector_installed": det is not None,
        "detector_path": str(det) if det else None,
        "lama_installed": lama is not None,
        "lama_path": str(lama) if lama else None,
        "onnx_coreml_available": coreml_ort,
    }


def _coreml_ep_cache_dir(onnx_path: Path) -> Optional[Path]:
    try:
        st = onnx_path.stat()
        root = Path.home() / "Library" / "Caches" / "LocalOCR" / "coreml_ep"
        d = root / f"{onnx_path.stem}-{st.st_size}-{st.st_mtime_ns}"
        d.mkdir(parents=True, exist_ok=True)
        return d
    except Exception:
        return None


def _onnx_session(onnx_path: Path, compute_device: str):
    """ONNX Runtime session on the GPU/Neural Engine when available, else the CPU."""
    import onnxruntime as ort

    opts = ort.SessionOptions()
    opts.log_severity_level = 3
    available = ort.get_available_providers()
    attempts: List[List[Any]] = []
    if compute_device != "cpu" and "CoreMLExecutionProvider" in available:
        base_opts = {"ModelFormat": "MLProgram", "MLComputeUnits": "ALL"}
        cache_dir = _coreml_ep_cache_dir(onnx_path)
        if cache_dir is not None:
            # Without ModelCacheDirectory the CoreML EP recompiles the graph on every session load
            # (seconds to minutes). The cache dir name carries size+mtime, so an updated model never
            # reuses a stale compiled artefact (ORT does not detect model changes itself).
            tuned = dict(base_opts)
            tuned["ModelCacheDirectory"] = str(cache_dir)
            tuned["SpecializationStrategy"] = "FastPrediction"
            attempts.append([("CoreMLExecutionProvider", tuned), "CPUExecutionProvider"])
        attempts.append([("CoreMLExecutionProvider", base_opts), "CPUExecutionProvider"])
    attempts.append(["CPUExecutionProvider"])

    last_exc: Optional[Exception] = None
    for providers in attempts:
        try:
            return ort.InferenceSession(str(onnx_path), sess_options=opts, providers=providers)
        except Exception as exc:  # older ORT may reject newer provider options; try the next set
            last_exc = exc
    raise last_exc or RuntimeError("无法创建漫画检测器推理会话")


def _norm_box(x1: float, y1: float, x2: float, y2: float, w: int, h: int) -> Optional[List[float]]:
    """Pixel box -> [y1, x1, y2, x2] on a 0–1000 scale (the layout the pipeline uses), or None if empty."""
    norm = [
        max(0.0, min(1000.0, y1 / max(1, h) * 1000.0)),
        max(0.0, min(1000.0, x1 / max(1, w) * 1000.0)),
        max(0.0, min(1000.0, y2 / max(1, h) * 1000.0)),
        max(0.0, min(1000.0, x2 / max(1, w) * 1000.0)),
    ]
    if norm[2] <= norm[0] or norm[3] <= norm[1]:
        return None
    return norm


class ComicBubbleDetector:
    """RT-DETR style detector (labels / boxes / scores outputs, original size as a second input)."""

    family = "rtdetr"

    def __init__(self, onnx_path: Path, compute_device: str = "auto", session: Any = None):
        self.onnx_path = onnx_path
        self.compute_device = "cpu" if str(compute_device).strip().lower() == "cpu" else "auto"
        self.session = session if session is not None else _onnx_session(onnx_path, self.compute_device)
        inputs = self.session.get_inputs()
        self.image_input_name = inputs[0].name
        self.sizes_input_name = inputs[1].name if len(inputs) > 1 else None
        # Exports with a fixed input size (1280×1280 …) need exactly that; free sizes use 640.
        shape = list(inputs[0].shape or [])
        h, w = (shape[2], shape[3]) if len(shape) == 4 else (None, None)
        self.input_size = (int(w), int(h)) if isinstance(w, int) and isinstance(h, int) and w > 0 and h > 0 else (640, 640)

    def detect(self, image: Image.Image, score_thresh: float = 0.35) -> dict:
        rgb = image.convert("RGB")
        orig_w, orig_h = rgb.size
        resized = rgb.resize(self.input_size, Image.Resampling.BILINEAR)
        arr = np.asarray(resized, dtype=np.float32) / 255.0
        chw = np.transpose(arr, (2, 0, 1))[None, ...]

        feed: Dict[str, Any] = {self.image_input_name: chw}
        if self.sizes_input_name:
            feed[self.sizes_input_name] = np.array([[orig_w, orig_h]], dtype=np.int64)

        outputs = self.session.run(None, feed)
        labels = np.asarray(outputs[0]).reshape(-1)
        boxes = np.asarray(outputs[1]).reshape(-1, 4)
        scores = np.asarray(outputs[2]).reshape(-1)

        result: Dict[str, List[List[float]]] = {"bubbles": [], "text_bubbles": [], "text_free": []}
        keys = {0: "bubbles", 1: "text_bubbles", 2: "text_free"}
        for lbl, box, sc in zip(labels, boxes, scores):
            if float(sc) < score_thresh or int(lbl) not in keys:
                continue
            norm = _norm_box(*[float(v) for v in box], orig_w, orig_h)
            if norm:
                result[keys[int(lbl)]].append(norm)
        return result


# Class names of YOLO-style exports -> the three region kinds the pipeline uses (None = ignored).
def _region_kind(name: str) -> Optional[str]:
    low = name.strip().lower()
    if any(k in low for k in ("frame", "panel")):
        return None
    if any(k in low for k in ("onomatopoeia", "sfx", "free", "effect")):
        return "text_free"
    if any(k in low for k in ("bubble", "balloon")) and "text" not in low:
        return "bubbles"
    if "text" in low or "dialog" in low:
        return "text_bubbles"
    return None


def _parse_names(raw: str) -> Dict[int, str]:
    """Ultralytics stores class names in the ONNX metadata as a Python dict literal."""
    import ast

    try:
        val = ast.literal_eval(raw)
    except Exception:
        return {}
    if isinstance(val, dict):
        return {int(k): str(v) for k, v in val.items()}
    if isinstance(val, (list, tuple)):
        return {i: str(v) for i, v in enumerate(val)}
    return {}


def _nms(boxes: np.ndarray, scores: np.ndarray, iou: float = 0.5) -> List[int]:
    order = np.argsort(-scores)
    keep: List[int] = []
    while order.size:
        i = int(order[0])
        keep.append(i)
        if order.size == 1:
            break
        rest = order[1:]
        xx1 = np.maximum(boxes[i, 0], boxes[rest, 0])
        yy1 = np.maximum(boxes[i, 1], boxes[rest, 1])
        xx2 = np.minimum(boxes[i, 2], boxes[rest, 2])
        yy2 = np.minimum(boxes[i, 3], boxes[rest, 3])
        inter = np.clip(xx2 - xx1, 0, None) * np.clip(yy2 - yy1, 0, None)
        area_i = (boxes[i, 2] - boxes[i, 0]) * (boxes[i, 3] - boxes[i, 1])
        area_r = (boxes[rest, 2] - boxes[rest, 0]) * (boxes[rest, 3] - boxes[rest, 1])
        ovr = inter / np.maximum(area_i + area_r - inter, 1e-6)
        order = rest[ovr <= iou]
    return keep


class YOLORegionDetector:
    """YOLO-style exports: one letterboxed image in, one box tensor out.

    Handles the three layouts seen in manga detectors:
      * YOLOv5 style [1, N, 5 + classes] (cx, cy, w, h, objectness, class scores), e.g. comic-text-detector;
      * YOLOv8/11 raw [1, 4 + classes (+ mask coeffs), N] (cx, cy, w, h, class scores);
      * end-to-end exports [1, N, 6 (+ mask coeffs)] (x1, y1, x2, y2, score, class), e.g. YOLO26.
    Class names come from the ONNX metadata when present.
    """

    family = "yolo"

    # comic-text-detector has no names in its metadata; its block classes are both text.
    _FALLBACK_NAMES = {0: "text", 1: "text"}

    def __init__(self, onnx_path: Path, compute_device: str = "auto", session: Any = None):
        self.onnx_path = onnx_path
        self.compute_device = "cpu" if str(compute_device).strip().lower() == "cpu" else "auto"
        self.session = session if session is not None else _onnx_session(onnx_path, self.compute_device)
        inp = self.session.get_inputs()[0]
        self.input_name = inp.name
        shape = list(inp.shape)
        meta = self.session.get_modelmeta().custom_metadata_map or {}
        self.size = int(shape[2]) if len(shape) == 4 and isinstance(shape[2], int) else self._trained_size(meta.get("imgsz", ""))
        self.names = _parse_names(meta.get("names", "")) or dict(self._FALLBACK_NAMES)
        self.mask_coeffs = 32 if len(self.session.get_outputs()) > 1 and any(
            len(o.shape) == 4 and o.shape[1] == 32 for o in self.session.get_outputs()[1:]
        ) else 0

    @staticmethod
    def _trained_size(raw: str) -> int:
        """Dynamic-size exports record the training size (e.g. "[1280, 1280]"); 1024 otherwise."""
        import ast

        try:
            val = ast.literal_eval(raw)
            size = int(val[0] if isinstance(val, (list, tuple)) else val)
            return size if 256 <= size <= 2048 else 1024
        except Exception:
            return 1024

    def _letterbox(self, rgb: Image.Image) -> Tuple[np.ndarray, float, int, int]:
        w, h = rgb.size
        scale = min(self.size / w, self.size / h)
        nw, nh = max(1, round(w * scale)), max(1, round(h * scale))
        canvas = Image.new("RGB", (self.size, self.size), (114, 114, 114))
        pad_x, pad_y = (self.size - nw) // 2, (self.size - nh) // 2
        canvas.paste(rgb.resize((nw, nh), Image.Resampling.BILINEAR), (pad_x, pad_y))
        arr = np.asarray(canvas, dtype=np.float32) / 255.0
        return np.transpose(arr, (2, 0, 1))[None, ...], scale, pad_x, pad_y

    def _decode(self, out: np.ndarray, score_thresh: float) -> List[Tuple[List[float], float, int]]:
        """Rows of (x1, y1, x2, y2) in letterboxed pixels, score, class."""
        a = np.asarray(out)[0]
        nc = len(self.names)
        rows: List[Tuple[List[float], float, int]] = []
        if a.ndim != 2:
            return rows
        # YOLOv8/11 raw output is channels-first: [4 + nc (+32), anchors].
        if a.shape[0] < a.shape[1] and a.shape[0] in (4 + nc, 4 + nc + self.mask_coeffs):
            a = a.T
            cls = a[:, 4:4 + nc]
            ids = cls.argmax(1)
            scores = cls.max(1)
            xyxy = np.stack([a[:, 0] - a[:, 2] / 2, a[:, 1] - a[:, 3] / 2, a[:, 0] + a[:, 2] / 2, a[:, 1] + a[:, 3] / 2], 1)
            sel = scores >= score_thresh
            return self._nms_rows(xyxy[sel], scores[sel], ids[sel])
        width = a.shape[1] - self.mask_coeffs
        if width == 6:
            # End-to-end export: already filtered, no NMS needed.
            for r in a:
                if float(r[4]) >= score_thresh:
                    rows.append(([float(v) for v in r[:4]], float(r[4]), int(r[5])))
            return rows
        if width >= 6:
            obj = a[:, 4]
            cls = a[:, 5:width]
            ids = cls.argmax(1)
            scores = obj * cls.max(1)
            xyxy = np.stack([a[:, 0] - a[:, 2] / 2, a[:, 1] - a[:, 3] / 2, a[:, 0] + a[:, 2] / 2, a[:, 1] + a[:, 3] / 2], 1)
            sel = scores >= score_thresh
            return self._nms_rows(xyxy[sel], scores[sel], ids[sel])
        return rows

    @staticmethod
    def _nms_rows(xyxy: np.ndarray, scores: np.ndarray, ids: np.ndarray) -> List[Tuple[List[float], float, int]]:
        rows: List[Tuple[List[float], float, int]] = []
        for c in np.unique(ids):
            idx = np.where(ids == c)[0]
            for k in _nms(xyxy[idx], scores[idx]):
                i = idx[k]
                rows.append(([float(v) for v in xyxy[i]], float(scores[i]), int(c)))
        return rows

    def detect(self, image: Image.Image, score_thresh: float = 0.35) -> dict:
        rgb = image.convert("RGB")
        w, h = rgb.size
        tensor, scale, pad_x, pad_y = self._letterbox(rgb)
        outputs = self.session.run(None, {self.input_name: tensor})
        result: Dict[str, List[List[float]]] = {"bubbles": [], "text_bubbles": [], "text_free": []}
        for (x1, y1, x2, y2), _score, cls in self._decode(outputs[0], score_thresh):
            kind = _region_kind(self.names.get(cls, ""))
            if kind is None:
                continue
            norm = _norm_box((x1 - pad_x) / scale, (y1 - pad_y) / scale, (x2 - pad_x) / scale, (y2 - pad_y) / scale, w, h)
            if norm:
                result[kind].append(norm)
        return result


def create_region_detector(onnx_path: Path, compute_device: str = "auto"):
    """The detector class that reads this export, chosen from its inputs and outputs."""
    device = "cpu" if str(compute_device).strip().lower() == "cpu" else "auto"
    session = _onnx_session(Path(onnx_path), device)
    names = {o.name.lower() for o in session.get_outputs()}
    if len(session.get_inputs()) > 1 or {"labels", "boxes", "scores"} <= names:
        return ComicBubbleDetector(Path(onnx_path), device, session=session)
    return YOLORegionDetector(Path(onnx_path), device, session=session)


def clear_comic_detector_cache() -> None:
    with _DETECTOR_LOCK:
        _DETECTOR_CACHE.clear()


def create_worker_comic_detector(onnx_path: Path, compute_device: str = "auto"):
    return create_region_detector(onnx_path, compute_device=compute_device)


def get_comic_detector(
    model_path: Optional[str] = None,
    compute_device: Optional[str] = None,
):
    """Detector for the selected text-region model, cached per file and device (None = step skipped)."""
    model_path = _existing(model_path)
    if not model_path:
        return None
    eff_device = "cpu" if (compute_device or os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto")).strip().lower() == "cpu" else "auto"
    key = (str(model_path), eff_device)
    with _DETECTOR_LOCK:
        if key not in _DETECTOR_CACHE:
            _DETECTOR_CACHE[key] = create_region_detector(model_path, compute_device=eff_device)
        return _DETECTOR_CACHE[key]


def _box_iou(a: List[float], b: List[float]) -> float:
    iy0 = max(a[0], b[0])
    ix0 = max(a[1], b[1])
    iy1 = min(a[2], b[2])
    ix1 = min(a[3], b[3])
    if iy1 <= iy0 or ix1 <= ix0:
        return 0.0
    inter = (iy1 - iy0) * (ix1 - ix0)
    area_a = max(1.0, (a[2] - a[0]) * (a[3] - a[1]))
    area_b = max(1.0, (b[2] - b[0]) * (b[3] - b[1]))
    return inter / max(1.0, area_a + area_b - inter)


def _containment(inner: List[float], outer: List[float]) -> float:
    iy0 = max(inner[0], outer[0])
    ix0 = max(inner[1], outer[1])
    iy1 = min(inner[2], outer[2])
    ix1 = min(inner[3], outer[3])
    if iy1 <= iy0 or ix1 <= ix0:
        return 0.0
    inter = (iy1 - iy0) * (ix1 - ix0)
    area_inner = max(1.0, (inner[2] - inner[0]) * (inner[3] - inner[1]))
    return inter / area_inner


def _sample_border_stats(page_arr: Optional[np.ndarray], bbox: List[float]) -> Tuple[float, float]:
    """Return (border_std_avg, border_mean_lum_0_to_1)."""
    if page_arr is None or page_arr.size == 0:
        return (10.0, 0.95)
    h, w = page_arr.shape[:2]
    y0 = max(0, min(h - 2, int(bbox[0] / 1000.0 * h)))
    x0 = max(0, min(w - 2, int(bbox[1] / 1000.0 * w)))
    y1 = max(y0 + 2, min(h, int(bbox[2] / 1000.0 * h)))
    x1 = max(x0 + 2, min(w, int(bbox[3] / 1000.0 * w)))
    pad = 4
    ry0, rx0 = max(0, y0 - pad), max(0, x0 - pad)
    ry1, rx1 = min(h, y1 + pad), min(w, x1 + pad)
    crop = page_arr[ry0:ry1, rx0:rx1]
    if crop.shape[0] < 4 or crop.shape[1] < 4:
        return (10.0, 0.95)
    ring = np.concatenate([
        crop[:2, :, :3].reshape(-1, 3),
        crop[-2:, :, :3].reshape(-1, 3),
        crop[:, :2, :3].reshape(-1, 3),
        crop[:, -2:, :3].reshape(-1, 3),
    ], axis=0)
    std_avg = float(np.mean(np.std(ring, axis=0)))
    lum = float(np.mean(ring)) / 255.0
    return (std_avg, lum)


def infer_tone(orig_text: str, translated_text: str, region_type: str) -> str:
    if region_type == "sfx":
        return "sfx"
    if region_type == "narration":
        return "narration"
    t = orig_text.strip()
    tr = translated_text.strip()
    if "!" in t or "！" in t or (len(t) >= 4 and t.upper() == t and any(c.isalpha() for c in t)):
        return "shout"
    if t.endswith("…") or t.endswith("...") or tr.endswith("…"):
        return "whisper"
    return "normal"


def is_likely_sfx(text: str, bbox: List[float], border_std: float, border_lum: float) -> bool:
    clean = text.strip()
    if not clean:
        return False
    words = [w for w in re.split(r"\s+", clean) if w]
    # Multi-word narration / notebook messages / long sentences are NEVER SFX
    if len(words) >= 3 or len(clean) > 18:
        return False
    if _KATAKANA_RE.match(clean) and len(clean) <= 12:
        return True
    if _EN_SFX_RE.match(clean) and len(words) <= 2 and (border_std >= 18.0 or border_lum < 0.88):
        return True
    # Textured/dark artwork with very short isolated text -> floating SFX
    if border_std >= 24.0 and border_lum < 0.80 and len(clean) <= 12 and len(words) <= 2:
        return True
    return False


def _join_comic_lines(lines: List[dict]) -> str:
    """Sort OCR lines in reading order within a bubble/box and join cleanly with hyphenation repair."""
    if not lines:
        return ""
    vert_votes = sum(1 for l in lines if l.get("is_vertical"))
    is_vert = vert_votes > len(lines) / 2.0
    if is_vert:
        # Column-clustered right-to-left, top-to-bottom
        ordered = sorted(lines, key=lambda l: (-round(((l["bbox"][1] + l["bbox"][3]) * 0.5) / 35.0), l["bbox"][0]))
        return "".join(str(l.get("text", "")).strip() for l in ordered if str(l.get("text", "")).strip())

    ordered = sorted(lines, key=lambda l: (((l["bbox"][0] + l["bbox"][2]) * 0.5), l["bbox"][1]))
    parts: List[str] = []
    for l in ordered:
        t = str(l.get("text", "")).strip()
        if not t:
            continue
        if parts and parts[-1].endswith("-") and len(parts[-1]) >= 2 and parts[-1][-2].isalpha():
            parts[-1] = parts[-1][:-1] + t
        else:
            parts.append(t)
    if any(_CJK_RE.search(p) for p in parts):
        return "".join(parts)
    return re.sub(r"\s+", " ", " ".join(parts)).strip()


def _union_bbox(boxes: List[List[float]]) -> List[float]:
    return [
        min(b[0] for b in boxes),
        min(b[1] for b in boxes),
        max(b[2] for b in boxes),
        max(b[3] for b in boxes),
    ]


def _center_inside(inner: List[float], outer: List[float], margin: float = 8.0) -> bool:
    cy = 0.5 * (inner[0] + inner[2])
    cx = 0.5 * (inner[1] + inner[3])
    return (outer[0] - margin) <= cy <= (outer[2] + margin) and (outer[1] - margin) <= cx <= (outer[3] + margin)


def _clean_ocr_text(raw: str) -> str:
    txt = _NOISE_BULLET_PREFIX_RE.sub("", (raw or "").strip()).strip()
    if not txt or _PUNCT_ONLY_RE.match(txt):
        return ""
    valid_cnt = len(_VALID_OCR_CHAR_RE.findall(txt))
    if len(txt) > 0 and (valid_cnt / len(txt)) < 0.55:
        return ""
    return txt


def _overlap_min_ratio(a: List[float], b: List[float]) -> float:
    iy0 = max(a[0], b[0])
    ix0 = max(a[1], b[1])
    iy1 = min(a[2], b[2])
    ix1 = min(a[3], b[3])
    if iy1 <= iy0 or ix1 <= ix0:
        return 0.0
    inter = (iy1 - iy0) * (ix1 - ix0)
    area_a = max(1.0, (a[2] - a[0]) * (a[3] - a[1]))
    area_b = max(1.0, (b[2] - b[0]) * (b[3] - b[1]))
    return inter / min(area_a, area_b)


def _prune_parent_boxes(boxes: List[List[float]]) -> List[List[float]]:
    """Drop huge enclosing text_free boxes that merely wrap >=2 distinct sub-boxes."""
    if len(boxes) <= 2:
        return boxes
    pruned: List[List[float]] = []
    for i, big in enumerate(boxes):
        children = [
            j for j, small in enumerate(boxes)
            if i != j and _containment(small, big) >= 0.72 and ((small[2] - small[0]) * (small[3] - small[1])) < 0.75 * ((big[2] - big[0]) * (big[3] - big[1]))
        ]
        if len(children) >= 2:
            continue
        pruned.append(big)
    return pruned


def _ocr_single_crop(page_image: Image.Image, norm_box: List[float], tmp_dir: Path, idx: int) -> str:
    if not _VISION_BIN.is_file():
        return ""
    w, h = page_image.size
    y0, x0, y1, x1 = norm_box
    py0 = max(0, int(y0 / 1000.0 * h) - 6)
    px0 = max(0, int(x0 / 1000.0 * w) - 6)
    py1 = min(h, int(y1 / 1000.0 * h) + 6)
    px1 = min(w, int(x1 / 1000.0 * w) + 6)
    if py1 - py0 < 14 or px1 - px0 < 14:
        return ""
    crop_path = tmp_dir / f"crop_{idx}.png"
    page_image.crop((px0, py0, px1, py1)).save(crop_path)
    proc = subprocess.run(
        [str(_VISION_BIN), str(crop_path), "--lang", "auto", "--stream-pages"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return ""
    for line in proc.stdout.splitlines():
        s = line.strip()
        if s.startswith("{"):
            try:
                ev = json.loads(s)
                lines = ev.get("lines") or []
                if lines:
                    return _clean_ocr_text(_join_comic_lines(lines))
                return _clean_ocr_text(str(ev.get("text", "")))
            except Exception:
                return ""
    return ""


def _parse_vision_page_event(ev: dict) -> str:
    lines = ev.get("lines") or []
    if lines:
        return _clean_ocr_text(_join_comic_lines(lines))
    return _clean_ocr_text(str(ev.get("text", "")))


def _ocr_crops_batch(page_image: Image.Image, norm_boxes: List[List[float]], tmp_dir: Path) -> List[str]:
    """OCR many bubble crops with ONE vision-ocr process (was one process per crop).

    vision-ocr --stream-pages emits one `page` JSON line per input image, in argument order.
    If the batch run fails part-way, the crops without a result fall back to the per-crop path.
    """
    results: List[str] = [""] * len(norm_boxes)
    if not norm_boxes or not _VISION_BIN.is_file():
        return results
    w, h = page_image.size
    jobs: List[Tuple[int, Path]] = []
    for idx, norm_box in enumerate(norm_boxes):
        y0, x0, y1, x1 = norm_box
        py0 = max(0, int(y0 / 1000.0 * h) - 6)
        px0 = max(0, int(x0 / 1000.0 * w) - 6)
        py1 = min(h, int(y1 / 1000.0 * h) + 6)
        px1 = min(w, int(x1 / 1000.0 * w) + 6)
        if py1 - py0 < 14 or px1 - px0 < 14:
            continue
        crop_path = tmp_dir / f"crop_{idx:04d}.png"
        page_image.crop((px0, py0, px1, py1)).save(crop_path, compress_level=1)
        jobs.append((idx, crop_path))
    if not jobs:
        return results
    events: List[dict] = []
    try:
        proc = subprocess.run(
            [str(_VISION_BIN), *[str(p) for _, p in jobs], "--lang", "auto", "--stream-pages"],
            capture_output=True,
            text=True,
            check=False,
        )
        for line in proc.stdout.splitlines():
            s = line.strip()
            if not s.startswith("{"):
                continue
            try:
                ev = json.loads(s)
            except Exception:
                continue
            if ev.get("event", "page") == "page":
                events.append(ev)
    except Exception:
        events = []
    for (idx, _), ev in zip(jobs, events):
        results[idx] = _parse_vision_page_event(ev)
    # Batch aborted early (vision-ocr exits on the first unreadable file): finish the rest one by one.
    for j in range(len(events), len(jobs)):
        idx, _ = jobs[j]
        results[idx] = _ocr_single_crop(page_image, norm_boxes[idx], tmp_dir, 10000 + idx)
    return results


def _deduplicate_blocks(blocks: List[dict]) -> List[dict]:
    """Remove duplicate or significantly overlapping blocks so translations never stack on top of each other."""
    kept: List[dict] = []
    # Prefer ogkalu container-backed blocks first, then cleaner/compact boxes
    ordered = sorted(
        blocks,
        key=lambda b: (
            1 if b.get("from_detector") else 0,
            1 if b.get("bubble_bbox") else 0,
            len(b["text"]),
        ),
        reverse=True,
    )
    for blk in ordered:
        duplicate = False
        for existing in kept:
            if _overlap_min_ratio(blk["bbox"], existing["bbox"]) >= 0.30:
                duplicate = True
                break
        if not duplicate:
            kept.append(blk)
    kept.sort(key=lambda b: (b["bbox"][0], b["bbox"][1]))
    return kept


def classify_page_blocks(
    raw_blocks: List[dict],
    page_image: Optional[Image.Image] = None,
    detector: Any = None,
    raw_lines: Optional[List[dict]] = None,
) -> List[dict]:
    """Merge Vision OCR lines cleanly into ogkalu bubbles/containers & classify bubble/narration/sfx."""
    detections = detector.detect(page_image, score_thresh=0.30) if (detector is not None and page_image is not None) else None
    page_arr = np.asarray(page_image.convert("RGB")) if page_image is not None else None

    clean_lines: List[dict] = []
    for l in (raw_lines or []):
        t = _clean_ocr_text(str(l.get("text", "")))
        bb = l.get("bbox", [])
        if t and len(bb) == 4:
            clean_lines.append({"text": t, "bbox": [float(v) for v in bb], "is_vertical": bool(l.get("is_vertical", False))})

    clean_blocks: List[dict] = []
    for b in raw_blocks:
        t = _clean_ocr_text(str(b.get("text", "")))
        bb = b.get("bbox", [])
        if t and len(bb) == 4:
            clean_blocks.append({"text": t, "bbox": [float(v) for v in bb], "is_bubble": bool(b.get("is_bubble", False))})

    candidate_items: List[dict] = []

    if detections is not None and (clean_lines or clean_blocks):
        lines_src = clean_lines if clean_lines else clean_blocks
        used_line_idxs: set[int] = set()

        # 1. Bubble containers
        containers: List[Tuple[List[float], Optional[List[float]]]] = []
        for bub in detections["bubbles"]:
            containers.append((bub, bub))
        for tb in detections["text_bubbles"]:
            if not any(_containment(tb, bub) >= 0.45 or _box_iou(tb, bub) >= 0.25 for bub in detections["bubbles"]):
                containers.append((tb, tb))

        pruned_free = _prune_parent_boxes(detections["text_free"])
        uncovered_boxes: List[Tuple[List[float], str]] = []

        for match_box, outer_bub in containers:
            grouped_lines: List[dict] = []
            for idx, l in enumerate(lines_src):
                if idx in used_line_idxs:
                    continue
                if _containment(l["bbox"], match_box) >= 0.55:
                    grouped_lines.append(l)
                    used_line_idxs.add(idx)
            if grouped_lines:
                u_box = _union_bbox([l["bbox"] for l in grouped_lines])
                cov_h = (u_box[2] - u_box[0]) / max(1.0, match_box[2] - match_box[0])
                joined = _clean_ocr_text(_join_comic_lines(grouped_lines))
                if joined and cov_h >= 0.40:
                    candidate_items.append({
                        "text": joined,
                        "bbox": u_box,
                        "bubble_bbox": outer_bub,
                        "force_type": "bubble",
                        "from_detector": True,
                    })
                else:
                    uncovered_boxes.append((match_box, "bubble"))
            else:
                uncovered_boxes.append((match_box, "bubble"))

        # 2. Isolated text_free boxes (requiring strict >=0.55 line containment & >=0.45 vertical coverage)
        for tf in pruned_free:
            grouped_free: List[dict] = []
            for idx, l in enumerate(lines_src):
                if idx in used_line_idxs:
                    continue
                if _containment(l["bbox"], tf) >= 0.55:
                    grouped_free.append(l)
                    used_line_idxs.add(idx)
            if grouped_free:
                u_box = _union_bbox([l["bbox"] for l in grouped_free])
                cov_h = (u_box[2] - u_box[0]) / max(1.0, tf[2] - tf[0])
                joined = _clean_ocr_text(_join_comic_lines(grouped_free))
                if joined and cov_h >= 0.45:
                    candidate_items.append({
                        "text": joined,
                        "bbox": u_box,
                        "bubble_bbox": None,
                        "force_type": "free",
                        "from_detector": True,
                    })
                else:
                    uncovered_boxes.append((tf, "free"))
            else:
                uncovered_boxes.append((tf, "free"))

        # 3. Crop & OCR any ogkalu box whose full height wasn't cleanly covered by full-page Vision lines
        if uncovered_boxes and page_image is not None:
            with tempfile.TemporaryDirectory(prefix="localocr_crop_ocr_") as crop_tmp_str:
                crop_tmp = Path(crop_tmp_str)
                pending = [
                    (ubox, ukind)
                    for ubox, ukind in uncovered_boxes
                    if not any(_box_iou(ubox, c["bbox"]) >= 0.45 for c in candidate_items)
                ]
                crop_texts = _ocr_crops_batch(page_image, [b for b, _ in pending], crop_tmp)
                for (ubox, ukind), crop_txt in zip(pending, crop_texts):
                    # Same order-dependent suppression as before: a crop accepted earlier hides later overlaps.
                    if any(_box_iou(ubox, c["bbox"]) >= 0.45 for c in candidate_items):
                        continue
                    if crop_txt:
                        candidate_items.append({
                            "text": crop_txt,
                            "bbox": ubox,
                            "bubble_bbox": ubox if ukind == "bubble" else None,
                            "force_type": ukind,
                            "from_detector": True,
                        })

        # 4. Leftover unused Vision lines clustered cleanly (non-gutter-jumping) before unmatched clean_blocks
        existing_boxes = [c["bbox"] for c in candidate_items]
        if clean_lines:
            leftover_lines = []
            for idx, l in enumerate(lines_src):
                if idx in used_line_idxs:
                    continue
                if any(
                    _containment(l["bbox"], eb) >= 0.45 or _overlap_min_ratio(l["bbox"], eb) >= 0.30
                    for eb in existing_boxes
                ):
                    continue
                leftover_lines.append(l)
            leftover_lines.sort(key=lambda l: (l["bbox"][0], l["bbox"][1]))
            clusters: List[List[dict]] = []
            for l in leftover_lines:
                ly0, lx0, ly1, lx1 = l["bbox"]
                lw = max(1.0, lx1 - lx0)
                lh = max(1.0, ly1 - ly0)
                best_cluster = None
                for cl in clusters:
                    cb = _union_bbox([x["bbox"] for x in cl])
                    cy0, cx0, cy1, cx1 = cb
                    cw = max(1.0, cx1 - cx0)
                    avg_lh = sum(max(1.0, x["bbox"][2] - x["bbox"][0]) for x in cl) / len(cl)
                    v_gap = ly0 - cy1
                    if v_gap > 1.35 * avg_lh or ly1 < cy0 - 0.5 * avg_lh:
                        continue
                    h_overlap = max(0.0, min(cx1, lx1) - max(cx0, lx0))
                    h_gap = max(0.0, max(cx0 - lx1, lx0 - cx1))
                    if h_overlap <= 0.20 * min(cw, lw) and h_gap > 0.45 * avg_lh:
                        continue
                    u_w = max(cx1, lx1) - min(cx0, lx0)
                    if u_w > max(cw, lw) * 1.45:
                        continue
                    best_cluster = cl
                    break
                if best_cluster is not None:
                    best_cluster.append(l)
                else:
                    clusters.append([l])
            for cl in clusters:
                u_box = _union_bbox([x["bbox"] for x in cl])
                joined = _clean_ocr_text(_join_comic_lines(cl))
                if joined:
                    candidate_items.append({
                        "text": joined,
                        "bbox": u_box,
                        "bubble_bbox": None,
                        "force_type": "auto",
                        "from_detector": False,
                    })
                    existing_boxes.append(u_box)

        for blk in clean_blocks:
            if any(_overlap_min_ratio(blk["bbox"], eb) >= 0.30 for eb in existing_boxes):
                continue
            candidate_items.append({
                "text": blk["text"],
                "bbox": blk["bbox"],
                "bubble_bbox": None,
                "force_type": "auto" if not blk["is_bubble"] else "bubble",
                "from_detector": False,
            })
    else:
        for blk in clean_blocks:
            candidate_items.append({
                "text": blk["text"],
                "bbox": blk["bbox"],
                "bubble_bbox": None,
                "force_type": "bubble" if blk["is_bubble"] else "auto",
                "from_detector": False,
            })

    enriched: List[dict] = []
    for item in _deduplicate_blocks(candidate_items):
        text = item["text"]
        bbox = item["bbox"]
        b_std, b_lum = _sample_border_stats(page_arr, bbox)
        matched_bubble = item.get("bubble_bbox")
        ft = item.get("force_type", "auto")

        if ft == "bubble":
            region_type = "bubble"
        elif ft == "free":
            region_type = "sfx" if is_likely_sfx(text, bbox, b_std, b_lum) else "narration"
        else:
            if is_likely_sfx(text, bbox, b_std, b_lum):
                region_type = "sfx"
            elif b_std < 22.0 and b_lum > 0.72:
                region_type = "bubble"
            else:
                region_type = "narration"

        enriched.append({
            "text": text,
            "bbox": bbox,
            "bubble_bbox": matched_bubble,
            "region_type": region_type,
            "is_bubble": region_type == "bubble",
            "border_std": b_std,
        })

    return enriched


def _parse_comic_json_response(raw: str, count: int) -> Optional[Dict[int, Tuple[str, Optional[str]]]]:
    cleaned = raw.strip()
    m = re.search(r"\[[\s\S]*\]", cleaned)
    if not m:
        return None
    try:
        items = json.loads(m.group(0))
    except Exception:
        return None
    if not isinstance(items, list):
        return None
    result: Dict[int, Tuple[str, Optional[str]]] = {}
    for entry in items:
        if not isinstance(entry, dict):
            continue
        idx = entry.get("id")
        txt = str(entry.get("t", entry.get("translation", ""))).strip()
        tone = entry.get("tone")
        if isinstance(idx, int) and 1 <= idx <= count and txt:
            result[idx - 1] = (txt, str(tone).lower() if tone else None)
    return result if len(result) >= max(1, count // 2) else None


def _translate_page_llm_structured(
    blocks: List[dict],
    prev_summary: str,
    target_lang: str,
    glossary: Optional[str],
    api_base_url: Optional[str],
    api_key: Optional[str],
    api_model: Optional[str],
) -> Optional[List[Tuple[str, str]]]:
    """Translate a page of comic blocks with whole-page dialogue context + tone tags via BYOK OpenAI-Compat."""
    if not blocks:
        return []
    payload_items = [
        {"id": idx + 1, "type": b["region_type"], "text": b["text"]}
        for idx, b in enumerate(blocks)
    ]
    sys_prompt = (
        f"You are a senior manga/comic localization translator translating into {_display_lang_name(target_lang)}.\n"
        "Translate each entry vividly with natural dialogue rhythm; localize SFX/onomatopoeia naturally rather than stiff literalism.\n"
        "Return ONLY a JSON array of objects matching each id: "
        '[{"id": 1, "t": "translated text", "tone": "normal|shout|whisper|narration|sfx"}].'
    )
    # Domain lexicon / 作品档案: only the names & terms this page mentions.
    lex = parse_lexicon(glossary)
    if lex is not None:
        block = render_llm_glossary(lex.match("\n".join(b["text"] for b in blocks)), target_lang)
        if block:
            sys_prompt += "\n" + block
    user_parts = []
    if prev_summary:
        user_parts.append(f"[PREVIOUS_PAGES_CONTEXT]\n{prev_summary}\n")
    user_parts.append("[CURRENT_PAGE_PANELS]\n" + json.dumps(payload_items, ensure_ascii=False))
    raw = _call_openai_compat(
        sys_prompt=sys_prompt,
        user_prompt="\n".join(user_parts),
        api_base_url=api_base_url,
        api_key=api_key,
        api_model=api_model,
    )
    parsed = _parse_comic_json_response(raw, len(blocks))
    if not parsed:
        return None
    out: List[Tuple[str, str]] = []
    for idx, b in enumerate(blocks):
        if idx in parsed:
            tr_txt, tone_val = parsed[idx]
            eff_tone = tone_val if tone_val in {"normal", "shout", "whisper", "narration", "sfx"} else infer_tone(b["text"], tr_txt, b["region_type"])
            # Stage B: cross-page consistency — a name translated differently from the lexicon is retried
            # with the canonical rendering pre-substituted.
            if lex is not None and missing_terms(b["text"], tr_txt, lex, target_lang):
                try:
                    fixed = translate_text(
                        presubstitute(b["text"], lex, target_lang),
                        target_lang=target_lang,
                        engine="openai_compat",
                        glossary=glossary,
                        persona="comic",
                        api_base_url=api_base_url,
                        api_key=api_key,
                        api_model=api_model,
                    )["translated_text"]
                    if len(missing_terms(b["text"], fixed, lex, target_lang)) < len(missing_terms(b["text"], tr_txt, lex, target_lang)):
                        tr_txt = fixed
                except Exception:
                    pass
            out.append((tr_txt, eff_tone))
        else:
            return None
    return out


def prepare_comic_translation_payload(
    page_blocks_by_page: List[List[dict]],
    target_lang: str = "zh-Hans",
    engine: str = "google",
    model_id: Optional[str] = None,
    glossary: Optional[str] = None,
    persona: str = "comic",
    custom_persona_prompt: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    sfx_strategy: str = "side_note",
    vertical_typesetting: bool = True,
    progress_cb: Optional[Callable[[str, int, int], None]] = None,
    cancel_check: Optional[Callable[[], bool]] = None,
) -> dict:
    """Translate classified comic blocks across pages and build JSON payload for Swift translated-pdf."""
    eff_sfx = sfx_strategy if sfx_strategy in {"side_note", "skip", "replace"} else "side_note"
    eff_glossary = (glossary or "").strip() or None

    active_per_page: List[List[dict]] = []
    for blocks in page_blocks_by_page:
        filtered: List[dict] = []
        for b in blocks:
            rt = b.get("region_type")
            if eff_sfx == "skip" and rt == "sfx":
                continue
            if rt == "sfx":
                bb = b.get("bbox", [0, 0, 0, 0])
                h_norm = (bb[2] - bb[0]) if len(bb) == 4 else 999.0
                txt_s = str(b.get("text", "")).strip()
                alnum_ascii = re.sub(r"[^A-Za-z0-9]", "", txt_s)
                if h_norm < 22.0 and re.fullmatch(r"[A-Za-z0-9\-!?.'\"~ ]{1,4}", txt_s) and len(alnum_ascii) <= 3:
                    continue
            filtered.append(b)
        active_per_page.append(filtered)

    total_blocks = sum(len(b) for b in active_per_page)
    results_per_page: List[List[Tuple[str, str]]] = [[] for _ in active_per_page]

    if engine == "openai_compat" and total_blocks > 0:
        # Whole-page contextual scanlation with rolling 2-page history + SQLite TM cache
        recent_pages_dialogue: List[str] = []
        done_count = 0
        for p_idx, blocks in enumerate(active_per_page):
            if cancel_check and cancel_check():
                raise RuntimeError("任务已停止")
            if not blocks:
                continue
            prev_summary = " | ".join(recent_pages_dialogue[-2:])
            page_res: Optional[List[Tuple[str, str]]] = None

            # Check TM hits for all blocks on this page when persona == comic and no extra drift
            try:
                page_res = _translate_page_llm_structured(
                    blocks=blocks,
                    prev_summary=prev_summary,
                    target_lang=target_lang,
                    glossary=eff_glossary,
                    api_base_url=api_base_url,
                    api_key=api_key,
                    api_model=api_model,
                )
            except Exception:
                page_res = None

            if page_res is None:
                tr_list, _ = translate_batch(
                    [b["text"] for b in blocks],
                    target_lang=target_lang,
                    engine=engine,
                    model_id=model_id,
                    glossary=eff_glossary,
                    persona=persona or "comic",
                    custom_persona_prompt=custom_persona_prompt,
                    api_base_url=api_base_url,
                    api_key=api_key,
                    api_model=api_model,
                    cancel_check=cancel_check,
                )
                page_res = [
                    (tr, infer_tone(b["text"], tr, b["region_type"]))
                    for b, tr in zip(blocks, tr_list)
                ]
            else:
                # Persist page lines into SQLite TM store
                model_tag = (api_model or "").strip()
                for b, (tr, _) in zip(blocks, page_res):
                    _cache_put(
                        _build_cache_key(engine, model_tag, target_lang, persona or "comic", eff_glossary, b["text"]),
                        tr,
                        use_tm=True,
                    )

            results_per_page[p_idx] = page_res
            page_snippet = "; ".join(f"{b['text']} -> {tr}" for b, (tr, _) in zip(blocks[:5], page_res[:5]))
            if page_snippet:
                recent_pages_dialogue.append(page_snippet[:320])
            done_count += len(blocks)
            if progress_cb:
                progress_cb("正在结合上下文精翻漫画面板", done_count, max(1, total_blocks))
    elif total_blocks > 0:
        flat_texts: List[str] = []
        slots: List[Tuple[int, int]] = []
        for p_idx, blocks in enumerate(active_per_page):
            for b_idx, blk in enumerate(blocks):
                flat_texts.append(blk["text"])
                slots.append((p_idx, b_idx))

        if progress_cb:
            progress_cb("正在并发翻译文本块", 0, max(1, len(flat_texts)))

        def _on_prog(done: int, tot: int) -> None:
            if progress_cb:
                progress_cb("正在并发翻译文本块", done, tot)

        translated_flat, _ = translate_batch(
            flat_texts,
            target_lang=target_lang,
            engine=engine,
            model_id=model_id,
            glossary=eff_glossary,
            persona=persona or "comic",
            custom_persona_prompt=custom_persona_prompt,
            api_base_url=api_base_url,
            api_key=api_key,
            api_model=api_model,
            progress_cb=_on_prog,
            cancel_check=cancel_check,
        )
        per_page_lists: List[List[Tuple[str, str]]] = [[("", "normal")] * len(b) for b in active_per_page]
        for (p_idx, b_idx), tr_txt in zip(slots, translated_flat):
            blk = active_per_page[p_idx][b_idx]
            per_page_lists[p_idx][b_idx] = (tr_txt, infer_tone(blk["text"], tr_txt, blk["region_type"]))
        results_per_page = per_page_lists

    cjk_target = target_lang.startswith("zh") or target_lang == "ja"
    pages_payload: List[dict] = []
    for page_num, (blocks, tr_items) in enumerate(zip(active_per_page, results_per_page), start=1):
        out_blocks: List[dict] = []
        for blk, (tr_txt, tone_val) in zip(blocks, tr_items):
            region_type = blk["region_type"]
            bbox = blk["bbox"]
            h_norm = max(1.0, bbox[2] - bbox[0])
            w_norm = max(1.0, bbox[3] - bbox[1])
            is_vert = bool(
                vertical_typesetting
                and cjk_target
                and region_type == "bubble"
                and (h_norm / w_norm >= 1.85)
                and (w_norm < 180.0)
                and _CJK_RE.search(tr_txt)
            )

            if region_type == "sfx":
                erase_mode = "none" if eff_sfx == "side_note" else "inpaint"
            else:
                erase_mode = "auto"

            out_blocks.append({
                "bbox": bbox,
                "bubble_bbox": blk.get("bubble_bbox"),
                "translated_text": tr_txt,
                "erase_mode": erase_mode,
                "is_bubble": region_type == "bubble",
                "region_type": region_type,
                "tone": tone_val,
                "vertical_text": is_vert,
                "sfx_mode": eff_sfx,
            })
        pages_payload.append({"page": page_num, "blocks": out_blocks})

    return {
        "pages": pages_payload,
        "vertical_typesetting": bool(vertical_typesetting),
    }


def extract_cbz_to_temp_pdf(cbz_path: Path, out_pdf_path: Path, max_side: int = 2400) -> int:
    """Extract sorted manga images from a .cbz ZIP archive and bundle into a temp multi-page PDF."""
    out_pdf_path.parent.mkdir(parents=True, exist_ok=True)
    images: List[Image.Image] = []
    try:
        with zipfile.ZipFile(cbz_path, "r") as zf:
            members = [
                name for name in zf.namelist()
                if not name.endswith("/")
                and "/__MACOSX/" not in f"/{name}"
                and not Path(name).name.startswith("._")
                and Path(name).suffix.lower() in SUPPORTED_CBZ_IMAGE_EXTS
            ]
            members.sort(key=_natural_sort_key)
            if not members:
                raise RuntimeError(f"CBZ 归档中未找到图片文件: {cbz_path.name}")
            for name in members:
                with zf.open(name) as fp:
                    im = Image.open(fp)
                    im.load()
                    if im.mode != "RGB":
                        im = im.convert("RGB")
                    if max(im.size) > max_side:
                        im.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
                    images.append(im)

        first, rest = images[0], images[1:]
        first.save(str(out_pdf_path), "PDF", resolution=144.0, save_all=True, append_images=rest)
        return len(images)
    finally:
        for im in images:
            try:
                im.close()
            except Exception:
                pass


def pack_pages_to_cbz(pages_dir: Path, out_cbz_path: Path) -> Path:
    """Package rendered page_*.jpg images into a compressed .cbz manga archive."""
    jpgs = sorted(pages_dir.glob("page_*.jpg"), key=lambda p: _natural_sort_key(p.name))
    if not jpgs:
        raise RuntimeError("未生成任何漫画页面图片，无法打包 .cbz")
    out_cbz_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_cbz = out_cbz_path.parent / f".tmp_{os.getpid()}_{out_cbz_path.name}"
    with zipfile.ZipFile(tmp_cbz, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for jpg in jpgs:
            zf.write(jpg, arcname=jpg.name)
    tmp_cbz.replace(out_cbz_path)
    return out_cbz_path
