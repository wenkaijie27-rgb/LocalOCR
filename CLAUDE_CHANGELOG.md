# Claude 改动交接日志（LocalOCR）

> 本文件记录 Claude 对 LocalOCR 仓库做出的**每一处改动**，每次会话结束后实时更新，用于与 Antigravity 交接。
> 约定：倒序记录（最新在上）；每条包含日期、动机、改动文件、具体改动、验证方式、遗留事项。
> 仓库位置：`~/OCR`（GitHub `wenkaijie27-rgb/Picktype`，原 `LocalOCR`，分支 `main`）。

---

## 2026-12-26 · `v2.2.0`（build 25）：可交互实时流水线、SSE 实时进度流、统一物理动效与全链路性能优化（`main`）

**动机**：围绕「让用户看懂每个工作台背后的多模块协作、提升动画流畅度与运行期性能」完成 4 阶段重构并发布双架构 `v2.2.0`。

### 发布内容
- **阶段 1 · 统一动效与性能优化（`52de225`）**：
  - `DesignSystem.swift` 新增 `DS.Motion` 物理动效标尺与 `.numericMetricText()` 滚轮数字过渡；`OptionButtons` 增加按压弹性反馈并尊重系统减弱动态效果。
  - `ParallaxSurface.swift` 改为追踪单一 `activeView` 并接入 120Hz 节流，消除鼠标移动全量视图遍历。
  - `AppSettings.swift` 对高频连续滑块/尺寸写入引入 150ms 防抖写盘（退出与备份导出前强制 `flushPendingWrites()`）。
  - 四大队列（批量 OCR、字幕、音视频转换、文档转换）新增 `addInputsAsync` 后台目录扫描（含 `.rtfd` 文件包后台 `probeFile`）。
  - 主窗与设置侧栏引入 `matchedGeometryEffect` 滑动选中药丸并拆出隔离徽标子视图，减少高频重绘。
- **阶段 2 · 共享交互式流水线核心组件（`03aaeb9`）**：
  - 新增 `PipelineModels.swift`、`PipelineTelemetry.swift`、`PipelineBlueprintFactory.swift` 与 `InteractivePipelineView.swift`（Full & Lite 共享）。
  - 120Hz `Canvas` + `TimelineView`（空闲自动暂停，0% CPU/GPU），渲染直线传送带与连续旁路弧线；支持折叠/展开、输入端拖放直跑、悬停科普卡、点击就地配置、向下拖出跳过、必选锁抖动提示与虚线 `+` 恢复。
- **阶段 3 · SSE 实时事件流 & 全 6 工作台接入（`6078497`）**：
  - `ocr_server.py` 新增 `infer_batch_stage_id`、`seq`/`stage_id` 与 `GET /api/batch/{job_id}/events`（SSE）；`BatchOCRManager` 优先消费 `URLSession.bytes` SSE 流并无缝回退 400ms 轮询。
  - 全链路接入 `PipelineTelemetryStore` 与 `InteractivePipelineView`：视频字幕（8 工位）、批量 OCR & 漫画（8 工位）、音视频转换（4 工位，Full & Lite）、文档转换（4 工位，Full & Lite）、截屏识别（Full 4 工位 / Lite 3 工位）、领域词库六层管道（6 工位）。
- **阶段 4 · 升版与双架构制品**：`Info.plist`、`Info-Lite.plist`、`build.sh`、`README.md` 与 `PicktypeBrandTests.swift` 统一更新至 `2.2.0`（build `25`），发布 `arm64` 完整版与 `x86_64` Lite 版 `.dmg` / `.zip` / `.sha256`。

---

## 2026-12-26 · `v2.1.1`（build 24）：QA 实测 7 项修复正式发版（`main`）

**动机**：将 `v2.1.0` 实测 QA 修复（`33a0299`）统一升版为 `2.1.1`（build `24`），完成全量验证与双架构 `.dmg` / `.zip` / `.sha256` 发布。

### 发布内容
- **版本元数据**：`Info.plist`、`Info-Lite.plist`、`build.sh`、`README.md` 与 `PicktypeBrandTests.swift` 统一更新至 `2.1.1`（build `24`）。
- **双架构制品**：`Picktype-AppleSilicon-v2.1.1-arm64.{dmg,zip}` + `.sha256` 与 `Picktype-Lite-v2.1.1-Intel-macOS26.{dmg,zip}` + `.sha256`。

---

## 2026-12-26 · `v2.1.0` 实测 QA 修复（P1-1~3 & P2-1~4）（`main`）

**动机**：针对 `v2.1.0` 桌面实测报告提出的全部 7 项问题（3 个 P1、4 个 P2）进行集中修复并补齐回归测试。

### 改动
- **P1-1 批量 OCR 单文件状态卡在「等待中」**：`BatchOCRManager.swift` 新增 `matchingItemIndex(forSourcePath:in:)`，兼容 `/tmp` 与 `/private/tmp` 软链接解析差异与唯一文件名兜底匹配，实时同步每行任务状态。
- **P1-2 字幕/批量 `0/N` 全部失败仍显示绿色完成**：`SubtitleWindowView.swift` 与 `BatchOCRWindowView.swift` 底部汇总栏拆分为三态（`0/N` 红色失败且隐藏「保存至」 / 部分完成橙色提示 / 全部完成绿色）；`SubtitleManager.swift` 仅在 `doneCount > 0` 时播放完成提示音。
- **P1-3 主窗选择单张图片弹重复批量窗**：`OCRCoordinator.swift` 新增 `isSingleImageFile(_:)`；`AppLifecycle.handleDroppedURLs(_:preferMainWindowTab:)` 在主窗拖入/选入单图时直接在本页运行识别并展示结果，批量/字幕/文档则优先切至主窗口对应侧栏页。
- **P2-1 FFmpeg 原始内存地址报错**：`subtitle_worker.py` 新增 `format_ffmpeg_error`、`SubtitleManager.swift` 新增 `friendlyFFmpegError(_:lang:)`，剥离 `[... @ 0x...]` 指针并映射常见媒体/音轨/权限错误为双语可读文案，原始报错保留在 `.help(msg)` 悬停提示中。
- **P2-2 在线切换语言系统标准菜单栏同步**：`AppLifecycle.swift` 同步更新 `item.submenu?.title` 与 `mainMenu.update()`，并在 `followLanguage()` 增加主线程延迟复写以及 `NSMenu.didBeginTrackingNotification` / `didBecomeActiveNotification` 监听。
- **P2-3 `.rtfd` 文件包体积显示为 `0 KB`**：`DocumentConverterService.fileSize(at:)` 改为公开静态方法并对目录包递归累加内部文件大小；`DocumentProbeInfo.formattedSize` 对 `< 1 KB` 文件精确显示字节数。
- **P2-4 会议录制时状态栏残留 `✓ 2/2` 完成徽标**：`RecordingDotView.swift` 的 `RecordingMark` 增加状态变化回调；`StatusBarController.swift` 让会议录制优先级高于历史完成态，且完成态徽标 6 秒后自动回落为品牌图标（`0/N` 失败显示警示图标）。
- **回归测试**：新增 `QAFixV210Tests.swift` 与 `tests/test_subtitle_error_format.py`。

---

## 2026-12-26 · `v2.1.0`（build 23）：统一格式转换中心（音视频 + 文档 Layer 1–3）、冻屏/状态栏修复与 Lite 设置满血重构正式发布（`main`）

**动机**：汇总 `v2.1.0` 阶段 1–3 全部成果，完成版本号升至 `2.1.0`（build `23`）、全量验证、双架构打包与 GitHub Release 发布。

### 发布内容
- **版本元数据**：`Info.plist`、`Info-Lite.plist`、`build.sh`、`README.md` 与 `PicktypeBrandTests.swift` 统一更新至 `2.1.0`（build `23`），保持既有 Option-A Bundle ID 与平滑升级体验。
- **双架构制品**：
  - `Picktype-AppleSilicon-v2.1.0-arm64.{dmg,zip}` + `.sha256`（含 `doc_parser.py` 与完整 Layer 1–3 文档解析）
  - `Picktype-Lite-v2.1.0-Intel-macOS26.{dmg,zip}` + `.sha256`（零 Python / 零本地模型，保留音视频转码、Layer 1–2 文档互转、原生 PDFKit 抽取、BYOK 云端精修与双语转换）

---

## 2026-12-26 · `v2.1.0` 阶段 3：文档格式转换 Layer 3（模型/框架解析 + AI 排版精修 + 转换并双语翻译）（`main`）

**动机**：在阶段 2 共享文档转换核心之上补齐 Layer 3 能力：支持 PDF 文本抽取与扫描件视觉版面解析、按需安装 `MarkItDown` / `Docling`（仅 Full）、分块 AI 排版精修（Full 支持本地模型 + BYOK，Lite 仅 BYOK 云端）与转换并翻译生成单语/双语对照文档（`EPUB / DOCX / PDF / MD / HTML`）。

### 改动
- **Python 端可选框架辅助与接口**：
  - 新增 `doc_parser.py`（`probe_doc_frameworks`、`parse_document_to_markdown` 与 `--probe` / `--framework` CLI），按需延迟导入避免影响默认启动与显存。
  - `ocr_server.py` 新增仅本机受信任访问的 `GET /api/doc/frameworks` 与 `POST /api/doc/parse_local`。
  - 同步将 `doc_parser.py` 加入 `build.sh` 与 `EnvironmentSetupManager.swift` 运行时打包清单。
- **Swift 核心管线与客户端**：
  - 新增 `DocumentMarkdownPipeline.swift`（`DocumentParseFramework`、`DocumentTranslateMode`、代码块保护分块与双语对照拼装、`PDFKit` 抽取与扫描件阈值判断、OpenAI 兼容 BYOK 请求）。
  - `MLXOCRClient.swift` 新增 `skipHeadersFooters` 参数透传 `skip_headers_footers`。
  - `DocumentConverterService.swift` 扩展支持 `.pdf` / `.pptx` / `.xlsx`、向后兼容 `Codable` 反序列化、新增 `PDF 转 Markdown` 与 `双语对照 EPUB` 预设、四阶段转换管线（抽取 → AI 排版精修 → 分块翻译 → Layer 1/2 导出）以及可选框架探测与 `.venv/bin/pip` 安装（遵循中国大陆镜像开关）。
  - 全局文件拖入（`AppLifecycle.handleDroppedURLs`）显式传入 `includePDF: false`，确保拖入 PDF 仍保持原有批量 OCR 路由。
- **UI 与双端接线**：
  - `DocumentConverterWorkbenchView.swift` 新增「文档解析、排版精修与翻译」卡片，`FormatConverterWorkbenchView.swift` 透传 `isLite` / `mlxManager` / `lexiconStore` / 翻译设置跳转回调至 Full 与 Lite。
- **测试与文档**：新增 `tests/test_doc_parser.py`，扩充 `DocumentConverterTests.swift` 覆盖代码块保护、分块、双语组装、扫描件判定、旧版 JSON 兼容及 PDF 往返抽取；同步更新 `README.md` 与 `QA_COMPUTER_USE_PROMPT.md`（场景 18）。

---

## 2026-12-26 · `v2.1.0` 阶段 2：文档格式转换 Layer 1 & 2（共享核心，Full & Lite 双端可用）（`main`）

**动机**：实现 `v2.1.0` 阶段 2 的零本地模型文档格式转换中心，与阶段 1 的 FFmpeg 音视频格式转换整合进统一的「格式转换」工作台（顶部「音视频 / 文档」分段切换 + 跨标签拖放自动分流），同时在 Apple Silicon 完整版与 Intel Lite 版生效。

### 改动
- **核心引擎 `DocumentConverterService.swift`**（`LocalOCRCore`，链接 `WebKit` & `PDFKit`）：
  - 支持输入：`.md` / `.markdown` / `.txt` / `.docx` / `.doc` / `.rtf` / `.rtfd`（作为原子包入队，不拆解内部附件）/ `.html` / `.htm` / `.epub` / `.tex`。
  - 支持输出：`MD`（可选 GFM 与提取内嵌图片）、`DOCX`、`EPUB3`（标题/作者/封面图片）、`PDF`、`HTML`、`TXT`、`RTF`。
  - 确定性路由：优先 `Pandoc` 无损 AST 互转；遗留 `.doc` / `.rtfd` 经系统 `/usr/bin/textutil` 处理（需要 `.md` / `.epub` 时再接 Pandoc）；无 Pandoc 时提供纯 Swift Markdown 解析 + `textutil` 基础回退。
  - 原生 PDF 排版引擎：改用无死锁的 `WKWebView.createPDF` + `CGPDFDocument` 矢量多页分页切片（`computePageSlices` 在块边界智能分页，避免 `NSPrintOperation.run()` 死锁），支持印刷风 / 学术风 / 笔记风 CSS、A4 / Letter / 移动端纸张、字号/页边距及可选 `Typst` 引擎。
- **统一工作台 UI**：
  - 新增 `DocumentConverterWorkbenchView.swift`、`FormatConverterWorkbenchView.swift`，为 `MediaConverterWorkbenchView.swift` 增加 `showHeader` 与跨页文档拖放回调。
  - 接入 `AppLifecycle.swift`、`LocalOCRApp.swift`、`MainWindowView.swift`、`LocalOCRLiteApp.swift`、`LiteMainWindowView.swift`、双方 `QuitGuard` 与弹窗小组件文案（`PopoverWidgetID.mediaConverter`）。
- **测试与文档**：
  - 新增 `DocumentConverterTests.swift`（覆盖 `.rtfd` 收集、路由矩阵、Pandoc 参数构建、Markdown/CSS 生成、智能分页切片以及 `textutil` / `pandoc` / 多页矢量 PDF 端到端冒烟测试）。
  - 更新 `README.md` 与 `QA_COMPUTER_USE_PROMPT.md`（新增场景 18）。

---

## 2026-12-25 · `v2.1.0` 阶段 1：FFmpeg 音视频格式转换中心 + 冻屏选框/状态栏卡住修复 + Lite 设置满血重构（`main`）

**动机**：实现 `v2.1.0` 阶段 1 的 FFmpeg 音视频格式转换中心，并同步修复实测反馈的 3 个关键问题：冻屏截屏无选框、翻译完成后状态栏卡住、Lite 设置界面过于简陋与诊断无日志/术语失真；落实“除本地模型差异外，Full 与 Lite 保持一致体验与功能架构”的方向。

### 改动
- **修复 1：冻屏截屏选框不可见**（`FrozenScreenCaptureProvider.swift`）：
  - 根因：AppKit 中 `layer?.addSublayer(imageLayer)` 会盖在视图自身 `draw(_:)` 内容上方，导致暗幕、十字虚线与白色选框被全屏冻屏图遮挡。
  - 修复：拆分透明子视图 `FrozenCaptureSelectionOverlayView`（`hitTest` 返回 `nil` 透传鼠标事件）置于 `imageLayer` 上方，并在 `viewDidMoveToWindow` 立即初始化 `hoverPoint`；SCK 异常回退至系统截屏时写入诊断警告日志。
- **修复 2：状态栏卡在转圈 + `译` 与翻译超时兜底**（`TranslationService.swift`、`OCRCoordinator.swift`、`LiteState.swift`）：
  - 新增专用有界 `networkSession`（请求超时 10s、资源超时 15s）及 `withHardTimeout` 任务组超时保护（在线/离线 22s，自定义 API 45s）。
  - 双端 `translateItem` / `translateHistoryItem` 在任何完成、报错或取消分支均强制复位 `isTranslating = false` 并通知状态栏刷新。
- **修复 3：Lite 设置全面重构为完整版 2 栏侧边栏架构 + 诊断日志补全**：
  - `LiteSettingsAndOnboardingView.swift` 重构为左侧 204pt 5 栏侧边栏（通用与快捷键 / 界面与外观 / OCR 与 Vision / 翻译引擎 / 排障与日志）+ `⌘F` 双语搜索 + 右上角 `↶`/`↷`/`恢复默认…` + 完整 3 卡排障页（滚动提示词实时预览、日志导出/清理、MCP 与 `--cli`）。
  - `DiagnosticSessionStore.swift` 新增 `isLite` 感知的 `localizedTitle` / `shortTitle`（Lite 不再显示“模型/漫画”文案）。
  - Full 与 Lite 启动、截屏、Vision 识别与翻译流程均写入结构化诊断事件日志。
- **`v2.1.0` 阶段 1：FFmpeg 音视频格式转换中心（共享核心，Full & Lite 均可用）**：
  - 新增 `MediaConverterService.swift`（`ffprobe` 媒体探测、实时 `-progress pipe:1` 进度/速度/ETA 解析、硬件加速 VideoToolbox + CPU 软件编码 x264/x265/SVT-AV1、无损换壳 `-c copy`、音频提取 FLAC/M4A/MP3/Opus/WAV + EBU R128 响度归一化、两遍调色板 GIF/WebP、HDR→SDR、裁切、体积估算与自定义预设持久化）。
  - 新增 `MediaConverterWorkbenchView.swift`（无 `@State`，顶对齐工作台 + 贴底操作栏），接入主窗口「格式转换」标签页、顶部操作菜单、状态栏右键菜单、控制中心弹窗小组件（`PopoverWidgetID.mediaConverter`）与退出保护 `QuitGuard`；完整版支持勾选「转换完成后自动送入视频生成字幕」。
- **测试与规范**：新增 `MediaConverterAndCaptureTests.swift`（4 组测试），同步更新 `surface_map.json`、`README.md` 与 `QA_COMPUTER_USE_PROMPT.md`（场景 17）。

---

## 2026-12-25 · `v2.0.2`（build 22）：仓库更名 Picktype、macOS 26 Liquid Glass `Assets.car` 与 Google 翻译全面修复（`main`）

**动机**：完成 `v2.1.0` 前的阶段 0 基线修复：GitHub 仓库更名为 `Picktype`；补齐由 Xcode 26 `actool` 编译的 `Assets.car` 以激活 macOS 26 全部 6 种原生图标外观（Default / Dark / Clear Light / Clear Dark / Tinted Light / Tinted Dark）；彻底修复 Swift 与 Python 双端 Google 翻译频繁失败的问题。

### 改动
- **GitHub 仓库更名**：`wenkaijie27-rgb/LocalOCR` → `wenkaijie27-rgb/Picktype`（保留独立的 `LocalOCR-Lexicons`），同步更新 `origin`、`PicktypeBrand.swift`、`AppUpdateManager.swift`、`CuratedModelCatalog.swift`、`ModelBenchmarkCatalog.swift`、`build.sh` 与 `README.md`。
- **macOS 26 Liquid Glass 原生图标**：
  - 新增 `.github/workflows/compile-icon.yml` 在 `macos-26` runner 上使用 `xcrun actool` 编译 `Picktype.icon` 生成 `LocalOCR/Resources/Assets.car`。
  - `build.sh` 在本机无完整 Xcode 时自动嵌入预编译 `Assets.car` 并写入 `CFBundleIconName = Picktype`（Full 与 Lite 同步生效）。
  - `AppearanceManager.swift` 在检测到 `Assets.car` 时将 `NSApp.applicationIconImage` 置 `nil`，交由 macOS 26 原生接管 6 种外观。
- **Google 翻译双端彻底修复**：
  - Swift `TranslationService.swift` 改为 `POST` 表单 + 浏览器 `User-Agent`、`translate.googleapis.com`（`gtx`）↔ `clients5.google.com`（`dict-chrome-ex`）双节点容灾、指数退避重试、最大并发收敛至 2，并透出真实 HTTP 状态码与写入诊断日志。
  - Python `translator.py` 安装并声明 `httpx[socks]`（`socksio`），新增 `_detect_system_proxy()` 自动读取 macOS 系统代理（含 `socks://` → `socks5://`）与线程安全 `_get_http_client()`；同样升级为 `POST` + 浏览器 `User-Agent` + 双节点容灾 + 重试 + 并发收敛至 2。
- **测试与版本**：版本号升至 `2.0.2`（build `22`）；补齐 Swift `TranslationService` 解析/编码测试、`Assets.car` 存在性校验及 Python Google 翻译容灾与代理探测测试。

---

## 2026-12-25 · `v2.0.1`（build 21）：QA 桌面实测问题修复与体验收口（`main`）

**动机**：针对 `v2.0.0` 桌面实测反馈的 P0/P1/P2 问题进行集中修复并发布双架构 `v2.0.1` 热修复版本。

### 改动
- **P0 日志作用域与 `/api/translate` 回归测试**：
  - 确认 `translator.py` 已在 `2955a4c` 定义 `BASE_DIR = Path(__file__).resolve().parent`，日志中的 `NameError` 来自重启前的历史会话记录。
  - `DiagnosticSessionStore.swift` 新增 `extractLatestServerSession(from:)`，使 `recentErrorLines()` 仅提取最后一次 `Started server process` 之后的报错，避免历史错误干扰诊断与 AI 提示词。
  - `tests/test_runtime_config.py` 新增 `test_translator_base_dir_and_api_translate_smoke` 回归测试。
- **P1 AI 修复提案契约统一与弹窗体验**：
  - `PicktypeFixPatchCodec.swift` 暴露 `allowedSettingKeys(isLite:)` 作为单一真源；解析器除 canonical `settingsChanges` 外，兼容 `settings` / `changes` 包装与扁平顶层白名单键（`vlmMaxTokens` 等），并持续拦截所有禁用字段。
  - `AIDiagnosticPromptBuilder.swift` 直接读取 `allowedSettingKeys` 并在规则中内联单行 JSON 示例。
  - `DiagnosticsSettingsPage.swift` / `LiteSettingsAndOnboardingView.swift` 在打开、取消及解析成功时清空导入草稿；`PicktypeFixPatchSheet.swift` 在无有效变更时将应用按钮降级为禁用 `.bordered` 样式。
- **P1 英文热切换菜单栏与快捷键冲突提示**：
  - `HotKeyRecorderView.swift` 保存双语 `hintPair` 并通过 `localizedHint(_:)` 随当前语言实时刷新。
  - `AppLifecycle.swift` 新增 `followLanguage()` 与 `localizeStandardMainMenu()`，动态同步顶部标准菜单（文件/编辑/显示/窗口/帮助等）与状态栏。
- **P2 细节收口**：
  - `SettingsSearch.swift` 补充 `microphone` / `mic` / `麦克风` / `audio` / `permission` 等双语关键词。
  - `SettingsView.swift` 端口号改为 `String(settings.lanWebPort)` 消除 `:8,766` 千分位逗号；`generalTab` 底部留白加大至 24/28pt（Lite 同步加至 16/24pt），防止备份成功提示被裁切。
  - `DiagnosticSessionStore.swift` 脱敏豁免 `_MAX_TOKENS` / `_DRAFT_TOKENS` 推理参数键，保留关键排障值。
  - `LocalOCRApp.swift` 抽取 `SceneOpenerRegistrar` 挂至全部窗口场景；`AppLifecycle.swift` 与 `LocalOCRLiteApp.swift` 修复引导完成自动打开主窗及无窗口重新激活 `applicationShouldHandleReopen`。
  - `DestructiveActionCenter.swift` 将撤回 toast 改为支持鼠标悬停暂停倒计时（非悬停累计 8 秒 + 移出 1.5 秒缓冲）。
  - 版本号升至 `2.0.1`（build `21`）。

---

## 2026-12-25 · 阶段 5：会议纪要 Markdown 导出、字幕校对后重译、`README` v2.0.0 更新与正式发布（`main`）

