# LocalOCR — macOS 全能 OCR、漫画原位精翻与双语字幕工作站

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon%20%7C%20Intel-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**LocalOCR** 是一款专为 **Apple Silicon Mac（M1–M6 系列）** 打造的本地优先全能文档识别与翻译工作站，同时提供针对 **Intel Mac（macOS 26 Tahoe）** 的超轻量特别版 **LocalOCR Lite**。

---

## 下载安装（Apple Silicon 满血版在上 · Intel Lite 极简版在下）

前往 [**GitHub Releases**](https://github.com/wenkaijie27-rgb/LocalOCR/releases) 选择对应你 Mac 的轻量化安装包（建议下载 `.dmg` 拖入「应用程序」文件夹后使用）：

| 版本 | 适用机型与系统 | 安装包 | 定位与体积 |
| --- | --- | --- | --- |
| **1. LocalOCR 满血版 (`v1.2.0`)** | Apple Silicon **M1–M6** (macOS 26+) | `LocalOCR-AppleSilicon-v1.2.0-arm64.dmg` | **主力推荐**：全功能工作站（截屏/PDF/漫画 2.0/Whisper 字幕/LAN，模型按需一键下载） |
| **2. LocalOCR Lite 极简版 (`v1.2.0`)** | **Intel x86_64 Mac** (仅 macOS 26 Tahoe) | `LocalOCR-Lite-v1.2.0-Intel-macOS26.dmg` | **Intel 专用极简版**：零 Python/MLX，纯截图 Vision OCR + 侧栏即时翻译（~1 MB） |

> **首次打开提示**：由于开源免费版暂未购买付费 Apple Developer ID 证书，首次打开如遇 Gatekeeper 提示“无法验证开发者”，请前往 **系统设置 → 隐私与安全性 → 仍要打开**（或按住 `Control` 点击应用选 **打开**）即可放行；将应用拖入 `/Applications` 后，可在向导或设置中启用 **本机持久化自签名证书**，尽量保留更新后的屏幕录制与辅助功能权限。

---

## `v1.2.0` 重点升级

1. **体验全面同步与精进（Full & Lite 截图 OCR 一致体验）**
   - **自定义全局快捷键录制器**：支持在设置中一键点击录制任意 `⌘/⌥/⌃` 组合键或 `F1–F12` 功能键，无需局限预设。
   - **两段式系统级声音反馈 + 动态状态栏进度**：截屏成功立即播放系统快门声；菜单栏实时展示加载动画与批处理/字幕进度饼图；识别完成播放清脆提示音并弹出包含剪贴板预览的顶部浮动 HUD。
   - **可自由拖拽缩放的状态栏弹窗 + Apple TV 视差交互**：支持任意拖拽边缘/边角调整宽高，窄窗（`< 430pt`）自动切换紧凑竖排双语布局；截屏主按钮支持跟随光标的 3D 视差微动。
   - **苹果 HIG 滚动条独立留白**：所有列表与文本框采用原生 `contentMargins(_:for:)`，彻底消除滚动条遮挡按钮与文本的问题。
2. **控制中心式状态栏弹窗编排 & 完整原生菜单栏**
   - 支持拖拽排序、增删 9 大状态栏功能组件，点击确定即时生效。
   - 补全两个版本的原生顶部菜单栏（含 `设置… ⌘,`、`编辑` 复制粘贴与快捷键操作）。
3. **统一在线模型中心 + 多维度筛选 + 安全卸载与空间回收**
   - 内置完整收录 **`Hy-MT2-1.8B/7B`**、**`HY-MT1.5`**、**`PaddleOCR-VL-1.8`**、**`DeepSeek-OCR-2`**、**`GLM-OCR-8bit`**、**`Qwen3 / Qwen3-VL`**、**`TranslateGemma`**、**`Gemma-3`** 及 11 档 Whisper 模型，且支持一键 **刷新在线模型库** 同步 HuggingFace 最新版本与 **直系升级检测**。
   - 支持按 **关键词 / 来源与状态 / 模型厂商 / 参数量 / 闪存空间 / 本机内存兼容性** 多维筛选。
   - 支持 **一键卸载模型**（带空间预估与二次确认，自动垃圾回收未被其他模型复用的 HuggingFace 共享权重分片）与多目录直达（`models/hub`、`models/custom`、`Whisper 字幕模型`）。
4. **本机持久化自签名流程加固**
   - 修复无证书环境或非可写卷轴路径导致的“签名失败”问题，新增 `/Volumes` 与 App Translocation 前置提示及独立 OpenSSL 生成脚本。

---

## 开发者从源码构建（可选）

```bash
git clone https://github.com/wenkaijie27-rgb/LocalOCR.git
cd LocalOCR

# 运行单元测试
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 打包 Apple Silicon 满血版并安装到 ~/Applications/LocalOCR.app
bash LocalOCR/build.sh --run

# 交叉编译打包 Intel macOS 26 Lite 特别版到指定目录
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/release --version v1.2.0
```
