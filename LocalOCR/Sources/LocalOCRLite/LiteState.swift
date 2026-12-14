import AppKit
import Foundation
import LocalOCRCore
import Observation
import SwiftUI

public enum LiteTranslationEngine: String, CaseIterable, Identifiable, Sendable {
    case google
    case microsoft
    case appleOffline
    case customAPI = "custom_api"

    public var id: String { rawValue }

    public init(from engine: TranslationEngine) {
        switch engine {
        case .google: self = .google
        case .microsoft: self = .microsoft
        case .appleOffline: self = .appleOffline
        case .customAPI: self = .customAPI
        case .localMLX: self = .google
        }
    }

    public var coreEngine: TranslationEngine {
        switch self {
        case .google: .google
        case .microsoft: .microsoft
        case .appleOffline: .appleOffline
        case .customAPI: .customAPI
        }
    }

    public func localizedName(_ lang: AppLanguage) -> String {
        coreEngine.localizedDisplayName(lang)
    }

    public func localizedShortLabel(_ lang: AppLanguage) -> String {
        coreEngine.localizedShortLabel(lang)
    }

    public func localizedDescription(_ lang: AppLanguage) -> String {
        coreEngine.localizedTierDescription(lang)
    }
}

public enum LiteOCRStatus: Equatable, Sendable {
    case idle
    case capturing
    case analyzing
    case completed(elapsedMs: Int, charCount: Int, isVerticalJP: Bool)
    case emptyCapture
    case error(String)
}

public struct LiteOCRItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sourceText: String
    public let elapsedMs: Int
    public let isVerticalJapanese: Bool
    public var translatedText: String?
    public var translationEngineLabel: String?
    public var targetLangBadge: String?
    public var isTranslating: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceText: String,
        elapsedMs: Int,
        isVerticalJapanese: Bool,
        translatedText: String? = nil,
        translationEngineLabel: String? = nil,
        targetLangBadge: String? = nil,
        isTranslating: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceText = sourceText
        self.elapsedMs = elapsedMs
        self.isVerticalJapanese = isVerticalJapanese
        self.translatedText = translatedText
        self.translationEngineLabel = translationEngineLabel
        self.targetLangBadge = targetLangBadge
        self.isTranslating = isTranslating
    }
}

public enum LiteMainWindowTab: String, CaseIterable, Identifiable, Sendable {
    case capture
    case meeting

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("截屏与工具", "Capture & Tools", lang)
        case .meeting: L10n.t("会议录制", "Meeting Rec", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .capture: L10n.t("Vision 截屏识别、即时翻译、长截屏与像素取色", "Vision OCR, live translate, scroll stitch & color loupe", lang)
        case .meeting: L10n.t("底层直录系统声音与麦克风（零注入）", "Stealth ScreenCaptureKit system + mic capture", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .capture: "viewfinder"
        case .meeting: "waveform.badge.mic"
        }
    }
}

@MainActor
@Observable
public final class LiteInteractionState {
    var hoveredID: String?
    var copiedID: String?
    var mainDropTargeted: Bool = false
    var selectedMainTab: LiteMainWindowTab = .capture
    var onboardingStepRaw: Int = 0
    var byokAPIKeyDraft: String = ""
    var byokKeySavedHint: String?
    var screenRecordingGranted: Bool = EnvironmentSetupManager.isScreenRecordingGranted()
    var accessibilityGranted: Bool = EnvironmentSetupManager.isAccessibilityGranted()
    let hardwareProfile: HardwareProfile = HardwareProfile.detect()
    let parallaxStore = ParallaxHoverStore()
    let hotKeyRecorder = HotKeyRecorderState()
    let colorHotKeyRecorder = HotKeyRecorderState()
    let scrollHotKeyRecorder = HotKeyRecorderState()
    let popoverStudio = PopoverStudioState()
    var draftLiteWidgets: [PopoverWidgetID] = []
    var popoverSaveNotice: String? = nil
    var translationTestInput: String = "君の名は。Quick Vision OCR & Live Translation test."
    var translationTestOutput: String = ""
    var translationTestMeta: String = ""
    var isTestingTranslation: Bool = false

    let appearancePreviewParallax = ParallaxHoverStore()
    var backupIncludePresets: Bool = true
    var backupStatusMessage: String? = nil
    var backupErrorMessage: String? = nil

    private var copiedClearTask: Task<Void, Never>?

    public init() {}

    func refreshPermissions() {
        screenRecordingGranted = EnvironmentSetupManager.isScreenRecordingGranted()
        accessibilityGranted = EnvironmentSetupManager.isAccessibilityGranted()
    }

    func flashCopied(_ id: String) {
        copiedClearTask?.cancel()
        copiedID = id
        copiedClearTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                if self?.copiedID == id {
                    self?.copiedID = nil
                }
            } catch {
                // Cancelled
            }
        }
    }
}

@MainActor
@Observable
public final class LiteOCRCoordinator {
    public private(set) var status: LiteOCRStatus = .idle
    public private(set) var history: [LiteOCRItem] = []

