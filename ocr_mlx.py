#!/usr/bin/env python3
"""Local Apple Silicon OCR engine powered by mlx-vlm (PP-DocLayoutV3 + PaddleOCR-VL-1.6)."""

from __future__ import annotations

import argparse
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import asdict, dataclass, field
from html.parser import HTMLParser
from pathlib import Path
from typing import Any, List, Optional, Sequence

BASE_DIR = Path(__file__).resolve().parent
os.environ.setdefault("HF_HOME", str(BASE_DIR / "models"))

from PIL import Image

DEFAULT_VLM_MODEL = "mlx-community/PaddleOCR-VL-1.6-5bit"
DEFAULT_LAYOUT_MODEL = "HashNuke/pp-doclayout-v3-mlx"
SUPPORTED_IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".heic", ".heif", ".tif", ".tiff", ".bmp", ".gif"}
SUPPORTED_ARCHIVE_EXTS = {".cbz"}
SUPPORTED_FORMATS = {"md", "txt", "json", "html", "docx", "searchable_pdf", "translated_pdf", "translated_cbz"}
SEARCHABLE_PDF_BIN = BASE_DIR / "bin" / "searchable-pdf"
SEARCHABLE_PDF_SRC = BASE_DIR / "swift" / "searchable_pdf.swift"
VISION_OCR_BIN = BASE_DIR / "bin" / "vision-ocr"

LAYOUT_PROMPT_MAP = {
    "table": "Table Recognition:",
    "formula": "Formula Recognition:",
    "chart": "Chart Recognition:",
    "seal": "Seal Recognition:",
}
HEADER_FOOTER_LABELS = {"header", "footer", "number"}
_FIXED_TASK_VLM_TOKENS = ("paddleocr", "deepseek-ocr", "deepseek_ocr", "dots.ocr", "dots-ocr", "olmocr", "got-ocr", "nanonets-ocr")
_FREE_PROMPT_VLM_TOKENS = ("qwen", "glm", "gemma", "internvl", "minicpm", "llava", "smolvlm", "pixtral")


def vlm_accepts_prompt_hints(model_id: str) -> bool:
    """Mirror of Swift `TermInjectionSpec.vlmAcceptsPromptHints`."""
    low = (model_id or "").lower()
    if any(tok in low for tok in _FIXED_TASK_VLM_TOKENS):
        return False
    return any(tok in low for tok in _FREE_PROMPT_VLM_TOKENS)


SKIP_VLM_LABELS = {"image"}


def _resolve_local_hf_snapshot(repo_or_path: str) -> str:
    """Resolve cached HuggingFace snapshot directory locally to avoid slow hub checks."""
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

    ref_main = cache_dir / "refs" / "main"
    snapshots_dir = cache_dir / "snapshots"
    candidates: List[Path] = []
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


def _default_cache_mb(mx: Any) -> int:
    """Metal buffer-cache budget scaled to unified memory (was a fixed 1536 MB for every Mac).

    The cache only holds freed buffers for reuse; on 8 GB Macs a big cache competes with the
    model weights themselves, on 32 GB+ Macs a bigger cache avoids re-allocations between pages.
    """
    try:
        info = mx.device_info() if hasattr(mx, "device_info") else mx.metal.device_info()
        mem_gb = int(info.get("memory_size", 0)) / (1024 ** 3)
    except Exception:
        return 1536
    if mem_gb <= 0:
        return 1536
    if mem_gb <= 8.5:
        return 512
    if mem_gb <= 16.5:
        return 1024
    if mem_gb <= 32.5:
        return 2048
    return 4096


