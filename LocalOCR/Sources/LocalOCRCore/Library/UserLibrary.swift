import AppKit
import Foundation

// MARK: - User library on disk
//
// Everything the user creates lives in one visible folder, one file per item, so it can be
// opened, backed up, edited or shared from Finder:
//
//   ~/Library/Application Support/LocalOCR/Library/
//     Scene Presets/<name>.json      本次专属词 + optional lexicon-tree selection
//     My Lexicons/<name>.json        自建术语表 (source → target)
//     Term Sources/                  installed open-source term packs + manifest.json
//     Learned Corrections.json       wrong → right pairs learned from proofreading
//
// Deleting anything moves it to the macOS Trash first (`UserLibrary.trash`), and the UI offers
// an undo that moves it back.

public enum UserLibrary {
    public static var appSupportURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("LocalOCR", isDirectory: true)
    }

    public static var defaultRootURL: URL {
        appSupportURL.appendingPathComponent("Library", isDirectory: true)
    }

    public static let scenePresetsFolder = "Scene Presets"
    public static let glossariesFolder = "My Lexicons"
    public static let termSourcesFolder = "Term Sources"
    public static let learnedFileName = "Learned Corrections.json"

    /// Moves `url` to the Trash. Returns where it landed so the move can be undone.
    @discardableResult
    public static func trash(_ url: URL) throws -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var landed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &landed)
        return landed as URL?
    }

    /// Moves an item back from the Trash to its original place (undo of `trash`).
    public static func restore(from trashedURL: URL, to originalURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: originalURL.path) {
            throw NSError(domain: "UserLibrary", code: 17, userInfo: [
                NSLocalizedDescriptionKey: "\(originalURL.lastPathComponent) already exists",
            ])
        }
        try fm.moveItem(at: trashedURL, to: originalURL)
    }

    public static func reveal(_ url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let dir = url.hasDirectoryPath ? url : url.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
    }

    public static func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    /// File-system-safe file stem that keeps CJK characters readable in Finder.
    public static func safeFileStem(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)
        let cleaned = raw.unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(80))
    }
}

/// An item stored as one JSON file in a library folder.
public protocol LibraryDocument: Codable, Identifiable, Sendable where ID == UUID {
    var name: String { get set }
    /// Same content under a fresh id (used for duplicates and for files copied in Finder).
    func withNewID() -> Self
}

/// One folder of `LibraryDocument` files. Tracks which file holds which item so renames move the file.
public struct LibraryFolder<Item: LibraryDocument> {
    public let directoryURL: URL
    public private(set) var fileURLs: [UUID: URL] = [:]
    public private(set) var signature: String = ""

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    /// Reads every `*.json` file. Unreadable files are skipped (and reported) rather than deleted.
    public mutating func loadAll() -> (items: [Item], unreadable: [URL]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let urls = (try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        var items: [Item] = []
        var bad: [URL] = []
        var seen = Set<UUID>()
        fileURLs = [:]
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
        where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url), let item = try? Self.decoder.decode(Item.self, from: data) else {
                bad.append(url)
                continue
            }
            // A file copied in Finder keeps the original id: give the copy a fresh one so both survive.
            var loaded = item
            if seen.contains(loaded.id) {
                loaded = loaded.withNewID()
                if let data = try? Self.encoder.encode(loaded) { try? data.write(to: url, options: .atomic) }
            }
            seen.insert(loaded.id)
            items.append(loaded)
            fileURLs[loaded.id] = url
        }
        signature = Self.signature(of: directoryURL)
        return (items, bad)
    }

    public func hasChangedOnDisk() -> Bool {
        Self.signature(of: directoryURL) != signature
    }

    /// Writes `item`, renaming its file when the name changed. Returns the file URL.
    @discardableResult
    public mutating func write(_ item: Item) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let stem = UserLibrary.safeFileStem(item.name)
        var target = directoryURL.appendingPathComponent("\(stem).json")
        let existing = fileURLs[item.id]
        if existing?.lastPathComponent != target.lastPathComponent {
            var n = 2
            while fm.fileExists(atPath: target.path) && target != existing {
                target = directoryURL.appendingPathComponent("\(stem) \(n).json")
                n += 1
            }
        } else if let existing {
            target = existing
        }
        let data = try Self.encoder.encode(item)
        try data.write(to: target, options: .atomic)
        if let existing, existing != target, fm.fileExists(atPath: existing.path) {
            try? fm.removeItem(at: existing)
        }
        fileURLs[item.id] = target
        signature = Self.signature(of: directoryURL)
        return target
    }

    /// Moves the item's file to the Trash. Returns `(original, trashed)` for undo.
    public mutating func trash(_ id: UUID) throws -> (original: URL, trashed: URL)? {
        guard let url = fileURLs[id] else { return nil }
        let landed = try UserLibrary.trash(url)
        fileURLs.removeValue(forKey: id)
        signature = Self.signature(of: directoryURL)
        return landed.map { (url, $0) }
    }

    public func fileURL(for id: UUID) -> URL? { fileURLs[id] }

    public mutating func refreshSignature() {
        signature = Self.signature(of: directoryURL)
    }

    static func signature(of dir: URL) -> String {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return urls.map { url -> String in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(url.lastPathComponent)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)"
        }
        .sorted()
        .joined(separator: ";")
    }

    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// What the last destructive action removed, so the UI can offer 撤销 / Undo.
public struct UndoableDeletion: Identifiable, Sendable {
    public let id = UUID()
    public let message: String
    public let undo: @MainActor @Sendable () -> Bool

    public init(message: String, undo: @escaping @MainActor @Sendable () -> Bool) {
        self.message = message
        self.undo = undo
    }
}