    public let settings: AppSettings
    public var onStatusChanged: ((LiteOCRStatus) -> Void)?
    public var onHUDUpdate: ((LiteHUDPayload) -> Void)?

    private let captureProvider: any ScreenCaptureProviding = SystemScreenCaptureProvider()
    private let visionEngine = VisionOCREngine()
    private let translationService = TranslationService()
    private let clipboard = ClipboardService()

    private var activeTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var idleResetTask: Task<Void, Never>?

    public init(settings: AppSettings) {
        self.settings = settings
        if settings.translationEngine == .localMLX {
            settings.translationEngine = .google
        }
    }

    public var latestItem: LiteOCRItem? {
        history.first
    }

    public var isAnyBusy: Bool {
        if case .capturing = status { return true }
        if case .analyzing = status { return true }
        return history.contains(where: \.isTranslating)
    }

    public func warmupVision() {
        let cpuOnly = settings.computeDeviceMode == .cpuOnly
        Task.detached(priority: .utility) {
            await VisionOCREngine().warmup(cpuOnly: cpuOnly)
        }
    }

    public func startScreenshotOCR() {
        activeTask?.cancel()
        idleResetTask?.cancel()

        activeTask = Task { [weak self] in
            guard let self else { return }
            self.setStatus(.capturing)
            do {
                guard let captured = try await self.captureProvider.captureInteractive() else {
                    self.setStatus(.idle)
                    return
                }
                SoundFeedbackService.shared.play(.captureShutter, enabled: self.settings.playSound)
                defer { try? FileManager.default.removeItem(at: captured.fileURL) }
                guard !Task.isCancelled else { return }

                self.setStatus(.analyzing)
                let res = try await self.visionEngine.recognize(
                    imageURL: captured.fileURL,
                    cpuOnly: self.settings.computeDeviceMode == .cpuOnly
                )
                guard !Task.isCancelled else { return }

                let cleaned = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else {
                    self.setStatus(.emptyCapture)
                    self.scheduleIdleReset(after: .seconds(1.8))
                    return
                }

                self.clipboard.write(cleaned)
                SoundFeedbackService.shared.play(.ocrComplete, enabled: self.settings.playSound)

                let item = LiteOCRItem(
                    sourceText: cleaned,
                    elapsedMs: res.elapsedMs,
                    isVerticalJapanese: res.isVerticalJapanese
                )
                self.history.insert(item, at: 0)
                if self.history.count > 10 {
                    self.history.removeLast()
                }

                let chars = cleaned.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
                self.setStatus(.completed(elapsedMs: res.elapsedMs, charCount: chars, isVerticalJP: res.isVerticalJapanese))

                if self.settings.autoTranslateScreenshot {
                    self.translateItem(id: item.id, overwriteClipboardIfConfigured: true)
                }
                self.scheduleIdleReset(after: .seconds(2.4))
            } catch is CancellationError {
                self.setStatus(.idle)
            } catch {
                self.setStatus(.error(error.localizedDescription))
                self.scheduleIdleReset(after: .seconds(3.0))
            }
        }
    }

    public func recognizeImageFile(_ url: URL) {
        activeTask?.cancel()
        idleResetTask?.cancel()

        activeTask = Task { [weak self] in
            guard let self else { return }
            self.setStatus(.analyzing)
            do {
                let res = try await self.visionEngine.recognize(
                    imageURL: url,
                    cpuOnly: self.settings.computeDeviceMode == .cpuOnly
                )
                guard !Task.isCancelled else { return }

                let cleaned = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else {
                    self.setStatus(.emptyCapture)
                    self.scheduleIdleReset(after: .seconds(1.8))
                    return
                }

                self.clipboard.write(cleaned)
                SoundFeedbackService.shared.play(.ocrComplete, enabled: self.settings.playSound)

                let item = LiteOCRItem(
                    sourceText: cleaned,
                    elapsedMs: res.elapsedMs,
                    isVerticalJapanese: res.isVerticalJapanese
                )
                self.history.insert(item, at: 0)
                if self.history.count > 10 {
                    self.history.removeLast()
                }

                let chars = cleaned.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
                self.setStatus(.completed(elapsedMs: res.elapsedMs, charCount: chars, isVerticalJP: res.isVerticalJapanese))

                if self.settings.autoTranslateScreenshot {
                    self.translateItem(id: item.id, overwriteClipboardIfConfigured: true)
                }
                self.scheduleIdleReset(after: .seconds(2.4))
            } catch is CancellationError {
                self.setStatus(.idle)
            } catch {
                self.setStatus(.error(error.localizedDescription))
                self.scheduleIdleReset(after: .seconds(3.0))
            }
        }
    }

    public func translateItem(id: UUID, overwriteClipboardIfConfigured: Bool = false) {
        guard let item = history.first(where: { $0.id == id }) else { return }
        let source = item.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }

        translateTask?.cancel()
        mutateItem(id: id) { $0.isTranslating = true }
        onStatusChanged?(status)

