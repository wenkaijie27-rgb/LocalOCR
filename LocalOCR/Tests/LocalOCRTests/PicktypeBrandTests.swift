import AppKit
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Picktype Phase 0 Brand, Icons & Option-A Identity")
struct PicktypeBrandTests {
    @Test("PicktypeBrand exposes Picktype display names and non-empty repo defaults")
    func brandConstants() {
        #expect(PicktypeBrand.appName == "Picktype")
        #expect(PicktypeBrand.liteAppName == "Picktype Lite")
        #expect(!PicktypeBrand.gitCommit.isEmpty)
        #expect(PicktypeBrand.gitRepoURL.contains("github.com/"))
        #expect(AppEdition.full.displayName(.zhHans).contains("Picktype"))
        #expect(AppEdition.lite.displayName(.en).contains("Picktype Lite"))
    }

    @Test("PicktypeMenuBarIcon renders a crisp monochrome template image")
    func menuBarTemplateIcon() {
        let img = PicktypeMenuBarIcon.renderTemplateImage(size: 16)
        #expect(img.isTemplate == true)
        #expect(img.size.width == 16)
        #expect(img.size.height == 16)
        #expect(img.accessibilityDescription == "Picktype")
        let tiff = img.tiffRepresentation
        #expect(tiff != nil && (tiff?.count ?? 0) > 64)
    }

    @Test("AppUpdateManager matches both Picktype and legacy LocalOCR release zip assets")
    func updateAssetMatchingBackwardsCompat() {
        let legacyAssets = [
            GitHubReleaseAssetPayload(name: "LocalOCR-AppleSilicon-v1.4.0-arm64.zip", size: 100, browser_download_url: "https://example.com/old-full.zip"),
            GitHubReleaseAssetPayload(name: "LocalOCR-Lite-v1.4.0-Intel-macOS26.zip", size: 90, browser_download_url: "https://example.com/old-lite.zip"),
        ]
        #expect(AppUpdateManager.selectAsset(from: legacyAssets, edition: .full)?.name == "LocalOCR-AppleSilicon-v1.4.0-arm64.zip")
        #expect(AppUpdateManager.selectAsset(from: legacyAssets, edition: .lite)?.name == "LocalOCR-Lite-v1.4.0-Intel-macOS26.zip")

        let picktypeAssets = [
            GitHubReleaseAssetPayload(name: "Picktype-AppleSilicon-v2.0.0-arm64.dmg", size: 120, browser_download_url: "https://example.com/new-full.dmg"),
            GitHubReleaseAssetPayload(name: "Picktype-AppleSilicon-v2.0.0-arm64.zip", size: 110, browser_download_url: "https://example.com/new-full.zip"),
            GitHubReleaseAssetPayload(name: "Picktype-Lite-v2.0.0-Intel-macOS26.dmg", size: 95, browser_download_url: "https://example.com/new-lite.dmg"),
            GitHubReleaseAssetPayload(name: "Picktype-Lite-v2.0.0-Intel-macOS26.zip", size: 85, browser_download_url: "https://example.com/new-lite.zip"),
        ]
        #expect(AppUpdateManager.selectAsset(from: picktypeAssets, edition: .full)?.name == "Picktype-AppleSilicon-v2.0.0-arm64.zip")
        #expect(AppUpdateManager.selectAsset(from: picktypeAssets, edition: .lite)?.name == "Picktype-Lite-v2.0.0-Intel-macOS26.zip")
    }

    @Test("Info.plist and Info-Lite.plist rebrand visible names to Picktype 2.1.1 while keeping Option-A Bundle IDs")
    func infoPlistIdentity() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let fullPlist = try #require(NSDictionary(contentsOf: packageRoot.appendingPathComponent("Resources/Info.plist")) as? [String: Any])
        #expect(fullPlist["CFBundleDisplayName"] as? String == "Picktype")
        #expect(fullPlist["CFBundleName"] as? String == "Picktype")
        #expect(fullPlist["CFBundleIdentifier"] as? String == "local.wenkaijie.localocr")
        #expect(fullPlist["CFBundleShortVersionString"] as? String == "2.1.1")
        #expect(fullPlist["CFBundleVersion"] as? String == "24")
        #expect((fullPlist["NSMicrophoneUsageDescription"] as? String)?.contains("Picktype") == true)

        let litePlist = try #require(NSDictionary(contentsOf: packageRoot.appendingPathComponent("Resources/Info-Lite.plist")) as? [String: Any])
        #expect(litePlist["CFBundleDisplayName"] as? String == "Picktype Lite")
        #expect(litePlist["CFBundleName"] as? String == "Picktype Lite")
        #expect(litePlist["CFBundleIdentifier"] as? String == "local.wenkaijie.localocr.lite")
        #expect(litePlist["CFBundleShortVersionString"] as? String == "2.1.1")
        #expect(litePlist["CFBundleVersion"] as? String == "24")
        #expect((litePlist["NSMicrophoneUsageDescription"] as? String)?.contains("Picktype Lite") == true)

        // Repo URL renamed to Picktype and prebuilt macOS 26 Assets.car bundled.
        #expect(PicktypeBrand.gitRepoURL == "https://github.com/wenkaijie27-rgb/Picktype")
        let assetsCar = packageRoot.appendingPathComponent("Resources/Assets.car")
        let attrs = try FileManager.default.attributesOfItem(atPath: assetsCar.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        #expect(size > 100_000)
    }

    @Test("TranslationService Google POST encoding and multi-endpoint response parsers")
    func googleTranslateHelpers() {
        let encoded = TranslationService.formURLEncode("a+b&c=d\n你好%")
        #expect(!encoded.contains("+"))
        #expect(!encoded.contains("&"))
        #expect(encoded.contains("%2B"))
        #expect(encoded.contains("%26"))
        #expect(encoded.contains("%0A"))

        let singleJSON = #"[[["你好，","Hello, ",null,null,10],["世界！","world!",null,null,10]],null,"en"]"#
        #expect(TranslationService.parseGoogleSingleResponse(Data(singleJSON.utf8)) == "你好，世界！")

        let clients5Pair = #"[[["你好+世界","en"]]]"#.replacingOccurrences(of: "[[[", with: "[[").replacingOccurrences(of: "]]]", with: "]]")
        #expect(TranslationService.parseGoogleClients5Response(Data(clients5Pair.utf8)) == "你好+世界")

        let clients5List = #"["你好"]"#
        #expect(TranslationService.parseGoogleClients5Response(Data(clients5List.utf8)) == "你好")

        let clients5Str = #""直接文本""#
        #expect(TranslationService.parseGoogleClients5Response(Data(clients5Str.utf8)) == "直接文本")
    }
}
