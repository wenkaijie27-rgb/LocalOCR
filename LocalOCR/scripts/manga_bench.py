#!/usr/bin/env python3
"""Measure comic text finding and erasing on the pages made by manga_samples.py.

Runs the app's own chain on each page: Apple Vision OCR -> classify_page_blocks (with the selected
text-region model) -> the translated-pdf renderer (with the selected inpaint model). Translation is
replaced by an invisible word joiner, so nothing is drawn and only erasing shows in the output.

Per page and in total it reports:
  found        text items with a block whose text matches (similarity >= 0.5) / all items, by kind
  misread      items with a block over them whose text does not match
  false pos.   blocks over no text item (art read as text)
  outline      bubble-outline pixels changed by the erase (% of all outline pixels)
  art          pixels changed outside text strokes (dilated 6 px) and outside bubble interiors
  residue      text-stroke pixels of found items still differing from the clean page
  seconds      OCR + finding + erasing per page
and, for sound effects and narration, the stage that lost them: OCR line, region box, final block.

Usage: manga_bench.py PAGES_DIR --repo REPO [--regions MODEL.onnx] [--inpaint MODEL] [--sfx replace]
                      [--fine-ocr MODEL_ID] [--crop-reader FOLDER] [--out results.json] [--render DIR] [--text "译文"]

Real pages (kept outside the repo): a folder per page with the page image and a hand-made truth.json:
  {"image": "page.png",
   "items": [{"kind": "bubble" | "narration" | "sfx" | "ignore", "text": "…", "box": [x0, y0, x1, y1],
              "bubble": [x0, y0, x1, y1]}, …],      # optional: the whole bubble or caption box
   "outlines": [[[x, y], [x, y], …], …]}     # optional: bubble / caption outlines as polygons
With a "bubble" box, its dark pixels away from the text box (outline, tail) count as outline.
Pixels are in the image's own size. With no clean page, "residue" is the share of ink pixels in erased
text boxes (pixels far from the box's own background) the output left unchanged; outline and art use
the polygons (drawn 4 px wide) and the text boxes.
"""

from __future__ import annotations

import argparse
import difflib
import io
import json
import re
import subprocess
import sys
import tempfile
import time
import types
import unicodedata
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image


def norm_text(s: str) -> str:
    s = unicodedata.normalize("NFKC", s or "").upper()
    return re.sub(r"[\s\W_]+", "", s)


def similar(a: str, b: str) -> float:
    a, b = norm_text(a), norm_text(b)
    if not a or not b:
        return 0.0
    return difflib.SequenceMatcher(None, a, b).ratio()


def to_norm(box_px, size):
    x0, y0, x1, y1 = box_px
    w, h = size
    return [y0 / h * 1000, x0 / w * 1000, y1 / h * 1000, x1 / w * 1000]


def overlap(a, b) -> float:
    """Intersection over the smaller box ([y0, x0, y1, x1])."""
    iy = max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
    ix = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    inter = iy * ix
    sa = max(1e-6, (a[2] - a[0]) * (a[3] - a[1]))
    sb = max(1e-6, (b[2] - b[0]) * (b[3] - b[1]))
    return inter / min(sa, sb)


def vision_page(repo: Path, pdf: Path, dpi: int = 200) -> dict:
    out = subprocess.run([str(repo / "bin" / "vision-ocr"), str(pdf), "--lang", "auto", "--dpi", str(dpi), "--stream-pages"],
                         capture_output=True, text=True, check=True).stdout
    for line in out.splitlines():
        if line.strip().startswith("{"):
            ev = json.loads(line)
            if ev.get("event", "page") == "page":
                return ev
    return {}


def read_cbz_page(cbz: Path) -> Image.Image:
    with zipfile.ZipFile(cbz) as z:
        name = sorted(n for n in z.namelist() if n.lower().endswith((".jpg", ".jpeg", ".png")))[0]
        return Image.open(io.BytesIO(z.read(name))).convert("RGB")


def render_plain(repo: Path, pdf: Path, tmp: Path) -> Image.Image:
    """The page through the same renderer with nothing to erase (the reference for pixel changes)."""
    layout = tmp / "empty.json"
    layout.write_text(json.dumps({"pages": [{"page": 1, "blocks": []}]}))
    pages = tmp / f"plain_{pdf.stem}_{time.time_ns()}"
    pages.mkdir()
    subprocess.run([str(repo / "bin" / "translated-pdf"), str(pdf), str(layout), str(tmp / "plain.pdf"), "--render-pages-dir", str(pages)],
                   check=True, capture_output=True)
    return Image.open(sorted(pages.iterdir())[0]).convert("RGB")


