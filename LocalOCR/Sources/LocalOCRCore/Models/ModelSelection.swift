import Foundation
import Observation

// MARK: - Selection per role

@MainActor
public extension AppSettings {
    /// The model the role uses ("" = off for optional roles). Reuses the keys the app always had.
    func selectedModelID(for role: ModelRole) -> String {
        switch role {
        case .fineOCR: selectedVLMModel
        case .layout: selectedLayoutModel
        case .textRegions: selectedTextRegionsModel
        case .cropText: selectedCropTextModel
        case .translateLocal: selectedTranslationModel
        case .transcribe: subtitleModel
        case .voiceActivity: selectedVADModel
        case .speakers: selectedSpeakersModel
        case .wordTimes: selectedWordTimesModel
        case .inpaint: selectedInpaintModel
        }
    }

    func setSelectedModelID(_ id: String, for role: ModelRole) {
        switch role {
        case .fineOCR: selectedVLMModel = id
        case .layout: selectedLayoutModel = id
        case .textRegions: selectedTextRegionsModel = id
        case .cropText: selectedCropTextModel = id
        case .translateLocal: selectedTranslationModel = id
        case .transcribe: subtitleModel = id
        case .voiceActivity: selectedVADModel = id
        case .speakers: selectedSpeakersModel = id
        case .wordTimes: selectedWordTimesModel = id
        case .inpaint: selectedInpaintModel = id
        }
    }

    /// Moves a user who never picked a transcription model to the default one, once it is installed.
    func adoptDefaultTranscribeModelIfUnchosen() {
        guard !hasChosenTranscribeModel else { return }
        let id = AppSettings.unchosenTranscribeModel(transcribeBasePath: transcribeBasePath)
        if id != subtitleModel { switchModel(id, for: .transcribe) }
    }

    /// The model the role used before its last switch: kept so a failing new model can fall back to it.
    func previousModelID(for role: ModelRole) -> String? {
        let value = previousModelByRole[role.rawValue] ?? ""
        return value.isEmpty ? nil : value
    }

    func setPreviousModelID(_ id: String?, for role: ModelRole) {
        var next = previousModelByRole
        next[role.rawValue] = (id?.isEmpty ?? true) ? nil : id
        previousModelByRole = next
    }

    /// Switches a role in one step and remembers what it used before.
    func switchModel(_ id: String, for role: ModelRole) {
        let current = selectedModelID(for: role)
        guard current.lowercased() != id.lowercased() else { return }
        if !current.isEmpty, !(ModelCatalog.entry(id: current)?.isSystem ?? false) {
            setPreviousModelID(current, for: role)
        }
        setSelectedModelID(id, for: role)
    }
}

// MARK: - Where a model is on disk

/// Finds an installed model by id without scanning everything (pipelines call this per job).
public enum ModelLocator {
    @MainActor
    public static func locate(id: String, role: ModelRole, settings: AppSettings) -> URL? {
        locate(id: id, role: role, ocrBasePath: settings.ocrBasePath, transcribeBasePath: settings.transcribeBasePath)
    }

    /// The installed folder (HF snapshot, local folder) or file (speech models) for `id`, or nil.
    public static func locate(id: String, role: ModelRole, ocrBasePath: String, transcribeBasePath: String) -> URL? {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("system.") else { return nil }
        let fm = FileManager.default
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
            return fm.fileExists(atPath: url.path) ? url : nil
        }
        if role.storesInSpeechFolder {
            let dir = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
                .appendingPathComponent("models", isDirectory: true)
            // A whisper.cpp file name, or a speech model folder named after its repository.
            let file = dir.appendingPathComponent(trimmed.contains("/") ? SpeechModelKind.folderName(for: trimmed) : trimmed)
            return fm.fileExists(atPath: file.path) ? file : nil
        }
        let hub = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("models/hub", isDirectory: true)
        let wanted = "models--" + trimmed.replacingOccurrences(of: "/", with: "--")
        // HF cache folder names keep the repo's case; ids typed by hand may not.
        let names = (try? fm.contentsOfDirectory(atPath: hub.path)) ?? []
        guard let folder = names.first(where: { $0.lowercased() == wanted.lowercased() }) else { return nil }
        return LocalModelScanner.latestSnapshot(in: hub.appendingPathComponent(folder, isDirectory: true))
    }
}

// MARK: - Fallback chain at run time

