import AppKit
import CryptoKit
import Foundation
import Observation

public enum AppEdition: String, Codable, Sendable {
    case full
    case lite

    public func displayName(_ lang: AppLanguage) -> String {
        switch self {
        case .full: L10n.t("Picktype (Apple Silicon)", "Picktype (Apple Silicon)", lang)
        case .lite: L10n.t("Picktype Lite (Intel)", "Picktype Lite (Intel)", lang)
        }
    }
}

public struct SemanticVersion: Comparable, Equatable, Hashable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreParts = parts[0].split(separator: ".").map(String.init)
        guard !coreParts.isEmpty, coreParts.count <= 4 else { return nil }
        guard let maj = Int(coreParts[0]) else { return nil }
        let min = coreParts.count >= 2 ? Int(coreParts[1]) : 0
        let pat = coreParts.count >= 3 ? Int(coreParts[2]) : 0
        guard let min, let pat, maj >= 0, min >= 0, pat >= 0 else { return nil }
        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = parts.count > 1 ? String(parts[1]) : ""
    }

    public init(major: Int, minor: Int, patch: Int, prerelease: String = "") {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public var formatted: String {
        prerelease.isEmpty ? "\(major).\(minor).\(patch)" : "\(major).\(minor).\(patch)-\(prerelease)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty && !rhs.prerelease.isEmpty { return false }
        if !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return true }
        return lhs.prerelease.localizedStandardCompare(rhs.prerelease) == .orderedAscending
    }
}

public struct GitHubReleaseAssetPayload: Decodable, Sendable, Equatable {
    public let name: String
    public let size: Int64
    public let browser_download_url: String
    /// GitHub-computed checksum, e.g. "sha256:ab12…" (absent on old uploads / older API responses).
    public var digest: String? = nil
}

public struct GitHubLatestReleasePayload: Decodable, Sendable {
    public let tag_name: String
    public let name: String?
    public let body: String?
    public let html_url: String
    public let published_at: String?
    public let prerelease: Bool?
    public let assets: [GitHubReleaseAssetPayload]
}

public struct AppReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let version: SemanticVersion
    public let releaseNotes: String
    public let publishedAt: String
    public let htmlURL: URL
    public let assetName: String?
    public let assetDownloadURL: URL?
    public let assetSizeBytes: Int64
    /// Expected lowercase hex SHA-256 of the asset, when GitHub reports it.
    public var assetSHA256: String? = nil
    /// Location of a "<asset>.sha256" sidecar file, used when no digest is reported.
    public var checksumURL: URL? = nil

    public var formattedSize: String {
        guard assetSizeBytes > 0 else { return "" }
        let mb = Double(assetSizeBytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }
}

public enum AppUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(AppReleaseInfo)
    case downloading(AppReleaseInfo, progress: Double)
    case preparingSignature(AppReleaseInfo)
    case readyToRestart(AppReleaseInfo, stagedAppPath: String)
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .preparingSignature:
            return true
        case .idle, .upToDate, .available, .readyToRestart, .failed:
            return false
        }
    }

    public var hasActionableUpdate: Bool {
        switch self {
        case .available, .downloading, .preparingSignature, .readyToRestart:
            return true
        default:
            return false
        }
    }

    /// One line for the status bar menu and popover; nil when there is nothing new.
    public func hint(_ lang: AppLanguage) -> String? {
        switch self {
        case .available(let r): L10n.t("有新版本 \(r.version.formatted)", "Version \(r.version.formatted) is available", lang)
        case .downloading(let r, let p): L10n.t("正在下载新版本 \(r.version.formatted)（\(Int(p * 100))%）", "Downloading version \(r.version.formatted) (\(Int(p * 100))%)", lang)
        case .preparingSignature(let r): L10n.t("正在准备新版本 \(r.version.formatted)", "Preparing version \(r.version.formatted)", lang)
        case .readyToRestart(let r, _): L10n.t("新版本 \(r.version.formatted) 已下载，重启后生效", "Version \(r.version.formatted) is ready; restart to use it", lang)
        case .idle, .checking, .upToDate, .failed: nil
        }
    }
}

