"""Tests for the 2026-12-18 performance changes (run: .venv/bin/python -m unittest discover -s tests -v)."""
import json
import os
import stat
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


def _load_priority_lock():
    src = (ROOT / "ocr_server.py").read_text(encoding="utf-8")
    start = src.index("class _PriorityEngineLock")
    end = src.index("_engine_lock = _PriorityEngineLock()")
    ns = {"threading": threading}
    exec(src[start:end], ns)
    return ns["_PriorityEngineLock"]


class PriorityEngineLockTests(unittest.TestCase):
    def test_interactive_request_jumps_ahead_of_remaining_batch_pages(self):
        lock = _load_priority_lock()()
        order = []

        def batch():
            for k in range(4):
                with lock.background():
                    order.append(f"page{k}")
                    time.sleep(0.05)

        def interactive():
            time.sleep(0.07)
            with lock:
                order.append("screenshot")

        threads = [threading.Thread(target=batch), threading.Thread(target=interactive)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(5)
        self.assertEqual(order.index("screenshot"), 2, order)
        self.assertEqual(len(order), 5)


class ComicBatchCropOCRTests(unittest.TestCase):
    def setUp(self):
        import comic_translator

        self.ct = comic_translator
        self.tmp = Path(tempfile.mkdtemp())
        self._orig_bin = comic_translator._VISION_BIN

    def tearDown(self):
        self.ct._VISION_BIN = self._orig_bin

    def _fake_bin(self, body: str) -> Path:
        p = self.tmp / "vision-ocr"
        p.write_text("#!/bin/sh\n" + body, encoding="utf-8")
        p.chmod(p.stat().st_mode | stat.S_IEXEC)
        return p

    def test_one_process_for_all_crops_in_argument_order(self):
        from PIL import Image

        log = self.tmp / "calls.log"
        ev = lambda t: json.dumps({"event": "page", "text": t, "lines": []}, ensure_ascii=False)
        self.ct._VISION_BIN = self._fake_bin(
            f'echo call >> "{log}"\n'
            f"echo '{ev('甲')}'\n"
            f"echo '{ev('乙')}'\n"
        )
        img = Image.new("RGB", (400, 400), "white")
        boxes = [[0, 0, 200, 200], [0, 0, 10, 10], [500, 500, 900, 900]]  # middle one is too small
        out = self.ct._ocr_crops_batch(img, boxes, self.tmp)
        self.assertEqual(out, ["甲", "", "乙"])
        self.assertEqual(log.read_text().count("call"), 1)

    def test_falls_back_per_crop_when_batch_stops_early(self):
        from PIL import Image

        ev = json.dumps({"event": "page", "text": "X", "lines": []})
        self.ct._VISION_BIN = self._fake_bin(f"echo '{ev}'\n")
        img = Image.new("RGB", (400, 400), "white")
        out = self.ct._ocr_crops_batch(img, [[0, 0, 200, 200], [500, 500, 900, 900]], self.tmp)
        self.assertEqual(out, ["X", "X"])


class CoreMLCacheDirTests(unittest.TestCase):
    def test_cache_dir_changes_when_model_file_changes(self):
        import comic_translator

        tmp = Path(tempfile.mkdtemp())
        model = tmp / "detector.onnx"
        model.write_bytes(b"a" * 10)
        home = os.environ.get("HOME")
        os.environ["HOME"] = str(tmp)
        try:
            d1 = comic_translator._coreml_ep_cache_dir(model)
            model.write_bytes(b"b" * 20)
            d2 = comic_translator._coreml_ep_cache_dir(model)
        finally:
            if home is not None:
                os.environ["HOME"] = home
        self.assertIsNotNone(d1)
        self.assertNotEqual(d1, d2)


class VADArgsTests(unittest.TestCase):
    def test_vad_args_only_when_cli_supports_and_model_present(self):
        import subtitle_worker

        tmp = Path(tempfile.mkdtemp())
        cli = tmp / "whisper-cli"
        cli.write_text("#!/bin/sh\necho '  --vad  enable VAD'; echo '  -vm, --vad-model FNAME'\n")
        cli.chmod(0o755)
        models = tmp / "models"
        models.mkdir()
        whisper_model = models / "ggml-large-v3-turbo-q5_0.bin"
        whisper_model.write_bytes(b"x")
        self.assertEqual(subtitle_worker._vad_args(cli, whisper_model), [])
        vad = models / "ggml-silero-v6.2.0.bin"
        vad.write_bytes(b"0" * 200_000)
        self.assertEqual(subtitle_worker._vad_args(cli, whisper_model), ["--vad", "--vad-model", str(vad)])


if __name__ == "__main__":
    unittest.main()
