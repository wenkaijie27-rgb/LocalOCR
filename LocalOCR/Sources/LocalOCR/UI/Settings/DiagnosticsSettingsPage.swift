import AppKit
import LocalOCRCore
import SwiftUI
import UniformTypeIdentifiers

struct DiagnosticsSettingsPage: View {
    @Bindable var settings: AppSettings
    let appUpdater: AppUpdateManager
    let localMCPServer: PicktypeLocalMCPServer
    let configUndoManager: AppConfigurationUndoManager
    let uiState: UIInteractionState
    let onSyncMCPServer: () -> Void
    let onApplyFixPatch: (PicktypeFixPatchPreview) -> Void

    private var lang: AppLanguage { settings.appLanguage }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    private var currentPromptResult: AIDiagnosticPromptResult {
        let context = AIDiagnosticContext(
            edition: "Picktype",
            isLite: false,
            appVersion: appUpdater.currentVersion.formatted,
            logsRootPath: DiagnosticSessionStore.shared.rootURL.path,
            ocrBasePath: settings.ocrBasePath,
            transcribeBasePath: settings.transcribeBasePath,
            settingsSnapshot: settings.makeSnapshot(),
            runtimeDiagnostics: uiState.runtimeDiagnostics,
            installedModelCount: uiState.installedModels.all.count,
            mcpStatus: uiState.localMCPStatus,
            domain: uiState.selectedDiagnosticDomain,
            userDescription: uiState.diagnosticUserDescription,
            rawLogText: DiagnosticSessionStore.shared.readCombinedLogText(maxBytes: 96_000, includeServerLog: true),
            recentErrors: DiagnosticSessionStore.shared.recentErrorLines(limit: 40),
            language: lang
        )
        return AIDiagnosticPromptBuilder.build(template: uiState.selectedPromptTemplate, context: context)
    }

