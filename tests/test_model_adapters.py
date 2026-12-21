"""Text-region detectors and ONNX inpainting, against fake ONNX sessions (no model files needed).

    .venv/bin/python -m unittest discover -s tests -v
"""

import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import comic_translator as ct  # noqa: E402
from onnx_inpaint import OnnxInpainter  # noqa: E402


class FakeSession:
    def __init__(self, inputs, outputs, result, meta=None):
        self._inputs = [SimpleNamespace(name=n, shape=s, type=t) for n, s, t in inputs]
        self._outputs = [SimpleNamespace(name=n, shape=s) for n, s in outputs]
        self._result = result
        self._meta = meta or {}
        self.last_feed = None

    def get_inputs(self):
        return self._inputs

    def get_outputs(self):
        return self._outputs

    def get_modelmeta(self):
        return SimpleNamespace(custom_metadata_map=self._meta)

    def run(self, _names, feed):
        self.last_feed = feed
        return self._result(feed) if callable(self._result) else self._result


PAGE = Image.new("RGB", (1000, 500), "white")  # letterboxed into 1024: scale 1.024, pad_y 256


class RegionKindTests(unittest.TestCase):
    def test_class_names_map_to_region_kinds(self):
        self.assertEqual(ct._region_kind("balloon"), "bubbles")
        self.assertEqual(ct._region_kind("bubble"), "bubbles")
        self.assertEqual(ct._region_kind("dialogue_text"), "text_bubbles")
        self.assertEqual(ct._region_kind("text_bubble"), "text_bubbles")
        self.assertEqual(ct._region_kind("onomatopoeia_text"), "text_free")
        self.assertEqual(ct._region_kind("text_free"), "text_free")
        self.assertIsNone(ct._region_kind("frame"))
        self.assertEqual(ct._parse_names("{0: 'frame', 1: 'dialogue_text'}"), {0: "frame", 1: "dialogue_text"})


