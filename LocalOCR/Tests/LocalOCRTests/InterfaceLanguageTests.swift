import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Interface language")
@MainActor
struct InterfaceLanguageTests {
    private func scratch() -> (UserDefaults, String) {
        let name = "localocr.tests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test("macOS panels follow the chosen language; System removes only what the app wrote")
    func panels() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        func own() -> [String]? { defaults.persistentDomain(forName: name)?["AppleLanguages"] as? [String] }

        L10n.followInterfaceLanguage(.en, defaults: defaults, domain: name)
        #expect(own() == ["en"])
        L10n.followInterfaceLanguage(.zhHans, defaults: defaults, domain: name)
        #expect(own() == ["zh-Hans"])
        L10n.followInterfaceLanguage(.system, defaults: defaults, domain: name)
        #expect(own() == nil)

        defaults.set(["en-GB", "zh-Hans-CN"], forKey: "AppleLanguages")
        L10n.followInterfaceLanguage(.system, defaults: defaults, domain: name)
        #expect(own() == ["en-GB", "zh-Hans-CN"])
    }

    @Test("A settings copy that is not the app's never changes the language of messages")
    func otherCopies() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let before = L10n.currentLanguage
        AppSettings(defaults: defaults).appLanguage = .en
        #expect(L10n.currentLanguage == before)
    }
}
