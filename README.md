# Picktype — macOS 上的截屏识别、翻译、批量 OCR 和字幕工具

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon%20%7C%20Intel-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**Picktype**（原名 LocalOCR）在本机识别屏幕、图片、PDF 和漫画里的文字，翻译它们，并给音视频生成字幕。完整版本用于 Apple Silicon Mac；**Picktype Lite** 用于 Intel macOS 26 Mac。

---

## 下载安装（`v2.2.0`）

在 [**GitHub Releases**](https://github.com/wenkaijie27-rgb/Picktype/releases) 下载适合这台 Mac 的安装包，打开 `.dmg`，把 App 拖进「应用程序」（同时提供 `.zip` 与 `.sha256` 校验文件）。

| 版本 | 适用的 Mac | 安装包 | 包含什么 |
| --- | --- | --- | --- |
| **Picktype `v2.2.0`** | Apple Silicon（M 系列），macOS 26 以上 | `Picktype-AppleSilicon-v2.2.0-arm64.dmg` | 全部功能，模型按需下载 |
| **Picktype Lite `v2.2.0`** | Intel，macOS 26 | `Picktype-Lite-v2.2.0-Intel-macOS26.dmg` | 截屏识别、翻译、长截屏、取色、会议录制、音视频与文档格式转换；不需要 Python 和模型 |

> **从 LocalOCR 平滑升级**：`v2.0.x` 已更名为 **Picktype / Picktype Lite** 并换装全新浅/深色自适应图标，同时保留原有的 Bundle ID、签名证书名称、设置项、模型目录与系统权限，升级后无需重新配置。

> **首次打开**：App 没有付费的 Apple 开发者签名，macOS 可能提示“无法验证开发者”。到 **系统设置 › 隐私与安全性** 点 **仍要打开** 即可。把 App 放进「应用程序」后，可以在引导或设置里启用本机签名，更新后尽量保留已经给过的系统权限。

---

## 功能亮点

### 两个版本都有
- **可交互实时流水线与统一物理动效引擎**：各工作台顶部内置可折叠实时流水线带，采用 120Hz `Canvas` 传送带光点脉冲与旁路弧线（空闲 0% CPU/GPU），悬停显示模块科普与降级说明、点击原地修改设置、支持右上角开关或向下拖出轨道跳过可选模块（必选锁抖动提示，虚线 `+` 占位随时恢复）；全 App 统一 `DS.Motion` 物理弹簧、侧栏滑动药丸、滚轮数字过渡与减弱动态效果降级，并优化 3D 视差热路径、防抖写盘与异步目录扫描（完整版额外包含 8 工位字幕/批量漫画流水线、SSE 实时进度流与领域词库六层管道）。
- **零抢焦弹窗与 T=0 冻屏截屏**：按下快捷键或点击菜单栏弹窗截屏瞬间定格所有屏幕，下拉菜单与悬停提示不会收回；支持内存直传 Apple Vision 识别。
- **截屏翻译**：识别后翻译成你选的语言，可用 Google、微软、Apple 离线翻译；完整版还支持本地模型或自定义 API Key。
- **滚动长截屏 & 屏幕取色**：滚动自动拼接成一张长图，支持裁切、阴影开关与多格式导出；像素放大镜取色并自动复制色号。
- **音视频与文档格式转换（FFmpeg + Pandoc / 原生排版 / Layer 3 解析与双语翻译）**：单文件或批量拖入，支持音视频硬件加速（H.264 / H.265 VideoToolbox）、CPU 软件编码（x264 / x265 / SVT-AV1）、无损换壳（`-c copy`）、提取音频（FLAC / M4A / MP3 / Opus / WAV）、动图 GIF / WebP 与响度归一化；同时支持 `MD / TXT / DOCX / DOC / RTF / RTFD / HTML / EPUB / TEX / PDF` 互转、原生 `WebKit` 矢量多页 PDF（印刷风 / 学术风 / 笔记风）、可选 `Typst`、AI 排版精修与转换并生成单语/双语对照文档（完整版额外支持内置视觉版面识别扫描件及按需安装 `MarkItDown` / `Docling` 解析 `PDF / PPTX / XLSX`）。
- **会议录制**：使用 ScreenCaptureKit 录系统声音和麦克风，不给会议软件注入插件。默认按 `⌥⇧R` 开始/停止，状态栏红点可按需关闭。
- **全 App 撤销/重做与缓冲恢复默认**：设置顶栏提供 `↶`/`↷`（`⌘Z`/`⇧⌘Z`，文本框编辑优先）与区分「当前页 / 全部」的可撤销恢复默认弹窗。
- **排障与 AI 辅助诊断**：脱敏日志与 `.zip` 诊断包导出、区分「对话式引导 / 任务式 Agent / GitHub 问题报告」的三套 AI 排障提示词、白名单 `picktype-fix.json` 差异预览导入、默认关闭的 `127.0.0.1` 只读 MCP 服务与 `--cli` 命令行。

### 完整版（Apple Silicon）专属
- **模型选择 / 模型下载双页拆分 + 第三方权威评分**：分开管理「当前激活项」与「下载筛选」，一级能力下按细分角色钻取，展示 `OmniDocBench`、`olmOCR-Bench`、`Open ASR Leaderboard`、`AISHELL-1`、`WMT24++ / FLORES`、`JMangaBench_Hard` 等评分与原榜直链。
- **高级设置（框架层 + 模型层）**：可视化调节 MLX 常驻显存预算/Wired Limit/缓存上限、CoreML/ONNX 计算单元与编译缓存、Apple Vision、语音 VAD/说话人合并阈值，以及 VLM / 翻译 / 检测 / 擦字单模型覆盖，配套实时硬件诊断卡片。
- **批量 OCR / 漫画与 PDF 原位翻译**：支持 PDF、漫画 CBZ、图片批量识别与排版保留翻译。
- **视频字幕、校对重译与会议纪要导出**：音视频转写、说话人区分、领域词库纠错、字幕校对后按修改原文重译双语/仅译文字幕，并支持导出按说话人分组的 Markdown 会议纪要（可选 AI 摘要）。
- **局域网服务**：同一 Wi-Fi 下手机或电脑通过浏览器上传文件识别（默认关闭，开启后需要访问码）。

---

## 开发者从源码构建（可选）

```bash
git clone https://github.com/wenkaijie27-rgb/Picktype.git
cd LocalOCR

# 运行单元测试
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 打包 Apple Silicon 完整版并安装到 ~/Applications/Picktype.app
bash LocalOCR/build.sh --run

# 生成双架构 Release 制品（dmg + zip + sha256）
bash LocalOCR/build.sh --release-dir /tmp/picktype-release --version v2.2.0
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/picktype-release --version v2.2.0
```
