#!/usr/bin/env python3
"""Compares, per role, what Hugging Face lists for the task with what the app's model list has seen.

The app's own search terms come from the curated file; this report asks Hugging Face independently (by task tag
and pipeline), so a gap in the app's terms shows up as models it never saw.

    python3 scripts/model_coverage_report.py                       # uses the app's saved list
    python3 scripts/model_coverage_report.py --snapshot path.json  # or another saved list
    python3 scripts/model_coverage_report.py --mirror              # through hf-mirror.com

Reads only public metadata; downloads no model files.
"""

import argparse
import json
import sys
import urllib.parse
import urllib.request
from pathlib import Path

# Independent task queries per role: tags and pipelines Hugging Face itself uses for the job.
TASK_QUERIES = {
    "recognizeText.fineOCR": [{"filter": "ocr"}, {"search": "ocr", "pipeline_tag": "image-text-to-text"}],
    "recognizeText.layout": [{"search": "layout", "pipeline_tag": "object-detection"}, {"search": "doclayout"}],
    "recognizeText.textRegions": [{"search": "manga", "pipeline_tag": "object-detection"}, {"search": "comic", "pipeline_tag": "object-detection"}, {"search": "bubble"}],
    "translate.local": [{"pipeline_tag": "translation", "filter": "mlx"}, {"search": "translate", "filter": "mlx"}],
    "speechToText.transcribe": [{"pipeline_tag": "automatic-speech-recognition"}, {"filter": "whisper.cpp"}],
    "speechToText.voiceActivity": [{"pipeline_tag": "voice-activity-detection"}],
    "speechToText.speakers": [{"filter": "speaker-diarization"}],
    "imageRepair.inpaint": [{"filter": "inpainting"}, {"search": "inpaint"}],
}

# The top results that are about another job entirely (the role's own filters drop these too).
OFF_TASK = ("tts", "text-to-speech", "upscal", "colori", "segment", "embedding", "reranker")


def fetch(endpoint: str, params: dict, limit: int) -> list[dict]:
    query = dict(params, sort="downloads", direction="-1", limit=str(limit))
    url = f"{endpoint}/api/models?{urllib.parse.urlencode(query)}"
    req = urllib.request.Request(url, headers={"User-Agent": "model-coverage-report"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def default_snapshot() -> Path:
    return Path.home() / "Library" / "Application Support" / "LocalOCR" / "model-discovery.json"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--snapshot", type=Path, default=default_snapshot())
    parser.add_argument("--mirror", action="store_true")
    parser.add_argument("--top", type=int, default=100, help="how many of Hugging Face's most downloaded to check per query")
    parser.add_argument("--json", action="store_true", help="print the numbers as JSON")
    args = parser.parse_args()

    if not args.snapshot.exists():
        print(f"没有找到 App 保存的模型列表：{args.snapshot}\n先在 App 的「设置 › 模型」页刷新一次列表。", file=sys.stderr)
        return 2
    snapshot = json.loads(args.snapshot.read_text())
    seen = {role: {m["id"].lower() for m in models} for role, models in snapshot.get("models", {}).items()}
    endpoint = "https://hf-mirror.com" if args.mirror else "https://huggingface.co"

    report = {}
    for role, queries in TASK_QUERIES.items():
        hf: dict[str, int] = {}
        failed = False
        for params in queries:
            try:
                for model in fetch(endpoint, params, args.top):
                    mid = model["id"]
                    if any(word in mid.lower() for word in OFF_TASK):
                        continue
                    hf[mid] = max(hf.get(mid, 0), int(model.get("downloads") or 0))
            except Exception as exc:  # noqa: BLE001 - report and go on with the other roles
                failed = True
                print(f"[{role}] 查询失败：{exc}", file=sys.stderr)
        role_seen = seen.get(role, set())
        missing = sorted((mid for mid in hf if mid.lower() not in role_seen), key=lambda m: -hf[m])
        report[role] = {
            "hfTop": len(hf),
            "appSaw": len(hf) - len(missing),
            "appTotal": len(role_seen),
            "missing": [{"id": m, "downloads": hf[m]} for m in missing[:15]],
            "queryFailed": failed,
        }

    if args.json:
        print(json.dumps({"refreshedAt": snapshot.get("refreshedAt"), "roles": report}, ensure_ascii=False, indent=1))
        return 0
    print(f"App 的列表更新于 {snapshot.get('refreshedAt')}")
    print(f"{'类别':<28}{'HF 热门':>8}{'App 已看到':>10}{'覆盖':>7}{'App 共读到':>11}")
    for role, r in report.items():
        share = f"{100 * r['appSaw'] / r['hfTop']:.0f}%" if r["hfTop"] else "-"
        print(f"{role:<28}{r['hfTop']:>8}{r['appSaw']:>10}{share:>7}{r['appTotal']:>11}{'  (查询失败)' if r['queryFailed'] else ''}")
    for role, r in report.items():
        if r["missing"]:
            print(f"\n{role} 没看到的（按下载量）：")
            for item in r["missing"]:
                print(f"  {item['id']}  ↓{item['downloads']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
