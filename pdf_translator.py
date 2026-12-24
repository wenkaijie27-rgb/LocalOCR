#!/usr/bin/env python3
"""High-speed Comic & Document Visual PDF/CBZ Translator powered by GPU/NPU CoreML & CoreText."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import threading
from typing import Callable, List, Optional, Tuple

from PIL import Image

from comic_translator import (
    classify_page_blocks,
    create_worker_comic_detector,
    get_comic_detector,
    pack_pages_to_cbz,
    prepare_comic_translation_payload,
)

BASE_DIR = Path(__file__).resolve().parent
TRANSLATED_PDF_SRC = BASE_DIR / "swift" / "translated_pdf.swift"
TRANSLATED_PDF_BIN = BASE_DIR / "bin" / "translated-pdf"
VISION_OCR_BIN = BASE_DIR / "bin" / "vision-ocr"


def _ensure_translated_pdf_bin() -> Path:
    if TRANSLATED_PDF_BIN.is_file() and os.access(TRANSLATED_PDF_BIN, os.X_OK):
        if not TRANSLATED_PDF_SRC.is_file() or TRANSLATED_PDF_BIN.stat().st_mtime >= TRANSLATED_PDF_SRC.stat().st_mtime:
            return TRANSLATED_PDF_BIN
    if not TRANSLATED_PDF_SRC.is_file():
        raise FileNotFoundError(f"未找到 translated_pdf.swift: {TRANSLATED_PDF_SRC}")
    TRANSLATED_PDF_BIN.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "swiftc",
            "-O",
            str(TRANSLATED_PDF_SRC),
            "-o",
            str(TRANSLATED_PDF_BIN),
            "-framework", "PDFKit",
            "-framework", "AppKit",
            "-framework", "CoreGraphics",
            "-framework", "CoreText",
            "-framework", "ImageIO",
            "-framework", "CoreML",
            "-framework", "CoreVideo",
        ],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    return TRANSLATED_PDF_BIN


def _extract_page_blocks(page) -> list[dict]:
    blocks = getattr(page, "blocks", None) or []
    if blocks:
        out = []
        for b in blocks:
            txt = str(b.get("text", "")).strip()
            bbox = b.get("bbox")
            if txt and bbox and len(bbox) == 4:
                out.append({
                    "text": txt,
                    "bbox": bbox,
                    "is_bubble": bool(b.get("is_vertical", False) or getattr(page, "is_vertical", False)),
                })
        if out:
            return out

    lines = getattr(page, "lines", None) or []
    if lines:
        out = []
        for l in lines:
            txt = str(l.get("text", "")).strip()
            bbox = l.get("bbox")
            if txt and bbox and len(bbox) == 4:
                out.append({
                    "text": txt,
                    "bbox": bbox,
                    "is_bubble": bool(l.get("is_vertical", False)),
                })
        if out:
            return out

    regions = getattr(page, "regions", None) or []
    out = []
    for r in regions:
        txt = str(getattr(r, "text", "") or "").strip()
        bbox = getattr(r, "bbox", None)
        if txt and txt != "<!-- image -->" and bbox and len(bbox) == 4:
            out.append({
                "text": txt,
                "bbox": bbox,
                "is_bubble": False,
            })
    return out


def _extract_page_lines(page) -> list[dict]:
    lines = getattr(page, "lines", None) or []
    out = []
    for l in lines:
        txt = str(l.get("text", "")).strip()
        bbox = l.get("bbox")
        if txt and bbox and len(bbox) == 4:
            out.append({
                "text": txt,
                "bbox": bbox,
                "is_vertical": bool(l.get("is_vertical", False)),
            })
    return out


def _render_light_page_images(src_path: Path, page_count: int, tmp_dir: Path) -> List[Optional[Path]]:
    """Render light JPEG snapshots per PDF page via native PDFKit (vision-ocr) with poppler fallback."""
    if src_path.suffix.lower() != ".pdf":
        return [src_path]
    tmp_dir.mkdir(parents=True, exist_ok=True)
    if VISION_OCR_BIN.is_file() and os.access(VISION_OCR_BIN, os.X_OK):
        proc = subprocess.run(
            [
                str(VISION_OCR_BIN),
                str(src_path),
                "--render-pdf",
                "--dpi", "150",
                "--format", "jpg",
                "--out-dir", str(tmp_dir),
                "--prefix", "pg",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
    else:
        pdftoppm = shutil.which("pdftoppm")
        if not pdftoppm:
            return [None] * page_count
        prefix = tmp_dir / "pg"
        proc = subprocess.run(
            [pdftoppm, "-jpeg", "-r", "150", str(src_path), str(prefix)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
    if proc.returncode != 0:
        return [None] * page_count
    imgs = sorted(tmp_dir.glob("pg-*.jpg"))
    out: List[Optional[Path]] = list(imgs[:page_count])
    while len(out) < page_count:
        out.append(None)
    return out


def _crop_reader_callable(path: Optional[str]) -> Optional[Callable[[Image.Image], Tuple[str, float]]]:
    """The recognizeText.crops model the app selected, as image -> (text, confidence); None when there is none or it
    cannot be loaded (pages are then read as without it)."""
    if not path:
        return None
    try:
        from crop_reader import load_crop_reader

        reader = load_crop_reader(path)
    except Exception as exc:  # a broken model must not stop the job
        print(f"crop reader unavailable: {exc}", file=sys.stderr, flush=True)
        return None
    if reader is None:
        return None

    def read(image: Image.Image) -> Tuple[str, float]:
        r = reader.read(image)
        return r.text, r.confidence

    return read


def export_translated_pdf(
    doc_res,
    out_path: Optional[Path] = None,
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
    compress_jpeg: bool = True,
    export_cbz_path: Optional[Path] = None,
    text_regions_model: Optional[str] = None,
    inpaint_model: Optional[str] = None,
    crop_reader_model: Optional[str] = None,
    second_text_regions_model: Optional[str] = None,
    compute_device: Optional[str] = None,
    comic_workers: Optional[int] = None,
    lama_workers: Optional[int] = None,
    fine_ocr: Optional[Callable[[Image.Image], str]] = None,
    progress_cb: Optional[Callable[[str, int, int], None]] = None,
    cancel_check: Optional[Callable[[], bool]] = None,
) -> Path:
    """Find bubbles/SFX with the text-region model, context-translate with tone tags, and composite compressed PDF / CBZ."""
    bin_path = _ensure_translated_pdf_bin()
    src_path = Path(doc_res.file)
    total_pages = max(1, len(doc_res.pages))

    eff_compute = "cpu" if (compute_device or os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto")).strip().lower() == "cpu" else "auto"
    if comic_workers is None:
        try:
            comic_workers = int(os.environ.get("LOCALOCR_COMIC_WORKERS", "1"))
        except ValueError:
            comic_workers = 1
    if lama_workers is None:
        try:
            lama_workers = int(os.environ.get("LOCALOCR_LAMA_WORKERS", "1"))
        except ValueError:
            lama_workers = 1
    eff_comic_workers = 1 if eff_compute == "cpu" else max(1, min(2, comic_workers))
    eff_lama_workers = 1 if eff_compute == "cpu" else max(1, min(2, lama_workers))

    if cancel_check and cancel_check():
        raise RuntimeError("任务已停止")

    # Chain textRegions -> recognizeText -> translate -> inpaint: the app passes the model selected for each
    # optional role; a missing one skips its step (text lines instead of regions, fill instead of inpainting).
    detector = get_comic_detector(text_regions_model, compute_device=eff_compute, second_model_path=second_text_regions_model)
    # Worker threads load their own copy of one model; two combined models run on the calling thread.
    detector_model_path = (
        Path(text_regions_model)
        if detector is not None and text_regions_model and getattr(detector, "family", "") != "combined"
        else None
    )
    lama_path = Path(inpaint_model).expanduser() if inpaint_model and Path(inpaint_model).expanduser().exists() else None
    crop_reader = _crop_reader_callable(crop_reader_model)

    with tempfile.TemporaryDirectory(prefix="localocr_tr_pdf_") as tmp_str:
        tmp_dir = Path(tmp_str)
        # Render light snapshots when detector is installed or PDF has <= 60 pages for accurate SFX/bubble stats
        need_snapshots = (detector is not None) or (total_pages <= 60)
        page_img_paths: List[Optional[Path]] = (
            _render_light_page_images(src_path, total_pages, tmp_dir / "detect_imgs")
            if need_snapshots
            else [None] * total_pages
        )

        if progress_cb and detector is not None:
            progress_cb("正在找漫画里的气泡和文字", 0, total_pages)

        classified_pages: List[list[dict]]
        if detector is not None and detector_model_path is not None and eff_comic_workers >= 2 and total_pages >= 4:
            tls = threading.local()

            def _classify_idx(idx_page: tuple[int, object]) -> tuple[int, list[dict]]:
                idx, page = idx_page
                if cancel_check and cancel_check():
                    raise RuntimeError("任务已停止")
                det = getattr(tls, "detector", None)
                if det is None:
                    det = create_worker_comic_detector(detector_model_path, compute_device=eff_compute)
                    tls.detector = det
                raw_blocks = _extract_page_blocks(page)
                raw_lines = _extract_page_lines(page)
                img_path = page_img_paths[idx] if idx < len(page_img_paths) else None
                if img_path is not None and img_path.is_file():
                    with Image.open(img_path) as pim:
                        return idx, classify_page_blocks(raw_blocks, page_image=pim, detector=det, raw_lines=raw_lines, fine_ocr=fine_ocr, crop_reader=crop_reader)
                return idx, classify_page_blocks(raw_blocks, page_image=None, detector=None, raw_lines=raw_lines)

            ordered: List[Optional[list[dict]]] = [None] * total_pages
            with ThreadPoolExecutor(max_workers=eff_comic_workers) as pool:
                for idx, blocks_out in pool.map(_classify_idx, enumerate(doc_res.pages)):
                    ordered[idx] = blocks_out
            classified_pages = [b or [] for b in ordered]
        else:
            classified_pages = []
            for idx, page in enumerate(doc_res.pages):
                if cancel_check and cancel_check():
                    raise RuntimeError("任务已停止")
                raw_blocks = _extract_page_blocks(page)
                raw_lines = _extract_page_lines(page)
                img_path = page_img_paths[idx] if idx < len(page_img_paths) else None
                if img_path is not None and img_path.is_file():
                    with Image.open(img_path) as pim:
                        classified_pages.append(
                            classify_page_blocks(raw_blocks, page_image=pim, detector=detector, raw_lines=raw_lines, fine_ocr=fine_ocr, crop_reader=crop_reader)
                        )
                else:
                    classified_pages.append(
                        classify_page_blocks(raw_blocks, page_image=None, detector=None, raw_lines=raw_lines)
                    )

        if cancel_check and cancel_check():
            raise RuntimeError("任务已停止")

        payload = prepare_comic_translation_payload(
            page_blocks_by_page=classified_pages,
            target_lang=target_lang,
            engine=engine,
            model_id=model_id,
            glossary=glossary,
            persona=persona,
            custom_persona_prompt=custom_persona_prompt,
            api_base_url=api_base_url,
            api_key=api_key,
            api_model=api_model,
            sfx_strategy=sfx_strategy,
            vertical_typesetting=vertical_typesetting,
            progress_cb=progress_cb,
            cancel_check=cancel_check,
        )

        if cancel_check and cancel_check():
            raise RuntimeError("任务已停止")

        if progress_cb:
            progress_cb("正在原位合成高清漫画译制版", total_pages, total_pages)

        layout_json = tmp_dir / "translated_layout.json"
        layout_json.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")

        effective_pdf_out = out_path if out_path is not None else (tmp_dir / "temp_out.pdf")
        cmd = [
            str(bin_path),
            str(src_path),
            str(layout_json),
            str(effective_pdf_out),
            "--compute-device", eff_compute,
            "--workers", str(eff_lama_workers),
        ]
        if lama_path is not None:
            cmd.extend(["--lama-model", str(lama_path)])
            if lama_path.suffix.lower() == ".onnx":
                # ONNX inpainting runs in Python (onnx_inpaint.py), driven by the renderer.
                cmd.extend(["--inpaint-python", sys.executable, "--inpaint-script", str(Path(__file__).resolve().parent / "onnx_inpaint.py")])
        if compress_jpeg:
            cmd.extend(["--compress-jpeg", "0.86"])
        cbz_pages_dir = tmp_dir / "cbz_pages"
        if export_cbz_path is not None:
            cbz_pages_dir.mkdir(parents=True, exist_ok=True)
            cmd.extend(["--render-pages-dir", str(cbz_pages_dir)])

        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.strip() or "生成原位翻译 PDF 失败")

        if export_cbz_path is not None:
            pack_pages_to_cbz(cbz_pages_dir, export_cbz_path)

    return out_path if out_path is not None else export_cbz_path  # type: ignore[return-value]
