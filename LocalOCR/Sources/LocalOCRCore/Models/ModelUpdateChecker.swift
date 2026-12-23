import Foundation
import Observation

public struct ModelIdentity: Equatable, Sendable {
    public let family: String
    public let version: [Int]
    public let paramSize: String?
    public let quantization: String?

    public var versionString: String {
        version.map(String.init).joined(separator: ".")
    }
}

public struct ModelUpgradeSuggestion: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(role.rawValue)|\(installedID)|\(candidateID)|\(candidateRevision ?? "")" }
    public let installedID: String
    public let installedDisplayName: String
    public let candidateID: String
    public let candidateDisplayName: String
    public let family: String
    public let paramSize: String
    public let installedVersion: String
    public let candidateVersion: String
    public let role: ModelRole
    /// Same repository, newer commit (repos without a version in their name, e.g. ONNX / Core ML ones).
    public let candidateRevision: String?

    public init(
        installedID: String,
        installedDisplayName: String,
        candidateID: String,
        candidateDisplayName: String,
        family: String,
        paramSize: String,
        installedVersion: String,
        candidateVersion: String,
        role: ModelRole,
        candidateRevision: String? = nil
    ) {
        self.installedID = installedID
        self.installedDisplayName = installedDisplayName
        self.candidateID = candidateID
        self.candidateDisplayName = candidateDisplayName
        self.family = family
        self.paramSize = paramSize
        self.installedVersion = installedVersion
        self.candidateVersion = candidateVersion
        self.role = role
        self.candidateRevision = candidateRevision
    }

    public var isSameRepoRevision: Bool { candidateRevision != nil }

    /// The key a dismissal is stored under.
    public var dismissKey: String { candidateRevision.map { "\(candidateID)@\($0)" } ?? candidateID }

    public var summaryText: String {
        if let candidateRevision {
            return "\(installedDisplayName)：仓库有新版本（\(installedVersion) → \(candidateRevision.prefix(7))）"
        }
        return "\(installedDisplayName) (v\(installedVersion)) → \(candidateDisplayName) (v\(candidateVersion) · 同系列同参数 \(paramSize.uppercased()))"
    }

    public func localizedSummary(_ lang: AppLanguage) -> String {
        if let candidateRevision {
            return L10n.t(
                "\(installedDisplayName)：仓库有新版本（\(installedVersion) → \(candidateRevision.prefix(7))）",
                "\(installedDisplayName): new revision (\(installedVersion) → \(candidateRevision.prefix(7)))",
                lang
            )
        }
        return L10n.t(
            "\(installedDisplayName) → \(candidateDisplayName)（v\(installedVersion) → v\(candidateVersion)）",
            "\(installedDisplayName) → \(candidateDisplayName) (v\(installedVersion) → v\(candidateVersion))",
            lang
        )
    }
}

public enum ModelLineageMatcher {
    private static let quantRegex = try! NSRegularExpression(
        pattern: #"(?:^|[-_])(bf16|fp16|fp32|[234568]bit|q[234568]_[0km_]+|q[458])$"#,
        options: [.caseInsensitive]
    )
    private static let paramRegex = try! NSRegularExpression(
        pattern: #"(?:^|[-_])(\d+(?:\.\d+)?[bm])(?=$|[-_])"#,
        options: [.caseInsensitive]
    )
    private static let versionTokenRegex = try! NSRegularExpression(
        pattern: #"(?:[-_]?v?(\d+(?:\.\d+)+)|[-_]v(\d+)|(\d+(?:\.\d+)?))$"#,
        options: [.caseInsensitive]
    )

    private static let whisperRegex = try! NSRegularExpression(
        pattern: #"^ggml-(tiny|base|small|medium|large)(?:-v(\d+))?(-turbo)?(\.en)?(?:-(q\d+_\d+|q\d+|f16|f32))?\.bin$"#,
        options: [.caseInsensitive]
    )
    private static let sileroRegex = try! NSRegularExpression(
        pattern: #"^ggml-silero-v(\d+(?:\.\d+)*)\.bin$"#,
        options: [.caseInsensitive]
    )

