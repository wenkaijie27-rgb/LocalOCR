import Foundation
import Synchronization

/// Our own notes about models: which one each role recommends, plain descriptions and comparison notes,
/// plus the search terms used to find models online. It is data only, kept in `Resources/models/catalog.json`,
/// bundled with the app and refreshed from the public repository so the list improves without a release.
public struct CuratedCatalogDocument: Codable, Sendable, Equatable {
    public static let supportedSchema = 1

    public var schema: Int
    public var version: Int
    public var updated: String
    public var models: [CuratedModelRecord]
    public var discovery: DiscoveryRules

    public init(schema: Int = supportedSchema, version: Int, updated: String, models: [CuratedModelRecord], discovery: DiscoveryRules) {
        self.schema = schema
        self.version = version
        self.updated = updated
        self.models = models
        self.discovery = discovery
    }

    /// Problems that make the document unusable; an empty list means it may replace the current one.
    public func validationErrors() -> [String] {
        var errors: [String] = []
        if schema != Self.supportedSchema { errors.append("schema \(schema) is not \(Self.supportedSchema)") }
        if models.isEmpty { errors.append("no models") }
        var seen = Set<String>()
        for model in models {
            let key = model.id.lowercased()
            if model.id.isEmpty { errors.append("model without id") }
            if !seen.insert(key).inserted { errors.append("duplicate id \(model.id)") }
            guard let role = ModelRole(rawValue: model.role) else {
                errors.append("\(model.id): unknown role \(model.role)")
                continue
            }
            if let runtime = model.runtime {
                guard let rt = ModelRuntime(rawValue: runtime) else {
                    errors.append("\(model.id): unknown runtime \(runtime)")
                    continue
                }
                if !role.runtimes.contains(rt) { errors.append("\(model.id): \(runtime) cannot fill \(model.role)") }
            }
            if model.name.zh.isEmpty || model.description.zh.isEmpty { errors.append("\(model.id): missing text") }
            let hex = { (s: String) in s.count == 64 && s.allSatisfy { $0.isHexDigit } }
            let commit = { (s: String) in s.count == 40 && s.allSatisfy { $0.isHexDigit } }
            if let rev = model.revision, !commit(rev) { errors.append("\(model.id): revision is not a commit") }
            for (file, hash) in model.sha256 ?? [:] where file.isEmpty || !hex(hash) { errors.append("\(model.id): bad sha256 for \(file)") }
            for extra in model.extraFiles ?? [] where extra.repo.isEmpty || extra.file.isEmpty || extra.file.contains("..") || !commit(extra.revision) || !hex(extra.sha256) {
                errors.append("\(model.id): bad extra file \(extra.file)")
            }
        }
        for role in ModelRole.allCases where role.defaultRuntime != .system {
            let recommended = models.filter { $0.role == role.rawValue && $0.recommended == true }
            if recommended.count > 1 { errors.append("\(role.rawValue): \(recommended.count) recommended models") }
        }
        for key in discovery.roles.keys where ModelRole(rawValue: key) == nil {
            errors.append("discovery: unknown role \(key)")
        }
        for pattern in discovery.familyPatterns ?? [] {
            if (try? NSRegularExpression(pattern: pattern.pattern)) == nil { errors.append("discovery: bad pattern \(pattern.pattern)") }
            for role in pattern.roles ?? [] where ModelRole(rawValue: role) == nil {
                errors.append("discovery: unknown role \(role) in pattern \(pattern.pattern)")
            }
        }
        return errors
    }
}

public struct LocalizedPair: Codable, Sendable, Equatable {
    public var zh: String
    public var en: String

    public init(_ zh: String, _ en: String) {
        self.zh = zh
        self.en = en
    }

    public func text(_ lang: AppLanguage) -> String { L10n.isEnglish(lang) ? en : zh }
}

public struct CuratedModelRecord: Codable, Sendable, Equatable {
    public struct Source: Codable, Sendable, Equatable {
        /// "repo" (whole repository) or "file" (one file of a repository).
        public var kind: String
        public var repo: String?
        public var file: String?
        public var companionZip: String?
    }

    public var id: String
    public var role: String
    public var runtime: String?
    public var source: Source?
    public var name: LocalizedPair
    public var description: LocalizedPair
    public var size: String
    public var recommended: Bool?
    public var minMemoryGB: Int?
    public var recommendedMemoryGB: Int?
    public var parameters: String?
    public var tier: LocalizedPair?
    public var allowPatterns: [String]?
    public var licenseNotice: String?
    public var attribution: String?
    /// Our own comparison notes, shown with the description.
    public var notes: LocalizedPair?
    /// Commit to download (files checked by hand), SHA-256 per file, and files from other repositories.
    public var revision: String?
    public var sha256: [String: String]?
    public var extraFiles: [ModelExtraFile]?

