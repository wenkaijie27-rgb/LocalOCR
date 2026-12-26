#!/usr/bin/env python3
"""Optional document parsing frameworks (MarkItDown / Docling) helper & CLI.

Used by Picktype Full's Format Converter Layer 3 without inflating default startup
time or VRAM footprint: frameworks are probed via importlib.util.find_spec and
imported lazily only when explicitly invoked.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import sys
import time
from pathlib import Path
from typing import Dict

SUPPORTED_FRAMEWORKS = ("markitdown", "docling")


def probe_doc_frameworks() -> Dict[str, bool]:
    """Return availability flags for optional Python document parsing packages."""
    return {
        "markitdown": importlib.util.find_spec("markitdown") is not None,
        "docling": importlib.util.find_spec("docling") is not None,
    }


def parse_document_to_markdown(file_path: str, framework: str) -> Dict[str, object]:
    """Convert a document file to Markdown using an optional installed framework."""
    fw = framework.strip().lower()
    if fw not in SUPPORTED_FRAMEWORKS:
        raise ValueError(f"Unsupported framework: {framework}")

    target = Path(file_path).expanduser()
    if not target.is_file():
        raise FileNotFoundError(f"File not found: {target}")

    available = probe_doc_frameworks()
    if not available.get(fw):
        raise ImportError(
            f"Optional package '{fw}' is not installed. Install it via pip install {fw}."
        )

    t0 = time.perf_counter()
    if fw == "markitdown":
        from markitdown import MarkItDown  # type: ignore

        converter = MarkItDown()
        result = converter.convert(str(target))
        markdown = getattr(result, "text_content", None)
        if markdown is None:
            markdown = str(result)
    else:
        from docling.document_converter import DocumentConverter  # type: ignore

        converter = DocumentConverter()
        result = converter.convert(str(target))
        doc = getattr(result, "document", result)
        markdown = doc.export_to_markdown()

    elapsed = round(time.perf_counter() - t0, 3)
    text = (markdown or "").strip()
    return {
        "markdown": text,
        "framework": fw,
        "elapsed_sec": elapsed,
        "char_count": len(text),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Picktype optional document parser CLI")
    parser.add_argument("--probe", action="store_true", help="Print installed framework flags as JSON")
    parser.add_argument("--framework", choices=SUPPORTED_FRAMEWORKS, help="Parsing framework to use")
    parser.add_argument("--file", dest="file_path", help="Input document path")
    parser.add_argument("--out", dest="out_path", help="Optional output Markdown path")
    args = parser.parse_args(argv)

    if args.probe:
        print(json.dumps(probe_doc_frameworks(), ensure_ascii=False))
        return 0

    if not args.framework or not args.file_path:
        parser.error("--framework and --file are required unless --probe is specified")

    try:
        res = parse_document_to_markdown(args.file_path, args.framework)
    except FileNotFoundError as exc:
        print(str(exc), file=sys.stderr)
        return 2
    except ImportError as exc:
        print(str(exc), file=sys.stderr)
        return 3
    except ValueError as exc:
        print(str(exc), file=sys.stderr)
        return 4
    except Exception as exc:  # pragma: no cover - runtime library error
        print(f"{type(exc).__name__}: {exc}", file=sys.stderr)
        return 1

    if args.out_path:
        out = Path(args.out_path).expanduser()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(str(res["markdown"]), encoding="utf-8")
        summary = {k: v for k, v in res.items() if k != "markdown"}
        summary["output_path"] = str(out)
        print(json.dumps(summary, ensure_ascii=False))
    else:
        print(json.dumps(res, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
