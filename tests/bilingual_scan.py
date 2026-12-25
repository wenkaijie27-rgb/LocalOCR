"""Finds Chinese string literals in Swift that have no English next to them.

A literal is fine when it is inside a call that takes both languages (`t("中", "en")`, `L10n.t`, `L10n.now`),
or under an argument label that says which language it is."""
import re

CJK = re.compile(r"[一-龥]")
BILINGUAL = re.compile(r"(?:^|[^\w])(?:t|L10n\.t|L10n\.now|tr)$")
ZH_LABEL = re.compile(r"\b(?:zh\w*|nameZH|\w*ZH|\w*Zh|\w*Chinese|keywords)\s*:\s*$")


def literals(src):
    """Yields (offset, text, stack) for each string literal; stack holds the text before each open bracket."""
    out, stack, i, n = [], [], 0, len(src)

    def string(i):
        multi = src.startswith('"""', i)
        q = '"""' if multi else '"'
        j = i + len(q)
        while j < n:
            if src[j] == "\\":
                if src.startswith("\\(", j):
                    j = code(j + 2, True)
                    continue
                j += 2
                continue
            if src.startswith(q, j):
                break
            j += 1
        out.append((i, src[i + len(q):j], list(stack)))
        return j + len(q)

    def code(i, inner):
        depth = 0
        while i < n:
            c = src[i]
            if src.startswith("//", i):
                i = src.find("\n", i)
                if i < 0:
                    return n
            elif src.startswith("/*", i):
                i = src.find("*/", i) + 2
            elif src.startswith('#"', i):
                i = src.find('"#', i + 2) + 2
            elif c == '"':
                i = string(i)
            elif c in "([{":
                stack.append(src[max(0, i - 40):i])
                depth += 1
                i += 1
            elif c in ")]}":
                if inner and depth == 0:
                    return i + 1
                if stack:
                    stack.pop()
                depth -= 1
                i += 1
            else:
                i += 1
        return i

    code(0, False)
    return out


def chinese_only(src):
    """(line number, literal) of each Chinese literal without an English counterpart."""
    found = []
    for off, text, stack in literals(src):
        if not CJK.search(re.sub(r"\\\(.*?\)", "", text)):
            continue
        if any(BILINGUAL.search(s) for s in stack) or ZH_LABEL.search(src[max(0, off - 40):off]):
            continue
        found.append((src.count("\n", 0, off) + 1, text))
    return found


if __name__ == "__main__":
    import sys
    from pathlib import Path
    for path in sorted(Path(sys.argv[1]).rglob("*.swift")):
        for line, text in chinese_only(path.read_text(encoding="utf-8")):
            print(f"{path.name}:{line}: {text[:150]!r}")
