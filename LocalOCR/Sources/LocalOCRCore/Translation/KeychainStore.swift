import Foundation
import Security

/// Thread-safe macOS Keychain storage for BYOK cloud LLM API keys.
/// Keys are never stored in UserDefaults or written to application logs.
public enum KeychainStore {
    private static let service = "com.localocr.translation.apikey"
    public static let defaultAccount = "byok-openai"

    private final class MemoryCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [String: String?] = [:]

        func get(_ account: String) -> String?? {
            lock.lock()
            defer { lock.unlock() }
            return cache[account]
        }

        func set(_ value: String?, for account: String) {
            lock.lock()
            cache[account] = .some(value)
            lock.unlock()
        }
    }

    private static let memoryCache = MemoryCache()

    public static func loadAPIKey(account: String = defaultAccount) -> String? {
        if let hit = memoryCache.get(account) {
            return hit
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        let decoded: String?
        if status == errSecSuccess,
           let data = result as? Data,
           let str = String(data: data, encoding: .utf8),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            decoded = str
        } else {
            decoded = nil
        }
        memoryCache.set(decoded, for: account)
        return decoded
    }

    @discardableResult
    public static func saveAPIKey(_ apiKey: String, account: String = defaultAccount) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteAPIKey(account: account)
        }

        let data = Data(trimmed.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let status: OSStatus
        if SecItemCopyMatching(matchQuery as CFDictionary, nil) == errSecSuccess {
            status = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        } else {
            var addItem = matchQuery
            addItem[kSecValueData as String] = data
            addItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(addItem as CFDictionary, nil)
        }

        if status == errSecSuccess {
            memoryCache.set(trimmed, for: account)
            return true
        }
        return false
    }

    @discardableResult
    public static func deleteAPIKey(account: String = defaultAccount) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        memoryCache.set(nil, for: account)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
