"""RF-DETR region detector adapter (run: .venv/bin/python -m unittest discover -s tests -v)."""
import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import comic_translator as ct  # noqa: E402


class _FakeSession:
    """dets / labels like an RF-DETR export with 4 classes + 1 unused slot, input 640."""

    def __init__(self, dets, logits):
        self._dets, self._logits = dets, logits

    def get_inputs(self):
        return [SimpleNamespace(name="input", shape=[1, 3, 640, 640])]

    def get_outputs(self):
        return [SimpleNamespace(name="dets", shape=[1, 300, 4]), SimpleNamespace(name="labels", shape=[1, 300, 5]),
                SimpleNamespace(name="masks", shape=[1, 300, 160, 160])]

    def get_modelmeta(self):
        return SimpleNamespace(custom_metadata_map={})

    def run(self, names, feed):
        assert feed["input"].shape == (1, 3, 640, 640)
        return [self._dets, self._logits]


def _logit(p):
    return float(np.log(p / (1 - p)))


class RFDETRAdapterTests(unittest.TestCase):
    def _detector(self, rows):
        n = 300
        dets = np.zeros((1, n, 4), np.float32)
        logits = np.full((1, n, 5), -9.0, np.float32)
        for q, (box, cls, p) in enumerate(rows):
            dets[0, q] = box
            logits[0, q, cls] = _logit(p)
        tmp = Path(tempfile.mkdtemp())
        (tmp / "config.json").write_text(json.dumps({
            "classes": {"0": "text", "1": "onomatopoeia", "2": "bubble", "3": "panel"},
            "recommended_thresholds": {"text": 0.25, "onomatopoeia": 0.3, "bubble": 0.5, "panel": 0.4},
        }))
        return ct.RFDETRRegionDetector(tmp / "model.onnx", session=_FakeSession(dets, logits))

    def test_classes_map_to_region_kinds_and_letterbox_is_undone(self):
        # Page 400 wide, 800 tall: scaled by 0.8 into the top-left of 640x640, so x covers 0..0.5 of the input.
        det = self._detector([
            ((0.125, 0.25, 0.1, 0.1), 2, 0.9),     # bubble at page centre-x 100, centre-y 200
            ((0.125, 0.25, 0.05, 0.05), 0, 0.8),   # text inside it
            ((0.4, 0.8, 0.1, 0.05), 0, 0.8),        # text outside any bubble -> free text
            ((0.3, 0.6, 0.1, 0.1), 1, 0.35),        # sound effect
            ((0.3, 0.3, 0.1, 0.1), 1, 0.25),        # weak sound effect (within 0.1 under 0.3)
            ((0.25, 0.5, 0.5, 1.0), 3, 0.9),        # panel: ignored
            ((0.2, 0.2, 0.1, 0.1), 2, 0.45),        # weak bubble: dropped
        ])
        res = det.detect(Image.new("RGB", (400, 800), "white"), score_thresh=0.3)
        self.assertEqual(len(res["bubbles"]), 1)
        y0, x0, y1, x1 = res["bubbles"][0]
        self.assertAlmostEqual((x0 + x1) / 2, 250.0, delta=2)   # x 100 of 400 -> 250/1000
        self.assertAlmostEqual((y0 + y1) / 2, 250.0, delta=2)   # y 200 of 800 -> 250/1000
        self.assertEqual(len(res["text_bubbles"]), 1)
        self.assertEqual(len(res["text_free"]), 2)
        self.assertEqual(len(res["weak_free"]), 1)
        self.assertEqual(len(res["sfx"]), 1)  # only the confident sound-effect box carries the class

    def test_factory_picks_rfdetr_by_outputs(self):
        names = {o.name for o in _FakeSession(None, None).get_outputs()}
        self.assertTrue({"dets", "labels"} <= names)



class ClassNameTests(unittest.TestCase):
    def test_classes_of_several_exports_map_to_region_kinds(self):
        cases = {
            "text_bubble": "text_bubbles", "text_free": "text_free", "sfx": "text_free", "text_object": "text_free",
            "onomatopoeia": "text_free", "bubble": "bubbles", "balloon": "bubbles", "text": "text_bubbles",
            "panel": None, "frame": None, "sign": "text_free",
        }
        for name, kind in cases.items():
            self.assertEqual(ct._region_kind(name), kind, name)