    /// whisper.cpp names: ggml-large-v3-turbo-q5_0.bin is family whisper-large-turbo, version 3, quant q5_0.
    /// Silero VAD: ggml-silero-v6.2.0.bin is family silero-vad, version 6.2.0.
    nonisolated static func parseSpeechIdentity(from leaf: String) -> ModelIdentity? {
        let range = NSRange(leaf.startIndex..., in: leaf)
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            Range(m.range(at: i), in: leaf).map { String(leaf[$0]).lowercased() }
        }
        if let m = sileroRegex.firstMatch(in: leaf, range: range), let ver = group(m, 1) {
            return ModelIdentity(family: "silero-vad", version: ver.split(separator: ".").compactMap { Int($0) }, paramSize: "vad", quantization: nil)
        }
        if let m = whisperRegex.firstMatch(in: leaf, range: range), let size = group(m, 1) {
            let version = group(m, 2).flatMap { Int($0) } ?? 1
            let family = "whisper-\(size)\(group(m, 3) ?? "")\(group(m, 4) ?? "")"
            return ModelIdentity(family: family, version: [version], paramSize: size, quantization: group(m, 5))
        }
        return nil
    }

    nonisolated public static func parseIdentity(from raw: String) -> ModelIdentity? {
        let leaf = raw.split(separator: "/").last.map(String.init) ?? raw
        if leaf.lowercased().hasPrefix("ggml-") {
            return parseSpeechIdentity(from: leaf)
        }
        var work = leaf.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !work.isEmpty else { return nil }

        // Strip trailing file extensions / -mlx suffix
        if work.lowercased().hasSuffix(".bin") {
            work = String(work.dropLast(4))
        }
        work = work.replacingOccurrences(of: #"(?i)[-_]mlx$"#, with: "", options: .regularExpression)

        var quantization: String? = nil
        // Extract quantization suffix iteratively (e.g., -4bit, -5bit, -bf16, -q5_0)
        for _ in 0..<2 {
            let range = NSRange(work.startIndex..., in: work)
            if let match = quantRegex.firstMatch(in: work, range: range),
               match.numberOfRanges >= 2,
               let qRange = Range(match.range(at: 1), in: work),
               let fullRange = Range(match.range(at: 0), in: work) {
                if quantization == nil {
                    quantization = String(work[qRange]).lowercased()
                }
                work.removeSubrange(fullRange)
            } else {
                break
            }
        }
        work = work.replacingOccurrences(of: #"(?i)[-_]mlx$"#, with: "", options: .regularExpression)

        var paramSize: String? = nil
        let pRange = NSRange(work.startIndex..., in: work)
        if let pMatch = paramRegex.firstMatch(in: work, range: pRange),
           pMatch.numberOfRanges >= 2,
           let valRange = Range(pMatch.range(at: 1), in: work),
           let fullRange = Range(pMatch.range(at: 0), in: work) {
            paramSize = String(work[valRange]).lowercased()
            work.removeSubrange(fullRange)
        }

        // Remove common non-lineage suffixes after stripping param size (-it, -instruct, -chat, -base)
        work = work.replacingOccurrences(of: #"(?i)[-_](it|instruct|chat|base|preview)$"#, with: "", options: .regularExpression)

        // Extract trailing version number from remaining base name (e.g., HY-MT1.5 -> HY-MT + [1,5], Qwen3 -> Qwen + [3], PaddleOCR-VL-1.6 -> PaddleOCR-VL + [1,6])
        var version: [Int] = []
        let vRange = NSRange(work.startIndex..., in: work)
        if let vMatch = versionTokenRegex.firstMatch(in: work, range: vRange) {
            var captured: String?
            for grp in 1..<vMatch.numberOfRanges {
                if let r = Range(vMatch.range(at: grp), in: work) {
                    captured = String(work[r])
                    break
                }
            }
            if let verStr = captured,
               let fullRange = Range(vMatch.range(at: 0), in: work) {
                let parts = verStr.split(separator: ".").compactMap { Int($0) }
                if !parts.isEmpty {
                    version = parts
                    work.removeSubrange(fullRange)
                }
            }
        }

        // Normalize family: lowercased alphanumeric & hyphens collapsed
        let normalizedFamily = work
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))

        guard !normalizedFamily.isEmpty, !version.isEmpty else {
            return nil
        }

        return ModelIdentity(
            family: normalizedFamily,
            version: version,
            paramSize: paramSize,
            quantization: quantization
        )
    }

    nonisolated public static func compareVersions(_ lhs: [Int], _ rhs: [Int]) -> Int {
        let count = max(lhs.count, rhs.count)
        for idx in 0..<count {
            let a = idx < lhs.count ? lhs[idx] : 0
            let b = idx < rhs.count ? rhs[idx] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }

    /// Strict upgrade rule requested by user:
    /// Must share the EXACT same direct model lineage (`family`) AND EXACT same parameter scale (`paramSize`),
    /// AND have a strictly newer version (`candidate.version > installed.version`).
    nonisolated public static func isStrictUpgrade(installed: String, candidate: String) -> Bool {
        guard let inst = parseIdentity(from: installed),
              let cand = parseIdentity(from: candidate) else {
            return false
        }
        guard inst.family == cand.family else { return false }
        guard let instParam = inst.paramSize, let candParam = cand.paramSize, instParam == candParam else {
            return false
        }
        guard compareVersions(cand.version, inst.version) > 0 else { return false }

        if let iq = inst.quantization, let cq = cand.quantization {
            return iq == cq
        }
        if inst.quantization != nil || cand.quantization != nil {
            return false
        }
        return true
    }
}

private struct HFModelSearchEntry: Decodable {
    let id: String
    let downloads: Int?
}

private struct HFModelInfo: Decodable {
    let sha: String?
}

private struct HFTreeEntry: Decodable {
    let path: String
}

@MainActor
@Observable
public final class ModelUpdateChecker {
    public private(set) var availableUpgrades: [ModelUpgradeSuggestion] = []
    public private(set) var isChecking = false
    /// The role being checked on its own ("检查更新" on one group), nil for a full check.
    public private(set) var checkingRole: ModelRole?
    public private(set) var lastCheckedAt: Date?
    public private(set) var lastCheckMessage: String?

    public var hasUnreadUpgrades: Bool {
        !availableUpgrades.isEmpty
    }

    public init() {}

    public func upgrades(for role: ModelRole) -> [ModelUpgradeSuggestion] {
        availableUpgrades.filter { $0.role == role }
    }

    public func upgrades(for capability: ModelCapability) -> [ModelUpgradeSuggestion] {
        availableUpgrades.filter { $0.role.capability == capability }
    }

    public func dismiss(_ suggestion: ModelUpgradeSuggestion, settings: AppSettings) {
        var next = settings.dismissedUpgradeIDs
        next.insert(suggestion.dismissKey)
        settings.dismissedUpgradeIDs = next
        availableUpgrades.removeAll { $0.id == suggestion.id }
    }

    /// Done after the suggestion was installed.
    public func resolve(_ suggestion: ModelUpgradeSuggestion) {
        availableUpgrades.removeAll { $0.id == suggestion.id }
    }

    /// Checks every installed downloaded model (or only `role`) for a newer model of the same line, and
    /// repositories without a version in their name for a newer commit.
    public func checkForUpdates(
        installed: InstalledModels,
        settings: AppSettings,
        role onlyRole: ModelRole? = nil,
        force: Bool = false
    ) async {
        guard !isChecking else { return }

        let now = Date().timeIntervalSince1970
        if !force && onlyRole == nil && settings.lastModelUpdateCheckTime > 0 && (now - settings.lastModelUpdateCheckTime) < 86_400 {
            return
        }

        isChecking = true
        checkingRole = onlyRole
        defer {
            isChecking = false
            checkingRole = nil
        }

        let roles = onlyRole.map { [$0] } ?? ModelRole.allCases
        let models = roles.flatMap { installed.models(for: $0) }.filter { $0.location != .previousVersion }
        let endpointBase = settings.useHFMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        let installedLowerIDs = Set(installed.all.map { $0.id.lowercased() })
        let dismissed = settings.dismissedUpgradeIDs
        var found: [ModelUpgradeSuggestion] = []

        // whisper.cpp files: one tree listing per repository covers every installed file.
        let speech = models.filter { $0.runtime == .whisperCpp }
        if !speech.isEmpty {
            var remoteFiles: [String] = []
            for repo in [ModelCatalog.whisperRepo, ModelCatalog.vadRepo] {
                remoteFiles += (try? await listRepoFiles(endpointBase: endpointBase, repo: repo)) ?? []
            }
            for model in speech {
                if let upg = Self.bestLineageUpgrade(for: model, candidates: remoteFiles, installedLowerIDs: installedLowerIDs, dismissed: dismissed) {
                    found.append(upg)
                }
            }
        }

        for model in models where model.location == .hfCache {
            if let inst = ModelLineageMatcher.parseIdentity(from: model.id), inst.paramSize != nil {
                let author = model.id.split(separator: "/").first.map(String.init)
                let candidates = (try? await queryHuggingFace(endpointBase: endpointBase, family: inst.family, author: author)) ?? []
                if let upg = Self.bestLineageUpgrade(for: model, candidates: candidates.map(\.id), installedLowerIDs: installedLowerIDs, dismissed: dismissed) {
                    found.append(upg)
                    continue
                }
            }
            // No version in the name (detectors, inpainting, layout): compare the commit we have with the latest.
            // A model the catalog pins to a checked commit is not offered newer, unchecked ones.
            if ModelCatalog.entry(id: model.id)?.pinnedRevision != nil { continue }
            let localRevision = URL(fileURLWithPath: model.path).lastPathComponent
            guard Self.looksLikeCommit(localRevision),
                  let remote = try? await latestRevision(endpointBase: endpointBase, repo: model.id),
                  remote != localRevision else { continue }
            let suggestion = ModelUpgradeSuggestion(
                installedID: model.id,
                installedDisplayName: model.displayName,
                candidateID: model.id,
                candidateDisplayName: model.displayName,
                family: model.id.lowercased(),
                paramSize: "",
                installedVersion: String(localRevision.prefix(7)),
                candidateVersion: String(remote.prefix(7)),
                role: model.role,
                candidateRevision: remote
            )
            if !dismissed.contains(suggestion.dismissKey) {
                found.append(suggestion)
            }
        }

        if let onlyRole {
            availableUpgrades.removeAll { $0.role == onlyRole }
            availableUpgrades += found
        } else {
            availableUpgrades = found
            settings.lastModelUpdateCheckTime = now
        }
        lastCheckedAt = Date()
        let lang = settings.appLanguage
        if found.isEmpty {
            lastCheckMessage = models.isEmpty
                ? L10n.t("没有可以在线检查的已安装模型", "No installed models to check online", lang)
                : L10n.t("已经是最新版", "Up to date", lang)
        } else {
            lastCheckMessage = L10n.t("有 \(found.count) 个模型可以更新", "\(found.count) model update(s) available", lang)
        }
    }

    /// The newest candidate of the same family, size and quantization, not already installed or dismissed.
    nonisolated static func bestLineageUpgrade(
        for model: DiscoveredModel,
        candidates: [String],
        installedLowerIDs: Set<String>,
        dismissed: Set<String>
    ) -> ModelUpgradeSuggestion? {
        guard let inst = ModelLineageMatcher.parseIdentity(from: model.id) else { return nil }
        let matching = candidates.filter { cand in
            !installedLowerIDs.contains(cand.lowercased())
                && !dismissed.contains(cand)
                && ModelLineageMatcher.isStrictUpgrade(installed: model.id, candidate: cand)
        }
        guard let best = matching.max(by: { lhs, rhs in
            let lv = ModelLineageMatcher.parseIdentity(from: lhs)?.version ?? []
            let rv = ModelLineageMatcher.parseIdentity(from: rhs)?.version ?? []
            return ModelLineageMatcher.compareVersions(lv, rv) < 0
        }), let cand = ModelLineageMatcher.parseIdentity(from: best) else { return nil }
        return ModelUpgradeSuggestion(
            installedID: model.id,
            installedDisplayName: model.displayName,
            candidateID: best,
            candidateDisplayName: best.split(separator: "/").last.map(String.init) ?? best,
            family: inst.family,
            paramSize: inst.paramSize ?? "",
            installedVersion: inst.versionString,
            candidateVersion: cand.versionString,
            role: model.role
        )
    }

    nonisolated static func looksLikeCommit(_ text: String) -> Bool {
        text.count == 40 && text.allSatisfy { $0.isHexDigit }
    }

    private func queryHuggingFace(endpointBase: String, family: String, author: String?) async throws -> [HFModelSearchEntry] {
        var comps = URLComponents(string: "\(endpointBase)/api/models")
        var items = [
            URLQueryItem(name: "search", value: family),
            URLQueryItem(name: "limit", value: "25"),
        ]
        if let author, !author.isEmpty {
            items.append(URLQueryItem(name: "author", value: author))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return [] }
        return (try? JSONDecoder().decode([HFModelSearchEntry].self, from: await fetch(url))) ?? []
    }

    private func listRepoFiles(endpointBase: String, repo: String) async throws -> [String] {
        guard let url = URL(string: "\(endpointBase)/api/models/\(repo)/tree/main") else { return [] }
        return ((try? JSONDecoder().decode([HFTreeEntry].self, from: await fetch(url))) ?? []).map(\.path)
    }

    private func latestRevision(endpointBase: String, repo: String) async throws -> String? {
        guard let url = URL(string: "\(endpointBase)/api/models/\(repo)") else { return nil }
        return try JSONDecoder().decode(HFModelInfo.self, from: await fetch(url)).sha
    }

    private func fetch(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
