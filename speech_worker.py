#!/usr/bin/env python3
"""Speech-to-text with MLX speech models (mlx-audio), writing the same files whisper-cli writes.

The app runs whisper.cpp models with whisper-cli and every other transcription model with this script.
Both leave `<prefix>.srt` / `.vtt` / `.txt` and, when asked, `<prefix>.json` in whisper-cli's full JSON
shape (`transcription[].offsets/tokens`), so subtitles, the term corrector and speaker labels read one
format whatever the engine.

Progress goes to stderr as `progress = N%` (the line whisper-cli prints). The last stdout line is a JSON
summary: how word times were obtained and whether the term list reached the model.

    python speech_worker.py --model DIR --wav audio_16k.wav --out-prefix out/name --formats srt,json \
        [--language zh] [--prompt "术语一, 术语二"] [--aligner DIR]

    python speech_worker.py --list-types      # model types the installed mlx-audio can transcribe
"""

from __future__ import annotations

import argparse
import inspect
import json
import re
import sys
import time
import wave
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np

SAMPLE_RATE = 16000
FRAME = 480  # 30 ms

# Not transcribers: helpers and models for other jobs that live in mlx-audio's speech-to-text folder.
NOT_TRANSCRIBERS = {"base", "qwen3_forced_aligner", "nemo", "moss_music", "higgs_audio_3"}
CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af\uf900-\ufaff]")
TAGS = re.compile(r"<\|[^|>]*\|>")


def log_progress(pct: int) -> None:
    print(f"progress = {max(0, min(100, int(pct)))}%", file=sys.stderr, flush=True)


# MARK: - What the installed package can run

