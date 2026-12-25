#!/usr/bin/env python3
"""Comic/Manga Translation Pipeline 2.0 (text-region detection + inpainting + CBZ + SFX strategies)."""

from __future__ import annotations

import io
import json
import os
import re
import subprocess
import sys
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
_KANA_RE = re.compile(r"[\u3040-\u309F\u30A0-\u30FF]")
# A crop reader's reading replaces or fills in a box only at this confidence (mean probability of its tokens);
# boxes the region model was unsure of (weak) need more.
CROP_READER_MIN_CONFIDENCE = 0.80
CROP_READER_WEAK_CONFIDENCE = 0.92
_PUNCT_ONLY_RE = re.compile(r"^[\s.,;:!?'\u201c\u201d\u2018\u2019_=+*~·•\-]+$")
_NOISE_BULLET_PREFIX_RE = re.compile(r"^[•·°*]+\s*")
_VALID_OCR_CHAR_RE = re.compile(r"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF\uAC00-\uD7AF\s.,;:!?'\u201c\u201d\u2018\u2019_=+*~·•…—–/()\[\]\-]")
_VISION_BIN = BASE_DIR / "bin" / "vision-ocr"
# Free-text boxes this much below the detector threshold are kept as "weak": used only when Apple Vision
# reads clear text in them (the region models often score sound effects on screentone low).
WEAK_REGION_MARGIN = 0.10
# At most this many unread boxes per page get a second reading (each costs several Vision passes).
MAX_HARD_CROPS_PER_PAGE = 24
# Text read by Apple Vision in a weak box must be at least this confident.
WEAK_REGION_MIN_CONFIDENCE = 0.6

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


_VALID_COREML_UNITS = {"ALL", "CPU_AND_GPU", "CPU_AND_NE", "CPU_ONLY"}


def _coreml_compute_units() -> str:
    raw = os.environ.get("LOCALOCR_COREML_COMPUTE_UNITS", "ALL").strip().upper()
    return raw if raw in _VALID_COREML_UNITS else "ALL"


def _default_text_region_threshold(fallback: float = 0.35) -> float:
    raw = os.environ.get("LOCALOCR_TEXT_REGION_THRESHOLD", "").strip()
    if not raw:
        return fallback
    try:
        return max(0.15, min(0.75, float(raw)))
    except ValueError:
        return fallback


def _coreml_ep_cache_dir(onnx_path: Path) -> Optional[Path]:
    if os.environ.get("LOCALOCR_COREML_CACHE", "1").strip() == "0":
        return None
    try:
        st = onnx_path.stat()
        root = Path.home() / "Library" / "Caches" / "LocalOCR" / "coreml_ep"
        d = root / f"{onnx_path.stem}-{st.st_size}-{st.st_mtime_ns}"
        d.mkdir(parents=True, exist_ok=True)
        return d
    except Exception:
        return None


def _image_size_is_free(session: Any) -> bool:
    """The model takes images of any height and width (its image input has no fixed size)."""
    for inp in session.get_inputs():
        shape = list(getattr(inp, "shape", None) or [])
        if len(shape) == 4 and not all(isinstance(d, int) and d > 0 for d in shape[2:]):
            return True
    return False


def _onnx_session(onnx_path: Path, compute_device: str):
    """ONNX Runtime session on the GPU/Neural Engine when available, else the CPU.

    Models that take images of any size stay on the CPU: Core ML cannot compile a fixed graph for them, and on
    this kind of model it measured no faster while holding about 2.5 GB more memory."""
    import onnxruntime as ort

    opts = ort.SessionOptions()
    opts.log_severity_level = 3
    available = ort.get_available_providers()
    units = _coreml_compute_units()
    attempts: List[List[Any]] = []
    if compute_device != "cpu" and units != "CPU_ONLY" and "CoreMLExecutionProvider" in available:
        try:
            cpu = ort.InferenceSession(str(onnx_path), sess_options=opts, providers=["CPUExecutionProvider"])
            if _image_size_is_free(cpu):
                return cpu
            del cpu
        except Exception:
            pass
        base_opts = {"ModelFormat": "MLProgram", "MLComputeUnits": units}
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

        result: Dict[str, List[List[float]]] = {"bubbles": [], "text_bubbles": [], "text_free": [], "weak_free": [], "sfx": []}
        keys = {0: "bubbles", 1: "text_bubbles", 2: "text_free"}
        for lbl, box, sc in zip(labels, boxes, scores):
            if int(lbl) not in keys or float(sc) < score_thresh - WEAK_REGION_MARGIN:
                continue
            kind = keys[int(lbl)]
            if float(sc) < score_thresh:
                if kind != "text_free":
                    continue
                kind = "weak_free"
            norm = _norm_box(*[float(v) for v in box], orig_w, orig_h)
            if norm:
                result[kind].append(norm)
        return result


# Class names of YOLO-style exports -> the three region kinds the pipeline uses (None = ignored).
def _region_kind(name: str) -> Optional[str]:
    low = name.strip().lower()
    if any(k in low for k in ("frame", "panel")):
        return None
    if any(k in low for k in ("onomatopoeia", "sfx", "free", "effect", "object", "sign")):
        return "text_free"  # text on the art, on objects and signs: not in any bubble
    if any(k in low for k in ("bubble", "balloon")) and "text" not in low:
        return "bubbles"
    if "text" in low or "dialog" in low:
        return "text_bubbles"
    return None