**动机**：补齐 `v2.0.0` 最后两项高频实用功能（会议纪要 Markdown 导出模板 + 字幕校对修改原文后重译），更新 `README.md` 与测试清单，完成双架构打包、校验与 GitHub Release `v2.0.0` 发布。

### 改动
- **会议纪要 Markdown 导出**：
  - 新增 `MeetingMinutesExporter.swift`（`groupTurns` 按说话人合并连续发言并保留起止时间戳、`renderMarkdown` 双语结构化纪要模板与参会统计、`generateAISummary` 支持云端 BYOK 与本地 MLX 模型生成三段式核心议题/关键结论/待办摘要）。
  - 在 `SubtitleEditorView.swift` 顶栏新增「导出纪要」菜单（纯模板 / 附带 AI 摘要，缺失模型/Key 时优雅降级为模板）。
  - 在 `MeetingRecorderWorkbenchView.swift` 新增可选 `onExportMinutes` 并在 `MainWindowView.swift` 接入（Lite 保持精简不受影响）。
- **字幕校对后重译**：
  - `SubtitleManager.swift` 新增 `resolveRetranslateMode` 与 `retranslateSubtitle(fileURL:mode:)`（复用当前翻译引擎、词库与 Keychain API Key）。
  - `SubtitleEditorView.swift` 顶栏新增「重译」菜单（重译为双语字幕 / 仅译文字幕，自动先保存未保存校对改动）。
  - `SubtitleProofreadSession.swift` 新增 `isRetranslating` 与 `isExportingMinutes` 状态。
- **测试、文档与发布准备**：
  - 新增 `Phase5MinutesAndRetranslateTests.swift`（3 组测试）。
  - 全面更新 `README.md` 至 `v2.0.0`（完整版在上、Intel Lite 在下）并新增 `QA_COMPUTER_USE_PROMPT.md` 场景 16。

### 验证
- 静检：`@State`/`@StateObject` 代码调用 0 处；`/Users/wenkaijie` 硬编码 0 处。
- 检查脚本：`update_benchmarks.py --check` 通过；`ui_lint.py --check` 通过；`surface_check.py --check` 通过（合计 0 个缺口，新增 0 个）。
- 单元测试：`swift test` **273 项 / 53 组全过**（含新增 3 组 `Phase5MinutesAndRetranslateTests`，3.463s）；Python unittest **118 项通过（1 项按环境变量跳过，2.839s）**。
- 接下来基于本提交执行双架构 `build.sh --release-dir /tmp/picktype-v2.0.0-release --version v2.0.0` 打包、校验 SHA-256 与签名，并打 `v2.0.0` tag 发布 GitHub Release。

---

## 2026-12-25 · 阶段 4：深度排障与日志中心、双模式 AI 提示词、安全补丁导入、本机只读 MCP 与 `--cli`（Full & Lite）（`main`）

**动机**：暴露脱敏日志、结构化配置快照、只读命令行与默认关闭的本机只读 MCP 调试服务，并区分「对话式引导」与「任务式 Agent」两种 AI 排障 Prompt，支持粘贴/导入白名单 `picktype-fix.json` 并在应用前展示 Diff 预览（可 `⌘Z` 撤回）。

### 改动
- **核心诊断与脱敏基础设施（`LocalOCRCore/Diagnostics/`）**：
  - 新增 `DiagnosticSessionStore.swift`（`SensitiveDataRedactor` 脱敏 `Bearer` / `sk-*` / `api_key` / `lanAccessCode` / 敏感 env；6 大故障领域映射真实源码路径；环形缓冲 + `~/Library/Logs/LocalOCR/app.jsonl` 持久化、过期与超限裁剪、`.zip` 脱敏诊断包导出）。
  - 新增 `PicktypeFixPatchCodec.swift`（白名单 `schemaVersion: 1` `picktype-fix.json` 解析、Markdown 代码块提取、禁用字段拦截、Lite/Full 字段隔离、`before → after` Diff 预览与事务性可撤销应用）。
  - 新增 `AIDiagnosticPromptBuilder.swift`（3 套模板：**对话式引导** / **任务式 Agent** / **GitHub 问题报告**，含日志去重截断与脱敏、本地仓库探测、commit 固定源码直链、只读 `--cli` 与 MCP 入口，绝不泄露原始 Bearer Token）。
  - 新增 `PicktypeLocalMCPServer.swift`（默认关闭、仅绑定 `127.0.0.1`、Host 防重绑定校验、常时间 Bearer 鉴权、`get_diagnostics` / `inspect_settings` / `inspect_models` / `get_patch_schema` / `propose_fix_patch` 5 个工具；`propose_fix_patch` 仅推送 UI Diff 预览，绝不静默改设置）。
  - 新增 `PicktypeCLIRunner.swift`（只读 `--cli help / diagnose / inspect-settings / inspect-models / schema / validate-patch`）。
- **设置持久化、错误钩子与共享 UI**：
  - 扩展 `AppSettings.swift`、`SettingsBackupCodec.swift`、`AppConfigurationUndoManager.swift`（新增 `enableLocalMCPServer` 默认 `false`、`diagnosticLogMaxAgeDays`、`diagnosticLogMaxSizeMB` 及 `.diagnostics` 作用域）。
  - 在 `MLXServerManager`、`OCRCoordinator`、`BatchOCRManager`、`SubtitleManager`、`MeetingRecorderService`、`AppUpdateManager`、`LiteState` 状态切换处接入脱敏错误日志记录。
  - 新增共享 `PicktypeFixPatchSheet.swift`（导入框与 Diff 预览弹窗）。
- **Full & Lite 集成**：
  - Full：新增 `SettingsTab.diagnostics` 与 `DiagnosticsSettingsPage.swift`（AI 排障提示词、诊断日志与导出、本机只读调试接口三卡）；`LocalOCRApp.swift` 改为 `PicktypeEntryPoint` 拦截 `--cli`；`AppLifecycle.swift` 集成 MCP 启停、提案回调与启动日志清理；同步更新 `SettingsSearch.swift`、`surface_map.json` 与 `tests/test_settings_search.py`。
  - Lite：`LocalOCRLiteApp.swift` 改为 `PicktypeLiteEntryPoint` 拦截 `--cli`；`LiteSettingsAndOnboardingView.swift` 新增紧凑「排障与 AI 辅助诊断」卡片（零 Python/MLX 控件）。
- **测试与清单**：新增 `DiagnosticsAndMCPTests.swift`（6 组测试）；更新 `QA_COMPUTER_USE_PROMPT.md`（场景 15）。

### 验证
- 静检：`@State`/`@StateObject` 代码调用 0 处；`/Users/wenkaijie` 硬编码 0 处。
- 检查脚本：`update_benchmarks.py --check` 通过；`ui_lint.py --check` 通过；`surface_check.py --check` 通过（合计 0 个缺口，新增 0 个）。
- 测试：`swift test` **270 项 / 52 组全过**（含新增 6 组 `DiagnosticsAndMCPTests`，6.194s）；Python unittest **118 项通过（1 项按环境变量跳过，5.029s）**。
- Release 编译验证与冒烟：`LocalOCR` (`arm64`, 121.01s) 与 `LocalOCRLite` (`x86_64`, 74.45s) 均零错误通过；`LocalOCR --cli help` 与 `LocalOCR --cli schema` 无头运行正常。
- **待真机人工核验**：打开「设置 › 排障与日志」验证三种 AI 提示词模式、导入含禁用字段的 `picktype-fix.json` 并预览/撤销、导出 `.zip` 诊断包核查无密钥、临时开启并验证本机只读 MCP (`127.0.0.1`)（`QA_COMPUTER_USE_PROMPT.md` 场景 15）。

---

## 2026-12-25 · 阶段 3：高级设置（框架层 + 模型层 + 运行时诊断）+ 全 App 事务性 Undo/Redo 与可撤销恢复默认（Full & Lite）（`main`）

**动机**：开放 MLX / CoreML / Apple Vision / 语音音频与单模型底层参数调节；配套全 App 50 步可合并撤销/重做（`⌘Z` / `⇧⌘Z`）与区分「当前页 / 全部」的缓冲恢复默认弹窗，同时保持 Picktype Lite 精简纯原生体验。

### 改动
- **高级配置与快照模型（`LocalOCRCore`）**：
  - 新增 `AdvancedRuntimeConfig.swift`（`CoreMLComputeUnitsMode`、`VisionRecognitionLevelMode`、`VisionRecognitionOptions`、`RuntimeDiagnosticsReport`、`CoreMLCacheManager` 对应 `~/Library/Caches/LocalOCR/coreml_ep`）。
  - 扩展 `AppSettings.swift`：新增 MLX（常驻显存预算、Wired Limit、Metal 缓存上限、批量清理间隔、后台预导入）、CoreML/ONNX（计算单元、编译图缓存）、Apple Vision（识别级别、语言纠错、最小文字高度、customWords 上限）、语音音频（VAD 阈值、分段上限、说话人合并阈值）及单模型覆盖（VLM max tokens / batch size、翻译温度 / top-p / 重复惩罚 / 前缀缓存 / 投机解码草稿 Token、文字区域阈值、擦字遮罩外扩像素）；新增 `withoutRecordingUndo`、`onSettingMutated`、`advancedRuntimeEnvironmentVariables()` 与 `makeVisionOptions(customWords:)`。
  - 扩展 `SettingsBackupCodec.swift`：所有新字段均设为可选保持旧版 v1 备份兼容；抽离共享 `applySnapshot(...)` 与 `factoryDefaultSnapshot` / `resetting(scope:from:)`。
- **全 App 事务性 Undo/Redo 与恢复默认弹窗**：
  - 新增 `AppConfigurationUndoManager.swift`（50 步栈、0.8s 同键合并、自动变更捕获、`performTransaction`、`resetScope`、完整中英文动作描述）。
  - 新增共享 `SettingsResetChoiceSheet.swift` 并在 `DestructiveActionCenter.swift` 增加 `offerActionUndo(message:undo:)`（恢复默认后底部液态玻璃 Toast 直接提供「撤销」）。
- **Python & Swift 运行时打通**：
  - `ocr_server.py` 新增受鉴权保护的白名单 `POST /api/runtime/config`（实时生效 `os.environ`、重算 Wired Limit、刷新 `mx.set_cache_limit` / VLM `max_tokens` / CoreML 缓存）并在创建 `OcrEngine` 时读取 `LOCALOCR_VLM_MAX_TOKENS`。
  - `translator.py` 将前缀缓存与投机解码草稿 Token 改为动态读取环境变量，新增 `_translation_sampling_kwargs()`（温度 / Top-P / 重复惩罚）并透传至 `mlx_lm.generate` 与 BYOK。
  - `comic_translator.py` 与 `onnx_inpaint.py` 接入 `LOCALOCR_COREML_COMPUTE_UNITS`、`LOCALOCR_COREML_CACHE`、`LOCALOCR_TEXT_REGION_THRESHOLD` 与 `LOCALOCR_INPAINT_MASK_DILATE`（`ImageFilter.MaxFilter` 遮罩外扩）。
  - Swift 侧打通 `MLXServerManager`（启动注入 + `fetchRuntimeDiagnostics` + `syncAdvancedRuntimeConfig`）、`VisionOCREngine`、`OCRCoordinator`、`LiteState`、`WhisperVADSupport`、`SpeechEngine`、`SpeakerDiarizer`、`SubtitleManager`。
- **界面与菜单集成（Full & Lite）**：
  - Full：新增 `SettingsTab.advanced` 与 `AdvancedSettingsPage.swift`（三卡：运行时硬件诊断、框架底层参数、单模型微调参数）；`SettingsView` 顶栏新增 `↶` / `↷` / `恢复默认…` 按钮与 `SettingsResetChoiceSheet`，导入备份纳入事务可撤销；`LocalOCRApp.swift` 接入 `⌘Z`/`⇧⌘Z`（文本框编辑优先）。
  - Lite：`LiteSettingsAndOnboardingView.swift` 顶栏新增 `↶` / `↷` / `恢复默认…` 与 `Apple Vision 高级参数` 卡（零 Python/MLX 控件）；`LocalOCRLiteApp.swift` 编辑菜单撤销/重做接入 `AppConfigurationUndoManager`。
  - 更新 `SettingsSearch.swift`、`tests/test_settings_search.py` 与 `QA_COMPUTER_USE_PROMPT.md`（场景 14）。
- **测试**：新增 `AdvancedSettingsAndUndoTests.swift`（5 组测试）与 `tests/test_runtime_config.py`（3 项测试）。

### 验证
- 静检：`@State`/`@StateObject` 代码调用 0 处；`/Users/wenkaijie` 硬编码 0 处。
- 检查脚本：`update_benchmarks.py --check` 通过；`ui_lint.py --check` 通过；`surface_check.py --check` 通过（合计 0 个缺口，新增 0 个）。
- 测试：`swift test` **264 项 / 51 组全过**（含新增 5 组 `AdvancedSettingsAndUndoTests`，6.290s）；Python unittest **118 项通过（1 项按环境变量跳过，3.887s）**（含新增 4 项 `test_runtime_config.py` 及 `test_bilingual_text.py` 严格双语校验）。
- Release 编译验证：`LocalOCR` (`arm64`, 121.48s) 与 `LocalOCRLite` (`x86_64`, 75.93s) 均零错误通过。
- **待真机人工核验**：打开「设置 › 高级设置」验证实时诊断卡片、框架层与单模型参数切换；在 Full 与 Lite 设置顶栏测试 `↶` / `↷`（`⌘Z`/`⇧⌘Z`，文本框编辑优先）与「恢复默认…」选项框及底部撤销提示（`QA_COMPUTER_USE_PROMPT.md` 场景 14）。

---

## 2026-12-25 · 阶段 2：模型管理拆分为「模型选择 + 模型下载」双页、二级子角色筛选与第三方权威评分（`main`）

**动机**：解决单页同时塞入“当前选择”和“全部下载列表”导致反复长滚动的问题；在能力栏下增加细分角色切换；接入开源权威榜单评分与排序，方便用户直观判断模型优劣。

### 改动
- **权威第三方评分库**：
  - 新增 `LocalOCR/Resources/models/benchmarks.json`（覆盖 `OmniDocBench`、`olmOCR-Bench`、`Open ASR Leaderboard`、`AISHELL-1`、`WMT24++ / FLORES`、`JMangaBench_Hard` 及项目内漫画/擦字/会议实测；注明原版权重与量化版参考说明，含原榜单直链）。
  - 新增 `ModelBenchmarkCatalog.swift`（结构校验、本地缓存、远程静默刷新、最长前缀匹配、量化版自动标记、`ModelSortMode`）。
  - 新增 `LocalOCR/scripts/update_benchmarks.py`（`--check` 校验 schema 与推荐模型覆盖率；`--sync-asr` 可查 HF Open ASR API）。
  - `build.sh` 同步打包 `benchmarks.json`；`ModelCatalogDiscoveryService.refreshLiveCatalog` 并行刷新 `catalog.json` 与 `benchmarks.json`。
- **设置双页拆分与二级子角色钻取**：
  - `UIInteractionState.swift`：`SettingsTab` 拆分为 `.models`（「模型选择」）与 `.modelLibrary`（「模型下载」），新增 `selectedModelRole`、`modelSortMode`、`activeBenchmarkPopoverModelID`、`selectModelCapability`、`openModelLibrary(role:)`。
  - 新增 `ModelSelectionSettingsPage.swift`（聚焦各角色当前激活项、内联评分标签、「下载…」直达按钮及已安装总览）。
  - 新增 `ModelLibrarySettingsPage.swift`（一级能力 → 二级细分角色切换，仅展示当前角色模型；支持「本机推荐 / 权威评分 / 下载量 / 体积最小」排序；顶部展示榜单参考直链；每行展示评分胶囊并可点击查看完整指标与量化说明 Popover）。移除旧 `ModelsSettingsPage.swift`。
  - 同步更新 `SettingsView.swift`、`MainWindowView.swift`、`StatusPopoverView.swift`、`SettingsSearch.swift`、`surface_map.json`、`tests/test_settings_search.py` 与 `QA_COMPUTER_USE_PROMPT.md`。
- **测试**：新增 `ModelBenchmarksAndSplitTests.swift`（4 项测试覆盖 JSON 校验与推荐模型全覆盖、量化版标注、最长匹配与榜单链接、双页拆分与角色联动）。

### 验证
- 静检：`@State`/`@StateObject` 代码调用 0 处；`/Users/wenkaijie` 硬编码 0 处。
- 检查脚本：`update_benchmarks.py --check` 通过；`ui_lint.py --check` 通过；`surface_check.py --check` 通过（合计 0 个缺口，新增 0 个）。
- 测试：`swift test` **259 项 / 50 组全过**（含新增 4 项 `ModelBenchmarksAndSplitTests`）；Python unittest **114 项通过（1 项按环境变量跳过）**。
- Release 编译验证：`LocalOCR` (`arm64`) 与 `LocalOCRLite` (`x86_64`) 均零错误通过。
- **待真机人工核验**：打开「设置 → 模型选择」与「设置 → 模型下载」，验证一级能力与二级细分角色切换、排序至「权威评分」、点击评分胶囊弹出详情及外链跳转（`QA_COMPUTER_USE_PROMPT.md` 场景 6）。

---

## 2026-12-25 · 阶段 1：零抢焦弹窗与工具浮层 + T=0 瞬时冻屏截屏 + 内存直传 Vision（Full & Lite）

**动机**：解决用户痛点——点弹窗「截屏识别」会把主窗口/设置窗口顶到前台，且按快捷键或点按钮截取下拉菜单/右键菜单时菜单会收回；同时消除截屏后 PNG 落盘再解码的冗余耗时。

### 改动
- **零抢焦弹窗与选区浮层（Full & Lite）**：
  - `StatusBarController.swift` / `LiteStatusBarController.swift`：`showPopup()` 移除 `NSApp.activate(ignoringOtherApps: true)`，改为 `orderFrontRegardless()` + `makeKey()`；弹窗点「截屏识别」改用 `closePopoverImmediately()` 0ms 即时隐藏，不再走淡出动画。
  - `ScrollCaptureController.swift` / `ScreenColorPickerService.swift`：选区窗口与取色遮罩由 `NSWindow` 升级为 `NSPanel`（`.nonactivatingPanel`、`hidesOnDeactivate = false`、`canBecomeMain = false`），移除 `NSApp.activate` 并补齐 `Esc` 本地键监听。
- **T=0 瞬时冻屏截屏引擎**：
  - 新增 `FrozenScreenCaptureProvider.swift`：`FrozenCaptureGeometry`（纯几何换算，支持空格平移选区、Retina 坐标翻转与边界裁剪）；`FrozenScreenCaptureProvider` 通过 `ScreenCaptureKit` 在 T=0 并发抓取全显示器静态帧，铺设 `.screenSaver` 级非激活层叠画布（`CALayer` 零拷贝展示 + 选区尺寸 HUD + 空格移框 + 右键/`Esc` 取消）；`SmartScreenCaptureProvider` 按开关与录屏权限智能路由，失败自动无感回退 `screencapture -i -x`。
  - `ScreenCaptureService.swift`：`CapturedImage` 增加可选 `cgImage` 字段，`ScreenCaptureProviding` 增加 `captureInteractive(excludeOwnApp:)`（默认转发，兼容既有测试桩）。
- **内存直传 Vision 快速路径**：
  - `VisionOCREngine.swift` 新增 `recognizeFast(cgImage:)`；`OCRCoordinator.swift` 与 `LiteOCRCoordinator` 在收到 `cgImage` 时直接内存识别（含 `customWords` 领域侦测），跳过 PNG 解码。
- **设置、备份、搜索与 QA**：
  - `AppSettings.swift` / `SettingsBackupCodec.swift` 新增 `freezeScreenOnCapture`（默认 `true`），Full（识别方式卡片）与 Lite（语言与快捷键卡片）同步提供开关与说明，`SettingsSearch.swift` 补齐关键词，`QA_COMPUTER_USE_PROMPT.md` 补充场景 3 零抢焦与下拉菜单冻屏核验。
- **测试**：新增 `FrozenCaptureTests.swift`（6 项测试覆盖几何换算、智能路由/回退、备份往返与内存快速识别）。

### 验证
- 静检：`@State`/`@StateObject` 代码调用 0 处；`/Users/wenkaijie` 硬编码 0 处。
- 检查脚本：`ui_lint.py --check` 通过；`surface_check.py --check` 通过（合计 0 个缺口，新增 0 个）。
- 测试：`swift test` **255 项 / 49 组全过**（含新增 6 项 `FrozenCaptureTests`）；Python unittest **114 项通过（1 项按环境变量跳过）**。
- Release 编译验证：`LocalOCR` (`arm64`) 与 `LocalOCRLite` (`x86_64`) 均零错误通过。
- **待真机人工核验**：打开其他 App 的下拉菜单/右键菜单后点击菜单栏图标 → 截屏识别，确认主窗/设置窗不被顶出且菜单画面定格可框选（`QA_COMPUTER_USE_PROMPT.md` 场景 3）；Lite 无 Intel 真机可测。

---

## 2026-12-25 · 阶段 0：仓库清理、Picktype 品牌重塑（选项 A）与 Picktype-Final 图标接入（`main`）

**动机**：进入 Picktype v2.0.0 开发周期，用户确认选项 A（可见品牌、`.app` 包名、图标、发布文件名改为 `Picktype` / `Picktype Lite`，保留 `local.wenkaijie.localocr*` Bundle ID、本机签名证书及数据目录以零痛点保留系统权限与已有数据），并清理全部历史残留 worktree 与分支。

### 改动
- **仓库卫生**：移除 `.claude-worktrees/` 下 9 个残留 worktree、删除未追踪的重复 `AGENTS.md`，删除本地与远程 `origin` 全部已合入/过期分支，仅保留单一干净 `main`。
- **图标资产**：从 `Picktype-Final` 导入 `LocalOCR/Resources/Picktype.icon`，用 `iconutil` 生成浅/深双套 `AppIcon.icns`（3.5 MB）与 `AppIconDark.icns`（4.9 MB），复制 `Resources/brand/Picktype-{Light,Dark}.png`；新增 `PicktypeBrand.swift`（`PicktypeBrand`、`PicktypeAppIconView`、`PicktypeMenuBarIcon` 弧光扫描 `a` 模板图标）；`AppearanceManager.syncDockIcon` 在无 `Assets.car` 时跟随浅/深外观自动切换 Dock 图标。
- **打包与身份（选项 A）**：`Info.plist` / `Info-Lite.plist` 更新为 `Picktype` / `Picktype Lite` `2.0.0`（build `20`），`localized*/InfoPlist.strings` 同步更新；`build.sh` 输出 `Picktype.app` / `Picktype Lite.app` 及 `Picktype-AppleSilicon-v2.0.0-arm64` / `Picktype-Lite-v2.0.0-Intel-macOS26` 产物，写入 `PicktypeGitCommit` 与 `PicktypeGitRepoURL`（有 `actool` 时自动编译 `Picktype.icon` 进 `Assets.car`）。
- **双版 UI 与文档**：更新 Full & Lite 菜单栏、主窗、设置、欢迎引导、弹窗、HUD、备份文件名、`AppUpdateManager`、`EnvironmentSetupManager`、`LANAccessGate`、`SessionTermsEditor`、`web_ui.html`、`README.md`、`APP_PROFILE.md`、`QA_COMPUTER_USE_PROMPT.md`；保留 `LocalOCR-Lexicons` 仓库引用与所有现有磁盘路径。
- **测试**：更新 `V140FeaturesTests.swift`，新增 `PicktypeBrandTests.swift`。