def configure_mlx_runtime(compute_device: Optional[str] = None) -> str:
    """Configure MLX default device (GPU/NAX vs CPU) and adaptive cache limit."""
    import mlx.core as mx

    dev_raw = (compute_device or os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto")).strip().lower()
    dev = "cpu" if dev_raw == "cpu" else "auto"
    mx.set_default_device(mx.cpu if dev == "cpu" else mx.gpu)

    try:
        cache_mb = int(os.environ.get("LOCALOCR_MLX_CACHE_MB", "") or _default_cache_mb(mx))
    except ValueError:
        cache_mb = _default_cache_mb(mx)
    if dev == "cpu":
        cache_mb = min(cache_mb, 512)
    cache_bytes = max(256, cache_mb) * 1024 * 1024
    if hasattr(mx, "set_cache_limit"):
        try:
            mx.set_cache_limit(cache_bytes)
        except Exception:
            pass
    return dev


@dataclass
class RegionResult:
    label: str
    reading_order: int
    bbox: List[float]
    score: float
    prompt: str
    text: str


@dataclass
class PageResult:
    page: int
    width: int
    height: int
    markdown: str
    regions: List[RegionResult]
    lines: Optional[List[dict]] = None
    blocks: List[dict] = field(default_factory=list)
    is_vertical: bool = False
    engine: str = "mlx"


@dataclass
class DocumentResult:
    file: str
    model: str
    layout_model: Optional[str]
    mode: str
    elapsed_sec: float
    pages: List[PageResult]


def _extract_generated_text(result: Any) -> str:
    if isinstance(result, str):
        text = result
    else:
        text = getattr(result, "text", str(result))
    return text.strip()


def _otsl_to_table(otsl_text: str) -> str:
    """Convert PaddleOCR-VL OTSL table tokens (<fcel>, <ecel>, <lcel>, <ucel>, <xcel>, <nl>) to Markdown or HTML table."""
    raw = re.sub(r"</?otsl>", "", otsl_text).strip()
    if not any(tag in raw for tag in ("<fcel>", "<ecel>", "<nl>")):
        return otsl_text

    row_strs = [r for r in raw.split("<nl>") if r.strip()]
    token_re = re.compile(r"(<(?:fcel|ecel|lcel|ucel|xcel)>)")
    grid: List[List[tuple[str, str]]] = []
    has_merges = False

    for r_str in row_strs:
        parts = token_re.split(r_str)
        row_cells: List[tuple[str, str]] = []
        i = 1
        while i < len(parts):
            tag = parts[i]
            val = parts[i + 1].strip() if i + 1 < len(parts) else ""
            if tag in ("<lcel>", "<ucel>", "<xcel>"):
                has_merges = True
            row_cells.append((tag, val))
            i += 2
        if row_cells:
            grid.append(row_cells)

    if not grid:
        return otsl_text

    num_cols = max(len(r) for r in grid)
    if not has_merges:
        lines: List[str] = []
        for r_idx, row_cells in enumerate(grid):
            padded = [
                (row_cells[c][1] if c < len(row_cells) else "").replace("|", "\\|").replace("\n", " ")
                for c in range(num_cols)
            ]
            lines.append("| " + " | ".join(padded) + " |")
            if r_idx == 0:
                lines.append("| " + " | ".join("---" for _ in range(num_cols)) + " |")
        return "\n".join(lines)

    # Render HTML table when merged cells exist
    num_rows = len(grid)
    norm_grid = [
        row + [("<ecel>", "")] * (num_cols - len(row))
        for row in grid
    ]
    html_rows: List[str] = ["<table>"]
    for r in range(num_rows):
        html_rows.append("  <tr>")
        cell_tag = "th" if r == 0 else "td"
        for c in range(num_cols):
            tag, val = norm_grid[r][c]
            if tag in ("<lcel>", "<ucel>", "<xcel>"):
                continue
            colspan = 1
            while c + colspan < num_cols and norm_grid[r][c + colspan][0] == "<lcel>":
                colspan += 1
            rowspan = 1
            while r + rowspan < num_rows and norm_grid[r + rowspan][c][0] == "<ucel>":
                rowspan += 1
            attrs = ""
            if colspan > 1:
                attrs += f' colspan="{colspan}"'
            if rowspan > 1:
                attrs += f' rowspan="{rowspan}"'
            html_rows.append(f"    <{cell_tag}{attrs}>{html.escape(val)}</{cell_tag}>")
        html_rows.append("  </tr>")
    html_rows.append("</table>")
    return "\n".join(html_rows)


def safe_output_path(
    target_dir: Path,
    stem: str,
    suffix: str,
    max_filename_bytes: int = 240,
) -> Path:
    """Build output path safely under APFS NAME_MAX (255 UTF-8 bytes) without splitting multibyte chars."""
    raw_name = f"{stem}{suffix}"
    if len(raw_name.encode("utf-8")) <= max_filename_bytes:
        return target_dir / raw_name

    digest = hashlib.sha1(stem.encode("utf-8", errors="ignore")).hexdigest()[:6]
    tail = f"_{digest}{suffix}"
    tail_bytes = len(tail.encode("utf-8"))
    budget = max(16, max_filename_bytes - tail_bytes)

    encoded = stem.encode("utf-8")
    if len(encoded) > budget:
        truncated = encoded[:budget].decode("utf-8", errors="ignore").rstrip(" ._-")
    else:
        truncated = stem
    if not truncated:
        truncated = "output"
    return target_dir / f"{truncated}{tail}"


def _box_iou_and_containment(a: Sequence[float], b: Sequence[float]) -> float:
    """Return max(intersection/area_a, intersection/area_b) for [y0, x0, y1, x1] boxes."""
    ay0, ax0, ay1, ax1 = a
    by0, bx0, by1, bx1 = b
    iy0, ix0 = max(ay0, by0), max(ax0, bx0)
    iy1, ix1 = min(ay1, by1), min(ax1, bx1)
    if iy1 <= iy0 or ix1 <= ix0:
        return 0.0
    inter = (iy1 - iy0) * (ix1 - ix0)
    area_a = max(1e-6, (ay1 - ay0) * (ax1 - ax0))
    area_b = max(1e-6, (by1 - by0) * (bx1 - bx0))
    return inter / min(area_a, area_b)


def _dedup_overlapping_regions(regions: List[dict], threshold: float = 0.7) -> List[dict]:
    """Suppress nested/duplicate layout boxes while preserving reading_order."""
    priority = {"table": 2, "formula": 2, "chart": 2, "seal": 2}
    ranked = sorted(
        regions,
        key=lambda r: (priority.get(str(r.get("label", "")), 1), float(r.get("score", 0.0))),
        reverse=True,
    )
    kept: List[dict] = []
    for reg in ranked:
        bbox = reg.get("bbox", [0, 0, 0, 0])
        if any(_box_iou_and_containment(bbox, k.get("bbox", [0, 0, 0, 0])) > threshold for k in kept):
            continue
        kept.append(reg)
    return sorted(kept, key=lambda r: r.get("reading_order", 0))


def _natural_page_sort_key(path: Path) -> tuple[int, str]:
    match = re.search(r"(\d+)$", path.stem)
    return (int(match.group(1)) if match else 0, path.name)


def render_pdf_single_page(pdf_path: Path, page_num: int, tmp_dir: Path, dpi: int = 200) -> Path:
    tmp_dir.mkdir(parents=True, exist_ok=True)
    out_prefix = tmp_dir / f"single_{page_num}"
    if VISION_OCR_BIN.is_file() and os.access(VISION_OCR_BIN, os.X_OK):
        subprocess.run(
            [
                str(VISION_OCR_BIN),
                str(pdf_path),
                "--render-pdf",
                "--dpi", str(dpi),
                "--format", "jpg",
                "--page", str(page_num),
                "--out-dir", str(tmp_dir),
                "--prefix", f"single_{page_num}",
            ],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    else:
        pdftoppm = shutil.which("pdftoppm") or "/opt/homebrew/bin/pdftoppm"
        if not Path(pdftoppm).exists():
            raise FileNotFoundError("未找到原生渲染工具 vision-ocr 或 poppler pdftoppm")
        subprocess.run(
            [pdftoppm, "-jpeg", "-r", str(dpi), "-f", str(page_num), "-l", str(page_num), str(pdf_path), str(out_prefix)],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    matches = sorted(tmp_dir.glob(f"single_{page_num}-*.jpg"), key=_natural_page_sort_key)
    if not matches:
        matches = sorted(tmp_dir.glob(f"single_{page_num}-*.png"), key=_natural_page_sort_key)
    if not matches:
        raise RuntimeError(f"PDF 第 {page_num} 页渲染失败: {pdf_path}")
    return matches[0]


def get_pdf_page_count(pdf_path: Path) -> int:
    if VISION_OCR_BIN.is_file() and os.access(VISION_OCR_BIN, os.X_OK):
        proc = subprocess.run(
            [str(VISION_OCR_BIN), str(pdf_path), "--pdf-info"],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode == 0:
            txt = proc.stdout.strip()
            if txt.isdigit():
                return max(1, int(txt))
    pdfinfo_bin = shutil.which("pdfinfo") or "/opt/homebrew/bin/pdfinfo"
    if Path(pdfinfo_bin).exists():
        proc = subprocess.run([pdfinfo_bin, str(pdf_path)], capture_output=True, text=True, check=False)
        if proc.returncode == 0:
            m = re.search(r"^Pages:\s+(\d+)", proc.stdout, re.MULTILINE)
            if m:
                return int(m.group(1))
    return 1


def render_pdf_to_images(pdf_path: Path, tmp_dir: Path, dpi: int = 200) -> List[Path]:
    tmp_dir.mkdir(parents=True, exist_ok=True)
    if VISION_OCR_BIN.is_file() and os.access(VISION_OCR_BIN, os.X_OK):
        subprocess.run(
            [
                str(VISION_OCR_BIN),
                str(pdf_path),
                "--render-pdf",
                "--dpi", str(dpi),
                "--format", "png",
                "--out-dir", str(tmp_dir),
                "--prefix", "page",
            ],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    else:
        pdftoppm = shutil.which("pdftoppm") or "/opt/homebrew/bin/pdftoppm"
        if not Path(pdftoppm).exists():
            raise FileNotFoundError("未找到原生渲染工具 vision-ocr 或 poppler pdftoppm")
        out_prefix = tmp_dir / "page"
        subprocess.run(
            [pdftoppm, "-png", "-r", str(dpi), str(pdf_path), str(out_prefix)],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
    pages = sorted(tmp_dir.glob("page-*.png"), key=_natural_page_sort_key)
    if not pages:
        raise RuntimeError(f"PDF 渲染未生成任何页面图像: {pdf_path}")
    return pages


def collect_input_files(inputs: Sequence[str], recursive: bool = False) -> List[Path]:
    files: List[Path] = []
    for raw in inputs:
        p = Path(raw).expanduser().resolve()
        if not p.exists():
            print(f"警告: 文件或目录不存在，已跳过: {p}", file=sys.stderr)
            continue
        if p.is_file():
            files.append(p)
        elif p.is_dir():
            iterator = p.rglob("*") if recursive else p.iterdir()
            matched = [
                item
                for item in iterator
                if item.is_file()
                and (item.suffix.lower() in {".pdf", ".cbz"} or item.suffix.lower() in SUPPORTED_IMAGE_EXTS)
            ]
            files.extend(sorted(matched))
    return files


class _HtmlTableParser(HTMLParser):
    """Minimal HTML table parser for converting VLM HTML tables to plain text or docx."""

    def __init__(self) -> None:
        super().__init__()
        self.rows: List[List[str]] = []
        self._in_row = False
        self._in_cell = False
        self._current_row: List[str] = []
        self._current_cell: List[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, Optional[str]]]) -> None:
        t = tag.lower()
        if t == "tr":
            self._in_row = True
            self._current_row = []
        elif t in ("td", "th") and self._in_row:
            self._in_cell = True
            self._current_cell = []
        elif t == "br" and self._in_cell:
            self._current_cell.append(" ")

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t in ("td", "th") and self._in_cell:
            self._in_cell = False
            cell_text = re.sub(r"\s+", " ", "".join(self._current_cell)).strip()
            self._current_row.append(cell_text)
        elif t == "tr" and self._in_row:
            self._in_row = False
            if self._current_row:
                self.rows.append(self._current_row)

    def handle_data(self, data: str) -> None:
        if self._in_cell:
            self._current_cell.append(data)


def _parse_html_table(table_html: str) -> List[List[str]]:
    parser = _HtmlTableParser()
    parser.feed(table_html)
    parser.close()
    return parser.rows


def _html_table_to_text(table_html: str) -> str:
    rows = _parse_html_table(table_html)
    if not rows:
        return re.sub(r"<[^>]+>", " ", table_html).strip()
    return "\n".join(" | ".join(row) for row in rows)


def _markdown_to_plain_text(md_text: str) -> str:
    text = re.sub(
        r"<table\b[^>]*>.*?</table>",
        lambda m: "\n" + _html_table_to_text(m.group(0)) + "\n",
        md_text,
        flags=re.IGNORECASE | re.DOTALL,
    )
    text = re.sub(r"<!--.*?-->", "", text, flags=re.DOTALL)
    text = re.sub(r"^#{1,6}\s+", "", text, flags=re.MULTILINE)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def _inline_md_to_html(line: str) -> str:
    escaped = html.escape(line)
    escaped = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", escaped)
    escaped = re.sub(r"`([^`]+)`", r"<code>\1</code>", escaped)
    return escaped


def _markdown_to_html(md_text: str, title: str) -> str:
    parts: List[str] = [
        "<!DOCTYPE html>",
        '<html lang="zh-CN">',
        "<head>",
        '<meta charset="utf-8">',
        f"<title>{html.escape(title)}</title>",
        "<style>",
        "body{font-family:-apple-system,BlinkMacSystemFont,'PingFang SC','Helvetica Neue',sans-serif;max-width:960px;margin:2rem auto;padding:0 1.25rem;line-height:1.65;color:#1a1a1a;}",
        "table{border-collapse:collapse;width:100%;margin:1rem 0;}",
        "th,td{border:1px solid #d0d7de;padding:6px 10px;text-align:left;}",
        "th{background:#f6f8fa;}",
        "pre{background:#f6f8fa;padding:0.75rem 1rem;border-radius:6px;overflow-x:auto;}",
        "hr{border:none;border-top:1px solid #e5e7eb;margin:1.5rem 0;}",
        "</style>",
        "</head>",
        "<body>",
    ]

    token_re = re.compile(r"(<table\b[^>]*>.*?</table>)", re.IGNORECASE | re.DOTALL)
    segments = token_re.split(md_text)
    for seg in segments:
        if not seg.strip():
            continue
        if seg.lstrip().lower().startswith("<table"):
            parts.append(seg)
            continue
        in_code = False
        raw_lines = seg.splitlines()
        idx = 0
        while idx < len(raw_lines):
            line = raw_lines[idx].rstrip()
            stripped = line.strip()
            if stripped.startswith("```"):
                if not in_code:
                    parts.append("<pre><code>")
                    in_code = True
                else:
                    parts.append("</code></pre>")
                    in_code = False
                idx += 1
                continue
            if in_code:
                parts.append(html.escape(line))
                idx += 1
                continue
            if not stripped:
                idx += 1
                continue
            if stripped.startswith("<!--") and stripped.endswith("-->"):
                if "Page " in stripped:
                    parts.append(f"<hr><p><em>{html.escape(stripped[4:-3].strip())}</em></p>")
                idx += 1
                continue
            if stripped.startswith("|") and stripped.endswith("|"):
                tbl_rows: List[List[str]] = []
                while idx < len(raw_lines) and raw_lines[idx].strip().startswith("|"):
                    row_line = raw_lines[idx].strip().strip("|")
                    cells = [c.strip() for c in row_line.split("|")]
                    if not all(re.fullmatch(r":?-{2,}:?", c or "--") for c in cells):
                        tbl_rows.append(cells)
                    idx += 1
                if tbl_rows:
                    parts.append("<table>")
                    for r_i, row in enumerate(tbl_rows):
                        tag = "th" if r_i == 0 else "td"
                        cells_html = "".join(f"<{tag}>{_inline_md_to_html(c)}</{tag}>" for c in row)
                        parts.append(f"<tr>{cells_html}</tr>")
                    parts.append("</table>")
                continue
            heading_match = re.match(r"^(#{1,6})\s+(.+)$", stripped)
            if heading_match:
                lvl = len(heading_match.group(1))
                parts.append(f"<h{lvl}>{_inline_md_to_html(heading_match.group(2))}</h{lvl}>")
            else:
                parts.append(f"<p>{_inline_md_to_html(stripped)}</p>")
            idx += 1
        if in_code:
            parts.append("</code></pre>")

    parts.extend(["</body>", "</html>"])
    return "\n".join(parts)


def _add_rows_to_docx(doc: Any, rows: List[List[str]]) -> None:
    if not rows:
        return
    num_cols = max(len(r) for r in rows)
    if num_cols == 0:
        return
    table = doc.add_table(rows=len(rows), cols=num_cols)
    table.style = "Table Grid"
    for r_idx, row in enumerate(rows):
        for c_idx in range(num_cols):
            val = row[c_idx] if c_idx < len(row) else ""
            cell = table.cell(r_idx, c_idx)
            cell.text = val
            if r_idx == 0 and cell.paragraphs and cell.paragraphs[0].runs:
                cell.paragraphs[0].runs[0].bold = True


def _markdown_to_docx(md_text: str, out_path: Path) -> None:
    from docx import Document

    doc = Document()
    token_re = re.compile(r"(<table\b[^>]*>.*?</table>)", re.IGNORECASE | re.DOTALL)
    segments = token_re.split(md_text)

    for seg in segments:
        if not seg.strip():
            continue
        if seg.lstrip().lower().startswith("<table"):
            rows = _parse_html_table(seg)
            _add_rows_to_docx(doc, rows)
            continue

        lines = seg.splitlines()
        i = 0
        while i < len(lines):
            stripped = lines[i].strip()
            if not stripped:
                i += 1
                continue
            if stripped.startswith("<!--") and stripped.endswith("-->"):
                if "Page " in stripped and len(doc.paragraphs) > 0:
                    doc.add_page_break()
                i += 1
                continue
            heading_match = re.match(r"^(#{1,6})\s+(.+)$", stripped)
            if heading_match:
                level = min(4, len(heading_match.group(1)))
                doc.add_heading(heading_match.group(2), level=level)
                i += 1
                continue
            # Detect GitHub-style markdown pipe table
            if stripped.startswith("|") and stripped.endswith("|"):
                md_table_rows: List[List[str]] = []
                while i < len(lines) and lines[i].strip().startswith("|"):
                    row_line = lines[i].strip().strip("|")
                    cells = [c.strip() for c in row_line.split("|")]
                    if not all(re.fullmatch(r":?-{2,}:?", c or "--") for c in cells):
                        md_table_rows.append(cells)
                    i += 1
                _add_rows_to_docx(doc, md_table_rows)
                continue
            doc.add_paragraph(stripped)
            i += 1

    doc.save(str(out_path))


class OcrEngine:
    """Reusable MLX-VLM OCR engine holding layout + VLM models warm in memory."""

    def __init__(
        self,
        model_id: str = DEFAULT_VLM_MODEL,
        layout_model_id: Optional[str] = DEFAULT_LAYOUT_MODEL,
        mode: str = "layout",
        max_tokens: int = 4096,
        conf_threshold: float = 0.35,
    ) -> None:
        self.model_id = model_id
        self.layout_model_id = layout_model_id if mode == "layout" else None
        self.mode = mode
        self.max_tokens = max_tokens
        self.conf_threshold = conf_threshold

        self._vlm_model = None
        self._vlm_processor = None
        self._vlm_config = None
        self._layout_model = None
        self._prompt_cache: dict[str, str] = {}
        self._page_counter = 0
        self._batch_supported = "paddleocr" not in self.model_id.lower()
        self.accepts_prompt_hints = vlm_accepts_prompt_hints(self.model_id)

    def ensure_loaded(self) -> None:
        configure_mlx_runtime()
        from mlx_vlm import load
        from mlx_vlm.utils import get_model_path, load_config, load_model

        if self._vlm_model is None:
            resolved_vlm = _resolve_local_hf_snapshot(self.model_id)
            print(f"[MLX-OCR] 正在加载 VLM 模型: {self.model_id} ...", file=sys.stderr)
            self._vlm_model, self._vlm_processor = load(resolved_vlm)
            self._vlm_config = load_config(resolved_vlm)

        if self.mode == "layout" and self.layout_model_id and self._layout_model is None:
            resolved_layout = _resolve_local_hf_snapshot(self.layout_model_id)
            print(f"[MLX-OCR] 正在加载版面检测模型: {self.layout_model_id} ...", file=sys.stderr)
            local_layout = Path(resolved_layout)
            layout_path = local_layout if local_layout.is_dir() else get_model_path(self.layout_model_id)
            self._layout_model = load_model(layout_path)
            if hasattr(self._layout_model, "eval"):
                self._layout_model.eval()

    def _format_prompt(self, prompt_text: str) -> str:
        from mlx_vlm.prompt_utils import apply_chat_template

        cached = self._prompt_cache.get(prompt_text)
        if cached is not None:
            return cached
        formatted = apply_chat_template(
            self._vlm_processor,
            self._vlm_config,
            prompt_text,
            num_images=1,
        )
        self._prompt_cache[prompt_text] = formatted
        return formatted

    @staticmethod
    def _downscale_for_vlm(image: Image.Image, max_side: int = 1800) -> Image.Image:
        w, h = image.size
        longest = max(w, h)
        if longest <= max_side:
            return image
        ratio = max_side / float(longest)
        nw = max(1, int(round(w * ratio)))
        nh = max(1, int(round(h * ratio)))
        return image.resize((nw, nh), Image.Resampling.LANCZOS)

    def _effective_max_tokens(self, image: Image.Image, prompt_text: str) -> int:
        if prompt_text in LAYOUT_PROMPT_MAP.values() or prompt_text != "OCR:":
            return self.max_tokens
        area_budget = max(512, int((image.width * image.height) / 180))
        return min(self.max_tokens, area_budget)

    def _run_vlm(self, image: Image.Image, prompt_text: str) -> str:
        from mlx_vlm import generate

        formatted_prompt = self._format_prompt(prompt_text)
        scaled = self._downscale_for_vlm(image)
        eff_tokens = self._effective_max_tokens(scaled, prompt_text)
        res = generate(
            self._vlm_model,
            self._vlm_processor,
            formatted_prompt,
            image=[scaled],
            temperature=0.0,
            max_tokens=eff_tokens,
            verbose=False,
        )
        return _extract_generated_text(res)

    def recognize_crop(self, image: Image.Image, max_tokens: int = 96) -> str:
        """Plain text of one small crop (a comic sound effect or caption Apple Vision could not read).
        Small crops are enlarged first; the token limit keeps a model from writing on about artwork."""
        from mlx_vlm import generate

        self.ensure_loaded()
        img = image.convert("RGB")
        short = min(img.size)
        if short < 224:
            f = 224.0 / max(1, short)
            img = img.resize((max(1, int(img.width * f)), max(1, int(img.height * f))), Image.Resampling.LANCZOS)
        prompt = "OCR:" if "paddleocr" in self.model_id.lower() else "Read the text in this image. Reply with the text only."
        res = generate(
            self._vlm_model,
            self._vlm_processor,
            self._format_prompt(prompt),
            image=[self._downscale_for_vlm(img, max_side=896)],
            temperature=0.0,
            max_tokens=max_tokens,
            verbose=False,
        )
        return _extract_generated_text(res).strip()

    def _run_vlm_batch(self, images: List[Image.Image], prompts: List[str]) -> List[str]:
        if not images:
            return []
        dev = os.environ.get("LOCALOCR_COMPUTE_DEVICE", "auto").strip().lower()
        try:
            chunk_size = int(os.environ.get("LOCALOCR_VLM_BATCH_SIZE", "2"))
        except ValueError:
            chunk_size = 2
        if dev == "cpu":
            chunk_size = 1
        chunk_size = max(1, chunk_size)
        if len(images) == 1 or not self._batch_supported or chunk_size <= 1:
            return [self._run_vlm(im, p) for im, p in zip(images, prompts)]
        from mlx_vlm import batch_generate

        try:
            collected: List[str] = []
            for start in range(0, len(images), chunk_size):
                sub_images = images[start : start + chunk_size]
                sub_prompts = prompts[start : start + chunk_size]
                scaled_images = [self._downscale_for_vlm(im) for im in sub_images]
                formatted_prompts = [self._format_prompt(p) for p in sub_prompts]
                batch_res = batch_generate(
                    self._vlm_model,
                    self._vlm_processor,
                    images=scaled_images,
                    prompts=formatted_prompts,
                    max_tokens=self.max_tokens,
                    temperature=0.0,
                    group_by_shape=True,
                    track_image_sizes=True,
                    verbose=False,
                )
                texts = getattr(batch_res, "texts", None)
                if not isinstance(texts, list) or len(texts) != len(sub_images):
                    raise RuntimeError("batch_generate returned mismatched count")
                collected.extend(str(t).strip() for t in texts)
            return collected
        except Exception as exc:
            self._batch_supported = False
            print(f"[MLX-OCR] batch_generate 回退并禁用批处理 ({self.model_id}): {exc}", file=sys.stderr)
        return [self._run_vlm(im, p) for im, p in zip(images, prompts)]

    def _with_term_hints(self, prompt: str, term_hints: Optional[List[str]], label: str = "text") -> str:
        """Domain lexicon stage A for free-prompt VLMs (Qwen-VL / GLM-OCR …).

        Fixed-task-prompt models (PaddleOCR-VL, DeepSeek-OCR) are never touched: they were trained on
        exact task prompts and extra text lowers their accuracy. Tables / formulas keep their prompt too.
        """
        if not term_hints or not self.accepts_prompt_hints or label in {"table", "formula", "display_formula"}:
            return prompt
        hints = [h.strip() for h in term_hints if h and h.strip()][:40]
        if not hints:
            return prompt
        return f"{prompt}\nPossible proper nouns and terms (use these exact spellings if they appear): {', '.join(hints)}"

    def _default_fullpage_prompt(self, custom_prompt: Optional[str]) -> str:
        if custom_prompt:
            return custom_prompt
        if "paddleocr" in self.model_id.lower():
            return "OCR:"
        return "Transcribe this document to markdown."

    def _format_region_markdown(self, label: str, text: str) -> str:
        if not text:
            return ""
        if label == "doc_title" and not text.lstrip().startswith("#"):
            return f"# {text}"
        if label == "paragraph_title" and not text.lstrip().startswith("#"):
            return f"## {text}"
        return text

    def process_image(
        self,
        image: Image.Image,
        page_num: int = 1,
        custom_prompt: Optional[str] = None,
        skip_headers_footers: bool = False,
        term_hints: Optional[List[str]] = None,
    ) -> PageResult:
        self.ensure_loaded()
        rgb_image = image if image.mode == "RGB" else image.convert("RGB")
        width, height = rgb_image.size
        regions_out: List[RegionResult] = []
        md_blocks: List[str] = []

        if self.mode == "layout" and self._layout_model is not None:
            raw_regions = self._layout_model.detect(rgb_image, conf=self.conf_threshold)
            raw_regions = _dedup_overlapping_regions(raw_regions)

            pad = 6
            valid_crops: List[tuple[dict, Image.Image]] = []
            for reg in raw_regions:
                label = str(reg.get("label", "text"))
                if skip_headers_footers and label in HEADER_FOOTER_LABELS:
                    continue
                bbox = reg.get("bbox", [0, 0, 1000, 1000])
                y0, x0, y1, x1 = (float(v) for v in bbox)
                left = max(0, int(x0 / 1000.0 * width) - pad)
                top = max(0, int(y0 / 1000.0 * height) - pad)
                right = min(width, int(x1 / 1000.0 * width) + pad)
                bottom = min(height, int(y1 / 1000.0 * height) + pad)
                if right - left < 4 or bottom - top < 4:
                    continue
                valid_crops.append((reg, rgb_image.crop((left, top, right, bottom))))

            if valid_crops:
                vlm_indices: List[int] = []
                vlm_images: List[Image.Image] = []
                vlm_prompts: List[str] = []
                results_by_idx: dict[int, tuple[str, str]] = {}

                for idx, (reg, crop_img) in enumerate(valid_crops):
                    label = str(reg.get("label", "text"))
                    if label in SKIP_VLM_LABELS:
                        results_by_idx[idx] = ("", "<!-- image -->")
                    else:
                        prompt = self._with_term_hints(custom_prompt or LAYOUT_PROMPT_MAP.get(label, "OCR:"), term_hints, label)
                        vlm_indices.append(idx)
                        vlm_images.append(crop_img)
                        vlm_prompts.append(prompt)

                if vlm_images:
                    raw_texts = self._run_vlm_batch(vlm_images, vlm_prompts)
                    for idx, prompt, text in zip(vlm_indices, vlm_prompts, raw_texts):
                        label = str(valid_crops[idx][0].get("label", "text"))
                        if label == "table":
                            text = _otsl_to_table(text)
                        results_by_idx[idx] = (prompt, text)

                for idx, (reg, _) in enumerate(valid_crops):
                    label = str(reg.get("label", "text"))
                    prompt, text = results_by_idx[idx]
                    regions_out.append(
                        RegionResult(
                            label=label,
                            reading_order=int(reg.get("reading_order", 0)),
                            bbox=[float(v) for v in reg.get("bbox", [])],
                            score=float(reg.get("score", 0.0)),
                            prompt=prompt,
                            text=text,
                        )
                    )
                    formatted = self._format_region_markdown(label, text)
                    if formatted:
                        md_blocks.append(formatted)

        if not regions_out:
            prompt = self._with_term_hints(self._default_fullpage_prompt(custom_prompt), term_hints)
            text = self._run_vlm(rgb_image, prompt)
            regions_out.append(
                RegionResult(
                    label="full_page",
                    reading_order=1,
                    bbox=[0.0, 0.0, 1000.0, 1000.0],
                    score=1.0,
                    prompt=prompt,
                    text=text,
                )
            )
            if text:
                md_blocks.append(text)

        self._page_counter += 1
        try:
            clear_interval = max(1, int(os.environ.get("LOCALOCR_CACHE_CLEAR_PAGES", "8")))
        except ValueError:
            clear_interval = 8
        if self._page_counter % clear_interval == 0:
            import mlx.core as mx
            mx.clear_cache()
        return PageResult(
            page=page_num,
            width=width,
            height=height,
            markdown="\n\n".join(md_blocks).strip(),
            regions=regions_out,
        )

    def process_file(
        self,
        file_path: Path,
        dpi: int = 200,
        custom_prompt: Optional[str] = None,
        skip_headers_footers: bool = False,
        term_hints: Optional[List[str]] = None,
    ) -> DocumentResult:
        t0 = time.perf_counter()
        pages_out: List[PageResult] = []
        ext = file_path.suffix.lower()

        if ext == ".pdf":
            with tempfile.TemporaryDirectory(prefix="ocr_pdf_") as tmp_str:
                page_images = render_pdf_to_images(file_path, Path(tmp_str), dpi=dpi)
                for idx, img_path in enumerate(page_images, start=1):
                    with Image.open(img_path) as im:
                        pages_out.append(
                            self.process_image(
                                im,
                                page_num=idx,
                                custom_prompt=custom_prompt,
                                skip_headers_footers=skip_headers_footers,
                                term_hints=term_hints,
                            )
                        )
        elif ext in SUPPORTED_IMAGE_EXTS:
            with Image.open(file_path) as im:
                pages_out.append(
                    self.process_image(
                        im,
                        page_num=1,
                        custom_prompt=custom_prompt,
                        skip_headers_footers=skip_headers_footers,
                        term_hints=term_hints,
                    )
                )
        else:
            raise ValueError(f"不支持的文件类型: {file_path}")

        elapsed = round(time.perf_counter() - t0, 3)
        return DocumentResult(
            file=str(file_path),
            model=self.model_id,
            layout_model=self.layout_model_id,
            mode=self.mode,
            elapsed_sec=elapsed,
            pages=pages_out,
        )


def combine_pages_markdown(doc_res: DocumentResult) -> str:
    if len(doc_res.pages) == 1:
        return doc_res.pages[0].markdown
    chunks = []
    for p in doc_res.pages:
        chunks.append(f"<!-- Page {p.page} -->\n\n{p.markdown}".strip())
    return "\n\n---\n\n".join(chunks).strip()


def _ensure_searchable_pdf_bin() -> Path:
    if SEARCHABLE_PDF_BIN.is_file() and os.access(SEARCHABLE_PDF_BIN, os.X_OK):
        return SEARCHABLE_PDF_BIN
    if not SEARCHABLE_PDF_SRC.is_file():
        raise FileNotFoundError(f"未找到 searchable_pdf.swift: {SEARCHABLE_PDF_SRC}")
    SEARCHABLE_PDF_BIN.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "swiftc",
            "-O",
            str(SEARCHABLE_PDF_SRC),
            "-o",
            str(SEARCHABLE_PDF_BIN),
            "-framework", "PDFKit",
            "-framework", "AppKit",
            "-framework", "CoreGraphics",
            "-framework", "CoreText",
            "-framework", "ImageIO",
        ],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    return SEARCHABLE_PDF_BIN


def export_searchable_pdf(doc_res: DocumentResult, out_path: Path) -> None:
    bin_path = _ensure_searchable_pdf_bin()
    src_path = Path(doc_res.file)
    with tempfile.NamedTemporaryFile(mode="w", suffix=".json", encoding="utf-8", delete=True) as tmp_json:
        json.dump(asdict(doc_res), tmp_json, ensure_ascii=False)
        tmp_json.flush()
        proc = subprocess.run(
            [str(bin_path), str(src_path), tmp_json.name, str(out_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.strip() or "生成双层可搜索 PDF 失败")


def export_document(
    doc_res: DocumentResult,
    formats: Sequence[str],
    out_dir: Optional[Path] = None,
) -> List[Path]:
    src_path = Path(doc_res.file)
    target_dir = out_dir if out_dir is not None else src_path.parent
    target_dir.mkdir(parents=True, exist_ok=True)
    stem = src_path.stem
    md_text = combine_pages_markdown(doc_res)
    written: List[Path] = []

    for fmt in formats:
        if fmt == "searchable_pdf":
            out_path = safe_output_path(target_dir, stem, "_ocr.pdf")
            export_searchable_pdf(doc_res, out_path)
        elif fmt in ("translated_pdf", "translated_cbz"):
            continue
        else:
            out_path = safe_output_path(target_dir, stem, f".{fmt}")
            if fmt == "md":
                out_path.write_text(md_text + "\n", encoding="utf-8")
            elif fmt == "txt":
                out_path.write_text(_markdown_to_plain_text(md_text) + "\n", encoding="utf-8")
            elif fmt == "json":
                payload = asdict(doc_res)
                out_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            elif fmt == "html":
                out_path.write_text(_markdown_to_html(md_text, stem) + "\n", encoding="utf-8")
            elif fmt == "docx":
                _markdown_to_docx(md_text, out_path)
            else:
                raise ValueError(f"未知输出格式: {fmt}")
        written.append(out_path)
    return written


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="MLX-VLM 本地高精度 OCR 工具 (默认 PP-DocLayoutV3 + PaddleOCR-VL-1.6)",
    )
    parser.add_argument("inputs", nargs="+", help="图片、PDF 或目录路径")
    parser.add_argument("--model", default=DEFAULT_VLM_MODEL, help=f"VLM 模型 ID (默认: {DEFAULT_VLM_MODEL})")
    parser.add_argument(
        "--layout-model",
        default=DEFAULT_LAYOUT_MODEL,
        help=f"版面检测模型 ID (默认: {DEFAULT_LAYOUT_MODEL})",
    )
    parser.add_argument(
        "--mode",
        choices=["layout", "fullpage"],
        default="layout",
        help="layout=先版面切块再识别 (默认，精度最高); fullpage=整页直接输入 VLM",
    )
    parser.add_argument("--prompt", default=None, help="覆盖默认识别提示词")
    parser.add_argument("--dpi", type=int, default=200, help="PDF 转图像分辨率 DPI (默认: 200)")
    parser.add_argument("--max-tokens", type=int, default=4096, help="单次生成最大 token 数 (默认: 4096)")
    parser.add_argument("--conf", type=float, default=0.35, help="版面检测置信度阈值 (默认: 0.35)")
    parser.add_argument("--skip-headers-footers", action="store_true", help="跳过页眉、页脚与页码")
    parser.add_argument(
        "--format",
        default="md",
        help="导出格式，逗号分隔，支持 md,txt,json,html,docx (默认: md)",
    )
    parser.add_argument("--out-dir", default=None, help="指定输出目录 (默认输出到原文件同目录)")
    parser.add_argument("--recursive", action="store_true", help="输入为目录时递归处理子目录")
    parser.add_argument("--stdout", action="store_true", help="直接将首个格式内容打印到标准输出")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    formats = [f.strip().lower() for f in args.format.split(",") if f.strip()]
    invalid = [f for f in formats if f not in SUPPORTED_FORMATS]
    if invalid:
        print(f"错误: 不支持的格式 {invalid}，可选: {sorted(SUPPORTED_FORMATS)}", file=sys.stderr)
        return 1

    files = collect_input_files(args.inputs, recursive=args.recursive)
    if not files:
        print("错误: 未找到可识别的图片或 PDF 文件", file=sys.stderr)
        return 1

    out_dir = Path(args.out_dir).expanduser().resolve() if args.out_dir else None
    engine = OcrEngine(
        model_id=args.model,
        layout_model_id=args.layout_model,
        mode=args.mode,
        max_tokens=args.max_tokens,
        conf_threshold=args.conf,
    )

    for idx, file_path in enumerate(files, start=1):
        print(f"[{idx}/{len(files)}] 正在识别: {file_path}", file=sys.stderr)
        doc_res = engine.process_file(
            file_path,
            dpi=args.dpi,
            custom_prompt=args.prompt,
            skip_headers_footers=args.skip_headers_footers,
        )
        if args.stdout and len(files) == 1:
            primary_fmt = formats[0]
            md_text = combine_pages_markdown(doc_res)
            if primary_fmt == "json":
                print(json.dumps(asdict(doc_res), ensure_ascii=False, indent=2))
            elif primary_fmt == "txt":
                print(_markdown_to_plain_text(md_text))
            elif primary_fmt == "html":
                print(_markdown_to_html(md_text, file_path.stem))
            else:
                print(md_text)
        else:
            written = export_document(doc_res, formats=formats, out_dir=out_dir)
            for out_p in written:
                print(f"  -> 已生成: {out_p} ({doc_res.elapsed_sec}s)", file=sys.stderr)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
