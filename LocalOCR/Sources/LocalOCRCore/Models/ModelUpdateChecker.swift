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
    public var id: String { candidateID }
    public let installedID: String
    public let installedDisplayName: String
    public let candidateID: String
    public let candidateDisplayName: String
    public let family: String
    public let paramSize: String
    public let installedVersion: String
    public let candidateVersion: String
    public let kind: ModelKind

    public var summaryText: String {
        "\(installedDisplayName) (v\(installedVersion)) → \(candidateDisplayName) (v\(candidateVersion) · 同系列同参数 \(paramSize.uppercased()))"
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

    nonisolated public static func parseIdentity(from raw: String) -> ModelIdentity? {
        let leaf = raw.split(separator: "/").last.map(String.init) ?? raw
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

@MainActor
@Observable
public final class ModelUpdateChecker {
    public private(set) var availableUpgrades: [ModelUpgradeSuggestion] = []
    public private(set) var isChecking = false
    public private(set) var lastCheckedAt: Date?
    public private(set) var lastCheckMessage: String?

    public var hasUnreadUpgrades: Bool {
        !availableUpgrades.isEmpty
    }

    public init() {}

    public func dismiss(_ suggestion: ModelUpgradeSuggestion, settings: AppSettings) {
        var next = settings.dismissedUpgradeIDs
        next.insert(suggestion.candidateID)
        settings.dismissedUpgradeIDs = next
        availableUpgrades.removeAll { $0.id == suggestion.id }
    }

    public func checkForUpdates(
        installedOCR: DiscoveredModels,
        installedWhisper: [DiscoveredWhisperModel] = [],
        settings: AppSettings,
        force: Bool = false
    ) async {
        guard !isChecking else { return }

        let now = Date().timeIntervalSince1970
        if !force && settings.lastModelUpdateCheckTime > 0 && (now - settings.lastModelUpdateCheckTime) < 86_400 {
            return
        }

        isChecking = true
        defer { isChecking = false }

        let hubModels = (installedOCR.vlmModels + installedOCR.layoutModels + installedOCR.translationModels)
            .filter { $0.id.contains("/") && !$0.id.hasPrefix("/") }
        guard !hubModels.isEmpty else {
            lastCheckedAt = Date()
            lastCheckMessage = "未检测到可通过 HuggingFace 追踪的已安装模型"
            return
        }

        let installedLowerIDs = Set(hubModels.map { $0.id.lowercased() })
        let endpointBase = settings.useHFMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        var found: [ModelUpgradeSuggestion] = []

        for model in hubModels {
            guard let instID = ModelLineageMatcher.parseIdentity(from: model.id),
                  let paramSize = instID.paramSize else {
                continue
            }
            let author = model.id.split(separator: "/").first.map(String.init)
            guard let candidates = try? await queryHuggingFace(
                endpointBase: endpointBase,
                family: instID.family,
                author: author
            ) else {
                continue
            }

            let matchingUpgrades = candidates.filter { cand in
                !installedLowerIDs.contains(cand.id.lowercased())
                    && !settings.dismissedUpgradeIDs.contains(cand.id)
                    && ModelLineageMatcher.isStrictUpgrade(installed: model.id, candidate: cand.id)
            }

            if let best = matchingUpgrades.max(by: { lhs, rhs in
                let lv = ModelLineageMatcher.parseIdentity(from: lhs.id)?.version ?? []
                let rv = ModelLineageMatcher.parseIdentity(from: rhs.id)?.version ?? []
                let cmp = ModelLineageMatcher.compareVersions(lv, rv)
                if cmp != 0 { return cmp < 0 }
                return (lhs.downloads ?? 0) < (rhs.downloads ?? 0)
            }),
               let candIdentity = ModelLineageMatcher.parseIdentity(from: best.id) {
                let display = best.id.split(separator: "/").last.map(String.init) ?? best.id
                found.append(ModelUpgradeSuggestion(
                    installedID: model.id,
                    installedDisplayName: model.displayName,
                    candidateID: best.id,
                    candidateDisplayName: display,
                    family: instID.family,
                    paramSize: paramSize,
                    installedVersion: instID.versionString,
                    candidateVersion: candIdentity.versionString,
                    kind: model.kind
                ))
            }
        }

        availableUpgrades = found
        settings.lastModelUpdateCheckTime = now
        lastCheckedAt = Date()
        if found.isEmpty {
            lastCheckMessage = "当前已安装的直系模型均为最新版"
        } else {
            lastCheckMessage = "发现 \(found.count) 个直系同参数模型可升级"
        }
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
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return []
        }
        return (try? JSONDecoder().decode([HFModelSearchEntry].self, from: data)) ?? []
    }
}
