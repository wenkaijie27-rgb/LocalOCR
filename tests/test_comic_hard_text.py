"""Comic text Apple Vision cannot read: second reading, fine-OCR fallback and its false-positive guards
(run: .venv/bin/python -m unittest discover -s tests -v)."""
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import comic_translator as ct  # noqa: E402

_FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"


def _page_with_word(word: str = "BOOM", size=(400, 300)) -> Image.Image:
    im = Image.new("RGB", size, "white")
    d = ImageDraw.Draw(im)
    try:
        font = ImageFont.truetype(_FONT, 64)
    except OSError:
        font = ImageFont.load_default()
    d.text((60, 110), word, font=font, fill="black")
    return im


def _hatching(size=(60, 460)) -> Image.Image:
    im = Image.new("RGB", size, "white")
    d = ImageDraw.Draw(im)
    for k in range(-size[1], size[0] + size[1], 9):
        d.line([(k, 0), (k + size[1], size[1])], fill="black", width=1)
    return im


class PlausibleTextTests(unittest.TestCase):
    def test_accepts_short_words_in_a_box_that_fits_them(self):
        self.assertTrue(ct.plausible_text("ドン", (0, 0, 120, 80)))
        self.assertTrue(ct.plausible_text("WHAM", (0, 0, 220, 90)))

    def test_rejects_markup_single_letters_and_repeats(self):
        self.assertFalse(ct.plausible_text("| a | b |", (0, 0, 300, 100)))
        self.assertFalse(ct.plausible_text("く", (0, 0, 60, 60)))
        self.assertFalse(ct.plausible_text("卷卷卷卷卷卷卷卷", (0, 0, 60, 400)))
        self.assertFalse(ct.plausible_text("...", (0, 0, 60, 60)))

    def test_repeated_kana_passes_only_with_that_many_drawn_shapes(self):
        box = (0, 0, 80, 480)
        self.assertTrue(ct.plausible_text("ゴゴゴゴゴゴ", box, glyphs=6))
        self.assertFalse(ct.plausible_text("ゴゴゴゴゴゴ", box, glyphs=1))
        self.assertFalse(ct.plausible_text("ゴゴゴゴゴゴ", box))
        self.assertFalse(ct.plausible_text("卷卷卷卷卷卷卷卷", (0, 0, 60, 400), glyphs=8))
        self.assertFalse(ct.plausible_text("ゴ" * 20, (0, 0, 80, 2000), glyphs=20))

    def test_rejects_more_text_than_the_box_can_hold(self):
        self.assertFalse(ct.plausible_text("This is a whole paragraph of made up words", (0, 0, 80, 80)))


class GlyphCountTests(unittest.TestCase):
    def test_hatching_has_no_letters(self):
        self.assertEqual(ct.glyph_count(_hatching()), 0)

    def test_word_has_letters(self):
        self.assertGreaterEqual(ct.glyph_count(_page_with_word().crop((40, 90, 360, 210))), 3)


class HardCropTests(unittest.TestCase):
    BOX = [300.0, 100.0, 733.0, 900.0]  # around the word, normalized y0, x0, y1, x1

    def test_fine_ocr_used_only_when_vision_reads_nothing_and_readings_agree(self):
        page = _page_with_word()
        calls = []

        def fine(img):
            calls.append(img.size)
            return "BOOM"

        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(ct, "_vision_images", lambda imgs, *_a, **_k: [None] * len(imgs)):
            out = ct.read_hard_crops(page, [self.BOX], Path(tmp), fine_ocr=fine)
        self.assertEqual(out[0][0], "BOOM")
        self.assertEqual(out[0][2], "fine-ocr")
        self.assertEqual(len(calls), 2)

    def test_fine_ocr_reading_that_changes_is_dropped(self):
        page = _page_with_word()
        answers = iter(["BOOM", "欽定四庫全書"])
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(ct, "_vision_images", lambda imgs, *_a, **_k: [None] * len(imgs)):
            out = ct.read_hard_crops(page, [self.BOX], Path(tmp), fine_ocr=lambda _img: next(answers))
        self.assertEqual(out[0][0], "")

    def test_fine_ocr_text_on_hatching_is_dropped(self):
        page = Image.new("RGB", (400, 600), "white")
        page.paste(_hatching((60, 460)), (170, 70))
        box = [100.0, 400.0, 900.0, 600.0]
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(ct, "_vision_images", lambda imgs, *_a, **_k: [None] * len(imgs)):
            out = ct.read_hard_crops(page, [box], Path(tmp), fine_ocr=lambda _img: "欽定四庫全書")
        self.assertEqual(out[0][0], "")

    def test_weak_boxes_never_go_to_fine_ocr(self):
        page = _page_with_word()
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(ct, "_vision_images", lambda imgs, *_a, **_k: [None] * len(imgs)):
            out = ct.read_hard_crops(page, [self.BOX], Path(tmp), fine_ocr=lambda _img: "BOOM", allow_fine=[False])
        self.assertEqual(out[0][0], "")

    def test_cleaned_vision_reading_wins_before_fine_ocr(self):
        page = _page_with_word()
        ev = {"lines": [{"text": "BOOM", "confidence": 0.9, "bbox": [0, 0, 1000, 1000]}]}

        def fail(_img):
            raise AssertionError("fine OCR should not run")

        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(ct, "_vision_images", lambda imgs, *_a, **_k: [ev] * len(imgs)):
            out = ct.read_hard_crops(page, [self.BOX], Path(tmp), fine_ocr=fail)
        self.assertEqual(out[0][:1], ("BOOM",))
        self.assertEqual(out[0][2], "vision-cleaned")


