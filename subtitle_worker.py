#!/usr/bin/env python3
"""Video and audio subtitle generation using local whisper.cpp and ffmpeg."""

from __future__ import annotations

import hashlib
import os
import re
import shutil
import struct
import subprocess
import tempfile
import time
from pathlib import Path
from typing import Callable, List, Optional

SUPPORTED_VIDEO_EXTS = {
    ".mp4", ".mov", ".mkv", ".m4v", ".avi", ".webm", ".flv", ".ts", ".mts", ".wmv",
}
SUPPORTED_AUDIO_EXTS = {
    ".mp3", ".m4a", ".wav", ".flac", ".aac", ".ogg", ".opus", ".wma", ".aiff",
}
SUPPORTED_MEDIA_EXTS = SUPPORTED_VIDEO_EXTS | SUPPORTED_AUDIO_EXTS
SUPPORTED_SUBTITLE_INPUT_EXTS = {".srt", ".vtt", ".ass"}
SUPPORTED_SUBTITLE_FORMATS = {"srt", "vtt", "txt", "ass"}

DEFAULT_TRANSCRIBE_DIR = Path.home() / "Transcribe"
DEFAULT_WHISPER_MODEL = "ggml-large-v3-turbo-q5_0.bin"

_PROGRESS_RE = re.compile(r"progress\s*=\s*(\d+)%", re.IGNORECASE)


def find_ffmpeg(tool: str = "ffmpeg") -> Optional[str]:
    """Locate ffmpeg or ffprobe executable across common macOS paths."""
    found = shutil.which(tool)
    if found and os.access(found, os.X_OK):
        return found
    for candidate in (f"/opt/homebrew/bin/{tool}", f"/usr/local/bin/{tool}", f"/usr/bin/{tool}"):
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


_VAD_SUPPORT_CACHE: dict = {}


def _vad_args(whisper_bin: Path, model_path: Path) -> List[str]:
    """`--vad --vad-model <silero>` when whisper-cli supports VAD and a Silero model sits next to the
    Whisper models (the macOS app downloads it on first subtitle run). Otherwise no extra args."""
    try:
        key = (str(whisper_bin), whisper_bin.stat().st_mtime_ns)
    except OSError:
        return []
    supported = _VAD_SUPPORT_CACHE.get(key)
    if supported is None:
        try:
            out = subprocess.run([str(whisper_bin), "--help"], capture_output=True, text=True, timeout=10)
            help_text = (out.stdout or "") + (out.stderr or "")
        except Exception:
            help_text = ""
        supported = "--vad" in help_text and "--vad-model" in help_text
        _VAD_SUPPORT_CACHE[key] = supported
    if not supported:
        return []
    try:
        candidates = sorted(model_path.parent.glob("ggml-silero-*.bin"), key=lambda p: p.name, reverse=True)
    except OSError:
        return []
    for cand in candidates:
        try:
            if cand.stat().st_size > 100_000:
                return ["--vad", "--vad-model", str(cand)]
        except OSError:
            continue
    return []


def find_whisper_cli(transcribe_dir: Path = DEFAULT_TRANSCRIBE_DIR) -> Optional[Path]:
    """Locate whisper-cli in custom build dir, transcribe bin dir, Homebrew, or PATH."""
    candidates = [
        transcribe_dir / "whisper.cpp" / "build" / "bin" / "whisper-cli",
        transcribe_dir / "bin" / "whisper-cli",
        Path("/opt/homebrew/bin/whisper-cli"),
        Path("/usr/local/bin/whisper-cli"),
    ]
    for cand in candidates:
        if cand.is_file() and os.access(cand, os.X_OK):
            return cand
    found = shutil.which("whisper-cli")
    if found and os.access(found, os.X_OK):
        return Path(found)
    return None