    private var cliCommandsText: String {
        let bin = Bundle.main.executablePath ?? "Picktype"
        return """
        "\(bin)" --cli diagnose --json
        "\(bin)" --cli inspect-settings --json
        "\(bin)" --cli inspect-models --json
        "\(bin)" --cli schema
        "\(bin)" --cli validate-patch /path/to/picktype-fix.json
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            aiPromptsCard
            logsAndExportCard
            localDebugInterfacesCard
        }
        .onAppear {
            uiState.diagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
            uiState.localMCPStatus = localMCPServer.status
        }
        .sheet(isPresented: Binding(
            get: { uiState.showingFixImportSheet },
            set: { uiState.showingFixImportSheet = $0 }
        )) {
            PicktypeFixPatchImportSheet(
                draftText: Binding(
                    get: { uiState.fixImportDraftText },
                    set: { uiState.fixImportDraftText = $0 }
                ),
                errorMessage: uiState.fixImportError,
                lang: lang,
                onParse: parseFixDraft,
                onCancel: {
                    uiState.showingFixImportSheet = false
                    uiState.fixImportDraftText = ""
                    uiState.fixImportError = nil
                }
            )
            .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        }
        .sheet(item: Binding(
            get: { uiState.pendingFixPatchPreview },
            set: { uiState.pendingFixPatchPreview = $0 }
        )) { preview in
            PicktypeFixPatchPreviewSheet(
                preview: preview,
                lang: lang,
                onApply: {
                    uiState.pendingFixPatchPreview = nil
                    onApplyFixPatch(preview)
                },
                onCancel: {
                    uiState.pendingFixPatchPreview = nil
                }
            )
            .preferredColorScheme(settings.appAppearanceMode.colorScheme)
        }
    }

    // MARK: - Card 1: Dual-Mode AI Troubleshooting Prompts

    private var aiPromptsCard: some View {
        let result = currentPromptResult
        return SettingsCard(
            t("AI 排障提示词", "AI troubleshooting prompts"),
            subtitle: t("复制后粘贴到网页大模型或本机编程 Agent", "Copy to a web LLM or local coding agent"),
            accessory: {
                HStack(spacing: DS.Space.s) {
                    if uiState.pendingFixPatchPreview != nil {
                        Button(t("查看待审提案…", "Review Proposal…")) {
                            // Sheet is already bound to pendingFixPatchPreview
                        }
                        .controlSize(.small)
                    }
                    Button(t("导入修复建议…", "Import Fix…")) {
                        uiState.fixImportDraftText = ""
                        uiState.fixImportError = nil
                        uiState.showingFixImportSheet = true
                    }
                    .controlSize(.small)
                }
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                ScrollView(.horizontal, showsIndicators: false) { // ui-lint: allow horizontal pill strip hides scrollbar
                    HStack(spacing: DS.Space.s) {
                        ForEach(PicktypeFailureDomain.allCases) { domain in
                            let selected = uiState.selectedDiagnosticDomain == domain
                            Button {
                                uiState.selectedDiagnosticDomain = domain
                            } label: {
                                Label(domain.shortTitle(lang), systemImage: domain.systemImage)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .padding(.horizontal, DS.Space.m)
                                    .padding(.vertical, DS.Space.xs)
                                    .foregroundStyle(selected ? .white : .primary)
                                    .background(
                                        selected ? Color.accentColor : Color.primary.opacity(DS.Surface.fill),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField(
                    t("简要描述遇到的问题（可选）", "Briefly describe the issue (optional)"),
                    text: Binding(
                        get: { uiState.diagnosticUserDescription },
                        set: { uiState.diagnosticUserDescription = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)

                SettingsRow(t("提示词模式", "Prompt mode")) {
                    OptionButtons(
                        t("提示词模式", "Prompt mode"),
                        options: AIDiagnosticPromptTemplate.allCases.map { .init($0, $0.shortTitle(lang)) },
                        selection: Binding(
                            get: { uiState.selectedPromptTemplate },
                            set: { uiState.selectedPromptTemplate = $0 }
                        )
                    )
                }

                HelpText(uiState.selectedPromptTemplate.localizedSubtitle(lang))

                ScrollView(.vertical) {
                    Text(result.prompt)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DS.Space.s)
                }
                .macOSScrollGutter(leading: DS.Space.s, trailing: DS.Space.m)
                .frame(height: 180)
                .background(
                    Color.primary.opacity(DS.Surface.fill),
                    in: RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                        .strokeBorder(Color.primary.opacity(DS.Surface.stroke), lineWidth: 1)
                }

                HStack(spacing: DS.Space.s) {
                    Text(t(
                        "已自动脱敏 · \(result.charCount) 字 · 含 \(result.includedLogLineCount) 行日志",
                        "Redacted · \(result.charCount) chars · \(result.includedLogLineCount) log lines"
                    ))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.prompt, forType: .string)
                        uiState.diagnosticStatusMessage = t("已复制排障提示词", "Copied diagnostic prompt")
                        uiState.flashCopied("diag-prompt")
                    } label: {
                        Label(
                            uiState.copiedID == "diag-prompt" ? t("已复制", "Copied") : t("复制提示词", "Copy Prompt"),
                            systemImage: uiState.copiedID == "diag-prompt" ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if let msg = uiState.diagnosticStatusMessage {
                    StatusLine(msg, kind: .success)
                }
            }
        }
        .searchTarget(t("AI 排障提示词", "AI troubleshooting prompts"))
    }

    // MARK: - Card 2: Diagnostic Logs & Export

    private var logsAndExportCard: some View {
        let stats = uiState.diagnosticStorageStats
        return SettingsCard(
            t("诊断日志与导出", "Diagnostic logs & export"),
            subtitle: t("记录已脱敏事件并支持导出压缩诊断包", "Stores redacted events and exports zip bundles"),
            accessory: {
                Button(t("打开日志目录", "Open Logs")) {
                    let dir = DiagnosticSessionStore.shared.rootURL
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
                .controlSize(.small)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s) {
                    Text(t(
                        "共 \(stats.eventCount) 条事件 · 占用 \(DiagnosticStorageStats.formatBytes(stats.totalBytes))",
                        "\(stats.eventCount) events · \(DiagnosticStorageStats.formatBytes(stats.totalBytes))"
                    ))
                    .font(.callout.weight(.medium))
                    Spacer()
                }

                Text(DiagnosticSessionStore.shared.rootURL.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                SettingsRow(t("自动过期天数", "Auto-expire after")) {
                    Picker("", selection: $settings.diagnosticLogMaxAgeDays) {
                        ForEach([7, 14, 30, 90], id: \.self) { days in
                            Text(t("\(days) 天", "\(days) days")).tag(days)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }

                SettingsRow(t("单日志体积上限", "Max log file size")) {
                    Picker("", selection: $settings.diagnosticLogMaxSizeMB) {
                        ForEach([2, 5, 10, 20], id: \.self) { mb in
                            Text("\(mb) MB").tag(mb)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }

                HStack(spacing: DS.Space.s) {
                    Button(t("导出诊断包 (.zip)…", "Export Bundle (.zip)…")) {
                        exportDiagnosticZip()
                    }
                    .controlSize(.small)

                    Button(t("立即清理过期日志", "Prune Logs")) {
                        DiagnosticSessionStore.shared.pruneLogs(
                            maxAgeDays: settings.diagnosticLogMaxAgeDays,
                            maxSizeMB: settings.diagnosticLogMaxSizeMB
                        )
                        uiState.diagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
                        uiState.diagnosticStatusMessage = t("已完成日志清理", "Pruned expired logs")
                    }
                    .controlSize(.small)

                    Spacer()

                    Button(t("清空日志…", "Clear Logs…"), role: .destructive) {
                        uiState.lexiconActions.confirm(
                            title: t("清空全部诊断日志？", "Clear all diagnostic logs?"),
                            message: t("将清空应用事件与后端日志内容，不影响模型与设置。", "Clears app and backend logs without touching models or settings."),
                            confirmTitle: t("清空", "Clear")
                        ) {
                            try? DiagnosticSessionStore.shared.clearAllLogs()
                            uiState.diagnosticStorageStats = DiagnosticSessionStore.shared.storageStats()
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .searchTarget(t("诊断日志与导出", "Diagnostic logs & export"))
    }

    // MARK: - Card 3: Local Read-Only MCP & CLI

    private var localDebugInterfacesCard: some View {
        let isRunning = uiState.localMCPStatus.isRunning
        return SettingsCard(
            t("本机只读调试接口", "Local read-only debug interfaces"),
            subtitle: t("默认关闭；仅监听本机回环地址并校验令牌", "Off by default; binds to 127.0.0.1 with Bearer auth"),
            accessory: {
                TagLabel(
                    isRunning ? t("运行中", "Running") : t("已关闭", "Off"),
                    color: isRunning ? .green : .secondary
                )
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Toggle(
                    t("启用本机只读 MCP 调试服务", "Enable local read-only MCP server"),
                    isOn: Binding(
                        get: { settings.enableLocalMCPServer },
                        set: { newValue in
                            settings.enableLocalMCPServer = newValue
                            onSyncMCPServer()
                        }
                    )
                )

                if let err = uiState.localMCPStatus.lastError, !err.isEmpty {
                    StatusLine(err, kind: .warning)
                }

                if isRunning, let endpoint = uiState.localMCPStatus.endpointURL {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HStack(spacing: DS.Space.s) {
                            Text(endpoint)
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundStyle(.green)
                                .textSelection(.enabled)
                            Spacer()
                            Button(uiState.showingMCPTokenPlaintext ? t("隐藏令牌", "Hide") : t("显示令牌", "Show")) {
                                uiState.showingMCPTokenPlaintext.toggle()
                            }
                            .controlSize(.mini)
                            Button(t("复制令牌", "Copy")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(localMCPServer.authToken, forType: .string)
                                uiState.diagnosticStatusMessage = t("已复制鉴权令牌", "Copied Bearer token")
                            }
                            .controlSize(.mini)
                            Button(t("重置令牌", "Rotate")) {
                                _ = localMCPServer.rotateToken()
                            }
                            .controlSize(.mini)
                            Button(t("复制配置", "Copy Config")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(localMCPServer.clientConfigSnippet(), forType: .string)
                                uiState.diagnosticStatusMessage = t("已复制 MCP 配置 JSON", "Copied MCP JSON config")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                        }

                        if uiState.showingMCPTokenPlaintext {
                            Text("Bearer \(localMCPServer.authToken)")
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .padding(DS.Space.s)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    Color.primary.opacity(DS.Surface.fill),
                                    in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                )
                        }
                    }
                }

                GroupDivider()

                VStack(alignment: .leading, spacing: DS.Space.s) {
                    HStack {
                        Text(t("只读命令行 (--cli)", "Read-only CLI (--cli)"))
                            .font(.callout.weight(.medium))
                        Spacer()
                        Button(t("复制诊断命令", "Copy Commands")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cliCommandsText, forType: .string)
                            uiState.diagnosticStatusMessage = t("已复制只读诊断命令", "Copied CLI commands")
                        }
                        .controlSize(.small)
                    }

                    Text(cliCommandsText)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .padding(DS.Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color.primary.opacity(DS.Surface.fill),
                            in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                        )
                }
            }
        }
        .searchTarget(t("本机只读调试接口", "Local read-only debug interfaces"))
    }

    // MARK: - Actions

    private func parseFixDraft() {
        uiState.fixImportError = nil
        do {
            let preview = try PicktypeFixPatchCodec.parseAndPreview(
                rawInput: uiState.fixImportDraftText,
                currentSnapshot: settings.makeSnapshot(),
                isLite: false,
                sourceLabel: t("手动导入", "Manual Import")
            )
            uiState.showingFixImportSheet = false
            uiState.fixImportDraftText = ""
            uiState.pendingFixPatchPreview = preview
        } catch {
            uiState.fixImportError = error.localizedDescription
        }
    }

    private func exportDiagnosticZip() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "Picktype-Diagnostics.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let modelsSummary = uiState.installedModels.all.map {
            ["role": $0.role.rawValue, "id": $0.id, "runtime": $0.runtime.rawValue]
        }
        do {
            try DiagnosticSessionStore.shared.exportDiagnosticBundle(
                to: url,
                settingsSnapshot: settings.makeSnapshot(),
                runtimeEnv: settings.advancedRuntimeEnvironmentVariables(),
                edition: "Picktype",
                appVersion: appUpdater.currentVersion.formatted,
                installedModelsSummary: modelsSummary,
                runtimeDiagnostics: uiState.runtimeDiagnostics,
                includeServerLog: true
            )
            uiState.diagnosticStatusMessage = t("诊断包已导出到 \(url.lastPathComponent)", "Exported bundle to \(url.lastPathComponent)")
        } catch {
            uiState.diagnosticStatusMessage = error.localizedDescription
        }
    }
}
