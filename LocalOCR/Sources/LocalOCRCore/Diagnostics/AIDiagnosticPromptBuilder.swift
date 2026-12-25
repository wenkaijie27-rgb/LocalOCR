import Foundation

public enum AIDiagnosticPromptTemplate: String, CaseIterable, Identifiable, Sendable {
    case conversationalGuide
    case taskAgent
    case githubIssue

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .conversationalGuide:
            L10n.t("对话式排障引导（ChatGPT / Gemini / Claude）", "Conversational Guide (Web LLMs)", lang)
        case .taskAgent:
            L10n.t("任务式 Agent 排查（Antigravity / Claude Code / Codex）", "Task-Oriented Agent (Local Coding Agents)", lang)
        case .githubIssue:
            L10n.t("源码级问题报告（GitHub Issue）", "Source-Level Bug Report (GitHub Issue)", lang)
        }
    }

    public func shortTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .conversationalGuide: L10n.t("对话式引导", "Guide", lang)
        case .taskAgent: L10n.t("任务式 Agent", "Agent", lang)
        case .githubIssue: L10n.t("问题报告", "Issue", lang)
        }
    }

    public func localizedSubtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .conversationalGuide:
            L10n.t("适合网页版大模型：逐步提问、给出设置路径与安全修复 JSON。", "For web/desktop LLMs: step-by-step guidance & safe picktype-fix.json.", lang)
        case .taskAgent:
            L10n.t("适合本机编程 Agent：含真实路径、只读命令、MCP 与源码链接。", "For local agents: real paths, read-only CLI, MCP & commit-pinned source links.", lang)
        case .githubIssue:
            L10n.t("已自动脱敏的精简复现报告，可直接提交至 GitHub Issue。", "Redacted reproduction report ready for GitHub Issues.", lang)
        }
    }

    public var systemImage: String {
        switch self {
        case .conversationalGuide: "bubble.left.and.text.bubble.right.fill"
        case .taskAgent: "terminal.fill"
        case .githubIssue: "ant.fill"
        }
    }
}

public struct AIDiagnosticContext: Sendable {
    public var edition: String
    public var isLite: Bool
    public var appVersion: String
    public var appBuild: String
    public var gitCommit: String
    public var gitRepoURL: String
    public var appBundlePath: String
    public var executablePath: String
    public var logsRootPath: String
    public var ocrBasePath: String
    public var transcribeBasePath: String
    public var coreMLCachePath: String
    public var localSourceRepoPath: String?
    public var hardware: HardwareProfile
    public var settingsSnapshot: AppSettingsSnapshot
    public var runtimeDiagnostics: RuntimeDiagnosticsReport?
    public var installedModelCount: Int
    public var mcpStatus: LocalMCPStatus
    public var domain: PicktypeFailureDomain
    public var userDescription: String
    public var rawLogText: String
    public var recentErrors: [String]
    public var language: AppLanguage

    public init(
        edition: String,
        isLite: Bool,
        appVersion: String,
        appBuild: String = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1",
        gitCommit: String = PicktypeBrand.gitCommit,
        gitRepoURL: String = PicktypeBrand.gitRepoURL,
        appBundlePath: String = Bundle.main.bundlePath,
        executablePath: String = Bundle.main.executablePath ?? Bundle.main.bundlePath,
        logsRootPath: String,
        ocrBasePath: String,
        transcribeBasePath: String,
        coreMLCachePath: String = CoreMLCacheManager.cacheDirectoryURL.path,
        localSourceRepoPath: String? = nil,
        hardware: HardwareProfile = HardwareProfile.detect(),
        settingsSnapshot: AppSettingsSnapshot,
        runtimeDiagnostics: RuntimeDiagnosticsReport? = nil,
        installedModelCount: Int = 0,
        mcpStatus: LocalMCPStatus = LocalMCPStatus(),
        domain: PicktypeFailureDomain = .ocrAndModels,
        userDescription: String = "",
        rawLogText: String = "",
        recentErrors: [String] = [],
        language: AppLanguage = .zhHans
    ) {
        self.edition = edition
        self.isLite = isLite
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.gitCommit = gitCommit
        self.gitRepoURL = gitRepoURL
        self.appBundlePath = appBundlePath
        self.executablePath = executablePath
        self.logsRootPath = logsRootPath
        self.ocrBasePath = ocrBasePath
        self.transcribeBasePath = transcribeBasePath
        self.coreMLCachePath = coreMLCachePath
        self.localSourceRepoPath = localSourceRepoPath ?? AIDiagnosticPromptBuilder.detectLocalSourceRepoPath(ocrBasePath: ocrBasePath)
        self.hardware = hardware
        self.settingsSnapshot = settingsSnapshot
        self.runtimeDiagnostics = runtimeDiagnostics
        self.installedModelCount = installedModelCount
        self.mcpStatus = mcpStatus
        self.domain = domain
        self.userDescription = userDescription
        self.rawLogText = rawLogText
        self.recentErrors = recentErrors
        self.language = language
    }
}

