---
trigger: always_on
description: LocalOCR 的文件位置、硬规则和没有的机制，配合 mac-app-change-gate.md 使用
---

# LocalOCR 档案（配合 mac-app-change-gate.md 使用）

- **版本**：完整版 `Picktype`（Apple Silicon，包 `LocalOCR`）和 `Picktype Lite`（Intel，macOS 26，不带 Python 和 MLX，包 `LocalOCRLite`）。两者保留 `local.wenkaijie.localocr` / `.lite` Bundle ID 与 `LocalOCR Local Dev` 签名证书以实现权限零中断升级。截屏识别、长截屏、取色、会议录制、提示音、状态栏、浮窗、弹窗的改动两边都做；批量、字幕、词库、模型管理、局域网只有完整版有。
- **布局和文案**：以 `.agents/rules/macos-swiftui-hig.md` 为准，由 `scripts/ui_lint.py` 检查。通用规范的 E 组不重复它的数值，只查它没覆盖的部分。
- **波及面登记**：`LocalOCR/scripts/surface_map.json`，由 `surface_check.py` 检查。加功能先在这里加一行。

| 组 | 看哪里（`LocalOCR/Sources/` 下） |
|---|---|
| 顶部菜单栏 | `LocalOCR/App/LocalOCRApp.swift` 的 `LocalOCRMenuCommands`；Lite：`LocalOCRLite/LocalOCRLiteApp.swift` 的 `setupMainMenu` |
| 状态栏 | `LocalOCR/UI/MenuBar/`；Lite：`LiteStatusBarController.swift`、`LitePopoverView.swift` |
| 弹窗组件 | `LocalOCRCore/Models/PopoverWidgetModels.swift` |
| 全局快捷键 | `LocalOCRCore/HotKey/HotKeyManager.swift` |
| 设置和搜索 | `LocalOCR/UI/Settings/`，搜索表在 `SettingsSearch.swift` |
| 存取和备份 | `LocalOCRCore/Settings/AppSettings.swift`、`SettingsBackupCodec.swift` |
| 浮窗 | `LocalOCR/UI/HUD/`、`LocalOCRLite/LiteHUDController.swift` |
| 退出和启动 | `LocalOCR/App/AppLifecycle.swift` |
| 实机测试清单 | `LocalOCR/QA_COMPUTER_USE_PROMPT.md` |

**硬规则**
- 不用 `@State`（命令行工具链编译不了），状态放进 `@Observable` 对象。
- 用户不要旧版兼容代码（2026-12-19 决定）。通用规范 D2 在这里的意思是：读不了的旧数据要说明，不需要写迁移。
- 模块化：换模型、参数或供应商不能弄坏功能；更新失败自动回到上一个模型。模型按能力分类，不按「漫画」这类功能分类；列表要全，受限的写明原因。
- 发布必须带 `.sha256` 文件，否则 App 内更新会拒绝安装。
- 交接日志：`CLAUDE_CHANGELOG.md`，最新的在最前。

**本项目没有的机制**（记录里写「本项目没有」）：设置重置（除弹窗布局外）、设置撤销。
