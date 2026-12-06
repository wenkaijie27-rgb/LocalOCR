import AppKit
import LocalOCRCore
import SwiftUI

@main
struct LocalOCRApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle

    var body: some Scene {
        Window("LocalOCR", id: "main") {
            MainSceneHost(lifecycle: lifecycle)
                .frame(minWidth: 460, minHeight: 540)
        }
        .defaultSize(width: 540, height: 650)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)

        Window("批量 OCR / Batch OCR", id: "batch") {
            BatchOCRWindowView(
                settings: lifecycle.settings,
                batchManager: lifecycle.batchManager,
                uiState: lifecycle.uiState
            )
            .frame(minWidth: 620, minHeight: 580)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 660, height: 650)
        .windowResizability(.contentMinSize)

        Window("视频生成字幕 / Subtitles", id: "subtitle") {
            SubtitleWindowView(
                settings: lifecycle.settings,
                subtitleManager: lifecycle.subtitleManager,
                uiState: lifecycle.uiState
            )
            .frame(minWidth: 600, minHeight: 560)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 650, height: 640)
        .windowResizability(.contentMinSize)

        Window("欢迎使用 LocalOCR / Welcome", id: "onboarding") {
            OnboardingView(
                settings: lifecycle.settings,
                downloadManager: lifecycle.downloadManager,
                setupManager: lifecycle.setupManager,
                uiState: lifecycle.uiState,
                onRefreshAll: {
                    lifecycle.refreshAllScannedState()
                },
                onFinish: {
                    lifecycle.closeOnboardingAndOpenMain()
                }
            )
            .frame(minWidth: 640, minHeight: 580)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 720, height: 640)
        .windowResizability(.contentMinSize)

        Window("LocalOCR 设置 / Settings", id: "settings") {
            SettingsView(
                settings: lifecycle.settings,
                coordinator: lifecycle.coordinator,
                subtitleManager: lifecycle.subtitleManager,
                glossaryStore: lifecycle.glossaryStore,
                hotKeyManager: lifecycle.hotKeyManager,
                lanProxy: lifecycle.lanProxy,
                downloadManager: lifecycle.downloadManager,
                setupManager: lifecycle.setupManager,
                updateChecker: lifecycle.updateChecker,
                uiState: lifecycle.uiState,
                openOnboarding: {
                    lifecycle.showOnboardingWindow()
                }
            )
            .frame(minWidth: 780, minHeight: 580)
        }
        .defaultLaunchBehavior(.suppressed)
        .defaultSize(width: 860, height: 640)
        .windowResizability(.contentMinSize)
    }
}

private struct MainSceneHost: View {
    @Environment(\.openWindow) private var openWindow
    let lifecycle: AppLifecycle

    var body: some View {
        MainWindowView(
            coordinator: lifecycle.coordinator,
            settings: lifecycle.settings,
            mlxManager: lifecycle.mlxManager,
            updateChecker: lifecycle.updateChecker,
            uiState: lifecycle.uiState,
            openSettings: {
                lifecycle.showSettingsWindow()
            },
            onDroppedURLs: { urls in
                lifecycle.handleDroppedURLs(urls)
            }
        )
        .onAppear {
            let action = openWindow
            lifecycle.openMainWindow = {
                action(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openBatchWindowAction = {
                action(id: "batch")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openSubtitleWindowAction = {
                action(id: "subtitle")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openOnboardingWindowAction = {
                action(id: "onboarding")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.openSettingsWindow = {
                action(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            lifecycle.bindWindowLifecycleIfNeeded()
        }
    }
}