public struct AIDiagnosticPromptResult: Sendable, Equatable {
    public let template: AIDiagnosticPromptTemplate
    public let prompt: String
    public let charCount: Int
    public let estimatedTokens: Int
    public let redactionApplied: Bool
    public let includedLogLineCount: Int
    public let truncatedLogLines: Int
    public let sourceReferenceURLs: [String]
}

public enum AIDiagnosticPromptBuilder {
    public nonisolated static func detectLocalSourceRepoPath(ocrBasePath: String) -> String? {
        let expanded = (ocrBasePath as NSString).expandingTildeInPath
        let fm = FileManager.default
        let gitURL = URL(fileURLWithPath: expanded).appendingPathComponent(".git")
        let pkgURL = URL(fileURLWithPath: expanded).appendingPathComponent("LocalOCR/Package.swift")
        if fm.fileExists(atPath: gitURL.path) && fm.fileExists(atPath: pkgURL.path) {
            return expanded
        }
        return nil
    }

    public nonisolated static func sourceURLs(repoURL: String, gitCommit: String, files: [String]) -> [String] {
        let base = repoURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleaned = gitCommit.trimmingCharacters(in: .whitespacesAndNewlines)
        let ref = (cleaned.isEmpty || cleaned == "unknown") ? "main" : cleaned
        return files.map { "\(base)/blob/\(ref)/\($0)" }
    }

