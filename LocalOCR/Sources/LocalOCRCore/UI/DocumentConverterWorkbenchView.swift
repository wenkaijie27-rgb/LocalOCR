import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class DocumentConverterUIState {
    public var options = DocumentConversionOptions()
    public var selectedPresetID: String? = "to-pdf-print"
    public var showTypographyAdvanced = false
    public var newPresetName = ""
    public var isDropTargeted = false
    public var statusNote: String? = nil

    public init() {}

    public func applyPreset(_ preset: DocumentConversionPreset) {
        let keepDir = options.outputDirectory
        let keepAuthor = options.epubAuthor
        options = preset.options
        options.outputDirectory = keepDir
        if options.epubAuthor.isEmpty {
            options.epubAuthor = keepAuthor
        }
        selectedPresetID = preset.id
    }
}

public struct DocumentConverterWorkbenchView: View {
    @Bindable public var service: DocumentConverterService
    @Bindable public var uiState: DocumentConverterUIState
    public let settings: AppSettings
    public let showHeader: Bool
    public let isLite: Bool
    public let mlxManager: MLXServerManager?
    public let lexiconStore: LexiconStore?
    public let onOpenTranslationSettings: (() -> Void)?
    public let onRoutedMediaURLs: (([URL]) -> Void)?
    public let pipelineTelemetry: PipelineTelemetryStore?
    public let pipelineUI: PipelineStripUIState?

