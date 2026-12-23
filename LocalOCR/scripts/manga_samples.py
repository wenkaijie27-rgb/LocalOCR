#!/usr/bin/env python3
"""Synthetic manga pages with ground truth, for measuring text erasing and text finding.

Every page is drawn from scratch (shapes, tones and system fonts only), so nothing here is copied from a
real comic. For each page it writes:
  page.png / page.pdf   the page with text
  clean.png             the same page without any text (what a perfect eraser would give)
  truth.json            every text item (kind, text, box, vertical, rotation) and the bubble geometry
  masks.npz             per-pixel masks: text strokes, bubble outlines (with tails), bubble interiors

Usage: manga_samples.py OUT_DIR [--pages 8] [--seed 7]
"""

from __future__ import annotations

import argparse
import json
import math
import random
from pathlib import Path
from typing import List, Optional, Tuple

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

W, H = 1200, 1700
FONTS = Path("/System/Library/Fonts")
SUPP = FONTS / "Supplemental"
JP_FONTS = [
    FONTS / "ヒラギノ角ゴシック W3.ttc",
    FONTS / "ヒラギノ角ゴシック W6.ttc",
    FONTS / "ヒラギノ明朝 ProN.ttc",
    FONTS / "ヒラギノ丸ゴ ProN W4.ttc",
]
SFX_JP_FONTS = [FONTS / "ヒラギノ角ゴシック W9.ttc", FONTS / "ヒラギノ角ゴシック W8.ttc"]
EN_FONTS = [SUPP / "Comic Sans MS.ttf", SUPP / "Chalkboard.ttc", FONTS / "MarkerFelt.ttc"]
SFX_EN_FONTS = [SUPP / "Impact.ttf", SUPP / "Comic Sans MS Bold.ttf"]

JP_LINES = [
    "まさか本当に来るとは", "ちょっと待って", "今日はここまでだ", "もう一度だけ聞く", "それは秘密です",
    "気をつけて行こう", "どうして知ってるの", "先に帰っていいよ", "約束したはずだ", "大丈夫だから",
    "全然分からない", "明日また会おう", "誰かいるのか", "本気で言ってるの", "ありがとう",
]
JP_NARRATION = ["その夜、町は静かだった", "三年後", "東京・新宿", "あの日から全てが変わった", "翌朝"]
EN_LINES = [
    "WAIT FOR ME!", "I TOLD YOU SO.", "WHERE ARE WE?", "LET'S GO HOME.", "THAT'S NOT FAIR!",
    "WHO ARE YOU?", "KEEP RUNNING!", "IT'S OVER.",
]
EN_NARRATION = ["MEANWHILE...", "THREE YEARS LATER", "THE NEXT MORNING"]
SFX_JP = ["ドン", "ゴゴゴ", "バン", "ザワ", "ドキドキ", "ガシャン", "シーン"]
SFX_EN = ["BOOM", "CRASH", "BANG", "WHAM", "THUD"]


def font(path: Path, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(path), size)


# ---------- backgrounds ----------

def tone_dots(w: int, h: int, spacing: float, radius: float, gray: int = 0, angle: float = 45.0) -> Image.Image:
    """Halftone dots on white (an "L" image)."""
    img = Image.new("L", (w, h), 255)
    d = ImageDraw.Draw(img)
    a = math.radians(angle)
    ca, sa = math.cos(a), math.sin(a)
    n = int(max(w, h) * 1.5 / spacing) + 2
    for i in range(-n, n):
        for j in range(-n, n):
            x = (i * ca - j * sa) * spacing + w / 2
            y = (i * sa + j * ca) * spacing + h / 2
            if -radius <= x <= w + radius and -radius <= y <= h + radius:
                d.ellipse([x - radius, y - radius, x + radius, y + radius], fill=gray)
    return img


def gradient(w: int, h: int, top: int, bottom: int, horizontal: bool = False) -> Image.Image:
    if horizontal:
        row = np.linspace(top, bottom, w, dtype=np.float32)[None, :].repeat(h, 0)
    else:
        row = np.linspace(top, bottom, h, dtype=np.float32)[:, None].repeat(w, 1)
    return Image.fromarray(row.astype(np.uint8), "L")