    public init(_ entry: ModelEntry, notes: LocalizedPair? = nil) {
        id = entry.id
        role = entry.role.rawValue
        runtime = entry.runtime == entry.role.defaultRuntime ? nil : entry.runtime.rawValue
        switch entry.source {
        case .hfRepo: source = nil
        case .hfFile(let repo, let file, let zip): source = Source(kind: "file", repo: repo, file: file, companionZip: zip)
        case .system: source = Source(kind: "system")
        }
        name = LocalizedPair(entry.displayName, entry.englishDisplayName)
        description = LocalizedPair(entry.description, entry.englishDescription)
        size = entry.sizeDescription
        recommended = entry.isRecommendedDefault ? true : nil
        minMemoryGB = entry.minimumMemoryGB == entry.recommendedMinMemoryGB ? nil : entry.minimumMemoryGB
        recommendedMemoryGB = entry.recommendedMinMemoryGB
        parameters = entry.parameterLabel.isEmpty ? nil : entry.parameterLabel
        tier = entry.tierLabelZH.isEmpty && entry.tierLabelEN.isEmpty ? nil : LocalizedPair(entry.tierLabelZH, entry.tierLabelEN)
        allowPatterns = entry.allowPatterns.isEmpty ? nil : entry.allowPatterns
        licenseNotice = entry.licenseNotice
        attribution = entry.attribution
        self.notes = notes
        revision = entry.pinnedRevision
        sha256 = entry.fileHashes.isEmpty ? nil : entry.fileHashes
        extraFiles = entry.extraFiles.isEmpty ? nil : entry.extraFiles
    }

    public var entry: ModelEntry? {
        guard let role = ModelRole(rawValue: role) else { return nil }
        let rt = runtime.flatMap(ModelRuntime.init(rawValue:))
        let src: ModelSource
        switch source?.kind {
        case "file":
            guard let repo = source?.repo, let file = source?.file else { return nil }
            src = .hfFile(repo: repo, file: file, companionZip: source?.companionZip)
        case "system":
            src = .system
        default:
            src = .hfRepo
        }
        let notesZH = notes.map { "\n" + $0.zh } ?? ""
        let notesEN = notes.map { "\n" + $0.en } ?? ""
        var entry = ModelEntry(
            id: id,
            displayName: name.zh,
            englishDisplayName: name.en,
            role: role,
            runtime: rt,
            source: src,
            sizeDescription: size,
            description: description.zh + notesZH,
            englishDescription: description.en + notesEN,
            isRecommendedDefault: recommended ?? false,
            minimumMemoryGB: minMemoryGB,
            recommendedMinMemoryGB: recommendedMemoryGB ?? 8,
            parameterLabel: parameters ?? "",
            tierLabelZH: tier?.zh ?? "",
            tierLabelEN: tier?.en ?? "",
            allowPatterns: allowPatterns ?? [],
            licenseNotice: licenseNotice,
            attribution: attribution
        )
        if licenseNotice != nil { entry.support = .licenseRestricted }
        entry.pinnedRevision = revision
        entry.fileHashes = sha256 ?? [:]
        entry.extraFiles = extraFiles ?? []
        return entry
    }
}

/// How models are found online, per role. Search terms are generic task words, not product names, so a
/// new vendor or family shows up without an app update.
public struct DiscoveryRules: Codable, Sendable, Equatable {
    public struct Query: Codable, Sendable, Equatable, Hashable {
        public var search: String?
        public var filter: String?
        public var pipelineTag: String?
        public var author: String?
        /// Pages of 100 results to read, following the API's next links.
        public var pages: Int?
        /// General-purpose models (chat models that can also translate or read text). They need no task word
        /// in their name, but only the role's `genericLimit` most downloaded families are listed.
        public var generic: Bool?

        public init(search: String? = nil, filter: String? = nil, pipelineTag: String? = nil, author: String? = nil, pages: Int? = nil, generic: Bool? = nil) {
            self.search = search
            self.filter = filter
            self.pipelineTag = pipelineTag
            self.author = author
            self.pages = pages
            self.generic = generic
        }
    }

    /// Files listed from one repository: every whisper.cpp ggml file becomes a model.
    public struct FileListing: Codable, Sendable, Equatable, Hashable {
        public var repo: String
        public var prefix: String
        public var suffix: String
    }