def probe_duration_sec(media_path: Path) -> Optional[float]:
    """Probe media duration in seconds via ffprobe, returning None on failure."""
    ffprobe = find_ffmpeg("ffprobe")
    if not ffprobe or not media_path.is_file():
        return None
    try:
        proc = subprocess.run(
            [
                ffprobe,
                "-v", "error",
                "-show_entries", "format=duration",
                "-of", "default=noprint_wrappers=1:nokey=1",
                str(media_path),
            ],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        if proc.returncode == 0:
            val = proc.stdout.strip()
            if val:
                dur = float(val)
                return dur if dur > 0 else None
    except Exception:
        pass
    return None


def _has_matching_coreml(model_file: Path) -> bool:
    stem = model_file.stem
    stripped = re.sub(r"-q\d+_\d+$|-q\d+$", "", stem)
    candidates = [
        model_file.parent / f"{stem}-encoder.mlmodelc",
        model_file.parent / f"{stripped}-encoder.mlmodelc",
    ]
    if stem.startswith("ggml-large-v3-turbo"):
        candidates.append(model_file.parent / "ggml-large-v3-turbo-encoder.mlmodelc")
    return any(c.is_dir() for c in candidates)


def scan_whisper_models(transcribe_dir: Path = DEFAULT_TRANSCRIBE_DIR) -> list[dict]:
    """Scan local whisper.cpp .bin models inside transcribe_dir/models."""
    models_dir = transcribe_dir / "models"
    if not models_dir.is_dir():
        return []
    records: list[dict] = []
    for entry in sorted(models_dir.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_file() or entry.suffix.lower() != ".bin":
            continue
        try:
            size_mb = max(1, round(entry.stat().st_size / (1024 * 1024)))
        except OSError:
            size_mb = 0
        records.append({
            "id": entry.name,
            "display_name": entry.name,
            "path": str(entry),
            "size_mb": size_mb,
            "has_coreml": _has_matching_coreml(entry),
        })
    return records


def _perf_core_count() -> int:
    try:
        out = subprocess.check_output(["sysctl", "-n", "hw.perflevel0.logicalcpu"], text=True, timeout=2).strip()
        val = int(out)
        if val > 0:
            return max(2, min(12, val))
    except Exception:
        pass
    return max(2, min(8, (os.cpu_count() or 8) // 2))


def _is_16k_mono_pcm_wav(path: Path) -> bool:
    if path.suffix.lower() != ".wav" or not path.is_file():
        return False
    try:
        with path.open("rb") as f:
            hdr = f.read(44)
        if len(hdr) < 44 or hdr[0:4] != b"RIFF" or hdr[8:12] != b"WAVE":
            return False
        # Verify canonical PCM header at offset 12..36
        if hdr[12:16] == b"fmt ":
            audio_fmt, channels, sample_rate, _, _, bits = struct.unpack("<HHIIHH", hdr[20:36])
            return audio_fmt == 1 and channels == 1 and sample_rate == 16000 and bits == 16
    except OSError:
        pass
    return False


def _safe_subtitle_stem(out_dir: Path, stem: str, reserved_suffix_bytes: int = 24, max_filename_bytes: int = 240) -> str:
    """Truncate stem safely under APFS NAME_MAX while preserving suffix headroom (e.g. _bilingual.srt)."""
    raw_bytes = len(stem.encode("utf-8"))
    budget = max(16, max_filename_bytes - reserved_suffix_bytes)
    if raw_bytes <= budget:
        return stem
    digest = hashlib.sha1(stem.encode("utf-8", errors="ignore")).hexdigest()[:6]
    trunc_budget = max(12, budget - 7)
    truncated = stem.encode("utf-8")[:trunc_budget].decode("utf-8", errors="ignore").rstrip(" ._-")
    if not truncated:
        truncated = "subtitle"
    return f"{truncated}_{digest}"


def sanitize_subtitle_formats(formats: List[str]) -> List[str]:
    cleaned = [f.strip().lower() for f in formats if f.strip()]
    valid = [f for f in cleaned if f in SUPPORTED_SUBTITLE_FORMATS]
    return valid or ["srt"]


def format_ffmpeg_error(stderr: str, returncode: int) -> str:
    """Strip noisy memory addresses and map common FFmpeg failures to clear Chinese copy."""
    cleaned = re.sub(r"\[[^\]]*@\s*0x[0-9a-fA-F]+\]\s*", "", (stderr or "")).strip()
    lower = cleaned.lower()
    if any(k in lower for k in ("moov atom not found", "invalid data found when processing input", "error opening input")):
        return "无法读取音视频轨：文件可能已损坏或并非有效媒体文件"
    if "does not contain any stream" in lower or "matches no streams" in lower:
        return "该文件不包含音频轨，无法生成字幕"
    if "no such file or directory" in lower:
        return "找不到原文件，可能已被移动或删除"
    if "permission denied" in lower:
        return "没有读取该文件的权限"
    if cleaned:
        first_line = next((ln.strip() for ln in cleaned.splitlines() if ln.strip()), cleaned)
        return first_line[:220]
    return f"ffmpeg 提取音轨失败 (code {returncode})"


def run_subtitle_single_file(
    media_path: Path,
    out_dir: Path,
    transcribe_dir: Path = DEFAULT_TRANSCRIBE_DIR,
    model_name: str = DEFAULT_WHISPER_MODEL,
    language: str = "zh",
    formats: Optional[List[str]] = None,
    prompt: Optional[str] = None,
    cpu_only: bool = False,
    progress_cb: Optional[Callable[[int, str], None]] = None,
    cancel_check: Optional[Callable[[], bool]] = None,
) -> Optional[dict]:
    """Extract 16kHz mono PCM audio via ffmpeg and run whisper-cli to emit subtitles."""
    t0 = time.perf_counter()
    fmt_list = sanitize_subtitle_formats(formats or ["srt"])
    whisper_bin = find_whisper_cli(transcribe_dir)
    model_path = transcribe_dir / "models" / model_name
    ffmpeg_bin = find_ffmpeg("ffmpeg")

    if not whisper_bin:
        raise FileNotFoundError(f"未找到 whisper-cli，请先安装 whisper-cpp 或在 {transcribe_dir} 配置")
    if not model_path.is_file():
        raise FileNotFoundError(f"未找到 Whisper 模型: {model_path}")
    if not ffmpeg_bin:
        raise FileNotFoundError("未找到 ffmpeg，请先通过 Homebrew 安装 (brew install ffmpeg)")
    if not media_path.is_file():
        raise FileNotFoundError(f"未找到媒体文件: {media_path}")

    out_dir.mkdir(parents=True, exist_ok=True)
    safe_stem = _safe_subtitle_stem(out_dir, media_path.stem)
    out_prefix = out_dir / safe_stem
    want_ass = "ass" in fmt_list
    want_srt = "srt" in fmt_list
    eff_prompt = (prompt or "").strip()
    lang = (language or "zh").strip() or "zh"

    def _cancelled() -> bool:
        return bool(cancel_check and cancel_check())

    def _report(pct: int, stage: str) -> None:
        if progress_cb:
            progress_cb(max(0, min(100, pct)), stage)

    if _cancelled():
        return None

    with tempfile.TemporaryDirectory(prefix="localocr_sub_") as tmp_dir:
        tmp_wav = Path(tmp_dir) / "audio_16k.wav"
        wav_input_path: Path
        if _is_16k_mono_pcm_wav(media_path):
            wav_input_path = media_path
            _report(10, "直通 16kHz WAV")
        else:
            _report(2, "提取音轨")
            ff_cmd = [
                ffmpeg_bin,
                "-y",
                "-threads", "0",
                "-i", str(media_path),
                "-map", "0:a:0?",
                "-vn",
                "-ar", "16000",
                "-ac", "1",
                "-c:a", "pcm_s16le",
                str(tmp_wav),
                "-loglevel", "error",
            ]
            ff_proc = subprocess.Popen(ff_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                while ff_proc.poll() is None:
                    if _cancelled():
                        ff_proc.terminate()
                        ff_proc.wait(timeout=5)
                        return None
                    time.sleep(0.12)
                ff_rc = ff_proc.returncode
                if ff_rc != 0:
                    err_txt = (ff_proc.stderr.read() if ff_proc.stderr else "").strip()
                    raise RuntimeError(format_ffmpeg_error(err_txt, ff_rc))
            finally:
                if ff_proc.poll() is None:
                    ff_proc.terminate()
            wav_input_path = tmp_wav

        if _cancelled():
            return None

        _report(10, "语音识别生成字幕")
        threads = str(_perf_core_count())
        w_cmd = [
            str(whisper_bin),
            "-m", str(model_path),
            "-l", lang,
            "-t", threads,
            "-pp",
            "-of", str(out_prefix),
        ]
        if cpu_only:
            w_cmd.append("-ng")
        if want_srt or want_ass:
            w_cmd.append("-osrt")
        if "vtt" in fmt_list:
            w_cmd.append("-ovtt")
        if "txt" in fmt_list:
            w_cmd.append("-otxt")
        if eff_prompt:
            w_cmd.extend(["--prompt", eff_prompt])
        w_cmd.extend(_vad_args(Path(whisper_bin), Path(model_path)))
        w_cmd.append(str(wav_input_path))

        w_proc = subprocess.Popen(
            w_cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        stderr_lines: list[str] = []
        try:
            assert w_proc.stderr is not None
            for raw_line in w_proc.stderr:
                if _cancelled():
                    w_proc.terminate()
                    w_proc.wait(timeout=5)
                    return None
                line = raw_line.strip()
                if line:
                    stderr_lines.append(line)
                    if len(stderr_lines) > 30:
                        stderr_lines.pop(0)
                match = _PROGRESS_RE.search(line)
                if match:
                    raw_pct = max(0, min(100, int(match.group(1))))
                    mapped = 10 + int(round(raw_pct * 0.88))
                    _report(mapped, f"语音识别生成字幕 ({raw_pct}%)")

            w_rc = w_proc.wait(timeout=30)
            if _cancelled():
                return None
            if w_rc != 0:
                tail = " | ".join(stderr_lines[-4:])
                raise RuntimeError(tail or f"whisper-cli 退出异常 (code {w_rc})")
        finally:
            if w_proc.poll() is None:
                w_proc.terminate()

    _report(99, "整理字幕文件")
    outputs: list[Path] = []
    srt_candidate = out_dir / f"{safe_stem}.srt"

    if want_ass and srt_candidate.is_file():
        from translator import export_ass_file, parse_subtitle_cues

        cues = parse_subtitle_cues(srt_candidate)
        if cues:
            ass_out = out_dir / f"{safe_stem}.ass"
            export_ass_file(cues, None, ass_out, mode="none")
            outputs.append(ass_out)

    for ext in fmt_list:
        if ext == "ass":
            continue
        candidate = out_dir / f"{safe_stem}.{ext}"
        if candidate.is_file():
            outputs.append(candidate)

    # Keep temporary .srt accessible under key if ass-only, else clean up only after caller uses it
    if not want_srt and srt_candidate.is_file():
        # Retain internal_srt_path for downstream translation pipeline if needed
        internal_srt = srt_candidate
    else:
        internal_srt = srt_candidate if srt_candidate.is_file() else None

    if not outputs:
        raise RuntimeError("whisper-cli 未生成任何字幕文件，请确认视频包含有效音轨")

    preview_text = ""
    preview_src = next((p for p in outputs if p.suffix.lower() == ".srt"), outputs[0])
    try:
        raw_preview = preview_src.read_text(encoding="utf-8", errors="replace")
        preview_text = raw_preview[:12000]
        if len(raw_preview) > 12000:
            preview_text += "\n\n…（内容较长，请下载完整字幕查看）"
    except Exception:
        pass

    return {
        "outputs": outputs,
        "internal_srt": internal_srt,
        "elapsed_sec": round(time.perf_counter() - t0, 2),
        "preview_text": preview_text,
    }
