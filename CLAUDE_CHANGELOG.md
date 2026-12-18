# Claude 改动交接日志（LocalOCR）

> 本文件记录 Claude 对 LocalOCR 仓库做出的**每一处改动**，每次会话结束后实时更新，用于与 Antigravity 交接。
> 约定：倒序记录（最新在上）；每条包含日期、动机、改动文件、具体改动、验证方式、遗留事项。
> 仓库位置：`~/OCR`（GitHub `wenkaijie27-rgb/LocalOCR`，分支 `main`）。

---

## 2026-12-18 · 会话 2：M 芯片性能 & 小模型定制化调研（未修改任何代码）

**本次改动**：无源码改动。新增调研报告 `docs/research/2026-12-18_M芯片性能与模型定制调研.md`。

### 要点
- 性能 P0：漫画逐气泡 `subprocess` 调 `bin/vision-ocr`（`comic_translator.py::_ocr_single_crop`）应改批量；ONNX CoreML EP 未设 `ModelCacheDirectory`/静态形状（每次加载重编译）；`_engine_lock` 让交互截图排在批处理后（改优先队列）；whisper 未启用 `--vad`；Python 依赖未锁版本（M5 Neural Accelerators 需 macOS 26.2+ 与新版 MLX）。
- 性能 P1：翻译前缀 KV 复用（`make_prompt_cache`）、按机型设 `set_wired_limit`/cache limit 与常驻模型预算、Vision fast→accurate 两段、后端预热、whisper `-fa`/ANEForge。P2：Hy-MT2 1.8B 作 7B 的 draft 投机解码、检测器转原生 Core ML、长期迁 mlx-swift。
- 定制化：建议合并 `TermPackManager`（字幕）与 `GlossaryManager`（翻译）为统一「领域词库」；Vision 加 `customWords`（目前完全未用）+ 形近字纠错；VLM 按模型决定是否注入提示（PaddleOCR-VL 不注入）+ Vision/VLM 双引擎比对；翻译改为「按段检索命中术语 + Hy-MT 官方术语干预模板」，替换现在截断到 1200/400 字符的整表注入，并加术语遵从检查/占位符保护；漫画「作品档案」；版面/LaMa 做场景预设；长期 LoRA 适配器。

### 遗留
- 以上均为建议，未实施；`RecognizeDocumentsRequest` 是否支持 `customWords`、Vision 词表上限需在 Mac 上验证。
- 调研基于 v1.4.0 源码；同期另一线程在做安全修复，相关文件可能已变动。

---

## 2026-12-18 · 会话 1：项目熟悉与代码审阅（未修改任何代码）

**基线**：`main` @ `ec8f5ad`（v1.4.0，2026-12-14），工作区干净。

**本次改动**：仅新增本文件 `CLAUDE_CHANGELOG.md`，未改动任何源码。

### 项目现状速记
- 规模：Swift 约 37k 行（`LocalOCRCore` 共享库 + `LocalOCR` 满血版 + `LocalOCRLite` Intel 版）、`swift/` 辅助 CLI 约 3.2k 行、Python 后端约 7.2k 行（`ocr_server.py` FastAPI、`ocr_mlx.py`、`translator.py`、`comic_translator.py`、`pdf_translator.py`、`subtitle_worker.py`）、`web_ui.html`。
- 架构：SwiftUI 菜单栏 App → Vision 秒出 → `OCRRouter` 判断是否升级到 MLX VLM（本机 127.0.0.1:8765 的 Python 后端）→ 剪贴板/HUD。批量、字幕（whisper.cpp）、漫画/PDF 翻译、局域网网页服务都经 Python 后端。
- `TRANSLATION_UPGRADE_PLAN.md` 进度：M1（字幕三段式/BYOK/人设/术语库/TM）已完成；M2（漫画 2.0：检测/LaMa/CBZ/SFX 策略）大体完成；**M3（BabelDOC 学术 PDF、EPUB）未开始**；**M4（原图嵌字预览、气泡微调侧栏）未开始**。v1.3/v1.4 额外加入了会议录音、取色器、滚动长截图、自动更新、设置备份、外观工作室、Whisper 术语包等计划外功能。
- 测试：Swift 约 63 个测试用例；Python 后端无测试。

### 审阅发现（待处理，按优先级）
| 级别 | 问题 | 位置 |
| --- | --- | --- |
| P0 安全 | 局域网服务是原样 TCP 转发、无鉴权，局域网内任何设备都能调用全部后端接口：`/config` 可改 BYOK Base URL 把用户 API Key 引到外部、可改保存目录；`/api/batch_local`、`/ocr_local`、`/api/translate_srt` 接受 Mac 本机任意路径，可读出本机文件内容 | `LANProxyServer.swift` `bridgeConnection`；`ocr_server.py` |
| P0 安全 | 自动更新只校验 Bundle ID，不校验哈希/签名，随后去隔离并用本机受信证书重签（默认可静默自动下载） | `AppUpdateManager.swift` `downloadAndPrepareUpdate` |
| P1 Bug | 字幕环境一键安装用「管理员权限」跑 Homebrew 安装脚本和 `brew install`，Homebrew 拒绝以 root 运行，该路径大概率必失败 | `EnvironmentSetupManager.swift` 约 582 行 `runAdminShellScript` |
| P1 Bug | `/api/proofread_subtitles` 路由重复定义两次（第二个永远不生效） | `ocr_server.py` 1265 / 1759 行 |
| P2 文档 | README 仍写 v1.2.0，代码已是 v1.4.0 | `README.md` |
| P2 可维护性 | `SettingsView.swift` 3769 行、`ModelCatalog.swift` 1661 行；约 1300 处内联 `t("中","en")` 双语字符串；Python 后端大量全局可变状态 | 多处 |
| P2 质量 | Python 依赖只写下限无锁定版本；Python 后端零测试；多处同步 `waitUntilExit()` | `requirements.txt` 等 |

### 遗留 / 下一步建议
1. 先修 P0：LAN 网关加路径白名单 + 访问口令；更新包加 SHA-256 校验。
2. 修 P1 两个 bug。
3. 跑一次 `swift test` 建立测试基线（需在 Mac 上执行）。
