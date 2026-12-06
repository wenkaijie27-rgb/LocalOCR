import CryptoKit
import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct TranslationMemoryStats: Equatable, Sendable {
    public let entryCount: Int
    public let sizeKB: Double

    public init(entryCount: Int, sizeKB: Double) {
        self.entryCount = entryCount
        self.sizeKB = sizeKB
    }
}

/// Persistent SQLite-backed Translation Memory cache with WAL mode and bounded eviction.
public actor TranslationMemoryStore {
    public static let shared = TranslationMemoryStore()

    private let dbURL: URL
    private let maxEntries: Int
    private var db: OpaquePointer?

    public static var defaultDatabaseURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("LocalOCR", isDirectory: true)
            .appendingPathComponent("translation_memory_swift.sqlite3")
    }

    public init(databaseURL: URL? = nil, maxEntries: Int = 50_000) {
        self.dbURL = databaseURL ?? Self.defaultDatabaseURL
        self.maxEntries = max(100, maxEntries)
    }

    public static func makeKey(
        engine: String,
        modelTag: String,
        targetLang: String,
        persona: String,
        glossary: String?,
        text: String
    ) -> String {
        let gHash: String
        if let g = glossary, !g.isEmpty {
            gHash = Insecure.SHA1.hash(data: Data(g.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        } else {
            gHash = ""
        }
        let raw = "\(engine)|\(modelTag)|\(targetLang)|\(persona)|\(gHash)|\(text)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func get(key: String) -> String? {
        guard ensureOpen() else { return nil }
        let sql = "SELECT v FROM tm_cache WHERE k = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        guard sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) else {
            return nil
        }
        return String(cString: cStr)
    }

    public func put(key: String, value: String) {
        guard !value.isEmpty, ensureOpen() else { return }
        let sql = """
        INSERT INTO tm_cache(k, v, updated_at) VALUES(?, ?, ?)
        ON CONFLICT(k) DO UPDATE SET v = excluded.v, updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int64(stmt, 3, Int64(Date().timeIntervalSince1970))
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
        pruneIfNeeded()
    }

    public func stats() -> TranslationMemoryStats {
        guard ensureOpen() else { return TranslationMemoryStats(entryCount: 0, sizeKB: 0) }
        var count = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM tm_cache;", -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            sqlite3_finalize(stmt)
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: dbURL.path)[.size] as? NSNumber)?.doubleValue ?? 0.0
        return TranslationMemoryStats(entryCount: count, sizeKB: (bytes / 1024.0 * 10.0).rounded() / 10.0)
    }

    public func clearAll() {
        guard ensureOpen() else { return }
        _ = sqlite3_exec(db, "DELETE FROM tm_cache;", nil, nil, nil)
    }

    private func ensureOpen() -> Bool {
        if db != nil { return true }
        try? FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(dbURL.path, &handle) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        _ = sqlite3_exec(handle, "PRAGMA journal_mode=WAL;", nil, nil, nil)
        _ = sqlite3_exec(handle, "PRAGMA synchronous=NORMAL;", nil, nil, nil)
        let createSQL = """
        CREATE TABLE IF NOT EXISTS tm_cache (
            k TEXT PRIMARY KEY,
            v TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_tm_updated ON tm_cache(updated_at);
        """
        _ = sqlite3_exec(handle, createSQL, nil, nil, nil)
        db = handle
        return true
    }

    private func pruneIfNeeded() {
        var count = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM tm_cache;", -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            sqlite3_finalize(stmt)
        }
        guard count > maxEntries else { return }
        let deleteCount = count - maxEntries + 250
        let delSQL = "DELETE FROM tm_cache WHERE k IN (SELECT k FROM tm_cache ORDER BY updated_at ASC LIMIT ?);"
        var delStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, delSQL, -1, &delStmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(delStmt, 1, Int64(deleteCount))
            _ = sqlite3_step(delStmt)
            sqlite3_finalize(delStmt)
        }
    }
}
