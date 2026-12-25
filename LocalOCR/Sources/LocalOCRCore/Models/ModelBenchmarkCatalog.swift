import Foundation
import Synchronization

public enum ModelSortMode: String, CaseIterable, Identifiable, Sendable {
    case recommended
    case benchmark
    case downloads
    case smallest

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .recommended: L10n.t("本机推荐", "Recommended", lang)
        case .benchmark: L10n.t("权威评分", "Benchmark score", lang)
        case .downloads: L10n.t("下载量", "Downloads", lang)
        case .smallest: L10n.t("体积最小", "Smallest", lang)
        }
    }
}

public struct BenchmarkSource: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: LocalizedPair
    public var url: String
    public var summary: LocalizedPair

    public var linkURL: URL? { URL(string: url) }
}

public struct BenchmarkMetric: Codable, Sendable, Equatable {
    public var sourceID: String
    public var label: LocalizedPair
    public var value: String
    public var higherIsBetter: Bool
}

public struct BenchmarkEntry: Codable, Sendable, Equatable {
    public var role: String
    public var match: [String]
    public var primaryScore: Double
    public var primaryMetric: BenchmarkMetric
    public var secondaryMetrics: [BenchmarkMetric]?
    public var evaluatedOnBaseWeights: Bool
    public var updated: String
}

public struct BenchmarkDocument: Codable, Sendable, Equatable {
    public static let supportedSchema = 1

    public var schema: Int
    public var version: Int
    public var updated: String
    public var sources: [BenchmarkSource]
    public var entries: [BenchmarkEntry]

    public func validationErrors() -> [String] {
        var errors: [String] = []
        if schema != Self.supportedSchema {
            errors.append("schema \(schema) is not \(Self.supportedSchema)")
        }
        var sourceIDs = Set<String>()
        for src in sources {
            if src.id.isEmpty { errors.append("source without id") }
            if !sourceIDs.insert(src.id).inserted { errors.append("duplicate source id \(src.id)") }
            if URL(string: src.url) == nil { errors.append("invalid url for source \(src.id)") }
        }
        for entry in entries {
            if ModelRole(rawValue: entry.role) == nil {
                errors.append("unknown role \(entry.role)")
            }
            if entry.match.isEmpty || entry.match.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                errors.append("empty match patterns for role \(entry.role)")
            }
            if !sourceIDs.contains(entry.primaryMetric.sourceID) {
                errors.append("unknown sourceID \(entry.primaryMetric.sourceID)")
            }
            for sec in entry.secondaryMetrics ?? [] where !sourceIDs.contains(sec.sourceID) {
                errors.append("unknown secondary sourceID \(sec.sourceID)")
            }
        }
        return errors
    }
}

public struct ResolvedModelBenchmark: Sendable, Equatable {
    public let entry: BenchmarkEntry
    public let primarySource: BenchmarkSource
    public let allSources: [BenchmarkSource]
    public let isQuantizedBaseReference: Bool

    public func badgeText(_ lang: AppLanguage) -> String {
        "\(primarySource.name.text(lang)) \(entry.primaryMetric.value)"
    }
}

/// Authoritative third-party benchmark metadata, bundled in `Resources/models/benchmarks.json`
/// and refreshed from the repository alongside `catalog.json`.
public enum ModelBenchmarkCatalog {
    public static let remoteURL = URL(string: "https://raw.githubusercontent.com/wenkaijie27-rgb/LocalOCR/main/LocalOCR/Resources/models/benchmarks.json")!

    private static let quantTokens = ["4bit", "4-bit", "5bit", "5-bit", "6bit", "6-bit", "8bit", "8-bit", "q4", "q5", "q8", "int4", "int8", "fp8"]
    private static let state = Mutex<BenchmarkDocument?>(nil)

    public static var document: BenchmarkDocument {
        if let current = state.withLock({ $0 }) { return current }
        let doc = cachedRemote().flatMap { remote in
            bundled.map { remote.version >= $0.version ? remote : $0 } ?? remote
        } ?? bundled ?? BenchmarkDocument(schema: 1, version: 0, updated: "", sources: [], entries: [])
        state.withLock { if $0 == nil { $0 = doc } }
        return state.withLock { $0 } ?? doc
    }