### 验证
- 静检：`@State`/`@StateObject` 代码调用 0 处；`/Users/wenkaijie` 硬编码 0 处。
- 检查脚本：`ui_lint.py --check` 通过；`surface_check.py --check` 通过（合计 0 个缺口，新增 0 个）。
- 测试：`swift test` **249 项 / 48 组全过**（含新增 `PicktypeBrandTests` 与 16 张快照测试）；Python unittest **114 项通过（1 项按环境变量跳过）**。
- 双架构打包验证：`Picktype-AppleSilicon-v2.0.0-arm64`（20M `.dmg` / 18M `.zip` / `.sha256`）与 `Picktype-Lite-v2.0.0-Intel-macOS26`（14M `.dmg` / 13M `.zip` / `.sha256`）均编译、签名、`codesign --verify --deep --strict` 通过；核对 `Info.plist` 显示名、版本号 `2.0.0`（build `20`）、`PicktypeGitCommit` 与保留的 `local.wenkaijie.localocr*` Bundle ID，临时产物目录已清理。

---

## 2026-12-24 · 会话 29：会议录制快捷键、红点开关、菜单快捷键栏（分支 `claude/meeting-hotkey`）

**动机**：主人决定（2026-12-24）：红点默认打开，但设置里能关；会议录制要有快捷键，由 Claude 选定，设置里能改。

### 改动
- **会议录制快捷键**：默认 `⌥⇧R`，按一次开始，再按一次停止并保存。最后注册，所以用户已经给别的功能选了 `⌥⇧R` 时不会被抢走，只提示换一个。
- **浮窗提示**：从快捷键、菜单、Dock、弹窗触发时，开始、已保存、失败都有提示；缺屏幕录制或麦克风权限时写明原因并给出打开系统设置的按钮。在录制页上操作时只在页面里显示。`onAttentionNeeded` 和 `onStateChanged` 换成一个 `onNotice`。
- **红点开关**：「录会议时在状态栏显示红点」，马上生效。`RecordingMark` 同时管红点和朗读文字，关掉红点后仍会读出「正在录制会议」。
- **菜单快捷键栏**：四个全局快捷键显示在菜单右侧，不再拼进标题；只显示真正注册成功的。`HotKeyManager.runFromMenu` 保证同一次按键即使同时从菜单和全局快捷键进来，也只执行一次。
- 快捷键符号统一成系统顺序，所以 `⌘⇧2` 现在写作 `⇧⌘2`，按键没有变。
- 新的自动检查：`tests/test_menu_shortcuts.py`，快捷键拼进菜单标题就失败。

### 核对记录
类型：新增设置项、新增全局快捷键、后台录制
自己补上的配套：缺权限时的系统设置按钮、浮窗里写出怎么停止、备份、设置搜索、主窗口快捷键提示
没做到或拿不准的：见「验证」

- A1、A4 通过　证据：`surface_check.py` 0 个缺口；A3 证据：`SettingsSearch.swift`、`test_settings_search.py`
- A5：Dock 菜单已有会议录制；首次引导不适用：引导不列任何快捷键，主窗口的快捷键提示里有
- B2 通过　证据：`MeetingShortcutTests`（alreadyUsed、rebindFails）；B3 证据：`test_menu_shortcuts.py`、`menuColumn`
- C1、C5 通过（逻辑）　证据：`MeetingShortcutTests`（stopTwice、nothingToRecord、notices）
- D1、D4 通过　证据：`MeetingShortcutTests`（stored、backup、dot）；设置重置和撤销：本项目没有
- G3 通过（逻辑）　证据：`MeetingPermission`、notices
- H1 通过　证据：`test_bilingual_text.py`；H3 证据：dot（检查图标的朗读文字）
- J3 两版已同步

### 验证
- Swift 245 项全过（47 组）；Python 114 项全过（跳过 1 项）；`ui_lint.py`、`surface_check.py` 无问题；两版都能编译。
- 离屏渲染看过（中英文）：设置里的两项、录制页、各尺寸的会议磁贴。发现 2×2 磁贴的三个小按钮被挤成竖排（旧问题），已修：放不下时只显示图标，带悬停说明和朗读名称。
- **未验证（真机）**：操作 LocalOCR 窗口需要主人在电脑上允许，当时没有人应答。没有看过的有：顶部菜单和状态栏右键菜单的实际显示、Dock 菜单、弹窗、识别浮窗、清空后撤销、设置搜索跳转、红点开关、按 `⌥⇧R` 真正录一次、系统通知、切换英文、VoiceOver。
- 同一次按键会不会被系统送到两处：测试程序没有发送按键的权限，没有实测；由 `runFromMenu` 保证只执行一次（测试 once）。
- Lite 没有 Intel 真机可测。

### 退回
`git revert` 本次提交。旧版会忽略多出来的两个设置，不影响其他设置。

---

## 2026-12-24 · 会话 28：补上 16 项遗漏的配套（分支 `claude/gap-fixes`）

**动机**：主人要求每次改动都核对菜单栏、快捷键、状态栏、更新、设置等配套，并把 App 里现有的 16 项遗漏一并修掉（决定：「先接入检查，再修 16 项」）。

### 改动
| 提交 | 内容 |
|---|---|
| `8de9625` | 第 1–6 项 |
| `c83af8b` | 第 7–14 项：检查更新入口和新版本提示；满血版顶部菜单、两版 Dock 菜单；Lite 会议菜单；麦克风说明；批量和字幕失败留在状态栏、不在前台时发通知；快捷键注册失败提示；清空记录可撤销；设置搜索补全 |
| `d9eb1f9` | 第 10 项的一部分：录会议时状态栏图标上的红点。**单独一个提交，不想要就 `git revert d9eb1f9`** |
| `dffb969` | 第 15、16 项：README、实机测试清单；报错、进度、文件选择框、窗口标题、麦克风说明都有中英文；侧栏「已选中」；状态栏图标朗读一句话 |

- `L10n.now(中, 英)`：给拿不到设置的后台代码用，语言由 App 自己的 `AppSettings` 决定（`activateForApp()`）。
- 语言选「中文」或「English」时会写 App 自己的 `AppleLanguages`，系统画的按钮（文件选择框的「取消」、权限弹窗）**重启 App 后**才跟着变；选「跟随系统」只删掉 App 自己写的值。
- 新的自动检查：`tests/test_bilingual_text.py`，出现没有英文的中文文案就失败。`surface_map_baseline.json` 已经清空，登记的缺口从 42 个降到 0。

### 核对记录
类型：新增入口、修缺陷、改设置、权限说明
自己补上的配套：Dock 菜单、清空记录的撤销、快捷键失败时的「打开设置」按钮、中英文自动检查
没做到或拿不准的：见下面的「遗留」

- A1–A6 通过　证据：`surface_check.py` 0 个缺口；`LocalOCRApp.swift` 的 `LocalOCRMenuCommands`
- B2 通过　证据：测试 `EntryPointTests`（注册失败保留原组合）
- B3 未完成　原因：全局快捷键仍写在菜单标题里；打算：下次改菜单时一起处理
- C5、C7 通过（逻辑）　证据：测试 `EntryPointTests`；系统通知的实际弹出未验证
- D1 设置搜索 通过　证据：`test_settings_search.py`；设置重置：本项目没有
- G4 通过（文件）　证据：`Resources/localized*/`、`build.sh`；权限弹窗的实际文字未验证
- H1 通过　证据：`test_bilingual_text.py`；H2 证据：`LocalOCRApp.swift` 的 `navigationTitle`、Lite 的 `followLanguage()`，切换效果未验证
- H3 VoiceOver 实际朗读未验证　证据：`accessibilityAddTraits(.isSelected)`、`setAccessibilityLabel`
- J3 两版已同步；批量、字幕、词库、局域网对 Lite 不适用：Lite 没有这些功能

### 验证
- Swift 235 项全过（46 组）；Python 112 项全过（跳过 1 项）；`ui_lint.py` 无问题。
- 两版都能编译（满血版 debug，Lite x86_64 release）。
- 窗口标识：用独立小程序确认 SwiftUI 的窗口标识就是 `main`、`subtitle`、`subtitleEditor`。
- **未验证**：Lite 没有 Intel 真机可测；通知、红点、Dock 菜单、VoiceOver 没有在真机上逐项看过。

### 遗留
- 要主人决定：会议录制要不要占一个全局快捷键；界面里「隐蔽 / Stealth」这类说法和红点要不要保留。

---

## 2026-12-24 · 会话 27：区域模型加载失败时退回默认模型；Moji 目录说明更新（分支 `claude/moji-default`）

**动机**：主人在这台 Mac 上改用 Moji 找文字区域（其他用户仍默认 RT-DETR，目录推荐不变）。核对退路时发现：Moji 文件缺失或损坏时 App 会退回上一个模型（RT-DETR），但文件在、却加载失败时整个任务会出错。

### 改动
| 文件 | 改动 |
|---|---|
| `comic_translator.py` | 区域模型加载失败时，若同一模型目录里装了默认的 RT-DETR，就改用它并在日志里写明；没装就跳过这一步（按文字行排版），不再让任务失败 |
| `LocalOCR/Resources/models/catalog.json` | Moji 的说明：拟声字按它画出的字形擦除（会话 25 起），不再写「不用遮罩」 |
| `tests/test_region_detectors.py` | 新增：加载失败退回默认模型；默认模型自己失败时没有可退的 |

### 本机操作（不进仓库）
- 用 App 自己的安装流程（固定版本 f8f6a57、SHA-256 核对、试运行）装了 Moji，并选为「找文字区域」；第二个区域模型保持关闭；RT-DETR 留着，记为上一个模型。改动前的设置备份在 `~/LocalOCR-backup-prefs-20261224/`。
- 核对：App 下次启动读到的就是 Moji；用 App 的设置（Moji + Hayai + LaMa）跑一张合成页，整条流程通过、拟声字按字形擦除；Moji 文件缺失时解析到 RT-DETR；文件损坏时加载退回 RT-DETR。
- 测试数据 `~/LocalOCR-testdata`（漫画、标注、模型副本、输出、对比图）已删除。

### 验证
- Python 单元测试通过；`swift test` 通过；`ui_lint --check` 通过。

---

## 2026-12-24 · 会话 26：接入变更核查规范和波及面检查（分支 `claude/change-gate`）

**动机**：新功能常漏掉菜单栏、重试、检查更新、备份这类配套，要等主人自己发现。

### 改动
| 文件 | 改动 |
|---|---|
| `.agents/rules/mac-app-change-gate.md` | 通用核查规范：先定改动类型，再查对应的组，最后交带证据的核对记录 |
| `.agents/rules/APP_PROFILE.md`、`CLAUDE.md` | LocalOCR 专属的文件位置和硬规则；`CLAUDE.md` 引用三份规则 |
| `LocalOCR/scripts/surface_check.py`、`surface_map.json` | 对照登记表检查每个功能有没有进菜单栏、右键菜单、弹窗、快捷键、设置搜索、备份、引导、README、实机测试清单 |
| `LocalOCR/scripts/surface_map_baseline.json` | 接入时已有的 48 个缺口。只减不增；要留新缺口须用 `--accept 编号 --reason 理由` |
| `LocalOCR/build.sh`、`tests/test_surface_check.py` | 构建和 Python 测试都跑这项检查，有新增缺口就失败 |

### 验证
- 云端：新增的 7 个测试和 `ui_lint` 测试通过；没有改 Swift 代码。

---

## 2026-12-24 · 会话 25：擦拟声字跟着区域模型画出的字形走；擦不干净就保留原字（分支 `claude/sfx-erase`）

**动机**：会话 24 之后大部分拟声字能框出、能读出，但擦字时留下的笔画很多（旧 11 页上 72–87% 的拟声字墨迹没擦掉）。默认区域模型仍是 RT-DETR。

**防止对着少量样本调参**：改代码前从两卷里再挑 8 页没用过的（27 个拟声字、36 个对话、11 个旁白），先手工标完作最终检查页，只在最后跑了改前、改后各一次。开发只用旧 11 页和 10 张合成页；会话 24 的留出 10 页这次没再用。

**原因计数**（旧 11 页、改前、已找到的拟声字里没擦掉的墨迹）：
| 原因 | RT-DETR | koharu | RT-DETR + koharu |
|---|---|---|---|
| 字的笔画连到画面、排线或分格线，被当成画保留 | 78% | 35% | 57% |
| 色调网点、空心字、淡墨等其它 | 20% | 3% | 10% |
| 框里一点没擦（多是没读出字的框，没读出就不擦） | 2% | 46% | 29% |
| 字超出框 | 0 | 17% | 4% |

擦字代码（`eraseText`）只把「整块都在框里、不碰裁剪边」的墨当成字；拟声字压在画上、和排线连成一片时整块被当成画留下，于是一半擦掉、一半留着。

### 改动
| 文件 | 改动 |
|---|---|
| `comic_translator.py` | 带字形遮罩的区域模型（koharu 的 RF-DETR 分割版、Moji 的 YOLO 分割版）给拟声字框多带一份遮罩（`sfx_masks`）；两个模型合用时也保留 |
| | 遮罩只交给「自己那块字」：遮罩在块里、且合起来盖住块的大部分；大旁白框里夹一个小拟声字的不给，照旧按墨找字 |
| | 版面数据里拟声字块多一项 `erase_mask`（框 + 黑白 PNG） |
| `swift/translated_pdf.swift` | 有遮罩时按遮罩擦，不再靠墨猜字；遮罩只画了字身时，顺着和周围底色不同的像素往外长几像素，把白边、描边一起擦掉（否则修补会拿白边当底色，填出一团白）；用修补模型从画面补 |
| | 没有遮罩时：若框里「连到画面的字笔画」比「单独的字」还多，说明擦不干净，整个保留原字，译文放在旁边（已有的旁注样式）；对话框、普通文档不走这条 |
| `tests/test_sfx_erase.py` | 新增：连到画面的字整块保留；给了遮罩就连着画面的字也擦掉、画面线不动；遮罩合并、PNG 往返、只给自己的块；RF-DETR 和 YOLO 分割输出取遮罩 |

### 结果（拟声字；带 Hayai 读字和 LaMa 修补；括号里是改前）
「找到」= 读对一半以上的字；「一字不差」= 规范化后完全相同。「擦净 / 半擦 / 整个保留」按每个找到的拟声字留下的墨迹算（<20% / 20–95% / ≥95%）。残留 = 找到的拟声字里没擦掉的墨迹。

| 旧 11 页（开发，22 个） | 找到 | 一字不差 | 擦净 / 半擦 / 保留 | 拟声字残留 | 画面改动（像素/页） | 气泡边改动 | 每页 | 内存峰值 |
|---|---|---|---|---|---|---|---|---|
| RT-DETR | 7 | 2 | 4 / 1 / 2 | 87% (87%) | 2413 (2820) | 0.67% | 3.9 秒 | 0.96 GB |
| koharu | 16 | 3 | 9 / 7 / 0 (7 / 6 / 3) | 51% (72%) | 1609 (1736) | 0.28% | 14.2 秒 | 3.5 GB |
| RT-DETR + koharu | 15 | 3 | 7 / 7 / 1 | 70% (84%) | 2670 (3188) | 0.68% | 14.1 秒 | 3.7 GB |
| Moji | 15 | 3 | 8 / 7 / 0 | 50% (75%) | 1499 (1456) | 0.25% | 6.1 秒 | 1.4 GB |

| 最终 8 页（27 个） | 找到 | 一字不差 | 擦净 / 半擦 / 保留 | 拟声字残留 | 画面改动（像素/页） | 气泡边改动 | 每页 | 内存峰值 |
|---|---|---|---|---|---|---|---|---|
| RT-DETR | 7 | 2 | 2 / 1 / 4 (2 / 5 / 0) | 80% (48%) | 1072 (1759) | 4.38% (4.62%) | 4.0 秒 | 0.93 GB |
| koharu | 26 | 19 | 13 / 12 / 1 (11 / 12 / 3) | 42% (55%) | 3890 (5930) | 4.33% (4.40%) | 19.3 秒 | 3.3 GB |
| RT-DETR + koharu | 26 | 20 | 14 / 12 / 0 (11 / 13 / 2) | 41% (55%) | 4054 (6145) | 4.38% (4.45%) | 19.6 秒 | 3.5 GB |
| Moji | 23 | 18 | 14 / 9 / 0 (12 / 8 / 3) | 37% (55%) | 2068 (1953) | 4.36% (4.43%) | 11.4 秒 | 1.4 GB |

| 合成 10 页（27 个） | 找到 | 一字不差 | 拟声字残留 | 画面改动 |
|---|---|---|---|---|
| RT-DETR | 20 | 14 | 16.4% (16.3%) | 2571 (2571) |
| koharu | 23 | 21 | 16.3% (17.6%) | 2559 (3078) |
| RT-DETR + koharu | 23 | 20 | 13.9% (15.2%) | 2146 (2724) |
| Moji | 25 | 24 | 15.9% (16.3%) | 654 (2477) |

RT-DETR 在最终页上残留变高，是因为 4 个擦不干净的拟声字（チャン♪、チャラララ、プルルル）改为整个保留、译文放旁边；改前它们被擦掉一半、糊成一团（见对比图）。RT-DETR 没有字形遮罩，所以它擦不掉的仍然擦不掉，只是不再擦一半。区域模型把两个标题当成拟声字（「第10話 最後の一滴」）也同样保留原样。

对话框：三组页里所有对话框的残留一个像素都没变。普通文档：`document_erase_check.py` 三页的画面改动和残留与 main 完全相同。

**还剩下的**：没擦掉的拟声字多数是框到了但没读出字（没读出就不擦，例如 ナラ 大字），属于读字问题；koharu 的遮罩偶尔漏掉浊点、半浊点圈（ポ 的 ゜）。

**对比图**：`~/LocalOCR-testdata/compare/`，6 张，每张依次是原图、改前、改后、改后画上占位译文。真实漫画页只在本机，不进仓库。

### 验证
- Python 单元测试 100 个通过（1 个跳过）；`swift build` 通过；`swift test` 205 个测试 37 组通过；`ui_lint --check` 通过。

---

## 2026-12-24 · 会话 24：拟声字的读字规则；能吃任意尺寸图片的区域模型用 CPU（分支 `claude/sfx-reading`）

**动机**：会话 23 里换区域模型后，大部分拟声字已经框出来了，却卡在读字。这次改读字，默认区域模型仍是 RT-DETR。

**防止对着少量样本调参**：先从两卷里另挑 10 页（27 个拟声字、41 个对话、9 个旁白），在改代码和跑模型之前手工标完，作留出集。开发只用旧 11 页和 10 张合成页；留出页只跑了改前一次、改后一次。看不清写的是什么的字标成「不计分」，既不算找到也不算画面当成字（`manga_bench`、`region_bench` 新增 `ignore`）。

### 改动
| 文件 | 改动 |
|---|---|
| `comic_translator.py` | 区域模型有「拟声字」类（onomatopoeia / sfx / effect）时，检测结果多给一份 `sfx` 框；两个模型合用时也保留 |
| | 规则一：大字压在画上、和排线连在一起时，框里找不出单个字形，以前整段丢掉。现在把框从墨最少处切成两半各读一次，两半拼起来和整框读法一致（且各自有把握）才收下 |
| | 规则三：区域模型标成拟声字的框，不管 Vision 读出的像不像乱码都请读小块文字模型再读一遍，有把握且读法不同才替换。对话框不受影响 |
| | 能吃任意尺寸图片的区域模型（RT-DETR、YOLO、Moji）在 CPU 上跑；输入尺寸固定的（koharu）照旧用 GPU |
| `manga_bench.py` | 每个找到的字单独记残留笔画，便于比较不同组合 |

规则二（单个假名在强证据下收下）写了也测了：开发集和留出集里都没有一处因此读对，按要求去掉了。规则四（ナラ 读成 カラ 这类模型自己的错）没有动。

**CPU 规则的依据**（5 页，每页）：RT-DETR 0.24 秒，CPU 和 GPU 一样（GPU 那边加载还要 8 秒后才退回 CPU）；YOLO26 GPU 0.38 秒 / 3.8 GB，CPU 0.36 秒 / 0.95 GB；Moji GPU 0.48 秒 / 3.4 GB，CPU 0.49 秒 / 0.87 GB；koharu（固定 1920×1920）GPU 6.7 秒，CPU 26 秒，所以留在 GPU。Core ML 没法为尺寸不定的模型编出固定的图。

### 结果（真实页，带 Hayai 和擦字；括号里是改前）
| 旧 11 页（开发） | 对话 55 | 旁白 28 | 拟声字 22 | 读错 | 画面当成字 | 残留笔画 | 气泡边改动 | 每页 | 内存峰值 |
|---|---|---|---|---|---|---|---|---|---|
| RT-DETR | 51 | 27 | 7 (7) | 6 (6) | 9 | 29.1% | 0.67% | 4.2 秒 | 0.96 GB |
| koharu | 52 | 26 | 16 (15) | 7 (7) | 7 | 29.7% | 0.27% | 12.3 秒 | 3.6 GB |
| Moji | 50 | 26 | 15 (12) | 6 (11) | 6 | 30.9% | 0.24% | 4.6 秒 | 1.4 GB (3.9) |
| RT-DETR + Moji | 51 | 27 | 15 (12) | 6 (9) | 9 | 37.8% | 0.67% | 5.2 秒 | 1.7 GB (4.2) |
| RT-DETR + koharu | 51 | 27 | 15 (14) | 6 (6) | 9 | 38.0% | 0.67% | 12.5 秒 | 3.7 GB |

| 留出 10 页 | 对话 41 | 旁白 9 | 拟声字 27 | 读错 | 画面当成字 | 残留笔画 | 气泡边改动 | 每页 | 内存峰值 |
|---|---|---|---|---|---|---|---|---|---|
| RT-DETR | 39 (38) | 9 | 8 (8) | 7 | 5 | 20.6% | 3.03% | 4.0 秒 | 0.93 GB |
| koharu | 37 | 9 | 18 (13) | 7 | 4 | 34.3% | 2.98% | 14.2 秒 | 3.5 GB |
| Moji | 38 | 9 | 18 (15) | 6 | 10 | 39.7% | 2.89% | 8.3 秒 | 1.4 GB (3.9) |
| RT-DETR + Moji | 39 (38) | 9 | 18 (15) | 6 | 8 | 36.7% | 3.04% | 7.9 秒 | 1.7 GB (4.2) |
| RT-DETR + koharu | 39 (38) | 9 | 19 (14) | 6 | 5 | 36.8% | 3.04% | 15.3 秒 | 3.6 GB |

只看框（留出 10 页，拟声字框出 / 落在画面上的文字框）：RT-DETR 5/27、17；koharu 22/27、13；Moji 24/27、15；RT-DETR + Moji 24/27、22；RT-DETR + koharu 23/27、20。

合成 10 页拟声字（27 个）：RT-DETR 20，koharu 23 (22)，Moji 25 (24)，RT-DETR + Moji 25 (24)，RT-DETR + koharu 23 (22)；画面当成字都是 1。

