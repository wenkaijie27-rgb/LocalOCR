#!/usr/bin/env python3
"""Measure text-region models alone (no reading, no erasing) on the pages manga_bench.py uses.

For each page it runs the region model the way the pipeline does (get_comic_detector(...).detect at the
pipeline's threshold) on the page image and compares the boxes with the hand-marked items:

  boxed        an item counts as boxed when one region box (text, free text or bubble) covers at least half of
               the item's text box: intersection / smaller box >= 0.5, the rule manga_bench uses
  on artwork   text boxes (not bubble outlines) that cover less than 20% of every marked text box and bubble:
               boxes on drawings, panel lines or screentone, or on lettering nobody marked (page numbers, tiny
               notes), so read it as an upper bound
  seconds      detect() time per page (session already loaded; the first page also times the warm-up)

Usage: region_bench.py PAGES_DIR --repo REPO --regions MODEL.onnx [--regions2 MODEL.onnx] [--out results.json]
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

from PIL import Image


def to_norm(box_px, size):
    x0, y0, x1, y1 = box_px
    w, h = size
    return [y0 / h * 1000, x0 / w * 1000, y1 / h * 1000, x1 / w * 1000]


def overlap(a, b) -> float:
    """Intersection over the smaller box ([y0, x0, y1, x1])."""
    iy = max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
    ix = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    sa = max(1e-6, (a[2] - a[0]) * (a[3] - a[1]))
    sb = max(1e-6, (b[2] - b[0]) * (b[3] - b[1]))
    return iy * ix / min(sa, sb)


def covered_share(a, b) -> float:
    """Share of box a inside box b."""
    iy = max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
    ix = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    return iy * ix / max(1e-6, (a[2] - a[0]) * (a[3] - a[1]))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("pages", type=Path)
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--regions", required=True)
    ap.add_argument("--regions2", default=None, help="a second region model, merged as the pipeline merges it")
    ap.add_argument("--out", type=Path, default=None)
    args = ap.parse_args()
    sys.path.insert(0, str(args.repo))
    import comic_translator as ct  # noqa: E402

    det = ct.get_comic_detector(args.regions)
    if args.regions2:
        det = ct.CombinedRegionDetector([det, ct.get_comic_detector(args.regions2)])
    totals = {"items": {}, "boxed": {}, "boxes": 0, "on_art": 0, "seconds": 0.0, "pages": 0}
    pages = []
    for pdir in sorted(p for p in args.pages.iterdir() if (p / "truth.json").is_file()):
        truth = json.loads((pdir / "truth.json").read_text())
        img = Image.open(pdir / truth.get("image", "page.png")).convert("RGB")
        size = img.size
        t0 = time.perf_counter()
        res = det.detect(img, score_thresh=0.30)  # the threshold classify_page_blocks uses
        secs = time.perf_counter() - t0
        all_boxes = [b for k in ("bubbles", "text_bubbles", "text_free", "weak_free") for b in res.get(k, [])]
        text_boxes = [b for k in ("text_bubbles", "text_free", "weak_free") for b in res.get(k, [])]
        marked = [to_norm(it["box"], size) for it in truth["items"]]
        bubbles = truth.get("bubbles") or []
        marked += [to_norm(b["box"], size) for b in bubbles if isinstance(b, dict)]
        marked += [to_norm(it["bubble"], size) for it in truth["items"] if isinstance(it.get("bubble"), list) and len(it["bubble"]) == 4]
        page = {"page": pdir.name, "seconds": round(secs, 2), "missed": [], "on_art": 0, "boxes": len(text_boxes)}
        for it in truth["items"]:
            kind = it["kind"]
            if kind == "ignore":  # lettering too unclear to transcribe: not scored, not art
                continue
            nb = to_norm(it["box"], size)
            hit = any(overlap(nb, b) >= 0.5 for b in all_boxes)
            totals["items"][kind] = totals["items"].get(kind, 0) + 1
            if hit:
                totals["boxed"][kind] = totals["boxed"].get(kind, 0) + 1
            else:
                page["missed"].append({"kind": kind, "text": it["text"]})
        for b in text_boxes:
            if all(covered_share(b, m) < 0.2 for m in marked):
                page["on_art"] += 1
        totals["boxes"] += len(text_boxes)
        totals["on_art"] += page["on_art"]
        totals["seconds"] += secs
        totals["pages"] += 1
        pages.append(page)
        print(f"{pdir.name}: missed {len(page['missed'])}  on art {page['on_art']}/{len(text_boxes)}  {secs:.2f}s", flush=True)
    n = max(1, totals["pages"])
    summary = {
        "boxed": {k: f"{totals['boxed'].get(k, 0)}/{v}" for k, v in totals["items"].items()},
        "text_boxes": totals["boxes"],
        "on_art": totals["on_art"],
        "seconds_per_page": round(totals["seconds"] / n, 2),
    }
    print(json.dumps(summary, ensure_ascii=False))
    if args.out:
        args.out.write_text(json.dumps({"summary": summary, "pages": pages}, ensure_ascii=False, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
