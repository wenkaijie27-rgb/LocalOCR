"""Crop reader adapter: format detection, sizing and the stuck-decoder check (no model needed; with
LOCALOCR_CROP_READER=<folder> it also reads drawn words). Run: .venv/bin/python -m unittest discover -s tests -v"""
import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import crop_reader as cr  # noqa: E402


class FormatTests(unittest.TestCase):
    def test_hayai_files_are_recognized(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in ("hayai_prefill_int4.onnx", "hayai_decode_int8.onnx", "tokenizer.json"):
                Path(tmp, name).write_bytes(b"x")
            self.assertIsNone(cr.detect_format(tmp))
            Path(tmp, "pos_embedding.npy").write_bytes(b"x")
            self.assertEqual(cr.detect_format(tmp), "hayai")
            self.assertEqual(cr.detect_format(Path(tmp, "hayai_decode_int8.onnx")), "hayai")

    def test_missing_or_unknown_model_gives_no_reader(self):
        self.assertIsNone(cr.load_crop_reader(""))
        self.assertIsNone(cr.load_crop_reader("/nonexistent/model"))
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "model.onnx").write_bytes(b"x")
            self.assertIsNone(cr.load_crop_reader(tmp))


class SizingTests(unittest.TestCase):
    def test_grid_keeps_shape_and_budget(self):
        for h, w in ((400, 60), (60, 400), (120, 120), (20, 20), (1200, 900)):
            tier = cr.pick_tier(h, w)
            th, tw, nh, nw = cr.naflex_size(h, w, tier)
            self.assertLessEqual(nh * nw, tier)
            self.assertEqual((th % cr.PATCH, tw % cr.PATCH), (0, 0))
            self.assertLessEqual(tier, cr.TIER_CAP)
        _, _, nh, nw = cr.naflex_size(400, 60, cr.pick_tier(400, 60))
        self.assertGreater(nh, nw)


class LoopTests(unittest.TestCase):
    def test_long_repeats_stop_but_lettering_does_not(self):
        self.assertFalse(cr._looping([5] * 8))  # ゴゴゴゴゴゴゴゴ
        self.assertTrue(cr._looping([5] * 12))
        self.assertTrue(cr._looping([1, 2] * 6))
        self.assertFalse(cr._looping([1, 2, 3, 4, 5, 6, 7]))


@unittest.skipUnless(os.environ.get("LOCALOCR_CROP_READER"), "set LOCALOCR_CROP_READER to an installed model folder")
class ModelTests(unittest.TestCase):
    def test_reads_drawn_kana(self):
        from PIL import Image, ImageDraw, ImageFont

        reader = cr.load_crop_reader(os.environ["LOCALOCR_CROP_READER"])
        font = ImageFont.truetype("/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc", 40)
        for word in ("プルルルル", "ゴゴゴゴゴゴ"):
            img = Image.new("RGB", (60, 20 + 44 * len(word)), "white")
            d = ImageDraw.Draw(img)
            for i, ch in enumerate(word):
                d.text((10, 10 + 44 * i), ch, font=font, fill="black")
            self.assertEqual(reader.read(img).text, word)


if __name__ == "__main__":
    unittest.main()
