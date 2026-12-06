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

        let controller = LiteStatusBarController(
            coordinator: coordinator,
            settings: settings,
            uiState: uiState,
            openSettings: { [weak self] in self?.showSettingsWindow() },
            openOnboarding: { [weak self] in self?.showOnboardingWindow() }
        )
        self.statusBarController = controller

        coordinator.onStatusChanged = { [weak self] status in
            self?.statusBarController?.update(for: status)
        }
        controller.update(for: coordinator.status)

        hotKeyManager.register(preset: settings.hotKeyPreset) { [weak self] in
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

    func showSettingsWindow() {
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
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 590),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-settings")
            window.title = "LocalOCR Lite Settings"
            window.contentMinSize = NSSize(width: 520, height: 540)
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
        uiState.refreshPermissions()
        if onboardingWindow == nil {
            let view = LiteOnboardingView(
                settings: settings,
                setupManager: setupManager,
                uiState: uiState,
                onFinish: { [weak self] in self?.closeOnboarding() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("lite-onboarding")
            window.title = "LocalOCR Lite Welcome"
            window.contentMinSize = NSSize(width: 540, height: 460)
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