def list_types(with_features: bool = False) -> dict:
    """Speech-to-text model types of the installed mlx-audio, read from the package itself."""
    import importlib
    import importlib.metadata as meta
    import pkgutil

    try:
        pkg = importlib.import_module("mlx_audio.stt.models")
        utils = importlib.import_module("mlx_audio.stt.utils")
    except Exception as exc:  # the app shows models as "needs the speech package"
        return {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
    types = sorted(m.name for m in pkgutil.iter_modules(pkg.__path__) if not m.name.startswith("_") and m.name not in NOT_TRANSCRIBERS)
    remap = {str(k).lower(): str(v) for k, v in (getattr(utils, "MODEL_REMAPPING", {}) or {}).items() if v not in NOT_TRANSCRIBERS}
    try:
        version = meta.version("mlx-audio")
    except Exception:
        version = ""
    result = {"ok": True, "audioTypes": types, "audioRemap": remap, "audioVersion": f"mlx-audio {version}".strip()}
    if with_features:
        result["audioFeatures"] = {t: features(t) for t in types}
    return result


PROMPT_PARAMS = {"hotwords", "initial_prompt", "context"}


def features(kind: str) -> List[str]:
    """What one architecture offers the app: "terms" (takes a term list), "words" (reports word times).

    Read from the package: the generate() parameters of the model classes in its module, and whether its
    results carry timed tokens. No weights are loaded.
    """
    import importlib

    out: List[str] = []
    try:
        mod = importlib.import_module(f"mlx_audio.stt.models.{kind}")
    except Exception:
        return out
    params: set = set()
    for name in dir(mod):
        obj = getattr(mod, name, None)
        if isinstance(obj, type) and callable(getattr(obj, "generate", None)):
            try:
                params |= set(inspect.signature(obj.generate).parameters)
            except (TypeError, ValueError):
                pass
    if params & PROMPT_PARAMS:
        out.append("terms")
    folder = Path(mod.__file__).parent
    source = " ".join(p.read_text(errors="ignore") for p in folder.glob("*.py"))
    if "AlignedResult" in source or "sentences_to_result" in source:
        out.append("words")
    return out


def resolve_type(model_dir: str, name_hint: str = "") -> Optional[str]:
    """The mlx-audio module for a model folder: its config's model_type, else a module named in its name.

    Some conversions write no model_type at all (Parakeet); their repository name still names the architecture.
    """
    info = list_types()
    if not info.get("ok"):
        return None
    types = set(info["audioTypes"])
    remap = info["audioRemap"]
    try:
        config = json.loads((Path(model_dir) / "config.json").read_text(encoding="utf-8"))
    except Exception:
        config = {}
    raw = str(config.get("model_type") or "").lower()
    for cand in (remap.get(raw), raw, raw.replace("-", "_")):
        if cand and cand in types:
            return cand
    if raw:
        # A declared type the package does not know is another conversion format, even when the name matches
        # (Fun-ASR "funasr" conversions do not load with the "fun_asr_nano" code).
        return None
    name = re.sub(r"[^a-z0-9]+", "_", (name_hint or Path(model_dir).name).lower())
    for t in sorted(types, key=len, reverse=True):
        if t in name or t.replace("_", "") in name.replace("_", ""):
            return t
    return None


# MARK: - Audio and speech regions

def read_wav(path: str) -> np.ndarray:
    with wave.open(path, "rb") as w:
        if w.getsampwidth() != 2:
            raise ValueError("需要 16 位 PCM WAV")
        raw = w.readframes(w.getnframes())
        channels = w.getnchannels()
        rate = w.getframerate()
    audio = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
    if channels > 1:
        audio = audio.reshape(-1, channels).mean(axis=1)
    if rate != SAMPLE_RATE:
        n = int(round(len(audio) * SAMPLE_RATE / rate))
        audio = np.interp(np.linspace(0, len(audio) - 1, n), np.arange(len(audio)), audio).astype(np.float32)
    return audio


def speech_regions(audio: np.ndarray, max_len: float = 20.0, min_gap: float = 0.35, pad: float = 0.15) -> List[Tuple[float, float]]:
    """Where someone is talking, as (start, end) seconds, no region longer than `max_len`.

    Frame loudness against the recording's own quiet level: no model needed, so every engine gets the same
    cut. Long stretches are split at their quietest frame, so a sentence is rarely cut in the middle.
    """
    n = len(audio) // FRAME
    if n == 0:
        return []
    frames = audio[: n * FRAME].reshape(n, FRAME)
    energy = 10 * np.log10(np.mean(frames ** 2, axis=1) + 1e-10)
    peak = np.percentile(energy, 95)
    # Quiet level: the quietest tenth of the frames, but never close to the peak (a recording with hardly any
    # pause has no real quiet part), and an absolute floor so near-silence is never taken for speech.
    floor = min(np.percentile(energy, 10), peak - 20.0)
    threshold = max(floor + 6.0, peak - 35.0, -55.0)
    voiced = energy > threshold
    step = FRAME / SAMPLE_RATE

    regions: List[List[int]] = []
    for i, v in enumerate(voiced):
        if not v:
            continue
        if regions and (i - regions[-1][1]) * step <= min_gap:
            regions[-1][1] = i + 1
        else:
            regions.append([i, i + 1])
    regions = [r for r in regions if (r[1] - r[0]) * step >= 0.25]

    def split(a: int, b: int) -> List[Tuple[int, int]]:
        if (b - a) * step <= max_len:
            return [(a, b)]
        # Quietest frame in the middle part, so neither half is tiny.
        lo = a + int((b - a) * 0.3)
        hi = a + int((b - a) * 0.7)
        cut = lo + int(np.argmin(energy[lo:hi]))
        return split(a, cut) + split(cut, b)

    out: List[Tuple[float, float]] = []
    total = len(audio) / SAMPLE_RATE
    for a, b in regions:
        for s, e in split(a, b):
            out.append((max(0.0, s * step - pad), min(total, e * step + pad)))
    return out


# MARK: - Running one model

class Engine:
    def __init__(self, model_dir: str, language: Optional[str], prompt: str, name_hint: str = ""):
        from mlx_audio.stt.utils import load

        kind = resolve_type(model_dir, name_hint)
        self.model = load(Path(model_dir), model_type=kind) if kind else load(Path(model_dir))
        self.params = set(inspect.signature(self.model.generate).parameters)
        self.language = language
        self.hotwords = [t.strip() for t in re.split(r"[,，、;；\n]", prompt or "") if t.strip()]
        self.prompt = prompt.strip() if prompt else ""
        self.lexicon = bool(self.prompt) and bool({"hotwords", "initial_prompt", "context", "system_prompt", "prompt"} & self.params)

    def kwargs(self) -> Dict[str, Any]:
        kw: Dict[str, Any] = {}
        if self.language and self.language != "auto" and "language" in self.params:
            kw["language"] = self.language
        if self.prompt:
            if "hotwords" in self.params and self.hotwords:
                kw["hotwords"] = self.hotwords
            elif "initial_prompt" in self.params:
                kw["initial_prompt"] = self.prompt
            elif "context" in self.params:
                kw["context"] = self.prompt
        if "use_itn" in self.params:
            kw["use_itn"] = True  # punctuation and written-form numbers (SenseVoice)
        if "verbose" in self.params:
            kw["verbose"] = False
        return kw

    def transcribe(self, clip: np.ndarray) -> Tuple[str, List[Tuple[str, float, float]]]:
        """Text of one clip and, when the engine reports them, its words with times inside the clip."""
        import mlx.core as mx

        try:
            result = self.model.generate(mx.array(clip), **self.kwargs())
        except TypeError:
            result = self.model.generate(clip, **self.kwargs())
        words: List[Tuple[str, float, float]] = []
        for sentence in getattr(result, "sentences", None) or []:
            for tok in getattr(sentence, "tokens", None) or []:
                words.append((str(tok.text), float(tok.start), float(tok.end)))
        text = TAGS.sub("", str(getattr(result, "text", "") or "")).strip()
        detected = getattr(result, "language", None)
        if isinstance(detected, list):
            detected = detected[0] if detected else None
        self.detected = str(detected) if detected else None
        return text, words


class Aligner:
    """Word times for engines that give only text (Qwen3-ForcedAligner). It knows 11 languages and up to five
    minutes per call; clips here are at most --max-segment seconds. Other languages get no word times."""

    NAMES = {"zh": "Chinese", "en": "English", "ja": "Japanese", "ko": "Korean", "yue": "Cantonese", "fr": "French",
             "de": "German", "it": "Italian", "pt": "Portuguese", "ru": "Russian", "es": "Spanish"}
    MAX_SECONDS = 300.0

    def __init__(self, model_dir: str, language: Optional[str]):
        from mlx_audio.stt.utils import load

        self.model = load(Path(model_dir))
        self.language = self.name_for(language)

    @classmethod
    def name_for(cls, language: Optional[str]) -> Optional[str]:
        """The aligner's name for a language code or name; None when it does not know the language."""
        low = (language or "").strip().lower()
        if low in cls.NAMES:
            return cls.NAMES[low]
        for name in cls.NAMES.values():
            if low == name.lower():
                return name
        return None

    def align(self, clip: np.ndarray, text: str, language: Optional[str] = None) -> List[Tuple[str, float, float]]:
        name = self.name_for(language) or self.language
        if not name or len(clip) / SAMPLE_RATE > self.MAX_SECONDS:
            return []
        result = self.model.generate(clip, text=text, language=name)
        if isinstance(result, list):
            result = result[0]
        return [(str(i.text), float(i.start_time), float(i.end_time)) for i in getattr(result, "items", [])]


# MARK: - Cues

def split_text(text: str, max_cjk: int = 22, max_latin: int = 48) -> List[str]:
    """Breaks a long segment into subtitle-sized pieces at punctuation, then by length."""
    text = text.strip()
    if not text:
        return []
    cjk = bool(CJK.search(text))
    limit = max_cjk if cjk else max_latin
    parts = [p for p in re.split(r"(?<=[。！？!?；;])\s*|(?<=[.])\s+", text) if p.strip()]
    out: List[str] = []
    for part in parts:
        while len(part) > limit:
            window = part[:limit]
            cut = max(window.rfind("，"), window.rfind(","), window.rfind("、"), window.rfind(" "))
            cut = cut + 1 if cut >= limit // 3 else limit
            out.append(part[:cut].strip())
            part = part[cut:].strip()
        if part:
            out.append(part)
    return out


def place_pieces(pieces: List[str], start: float, end: float, words: List[Tuple[str, float, float]]) -> List[Tuple[float, float, str]]:
    """Times for each piece: from word times when there are any, else by share of characters."""
    cues: List[Tuple[float, float, str]] = []
    total = sum(len(p) for p in pieces) or 1
    if words:
        # Walk the words in step with the characters of each piece.
        flat = [(w, s, e) for w, s, e in words if w.strip()]
        idx = 0
        for piece in pieces:
            need = len(re.sub(r"\s", "", piece))
            got = 0
            first = None
            last = None
            while idx < len(flat) and got < need:
                w, s, e = flat[idx]
                first = s if first is None else first
                last = e
                got += len(re.sub(r"\s|[^\w]", "", w)) or 1
                idx += 1
            if first is None:
                first = cues[-1][1] if cues else start
                last = first + 0.5
            cues.append((first, max(last, first + 0.2), piece))
        return cues
    t = start
    for piece in pieces:
        d = (end - start) * len(piece) / total
        cues.append((t, t + d, piece))
        t += d
    return cues


def ts(seconds: float, sep: str) -> str:
    ms = int(round(max(0.0, seconds) * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d}{sep}{ms:03d}"


def write_outputs(prefix: str, formats: List[str], cues: List[Tuple[float, float, str]], segments: List[dict]) -> None:
    if "srt" in formats:
        lines = []
        for i, (s, e, text) in enumerate(cues, 1):
            lines += [str(i), f"{ts(s, ',')} --> {ts(e, ',')}", text, ""]
        Path(prefix + ".srt").write_text("\n".join(lines), encoding="utf-8")
    if "vtt" in formats:
        lines = ["WEBVTT", ""]
        for s, e, text in cues:
            lines += [f"{ts(s, '.')} --> {ts(e, '.')}", text, ""]
        Path(prefix + ".vtt").write_text("\n".join(lines), encoding="utf-8")
    if "txt" in formats:
        Path(prefix + ".txt").write_text("\n".join(c[2] for c in cues) + "\n", encoding="utf-8")
    if "json" in formats:
        Path(prefix + ".json").write_text(json.dumps({"transcription": segments}, ensure_ascii=False), encoding="utf-8")


def json_segment(text: str, start: float, end: float, words: List[Tuple[str, float, float]]) -> dict:
    """One segment in whisper-cli's full JSON shape (times in milliseconds)."""
    ms = lambda x: int(round(x * 1000))
    tokens = words or [(text, start, end)]
    return {
        "text": text,
        "offsets": {"from": ms(start), "to": ms(end)},
        "tokens": [{"text": w, "offsets": {"from": ms(s), "to": ms(e)}} for w, s, e in tokens],
    }


# MARK: - Main

def run(args: argparse.Namespace) -> dict:
    t0 = time.time()
    formats = [f.strip().lower() for f in args.formats.split(",") if f.strip()]
    audio = read_wav(args.wav)
    regions = speech_regions(audio, max_len=args.max_segment)
    log_progress(1)
    engine = Engine(args.model, args.language, args.prompt, args.name)
    aligner = None
    if args.aligner and "json" in formats:
        try:
            aligner = Aligner(args.aligner, args.language)
        except Exception as exc:  # word times then stay at segment level
            print(f"aligner unavailable: {exc}", file=sys.stderr, flush=True)
    log_progress(3)

    cues: List[Tuple[float, float, str]] = []
    segments: List[dict] = []
    word_source = "none"
    total = sum(e - s for s, e in regions) or 1.0
    done = 0.0
    for start, end in regions:
        clip = audio[int(start * SAMPLE_RATE): int(end * SAMPLE_RATE)]
        text, words = engine.transcribe(clip)
        if words:
            word_source = "engine"
        elif aligner and text:
            try:
                words = aligner.align(clip, text, getattr(engine, "detected", None) if args.language in ("", "auto") else None)
                if words:
                    word_source = "aligner" if word_source != "engine" else word_source
            except Exception as exc:
                print(f"align failed: {exc}", file=sys.stderr, flush=True)
        words = [(w, start + s, start + e) for w, s, e in words]
        if text:
            cues += place_pieces(split_text(text), start, end, words)
            segments.append(json_segment(text, start, end, words))
        done += end - start
        log_progress(3 + int(96 * done / total))

    if not segments and total >= 3.0:
        # Speech was heard but nothing came out: report a failure so the app moves on to the next model.
        raise RuntimeError(f"{total:.0f} 秒人声没有识别出文字")
    write_outputs(args.out_prefix, formats, cues, segments)
    log_progress(100)
    if word_source == "none" and segments:
        word_source = "segment"
    return {
        "ok": True,
        "segments": len(segments),
        "cues": len(cues),
        "wordTimes": word_source,
        "lexicon": engine.lexicon,
        "seconds": round(time.time() - t0, 2),
        "audioSeconds": round(len(audio) / SAMPLE_RATE, 2),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--list-types", action="store_true")
    parser.add_argument("--model")
    parser.add_argument("--wav")
    parser.add_argument("--out-prefix")
    parser.add_argument("--formats", default="srt")
    parser.add_argument("--language", default="auto")
    parser.add_argument("--prompt", default="")
    parser.add_argument("--aligner", default="")
    parser.add_argument("--name", default="", help="repository name, when the folder name does not say the architecture")
    parser.add_argument("--max-segment", type=float, default=20.0)
    args = parser.parse_args()

    if args.list_types:
        print(json.dumps(list_types(with_features=True)), flush=True)
        return 0
    if not (args.model and args.wav and args.out_prefix):
        print(json.dumps({"ok": False, "error": "需要 --model、--wav 和 --out-prefix"}), flush=True)
        return 2
    try:
        summary = run(args)
    except Exception as exc:
        print(f"{type(exc).__name__}: {exc}", file=sys.stderr, flush=True)
        print(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}, ensure_ascii=False), flush=True)
        return 1
    print(json.dumps(summary, ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