class CropReaderTests(unittest.TestCase):
    BOX = [300.0, 100.0, 733.0, 900.0]

    def _run(self, reader, page=None, box=None, weak=None):
        page = page or _page_with_word()
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(ct, "_vision_images", lambda imgs, *_a, **_k: [None] * len(imgs)):
            return ct.read_hard_crops(page, [box or self.BOX], Path(tmp), crop_reader=reader, weak=weak)

    def test_confident_reading_is_used(self):
        out = self._run(lambda _img: ("BOOM", 0.95))
        self.assertEqual(out[0][0], "BOOM")
        self.assertEqual(out[0][2], "crop-reader")

    def test_unsure_reading_is_not_used(self):
        self.assertEqual(self._run(lambda _img: ("BOOM", 0.5))[0][0], "")

    def test_reading_on_hatching_is_dropped(self):
        page = Image.new("RGB", (400, 600), "white")
        page.paste(_hatching((60, 460)), (170, 70))
        out = self._run(lambda _img: ("ゴゴゴゴゴゴ", 0.99), page=page, box=[100.0, 400.0, 900.0, 600.0])
        self.assertEqual(out[0][0], "")

    def test_weak_boxes_need_kana_and_more_confidence(self):
        self.assertEqual(self._run(lambda _img: ("BOOM", 0.99), weak=[True])[0][0], "")
        self.assertEqual(self._run(lambda _img: ("ドドドド", 0.85), weak=[True])[0][0], "")

    def test_a_failing_reader_falls_back(self):
        def broken(_img):
            raise RuntimeError("model gone")

        self.assertEqual(self._run(broken)[0][0], "")


class DoubtfulReadingTests(unittest.TestCase):
    def test_japanese_page(self):
        texts = ["大丈夫ですか", "ありがとう", "そうだね"]
        self.assertTrue(ct.is_japanese_page(texts))
        self.assertTrue(ct.doubtful_reading("石山山", True))
        self.assertTrue(ct.doubtful_reading("lol", True))
        self.assertTrue(ct.doubtful_reading("…", True))
        self.assertFalse(ct.doubtful_reading("大丈夫ですか", True))
        self.assertFalse(ct.doubtful_reading("ゴゴゴゴ", True))
        self.assertFalse(ct.doubtful_reading("先生、今日の手術は", True))

    def test_other_pages_are_left_alone(self):
        self.assertFalse(ct.is_japanese_page(["WHAM", "Look out!", "我们走吧"]))
        self.assertFalse(ct.doubtful_reading("WHAM", False))
        self.assertFalse(ct.doubtful_reading("我们走", False))

    def test_second_opinion_replaces_only_doubtful_region_text(self):
        page = _page_with_word()
        items = [
            {"text": "石山山", "bbox": [300.0, 100.0, 733.0, 900.0], "force_type": "free", "from_detector": True},
            {"text": "大丈夫ですか", "bbox": [300.0, 100.0, 733.0, 900.0], "force_type": "bubble", "bubble_bbox": None, "from_detector": True},
            {"text": "石山山", "bbox": [300.0, 100.0, 733.0, 900.0], "force_type": "auto", "from_detector": False},
        ]
        changed = ct.second_opinion(page, items, lambda _img: ("プルル", 0.97), True)
        self.assertEqual(changed, 1)
        self.assertEqual([i["text"] for i in items], ["プルル", "大丈夫ですか", "石山山"])