@MainActor
@Observable
public final class AppUpdateManager {
    nonisolated public static let releasesLatestAPI = URL(string: "https://api.github.com/repos/wenkaijie27-rgb/LocalOCR/releases/latest")!
    nonisolated public static let releasesWebURL = URL(string: "https://github.com/wenkaijie27-rgb/LocalOCR/releases")!

    /// 帮助 › 使用说明
    nonisolated public static let readmeURL = URL(string: "https://github.com/wenkaijie27-rgb/LocalOCR#readme")!

    public let edition: AppEdition
    public private(set) var state: AppUpdateState = .idle {
        didSet {
            if case .failed(let msg) = state {
                DiagnosticSessionStore.shared.record(level: .error, domain: .uiUpdatesAndLAN, source: "AppUpdateManager", message: msg)
            }
        }
    }
    public private(set) var lastCheckedDate: Date? = nil
    public private(set) var currentVersion: SemanticVersion

    /// Asks before the app is replaced and restarted (recording, running jobs, unsaved edits).
    @ObservationIgnored public var quitGuard: QuitGuard?

    private var activeTask: Task<Void, Never>?
    private var stagingRootDir: URL?

    public init(edition: AppEdition) {
        self.edition = edition
        let rawVer = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0"
        self.currentVersion = SemanticVersion(parsing: rawVer) ?? SemanticVersion(major: 1, minor: 4, patch: 0)
    }

    public var currentVersionBadge: String {
        "v\(currentVersion.formatted)"
    }

    public var canSelfReplaceCurrentBundle: Bool {
        let bundlePath = Bundle.main.bundlePath
        return bundlePath.hasSuffix(".app")
            && !bundlePath.contains("/AppTranslocation/")
            && !bundlePath.hasPrefix("/Volumes/")
    }

    public func checkIfDue(settings: AppSettings) {
        guard settings.autoCheckAppUpdates else { return }
        let now = Date().timeIntervalSince1970
        let interval: TimeInterval = 12 * 3600
        if now - settings.lastAppUpdateCheckTime < interval {
            return
        }
        checkForUpdates(settings: settings, userInitiated: false)
    }