def _is_sfx_class(name: str) -> bool:
    """A class for sound effects (drawn lettering such as ドドド), as some region models have."""
    low = name.strip().lower()
    return any(k in low for k in ("onomatopoeia", "sfx", "effect"))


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
            coefs = a[:, 4 + nc:4 + nc + self.mask_coeffs] if a.shape[1] == 4 + nc + self.mask_coeffs and self.mask_coeffs else None
            return self._nms_rows(xyxy[sel], scores[sel], ids[sel], None if coefs is None else coefs[sel])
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
    def _nms_rows(xyxy: np.ndarray, scores: np.ndarray, ids: np.ndarray, coefs: Optional[np.ndarray] = None) -> List[tuple]:
        """Rows of (box, score, class), with the row's mask coefficients as a fourth item when given."""
        rows: List[tuple] = []
        for c in np.unique(ids):
            idx = np.where(ids == c)[0]
            for k in _nms(xyxy[idx], scores[idx]):
                i = idx[k]
                row = ([float(v) for v in xyxy[i]], float(scores[i]), int(c))
                rows.append(row if coefs is None else row + (coefs[i],))
        return rows

    def detect(self, image: Image.Image, score_thresh: float = 0.35) -> dict:
        rgb = image.convert("RGB")
        w, h = rgb.size
        tensor, scale, pad_x, pad_y = self._letterbox(rgb)
        outputs = self.session.run(None, {self.input_name: tensor})
        protos = next((np.asarray(o)[0] for o in outputs[1:] if np.asarray(o).ndim == 4 and np.asarray(o).shape[1] == 32), None)
        result: Dict[str, List[List[float]]] = {"bubbles": [], "text_bubbles": [], "text_free": [], "weak_free": [], "sfx": []}
        for row in self._decode(outputs[0], score_thresh - WEAK_REGION_MARGIN):
            (x1, y1, x2, y2), score, cls = row[:3]
            kind = _region_kind(self.names.get(cls, ""))
            if kind is None:
                continue
            if score < score_thresh:
                if kind != "text_free":
                    continue
                kind = "weak_free"
            norm = _norm_box((x1 - pad_x) / scale, (y1 - pad_y) / scale, (x2 - pad_x) / scale, (y2 - pad_y) / scale, w, h)
            if norm:
                result[kind].append(norm)
                if kind == "text_free" and _is_sfx_class(self.names.get(cls, "")):
                    result["sfx"].append(norm)
                    if protos is not None and len(row) > 3:
                        lm = self._letter_mask(row[3], protos, (x1, y1, x2, y2), scale, pad_x, pad_y, w, h)
                        if lm is not None:
                            result.setdefault("sfx_masks", []).append(lm)
        return result

    def _letter_mask(self, coef: np.ndarray, protos: np.ndarray, box: Tuple[float, float, float, float],
                     scale: float, pad_x: int, pad_y: int, w: int, h: int) -> Optional[dict]:
        """A segmentation export's mask for one box (coefficients times prototypes, inside the box), in the
        {"box", "mask"} form the erase reads."""
        ph, pw = protos.shape[-2:]
        f = pw / float(self.size)
        x1, y1, x2, y2 = box
        mx0, my0 = max(0, int(x1 * f)), max(0, int(y1 * f))
        mx1, my1 = min(pw, int(np.ceil(x2 * f))), min(ph, int(np.ceil(y2 * f)))
        if mx1 <= mx0 or my1 <= my0:
            return None
        sub = protos[:, my0:my1, mx0:mx1]
        logit = np.tensordot(np.asarray(coef, dtype=np.float32), sub, axes=(0, 0))
        on = logit > 0  # sigmoid > 0.5
        if not on.any():
            return None
        to_page = lambda v, pad, size: ((v / f) - pad) / scale / size * 1000.0
        nb = [to_page(my0, pad_y, h), to_page(mx0, pad_x, w), to_page(my1, pad_y, h), to_page(mx1, pad_x, w)]
        return {"box": nb, "mask": on}