def hatching(w: int, h: int, spacing: int, width: int, angle_deg: float) -> Image.Image:
    img = Image.new("L", (w, h), 255)
    d = ImageDraw.Draw(img)
    big = w + h
    a = math.radians(angle_deg)
    for k in range(-big, big, spacing):
        x0 = k * math.cos(a + math.pi / 2)
        y0 = k * math.sin(a + math.pi / 2)
        d.line([(x0 - big * math.cos(a), y0 - big * math.sin(a)), (x0 + big * math.cos(a), y0 + big * math.sin(a))],
               fill=40, width=width)
    return img


def panel_background(kind: str, w: int, h: int, rng: random.Random) -> Image.Image:
    if kind == "white":
        return Image.new("L", (w, h), 255)
    if kind == "dots":
        return tone_dots(w, h, rng.uniform(6, 9), rng.uniform(1.2, 2.0), gray=rng.choice([0, 60]))
    if kind == "dense":
        return tone_dots(w, h, rng.uniform(5, 7), rng.uniform(2.0, 2.8), gray=0)
    if kind == "gradient":
        return gradient(w, h, 250, rng.randint(120, 170), horizontal=rng.random() < 0.3)
    if kind == "hatch":
        return hatching(w, h, rng.randint(7, 11), 1, rng.choice([30, 45, 60, 120]))
    if kind == "flat":
        return Image.new("L", (w, h), rng.choice([200, 215, 180]))
    raise ValueError(kind)


def add_art(img: Image.Image, box: Tuple[int, int, int, int], rng: random.Random) -> None:
    """Simple line art: a few strokes and shapes, so erasing near art and art read as text both show up."""
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    for _ in range(rng.randint(3, 6)):
        kind = rng.choice(["line", "circle", "arc", "poly"])
        cx, cy = rng.randint(x0 + 20, x1 - 20), rng.randint(y0 + 20, y1 - 20)
        r = rng.randint(30, 110)
        wdt = rng.randint(2, 6)
        if kind == "line":
            d.line([(cx - r, cy - rng.randint(-r, r)), (cx + r, cy + rng.randint(-r, r))], fill=20, width=wdt)
        elif kind == "circle":
            d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=20, width=wdt)
        elif kind == "arc":
            d.arc([cx - r, cy - r, cx + r, cy + r], rng.randint(0, 180), rng.randint(200, 360), fill=20, width=wdt)
        else:
            pts = [(cx + rng.randint(-r, r), cy + rng.randint(-r, r)) for _ in range(4)]
            d.line(pts + [pts[0]], fill=20, width=wdt)
    # hair-like strands
    for _ in range(rng.randint(4, 10)):
        sx, sy = rng.randint(x0 + 10, x1 - 10), rng.randint(y0 + 10, y1 - 10)
        pts = [(sx, sy)]
        for _ in range(5):
            sx += rng.randint(-14, 14)
            sy += rng.randint(4, 16)
            pts.append((sx, sy))
        d.line(pts, fill=10, width=2)


# ---------- bubbles ----------