class YOLODetectorTests(unittest.TestCase):
    def _detector(self, outputs, result, meta=None):
        session = FakeSession([("images", [1, 3, 1024, 1024], "tensor(float)")], outputs, result, meta)
        return ct.YOLORegionDetector(Path("x.onnx"), "cpu", session=session)

    def test_end_to_end_export_with_mask_coefficients(self):
        rows = np.zeros((1, 300, 38), dtype=np.float32)
        # balloon around page pixels (100, 50)-(300, 150): letterboxed y = 256 + y * 1.024
        rows[0, 0, :6] = [102.4, 256 + 51.2, 307.2, 256 + 153.6, 0.9, 2]
        rows[0, 1, :6] = [0, 0, 1024, 1024, 0.95, 0]  # frame: ignored
        rows[0, 2, :6] = [10, 300, 20, 310, 0.1, 1]  # below threshold
        det = self._detector(
            [("output0", [1, 300, 38]), ("output1", [1, 32, 256, 256])],
            [rows, np.zeros((1, 32, 256, 256), np.float32)],
            {"names": "{0: 'frame', 1: 'dialogue_text', 2: 'balloon', 3: 'onomatopoeia_text'}"},
        )
        out = det.detect(PAGE, score_thresh=0.3)
        self.assertEqual(len(out["bubbles"]), 1)
        y1, x1, y2, x2 = out["bubbles"][0]
        self.assertAlmostEqual(x1, 100.0, delta=1)
        self.assertAlmostEqual(y1, 100.0, delta=1)
        self.assertAlmostEqual(x2, 300.0, delta=1)
        self.assertAlmostEqual(y2, 300.0, delta=1)
        self.assertEqual(out["text_bubbles"], [])

    def test_yolov5_layout_with_objectness_and_nms(self):
        rows = np.zeros((1, 3, 7), dtype=np.float32)
        rows[0, 0] = [512, 512, 100, 100, 0.9, 0.9, 0.1]
        rows[0, 1] = [514, 512, 100, 100, 0.8, 0.9, 0.1]  # overlaps the first: suppressed
        rows[0, 2] = [100, 400, 40, 40, 0.9, 0.2, 0.8]
        det = self._detector([("blk", [1, 3, 7]), ("seg", [1, 1, 1024, 1024]), ("det", [1, 2, 1024, 1024])], [rows, None, None])
        out = det.detect(PAGE, score_thresh=0.3)
        self.assertEqual(len(out["text_bubbles"]), 2)

    def test_yolov8_channels_first_layout(self):
        a = np.zeros((1, 4 + 3, 20), dtype=np.float32)
        a[0, :4, 0] = [512, 512, 200, 100]
        a[0, 4:, 0] = [0.9, 0.0, 0.0]
        a[0, :4, 1] = [300, 600, 50, 50]
        a[0, 4:, 1] = [0.0, 0.0, 0.7]
        det = self._detector([("output0", [1, 7, 20])], [a], {"names": "{0: 'bubble', 1: 'text_bubble', 2: 'text_free'}"})
        out = det.detect(PAGE, score_thresh=0.3)
        self.assertEqual((len(out["bubbles"]), len(out["text_free"])), (1, 1))

    def test_factory_keeps_rtdetr_exports_on_their_detector(self):
        rt = FakeSession(
            [("images", ["N", 3, "H", "W"], "tensor(float)"), ("orig_target_sizes", ["N", 2], "tensor(int64)")],
            [("labels", [1, 1]), ("boxes", [1, 1, 4]), ("scores", [1, 1])],
            [np.array([[1]]), np.array([[[10, 20, 110, 70]]], np.float32), np.array([[0.9]], np.float32)],
        )
        orig = ct._onnx_session
        try:
            ct._onnx_session = lambda *_: rt
            det = ct.create_region_detector(Path("x.onnx"), "cpu")
        finally:
            ct._onnx_session = orig
        self.assertEqual(det.family, "rtdetr")
        out = det.detect(PAGE)
        self.assertEqual(len(out["text_bubbles"]), 1)


class OnnxInpaintTests(unittest.TestCase):
    def test_lama_style_float_model_fills_only_the_hole(self):
        session = FakeSession(
            [("image", [1, 3, 512, 512], "tensor(float)"), ("mask", [1, 1, 512, 512], "tensor(float)")],
            [("output", [1, 3, 512, 512])],
            lambda feed: [np.full((1, 3, 512, 512), 200.0, np.float32)],
        )
        inp = OnnxInpainter(Path("lama.onnx"), "cpu", session=session)
        self.assertEqual(inp.family, "lama")
        rgb = np.zeros((100, 80, 3), np.uint8)
        hole = np.zeros((100, 80), bool)
        hole[40:60, 20:60] = True
        out = inp.inpaint(rgb, hole)
        self.assertTrue((out[hole] == 200).all())
        self.assertTrue((out[~hole] == 0).all())
        self.assertEqual(session.last_feed["mask"].max(), 1.0)

    def test_migan_style_uint8_pipeline_any_size(self):
        session = FakeSession(
            [("image", [1, 3, "H", "W"], "tensor(uint8)"), ("mask", [1, 1, "H", "W"], "tensor(uint8)")],
            [("result", [1, 3, "H", "W"])],
            lambda feed: [np.full(feed["image"].shape, 77, np.uint8)],
        )
        inp = OnnxInpainter(Path("migan.onnx"), "cpu", session=session)
        self.assertEqual(inp.family, "migan")
        rgb = np.full((30, 50, 3), 5, np.uint8)
        hole = np.zeros((30, 50), bool)
        hole[10:20, 10:20] = True
        out = inp.inpaint(rgb, hole)
        self.assertEqual(session.last_feed["image"].shape, (1, 3, 30, 50))
        self.assertTrue((out[hole] == 77).all() and (out[~hole] == 5).all())


if __name__ == "__main__":
    unittest.main()