两套页面上，改后画面当成字的次数都没有增加，对话没有一处变差（留出页 1 处对话因规则一读对）。

**合用时残留笔画更多的原因**：不是合并框出的问题。只比较所有组合都找到的 79 个字，残留笔画都是 13.4–14.2%。差别来自找到的字不同：拟声字擦得少（各组合 72–87% 笔画留着），找到的拟声字越多，总残留就越高；另外同一个字两个模型都框到时用第一个模型的框，bj1_020 那句「うあああ」RT-DETR 的框只擦掉 8%。拟声字擦不干净是擦字那一步的问题，另行处理。

## 2026-12-24 · 会话 23：比较找文字区域的模型（RT-DETR、koharu、Moji），可选的第二个区域模型（分支 `claude/region-models`）

**动机**：装了 Hayai 后，真实页 22 个拟声字里仍有 15 个没找到，其中 11 个既没被框出、Vision 也没读到。主人批准下载 koharu 和 Moji（AGPL）对比，看换区域模型能不能补上。默认区域模型不变，由主人决定。

### 改动
| 文件 | 改动 |
|---|---|
| `catalog.json` | 版本 7。`ImSakushi/typer-text-detect`（Moji v5，YOLO11s 分割，4 类：气泡里的字、画面上的字、拟声字、物体上的字），固定提交 `f8f6a57bf7bcb895d014e106c485a107a87cbee2`，核对 SHA-256；标 AGPL，不推荐 |
| `comic_translator.py` | 类别名里有 object / sign 的（物体、招牌上的字）算画面上的字，不再当成气泡里的字。新的 `CombinedRegionDetector`：第一个模型的框，加上第二个模型找到而第一个没有的框（同一组里 IoU ≥ 0.5 或一方 70% 在另一方里算重复；第二个的确定框替换第一个的弱框） |
| `pdf_translator.py`、`ocr_server.py`、`BatchOCRManager`、`LANProxyServer` | `second_text_regions_model`：第二个区域模型的文件，空 = 不用 |
| `AppSettings`、`ModelSelection.swift`、`SettingsView` | 设置里漫画一栏新增「第二个找文字区域模型」，从已装的区域模型里选，默认不使用；选的没装或和第一个相同时不起作用 |
| `region_bench.py`（新）、`manga_bench.py` | 只量区域模型：每个手标的字有没有被框出、框落在画面上的有多少；`--regions2` |

### 本机验证（漫画只在本机，测完删除，不入库）
**只看框**：手标的字的文字框有一半以上落在某个区域框里算框出（交集 / 较小的框 ≥ 0.5，和 manga_bench 同一规则）。「落在画面上」= 文字框（不含气泡轮廓框）和所有手标的字、气泡重叠都不到 20%；没人标的字（页码、小注）也算在内，所以是上限。

| 真实 11 页 | 对话 | 旁白 | 拟声字 | 文字框 / 落在画面上 | 每页 | 内存峰值 |
|---|---|---|---|---|---|---|
| RT-DETR（默认） | 55/55 | 28/28 | 8/22 | 123 / 14 | 0.24 秒 | 0.51 GB |
| YOLO26 | 50/55 | 28/28 | 5/22 | 86 / 1 | 0.5 秒 | 3.7 GB |
| koharu | 55/55 | 28/28 | 21/22 | 144 / 6 | 6.9 秒 | 3.5 GB |
| Moji | 55/55 | 28/28 | 22/22 | 112 / 6 | 0.53 秒 | 3.4 GB |
| RT-DETR + Moji | 55/55 | 28/28 | 22/22 | 117 / 14 | 0.77 秒 | 3.7 GB |
| RT-DETR + koharu | 55/55 | 28/28 | 21/22 | 119 / 13 | 6.9 秒 | 3.6 GB |

合成 10 页（拟声字 / 落在画面上）：RT-DETR 17/27、121；koharu 20/27、10；Moji 24/27、1；RT-DETR + Moji 25/27、49。

**完整流程**（加 Hayai 和 LaMa）：

| 真实 11 页 | 对话 | 旁白 | 拟声字 | 读错 | 画面当成字 | 气泡边改动 | 残留笔画 | 每页 | 内存峰值 |
|---|---|---|---|---|---|---|---|---|---|
| RT-DETR | 51/55 | 27/28 | 7/22 | 6 | 9 | 0.67% | 29.1% | 4.2 秒 | 1.0 GB |
| koharu | 52/55 | 26/28 | 15/22 | 7 | 7 | 0.27% | 23.9% | 12.6 秒 | 3.5 GB |
| Moji | 50/55 | 26/28 | 12/22 | 11 | 6 | 0.24% | 26.5% | 4.8 秒 | 3.9 GB |
| RT-DETR + Moji | 51/55 | 27/28 | 12/22 | 9 | 9 | 0.67% | 34.6% | 5.4 秒 | 4.2 GB |
| RT-DETR + koharu | 51/55 | 27/28 | 14/22 | 6 | 9 | 0.67% | 33.5% | 12.6 秒 | 3.4 GB |

合成 10 页（对话 / 旁白 / 拟声字，读错，画面当成字）：RT-DETR 52/24/20，1，1；koharu 51/24/22，3，1；Moji 52/26/24，4，1；RT-DETR + Moji 53/27/24，2，1；RT-DETR + koharu 52/25/22，2，1。

剩下没找到的拟声字（真实页）：Moji 10 个全部已被框出，都卡在读字（3 处整串在一个大框里、方框里找不到单个字形而被丢掉，单个假名如 ズ 按规则不收，あああ 类被 Vision 读成别的假名不重读，ナラ 被 Hayai 读成カラ）；koharu 剩 7 个，2 个没框出。

**速度**：koharu 输入固定 1920×1920（RF-DETR Seg 2XL，附带 300 张遮罩），GPU 约 7 秒/页、只用 CPU 约 26 秒、神经网络引擎约 19 秒；只要方框不要遮罩不变快；会话已复用。完整流程里 12.6 秒含 Vision 和擦字。Moji 用 CPU 和 GPU 一样快（约 0.5 秒），内存峰值却只有 0.86 GB 对 3.4 GB。

## 2026-12-23 · 会话 22：「读小块文字」成为单独的角色，Hayai OCR 2.7 读拟声字和手写字（分支 `claude/crop-reader`）

**动机**：Apple Vision 读不好漫画画面上的拟声字、手写字和网点上的旁白，常读成乱码（プルルルル 读成「石山山」）。以前只有 Vision 一个字都没读出时才再读一次，乱码从不会被重读。主人批准下载 Hayai OCR 2.7 的 ONNX 版（约 199 MB，Apache-2.0）并用真实漫画复测。

### 改动
| 文件 | 改动 |
|---|---|
| `ModelRoles.swift` 等 | 新角色 `recognizeText.cropText`「读小块文字」：可选，ONNX；PDF 翻译和漫画翻译两条流程里排在精细识别之后。可单独装、换、关（关掉时写空值，装新的也不会自动打开）；装上后自动使用。不在首次设置里，设置页漫画一栏能看到和换 |
| `CropReaderFormat.swift`、`crop_reader.py` | 按文件认格式（两个 ONNX 图 + 分词表 + 位置表），同样导出的别的模型不改代码就能替换。读取器自己写：NaFlex 尺寸、位置表重采样、逐步解码、卡住重复时停（单字重复 12 次才算，ゴゴゴゴ 这类不受影响）；置信度为所选字的平均概率。只用 onnxruntime、numpy、Pillow、tokenizers；位置表 `allow_pickle=False` |
| `comic_translator.py` | 只在日文页（Vision 读出 4 个以上假名）用。① Vision 读不出的方框：先让它读，够有把握（≥0.80，弱框 ≥0.92 且要有假名）、字数合框、画面上有相应数量的字形才用，否则照旧走清理后再读和精细识别；② 方框里 Vision 读出的字像乱码（没字、多半是拉丁字母、四字以内全是汉字、同一个非假名字重复）时让它再读，读得不同且有把握才换。读取器报错或没装：和以前完全一样 |
| `plausible_text` | 同一个假名重复（ゴゴゴゴゴゴ）在方框里确实有那么多个字形、且不超过 16 个时不再算瞎编；汉字重复、超长重复仍然拒掉 |
| `catalog.json` | 版本 6。`artsaraiva/hayai-ocr-v2.7-onnx`，推荐，固定提交 `faa0433c8d5150f1745ea1e3b711ecc674498fdc`，4 个文件逐个核对 SHA-256。在线列表搜 hayai、manga-ocr、baberu、PaddleOCR-VL manga、PP-OCRv6 manga；能运行的只有同格式的，其余各写原因（manga-ocr 编码器加解码器分开、PaddleOCR-VL 是整页模型、PP-OCRv6 要配检测和字表、原版权重不是 ONNX），非商用许可的照常标出 |
| `ModelDiscovery.swift` | 这些模型不再出现在「找文字区域」 |
| `ModelRuntimeAdapters.swift` | ONNX 文件在 Hugging Face 缓存里是指向数据块的链接，检查大小时以前量的是链接本身，装 Hayai 时因此报「模型文件不完整」；改为量实际文件 |
| `model_smoke.py` | 新角色的试运行：画「テスト」三个字，要读对才算通过 |
| `pdf_translator.py`、`ocr_server.py`、`BatchOCRManager`、`LANProxyServer` | App 把选中的模型路径传给翻译流程（`crop_reader_model`，空 = 不用） |
| `manga_bench.py` | `--crop-reader` |

### 本机验证（漫画只在本机，测完删除，不入库）
走 App 的安装流程装好 Hayai（暂存、校验值、试运行通过）。找文字区域都用 RT-DETR（ogkalu）；koharu 本机已删，没有测。

| | 改前（main） | 改后，没装读字模型 | 改后，装了 |
|---|---|---|---|
| 真实 11 页：对话 / 旁白 / 拟声字 | 48/55 · 26/28 · 6/22 | 同改前（一字不差） | 51/55 · 27/28 · 7/22 |
| 真实：读错 | 10 | 10 | 6 |
| 真实：把画面当成字 | 9 | 9 | 9 |
| 真实：每页时间 / 内存峰值 | 3.9 秒 / 0.64 GB | 3.9 秒 / 0.66 GB | 4.0 秒 / 0.92 GB |
| 合成 10 页：对话 / 旁白 / 拟声字 | 52/54 · 21/27 · 18/27 | 同改前 | 52/54 · 24/27 · 20/27 |
| 合成：读错 / 当成字 | 6 / 1 | 6 / 1 | 1 / 1 |

改对的：3 处电话铃 プルルルル（原来是「石山山」「70 山吃」「マルル11001D」）、ガポ、はい!!，合成页的ゴゴゴ、ドン、翌朝、東京・新宿。没有一处由对变错。
真实页还剩 15 个拟声字没找到：11 个既没被框出、Vision 也没读到（找文字区域的问题，读字模型帮不上）；3 个框出了但没读出或读错（あああ 被 Vision 读成「あおま」，带假名所以不重读）；1 个（アアア 读成 AAAE）不在任何方框里。试过让不在方框里的乱码也重读，真实和合成页都没有多找对，就没留。

## 2026-12-23 · 会话 21：逐词时间（对齐模型）成为单独的角色（分支 `claude/aligner-role-wt`）

**动机**：Qwen3-ASR 不给逐词时间，区分说话人只能整句标。主人批准下载 Qwen3-ForcedAligner 0.6B 8bit，条件是测出来不比 Whisper 差才用于区分说话人。

### 改动
| 文件 | 改动 |
|---|---|
| `ModelRoles.swift` 等 | 新角色 `speechToText.wordTimes`「逐词时间」：可选，MLX，放在语音模型文件夹；字幕和会议两条流程里排在转写之后、区分说话人之前。可以单独装、换、关（关掉时写空值，安装新的对齐模型也不会自动打开） |
| `catalog.json` | 版本 5。`mlx-community/Qwen3-ForcedAligner-0.6B-8bit`，推荐，固定提交 `0e1a68e91d815300c7c9754b2a7639378b23db15`，核对 `model.safetensors` 的 SHA-256；在线列表按 ForcedAligner / forced-aligner 搜索 |
| `ModelDiscovery.swift` | 对齐模型只列在「逐词时间」，不再出现在「转写」 |
| `LocalModelScanner.swift` | 本机的对齐模型文件夹归到新角色 |
| `SpeechEngine.swift`、`SubtitleManager.swift` | 对齐模型按角色的选择取用；选的没装时仍用以前装过的对齐模型。日语、韩语和「自动」不用对齐（需要运行环境里没有的分词包 nagisa、soynlp），这些任务要区分说话人时仍先用 Whisper |
| `speech_worker.py` | 对齐支持 11 种语言名；超过 5 分钟的片段不对齐（片段本来最长 20 秒）；「自动」时用识别模型报出的语言 |
| `model_smoke.py` | 新角色的试运行（暂存文件夹名是提交号，不能再靠名字判断是不是对齐模型） |

### 本机验证（录音只在本机处理，内容不入库）
走 App 的安装流程装好对齐模型（暂存、校验值、试运行通过）。

| | Whisper | Qwen3-ASR（不对齐） | Qwen3-ASR + 对齐 |
|---|---|---|---|
| 两人轮流说 84 秒：说话人对的时间 | 98.1% | 92.4% | 100% |
| 同上：句子 | 35/36 | 30/36 | 36/36 |
| 字幕时间（中文 6 句）：句首 / 句尾误差中位数 | 0.04 / 0.29 秒 | 0.14 / 0.03 秒 | 0.02 / 0.14 秒 |
| 英 / 法 / 德 句首误差中位数 | 2.58 / 0.04 / 0.02 秒 | 0.16 秒 | 0.00–0.01 秒 |

72 分钟会议：

| | Whisper | Qwen3-ASR + 对齐 |
|---|---|---|
| 转写耗时 | 523 秒 | 453 秒 |
| 内存峰值 | 约 1.3 GB | 4.6 GB |
| 标成「说话人 ?」的时长 | 138 秒 | 44 秒 |
| 说话人轮次 / 其中 3 字以内的短应答 | 140 / 7 | 172 / 11 |
| 和 Whisper 逐词标注一致的时间 | — | 99.3% |

结论：不比 Whisper 差，装了对齐模型时，要区分说话人的中文、英文等任务用 Qwen3-ASR + 对齐。

测试：`swift test` 197 个通过；Python 72 个通过；`ui_lint --check` ok。

### 遗留
- 日语、韩语对齐要装 nagisa / soynlp，没批准，没装。
- 内存峰值 4.6 GB，16 GB 的 Mac 上够用；同时开大的识别模型时会更紧。

---

## 2026-12-23 · 会话 20：默认转写模型换成 Qwen3-ASR 0.6B（分支 `claude/qwen3-asr-default`）

**动机**：主人决定把默认转写模型换成 Qwen3-ASR 0.6B，Whisper 留作退路（会话 17 的对比：AISHELL 错字率 1.6% 对 6.3%）。

### 改动
| 文件 | 改动 |
|---|---|
| `LocalOCR/Resources/models/catalog.json` | 版本 4。新增 `mlx-community/Qwen3-ASR-0.6B-8bit`，标为推荐，固定提交 `89e96d92ba34aca20b3e29fb10cc284097d1219f`，核对 `model.safetensors` 的 SHA-256。Whisper turbo 去掉「推荐」，说明改成“默认模型出错时改用它” |
| `AppSettings.swift`、`AppSettings+TranscribeDefault.swift` | 新增 `defaultTranscribeModel`。没选过转写模型的人：Qwen3-ASR 装好了就用它，没装就用 Whisper，不会指向不存在的模型。选过的不动（`hasChosenTranscribeModel`） |
| `ModelSelection.swift`、`ModelInstaller.swift` | `adoptDefaultTranscribeModelIfUnchosen()`；安装默认模型时，没选过的人自动换过去 |
| `ModelCatalog.swift`、`LocalModelScanner.swift` | 转写的默认 id 改为 Qwen3-ASR；`whisperItems` 只列 whisper.cpp 模型（字幕组件安装要用） |
| `EnvironmentSetupManager.swift`、`OnboardingView.swift`、`ModelsSettingsPage.swift` | 首次配置字幕：先装 whisper-cli 和 Whisper（退路），Python 环境在时再装 Qwen3-ASR，失败不算配置失败。在模型页点 Qwen3-ASR 且还没装 whisper-cli 时，也走这条路，不再用 Whisper 的方式检查 MLX 模型 |
| `SpeechEngine.swift`、`SubtitleManager.swift` | 要区分说话人时需要逐词时间：没装对齐模型的话，只出文字的模型排到 Whisper 后面（这一单用 Whisper）。模型是否带逐词时间从已保存的架构表里读 |
| `speech_worker.py` | 听到 3 秒以上人声却没有任何文字时报失败，App 会改用下一个模型 |
| 测试 | `DefaultTranscribeModelTests`（默认值、目录、选择、说话人排序）、`test_speech_with_no_text_is_a_failure` |

### 本机验证（录音只在本机处理，内容不入库）
走 App 的安装流程装好 Qwen3-ASR（暂存、校验值、试运行通过，39 秒）。

合成语音（macOS 自带的声音，每种语言 3–6 句，错字率按字或词计）：

| 内容 | Whisper turbo | Qwen3-ASR 0.6B |
|---|---|---|
| 中文 | 6.5%（全是数字写法：12% 对 百分之十二） | 0% |
| 中英混说 | 0% | 6.0%（bug→book、issue→一手） |
| 术语表（人名） | 2.2% | 2.2%（不给术语 4.3%） |
| 英语 | 0% | 0% |
| 日语 | 1.5% | 0% |
| 韩语 | 2.3% | 4.7%（3시 写成 삼 시） |
| 法语 / 德语 | 10% / 5% | 0% / 0% |
| 两人轮流说 84 秒：说话人对的时间 | 98.1%（35/36 句） | 92.4%（30/36 句） |

72 分钟会议：

| | Whisper turbo | Qwen3-ASR 0.6B |
|---|---|---|
| 耗时 | 523 秒（之前的记录） | 376 秒 |
| 内存峰值 | 约 1.3 GB | 2.6 GB |
| 连续重复的幻听段 | 7 | 1 |
| 对方完全没出字的片段 | 45 段、278 字 | 39 段、1123 字 |
| 说话人：整句标和逐词标一致的时间 | — | 97.1%；1078 句里 35 句含两个人（共 73 秒） |

结论：Qwen3-ASR 自己不给逐词时间，说话人只能按整句标，短应答会并进别人的句子。所以没装对齐模型时，要区分说话人的任务改用 Whisper；其他任务用 Qwen3-ASR。

测试：`swift test` 194 个通过；Python 71 个通过；`ui_lint --check` ok。

### 遗留
- 补逐词时间要装 Qwen3-ForcedAligner 0.6B（约 1.3 GB），待主人决定；装上后区分说话人的任务也会用 Qwen3-ASR。
- Qwen3-ASR 把数字写成汉字（百分之十二、三点），Whisper 写阿拉伯数字。

---

## 2026-12-23 · 会话 19：真实漫画验证、koharu 版面模型（分支 `claude/manga-erase`）

**动机**：批次 C 只在合成页上测过。主人批准下载真实漫画（测完删除）和 koharu 版面检测模型（试着接入，不改默认）。

### 测试材料（已全部删除，仓库里没有任何页面图）
- 《ブラックジャックによろしく》1、2 卷（佐藤秀峰，按 densho810.com/free 的二次利用条款免费公开）：挑 7 页（网点、竖排气泡、手写拟声字、黑底白字、彩页、英日混排）。
- 维基共享 *Go Go! Encyclopedia Girls*（Masatami 作、Kasuga 画，CC BY-SA 4.0）4 页。另一张 CC0 图是漫画页的插画，不是漫画，没用。
- 11 页共 105 处文字，全部手工标注（文字框、气泡框），共 55 个气泡、28 个旁白、22 个拟声字。

### 改动
| 文件 | 改动 |
|---|---|
| `comic_translator.py` | 新 `RFDETRRegionDetector`：输出 `dets` + `labels` 的 RF-DETR 检测模型（如 koharu）按输出形状自动识别；从模型旁的 `config.json` 读类别名和每类阈值；文字 / 拟声 / 气泡分别对应现有的区域类型，分格不用；低于阈值 0.1 以内的文字框作弱框保留。 |
| `swift/translated_pdf.swift` | 擦字三处修正：① 文字框就是整个圆气泡时，只看气泡中间判断底色（原来四角落在深色头发上，判成深底，字没擦）；② 拟声字、标题这类带反色描边的字，描边一起擦（原来只擦黑芯，白边留下字形）；③ 平涂黑底上的拟声字贴着分格白边时，底色按框内和四周一致的颜色判断（原来判成白，字没擦、字母的洞被涂白）。②③ 只用于拟声类，③ 只在周围不是网点时用。 |
| `download_model.py`、`Models/ModelInstaller.swift`、`ModelCatalog.swift`、`CuratedModelCatalog.swift`、`ModelUpdateChecker.swift` | 目录条目可以固定提交（`revision`）、写每个文件的 SHA-256（不符就停止安装）、从另一个仓库取固定提交的小文件放在模型旁（`extraFiles`，也核对 SHA-256）。固定了提交的模型不再提示「仓库有新版本」。目录校验拒绝不是提交号的 revision、长度不对的校验值、带 `..` 的路径。 |
| `catalog.json`（版本 3） | 新增 `erdeneetemp/koharu-layout-highres-onnx`（找文字区域，可选，不是默认）：固定提交 a5818861，`model.onnx` SHA-256 b2f8807d…2ea；类别表取自原版 `mayocream/koharu-layout-highres` 提交 68077eb 的 `config.json`（SHA-256 ef4697d1…c29）。ONNX 版的权重和原版 safetensors 逐个核对一致（440 个张量完全相同，其余是 Q/K/V 拆分、常量化和只在训练时用的头）；opset 17，只有标准算子，没有外部数据文件。 |
| `scripts/manga_bench.py` | 真实页可以标气泡框（边线 = 气泡框里文字框以外的深色像素）；残字只算认出了的文字；结果里附最终的块。 |
| 测试 | 新 `tests/test_region_detectors.py`（假 RF-DETR 会话：类别映射、信箱缩放还原、弱框、无框文字）、`tests/test_download_model.py`（固定文件参数）；`ModelDiscoveryCoverageTests` 加固定提交 / 校验值 / 额外文件的往返和拒绝。 |

### 实测：11 页真实漫画（认出 / 总数；改前 = dd06268）
| 设置 | 气泡 | 旁白 | 拟声 | 读错 | 误报 | 气泡边线被改 | 周围画面被改（像素/页） | 残字 | 秒/页 | 峰值内存 |
|---|---|---|---|---|---|---|---|---|---|---|
| 改前 RT-DETR + LaMa | 47/55 | 26/28 | 6/22 | 9 | 7 | 11.8% | 18,711 | 28.9% | 4.0 | 0.5 GB |
| 改后 RT-DETR + LaMa | 48/55 | 26/28 | 6/22 | 10 | 9 | 0.67% | 2,807 | 29.3% | 4.4 | 0.6 GB |
| 改前 RT-DETR + 不擦字模型 | 47/55 | 26/28 | 6/22 | 9 | 7 | 12.2% | 19,421 | 26.3% | 1.4 | 0.6 GB |
| 改后 RT-DETR + 不擦字模型 | 48/55 | 26/28 | 6/22 | 10 | 9 | 0.67% | 3,452 | 29.2% | 2.7 | 0.6 GB |
| 改后 YOLO26 + 不擦字模型 | 47/55 | 24/28 | 6/22 | 8 | 5 | 0.26% | 1,112 | 25.9% | 2.3 | 3.8 GB |
| 改后 koharu + 不擦字模型 | 50/55 | 25/28 | 7/22 | 12 | 5 | 0.27% | 1,323 | 13.7% | 11.6 | 3.1 GB |
| 改后 koharu + LaMa | 50/55 | 25/28 | 7/22 | 12 | 5 | 0.27% | 1,104 | 13.8% | 14.0 | 3.1 GB |
| 改后 不用区域模型 | 42/55 | 20/28 | 0/22 | 14 | 2 | 0.11% | 973 | 22.2% | 1.0 | 0.3 GB |

