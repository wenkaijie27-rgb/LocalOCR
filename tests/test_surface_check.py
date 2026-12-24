"""The change-impact check (LocalOCR/scripts/surface_check.py): its own rules, and no new gaps in this repo."""
import contextlib, io, json, sys, tempfile, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "LocalOCR" / "scripts"))
import surface_check


class SurfaceCheckTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        self.write("menu.swift", "Button { capture() }\n// record()\n")
        self.write("keys.swift", "enum K {\n case capture = 1\n}\n")
        self.cfg = {
            "root": ".",
            "surfaces": {"menu": {"name": "菜单栏", "files": ["menu.swift"]}},
            "features": [{"id": "capture", "name": "截屏", "claims": ["key.capture"], "on": {"menu": r"capture\("}}],
            "enumerations": [{"id": "key", "name": "快捷键", "files": ["keys.swift"], "pattern": r"case (\w+)"}],
        }

    def tearDown(self):
        self.dir.cleanup()

    def write(self, name, text):
        (self.root / name).write_text(text, encoding="utf-8")

    def run_check(self, *args):
        self.write("surface_map.json", json.dumps(self.cfg, ensure_ascii=False))
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = surface_check.main(["--map", str(self.root / "surface_map.json"), *args])
        return code, out.getvalue()

    def test_complete_feature_passes(self):
        self.assertEqual(self.run_check("--check")[0], 0)

    def test_new_enum_case_without_feature_fails(self):
        self.write("keys.swift", "enum K {\n case capture = 1\n case record = 2\n}\n")
        code, out = self.run_check("--check")
        self.assertEqual(code, 1)
        self.assertIn("record", out)

    def test_entry_only_in_a_comment_does_not_count(self):
        self.cfg["features"].append({"id": "record", "name": "录音", "on": {"menu": r"record\("}})
        self.assertEqual(self.run_check("--check")[0], 1)

    def test_not_applicable_needs_a_reason(self):
        self.cfg["features"].append({"id": "record", "name": "录音", "on": {"menu": "不适用"}})
        self.assertEqual(self.run_check("--check")[0], 1)
        self.cfg["features"][1]["on"]["menu"] = "不适用：只在后台运行"
        self.assertEqual(self.run_check("--check")[0], 0)

    def test_baseline_only_shrinks(self):
        self.cfg["features"].append({"id": "a", "name": "甲", "on": {}})
        self.assertEqual(self.run_check("--init")[0], 0)
        self.assertEqual(self.run_check("--check")[0], 0)
        self.cfg["features"].append({"id": "b", "name": "乙", "on": {}})
        self.run_check("--update")
        self.assertEqual(self.run_check("--check")[0], 1)
        self.assertEqual(self.run_check("--init")[0], 2)
        self.assertEqual(self.run_check("--accept", "feature:b:menu")[0], 2)
        self.assertEqual(self.run_check("--accept", "feature:b:menu", "--reason", "下个版本做")[0], 0)
        self.assertEqual(self.run_check("--check")[0], 0)

    def test_renamed_file_is_reported_not_ignored(self):
        (self.root / "menu.swift").unlink()
        self.assertEqual(self.run_check("--check")[0], 2)

    def test_this_repo_has_no_new_gaps(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = surface_check.main(["--check"])
        self.assertEqual(code, 0, out.getvalue())


if __name__ == "__main__":
    unittest.main()
