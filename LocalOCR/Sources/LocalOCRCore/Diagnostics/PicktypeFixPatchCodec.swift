import Foundation

public struct PicktypeFixSettingsChanges: Codable, Sendable, Equatable {
    public var routingMode: RoutingMode?
    public var freezeScreenOnCapture: Bool?
    public var computeDeviceMode: ComputeDeviceMode?
    public var mlxIdleTimeoutMinutes: Int?
    public var prewarmMLXOnLaunch: Bool?
    public var useHFMirror: Bool?
    public var appAppearanceMode: AppAppearanceMode?
    public var buttonHoverStyle: ButtonHoverStyle?
    public var translationEngine: TranslationEngine?
    public var translationMemoryEnabled: Bool?
    public var translationSpeculativeDecoding: Bool?

    public var mlxResidentBudgetMB: Int?
    public var mlxWiredLimitEnabled: Bool?
    public var mlxMetalCacheLimitMB: Int?
    public var mlxCacheClearIntervalPages: Int?
    public var mlxWarmImportsEnabled: Bool?
    public var coreMLComputeUnits: CoreMLComputeUnitsMode?
    public var coreMLEPCacheEnabled: Bool?
    public var visionRecognitionLevel: VisionRecognitionLevelMode?
    public var visionUsesLanguageCorrection: Bool?
    public var visionMinimumTextHeight: Double?
    public var visionCustomWordsLimit: Int?
    public var whisperVADThreshold: Double?
    public var speechMaxSegmentSeconds: Double?
    public var speakerMergeThreshold: Double?
    public var vlmMaxTokens: Int?
    public var vlmBatchSize: Int?
    public var translationTemperature: Double?
    public var translationTopP: Double?
    public var translationRepetitionPenalty: Double?
    public var translationPrefixCacheEnabled: Bool?
    public var translationSpeculativeDraftTokens: Int?
    public var textRegionScoreThreshold: Double?
    public var inpaintMaskDilatePixels: Int?

    public init() {}
}

public struct PicktypeFixPatchDocument: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var summary: String?
    public var rationale: String?
    public var settingsChanges: PicktypeFixSettingsChanges?

    public init(
        schemaVersion: Int = 1,
        summary: String? = nil,
        rationale: String? = nil,
        settingsChanges: PicktypeFixSettingsChanges? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.summary = summary
        self.rationale = rationale
        self.settingsChanges = settingsChanges
    }
}

public struct PicktypeFixFieldDiff: Identifiable, Codable, Sendable, Equatable {
    public var id: String { fieldKey }
    public let fieldKey: String
    public let labelZh: String
    public let labelEn: String
    public let beforeValue: String
    public let afterValue: String

    public init(fieldKey: String, labelZh: String, labelEn: String, beforeValue: String, afterValue: String) {
        self.fieldKey = fieldKey
        self.labelZh = labelZh
        self.labelEn = labelEn
        self.beforeValue = beforeValue
        self.afterValue = afterValue
    }

    public func localizedLabel(_ lang: AppLanguage) -> String {
        L10n.t(labelZh, labelEn, lang)
    }
}

public struct PicktypeFixPatchPreview: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let document: PicktypeFixPatchDocument
    public let diffs: [PicktypeFixFieldDiff]
    public let rejectedFields: [String]
    public let warnings: [String]
    public let sourceLabel: String

    public init(
        id: UUID = UUID(),
        document: PicktypeFixPatchDocument,
        diffs: [PicktypeFixFieldDiff],
        rejectedFields: [String],
        warnings: [String],
        sourceLabel: String
    ) {
        self.id = id
        self.document = document
        self.diffs = diffs
        self.rejectedFields = rejectedFields
        self.warnings = warnings
        self.sourceLabel = sourceLabel
    }
}

public enum PicktypeFixPatchError: LocalizedError, Sendable {
    case unparseableJSONObject
    case missingSchemaVersion
    case unsupportedSchemaVersion(Int)
    case invalidJSON(String)
    case noApplicableChanges

    public var errorDescription: String? {
        localizedMessage(.zhHans)
    }

