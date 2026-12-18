# Claude 改动交接日志（LocalOCR）

> 本文件记录 Claude 对 LocalOCR 仓库做出的**每一处改动**，每次会话结束后实时更新，用于与 Antigravity 交接。
> 约定：倒序记录（最新在上）；每条包含日期、动机、改动文件、具体改动、验证方式、遗留事项。
> 仓库位置：`~/OCR`（GitHub `wenkaijie27-rgb/LocalOCR`，分支 `main`）。

---

## 2026-12-18 · 会话 4：M 芯片性能优化落地（分支 `perf-m-chip` @ `2955a4c`，基于 `security-hardening` @ `0f747dd`）

**动机**：落实调研报告中的 P0/P1 性能项；同时评估 Core AI、设计全 App 领域词库树。

### 分支
- `security-hardening`（`0f747dd`）：把此前未提交的安全修复（LAN 令牌、更新包 SHA-256、非 root Homebrew、删重复路由）+ 本日志 + docs/research 一起提交。
- `perf-m-chip`（`2955a4c`）：本次性能改动。两个分支都只在本地，未推送，`main` 未动。

### 改动
| 文件 | 改动 |
|---|---|
| `comic_translator.py` | 新增 `_ocr_crops_batch`：一页所有未覆盖气泡一次调用 `bin/vision-ocr`（原来每个气泡一个子进程），批量中途失败时剩余裁剪回退逐个识别；保持原有「先接受者抑制后续重叠框」的顺序语义。CoreML EP 新增 `ModelCacheDirectory`（`~/Library/Caches/LocalOCR/coreml_ep/<stem>-<size>-<mtime>`，模型更新自动换目录）+ `SpecializationStrategy=FastPrediction`，旧版 ORT 拒绝新选项时逐级回退。 |
| `ocr_server.py` | `_engine_lock` 改为 `_PriorityEngineLock`：交互请求（`with _engine_lock`）优先，批处理页（`_run_mlx_single_image` 用 `.background()`）在有交互请求等待时让出，截图最多等一页。 |
| `translator.py` | 新增 `_mlx_generate_cached`：复用相邻提示的最长公共前缀 KV（`make_prompt_cache` + `trim_prompt_cache`），所有 MLX 翻译调用改走它；`LOCALOCR_PREFIX_CACHE=0` 可关闭；异常自动回退普通 `generate`。`proofread_subtitle_lines` 的 MLX 调用原来没加 `_mt_lock`，已补上。**修复 v1.4.0 起的 bug**：`BASE_DIR` 未定义导致本地 MLX 翻译走本地模型解析时 NameError。 |
| `ocr_mlx.py` | MLX buffer cache 默认值按统一内存分档（≤8G 512MB / ≤16G 1GB / ≤32G 2GB / 更大 4GB），原来固定 1536MB；环境变量 `LOCALOCR_MLX_CACHE_MB` 仍优先。 |
| `Subtitle/WhisperVADSupport.swift`（新）+ `SubtitleManager.swift` | whisper-cli 支持 `--vad` 时自动加 `--vad --vad-model`；Silero VAD 模型（`ggml-silero-v6.2.0.bin`，约 1MB）缺失时从 huggingface ggml-org/whisper-vad 下载一次到 Whisper 模型目录，失败则静默不用。 |
| `subtitle_worker.py` | 网页端字幕同样加 VAD 参数（只用已存在的模型，不下载）。 |
| `requirements.lock`（新）+ `EnvironmentSetupManager.swift` + `build.sh` | 锁定已验证版本；环境安装 `pip install -r requirements.txt -c requirements.lock`（含清华镜像重试）；打包时带上 lock 文件。 |
| `tests/test_perf_helpers.py`（新） | 优先锁、批量裁剪 OCR（含回退）、CoreML 缓存目录、VAD 参数共 5 个测试。 |

### 验证（M2 16GB / macOS 27.3）
- `swift build` 通过；`swift test` 69/69 通过；Python unittest 13/13 通过；5 个后端模块 import 正常。
- 前缀 KV 复用实测：Hy-MT2-1.8B-4bit，8 句中文字幕译英文（带术语表）批量翻译 4.0 s → 2.0 s，译文逐字相同。
- whisper.cpp 当前版本支持 VAD（默认关）且 flash-attn 默认开启，故未另加 `-fa`。

### 同期文档（Claude 项目文件夹 `OCR/research/`，尚未放进仓库）
- `2026-12-18_Core_AI可行性评估.md`：Core AI 需 macOS 27 + Xcode 27；官方目录无 App 主力模型；建议 macOS 27 双轨试点（Whisper、漫画检测器）。基线：MLX Qwen3-1.7B-4bit 预填充 603 tok/s、生成 61.8 tok/s；whisper.cpp turbo 实时率 0.20。Core AI 数据因缺完整 Xcode 未测，测试目录 `~/coreai-bench`。
- `2026-12-18_领域词库树与双层架构2.0设计稿.md`：统一 DomainLexicon、分栏词库树 + 每模型前置预算、动态检索/滚动提示、候选+门控后置引擎、纠错反馈闭环。

