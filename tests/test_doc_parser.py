import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

import doc_parser


class DocParserTests(unittest.TestCase):
    def test_probe_doc_frameworks_shape(self) -> None:
        flags = doc_parser.probe_doc_frameworks()
        self.assertIn("markitdown", flags)
        self.assertIn("docling", flags)
        self.assertIsInstance(flags["markitdown"], bool)
        self.assertIsInstance(flags["docling"], bool)

    def test_parse_validation_errors(self) -> None:
        with self.assertRaises(ValueError):
            doc_parser.parse_document_to_markdown("/tmp/a.pdf", "unknown")

        with self.assertRaises(FileNotFoundError):
            doc_parser.parse_document_to_markdown("/tmp/definitely_missing_picktype_doc.pdf", "markitdown")

        with tempfile.NamedTemporaryFile(suffix=".pdf") as tmp:
            with mock.patch.object(doc_parser, "probe_doc_frameworks", return_value={"markitdown": False, "docling": False}):
                with self.assertRaises(ImportError):
                    doc_parser.parse_document_to_markdown(tmp.name, "markitdown")

    def test_parse_mocked_markitdown_and_docling(self) -> None:
        fake_md_mod = types.ModuleType("markitdown")

        class FakeMarkItDown:
            def convert(self, path: str):
                return types.SimpleNamespace(text_content=f"# MD from {Path(path).name}")

        fake_md_mod.MarkItDown = FakeMarkItDown  # type: ignore[attr-defined]

        fake_docling_pkg = types.ModuleType("docling")
        fake_docling_conv = types.ModuleType("docling.document_converter")

        class FakeDocResult:
            document = types.SimpleNamespace(export_to_markdown=lambda: "# Docling Output")

        class FakeDocumentConverter:
            def convert(self, path: str):
                return FakeDocResult()

        fake_docling_conv.DocumentConverter = FakeDocumentConverter  # type: ignore[attr-defined]

        with tempfile.NamedTemporaryFile(suffix=".pdf") as tmp:
            with mock.patch.object(doc_parser, "probe_doc_frameworks", return_value={"markitdown": True, "docling": True}):
                with mock.patch.dict(
                    sys.modules,
                    {
                        "markitdown": fake_md_mod,
                        "docling": fake_docling_pkg,
                        "docling.document_converter": fake_docling_conv,
                    },
                ):
                    md_res = doc_parser.parse_document_to_markdown(tmp.name, "markitdown")
                    self.assertEqual(md_res["framework"], "markitdown")
                    self.assertTrue(str(md_res["markdown"]).startswith("# MD from "))

                    dl_res = doc_parser.parse_document_to_markdown(tmp.name, "docling")
                    self.assertEqual(dl_res["framework"], "docling")
                    self.assertEqual(dl_res["markdown"], "# Docling Output")


if __name__ == "__main__":
    unittest.main()