        let liteEngine = LiteTranslationEngine(from: settings.translationEngine)
        let targetLang = settings.translationTargetLang
        let options = TranslationRequestOptions(
            persona: settings.translationPersona,
            customPersonaPrompt: settings.customPersonaPrompt,
            glossary: nil,
            mlxModel: nil,
            apiBaseURL: settings.customAPIBaseURL,
            apiKey: KeychainStore.loadAPIKey() ?? "",
            apiModel: settings.customAPIModel,
            usePersistentCache: settings.translationMemoryEnabled,
            fallbackToOnlineOnAppleUnavailable: true
        )
        let service = self.translationService
        let lang = settings.appLanguage

        translateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await service.translate(
                    text: source,
                    targetLang: targetLang,
                    engine: liteEngine.coreEngine,
                    mlxManager: nil,
                    options: options
                )
                guard !Task.isCancelled else { return }
                self.mutateItem(id: id) { entry in
                    entry.translatedText = res.translatedText
                    entry.translationEngineLabel = res.engineLabel
                    entry.targetLangBadge = targetLang.shortBadge
                    entry.isTranslating = false
                }
                self.onStatusChanged?(self.status)

                if overwriteClipboardIfConfigured && self.settings.copyTranslationToClipboard && !res.translatedText.isEmpty {
                    self.clipboard.write(res.translatedText)
                    SoundFeedbackService.shared.play(.copyClick, enabled: self.settings.playSound)
                    self.onHUDUpdate?(LiteHUDPayload(
                        title: L10n.t("译文已写入剪贴板 · \(res.engineLabel)", "Translation copied · \(res.engineLabel)", lang),
                        badge: "\(res.elapsedMs) ms",
                        preview: LiteHUDController.makePreview(res.translatedText),
                        iconName: "checkmark.seal.fill",
                        isError: false,
                        latestItemID: id,
                        canTranslate: false,
                        hasTranslation: true
                    ))
                }
            } catch is CancellationError {
                self.mutateItem(id: id) { $0.isTranslating = false }
                self.onStatusChanged?(self.status)
            } catch {
                self.mutateItem(id: id) { entry in
                    entry.translatedText = error.localizedDescription
                    entry.translationEngineLabel = "Error"
                    entry.targetLangBadge = targetLang.shortBadge
                    entry.isTranslating = false
                }
                self.onStatusChanged?(self.status)
            }
        }
    }

    public func copyOriginal(id: UUID) {
        guard let item = history.first(where: { $0.id == id }), !item.sourceText.isEmpty else { return }
        clipboard.write(item.sourceText)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
    }

    public func copyTranslation(id: UUID) {
        guard let item = history.first(where: { $0.id == id }),
              let tr = item.translatedText,
              !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        clipboard.write(tr)
        SoundFeedbackService.shared.play(.copyClick, enabled: settings.playSound)
    }

    public func clearHistory() {
        history.removeAll()
    }

    private func mutateItem(id: UUID, _ update: (inout LiteOCRItem) -> Void) {
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        update(&history[idx])
    }

    private func setStatus(_ newStatus: LiteOCRStatus) {
        status = newStatus
        if case .error = newStatus {
            SoundFeedbackService.shared.play(.error, enabled: settings.playSound)
        }
        onStatusChanged?(newStatus)
    }

    private func scheduleIdleReset(after duration: Duration) {
        idleResetTask?.cancel()
        idleResetTask = Task { [weak self] in
            do {
                try await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                self?.setStatus(.idle)
            } catch {
                // Cancelled
            }
        }
    }
}

struct LiteGlassPillButton: View {
    let id: String
    let title: String
    let copiedTitle: String?
    let systemImage: String?
    let uiState: LiteInteractionState
    let compact: Bool
    let action: () -> Void

    init(
        id: String,
        title: String,
        copiedTitle: String? = "✓",
        systemImage: String? = nil,
        uiState: LiteInteractionState,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.copiedTitle = copiedTitle
        self.systemImage = systemImage
        self.uiState = uiState
        self.compact = compact
        self.action = action
    }

    private var isHovered: Bool { uiState.hoveredID == id }
    private var isCopied: Bool { uiState.copiedID == id }

    var body: some View {
        Button {
            if copiedTitle != nil { uiState.flashCopied(id) }
            action()
        } label: {
            HStack(spacing: 4) {
                if isCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: compact ? 9.5 : 11, weight: .bold))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10 : 11.5, weight: .medium))
                }
                if !title.isEmpty || isCopied {
                    Text(isCopied ? (copiedTitle ?? title) : title)
                        .font(.system(size: compact ? 11 : 12, weight: .medium))
                }
            }
            .foregroundStyle(isCopied ? Color.green : (isHovered ? Color.primary : Color.primary.opacity(0.88)))
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 4.5 : 6)
            .background(isCopied ? Color.green.opacity(0.18) : (isHovered ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08)), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(isCopied ? Color.green.opacity(0.45) : (isHovered ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.12)), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                uiState.hoveredID = id
                NSCursor.pointingHand.push()
            } else {
                if uiState.hoveredID == id { uiState.hoveredID = nil }
                NSCursor.pop()
            }
        }
    }
}
