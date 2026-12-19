import os
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import translator  # noqa: E402


class _FakeCache:
    def __init__(self, offset):
        self.offset = offset

    def trim(self, n):
        self.offset -= n


class SpeculativeDecodingTests(unittest.TestCase):
    def test_sibling_for_7b_repo(self):
        self.assertEqual(translator._draft_sibling_id("mlx-community/HY-MT1.5-7B-4bit"), "mlx-community/HY-MT1.5-1.8B-4bit")

    def test_sibling_for_local_path(self):
        self.assertEqual(translator._draft_sibling_id("/models/Hy-MT2-7B-8bit/"), "/models/Hy-MT2-1.8B-8bit")

    def test_no_sibling_for_small_or_other_models(self):
        self.assertIsNone(translator._draft_sibling_id("mlx-community/HY-MT1.5-1.8B-4bit"))
        self.assertIsNone(translator._draft_sibling_id("mlx-community/Qwen3-8B-4bit"))
        self.assertIsNone(translator._draft_sibling_id(""))

    def test_disabled_by_default(self):
        old = os.environ.pop("LOCALOCR_SPECULATIVE", None)
        try:
            self.assertFalse(translator._speculative_enabled())
            os.environ["LOCALOCR_SPECULATIVE"] = "1"
            self.assertTrue(translator._speculative_enabled())
        finally:
            os.environ.pop("LOCALOCR_SPECULATIVE", None)
            if old is not None:
                os.environ["LOCALOCR_SPECULATIVE"] = old

    def test_trim_cache_trims_main_and_draft_layers_independently(self):
        cache = [_FakeCache(10), _FakeCache(10), _FakeCache(12), _FakeCache(7)]
        translator._trim_cache_to(cache, 8)
        self.assertEqual([c.offset for c in cache], [8, 8, 8, 7])


if __name__ == "__main__":
    unittest.main()
