# LocalOCR — macOS 全能 OCR、漫画原位精翻与双语字幕工作站

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon%20%7C%20Intel-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**LocalOCR** 是一款专为 **Apple Silicon Mac（M1–M6 系列）** 打造的本地优先全能文档识别与翻译工作站，同时提供针对 **Intel Mac（macOS 26 Tahoe）** 的超轻量特别版 **LocalOCR Lite**。

---

## 下载安装（普通用户推荐 · 零命令行）

前往 [**GitHub Releases**](https://github.com/wenkaijie27-rgb/LocalOCR/releases) 选择对应你 Mac 的轻量化安装包：

| 版本 | 适用机型与系统 | 安装包 | 定位与体积 |
| --- | --- | --- | --- |
| **LocalOCR 满血版 (`v1.1.0`)** | Apple Silicon **M1–M6** (macOS 26+) | `LocalOCR-v1.1.0-arm64.dmg` | 全功能工作站（~4 MB，模型按需一键下载） |
| **LocalOCR Lite 极简版 (`v1.1.0`)** | **Intel x86_64 Mac** (仅 macOS 26 Tahoe) | `LocalOCR-Lite-v1.1.0-Intel-macOS26.dmg` | 零 Python/MLX，纯截图 Vision OCR + 侧栏即时翻译（~1 MB） |

> **首次打开提示**：由于开源免费版暂未购买付费 Apple Developer ID 证书，首次打开如遇 Gatekeeper 提示“无法验证开发者”，请前往 **系统设置 → 隐私与安全性 → 仍要打开**（或按住 `Control` 点击应用选 **打开**）即可放行；随后可在引导向导最后一步启用 **本机持久化签名**，日后同证书更新尽量保留系统权限。

---

## `v1.1.0` 重点升级

1. **M1–M6 全系硬件自适应档案 (`HardwareProfile`)**
   - 启动后端服务时按芯片代数（M1–M6）、层级（Base/Pro/Max/Ultra）与统一内存自动下发调优参数：
     - **M3+ 动态缓存**：自动提升 VLM `batch_generate` 并发块数。
     - **M5 / M6 GPU Neural Accelerators (NAX)**：大批量 Prefill 吞吐与缓存水位自适应。
     - **M6 双 ANE / Ultra / M5 Pro & Max Multi-Die**：开启 `comic-text-detector` 2 路线程检测与 `translated-pdf` 2 路 CoreML `LaMa` 并发修补流水线。
     - **QoS 分核调度**：音频抽取、PDF 栅格化、ZIP 归档与持久化缓存优先运行在 `.utility` E-Core，避免抢占前台推理算力。
2. **全链路「纯 CPU 软解模式」开关（高级可选）**
   - 支持在设置中一键切换至纯 CPU 软解，完整覆盖全部 5 大本地引擎：`Vision` (`VNRecognizeTextRequest.usesCPUOnly`)、`MLX` (`mx.set_default_device(mx.cpu)`)、`ONNX` (`CPUExecutionProvider`)、`CoreML LaMa` (`.cpuOnly`)、`whisper-cli` (`-ng`)。
3. **设置「模型管理」满窗重构 + 4 分类标签栏**
   - 移除固定高度限制，铺满设置窗口；顶部新增 **文档 OCR / 本地翻译 / 漫画视觉 / 视频字幕** 四大分类标签栏，并将 Whisper 模型与 CoreML ANE 编码器下载整合至「视频字幕」标签内。
4. **全界面实时双语切换（简体中文 / English）**
   - 支持「跟随系统 / 简体中文 / English」实时热切换，覆盖菜单栏弹窗、主窗口、批量 OCR、视频字幕、6 步引导向导与设置中心。
5. **LocalOCR Lite（Intel macOS 26 极简特别版）**
   - 完全移除 Python、MLX、批量 PDF/文档、漫画与视频字幕模块，仅保留驻留菜单栏的 **极速截图 Vision OCR（含竖排日文）+ 侧栏双语对照翻译（Google / Microsoft / Apple 离线带自动在线兜底 / BYOK）+ 持久化签名权限向导**。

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
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/release --version v1.1.0
```
