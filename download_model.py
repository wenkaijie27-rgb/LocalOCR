#!/usr/bin/env python3
"""Download a HuggingFace MLX OCR model into HF_HOME with JSON line progress."""

from __future__ import annotations

import argparse
import hashlib
import shutil
import fnmatch
import json
import os
import sys
import time
from pathlib import Path


def emit(payload: dict) -> None:
    print(json.dumps(payload, ensure_ascii=False), flush=True)


def filter_repo_files(files: list[str], allow_patterns: list[str] | None) -> list[str]:
    clean_files = [f for f in files if not f.startswith(".git")]
    if not allow_patterns:
        return clean_files
    matched = [
        f for f in clean_files
        if any(fnmatch.fnmatch(f, pat) or fnmatch.fnmatch(f.lower(), pat.lower()) for pat in allow_patterns)
    ]
    return matched or clean_files


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_expected(items: list[str]) -> dict[str, str]:
    out: dict[str, str] = {}
    for item in items:
        file, _, digest = item.rpartition("=")
        if not file or len(digest) != 64:
            raise ValueError(f"bad --expect-sha256 {item}")
        out[file] = digest.lower()
    return out


def parse_extra(item: str) -> tuple[str, str, str, str]:
    """REPO@REV:FILE=HASH -> (repo, rev, file, hash)."""
    head, _, digest = item.rpartition("=")
    repo_rev, _, file = head.partition(":")
    repo, _, rev = repo_rev.partition("@")
    if not repo or not rev or not file or ".." in file or file.startswith("/") or len(digest) != 64:
        raise ValueError(f"bad --extra-file {item}")
    return repo, rev, file, digest.lower()


def main() -> int:
    parser = argparse.ArgumentParser(description="Download HuggingFace model for LocalOCR")
    parser.add_argument("repo_id", help="HuggingFace repo id, e.g. mlx-community/PaddleOCR-VL-1.6-5bit")
    parser.add_argument(
        "--models-dir",
        default=str(Path(__file__).resolve().parent / "models"),
        help="HF_HOME directory",
    )
    parser.add_argument("--mirror", action="store_true", help="Use hf-mirror.com endpoint")
    parser.add_argument(
        "--allow-pattern",
        action="append",
        default=None,
        help="Optional glob pattern(s) to download a lean subset of repo files",
    )
    parser.add_argument("--revision", default=None, help="Commit to download instead of the newest")
    parser.add_argument("--expect-sha256", action="append", default=[], metavar="FILE=HASH",
                        help="Fail unless this downloaded file has this SHA-256")
    parser.add_argument("--extra-file", action="append", default=[], metavar="REPO@REV:FILE=HASH",
                        help="Also place this file from another repository (checked by SHA-256) beside the model")
    args = parser.parse_args()
    try:
        expected = parse_expected(args.expect_sha256)
        extras = [parse_extra(x) for x in args.extra_file]
    except ValueError as exc:
        emit({"event": "error", "repo_id": args.repo_id, "message": str(exc)})
        return 1

    models_dir = Path(args.models_dir).expanduser().resolve()
    models_dir.mkdir(parents=True, exist_ok=True)
    os.environ["HF_HOME"] = str(models_dir)
    if args.mirror:
        os.environ["HF_ENDPOINT"] = "https://hf-mirror.com"

    try:
        from huggingface_hub import HfApi, hf_hub_download
        from tqdm.std import tqdm as _BaseTqdm

        emit({"event": "start", "repo_id": args.repo_id, "mirror": args.mirror})
        api = HfApi(endpoint=os.environ.get("HF_ENDPOINT"))
        raw_files = api.list_repo_files(repo_id=args.repo_id, revision=args.revision)
        files = filter_repo_files(raw_files, args.allow_pattern)
        total = max(1, len(files))

        last_path = ""
        for idx, filename in enumerate(files, start=1):
            base_frac = (idx - 1) / total
            emit({
                "event": "progress",
                "repo_id": args.repo_id,
                "completed": idx - 1,
                "total": total,
                "percent": round(base_frac, 4),
                "file": filename,
            })

            class _ByteProgressTqdm(_BaseTqdm):
                _last_emit = 0.0

                def __init__(self, *t_args, **t_kwargs):
                    t_kwargs.setdefault("disable", True)
                    super().__init__(*t_args, **t_kwargs)
                    self._last_emit = 0.0

                def update(self, n=1):
                    res = super().update(n)
                    tot_b = getattr(self, "total", None) or 0
                    cur_b = getattr(self, "n", 0) or 0
                    now = time.monotonic()
                    if tot_b > 1024 and (now - self._last_emit >= 0.15 or cur_b >= tot_b):
                        self._last_emit = now
                        file_frac = min(1.0, max(0.0, cur_b / tot_b))
                        overall = ((idx - 1) + file_frac) / total
                        emit({
                            "event": "progress",
                            "repo_id": args.repo_id,
                            "completed": idx - 1,
                            "total": total,
                            "percent": round(overall, 4),
                            "downloaded_mb": round(cur_b / (1024 * 1024), 1),
                            "total_mb": round(tot_b / (1024 * 1024), 1),
                            "file": filename,
                        })
                    return res

            local_file = hf_hub_download(
                repo_id=args.repo_id,
                filename=filename,
                cache_dir=str(models_dir / "hub"),
                endpoint=os.environ.get("HF_ENDPOINT"),
                tqdm_class=_ByteProgressTqdm,
                revision=args.revision,
            )
            want = expected.get(filename)
            if want and sha256_of(Path(local_file)) != want:
                raise RuntimeError(f"{filename} 的校验值不对，可能被替换过，已停止安装")
            last_path = str(Path(local_file).parent)
            emit({
                "event": "progress",
                "repo_id": args.repo_id,
                "completed": idx,
                "total": total,
                "percent": round(idx / total, 4),
                "file": filename,
            })

        missing = [f for f in expected if f not in files]
        if missing:
            raise RuntimeError(f"仓库里缺少要核对的文件：{', '.join(missing)}")
        # Files from other repositories (class names for a converted model…), copied beside the model's own.
        for repo, rev, file, digest in extras:
            got = hf_hub_download(repo_id=repo, filename=file, revision=rev, cache_dir=str(models_dir / "hub"),
                                  endpoint=os.environ.get("HF_ENDPOINT"))
            if sha256_of(Path(got)) != digest:
                raise RuntimeError(f"{repo}/{file} 的校验值不对，已停止安装")
            dest = Path(last_path) / file
            dest.parent.mkdir(parents=True, exist_ok=True)
            if dest.is_symlink() or dest.exists():
                dest.unlink()
            shutil.copyfile(got, dest)

        emit({"event": "done", "repo_id": args.repo_id, "percent": 1.0, "path": last_path})
        return 0
    except Exception as exc:
        emit({"event": "error", "repo_id": args.repo_id, "message": str(exc)})
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
