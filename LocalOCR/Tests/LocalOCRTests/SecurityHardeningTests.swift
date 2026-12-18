import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Security hardening: backend token, update checksum, Homebrew installer")
struct SecurityHardeningTests {
    @Test("BackendAuth generates 64-char hex tokens and persists them with 0600 permissions")
    func backendTokenPersistence() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localocr_token_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("backend_token")

        let first = BackendAuth.loadOrCreateToken(at: fileURL)
        #expect(first.count == 64)
        #expect(BackendAuth.isWellFormed(first))

        let second = BackendAuth.loadOrCreateToken(at: fileURL)
        #expect(first == second)

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect(perms == 0o600)

        try Data("not-a-token".utf8).write(to: fileURL)
        let regenerated = BackendAuth.loadOrCreateToken(at: fileURL)
        #expect(regenerated != "not-a-token")
        #expect(BackendAuth.isWellFormed(regenerated))
    }

    @Test("BackendAuth attaches the token header to backend requests")
    func backendHeaderAttached() {
        let req = BackendAuth.authorizedRequest(url: URL(string: "http://127.0.0.1:8765/config")!)
        #expect(req.value(forHTTPHeaderField: BackendAuth.headerName) == BackendAuth.token)
    }

    @Test("Update checksum helpers accept GitHub digests and shasum sidecars only")
    func checksumParsing() {
        let hex = String(repeating: "ab", count: 32)
        #expect(AppUpdateManager.normalizedSHA256(fromDigest: "sha256:\(hex.uppercased())") == hex)
        #expect(AppUpdateManager.normalizedSHA256(fromDigest: hex) == hex)
        #expect(AppUpdateManager.normalizedSHA256(fromDigest: "md5:\(hex)") == nil)
        #expect(AppUpdateManager.normalizedSHA256(fromDigest: "sha256:1234") == nil)
        #expect(AppUpdateManager.normalizedSHA256(fromDigest: nil) == nil)

        #expect(AppUpdateManager.parseSHA256Sidecar("\(hex)  LocalOCR-AppleSilicon-v1.5.0-arm64.zip\n") == hex)
        #expect(AppUpdateManager.parseSHA256Sidecar("garbage") == nil)
        #expect(AppUpdateManager.parseSHA256Sidecar("") == nil)
    }

    @Test("sha256Hex hashes files correctly")
    func fileHashing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_sha_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        #expect(try AppUpdateManager.sha256Hex(ofFileAt: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("Release parsing carries GitHub digest and sidecar checksum URL")
    func releaseParsingCarriesChecksums() throws {
        let hex = String(repeating: "0f", count: 32)
        let json = """
        {
          "tag_name": "v1.5.0",
          "html_url": "https://github.com/wenkaijie27-rgb/LocalOCR/releases/tag/v1.5.0",
          "assets": [
            {"name": "LocalOCR-AppleSilicon-v1.5.0-arm64.zip", "size": 100, "browser_download_url": "https://example.com/full.zip", "digest": "sha256:\(hex)"},
            {"name": "LocalOCR-AppleSilicon-v1.5.0-arm64.zip.sha256", "size": 90, "browser_download_url": "https://example.com/full.zip.sha256"},
            {"name": "LocalOCR-Lite-v1.5.0-Intel-macOS26.zip", "size": 80, "browser_download_url": "https://example.com/lite.zip"}
          ]
        }
        """
        let full = try AppUpdateManager.parseLatestRelease(data: Data(json.utf8), edition: .full)
        #expect(full.assetSHA256 == hex)
        #expect(full.checksumURL?.absoluteString == "https://example.com/full.zip.sha256")

        let lite = try AppUpdateManager.parseLatestRelease(data: Data(json.utf8), edition: .lite)
        #expect(lite.assetSHA256 == nil)
        #expect(lite.checksumURL == nil)
    }

    @Test("Homebrew installer script runs as the user, never via NONINTERACTIVE root shell")
    func homebrewScriptRunsAsUser() {
        let script = EnvironmentSetupManager.makeHomebrewInstallCommandScript()
        #expect(script.hasPrefix("#!/bin/bash"))
        #expect(!script.contains("NONINTERACTIVE"))
        #expect(!script.contains("sudo "))
        #expect(script.contains("brew install whisper-cpp ffmpeg"))
        #expect(script.contains("brew shellenv"))
    }
}