改前的残字低，是因为它把整块框（连同气泡边线、周围画面）一起抹掉；改后只擦笔画。时间含 Apple 文字识别；koharu 用 CoreML，首次加载要编译约 1 分钟。

合成页（10 张，同会话 18）改后数字不变：RT-DETR + LaMa 52 / 21 / 18、边线 0%、周围 2,505 像素/页；koharu 51 / 20 / 18、边线 1.6%、周围 2,896、12 秒/页。普通文档 3 页：文字以外改动 0 像素。

### 常见失败
- 空心描边的片假名「プルルルル」（电话铃，6 处）：RT-DETR 和 koharu 都框到了，Apple 识别读成无关的字（「石山山」「セニシニ」），一致性检查拦不住，所以算读错；擦字照常。
- 毛笔写的大拟声字（「うあああ」）：框到了但读错；字和尖叫气泡的边连在一起，只擦掉一部分。
- RT-DETR 的竖排框常常不包含第一个字（「プ」），那个字留下。
- koharu 把维基页的标题、作者行、许可证行合成一块；YOLO26 漏掉 2 个旁白。
- 彩页标题跨在黑色页边和画面之间，擦掉后留下淡淡的字形。

### koharu 建议
认出的气泡最多、残字最少（13.7%，RT-DETR 29%）、误报和边线改动和 YOLO26 一样低，拟声多认 1 个；代价是每页约 11 秒（RT-DETR 约 3 秒）、内存 3 GB。作为可选模型加入，默认仍是 RT-DETR，由主人决定。

### 遗留
- 读错主要在空心字和手写拟声字，需要更强的识别（精细识别模型只在 Apple 什么都没读到时才用，读出乱字时不会再交给它）。
- 只测了 11 页、两部作品。

---

## 2026-12-23 · 会话 18：漫画擦字与网点上的文字（批次 C，分支 `claude/manga-erase`）

**动机**：主人指出两个问题：译文底下的白框盖住气泡边线；网点纸上的拟声词、旁白认不出来。先量出原因，再按模块化、可回退的方式改：擦字只动文字笔画，不管选了哪个文字区域模型、擦字模型选不选都能用；认不出的文字沿识别链往下交给下一个模型，宁可漏一个拟声词也不把画当字。

### 查到的原因
- **白框**：旧的擦字把整个气泡框（再外扩 6 像素）当一块补；保护边线的搜索只从裁剪框外沿开始，边线在框内 6 像素处，于是被抹掉；网点上补成一块平灰矩形；黑底旁白框被整个擦白。
- **认不出**（RT-DETR，改前）：没认出的 11 个拟声词里 9 个是区域模型没框、Apple 文字识别也没读到，2 个有框但没读出字；旁白类似（3 个都没有，2 个有框没读出，2 个读错）。后面的筛选没有丢东西。

### 改动
| 文件 | 改动 |
|---|---|
| `swift/translated_pdf.swift` | `analyzeAndClean` 换成 `eraseText`：在文字框附近找出墨迹（深色或浅色，分开连通），只有落在文字框里、不碰裁剪边、不是外框（细环）、不是整块底色、不是网点大小的才算字；只擦这些笔画外扩 2–3 像素和白边；用周围底色补（平涂或渐变用调和插值；网点、排线有擦字模型就用模型，没有就从整页找最像的纹理块复制）。补丁只有被擦的像素不透明，边线、尾巴、旁边的画都不动。气泡框其实只是文字框时（YOLO 等模型）不再缩小文字框，首尾字也擦掉。拟声词的文字框放宽，斜体粗描边能擦干净。 |
| `comic_translator.py` | 区域模型低于阈值 0.1 以内的「无框文字」也留着当候选（只在 Apple 识别读得清、置信度 ≥ 0.6 时采用，不交给精细识别）。框里 Apple 读不出字时：先去网点、调对比、反色、转正（±25°、±40°）再读；再读不出且是可靠的框，交给所选精细识别模型，原图和去网点图各读一次，两次一致、字数和框大小相符、框里确有字形、没有表格标记才采用。整页被 Apple 合成一块的文字（无区域模型时常见）按位置拆回小块。被画面挡住、确实没字的框（平网点、细排线）不再重读，每页最多重读 24 个框。 |
| `ocr_mlx.py` | 新 `recognize_crop`：精细识别模型读一小块图，限 96 个词元。 |
| `ocr_server.py`、`pdf_translator.py` | 翻译导出时把所选精细识别模型交给上面的重读（引擎选「只用 Apple」时不用）；和整页识别共用同一个已加载的模型、同一把锁。 |
| 测试、脚本 | 新 `tests/test_comic_hard_text.py`（13 项：误读过滤、排线不算字、两次读不一致丢弃、弱框不进精细识别、整页大块拆分）。新 `scripts/manga_samples.py`（合成测试页：5 种气泡形状、白 / 灰 / 粉 / 渐变 / 网点底、黑白网点 / 排线 / 渐变背景、竖横排日文和英文、旋转斜切的黑 / 白 / 空心拟声词、黑白旁白框）、`scripts/manga_bench.py`（认出、读错、误报、边线和周围画面被改的像素、残字、每页耗时、丢在哪一步）、`scripts/document_erase_check.py`（普通文档的表格线、底色框、标题栏、图表）。前后对比图在 `docs/manga-erase-c/`。 |

### 实测（10 张合成页：54 个气泡、27 个旁白、27 个拟声词；全部是合成页，没有用真实漫画）
| 设置 | 认出：气泡 / 旁白 / 拟声 | 读错 | 误报 | 边线被改 | 周围画面被改（像素/页） | 残字 | 秒/页 |
|---|---|---|---|---|---|---|---|
| 改前 RT-DETR + LaMa | 52 / 20 / 16 | 4 | 1 | 19.2% | 85,582 | 24.4% | 7.1 |
| 改后 RT-DETR + LaMa | 52 / 21 / 18 | 6 | 1 | 0% | 2,505 | 15.0% | 7.8 |
| 改后 RT-DETR + 不擦字模型 + 精细识别 | 52 / 21 / 18 | 6 | 1 | 0% | 2,362 | 13.6% | 5.3 |
| 改前 YOLO26 + 不擦字模型 | 50 / 19 / 15 | 5 | 1 | 0.12% | 6,458 | 22.6% | 2.3 |
| 改后 YOLO26 + 不擦字模型 | 50 / 19 / 15 | 5 | 1 | 0% | 1,302 | 13.6% | 2.7 |
| 改前 不用区域模型 | 39 / 16 / 5 | 25 | 0 | 7.0% | 59,483 | 20.6% | 0.8 |
| 改后 不用区域模型 | 45 / 17 / 10 | 12 | 0 | 0% | 2,699 | 16.0% | 1.4 |

唯一的误报（p06 把画里一笔读成「く」）改前就有。普通文档（3 页：标题栏、段落、灰底注释框、表格、柱状图）：文字以外被改的像素从每页约 2,500 降到 0，表格线不再断，残字比例相同。

### 遗留
- 拟声词仍有 9 个认不出：7 个区域模型没框、Apple 也没读到（多是空心描边字、密网点上的小字），2 个有框没读出。精细识别（PaddleOCR-VL）在这些框上要么读不出、要么读出与图无关的字，被一致性检查挡掉，所以这组测试里它没多认出字。
- 残字 13–16% 主要是文字框没盖到的字（贴着气泡边的字、旋转的拟声字外缘）。灰网点气泡的底补得偏亮、粗网点上补出的纹理偶尔看得出来。
- 只在合成页上测过；没有下载真实漫画。

---

## 2026-12-23 · 会话 17：更多语音识别引擎（批次 B，分支 `claude/speech-engines`）

**动机**：转写一栏原来只能用 whisper.cpp，Qwen3-ASR、SenseVoice、FireRedASR2、Parakeet 等都标「暂不支持」。按模块化原则加一个 MLX 语音适配层，换模型不影响字幕、会议功能，失败时退回上一个模型、再退回 whisper.cpp。同时按主人要求，把标「可用」的模型真下载下来试跑，判断错了就改判断规则。

### 改动
| 文件 | 改动 |
|---|---|
| `speech_worker.py`（新） | 通过 mlx-audio（0.6.9，MIT，锁定 `>=0.6.9,<0.7`，不动 mlx / mlx-lm / mlx-vlm）运行语音模型。支持哪些结构从本机安装的包读出（`--list-types`），不写死。自带能量 VAD 切段（超过 20 秒在最安静处再切），进度行、可取消；术语表在模型接受时交给模型（Qwen3-ASR 的 hotwords 等），否则只在识别后纠错；逐词时间用引擎自带的（Parakeet），没有就用已装的 Qwen3-ForcedAligner 对齐，再没有就按整句。输出 srt / vtt / txt，以及和 whisper.cpp `-ojf` 同形的 json，说话人标注不用改。 |
| `Subtitle/SpeechEngine.swift`（新）、`SubtitleManager.swift` | 转写改成一条链：选中的模型 → 上一个模型 → whisper.cpp（默认模型优先）。每一步失败都提示并换下一步，取消直接停。whisper.cpp 的参数和输出不变。 |
| `Models/ModelDiscovery.swift`、`ModelCatalog.swift`、`ModelInstaller.swift`、`LocalModelScanner` | MLX 语音模型按 config 的 `model_type` 对照本机语音包判断；声明了包里没有的结构（如 Fun-ASR 的 `funasr`）判为暂不支持，不再按名字猜；Whisper 的 MLX 版写明「用 whisper.cpp 运行」。下载后整理成 `models/组织--名字` 文件夹，旧的保留为上一个版本。没写许可证的模型显示「许可证未注明」，Ultralytics YOLO 权重标 AGPL，都不当默认推荐。 |
| `catalog.json`（版本 2）、`CuratedModelCatalog.swift` | 新增「已知问题」：在本机试过但跑不了的模型按名字标暂不支持并写原因（DeepFill v2 的 ONNX 导出缺运算；RT-DETRv4 Manga109 的类别是人物 / 台词 / 分格，App 会把人物当气泡）。 |
| `Models/ModelInstaller.swift`（`ModelTrialRecord`） | 用户下载后试运行失败的模型记在本机，列表里改显示「在本机试运行没通过」和原因，不再反复建议下载；以后装成功就清掉记录。 |
| `comic_translator.py` | RT-DETR 检测器按模型声明的固定输入尺寸缩放（如 1280×1280），不再一律 640。 |
| `UI/Settings/ModelsSettingsPage.swift` | 语音行写明术语表和逐词时间各是怎么处理的；对齐模型标「辅助模型」；标签区分「本机试运行通过」和「在线找到 · 按文件判断」；列表按已装、专用、通用排，通用看图模型前加一句说明。 |
| 测试、脚本 | 新 `SpeechEngineTests.swift`（11 项）、`tests/test_speech_worker.py`（10 项）；新 `scripts/speech_benchmark.py`：错字率、速度、峰值内存、时间轴误差。 |

### 实测（本机 16 GB，均在本机运行，未上传任何内容）
AISHELL-1 测试集 20 位说话人各 10 句，共 200 句、20.9 分钟，拼成一段录音（句间 0.8–2 秒停顿）。错字率按全文去标点计。另用一段会议录音的前 15 分钟只测速度和内存，内容不入库。

| 模型 | 错字率 | 速度（耗时 / 音频时长） | 峰值内存 | 句首 / 句尾误差中位数 | 会议 15 分钟：耗时 · 内存 |
|---|---|---|---|---|---|
| Whisper large-v3-turbo q5_0（现默认） | 6.3% | 0.08 | 1.3 GB | 1.87 / 5.21 秒 | 83 秒 · 1.3 GB |
| Qwen3-ASR 0.6B 8bit | 1.6% | 0.08 | 3.4 GB | 0.48 / 0.54 秒 | 68 秒 · 2.2 GB |
| Qwen3-ASR 1.7B 8bit | 1.1% | 0.13 | 4.8 GB | 0.48 / 0.54 秒 | 137 秒 · 3.8 GB |
| SenseVoice Small | 2.1% | 0.04 | 3.5 GB | 0.48 / 0.54 秒 | 11 秒 · 5.6 GB |
| FireRedASR2-AED | 0.5% | 0.27 | 7.9 GB | 0.48 / 0.54 秒 | 1030 秒 · 11.7 GB |

MLX 各模型的时间轴误差相同，因为句子边界来自同一个 VAD 和对齐模型，测的是这条流程而不是模型本身。默认模型没改。

抽查 17 个标「可用」的模型（真实下载并走 App 的试运行）：14 个通过；DeepFill v2（缺运算）、Fun-ASR-Nano（结构不支持）改判断为暂不支持；RT-DETRv4 Manga109 修了输入尺寸后能跑，但类别对不上，标为已知问题。在线统计（可用 / 暂不支持，按家族）：转写 130 / 96，区分说话人 4 / 28，文字区域 15 / 9，擦字补画 9 / 43。覆盖对照：区分说话人 94/94 = 100%，转写 177/200 = 88%（漏的是打包仓库和 Higgs-Audio 语音生成），其余 100%。

### 遗留
- 批次 C：两个漫画问题（见会话 18）。
- 默认转写模型是否换成 Qwen3-ASR 0.6B 待主人决定。FireRedASR2 和 SenseVoice 的许可证在页面上未注明或写 other，只能自己下载。
- Parakeet 只认英文，中文测试没意义，没列入对比。

---

## 2026-12-23 · 会话 16：模型列表补全（批次 A，分支 `claude/model-discovery`）

**动机**：主人指出「修补图片 2/2」一栏只有两个已装模型、无从更新，担心用户在外面找到更好的模型、列表不全会损害 App 的权威性。改为按任务在线发现各类模型，由文件和模型结构判断能否运行，不再靠手写名单。符合模块化（每类独立发现、更新）与合作性（换厂商、换版本都走同一套暂存、试运行、回退）。

### 改动
| 文件 | 改动 |
|---|---|
| `Resources/models/catalog.json`（新）、`Models/CuratedModelCatalog.swift`（新） | 内置推荐模型从 Swift 代码挪到带版本号的 JSON（只有数据），另含每类的搜索词和筛选规则。启动时从公开仓库 main 分支拉最新版，校验格式（schema、角色、运行方式、正则、推荐数）后才采用，失败就用内置副本。`build.sh` 把它打进两个 App。MI-GAN（`andraniksargsyan/migan`）重新列出，并写明网点纸上不如 LaMa 漫画版。 |
| `Models/ModelDiscovery.swift`（新）、`Models/ModelCatalogDiscoveryService.swift`（重写） | 按任务查 Hugging Face（标签、pipeline、关键词、分页，不限 mlx-community），同时最多 6 个请求，遇到限流不重试。每个模型由文件布局、config 的 `model_type`（对照本机 mlx-vlm / mlx-lm 实际支持的结构，`model_smoke.py --list-architectures` 读出）判断：可用 / 暂不支持（写原因：GGUF、PyTorch、给 NVIDIA 显卡的 GPTQ/AWQ、扩散模型要多少内存、需要另一种语音引擎……）/ 许可证受限 / 需要登录申请。量化版和转传合成一个家族。结果缓存在本机，每天打开模型页时最多自动刷新一次；读不全的类别会提示列表可能不完整。 |
| `onnx_inpaint.py` | ONNX 擦字模型不再只认 LaMa 和 MI-GAN 两种写法：从模型读输入名、形状、NCHW/NHWC、单输入 4 通道；数值范围（0–1、-1–1、0–255）、遮罩哪个值表示要擦、是否先挖空，第一次用时拿一张已知图片各试一遍、选还原最好的，按模型文件记住。AOT-GAN、MAT 这类导出也能用。 |
| `Models/ModelInstaller.swift` | 新 `LocalModelFetcher` / `startLocal`：本机的模型文件或文件夹也走同样的暂存、试运行、回退。 |
| `UI/Settings/ModelsSettingsPage.swift` | 同一模型的不同大小 / 压缩 / 上传者合成一行，右侧「N 个版本」菜单切换；默认显示前 15 个家族，可「显示全部」；每类末尾折叠的「暂不支持 · N 个」，每个写原因，可打开页面；类别角标改为「已装 N · 可用 M」（真实数目）；顶部显示列表更新时间；搜索框可「在 Hugging Face 上搜」；「添加模型」接受仓库名、链接、本机文件或文件夹（可选文件），先判断类别和能否运行再下载或导入。发现的模型说明改为事实（谁上传、格式、许可证、更新日期），去掉“一键安装”之类的话；标签换行显示，不再把名字挤掉。许可证受限的模型不标「本机推荐」。 |
| 主窗口 | 会议录制的录制模式、批量识别的识别引擎 / 输出位置、视频字幕的翻译方式 / 输出位置，五处分段选择改成选项按钮。 |
| 测试 | 新 `ModelDiscoveryCoverageTests.swift`（15 项）：每类多家厂商、没见过的名字只要结构支持就显示「可用」、各种不支持的原因、许可证、家族合并、清单校验、链接解析、本机文件夹。Python 新增 3 项擦字校准测试。新脚本 `scripts/model_coverage_report.py`：按任务独立查 Hugging Face，对比 App 读到的列表，列出漏掉的。 |

### 实测（联网，本机 mlx-vlm 0.8.1 · mlx-lm 0.32.2）
可用 / 暂不支持（按家族）：精细识别 202 / 225，版面 3 / 23，文字区域 18 / 9，本机翻译 118 / 25，转写 101 / 113，找语音 2 / 20，区分说话人 3 / 11，擦字补画 10 / 43。对照报告：HF 各任务热门模型中，App 看到的比例为精细识别、版面、文字区域、翻译、找语音、擦字 100%，转写 88%（漏的多是 TTS 或打包仓库），区分说话人 54%（已补 sortformer / titanet 搜索词）。

### 遗留
- 批次 B：Qwen3-ASR、SenseVoice、FireRedASR2、Parakeet 等语音引擎（现在列为暂不支持）。批次 C：两个漫画问题。
- 扩散类擦字（SD / FLUX Fill / PowerPaint 等）只列出，不运行。

---

## 2026-12-23 · 会话 15：设置页细节对齐（计划第 4 步，分支 `claude/settings-polish`）

**动机**：把设置页剩下的细节统一：只读的数值集中放进一块面板，二到四个选项的选择改成同一种选项按钮，卡片标题下加一句用途、主操作放右上角，去掉卡片套卡片。不改任何设置的作用和存储值，不动主窗口。

### 改动
| 文件 | 改动 |
|---|---|
| `LocalOCRCore/UI/DesignSystem.swift` | 新组件 `ReadoutPanel` / `ReadoutRow`（左标签右数值，路径和数字等宽，无边框，圆角 10，深色模式比卡片暗、浅色模式淡淡带主题色）。新组件 `OptionButtons` 和 `OptionButtonStyle`（未选：中性底 + 细边；选中：勾号 + 主题色淡底 + 主题色边和字；窄宽度自动换行；按钮可用键盘聚焦；选中项带读屏的“已选中”）。选中文字按 WCAG 计算加深（浅色）或提亮（深色）到至少 4.5:1；黄色主题色直接当字只有约 1.5:1。`SettingsCard` 增加 `subtitle`（一句用途），右上角的 `accessory` 不再被挤压。 |
| `UI/Settings/SettingsView.swift` | 通用：「这台 Mac」改成数值面板（芯片与内存、计算方式、四个组件是否就绪），「重新检查」移到卡片右上角；「更新」右上角是「检查更新」，版本和升级方式进面板；「文件位置」「备份与迁移」加用途说明。外观：外观模式、按钮悬停动效改成选项按钮；控制中心的预览区和组件库是页面上的卡片，统一成平面卡片样式。识别：「模型内存」当前状态进面板，「释放内存」放右上角；各卡加用途说明。翻译：字幕翻译方式改选项按钮；翻译记忆的数量进面板，刷新 / 清空放右上角；测试结果用内嵌面板。字幕：保存位置、大模型校对、模型来源改选项按钮。局域网：开关放右上角，地址和访问码进面板，「换一个访问码」挪到访问码那一行；上传文件夹进面板，打开 / 更改放右上角。 |
| `UI/Settings/ModelsSettingsPage.swift` | 「全部模型」顶部加模型文件夹和已占用空间面板；四个类别按钮改用选项按钮样式（原来是整块黄色底配白字，对比度不够，窄窗口时还会挤变形），可换行。 |
| `UI/Settings/LexiconBrowserView.swift` | 「每个模型的提示名额」选模型改选项按钮。 |
| `LocalOCRLite/LiteSettingsAndOnboardingView.swift` | Lite 设置卡片改用同一个 `SettingsCard`（原来是自己画的小标题），卡片标题和文案改成和完整版一致的白话（去掉“零本地大模型”“无模型原生支持”等）；行改用 `SettingsRow`；外观模式、悬停动效改选项按钮；「这台 Mac」和「更新」用数值面板，「检查更新」放右上角；备份加用途说明；状态行改用 `StatusLine`。 |
| `scripts/ui_lint.py`、`.agents/rules/macos-swiftui-hig.md` | 规则里写进数值面板、选项按钮、卡片标题和“卡片里不再套卡片”；lint 新增：设置页里出现 `.pickerStyle(.segmented)` 就报错。 |
| 测试 | 新 `ReadoutAndOptionLayoutTests.swift`：440 / 900 宽、深浅色、中英文下检查标题与说明不重叠、右上角控件不压文字、面板不溢出、标签不压数值、选项按钮不重叠且不出界；各种系统主题色（黄色在内）的选中文字对比度都 ≥ 4.5:1；8 张新快照，深色快照会检查确实有浅色文字。原有卡片快照因标题结构变化重新录制。 |

### 没改的
- 主窗口里也有分段选择（会议录制的录制模式、批量识别 2 处、视频字幕 2 处），按要求没动。
- 词库的分区列表和“我的词库”列表选中时是整条主题色底配白字，这是列表选中样式，不属于选项按钮，没改。

---

## 2026-12-22 · 会话 14：字幕区分说话人（分支 `claude/speakers`）

**动机**：「区分说话人」角色此前只是「即将支持」。按主人的要求接入 FluidAudio（离线说话人区分），并解决试跑里发现的三个问题：一个词被拆给两个人、「哦，好」这类短应答认错人、同一个人被拆成几个人。符合模块化 / 合作性：模型在模型页可下载、试运行、更新、删除、回退；失败或没装时字幕照常生成，只是不标说话人并提示。

