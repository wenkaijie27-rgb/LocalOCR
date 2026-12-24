import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class TermPackManager {
    private struct ManifestPayload: Codable {
        var packs: [InstalledTermPack]
    }

    public private(set) var installedPacks: [InstalledTermPack] = []
    public private(set) var downloadingPackID: String? = nil
    public private(set) var downloadProgress: Double = 0
    public private(set) var isCheckingUpdates: Bool = false
    public private(set) var upgradablePackIDs: Set<String> = []
    public private(set) var statusMessage: String? = nil
    public private(set) var errorMessage: String? = nil
    /// Catalog shown in the source browser: online copy when refreshed, bundled copy otherwise.
    public private(set) var catalog: [TermPackCatalogItem] = TermPackCatalog.builtIn
    public private(set) var catalogUpdated: String?
    public private(set) var isRefreshingCatalog = false
    public private(set) var catalogMessage: String?
    /// Preview of a source before installing: first terms and total count.
    public private(set) var previewingID: String?
    public private(set) var preview: (id: String, total: Int, sample: [String])?

    public let directoryURL: URL
    /// Bumped on every install / update / removal so the domain lexicon can rebuild.
    public private(set) var revision: Int = 0
    /// Lexicon hooks: a freshly installed pack is selected in the lexicon tree, a removed one is dropped.
    public var onPackInstalled: ((String) -> Void)?
    public var onPackRemoved: ((String) -> Void)?
    private let manifestURL: URL
    private var entriesCache: [String: [TermPackEntry]] = [:]

    public static var defaultDirectoryURL: URL {
        UserLibrary.defaultRootURL.appendingPathComponent(UserLibrary.termSourcesFolder, isDirectory: true)
    }

    public init(directoryURL: URL? = nil) {
        let dir = directoryURL ?? Self.defaultDirectoryURL
        self.directoryURL = dir
        self.manifestURL = dir.appendingPathComponent("manifest.json")
        if directoryURL == nil { Self.migrateLegacyDirectory(to: dir) }
        loadManifest()
        loadCachedCatalog()
    }

    /// Sources used to live in `Application Support/LocalOCR/term_packs`; move them into the visible library.
    private static func migrateLegacyDirectory(to dir: URL) {
        let fm = FileManager.default
        let legacy = UserLibrary.appSupportURL.appendingPathComponent("term_packs", isDirectory: true)
        guard fm.fileExists(atPath: legacy.path), !fm.fileExists(atPath: dir.path) else { return }
        try? fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.moveItem(at: legacy, to: dir)
    }

    // MARK: - Catalog

    private var catalogCacheURL: URL { directoryURL.appendingPathComponent("catalog_cache.json") }

    private func loadCachedCatalog() {
        guard let data = try? Data(contentsOf: catalogCacheURL), let doc = TermPackCatalog.decode(data) else { return }
        catalog = Self.merged(remote: doc.items)
        catalogUpdated = doc.updated
    }

    /// Remote entries win; bundled entries missing online stay available.
    private static func merged(remote: [TermPackCatalogItem]) -> [TermPackCatalogItem] {
        var out = remote
        for item in TermPackCatalog.builtIn where !out.contains(where: { $0.id == item.id }) {
            out.append(item)
        }
        return out
    }

    public func catalogItem(for id: String) -> TermPackCatalogItem? {
        catalog.first { $0.id == id }
    }

    /// Downloads the latest catalog (the same JSON file the app ships with) from GitHub.
    public func refreshCatalog(useChinaMirror: Bool, lang: AppLanguage) async {
        guard !isRefreshingCatalog else { return }
        isRefreshingCatalog = true
        defer { isRefreshingCatalog = false }
        var urls: [URL] = []
        if useChinaMirror, let m = URL(string: "https://ghfast.top/\(TermPackCatalog.remoteURL)") { urls.append(m) }
        if let u = URL(string: TermPackCatalog.remoteURL) { urls.append(u) }
        for url in urls {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false,
                  let doc = TermPackCatalog.decode(data) else { continue }
            catalog = Self.merged(remote: doc.items)
            catalogUpdated = doc.updated
            try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try? data.write(to: catalogCacheURL, options: .atomic)
            catalogMessage = L10n.t("在线目录已更新：共 \(catalog.count) 个来源", "Catalog refreshed: \(catalog.count) sources", lang)
            return
        }
        catalogMessage = L10n.t("在线目录暂时连不上，显示的是 App 内置的目录（\(catalog.count) 个来源）", "Could not reach the online catalog; showing the built-in one (\(catalog.count) sources)", lang)
    }

    /// Downloads and parses a source without installing it, to show its first terms.
    public func previewSource(_ item: TermPackCatalogItem, useChinaMirror: Bool) async {
        previewingID = item.id
        defer { previewingID = nil }
        errorMessage = nil
        guard let text = await fetchText(urls: Self.candidateURLs(item.downloadURL, mirror: useChinaMirror)) else {
            errorMessage = L10n.now("预览 \(item.nameZH) 失败：无法下载", "Could not preview \(item.nameEN): the download failed")
            return
        }
        let format = item.format
        let entries = await Task.detached(priority: .userInitiated) {
            TermPackParser.parse(raw: text.0, formatHint: format)
        }.value
        preview = (item.id, entries.count, entries.prefix(120).map(\.term))
    }

    public func clearPreview() { preview = nil }

    private static func candidateURLs(_ raw: String, mirror: Bool) -> [URL] {
        var list: [URL] = []
        if mirror, let m = URL(string: "https://ghfast.top/\(raw)") { list.append(m) }
        if let u = URL(string: raw) { list.append(u) }
        return list
    }

    private func fetchData(urls: [URL]) async -> (Data, String?)? {
        for url in urls {
            var req = URLRequest(url: url, timeoutInterval: 45)
            req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false else { continue }
            return (data, (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
        }
        return nil
    }

    /// Text formats, or a Sogou `.scel` cell dictionary (binary).
    nonisolated static func parseData(_ data: Data, fileName: String, formatHint: TermPackSourceFormat?) -> [TermPackEntry] {
        if fileName.lowercased().hasSuffix(".scel") {
            return SogouCellParser.parse(data)?.entries ?? []
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return [] }
        return TermPackParser.parse(raw: text, formatHint: formatHint)
    }

    private func fetchText(urls: [URL]) async -> (String, String?)? {
        for url in urls {
            var req = URLRequest(url: url, timeoutInterval: 45)
            req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false,
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { continue }
            return (text, (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
        }
        return nil
    }

    /// Installs any term file from a link (GitHub page links are turned into raw links).
    public func installFromLink(_ link: String, name: String, category: TermPackCategory, useChinaMirror: Bool) async {
        errorMessage = nil
        guard let url = TermPackCatalog.rawURL(from: link) else {
            errorMessage = L10n.now("链接无效：\(link)", "Invalid link: \(link)")
            return
        }
        let fileName = url.lastPathComponent
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = "link-\(Self.safeFileSlug(url.path))"
        downloadingPackID = id
        downloadProgress = 0.2
        defer {
            downloadingPackID = nil
            downloadProgress = 0
        }
        guard let fetched = await fetchData(urls: Self.candidateURLs(url.absoluteString, mirror: useChinaMirror)) else {
            errorMessage = L10n.now("下载失败：\(url.absoluteString)", "Download failed: \(url.absoluteString)")
            return
        }
        let format = TermPackSourceFormat.guess(fileName: fileName)
        downloadProgress = 0.7
        let entries = await Task.detached(priority: .userInitiated) {
            Self.parseData(fetched.0, fileName: fileName, formatHint: format)
        }.value
        guard !entries.isEmpty else {
            errorMessage = L10n.now("没能从 \(fileName) 读出词条", "No terms could be read from \(fileName)")
            return
        }
        let repo = url.host == "raw.githubusercontent.com" ? url.pathComponents.dropFirst().prefix(2).joined(separator: "/") : (url.host ?? "")
        do {
            let pack = try savePackPayload(
                id: id,
                name: cleanName.isEmpty ? url.deletingPathExtension().lastPathComponent : cleanName,
                category: category,
                sourceRepo: repo,
                sourceURL: url.absoluteString,
                entries: entries,
                etag: fetched.1,
                isCustom: false,
                format: format,
                license: nil,
                language: nil
            )
            revision += 1
            onPackInstalled?(pack.id)
            statusMessage = L10n.now("已从链接安装「\(pack.name)」（\(pack.termCount) 条）", "Installed “\(pack.name)” from the link (\(pack.termCount) terms)")
        } catch {
            errorMessage = L10n.now("保存失败：\(error.localizedDescription)", "Could not save: \(error.localizedDescription)")
        }
    }

    public func isInstalled(_ id: String) -> Bool {
        installedPacks.contains { $0.id == id }
    }

    public func installedPack(for id: String) -> InstalledTermPack? {
        installedPacks.first { $0.id == id }
    }

    public func fileURL(for pack: InstalledTermPack) -> URL {
        directoryURL.appendingPathComponent(pack.fileName)
    }

    public func downloadPack(_ item: TermPackCatalogItem, useChinaMirror: Bool) {
        guard downloadingPackID == nil else { return }
        downloadingPackID = item.id
        downloadProgress = 0.05
        errorMessage = nil
        statusMessage = L10n.now("正在下载 \(item.nameZH)…", "Downloading \(item.nameEN)…")

        Task { [weak self] in
            guard let self else { return }
            defer {
                self.downloadingPackID = nil
                self.downloadProgress = 0
            }

            let urlsToTry: [URL] = {
                var list: [URL] = []
                if useChinaMirror, let mirror = URL(string: item.mirrorDownloadURL) {
                    list.append(mirror)
                }
                if let direct = URL(string: item.downloadURL) {
                    list.append(direct)
                }
                return list
            }()

            guard !urlsToTry.isEmpty else {
                self.errorMessage = L10n.now("无效的下载地址", "Invalid download address")
                return
            }

            var fetchedData: Data?
            var fetchedEtag: String?
            var lastErr: Error?

            for url in urlsToTry {
                do {
                    var req = URLRequest(url: url, timeoutInterval: 30)
                    req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
                    self.downloadProgress = 0.28
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        throw NSError(domain: "TermPack", code: http.statusCode, userInfo: [
                            NSLocalizedDescriptionKey: "HTTP \(http.statusCode)",
                        ])
                    }
                    fetchedData = data
                    fetchedEtag = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
                    break
                } catch {
                    lastErr = error
                }
            }

            guard let rawData = fetchedData,
                  let rawText = String(data: rawData, encoding: .utf8) ?? String(data: rawData, encoding: .utf16) else {
                self.errorMessage = L10n.now("下载 \(item.nameZH) 失败：\(lastErr?.localizedDescription ?? "网络错误")", "Downloading \(item.nameEN) failed: \(lastErr?.localizedDescription ?? "network error")")
                self.statusMessage = nil
                return
            }

            self.downloadProgress = 0.68
            let format = item.format
            let entries = await Task.detached(priority: .userInitiated) {
                TermPackParser.parse(raw: rawText, formatHint: format)
            }.value

            guard !entries.isEmpty else {
                self.errorMessage = L10n.now("\(item.nameZH) 解析结果为空，请稍后重试或切换镜像", "\(item.nameEN) contained no terms; try again later or switch the mirror")
                self.statusMessage = nil
                return
            }

            self.downloadProgress = 0.90
            do {
                let pack = try self.savePackPayload(
                    id: item.id,
                    name: item.nameZH,
                    category: item.category,
                    sourceRepo: item.sourceRepo,
                    sourceURL: item.sourceURL,
                    entries: entries,
                    etag: fetchedEtag,
                    isCustom: false,
                    format: item.format,
                    license: item.license,
                    language: item.language,
                    kind: item.kind
                )
                self.upgradablePackIDs.remove(item.id)
                self.revision += 1
                self.onPackInstalled?(pack.id)
                self.statusMessage = item.isTree
                    ? L10n.now("已安装「\(item.nameZH)」（共 \(pack.termCount) 条），还没有勾选任何词：到词库树里勾需要的文件夹", "Installed “\(item.nameEN)” (\(pack.termCount) terms). Nothing is checked yet: check the folders you need in the tree")
                    : L10n.now("已安装「\(item.nameZH)」（共 \(pack.termCount) 条）", "Installed “\(item.nameEN)” (\(pack.termCount) terms)")
            } catch {
                self.errorMessage = L10n.now("保存术语包失败：\(error.localizedDescription)", "Could not save the word list: \(error.localizedDescription)")
            }
        }
    }

    public func checkForUpdates(useChinaMirror: Bool) {
        let updatable = installedPacks.filter { !$0.isCustom }
        guard !updatable.isEmpty else {
            statusMessage = L10n.now("暂无已安装的开源术语包需要检查", "No installed word lists to check")
            return
        }
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        errorMessage = nil

        Task { [weak self] in
            guard let self else { return }
            defer { self.isCheckingUpdates = false }
            var foundUpgrades = Set<String>()

            for installed in updatable {
                guard let catalog = self.catalogItem(for: installed.id) else { continue }
                let targetString = useChinaMirror ? catalog.mirrorDownloadURL : catalog.downloadURL
                guard let url = URL(string: targetString) else { continue }
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.httpMethod = "HEAD"
                req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
                if let (_, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode) {
                    if let remoteEtag = http.value(forHTTPHeaderField: "ETag"),
                       let localEtag = installed.etag,
                       !remoteEtag.isEmpty,
                       remoteEtag != localEtag {
                        foundUpgrades.insert(installed.id)
                    }
                }
            }

            self.upgradablePackIDs = foundUpgrades
            if foundUpgrades.isEmpty {
                self.statusMessage = L10n.now("已安装的 \(updatable.count) 个开源术语包均为最新", "All \(updatable.count) installed word lists are up to date")
            } else {
                self.statusMessage = L10n.now("发现 \(foundUpgrades.count) 个术语包有远端更新", "\(foundUpgrades.count) word lists have updates")
            }
        }
    }

    @discardableResult
    public func importFromFile(
        url: URL,
        customName: String? = nil,
        category: TermPackCategory = .custom
    ) throws -> InstalledTermPack {
        let hint = TermPackSourceFormat.guess(fileName: url.lastPathComponent)
        let entries = Self.parseData(try Data(contentsOf: url), fileName: url.lastPathComponent, formatHint: hint)
        guard !entries.isEmpty else {
            throw NSError(domain: "TermPack", code: 10, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("未能从文件 \(url.lastPathComponent) 解析出有效术语词条", "No terms could be read from \(url.lastPathComponent)"),
            ])
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let finalName = (customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? customName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : stem
        let id = "custom-\(Self.safeFileSlug(finalName))-\(String(UUID().uuidString.prefix(6)).lowercased())"
        let installed = try savePackPayload(
            id: id,
            name: finalName,
            category: category,
            sourceRepo: L10n.now("本地导入 (\(url.lastPathComponent))", "Imported file (\(url.lastPathComponent))"),
            sourceURL: "",
            entries: entries,
            etag: nil,
            isCustom: true,
            format: hint,
            license: nil,
            language: nil
        )
        revision += 1
        onPackInstalled?(installed.id)
        statusMessage = L10n.now("已导入自定义术语包「\(installed.name)」（\(installed.termCount) 条）", "Imported “\(installed.name)” (\(installed.termCount) terms)")
        return installed
    }

    @discardableResult
    public func importFromPastedText(
        _ rawText: String,
        customName: String,
        category: TermPackCategory = .custom
    ) throws -> InstalledTermPack {
        let entries = TermPackParser.parse(raw: rawText, formatHint: nil)
        guard !entries.isEmpty else {
            throw NSError(domain: "TermPack", code: 11, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("粘贴文本中未识别到有效术语（支持逗号/换行分隔或 错词=>正词 格式）", "No terms found in the pasted text (separate with commas or new lines, or use wrong=>right)"),
            ])
        }
        let cleanName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? L10n.now("自定义术语包", "Custom word list") : cleanName
        let id = "custom-\(Self.safeFileSlug(finalName))-\(String(UUID().uuidString.prefix(6)).lowercased())"
        let installed = try savePackPayload(
            id: id,
            name: finalName,
            category: category,
            sourceRepo: L10n.now("手动粘贴创建", "Pasted text"),
            sourceURL: "",
            entries: entries,
            etag: nil,
            isCustom: true,
            format: nil,
            license: nil,
            language: nil
        )
        revision += 1
        onPackInstalled?(installed.id)
        statusMessage = L10n.now("已创建术语包「\(installed.name)」（\(installed.termCount) 条）", "Created “\(installed.name)” (\(installed.termCount) terms)")
        return installed
    }

    // MARK: - Official sources built on this Mac

    public static let meshPackID = "mesh-en"
    public private(set) var officialStage: String?

    /// Downloads NLM's MeSH descriptors (XML, ≈300 MB) from nlm.nih.gov and builds an English tree
    /// locally: anatomy, diseases, drugs, techniques, psychiatry, phenomena, health care.
    public func downloadMeSH() async {
        guard downloadingPackID == nil else { return }
        downloadingPackID = Self.meshPackID
        errorMessage = nil
        defer {
            downloadingPackID = nil
            downloadProgress = 0
            officialStage = nil
        }
        let year = Calendar.current.component(.year, from: Date())
        var file: URL?
        for y in [year + 1, year, year - 1] {
            guard let url = URL(string: "https://nlmpubs.nlm.nih.gov/projects/mesh/MESH_FILES/xmlmesh/desc\(y).xml") else { continue }
            officialStage = L10n.now("正在从 nlm.nih.gov 下载 MeSH \(y)（约 300 MB）…", "Downloading MeSH \(y) from nlm.nih.gov (about 300 MB)…")
            downloadProgress = 0.15
            var req = URLRequest(url: url, timeoutInterval: 600)
            req.setValue("LocalOCR-TermPack", forHTTPHeaderField: "User-Agent")
            guard let (tmp, resp) = try? await URLSession.shared.download(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  (resp as? HTTPURLResponse)?.mimeType?.contains("html") != true else { continue }
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("mesh-desc\(y).xml")
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.moveItem(at: tmp, to: dest)
            file = dest
            break
        }
        guard let file else {
            errorMessage = L10n.now("MeSH 下载失败：连不上 nlm.nih.gov，稍后再试", "MeSH download failed: nlm.nih.gov cannot be reached; try again later")
            return
        }
        defer { try? FileManager.default.removeItem(at: file) }
        officialStage = L10n.now("正在整理 MeSH（读取约 3 万个主题词）…", "Reading MeSH (about 30,000 headings)…")
        downloadProgress = 0.7
        let entries = await Task.detached(priority: .userInitiated) { MeSHDescriptorParser.parse(fileURL: file) }.value
        guard !entries.isEmpty else {
            errorMessage = L10n.now("MeSH 文件读不出主题词", "No headings could be read from the MeSH file")
            return
        }
        do {
            let pack = try savePackPayload(
                id: Self.meshPackID, name: "MeSH 医学主题词（英文）", category: .medical,
                sourceRepo: "nlm.nih.gov", sourceURL: "https://www.nlm.nih.gov/mesh/",
                entries: entries, etag: nil, isCustom: false, format: .json,
                license: L10n.now("NLM MeSH 使用条款（在本机生成，仅自用）", "NLM MeSH terms (made on this Mac, for your own use)"), language: "en", kind: "tree"
            )
            revision += 1
            onPackInstalled?(pack.id)
            statusMessage = L10n.now("已在本机生成「\(pack.name)」（\(pack.termCount.formatted()) 个词），到词库树里勾需要的文件夹", "Made “\(pack.name)” on this Mac (\(pack.termCount.formatted()) terms); check the folders you need in the tree")
        } catch {
            errorMessage = L10n.now("保存失败：\(error.localizedDescription)", "Could not save: \(error.localizedDescription)")
        }
    }

    /// Imports a TBX file (an IATE export, or any term base) as one tree per language.
    public func importTBX(url: URL, languages: Set<String>) async {
        errorMessage = nil
        officialStage = L10n.now("正在读取 \(url.lastPathComponent)…", "Reading \(url.lastPathComponent)…")
        defer { officialStage = nil }
        let byLang = await Task.detached(priority: .userInitiated) { TBXParser.parse(fileURL: url, languages: languages) }.value
        guard !byLang.isEmpty else {
            errorMessage = L10n.now("没能从 \(url.lastPathComponent) 读出术语（需要 TBX 格式，且包含你选的语言）", "No terms could be read from \(url.lastPathComponent) (it must be TBX with the language you chose)")
            return
        }
        let base = url.deletingPathExtension().lastPathComponent
        var made: [String] = []
        for (code, entries) in byLang.sorted(by: { $0.key < $1.key }) where !entries.isEmpty {
            let id = "tbx-\(Self.safeFileSlug(base))-\(code)"
            let name = "\(base) · \(TermPackCatalog.languageName(code, .zhHans))"
            if let pack = try? savePackPayload(
                id: id, name: name, category: .custom, sourceRepo: "TBX（\(url.lastPathComponent)）", sourceURL: "",
                entries: entries, etag: nil, isCustom: false, format: .json,
                license: L10n.now("按来源条款，仅本机使用", "See the source's terms; for use on this Mac"), language: code, kind: "tree"
            ) {
                onPackInstalled?(pack.id)
                made.append("\(name) \(pack.termCount.formatted())")
            }
        }
        revision += 1
        statusMessage = L10n.now("已导入：\(made.joined(separator: "，"))", "Imported: \(made.joined(separator: ", "))")
    }

    /// Installs several files found in a GitHub repository, one source each.
    public func installRepoFiles(_ files: [GitHubRepoFile], category: TermPackCategory, useChinaMirror: Bool) async {
        for file in files {
            let name = (file.path as NSString).lastPathComponent
            await installFromLink(file.rawURL, name: (name as NSString).deletingPathExtension, category: category, useChinaMirror: useChinaMirror)
        }
    }

    /// Moves the source file to the Trash and forgets it; the returned deletion reinstalls it.
    @discardableResult
    public func uninstallPack(id: String) -> UndoableDeletion? {
        guard let existing = installedPacks.first(where: { $0.id == id }) else { return nil }
        let file = fileURL(for: existing)
        let trashed = try? UserLibrary.trash(file)
        if trashed == nil { try? FileManager.default.removeItem(at: file) }
        installedPacks.removeAll { $0.id == id }
        entriesCache.removeValue(forKey: id)
        upgradablePackIDs.remove(id)
        revision += 1
        onPackRemoved?(id)
        saveManifest()
        statusMessage = L10n.now("已把「\(existing.name)」移到废纸篓", "Moved “\(existing.name)” to the Trash")
        return UndoableDeletion(message: L10n.now("已把词库源「\(existing.name)」移到废纸篓", "Moved “\(existing.name)” to the Trash")) { [weak self] in
            guard let self, let trashed else { return false }
            do {
                try UserLibrary.restore(from: trashed, to: file)
            } catch {
                return false
            }
            self.installedPacks.append(existing)
            self.revision += 1
            self.saveManifest()
            self.onPackInstalled?(existing.id)
            self.statusMessage = L10n.now("已恢复「\(existing.name)」", "Restored “\(existing.name)”")
            return true
        }
    }

    public func revealPackInFinder(id: String) {
        guard let pack = installedPacks.first(where: { $0.id == id }) else {
            openTermPacksDirectory()
            return
        }
        let url = fileURL(for: pack)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            openTermPacksDirectory()
        }
    }

    public func openTermPacksDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directoryURL)
    }

    public func loadEntries(forPackIDs packIDs: Set<String>) -> [TermPackEntry] {
        guard !packIDs.isEmpty else { return [] }
        var combined: [TermPackEntry] = []
        for id in packIDs.sorted() {
            if let cached = entriesCache[id] {
                combined.append(contentsOf: cached)
                continue
            }
            guard let pack = installedPacks.first(where: { $0.id == id }) else { continue }
            let url = fileURL(for: pack)
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(StoredTermPackPayload.self, from: data) else {
                continue
            }
            entriesCache[id] = decoded.entries
            combined.append(contentsOf: decoded.entries)
        }
        return combined
    }

    // MARK: - Persistence

    @discardableResult
    private func savePackPayload(
        id: String,
        name: String,
        category: TermPackCategory,
        sourceRepo: String,
        sourceURL: String,
        entries: [TermPackEntry],
        etag: String?,
        isCustom: Bool,
        format: TermPackSourceFormat?,
        license: String?,
        language: String?,
        kind: String? = nil
    ) throws -> InstalledTermPack {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let fileName = "\(Self.safeFileSlug(id)).json"
        let destURL = directoryURL.appendingPathComponent(fileName)
        let payload = StoredTermPackPayload(id: id, name: name, sourceRepo: sourceRepo, entries: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let encoded = try encoder.encode(payload)
        try encoded.write(to: destURL, options: .atomic)

        let now = Date()
        let attrs = try? fm.attributesOfItem(atPath: destURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? Int64(encoded.count)

        let record = InstalledTermPack(
            id: id,
            name: name,
            category: category,
            sourceRepo: sourceRepo,
            sourceURL: sourceURL,
            fileName: fileName,
            termCount: entries.count,
            sizeBytes: size,
            installedAt: installedPacks.first(where: { $0.id == id })?.installedAt ?? now,
            updatedAt: now,
            etag: etag,
            isCustom: isCustom,
            format: format,
            license: license,
            language: language,
            kind: kind
        )

        if let idx = installedPacks.firstIndex(where: { $0.id == id }) {
            installedPacks[idx] = record
        } else {
            installedPacks.append(record)
        }
        entriesCache[id] = entries
        saveManifest()
        return record
    }

    private func loadManifest() {
        // The manifest is written with ISO-8601 dates; reading it with the default date format failed
        // silently, so installed sources vanished after every relaunch.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? decoder.decode(ManifestPayload.self, from: data) else {
            installedPacks = []
            return
        }
        let fm = FileManager.default
        installedPacks = decoded.packs.filter { fm.fileExists(atPath: directoryURL.appendingPathComponent($0.fileName).path) }
    }

    private func saveManifest() {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(ManifestPayload(packs: installedPacks))
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }

    private static func safeFileSlug(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "pack" : String(collapsed.prefix(48))
    }
}