def bubble_shape_mask(shape: str, box: Tuple[int, int, int, int], rng: random.Random) -> Image.Image:
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    x0, y0, x1, y1 = box
    if shape == "ellipse":
        d.ellipse(box, fill=255)
    elif shape == "round":
        d.rounded_rectangle(box, radius=min(x1 - x0, y1 - y0) // 4, fill=255)
    elif shape == "rect":
        d.rectangle(box, fill=255)
    elif shape == "cloud":
        cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        rx, ry = (x1 - x0) / 2, (y1 - y0) / 2
        d.ellipse([cx - rx * 0.82, cy - ry * 0.82, cx + rx * 0.82, cy + ry * 0.82], fill=255)
        n = 11
        for k in range(n):
            a = 2 * math.pi * k / n
            px, py = cx + rx * 0.78 * math.cos(a), cy + ry * 0.78 * math.sin(a)
            r = min(rx, ry) * 0.28
            d.ellipse([px - r, py - r, px + r, py + r], fill=255)
    elif shape == "jagged":
        cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        rx, ry = (x1 - x0) / 2, (y1 - y0) / 2
        pts = []
        n = 22
        for k in range(n):
            a = 2 * math.pi * k / n
            f = 1.0 if k % 2 == 0 else rng.uniform(0.74, 0.84)
            pts.append((cx + rx * f * math.cos(a), cy + ry * f * math.sin(a)))
        d.polygon(pts, fill=255)
    return m


def tail_mask(box: Tuple[int, int, int, int], rng: random.Random) -> Image.Image:
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    x0, y0, x1, y1 = box
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    side = rng.choice(["bottom", "top", "left", "right"])
    span = 16
    if side == "bottom":
        base = [(cx - span, y1 - 12), (cx + span, y1 - 12)]
        tip = (cx + rng.randint(-60, 60), y1 + rng.randint(35, 60))
    elif side == "top":
        base = [(cx - span, y0 + 12), (cx + span, y0 + 12)]
        tip = (cx + rng.randint(-60, 60), y0 - rng.randint(35, 60))
    elif side == "left":
        base = [(x0 + 12, cy - span), (x0 + 12, cy + span)]
        tip = (x0 - rng.randint(35, 60), cy + rng.randint(-40, 40))
    else:
        base = [(x1 - 12, cy - span), (x1 - 12, cy + span)]
        tip = (x1 + rng.randint(35, 60), cy + rng.randint(-40, 40))
    d.polygon(base + [tip], fill=255)
    return m


def outline_of(mask: Image.Image, width: int) -> Image.Image:
    """Ring of `width` px just inside the shape's edge."""
    eroded = mask.filter(ImageFilter.MinFilter(2 * width + 1))
    return ImageChops.subtract(mask, eroded)


# ---------- text ----------

def draw_horizontal(lines: List[str], fnt: ImageFont.FreeTypeFont, center: Tuple[float, float], fill: int,
                    stroke: int = 0, stroke_fill: int = 255) -> Tuple[Image.Image, Image.Image]:
    """Returns (ink layer L where 0 = ink colour mixed by alpha, alpha layer)."""
    lh = int(fnt.size * 1.25)
    widths = [fnt.getbbox(t, stroke_width=stroke)[2] for t in lines]
    tw, th = max(widths), lh * len(lines)
    x = center[0] - tw / 2
    y = center[1] - th / 2
    color = Image.new("L", (W, H), stroke_fill)
    alpha = Image.new("L", (W, H), 0)
    dc, da = ImageDraw.Draw(color), ImageDraw.Draw(alpha)
    for i, t in enumerate(lines):
        lx = x + (tw - widths[i]) / 2
        dc.text((lx, y + i * lh), t, font=fnt, fill=fill, stroke_width=stroke, stroke_fill=stroke_fill)
        da.text((lx, y + i * lh), t, font=fnt, fill=255, stroke_width=stroke, stroke_fill=255)
    return color, alpha


def draw_vertical(columns: List[str], fnt: ImageFont.FreeTypeFont, center: Tuple[float, float], fill: int,
                  stroke: int = 0, stroke_fill: int = 255) -> Tuple[Image.Image, Image.Image]:
    """Japanese vertical text: columns right to left, characters top to bottom."""
    step = int(fnt.size * 1.08)
    colw = int(fnt.size * 1.35)
    th = step * max(len(c) for c in columns)
    tw = colw * len(columns)
    color = Image.new("L", (W, H), stroke_fill)
    alpha = Image.new("L", (W, H), 0)
    dc, da = ImageDraw.Draw(color), ImageDraw.Draw(alpha)
    x_right = center[0] + tw / 2
    y0 = center[1] - th / 2
    for ci, col in enumerate(columns):
        cx = x_right - colw * ci - colw / 2
        for k, ch in enumerate(col):
            bb = fnt.getbbox(ch)
            cw = bb[2] - bb[0]
            dc.text((cx - cw / 2 - bb[0], y0 + k * step), ch, font=fnt, fill=fill, stroke_width=stroke, stroke_fill=stroke_fill)
            da.text((cx - cw / 2 - bb[0], y0 + k * step), ch, font=fnt, fill=255, stroke_width=stroke, stroke_fill=255)
    return color, alpha


def split_columns(text: str, per: int) -> List[str]:
    return [text[i:i + per] for i in range(0, len(text), per)]


def rotate_layers(color: Image.Image, alpha: Image.Image, angle: float, center: Tuple[float, float], bg: int):
    return (color.rotate(angle, resample=Image.Resampling.BICUBIC, center=center, fillcolor=bg),
            alpha.rotate(angle, resample=Image.Resampling.BICUBIC, center=center, fillcolor=0))


def bbox_of(alpha: Image.Image) -> Optional[List[int]]:
    b = alpha.point(lambda v: 255 if v > 40 else 0).getbbox()
    return list(b) if b else None


# ---------- page ----------

class Page:
    def __init__(self, rng: random.Random):
        self.rng = rng
        self.base = Image.new("L", (W, H), 255)          # everything except text
        self.text_color = Image.new("L", (W, H), 255)
        self.text_alpha = Image.new("L", (W, H), 0)
        self.outline = np.zeros((H, W), bool)
        self.interior = np.zeros((H, W), bool)
        self.items: List[dict] = []
        self.bubbles: List[dict] = []
        self.occupied: List[Tuple[int, int, int, int]] = []

    def free(self, box, pad=14) -> bool:
        x0, y0, x1, y1 = box
        for a in self.occupied:
            if x0 - pad < a[2] and a[0] < x1 + pad and y0 - pad < a[3] and a[1] < y1 + pad:
                return False
        return True

    def add_text(self, kind: str, text: str, color: Image.Image, alpha: Image.Image, vertical: bool, rotation: float,
                 bubble: Optional[int] = None) -> None:
        box = bbox_of(alpha)
        if box is None:
            return
        self.text_color = Image.composite(color, self.text_color, alpha)
        self.text_alpha = ImageChops.lighter(self.text_alpha, alpha)
        self.items.append({"kind": kind, "text": text, "box": box, "vertical": vertical, "rotation": rotation, "bubble": bubble})

    def bubble(self, panel, rng: random.Random) -> None:
        px0, py0, px1, py1 = panel
        lang = rng.choice(["jv", "jv", "jh", "en"])
        if lang == "en":
            t = rng.choice(EN_LINES)
            words = t.split()
            lines = [" ".join(words[:len(words) // 2 + 1]), " ".join(words[len(words) // 2 + 1:])] if len(words) > 2 else [t]
            lines = [l for l in lines if l]
            fnt = font(rng.choice(EN_FONTS), rng.randint(24, 30))
            tw = max(fnt.getbbox(l)[2] for l in lines)
            th = int(fnt.size * 1.25) * len(lines)
        elif lang == "jh":
            t = rng.choice(JP_LINES)
            lines = split_columns(t, 6)
            fnt = font(rng.choice(JP_FONTS), rng.randint(24, 30))
            tw = max(fnt.getbbox(l)[2] for l in lines)
            th = int(fnt.size * 1.25) * len(lines)
        else:
            t = rng.choice(JP_LINES)
            lines = split_columns(t, rng.choice([4, 5, 6]))
            fnt = font(rng.choice(JP_FONTS), rng.randint(24, 30))
            tw = int(fnt.size * 1.35) * len(lines)
            th = int(fnt.size * 1.08) * max(len(c) for c in lines)
        shape = rng.choice(["ellipse", "ellipse", "round", "cloud", "jagged", "rect"])
        grow = {"ellipse": 1.55, "cloud": 1.65, "jagged": 1.75, "round": 1.3, "rect": 1.25}[shape]
        bw, bh = int(tw * grow + 30), int(th * grow + 30)
        for _ in range(40):
            if px1 - px0 - bw - 60 < 0 or py1 - py0 - bh - 60 < 0:
                return
            bx = rng.randint(px0 + 30, px1 - bw - 30)
            by = rng.randint(py0 + 30, py1 - bh - 30)
            box = (bx, by, bx + bw, by + bh)
            if self.free((box[0] - 60, box[1] - 60, box[2] + 60, box[3] + 60)):
                break
        else:
            return
        shape_m = bubble_shape_mask(shape, box, rng)
        if shape != "rect":
            shape_m = ImageChops.lighter(shape_m, tail_mask(box, rng))
        ow = rng.randint(2, 5)
        ring = outline_of(shape_m, ow)
        fill_kind = rng.choice(["white", "white", "gray", "tint", "gradient", "tone"])
        fill_img = {
            "white": lambda: Image.new("L", (W, H), 255),
            "gray": lambda: Image.new("L", (W, H), rng.choice([225, 235])),
            "tint": lambda: Image.new("L", (W, H), 238),
            "gradient": lambda: gradient(W, H, 255, 200),
            "tone": lambda: tone_dots(W, H, 6, 1.0, gray=120),
        }[fill_kind]()
        self.base.paste(fill_img, (0, 0), shape_m)
        self.base.paste(0, (0, 0), ring)
        self.outline |= np.asarray(ring) > 0
        inner = ImageChops.subtract(shape_m, ring)
        self.interior |= np.asarray(inner) > 0
        bidx = len(self.bubbles)
        self.bubbles.append({"box": list(box), "shape": shape, "fill": fill_kind, "outline": ow})
        self.occupied.append((box[0] - 40, box[1] - 40, box[2] + 40, box[3] + 40))
        cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
        if lang == "jv":
            c, a = draw_vertical(lines, fnt, (cx, cy), 10)
        else:
            c, a = draw_horizontal(lines, fnt, (cx, cy), 10)
        self.add_text("bubble", t, c, a, lang == "jv", 0.0, bidx)
        if fill_kind == "tint":
            self.tints.append(shape_m)

    def narration(self, panel, rng: random.Random, on_tone: bool) -> None:
        px0, py0, px1, py1 = panel
        jp = rng.random() < 0.7
        t = rng.choice(JP_NARRATION if jp else EN_NARRATION)
        vertical = jp and rng.random() < 0.5
        fnt = font(rng.choice(JP_FONTS if jp else EN_FONTS), rng.randint(22, 28))
        if vertical:
            lines = split_columns(t, 7)
            tw, th = int(fnt.size * 1.35) * len(lines), int(fnt.size * 1.08) * max(len(c) for c in lines)
        else:
            lines = split_columns(t, 10) if jp else [t]
            tw, th = max(fnt.getbbox(l)[2] for l in lines), int(fnt.size * 1.25) * len(lines)
        bw, bh = tw + 30, th + 26
        for _ in range(40):
            if px1 - px0 - bw - 20 < 0 or py1 - py0 - bh - 20 < 0:
                return
            bx = rng.randint(px0 + 10, px1 - bw - 10)
            by = rng.randint(py0 + 10, py1 - bh - 10)
            box = (bx, by, bx + bw, by + bh)
            if self.free(box):
                break
        else:
            return
        self.occupied.append(box)
        cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
        if on_tone:
            # Borderless narration straight on the tone: black text with a thin white edge.
            draw = draw_vertical if vertical else draw_horizontal
            c, a = draw(lines, fnt, (cx, cy), 10, stroke=3, stroke_fill=255)
            self.add_text("narration", t, c, a, vertical, 0.0)
        else:
            d = ImageDraw.Draw(self.base)
            dark = rng.random() < 0.3
            d.rectangle(box, fill=20 if dark else 255, outline=0, width=2)
            m = Image.new("L", (W, H), 0)
            ImageDraw.Draw(m).rectangle(box, outline=255, width=2)
            self.outline |= np.asarray(m) > 0
            inner = Image.new("L", (W, H), 0)
            ImageDraw.Draw(inner).rectangle((box[0] + 2, box[1] + 2, box[2] - 2, box[3] - 2), fill=255)
            self.interior |= np.asarray(inner) > 0
            bidx = len(self.bubbles)
            self.bubbles.append({"box": list(box), "shape": "box", "fill": "black" if dark else "white", "outline": 2})
            draw = draw_vertical if vertical else draw_horizontal
            c, a = draw(lines, fnt, (cx, cy), 245 if dark else 10)
            self.add_text("narration", t, c, a, vertical, 0.0, bidx)

    def sfx(self, panel, rng: random.Random) -> None:
        px0, py0, px1, py1 = panel
        jp = rng.random() < 0.65
        t = rng.choice(SFX_JP if jp else SFX_EN)
        fnt = font(rng.choice(SFX_JP_FONTS if jp else SFX_EN_FONTS), rng.randint(64, 104))
        vertical = jp and rng.random() < 0.4
        angle = rng.uniform(-40, 40)
        style = rng.choice(["black", "black", "white", "hollow"])
        shear = rng.uniform(-0.35, 0.35)
        fill, stroke_fill = {"black": (0, 255), "white": (255, 0), "hollow": (255, 0)}[style]
        if vertical:
            tw, th = int(fnt.size * 1.35), int(fnt.size * 1.08) * len(t)
        else:
            tw, th = fnt.getbbox(t)[2], fnt.size
        diag = int(math.hypot(tw, th)) + 20
        for _ in range(40):
            if px1 - px0 - diag - 20 < 0 or py1 - py0 - diag - 20 < 0:
                return
            cx = rng.randint(px0 + diag // 2 + 10, px1 - diag // 2 - 10)
            cy = rng.randint(py0 + diag // 2 + 10, py1 - diag // 2 - 10)
            box = (cx - diag // 2, cy - diag // 2, cx + diag // 2, cy + diag // 2)
            if self.free(box, pad=0):
                break
        else:
            return
        self.occupied.append(box)
        draw = draw_vertical if vertical else draw_horizontal
        c, a = draw([t] if not vertical else [t], fnt, (cx, cy), fill, stroke=3 if style == "hollow" else 5, stroke_fill=stroke_fill)
        if style == "hollow":
            # Outline-only letters: the body shows the tone behind it.
            body = draw([t], fnt, (cx, cy), 0)[1]
            ring = ImageChops.subtract(a, body)
            c = Image.new("L", (W, H), 0)
            a = ring
        if abs(shear) > 0.05:
            m = (1, shear, -shear * cy, 0, 1, 0)
            c = c.transform((W, H), Image.Transform.AFFINE, m, resample=Image.Resampling.BICUBIC, fillcolor=stroke_fill)
            a = a.transform((W, H), Image.Transform.AFFINE, m, resample=Image.Resampling.BICUBIC, fillcolor=0)
        c, a = rotate_layers(c, a, angle, (cx, cy), stroke_fill)
        self.add_text("sfx", t, c, a, vertical, angle)


def make_page(rng: random.Random, index: int) -> Tuple[Page, Image.Image, Image.Image]:
    page = Page(rng)
    page.tints = []
    rows = rng.choice([2, 3, 3])
    margins = 40
    gutter = 22
    heights = np.array([rng.uniform(0.8, 1.2) for _ in range(rows)])
    heights = heights / heights.sum() * (H - 2 * margins - gutter * (rows - 1))
    panels = []
    y = margins
    kinds = ["white", "dots", "dense", "gradient", "hatch", "flat"]
    for r in range(rows):
        cols = rng.choice([1, 2, 2])
        x = margins
        widths = np.array([rng.uniform(0.7, 1.3) for _ in range(cols)])
        widths = widths / widths.sum() * (W - 2 * margins - gutter * (cols - 1))
        for c in range(cols):
            box = (int(x), int(y), int(x + widths[c]), int(y + heights[r]))
            panels.append(box)
            x += widths[c] + gutter
        y += heights[r] + gutter
    d = ImageDraw.Draw(page.base)
    panel_kinds = []
    for i, box in enumerate(panels):
        kind = kinds[(index + i) % len(kinds)] if i < len(kinds) else rng.choice(kinds)
        panel_kinds.append(kind)
        bg = panel_background(kind, box[2] - box[0], box[3] - box[1], rng)
        page.base.paste(bg, box[:2])
        add_art(page.base, box, rng)
        d.rectangle(box, outline=0, width=4)
    for box, kind in zip(panels, panel_kinds):
        inner = (box[0] + 6, box[1] + 6, box[2] - 6, box[3] - 6)
        for _ in range(rng.randint(1, 2)):
            page.bubble(inner, rng)
        if kind in ("dots", "dense", "gradient", "hatch", "flat"):
            for _ in range(rng.randint(1, 2)):
                page.sfx(inner, rng)
            if rng.random() < 0.6:
                page.narration(inner, rng, on_tone=True)
        elif rng.random() < 0.5:
            page.narration(inner, rng, on_tone=False)
        if kind == "white" and rng.random() < 0.5:
            page.sfx(inner, rng)
    gray = Image.composite(page.text_color, page.base, page.text_alpha)
    clean = page.base
    # Tinted bubbles: give the page colour (a light pink fill) without touching ink.
    rgb = Image.merge("RGB", (gray, gray, gray))
    clean_rgb = Image.merge("RGB", (clean, clean, clean))
    for m in page.tints:
        tint = Image.new("RGB", (W, H), (255, 228, 232))
        mult = ImageChops.multiply(rgb, tint)
        rgb = Image.composite(mult, rgb, m)
        clean_rgb = Image.composite(ImageChops.multiply(clean_rgb, tint), clean_rgb, m)
    return page, rgb, clean_rgb


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("out", type=Path)
    ap.add_argument("--pages", type=int, default=8)
    ap.add_argument("--seed", type=int, default=7)
    args = ap.parse_args()
    for i in range(args.pages):
        rng = random.Random(args.seed * 1000 + i)
        page, rgb, clean = make_page(rng, i)
        out = args.out / f"p{i + 1:02d}"
        out.mkdir(parents=True, exist_ok=True)
        rgb.save(out / "page.png")
        rgb.save(out / "page.pdf", resolution=150.0)
        clean.save(out / "clean.png")
        np.savez_compressed(out / "masks.npz", text=np.asarray(page.text_alpha) > 40, outline=page.outline, interior=page.interior)
        (out / "truth.json").write_text(json.dumps({"size": [W, H], "items": page.items, "bubbles": page.bubbles}, ensure_ascii=False, indent=1))
        kinds = {}
        for it in page.items:
            kinds[it["kind"]] = kinds.get(it["kind"], 0) + 1
        print(out.name, kinds)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