    public init(
        service: DocumentConverterService,
        uiState: DocumentConverterUIState,
        settings: AppSettings,
        showHeader: Bool = true,
        isLite: Bool = false,
        mlxManager: MLXServerManager? = nil,
        lexiconStore: LexiconStore? = nil,
        pipelineTelemetry: PipelineTelemetryStore? = nil,
        pipelineUI: PipelineStripUIState? = nil,
        onOpenTranslationSettings: (() -> Void)? = nil,
        onRoutedMediaURLs: (([URL]) -> Void)? = nil
    ) {
        self.service = service
        self.uiState = uiState
        self.settings = settings
        self.showHeader = showHeader
        self.isLite = isLite
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
        self.pipelineTelemetry = pipelineTelemetry
        self.pipelineUI = pipelineUI
        self.onOpenTranslationSettings = onOpenTranslationSettings
        self.onRoutedMediaURLs = onRoutedMediaURLs
    }

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showHeader {
                headerBar
                    .padding(.horizontal, DS.Space.page)
                    .padding(.top, DS.Space.l)
                    .padding(.bottom, DS.Space.m)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    if !service.isPandocAvailable {
                        missingPandocBanner
                    }
                    if let pipelineUI {
                        documentPipelineStrip(ui: pipelineUI)
                    }
                    presetStrip
                    dropZoneCard
                    outputFormatCard
                    aiEnhanceCard
                    structureAndOutputCard
                    queueCard
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.bottom, DS.Space.l)
            }
            .pageScrollGutter(bottom: DS.Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar
        }
        .onAppear {
            if !uiState.options.useCustomTargetLanguage {
                uiState.options.targetLanguage = settings.translationTargetLang
            }
            service.refreshToolAvailability(ocrBasePath: isLite ? nil : settings.ocrBasePath)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("文档转换", "Convert Documents"))
                    .font(.title3.weight(.bold))
                Text(t("Markdown、Word、EPUB、网页与排版 PDF 互转", "Convert Markdown, Word, EPUB, HTML & typeset PDF"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            TagLabel(
                service.isPandocAvailable
                    ? t("Pandoc · 原生 PDF 就绪", "Pandoc · PDF Ready")
                    : t("原生排版就绪", "Native Engine Ready"),
                color: .green
            )
        }
    }

    private var missingPandocBanner: some View {
        SettingsCard(
            t("可选安装 Pandoc 以解锁全部互转", "Optional: Install Pandoc for all formats"),
            subtitle: t("当前已支持原生 PDF 与常见文档基础互转", "Native PDF & basic Office conversion already work"),
            accessory: {
                HStack(spacing: DS.Space.xs) {
                    Button(t("复制命令", "Copy Command")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("brew install pandoc", forType: .string)
                        uiState.statusNote = t("已复制 brew install pandoc", "Copied brew install pandoc")
                    }
                    .controlSize(.small)
                    Button(t("重新检测", "Refresh")) {
                        service.refreshToolAvailability()
                    }
                    .controlSize(.small)
                }
            }
        ) {
            Text("brew install pandoc")
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    // MARK: - Presets

    private var presetStrip: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(t("常用预设", "Presets"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: DS.Space.xs) {
                    TextField(t("预设名称", "Preset name"), text: $uiState.newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 130)
                    Button(t("保存预设", "Save")) {
                        service.saveCustomPreset(name: uiState.newPresetName, options: uiState.options)
                        uiState.newPresetName = ""
                    }
                    .controlSize(.small)
                    .disabled(uiState.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal chip row, indicator hidden
                HStack(spacing: DS.Space.s) {
                    ForEach(DocumentConversionPreset.builtIn + service.customPresets) { preset in
                        let selected = uiState.selectedPresetID == preset.id
                        HStack(spacing: DS.Space.xs) {
                            Button {
                                uiState.applyPreset(preset)
                            } label: {
                                Label(preset.localizedName(lang), systemImage: preset.icon)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .black : .primary)
                            }
                            .buttonStyle(.plain)

                            if !preset.isBuiltIn {
                                Button {
                                    service.deleteCustomPreset(id: preset.id)
                                    if uiState.selectedPresetID == preset.id {
                                        uiState.selectedPresetID = nil
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(selected ? .black.opacity(0.7) : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.xs)
                        .background(
                            selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Drop Zone

    private var dropZoneCard: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: "doc.badge.arrow.up.fill")
                .font(.title2)
                .foregroundStyle(uiState.isDropTargeted ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(t("拖入单个或多个文档、或整个文件夹", "Drop document files or a folder here"))
                    .font(.callout.weight(.semibold))
                Text(
                    isLite
                        ? t("MD、TXT、DOCX、DOC、RTF、HTML、EPUB、PDF", "MD, TXT, DOCX, DOC, RTF, HTML, EPUB, PDF")
                        : t("MD、TXT、DOCX、DOC、HTML、EPUB、PDF、PPTX、XLSX", "MD, TXT, DOCX, DOC, HTML, EPUB, PDF, PPTX, XLSX")
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            Button {
                chooseFiles()
            } label: {
                Label(t("添加文档…", "Add Documents…"), systemImage: "plus")
            }
            .controlSize(.small)
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            uiState.isDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(DS.Surface.fill),
            in: RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
                .strokeBorder(
                    uiState.isDropTargeted ? Color.accentColor : Color.primary.opacity(DS.Surface.stroke),
                    style: StrokeStyle(lineWidth: uiState.isDropTargeted ? 1.8 : 1, dash: uiState.isDropTargeted ? [] : [5, 4])
                )
        }
        .onDrop(of: [.fileURL], isTargeted: $uiState.isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
    }

    // MARK: - Output Format & Typography

    private var outputFormatCard: some View {
        SettingsCard(t("输出格式与排版", "Output format & layout")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                WrappingFlowLayout(horizontalSpacing: DS.Space.s, verticalSpacing: DS.Space.s) {
                    ForEach(DocumentOutputFormat.allCases) { format in
                        let selected = uiState.options.outputFormat == format
                        Button {
                            uiState.options.outputFormat = format
                            uiState.selectedPresetID = nil
                        } label: {
                            Text(format.shortBadge)
                                .font(.caption.weight(selected ? .bold : .medium))
                                .foregroundStyle(selected ? .black : .primary)
                                .padding(.horizontal, DS.Space.m)
                                .padding(.vertical, DS.Space.xs)
                                .background(
                                    selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if uiState.options.outputFormat == .pdf {
                    SettingsRow(t("排版引擎", "PDF engine")) {
                        Picker("", selection: $uiState.options.pdfEngine) {
                            ForEach(DocumentPDFEngine.allCases) { engine in
                                Text(engine.localizedLabel(lang)).tag(engine)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    if uiState.options.pdfEngine == .typst && !service.isTypstAvailable {
                        HStack(spacing: DS.Space.s) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.orange)
                            Text(t("未检测到 Typst，将改用系统原生排版", "Typst not found; falls back to Native WebKit"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: DS.Space.xs)
                            Button(t("复制安装命令", "Copy brew cmd")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("brew install typst", forType: .string)
                                uiState.statusNote = t("已复制 brew install typst", "Copied brew install typst")
                            }
                            .controlSize(.mini)
                        }
                    }

                    SettingsRow(t("纸张尺寸", "Paper size")) {
                        Picker("", selection: $uiState.options.paperSize) {
                            ForEach(DocumentPaperSize.allCases) { size in
                                Text(size.localizedLabel(lang)).tag(size)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }

                if [.pdf, .html, .epub].contains(uiState.options.outputFormat) {
                    SettingsRow(t("视觉风格", "Visual style")) {
                        Picker("", selection: $uiState.options.stylePreset) {
                            ForEach(DocumentStylePreset.allCases) { preset in
                                Text(preset.localizedLabel(lang)).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }

                if uiState.options.outputFormat == .pdf {
                    DisclosureGroup(
                        t("字号与页边距", "Font size & margins"),
                        isExpanded: $uiState.showTypographyAdvanced
                    ) {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            SettingsRow(t("正文字号", "Body font size")) {
                                Stepper(
                                    "\(uiState.options.fontSizePt) pt",
                                    value: $uiState.options.fontSizePt,
                                    in: 9...16
                                )
                                .frame(width: 120)
                            }
                            SettingsRow(t("页面边距", "Page margins")) {
                                Stepper(
                                    "\(uiState.options.marginMillimeters) mm",
                                    value: $uiState.options.marginMillimeters,
                                    in: 8...36,
                                    step: 2
                                )
                                .frame(width: 120)
                            }
                        }
                        .padding(.top, DS.Space.s)
                    }
                    .font(.caption.weight(.medium))
                }

                if uiState.options.outputFormat == .md {
                    Toggle(
                        t("使用 GitHub 风格表格与任务列表", "Use GitHub Flavored Markdown (GFM)"),
                        isOn: $uiState.options.useGFM
                    )
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    // MARK: - Layer 3: Parsing, AI Polish & Convert+Translate

    private var aiEnhanceCard: some View {
        SettingsCard(t("文档解析、排版精修与翻译", "Parsing, AI polish & translation")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if !isLite {
                    SettingsRow(t("解析框架", "Parse engine")) {
                        Picker("", selection: $uiState.options.parseFramework) {
                            ForEach(DocumentParseFramework.allCases) { fw in
                                Text(fw.localizedLabel(lang)).tag(fw)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    if uiState.options.parseFramework == .auto || uiState.options.parseFramework == .picktypeVLM {
                        Toggle(
                            t("跳过 PDF 页眉页脚", "Skip PDF headers and footers"),
                            isOn: $uiState.options.skipHeadersFooters
                        )
                        .toggleStyle(.checkbox)
                    }

                    if uiState.options.parseFramework == .markitdown || uiState.options.parseFramework == .docling {
                        optionalFrameworkRow(uiState.options.parseFramework)
                    }
                }

                HStack(spacing: DS.Space.s) {
                    Toggle(
                        t("AI 排版精修", "AI layout polish"),
                        isOn: $uiState.options.aiPolishLayout
                    )
                    .toggleStyle(.checkbox)
                    Spacer(minLength: DS.Space.xs)
                    if isLite {
                        let hasKey = !(KeychainStore.loadAPIKey() ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if !hasKey {
                            Button(t("前往翻译设置…", "Translation Settings…")) {
                                onOpenTranslationSettings?()
                            }
                            .controlSize(.mini)
                        }
                    }
                }
                Text(
                    isLite
                        ? t("使用已配置的云端接口修复断行与标题", "Fix wraps and headings via configured cloud API")
                        : t("修复断行、标题层级与表格结构", "Fix line wraps, headings, and table structure")
                )
                .font(.caption2)
                .foregroundStyle(.secondary)

                Divider()

                SettingsRow(t("转换并翻译", "Translate output")) {
                    Picker("", selection: $uiState.options.translateMode) {
                        ForEach(DocumentTranslateMode.allCases) { mode in
                            Text(mode.localizedLabel(lang)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }

                if uiState.options.translateMode != .off {
                    HStack(spacing: DS.Space.m) {
                        Picker(t("目标语言", "Target"), selection: Binding(
                            get: { uiState.options.useCustomTargetLanguage ? uiState.options.targetLanguage : settings.translationTargetLang },
                            set: { next in
                                uiState.options.useCustomTargetLanguage = true
                                uiState.options.targetLanguage = next
                            }
                        )) {
                            ForEach(TranslationLanguage.allCases) { language in
                                Text(language.displayName).tag(language)
                            }
                        }
                        .frame(width: 180)

                        Spacer(minLength: DS.Space.xs)

                        let activeEngine: TranslationEngine = (isLite && settings.translationEngine == .localMLX) ? .google : settings.translationEngine
                        TagLabel(activeEngine.localizedShortLabel(lang), color: .secondary)

                        if let onOpenTranslationSettings {
                            Button(t("更改引擎…", "Engine…")) {
                                onOpenTranslationSettings()
                            }
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func optionalFrameworkRow(_ framework: DocumentParseFramework) -> some View {
        let installed = framework == .markitdown ? service.isMarkItDownAvailable : service.isDoclingAvailable
        let installing = service.installingFramework == framework
        HStack(spacing: DS.Space.s) {
            if installed {
                TagLabel(t("已安装", "Installed"), color: .green)
            } else {
                TagLabel(t("未安装", "Not installed"), color: .orange)
            }
            if let msg = service.frameworkInstallMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.xs)
            if !installed {
                Button(installing ? t("安装中…", "Installing…") : t("安装 \(framework.localizedLabel(lang))", "Install \(framework.localizedLabel(lang))")) {
                    service.installOptionalFramework(
                        framework,
                        ocrBasePath: settings.ocrBasePath,
                        useChinaMirror: settings.useHFMirror,
                        lang: lang
                    )
                }
                .controlSize(.small)
                .disabled(installing || service.installingFramework != nil)
            }
        }
    }

    // MARK: - Structure, EPUB Metadata & Output Dir

    private var structureAndOutputCard: some View {
        SettingsCard(t("结构与输出目录", "Structure & output folder")) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if uiState.options.outputFormat.supportsTOC {
                    HStack(spacing: DS.Space.m) {
                        Toggle(
                            t("生成文档目录", "Include table of contents"),
                            isOn: $uiState.options.includeTOC
                        )
                        .toggleStyle(.checkbox)
                        Spacer()
                        if uiState.options.includeTOC {
                            Stepper(
                                t("层级 \(uiState.options.tocDepth)", "Depth \(uiState.options.tocDepth)"),
                                value: $uiState.options.tocDepth,
                                in: 1...4
                            )
                            .frame(width: 120)
                        }
                    }
                }

                if uiState.options.outputFormat == .md || uiState.options.outputFormat == .html {
                    Toggle(
                        t("提取内嵌图片到同名文件夹", "Extract embedded media to subfolder"),
                        isOn: $uiState.options.extractMedia
                    )
                    .toggleStyle(.checkbox)
                }

                if uiState.options.outputFormat == .epub {
                    Divider()
                    SettingsRow(t("电子书标题", "EPUB title")) {
                        TextField(t("留空使用原文件名", "Defaults to filename"), text: $uiState.options.epubTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                    }
                    SettingsRow(t("作者", "Author")) {
                        TextField(t("可选", "Optional"), text: $uiState.options.epubAuthor)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                    }
                    SettingsRow(t("封面图片", "Cover image")) {
                        HStack(spacing: DS.Space.s) {
                            Text(
                                uiState.options.epubCoverPath.isEmpty
                                    ? t("未设置", "None")
                                    : URL(fileURLWithPath: uiState.options.epubCoverPath).lastPathComponent
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            Button(t("选择…", "Choose…")) {
                                chooseCoverImage()
                            }
                            .controlSize(.small)
                            if !uiState.options.epubCoverPath.isEmpty {
                                Button(t("清除", "Clear")) {
                                    uiState.options.epubCoverPath = ""
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Divider()
                SettingsRow(t("输出位置", "Output folder")) {
                    HStack(spacing: DS.Space.s) {
                        Text(
                            uiState.options.outputDirectory.isEmpty
                                ? t("与原文件同目录", "Same folder as source")
                                : uiState.options.outputDirectory
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        Button(t("更改…", "Choose…")) {
                            chooseOutputDirectory()
                        }
                        .controlSize(.small)
                        if !uiState.options.outputDirectory.isEmpty {
                            Button(t("重置", "Reset")) {
                                uiState.options.outputDirectory = ""
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Queue Card

    private var queueCard: some View {
        SettingsCard(
            t("转换队列", "Conversion queue"),
            subtitle: service.items.isEmpty
                ? t("添加文档后在这里查看进度与结果", "Added documents appear here")
                : t("共 \(service.items.count) 个文档", "\(service.items.count) document(s)"),
            accessory: {
                if !service.items.isEmpty && !service.isRunning {
                    Button(t("清空列表", "Clear All")) {
                        service.clearAll()
                    }
                    .controlSize(.small)
                }
            }
        ) {
            if service.items.isEmpty {
                Text(t("尚未添加文档", "No documents queued"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, DS.Space.m)
            } else {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(service.items) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }

    private func queueRow(_ item: DocumentConversionItem) -> some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: "doc.text.fill")
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(item.inputURL.lastPathComponent)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: DS.Space.s) {
                    if let probe = item.probe {
                        Text(probe.formattedSummary)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    statusLabel(item.status)
                }
            }

            Spacer(minLength: DS.Space.s)

            if case .completed(let outURL, _, _, let route) = item.status {
                TagLabel(route.badgeLabel(lang), color: .green)
                Button {
                    NSWorkspace.shared.open(outURL)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
                .help(t("打开文件", "Open file"))
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([outURL])
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help(t("在 Finder 中显示", "Reveal in Finder"))
            }

            Button {
                if item.status.isBusy {
                    service.cancelItem(id: item.id)
                } else {
                    service.removeItem(id: item.id)
                }
            } label: {
                Image(systemName: item.status.isBusy ? "stop.circle" : "xmark.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .background(Color.primary.opacity(DS.Surface.fill), in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous))
    }

    @ViewBuilder
    private func statusLabel(_ status: DocumentConversionItemStatus) -> some View {
        switch status {
        case .queued:
            Text(t("等待中", "Queued"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .converting(let stage):
            HStack(spacing: DS.Space.xs) {
                ProgressView().controlSize(.mini)
                Text(stage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        case .completed(_, let bytes, let ms, _):
            Text("\(MediaProbeInfo.formatBytes(bytes)) · \(ms) ms")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.green)
        case .failed(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
        case .cancelled:
            Text(t("已取消", "Cancelled"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bottom Bar

    private var bottomActionBar: some View {
        HStack(spacing: DS.Space.m) {
            let doneCount = service.items.filter { $0.status.isCompleted }.count
            let pendingCount = service.items.filter {
                switch $0.status {
                case .queued, .failed, .cancelled: true
                default: false
                }
            }.count
            Text(uiState.statusNote ?? t("待处理 \(pendingCount) · 已完成 \(doneCount)", "Queued \(pendingCount) · Done \(doneCount)"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if doneCount > 0 && !service.isRunning {
                Button(t("清除已完成", "Clear Done")) {
                    service.clearCompleted()
                }
                .controlSize(.small)
            }

            if service.isRunning {
                Button(t("全部取消", "Cancel All")) {
                    service.cancelAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            } else {
                Button {
                    let ctx = DocumentConversionRuntimeContext(
                        settings: settings,
                        isLite: isLite,
                        mlxManager: mlxManager,
                        lexiconStore: lexiconStore
                    )
                    service.startConversion(options: uiState.options, context: ctx, lang: lang, playSound: settings.playSound)
                } label: {
                    Label(t("开始转换", "Start Conversion"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(pendingCount == 0)
            }
        }
        .padding(.horizontal, DS.Space.page)
        .padding(.vertical, DS.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - File Pickers & Drop

    private func documentPipelineStrip(ui: PipelineStripUIState) -> some View {
        let bp = PipelineBlueprintFactory.documentConvert(
            settings: settings,
            options: uiState.options,
            isLite: isLite,
            pandocReady: service.isPandocAvailable,
            typstReady: service.isTypstAvailable,
            lang: lang
        )
        let snap = pipelineTelemetry?.snapshot(for: .documentConvert) ?? .idle
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: snap,
            uiState: ui,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                switch stage {
                case .docPolish:
                    uiState.options.aiPolishLayout = enabled
                case .docTranslate:
                    uiState.options.translateMode = enabled ? .bilingual : .off
                default:
                    break
                }
            },
            onDropInputURLs: { urls in service.addInputsAsync(urls) },
            onPickInput: { chooseFiles() },
            onRun: {
                if service.items.isEmpty {
                    chooseFiles()
                } else {
                    let ctx = DocumentConversionRuntimeContext(
                        settings: settings,
                        isLite: isLite,
                        mlxManager: mlxManager,
                        lexiconStore: lexiconStore
                    )
                    service.startConversion(options: uiState.options, context: ctx, lang: lang, playSound: settings.playSound)
                }
            },
            onStop: { service.cancelAll() }
        ) { node in
            switch node.id {
            case .docParse:
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Picker(t("解析框架", "Framework"), selection: $uiState.options.parseFramework) {
                        ForEach(DocumentParseFramework.allCases.filter { !isLite || !$0.isFullOnly }) { fw in
                            Text(fw.localizedLabel(lang)).tag(fw)
                        }
                    }
                    Toggle(t("跳过页眉页脚", "Skip headers/footers"), isOn: $uiState.options.skipHeadersFooters)
                        .controlSize(.small)
                }
            case .docTranslate:
                Picker(t("翻译模式", "Mode"), selection: $uiState.options.translateMode) {
                    ForEach(DocumentTranslateMode.allCases) { m in
                        Text(m.localizedLabel(lang)).tag(m)
                    }
                }
            case .docExport:
                Picker(t("目标格式", "Output"), selection: $uiState.options.outputFormat) {
                    ForEach(DocumentOutputFormat.allCases) { f in
                        Text(f.shortBadge).tag(f)
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        let baseExts = isLite
            ? DocumentConverterService.supportedInputExtensions.subtracting(["pptx", "xlsx"])
            : DocumentConverterService.supportedInputExtensions
        panel.allowedContentTypes = Array(baseExts).sorted().compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            service.addInputsAsync(panel.urls)
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            uiState.options.outputDirectory = url.path
        }
    }

    private func chooseCoverImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        if panel.runModal() == .OK, let url = panel.url {
            uiState.options.epubCoverPath = url.path
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var matched = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            matched = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = {
                    if let u = item as? URL { return u }
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    return nil
                }()
                if let url {
                    Task.detached(priority: .userInitiated) {
                        let docURLs = DocumentConverterService.collectSupportedInputs(from: [url])
                        let mediaURLs = docURLs.isEmpty ? MediaConverterService.collectSupportedInputs(from: [url]) : []
                        await MainActor.run {
                            if !docURLs.isEmpty {
                                service.addInputsAsync(docURLs)
                            } else if !mediaURLs.isEmpty, let onRoutedMediaURLs {
                                onRoutedMediaURLs(mediaURLs)
                            }
                        }
                    }
                }
            }
        }
        return matched
    }
}
