"""Tests for structured stage_id inference and /api/batch/{job_id}/events SSE stream.

Named test_zz_batch_sse.py so test_lan_guard.py initializes LOCALOCR_BACKEND_TOKEN first.
"""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import ocr_server  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402


class BatchSSETests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.client = TestClient(ocr_server.app)

    def test_infer_batch_stage_id_categories(self) -> None:
        self.assertEqual(ocr_server.infer_batch_stage_id("准备中"), "batchIngest")
        self.assertEqual(ocr_server.infer_batch_stage_id("正在解包漫画归档 a.cbz…"), "batchIngest")
        self.assertEqual(ocr_server.infer_batch_stage_id("正在找漫画里的气泡和文字"), "batchLayout")
        self.assertEqual(ocr_server.infer_batch_stage_id("补读小字裁片"), "batchCropText")
        self.assertEqual(ocr_server.infer_batch_stage_id("正在擦字补画"), "batchInpaint")
        self.assertEqual(ocr_server.infer_batch_stage_id("正在原位合成高清漫画译制版"), "batchInpaint")
        self.assertEqual(ocr_server.infer_batch_stage_id("正在翻译 Markdown 文档…"), "batchTranslate")
        self.assertEqual(ocr_server.infer_batch_stage_id("正在打包 ZIP…"), "batchExport")
        self.assertEqual(ocr_server.infer_batch_stage_id("识别中"), "batchRecognize")

    def test_sse_stream_emits_terminal_frame_with_stage_id_and_seq(self) -> None:
        job_id = "fedcba9876543210fedcba9876543210"
        with ocr_server._batch_lock:
            ocr_server._batch_jobs[job_id] = {
                "job_id": job_id,
                "status": "completed",
                "stage": "已完成",
                "stage_id": "batchExport",
                "seq": 7,
                "total": 1,
                "completed": 1,
                "current_file": "",
                "current_page": 1,
                "total_pages": 1,
                "overall_percent": 100,
                "current_engine": "vision",
                "vision_pages": 1,
                "mlx_pages": 0,
                "elapsed_sec": 0.8,
                "eta_sec": 0.0,
                "output_dir": "/tmp",
                "items": [],
                "error": None,
            }
        try:
            resp = self.client.get(f"/api/batch/{job_id}/events")
            self.assertEqual(resp.status_code, 200)
            self.assertTrue(resp.headers.get("content-type", "").startswith("text/event-stream"))
            data_lines = [ln for ln in resp.text.splitlines() if ln.startswith("data:")]
            self.assertGreaterEqual(len(data_lines), 1)
            payload = json.loads(data_lines[0][len("data:"):].strip())
            self.assertEqual(payload["job_id"], job_id)
            self.assertEqual(payload["stage_id"], "batchExport")
            self.assertEqual(payload["seq"], 7)
            self.assertEqual(payload["status"], "completed")
        finally:
            with ocr_server._batch_lock:
                ocr_server._batch_jobs.pop(job_id, None)


if __name__ == "__main__":
    unittest.main()
