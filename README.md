# Picktype — macOS 上的截屏识别、翻译、批量 OCR 和字幕工具

[![macOS](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon%20%7C%20Intel-black?logo=apple)](https://developer.apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.2%2B%20SwiftUI-F05138?logo=swift)](https://swift.org)
[![MLX](https://img.shields.io/badge/MLX-GPU%20%2B%20Neural%20Accelerator-blue)](https://github.com/ml-explore/mlx)

**Picktype**（原名 LocalOCR）在本机识别屏幕、图片、PDF 和漫画里的文字，翻译它们，并给音视频生成字幕。完整版本用于 Apple Silicon Mac；**Picktype Lite** 用于 Intel Mac。

---

## 下载安装

在 [**GitHub Releases**](https://github.com/wenkaijie27-rgb/LocalOCR/releases) 下载适合这台 Mac 的安装包，打开 `.dmg`，把 App 拖进「应用程序」。

| 版本 | 适用的 Mac | 安装包 | 包含什么 |
| --- | --- | --- | --- |
| **Picktype `v2.0.0`** | Apple Silicon（M 系列），macOS 26 以上 | `Picktype-AppleSilicon-v2.0.0-arm64.dmg` | 全部功能，模型按需下载 |
| **Picktype Lite `v2.0.0`** | Intel，macOS 26 | `Picktype-Lite-v2.0.0-Intel-macOS26.dmg` | 截屏识别、翻译、长截屏、取色、会议录制；不需要 Python 和模型 |

> **首次打开**：App 没有付费的 Apple 开发者签名，macOS 可能提示“无法验证开发者”。到 **系统设置 › 隐私与安全性** 点 **仍要打开** 即可。把 App 放进「应用程序」后，可以在引导或设置里启用本机签名，更新后尽量保留已经给过的系统权限。

> 下面写的是 `main` 分支现在的功能。标了「*」的在 `v1.4.0` 安装包之后加入，要等下一个安装包，或自己从源码构建。

---

## 功能

### 两个版本都有
- **截屏识别**：默认按 `⇧⌘2` 框选，文字自动复制。满血版遇到表格、公式和复杂排版时，再用本机模型识别一次。
- **截屏翻译**：识别后翻译成你选的语言，可用 Google、微软、Apple 离线翻译；满血版还能用本机模型或你自己的 API Key。
- **长截屏**：滚动一次，拼成一张长图，可以裁切、导出和识别。
- **屏幕取色**：点一下屏幕上的像素，按选定的格式复制颜色。
- **会议录制**：录系统声音，也可以加上麦克风。按 `⌥⇧R` 开始，再按一次停止并保存，组合键可以在设置里换*。录制时状态栏图标上有一个红点，可以在设置里关掉*。
- **App 更新**：App 菜单、状态栏右键菜单*和设置里都能检查更新。

### 只有满血版有
- **批量 OCR**：图片、PDF、漫画（CBZ）放进队列，导出可搜索的双层 PDF、Markdown、Word 等格式。
- **漫画和 PDF 翻译**：在原位置换成译文，排版不变。
- **视频字幕**：音频或视频转成字幕，可以翻译、标出说话人*。
- **字幕校对**：对照原声逐句改，改过的错字可以记进词库*。
- **领域词库**：专业词和人名只维护一份，字幕、截屏识别和翻译共用*。
- **模型管理**：按这台 Mac 的内存列出能用的模型，下载、切换、删除都在设置里。
- **局域网服务**：手机或其他电脑用浏览器上传文件识别。默认关闭，打开后需要访问码*。

### 在哪里找
- 顶部菜单栏的「操作」菜单列出全部功能*，状态栏图标的右键菜单里有常用的几项。
- 「设置」（`⌘,`）左上角可以搜索每一项设置*。
- 设置可以备份成文件，再在另一台 Mac 上导入。访问码和 API Key 不会写进备份。

---

## 开发者从源码构建（可选）

```bash
git clone https://github.com/wenkaijie27-rgb/LocalOCR.git
cd LocalOCR

# 运行单元测试
swift test --package-path LocalOCR \
  -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# 打包 Apple Silicon 完整版并安装到 ~/Applications/Picktype.app
bash LocalOCR/build.sh --run

# 交叉编译打包 Intel macOS 26 Lite 特别版到指定目录
bash LocalOCR/build.sh --lite-intel --release-dir /tmp/release --version v2.0.0
```