    public static func decode(_ data: Data) -> BenchmarkDocument? {
        guard let doc = try? JSONDecoder().decode(BenchmarkDocument.self, from: data),
              doc.validationErrors().isEmpty else { return nil }
        return doc
    }

    @discardableResult
    public static func adopt(_ doc: BenchmarkDocument) -> Bool {
        guard doc.validationErrors().isEmpty, doc.version >= document.version else { return false }
        state.withLock { $0 = doc }
        return true
    }

    public static let bundled: BenchmarkDocument? = {
        for url in bundledURLs() {
            if let data = try? Data(contentsOf: url), let doc = decode(data) { return doc }
        }
        return nil
    }()

    static func bundledURLs() -> [URL] {
        var urls: [URL] = []
        if let url = Bundle.main.url(forResource: "benchmarks", withExtension: "json", subdirectory: "models") {
            urls.append(url)
        }
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            urls.append(dir.appendingPathComponent("Resources/models/benchmarks.json"))
            dir = dir.deletingLastPathComponent()
        }
        return urls
    }

    public static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("LocalOCR/model-benchmarks.json")
    }

    static func cachedRemote() -> BenchmarkDocument? {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil {
            return nil
        }
        if Bundle.main.bundleURL.pathExtension != "app" { return nil }
        return (try? Data(contentsOf: cacheURL)).flatMap(decode)
    }

    public static func refreshFromRemote(timeout: TimeInterval = 15) async -> Bool {
        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let doc = decode(data) else { return false }
        guard adopt(doc) else { return false }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
        return true
    }

    public static func benchmark(for entry: ModelEntry) -> ResolvedModelBenchmark? {
        benchmark(role: entry.role, modelID: entry.id, displayName: entry.displayName, in: document)
    }

    public static func benchmark(
        role: ModelRole,
        modelID: String,
        displayName: String = "",
        in doc: BenchmarkDocument
    ) -> ResolvedModelBenchmark? {
        let hay = "\(modelID) \(displayName)".lowercased()
        var best: (entry: BenchmarkEntry, matchLen: Int)?
        for candidate in doc.entries where candidate.role == role.rawValue {
            for pattern in candidate.match {
                let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !p.isEmpty, hay.contains(p) else { continue }
                if let current = best {
                    if p.count > current.matchLen {
                        best = (candidate, p.count)
                    }
                } else {
                    best = (candidate, p.count)
                }
            }
        }
        guard let chosen = best?.entry else { return nil }
        let sourcesByID = Dictionary(uniqueKeysWithValues: doc.sources.map { ($0.id, $0) })
        guard let primarySource = sourcesByID[chosen.primaryMetric.sourceID] else { return nil }
        var seen = Set<String>([primarySource.id])
        var allSources: [BenchmarkSource] = [primarySource]
        for sec in chosen.secondaryMetrics ?? [] {
            if seen.insert(sec.sourceID).inserted, let s = sourcesByID[sec.sourceID] {
                allSources.append(s)
            }
        }
        let lowID = modelID.lowercased()
        let isQuantized = chosen.evaluatedOnBaseWeights && quantTokens.contains(where: { lowID.contains($0) })
        return ResolvedModelBenchmark(
            entry: chosen,
            primarySource: primarySource,
            allSources: allSources,
            isQuantizedBaseReference: isQuantized
        )
    }

    public static func primarySources(for role: ModelRole, in doc: BenchmarkDocument = ModelBenchmarkCatalog.document) -> [BenchmarkSource] {
        let sourcesByID = Dictionary(uniqueKeysWithValues: doc.sources.map { ($0.id, $0) })
        var seen = Set<String>()
        var result: [BenchmarkSource] = []
        for entry in doc.entries where entry.role == role.rawValue {
            if seen.insert(entry.primaryMetric.sourceID).inserted,
               let src = sourcesByID[entry.primaryMetric.sourceID] {
                result.append(src)
            }
        }
        return result
    }
}
