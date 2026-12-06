# LocalOCR — Apple Silicon 本地全能 OCR、漫画原位精翻与双语字幕工作站

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**LocalOCR** 是一款专为 Apple Silicon Mac（M1–M6 系列）打造的本地优先桌面应用与局域网服务工具，结合 **Apple Vision（ANE/GPU）**、**MLX / Metal 4（GPU + Neural Accelerator）**、**原生 CoreML** 与 **whisper.cpp**，实现零云端依赖的截图识字翻译、复杂版面 PDF/文档识别、漫画原位无痕精翻以及音视频多语双语字幕生成。

---

## 核心功能矩阵

1. **菜单栏截图识字 + 即时分栏翻译**
   - 全局快捷键一键框选截图，`Vision` 智能识别（极速毫秒级）或自动路由至 `MLX` 复杂公式/表格引擎。
   - 支持纯文本/日语竖排、状态栏弹窗右侧独立翻译对照栏、一键将译文直接写入剪贴板。

2. **批量文档 / PDF OCR 与双层可检索导出**
   - 智能调度路由：纯文本页走 Apple Vision，检测到表格 / 公式 / 多栏版面自动升级 `PP-DocLayoutV3 + PaddleOCR-VL-1.6 (5-bit / bf16)` 或 `DeepSeek-OCR-2`。
   - 原生 Swift `searchable-pdf` 合成保留原画质的透明可搜索双层 PDF，并支持批量导出 `.md` / `.docx` / `.txt` / `.html` / `.json`。

3. **漫画翻译引擎 2.0（原位翻译 PDF & `.cbz` 漫画包）**
   - **视觉检测与背景重建**：可选按需下载 `ogkalu/comic-text-and-bubble-detector`（`CoreMLExecutionProvider`）与原生 `LaMa.mlpackage`（CoreML GPU/ANE 加速），搭配外框保护纸色融合擦除，零白块贴纸、气泡内自动裁剪与竖长气泡 CoreText 竖排中文。
   - **三层无缝翻译架构**：
     - 轻量在线层：Google / Bing 免密钥直连；
     - 本地专项精翻层（MLX）：`HY-MT1.5-1.8B-4bit` / `HY-MT1.5-7B-4bit` / `TranslateGemma-4B-4bit` / `Qwen3-8B-4bit`；
     - 外部 OpenAI-Compatible BYOK 接口 + SQLite 本地翻译记忆库（TM）+ 独立术语表。
   - **拟声词（SFX）策略**：支持旁侧小字白描边注释（保留原画手绘）、AI 无损擦除替换或跳过。

4. **音视频自动转录 & 三态双语字幕**
   - 拖入视频/音频（`.mp4/.mov/.mkv/.mp3/.wav` 等）或现有 `.srt/.vtt/.ass` 字幕文件，调用本地 `whisper.cpp`（Metal GPU + CoreML ANE Encoder）自动转录。
   - 导出支持 **无翻译 / 仅译文 / 双语字幕（原文在上、译文在下）**，覆盖 `.srt` / `.vtt` / `.ass` / `.txt`。

5. **局域网 Web 工作台**
   - 内置 FastAPI + 响应式 Web UI（`web_ui.html`）与二维码分享，同一局域网下的手机、平板或其他电脑（含 Intel Mac）均可直接上传 PDF、图片或视频调用本机 M 系列算力。

6. **按需模型管理 & 直系同参更新检测**
   - 应用本体保持轻量打包，在「设置 → 模型管理」一键按需下载（支持 HF 国内镜像），实时字节级进度条，并严格校验“同直系 + 同参数规模”（如 `HY-MT1.5-1.8B` → `HY-MT2.0-1.8B`）提示升级。

---

## 环境要求

- **硬件**：Apple Silicon Mac（M1 / M2 / M3 / M4 / M5 / M6，统一内存建议 ≥ 16 GB；M5/M6 可通过 MLX + Metal 4 自动调度 GPU Neural Accelerator 与 ANE）
- **系统**：macOS 26.0+
- **工具链**：Xcode / Swift 6.2+、Python 3.12+、Homebrew `poppler`（`pdftoppm`）、`ffmpeg`（视频字幕抽音）

---

## 快速安装与构建

### 1. 安装系统依赖

```bash
brew install poppler ffmpeg
```

### 2. 创建 Python 虚拟环境并安装依赖

```bash
cd /path/to/LocalOCR
python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt
```

### 3. 编译原生 Swift 辅助 CLI 工具

```bash
mkdir -p bin
swiftc -O swift/vision_ocr.swift -o bin/vision-ocr \
  -framework Vision -framework AppKit -framework PDFKit -framework CoreGraphics

swiftc -O swift/searchable_pdf.swift -o bin/searchable-pdf \
  -framework AppKit -framework CoreGraphics -framework CoreText -framework ImageIO -framework PDFKit

swiftc -O swift/translated_pdf.swift -o bin/translated-pdf \
  -framework AppKit -framework CoreGraphics -framework CoreText -framework ImageIO -framework PDFKit -framework UniformTypeIdentifiers -framework CoreML -framework CoreVideo
```

### 4. 运行单元测试并打包 macOS App

```bash
# 运行全部 Swift 单元测试
swift test --package-path LocalOCR \
  -Xswiftc -external-plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server

# 编译 Release .app 到 ~/Applications/LocalOCR.app 并启动
bash LocalOCR/build.sh --run
```

> 首次使用请在应用「设置 → 高级」中确认「OCR 工程目录」指向本仓库根目录；若需视频生成字幕，可配置本地 `whisper.cpp` 与模型目录（默认 `~/Transcribe`）。所有 Hugging Face 模型权重会在使用时按需下载到 `./models/`（已通过 `.gitignore` 忽略，不随源码分发）。
