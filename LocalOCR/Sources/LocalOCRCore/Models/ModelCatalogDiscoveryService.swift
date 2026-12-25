import Foundation
import Observation

/// What one refresh found, kept on disk so the list is there offline and on the next start.
public struct DiscoverySnapshot: Codable, Sendable {
    public var refreshedAt: Date
    /// Raw repository descriptions per role (role raw value → repositories).
    public var models: [String: [HFModelSummary]]
    /// Roles whose online search did not fully answer: their list may be incomplete.
    public var incompleteRoles: [String]
    public var architectures: MLXArchitectures?
    public var endpoint: String

    public init(refreshedAt: Date, models: [String: [HFModelSummary]], incompleteRoles: [String], architectures: MLXArchitectures?, endpoint: String) {
        self.refreshedAt = refreshedAt
        self.models = models
        self.incompleteRoles = incompleteRoles
        self.architectures = architectures
        self.endpoint = endpoint
    }
}

/// How a model the user typed in, linked or picked from disk turned out.
public struct ModelCandidate: Sendable {
    public var entry: ModelEntry?
    public var role: ModelRole?
    public var support: ModelSupport
    public var message: String
    /// A local file or folder (not a repository).
    public var localURL: URL?
}

/// Network access for discovery, replaceable in tests.
public protocol HFDiscoveryTransport: Sendable {
    /// Returns the body and the next page link, or nil when the request failed.
    func get(_ url: URL) async -> (data: Data, next: URL?)?
}

/// Lets a few requests run at once, so a refresh stays well inside Hugging Face's request limits.
actor RequestGate {
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func enter() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}

public struct URLSessionDiscoveryTransport: HFDiscoveryTransport {
    private static let gate = RequestGate(limit: 6)

    public init() {}

    public func get(_ url: URL) async -> (data: Data, next: URL?)? {
        await Self.gate.enter()
        defer { Task { await Self.gate.leave() } }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        for attempt in 0..<2 {
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    return (data, Self.nextLink(http.value(forHTTPHeaderField: "Link")))
                }
                // Not found, no access, or over the request limit: retrying now would not help.
                if [401, 403, 404, 429].contains(http.statusCode) { return nil }
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
        }
        return nil
    }

    static func nextLink(_ header: String?) -> URL? {
        guard let header else { return nil }
        for part in header.split(separator: ",") where part.contains("rel=\"next\"") {
            guard let open = part.firstIndex(of: "<"), let close = part.firstIndex(of: ">") else { continue }
            return URL(string: String(part[part.index(after: open)..<close]))
        }
        return nil
    }
}

/// Finds models online for every role by task (not by product name), decides from each repository's files
/// and config whether the app can run it, and keeps the result for offline use.
@MainActor
@Observable
public final class ModelCatalogDiscoveryService {
    /// Every role's models found online, runnable or not (ask `support`).
    public private(set) var liveItems: [ModelEntry] = []
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshedAt: Date?
    public private(set) var lastStatusMessage: String?
    public private(set) var lastError: String?
    /// Roles whose last refresh could not read every query: the page says the list may be incomplete.
    public private(set) var incompleteRoles: Set<ModelRole> = []
    public private(set) var architectures: MLXArchitectures?
    /// Live search results for the search box, per role.
    public private(set) var searchResults: [ModelRole: [ModelEntry]] = [:]
    public private(set) var searchingRole: ModelRole?

    private let transport: any HFDiscoveryTransport
    private let snapshotURL: URL?
    private var rawModels: [ModelRole: [HFModelSummary]] = [:]
    private var keepIDs: Set<String> = []

    public static let refreshInterval: TimeInterval = 86_400