class RFDETRRegionDetector:
    """RF-DETR exports (detection or segmentation): one image in; "dets" [1, N, 4] as centre x, centre y,
    width, height from 0 to 1 and "labels" [1, N, classes] as logits out. With "masks" (segmentation exports),
    sound-effect boxes also carry the model's letter mask ("sfx_masks"), which the erase follows.

    Class names and per-class thresholds come from a config.json beside the model ({"classes": {...},
    "recommended_thresholds": {...}}) or the ONNX metadata. Text outside every bubble counts as free text.
    The page is scaled to the input's long side and placed top-left on white, as these checkpoints
    were trained on letterboxed pages."""

    family = "rfdetr"
    _MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
    _STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)

    def __init__(self, onnx_path: Path, compute_device: str = "auto", session: Any = None):
        self.onnx_path = Path(onnx_path)
        self.compute_device = "cpu" if str(compute_device).strip().lower() == "cpu" else "auto"
        self.session = session if session is not None else _onnx_session(self.onnx_path, self.compute_device)
        inp = self.session.get_inputs()[0]
        self.input_name = inp.name
        shape = list(inp.shape or [])
        self.size = int(shape[2]) if len(shape) == 4 and isinstance(shape[2], int) and shape[2] > 0 else 640
        outs = [o.name for o in self.session.get_outputs()]
        low = [o.lower() for o in outs]
        self.dets_name = outs[low.index("dets")] if "dets" in low else outs[0]
        self.labels_name = outs[low.index("labels")] if "labels" in low else outs[1]
        self.masks_name = outs[low.index("masks")] if "masks" in low else None
        cfg = self._config()
        names = cfg.get("classes") or _parse_names((self.session.get_modelmeta().custom_metadata_map or {}).get("names", ""))
        self.names = {int(k): str(v) for k, v in dict(names).items()} if names else {}
        self.thresholds = {str(k): float(v) for k, v in (cfg.get("recommended_thresholds") or {}).items()}
        self.max_select = int(cfg.get("num_select", 300) or 300)

    def _config(self) -> dict:
        for cand in (self.onnx_path.with_suffix(".json"), self.onnx_path.parent / "config.json"):
            try:
                if cand.is_file():
                    data = json.loads(cand.read_text(encoding="utf-8"))
                    if isinstance(data, dict):
                        return data
            except Exception:
                continue
        return {}

    def detect(self, image: Image.Image, score_thresh: float = 0.35) -> dict:
        rgb = image.convert("RGB")
        w, h = rgb.size
        scale = self.size / float(max(w, h))
        nw, nh = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
        canvas = Image.new("RGB", (self.size, self.size), (255, 255, 255))
        canvas.paste(rgb.resize((nw, nh), Image.Resampling.BILINEAR), (0, 0))
        arr = (np.asarray(canvas, dtype=np.float32) / 255.0 - self._MEAN) / self._STD
        tensor = np.transpose(arr, (2, 0, 1))[None, ...].astype(np.float32)
        names_out = [self.dets_name, self.labels_name] + ([self.masks_name] if self.masks_name else [])
        outs = self.session.run(names_out, {self.input_name: tensor})
        dets, logits = outs[0], outs[1]
        masks = np.asarray(outs[2])[0] if self.masks_name and len(outs) > 2 else None
        dets = np.asarray(dets)[0]
        probs = 1.0 / (1.0 + np.exp(-np.asarray(logits, dtype=np.float32)[0]))
        # Top query/class pairs, as RF-DETR's own post-processing does.
        flat = probs.reshape(-1)
        k = min(self.max_select, flat.size)
        top = np.argpartition(-flat, k - 1)[:k]
        n_cls = probs.shape[1]
        raw: Dict[str, List[Tuple[List[float], float]]] = {}
        mask_of: Dict[Tuple[float, ...], int] = {}
        for idx in top:
            q, c = divmod(int(idx), n_cls)
            name = self.names.get(c)
            if name is None:
                continue
            sc = float(flat[idx])
            thr = self.thresholds.get(name, score_thresh)
            kind = _region_kind(name)
            if kind is None:
                continue
            weak = sc < thr
            if weak and (kind == "bubbles" or sc < thr - WEAK_REGION_MARGIN):
                continue
            cx, cy, bw, bh = [float(v) * self.size / scale for v in dets[q]]
            norm = _norm_box(cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2, w, h)
            if norm:
                raw.setdefault(("weak:" if weak else "") + name, []).append((norm, sc))
                if masks is not None and not weak and _is_sfx_class(name):
                    mask_of[tuple(norm)] = q
        result: Dict[str, List[List[float]]] = {"bubbles": [], "text_bubbles": [], "text_free": [], "weak_free": [], "sfx": []}
        for name, items in raw.items():
            if _region_kind(name.split(":")[-1]) == "bubbles" and not name.startswith("weak:"):
                result["bubbles"].extend(self._dedupe(items))
        for name, items in raw.items():
            weak = name.startswith("weak:")
            kind = _region_kind(name.split(":")[-1])
            if kind == "bubbles":
                continue
            for box in self._dedupe(items):
                if weak:
                    result["weak_free"].append(box)
                elif kind == "text_bubbles" and not any(_containment(box, b) >= 0.6 for b in result["bubbles"]):
                    result["text_free"].append(box)  # text outside every bubble: captions, signs
                else:
                    result[kind].append(box)
                    if kind == "text_free" and _is_sfx_class(name):
                        result["sfx"].append(box)
                        q = mask_of.get(tuple(box))
                        if q is not None and masks is not None:
                            lm = self._letter_mask(masks[q], box, w, h, scale)
                            if lm is not None:
                                result.setdefault("sfx_masks", []).append(lm)
        return result

    def _letter_mask(self, m: np.ndarray, box: List[float], w: int, h: int, scale: float) -> Optional[dict]:
        """The model's mask over one box, as {"box": [y0, x0, y1, x1] (0-1000), "mask": bool array}: the mask is
        laid over the letterboxed input, so page pixels map to it by `scale` and its own size."""
        mh, mw = m.shape[-2:]
        f = mw / float(self.size) * scale  # page pixel -> mask pixel
        y0, x0, y1, x1 = box
        px0, py0 = x0 / 1000.0 * w, y0 / 1000.0 * h
        px1, py1 = x1 / 1000.0 * w, y1 / 1000.0 * h
        pad = 0.08 * max(px1 - px0, py1 - py0) + 4
        px0, py0 = max(0.0, px0 - pad), max(0.0, py0 - pad)
        px1, py1 = min(float(w), px1 + pad), min(float(h), py1 + pad)
        mx0, my0 = int(px0 * f), int(py0 * f)
        mx1, my1 = max(mx0 + 1, int(np.ceil(px1 * f))), max(my0 + 1, int(np.ceil(py1 * f)))
        sub = m[my0:min(mh, my1), mx0:min(mw, mx1)] > 0
        if sub.size == 0 or not sub.any():
            return None
        # The mask cell grid back to page units.
        nb = [my0 / f / h * 1000.0, mx0 / f / w * 1000.0, (my0 + sub.shape[0]) / f / h * 1000.0, (mx0 + sub.shape[1]) / f / w * 1000.0]
        return {"box": nb, "mask": sub}

    @staticmethod
    def _dedupe(items: List[Tuple[List[float], float]]) -> List[List[float]]:
        if not items:
            return []
        boxes = np.array([[b[1], b[0], b[3], b[2]] for b, _ in items], dtype=np.float32)
        scores = np.array([s for _, s in items], dtype=np.float32)
        return [items[i][0] for i in _nms(boxes, scores, 0.6)]


class CombinedRegionDetector:
    """Two or more region models as one: the boxes of the first, plus the boxes of the others that it lacks.

    A later model's box is dropped when an earlier box of the same group (bubble outlines, or text of any kind)
    already covers it (IoU >= 0.5, or 70% of either inside the other). A later strong box replaces an earlier weak
    one it matches. Each model keeps its own classes and thresholds."""

    family = "combined"

    def __init__(self, detectors: List[Any]):
        self.detectors = [d for d in detectors if d is not None]

    @staticmethod
    def _same(a: List[float], b: List[float]) -> bool:
        return _box_iou(a, b) >= 0.5 or _containment(a, b) >= 0.7 or _containment(b, a) >= 0.7

    def detect(self, image: Image.Image, score_thresh: float = 0.35) -> dict:
        merged: Dict[str, List[List[float]]] = {"bubbles": [], "text_bubbles": [], "text_free": [], "weak_free": [], "sfx": []}
        for det in self.detectors:
            res = det.detect(image, score_thresh=score_thresh)
            for b in res.get("bubbles", []):
                if not any(self._same(b, m) for m in merged["bubbles"]):
                    merged["bubbles"].append(b)
            for kind in ("text_bubbles", "text_free"):
                for b in res.get(kind, []):
                    if any(self._same(b, m) for k in ("text_bubbles", "text_free") for m in merged[k]):
                        continue
                    merged["weak_free"] = [w for w in merged["weak_free"] if not self._same(b, w)]
                    merged[kind].append(b)
            for b in res.get("weak_free", []):
                if not any(self._same(b, m) for k in ("text_bubbles", "text_free", "weak_free") for m in merged[k]):
                    merged["weak_free"].append(b)
            for b in res.get("sfx", []):
                if not any(self._same(b, m) for m in merged["sfx"]):
                    merged["sfx"].append(b)
            merged.setdefault("sfx_masks", []).extend(res.get("sfx_masks", []))
        return merged


