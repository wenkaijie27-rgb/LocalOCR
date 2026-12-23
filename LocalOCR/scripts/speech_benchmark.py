#!/usr/bin/env python3
"""Compares speech models on this Mac: errors against a reference text, speed, peak memory and timing.

Every engine runs the way the app runs it (whisper-cli for whisper.cpp files, speech_worker.py for MLX folders),
each in its own process, so the numbers are what a user gets.

Test material (all local, nothing is uploaded):
  --dataset DIR   folder of 16 kHz WAV clips plus a transcript file ("<clip id> <text>" per line, AISHELL style).
                  Gives the character error rate (CER). The clips are also joined, with known pauses between them,
                  into one recording; the known start and end of each clip measure subtitle timing.
  --recording F   any long recording (a meeting): speed and memory only, plus the first lines side by side.
                  Its text is printed, never written into the repository.

    python3 scripts/speech_benchmark.py --dataset ~/bench/aishell --limit 200 \
        --whisper ~/Transcribe/models/ggml-large-v3-turbo-q5_0.bin --whisper-cli ~/Transcribe/whisper.cpp/build/bin/whisper-cli \
        --mlx ~/bench/models/mlx-community--Qwen3-ASR-0.6B-8bit [--mlx …] [--aligner DIR] [--recording meeting.wav] --out report.json
"""

from __future__ import annotations

import argparse
import json
import random
import re
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
WORKER = ROOT / "speech_worker.py"
SR = 16000
PUNCT = re.compile(r"[\s\u3000-\u303f\uff00-\uffef,.!?;:'\"()\[\]{}<>\-—…·、]")


# MARK: - Text

def to_simplified(text: str) -> str:
    try:
        import opencc  # optional
        return opencc.OpenCC("t2s").convert(text)
    except Exception:
        return text


def normalize(text: str) -> str:
    return PUNCT.sub("", to_simplified(text)).lower()


def edit_distance(a: str, b: str) -> int:
    """Levenshtein distance, one row at a time with numpy (texts of a few thousand characters)."""
    if not a or not b:
        return max(len(a), len(b))
    bv = np.frombuffer(b.encode("utf-32-le"), dtype=np.uint32)
    prev = np.arange(len(b) + 1, dtype=np.int32)
    for i, ca in enumerate(a, 1):
        sub = prev[:-1] + (bv != ord(ca))
        cur = np.empty_like(prev)
        cur[0] = i
        cur[1:] = np.minimum(prev[1:] + 1, sub)
        # insertions run left to right: a running minimum of (cur[j] - j) + j
        idx = np.arange(len(b) + 1, dtype=np.int32)
        cur = np.minimum.accumulate(cur - idx) + idx
        prev = cur
    return int(prev[-1])


def cer(refs: list[str], hyps: list[str]) -> float:
    errors = sum(edit_distance(normalize(r), normalize(h)) for r, h in zip(refs, hyps))
    total = sum(len(normalize(r)) for r in refs) or 1
    return errors / total


# MARK: - Audio

def read_wav(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as w:
        data = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
        if w.getnchannels() > 1:
            data = data.reshape(-1, w.getnchannels()).mean(axis=1).astype(np.int16)
        assert w.getframerate() == SR, f"{path} is not 16 kHz"
    return data


def write_wav(path: Path, pcm: np.ndarray) -> None:
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.astype(np.int16).tobytes())


def load_dataset(folder: Path, limit: int, seed: int) -> list[tuple[Path, str]]:
    texts: dict[str, str] = {}
    for tf in list(folder.rglob("*.txt")):
        for line in tf.read_text(encoding="utf-8", errors="ignore").splitlines():
            parts = line.strip().split(maxsplit=1)
            if len(parts) == 2:
                texts[parts[0]] = parts[1].replace(" ", "")
    clips = [(p, texts[p.stem]) for p in sorted(folder.rglob("*.wav")) if p.stem in texts]
    random.Random(seed).shuffle(clips)
    return clips[:limit]


def join_clips(clips: list[tuple[Path, str]], out: Path, seed: int) -> list[tuple[float, float, str]]:
    """One recording from the clips with 0.8–2.0 s pauses; returns each clip's true (start, end, text)."""
    rng = random.Random(seed)
    parts, spans, t = [], [], 0.0
    for path, text in clips:
        gap = np.zeros(int(rng.uniform(0.8, 2.0) * SR), dtype=np.int16)
        pcm = read_wav(path)
        parts += [gap, pcm]
        t += len(gap) / SR
        spans.append((t, t + len(pcm) / SR, text))
        t += len(pcm) / SR
    parts.append(np.zeros(SR, dtype=np.int16))
    write_wav(out, np.concatenate(parts))
    return spans


# MARK: - Running engines

def timed(cmd: list[str]) -> tuple[float, int, str, str]:
    """Wall time, peak memory footprint in MB (includes GPU memory on Apple silicon), stdout, stderr."""
    start = time.time()
    proc = subprocess.run(["/usr/bin/time", "-l"] + cmd, capture_output=True, text=True)
    wall = time.time() - start
    peak = 0
    for line in proc.stderr.splitlines():
        m = re.match(r"\s*(\d+)\s+peak memory footprint", line)
        if m:
            peak = int(m.group(1)) // (1024 * 1024)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr[-800:])
    return wall, peak, proc.stdout, proc.stderr