### 遗留
- 未做：Vision fast→accurate 两段式、后端预热、P2 项；领域词库与词库树尚未实现（只有设计稿）。
- 发版前注意：VAD 首次使用会联网下载约 1MB 模型；`requirements.lock` 换机器后应重新验证。

---

## 2026-12-18 · 会话 3：修复 2 个 P0 安全问题 + 2 个 P1 Bug

**基线**：`main` @ `ec8f5ad`。改动全部在工作区，**未 commit / 未 push**。
**测试状态**：见本节末尾「验证」。

### 1. P0 · 局域网网页服务接口隔离（防止局域网设备窃取 API Key / 读取本机文件）
**问题**：`LANProxyServer` 把局域网连接原样 TCP 转发到 `127.0.0.1:8765`，后端无法区分「本机 App」和「同一 Wi-Fi 的其它设备」。局域网设备可以：调用 `/config` 改 BYOK Base URL（下次翻译即把用户 API Key 发往外部）；调用 `/api/translate` 传 `api_base_url` 直接让后端带着已存 Key 请求外部地址；调用 `/api/batch_local`、`/ocr_local`、`/api/translate_srt` 读取本机任意路径文件；通过 `save_dir` 往任意目录写文件；访问 `/docs`、`/unload` 等。
**方案**：本机 App 与后端共享一个随机令牌（请求头 `X-LocalOCR-Token`）。不带令牌的请求视为局域网访客，**默认拒绝**，只放行网页 UI 实际用到的接口白名单。
**改动文件**：
- 新增 `LocalOCR/Sources/LocalOCRCore/Network/BackendAuth.swift`：生成 32 字节随机令牌（`SecRandomCopyBytes`，64 位 hex），持久化到 `~/Library/Application Support/LocalOCR/backend_token`（权限 0600），提供 `BackendAuth.authorize(&req)` / `authorizedRequest(url:)`。
- `MLXServerManager.swift`：启动后端时注入环境变量 `LOCALOCR_BACKEND_TOKEN`；`/api/runtime/compute_device`、`/unload`、`/health` 请求带令牌。
- 以下所有调用本机后端的请求都加了 `BackendAuth.authorize`：`TranslationService.swift`（`api/translate`、`api/translate_srt`）、`LANProxyServer.swift`（`config`）、`BatchOCRManager.swift`（`api/batch/{id}/cancel`、`api/batch_local`、轮询改为 `data(for: BackendAuth.authorizedRequest(url:))`）、`SubtitleTermProcessor.swift`（`api/proofread_subtitles`）、`MLXOCRClient.swift`（`ocr_local`、`ocr`）、`SettingsView.swift`（翻译缓存 stats / clear）。
- `ocr_server.py`：
  - 新增 `import hmac`，fastapi 导入 `Request`、`JSONResponse`。
  - 在 `app = FastAPI(...)` 之后新增「Backend access guard」段：`_load_backend_token()`（先读环境变量，再读上面的令牌文件；都没有则保持旧的全开放行为，方便手动 `serve.sh` 调试）、`_LAN_PUBLIC_ROUTES` 白名单（`GET /`、`/health`、`/models`、`/api/subtitles/models`、`POST /api/batch`、`/api/batch/{32hex}[/cancel|/download]`、`POST /api/subtitles/upload`、`/api/subtitles/{32hex}[/cancel|/download]`、`POST /api/translate`）、`is_trusted_request()`（`hmac.compare_digest` 比对）、`@app.middleware("http") _backend_access_guard`：非白名单返回 403；访客带 `save_dir` 参数返回 403。
  - `/api/translate` 增加 `request: Request` 参数：访客请求强制清空 `api_base_url` / `api_key` / `api_model`，只能使用用户自己配置的引擎。
- 新增 `tests/test_lan_guard.py`（Python unittest + FastAPI TestClient）。
**注意 / 遗留**：已在运行的旧后端进程不会自动带上令牌，重启 App 或 MLX 空闲释放后才生效。局域网访客仍可正常使用网页 OCR / 字幕 / 翻译（这是功能本身）；如需进一步限制，可在网页 UI 增加访问口令（未做）。

### 2. P0 · 自动更新包完整性校验
**问题**：`AppUpdateManager` 下载更新 zip 后只校验 Bundle ID，就去掉隔离属性并用本机受信证书重签，且可设置为静默自动下载。
**改动文件**：
- `AppUpdateManager.swift`：`import CryptoKit`；`GitHubReleaseAssetPayload` 新增可选 `digest`（GitHub API 返回的 `sha256:...`）；`AppReleaseInfo` 新增 `assetSHA256`、`checksumURL`；`parseLatestRelease` 读取 digest 及同名 `.sha256` 附件；网页重定向兜底路径使用 `<asset>.sha256` URL；新增 `normalizedSHA256(fromDigest:)`、`parseSHA256Sidecar(_:)`、`sha256Hex(ofFileAt:)`（1 MB 分块流式）、`resolveExpectedSHA256(for:)`。
- `downloadAndPrepareUpdate`：下载后**必须**拿到期望 SHA-256 且与实际一致，否则拒绝安装（错误码 6/7）；解压后再校验包内 `CFBundleShortVersionString` 与 Release tag 一致（错误码 8）。
- `LocalOCR/build.sh`：`--release-dir` 时为 `.zip`、`.dmg` 生成 `.sha256` 附件。**发布新版本时请把 `.sha256` 一起上传到 GitHub Release**（GitHub 自带 digest 时可不传，但建议都传）。
**遗留**：这能防传输损坏与 CDN/中间人篡改，防不了 GitHub 账号被盗。更强的方案是 Ed25519 签名（类似 Sparkle），需要另外管理私钥，未做。