    public nonisolated static func compactAndRedactLogs(
        _ rawLog: String,
        maxLines: Int = 120,
        maxChars: Int = 14_000
    ) -> (text: String, includedLines: Int, truncatedLines: Int) {
        let normalized = rawLog.replacingOccurrences(of: "\r\n", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")
        guard !rawLines.isEmpty, !(rawLines.count == 1 && rawLines[0].isEmpty) else {
            return ("", 0, 0)
        }

        // Collapse consecutive duplicates.
        var collapsed: [String] = []
        collapsed.reserveCapacity(min(rawLines.count, 256))
        var i = 0
        while i < rawLines.count {
            let line = rawLines[i]
            var count = 1
            while i + count < rawLines.count && rawLines[i + count] == line { count += 1 }
            collapsed.append(count > 1 ? "\(line)  [repeated \(count) times]" : line)
            i += count
        }

        var selected: [String]
        var truncatedCount = 0
        if collapsed.count <= maxLines {
            selected = collapsed
        } else {
            let headCount = min(20, maxLines / 4)
            let tailCount = min(60, maxLines / 2)
            let headIndices = Set(0..<headCount)
            let tailStart = max(headCount, collapsed.count - tailCount)
            let tailIndices = Set(tailStart..<collapsed.count)

            let priorityKeywords = ["error", "fatal", "exception", "traceback", "failed", "crash", "401", "403", "500"]
            let middleBudget = max(0, maxLines - headIndices.count - tailIndices.count)
            var middleIndices: [Int] = []
            if middleBudget > 0 {
                for idx in headCount..<tailStart {
                    let lower = collapsed[idx].lowercased()
                    if priorityKeywords.contains(where: { lower.contains($0) }) {
                        middleIndices.append(idx)
                        if middleIndices.count >= middleBudget { break }
                    }
                }
            }
            let kept = headIndices.union(tailIndices).union(middleIndices).sorted()
            selected = []
            var prev: Int?
            for idx in kept {
                if let p = prev, idx > p + 1 {
                    selected.append("... [omitted \(idx - p - 1) lines] ...")
                }
                selected.append(collapsed[idx])
                prev = idx
            }
            truncatedCount = max(0, collapsed.count - kept.count)
        }

        var joined = selected.joined(separator: "\n")
        if joined.count > maxChars {
            let headLen = max(0, maxChars / 4)
            let tailLen = max(0, maxChars - headLen - 64)
            joined = "\(joined.prefix(headLen))\n... [log truncated for length] ...\n\(joined.suffix(tailLen))"
            truncatedCount = max(truncatedCount, 1)
        }
        return (SensitiveDataRedactor.redact(joined), selected.count, truncatedCount)
    }

    public nonisolated static func build(
        template: AIDiagnosticPromptTemplate,
        context: AIDiagnosticContext
    ) -> AIDiagnosticPromptResult {
        let lang = context.language
        let sourceFiles = context.domain.relevantSourceFiles(isLite: context.isLite)
        let refURLs = sourceURLs(repoURL: context.gitRepoURL, gitCommit: context.gitCommit, files: sourceFiles)
        let compacted = compactAndRedactLogs(context.rawLogText)
        let redactedErrors = context.recentErrors.prefix(25).map { SensitiveDataRedactor.redact($0) }
        let userDesc = SensitiveDataRedactor.redact(context.userDescription.trimmingCharacters(in: .whitespacesAndNewlines))
        let descDisplay = userDesc.isEmpty
            ? L10n.t("（未填写额外描述）", "(No extra description provided)", lang)
            : userDesc

        let snap = context.settingsSnapshot
        let keySettingsLines: [String] = context.isLite
            ? [
                "- computeDeviceMode: \(snap.computeDeviceMode.rawValue)",
                "- freezeScreenOnCapture: \(snap.freezeScreenOnCapture ?? true)",
                "- visionRecognitionLevel: \((snap.visionRecognitionLevel ?? .accurate).rawValue)",
                "- translationEngine: \(snap.translationEngine.rawValue)",
                "- appAppearanceMode: \(snap.appAppearanceMode.rawValue)"
            ]
            : [
                "- routingMode: \(snap.routingMode.rawValue)",
                "- computeDeviceMode: \(snap.computeDeviceMode.rawValue)",
                "- freezeScreenOnCapture: \(snap.freezeScreenOnCapture ?? true)",
                "- selectedVLMModel: \(snap.selectedVLMModel)",
                "- selectedLayoutModel: \(snap.selectedLayoutModel)",
                "- selectedTranslationModel: \(snap.selectedTranslationModel)",
                "- mlxResidentBudgetMB: \(snap.mlxResidentBudgetMB ?? 0) (0=auto)",
                "- coreMLComputeUnits: \((snap.coreMLComputeUnits ?? .all).rawValue)",
                "- installedModelsCount: \(context.installedModelCount)"
            ]

        let errorsBlock = redactedErrors.isEmpty
            ? L10n.t("（暂无错误记录）", "(No recorded errors)", lang)
            : redactedErrors.map { "- \($0)" }.joined(separator: "\n")

        let logBlock = compacted.text.isEmpty
            ? L10n.t("（暂无日志输出）", "(No log output yet)", lang)
            : compacted.text

        let sourceBlock = refURLs.map { "- \($0)" }.joined(separator: "\n")

        let diagLine: String = {
            if let d = context.runtimeDiagnostics {
                return "MLX \(d.mlx) · mlx-vlm \(d.mlxVLM) · mlx-lm \(d.mlxLM) · GPU \(d.gpuArchitecture) · \(d.memory.residentMB)/\(d.memory.budgetMB) MB"
            }
            return L10n.t("（后端未运行或为 Lite 版本）", "(Backend stopped or Lite edition)", lang)
        }()

        let promptText: String
        switch template {
        case .conversationalGuide:
            promptText = buildConversationalGuide(
                context: context,
                descDisplay: descDisplay,
                keySettingsLines: keySettingsLines,
                diagLine: diagLine,
                errorsBlock: errorsBlock,
                logBlock: logBlock,
                sourceBlock: sourceBlock
            )
        case .taskAgent:
            promptText = buildTaskAgent(
                context: context,
                descDisplay: descDisplay,
                keySettingsLines: keySettingsLines,
                diagLine: diagLine,
                errorsBlock: errorsBlock,
                logBlock: logBlock,
                sourceBlock: sourceBlock
            )
        case .githubIssue:
            promptText = buildGitHubIssue(
                context: context,
                descDisplay: descDisplay,
                keySettingsLines: keySettingsLines,
                diagLine: diagLine,
                errorsBlock: errorsBlock,
                logBlock: logBlock,
                sourceBlock: sourceBlock
            )
        }

        return AIDiagnosticPromptResult(
            template: template,
            prompt: promptText,
            charCount: promptText.count,
            estimatedTokens: max(1, promptText.count / 3),
            redactionApplied: true,
            includedLogLineCount: compacted.includedLines,
            truncatedLogLines: compacted.truncatedLines,
            sourceReferenceURLs: refURLs
        )
    }

    private nonisolated static func buildConversationalGuide(
        context: AIDiagnosticContext,
        descDisplay: String,
        keySettingsLines: [String],
        diagLine: String,
        errorsBlock: String,
        logBlock: String,
        sourceBlock: String
    ) -> String {
        let lang = context.language
        let settingsHint = context.isLite
            ? L10n.t("Picktype Lite 设置（外观、Vision 高级参数、翻译引擎、权限与签名）", "Picktype Lite Settings (Appearance, Vision advanced, Translation, Permissions & Signing)", lang)
            : L10n.t("Picktype 设置 → 通用与快捷键 / OCR 引擎 / 模型选择 / 高级设置 / 排障与日志", "Picktype Settings → General / OCR Engine / Model Selection / Advanced / Diagnostics & Logs", lang)
        let allowedKeysNote = context.isLite
            ? "freezeScreenOnCapture, computeDeviceMode, appAppearanceMode, buttonHoverStyle, translationEngine, translationMemoryEnabled, visionRecognitionLevel, visionUsesLanguageCorrection, visionMinimumTextHeight"
            : "routingMode, freezeScreenOnCapture, computeDeviceMode, mlxIdleTimeoutMinutes, prewarmMLXOnLaunch, useHFMirror, mlxResidentBudgetMB, mlxWiredLimitEnabled, mlxMetalCacheLimitMB, coreMLComputeUnits, coreMLEPCacheEnabled, visionRecognitionLevel, visionUsesLanguageCorrection, visionMinimumTextHeight, vlmMaxTokens, vlmBatchSize, translationTemperature, translationTopP, translationRepetitionPenalty, textRegionScoreThreshold, inpaintMaskDilatePixels"

        if lang == .en {
            return """
            You are helping me troubleshoot **\(context.edition) v\(context.appVersion)** on macOS through an interactive step-by-step conversation.

            ### Conversation Rules
            1. Start by explaining the most likely root cause in plain language.
            2. Ask **at most 1–2 short follow-up questions per turn** until we pinpoint the issue.
            3. When suggesting UI changes, cite exact menu paths: **\(settingsHint)**.
            4. If a safe settings change can fix it, output a fenced JSON block (`picktype-fix.json`, `schemaVersion: 1`) using ONLY allowlisted keys: `\(allowedKeysNote)`. Never include API keys, paths, or LAN tokens.

            ### Context Snapshot
            - Edition: \(context.edition) v\(context.appVersion) (build \(context.appBuild), commit \(context.gitCommit))
            - Hardware: \(context.hardware.chipFamily.displayName(lang: .en)) · \(context.hardware.memoryGB) GB · \(context.hardware.architecture)
            - Area: \(context.domain.localizedTitle(.en))
            - Runtime: \(diagLine)
            - Problem description: \(descDisplay)

            ### Active Settings (Redacted)
            \(keySettingsLines.joined(separator: "\n"))

            ### Recent Errors / Warnings
            \(errorsBlock)

            ### Log Excerpt (Redacted)
            ```
            \(logBlock)
            ```

            ### Example Patch Format
            ```json
            {
              "schemaVersion": 1,
              "summary": "Short title",
              "rationale": "Why this fixes the issue",
              "settingsChanges": {
                "computeDeviceMode": "auto"
              }
            }
            ```

            ### Reference Source Files
            \(sourceBlock)
            """
        }

        return """
        你现在正在通过**对话式引导**帮我排查 macOS 上的 **\(context.edition) v\(context.appVersion)** 问题。

        ### 协作规则
        1. 先用通俗语言给出最可能的原因判断，避免一次性丢出大段术语。
        2. **每轮最多问我 1～2 个简短问题**，带我一步步验证并缩小范围。
        3. 需要我点界面时，请给出精确路径：**\(settingsHint)**。
        4. 如果可以通过安全参数修改解决，请在回复末尾附上一个 `json` 代码块（`picktype-fix.json`，`schemaVersion: 1`），**仅允许**使用白名单字段：`\(allowedKeysNote)`。不要包含任何密钥、路径或访问码。

        ### 环境与问题快照
        - 版本：\(context.edition) v\(context.appVersion)（build \(context.appBuild)，commit \(context.gitCommit)）
        - 硬件：\(context.hardware.chipFamily.displayName(lang: .zhHans)) · \(context.hardware.memoryGB) GB · \(context.hardware.architecture)
        - 问题领域：\(context.domain.localizedTitle(.zhHans))
        - 运行状态：\(diagLine)
        - 问题描述：\(descDisplay)

        ### 当前关键设置（已脱敏）
        \(keySettingsLines.joined(separator: "\n"))

        ### 最近报错 / 警告
        \(errorsBlock)

        ### 日志摘要（已脱敏）
        ```
        \(logBlock)
        ```

        ### 可导入的修复建议模板
        ```json
        {
          "schemaVersion": 1,
          "summary": "简短标题",
          "rationale": "说明修改原因",
          "settingsChanges": {
            "computeDeviceMode": "auto"
          }
        }
        ```

        ### 相关源码参考
        \(sourceBlock)
        """
    }

    private nonisolated static func buildTaskAgent(
        context: AIDiagnosticContext,
        descDisplay: String,
        keySettingsLines: [String],
        diagLine: String,
        errorsBlock: String,
        logBlock: String,
        sourceBlock: String
    ) -> String {
        let lang = context.language
        let repoPathText = context.localSourceRepoPath ?? L10n.t("（未检测到本地仓库，请参考下方 commit 固定链接）", "(Local repo not detected; use pinned GitHub URLs below)", lang)
        let mcpSection: String = {
            if context.mcpStatus.isRunning, let endpoint = context.mcpStatus.endpointURL {
                return L10n.t(
                    "已运行：\(endpoint)（鉴权 Bearer Token 请在 Picktype「排障与日志」复制；可用工具：get_diagnostics / inspect_settings / inspect_models / get_patch_schema / propose_fix_patch）",
                    "Running: \(endpoint) (copy Bearer token from Picktype Diagnostics; tools: get_diagnostics / inspect_settings / inspect_models / get_patch_schema / propose_fix_patch)",
                    lang
                )
            }
            return L10n.t("未开启（默认关闭，用户可在「排障与日志」手动启用）", "Disabled (opt-in inside Diagnostics settings)", lang)
        }()

        if lang == .en {
            return """
            You are a local autonomous coding agent tasked with diagnosing and proposing a fix for **\(context.edition) v\(context.appVersion)**. Investigate thoroughly using read-only commands and source inspection before asking the user.

            ### Local Environment & Exact Paths
            - App Bundle: `\(context.appBundlePath)`
            - Executable: `\(context.executablePath)`
            - Diagnostics Root: `\(context.logsRootPath)`
              - Structured App Events: `\(context.logsRootPath)/app.jsonl`
              - Backend Log: `\(context.logsRootPath)/server.log`
            - OCR Runtime / Models Base: `\(context.ocrBasePath)`
            - Speech / Subtitles Base: `\(context.transcribeBasePath)`
            - CoreML EP Cache: `\(context.coreMLCachePath)`
            - Local Source Repo: `\(repoPathText)`
            - Local MCP Server: \(mcpSection)

            ### Read-Only CLI Commands
            ```bash
            "\(context.executablePath)" --cli diagnose --json
            "\(context.executablePath)" --cli inspect-settings --json
            "\(context.executablePath)" --cli inspect-models --json
            "\(context.executablePath)" --cli schema
            "\(context.executablePath)" --cli validate-patch /path/to/picktype-fix.json
            ```

            ### Safety Guardrails
            - Do NOT run `build.sh --run` headlessly (may trigger Keychain GUI prompts).
            - Do NOT read or echo Keychain secrets, API keys, or LAN access codes.
            - Prefer proposing a safe `picktype-fix.json` (`schemaVersion: 1`) or submitting it via `propose_fix_patch` instead of overwriting UserDefaults directly.
            - If a source code bug is found, report exact file + line + minimal patch and run unit tests before concluding.

            ### Problem Context
            - Edition: \(context.edition) v\(context.appVersion) (build \(context.appBuild), commit \(context.gitCommit))
            - Hardware: \(context.hardware.chipFamily.displayName(lang: .en)) · \(context.hardware.memoryGB) GB · \(context.hardware.architecture)
            - Domain: \(context.domain.localizedTitle(.en))
            - Runtime: \(diagLine)
            - Description: \(descDisplay)

            ### Active Settings (Redacted)
            \(keySettingsLines.joined(separator: "\n"))

            ### Recent Errors / Warnings
            \(errorsBlock)

            ### Log Excerpt (Redacted)
            ```
            \(logBlock)
            ```

            ### Pinned Source URLs
            \(sourceBlock)
            """
        }

        return """
        你是一个本机编程 Agent，请以**端到端排查任务**模式定位并解决 **\(context.edition) v\(context.appVersion)** 的问题。先利用本机路径、只读命令行和源码完成调查，最后再向用户汇报结论与修复方案。

        ### 本机环境与精确路径
        - App 包位置：`\(context.appBundlePath)`
        - 可执行文件：`\(context.executablePath)`
        - 日志根目录：`\(context.logsRootPath)`
          - 结构化事件：`\(context.logsRootPath)/app.jsonl`
          - 后端服务日志：`\(context.logsRootPath)/server.log`
        - OCR 运行环境 / 模型目录：`\(context.ocrBasePath)`
        - 语音 / 字幕目录：`\(context.transcribeBasePath)`
        - CoreML 编译缓存：`\(context.coreMLCachePath)`
        - 本地源码仓库：`\(repoPathText)`
        - 本地只读 MCP：\(mcpSection)

        ### 内置只读命令行（--cli）
        ```bash
        "\(context.executablePath)" --cli diagnose --json
        "\(context.executablePath)" --cli inspect-settings --json
        "\(context.executablePath)" --cli inspect-models --json
        "\(context.executablePath)" --cli schema
        "\(context.executablePath)" --cli validate-patch /path/to/picktype-fix.json
        ```

        ### 安全边界
        - **不要**在后台/无头环境执行 `build.sh --run`（可能触发钥匙串弹窗阻塞）。
        - **不要**读取、打印或写入钥匙串 API Key、后端鉴权令牌或局域网访问码。
        - 若只需调整配置，请生成符合白名单的 `picktype-fix.json`（`schemaVersion: 1`）并通过 `validate-patch` 校验或调用 MCP 的 `propose_fix_patch`，不要直接覆盖 UserDefaults。
        - 若确认是源码 Bug，请给出精确文件行号、最小修改方案，并附上验证命令与结果。

        ### 问题上下文
        - 版本：\(context.edition) v\(context.appVersion)（build \(context.appBuild)，commit \(context.gitCommit)）
        - 硬件：\(context.hardware.chipFamily.displayName(lang: .zhHans)) · \(context.hardware.memoryGB) GB · \(context.hardware.architecture)
        - 问题领域：\(context.domain.localizedTitle(.zhHans))
        - 运行状态：\(diagLine)
        - 问题描述：\(descDisplay)

        ### 当前关键设置（已脱敏）
        \(keySettingsLines.joined(separator: "\n"))

        ### 最近报错 / 警告
        \(errorsBlock)

        ### 日志摘要（已脱敏）
        ```
        \(logBlock)
        ```

        ### 源码链接（固定至当前 commit）
        \(sourceBlock)
        """
    }

    private nonisolated static func buildGitHubIssue(
        context: AIDiagnosticContext,
        descDisplay: String,
        keySettingsLines: [String],
        diagLine: String,
        errorsBlock: String,
        logBlock: String,
        sourceBlock: String
    ) -> String {
        """
        ## [Bug Report] \(context.edition) v\(context.appVersion) — \(context.domain.shortTitle(context.language))

        ### Environment
        | Field | Value |
        | --- | --- |
        | Edition | \(context.edition) |
        | Version | v\(context.appVersion) (build \(context.appBuild)) |
        | Commit | `\(context.gitCommit)` |
        | Hardware | \(context.hardware.chipFamily.displayName(lang: .en)) · \(context.hardware.memoryGB) GB · `\(context.hardware.architecture)` |
        | macOS | \(ProcessInfo.processInfo.operatingSystemVersionString) |
        | Runtime | \(diagLine) |

        ### Description
        \(descDisplay)

        ### Active Settings (Redacted)
        \(keySettingsLines.joined(separator: "\n"))

        ### Recent Errors / Warnings
        \(errorsBlock)

        ### Logs (Redacted)
        ```text
        \(logBlock)
        ```

        ### Relevant Source Files
        \(sourceBlock)
        """
    }
}