/// What a pipeline step runs with after the fallback chain.
public struct ResolvedModel: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        case selected
        case previousVersion
        case systemBuiltIn
        /// Not installed here; passed through by id (the MLX server fetches Hugging Face ids it lacks).
        case byIDOnly
    }

    public let role: ModelRole
    public let id: String
    /// The file or folder to load (nil for system models and ids passed through).
    public let path: URL?
    public let origin: Origin

    public var isSystem: Bool { origin == .systemBuiltIn }
}

/// A notice that a role is running on a fallback, shown on the model page and in the status line.
public struct ModelFallbackNotice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let role: ModelRole
    public let failedID: String
    public let usedID: String?
    public let reason: String
    public let date: Date

    public init(role: ModelRole, failedID: String, usedID: String?, reason: String, date: Date = Date()) {
        self.id = UUID()
        self.role = role
        self.failedID = failedID
        self.usedID = usedID
        self.reason = reason
        self.date = date
    }

    public func localizedText(_ lang: AppLanguage) -> String {
        let failed = Self.shortName(failedID)
        let roleName = role.localizedTitle(lang)
        guard let usedID else {
            return L10n.t("\(roleName)：\(failed) 用不了（\(reason)），这一步已跳过", "\(roleName): \(failed) failed (\(reason)); step skipped", lang)
        }
        let used = ModelCatalog.entry(id: usedID)?.localizedName(lang) ?? Self.shortName(usedID)
        return L10n.t("\(roleName)：\(failed) 用不了（\(reason)），已改用 \(used)", "\(roleName): \(failed) failed (\(reason)); using \(used)", lang)
    }

    static func shortName(_ id: String) -> String {
        if id.hasPrefix("/") { return URL(fileURLWithPath: id).lastPathComponent }
        return id.split(separator: "/").last.map(String.init) ?? id
    }
}

@MainActor
@Observable
public final class ModelNoticeCenter {
    public static let shared = ModelNoticeCenter()
    public private(set) var notices: [ModelFallbackNotice] = []

    public init() {}

    public func post(_ notice: ModelFallbackNotice) {
        notices.removeAll { $0.role == notice.role }
        notices.insert(notice, at: 0)
        if notices.count > ModelRole.allCases.count { notices.removeLast() }
    }

    public func clear(role: ModelRole) {
        notices.removeAll { $0.role == role }
    }

    public func clearAll() { notices.removeAll() }
}

public enum ModelResolver {
    /// Picks what a role runs with: the selected model, then the previous version, then the system
    /// built-in. A pure function of the inputs, so it is tested without touching the disk.
    public static func resolve(
        role: ModelRole,
        selectedID: String,
        previousID: String?,
        locate: (String) -> URL?,
        validate: (URL, String) -> ModelCheckResult
    ) -> (model: ResolvedModel?, notice: ModelFallbackNotice?) {
        let selected = selectedID.trimmingCharacters(in: .whitespacesAndNewlines)
        if selected.isEmpty, role.isOptional {
            return (nil, nil)
        }
        if let system = ModelCatalog.entry(id: selected), system.isSystem {
            return (ResolvedModel(role: role, id: system.id, path: nil, origin: .systemBuiltIn), nil)
        }

        var reason = L10n.now("没有安装", "not installed")
        var missing = true
        if !selected.isEmpty, let url = locate(selected) {
            let check = validate(url, selected)
            if check.ok {
                return (ResolvedModel(role: role, id: selected, path: url, origin: .selected), nil)
            }
            missing = false
            reason = check.message ?? L10n.now("文件损坏", "the file is damaged")
        }

        if let previous = previousID, previous.lowercased() != selected.lowercased(), let url = locate(previous), validate(url, previous).ok {
            let notice = ModelFallbackNotice(role: role, failedID: selected, usedID: previous, reason: reason)
            return (ResolvedModel(role: role, id: previous, path: url, origin: .previousVersion), notice)
        }

        if let systemID = role.systemFallbackID, !missing || selected.isEmpty {
            let notice = ModelFallbackNotice(role: role, failedID: selected, usedID: systemID, reason: reason)
            return (ResolvedModel(role: role, id: systemID, path: nil, origin: .systemBuiltIn), notice)
        }

        // Not on disk and nothing to fall back to: an MLX role still runs by id (the server downloads it);
        // a role whose files the app must hand over is skipped.
        if !selected.isEmpty, missing, role.runtimes.contains(.mlx) {
            return (ResolvedModel(role: role, id: selected, path: nil, origin: .byIDOnly), nil)
        }
        if let systemID = role.systemFallbackID {
            let notice = ModelFallbackNotice(role: role, failedID: selected, usedID: systemID, reason: reason)
            return (ResolvedModel(role: role, id: systemID, path: nil, origin: .systemBuiltIn), notice)
        }
        let notice = selected.isEmpty ? nil : ModelFallbackNotice(role: role, failedID: selected, usedID: nil, reason: reason)
        return (nil, notice)
    }

