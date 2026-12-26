"""Every Chinese text the app shows needs an English one next to it."""
import re
import unittest
from collections import Counter
from pathlib import Path

from bilingual_scan import BILINGUAL, chinese_only, literals

SOURCES = Path(__file__).resolve().parents[1] / "LocalOCR" / "Sources"

# Chinese on purpose: search keywords, word data, prompts for the model, names of languages, sample text.
DATA_FILES = {
    "SettingsSearch.swift", "LexiconCorrector.swift", "GlossaryManager.swift", "SessionTermsCodec.swift",
    "TermPackModels.swift", "SubtitleCorrection.swift", "LexiconAllocator.swift", "TermSourceImporters.swift",
    "ModelDiscovery.swift", "L10n.swift",
}
DATA = {
    "许可证待确认", "仅限非商用", "许可证未注明",  # keys; localizedLicenseNotice translates them
    "本地自装", "在线最新", "社区扩展",  # the next lines hold the English ones
    "本地已安装模型（未收录在内置固定清单，可正常启用、查看位置或卸载）。",
    "HuggingFace 在线发现模型，可以下载、启用，并检查内存是否够用。",
    "说话人 \\(n)",  # written into the subtitle file
    "MeSH 医学主题词（英文）",  # the pack's stored name
    "日本語", "日本語 (ja)", "（无文本）", "失败",
    # Internal backend stage keyword matchers (BatchOCRManager.resolveStageID / SubtitleManager VAD check)
    "解包", "准备", "排队", "气泡", "版面", "文字区域", "小字", "补读",
    "擦字", "补画", "合成", "翻译", "精翻", "导出", "打包", "已完成", "人声",
}


def missing(path):
    src = path.read_text(encoding="utf-8")
    paired = {text for _, text, stack in literals(src) if any(BILINGUAL.search(s) for s in stack)}
    lines = src.split("\n")
    for line, text in chinese_only(src):
        before = "\n".join(lines[max(0, line - 12):line + 2])
        if text in paired or text in DATA or "isEnglish" in before or re.search(r"\benglish\w+:", "\n".join(lines[line - 1:line + 5])):
            continue
        if text.startswith("\n") or "Wrong code" in text or "L10n.t(" in text or "This is an Apple" in text or "Live Translation test" in text:
            continue
        yield f"{path.name}:{line}: {text[:80]}"


class BilingualTextTests(unittest.TestCase):
    def test_every_text_has_english(self):
        found = [m for p in sorted(SOURCES.rglob("*.swift")) if p.name not in DATA_FILES for m in missing(p)]
        self.assertEqual(found, [])

    def test_scanner_sees_single_language_text(self):
        src = 'let a = t("好", "OK")\nthrow E("没有 \\(name("甲"))")\nlet b = L10n.now("坏",\n "bad")\n// "注释"\n'
        self.assertEqual([line for line, _ in chinese_only(src)], [2, 2])


if __name__ == "__main__":
    unittest.main()
