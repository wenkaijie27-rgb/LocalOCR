import Foundation
import Observation
import SwiftUI

public enum FormatConverterMode: String, CaseIterable, Identifiable, Sendable {
    case media
    case document

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .media: L10n.t("音视频", "Media", lang)
        case .document: L10n.t("文档", "Documents", lang)
        }
    }
}

@MainActor
@Observable
public final class FormatConverterUIState {
    public var activeMode: FormatConverterMode = .media
    public let mediaUI = MediaConverterUIState()
    public let documentUI = DocumentConverterUIState()

    public init() {}
}

public struct FormatConverterWorkbenchView: View {
    @Bindable public var mediaService: MediaConverterService
    @Bindable public var documentService: DocumentConverterService
    @Bindable public var uiState: FormatConverterUIState
    public let settings: AppSettings
    public let isLite: Bool
    public let mlxManager: MLXServerManager?
    public let lexiconStore: LexiconStore?
    public let onOpenTranslationSettings: (() -> Void)?
    public let onSendToSubtitles: ((URL) -> Void)?
    public let pipelineTelemetry: PipelineTelemetryStore?
    public let mediaPipelineUI: PipelineStripUIState?
    public let documentPipelineUI: PipelineStripUIState?

    public init(
        mediaService: MediaConverterService,
        documentService: DocumentConverterService,
        uiState: FormatConverterUIState,
        settings: AppSettings,
        isLite: Bool = false,
        mlxManager: MLXServerManager? = nil,
        lexiconStore: LexiconStore? = nil,
        pipelineTelemetry: PipelineTelemetryStore? = nil,
        mediaPipelineUI: PipelineStripUIState? = nil,
        documentPipelineUI: PipelineStripUIState? = nil,
        onOpenTranslationSettings: (() -> Void)? = nil,
        onSendToSubtitles: ((URL) -> Void)? = nil
    ) {
        self.mediaService = mediaService
        self.documentService = documentService
        self.uiState = uiState
        self.settings = settings
        self.isLite = isLite
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
        self.pipelineTelemetry = pipelineTelemetry
        self.mediaPipelineUI = mediaPipelineUI
        self.documentPipelineUI = documentPipelineUI
        self.onOpenTranslationSettings = onOpenTranslationSettings
        self.onSendToSubtitles = onSendToSubtitles
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            unifiedHeader
                .padding(.horizontal, DS.Space.page)
                .padding(.top, DS.Space.l)
                .padding(.bottom, DS.Space.m)

            Divider()

            switch uiState.activeMode {
            case .media:
                MediaConverterWorkbenchView(
                    service: mediaService,
                    uiState: uiState.mediaUI,
                    settings: settings,
                    showHeader: false,
                    pipelineTelemetry: pipelineTelemetry,
                    pipelineUI: mediaPipelineUI,
                    onSendToSubtitles: onSendToSubtitles,
                    onRoutedDocumentURLs: { urls in
                        documentService.addInputsAsync(urls)
                        uiState.activeMode = .document
                    }
                )
            case .document:
                DocumentConverterWorkbenchView(
                    service: documentService,
                    uiState: uiState.documentUI,
                    settings: settings,
                    showHeader: false,
                    isLite: isLite,
                    mlxManager: mlxManager,
                    lexiconStore: lexiconStore,
                    pipelineTelemetry: pipelineTelemetry,
                    pipelineUI: documentPipelineUI,
                    onOpenTranslationSettings: onOpenTranslationSettings,
                    onRoutedMediaURLs: { urls in
                        mediaService.addInputsAsync(urls)
                        uiState.activeMode = .media
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var unifiedHeader: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("格式转换", "Format Converter"))
                    .font(.title3.weight(.bold))
                Text(
                    uiState.activeMode == .media
                        ? t("音视频转码、无损换壳与响度归一化", "Video/audio transcode, remux & normalize")
                        : t("Markdown、Word、EPUB 与排版 PDF 互转", "Markdown, Word, EPUB & typeset PDF")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: DS.Space.s)

            Picker("", selection: $uiState.activeMode) {
                ForEach(FormatConverterMode.allCases) { mode in
                    let count = mode == .media ? mediaService.items.count : documentService.items.count
                    if count > 0 {
                        Text("\(mode.localizedTitle(lang)) (\(count))").tag(mode)
                    } else {
                        Text(mode.localizedTitle(lang)).tag(mode)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)

            statusBadge
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch uiState.activeMode {
        case .media:
            if mediaService.isFFmpegAvailable {
                let hwReady = mediaService.availableEncoders.contains("h264_videotoolbox")
                TagLabel(
                    hwReady ? t("FFmpeg · 硬件加速就绪", "FFmpeg · HW Ready") : t("FFmpeg · 已就绪", "FFmpeg · Ready"),
                    color: .green
                )
            } else {
                TagLabel(t("未检测到 FFmpeg", "FFmpeg Missing"), color: .orange)
            }
        case .document:
            if documentService.isPandocAvailable {
                TagLabel(
                    documentService.isTypstAvailable
                        ? t("Pandoc · Typst 就绪", "Pandoc · Typst Ready")
                        : t("Pandoc · 原生 PDF 就绪", "Pandoc · PDF Ready"),
                    color: .green
                )
            } else {
                TagLabel(t("原生排版就绪", "Native Engine Ready"), color: .green)
            }
        }
    }
}
