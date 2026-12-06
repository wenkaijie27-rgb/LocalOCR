import AppKit
import LocalOCRCore
import SwiftUI

@MainActor
final class LiteAppLifecycle: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let settings: AppSettings
    let coordinator: LiteOCRCoordinator
    let hotKeyManager = HotKeyManager()
    let setupManager = EnvironmentSetupManager()
    let uiState = LiteInteractionState()

    private var statusBarController: LiteStatusBarController?
    private var hudController: LiteHUDController?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    override init() {
        let settings = AppSettings()
        let coordinator = LiteOCRCoordinator(settings: settings)
        self.settings = settings
        self.coordinator = coordinator
        self.uiState.byokAPIKeyDraft = KeychainStore.loadAPIKey() ?? ""
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()

        let hud = LiteHUDController(coordinator: coordinator)
        let controller = LiteStatusBarController(
            coordinator: coordinator,
            settings: settings,
            uiState: uiState,
            openSettings: { [weak self] in self?.showSettingsWindow() },
            openOnboarding: { [weak self] in self?.showOnboardingWindow() }
        )
        self.hudController = hud
        self.statusBarController = controller

        coordinator.onStatusChanged = { [weak self] status in
            self?.statusBarController?.update(for: status)
            self?.hudController?.handleStatusChange(status)
        }
        coordinator.onHUDUpdate = { [weak self] payload in
            self?.hudController?.show(payload: payload)
        }
        controller.update(for: coordinator.status)

        _ = hotKeyManager.register(binding: settings.activeHotKey) { [weak self] in
            self?.coordinator.startScreenshotOCR()
        }

        coordinator.warmupVision()

        if !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.showOnboardingWindow()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Native macOS Top Menu Bar (Settings ⌘,, Edit, Actions, Window)

    func setupMainMenu() {
        let lang = settings.appLanguage
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

        let mainMenu = NSMenu()

        // 1. App Menu (LocalOCR Lite)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: t("关于 LocalOCR Lite", "About LocalOCR Lite"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: t("设置…", "Settings…"), action: #selector(menuShowSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        let onboardingItem = NSMenuItem(title: t("权限与持久化签名…", "Permissions & Signing…"), action: #selector(menuShowOnboarding), keyEquivalent: "")
        onboardingItem.target = self
        appMenu.addItem(onboardingItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("隐藏 LocalOCR Lite", "Hide LocalOCR Lite"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: t("隐藏其他", "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: t("显示全部", "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("退出 LocalOCR Lite", "Quit LocalOCR Lite"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit Menu (standard Copy/Paste inside API fields & selected OCR text)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: t("编辑", "Edit"))
        editMenu.addItem(withTitle: t("撤销", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: t("重做", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: t("拷贝", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. Actions Menu
        let actionsMenuItem = NSMenuItem()
        let actionsMenu = NSMenu(title: t("操作", "Actions"))

        let captureItem = NSMenuItem(title: t("截屏识别", "Capture Screenshot OCR"), action: #selector(menuCaptureOCR), keyEquivalent: "")
        captureItem.target = self
        actionsMenu.addItem(captureItem)

        let copySourceItem = NSMenuItem(title: t("复制最新原文", "Copy Latest Source"), action: #selector(menuCopyLatestSource), keyEquivalent: "C")
        copySourceItem.target = self
        actionsMenu.addItem(copySourceItem)

        let copyTransItem = NSMenuItem(title: t("复制最新译文", "Copy Latest Translation"), action: #selector(menuCopyLatestTranslation), keyEquivalent: "c")
        copyTransItem.keyEquivalentModifierMask = [.command, .option]
        copyTransItem.target = self
        actionsMenu.addItem(copyTransItem)

        actionsMenu.addItem(.separator())

        let clearHistItem = NSMenuItem(title: t("清空历史记录", "Clear History"), action: #selector(menuClearHistory), keyEquivalent: "")
        clearHistItem.target = self
        actionsMenu.addItem(clearHistItem)

        actionsMenuItem.submenu = actionsMenu
        mainMenu.addItem(actionsMenuItem)

        // 4. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: t("窗口", "Window"))
        windowMenu.addItem(withTitle: t("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: t("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func menuShowSettings() { showSettingsWindow() }
    @objc private func menuShowOnboarding() { showOnboardingWindow() }
    @objc private func menuCaptureOCR() { coordinator.startScreenshotOCR() }
    @objc private func menuCopyLatestSource() {
        if let id = coordinator.latestItem?.id { coordinator.copyOriginal(id: id) }
    }
    @objc private func menuCopyLatestTranslation() {
        if let id = coordinator.latestItem?.id { coordinator.copyTranslation(id: id) }
    }
    @objc private func menuClearHistory() { coordinator.clearHistory() }

    // MARK: - Windows

    func showSettingsWindow() {
        setupMainMenu()
        if uiState.draftLiteWidgets.isEmpty {
            uiState.draftLiteWidgets = settings.litePopoverWidgets
        }
        if settingsWindow == nil {
            let view = LiteSettingsView(
                settings: settings,
                hotKeyManager: hotKeyManager,
                coordinator: coordinator,
                setupManager: setupManager,
                uiState: uiState,
                openOnboarding: { [weak self] in self?.showOnboardingWindow() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 700),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-settings")
            window.title = L10n.t("LocalOCR Lite 设置", "LocalOCR Lite Settings", settings.appLanguage)
            window.contentMinSize = NSSize(width: 560, height: 600)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: view)
            window.center()
            self.settingsWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showOnboardingWindow() {
        setupMainMenu()
        uiState.refreshPermissions()
        if onboardingWindow == nil {
            let view = LiteOnboardingView(
                settings: settings,
                setupManager: setupManager,
                uiState: uiState,
                onFinish: { [weak self] in self?.closeOnboarding() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 500),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-onboarding")
            window.title = L10n.t("LocalOCR Lite 欢迎引导", "LocalOCR Lite Welcome", settings.appLanguage)
            window.contentMinSize = NSSize(width: 560, height: 480)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: view)
            window.center()
            self.onboardingWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        onboardingWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeOnboarding() {
        onboardingWindow?.close()
        syncActivationPolicyAfterWindowChange()
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        Task { @MainActor [weak self] in
            guard let self else { return }
            let settingsVisible = (self.settingsWindow?.isVisible == true) && (self.settingsWindow !== closing)
            let onboardingVisible = (self.onboardingWindow?.isVisible == true) && (self.onboardingWindow !== closing)
            if !settingsVisible && !onboardingVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func syncActivationPolicyAfterWindowChange() {
        let anyVisible = (settingsWindow?.isVisible == true) || (onboardingWindow?.isVisible == true)
        if !anyVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@main
struct LocalOCRLiteApp: App {
    @NSApplicationDelegateAdaptor(LiteAppLifecycle.self) private var lifecycle

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
