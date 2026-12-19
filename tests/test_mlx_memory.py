"""Resident-model budget: LRU eviction across OCR / translation models and wired limit sizing."""

import os
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import mlx_memory  # noqa: E402

GB = 1024 ** 3


def _info(mem_gb: float, rec_gb: float):
    return lambda: {"memory_size": int(mem_gb * GB), "max_recommended_working_set_size": int(rec_gb * GB)}


class ResidentBudgetTests(unittest.TestCase):
    def setUp(self):
        os.environ.pop("LOCALOCR_RESIDENT_BUDGET_MB", None)

    def test_budget_scales_with_memory_tier(self):
        small = mlx_memory.ResidentModelBudget(_info(8, 5.3))
        large = mlx_memory.ResidentModelBudget(_info(64, 48))
        self.assertAlmostEqual(small.budget_bytes() / GB, 5.3 * 0.5, places=1)
        self.assertAlmostEqual(large.budget_bytes() / GB, 48 * 0.75, places=1)

    def test_lru_eviction_keeps_newest_and_recent(self):
        budget = mlx_memory.ResidentModelBudget(_info(16, 10))  # 6 GB budget
        unloaded = []
        with mock.patch.object(budget, "apply_wired_limit", return_value=None):
            budget.register("ocr:a", 3 * GB, lambda: unloaded.append("ocr:a"))
            budget.register("mt:b", 2 * GB, lambda: unloaded.append("mt:b"))
            budget.touch("ocr:a")  # mt:b is now least recently used
            budget.register("mt:c", 2 * GB, lambda: unloaded.append("mt:c"))
        self.assertEqual(unloaded, ["mt:b"])
        self.assertEqual(list(budget.snapshot()["models"]), ["ocr:a", "mt:c"])
        self.assertEqual(budget.evictions, 1)

    def test_wired_limit_tracks_resident_weights(self):
        budget = mlx_memory.ResidentModelBudget(_info(16, 10))
        with mock.patch.object(budget, "apply_wired_limit", return_value=None):
            self.assertEqual(budget.wired_limit_bytes(), 0)
            budget.register("ocr:a", 2 * GB, lambda: None)
        self.assertEqual(budget.wired_limit_bytes(), int(2 * GB * 1.1 + 256 * 1024 * 1024))
        with mock.patch.object(budget, "apply_wired_limit", return_value=None):
            budget.unregister_prefix("ocr:")
        self.assertEqual(budget.resident_bytes, 0)

    def test_env_override(self):
        os.environ["LOCALOCR_RESIDENT_BUDGET_MB"] = "1024"
        try:
            self.assertEqual(mlx_memory.ResidentModelBudget(_info(16, 10)).budget_bytes(), 1024 * 1024 * 1024)
        finally:
            os.environ.pop("LOCALOCR_RESIDENT_BUDGET_MB", None)


if __name__ == "__main__":
    unittest.main()
