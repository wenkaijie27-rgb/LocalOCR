"""Unit tests for Phase 3 advanced runtime configuration env helpers."""
import os
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import comic_translator
import ocr_server
import onnx_inpaint
import translator


class RuntimeConfigTests(unittest.TestCase):
    def test_ocr_server_set_runtime_config_allowlist_and_clearing(self):
        saved = {
            "LOCALOCR_RESIDENT_BUDGET_MB": os.environ.get("LOCALOCR_RESIDENT_BUDGET_MB"),
            "LOCALOCR_VLM_MAX_TOKENS": os.environ.get("LOCALOCR_VLM_MAX_TOKENS"),
            "NOT_ALLOWED_KEY": os.environ.get("NOT_ALLOWED_KEY"),
        }
        try:
            res = ocr_server.set_runtime_config(
                ocr_server.RuntimeConfigRequest(env={
                    "LOCALOCR_RESIDENT_BUDGET_MB": "4096",
                    "LOCALOCR_VLM_MAX_TOKENS": "2048",
                    "NOT_ALLOWED_KEY": "should_ignore",
                })
            )
            self.assertTrue(res["ok"])
            self.assertEqual(os.environ.get("LOCALOCR_RESIDENT_BUDGET_MB"), "4096")
            self.assertEqual(os.environ.get("LOCALOCR_VLM_MAX_TOKENS"), "2048")
            self.assertIsNone(os.environ.get("NOT_ALLOWED_KEY"))
            self.assertNotIn("NOT_ALLOWED_KEY", res["applied"])

            res2 = ocr_server.set_runtime_config(
                ocr_server.RuntimeConfigRequest(env={"LOCALOCR_RESIDENT_BUDGET_MB": ""})
            )
            self.assertTrue(res2["ok"])
            self.assertIsNone(os.environ.get("LOCALOCR_RESIDENT_BUDGET_MB"))
        finally:
            for key, val in saved.items():
                if val is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = val

    def test_translator_dynamic_env_helpers(self):
        with mock.patch.dict(os.environ, {
            "LOCALOCR_PREFIX_CACHE": "0",
            "LOCALOCR_SPECULATIVE_DRAFT_TOKENS": "99",
            "LOCALOCR_TRANSLATION_TEMP": "0.0",
            "LOCALOCR_TRANSLATION_TOP_P": "1.0",
            "LOCALOCR_TRANSLATION_REP_PENALTY": "1.0",
        }, clear=False):
            self.assertFalse(translator._prefix_cache_enabled())
            self.assertEqual(translator._speculative_draft_tokens(), 8)
            self.assertEqual(translator._translation_sampling_kwargs(), {})

        with mock.patch.dict(os.environ, {
            "LOCALOCR_PREFIX_CACHE": "1",
            "LOCALOCR_SPECULATIVE_DRAFT_TOKENS": "5",
        }, clear=False):
            self.assertTrue(translator._prefix_cache_enabled())
            self.assertEqual(translator._speculative_draft_tokens(), 5)

    def test_comic_translator_coreml_and_threshold_helpers(self):
        with mock.patch.dict(os.environ, {
            "LOCALOCR_COREML_COMPUTE_UNITS": "cpu_and_ne",
            "LOCALOCR_TEXT_REGION_THRESHOLD": "0.05",
            "LOCALOCR_COREML_CACHE": "0",
        }, clear=False):
            self.assertEqual(comic_translator._coreml_compute_units(), "CPU_AND_NE")
            self.assertAlmostEqual(comic_translator._default_text_region_threshold(), 0.15)
            self.assertIsNone(comic_translator._coreml_ep_cache_dir(Path("/tmp/fake.onnx")))

        with mock.patch.dict(os.environ, {
            "LOCALOCR_COREML_COMPUTE_UNITS": "INVALID_UNIT",
            "LOCALOCR_TEXT_REGION_THRESHOLD": "0.99",
        }, clear=False):
            self.assertEqual(comic_translator._coreml_compute_units(), "ALL")
            self.assertAlmostEqual(comic_translator._default_text_region_threshold(), 0.75)

    def test_inpaint_mask_dilation(self):
        import numpy as np

        hole = np.zeros((11, 11), dtype=bool)
        hole[5, 5] = True
        unchanged = onnx_inpaint._dilate_mask(hole, pixels=0)
        self.assertEqual(int(unchanged.sum()), 1)
        dilated = onnx_inpaint._dilate_mask(hole, pixels=1)
        self.assertEqual(int(dilated.sum()), 9)


if __name__ == "__main__":
    unittest.main()