    nonisolated public static var defaultSnapshotURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("LocalOCR/model-discovery.json")
    }

    public init(transport: any HFDiscoveryTransport = URLSessionDiscoveryTransport(), snapshotURL: URL? = ModelCatalogDiscoveryService.defaultSnapshotURL) {
        self.transport = transport
        self.snapshotURL = snapshotURL
        loadSnapshot()
    }

    // MARK: Refresh

    /// Refreshes when the list is older than a day (or was never fetched). Called when the page opens.
    public func refreshIfStale(useMirror: Bool, installed: InstalledModels, updateChecker: ModelUpdateChecker, settings: AppSettings) async {
        if let last = lastRefreshedAt, Date().timeIntervalSince(last) < Self.refreshInterval {
            if architectures == nil { architectures = await Self.readArchitectures(ocrBasePath: settings.ocrBasePath) }
            rebuild(installed: installed)
            return
        }
        await refreshLiveCatalog(useMirror: useMirror, installed: installed, updateChecker: updateChecker, settings: settings)
    }

    public func refreshLiveCatalog(
        useMirror: Bool,
        installed: InstalledModels,
        updateChecker: ModelUpdateChecker,
        settings: AppSettings
    ) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastError = nil
        let lang = settings.appLanguage
        lastStatusMessage = L10n.t("正在从 Hugging Face 查找各类模型…", "Looking for models on Hugging Face…", lang)
        defer { isRefreshing = false }

        let endpoint = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        // The curated list and benchmark metadata refresh together.
        async let catalogTask: Bool = CuratedModelCatalog.refreshFromRemote()
        async let benchmarkTask: Bool = ModelBenchmarkCatalog.refreshFromRemote()
        _ = await (catalogTask, benchmarkTask)
        async let archTask: MLXArchitectures? = Self.readArchitectures(ocrBasePath: settings.ocrBasePath)
        async let updatesTask: Void = updateChecker.checkForUpdates(installed: installed, settings: settings, force: true)
        let (found, failedRoles) = await discoverAll(endpoint: endpoint)
        if let arch = await archTask { architectures = arch }
        _ = await updatesTask

        if found.values.allSatisfy(\.isEmpty) && !failedRoles.isEmpty {
            lastError = L10n.t("连不上 \(endpoint)，显示的是上次的列表。可以检查网络或切换国内镜像。", "Could not reach \(endpoint); showing the last list. Check the network or switch the mirror.", lang)
            lastStatusMessage = lastError
            incompleteRoles = Set(ModelRole.allCases)
            rebuild(installed: installed)
            return
        }
        for (role, models) in found where !(models.isEmpty && failedRoles.contains(role)) {
            // A partly failed role keeps what it had and adds what came back.
            if failedRoles.contains(role), let old = rawModels[role] {
                let fresh = Set(models.map { $0.id.lowercased() })
                rawModels[role] = models + old.filter { !fresh.contains($0.id.lowercased()) }
            } else {
                rawModels[role] = models
            }
        }
        incompleteRoles = failedRoles
        lastRefreshedAt = Date()
        rebuild(installed: installed)
        saveSnapshot(endpoint: endpoint)

        let usable = liveItems.filter { $0.support.isInstallable }.count
        lastStatusMessage = failedRoles.isEmpty
            ? L10n.t("在线找到 \(liveItems.count) 个模型，其中 \(usable) 个能在这台 Mac 上用", "Found \(liveItems.count) models online, \(usable) work on this Mac", lang)
            : L10n.t("有 \(failedRoles.count) 类没查全，列表可能不完整", "\(failedRoles.count) kinds were not fully searched; the list may be incomplete", lang)
    }

    /// Re-applies the rules to the stored results (after the curated file, the installed models or the MLX packages change).
    public func rebuild(installed: InstalledModels, memoryGB: Int? = nil) {
        keepIDs = Set(installed.all.map { $0.id.lowercased() })
        if let memoryGB { self.memoryGB = memoryGB }
        rebuildEntries()
    }

    private var memoryGB = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)

    private func rebuildEntries() {
        let doc = CuratedModelCatalog.document
        var items: [ModelEntry] = []
        for role in ModelRole.allCases {
            items += Self.entries(
                for: role,
                models: rawModels[role] ?? [],
                rules: doc.discovery.rules(for: role),
                aliases: doc.discovery.familyAliases ?? [:],
                architectures: architectures,
                keepIDs: keepIDs.union(ModelCatalog.entries(for: role).map { $0.id.lowercased() }),
                memoryGB: memoryGB
            )
        }
        liveItems = items
    }

    /// Judges and filters one role's repositories into catalog entries.
    public nonisolated static func entries(
        for role: ModelRole,
        models: [HFModelSummary],
        rules: DiscoveryRules.Role?,
        aliases: [String: String]? = nil,
        architectures: MLXArchitectures?,
        keepIDs: Set<String> = [],
        memoryGB: Int = 16
    ) -> [ModelEntry] {
        var seen = Set<String>()
        var entries: [ModelEntry] = []
        let genericIDs = Set(models.filter { $0.fromGenericQuery == true }.map { $0.id.lowercased() })
        for model in models {
            let judgement = ModelSupportJudge.judge(model, role: role, architectures: architectures, rules: rules)
            guard !judgement.belongsElsewhere else { continue }
            for entry in DiscoveredEntryBuilder.entries(for: model, role: role, judgement: judgement)
            where seen.insert(entry.id.lowercased()).inserted {
                entries.append(entry)
            }
        }
        // Families with almost no downloads are personal re-uploads; leave them out unless curated or installed.
        let minUsable = rules?.minDownloads ?? 0
        let minUnsupported = rules?.minDownloadsUnsupported ?? max(minUsable, 200)
        let groups = Dictionary(grouping: entries) { $0.familyKey(aliases: aliases) }
        var keepFamilies = Set<String>()
        var generic: [(key: String, downloads: Int)] = []
        for (key, members) in groups {
            if members.contains(where: { keepIDs.contains($0.id.lowercased()) }) {
                keepFamilies.insert(key)
                continue
            }
            let usable = members.contains { $0.support.isInstallable }
            let best = members.map { $0.downloadsCount ?? 0 }.max() ?? 0
            guard best >= (usable ? minUsable : minUnsupported) else { continue }
            if members.allSatisfy({ genericIDs.contains($0.sourceRepoID.lowercased()) }) {
                // General-purpose models: only usable families with a packing that fits this Mac, most downloaded first.
                let fits = members.contains { member in
                    guard member.support.isInstallable, let gb = member.estimatedDiskGB else { return false }
                    return gb <= Double(memoryGB) * 0.6
                }
                if usable && fits { generic.append((key, best)) }
            } else {
                keepFamilies.insert(key)
            }
        }
        for item in generic.sorted(by: { $0.downloads > $1.downloads }).prefix(rules?.genericLimit ?? 0) {
            keepFamilies.insert(item.key)
        }
        // Well-known names are listed whatever their downloads: the most downloaded family of each.
        for name in rules?.alwaysListFamilies ?? [] {
            let best = groups.filter { $0.key.hasPrefix(name) }
                .max { ($0.value.map { $0.downloadsCount ?? 0 }.max() ?? 0) < ($1.value.map { $0.downloadsCount ?? 0 }.max() ?? 0) }
            if let best { keepFamilies.insert(best.key) }
        }
        return entries.filter { keepFamilies.contains($0.familyKey(aliases: aliases)) }
    }

    /// Reads every role's queries and file listings. Returns the repositories per role and the roles with a failed query.
    private func discoverAll(endpoint: String) async -> ([ModelRole: [HFModelSummary]], Set<ModelRole>) {
        let doc = CuratedModelCatalog.document
        let transport = self.transport
        var result: [ModelRole: [HFModelSummary]] = [:]
        var failed = Set<ModelRole>()
        await withTaskGroup(of: (ModelRole, [HFModelSummary], Bool).self) { group in
            for role in ModelRole.allCases {
                guard let rules = doc.discovery.rules(for: role) else { continue }
                group.addTask {
                    let (models, ok) = await Self.discover(role: role, rules: rules, endpoint: endpoint, transport: transport)
                    return (role, models, ok)
                }
            }
            for await (role, models, ok) in group {
                result[role] = models
                if !ok { failed.insert(role) }
            }
        }
        return (result, failed)
    }

    nonisolated static let expandFields = ["downloads", "likes", "tags", "gated", "library_name", "pipeline_tag", "lastModified", "cardData", "config", "siblings", "safetensors"]

    nonisolated static func listURL(endpoint: String, query: DiscoveryRules.Query) -> URL? {
        var comps = URLComponents(string: "\(endpoint)/api/models")
        var items: [URLQueryItem] = []
        if let search = query.search { items.append(URLQueryItem(name: "search", value: search)) }
        if let filter = query.filter { items.append(URLQueryItem(name: "filter", value: filter)) }
        if let tag = query.pipelineTag { items.append(URLQueryItem(name: "pipeline_tag", value: tag)) }
        if let author = query.author { items.append(URLQueryItem(name: "author", value: author)) }
        items += [
            URLQueryItem(name: "sort", value: "downloads"),
            URLQueryItem(name: "direction", value: "-1"),
            URLQueryItem(name: "limit", value: "100"),
        ]
        items += expandFields.map { URLQueryItem(name: "expand[]", value: $0) }
        comps?.queryItems = items
        return comps?.url
    }

    nonisolated static func discover(
        role: ModelRole,
        rules: DiscoveryRules.Role,
        endpoint: String,
        transport: any HFDiscoveryTransport
    ) async -> ([HFModelSummary], Bool) {
        var byID: [String: HFModelSummary] = [:]
        var order: [String] = []
        var ok = true
        func add(_ model: HFModelSummary) {
            let key = model.id.lowercased()
            if let existing = byID[key] {
                var merged = model
                // Found by a task query at least once: it is not only a general-purpose hit.
                merged.fromGenericQuery = (existing.fromGenericQuery == true && model.fromGenericQuery == true) ? true : nil
                byID[key] = merged
            } else {
                order.append(key)
                byID[key] = model
            }
        }
        await withTaskGroup(of: ([HFModelSummary], Bool).self) { group in
            for query in rules.queries {
                group.addTask {
                    guard var url = listURL(endpoint: endpoint, query: query) else { return ([], false) }
                    var collected: [HFModelSummary] = []
                    for _ in 0..<max(1, query.pages ?? 1) {
                        guard let (data, next) = await transport.get(url), var page = HFModelSummary.decodeList(data) else {
                            return (collected, false)
                        }
                        if query.generic == true {
                            for i in page.indices { page[i].fromGenericQuery = true }
                        }
                        collected += page
                        guard let next else { break }
                        url = next
                    }
                    return (collected, true)
                }
            }
            for listing in rules.fileListings ?? [] {
                group.addTask {
                    guard let model = await fileListing(listing, endpoint: endpoint, transport: transport) else { return ([], false) }
                    return ([model], true)
                }
            }
            for await (models, success) in group {
                models.forEach(add)
                if !success { ok = false }
            }
        }
        // File sizes for the few repositories whose size the list does not give (ONNX, Core ML, ggml).
        let needSizes = order.compactMap { byID[$0] }.filter { model in
            guard model.estimatedBytes == nil else { return false }
            let judgement = ModelSupportJudge.judge(model, role: role, architectures: nil, rules: rules)
            guard !judgement.belongsElsewhere, let runtime = judgement.runtime else { return false }
            return runtime == .onnx || runtime == .coreML || runtime == .whisperCpp
        }.prefix(25)
        await withTaskGroup(of: (String, [String: Int64]).self) { group in
            for model in needSizes {
                group.addTask { (model.id.lowercased(), await fileSizes(repo: model.id, endpoint: endpoint, transport: transport)) }
            }
            for await (key, sizes) in group where !sizes.isEmpty {
                byID[key]?.fileSizes = sizes
            }
        }
        return (order.compactMap { byID[$0] }, ok)
    }

    nonisolated static func fileSizes(repo: String, endpoint: String, transport: any HFDiscoveryTransport) async -> [String: Int64] {
        guard let url = URL(string: "\(endpoint)/api/models/\(repo)/tree/main?recursive=true"),
              let (data, _) = await transport.get(url),
              let tree = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var sizes: [String: Int64] = [:]
        for item in tree where (item["type"] as? String) != "directory" {
            if let path = item["path"] as? String, let size = (item["size"] as? NSNumber)?.int64Value { sizes[path] = size }
        }
        return sizes
    }

    /// One repository whose files are separate models (whisper.cpp ggml files).
    nonisolated static func fileListing(_ listing: DiscoveryRules.FileListing, endpoint: String, transport: any HFDiscoveryTransport) async -> HFModelSummary? {
        let sizes = await fileSizes(repo: listing.repo, endpoint: endpoint, transport: transport)
        guard !sizes.isEmpty else { return nil }
        var model = HFModelSummary(id: listing.repo, license: "mit", files: Array(sizes.keys).sorted(), fileSizes: sizes)
        // The info call adds downloads and the declared license; the files above are what matters.
        if let url = URL(string: "\(endpoint)/api/models/\(listing.repo)"), let (data, _) = await transport.get(url),
           let info = HFModelSummary.decodeList(data)?.first {
            model.downloads = info.downloads
            model.license = info.license ?? model.license
            model.lastModified = info.lastModified
        }
        model.files = model.files.filter {
            let leaf = ($0 as NSString).lastPathComponent
            return (leaf.hasPrefix(listing.prefix) && leaf.hasSuffix(listing.suffix)) || leaf.hasSuffix("-encoder.mlmodelc.zip")
        }
        return model
    }

    // MARK: MLX architectures

    /// Asks the installed MLX packages which architectures they load. Nil when the environment is missing.
    public nonisolated static func readArchitectures(ocrBasePath: String) async -> MLXArchitectures? {
        let base = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let python = base.appendingPathComponent(".venv/bin/python")
        let script = base.appendingPathComponent("model_smoke.py")
        guard FileManager.default.isExecutableFile(atPath: python.path), FileManager.default.fileExists(atPath: script.path) else { return nil }
        let result = await ProcessRunner.run(executable: python.path, arguments: ["-I", script.path, "--list-architectures"], timeout: 60)
        guard result.exitCode == 0,
              let line = result.output.split(separator: "\n").last(where: { $0.hasPrefix("{") }),
              let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["ok"] as? Bool == true else { return nil }
        return MLXArchitectures(
            vlmTypes: Set(obj["vlmTypes"] as? [String] ?? []),
            vlmRemap: obj["vlmRemap"] as? [String: String] ?? [:],
            lmTypes: Set(obj["lmTypes"] as? [String] ?? []),
            lmRemap: obj["lmRemap"] as? [String: String] ?? [:],
            versions: obj["versions"] as? String ?? "",
            audioTypes: (obj["audioTypes"] as? [String]).map(Set.init),
            audioRemap: obj["audioRemap"] as? [String: String],
            audioFeatures: obj["audioFeatures"] as? [String: [String]],
            audioVersion: obj["audioVersion"] as? String
        )
    }

    // MARK: Live search and adding a model

    /// Searches Hugging Face for `text` and keeps the results that belong to `role`.
    public func search(_ text: String, role: ModelRole, useMirror: Bool) async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            searchResults[role] = nil
            return
        }
        searchingRole = role
        defer { if searchingRole == role { searchingRole = nil } }
        let endpoint = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        let rules = CuratedModelCatalog.document.discovery.rules(for: role)
        let searchRules = DiscoveryRules.Role(
            queries: [DiscoveryRules.Query(search: query, pages: 1)], fileListings: nil,
            dropPipelineTags: rules?.dropPipelineTags, dropNameWords: nil, minDownloads: 0, minDownloadsUnsupported: 0,
            modelTypes: rules?.modelTypes
        )
        let (models, _) = await Self.discover(role: role, rules: searchRules, endpoint: endpoint, transport: transport)
        searchResults[role] = Self.entries(
            for: role, models: models, rules: searchRules,
            aliases: CuratedModelCatalog.document.discovery.familyAliases ?? [:], architectures: architectures
        )
    }

    public func clearSearch(role: ModelRole) {
        searchResults[role] = nil
    }

    /// "org/name", a Hugging Face link, or a local file or folder: which role it fills and whether it runs.
    public func resolve(_ input: String, useMirror: Bool, lang: AppLanguage) async -> ModelCandidate {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let local = Self.localURL(text) {
            return Self.resolveLocal(local, architectures: architectures, lang: lang)
        }
        guard let repo = Self.repoID(from: text) else {
            return ModelCandidate(entry: nil, role: nil, support: .unsupported(zh: "", en: ""), message: L10n.t("看不懂这个名字或链接", "That name or link was not understood", lang))
        }
        let endpoint = useMirror ? "https://hf-mirror.com" : "https://huggingface.co"
        var comps = URLComponents(string: "\(endpoint)/api/models/\(repo)")
        comps?.queryItems = Self.expandFields.map { URLQueryItem(name: "expand[]", value: $0) }
        guard let url = comps?.url, let (data, _) = await transport.get(url), var model = HFModelSummary.decodeList(data)?.first else {
            return ModelCandidate(entry: nil, role: nil, support: .unsupported(zh: "", en: ""), message: L10n.t("Hugging Face 上找不到 \(repo)", "\(repo) was not found on Hugging Face", lang))
        }
        if model.estimatedBytes == nil {
            model.fileSizes = await Self.fileSizes(repo: model.id, endpoint: endpoint, transport: transport)
        }
        return Self.candidate(for: model, architectures: architectures, lang: lang)
    }

    /// Picks the role whose judge accepts the repository, preferring a runnable answer.
    nonisolated static func candidate(for model: HFModelSummary, architectures: MLXArchitectures?, lang: AppLanguage) -> ModelCandidate {
        let rules = CuratedModelCatalog.document.discovery
        var fallback: (ModelRole, ModelJudgement)?
        let guess = ModelCatalog.inferRole(fromRepoID: model.id)
        var roles: [ModelRole] = []
        for role in [guess].compactMap({ $0 }) + ModelRole.allCases where !roles.contains(role) { roles.append(role) }
        for role in roles {
            var roleRules = rules.rules(for: role)
            roleRules?.dropNameWords = nil
            let judgement = ModelSupportJudge.judge(model, role: role, architectures: architectures, rules: roleRules)
            guard !judgement.belongsElsewhere else { continue }
            if judgement.support.isInstallable || judgement.support == .gated {
                let entry = DiscoveredEntryBuilder.entries(for: model, role: role, judgement: judgement).first
                let message = judgement.support == .gated
                    ? judgement.support.localizedReason(lang) ?? ""
                    : L10n.t("可以用在「\(role.capability.localizedTitle(lang)) › \(role.localizedTitle(lang))」", "Works for \(role.capability.localizedTitle(lang)) › \(role.localizedTitle(lang))", lang)
                return ModelCandidate(entry: entry, role: role, support: judgement.support, message: message)
            }
            if fallback == nil || role == guess { fallback = (role, judgement) }
        }
        if let (role, judgement) = fallback {
            return ModelCandidate(
                entry: nil, role: role, support: judgement.support,
                message: L10n.t("暂不支持：", "Not supported yet: ", lang) + (judgement.support.localizedReason(lang) ?? "")
            )
        }
        return ModelCandidate(entry: nil, role: nil, support: .unsupported(zh: "", en: ""), message: L10n.t("这里面没有 App 能用的模型文件", "No model files the app can use here", lang))
    }

    nonisolated static func localURL(_ text: String) -> URL? {
        var path = text
        if path.hasPrefix("file://"), let url = URL(string: path) { path = url.path }
        guard path.hasPrefix("/") || path.hasPrefix("~") else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: expanded) ? URL(fileURLWithPath: expanded) : nil
    }

    /// "org/name" from a repository id or a huggingface.co / hf-mirror.com link.
    public nonisolated static func repoID(from text: String) -> String? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = value.lowercased()
        if low.hasPrefix("http") || low.hasPrefix("huggingface.co") || low.hasPrefix("hf-mirror.com") || low.hasPrefix("hf.co") {
            if !low.hasPrefix("http") { value = "https://" + value }
            guard let url = URL(string: value), let host = url.host?.lowercased(),
                  host.hasSuffix("huggingface.co") || host.hasSuffix("hf-mirror.com") || host == "hf.co" else { return nil }
            var parts = url.path.split(separator: "/").map(String.init)
            if parts.first == "models" { parts.removeFirst() }
            guard parts.count >= 2 else { return nil }
            return "\(parts[0])/\(parts[1])"
        }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil }) else { return nil }
        return value
    }

    /// A model file or folder on this Mac: its format, the role it fills, and whether it runs.
    nonisolated static func resolveLocal(_ url: URL, architectures: MLXArchitectures?, lang: AppLanguage) -> ModelCandidate {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let ext = url.pathExtension.lowercased()
        let bundle = ext == "mlpackage" || ext == "mlmodelc"
        let files = isDir.boolValue && !bundle ? ModelRuntimeAdapters.fileNames(in: url) : [bundle ? "\(url.lastPathComponent)/Manifest.json" : url.lastPathComponent]
        var config: [String: Any] = [:]
        if isDir.boolValue, let data = try? Data(contentsOf: url.appendingPathComponent("config.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { config = obj }
        let model = HFModelSummary(
            id: url.path, license: "local", modelType: config["model_type"] as? String,
            architectures: config["architectures"] as? [String] ?? [], files: files
        )
        var candidate = candidate(for: model, architectures: architectures, lang: lang)
        candidate.localURL = url
        return candidate
    }

    // MARK: Snapshot

    private func loadSnapshot() {
        guard let snapshotURL, let data = try? Data(contentsOf: snapshotURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(DiscoverySnapshot.self, from: data) else { return }
        rawModels = Dictionary(uniqueKeysWithValues: snapshot.models.compactMap { key, value in ModelRole(rawValue: key).map { ($0, value) } })
        incompleteRoles = Set(snapshot.incompleteRoles.compactMap(ModelRole.init(rawValue:)))
        architectures = snapshot.architectures
        lastRefreshedAt = snapshot.refreshedAt
        rebuildEntries()
    }

    private func saveSnapshot(endpoint: String) {
        guard let snapshotURL, let refreshed = lastRefreshedAt else { return }
        let snapshot = DiscoverySnapshot(
            refreshedAt: refreshed,
            models: Dictionary(uniqueKeysWithValues: rawModels.map { ($0.key.rawValue, $0.value) }),
            incompleteRoles: incompleteRoles.map(\.rawValue),
            architectures: architectures,
            endpoint: endpoint
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: snapshotURL, options: .atomic)
    }
}
