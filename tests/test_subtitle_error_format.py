import unittest

import subtitle_worker


class SubtitleErrorFormatTests(unittest.TestCase):
    def test_strips_pointers_and_maps_common_errors(self) -> None:
        raw = "[in#0 @ 0x7c4f014000] moov atom not found\nError opening input files: Invalid data found"
        msg = subtitle_worker.format_ffmpeg_error(raw, 1)
        self.assertNotIn("0x", msg)
        self.assertIn("无法读取音视频轨", msg)

        no_audio = "Stream map '0:a:0' matches no streams."
        self.assertIn("不包含音频轨", subtitle_worker.format_ffmpeg_error(no_audio, 1))

        missing = "fake.mp4: No such file or directory"
        self.assertIn("找不到原文件", subtitle_worker.format_ffmpeg_error(missing, 1))

        self.assertIn("code 2", subtitle_worker.format_ffmpeg_error("", 2))


if __name__ == "__main__":
    unittest.main()
