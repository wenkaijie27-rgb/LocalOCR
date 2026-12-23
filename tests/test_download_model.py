"""Pinned downloads: argument parsing for file hashes and extra files."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import download_model as dm  # noqa: E402

H = "a" * 64


class PinnedDownloadArgs(unittest.TestCase):
    def test_extra_file_parts(self):
        self.assertEqual(dm.parse_extra(f"org/repo@{'0' * 40}:config.json={H}"), ("org/repo", "0" * 40, "config.json", H))

    def test_bad_values_are_refused(self):
        for bad in (f"org/repo:config.json={H}", f"org/repo@rev:../x={H}", "org/repo@rev:config.json=abc", f"org/repo@rev:/etc/x={H}"):
            with self.assertRaises(ValueError):
                dm.parse_extra(bad)
        with self.assertRaises(ValueError):
            dm.parse_expected(["model.onnx=123"])
        self.assertEqual(dm.parse_expected([f"model.onnx={H.upper()}"]), {"model.onnx": H})


if __name__ == "__main__":
    unittest.main()