    public struct Role: Codable, Sendable, Equatable {
        public var queries: [Query]
        public var fileListings: [FileListing]?
        /// Results with these pipeline tags clearly do another job and are left out.
        public var dropPipelineTags: [String]?
        /// Name words that mark another job (embeddings, rerankers, speech synthesis…).
        public var dropNameWords: [String]?
        /// Families with fewer downloads in the last month than this are left out unless curated or installed.
        public var minDownloads: Int?
        /// The same for families none of whose files the app can run (they are listed for reference only).
        public var minDownloadsUnsupported: Int?
        /// A result belongs to the role only with evidence of the task: one of these words in its name
        /// (short words must be a whole word), one of `requireTags` in its tags, or one of `requirePipelineTags`.
        /// Search engines match author names too, so a hit alone is not evidence.
        public var requireWords: [String]?
        public var requireTags: [String]?
        public var requirePipelineTags: [String]?
        /// How many families of general-purpose models (from `generic` queries) are listed.
        public var genericLimit: Int?
        /// Families listed whatever their downloads (well-known names people look for, such as "moebius").
        public var alwaysListFamilies: [String]?
        /// Architectures (config.json model_type) the app's own code for this role can read, when the role
        /// needs more than "the MLX package can load it" (page layout reads detection output).
        public var modelTypes: [String]?
        /// Repositories that look runnable from their files but were tried and fail, with the reason shown.
        public var knownIssues: [KnownIssue]?
    }

    public struct KnownIssue: Codable, Sendable, Equatable {
        /// A word in the repository id (case ignored): copies and later uploads of the same export share it.
        public var match: String
        public var zh: String
        public var en: String

        public func applies(to id: String) -> Bool { id.lowercased().contains(match.lowercased()) }
    }

    public struct FamilyPattern: Codable, Sendable, Equatable {
        /// Regular expression matched against a family key.
        public var pattern: String
        public var family: String
        /// Roles it applies to ("imageRepair.inpaint"); all roles when missing.
        public var roles: [String]?
    }

    public var roles: [String: Role]
    /// Different names of the same family ("big-lama" and "lama").
    public var familyAliases: [String: String]?
    /// Families that differ only in a language pair or size word ("opus-mt-en-de", "opus-mt-fr-en").
    public var familyPatterns: [FamilyPattern]?

    public init(roles: [String: Role], familyAliases: [String: String]? = nil, familyPatterns: [FamilyPattern]? = nil) {
        self.roles = roles
        self.familyAliases = familyAliases
        self.familyPatterns = familyPatterns
    }

    public func rules(for role: ModelRole) -> Role? { roles[role.rawValue] }
}

/// The curated document in use: the bundled copy, or a newer one fetched from the repository.
public enum CuratedModelCatalog {
    public static let remoteURL = URL(string: "https://raw.githubusercontent.com/wenkaijie27-rgb/LocalOCR/main/LocalOCR/Resources/models/catalog.json")!

    private static let state = Mutex<(doc: CuratedCatalogDocument, entries: [ModelEntry])?>(nil)

    public static var document: CuratedCatalogDocument { loaded.doc }
    public static var entries: [ModelEntry] { loaded.entries }

    private static var loaded: (doc: CuratedCatalogDocument, entries: [ModelEntry]) {
        if let current = state.withLock({ $0 }) { return current }
        let doc = cachedRemote().flatMap { remote in
            bundled.map { remote.version >= $0.version ? remote : $0 } ?? remote
        } ?? bundled ?? CuratedCatalogDocument(version: 0, updated: "", models: [], discovery: DiscoveryRules(roles: [:]))
        let value = (doc, doc.models.compactMap(\.entry))
        state.withLock { if $0 == nil { $0 = value } }
        return state.withLock { $0 } ?? value
    }

    /// Decodes and checks a document; nil when it does not parse or fails validation.
    public static func decode(_ data: Data) -> CuratedCatalogDocument? {
        guard let doc = try? JSONDecoder().decode(CuratedCatalogDocument.self, from: data),
              doc.validationErrors().isEmpty else { return nil }
        return doc
    }

    /// Uses `doc` from now on if it is valid and not older than the one in use. Returns whether it was taken.
    @discardableResult
    public static func adopt(_ doc: CuratedCatalogDocument) -> Bool {
        guard doc.validationErrors().isEmpty, doc.version >= document.version else { return false }
        state.withLock { $0 = (doc, doc.models.compactMap(\.entry)) }
        return true
    }

    public static let bundled: CuratedCatalogDocument? = {
        for url in bundledURLs() {
            if let data = try? Data(contentsOf: url), let doc = decode(data) { return doc }
        }
        return nil
    }()

    static func bundledURLs() -> [URL] {
        var urls: [URL] = []
        if let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "models") { urls.append(url) }
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            urls.append(dir.appendingPathComponent("Resources/models/catalog.json"))
            dir = dir.deletingLastPathComponent()
        }
        return urls
    }

    /// Where the last good remote copy is kept for offline starts.
    public static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("LocalOCR/model-catalog.json")
    }

    static func cachedRemote() -> CuratedCatalogDocument? {
        // Tests and previews must not depend on what a previous run downloaded.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil { return nil }
        if Bundle.main.bundleURL.pathExtension != "app" { return nil }
        return (try? Data(contentsOf: cacheURL)).flatMap(decode)
    }

    /// Fetches the repository copy; keeps it (and uses it) only when it validates. Falls back silently.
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
}
