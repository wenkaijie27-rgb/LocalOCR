"""The SwiftUI layout/copy check must not regress (see LocalOCR/scripts/ui_lint.py)."""
import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "LocalOCR" / "scripts" / "ui_lint.py"


class UILintTests(unittest.TestCase):
    def test_no_new_layout_or_copy_problems(self):
        result = subprocess.run([sys.executable, str(SCRIPT), "--check"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
