"""Domain lexicon 2.0 (translation side): retrieval, official Hy-MT template, compliance retries."""

import json
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import lexicon  # noqa: E402
import translator  # noqa: E402

PAYLOAD = json.dumps(
    [
        {"term": "先輩", "targets": {"*": "学长"}},
        {"term": "Kubernetes", "targets": {"zh-Hans": "Kubernetes 集群"}, "variants": ["Kubemetes"]},
        {"term": "LocalOCR", "dnt": True},
        {"term": "無関係", "targets": {"*": "无关"}},
    ],
    ensure_ascii=False,
)


class LexiconRetrievalTests(unittest.TestCase):
    def test_parse_json_and_text(self):
        lex = lexicon.parse_lexicon(PAYLOAD)
        self.assertEqual(len(lex), 4)
        text_lex = lexicon.parse_lexicon("先輩 -> 学长; LocalOCR")
        self.assertEqual([e.term for e in text_lex.entries], ["先輩", "LocalOCR"])
        self.assertTrue(text_lex.entries[1].dnt)
        self.assertIsNone(lexicon.parse_lexicon("  "))

    def test_match_is_per_segment_with_word_boundaries(self):
        lex = lexicon.parse_lexicon(PAYLOAD)
        hits = [e.term for e in lex.match("先輩、kubemetes と LocalOCRs と LocalOCR")]
        self.assertEqual(hits, ["先輩", "Kubernetes", "LocalOCR"])

    def test_llm_block_only_contains_hits(self):
        lex = lexicon.parse_lexicon(PAYLOAD)
        block = lexicon.render_llm_glossary(lex.match("先輩、おはよう"), "zh-Hans")
        self.assertIn("先輩 → 学长", block)
        self.assertNotIn("无关", block)

    def test_hymt_official_template(self):
        prompt = translator._build_specialist_mt_prompt("先輩、LocalOCRを使って", "zh-Hans", glossary=PAYLOAD)
        self.assertTrue(prompt.startswith("参考下面的翻译：\n先輩 翻译成 学长\nLocalOCR 翻译成 LocalOCR\n\n"))
        self.assertIn("将以下文本翻译为简体中文，注意只需要输出翻译后的结果，不要额外解释：\n先輩", prompt)
        bare = translator._build_specialist_mt_prompt("おはよう", "en", glossary=PAYLOAD)
        self.assertTrue(bare.startswith("Translate the following segment into"))

    def test_llm_messages_no_whole_table(self):
        _, usr = translator._build_llm_messages("先輩", "zh-Hans", glossary=PAYLOAD)
        self.assertIn("学长", usr)
        self.assertNotIn("无关", usr)
        self.assertNotIn("Kubernetes", usr)

    def test_missing_and_presubstitute(self):
        lex = lexicon.parse_lexicon(PAYLOAD)
        src = "先輩はKubemetesを使う"
        self.assertEqual([e.term for e in lexicon.missing_terms(src, "前辈使用 K8s", lex, "zh-Hans")], ["先輩", "Kubernetes"])
        self.assertEqual(lexicon.presubstitute(src, lex, "zh-Hans"), "学长はKubernetes 集群を使う")


class ComplianceRetryTests(unittest.TestCase):
    def test_translate_text_retries_with_presubstitution(self):
        calls = []

        def fake_core(text, **kwargs):
            calls.append(text)
            out = "学长，早上好" if text.startswith("学长") else "前辈，早上好"
            return {"translated_text": out, "engine_label": "MLX", "target_lang": "zh-Hans", "elapsed_ms": 1}

        with mock.patch.object(translator, "_translate_text_core", side_effect=fake_core):
            res = translator.translate_text("先輩、おはよう", target_lang="zh-Hans", engine="mlx", glossary=PAYLOAD, use_tm=False)
        self.assertEqual(res["translated_text"], "学长，早上好")
        self.assertEqual(calls, ["先輩、おはよう", "学长、おはよう"])

    def test_google_gets_presubstituted_up_front(self):
        seen = []

        def fake_batch(texts, **kwargs):
            seen.extend(texts)
            return list(texts), "Google"

        with mock.patch.object(translator, "_translate_batch_core", side_effect=fake_batch):
            out, _ = translator.translate_batch(["先輩！", ""], engine="google", glossary=PAYLOAD, use_tm=False)
        self.assertEqual(seen, ["学长！", ""])
        self.assertEqual(out[0], "学长！")

    def test_batch_post_pass_only_retries_failing_lines(self):
        def fake_batch(texts, **kwargs):
            return ["前辈好" if "先輩" in t else "ok" for t in texts], "MLX"

        def fake_core(text, **kwargs):
            return {"translated_text": "学长好", "engine_label": "MLX", "target_lang": "zh-Hans", "elapsed_ms": 1}

        with mock.patch.object(translator, "_translate_batch_core", side_effect=fake_batch), mock.patch.object(
            translator, "_translate_text_core", side_effect=fake_core
        ) as core:
            out, _ = translator.translate_batch(["先輩！", "hello"], engine="mlx", glossary=PAYLOAD, use_tm=False)
        self.assertEqual(out, ["学长好", "ok"])
        self.assertEqual(core.call_count, 1)


class VLMHintTests(unittest.TestCase):
    def test_fixed_task_models_get_no_hints(self):
        import ocr_mlx

        self.assertFalse(ocr_mlx.vlm_accepts_prompt_hints("mlx-community/PaddleOCR-VL-1.5-8bit"))
        self.assertFalse(ocr_mlx.vlm_accepts_prompt_hints("mlx-community/DeepSeek-OCR-8bit"))
        self.assertTrue(ocr_mlx.vlm_accepts_prompt_hints("mlx-community/Qwen2.5-VL-7B-Instruct-4bit"))


if __name__ == "__main__":
    unittest.main()