def create_region_detector(onnx_path: Path, compute_device: str = "auto"):
    """The detector class that reads this export, chosen from its inputs and outputs."""
    device = "cpu" if str(compute_device).strip().lower() == "cpu" else "auto"
    session = _onnx_session(Path(onnx_path), device)
    names = {o.name.lower() for o in session.get_outputs()}
    if len(session.get_inputs()) == 1 and {"dets", "labels"} <= names:
        return RFDETRRegionDetector(Path(onnx_path), device, session=session)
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
    second_model_path: Optional[str] = None,
):
    """Detector for the selected text-region model, cached per file and device (None = step skipped). With a second
    region model, the two are combined (see CombinedRegionDetector); without the first, the second is used alone."""
    first = _existing(model_path)
    second = _existing(second_model_path)
    if first and second and str(first) != str(second):
        return CombinedRegionDetector([get_comic_detector(str(first), compute_device), get_comic_detector(str(second), compute_device)])
    model_path = first or second
    if not model_path:
        return None
    eff_device = "cpu" if (compute_device or os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto")).strip().lower() == "cpu" else "auto"
    key = (str(model_path), eff_device)
    with _DETECTOR_LOCK:
        if key not in _DETECTOR_CACHE:
            try:
                _DETECTOR_CACHE[key] = create_region_detector(model_path, compute_device=eff_device)
            except Exception as exc:
                # The selected model is there but does not run: use the default region model when it is
                # installed beside it, otherwise skip the step (text lines instead of regions).
                fallback = default_region_model_beside(Path(model_path))
                print(f"[comic] text-region model {Path(model_path).name} failed to load ({exc}); "
                      f"{'using ' + fallback.name if fallback else 'using text lines'}", file=sys.stderr, flush=True)
                _DETECTOR_CACHE[key] = create_region_detector(fallback, compute_device=eff_device) if fallback else None
        return _DETECTOR_CACHE[key]


DEFAULT_REGION_REPO = "ogkalu/comic-text-and-bubble-detector"
DEFAULT_REGION_FILE = "detector_int8.onnx"


def default_region_model_beside(model_path: Path) -> Optional[Path]:
    """The default region model's file in the same model cache as `model_path` (…/hub/models--<org>--<name>/
    snapshots/<rev>/<file>), or None when it is not installed or is the model itself."""
    hub = next((p for p in model_path.parents if p.name == "hub"), None)
    if hub is None:
        return None
    repo = hub / ("models--" + DEFAULT_REGION_REPO.replace("/", "--")) / "snapshots"
    found = sorted(repo.glob(f"*/{DEFAULT_REGION_FILE}"), key=lambda f: f.stat().st_mtime, reverse=True) if repo.is_dir() else []
    if not found or found[0].resolve() == model_path.resolve():
        return None
    return found[0]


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


def _vision_event_confidence(ev: dict) -> float:
    confs = [float(l.get("confidence", 0.0)) for l in (ev.get("lines") or []) if str(l.get("text", "")).strip()]
    return sum(confs) / len(confs) if confs else 0.0


def _crop_px(page_image: Image.Image, norm_box: List[float], pad: int = 6) -> Optional[Tuple[int, int, int, int]]:
    w, h = page_image.size
    y0, x0, y1, x1 = norm_box
    py0 = max(0, int(y0 / 1000.0 * h) - pad)
    px0 = max(0, int(x0 / 1000.0 * w) - pad)
    py1 = min(h, int(y1 / 1000.0 * h) + pad)
    px1 = min(w, int(x1 / 1000.0 * w) + pad)
    if py1 - py0 < 14 or px1 - px0 < 14:
        return None
    return px0, py0, px1, py1


def clean_crop_variants(crop: Image.Image) -> List[Image.Image]:
    """Versions of a crop Apple Vision may read when it cannot read the crop itself: screentone smoothed
    away, light lettering turned dark, and slanted lettering turned upright."""
    from PIL import ImageFilter, ImageOps

    gray = crop.convert("L")
    # Upscale small crops: Vision skips tiny text.
    short = min(gray.size)
    if short < 160:
        f = 160.0 / max(1, short)
        gray = gray.resize((max(1, int(gray.width * f)), max(1, int(gray.height * f))), Image.Resampling.LANCZOS)
    smooth = ImageOps.autocontrast(gray.filter(ImageFilter.GaussianBlur(1.4)), cutoff=1)
    out = [smooth, ImageOps.invert(smooth)]
    for angle in (25, -25, 40, -40):
        out.append(smooth.rotate(angle, resample=Image.Resampling.BICUBIC, expand=True, fillcolor=int(np.median(np.asarray(smooth)))))
    return out


def glyph_count(crop: Image.Image) -> int:
    """Separate letter-sized shapes in a crop, dark or light, whichever is more. Hatching and panel lines
    run to the crop's edge or fill little of their own box, and screentone dots are too small: none counts."""
    return len(glyph_boxes(crop))


def glyph_boxes(crop: Image.Image) -> List[Tuple[int, int, int, int]]:
    """The boxes (x0, y0, x1, y1) of the shapes `glyph_count` counts."""
    from PIL import ImageFilter
    from scipy import ndimage

    g = np.asarray(crop.convert("L").filter(ImageFilter.GaussianBlur(1.0)), dtype=np.float32)
    if g.size == 0:
        return []
    # Otsu threshold
    hist, edges = np.histogram(g, bins=64, range=(0, 256))
    total = g.size
    best_t, best_v = 128.0, -1.0
    cum = np.cumsum(hist)
    cum_mean = np.cumsum(hist * (edges[:-1] + 2))
    for k in range(1, 63):
        w0, w1 = cum[k], total - cum[k]
        if w0 == 0 or w1 == 0:
            continue
        m0 = cum_mean[k] / w0
        m1 = (cum_mean[-1] - cum_mean[k]) / w1
        v = w0 * w1 * (m0 - m1) ** 2
        if v > best_v:
            best_v, best_t = v, edges[k + 1]
    short = min(g.shape)
    min_area = max(12.0, (short * 0.12) ** 2)
    best: List[Tuple[int, int, int, int]] = []
    for fg in (g < best_t, g >= best_t):
        lab, n = ndimage.label(fg, structure=np.ones((3, 3)))
        if n == 0:
            continue
        objs = ndimage.find_objects(lab)
        areas = ndimage.sum_labels(fg, lab, index=np.arange(1, n + 1))
        found: List[Tuple[int, int, int, int]] = []
        for k, sl in enumerate(objs):
            if sl is None or areas[k] < min_area:
                continue
            ys, xs = sl
            if ys.start == 0 or xs.start == 0 or ys.stop >= g.shape[0] or xs.stop >= g.shape[1]:
                continue
            # A thin slanted line fills little of its own box; a letter fills much more.
            if areas[k] < 0.1 * (ys.stop - ys.start) * (xs.stop - xs.start):
                continue
            found.append((xs.start, ys.start, xs.stop, ys.stop))
        if len(found) > len(best):
            best = found
    return best


def _smoothed_contrast(crop: Image.Image) -> float:
    from PIL import ImageFilter

    g = np.asarray(crop.convert("L").filter(ImageFilter.GaussianBlur(2.0)), dtype=np.float32)
    return float(np.percentile(g, 95) - np.percentile(g, 5)) if g.size else 0.0


def _same_reading(a: str, b: str) -> bool:
    import difflib
    import unicodedata

    def norm(t: str) -> str:
        return re.sub(r"[\s\W_]+", "", unicodedata.normalize("NFKC", t or "").upper())

    na, nb = norm(a), norm(b)
    return bool(na) and bool(nb) and difflib.SequenceMatcher(None, na, nb).ratio() >= 0.6


def plausible_text(text: str, box_px: Tuple[int, int, int, int], glyphs: Optional[int] = None) -> bool:
    """Rejects what a model makes up for artwork: no letters, far more characters than the box can hold,
    one character repeated, or markup. A kana sound effect drawn as one repeated letter (ゴゴゴゴゴゴ) passes when
    the crop holds about that many separate shapes (`glyphs`); a model stuck on one letter does not."""
    t = (text or "").strip()
    if not t or re.search(r"[|#<>$\\]{1,}", t):
        return False
    letters = re.findall(r"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF\uAC00-\uD7AF]", t)
    # One letter on its own is more often a stroke of artwork than a word.
    if len(letters) < 2:
        return False
    w = max(1, box_px[2] - box_px[0])
    h = max(1, box_px[3] - box_px[1])
    short = min(w, h)
    if len(letters) > 6 + 4 * (w * h) / float(short * short):
        return False
    if len(letters) >= 6:
        top = max(set(letters), key=letters.count)
        if letters.count(top) > 0.6 * len(letters):
            drawn = glyphs is not None and glyphs >= len(letters) // 2
            if not (_KANA_RE.match(top) and len(letters) <= 16 and drawn):
                return False
    return True


def _vision_images(images: List[Image.Image], tmp_dir: Path, prefix: str) -> List[Optional[dict]]:
    """Apple Vision on several images in one process; one page event (or None) per image."""
    if not images or not _VISION_BIN.is_file():
        return [None] * len(images)
    paths = []
    for k, im in enumerate(images):
        p = tmp_dir / f"{prefix}_{k:04d}.png"
        im.save(p, compress_level=1)
        paths.append(p)
    events: List[dict] = []
    try:
        proc = subprocess.run([str(_VISION_BIN), *[str(p) for p in paths], "--lang", "auto", "--stream-pages"],
                              capture_output=True, text=True, check=False)
        for line in proc.stdout.splitlines():
            if line.strip().startswith("{"):
                try:
                    ev = json.loads(line)
                except Exception:
                    continue
                if ev.get("event", "page") == "page":
                    events.append(ev)
    except Exception:
        events = []
    return [events[k] if k < len(events) else None for k in range(len(images))]


def read_hard_crops(
    page_image: Image.Image,
    norm_boxes: List[List[float]],
    tmp_dir: Path,
    fine_ocr: Optional[Callable[[Image.Image], str]] = None,
    allow_fine: Optional[List[bool]] = None,
    crop_reader: Optional[Callable[[Image.Image], Tuple[str, float]]] = None,
    weak: Optional[List[bool]] = None,
) -> List[Tuple[str, float, str]]:
    """Second try for region boxes Apple Vision read nothing in: the crop reader (lettering and handwriting) when
    one is installed and confident, cleaned-up crops through Vision, then (where allowed) the selected fine-OCR
    model. Returns (text, confidence, how) per box; "" when unread."""
    out: List[Tuple[str, float, str]] = [("", 0.0, "")] * len(norm_boxes)
    crops: List[Tuple[int, Image.Image, Tuple[int, int, int, int]]] = []
    for idx, nb in enumerate(norm_boxes):
        px = _crop_px(page_image, nb, pad=10)
        if px is None:
            continue
        crop = page_image.crop(px)
        # Boxes that turn flat once screentone is smoothed away (plain tone, fine hatching) hold no
        # lettering and are not worth a second read.
        if _smoothed_contrast(crop) < 40.0 and glyph_count(crop) < 2:
            continue
        crops.append((idx, crop, px))
    if len(crops) > MAX_HARD_CROPS_PER_PAGE:
        crops = crops[:MAX_HARD_CROPS_PER_PAGE]
    variants: List[Image.Image] = []
    owners: List[int] = []
    for idx, crop, _ in crops:
        for v in clean_crop_variants(crop):
            variants.append(v)
            owners.append(idx)
    events = _vision_images(variants, tmp_dir, "hard")
    best: Dict[int, Tuple[str, float]] = {}
    for idx, ev in zip(owners, events):
        if ev is None:
            continue
        txt = _parse_vision_page_event(ev)
        conf = _vision_event_confidence(ev)
        if txt and conf > best.get(idx, ("", 0.0))[1]:
            best[idx] = (txt, conf)
    for idx, crop, px in crops:
        glyphs = glyph_count(crop)
        if crop_reader is not None:
            reading = _confident_crop_reading(crop_reader, crop, px, glyphs, weak=bool(weak and weak[idx]))
            if reading is not None:
                out[idx] = (reading[0], reading[1], "crop-reader")
                continue
        if idx in best and plausible_text(best[idx][0], px, glyphs):
            out[idx] = (best[idx][0], best[idx][1], "vision-cleaned")
            continue
        if fine_ocr is not None and (allow_fine is None or allow_fine[idx]):
            # A model asked to read artwork makes text up, and what it makes up changes with the picture:
            # read the crop and a cleaned copy, and keep the text only when both readings agree.
            try:
                txt = _clean_ocr_text(fine_ocr(crop) or "")
                again = _clean_ocr_text(fine_ocr(clean_crop_variants(crop)[0].convert("RGB")) or "") if txt else ""
            except Exception:
                txt, again = "", ""
            n_letters = len(re.findall(r"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF\uAC00-\uD7AF]", txt))
            if (txt and plausible_text(txt, px) and _same_reading(txt, again)
                    and glyph_count(crop) >= max(2, n_letters // 3)):
                out[idx] = (txt, 1.0, "fine-ocr")
    return out


def _confident_crop_reading(
    crop_reader: Callable[[Image.Image], Tuple[str, float]],
    crop: Image.Image,
    px: Tuple[int, int, int, int],
    glyphs: int,
    weak: bool = False,
) -> Optional[Tuple[str, float]]:
    """The crop reader's text for a crop when it is confident and fits the crop: real letters, no more than the box
    holds, and drawn shapes behind them (artwork read as text has few). None otherwise.

    Large lettering drawn over artwork often joins the hatching, so no single shape stands out: then the reading
    counts when the two halves of the crop, read on their own, give the same text."""
    try:
        text, conf = crop_reader(crop)
    except Exception:
        return None
    text = _clean_ocr_text(text or "")
    if not text or conf < (CROP_READER_WEAK_CONFIDENCE if weak else CROP_READER_MIN_CONFIDENCE):
        return None
    n_letters = len(re.findall(r"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF\uAC00-\uD7AF]", text))
    if not plausible_text(text, px, glyphs):
        return None
    if glyphs < max(1, n_letters // 4) and not _reads_in_parts(crop_reader, crop, text):
        return None
    if weak and not _KANA_RE.search(text):
        return None
    return text, conf


def _split_at_gap(crop: Image.Image) -> Optional[Tuple[Image.Image, Image.Image]]:
    """The crop cut in two across its longer side, where the least ink is between 35% and 65% of the way."""
    g = np.asarray(crop.convert("L"), dtype=np.float32)
    if g.size == 0:
        return None
    ink = np.abs(g - np.median(g)) > 60
    wide = g.shape[1] >= g.shape[0]
    profile = ink.sum(axis=0 if wide else 1).astype(np.float32)
    n = profile.size
    lo, hi = int(n * 0.35), int(n * 0.65)
    if hi - lo < 2 or n < 24:
        return None
    k = np.ones(5, dtype=np.float32) / 5.0
    smooth = np.convolve(profile, k, mode="same")
    cut = lo + int(np.argmin(smooth[lo:hi]))
    w, h = crop.size
    if wide:
        return crop.crop((0, 0, cut, h)), crop.crop((cut, 0, w, h))
    return crop.crop((0, 0, w, cut)), crop.crop((0, cut, w, h))


def _reads_in_parts(crop_reader: Callable[[Image.Image], Tuple[str, float]], crop: Image.Image, text: str) -> bool:
    """The crop's two halves, read on their own and joined in reading order, give the same text as the whole
    crop, each half with confidence. Artwork read as text rarely holds together this way."""
    halves = _split_at_gap(crop)
    if halves is None:
        return False
    parts: List[str] = []
    for half in halves:
        try:
            t, c = crop_reader(half)
        except Exception:
            return False
        t = _clean_ocr_text(t or "")
        if not t or c < CROP_READER_MIN_CONFIDENCE:
            return False
        parts.append(t)
    return _same_reading("".join(parts), text)


def is_japanese_page(texts: List[str]) -> bool:
    """Japanese lettering on the page: a few kana among what Apple Vision read."""
    return sum(len(_KANA_RE.findall(t or "")) for t in texts) >= 4


def doubtful_reading(text: str, japanese: bool) -> bool:
    """Apple Vision's reading of a box on a Japanese page looks wrong: no letters, mostly Latin letters, a short
    kanji-only string (hollow katakana read as 「石山山」), or one non-kana letter repeated."""
    letters = re.findall(r"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u309F\u30A0-\u30FF]", text or "")
    if not letters:
        return True
    if not japanese:
        return False
    kana = sum(1 for c in letters if _KANA_RE.match(c))
    latin = sum(1 for c in letters if c.isascii() and c.isalpha())
    if latin and latin >= 0.5 * len(letters):
        return True
    if kana == 0 and len(letters) <= 4:
        return True
    top = max(set(letters), key=letters.count)
    return len(letters) >= 3 and not _KANA_RE.match(top) and letters.count(top) > 0.5 * len(letters)


def second_opinion(
    page_image: Image.Image,
    items: List[dict],
    crop_reader: Callable[[Image.Image], Tuple[str, float]],
    japanese: bool,
) -> int:
    """Replaces Apple Vision's text in region boxes where it looks wrong (see `doubtful_reading`) with the crop
    reader's, when the reader is confident and reads something else. In boxes the region model classes as sound
    effects the reader reads whatever Vision's text looks like: Vision often reads drawn kana as other kana.
    Returns how many boxes changed."""
    changed = 0
    for item in items:
        if not item.get("from_detector"):
            continue
        sfx = bool(item.get("sfx_class"))
        if not sfx and not doubtful_reading(item["text"], japanese):
            continue
        box = item.get("bubble_bbox") if item.get("force_type") == "bubble" and item.get("bubble_bbox") else item["bbox"]
        px = _crop_px(page_image, box, pad=8)
        if px is None:
            continue
        crop = page_image.crop(px)
        reading = _confident_crop_reading(crop_reader, crop, px, glyph_count(crop))
        if reading is None or _same_reading(reading[0], item["text"]):
            continue
        item["text"] = reading[0]
        item["read_by"] = "crop-reader"
        changed += 1
    return changed


def _ocr_crops_batch(page_image: Image.Image, norm_boxes: List[List[float]], tmp_dir: Path, confidences: Optional[List[float]] = None) -> List[str]:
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
        if confidences is not None and idx < len(confidences):
            confidences[idx] = _vision_event_confidence(ev)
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


def _cluster_comic_lines(lines: List[dict]) -> List[List[dict]]:
    """Groups OCR lines into text blocks without jumping across panel gutters."""
    lines = sorted(lines, key=lambda l: (l["bbox"][0], l["bbox"][1]))
    clusters: List[List[dict]] = []
    for l in lines:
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
    return clusters


def _split_scattered_blocks(blocks: List[dict], lines: List[dict]) -> List[dict]:
    """Apple Vision sometimes groups lines from all over a comic page into one block. A block whose
    lines cover only a small part of its box is split back into nearby groups of lines."""
    out: List[dict] = []
    for blk in blocks:
        inside = [l for l in lines if _containment(l["bbox"], blk["bbox"]) >= 0.8]
        by0, bx0, by1, bx1 = blk["bbox"]
        area = max(1.0, (by1 - by0) * (bx1 - bx0))
        covered = sum(max(0.0, l["bbox"][2] - l["bbox"][0]) * max(0.0, l["bbox"][3] - l["bbox"][1]) for l in inside)
        if len(inside) < 3 or covered / area >= 0.25:
            out.append(blk)
            continue
        for cl in _cluster_comic_lines(inside):
            joined = _clean_ocr_text(_join_comic_lines(cl))
            if joined:
                out.append({"text": joined, "bbox": _union_bbox([x["bbox"] for x in cl]), "is_bubble": blk["is_bubble"]})
    return out


def _pad_box(box: List[float], share: float) -> List[float]:
    y0, x0, y1, x1 = box
    py, px = (y1 - y0) * share, (x1 - x0) * share
    return [y0 - py, x0 - px, y1 + py, x1 + px]


def merge_letter_masks(masks: List[dict]) -> Optional[dict]:
    """Region-model letter masks ({"box": [y0, x0, y1, x1] in 0-1000, "mask": bool array}) as one mask over their
    joint box, at the finest of their resolutions."""
    if not masks:
        return None
    if len(masks) == 1:
        return masks[0]
    cell_y = min((m["box"][2] - m["box"][0]) / max(1, m["mask"].shape[0]) for m in masks)
    cell_x = min((m["box"][3] - m["box"][1]) / max(1, m["mask"].shape[1]) for m in masks)
    y0 = min(m["box"][0] for m in masks); x0 = min(m["box"][1] for m in masks)
    y1 = max(m["box"][2] for m in masks); x1 = max(m["box"][3] for m in masks)
    H = max(1, int(np.ceil((y1 - y0) / cell_y))); W = max(1, int(np.ceil((x1 - x0) / cell_x)))
    out = np.zeros((H, W), bool)
    for m in masks:
        oy, ox = int((m["box"][0] - y0) / cell_y), int((m["box"][1] - x0) / cell_x)
        hh = max(1, int(round((m["box"][2] - m["box"][0]) / cell_y))); ww = max(1, int(round((m["box"][3] - m["box"][1]) / cell_x)))
        piece = np.asarray(Image.fromarray(m["mask"].astype(np.uint8) * 255).resize((ww, hh), Image.Resampling.NEAREST)) > 0
        out[oy:oy + hh, ox:ox + ww] |= piece[:max(0, H - oy), :max(0, W - ox)]
    return {"box": [y0, x0, y0 + H * cell_y, x0 + W * cell_x], "mask": out}


def own_letter_mask(bbox: List[float], masks: List[dict]) -> Optional[dict]:
    """The region-model letter masks of one block's own lettering, merged: masks inside the block, which
    together cover most of it. A narration box with a small sound effect inside gets none and keeps the
    ink-based erase, which finds all of its text."""
    lm = merge_letter_masks([m for m in masks if _containment(m["box"], _pad_box(bbox, 0.15)) >= 0.6])
    if lm is None or _containment(bbox, _pad_box(lm["box"], 0.15)) < 0.6:
        return None
    return lm


def _mask_payload(lm: dict) -> dict:
    """A letter mask as the renderer reads it: its box and a base64 PNG (white = letter)."""
    import base64

    buf = io.BytesIO()
    Image.fromarray(lm["mask"].astype(np.uint8) * 255).save(buf, format="PNG", optimize=True)
    return {"bbox": [round(float(v), 3) for v in lm["box"]], "png": base64.b64encode(buf.getvalue()).decode("ascii")}


def classify_page_blocks(
    raw_blocks: List[dict],
    page_image: Optional[Image.Image] = None,
    detector: Any = None,
    raw_lines: Optional[List[dict]] = None,
    fine_ocr: Optional[Callable[[Image.Image], str]] = None,
    crop_reader: Optional[Callable[[Image.Image], Tuple[str, float]]] = None,
) -> List[dict]:
    """Merge Vision OCR lines cleanly into ogkalu bubbles/containers & classify bubble/narration/sfx.

    With a crop reader (lettering and handwriting, Japanese) on a Japanese page: it reads boxes Vision read nothing
    in, and boxes where Vision's text looks wrong. Without one, or on other pages, reading is as before."""
    region_thresh = _default_text_region_threshold(0.30)
    detections = detector.detect(page_image, score_thresh=region_thresh) if (detector is not None and page_image is not None) else None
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

    if clean_lines:
        clean_blocks = _split_scattered_blocks(clean_blocks, clean_lines)

    letter_masks = (detections or {}).get("sfx_masks") or []
    candidate_items: List[dict] = []
    japanese = is_japanese_page([l["text"] for l in clean_lines] + [b["text"] for b in clean_blocks])
    page_reader = crop_reader if (crop_reader is not None and japanese) else None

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
        sfx_boxes = detections.get("sfx", [])

        def classed_sfx(box: List[float]) -> bool:
            """The region model classes this box (or one it matches) as a sound effect."""
            return any(_box_iou(box, s) >= 0.5 or _containment(box, s) >= 0.7 or _containment(s, box) >= 0.7 for s in sfx_boxes)

        # Weak free-text boxes that no confident box or bubble already covers.
        strong_boxes = [c[0] for c in containers] + pruned_free
        weak_free = [
            wb for wb in _prune_parent_boxes(detections.get("weak_free", []))
            if not any(_box_iou(wb, sb) >= 0.2 or _containment(wb, sb) >= 0.5 for sb in strong_boxes)
        ]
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
                        # The region box too: OCR lines often cover only part of slanted or outlined lettering.
                        "bbox": _union_bbox([u_box, tf]),
                        "bubble_bbox": None,
                        "force_type": "free",
                        "from_detector": True,
                        "sfx_class": classed_sfx(tf),
                    })
                else:
                    uncovered_boxes.append((tf, "free"))
            else:
                uncovered_boxes.append((tf, "free"))

        # 2b. Weak boxes: Vision lines inside them, else a crop read below (Vision only, confident text only).
        for wb in weak_free:
            grouped_weak = [l for idx, l in enumerate(lines_src) if idx not in used_line_idxs and _containment(l["bbox"], wb) >= 0.55]
            if grouped_weak:
                continue  # the leftover-line step below handles text Vision already read
            uncovered_boxes.append((wb, "weak"))

        # 3. Crop & OCR any ogkalu box whose full height wasn't cleanly covered by full-page Vision lines
        if uncovered_boxes and page_image is not None:
            with tempfile.TemporaryDirectory(prefix="localocr_crop_ocr_") as crop_tmp_str:
                crop_tmp = Path(crop_tmp_str)
                pending = [
                    (ubox, ukind)
                    for ubox, ukind in uncovered_boxes
                    if not any(_box_iou(ubox, c["bbox"]) >= 0.45 for c in candidate_items)
                ]
                crop_conf = [1.0] * len(pending)
                crop_texts = _ocr_crops_batch(page_image, [b for b, _ in pending], crop_tmp, confidences=crop_conf)
                for k, (_b, kind) in enumerate(pending):
                    if kind == "weak" and crop_texts[k] and crop_conf[k] < WEAK_REGION_MIN_CONFIDENCE:
                        crop_texts[k] = ""
                # Boxes Vision read nothing in (sound effects and captions on screentone, slanted or outlined
                # lettering): cleaned-up crops, then the fine-OCR model for confident boxes.
                hard = [k for k, t in enumerate(crop_texts) if not t]
                retried = read_hard_crops(
                    page_image,
                    [pending[k][0] for k in hard],
                    crop_tmp,
                    fine_ocr=fine_ocr,
                    allow_fine=[pending[k][1] != "weak" for k in hard],
                    crop_reader=page_reader,
                    weak=[pending[k][1] == "weak" for k in hard],
                ) if hard else []
                retry_by_idx = {k: r for k, r in zip(hard, retried)}
                for k, ((ubox, ukind), crop_txt) in enumerate(zip(pending, crop_texts)):
                    # Same order-dependent suppression as before: a crop accepted earlier hides later overlaps.
                    if any(_box_iou(ubox, c["bbox"]) >= 0.45 for c in candidate_items):
                        continue
                    if not crop_txt and k in retry_by_idx:
                        txt, conf, how = retry_by_idx[k]
                        if ukind == "weak" and conf < WEAK_REGION_MIN_CONFIDENCE:
                            txt = ""
                        crop_txt = txt
                    else:
                        how = ""
                    # The crop reader's text was already checked against the crop's shapes.
                    if crop_txt and ukind == "weak" and how != "crop-reader" and not plausible_text(crop_txt, _crop_px(page_image, ubox) or (0, 0, 1, 1)):
                        crop_txt = ""
                    if crop_txt:
                        candidate_items.append({
                            "text": crop_txt,
                            "bbox": ubox,
                            "bubble_bbox": ubox if ukind == "bubble" else None,
                            "force_type": "free" if ukind == "weak" else ukind,
                            "from_detector": True,
                            "sfx_class": ukind == "free" and classed_sfx(ubox),
                        })

        # 3b. A second reading where Vision's text in a region box looks wrong (Japanese pages, crop reader installed).
        if page_reader is not None and page_image is not None:
            second_opinion(page_image, candidate_items, page_reader, japanese)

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
            clusters = _cluster_comic_lines(leftover_lines)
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

        entry = {
            "text": text,
            "bbox": bbox,
            "bubble_bbox": matched_bubble,
            "region_type": region_type,
            "is_bubble": region_type == "bubble",
            "border_std": b_std,
        }
        if letter_masks and region_type != "bubble" and item.get("from_detector"):
            lm = own_letter_mask(bbox, letter_masks)
            if lm is not None:
                entry["erase_mask"] = _mask_payload(lm)
        enriched.append(entry)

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
                **({"erase_mask": blk["erase_mask"]} if blk.get("erase_mask") else {}),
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
