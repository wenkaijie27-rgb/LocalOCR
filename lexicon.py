"""Domain lexicon 2.0 — translation side.

The app sends the selected lexicon as the ``glossary`` field: a JSON array of
``{"term", "targets": {"en": ...} | {"*": ...}, "variants": [...], "dnt": bool}``.
A plain ``"source -> target; other"`` string (web UI / manual input) is accepted too.

Stage A (before inference): only the entries a segment actually mentions are
injected — retrieved with an Aho-Corasick automaton, so the old whole-table
truncation (1200 / 400 chars) is gone and unrelated terms never reach the model.

Stage B (after inference): term compliance. A segment whose translation lacks a
required target is retried with the target pre-substituted into the source;
engines without a prompt (Google / Microsoft) get pre-substitution up front.
"""

from __future__ import annotations

import json
import math
import re
from dataclasses import dataclass, field
from functools import lru_cache
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

__all__ = [
    "LexEntry",
    "Lexicon",
    "parse_lexicon",
    "render_llm_glossary",
    "render_hymt_terms",
    "missing_terms",
    "presubstitute",
    "estimate_tokens",
]

_HYMT_LANG_NAMES_ZH = {
    "zh-Hans": "简体中文",
    "zh-Hant": "繁体中文",
    "zh": "中文",
    "en": "英语",
    "ja": "日语",
    "ko": "韩语",
    "fr": "法语",
    "de": "德语",
    "es": "西班牙语",
    "ru": "俄语",
    "it": "意大利语",
    "pt": "葡萄牙语",
    "vi": "越南语",
    "th": "泰语",
    "ar": "阿拉伯语",
}


@dataclass(frozen=True)
class LexEntry:
    term: str
    targets: Tuple[Tuple[str, str], ...] = ()
    variants: Tuple[str, ...] = ()
    dnt: bool = False

    def target_for(self, target_lang: str) -> Optional[str]:
        table = dict(self.targets)
        if table.get(target_lang):
            return table[target_lang]
        family = (target_lang or "").split("-")[0]
        if table.get(family):
            return table[family]
        if table.get("*"):
            return table["*"]
        return self.term if self.dnt else None


def _is_word_char(ch: str) -> bool:
    return ch.isascii() and (ch.isalnum() or ch == "_")


def _fold(text: str) -> str:
    """Lower-case without changing length (so offsets stay valid)."""
    return "".join(c.lower() if len(c.lower()) == 1 else c for c in text)


def _is_cjk(ch: str) -> bool:
    cp = ord(ch)
    return (
        0x3040 <= cp <= 0x30FF
        or 0x3400 <= cp <= 0x4DBF
        or 0x4E00 <= cp <= 0x9FFF
        or 0xAC00 <= cp <= 0xD7AF
        or 0xF900 <= cp <= 0xFAFF
    )


def estimate_tokens(text: str) -> int:
    cjk = sum(1 for c in text if _is_cjk(c))
    other = sum(1 for c in text if not c.isspace() and not _is_cjk(c))
    return math.ceil(cjk * 1.5) + math.ceil(other / 4)


@dataclass
class _Node:
    next: Dict[str, int] = field(default_factory=dict)
    fail: int = 0
    out: List[int] = field(default_factory=list)


class Lexicon:
    """Aho-Corasick over canonical terms and their source-side variants."""

    def __init__(self, entries: Sequence[LexEntry]):
        self.entries: List[LexEntry] = list(entries)
        self._nodes: List[_Node] = [_Node()]
        # pattern -> (entry index, length, needs word boundary)
        self._patterns: List[Tuple[int, int, bool]] = []
        for idx, entry in enumerate(self.entries):
            for surface in (entry.term, *entry.variants):
                self._add(surface, idx)
        self._build()

    def __len__(self) -> int:
        return len(self.entries)

    def _add(self, surface: str, entry_idx: int) -> None:
        s = _fold((surface or "").strip())
        if len(s) < 2:
            return
        state = 0
        for ch in s:
            nxt = self._nodes[state].next.get(ch)
            if nxt is None:
                self._nodes.append(_Node())
                nxt = len(self._nodes) - 1
                self._nodes[state].next[ch] = nxt
            state = nxt
        self._patterns.append((entry_idx, len(s), _is_word_char(s[0]) or _is_word_char(s[-1])))
        self._nodes[state].out.append(len(self._patterns) - 1)

    def _build(self) -> None:
        queue: List[int] = []
        for child in self._nodes[0].next.values():
            self._nodes[child].fail = 0
            queue.append(child)
        head = 0
        while head < len(queue):
            state = queue[head]
            head += 1
            for ch, child in self._nodes[state].next.items():
                queue.append(child)
                f = self._nodes[state].fail
                while f and ch not in self._nodes[f].next:
                    f = self._nodes[f].fail
                tgt = self._nodes[f].next.get(ch, 0)
                if tgt == child:
                    tgt = 0
                self._nodes[child].fail = tgt
                self._nodes[child].out.extend(self._nodes[tgt].out)

    def spans(self, text: str) -> List[Tuple[int, int, int]]:
        """Leftmost-longest non-overlapping ``(start, end, entry_index)`` spans."""
        if not text or not self._patterns:
            return []
        folded = _fold(text)
        raw: List[Tuple[int, int, int]] = []
        state = 0
        for i, ch in enumerate(folded):
            while state and ch not in self._nodes[state].next:
                state = self._nodes[state].fail
            state = self._nodes[state].next.get(ch, 0)
            for p_idx in self._nodes[state].out:
                entry_idx, length, boundary = self._patterns[p_idx]
                start = i - length + 1
                if boundary:
                    if start > 0 and _is_word_char(folded[start - 1]):
                        continue
                    if i + 1 < len(folded) and _is_word_char(folded[i + 1]):
                        continue
                raw.append((start, i + 1, entry_idx))
        raw.sort(key=lambda s: (s[0], -(s[1] - s[0])))
        result: List[Tuple[int, int, int]] = []
        cursor = 0
        for start, end, idx in raw:
            if start >= cursor:
                result.append((start, end, idx))
                cursor = end
        return result

    def match(self, text: str) -> List[LexEntry]:
        seen = set()
        hits: List[LexEntry] = []
        for _, _, idx in self.spans(text):
            if idx not in seen:
                seen.add(idx)
                hits.append(self.entries[idx])
        return hits


