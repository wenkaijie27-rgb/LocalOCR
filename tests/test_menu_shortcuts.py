"""Global shortcuts belong in the menu's shortcut column, never inside a menu title (change gate B3)."""
import re, unittest
from pathlib import Path

SOURCES = Path(__file__).resolve().parent.parent / "LocalOCR/Sources"
IN_TITLE = re.compile(r'(?:NSMenuItem\(title:|withTitle:|\bButton\()\s*"[^\n]*(?:HotKeyLabel|HotKey\.displayLabel)')


class MenuShortcutTests(unittest.TestCase):
    def test_no_shortcut_in_a_menu_title(self):
        for path in SOURCES.rglob("*.swift"):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                self.assertIsNone(IN_TITLE.search(line), f"{path.name}:{number}: {line.strip()}")

    def test_the_pattern_finds_one(self):
        self.assertIsNotNone(IN_TITLE.search('Button("\\(t("取色", "Pick")) (\\(settings.colorPickerHotKey.displayLabel))") {'))


if __name__ == "__main__":
    unittest.main()