### 改动
| 文件 | 改动 |
|---|---|
| `swift/speaker_diarize/`（新） | 独立小工具 `speaker-diarize`（`check` / `diarize` / `embed`，每次输出一行 JSON）。FluidAudio 用 `fetch_fluidaudio.sh` 按标签 v0.18.8 浅克隆到 `vendor/` 并核对提交哈希 7e73ea3；只开 `Diarizer` trait。单独进程：模型出问题不会拖垮 App。工具自己加载模型文件，从不联网下载。 |
| `build.sh`、`Setup/EnvironmentSetupManager.swift` | 构建时编译 `bin/speaker-diarize` 并打进 App 的 `runtime/bin`（编译失败只警告，字幕不标说话人）；首次启动随其他工具复制到运行目录。 |
| `Subtitle/SpeakerAttribution.swift`（新） | 逐词对齐：读 whisper `-ojf` 的逐 token 时间（拼回被拆开的 UTF-8 汉字，丢掉特殊 token），按重叠分给说话人，孤立小词跟随两边，按停顿 / 标点 / 段首成短语后整体投票。短应答：在上一个、上上一个说话人之间用声纹比，再加「应答多半来自听的人」的先验；同一人话没说完时偏向接着说；差距不够就标「说话人 ?」不乱猜。合并：只在声纹很近且样本足够时合并；人数只作提示，允许更宽松地合并到这个数，不强行凑。字幕行在说话人变化处、按最近的断句点拆开，每行带「说话人 N：」。 |
| `Subtitle/SpeakerDiarizer.swift`（新） | 调用小工具、整条流程、`SpeakerJob`（选中的模型失败自动换上一个版本，再失败就不标并提示）、`<名>.speakers.json` 记住改过的名字。 |
| `Subtitle/SubtitleManager.swift` | 开关打开时 whisper 多输出逐词 JSON，转写后区分说话人，在纠错 / 校对之后、翻译之前改写 srt / vtt / txt / ass。开关关闭时流程和输出跟以前完全一样。 |
| `Models/ModelCatalog.swift`、`ModelRoles.swift`、`ModelRuntimeAdapters.swift` | 新条目「pyannote Community-1 说话人区分」（FluidInference/speaker-diarization-coreml，约 21 MB，Core ML），角色可选「不使用」。Core ML 适配器认识「一个文件夹里四个模型」的格式；试运行真的跑一次小工具。`ModelEntry.attribution` 显示「模型来源」（CC-BY-4.0 署名）。 |
| `Models/ModelInstaller.swift` | 修复：huggingface_hub 2.x 把大文件放在整个缓存共用的 `hub/blobs/xx/…`，以前只搬了仓库文件夹，链接断了。现在一起搬过去；被替换下来的旧版本把链接改成绝对路径，仍能回退。 |
| `Settings/AppSettings.swift`、`SettingsBackupCodec.swift` | `subtitleSpeakerLabels`（默认关）、`subtitleSpeakerCount`（0 = 人数不限），导出 / 导入设置包含它们。 |
| UI | `SpeakerLabelsControl`（新）：「区分说话人」开关 + 大概人数 + 模型没装时「去下载…」。放在会议录制页、字幕页；菜单栏会议小组件的菜单里有「字幕区分说话人」。模型页显示模型来源。字幕编辑器：说话人一栏（每人行数），改名（全文件一起改，可撤销），合并到另一个人，「说话人 ?」行可以直接选是谁。 |
| Lite | Lite 没有转字幕，所以没有这个功能；模型页照旧标「完整版可用」。 |
| 测试 | `SpeakerAttributionTests.swift`：token 拼字、对齐、孤立词、短应答（听者先验 / 上两个人 / 长停顿 / 没声纹）、合并（同一人拆开 / 相似的两个人不合并 / 人数提示 / 小簇）、拆行与时间、改过字后的对齐、英文标签、编辑器改名与合并、模型条目与署名、设置备份、共用 blobs 的安装与回退。另有三个需要环境变量才跑的：真实录音、真实下载安装、App 完整字幕流程。 |

### 结果（12-16 那段 73 分钟的录音，只记数字）
- 区分耗时约 29 秒，峰值内存约 424 MB。
- 识别出 5 个说话人；合并前后都是 5 个（谈话时长 35.7 / 3.9 / 2.5 / 2.1 / 1.8 分钟）。按内容看每个小簇是不同的人在各自时段做报告，所以不合并是对的。选「约 4 人」时会把最接近的两个合成一个。
- 14588 个词里 462 个（3.2%）标为不确定，留给编辑器里点「是谁？」。
- 用 App 的完整流程（带静音跳过和本次用的词）重跑整段：约 7.7 分钟，2063 行字幕，43 行（2.1%）标「说话人 ?」，没有出现提示。第一次完整跑时标签明显错位，原因是开了静音跳过后 whisper 只把整段时间对回了原音频，逐词时间还停在去掉静音后的时间上；现在逐词时间超出所在整段时按比例摊回整段（`WhisperWordTimings.placeInSegment`，有测试）。
- 缺少小工具时整段照常出字幕、不标说话人、模型提示里说明原因（已实测）。
- whisper 的 DTW 逐词时间（`-dtw`）在这个版本给出的都是 -1，没有用，改用 token 自带的时间。
- 只有这一段多人录音，参数没有第二段样本验证，默认值都取得偏保守。

### 遗留
- 只有一段多人样本；更多录音后再看短应答和合并的阈值。
- 系统声音 / 麦克风分轨没有用来辅助区分（不在这次范围）。
- 说话人模型漏掉的、夹在别人长段发言里的极短应答（如一声「哦」）仍会跟着长段发言的人，只能在编辑器里改。

---

## 2026-12-22 · 会话 13：模型整顿第 2 批，漫画两个角色各有第二个选择（分支 `claude/model-roles-2`，已合入 main）

**动机**：第 1 批之后，「找文字区域」和「擦字补画」仍然各只有一个可下载的模型，不符合「每个角色都能换模型」的基调。这一批给这两个角色加了能真正跑起来的候选，把模型说明改成白话，并在一张漫画样张上把整条链路的每种组合都跑了一遍。

### 改动
| 文件 | 改动 |
|---|---|
| `comic_translator.py` | 检测器按导出的输入和输出自动选择：RT-DETR（原来的）和 YOLO 类（YOLOv5 / v8 / v11 / 端到端 YOLO26，类别名从模型元数据读，按名字归到气泡 / 气泡里的文字 / 拟声字，画格框忽略）。动态尺寸的导出按元数据里的训练尺寸缩放。 |
| `onnx_inpaint.py`（新） | ONNX 擦字：LaMa 类（固定 512、0–1 浮点）和 MI-GAN 类（任意尺寸 uint8）两种输入方式；黑白页只保留补画结果的亮度，避免偏色。`--serve` 模式常驻，按行处理请求。 |
| `swift/translated_pdf.swift` | 新增 `ImageInpainter` 协议；`.onnx` 模型用 `OnnxServerInpainter`，它调用 `onnx_inpaint.py --serve`，整次合成只加载一次模型；Core ML 的 LaMa 不变。新参数 `--inpaint-python`、`--inpaint-script`，由 `pdf_translator.py` 传入。 |
| `model_smoke.py` | 擦字角色的 ONNX 模型用真实擦字试运行。 |
| `Models/ModelRoles.swift`、`ModelCatalog.swift` | 擦字补画接受 ONNX。新条目：找文字区域 + YOLO26（Kiuyha/Manga-Bubble-YOLO，`onnx/yolo26s.onnx`）、comic-text-detector（mayocream/comic-text-detector-onnx）；擦字补画 + LaMa 漫画版（mayocream/lama-manga-onnx）。`ModelEntry.licenseNotice`：YOLO26 标「AGPL」（模型元数据写明 Ultralytics AGPL-3.0），comic-text-detector 标「许可证待确认」（原项目代码 GPL-3.0）；这两个永远不推荐、不出现在首次引导、不作默认。所有模型说明改成白话，去掉 CoreML / ANE / GPU / NPU，大小里的「+ ANE」去掉。 |
| `Models/ModelRuntimeAdapters.swift`、`LocalModelScanner.swift` | 能找到放在下一层文件夹里的 ONNX 文件（如 `onnx/yolo26s.onnx`）。 |
| `UI/Settings/ModelsSettingsPage.swift` | 许可证受限的模型显示橙色「需自行下载 · AGPL / 许可证待确认」，下载前弹窗说明，可以先打开模型页面。 |
| 其他文案 | 字幕、环境安装、首次引导、漫画进度里提到 CoreML / GPU / NPU 的地方改成白话。 |
| 测试 | Swift：每个角色至少两个选择、受限模型不被推荐、说明里没有术语、下一层文件夹里的 ONNX；Python `tests/test_model_adapters.py`：三种 YOLO 输出格式、RT-DETR 识别、两种擦字输入。 |

### 候选对比（M 系列 16 GB，合成漫画样张 1200×1700：网点、渐变、斜线、气泡、拟声字、直排旁白，共 10 处文字）
**擦字补画**（9 处，用真实文字遮罩，和没有文字的原图比；PSNR 越高越好）
| 模型 | 擦字区 PSNR | 平均误差 | 残留 | 每处耗时 | 结论 |
|---|---|---|---|---|---|
| LaMa（Core ML，现有） | 22.2 dB | 8.5 | 0.4% | 0.78 s | 保留，推荐 |
| LaMa 漫画版（ONNX） | 21.6 dB | 9.9 | 0.7% | 2.15 s | 进目录（可选）。样张是合成的，真实漫画上可能更好 |
| MI-GAN（ONNX，andraniksargsyan/migan） | 14.5 dB | 25.2 | 4.3% | 0.26 s | 不进目录：在网点和渐变上留下明显的字影，原图还偏黄。权重已删除，适配器保留，手填仓库仍可安装 |
| 参考：OpenCV Telea（不是模型） | 11.5 dB | 37.6 | 5.6% | — | — |

**找文字区域**（整页一次，取 3 次平均）
| 模型 | 找到 | 多余框 | 耗时 | 说明 |
|---|---|---|---|---|
| 漫画气泡与文字检测（RT-DETR，现有） | 7/10 | 4 | 0.23 s | 唯一能分出气泡、气泡里的文字和拟声字的 |
| YOLO26s | 5/10 | 1 | 0.54 s | 只找文字框；漏了网点上的旁白和拟声字 |
| comic-text-detector | 5/10 | 0 | 0.25 s | 只找文字框，没有误报 |
Carve/LaMa-ONNX（通用版）和 Koharu YOLO26（AGPL）没有下载：前者被漫画版替代，后者和 YOLO26s 重复。

**全链路**：样张做成 PDF，跑「识别（PaddleOCR-VL + 版面）→ 找文字区域 → 翻译（Hy-MT2）→ 擦字 → PDF + CBZ」，检测器 4 种（RT-DETR / YOLO26 / comic-text-detector / 不用）× 擦字 3 种（LaMa / LaMa 漫画版 / 不用）共 12 种组合全部成功出 PDF 和 CBZ。看到的现有问题（和这次换模型无关，没改）：
- RT-DETR 检测时气泡用白色矩形填充，会盖住气泡边线。
- 拟声字和网点上的旁白没被识别，所以不会翻译；只找文字框的两个检测器在这张图上的效果和「不用」一样。

### 保留的下载（`~/OCR/models/hub`）
- `mayocream/lama-manga-onnx` 约 208 MB、`Kiuyha/Manga-Bubble-YOLO`（只有 `onnx/yolo26s.onnx`）约 20 MB、`mayocream/comic-text-detector-onnx` 约 95 MB，合计约 323 MB。
- MI-GAN（约 28 MB）对比后已删除。

### 验证
- `swift test` 132 个通过；`ui_lint --check` 通过；Python `unittest` 40 个通过；四个候选模型的 `model_smoke.py` 都通过；`build.sh` 安装到 `~/Applications/LocalOCR.app`。
- 模型页离屏截图（浅色，英文界面）：许可证标签和说明正常。深色模式的离屏截图文字不显示，是截图方式的问题，没有在真实窗口里看。

### 遗留
- 「找文字区域」目前没有许可证宽松、又能分出气泡的第二个模型。
- MLX 版 MI-GAN 需要第三方 Swift 包，没有接入。
- 还没有接入 FluidAudio。
- `~/OCR` 主目录在另一个线程的分支上，切回 main 之前新的 Python 文件在那里不生效。

---

## 2026-12-21 · 会话 12：模型整顿第 1 批，按能力和角色管理模型（分支 `claude/model-roles`，已合入 main）

**动机**：用户发现「漫画视觉」里只有两个模型且都已下载，违反 App 的基调「模块化 + 合作性」：每类模型都能单独管理、单独更新，换版本、换参数、换厂商都不影响功能，模型之间能组合，更新失败要自动回退。这一批把模型管理从「按页面分类」改成「按能力和角色」，并给安装、更新、加载都加上回退。

### 结构
- 4 种能力：识别文字、翻译、语音转文字、修补图片；8 个角色：精细识别、版面分析、找文字区域、本机翻译、转写、找出有人说话的片段（VAD）、区分说话人（即将推出）、擦字补画。
- 5 种运行方式：MLX、whisper.cpp、Core ML、ONNX、系统自带。每种有一个适配器：认格式、检查文件、取要加载的文件、用小样本试运行。
- 功能 = 角色链：漫画 / PDF 翻译 = 找文字区域 → 精细识别 → 翻译 → 擦字补画；字幕 / 会议 = VAD → 转写（→ 区分说话人）。可选角色没有模型时跳过，用原来的简单方法。

### 改动
| 文件 | 改动 |
|---|---|
| `Models/ModelRoles.swift`（新） | `ModelCapability`、`ModelRole`、`ModelRuntime`、`ModelFeature`（角色链）、`ModelSource`。 |
| `Models/ModelCatalog.swift` | `CatalogModelItem`、`WhisperCatalogItem`、隐藏的 VAD 合成一个 `ModelEntry`；系统自带也作为条目（Apple Vision 文字识别、Apple 翻译，不能删除）；VAD 加入目录（Silero v6.2.0 / v5.1.2）。删掉 `ModelDownloadCategory`。 |
| `Models/ModelRuntimeAdapters.swift`（新）+ `model_smoke.py`（新） | 四个适配器；MLX / ONNX 用 Python 试运行，whisper.cpp 用 whisper-cli 跑一段生成的音频，Core ML 编译后用空白输入跑一次。去掉写死的 `detector.onnx`、`LaMa.mlpackage` 文件名。 |
| `Models/ModelInstaller.swift`（新，替代 `ModelDownloadManager`） | 下载到暂存目录 → 试运行 → 原子替换；旧版本移到 `models/previous/`（语音模型在 `~/Transcribe/models/previous/`），在模型页显示为「上一个版本」，可改回、可删。试运行失败就丢掉新文件，原来的不动，并说明原因。手填的 HF 仓库先看文件格式，没有适配器的显示「本 App 暂不支持这种格式」。 |
| `Models/ModelSelection.swift`（新） | 每个角色的选择（沿用原来的设置键，新增找文字区域 / 擦字补画 / VAD / 区分说话人）和「上一个模型」；`ModelResolver`：选中的 → 上一个版本 → 系统自带 → 跳过，回退时在模型页顶部提示。 |
| `Models/LocalModelScanner.swift`、`ModelStorageManager.swift` | 扫描结果按角色和位置（下载 / 本地目录 / 上一个版本 / 语音目录）；删除按位置分派。 |
| `Models/ModelUpdateChecker.swift` | 按角色检查；直系匹配支持 whisper ggml 名称和 Silero；没有版本号的仓库（ONNX / Core ML）比较仓库提交。 |
| OCR、批量、字幕、局域网、Python（`comic_translator.py`、`pdf_translator.py`、`ocr_server.py`） | 都经 `ModelResolver` 取模型路径；Python 端不再自己找模型文件，改为接收路径（空 = 不用）。加载失败时 OCR 先换上一个版本重试，再交给 Apple Vision。 |
| `UI/Settings/ModelsSettingsPage.swift`（新） | 模型页重写：顶部「正在使用的模型」按能力分组 8 行，每行一个选择器（可选角色有「不使用」）和「用在：…」；下面「全部模型」4 个能力分页带数量，每个角色一组：系统自带在最前，然后是模型，最后是上一个版本；每行标运行方式；一组超过 8 个才显示筛选；每组「检查更新」，每个能力「全部更新」。一张卡片里用分隔线，不再卡片套卡片。 |
| `SettingsView`、首次引导、字幕窗口、主窗口 | 改用新的类型；漫画翻译卡片显示两个角色当前用的模型并跳到模型页。 |
| Lite 设置 | 新增「使用的模型」卡片：同样 4 种能力 8 个角色，只读，显示系统自带的模型，其余标「完整版可用」。 |

### 验证
- `swift test` 129 个测试通过（新增 `ModelRolesTests` 9 个：角色映射、每个角色的选择键、适配器认格式和检查文件、更新试运行失败后旧版不动、更新成功保留上一个版本、不支持的格式被拒、加载失败回退链、whisper / Silero 直系匹配）；Python 33 个测试通过；`ui_lint --check` 通过。
- 实际模型试运行：漫画检测器（ONNX）、Hy-MT2（MLX 翻译）、PP-DocLayoutV3 都通过。
- 模型页离屏截图检查：深色 / 浅色 × 中文 / 英文 × 4 个分页。

### 遗留
- 这一批没有加新的候选模型（找文字区域、擦字补画各只有一个），也没有接 FluidAudio。
- 设置里的 Python 运行目录 `~/OCR` 是 git 仓库时 App 不会同步脚本；那个目录目前在另一个分支上，切到 main 后 `model_smoke.py` 和新的漫画 / PDF 参数才会生效。
- 目录里部分模型说明仍有 CoreML / ANE 字样（原有文案），下一批整理。

## 2026-12-21 · 会话 11：页面对齐彻查、设置卡片改为平面样式（分支 `claude/project-thread-97htsx`，已合入 main）

**动机**：用户指出主窗口「会议录像与录音」列表和侧边栏贴在一起，要求彻查是小 bug 还是整体问题；并建议设置里的 Liquid Glass 卡片改成主窗口那种更顺眼的样式（参考 ~/HY 的 Playfolio 设置预览）。模型整顿和说话人分离选型由另一个任务负责，这里没有运行 FluidAudio。

### 原因
- 会议列表：B4 时批量脚本给这个 ScrollView 又加了一层 `.macOSScrollGutter(leading: 0, trailing: 12)`，叠在原来的 `leading: 20` 之前；SwiftUI 里内层的 contentMargins 生效，左边距变成 0。长截屏预览窗口（`ScrollCaptureController`）有同样的叠加；Lite 设置页原本就叠了两层。lint 只检查「有没有」留白，没检查「有几层」，布局测试只测组件不测页面，所以都没抓到。
- 整体：页面标题用 24pt 边距、滚动内容用 20pt，所有页面的卡片都比标题左移 4pt。

### 改动
| 文件 | 改动 |
|---|---|
| `LocalOCRCore/UI/DesignSystem.swift` | `DS.Space.page = 24`；`DS.Surface`（fill 0.05 / stroke 0.08）；`.cardSurface()` 平面卡片；`.pageScrollGutter(bottom:)` 页面滚动边距（左右 24，与标题对齐）；`SettingsCard` 从 `.glassEffect(.clear)` 改为 `.cardSurface()`。 |
| 设置、主窗口、批量、字幕、会议录制、首次引导、Lite（主窗口和设置） | 页面滚动视图统一用 `.pageScrollGutter`；删除三处叠加的留白；手写的「0.05 底色 + 0.08 描边 + 14 圆角」换成 `.cardSurface()`；设置模型页、首次引导、Lite 设置里的静态玻璃面板改成平面卡片。 |
| `scripts/ui_lint.py` | 新规则：`gutter-stacked`（同一视图连续两个滚动留白）、`gutter-zero-leading`（左边距 0）、`glass-static`（玻璃只允许在 HUD、菜单栏弹窗、提示条、截屏浮层等 `GLASS_OK` 文件里）；`pageScrollGutter` 视为合格留白。设置侧边栏搜索结果的 0 边距加了 allow（侧边栏自己有内边距）。 |
| `Tests/DesignSystemLayoutTests.swift` | 新测试 `pageTitleAndScrolledCardsShareOneEdge`：440/900 宽下，页面标题文字和滚动区里的列表行、设置卡片左边缘一致，右侧留 24pt；8 张截图重录为平面卡片。 |
| `.agents/rules/macos-swiftui-hig.md` §5 | 写明页面边距和卡片表面规则。 |

### 验证
- `swift test` 120 个测试通过；`ui_lint` 0 处；`build.sh` 安装。实机：会议录制页列表与上方卡片左边对齐；设置各页卡片为平面样式。

## 2026-12-20 · 会话 10（续 2）：用户确认的医学纠错写入词库

- 用户确认会议字幕里的错字，通过 `LexiconStore.learnCorrection` 写入「学到的纠错」（资料库 `Learned Corrections.json`）：造膜→造模、超生→超声、传戴→传代、心试→心室、HU→HE、小米→小鼠、大米→大鼠。写入时 App 已退出，避免状态被覆盖；写入前备份了资料库和 `lexicon_state.json`（本机临时目录）。验证：截图识别纠错器把测试句全部改对；字幕纠错条目里都带上了错写。
- 那份 72 分钟会议字幕按这 7 条规则替换了 16 处（替换前的版本另有备份）。
- `LexiconStore.subtitleCorrectionEntries`：别名去重（学到的错写会同时出现在条目和统计里，之前会重复）。
- 说话人分离：用户认为线上会议普遍是混成一路的声音，要求把单声道说话人分离作为重点。候选 FluidAudio（Swift/CoreML，Apache 2.0）、pyannote community-1（CC BY 4.0，需同意条款）、sherpa-onnx + 3D-Speaker。实测需要编译运行下载的第三方代码，等用户同意。

## 2026-12-20 · 会话 10（续）：用 72 分钟真实会议录音实测，整理字幕输出（分支 `claude/project-thread-97htsx`，已合入 main）

**动机**：用户给了一段多人会议录音（`~/Documents/LocalOCR Meetings/Meeting-2026-12-16_02-29-06.m4a`，72 分 36 秒）让我实测。

### 实测结果（修改前）
- 用时 8 分 46 秒（large-v3-turbo q5，约 8 倍速），1,957 条。
- 问题：中文里 308 个英文逗号；30 条以「,」开头（如「,好。」）；9 条超过 15 秒、最长 48.8 秒（一条里塞了好几句）；医学术语错字较多（造膜→造模、超生→超声、传戴→传代、心试→心室、HU→HE 等，「小米/大米」可能是「小鼠/大鼠」）；没有说话人。
- 录音左右声道完全相同（录制时系统声音和麦克风已经相加），这段录音无法按声道分「我 / 对方」，只能等第 4 步的说话人分离模型。第 3 步需要改录制：麦克风另存一份。
- 进度显示：转写开始后一直显示「准备音频…」，因为转写阶段从进度 10 开始而判断写成了 ≤10。

