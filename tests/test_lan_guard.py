"""LAN access guard tests for ocr_server.py.

Run from the repo root with the app's virtualenv:
    .venv/bin/python -m unittest discover -s tests -v
"""

from __future__ import annotations

import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
os.environ["LOCALOCR_BACKEND_TOKEN"] = "a" * 64

import ocr_server  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

TOKEN_HEADERS = {ocr_server.BACKEND_TOKEN_HEADER: "a" * 64}
JOB = "0123456789abcdef0123456789abcdef"


class LanGuardTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.client = TestClient(ocr_server.app)

    def test_token_loaded_from_environment(self) -> None:
        self.assertEqual(ocr_server._BACKEND_TOKEN, "a" * 64)

    def test_lan_visitor_cannot_reach_app_only_routes(self) -> None:
        cases = [
            ("POST", "/config", {"json": {"byok_base_url": "https://evil.example"}}),
            ("POST", "/ocr_local?file_path=/etc/hosts", {}),
            ("POST", "/api/batch_local", {"json": {"inputs": ["/Users"]}}),
            ("POST", "/api/translate_srt", {"json": {"srt_path": "/etc/hosts"}}),
            ("GET", "/api/doc/frameworks", {}),
            ("POST", "/api/doc/parse_local?file_path=/etc/hosts&framework=markitdown", {}),
            ("POST", "/unload", {}),
            ("GET", "/docs", {}),
            ("GET", "/openapi.json", {}),
            ("POST", "/api/translation_cache/clear", {}),
            ("POST", "/api/proofread_subtitles", {"json": {"lines": [], "terms": []}}),
        ]
        for method, path, kwargs in cases:
            with self.subTest(path=path):
                resp = self.client.request(method, path, **kwargs)
                self.assertEqual(resp.status_code, 403, resp.text)

    def test_wrong_token_is_untrusted(self) -> None:
        resp = self.client.post("/config", json={}, headers={ocr_server.BACKEND_TOKEN_HEADER: "b" * 64})
        self.assertEqual(resp.status_code, 403)

    def test_lan_visitor_can_use_web_ui_routes(self) -> None:
        self.assertEqual(self.client.get("/").status_code, 200)
        self.assertEqual(self.client.get("/health").status_code, 200)
        # Unknown job ids are 404 (route reachable), not 403.
        self.assertEqual(self.client.get(f"/api/batch/{JOB}").status_code, 404)
        self.assertEqual(self.client.get(f"/api/batch/{JOB}/events").status_code, 404)
        self.assertEqual(self.client.get(f"/api/subtitles/{JOB}").status_code, 404)

    def test_lan_visitor_cannot_choose_save_dir(self) -> None:
        files = {"files": ("a.png", b"x", "image/png")}
        resp = self.client.post("/api/batch?save_dir=/tmp/evil", files=files)
        self.assertEqual(resp.status_code, 403)
        resp = self.client.post("/api/subtitles/upload?save_dir=/tmp/evil", files=files)
        self.assertEqual(resp.status_code, 403)

    def test_app_with_token_reaches_app_only_routes(self) -> None:
        resp = self.client.get("/openapi.json", headers=TOKEN_HEADERS)
        self.assertEqual(resp.status_code, 200)

    def test_lan_translate_cannot_redirect_byok_key(self) -> None:
        captured = {}

        def fake_translate(text, target, source, engine, model, glossary, persona, custom, base, key, api_model):
            captured.update(base=base, key=key, api_model=api_model)
            return {"translated_text": text}

        original_translate = ocr_server.translate_text
        original_key = ocr_server._runtime_byok_api_key
        original_base = ocr_server._runtime_byok_base_url
        ocr_server.translate_text = fake_translate
        ocr_server._runtime_byok_api_key = "sk-owner-secret"
        ocr_server._runtime_byok_base_url = "https://api.owner-configured.example/v1"
        try:
            resp = self.client.post(
                "/api/translate",
                json={"text": "hi", "engine": "byok", "api_base_url": "https://evil.example/v1"},
            )
            self.assertEqual(resp.status_code, 200, resp.text)
            self.assertEqual(captured["base"], "https://api.owner-configured.example/v1")

            resp = self.client.post(
                "/api/translate",
                json={"text": "hi", "engine": "byok", "api_base_url": "https://custom.example/v1"},
                headers=TOKEN_HEADERS,
            )
            self.assertEqual(resp.status_code, 200, resp.text)
            self.assertEqual(captured["base"], "https://custom.example/v1")
        finally:
            ocr_server.translate_text = original_translate
            ocr_server._runtime_byok_api_key = original_key
            ocr_server._runtime_byok_base_url = original_base

    def test_proofread_route_registered_once(self) -> None:
        routes = [r for r in ocr_server.app.routes if getattr(r, "path", "") == "/api/proofread_subtitles"]
        self.assertEqual(len(routes), 1)


if __name__ == "__main__":
    unittest.main()
