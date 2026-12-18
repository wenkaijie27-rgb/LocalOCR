import Foundation
import Security

/// Shared secret between the macOS app and the local Python backend (`ocr_server.py`).
///
/// The LAN web service relays raw TCP to the backend, so the backend cannot tell
/// a request from this app apart from one sent by another device on the network
/// (both arrive from 127.0.0.1). The app proves itself by sending this token in
/// `headerName`; requests without it are limited to the routes the LAN web UI needs.
///
/// The token is persisted (mode 0600) so a backend process that outlives one app
/// launch keeps accepting the next launch, and so a backend started by hand with
/// `serve.sh` also picks it up from the same file.
public enum BackendAuth {
    public static let headerName = "X-LocalOCR-Token"
    public static let environmentKey = "LOCALOCR_BACKEND_TOKEN"

    public static var tokenFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent("LocalOCR", isDirectory: true)
            .appendingPathComponent("backend_token")
    }

    /// Loaded (or created) once per process.
    public static let token: String = loadOrCreateToken(at: tokenFileURL)

    /// Adds the token header to a request aimed at the local backend.
    public static func authorize(_ request: inout URLRequest) {
        request.setValue(token, forHTTPHeaderField: headerName)
    }

    public static func authorized(_ request: URLRequest) -> URLRequest {
        var copy = request
        authorize(&copy)
        return copy
    }

    public static func authorizedRequest(url: URL) -> URLRequest {
        authorized(URLRequest(url: url))
    }

    static func loadOrCreateToken(at fileURL: URL) -> String {
        let fm = FileManager.default
        if let data = try? Data(contentsOf: fileURL),
           let existing = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           isWellFormed(existing) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return existing
        }

        let fresh = generateToken()
        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(fresh.utf8).write(to: fileURL, options: [.atomic])
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Still usable for this launch: the backend we spawn receives it via the environment.
        }
        return fresh
    }

    static func isWellFormed(_ candidate: String) -> Bool {
        candidate.count >= 32 && candidate.allSatisfy { $0.isHexDigit }
    }

    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in bytes.indices {
                bytes[i] = UInt8.random(in: .min ... .max, using: &rng)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