### 改动
| 文件 | 改动 |
|---|---|
| `Subtitle/SubtitleTidy.swift`（新） | whisper 输出 .srt 后统一整理：中文行里的 , ? ! : ; 改成全角（1,000、3:30 和英文短语「Hello, world」保留）；去掉句首标点和空字幕；超过 7 秒或 30 个汉字（英文 84 字符）的字幕按句号、问号、逗号拆开，时间按字数分配，首尾时间不变。中文与否按语言设置，自动检测时看汉字比例。 |
| `Subtitle/SubtitleManager.swift` | 繁转简之后调用整理；若同时导出了 .vtt / .txt，用整理后的字幕重写；进度 `pct < 10` 才算「准备音频」。 |
| `Tests/SubtitleTidyTests.swift`（新） | 标点、数字列表与千分位、长句拆分与时间、英文不动、空字幕，4 个测试。 |

### 整理后的效果（同一份字幕）
- 2,044 条；英文逗号 308 → 5（都是「NP1,300」这类无法判断的数字）；句首标点 31 → 0；超过 30 字 43 → 1；超过 15 秒 9 → 3（剩下 3 条是一句话跨过长时间静音，如「没有声音了吗」15.7 秒，不是文字太多）。
- 用户文件夹里那份 .srt 已换成整理后的版本，原版备份在本机临时目录。

### 验证
- `swift test` 119 个测试 / 21 组通过；Python 测试通过；`ui_lint` 0 处；`build.sh` 安装。

## 2026-12-20 · 会话 10：原计划第 2 步，会议录制「同时生成字幕」（分支 `claude/project-thread-97htsx`，已合入 main）

**动机**：计划第 2 步。会议录制以前只录音视频，要转字幕得手动送到字幕页再点开始；用户希望在菜单栏弹窗里有个开关（默认开），录完自动出字幕。

| 文件 | 改动 |
|---|---|
| `Settings/AppSettings.swift`、`SettingsBackupCodec.swift` | 新设置 `meetingAutoTranscribe`（`localocr.meetingAutoTranscribe`，默认开）；备份里是可选字段，旧备份恢复时当作开。 |
| `Tools/MeetingRecorderService.swift` | `onRecordingSaved` 回调（停止录制、文件保存后调用）；`subtitleFile(for:)` 找录音旁边同名的 .srt/.vtt/.ass/.txt；`setStatusMessage`；新类型 `MeetingTranscriptionProgress`。 |
| `App/AppLifecycle.swift` | 设置开着时，保存的录音直接 `subtitleManager.addInputs([url], autoStart: true)`；队列正在跑时会排在后面（队列循环会接着处理新排进来的）。状态栏写「已保存：…，正在转成字幕」。 |
| `Subtitle/SubtitleManager.swift` | `progressLabel(for:lang:)`：等待转字幕 / 准备音频… / 转字幕 N% / 转字幕失败（悬停看原因）。 |
| `UI/MeetingRecorderWorkbenchView.swift` | 录制选项里加「录完自动转成字幕」勾选 + ⓘ；录音行：排队或转写中显示进度，完成后「转字幕」变成「字幕」按钮（打开字幕校对窗口，带上录音以便单句重识别），失败时可再点「转字幕」。「转字幕」现在直接开始，不再跳到字幕页。 |
| `UI/PopoverWidgetChrome.swift`、`MenuBar/StatusPopoverView.swift` | 弹窗会议录制组件（大尺寸）加「字幕」胶囊开关，开时高亮；小尺寸和胶囊尺寸右键可开关「同时生成字幕」。Lite 不传开关（没有语音识别），不显示。 |
| `UI/Main/MainWindowView.swift` | 接上进度和打开校对窗口。 |
| `Tests/MeetingTranscriptionTests.swift`（新） | 默认开并能记住、备份字段、队列进度文字、找同名字幕、保存回调，5 个测试。 |

### 验证
- `swift test` 115 个测试 / 20 组通过；Python 测试通过；`ui_lint` 0 处；`build.sh` 安装；Lite 编译通过。
- 实机：会议录制页出现勾选；对已有的 48 秒录音点「转字幕」，行内依次显示「准备音频…」→ 完成后变「字幕」，在录音旁生成 `Meeting-2026-12-12_10-00-41.srt`，点「字幕」打开校对窗口，三句英文字幕正常。
- 没有实机验证：真的录一段会议后自动转写（需要录音权限，没有替用户录）；菜单栏弹窗里的「字幕」胶囊（只编译）。

## 2026-12-20 · 会话 9：B4 排版与界面整改 + B1–B4 收尾（分支 `claude/project-thread-97htsx`，已合入 main）

**动机**：用户指出说明文字和色条挤在一起等大量排版问题，要求先给方案、彻底解决并保证以后不再犯（方案见 Claude Doc https://claude.ai/artifact/SrAtLFBbnLhWwfcAThEgDk），并在回到原计划前给 B1–B4 收尾。

### 排版系统与检查
| 文件 | 改动 |
|---|---|
| `LocalOCRCore/UI/DesignSystem.swift`（新） | 间距 4/8/12/16/24、圆角 6/10/14、说明最宽 560pt、说明与下方元素最小间距 6；组件 SettingsCard / SettingsRow / HelpText / InfoButton（ⓘ，悬停 0.3 秒显示、点击固定，`InfoPopoverCenter` 保证同时只开一个）/ StatusLine / QuotaBar / TagLabel / GroupDivider / CappedWidth / `.insetPanel()` / `.searchHighlight()`；`LayoutProbe` + `.probe(name)` 供测试记录组件位置。 |
| `LocalOCR/scripts/ui_lint.py`（新，build.sh 和 Python 测试都会跑） | 检查字号、间距、圆角、宣传词（全 App 所有中文字面量）、①–⑥ 编号、普通界面里的术语（MLX/ANE/token/SQLite/CoreML）、超长说明（中文 >40 字、英文 >90 字）、@State、ScrollView 留白（按右括号找结尾）。基线从 1,212 处降到 0，零容忍；个别行可写 `// ui-lint: allow <理由>`。 |
| `Tests/LocalOCRTests/DesignSystemLayoutTests.swift`（新） | 440/900 宽 × 浅/深色 × 中/英文：说明与色条间距 ≥6、内容在标题下 ≥12、标签不压控件、说明宽度 ≤560、不溢出；8 张截图对比（`Tests/Snapshots`，`UPDATE_SNAPSHOTS=1 swift test` 重录；串行、预热、空白图直接失败、不一致时把新图写到 TMPDIR）。故意把 QuotaBar 间距改成 2 验证过：两类测试都会失败。 |
| `.agents/rules/macos-swiftui-hig.md` §5 | 写明以上规则。 |

### 界面与文案
- 全部设置页、主窗口、菜单栏弹窗、字幕/批量窗口、首次启动引导、Lite 改用共用组件；长说明移进 ⓘ；「一键/极速/超强/满血/热驻」等全部清掉；MLX/ANE/SQLite 等不再出现在普通界面。领域词库各层名称去掉 ①–⑥。
- `HardwareProfile.optimizationDetail`（ⓘ 里的「这台 Mac」说明）改成平实说法，不再出现 NAX/ANE/VLM/LaMa。
- 首次启动引导窗口限宽 640–880、高 580–900（`windowResizability(.contentSize)`），恢复或放大窗口时不再横跨整屏（实机打开为 880 宽）。

### ⌘F 设置搜索
- `UI/Settings/SettingsSearch.swift`（新）：每张卡片一条索引（中英标题 + 关键词，领域词库各层单独一条）；多词同时匹配，标题命中靠前。
- `SettingsView`：左栏顶部搜索框，⌘F 聚焦；输入后左栏换成结果（标题 + 所在页），↑↓ 选、回车跳、Esc 清空；跳转时切到对应页（词库层需要时自动打开「显示全部六层」），滚到该卡片并描边 1.6 秒。状态放在 `UIInteractionState`（`settingsSearchQuery` / `settingsSearchSelection` / `settingsScrollTarget` / `settingsHighlight`）；只有焦点用 `@FocusState`。

### 局域网访问码
- `LocalOCRCore/Network/LANAccessGate.swift`（新）：6 位数字（系统安全随机数）；`LANProxyServer` 在每个连接的第一个请求头到达后先判断，未通过就不连后端：无码或错码 → 401 输入页（手机友好，中英双语）；地址里带 `?code=` 且正确 → 303 去掉 code 并设 Cookie（30 天、HttpOnly、SameSite=Lax）；Cookie 正确 → 放行。比较用定长时间比较。
- `AppSettings`：`lanAccessCode`（首次启动生成）、`lanRequireAccessCode`（默认开）。设置页「需要访问码」开关 + ⓘ + 显示访问码 + 「换一个」；改动后若服务在运行会自动重启。二维码、「复制地址」「在浏览器打开」都带访问码（`LANProxyServer.shareURL`）。
- `Tests/LANAccessGateTests.swift`（新，7 个测试）：无码、正确码去掉参数并设 Cookie、错码、Cookie 名前缀不能冒充、输入页转义路径、码格式、请求头完整性。
- 实机：开启服务后 curl 无码 401、错码 401、正确码 303 + Set-Cookie、带 Cookie 200（44 KB 页面）；关闭后连接拒绝。

### 右键 / 拖放
- `LocalOCRCore/UI/ItemActions.swift`（新）：`fileItemActions`（打开结果 / 在 Finder 中显示结果 / 打开原文件 / 在 Finder 中显示原文件 / 复制路径 / 移出列表；整行可拖出结果文件，没有结果时拖出原文件）和 `textItemActions`（复制 / 复制译文，可拖出文字）。
- 批量 OCR 和视频字幕的队列行用 `fileItemActions`（运行中不能移出）；主窗口「最近识别记录」用 `textItemActions`。识别结果正文保持可选中文字，不加拖动（否则拖选文字会变成拖动）。

### 验证
- `swift test` 110 个测试 / 19 组全部通过；Python 测试通过；`ui_lint --check` 0 处；`build.sh` 安装到 `~/Applications/LocalOCR.app`。
- 实机：设置页逐页、主窗口三页、外观预览、首次启动引导；⌘F 搜「翻译记忆」回车跳到翻译页最底部的卡片并描边；局域网访问码见上。

### 遗留问题（B1–B4）
- 没有实机验证：触控板左右滑动本身、词库树方向键、队列行右键菜单（当时队列为空）、真实菜单栏弹窗（只看了设置里的预览）、Lite 只编译未运行。
- 截图测试只覆盖共用组件，没有覆盖整页；整页仍靠 lint + 人工看。
- 局域网输入页是 LocalOCR 自己的页面，Python 后端的网页本身没有「退出」按钮；换访问码即让所有设备重新输入。
- 主窗口没有 ⌘1…⌘4 切页（⌘1 已被「打开主窗口」占用），设置窗口也没有；之后可以统一规划快捷键。

## 2026-12-20 · 会话 8（续）：B3 引导、三件事视图、词库树的 macOS 操作（分支 `claude/project-thread-97htsx`）

**动机**：用户觉得「六层」太陌生，希望默认只讲「这次用的词 · 常用领域词 · 自动纠错」三件事，并有一个可以重看的引导；另外希望交互更像 macOS，比如词库树很深时用触控板左右滑动查看。

| 文件 | 改动 |
|---|---|
| `UI/Settings/LexiconBrowserView.swift` | `LexiconBrowserState` 加 `showAllLayers`（存 UserDefaults `lexicon.showAllLayers`，默认关）、`guideStep`、`guideSeen`（`lexicon.guideSeen`）。左栏默认只显示 这次用的词 / 常用领域词 / 自动纠错（`LexiconSection.simpleTitle`、`simpleLayers`）；「自动纠错」页在简单视图里把后置纠错池和学到的纠错放在一起。左栏底部加「显示全部六层」勾选和「再看一遍介绍」。预算条的色块和图例在简单视图里跳到对应的三类页面（`openTier`），图例用大白话名称。正文里的 ①–⑥ 编号全部换成名称。 |
| `UI/Settings/LexiconGuideView.swift`（新） | 三步介绍（sheet）：示意图「这次用的词 + 常用领域词 → 模型提示（名额有限）→ 识别结果 → 自动纠错」，当前步骤高亮；跳过 / 上一步 / 下一步 / 开始使用，Esc 与回车可用。第一次打开领域词库时自动弹出一次。 |
| `UI/Settings/LexiconTreeSection.swift` | 词库树改回所有层级放在一条横向滚动条里：触控板双指左右滑（或 Shift + 滚轮）浏览，打开新文件夹时自动滑到最新一列（`ScrollViewReader`），上方路径仍可点。键盘：↑ ↓ 在同一列移动，→ 进入子文件夹，← 返回上一层，空格勾选或取消当前文件夹。右键菜单：文件夹（勾选整个 / 取消整个 / 拷贝名称），词条（勾选、钉住、拷贝、加到这次用的词）。 |
| `UI/Settings/LexiconLibrarySections.swift`、`LexiconSourcesSection.swift` | 文案去掉 ④ 等编号。 |

### 验证
- `swift test` 100/100，Python 测试通过，`build.sh` 安装。
- 实机：第一次进领域词库弹出介绍，三步都能翻；关闭后左栏只有三项；常用领域词里依次打开 医学医药 › 医学 · 中文，最左一列自动滑出视野并出现横向滚动条，路径显示 全部 › 医学医药 › 医学 · 中文。
- 没有实机验证：触控板滑动手势本身（自动化工具只能发竖向滚动），键盘方向键。

---

## 2026-12-20 · 会话 8（续）：B1 分层词库源（分支 `claude/project-thread-97htsx`）

**动机**：用户反馈词库源全是中文、没有「大包裹包小包裹」、要像模型管理那样按厂家和筛选来管。用户决定：新建公开仓库 LocalOCR-Lexicons 放整理好的词库（更新不跟 App 发版）；医学之后先做计算机、法律、金融；MeSH、IATE 这类不能转发的来源由用户点击后从官方地址下载到本机整理。

### 新仓库 `wenkaijie27-rgb/LocalOCR-Lexicons`（公开，本地克隆在 `~/OCR/LocalOCR-Lexicons`，已加入 .gitignore）
- `scripts/build.py` + `domains.py` + `wikidata.py` + `zh_names.py`：从 Human Disease Ontology（CC0）和 Wikidata（CC0）生成分层词库，每个领域按 10 种语言（zh en ja ko fr de es pt it ru，四个模型共同支持的语言）各出一个包 `packs/<domain>/<lang>.json`，格式就是 App 已有的 `StoredTermPackPayload`（entry 带 `path` 文件夹和 `targets` 其他语言译名，`weight` = Wikipedia 语言版本数，用于排序）。
  - 医学：疾病（DO 树，去掉「解剖部位疾病」一层，3 级）、药物（ATC 两级，中文组名手工对照）、症状与体征 / 检查与治疗 / 解剖（Wikidata 上的 MeSH 树号 P672）、专科。中文 7,687 词。
  - 计算机：编程与软件、系统与网络、算法与数据结构、人工智能、硬件。中文 3,642 词。
  - 法律：罪名、法律部门与原则、合同与程序、机构与职业、中国法律（用简称，如「民法典」）和行政法规。中文 1,269 词。
  - 金融：金融工具、市场与指数、机构、会计与经济、货币、税与保险。中文 1,332 词。
  - 中文标签：繁体转简体（含台湾/香港用词），去掉维基百科式消歧义后缀「K (编程语言)」；某语言没有文件夹名时，词放到上一级文件夹。
  - 查询分两步（先取 id 和语言版本数，再分批取标签），结果缓存在 `build_cache/`；大类用 `P279/P279?` 两级，避免「医疗操作」混进音乐流派、「合同」混进硬币这类深层子类污染。
- `catalog.json`：40 个分层包 + `third_party.json`（原来 App 内置目录里的 24 个第三方词表）。

### App
| 文件 | 改动 |
|---|---|
| `Subtitle/TermPackModels.swift` | 目录项加 `provider` / `domain` / `folders`（文件夹词数预览），`kind == "tree"` 为分层包；`remoteURL` 改为新仓库的 `catalog.json`；`languageName`、`preferredLanguages`（界面语言 + 字幕语言 + 翻译目标语言 + 英文）。已装包记录 `kind`。 |
| `Subtitle/TermSourceImporters.swift`（新） | 搜狗 `.scel` 解析；MeSH 描述符 XML 流式解析（按树号建文件夹，同义词作纠错别名，只取解剖/疾病/药物/技术/精神/现象/卫生保健）；TBX 流式解析（IATE 导出，按领域分文件夹、每种语言一个包）；GitHub 仓库扫描（一次 API 调用列出所有词典类文件）。 |
| `Subtitle/TermPackManager.swift` | 链接安装和文件导入改为按字节读（支持 .scel）；`downloadMeSH()` 从 nlmpubs.nlm.nih.gov 下载 `descYYYY.xml`（依次试明年、今年、去年）后在本机整理成 `mesh-en`；`importTBX`；`installRepoFiles`。 |
| `Lexicon/LexiconStore.swift` | 分层包安装后**不勾选任何词**，提示去词库树勾文件夹；专业程度对分层包恒为 1；`selectedCount(inPack:)`。 |
| `UI/Settings/LexiconSourcesSection.swift` | 词库源页重排：筛选卡（搜索、10 种语言多选，默认只显示用户用到的语言，分类）→「LocalOCR 整理的分层词库」（每个领域一张卡：说明、许可、顶层文件夹词数、展开看全部二级文件夹、按语言一行安装/去勾选文件夹/更新）→「从官方网站下载到本机整理」（MeSH 一键下载整理，IATE 打开官网 + 导入 TBX）→「其他开源词表」→「从 GitHub 仓库、链接或文件安装」（填仓库地址找出全部词典文件，勾选后批量安装）。 |
| `UI/Settings/LexiconTreeSection.swift` | 词库树只显示最深两列，上方加可点击的路径（全部 › 医学医药 › 医学 · 中文 › 疾病），深层文件夹不再被挤出视野；词条右侧的译名改为显示翻译目标语言（没有则英文）。 |
| `Resources/lexicon/term_sources.json` | 换成新仓库的 `catalog.json`。 |
| `Tests/TermSourceImporterTests.swift`（新） | MeSH 树、TBX 多语言、.scel、GitHub 地址解析、新目录字段与语言偏好，5 个测试。 |

### 验证
- `swift test` 100/100，Python 测试通过，`build.sh` 安装。
- 实机：词库源页按领域显示，默认只列中文和英文；安装「医学 · 中文」得到 7,642 词、未勾选；「去勾选文件夹」打开 医学 · 中文 › 解剖 / 疾病 / 检查与治疗 / 药物（ATC 分类）/ 症状与体征 / 专科，进入疾病后看到 传染病、肿瘤与细胞增殖疾病、心血管疾病 等。

### 遗留
- MeSH 一键下载（约 300 MB）和 IATE 导入没有在实机上跑完整流程，只有单元测试覆盖解析。
- 词库质量：法律「罪名」、计算机「计算机硬件」仍有少量不相干的词（Wikidata 分类本身的问题），可在 `domains.py` 里继续加 `drop` 规则。
- B3 引导和默认隐藏「六层」还没做。

---

## 2026-12-20 · 会话 8：B2「这次用的词」输入和用量（分支 `claude/project-thread-97htsx`）

**动机**：用户反馈本次专属词的写法让人困惑（用什么分隔、中文还是英文标点、「错=>对」怎么敲），写多了也不知道超没超；顶部预算条颜色太艳。方案文档 https://claude.ai/artifact/YRB1qZ3ZzNwEfwf792wjkz ，用户决定从 B2 开始（之后 B1 → B3 → B4）。

### 改动
| 文件 | 改动 |
|---|---|
| `LocalOCRCore/Lexicon/SessionTermsCodec.swift`（新） | 读写 `subtitleCustomHotwords`：分隔符认 换行 , ， ; ； 、 | ｜ tab 和 / ／；空格只在挨着中日韩文字时才分（Apple Intelligence、iPhone 16 Pro 不拆）；纠错箭头认 => ＝＞ -> → ⇒ = 等；箭头前只取紧挨着的那个词作错写法（「小温/温开杰/温凯街=>温开杰」= 两个词 + 一条纠错）；旧说明里的示例「错=>对」被原样写进去时忽略。写出时一行一项，纠错写成 `错=>对`。 |
| `Subtitle/SubtitleTermProcessor.swift` | `parseCustomHotwords` 改用上面的解析，纠错按正确写法归组。所有用到本次专属词的地方（字幕、会议、OCR、翻译、局域网）一起生效。 |
| `LocalOCRCore/UI/SessionTermsEditor.swift`（新） | 共用的「这次用的词」组件：一个词一块（点一下改、× 删、拖动排序、空输入时按删除键删最后一块），输入时遇到分隔符自动成块、粘贴自动拆；未提交时显示「按回车添加 N 个」预览；纠错单独一栏（听错成 / 识别成 → 改成，左边可写多个）；每个模型的提示名额条（约 X / 180 token，竖线标出这次用的词的份额，超份额变赭黄、放不下变赤陶色并列出放不下的词，放不下的块显示为虚线框）；可切换看全部模型（文档精识别若是 PaddleOCR-VL 显示「不用提示词」，翻译显示「按段落带入」）。`.compact` 样式是一行摘要 + 弹出完整编辑器。`LexiconPalette`：按用户网站强调色定的淡雅配色（石板蓝 #6b7c93、赭黄 #b3873f、灰紫、沙色、赤陶，带深色模式对应色）和每层的大白话名字。 |
| `UI/Settings/LexiconBrowserView.swift` | 本次专属词卡片换成新组件，标题改「这次用的词」；预算条换新配色，段间留缝，悬停高亮该段并在条下显示「层名 · N 个词 · 约 X token · 占 Y% · 前 6 个词」，右侧显示「已用 X / 180 token」。 |
| `UI/Subtitle/SubtitleWindowView.swift`、`UIInteractionState` | 字幕窗口的单行输入框换成新组件的紧凑样式。 |
| `UI/MeetingRecorderWorkbenchView.swift`、`MeetingRecorderService.swift`、`MainWindowView.swift` | 会议录制工作台加「这次用的词」（与字幕共用同一份；Lite 不显示，因为 Lite 不转字幕）。 |
| `Tests/LocalOCRTests/SessionTermsTests.swift`（新） | 6 个测试：各种分隔符、空格规则、各种箭头、示例「错=>对」被忽略、往返序列化与别名归组、放不下的词是列表末尾。 |

### 验证
- `swift test` 95/95 通过（视觉冒烟测试的 2 秒计时在满负载下偶发失败一次，单独重跑通过）；Python 32/32 通过；`build.sh` 安装。
- 实机点检：用户「会议」场景里照旧说明写的「…/宋俊鹏/错=>对」此前被误解析成 7 条「X → 对」的纠错，修正解析后显示为 6 个词块；输入「房颤，Apple Intelligence；PPI 电生理」得到 4 块；添加「温凯街、文凯杰 → 温开杰」得到两条纠错；超过 25% 份额时条变赭黄并提示借用；字幕窗口紧凑样式显示「60/180」。测试后已把用户的原文恢复。

### 遗留
- 预算条悬停用条下方的说明行显示（没有浮动气泡），后台点检工具无法模拟悬停，未截图确认。
- 左侧仍是六层列表和 ①–⑥ 编号，按计划在 B1/B3 改成默认三件事。

---

## 2026-12-19 · 会话 7：全面修复 A1–A7（交互审查报告里的问题）（分支 `claude/project-thread-97htsx`）

**动机**：用户看过 App 后指出：词库层级对用户不可见、预设只能删不能改且看不到文件、删除无确认、1.8 万词无法全选、医学只有一个来源等。先做一轮全面修复（审查报告 https://claude.ai/artifact/GsGse4FMVvJ34uW21thBpy ，计划 A1–A7），用户验收后再回到原计划第 2 步起。

