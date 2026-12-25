"""⌘F in Settings: every result names a card exactly as the page does, in both languages."""
import re, unittest
from pathlib import Path

PAGES = Path(__file__).resolve().parent.parent / "LocalOCR/Sources/LocalOCR/UI/Settings"
CARD = re.compile(r'(?:settingsCard|SettingsCard|lexiconLinkCard|[^\w.]card)\(\s*(?:title:\s*)?t\("([^"]+)",\s*"([^"]+)"\)')


class SettingsSearchTests(unittest.TestCase):
    def setUp(self):
        self.index = re.findall(r'\.init\(\.(\w+), "([^"]+)", "([^"]+)"', (PAGES / "SettingsSearch.swift").read_text(encoding="utf-8"))
        self.pages = {p.name: p.read_text(encoding="utf-8") for p in PAGES.glob("*.swift") if p.name != "SettingsSearch.swift"}

    def test_names_match_the_cards(self):
        cards = {pair for text in self.pages.values() for pair in CARD.findall(text)}
        self.assertGreater(len(cards), 30)
        for tab, zh, en in self.index:
            if zh == "词库源":  # a section of the lexicon page, not a card
                continue
            self.assertIn((zh, en), cards, f"{tab}: {zh} / {en}")

    def test_cards_outside_the_helpers_can_be_jumped_to(self):
        """The page helpers add .searchTarget; a bare SettingsCard has to name itself."""
        for name in ("ModelSelectionSettingsPage.swift", "ModelLibrarySettingsPage.swift", "LexiconBrowserView.swift", "AdvancedSettingsPage.swift", "DiagnosticsSettingsPage.swift"):
            for zh, en in re.findall(r'[^\w]SettingsCard\(\s*t\("([^"]+)",\s*"([^"]+)"\)', self.pages[name]):
                if zh in {z for _, z, _ in self.index}:
                    self.assertIn(f'.searchTarget(t("{zh}", "{en}"))', self.pages[name], zh)


if __name__ == "__main__":
    unittest.main()