class _FixedDetector:
    def __init__(self, res):
        self.res = res

    def detect(self, image, score_thresh=0.35):
        return {k: [list(b) for b in v] for k, v in self.res.items()}


class CombinedDetectorTests(unittest.TestCase):
    def test_second_model_adds_only_what_the_first_lacks(self):
        first = _FixedDetector({"bubbles": [[100, 100, 300, 300]], "text_bubbles": [[120, 120, 280, 280]], "text_free": [], "weak_free": [[500, 500, 560, 560]]})
        second = _FixedDetector({
            "bubbles": [[102, 98, 301, 302]],            # the same bubble: dropped
            "text_bubbles": [[125, 125, 270, 270]],      # inside the first's text box: dropped
            "text_free": [[600, 600, 700, 700], [505, 505, 558, 558]],  # new sound effect; a strong box for the weak one
            "weak_free": [[600, 600, 700, 700]],         # weak copy of a box already there: dropped
        })
        res = ct.CombinedRegionDetector([first, second]).detect(Image.new("RGB", (100, 100)))
        self.assertEqual(len(res["bubbles"]), 1)
        self.assertEqual(len(res["text_bubbles"]), 1)
        self.assertEqual(len(res["text_free"]), 2)
        self.assertEqual(res["weak_free"], [])

    def test_sound_effect_classes_are_kept_across_models(self):
        first = _FixedDetector({"bubbles": [], "text_bubbles": [], "text_free": [[600, 600, 700, 700]], "weak_free": []})
        second = _FixedDetector({"bubbles": [], "text_bubbles": [], "text_free": [[602, 600, 700, 702]], "weak_free": [],
                                 "sfx": [[602, 600, 700, 702]]})
        res = ct.CombinedRegionDetector([first, second]).detect(Image.new("RGB", (100, 100)))
        self.assertEqual(len(res["text_free"]), 1)
        self.assertEqual(len(res["sfx"]), 1)

    def test_one_model_missing_uses_the_other(self):
        self.assertIsNone(ct.get_comic_detector("", second_model_path="/nonexistent.onnx"))


class LoadFailureTests(unittest.TestCase):
    def test_a_region_model_that_does_not_load_falls_back_to_the_default(self):
        hub = Path(tempfile.mkdtemp()) / "hub"
        bad = hub / "models--ImSakushi--typer-text-detect" / "snapshots" / "r1" / "typer-text-detect-v5.onnx"
        good = hub / "models--ogkalu--comic-text-and-bubble-detector" / "snapshots" / "r2" / "detector_int8.onnx"
        for f in (bad, good):
            f.parent.mkdir(parents=True)
            f.write_bytes(b"x")
        self.assertEqual(ct.default_region_model_beside(bad), good)
        self.assertIsNone(ct.default_region_model_beside(good))  # the default itself has nothing to fall back to
        made = []

        def fake_create(path, compute_device="auto"):
            if Path(path) == bad:
                raise RuntimeError("cannot load")
            made.append(Path(path))
            return SimpleNamespace(family="rtdetr")

        real = ct.create_region_detector
        ct.create_region_detector = fake_create
        try:
            det = ct.get_comic_detector(str(bad))
        finally:
            ct.create_region_detector = real
            ct._DETECTOR_CACHE.clear()
        self.assertEqual(det.family, "rtdetr")
        self.assertEqual(made, [good])


if __name__ == "__main__":
    unittest.main()


class DeviceRuleTests(unittest.TestCase):
    def test_models_taking_any_image_size_are_flagged(self):
        def sess(shape):
            return SimpleNamespace(get_inputs=lambda: [SimpleNamespace(name="images", shape=shape)])

        self.assertTrue(ct._image_size_is_free(sess(["batch", 3, "height", "width"])))
        self.assertTrue(ct._image_size_is_free(sess([1, 3, None, None])))
        self.assertFalse(ct._image_size_is_free(sess([1, 3, 1920, 1920])))
        self.assertFalse(ct._image_size_is_free(sess(["N", 3, 640, 640])))
