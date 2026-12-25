#!/usr/bin/env python3
"""Validate and optionally check live updates for LocalOCR/Resources/models/benchmarks.json."""
from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CATALOG_PATH = ROOT / "LocalOCR" / "Resources" / "models" / "catalog.json"
BENCHMARKS_PATH = ROOT / "LocalOCR" / "Resources" / "models" / "benchmarks.json"
OPEN_ASR_API = "https://huggingface.co/api/datasets/hf-audio/open-asr-leaderboard/leaderboard"


def validate() -> list[str]:
    errors: list[str] = []
    catalog = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
    bench = json.loads(BENCHMARKS_PATH.read_text(encoding="utf-8"))

    if bench.get("schema") != 1:
        errors.append(f"unsupported schema: {bench.get('schema')}")

    sources = {}
    for src in bench.get("sources", []):
        sid = src.get("id", "")
        if not sid:
            errors.append("source missing id")
        elif sid in sources:
            errors.append(f"duplicate source id: {sid}")
        sources[sid] = src
        if not src.get("url", "").startswith("https://"):
            errors.append(f"source {sid} has invalid URL: {src.get('url')}")

    valid_roles = {m["role"] for m in catalog.get("models", [])}
    entries = bench.get("entries", [])
    for idx, entry in enumerate(entries):
        role = entry.get("role", "")
        if role not in valid_roles:
            errors.append(f"entry[{idx}] unknown role: {role}")
        matches = entry.get("match", [])
        if not matches or not all(isinstance(x, str) and x.strip() for x in matches):
            errors.append(f"entry[{idx}] invalid match list")
        pm = entry.get("primaryMetric", {})
        if pm.get("sourceID") not in sources:
            errors.append(f"entry[{idx}] unknown primary sourceID: {pm.get('sourceID')}")
        for sec in entry.get("secondaryMetrics") or []:
            if sec.get("sourceID") not in sources:
                errors.append(f"entry[{idx}] unknown secondary sourceID: {sec.get('sourceID')}")

    # Ensure every recommended model in catalog.json matches at least one benchmark entry.
    for m in catalog.get("models", []):
        if not m.get("recommended"):
            continue
        hay = f"{m['id']} {m['name']['zh']}".lower()
        matched = any(
            e["role"] == m["role"] and any(p.lower() in hay for p in e["match"])
            for e in entries
        )
        if not matched:
            errors.append(f"recommended model missing benchmark: {m['role']} | {m['id']}")

    return errors


def check_open_asr() -> None:
    req = urllib.request.Request(OPEN_ASR_API, headers={"User-Agent": "Picktype-BenchmarkChecker"})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        print(f"Open ASR API unavailable: {exc}", file=sys.stderr)
        return
    print(f"Open ASR API returned {len(data)} entries.")
    for item in data[:10]:
        print(f"  - {item.get('modelName', item.get('model', '?'))}: {item.get('scores', item.get('wer', ''))}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="Validate benchmarks.json schema and coverage")
    ap.add_argument("--sync-asr", action="store_true", help="Inspect live Hugging Face Open ASR leaderboard")
    args = ap.parse_args()

    if args.check or not args.sync_asr:
        errs = validate()
        if errs:
            print("benchmarks.json validation failed:", file=sys.stderr)
            for e in errs:
                print(f"  - {e}", file=sys.stderr)
            return 1
        print("benchmarks.json: ok")
    if args.sync_asr:
        check_open_asr()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
