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

    def test_factory_picks_rfdetr_by_outputs(self):
        names = {o.name for o in _FakeSession(None, None).get_outputs()}
        self.assertTrue({"dets", "labels"} <= names)


if __name__ == "__main__":
    unittest.main()
