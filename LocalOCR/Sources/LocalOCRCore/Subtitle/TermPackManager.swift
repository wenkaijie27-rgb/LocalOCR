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

    public let directoryURL: URL
    private let manifestURL: URL
    private var entriesCache: [String: [TermPackEntry]] = [:]

    public static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("LocalOCR", isDirectory: true)
            .appendingPathComponent("term_packs", isDirectory: true)
    }

    public init(directoryURL: URL? = nil) {
        let dir = directoryURL ?? Self.defaultDirectoryURL
        self.directoryURL = dir
        self.manifestURL = dir.appendingPathComponent("manifest.json")
        loadManifest()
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

    public func downloadPack(_ item: TermPackCatalogItem, useChinaMirror: Bool, settings: AppSettings? = nil) {
        guard downloadingPackID == nil else { return }
        downloadingPackID = item.id
        downloadProgress = 0.05
        errorMessage = nil
        statusMessage = "正在下载 \(item.nameZH)…"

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
                self.errorMessage = "无效的下载地址"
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
                self.errorMessage = "下载 \(item.nameZH) 失败：\(lastErr?.localizedDescription ?? "网络错误")"
                self.statusMessage = nil
                return
            }

            self.downloadProgress = 0.68
            let format = item.format
            let entries = await Task.detached(priority: .userInitiated) {
                TermPackParser.parse(raw: rawText, formatHint: format)
            }.value

            guard !entries.isEmpty else {
                self.errorMessage = "\(item.nameZH) 解析结果为空，请稍后重试或切换镜像"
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
                    isCustom: false
                )
                self.upgradablePackIDs.remove(item.id)
                if let settings {
                    var enabled = settings.enabledTermPackIDs
                    enabled.insert(pack.id)
                    settings.enabledTermPackIDs = enabled
                }
                self.statusMessage = "已安装「\(item.nameZH)」（共 \(pack.termCount) 条术语，已自动启用）"
            } catch {
                self.errorMessage = "保存术语包失败：\(error.localizedDescription)"
            }
        }
    }

    public func checkForUpdates(useChinaMirror: Bool) {
        let updatable = installedPacks.filter { !$0.isCustom }
        guard !updatable.isEmpty else {
            statusMessage = "暂无已安装的开源术语包需要检查"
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
                guard let catalog = TermPackCatalog.curatedPacks.first(where: { $0.id == installed.id }) else { continue }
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
                self.statusMessage = "已安装的 \(updatable.count) 个开源术语包均为最新"
            } else {
                self.statusMessage = "发现 \(foundUpgrades.count) 个术语包有远端更新"
            }
        }
    }

    @discardableResult
    public func importFromFile(
        url: URL,
        customName: String? = nil,
        category: TermPackCategory = .custom,
        settings: AppSettings? = nil
    ) throws -> InstalledTermPack {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let ext = url.pathExtension.lowercased()
        let hint: TermPackSourceFormat? = switch ext {
        case "json": .json
        case "csv": .csv
        case "md", "textile": .pipeTable
        default: nil
        }
        let entries = TermPackParser.parse(raw: raw, formatHint: hint)
        guard !entries.isEmpty else {
            throw NSError(domain: "TermPack", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "未能从文件 \(url.lastPathComponent) 解析出有效术语词条",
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
            sourceRepo: "本地导入 (\(url.lastPathComponent))",
            sourceURL: "",
            entries: entries,
            etag: nil,
            isCustom: true
        )
        if let settings {
            var enabled = settings.enabledTermPackIDs
            enabled.insert(installed.id)
            settings.enabledTermPackIDs = enabled
        }
        statusMessage = "已导入自定义术语包「\(installed.name)」（\(installed.termCount) 条）"
        return installed
    }

    @discardableResult
    public func importFromPastedText(
        _ rawText: String,
        customName: String,
        category: TermPackCategory = .custom,
        settings: AppSettings? = nil
    ) throws -> InstalledTermPack {
        let entries = TermPackParser.parse(raw: rawText, formatHint: nil)
        guard !entries.isEmpty else {
            throw NSError(domain: "TermPack", code: 11, userInfo: [
                NSLocalizedDescriptionKey: "粘贴文本中未识别到有效术语（支持逗号/换行分隔或 错词=>正词 格式）",
            ])
        }
        let cleanName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "自定义术语包" : cleanName
        let id = "custom-\(Self.safeFileSlug(finalName))-\(String(UUID().uuidString.prefix(6)).lowercased())"
        let installed = try savePackPayload(
            id: id,
            name: finalName,
            category: category,
            sourceRepo: "手动粘贴创建",
            sourceURL: "",
            entries: entries,
            etag: nil,
            isCustom: true
        )
        if let settings {
            var enabled = settings.enabledTermPackIDs
            enabled.insert(installed.id)
            settings.enabledTermPackIDs = enabled
        }
        statusMessage = "已创建术语包「\(installed.name)」（\(installed.termCount) 条）"
        return installed
    }

    public func uninstallPack(id: String, settings: AppSettings? = nil) {
        if let existing = installedPacks.first(where: { $0.id == id }) {
            let file = fileURL(for: existing)
            try? FileManager.default.removeItem(at: file)
        }
        installedPacks.removeAll { $0.id == id }
        entriesCache.removeValue(forKey: id)
        upgradablePackIDs.remove(id)
        if let settings, settings.enabledTermPackIDs.contains(id) {
            var next = settings.enabledTermPackIDs
            next.remove(id)
            settings.enabledTermPackIDs = next
        }
        saveManifest()
        statusMessage = "已卸载术语包"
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
        isCustom: Bool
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
            isCustom: isCustom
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
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode(ManifestPayload.self, from: data) else {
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
