#!/usr/bin/env python3
"""Layout and copy checks for the SwiftUI views (rules: .agents/rules/macos-swiftui-hig.md §5).

  ui_lint.py            report every finding
  ui_lint.py --check    fail when any file has more findings of a rule than ui_lint_baseline.json allows
  ui_lint.py --update   write the current counts as the new baseline (only ever lower it)

The baseline is a ratchet: pages not yet moved to the shared components (LocalOCRCore/UI/DesignSystem.swift)
keep their old count, and nothing may add a new finding. A line can opt out with
`// ui-lint: allow <reason>`; those are listed by --report-allowed.
"""
from __future__ import annotations

import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Sources"
BASELINE = ROOT / "ui_lint_baseline.json"
EXEMPT = {"LocalOCRCore/UI/DesignSystem.swift", "LocalOCRCore/UI/MacOSScrollGutter.swift"}

SPACING_OK = {0, 4, 8, 12, 16, 24}
RADIUS_OK = {6, 10, 14}
BANNED = ["一键", "极速", "毫秒级", "零延迟", "智能", "超强", "极致", "无缝", "突破"]
NUMBERED = re.compile(r"[①②③④⑤⑥]")
JARGON = re.compile(r"\b(MLX|ANE|QoS|VLM|SQLite|token|Token|NAX|CoreML|Metal)\b")
HELP_MAX_ZH = 40

ZH_STRING = re.compile(r'\bt\("((?:[^"\\]|\\.)*)"')
ALLOW = re.compile(r"//\s*ui-lint:\s*allow\b")


# Glass is for things that float over other content; cards on a page use .cardSurface().
GLASS_OK = (
    "UI/HUD/HUDView.swift", "MenuBar/StatusPopoverView.swift", "UI/DestructiveActionCenter.swift",
    "UI/ColorPickedHUDController.swift", "UI/ScrollCaptureController.swift",
    "LiteHUDController.swift", "LitePopoverView.swift",
)


# Settings pages (Full and Lite).
SETTINGS_FILES = ("UI/Settings/", "LiteSettingsAndOnboardingView.swift")


def is_view_file(rel: str, text: str) -> bool:
    return "import SwiftUI" in text and ("UI/" in rel or rel.endswith("View.swift"))


def visible_zh(line: str) -> list[str]:
    """Chinese strings of `t("zh", "en")` calls that end up in a Text (not in help:/info:/InfoButton)."""
    if re.search(r"\b(info|help):\s*t\(|InfoButton\(|\.help\(", line):
        return []
    if not re.search(r"Text\(|Label\(|Button\(|Toggle\(|HelpText\(|title:|SettingsRow\(|SettingsCard\(", line):
        return []
    return [m.group(1) for m in ZH_STRING.finditer(line)]


def strip_interp(s: str) -> str:
    return re.sub(r"\\\([^)]*\)", "N", s)


def scroll_end(lines: list[str], start: int) -> int:
    """Index of the line holding the brace that closes the ScrollView opened on line `start` (1-based)."""
    depth, seen = 0, False
    for j in range(start - 1, len(lines)):
        for c in lines[j].split("//")[0]:
            if c == "{":
                depth, seen = depth + 1, True
            elif c == "}":
                depth -= 1
                if seen and depth == 0:
                    return j + 1
    return start + 40