def run_engine(engine: dict, wav: Path, prefix: Path, python: str, words: bool) -> tuple[float, int]:
    if engine["kind"] == "whisper":
        cmd = [engine["cli"], "-m", engine["path"], "-l", "zh", "-t", "8", "-of", str(prefix), "-osrt", "-otxt"]
        if words:
            cmd.append("-ojf")
        if engine.get("vad"):
            cmd += ["--vad", "--vad-model", engine["vad"]]
        cmd.append(str(wav))
    else:
        formats = "srt,txt" + (",json" if words else "")
        cmd = [python, "-I", str(WORKER), "--model", engine["path"], "--wav", str(wav), "--out-prefix", str(prefix),
               "--formats", formats, "--language", "zh"]
        if words and engine.get("aligner"):
            cmd += ["--aligner", engine["aligner"]]
    wall, peak, _, _ = timed(cmd)
    return wall, peak


def parse_srt(path: Path) -> list[tuple[float, float, str]]:
    def sec(t: str) -> float:
        h, m, rest = t.split(":")
        s, ms = rest.replace(".", ",").split(",")
        return int(h) * 3600 + int(m) * 60 + int(s) + int(ms) / 1000

    cues = []
    for block in path.read_text(encoding="utf-8").strip().split("\n\n"):
        lines = block.strip().splitlines()
        if len(lines) >= 3 and "-->" in lines[1]:
            a, b = [x.strip() for x in lines[1].split("-->")]
            cues.append((sec(a), sec(b), "".join(lines[2:])))
    return cues


def json_words(path: Path) -> list[tuple[float, float]]:
    if not path.exists():
        return []
    data = json.loads(path.read_text(encoding="utf-8", errors="replace"))
    out = []
    for seg in data.get("transcription", []):
        toks = seg.get("tokens", [])
        if len(toks) <= 1:
            continue  # one token per segment: no word times
        for tok in toks:
            if tok.get("text", "").startswith("[_"):
                continue
            o = tok["offsets"]
            out.append((o["from"] / 1000, o["to"] / 1000))
    return out


# MARK: - Scores

def timing_scores(spans, cues, words) -> dict:
    """Subtitle start/end error against the true clip edges, and how many word times fall inside speech."""
    start_err, end_err = [], []
    for s, e, _ in spans:
        hit = [c for c in cues if c[1] > s - 0.5 and c[0] < e + 0.5]
        if not hit:
            continue
        start_err.append(abs(min(c[0] for c in hit) - s))
        end_err.append(abs(max(c[1] for c in hit) - e))
    inside = sum(1 for a, b in words if any(s - 0.3 <= (a + b) / 2 <= e + 0.3 for s, e, _ in spans))
    return {
        "startErrorMedian": round(float(np.median(start_err)), 2) if start_err else None,
        "endErrorMedian": round(float(np.median(end_err)), 2) if end_err else None,
        "clipsFound": f"{len(start_err)}/{len(spans)}",
        "wordTimes": len(words) > 0,
        "wordsInsideSpeech": round(inside / len(words), 3) if words else None,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dataset", type=Path)
    ap.add_argument("--limit", type=int, default=200)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--whisper", help="ggml file")
    ap.add_argument("--whisper-cli")
    ap.add_argument("--vad", help="Silero ggml file, as the app uses it")
    ap.add_argument("--mlx", action="append", default=[], help="MLX speech model folder (repeat)")
    ap.add_argument("--aligner", help="forced aligner folder, for MLX models without word times")
    ap.add_argument("--recording", type=Path, help="long recording: speed and memory only")
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--out", type=Path)
    args = ap.parse_args()

    engines = []
    if args.whisper and args.whisper_cli:
        engines.append({"name": Path(args.whisper).name, "kind": "whisper", "path": args.whisper, "cli": args.whisper_cli, "vad": args.vad})
    for folder in args.mlx:
        engines.append({"name": Path(folder).name, "kind": "mlx", "path": folder, "aligner": args.aligner})

    report: dict = {"engines": {}}
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        spans = None
        if args.dataset:
            clips = load_dataset(args.dataset, args.limit, args.seed)
            joined = tmp / "joined.wav"
            spans = join_clips(clips, joined, args.seed)
            report["dataset"] = {"clips": len(clips), "seconds": round(spans[-1][1], 1)}
        for eng in engines:
            row: dict = {}
            if spans:
                prefix = tmp / f"ds_{eng['name']}"
                wall, peak = run_engine(eng, joined, prefix, args.python, words=True)
                cues = parse_srt(Path(str(prefix) + ".srt"))
                # Error rate over the whole text, so an engine whose subtitle lines span two clips is not penalised.
                row["cer"] = round(cer(["".join(s[2] for s in spans)], ["".join(c[2] for c in cues)]), 4)
                row["datasetSeconds"] = round(wall, 1)
                row["realTimeFactor"] = round(wall / spans[-1][1], 3)
                row["peakMemoryMB"] = peak
                row.update(timing_scores(spans, cues, json_words(Path(str(prefix) + ".json"))))
            if args.recording:
                prefix = tmp / f"rec_{eng['name']}"
                wav = args.recording
                with wave.open(str(wav), "rb") as w:
                    dur = w.getnframes() / w.getframerate()
                wall, peak = run_engine(eng, wav, prefix, args.python, words=False)
                row["recordingSeconds"] = round(wall, 1)
                row["recordingRealTimeFactor"] = round(wall / dur, 3)
                row["recordingPeakMemoryMB"] = peak
                cues = parse_srt(Path(str(prefix) + ".srt"))
                row["recordingSample"] = [c[2] for c in cues[:12]]  # printed for reading side by side, not saved in the repo
            report["engines"][eng["name"]] = row
            print(json.dumps({eng["name"]: {k: v for k, v in row.items() if k != "recordingSample"}}, ensure_ascii=False), flush=True)
    if args.out:
        args.out.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