    /// The resolver against the real disk, posting any fallback to `ModelNoticeCenter`.
    @MainActor
    public static func resolve(_ role: ModelRole, settings: AppSettings, postNotice: Bool = true) -> ResolvedModel? {
        let result = resolve(
            role: role,
            selectedID: settings.selectedModelID(for: role),
            previousID: settings.previousModelID(for: role),
            locate: { ModelLocator.locate(id: $0, role: role, settings: settings) },
            validate: { url, id in
                let runtime = ModelCatalog.entry(id: id)?.runtime ?? runtimeOnDisk(url, role: role)
                guard let adapter = ModelRuntimeAdapters.adapter(for: runtime) else { return .failed(L10n.now("格式不支持", "Format not supported")) }
                return adapter.validate(url)
            }
        )
        if postNotice {
            if let notice = result.notice {
                ModelNoticeCenter.shared.post(notice)
            } else if result.model?.origin == .selected {
                ModelNoticeCenter.shared.clear(role: role)
            }
        }
        return result.model
    }

    /// The second text-region model's file, when one is set, installed and not the same as the first; else nil.
    @MainActor
    public static func secondTextRegionsPath(settings: AppSettings) -> URL? {
        let id = settings.secondTextRegionsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.lowercased() != settings.selectedTextRegionsModel.lowercased(),
              let folder = ModelLocator.locate(id: id, role: .textRegions, settings: settings) else { return nil }
        let first = loadablePath(.textRegions, settings: settings)
        let second = ONNXRuntimeAdapter().loadablePath(in: folder)
        return second == first ? nil : second
    }

    /// The path a pipeline loads for a role (the adapter picks the file inside the model folder).
    @MainActor
    public static func loadablePath(_ role: ModelRole, settings: AppSettings) -> URL? {
        guard let resolved = resolve(role, settings: settings), let path = resolved.path else { return nil }
        let runtime = ModelCatalog.entry(id: resolved.id)?.runtime ?? runtimeOnDisk(path, role: role)
        return ModelRuntimeAdapters.adapter(for: runtime)?.loadablePath(in: path)
    }

    /// The id a pipeline passes on (MLX roles): the resolved model's id, or its folder for previous versions.
    @MainActor
    public static func modelArgument(_ role: ModelRole, settings: AppSettings) -> String {
        guard let resolved = resolve(role, settings: settings) else { return "" }
        switch resolved.origin {
        case .selected, .byIDOnly: return resolved.id
        case .previousVersion: return resolved.path?.path ?? resolved.id
        case .systemBuiltIn: return ""
        }
    }

    /// Records a load failure seen at run time (the model was there but could not run) and returns the
    /// next model to try: the previous version, then the system built-in, then nothing.
    @MainActor
    public static func reportLoadFailure(_ role: ModelRole, failedID: String, reason: String, settings: AppSettings) -> ResolvedModel? {
        if let previous = settings.previousModelID(for: role), previous.lowercased() != failedID.lowercased(),
           let url = ModelLocator.locate(id: previous, role: role, settings: settings) {
            ModelNoticeCenter.shared.post(ModelFallbackNotice(role: role, failedID: failedID, usedID: previous, reason: reason))
            return ResolvedModel(role: role, id: previous, path: url, origin: .previousVersion)
        }
        let systemID = role.systemFallbackID
        ModelNoticeCenter.shared.post(ModelFallbackNotice(role: role, failedID: failedID, usedID: systemID, reason: reason))
        return systemID.map { ResolvedModel(role: role, id: $0, path: nil, origin: .systemBuiltIn) }
    }

    static func runtimeOnDisk(_ url: URL, role: ModelRole) -> ModelRuntime {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let names = isDir.boolValue ? ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []) : [url.lastPathComponent]
        return ModelRuntimeAdapters.runtime(for: role, fileNames: names) ?? role.defaultRuntime
    }
}