### 改动
| 文件 | 改动 |
|---|---|
| `LocalOCRCore/Library/UserLibrary.swift`（新） | 资料库根目录 `Application Support/LocalOCR/Library/`（`Scene Presets/`、`My Lexicons/`、`Term Sources/`、`Learned Corrections.json`）；`LibraryFolder<Item>`：一项一个 JSON，按名字命名文件、改名同步改文件名、重复 id 自动修复、签名检测 Finder 里的修改；`trash/restore`（移到废纸篓 + 撤销）；`UndoableDeletion`。 |
| `LocalOCRCore/UI/DestructiveActionCenter.swift`（新） | 统一的「确认对话框 + 底部撤销条（10 秒）」，`.destructiveActionHost(_:lang:)`。设置窗口（`uiState.lexiconActions`）和会议录制（`recorder.deletions`）都用它。 |
| `Translation/GlossaryManager.swift`（重写） | 「我的词库」改为 `My Lexicons/` 下一表一文件；旧 `glossaries.json` 一次性迁移：丢弃空的种子表，去掉表名里的「(terms.txt)」，把「以下是关于…、…」这类句子拆成词、去掉标题和日常词，然后删除旧文件。新增 rename/duplicate/删除（废纸篓+撤销）/批量删除/导入 CSV·JSON/导出 CSV·JSON/在 Finder 显示。`init(storeURL:)` 已删除，改 `init(directoryURL:legacyStoreURL:)`。 |
| `Lexicon/LexiconTermness.swift`（新）+ `Resources/lexicon/common_words_zh.txt`（新，jieba MIT 前 4 万多字词） | 专业程度打分：越常见越接近 0；默认门槛 0.35。 |
| `Lexicon/LexiconModels.swift` | `LexiconEntry.termness`；`LexiconPreset` → `ScenePreset`（本次专属词 + 可选 ④ 勾选 + 备注，一预设一文件）；`LexiconTier`、`LexiconHitRecord`；`inheritedSelection`。 |
| `Lexicon/LexiconAllocator.swift` | 排序分乘以专业程度；本次专属词最多占 `sessionShare`（默认 40%），其他层用不完再还给它；`frontTiers/usageByTier` 供预算条显示。 |
| `Lexicon/LexiconCorrector.swift` | 支持「以后别这样改」的禁用对。 |
| `Lexicon/LexiconStore.swift`（重写） | 场景预设 CRUD（新建/改名/编辑/用当前内容更新/复制/导入/导出/删除可撤销/应用后可撤销）；学到的纠错存成 `Learned Corrections.json`（可编辑、删除可撤销、导出）；最近命中 / 最近自动纠错记录；禁用纠错对；`setEntries/invertEntries/selectByTermness`；新装来源默认只勾专业词，词频表类（THUOCL）再限前 2000（`selectionCap(for:)`）；旧 UserDefaults 快捷预设迁移为场景预设；`reloadLibraryIfChanged()`（App 激活时调用）。旧 `presets/savePreset/applyPreset/deletePreset` 已删除。 |
| `Subtitle/TermPackModels.swift` + `TermPackManager.swift` + `Resources/lexicon/term_sources.json`（新，24 个来源，医学 16 个） | 词库源目录改为 JSON（内置 + 在线刷新 `raw.githubusercontent.com/.../term_sources.json`，可走镜像）；来源带语言/类型/许可；新增 rime `.dict.yaml` 与逐行词表解析；安装前预览（总数 + 前 120 个）；任意 GitHub 链接安装（blob 自动转 raw）；卸载移到废纸篓可撤销；目录迁到 `Library/Term Sources`。**修复旧 bug**：manifest 用 ISO-8601 写日期、却用默认格式读，导致每次重启已装来源都「消失」。 |
| `Settings/AppSettings.swift`、`Models/AppearanceAndUpdateModels.swift`、`Settings/SettingsBackupCodec.swift` | 删除 `subtitleTermQuickPresets` / `SubtitleTermQuickPreset`；备份改存 `[ScenePreset]`，旧备份里的快捷预设导入为场景预设（`LegacyTermQuickPreset`）。 |
| `UI/Settings/LexiconBrowserView.swift`（重写）+ `LexiconTreeSection.swift`、`LexiconLibrarySections.swift`、`LexiconSourcesSection.swift`（新） | 领域词库页：顶部按模型切换的分段预算条（点色块跳到对应层）；左侧六层 ①本次专属词 ②钉住 ③动态命中 ④已选词·词库树 ⑤后置纠错池 ⑥学到的纠错 + 场景预设 / 词库源 / 我的词库；④ 有搜索、排序（排序分/专业程度/词频/名称）、只看已选、隐藏日常词、全选(勾选结果)/全不选/反选/按专业程度勾选（均可撤销）、⇧ 连选、⌘A、分页（每页 200，「共 18,749 个，当前 1–200」）、多来源合并显示「N 个来源」、大数缩写（1.9万）带悬停全数。 |
| `UI/Settings/SettingsView.swift` | 视频字幕页的本次专属词卡、术语包中心，翻译页的「我的词库」卡都移走，换成跳转卡片；删除旧卸载 alert；翻译记忆卡说明两份数据库（MLX 后台 / Apple·在线）并分开计数，清空前确认；OCR 页「PDF/漫画能力」介绍卡改为「打开批量 OCR」入口；翻译页、字幕页的模型选择改为「当前模型 + 在模型管理中更换」。 |
| `Subtitle/SubtitleProofreadSession.swift`、`SubtitleManager.swift`、`SubtitleCorrection.swift`、`UI/Subtitle/SubtitleEditorView.swift` | 重新识别：提示词只放新词 + 本次专属词 + 钉住的词（`essentialsOnly`）；多句合成一段音频（中间 1.5 秒静音）只跑一次 Whisper，再按时间切回；中文结果繁转简（主转写流程的输出文件也转）；结果变成「现在 / 新的」对比建议，逐条或全部采用、放弃，不再直接覆盖；「已修改」改为与上次保存内容比较（撤销回原样后保存按钮变灰）；关闭窗口时有未保存修改会询问（保存 / 取消 / 不保存）；候选列表按内容高度显示；空闲时显示「改完按回车或停顿 1 秒」提示；差异扩展避开「是/的/了…」等虚字（我是文凯杰→温开杰 得到 文凯杰）。 |
| `UI/Subtitle/SubtitleWindowView.swift`、`UI/Main/MainWindowView.swift`、`App/LocalOCRApp.swift`、`UI/Batch/BatchOCRWindowView.swift` | 主窗口字幕页传入 lexiconStore（修「词库:0 词」）；词库计数可点，跳到 设置 › 领域词库 › ④；字幕页头部加「字幕校对」按钮和场景切换菜单；批量 OCR 头部显示「词库 N 词 · 场景」。 |
| `Tools/MeetingRecorderService.swift`、`UI/MeetingRecorderWorkbenchView.swift` | 删除录音改为先确认、连同同名字幕一起移到废纸篓、可撤销。 |
| `Coordinator/OCRCoordinator.swift` | OCR / VLM 的自动纠错记进「最近自动改过的地方」。 |
| `App/AppLifecycle.swift` | 启动时迁移旧快捷预设；App 激活时重新读取资料库文件。 |
| `build.sh` | 把 `Resources/lexicon/` 两个文件拷进 App。 |
| 测试 | 更新 3 个旧测试；新增 `UserLibraryAndLayersTests.swift`（9 个：文件/改名/废纸篓撤销、旧表迁移清洗、专业程度、专属词名额、来源解析与链接、音频拼接与繁转简、校对未保存判断与建议、manifest 重启后仍在）。 |

### 验证
- `swift test` 89/89 通过；Python 32/32 通过；`build.sh` 安装到 `~/Applications/LocalOCR.app`。
- 实机启动：旧 `glossaries.json` 已迁成 `Library/My Lexicons/默认专业术语.json`（18 条，「以下是关于层浪生物」→「层浪生物」）；旧快捷预设「预设 1」迁成 `Library/Scene Presets/预设 1.json`；医学源重启后仍在，默认只勾 2,000 个；词库树分页、工具栏、词库源目录（24 个）和「临床医学词库」预览（实际 90,065 词）截图检查正常。

### 遗留
- 模型统一入口只改了翻译页和字幕页的设置项，字幕窗口里的临时模型切换保留。
- 「自动检测语言」时 Whisper 输出不做繁转简（避免改动真正的繁体内容），只对「中文」做。
- 旧 `term_packs` 里不在 manifest 中的文件（如 thuocl-car.json）不会自动恢复，需在词库源里重新安装。
- 「实验选项」归入计划第 6 步「高级设置」。

---

## 2026-12-19 · 会话 6：计划第 1 步——字幕校对「改一个词，全片一起改，并记进词库」（分支 `claude/project-thread-97htsx`）

**动机**：用户要求加强语音转文字的后期编辑：改一个词后，把全片读音/字形相近的错写法一次替换，并记入领域词库；也能用新词重新识别受影响的片段。计划文档：https://claude.ai/artifact/R1mHD4gKicANSwAXzomV7z

### 改动
| 文件 | 改动 |
|---|---|
| `LocalOCRCore/Subtitle/SubtitleCorrection.swift`（新） | `SubtitleEditDiff.pair(old:new:)`：求一次编辑的最小差异，拉丁文扩到整词，中文按改动长度扩到 2 字（单字修改）或 3 字（名字大小的修改），优先借左边未改的字（ASR 通常姓对、名错）。`SubtitleSimilarFinder.find/apply`：中文按同长度窗口比较模糊拼音（zh/z、ch/c、sh/s、n/l、-ng 合并），完全同音 = `.phonetic`（默认勾选），3 字以上只差一个相近音节 = `.similar`（默认不勾）；原错写法 = `.exact`；拉丁文编辑距离 1 默认勾、2 只提示。`SubtitleTiming`（SRT/VTT 时间解析）、`SubtitleEditDocument`（打开/保存，同名未翻译的 .srt/.vtt/.txt/.ass 一起重写，带 `_bilingual`/`_en` 等后缀的翻译文件不动）。 |
| `LocalOCRCore/Subtitle/SubtitleProofreadSession.swift`（新） | `@Observable` 校对会话：输入停顿 0.9 秒或回车即提交；从「开始编辑前的原文」求差异得到 错→对；列出候选与勾选；`applyChecked(learn:)` 替换并把每种错写法用 `LexiconStore.learnCorrection` 记进词库；`retranscribeChecked` 只重跑勾选句子；50 步撤销；`save()`。 |
| `LocalOCRCore/Subtitle/SubtitleManager.swift` | 新增 `retranscribe(mediaURL:ranges:extraTerms:onProgress:)`：ffmpeg `-ss/-t` 截取每句音频（前后各留 0.15 秒），whisper-cli `-otxt`，提示词 = 新词 + 本次热词 + 词库分配；`runFFmpeg` 加可选 `segment` 参数。未勾选导出 .srt 时，内部 .srt 不再删除，改存到 `Application Support/LocalOCR/SubtitleProofread/<8位>/`（`stashForProofreading`），保证始终能校对。 |
| `LocalOCRCore/Models/SubtitleModels.swift` | `SubtitleQueueItem.editableSubtitlePath`。 |
| `LocalOCR/UI/Subtitle/SubtitleEditorView.swift`（新）+ `LocalOCRApp.swift`（新窗口 `subtitleEditor`）+ `UIInteractionState.subtitleProofread` | 「字幕校对」窗口：逐句可编辑列表（含搜索）、顶部修正面板（可手改「把 X 统一改成 Y」再查找、候选列表带删除线/绿色高亮和「同一错法/读音相同/读音相近」标签、「同时记进领域词库」、「用新词重新识别选中的 N 段」、「替换选中的 N 处」）、撤销 ⌘Z、保存 ⌘S、「打开字幕文件…」（同名音视频自动关联，可重新识别）。 |
| `LocalOCR/UI/Subtitle/SubtitleWindowView.swift` | 完成的任务行新增「校对」按钮。 |
| `Tests/LocalOCRTests/SubtitleProofreadTests.swift`（新） | 5 个测试：差异扩展、同音查找与替换、拉丁文候选、时间解析、会话闭环（编辑→候选→替换→学习→撤销→保存镜像文件）。 |

### 验证
- `swift test` 81/81 通过；Python 32/32 通过；`build.sh` 打包安装到 `~/Applications/LocalOCR.app`。
- 分段重识别命令链实测（say 合成中文语音 → ffmpeg 截 4 秒 → whisper large-v3-turbo + 提示「温开杰」）：输出「谢谢温开杰的分享」。
- 示例文件：`~/Downloads/LocalOCR-字幕校对示例/分享会.srt`（故意写错 温凯街/文凯杰/闻开届）+ `分享会.m4a`。
- 未做界面截图检查。

### 遗留
- 修正面板目前只在字幕校对里；计划第 7 步推广到 OCR、批量文档、漫画、译文。
- 已翻译的字幕文件不会随校对自动重译（后续可加「按新原文重译」）。

---

## 2026-12-18 · 会话 5：合并分支 + 清理历史包袱 + 领域词库 2.0 + 剩余 M 芯片优化（分支 `claude/project-thread-97htsx`）

**动机**：把会话 3/4 的工作并入 main；App 尚未发布，删掉所有兼容/迁移代码；实现设计稿《领域词库树与双层架构 2.0》和剩余性能项。

### 1. 分支合并
- `main` 本地快进到 `perf-m-chip`（`1e4722b`，已包含 `security-hardening`）。两个旧分支保留未删。
- 之后的工作都在 `claude/project-thread-97htsx` 上，完成后本地 `main` 快进到该分支。**main 没有推送**，只推送了工作分支。

### 2. 删除历史包袱（提交 `6dc4631`）
| 位置 | 删除内容 |
|---|---|
| `LocalModelScanner.swift` | `TermsPromptCache`、`loadTermsPrompt`、`saveTermsPrompt`（全局 terms.txt 回退） |
| `GlossaryManager.swift` | 只保留 `init(storeURL:)`；`formattedPrompt(forIDString:)` 去掉回退参数；首次启动种子「默认专业术语」「漫画角色与专有名词」 |
| `SettingsView` / `UIInteractionState` / `AppLifecycle` | 「Legacy terms.txt」卡片、`subtitleTermsDraft` 等状态、扫描结果里的 termsPrompt |
| `AppSettings.swift` | v1.3.0 `didInjectV130ToolWidgets` 迁移、`subtitleTranslateEnabled` 兼容包装及其 key 回退 |
| `subtitle_worker.py` / `ocr_server.py` / `translator.py` | `load_default_prompt`、terms 回退、`translate_srt_file` 包装 |
- 有意保留：`~/OCR`、`~/Transcribe` 默认路径探测（开发目录探测，不是迁移）；无令牌时 ocr_server 的开放行为；CPU-only 下的旧版 VN 请求。
- 设计稿复制到 `docs/research/2026-12-18_领域词库树与双层架构2.0设计稿.md`。

### 3. 领域词库 2.0（提交 `b334cb1` + 本次界面提交）
**架构**：词包（TermPackManager）、我的词库（GlossaryStore）、学到的纠错（learned）统一成 `LexiconEntry`，按路径组成一棵树；一个全局 `LexiconSelection` 决定哪些词参与（替代原来的 `enabledTermPackIDs` + `activeGlossaryID`，无迁移）；每个模型按自己的「前置预算」取词，取不下的词交给后置纠错。

新文件（`LocalOCRCore/Lexicon/`）：
| 文件 | 内容 |
|---|---|
| `LexiconModels.swift` | `LexiconEntry`（term/variants/targets[语言或 "*"]/path/weight/freq/scope/doNotTranslate）、`LexiconSelection`（节点规则 + 词条规则 + 置顶，子节点继承最近祖先，`setNode` 清掉后代规则）、`LexiconPreset`、`TermInjectionSpec`（Whisper 180 token、Vision customWords 300 条、VLM 提示 120 token 仅限自由提示模型、Hy-MT 每段 ≤12 条官方模板、LLM 每段 ≤400 token、Google/Microsoft 不支持 → 预替换） |
| `LexiconTree.swift` | 节点、子节点、递归计数、三态选中状态 |
| `LexiconMatcher.swift` | Aho-Corasick，最左最长，ASCII 词边界，大小写不敏感 |
| `LexiconAllocator.swift` | token 估算（CJK×1.5，其余/4）；按 会话热词 → 置顶 → 上下文命中 → `weight×log(2+freq)×boost×recency` 排序装入预算；`whisperPrompt` |
| `LexiconCorrector.swift` | 门控后置纠错：已知变体（高置信）、字形混淆骨架（rn→m、0→o、1/i→l、已/巳→己…）、拉丁词编辑距离 1；Vision/VLM 双引擎对账；`LexiconCompliance`（漏译检测、预替换、重试提示） |
| `LexiconStore.swift` | `@MainActor @Observable` 统一入口；状态存 `Application Support/LocalOCR/lexicon_state.json`（选择、预设、使用统计、学到的纠错）；各通道 API：`whisperPrompt`、`subtitleCorrectionEntries`、`visionCustomWords(contextText:)`、`vlmPromptHints`、`ocrCorrector`、`translationGlossaryPayload`（JSON，≤20000 字符）、`learnCorrection`、`previewAllocation`、`nodeCounts` |

接入点：
- `VisionOCREngine`：所有请求类型设置 `customWords`；新增 `recognizeFast`。`OCRCoordinator`：选中 OCR 词超过 300 条且非 CPU 模式时，先跑 `.fast` 识别判断领域，再挑该领域的 300 个词给 accurate；Vision 结果走 `lexiconCorrected`，VLM 结果走 `lexiconReconciled`；VLM 请求带 `hints`。
- `MLXOCRClient`：`termHints` → `hints` 查询参数（换行分隔，≤40 条）。
- `SubtitleManager` / `BatchOCRManager` / `LANProxyServer`：Whisper 提示、字幕纠错、翻译术语都走 LexiconStore。删除 `SubtitleTermProcessor.buildWhisperPrompt`。字幕热词里写 `错=>对` 会自动记入「学到的纠错」（反馈闭环）。
- `TermPackEntry` 新增可选 `path`、`targets`；`TermPackManager` 新增 `revision`、`onPackInstalled`（自动选中新装词包）、`onPackRemoved`。
- `SettingsBackupCodec`：去掉旧两个字段，新增 `lexiconSelection`、`lexiconPresets`。
- 设置页新标签「领域词库」（`UI/Settings/LexiconBrowserView.swift`，状态在 `LexiconBrowserState`，遵守无 @State 规则）：预算条（Whisper/Vision/VLM/翻译 分段切换，显示各模型实际能装下多少词）、Finder 分栏树（三态勾选、计数、搜索、只看已选、按频次排序、单栏最多显示 600 条）、置顶、预设保存/应用、手动添加纠错。「我的词库」卡片改名并加「参与领域词库」开关。

后端：
- `lexicon.py`（新）：Python 版 AC 自动机、术语解析（JSON 或 `a -> b; c`，带 LRU）、`render_llm_glossary`、`render_hymt_terms`（Hy-MT 官方「参考下面的翻译」模板）、漏译检测、预替换。
- `translator.py`：每段只注入命中的术语；Hy-MT 有命中时用官方术语模板；新包装 `translate_text` / `translate_batch`：Google/Microsoft 先预替换，其他引擎漏译时用预替换文本重试一次（批量最多 64 次重试）。
- `comic_translator.py`：每页命中术语块 + 每个气泡漏译重试。`ocr_mlx.py` / `ocr_server.py`：VLM 术语提示（表格/公式任务不加）。

### 4. 剩余 M 芯片优化（本次提交）
| 文件 | 改动 |
|---|---|
| `mlx_memory.py`（新） | 常驻模型内存预算：`max_recommended_working_set_size × 档位比例`（≤8G 0.5 / ≤16G 0.6 / ≤36G 0.7 / 更大 0.75），超出时按 LRU 卸载；`mx.set_wired_limit` 设为 min(推荐值×0.9, 常驻×1.1+256MB)；后台线程预热 import（mlx/mlx_vlm/mlx_lm）。环境变量：`LOCALOCR_RESIDENT_BUDGET_MB`、`LOCALOCR_WIRED_LIMIT=0`、`LOCALOCR_WARM_IMPORTS=0`。 |
| `ocr_server.py` | OCR 引擎和翻译模型都登记到预算；`/health` 增加 `memory`；新接口 `GET /api/runtime/diagnostics`（仅 App 令牌）：mlx/mlx_vlm/mlx_lm 版本、macOS、GPU 架构、内存、推荐工作集、是否有 M5 Neural Accelerators（applegpu_g17+ 且 macOS 26.2+ 且 MLX ≥0.30）。 |
| `translator.py` | 翻译模型按 `mt:` 登记，被预算卸载时清前缀缓存。**投机解码（实验，默认关）**：大号 Hy-MT（如 7B）自动找本地已安装的 1.8B 同族模型当草稿（`num_draft_tokens=3`，可用 `LOCALOCR_SPECULATIVE_DRAFT_TOKENS` 调），分词器不一致或 CPU 模式时不启用；前缀 KV 缓存改为「主模型层 + 草稿层」拼接，按层各自裁剪（`_trim_cache_to`）。 |
| `AppSettings` / `SettingsBackupCodec` / `MLXServerManager` / `SettingsView` | 新设置 `translationSpeculativeDecoding`（备份字段为可选），通过 `LOCALOCR_SPECULATIVE` 传给后端；开关在「本地 MLX 精翻模型」下方，切换后重启后端。MLX 空闲卸载默认值按内存分档：≤8G 5 分钟 / ≤16G 10 / ≤36G 20 / 更大 30（`AppSettings.defaultIdleTimeoutMinutes`，只影响首次默认值）。 |
| `build.sh` / `EnvironmentSetupManager.rootFiles` | 打包带上 `lexicon.py`、`mlx_memory.py` |

### 验证（M2 16GB / macOS 27.3）
- `swift build` 通过；`swift test` **76/76 通过**（含新的 `DomainLexiconTests` 7 个）。
- Python unittest **32/32 通过**（新增 `test_lexicon.py` 10 个、`test_mlx_memory.py` 4 个、`test_speculative.py` 5 个）。
- 诊断接口实测：mlx 0.32.5、mlx_vlm 0.8.1、mlx_lm 0.32.2、applegpu_g14g、无 Neural Accelerators、常驻预算 7274MB。
- 投机解码：本机只装了 1.8B，无法测 7B 加速比；用 1.8B 自己当草稿跑通了投机路径 + 拼接前缀缓存，译文与普通生成逐字一致。

### 遗留 / 注意
- Lite 版未接入领域词库（保持零 Python/零 MLX；Vision 没有 customWords）。如需对等，可把 LexiconStore 的纯 Swift 部分直接给 Lite 用。
- 「领域词库」设置页未做截图级视觉检查，只验证了编译。
- 未做：Whisper 按 30 秒分段滚动提示、LoRA 第三层、原生 CoreML 漫画检测器、mlx-swift 迁移、长文档 `max_kv_size`、在设置页展示诊断信息。
- Vision fast→accurate 目前只用于挑选领域词，没有「先出快速结果」的预览界面。
- 投机解码需要同时装 7B 和 1.8B；接受率低时可能反而变慢，所以默认关闭。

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
