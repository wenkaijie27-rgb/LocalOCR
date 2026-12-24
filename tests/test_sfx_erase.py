"""Erasing sound effects in the translated-page renderer, and the letter masks that guide it
(run: .venv/bin/python -m unittest discover -s tests -v)."""
import base64
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import comic_translator as ct  # noqa: E402

W, H = 400, 300
FREE = (150, 100, 166, 120)       # a letter standing alone
JOINED = (200, 90, 230, 210)      # a letter whose stroke runs into the art line
BAR = (0, 145, 400, 155)          # art crossing the page
BOX = (140, 80, 240, 220)         # the sound effect's box (x0, y0, x1, y1)


def _page() -> Image.Image:
    im = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(im)
    for r in (FREE, JOINED, BAR):
        d.rectangle(r, fill="black")
    return im


def _norm(box):
    x0, y0, x1, y1 = box
    return [y0 / H * 1000, x0 / W * 1000, y1 / H * 1000, x1 / W * 1000]


def _render(page: Image.Image, block: dict) -> np.ndarray:
    import pdf_translator as pt

    binary = pt._ensure_translated_pdf_bin()
    with tempfile.TemporaryDirectory() as t:
        t = Path(t)
        page.save(t / "p.png")
        (t / "p.json").write_text(json.dumps({"pages": [{"page": 1, "blocks": [block]}]}))
        subprocess.run([str(binary), str(t / "p.png"), str(t / "p.json"), str(t / "o.pdf"),
                        "--render-pages-dir", str(t / "pages")], check=True, capture_output=True, timeout=120)
        out = Image.open(next((t / "pages").glob("*.jpg"))).convert("L").resize((W, H))
        return np.asarray(out).astype(int)


def _sfx_block(mask: dict = None) -> dict:
    blk = {"bbox": _norm(BOX), "translated_text": "\u2060", "erase_mode": "inpaint", "region_type": "sfx",
           "tone": "sfx", "sfx_mode": "replace", "is_bubble": False}
    if mask:
        blk["erase_mask"] = mask
    return blk


def _letters_mask() -> dict:
    m = np.zeros((BOX[3] - BOX[1], BOX[2] - BOX[0]), bool)
    for x0, y0, x1, y1 in (FREE, JOINED):
        m[y0 - BOX[1]:y1 - BOX[1] + 1, x0 - BOX[0]:x1 - BOX[0] + 1] = True
    return ct._mask_payload({"box": _norm(BOX), "mask": m})


@unittest.skipUnless(sys.platform == "darwin", "the renderer is a macOS program")
class SoundEffectEraseTests(unittest.TestCase):
    def test_letters_joined_to_art_are_kept_whole_without_a_mask(self):
        out = _render(_page(), _sfx_block())
        x0, y0, x1, y1 = FREE
        # Half-erasing would remove the free letter and leave the joined one: the whole effect stays instead.
        self.assertLess(out[y0 + 2:y1 - 1, x0 + 2:x1 - 1].mean(), 80)
        x0, y0, x1, y1 = JOINED
        self.assertLess(out[y0 + 2:y0 + 40, x0 + 2:x1 - 1].mean(), 80)

    def test_letter_mask_erases_letters_that_touch_the_art(self):
        out = _render(_page(), _sfx_block(_letters_mask()))
        for x0, y0, x1, y1 in (FREE, JOINED):
            rows = [y for y in range(y0 + 2, y1 - 1) if not BAR[1] - 3 <= y <= BAR[3] + 3]
            self.assertGreater(out[rows, x0 + 2:x1 - 1].mean(), 200)
        # The art line outside the box is untouched.
        self.assertLess(out[BAR[1] + 2:BAR[3] - 1, 10:120].mean(), 60)
        self.assertLess(out[BAR[1] + 2:BAR[3] - 1, 260:390].mean(), 60)