    public func localizedMessage(_ lang: AppLanguage) -> String {
        switch self {
        case .unparseableJSONObject:
            L10n.t("未在输入中找到有效的 JSON 对象。", "Could not find a valid JSON object in the input.", lang)
        case .missingSchemaVersion:
            L10n.t("缺少整数类型的 schemaVersion 字段（应为 1）。", "Missing integer field 'schemaVersion' (expected 1).", lang)
        case .unsupportedSchemaVersion(let ver):
            L10n.t("不支持的 schemaVersion：\(ver)（仅支持 1）。", "Unsupported schemaVersion \(ver) (expected 1).", lang)
        case .invalidJSON(let detail):
            L10n.t("补丁格式无效：\(detail)", "Invalid patch JSON: \(detail)", lang)
        case .noApplicableChanges:
            L10n.t("没有检测到可安全应用的设置变更。", "No safe setting changes detected.", lang)
        }
    }
}

/// Validates and previews allowlisted `picktype-fix.json` patches; never mutates settings silently.
public enum PicktypeFixPatchCodec {
    private nonisolated static let allowedTopLevelKeys: Set<String> = [
        "schemaVersion", "summary", "rationale", "settingsChanges"
    ]
    private nonisolated static let aliasWrapperKeys: Set<String> = ["settings", "changes"]

    private nonisolated static let fullAllowedSettingKeys: Set<String> = [
        "routingMode", "freezeScreenOnCapture", "computeDeviceMode", "mlxIdleTimeoutMinutes",
        "prewarmMLXOnLaunch", "useHFMirror", "appAppearanceMode", "buttonHoverStyle",
        "translationEngine", "translationMemoryEnabled", "translationSpeculativeDecoding",
        "mlxResidentBudgetMB", "mlxWiredLimitEnabled", "mlxMetalCacheLimitMB",
        "mlxCacheClearIntervalPages", "mlxWarmImportsEnabled", "coreMLComputeUnits",
        "coreMLEPCacheEnabled", "visionRecognitionLevel", "visionUsesLanguageCorrection",
        "visionMinimumTextHeight", "visionCustomWordsLimit", "whisperVADThreshold",
        "speechMaxSegmentSeconds", "speakerMergeThreshold", "vlmMaxTokens", "vlmBatchSize",
        "translationTemperature", "translationTopP", "translationRepetitionPenalty",
        "translationPrefixCacheEnabled", "translationSpeculativeDraftTokens",
        "textRegionScoreThreshold", "inpaintMaskDilatePixels"
    ]

    private nonisolated static let liteAllowedSettingKeys: Set<String> = [
        "freezeScreenOnCapture", "computeDeviceMode", "appAppearanceMode", "buttonHoverStyle",
        "translationEngine", "translationMemoryEnabled", "visionRecognitionLevel",
        "visionUsesLanguageCorrection", "visionMinimumTextHeight"
    ]

    private nonisolated static let forbiddenKeysList: [String] = [
        "ocrBasePath", "transcribeBasePath", "lanWebEnabled", "lanWebPort", "lanWebOutputDir",
        "lanAccessCode", "lanRequireAccessCode", "customAPIBaseURL", "apiKey",
        "autoDownloadAppUpdates", "enableLocalMCPServer", "scrollCaptureOutputDir", "meetingOutputDir"
    ]

    public nonisolated static func allowedSettingKeys(isLite: Bool) -> [String] {
        Array(isLite ? liteAllowedSettingKeys : fullAllowedSettingKeys).sorted()
    }