def dilate(mask: np.ndarray, r: int) -> np.ndarray:
    if r <= 0:
        return mask
    img = Image.fromarray(mask.astype(np.uint8) * 255)
    from PIL import ImageFilter
    return np.asarray(img.filter(ImageFilter.MaxFilter(2 * r + 1))) > 0


def load_real_page(pdir: Path, truth: dict, tmp: Path):
    """Masks, page.pdf and size for a hand-annotated real page (no clean page)."""
    from PIL import ImageDraw

    img = Image.open(pdir / truth.get("image", "page.png")).convert("RGB")
    w, h = img.size
    truth["size"] = [w, h]
    pdf = tmp / "page.pdf"
    img.save(pdf, resolution=150.0)
    lum = np.asarray(img.convert("L")).astype(np.int16)
    text = np.zeros((h, w), bool)
    for it in truth["items"]:
        x0, y0, x1, y1 = [int(v) for v in it["box"]]
        box = lum[y0:y1, x0:x1]
        if box.size == 0:
            continue
        bg = int(np.median(box))
        text[y0:y1, x0:x1] = np.abs(box - bg) > 60
    outline_img = Image.new("L", (w, h), 0)
    interior_img = Image.new("L", (w, h), 0)
    for poly in truth.get("outlines", []):
        pts = [tuple(p) for p in poly]
        if len(pts) >= 3:
            ImageDraw.Draw(interior_img).polygon(pts, fill=255)
            ImageDraw.Draw(outline_img).line(pts + [pts[0]], fill=255, width=4)
    outline = np.asarray(outline_img) > 0
    interior = np.asarray(interior_img) > 0
    for it in truth["items"]:
        if len(it.get("bubble") or []) != 4:
            continue
        bx0, by0, bx1, by1 = [int(v) for v in it["bubble"]]
        x0, y0, x1, y1 = [int(v) for v in it["box"]]
        zone = np.zeros((h, w), bool)
        zone[max(0, by0 - 4):by1 + 4, max(0, bx0 - 4):bx1 + 4] = True
        zone[max(0, y0 - 6):y1 + 6, max(0, x0 - 6):x1 + 6] = False
        outline |= zone & (lum < 110)
        interior[by0:by1, bx0:bx1] = True
    interior &= ~outline
    return {"text": text, "outline": outline, "interior": interior}, pdf, None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("pages", type=Path)
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--regions", default=None)
    ap.add_argument("--inpaint", default=None)
    ap.add_argument("--sfx", default="replace")
    ap.add_argument("--fine-ocr", default=None, help="MLX OCR model id or folder for regions Vision cannot read")
    ap.add_argument("--crop-reader", default=None, help="crop reader model folder (recognizeText.cropText)")
    ap.add_argument("--regions2", default=None, help="a second text-region model, combined with --regions")
    ap.add_argument("--out", type=Path, default=None)
    ap.add_argument("--render", type=Path, default=None, help="save the output pages here")
    ap.add_argument("--text", default="\u2060", help="placeholder translation (default: invisible word joiner)")
    args = ap.parse_args()

    repo = args.repo.resolve()
    sys.path.insert(0, str(repo))
    import comic_translator  # noqa: E402
    import pdf_translator  # noqa: E402

    placeholder = args.text

    def fake_batch(texts, **_kw):
        return [placeholder for _ in texts], None

    comic_translator.translate_batch = fake_batch
    captured: dict = {}
    real_prepare = pdf_translator.prepare_comic_translation_payload

    def capture_prepare(page_blocks_by_page, **kw):
        captured["classified"] = page_blocks_by_page
        res = real_prepare(page_blocks_by_page=page_blocks_by_page, **kw)
        captured["payload"] = res
        return res

    pdf_translator.prepare_comic_translation_payload = capture_prepare

    detections_log: list = []
    if args.regions:
        det = comic_translator.get_comic_detector(args.regions, second_model_path=args.regions2)
        real_detect = det.detect

        def logged_detect(image, score_thresh=0.35):
            res = real_detect(image, score_thresh=score_thresh)
            detections_log.append(res)
            return res

        det.detect = logged_detect

    fine_ocr = None
    if args.fine_ocr:
        import ocr_mlx  # noqa: E402
        engine = ocr_mlx.OcrEngine(model_id=args.fine_ocr, layout_model_id=None, mode="plain")
        if hasattr(engine, "recognize_crop"):
            fine_ocr = engine.recognize_crop

    totals = {"items": {}, "found": {}, "misread": {}, "fp": 0, "outline_changed": 0, "outline_px": 0, "art_changed": 0,
              "residue": 0, "residue_px": 0, "seconds": 0.0, "pages": 0, "stages": {}}
    per_page = []
    for pdir in sorted(p for p in args.pages.iterdir() if (p / "truth.json").is_file()):
        truth = json.loads((pdir / "truth.json").read_text())
        with tempfile.TemporaryDirectory(prefix="mbench_") as tmp_s:
            tmp = Path(tmp_s)
            real = not (pdir / "masks.npz").is_file()
            if real:
                masks, page_pdf, _ = load_real_page(pdir, truth, tmp)
                clean_pdf = None
            else:
                masks = np.load(pdir / "masks.npz")
                page_pdf = pdir / "page.pdf"
                clean_pdf = tmp / "clean.pdf"
                Image.open(pdir / "clean.png").convert("RGB").save(clean_pdf, resolution=150.0)
            size = tuple(truth["size"])
            t0 = time.perf_counter()
            ev = vision_page(repo, page_pdf)
            t_ocr = time.perf_counter() - t0
            page = types.SimpleNamespace(lines=ev.get("lines") or [], blocks=ev.get("blocks") or [], regions=[], is_vertical=bool(ev.get("is_vertical")))
            doc = types.SimpleNamespace(file=str(page_pdf), pages=[page])
            detections_log.clear()
            cbz = tmp / "out.cbz"
            kwargs = dict(target_lang="zh-Hans", engine="google", sfx_strategy=args.sfx, export_cbz_path=cbz,
                          text_regions_model=args.regions, inpaint_model=args.inpaint, compress_jpeg=False)
            if args.crop_reader:
                kwargs["crop_reader_model"] = args.crop_reader
            if args.regions2:
                kwargs["second_text_regions_model"] = args.regions2
            if fine_ocr is not None:
                kwargs["fine_ocr"] = fine_ocr
            t1 = time.perf_counter()
            pdf_translator.export_translated_pdf(doc, tmp / "out.pdf", **kwargs)
            t_rest = time.perf_counter() - t1
            out_img = read_cbz_page(cbz)
            plain = render_plain(repo, page_pdf, tmp)
            clean = render_plain(repo, clean_pdf, tmp) if clean_pdf is not None else None
        osz = out_img.size
        if args.render:
            args.render.mkdir(parents=True, exist_ok=True)
            out_img.save(args.render / f"{pdir.name}.png")

        def rs(m):
            return np.asarray(Image.fromarray(m.astype(np.uint8) * 255).resize(osz, Image.Resampling.NEAREST)) > 0

        text_m, outline_m, interior_m = rs(masks["text"]), rs(masks["outline"]), rs(masks["interior"])
        out_a = np.asarray(out_img).astype(np.int16)
        plain_a = np.asarray(plain.resize(osz)).astype(np.int16)
        clean_a = np.asarray(clean.resize(osz)).astype(np.int16) if clean is not None else None
        changed = np.abs(out_a - plain_a).max(axis=2) > 48
        # Outline pixels right next to text strokes may have to change (text touching the outline).
        outline_eval = outline_m & ~dilate(text_m, 2)
        outline_changed = int((changed & outline_eval).sum())
        art_zone = ~(dilate(text_m, 6) | interior_m)
        art_changed = int((changed & art_zone).sum())

        classified = (captured.get("classified") or [[]])[0]
        payload_blocks = (captured.get("payload") or {}).get("pages", [{}])[0].get("blocks", [])
        final_boxes = {tuple(round(v, 3) for v in b["bbox"]) for b in payload_blocks}
        final = [b for b in classified if tuple(round(v, 3) for v in b["bbox"]) in final_boxes]
        dets = detections_log[0] if detections_log else None
        det_boxes = [] if dets is None else [b for k in ("bubbles", "text_bubbles", "text_free") for b in dets.get(k, [])]

        page_res = {"page": pdir.name, "items": [], "fp": [], "seconds": round(t_ocr + t_rest, 2),
                    "outline_changed_pct": round(100 * outline_changed / max(1, int(outline_eval.sum())), 3), "art_changed_px": art_changed,
                    "blocks": [{k: v for k, v in b.items() if k not in ("lines",)} for b in payload_blocks]}
        used = set()
        residue = residue_px = 0
        for it in truth["items"]:
            nb = to_norm(it["box"], size)
            kind = it["kind"]
            if kind == "ignore":  # lettering too unclear to transcribe: not scored, not art
                continue
            hits = [(i, b) for i, b in enumerate(final) if overlap(nb, b["bbox"]) >= 0.5]
            best = max((similar(it["text"], b["text"]) for _, b in hits), default=0.0)
            for i, _ in hits:
                used.add(i)
            status = "found" if best >= 0.5 else ("misread" if hits else "missed")
            lines = [l for l in page.lines if len(l.get("bbox", [])) == 4 and overlap(nb, l["bbox"]) >= 0.5]
            stage = {
                "ocr_line": bool(lines),
                "ocr_text": " ".join(l.get("text", "") for l in lines)[:40],
                "region_box": any(overlap(nb, b) >= 0.5 for b in det_boxes) if dets is not None else None,
                "final_text": " | ".join(b["text"] for _, b in hits)[:40],
            }
            page_res["items"].append({"kind": kind, "text": it["text"], "status": status, **stage})
            totals["items"][kind] = totals["items"].get(kind, 0) + 1
            if status == "found":
                totals["found"][kind] = totals["found"].get(kind, 0) + 1
            if status == "misread":
                totals["misread"][kind] = totals["misread"].get(kind, 0) + 1
            if kind in ("sfx", "narration") and status != "found":
                where = ("OCR 没读到、也没有区域框" if not stage["ocr_line"] and not stage["region_box"]
                         else "有区域框但没读出文字" if stage["region_box"] and not stage["ocr_line"]
                         else "读到了但后面被丢掉" if stage["ocr_line"] and not hits
                         else "读错")
                key = f"{kind}: {where}"
                totals["stages"][key] = totals["stages"].get(key, 0) + 1
            if status == "found":  # residue of items the pipeline meant to erase and translate
                x0, y0, x1, y1 = it["box"]
                sx, sy = osz[0] / size[0], osz[1] / size[1]
                region = np.zeros(text_m.shape, bool)
                region[int(y0 * sy):int(y1 * sy) + 1, int(x0 * sx):int(x1 * sx) + 1] = True
                tm = text_m & region
                if clean_a is not None:
                    left = int((tm & (np.abs(out_a - clean_a).max(axis=2) > 60)).sum())
                else:
                    # No clean page: ink the erase left as it was.
                    left = int((tm & (np.abs(out_a - plain_a).max(axis=2) <= 48)).sum())
                residue_px += int(tm.sum())
                residue += left
                page_res["items"][-1]["residue"] = [left, int(tm.sum())]
        for i, b in enumerate(final):
            if i in used:
                continue
            if not any(overlap(to_norm(it["box"], size), b["bbox"]) >= 0.2 for it in truth["items"]):
                page_res["fp"].append(b["text"][:30])
        page_res["residue_pct"] = round(100 * residue / max(1, residue_px), 2)
        totals["fp"] += len(page_res["fp"])
        totals["outline_changed"] += outline_changed
        totals["outline_px"] += int(outline_eval.sum())
        totals["art_changed"] += art_changed
        totals["residue"] += residue
        totals["residue_px"] += residue_px
        totals["seconds"] += t_ocr + t_rest
        totals["pages"] += 1
        per_page.append(page_res)
        found = sum(1 for i in page_res["items"] if i["status"] == "found")
        print(f"{pdir.name}: found {found}/{len(page_res['items'])}  fp {len(page_res['fp'])}  outline {page_res['outline_changed_pct']}%  "
              f"art {art_changed}px  residue {page_res['residue_pct']}%  {page_res['seconds']}s", flush=True)

    summary = {
        "found": {k: f"{totals['found'].get(k, 0)}/{v}" for k, v in totals["items"].items()},
        "misread": totals["misread"],
        "false_positives": totals["fp"],
        "outline_changed_pct": round(100 * totals["outline_changed"] / max(1, totals["outline_px"]), 3),
        "art_changed_px_per_page": round(totals["art_changed"] / max(1, totals["pages"])),
        "residue_pct": round(100 * totals["residue"] / max(1, totals["residue_px"]), 2),
        "seconds_per_page": round(totals["seconds"] / max(1, totals["pages"]), 2),
        "lost_at": totals["stages"],
    }
    print(json.dumps(summary, ensure_ascii=False, indent=1))
    if args.out:
        args.out.write_text(json.dumps({"summary": summary, "pages": per_page}, ensure_ascii=False, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