class LetterMaskTests(unittest.TestCase):
    def test_masks_merge_over_their_joint_box(self):
        a = {"box": [0, 0, 100, 100], "mask": np.ones((10, 10), bool)}
        b = {"box": [100, 100, 200, 200], "mask": np.ones((20, 20), bool)}
        m = ct.merge_letter_masks([a, b])
        self.assertEqual([round(v) for v in m["box"]], [0, 0, 200, 200])
        self.assertEqual(m["mask"].shape, (40, 40))  # the finer cell
        self.assertTrue(m["mask"][:20, :20].all() and m["mask"][20:, 20:].all())
        self.assertFalse(m["mask"][:20, 20:].any())

    def test_a_block_takes_only_masks_of_its_own_lettering(self):
        m = {"box": [100, 100, 200, 200], "mask": np.ones((4, 4), bool)}
        self.assertIsNotNone(ct.own_letter_mask([105, 105, 195, 195], [m]))
        self.assertIsNone(ct.own_letter_mask([0, 0, 600, 600], [m]))   # a big box with a small effect inside
        self.assertIsNone(ct.own_letter_mask([400, 400, 500, 500], [m]))  # elsewhere

    def test_payload_is_a_png_over_the_box(self):
        p = ct._mask_payload({"box": [1, 2, 3, 4], "mask": np.eye(5, dtype=bool)})
        img = np.asarray(Image.open(io.BytesIO(base64.b64decode(p["png"]))))
        self.assertEqual(p["bbox"], [1, 2, 3, 4])
        self.assertTrue((img > 0).tolist() == np.eye(5, dtype=bool).tolist())

    def test_rfdetr_segmentation_gives_sound_effects_their_mask(self):
        class Session:
            def get_inputs(self):
                return [SimpleNamespace(name="input", shape=[1, 3, 640, 640])]

            def get_outputs(self):
                return [SimpleNamespace(name="dets", shape=[1, 300, 4]), SimpleNamespace(name="labels", shape=[1, 300, 2]),
                        SimpleNamespace(name="masks", shape=[1, 300, 160, 160])]

            def get_modelmeta(self):
                return SimpleNamespace(custom_metadata_map={})

            def run(self, names, feed):
                dets = np.zeros((1, 300, 4), np.float32); logits = np.full((1, 300, 2), -9.0, np.float32)
                masks = np.full((1, 300, 160, 160), -5.0, np.float32)
                dets[0, 0] = (0.25, 0.25, 0.2, 0.2)      # a box over input 96..224 (mask cells 24..56)
                logits[0, 0, 1] = 3.0
                masks[0, 0, 30:50, 30:40] = 5.0         # the letter: left part of the box
                return [dets, logits, masks][:len(names)]

        tmp = Path(tempfile.mkdtemp())
        (tmp / "config.json").write_text(json.dumps({"classes": {"0": "text", "1": "onomatopoeia"}}))
        det = ct.RFDETRRegionDetector(tmp / "m.onnx", session=Session())
        res = det.detect(Image.new("RGB", (640, 640), "white"))
        self.assertEqual(len(res["sfx"]), 1)
        (lm,) = res["sfx_masks"]
        y0, x0, y1, x1 = lm["box"]
        on = np.argwhere(lm["mask"])
        cell = (y1 - y0) / lm["mask"].shape[0]
        # The lit cells map back to page 0-1000 units 187.5..312.5 (y) and 187.5..250 (x).
        self.assertAlmostEqual(y0 + on[:, 0].min() * cell, 187.5, delta=7)
        self.assertAlmostEqual(x0 + (on[:, 1].max() + 1) * cell, 250.0, delta=7)

    def test_yolo_segmentation_mask_is_coefficients_times_prototypes(self):
        det = ct.YOLORegionDetector.__new__(ct.YOLORegionDetector)
        det.size = 640
        protos = np.full((32, 160, 160), -1.0, np.float32)
        protos[0, 40:60, 40:50] = 1.0            # proto 0 lights the letter
        coef = np.zeros(32, np.float32); coef[0] = 4.0
        # Box over input 128..320 on a 640 page with no letterbox.
        lm = det._letter_mask(coef, protos, (128.0, 128.0, 320.0, 320.0), 1.0, 0, 0, 640, 640)
        on = np.argwhere(lm["mask"])
        cell = (lm["box"][2] - lm["box"][0]) / lm["mask"].shape[0]
        self.assertAlmostEqual(lm["box"][0] + on[:, 0].min() * cell, 250.0, delta=7)   # input 160 of 640
        self.assertAlmostEqual(lm["box"][1] + (on[:, 1].max() + 1) * cell, 312.5, delta=7)


if __name__ == "__main__":
    unittest.main()