    public func checkForUpdates(settings: AppSettings, userInitiated: Bool) {
        if case .downloading = state { return }
        if case .preparingSignature = state { return }
        if case .readyToRestart = state, !userInitiated { return }

        activeTask?.cancel()
        state = .checking
        let edition = self.edition
        let current = self.currentVersion

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let release = try await Self.fetchLatestRelease(edition: edition)
                try Task.checkCancellation()
                settings.lastAppUpdateCheckTime = Date().timeIntervalSince1970
                self.lastCheckedDate = Date()

                if release.version > current {
                    if !userInitiated && settings.skippedAppUpdateVersion == release.tagName {
                        self.state = .upToDate(currentVersion: current.formatted)
                        return
                    }
                    self.state = .available(release)
                    if settings.autoDownloadAppUpdates, release.assetDownloadURL != nil, self.canSelfReplaceCurrentBundle {
                        self.downloadAndPrepareUpdate(release: release, settings: settings)
                    }
                } else {
                    self.state = .upToDate(currentVersion: current.formatted)
                }
            } catch is CancellationError {
                return
            } catch {
                if userInitiated {
                    self.state = .failed(error.localizedDescription)
                } else {
                    self.state = .idle
                }
            }
        }
    }

    public func downloadAndPrepareUpdate(release: AppReleaseInfo, settings: AppSettings) {
        guard let downloadURL = release.assetDownloadURL else {
            state = .failed(L10n.t("最新 Release 中未找到适配当前架构的 .zip 升级包。", "No compatible .zip asset found in the latest release.", settings.appLanguage))
            return
        }
        if !canSelfReplaceCurrentBundle {
            NSWorkspace.shared.open(release.htmlURL)
            state = .failed(L10n.t("当前以开发模式或只读映像运行，已为您打开 Releases 下载页；拖到「应用程序」文件夹后就能直接升级。", "Running outside writable .app bundle (SwiftPM / DMG / AppTranslocation). Opened GitHub Releases page instead.", settings.appLanguage))
            return
        }

        activeTask?.cancel()
        state = .downloading(release, progress: 0.02)
        let expectedBundleID = Bundle.main.bundleIdentifier ?? (edition == .lite ? "local.wenkaijie.localocr.lite" : "local.wenkaijie.localocr")

        activeTask = Task { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let stageDir = fm.temporaryDirectory.appendingPathComponent("localocr_update_\(UUID().uuidString)", isDirectory: true)
            self.stagingRootDir = stageDir

            do {
                try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
                let zipURL = stageDir.appendingPathComponent(release.assetName ?? "update.zip")
                let extractDir = stageDir.appendingPathComponent("extracted", isDirectory: true)
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

                try await Self.downloadArchive(from: downloadURL, to: zipURL) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self else { return }
                        if case .downloading = self.state {
                            self.state = .downloading(release, progress: fraction)
                        }
                    }
                }
                try Task.checkCancellation()

                // Integrity gate: the staged app is about to lose its quarantine flag and be
                // re-signed with the locally trusted certificate, so never accept bytes we
                // cannot match against the checksum published with the release.
                guard let expectedSHA = await Self.resolveExpectedSHA256(for: release) else {
                    throw NSError(domain: "AppUpdate", code: 6, userInfo: [
                        NSLocalizedDescriptionKey: L10n.t("未能获取升级包的 SHA-256 校验值，为安全起见已停止自动安装。请前往 Releases 页面手动下载。", "Could not obtain the update's SHA-256 checksum, so the automatic install was stopped for safety. Please download it manually from the Releases page.", settings.appLanguage),
                    ])
                }
                let actualSHA = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256Hex(ofFileAt: zipURL)
                }.value
                guard actualSHA == expectedSHA else {
                    throw NSError(domain: "AppUpdate", code: 7, userInfo: [
                        NSLocalizedDescriptionKey: L10n.t("升级包 SHA-256 校验不一致，文件可能已损坏或被篡改，已拒绝安装。", "Update archive failed SHA-256 verification (corrupted or tampered); install refused.", settings.appLanguage),
                    ])
                }

                self.state = .preparingSignature(release)

                // Unpack using ditto (preserves macOS resource forks & symlinks)
                let unzipExit = try await Self.runTool(
                    executable: "/usr/bin/ditto",
                    arguments: ["-x", "-k", zipURL.path, extractDir.path]
                )
                guard unzipExit.code == 0 else {
                    throw NSError(domain: "AppUpdate", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: L10n.t("解压升级包失败：\(unzipExit.output)", "Failed to unpack update archive: \(unzipExit.output)", settings.appLanguage),
                    ])
                }

                guard let stagedAppURL = Self.locateAppBundle(in: extractDir) else {
                    throw NSError(domain: "AppUpdate", code: 3, userInfo: [
                        NSLocalizedDescriptionKey: L10n.t("升级包内未找到 .app 应用包。", "No .app bundle found inside update archive.", settings.appLanguage),
                    ])
                }

                if let newBundleID = Bundle(url: stagedAppURL)?.bundleIdentifier,
                   newBundleID != expectedBundleID {
                    throw NSError(domain: "AppUpdate", code: 4, userInfo: [
                        NSLocalizedDescriptionKey: L10n.now("Bundle ID 不匹配 (\(newBundleID) ≠ \(expectedBundleID))，已拒绝安装以防覆盖错误应用。", "Not installed: the download is a different app (\(newBundleID) ≠ \(expectedBundleID))."),
                    ])
                }

                let stagedVersionRaw = Bundle(url: stagedAppURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                guard let stagedVersionRaw,
                      let stagedVersion = SemanticVersion(parsing: stagedVersionRaw),
                      stagedVersion == release.version else {
                    throw NSError(domain: "AppUpdate", code: 8, userInfo: [
                        NSLocalizedDescriptionKey: L10n.t("升级包内应用版本 (\(stagedVersionRaw ?? "?")) 与发布版本 \(release.tagName) 不一致，已拒绝安装。", "Bundled app version (\(stagedVersionRaw ?? "?")) does not match release \(release.tagName); install refused.", settings.appLanguage),
                    ])
                }

                // Strip quarantine so Gatekeeper never prompts on launch
                _ = try? await Self.runTool(executable: "/usr/bin/xattr", arguments: ["-cr", stagedAppURL.path])

                // Re-sign staged app with local persistent developer identity so TCC permissions persist seamlessly
                let keychainPath = fm.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Keychains/login.keychain-db")
                    .path
                let ensureScript = EnvironmentSetupManager.makeEnsureSigningIdentityScript(keychainPath: keychainPath)
                let ensureRes = try await Self.runTool(executable: "/bin/bash", arguments: ["-c", ensureScript])
                if ensureRes.code == 0,
                   let identityHash = EnvironmentSetupManager.extractIdentityHash(from: ensureRes.output) {
                    let signScript = EnvironmentSetupManager.makeSignAppBundleScript(
                        appBundlePath: stagedAppURL.path,
                        identityHash: identityHash,
                        keychainPath: keychainPath
                    )
                    let signRes = try await Self.runTool(executable: "/bin/bash", arguments: ["-c", signScript])
                    if signRes.code != 0 {
                        throw NSError(domain: "AppUpdate", code: 5, userInfo: [
                            NSLocalizedDescriptionKey: L10n.t("新版应用本地持久重签失败，权限可能无法自动继承：\(signRes.output)", "Failed to re-sign staged update with persistent certificate: \(signRes.output)", settings.appLanguage),
                        ])
                    }
                }

                self.state = .readyToRestart(release, stagedAppPath: stagedAppURL.path)
            } catch is CancellationError {
                try? fm.removeItem(at: stageDir)
                self.state = .available(release)
            } catch {
                try? fm.removeItem(at: stageDir)
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    /// Confirms first; the script that replaces the app only starts once nothing would be lost.
    public func installAndRelaunch(settings: AppSettings) {
        guard case .readyToRestart = state else { return }
        let lang = settings.appLanguage
        guard let quitGuard else {
            performInstallAndRelaunch(lang: lang)
            return
        }
        let start = quitGuard.begin(.update) { [weak self] ok in
            if ok { self?.performInstallAndRelaunch(lang: lang) }
        }
        if start == .proceed { performInstallAndRelaunch(lang: lang) }
    }

    private func performInstallAndRelaunch(lang: AppLanguage) {
        guard case .readyToRestart(let release, let stagedAppPath) = state else { return }
        guard canSelfReplaceCurrentBundle else {
            state = .failed(L10n.t("App 现在的位置不能直接升级，请从 Releases 页面下载。", "The app cannot be replaced where it is now. Download it from the Releases page.", lang))
            return
        }

        let targetAppPath = Bundle.main.bundlePath
        let targetParent = (targetAppPath as NSString).deletingLastPathComponent
        let fm = FileManager.default
        let pid = ProcessInfo.processInfo.processIdentifier
        let stageDir = URL(fileURLWithPath: stagedAppPath).deletingLastPathComponent().deletingLastPathComponent().path
        let helperScriptURL = fm.temporaryDirectory.appendingPathComponent("localocr_apply_update_\(UUID().uuidString).sh")
        let needsAdmin = !fm.isWritableFile(atPath: targetParent) || !fm.isWritableFile(atPath: targetAppPath)

        let script = Self.makeAtomicSwapAndRelaunchScript(
            oldPID: pid,
            stagedAppPath: stagedAppPath,
            targetAppPath: targetAppPath,
            stagingDirPath: stageDir,
            needsAdmin: needsAdmin
        )

        do {
            try script.write(to: helperScriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScriptURL.path)

            if needsAdmin {
                // Trigger admin prompt while app is still interactive; script pauses for PID exit right after copy or swaps directly.
                let prepScript = Self.makeImmediateAdminSwapPreparation(
                    stagedAppPath: stagedAppPath,
                    targetAppPath: targetAppPath
                )
                let escaped = prepScript
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", appleScript]
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else {
                    state = .failed(L10n.t("没有管理员权限，无法替换 \(release.assetName ?? "App")。", "Administrator permission is needed to replace \(release.assetName ?? "the app").", lang))
                    return
                }
            }

            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/bash")
            launcher.arguments = [helperScriptURL.path]
            launcher.standardOutput = FileHandle.nullDevice
            launcher.standardError = FileHandle.nullDevice
            try launcher.run()

            quitGuard?.markConfirmed()
            NSApp.terminate(nil)
        } catch {
            state = .failed(L10n.t("没能开始升级：\(error.localizedDescription)", "Could not start the update: \(error.localizedDescription)", lang))
        }
    }

    public func skipVersion(_ tagName: String, settings: AppSettings) {
        settings.skippedAppUpdateVersion = tagName
        state = .upToDate(currentVersion: currentVersion.formatted)
    }

    public func cancelUpdate() {
        activeTask?.cancel()
        activeTask = nil
        if let dir = stagingRootDir {
            try? FileManager.default.removeItem(at: dir)
            stagingRootDir = nil
        }
        state = .idle
    }

    // MARK: - Helpers (Pure & Testable)

    public nonisolated static func selectAsset(
        from assets: [GitHubReleaseAssetPayload],
        edition: AppEdition
    ) -> GitHubReleaseAssetPayload? {
        let zipAssets = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        switch edition {
        case .full:
            if let preferred = zipAssets.first(where: {
                let low = $0.name.lowercased()
                return !low.contains("lite") && (low.contains("applesilicon") || low.contains("arm64"))
            }) {
                return preferred
            }
            return zipAssets.first { !$0.name.lowercased().contains("lite") }
        case .lite:
            return zipAssets.first { $0.name.lowercased().contains("lite") }
        }
    }

    public nonisolated static func parseLatestRelease(data: Data, edition: AppEdition) throws -> AppReleaseInfo {
        let payload = try JSONDecoder().decode(GitHubLatestReleasePayload.self, from: data)
        guard let version = SemanticVersion(parsing: payload.tag_name) else {
            throw NSError(domain: "AppUpdate", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("无法解析最新版本号: \(payload.tag_name)", "Cannot read the latest version number: \(payload.tag_name)"),
            ])
        }
        let asset = selectAsset(from: payload.assets, edition: edition)
        let htmlURL = URL(string: payload.html_url) ?? releasesWebURL
        let dlURL = asset.flatMap { URL(string: $0.browser_download_url) }
        let sidecar = asset.flatMap { chosen in
            payload.assets.first { $0.name.lowercased() == chosen.name.lowercased() + ".sha256" }
        }
        return AppReleaseInfo(
            tagName: payload.tag_name,
            version: version,
            releaseNotes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            publishedAt: payload.published_at ?? "",
            htmlURL: htmlURL,
            assetName: asset?.name,
            assetDownloadURL: dlURL,
            assetSizeBytes: asset?.size ?? 0,
            assetSHA256: asset.flatMap { normalizedSHA256(fromDigest: $0.digest) },
            checksumURL: sidecar.flatMap { URL(string: $0.browser_download_url) }
        )
    }

    nonisolated public static let releasesLatestWebURL = URL(string: "https://github.com/wenkaijie27-rgb/LocalOCR/releases/latest")!
    nonisolated public static let releaseDownloadPrefix = "https://github.com/wenkaijie27-rgb/LocalOCR/releases/download"

    nonisolated public static func extractTagFromRedirectURL(_ url: URL) -> String? {
        let components = url.pathComponents
        if let tagIdx = components.firstIndex(of: "tag"),
           tagIdx + 1 < components.count {
            let candidate = components[tagIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty && SemanticVersion(parsing: candidate) != nil {
                return candidate
            }
        }
        return nil
    }

    nonisolated public static func expectedAssetName(tag: String, edition: AppEdition) -> String {
        switch edition {
        case .full: "Picktype-AppleSilicon-\(tag)-arm64.zip"
        case .lite: "Picktype-Lite-\(tag)-Intel-macOS26.zip"
        }
    }

    private nonisolated static func fetchLatestRelease(edition: AppEdition) async throws -> AppReleaseInfo {
        var req = URLRequest(url: releasesLatestAPI, timeoutInterval: 12)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Picktype-Updater", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    return try parseLatestRelease(data: data, edition: edition)
                }
                if let fallback = try? await fetchLatestReleaseViaWebRedirect(edition: edition) {
                    return fallback
                }
                if http.statusCode == 403 || http.statusCode == 429 {
                    throw NSError(domain: "AppUpdate", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: L10n.now("GitHub API 请求受限 (\(http.statusCode))，请稍后重试或点击右侧 Releases 网页查看", "GitHub is limiting requests (\(http.statusCode)). Try later, or open the Releases page"),
                    ])
                }
                throw NSError(domain: "AppUpdate", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: L10n.now("GitHub API 返回状态码 \(http.statusCode)，请点击右侧 Releases 网页确认", "GitHub returned status \(http.statusCode). Check the Releases page"),
                ])
            }
            return try parseLatestRelease(data: data, edition: edition)
        } catch let apiErr {
            if let fallback = try? await fetchLatestReleaseViaWebRedirect(edition: edition) {
                return fallback
            }
            throw apiErr
        }
    }

    private nonisolated static func fetchLatestReleaseViaWebRedirect(edition: AppEdition) async throws -> AppReleaseInfo {
        var headReq = URLRequest(url: releasesLatestWebURL, timeoutInterval: 12)
        headReq.httpMethod = "HEAD"
        headReq.setValue("Mozilla/5.0 Picktype-Updater", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: headReq)
        guard let finalURL = response.url,
              let tag = extractTagFromRedirectURL(finalURL),
              let version = SemanticVersion(parsing: tag) else {
            throw NSError(domain: "AppUpdate", code: 502, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("未能从 GitHub Releases 页面解析最新版本号", "The latest version could not be read from the GitHub Releases page"),
            ])
        }

        let assetName = expectedAssetName(tag: tag, edition: edition)
        let assetURLString = "\(releaseDownloadPrefix)/\(tag)/\(assetName)"
        var resolvedAssetURL: URL? = nil
        var resolvedSize: Int64 = 0

        if let candidateURL = URL(string: assetURLString) {
            var assetHead = URLRequest(url: candidateURL, timeoutInterval: 10)
            assetHead.httpMethod = "HEAD"
            assetHead.setValue("Mozilla/5.0 Picktype-Updater", forHTTPHeaderField: "User-Agent")
            if let (_, assetResp) = try? await URLSession.shared.data(for: assetHead),
               let http = assetResp as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                resolvedAssetURL = candidateURL
                resolvedSize = max(0, http.expectedContentLength)
            }
        }

        return AppReleaseInfo(
            tagName: tag,
            version: version,
            releaseNotes: "",
            publishedAt: "",
            htmlURL: finalURL,
            assetName: resolvedAssetURL != nil ? assetName : nil,
            assetDownloadURL: resolvedAssetURL,
            assetSizeBytes: resolvedSize,
            assetSHA256: nil,
            checksumURL: resolvedAssetURL.flatMap { URL(string: $0.absoluteString + ".sha256") }
        )
    }

    /// Accepts GitHub's "sha256:<hex>" digest format (or bare hex) and returns lowercase hex.
    public nonisolated static func normalizedSHA256(fromDigest digest: String?) -> String? {
        guard var raw = digest?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("sha256:") {
            raw.removeFirst("sha256:".count)
        } else if raw.contains(":") {
            return nil
        }
        return isSHA256Hex(raw) ? raw : nil
    }

    /// Parses `shasum -a 256` output ("<hex>  <file>") or a bare hex digest.
    public nonisolated static func parseSHA256Sidecar(_ text: String) -> String? {
        guard let first = text
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .first else { return nil }
        let candidate = String(first).lowercased()
        return isSHA256Hex(candidate) ? candidate : nil
    }

    nonisolated static func isSHA256Hex(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    public nonisolated static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func resolveExpectedSHA256(for release: AppReleaseInfo) async -> String? {
        if let known = release.assetSHA256 {
            return known
        }
        guard let sidecarURL = release.checksumURL else { return nil }
        var req = URLRequest(url: sidecarURL, timeoutInterval: 15)
        req.setValue("Picktype-Updater", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return parseSHA256Sidecar(text)
    }

    private nonisolated static func locateAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        if let direct = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return direct
        }
        for item in items {
            if let sub = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil),
               let nested = sub.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return nested
            }
        }
        return nil
    }

    private nonisolated static func makeImmediateAdminSwapPreparation(
        stagedAppPath: String,
        targetAppPath: String
    ) -> String {
        let escStaged = stagedAppPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        let escTarget = targetAppPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        return """
        set -euo pipefail
        BACKUP='\(escTarget).localocr_old'
        rm -rf "$BACKUP"
        if [ -e '\(escTarget)' ]; then
          mv '\(escTarget)' "$BACKUP"
        fi
        if /usr/bin/ditto '\(escStaged)' '\(escTarget)'; then
          /usr/bin/xattr -cr '\(escTarget)' 2>/dev/null || true
          rm -rf "$BACKUP"
        else
          rm -rf '\(escTarget)'
          [ -e "$BACKUP" ] && mv "$BACKUP" '\(escTarget)'
          exit 1
        fi
        """
    }

    private nonisolated static func makeAtomicSwapAndRelaunchScript(
        oldPID: Int32,
        stagedAppPath: String,
        targetAppPath: String,
        stagingDirPath: String,
        needsAdmin: Bool
    ) -> String {
        let escStaged = stagedAppPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        let escTarget = targetAppPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        let escStageDir = stagingDirPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        let swapBlock: String
        if needsAdmin {
            swapBlock = "# Admin swap already completed prior to process termination"
        } else {
            swapBlock = """
            BACKUP='\(escTarget).localocr_old'
            rm -rf "$BACKUP"
            if [ -e '\(escTarget)' ]; then
              mv '\(escTarget)' "$BACKUP"
            fi
            if mv '\(escStaged)' '\(escTarget)'; then
              /usr/bin/xattr -cr '\(escTarget)' 2>/dev/null || true
              rm -rf "$BACKUP"
            else
              [ -e "$BACKUP" ] && mv "$BACKUP" '\(escTarget)'
              open -n '\(escTarget)' || true
              exit 1
            fi
            """
        }

        return """
        #!/usr/bin/env bash
        set -u
        for _ in $(seq 1 600); do
          if ! kill -0 \(oldPID) 2>/dev/null; then
            break
          fi
          sleep 0.1
        done
        # Never replace the app while it is still running (the quit was cancelled or is stuck).
        if kill -0 \(oldPID) 2>/dev/null; then
          rm -f "$0"
          exit 0
        fi
        \(swapBlock)
        rm -rf '\(escStageDir)' "$0" 2>/dev/null || true
        open -n '\(escTarget)'
        """
    }

    private nonisolated static func downloadArchive(
        from remoteURL: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        final class Delegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
            var continuation: CheckedContinuation<URL, Error>?
            let onFraction: @Sendable (Double) -> Void
            init(onFraction: @escaping @Sendable (Double) -> Void) {
                self.onFraction = onFraction
            }
            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
                if totalBytesExpectedToWrite > 0 {
                    onFraction(min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
                }
            }
            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
                let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent("dl_upd_\(UUID().uuidString).zip")
                do {
                    try FileManager.default.copyItem(at: location, to: copyURL)
                    continuation?.resume(returning: copyURL)
                    continuation = nil
                } catch {
                    continuation?.resume(throwing: error)
                    continuation = nil
                }
            }
            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if let error {
                    continuation?.resume(throwing: error)
                    continuation = nil
                }
            }
        }

        let box = Delegate(onFraction: onProgress)
        let session = URLSession(configuration: .default, delegate: box, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let tempLocation: URL = try await withCheckedThrowingContinuation { cont in
            box.continuation = cont
            let req = URLRequest(url: remoteURL, timeoutInterval: 60)
            session.downloadTask(with: req).resume()
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempLocation, to: destinationURL)
    }

    private nonisolated static func runTool(
        executable: String,
        arguments: [String]
    ) async throws -> (code: Int32, output: String) {
        try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (proc.terminationStatus, out)
        }.value
    }
}
