# LocalOCR — Apple Silicon 本地全能 OCR、漫画原位精翻与双语字幕工作站

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**LocalOCR** 是一款专为 Apple Silicon Mac（M1–M6 系列）打造的本地优先桌面应用，结合 **Apple Vision（ANE/GPU）**、**MLX / Metal 4（GPU + Neural Accelerator）**、**原生 CoreML / PDFKit** 与 **whisper.cpp**，实现零命令行上手的截图识字翻译、复杂版面 PDF/文档识别、漫画原位无痕精翻以及音视频多语双语字幕生成。

---

## 直接下载安装（普通用户推荐 · 零命令行）

1. 前往 [**GitHub Releases**](https://github.com/wenkaijie27-rgb/LocalOCR/releases) 下载最新轻量安装包 **`LocalOCR-v1.0.0-arm64.dmg`**（约 3~5 MB，不含任何臃肿模型）。
2. 双击 `.dmg`，将 **LocalOCR.app** 拖入 **Applications（应用程序）**。
3. **首次打开提示**：由于开源项目暂未使用付费 Apple Developer 证书公证，首次双击如遇“无法验证开发者”拦截，请前往 **系统设置 → 隐私与安全性 → 仍要打开**（或按住 `Control` 点击应用图标选择 **打开**）即可放行。
4. 跟随应用内 **6 步可视化引导向导**：
   - **一键自动配置环境**：App 自动释放内置后端与原生 PDFKit 工具，并用轻量 `uv` 托管安装 Python 3.12 + MLX 依赖（无需安装 Xcode / Homebrew / 无需输密码，支持国内镜像自动切换与一键报错自愈）。
   - **按需勾选模型（全部支持跳过）**：分步挑选「文档 OCR 模型」「翻译与漫画视觉模型」「视频生成字幕引擎与模型」——用不到的功能直接跳过，不占硬盘。
   - **授权与持久化签名**：按提示授予屏幕录制权限；可在向导最后一步启用「本机持久化签名」，以后同证书更新尽量保留权限。

---

## 核心功能矩阵

1. **菜单栏截图识字 + 即时分栏翻译**
   - 全局快捷键一键框选截图，`Vision` 毫秒级提取纯文本与日语竖排，复杂表格/公式自动路由至 `MLX` 引擎。
   - 弹窗右侧自带实时译文对照栏，支持一键将译文写入剪贴板。

2. **批量文档 / PDF OCR 与双层可检索导出**
   - 纯文本页走 Apple Vision，表格 / 公式 / 多栏版面自动升级 `PP-DocLayoutV3 + PaddleOCR-VL-1.6` 或 `DeepSeek-OCR-2`。
   - 原生 Swift `searchable-pdf` 合成保留原画质的透明可搜索双层 PDF，支持 `.md` / `.docx` / `.txt` / `.html` / `.json`。

3. **漫画翻译引擎 2.0（原位翻译 PDF & `.cbz` 漫画包）**
   - **视觉检测与背景重建**：可选 `ogkalu/comic-text-and-bubble-detector`（`CoreMLExecutionProvider`）与原生 `LaMa.mlpackage`（CoreML GPU/ANE 加速），搭配外框保护纸色擦除、零白块贴纸、竖长气泡 CoreText 竖排中文与拟声词白描边旁注。
   - **三层翻译体系**：Google / Bing 免密钥直连 + 本地 MLX 专项模型（`HY-MT1.5` / `TranslateGemma` / `Qwen3`）+ BYOK OpenAI-Compatible API + SQLite 翻译记忆（TM）+ 独立术语表。

4. **音视频自动转录 & 三态双语字幕**
   - 拖入视频/音频（`.mp4/.mov/.mkv/.mp3/.wav` 等）或现有 `.srt/.vtt/.ass` 字幕文件，通过 `whisper.cpp`（Metal GPU + CoreML ANE Encoder）自动转录。
   - 导出支持 **无翻译 / 仅译文 / 双语字幕（原文在上、译文在下）**，输出 `.srt` / `.vtt` / `.ass` / `.txt`。

5. **局域网 Web 工作台 & 模型更新中心**
   - 内置 FastAPI + 响应式 WebUI（`web_ui.html`）与二维码分享，同一局域网下手机、平板或 Intel Mac 浏览器可直接上传文件借用本机 M 系列算力。
   - 严格“同直系 + 同参数量”模型更新红点检测（如 `HY-MT1.5-1.8B` → `HY-MT2.0-1.8B`）。

---

## 开发者从源码构建（可选）

仅在需要修改源码或自行打包时使用：

```bash
git clone https://github.com/wenkaijie27-rgb/LocalOCR.git
cd LocalOCR

# 可选：准备本地开发 Python 环境（若直接使用 GUI 引导页配置，这一步也可省略）
python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt

# 运行单元测试
swift test --package-path LocalOCR \
  -Xswiftc -external-plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server

# 一键编译原生辅助工具 + Release .app 并安装到 ~/Applications/LocalOCR.app
bash LocalOCR/build.sh --run
```