### 3. P1 · 字幕环境一键安装不再以 root 运行 Homebrew
**问题**：`EnvironmentSetupManager.setupSubtitleEngineAndModel` 在没装 Homebrew 时用 `do shell script … with administrator privileges` 运行 `NONINTERACTIVE=1` 官方安装脚本和 `brew install`。Homebrew 拒绝以 root 运行，这条路径基本必失败。
**改动**：改为生成 `LocalOCR-Install-Homebrew-xxxx.command`（0700）并用「终端」打开，以当前用户身份运行官方安装器（由安装器自己询问密码），随后 `brew shellenv` + `brew install whisper-cpp ffmpeg`；App 内提示用户完成后回来重新点击配置。新增 `makeHomebrewInstallCommandScript()`、`openHomebrewInstallerInTerminal()`。已装 Homebrew 的路径不变。

### 4. P1 · 删除重复路由
`ocr_server.py` 末尾第二份 `ProofreadSubtitlesRequest` + `/api/proofread_subtitles` 定义删除（与前面那份逐字相同，FastAPI 只会用第一份）。

### 新增测试
- `LocalOCR/Tests/LocalOCRTests/SecurityHardeningTests.swift`：令牌生成/持久化/0600 权限、请求头注入、digest/sidecar 解析、文件 SHA-256、Release 解析携带校验值、Homebrew 脚本不含 root/NONINTERACTIVE。
- `tests/test_lan_guard.py`：访客访问敏感接口 403、错误令牌 403、网页 UI 接口可用、访客不能指定 `save_dir`、访客无法把 BYOK Key 引到外部、带令牌可访问、重复路由只剩一个。运行：`.venv/bin/python -m unittest discover -s tests -v`。

### 验证
在 MIG 的 Mac 上执行（2026-12-18）：
- `swift build --package-path LocalOCR`：通过（LocalOCR / LocalOCRLite / LocalOCRCore，49s，无错误；只有原有的 `asset.duration`、`usesCPUOnly` 弃用警告）。
- `swift test`（README 中的命令）：69 个测试中 68 个通过。新增的 7 个安全测试全部通过。唯一失败的是原有的 `VisionPipelineSmokeTests`「Simple bilingual PNG routes to Vision in < 2s」，实测耗时 22592ms 超过 2000ms 阈值；单独运行（`--filter Smoke`）0.387s 通过，属于并行跑测试时 Vision 冷启动导致的计时不稳定，与本次改动无关。建议后续把该阈值改为只在单独运行时检查，或先预热 Vision。
- `.venv/bin/python -m unittest discover -s tests -v`：8/8 通过。

---

## 2026-12-18 · 会话 2：M 芯片性能 & 小模型定制化调研（未修改任何代码）

**本次改动**：无源码改动。新增调研报告 `research/2026-12-18_M芯片性能与模型定制调研.md`（项目文件夹，建议复制到 `~/OCR/docs/`）。

### 要点
- 性能 P0：漫画逐气泡 `subprocess` 调 `bin/vision-ocr`（`comic_translator.py::_ocr_single_crop`）应改批量；ONNX CoreML EP 未设 `ModelCacheDirectory`/静态形状（每次加载重编译）；`_engine_lock` 让交互截图排在批处理后（改优先队列）；whisper 未启用 `--vad`；Python 依赖未锁版本（M5 Neural Accelerators 需 macOS 26.2+ 与新版 MLX）。
- 性能 P1：翻译前缀 KV 复用（`make_prompt_cache`）、按机型设 `set_wired_limit`/cache limit 与常驻模型预算、Vision fast→accurate 两段、后端预热、whisper `-fa`/ANEForge。P2：Hy-MT2 1.8B 作 7B 的 draft 投机解码、检测器转原生 Core ML、长期迁 mlx-swift。
- 定制化：建议合并 `TermPackManager`（字幕）与 `GlossaryManager`（翻译）为统一「领域词库」；Vision 加 `customWords`（目前完全未用）+ 形近字纠错；VLM 按模型决定是否注入提示（PaddleOCR-VL 不注入）+ Vision/VLM 双引擎比对；翻译改为「按段检索命中术语 + Hy-MT 官方术语干预模板」，替换现在截断到 1200/400 字符的整表注入，并加术语遵从检查/占位符保护；漫画「作品档案」；版面/LaMa 做场景预设；长期 LoRA 适配器。

### 遗留
- 以上均为建议，未实施；`RecognizeDocumentsRequest` 是否支持 `customWords`、Vision 词表上限需在 Mac 上验证。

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