def _joined_shapes(size=(600, 220)) -> Image.Image:
    """Two thick letter-like shapes tied by a line to the crop's edge, as lettering drawn over artwork: no shape
    stands on its own, so `glyph_count` finds none."""
    im = Image.new("RGB", size, "white")
    d = ImageDraw.Draw(im)
    w, h = size
    for x0 in (60, w // 2 + 60):
        d.rectangle([x0, 50, x0 + 160, 170], fill="black")
    d.line([(0, h // 2), (w, h // 2)], fill="black", width=8)
    return im


class SoundEffectReadingTests(unittest.TestCase):
    def test_reading_with_no_shape_on_its_own_counts_when_halves_agree(self):
        crop = _joined_shapes()
        self.assertEqual(ct.glyph_count(crop), 0)

        halves = {}

        def by_half(img):
            if img.width > 400:
                return "ズポッ", 0.95
            key = len(halves)
            halves[key] = img
            return ("ズ", 0.9) if key == 0 else ("ポッ", 0.92)

        self.assertIsNotNone(ct._confident_crop_reading(by_half, crop, (0, 0, 600, 220), 0))

        def inconsistent(img):
            return ("ズポッ", 0.95) if img.width > 400 else ("カ", 0.9)

        self.assertIsNone(ct._confident_crop_reading(inconsistent, crop, (0, 0, 600, 220), 0))

        def unsure_halves(img):
            return ("ズポッ", 0.95) if img.width > 400 else ("ズポ", 0.4)

        self.assertIsNone(ct._confident_crop_reading(unsure_halves, crop, (0, 0, 600, 220), 0))

    def test_sound_effect_boxes_are_read_again_whatever_vision_read(self):
        page = _page_with_word()
        box = [300.0, 100.0, 733.0, 900.0]
        items = [
            {"text": "ハンし", "bbox": box, "force_type": "free", "from_detector": True, "sfx_class": True},
            {"text": "ハンし", "bbox": box, "force_type": "free", "from_detector": True},
            {"text": "そうだね", "bbox": box, "force_type": "bubble", "bubble_bbox": None, "from_detector": True},
        ]
        changed = ct.second_opinion(page, items, lambda _img: ("ファン", 0.97), True)
        self.assertEqual(changed, 1)
        self.assertEqual([i["text"] for i in items], ["ファン", "ハンし", "そうだね"])
        unsure = [{"text": "あおま", "bbox": box, "force_type": "free", "from_detector": True, "sfx_class": True}]
        self.assertEqual(ct.second_opinion(page, unsure, lambda _img: ("あああ", 0.6), True), 0)


class ScatteredBlockTests(unittest.TestCase):
    def test_block_spread_over_the_page_is_split(self):
        lines = [
            {"text": "ありがと", "bbox": [100.0, 260.0, 166.0, 283.0], "is_vertical": True},
            {"text": "WHAM", "bbox": [320.0, 625.0, 420.0, 805.0], "is_vertical": False},
            {"text": "CRASH", "bbox": [838.0, 610.0, 930.0, 823.0], "is_vertical": False},
            {"text": "気をつけて", "bbox": [73.0, 678.0, 162.0, 705.0], "is_vertical": True},
        ]
        block = {"text": "ありがとWHAMCRASH気をつけて", "bbox": [73.0, 260.0, 930.0, 823.0], "is_bubble": False}
        out = ct._split_scattered_blocks([block], lines)
        self.assertGreaterEqual(len(out), 3)
        self.assertTrue(all(b["bbox"][2] - b["bbox"][0] < 300 for b in out))

    def test_paragraph_block_is_kept(self):
        lines = [{"text": "line %d" % k, "bbox": [100.0 + 30 * k, 100.0, 125.0 + 30 * k, 800.0], "is_vertical": False} for k in range(5)]
        block = {"text": "paragraph", "bbox": [100.0, 100.0, 245.0, 800.0], "is_bubble": False}
        self.assertEqual(ct._split_scattered_blocks([block], lines), [block])


class CleanVariantTests(unittest.TestCase):
    def test_variants_include_upright_turns_and_inverted(self):
        crop = _page_with_word().crop((40, 90, 360, 210))
        variants = ct.clean_crop_variants(crop)
        self.assertEqual(len(variants), 6)
        self.assertTrue(all(v.mode == "L" for v in variants))


if __name__ == "__main__":
    unittest.main()
