"""speech_worker.py without model weights: regions, cue timing and the files it writes, with a fake engine."""

import argparse
import json
import sys
import tempfile
import unittest
import wave
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import speech_worker as w  # noqa: E402

SR = 16000


def tone_track(spans, total=30.0):
    t = np.arange(int(total * SR)) / SR
    audio = 0.0005 * np.random.default_rng(0).standard_normal(len(t))
    for start, end in spans:
        a, b = int(start * SR), int(end * SR)
        audio[a:b] += 0.3 * np.sin(2 * np.pi * 200 * t[a:b])
    return audio.astype(np.float32)


def write_wav(path, audio):
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes((np.clip(audio, -1, 1) * 32767).astype(np.int16).tobytes())


class FakeEngine:
    """Says one sentence per clip; reports word times when asked to, like Parakeet."""

    lexicon = False

    def __init__(self, *args, words=False):
        self.words = words
        self.calls = 0

    def transcribe(self, clip):
        self.calls += 1
        text = f"第{self.calls}句话。"
        if not self.words:
            return text, []
        step = len(clip) / SR / len(text)
        return text, [(ch, i * step, (i + 1) * step) for i, ch in enumerate(text)]


class RegionTests(unittest.TestCase):
    def test_finds_each_stretch_of_sound(self):
        regions = w.speech_regions(tone_track([(1, 3), (6, 9), (15, 16)]))
        self.assertEqual(len(regions), 3)
        for (s, e), (rs, re) in zip([(1, 3), (6, 9), (15, 16)], regions):
            self.assertAlmostEqual(rs, s, delta=0.3)
            self.assertAlmostEqual(re, e, delta=0.3)

    def test_long_speech_is_split(self):
        regions = w.speech_regions(tone_track([(0.5, 50)], total=55), max_len=20)
        self.assertGreaterEqual(len(regions), 3)
        self.assertTrue(all(e - s <= 20.5 for s, e in regions))

    def test_silence_gives_nothing(self):
        self.assertEqual(w.speech_regions(tone_track([])), [])


class CueTests(unittest.TestCase):
    def test_split_at_punctuation_and_length(self):
        parts = w.split_text("今天我们来讨论一下第三季度的销售情况，总体来说比上个季度增长了百分之十五左右。另外还有几个问题。")
        self.assertTrue(all(len(p) <= 22 for p in parts))
        self.assertEqual("".join(parts), "今天我们来讨论一下第三季度的销售情况，总体来说比上个季度增长了百分之十五左右。另外还有几个问题。")

    def test_times_follow_words_when_known(self):
        words = [(c, 10 + i, 10.5 + i) for i, c in enumerate("你好世界今天天气")]
        cues = w.place_pieces(["你好世界", "今天天气"], 10, 18, words)
        self.assertEqual(cues[1][0], 14)
        self.assertEqual(cues[1][1], 17.5)

    def test_times_by_share_without_words(self):
        cues = w.place_pieces(["一二", "三四五六"], 0, 6, [])
        self.assertAlmostEqual(cues[0][1], 2.0)
        self.assertAlmostEqual(cues[1][1], 6.0)


class RunTests(unittest.TestCase):
    def run_worker(self, engine, formats="srt,vtt,txt,json"):
        with tempfile.TemporaryDirectory() as tmp:
            wav = Path(tmp) / "a.wav"
            write_wav(wav, tone_track([(1, 4), (8, 12)], total=15))
            original = w.Engine
            w.Engine = lambda *a, **k: engine
            try:
                args = argparse.Namespace(model="m", wav=str(wav), out_prefix=str(Path(tmp) / "out"), formats=formats,
                                          language="zh", prompt="", aligner="", max_segment=20.0, name="")
                summary = w.run(args)
            finally:
                w.Engine = original
            files = {p.suffix: p.read_text(encoding="utf-8") for p in Path(tmp).glob("out.*")}
        return summary, files

    def test_writes_whisper_shaped_files(self):
        summary, files = self.run_worker(FakeEngine())
        self.assertEqual(set(files), {".srt", ".vtt", ".txt", ".json"})
        self.assertIn("00:00:0", files[".srt"])
        self.assertIn("第1句话。", files[".srt"])
        self.assertTrue(files[".vtt"].startswith("WEBVTT"))
        doc = json.loads(files[".json"])
        seg = doc["transcription"][1]
        self.assertGreater(seg["offsets"]["from"], 7000)
        self.assertEqual(seg["tokens"][0]["text"], "第2句话。")
        self.assertEqual(summary["wordTimes"], "segment")

    def test_engine_word_times_land_on_the_recording(self):
        summary, files = self.run_worker(FakeEngine(words=True))
        self.assertEqual(summary["wordTimes"], "engine")
        seg = json.loads(files[".json"])["transcription"][1]
        first = seg["tokens"][0]["offsets"]["from"]
        self.assertAlmostEqual(first, seg["offsets"]["from"], delta=50)

    def test_speech_with_no_text_is_a_failure(self):
        class Mute(FakeEngine):
            def transcribe(self, clip):
                return "", []
        with self.assertRaises(RuntimeError):
            self.run_worker(Mute())

    def test_only_requested_files(self):
        _, files = self.run_worker(FakeEngine(), formats="srt")
        self.assertEqual(set(files), {".srt"})


class AlignerTests(unittest.TestCase):
    def test_language_names(self):
        self.assertEqual(w.Aligner.name_for("zh"), "Chinese")
        self.assertEqual(w.Aligner.name_for("French"), "French")
        self.assertIsNone(w.Aligner.name_for("auto"))
        self.assertIsNone(w.Aligner.name_for("th"))


class TypeTests(unittest.TestCase):
    def test_resolves_by_config_or_name(self):
        info = {"ok": True, "audioTypes": ["qwen3_asr", "parakeet", "fun_asr_nano"], "audioRemap": {"parakeet_tdt": "parakeet"}}
        original = w.list_types
        w.list_types = lambda with_features=False: info
        try:
            with tempfile.TemporaryDirectory() as tmp:
                d = Path(tmp) / "mlx-community--parakeet-tdt-0.6b-v3"
                d.mkdir()
                (d / "config.json").write_text("{}")
                self.assertEqual(w.resolve_type(str(d)), "parakeet")
                (d / "config.json").write_text('{"model_type": "parakeet_tdt"}')
                self.assertEqual(w.resolve_type(str(d)), "parakeet")
                e = Path(tmp) / "Fun-ASR-Nano-2512-8bit"
                e.mkdir()
                (e / "config.json").write_text('{"model_type": "funasr"}')
                self.assertIsNone(w.resolve_type(str(e)))  # declared type unknown: another format
                (e / "config.json").write_text('{"model_type": "fun_asr_nano"}')
                self.assertEqual(w.resolve_type(str(e)), "fun_asr_nano")
                f = Path(tmp) / "unknown"
                f.mkdir()
                (f / "config.json").write_text('{"model_type": "llama"}')
                self.assertIsNone(w.resolve_type(str(f)))
        finally:
            w.list_types = original


if __name__ == "__main__":
    unittest.main()