    public nonisolated static func extractJSONPayload(from rawInput: String) -> String {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let regex = try? NSRegularExpression(pattern: #"```(?:json|JSON)?\s*(\{[\s\S]*?\})\s*```"#) {
            let ns = trimmed as NSString
            let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            if let match = matches.last(where: { m in
                let snippet = ns.substring(with: m.range(at: 1))
                return snippet.contains("schemaVersion") || snippet.contains("settingsChanges")
            }) ?? matches.first {
                return ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           start <= end {
            return String(trimmed[start...end])
        }
        return trimmed
    }

    public nonisolated static func parseAndPreview(
        rawInput: String,
        currentSnapshot: AppSettingsSnapshot,
        isLite: Bool = false,
        sourceLabel: String
    ) throws -> PicktypeFixPatchPreview {
        let payload = extractJSONPayload(from: rawInput)
        guard let data = payload.data(using: .utf8),
              let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PicktypeFixPatchError.unparseableJSONObject
        }

        guard let version = rawObj["schemaVersion"] as? Int else {
            throw PicktypeFixPatchError.missingSchemaVersion
        }
        guard version == 1 else {
            throw PicktypeFixPatchError.unsupportedSchemaVersion(version)
        }

        var rejectedFields: [String] = []
        var warnings: [String] = []
        let allowedKeys = isLite ? liteAllowedSettingKeys : fullAllowedSettingKeys
        var filteredChangesDict: [String: Any] = [:]

        func acceptSettingEntry(key: String, value: Any, prefix: String) {
            if !allowedKeys.contains(key) {
                rejectedFields.append("\(prefix)\(key)")
                return
            }
            if isLite && key == "translationEngine", let str = value as? String, str == TranslationEngine.localMLX.rawValue {
                rejectedFields.append("\(prefix)translationEngine=local_mlx")
                warnings.append(L10n.now("Lite 版不支持本地大模型翻译，已忽略。", "Lite does not support local MLX translation; ignored."))
                return
            }
            if filteredChangesDict[key] == nil {
                filteredChangesDict[key] = value
            }
        }

        // Canonical wrapper first.
        if let rawChanges = rawObj["settingsChanges"] as? [String: Any] {
            for (key, value) in rawChanges.sorted(by: { $0.key < $1.key }) {
                acceptSettingEntry(key: key, value: value, prefix: "settingsChanges.")
            }
        }

        // Common LLM wrapper aliases ("settings" / "changes") accepted gracefully when dictionaries.
        for alias in aliasWrapperKeys.sorted() {
            if let aliasDict = rawObj[alias] as? [String: Any] {
                for (key, value) in aliasDict.sorted(by: { $0.key < $1.key }) {
                    acceptSettingEntry(key: key, value: value, prefix: "\(alias).")
                }
            } else if rawObj[alias] != nil {
                rejectedFields.append(alias)
            }
        }

        // Flat top-level allowlisted keys; reject every unknown/forbidden top-level key.
        for key in rawObj.keys.sorted() where !allowedTopLevelKeys.contains(key) && !aliasWrapperKeys.contains(key) {
            if allowedKeys.contains(key) {
                acceptSettingEntry(key: key, value: rawObj[key] as Any, prefix: "")
            } else {
                rejectedFields.append(key)
            }
        }

        if !rejectedFields.isEmpty {
            warnings.append(L10n.now(
                "已自动拦截 \(rejectedFields.count) 个不在安全白名单内的字段。",
                "Blocked \(rejectedFields.count) non-allowlisted field(s)."
            ))
        }

        var sanitizedRoot: [String: Any] = [
            "schemaVersion": 1
        ]
        if let summary = rawObj["summary"] as? String { sanitizedRoot["summary"] = summary }
        if let rationale = rawObj["rationale"] as? String { sanitizedRoot["rationale"] = rationale }
        if !filteredChangesDict.isEmpty { sanitizedRoot["settingsChanges"] = filteredChangesDict }

        let sanitizedData = try JSONSerialization.data(withJSONObject: sanitizedRoot)
        let document: PicktypeFixPatchDocument
        do {
            document = try JSONDecoder().decode(PicktypeFixPatchDocument.self, from: sanitizedData)
        } catch {
            throw PicktypeFixPatchError.invalidJSON(error.localizedDescription)
        }

        let diffs = computeDiffs(document.settingsChanges, current: currentSnapshot)
        guard !diffs.isEmpty || !rejectedFields.isEmpty else {
            throw PicktypeFixPatchError.noApplicableChanges
        }

        return PicktypeFixPatchPreview(
            document: document,
            diffs: diffs,
            rejectedFields: rejectedFields,
            warnings: warnings,
            sourceLabel: sourceLabel
        )
    }

    @MainActor
    @discardableResult
    public static func apply(
        _ preview: PicktypeFixPatchPreview,
        to settings: AppSettings,
        undoManager: AppConfigurationUndoManager
    ) -> Bool {
        guard let c = preview.document.settingsChanges else { return false }
        return undoManager.performTransaction(
            scope: .allSettings,
            titleZh: "应用 AI 修复建议",
            titleEn: "Apply AI fix proposal"
        ) {
            if let v = c.routingMode { settings.routingMode = v }
            if let v = c.freezeScreenOnCapture { settings.freezeScreenOnCapture = v }
            if let v = c.computeDeviceMode { settings.computeDeviceMode = v }
            if let v = c.mlxIdleTimeoutMinutes { settings.mlxIdleTimeoutMinutes = v }
            if let v = c.prewarmMLXOnLaunch { settings.prewarmMLXOnLaunch = v }
            if let v = c.useHFMirror { settings.useHFMirror = v }
            if let v = c.appAppearanceMode { settings.appAppearanceMode = v }
            if let v = c.buttonHoverStyle { settings.buttonHoverStyle = v }
            if let v = c.translationEngine { settings.translationEngine = v }
            if let v = c.translationMemoryEnabled { settings.translationMemoryEnabled = v }
            if let v = c.translationSpeculativeDecoding { settings.translationSpeculativeDecoding = v }
            if let v = c.mlxResidentBudgetMB { settings.mlxResidentBudgetMB = v }
            if let v = c.mlxWiredLimitEnabled { settings.mlxWiredLimitEnabled = v }
            if let v = c.mlxMetalCacheLimitMB { settings.mlxMetalCacheLimitMB = v }
            if let v = c.mlxCacheClearIntervalPages { settings.mlxCacheClearIntervalPages = v }
            if let v = c.mlxWarmImportsEnabled { settings.mlxWarmImportsEnabled = v }
            if let v = c.coreMLComputeUnits { settings.coreMLComputeUnits = v }
            if let v = c.coreMLEPCacheEnabled { settings.coreMLEPCacheEnabled = v }
            if let v = c.visionRecognitionLevel { settings.visionRecognitionLevel = v }
            if let v = c.visionUsesLanguageCorrection { settings.visionUsesLanguageCorrection = v }
            if let v = c.visionMinimumTextHeight { settings.visionMinimumTextHeight = v }
            if let v = c.visionCustomWordsLimit { settings.visionCustomWordsLimit = v }
            if let v = c.whisperVADThreshold { settings.whisperVADThreshold = v }
            if let v = c.speechMaxSegmentSeconds { settings.speechMaxSegmentSeconds = v }
            if let v = c.speakerMergeThreshold { settings.speakerMergeThreshold = v }
            if let v = c.vlmMaxTokens { settings.vlmMaxTokens = v }
            if let v = c.vlmBatchSize { settings.vlmBatchSize = v }
            if let v = c.translationTemperature { settings.translationTemperature = v }
            if let v = c.translationTopP { settings.translationTopP = v }
            if let v = c.translationRepetitionPenalty { settings.translationRepetitionPenalty = v }
            if let v = c.translationPrefixCacheEnabled { settings.translationPrefixCacheEnabled = v }
            if let v = c.translationSpeculativeDraftTokens { settings.translationSpeculativeDraftTokens = v }
            if let v = c.textRegionScoreThreshold { settings.textRegionScoreThreshold = v }
            if let v = c.inpaintMaskDilatePixels { settings.inpaintMaskDilatePixels = v }
        }
    }

    public nonisolated static func patchSchemaJSON(isLite: Bool = false) -> String {
        let allowed = allowedSettingKeys(isLite: isLite)
        let obj: [String: Any] = [
            "schemaVersion": 1,
            "edition": isLite ? "Picktype Lite" : "Picktype",
            "allowedSettingsChangesKeys": allowed,
            "forbiddenKeys": forbiddenKeysList,
            "enums": [
                "routingMode": RoutingMode.allCases.map(\.rawValue),
                "computeDeviceMode": ComputeDeviceMode.allCases.map(\.rawValue),
                "appAppearanceMode": AppAppearanceMode.allCases.map(\.rawValue),
                "buttonHoverStyle": ButtonHoverStyle.allCases.map(\.rawValue),
                "coreMLComputeUnits": CoreMLComputeUnitsMode.allCases.map(\.rawValue),
                "visionRecognitionLevel": VisionRecognitionLevelMode.allCases.map(\.rawValue),
                "translationEngine": isLite
                    ? ["google", "microsoft", "apple_offline", "custom_api"]
                    : TranslationEngine.allCases.map(\.rawValue)
            ],
            "ranges": [
                "mlxResidentBudgetMB": "0...65536 (0 = auto)",
                "mlxMetalCacheLimitMB": "0...16384 (0 = auto)",
                "mlxCacheClearIntervalPages": "1...32",
                "visionMinimumTextHeight": "0.0...0.15",
                "visionCustomWordsLimit": "0...2000",
                "whisperVADThreshold": "0.10...0.90",
                "speechMaxSegmentSeconds": "8.0...30.0",
                "speakerMergeThreshold": "0.40...0.85",
                "vlmMaxTokens": "512...8192",
                "vlmBatchSize": "1...8",
                "translationTemperature": "0.0...1.0",
                "translationTopP": "0.5...1.0",
                "translationRepetitionPenalty": "1.0...1.5",
                "translationSpeculativeDraftTokens": "1...8",
                "textRegionScoreThreshold": "0.15...0.75",
                "inpaintMaskDilatePixels": "0...16"
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    private nonisolated static func computeDiffs(
        _ changes: PicktypeFixSettingsChanges?,
        current: AppSettingsSnapshot
    ) -> [PicktypeFixFieldDiff] {
        guard let c = changes else { return [] }
        var diffs: [PicktypeFixFieldDiff] = []

        func add<T: Equatable>(_ key: String, zh: String, en: String, _ before: T, _ after: T?, format: (T) -> String = { "\($0)" }) {
            guard let after, before != after else { return }
            diffs.append(PicktypeFixFieldDiff(
                fieldKey: key,
                labelZh: zh,
                labelEn: en,
                beforeValue: format(before),
                afterValue: format(after)
            ))
        }

        add("routingMode", zh: "识别方式", en: "Routing mode", current.routingMode.rawValue, c.routingMode?.rawValue)
        add("freezeScreenOnCapture", zh: "截屏时冻结屏幕", en: "Freeze screen on capture", current.freezeScreenOnCapture ?? true, c.freezeScreenOnCapture)
        add("computeDeviceMode", zh: "计算设备", en: "Compute device", current.computeDeviceMode.rawValue, c.computeDeviceMode?.rawValue)
        add("mlxIdleTimeoutMinutes", zh: "闲置释放分钟", en: "Idle unload minutes", current.mlxIdleTimeoutMinutes, c.mlxIdleTimeoutMinutes)
        add("prewarmMLXOnLaunch", zh: "启动时预加载", en: "Prewarm on launch", current.prewarmMLXOnLaunch, c.prewarmMLXOnLaunch)
        add("useHFMirror", zh: "国内模型镜像源", en: "HF mirror", current.useHFMirror, c.useHFMirror)
        add("appAppearanceMode", zh: "外观模式", en: "Appearance mode", current.appAppearanceMode.rawValue, c.appAppearanceMode?.rawValue)
        add("buttonHoverStyle", zh: "按钮悬停动效", en: "Hover style", current.buttonHoverStyle.rawValue, c.buttonHoverStyle?.rawValue)
        add("translationEngine", zh: "翻译引擎", en: "Translation engine", current.translationEngine.rawValue, c.translationEngine?.rawValue)
        add("translationMemoryEnabled", zh: "翻译记忆", en: "Translation memory", current.translationMemoryEnabled, c.translationMemoryEnabled)
        add("translationSpeculativeDecoding", zh: "投机解码", en: "Speculative decoding", current.translationSpeculativeDecoding ?? false, c.translationSpeculativeDecoding)

        add("mlxResidentBudgetMB", zh: "常驻显存预算 (MB)", en: "Resident budget (MB)", current.mlxResidentBudgetMB ?? 0, c.mlxResidentBudgetMB)
        add("mlxWiredLimitEnabled", zh: "锁页内存限制", en: "Wired limit", current.mlxWiredLimitEnabled ?? true, c.mlxWiredLimitEnabled)
        add("mlxMetalCacheLimitMB", zh: "显存缓冲上限 (MB)", en: "Buffer cache limit (MB)", current.mlxMetalCacheLimitMB ?? 0, c.mlxMetalCacheLimitMB)
        add("mlxCacheClearIntervalPages", zh: "缓存清理间隔（页）", en: "Cache clear interval (pages)", current.mlxCacheClearIntervalPages ?? 8, c.mlxCacheClearIntervalPages)
        add("mlxWarmImportsEnabled", zh: "后台提前加载模块", en: "Background module pre-import", current.mlxWarmImportsEnabled ?? true, c.mlxWarmImportsEnabled)
        add("coreMLComputeUnits", zh: "加速计算单元", en: "CoreML compute units", (current.coreMLComputeUnits ?? .all).rawValue, c.coreMLComputeUnits?.rawValue)
        add("coreMLEPCacheEnabled", zh: "保留加速编译缓存", en: "CoreML compile cache", current.coreMLEPCacheEnabled ?? true, c.coreMLEPCacheEnabled)
        add("visionRecognitionLevel", zh: "系统识别级别", en: "Vision recognition level", (current.visionRecognitionLevel ?? .accurate).rawValue, c.visionRecognitionLevel?.rawValue)
        add("visionUsesLanguageCorrection", zh: "系统语言纠错", en: "Vision language correction", current.visionUsesLanguageCorrection ?? true, c.visionUsesLanguageCorrection)
        add("visionMinimumTextHeight", zh: "最小文字高度比例", en: "Minimum text height", current.visionMinimumTextHeight ?? 0.0, c.visionMinimumTextHeight) { String(format: "%.3f", $0) }
        add("visionCustomWordsLimit", zh: "词库热词上限", en: "Custom words cap", current.visionCustomWordsLimit ?? 500, c.visionCustomWordsLimit)
        add("whisperVADThreshold", zh: "语音活动检测阈值", en: "VAD threshold", current.whisperVADThreshold ?? 0.50, c.whisperVADThreshold) { String(format: "%.2f", $0) }
        add("speechMaxSegmentSeconds", zh: "单段语音上限（秒）", en: "Max segment length (s)", current.speechMaxSegmentSeconds ?? 20.0, c.speechMaxSegmentSeconds) { String(format: "%.1f", $0) }
        add("speakerMergeThreshold", zh: "说话人合并阈值", en: "Speaker merge threshold", current.speakerMergeThreshold ?? 0.60, c.speakerMergeThreshold) { String(format: "%.2f", $0) }
        add("vlmMaxTokens", zh: "精识别最大输出长度", en: "VLM max tokens", current.vlmMaxTokens ?? 4096, c.vlmMaxTokens)
        add("vlmBatchSize", zh: "精识别批量大小", en: "VLM batch size", current.vlmBatchSize ?? 2, c.vlmBatchSize)
        add("translationTemperature", zh: "翻译采样温度", en: "Translation temperature", current.translationTemperature ?? 0.0, c.translationTemperature) { String(format: "%.2f", $0) }
        add("translationTopP", zh: "翻译核采样", en: "Translation top-p", current.translationTopP ?? 1.0, c.translationTopP) { String(format: "%.2f", $0) }
        add("translationRepetitionPenalty", zh: "翻译重复惩罚", en: "Repetition penalty", current.translationRepetitionPenalty ?? 1.0, c.translationRepetitionPenalty) { String(format: "%.2f", $0) }
        add("translationPrefixCacheEnabled", zh: "翻译前缀缓存", en: "Prefix KV cache", current.translationPrefixCacheEnabled ?? true, c.translationPrefixCacheEnabled)
        add("translationSpeculativeDraftTokens", zh: "草稿预测长度", en: "Draft tokens", current.translationSpeculativeDraftTokens ?? 3, c.translationSpeculativeDraftTokens)
        add("textRegionScoreThreshold", zh: "文字区域置信度阈值", en: "Text region threshold", current.textRegionScoreThreshold ?? 0.35, c.textRegionScoreThreshold) { String(format: "%.2f", $0) }
        add("inpaintMaskDilatePixels", zh: "擦字遮罩外扩像素", en: "Mask dilation pixels", current.inpaintMaskDilatePixels ?? 0, c.inpaintMaskDilatePixels)

        return diffs
    }
}