def scan_file(path: Path, rel: str) -> list[tuple[str, int, str]]:
    text = path.read_text(encoding="utf-8")
    if rel in EXEMPT or not is_view_file(rel, text):
        return []
    lines = text.splitlines()
    out: list[tuple[str, int, str]] = []
    for i, line in enumerate(lines, 1):
        code = line.split("//")[0] if "//" in line and '"' not in line.split("//")[0][-1:] else line
        if ALLOW.search(line):
            continue
        if re.search(r"\.font\(\.system\(size:", code) and not re.search(r"Image\(|systemName", " ".join(lines[max(0, i - 3):i])):
            out.append(("font-size", i, line.strip()))
        for m in re.finditer(r"spacing:\s*(\d+(?:\.\d+)?)\b", code):
            if float(m.group(1)) not in SPACING_OK:
                out.append(("spacing", i, line.strip()))
        for m in re.finditer(r"\.padding\((?:\.[a-zA-Z]+,\s*)?(\d+(?:\.\d+)?)\)", code):
            if float(m.group(1)) not in SPACING_OK:
                out.append(("padding", i, line.strip()))
        for m in re.finditer(r"cornerRadius:\s*(\d+(?:\.\d+)?)", code):
            if float(m.group(1)) not in RADIUS_OK:
                out.append(("radius", i, line.strip()))
        context = " ".join(l.split("//")[0] for l in lines[max(0, i - 3):i - 1]) + " " + code
        zh_list = [] if re.search(r"\b(info|help):\s*t\(|InfoButton\(|\.help\(", code) else (
            [m.group(1) for m in ZH_STRING.finditer(code)]
            if re.search(r"Text\(|Label\(|Button\(|Toggle\(|HelpText\(|title:|SettingsRow\(|SettingsCard\(|StatusLine\(", context)
            and not re.search(r"\b(info|help):\s*$|InfoButton\($|\.help\($", context.rstrip(" ").rsplit("t(", 1)[0].rstrip())
            else []
        )
        prev = lines[i - 2].split("//")[0].rstrip() if i >= 2 else ""
        if prev.endswith("t(") and code.strip().startswith('"') and not re.search(r"\b(info|help):\s*t\($|InfoButton\(t\($|\.help\(t\($", prev):
            m = re.match(r'\s*"((?:[^"\\]|\\.)*)"', code)
            if m and re.search(r"Text\(|Label\(|Button\(|Toggle\(|HelpText\(|title:|StatusLine\(", " ".join(lines[max(0, i - 4):i - 1])):
                zh_list.append(m.group(1))
        for lit in re.finditer(r'(?:Text|Label|Button)\("((?:[^"\\]|\\.)*)"', code):
            if JARGON.search(strip_interp(lit.group(1))):
                out.append(("jargon", i, lit.group(1)))
        for zh in zh_list:
            plain = strip_interp(zh)
            if any(w in plain for w in BANNED):
                out.append(("marketing", i, zh))
            if NUMBERED.search(plain):
                out.append(("numbered", i, zh))
            if JARGON.search(plain):
                out.append(("jargon", i, zh))
            if len(plain) > HELP_MAX_ZH:
                out.append(("long-text", i, zh))
        if re.search(r"@State\b", code):
            out.append(("state", i, line.strip()))
        if re.search(r"\bScrollView\s*(\(|\{)", code):
            window = "\n".join(lines[i - 1:scroll_end(lines, i) + 4])
            if not re.search(r"macOSScrollGutter|macOSInnerTextScrollGutter|pageScrollGutter", window):
                out.append(("scroll-gutter", i, line.strip()))
        # Two gutters on one scroll view: the inner one wins and the outer margins are silently lost
        # (this is how the meeting list ended up touching the sidebar).
        if re.search(r"ScrollGutter\(", code) and re.search(r"ScrollGutter\(", prev):
            out.append(("gutter-stacked", i, line.strip()))
        if re.search(r"\.macOSScrollGutter\(leading:\s*0\b", code):
            out.append(("gutter-zero-leading", i, line.strip()))
        # Settings pick one of a few options with OptionButtons; a menu Picker stays for longer lists.
        if re.search(r"\.pickerStyle\(\.segmented\)", code) and any(k in rel for k in SETTINGS_FILES):
            out.append(("segmented-in-settings", i, line.strip()))
        if re.search(r"\.glassEffect\(", code) and not any(rel.endswith(f) for f in GLASS_OK):
            out.append(("glass-static", i, line.strip()))
    return out


ANY_LITERAL = re.compile(r'"((?:[^"\\]|\\.)*[\u4e00-\u9fff](?:[^"\\]|\\.)*)"')


def scan_copy(path: Path, rel: str, already: set[int]) -> list[tuple[str, int, str]]:
    """Banned words in any Chinese string literal of any file: model descriptions, enum titles, ⓘ texts, errors."""
    if rel in EXEMPT:
        return []
    out = []
    for i, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if i in already or ALLOW.search(line) or line.lstrip().startswith("//"):
            continue
        for m in ANY_LITERAL.finditer(line):
            if any(w in m.group(1) for w in BANNED):
                out.append(("marketing-any", i, m.group(1)))
                break
            if NUMBERED.search(m.group(1)) and i not in already:
                out.append(("numbered-any", i, m.group(1)))
                break
    return out


def scan() -> dict[str, list[tuple[str, int, str]]]:
    result = {}
    for path in sorted(SOURCES.rglob("*.swift")):
        rel = str(path.relative_to(SOURCES))
        found = scan_file(path, rel)
        found += scan_copy(path, rel, {i for r, i, _ in found if r == "marketing"})
        if found:
            result[rel] = found
    return result


def counts(found) -> dict[str, dict[str, int]]:
    return {f: dict(Counter(rule for rule, _, _ in items)) for f, items in found.items()}


def main(argv: list[str]) -> int:
    found = scan()
    current = counts(found)
    if "--update" in argv:
        BASELINE.write_text(json.dumps(current, ensure_ascii=False, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        print(f"baseline written: {sum(sum(c.values()) for c in current.values())} findings in {len(current)} files")
        return 0
    if "--report-allowed" in argv:
        for path in sorted(SOURCES.rglob("*.swift")):
            for i, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if ALLOW.search(line):
                    print(f"{path.relative_to(SOURCES)}:{i}: {line.strip()}")
        return 0
    if "--check" in argv:
        baseline = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
        failures = []
        for f, rules in current.items():
            for rule, n in rules.items():
                allowed = baseline.get(f, {}).get(rule, 0)
                if n > allowed:
                    lines = [f"    {f}:{ln}: {txt}" for r, ln, txt in found[f] if r == rule]
                    failures.append(f"  {f}: {rule} {n} > {allowed}\n" + "\n".join(lines[-(n - allowed):]))
        lowered = [
            (f, rule, n, current.get(f, {}).get(rule, 0))
            for f, rules in baseline.items()
            for rule, n in rules.items()
            if current.get(f, {}).get(rule, 0) < n
        ]
        if failures:
            print("ui-lint: new layout/copy problems (rules in .agents/rules/macos-swiftui-hig.md §5):")
            print("\n".join(failures))
            return 1
        if lowered:
            print(f"ui-lint: ok, {len(lowered)} counts went down; run `scripts/ui_lint.py --update` to lock them in")
        else:
            print("ui-lint: ok")
        return 0
    by_rule = defaultdict(int)
    for f, items in found.items():
        for rule, ln, txt in items:
            by_rule[rule] += 1
            print(f"{f}:{ln}: [{rule}] {txt}")
    print("\n" + ", ".join(f"{r} {n}" for r, n in sorted(by_rule.items(), key=lambda x: -x[1])))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