def _entries_from_json(data) -> List[LexEntry]:
    entries: List[LexEntry] = []
    if not isinstance(data, list):
        return entries
    for row in data:
        if not isinstance(row, dict):
            continue
        term = str(row.get("term") or row.get("source") or "").strip()
        if not term:
            continue
        targets = row.get("targets") or {}
        if not isinstance(targets, dict):
            targets = {}
        if row.get("target"):
            targets = {**targets, "*": str(row["target"])}
        variants = row.get("variants") or []
        entries.append(
            LexEntry(
                term=term,
                targets=tuple(sorted((str(k), str(v)) for k, v in targets.items() if str(v).strip())),
                variants=tuple(str(v).strip() for v in variants if str(v).strip() and str(v).strip() != term),
                dnt=bool(row.get("dnt")),
            )
        )
    return entries


def _entries_from_text(raw: str) -> List[LexEntry]:
    entries: List[LexEntry] = []
    for part in re.split(r"[;\n；]", raw):
        part = part.strip()
        if not part:
            continue
        m = re.split(r"\s*(?:->|=>|→)\s*", part, maxsplit=1)
        src = m[0].strip()
        if not src:
            continue
        if len(m) == 2 and m[1].strip():
            entries.append(LexEntry(term=src, targets=(("*", m[1].strip()),)))
        else:
            entries.append(LexEntry(term=src, dnt=True))
    return entries


@lru_cache(maxsize=16)
def parse_lexicon(raw: Optional[str]) -> Optional[Lexicon]:
    """Parse the ``glossary`` field once per distinct payload (LRU-cached)."""
    if not raw or not raw.strip():
        return None
    text = raw.strip()
    entries: List[LexEntry] = []
    if text.startswith("["):
        try:
            entries = _entries_from_json(json.loads(text))
        except (ValueError, TypeError):
            entries = []
    if not entries:
        entries = _entries_from_text(text)
    return Lexicon(entries) if entries else None


def _usable(hits: Iterable[LexEntry], target_lang: str) -> List[Tuple[LexEntry, str]]:
    out = []
    for e in hits:
        tgt = e.target_for(target_lang)
        if tgt:
            out.append((e, tgt))
    return out


def render_llm_glossary(hits: Sequence[LexEntry], target_lang: str, token_budget: int = 400) -> str:
    """Glossary block for LLM prompts: only this segment's hits, ≤ ``token_budget`` tokens."""
    lines: List[str] = []
    used = 0
    for entry, tgt in _usable(hits, target_lang):
        line = f"- {entry.term} → {tgt}" + (" (keep as-is)" if entry.dnt and tgt == entry.term else "")
        cost = estimate_tokens(line) + 1
        if used + cost > token_budget:
            break
        used += cost
        lines.append(line)
    if not lines:
        return ""
    return "Terminology for this text (use these translations exactly):\n" + "\n".join(lines)


def render_hymt_terms(hits: Sequence[LexEntry], target_lang: str, max_entries: int = 12) -> str:
    """Hy-MT official terminology-intervention block ("参考下面的翻译：\\nA 翻译成 B")."""
    pairs = _usable(hits, target_lang)[:max_entries]
    if not pairs:
        return ""
    body = "\n".join(f"{e.term} 翻译成 {tgt}" for e, tgt in pairs)
    return f"参考下面的翻译：\n{body}\n\n"


def hymt_target_name(target_lang: str) -> str:
    if target_lang in _HYMT_LANG_NAMES_ZH:
        return _HYMT_LANG_NAMES_ZH[target_lang]
    return _HYMT_LANG_NAMES_ZH.get((target_lang or "").split("-")[0], target_lang)


def missing_terms(source: str, translation: str, lex: Optional[Lexicon], target_lang: str) -> List[LexEntry]:
    """Entries hit in ``source`` whose required target is absent from ``translation``."""
    if lex is None or not source or translation is None:
        return []
    low = _fold(translation)
    return [e for e, tgt in _usable(lex.match(source), target_lang) if _fold(tgt) not in low]


def presubstitute(source: str, lex: Optional[Lexicon], target_lang: str) -> str:
    """Write each hit's required target into the source (variants included)."""
    if lex is None or not source:
        return source
    spans = lex.spans(source)
    if not spans:
        return source
    pieces: List[str] = []
    cursor = 0
    for start, end, idx in spans:
        tgt = lex.entries[idx].target_for(target_lang)
        if not tgt:
            continue
        pieces.append(source[cursor:start])
        pieces.append(tgt)
        cursor = end
    pieces.append(source[cursor:])
    return "".join(pieces)
