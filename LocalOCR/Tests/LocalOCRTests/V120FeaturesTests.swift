import AppKit
import Carbon
import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v1.2.0 UX, Signing, HotKey, Popover & Model Catalog Tests")
struct V120FeaturesTests {
    @Test("HotKeyBinding converts presets, validates modifier combos, allows F-keys, and formats labels")
    func hotKeyBindingValidationAndFormatting() {
        let cmdShift2 = HotKeyBinding.from(preset: .cmdShift2)
        #expect(cmdShift2.displayLabel == "⌘2".replacingOccurrences(of: "⌘", with: "⇧⌘"))

        let custom = HotKeyBinding.from(keyCode: UInt16(kVK_ANSI_A), modifierFlags: [.command, .option])
        #expect(custom != nil)
        #expect(custom?.displayLabel == "⌥⌘A")

        // Reject bare printable keys without primary modifier
        #expect(HotKeyBinding.from(keyCode: UInt16(kVK_ANSI_A), modifierFlags: []) == nil)
        #expect(HotKeyBinding.from(keyCode: UInt16(kVK_ANSI_A), modifierFlags: [.shift]) == nil)

        // Reject modifier-only keyCodes
        #expect(HotKeyBinding.from(keyCode: 55, modifierFlags: [.command]) == nil)

        // Allow F5 without modifiers
        let f5 = HotKeyBinding.from(keyCode: UInt16(kVK_F5), modifierFlags: [])
        #expect(f5 != nil)
        #expect(f5?.displayLabel == "F5")
    }

    @Test("AppSettings persists customHotKey, popoverWidgets, litePopoverWidgets, and custom popover dimensions")
    @MainActor
    func persistsCustomHotKeyAndPopoverLayout() {
        let suite = "localocr.v120.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.customHotKey == nil)
        #expect(settings.activeHotKeyLabel == "⌘⇧2")
        #expect(settings.popoverWidgets == PopoverLayoutPreset.fullStudio.widgets)
        #expect(settings.litePopoverWidgets == PopoverWidgetID.liteDefaultWidgets)

        let binding = HotKeyBinding.from(keyCode: UInt16(kVK_ANSI_K), modifierFlags: [.control, .command])!
        settings.customHotKey = binding
        settings.popoverWidgets = [.captureHero, .translationControls, .latestResult]
        settings.litePopoverWidgets = [.captureHero, .latestResult]
        settings.popoverCustomWidth = 315
        settings.popoverCustomHeight = 520
        settings.litePopoverCustomWidth = 340
        settings.litePopoverCustomHeight = 460

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.customHotKey == binding)
        #expect(reloaded.activeHotKeyLabel == "⌃⌘K")
        #expect(reloaded.popoverWidgets == [.captureHero, .translationControls, .latestResult])
        #expect(reloaded.litePopoverWidgets == [.captureHero, .latestResult])
        #expect(reloaded.popoverCustomWidth == 315)
        #expect(reloaded.popoverCustomHeight == 520)
        #expect(reloaded.litePopoverCustomWidth == 340)
        #expect(reloaded.litePopoverCustomHeight == 460)
    }

    @Test("ModelCatalog covers all tiers and gates & sorts properly by Mac memory (16GB vs 128GB)")
    func modelCatalogHardwareGatingAndSorting() {
        let mac16 = HardwareProfile.parse(brandString: "Apple M2", architecture: "arm64", memoryGB: 16, performanceCores: 4, efficiencyCores: 4)
        let mac128 = HardwareProfile.parse(brandString: "Apple M5 Max", architecture: "arm64", memoryGB: 128, performanceCores: 12, efficiencyCores: 4)

        let ocr16 = ModelCatalog.sortedItems(for: .fineOCR, hardware: mac16)
        #expect(ocr16.count >= 12)
        // 32B / 72B OCR models must be blocked on 16GB and placed after installable items
        if let vlm72 = ocr16.first(where: { $0.id == "mlx-community/Qwen2.5-VL-72B-Instruct-4bit" }) {
            let compat = ModelCatalog.compatibility(for: vlm72, hardware: mac16)
            #expect(!compat.isInstallable)
            #expect(compat.localizedReason(.zhHans)?.contains("64 GB") == true)
        } else {
            Issue.record("Missing 72B VLM in catalog")
        }

        // First item on 16GB should be recommended & installable
        #expect(ModelCatalog.compatibility(for: ocr16[0], hardware: mac16) == .recommended)
        // Last item on 16GB should be insufficient memory
        #expect(!ModelCatalog.compatibility(for: ocr16.last!, hardware: mac16).isInstallable)

        // On 128GB M5 Max, 72B models are installable AND recommended!
        let mt128 = ModelCatalog.sortedItems(for: .translateLocal, hardware: mac128)
        #expect(mt128.count >= 15)
        #expect(mt128.allSatisfy { ModelCatalog.compatibility(for: $0, hardware: mac128).isInstallable })
        if let mt72 = mt128.first(where: { $0.id == "mlx-community/Qwen2.5-72B-Instruct-4bit" }) {
            #expect(ModelCatalog.compatibility(for: mt72, hardware: mac128) == .recommended)
        } else {
            Issue.record("Missing 72B MT in catalog")
        }

        // Whisper catalog covers full range of models
        #expect(ModelCatalog.whisperItems.count >= 10)
    }

    @Test("EnvironmentSetupManager signing scripts pass bash -n and guard keychain lookups against pipefail")
    func persistentSigningScriptsValidBash() throws {
        let ensureScript = EnvironmentSetupManager.makeEnsureSigningIdentityScript(keychainPath: "/tmp/test keychain/login.keychain-db")
        let signScript = EnvironmentSetupManager.makeSignAppBundleScript(
            appBundlePath: "/Applications/LocalOCR Lite.app",
            identityHash: "347A106759EA38474D14CCC912092C1ED46B9279",
            keychainPath: "/tmp/test keychain/login.keychain-db"
        )

        #expect(ensureScript.contains("|| true"))
        #expect(ensureScript.contains("/usr/bin/openssl"))
        #expect(ensureScript.contains("IDENTITY_HASH="))
        #expect(signScript.contains("--keychain \"$KEYCHAIN\""))

        #expect(EnvironmentSetupManager.extractIdentityHash(from: "some output\nIDENTITY_HASH=347a106759ea38474d14ccc912092c1ed46b9279\n") == "347A106759EA38474D14CCC912092C1ED46B9279")

        for script in [ensureScript, signScript] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = ["-n", "-c", script]
            try proc.run()
            proc.waitUntilExit()
            #expect(proc.terminationStatus == 0)
        }
    }

    @Test("LocalModelScanner classifies Qwen3-VL as VLM and Qwen3-32B as translation")
    func localModelScannerDistinguishesVLMsFromLLMs() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("localocr_scan_v120_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let vlmSnap = tmpRoot.appendingPathComponent("models/hub/models--mlx-community--Qwen3-VL-32B-Instruct-4bit/snapshots/abc", isDirectory: true)
        let mtSnap = tmpRoot.appendingPathComponent("models/hub/models--mlx-community--Qwen3-32B-4bit/snapshots/def", isDirectory: true)
        try FileManager.default.createDirectory(at: vlmSnap, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mtSnap, withIntermediateDirectories: true)

        try "{\"model_type\":\"qwen3_vl\"}".write(to: vlmSnap.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data([0]).write(to: vlmSnap.appendingPathComponent("model.safetensors"))
        try "{\"model_type\":\"qwen3\"}".write(to: mtSnap.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try Data([0]).write(to: mtSnap.appendingPathComponent("model.safetensors"))

        let scanned = LocalModelScanner.scan(ocrBasePath: tmpRoot.path)
        #expect(scanned.models(for: .fineOCR).contains(where: { $0.id == "mlx-community/Qwen3-VL-32B-Instruct-4bit" }))
        #expect(scanned.models(for: .translateLocal).contains(where: { $0.id == "mlx-community/Qwen3-32B-4bit" }))
    }

    @Test("ModelCatalog includes Hy-MT2, merges unlisted installed/upgrade models, and applies multi-dimensional filters")
    func catalogIncludesHyMT2MergesInstalledAndFilters() throws {
        let mac16 = HardwareProfile.parse(brandString: "Apple M2", architecture: "arm64", memoryGB: 16, performanceCores: 4, efficiencyCores: 4)
        let tmpRoot = URL(fileURLWithPath: "/tmp/localocr_cat_\(UUID().uuidString)", isDirectory: true)
        let discovered = InstalledModels(
            modelsDirectory: tmpRoot.appendingPathComponent("models"),
            customDirectory: tmpRoot.appendingPathComponent("models/custom"),
            models: [
                DiscoveredModel(
                    id: "mlx-community/Custom-MT-3B-4bit",
                    displayName: "Custom-MT-3B-4bit",
                    role: .translateLocal,
                    location: .hfCache,
                    path: tmpRoot.appendingPathComponent("models/hub/models--mlx-community--Custom-MT-3B-4bit/snapshots/s1").path,
                    sizeMB: 1850
                ),
            ]
        )
        let upgrade = ModelUpgradeSuggestion(
            installedID: "mlx-community/HY-MT1.5-1.8B-4bit",
            installedDisplayName: "HY-MT1.5-1.8B-4bit",
            candidateID: "mlx-community/Hy-MT3-1.8B-4bit",
            candidateDisplayName: "Hy-MT3-1.8B-4bit",
            family: "hy-mt",
            paramSize: "1.8b",
            installedVersion: "1.5",
            candidateVersion: "3",
            role: .translateLocal
        )

        let merged = ModelCatalog.mergedAndSortedItems(
            for: .translateLocal,
            hardware: mac16,
            installedModels: discovered,
            liveItems: [],
            upgrades: [upgrade],
            criteria: ModelFilterCriteria()
        )
        #expect(merged.contains(where: { $0.id == "mlx-community/Hy-MT2-1.8B-4bit" }))
        #expect(merged.contains(where: { $0.id == "mlx-community/Custom-MT-3B-4bit" }))
        #expect(merged.contains(where: { $0.id == "mlx-community/Hy-MT3-1.8B-4bit" }))

        // Vendor + compact parameter filter for Tencent Hy-MT compact models
        let tencentCompact = ModelCatalog.mergedAndSortedItems(
            for: .translateLocal,
            hardware: mac16,
            installedModels: discovered,
            liveItems: [],
            upgrades: [upgrade],
            criteria: ModelFilterCriteria(vendor: .tencentHYMT, paramBucket: .compact)
        )
        #expect(!tencentCompact.isEmpty)
        #expect(tencentCompact.allSatisfy { $0.vendor == .tencentHYMT && ($0.paramBillions ?? 0) <= 4.5 })

        // Source = installed filter
        let installedOnly = ModelCatalog.mergedAndSortedItems(
            for: .translateLocal,
            hardware: mac16,
            installedModels: discovered,
            liveItems: [],
            upgrades: [upgrade],
            criteria: ModelFilterCriteria(source: .installed)
        )
        #expect(installedOnly.map(\.id) == ["mlx-community/Custom-MT-3B-4bit"])
    }

    @Test("ModelCatalog.inferCatalogItem extracts parameters, quantization, and disk tier cleanly")
    func catalogInfersLiveModelMetadata() {
        let hymt7 = ModelCatalog.inferEntry(fromRepoID: "mlx-community/Hy-MT2-7B-8bit", downloads: 297, role: .translateLocal, isLiveDiscovered: true)
        #expect(hymt7.role == .translateLocal)
        #expect(hymt7.runtime == .mlx)
        #expect(hymt7.vendor == .tencentHYMT)
        #expect(hymt7.paramBillions == 7.0)
        #expect(hymt7.minimumMemoryGB == 16)
        #expect(hymt7.isLiveDiscovered)

        let qwenVL = ModelCatalog.inferEntry(fromRepoID: "mlx-community/Qwen3-VL-32B-Instruct-4bit", downloads: 1200, role: .fineOCR)
        #expect(qwenVL.role == .fineOCR)
        #expect(qwenVL.vendor == .qwen)
        #expect(qwenVL.paramBillions == 32.0)
        #expect(qwenVL.minimumMemoryGB == 32)
    }

    @Test("ModelStorageManager uninstall removes unshared HF central blobs while preserving blobs shared with other models")
    func storageManagerUninstallCleansUnsharedBlobsSafely() throws {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("localocr_storage_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmpRoot) }

        let hubDir = tmpRoot.appendingPathComponent("models/hub", isDirectory: true)
        let centralSharedDir = hubDir.appendingPathComponent("blobs/bb", isDirectory: true)
        let centralUnsharedDir = hubDir.appendingPathComponent("blobs/aa", isDirectory: true)
        try fm.createDirectory(at: centralSharedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: centralUnsharedDir, withIntermediateDirectories: true)

        let sharedBlob = centralSharedDir.appendingPathComponent("shared_hash")
        let unsharedBlob = centralUnsharedDir.appendingPathComponent("unshared_hash")
        try Data(repeating: 1, count: 2048).write(to: sharedBlob)
        try Data(repeating: 2, count: 4096).write(to: unsharedBlob)

        let modelASnap = hubDir.appendingPathComponent("models--mlx-community--ModelA-4bit/snapshots/s1", isDirectory: true)
        let modelBSnap = hubDir.appendingPathComponent("models--mlx-community--ModelB-4bit/snapshots/s2", isDirectory: true)
        try fm.createDirectory(at: modelASnap, withIntermediateDirectories: true)
        try fm.createDirectory(at: modelBSnap, withIntermediateDirectories: true)

        // Symlink ModelA -> unshared + shared; ModelB -> shared
        try fm.createSymbolicLink(at: modelASnap.appendingPathComponent("model.safetensors"), withDestinationURL: unsharedBlob)
        try fm.createSymbolicLink(at: modelASnap.appendingPathComponent("tokenizer.json"), withDestinationURL: sharedBlob)
        try fm.createSymbolicLink(at: modelBSnap.appendingPathComponent("tokenizer.json"), withDestinationURL: sharedBlob)

        let modelA = DiscoveredModel(
            id: "mlx-community/ModelA-4bit",
            displayName: "ModelA-4bit",
            role: .translateLocal,
            location: .hfCache,
            path: modelASnap.path,
            sizeMB: 1
        )
        let result = try ModelStorageManager.uninstallModel(modelA, ocrBasePath: tmpRoot.path, mode: .permanentDelete)
        #expect(result.reclaimedMB >= 1)
        #expect(!fm.fileExists(atPath: hubDir.appendingPathComponent("models--mlx-community--ModelA-4bit").path))
        #expect(!fm.fileExists(atPath: unsharedBlob.path))
        #expect(fm.fileExists(atPath: sharedBlob.path))
        #expect(fm.fileExists(atPath: modelBSnap.appendingPathComponent("tokenizer.json").path))

        // Safety check: refuse targets outside models/
        let unsafeModel = DiscoveredModel(id: "evil", displayName: "evil", role: .fineOCR, location: .localFolder, path: "/tmp", sizeMB: 1)
        #expect(ModelStorageManager.resolveTarget(for: unsafeModel, ocrBasePath: tmpRoot.path) == nil)
    }

    @Test("ModelStorageManager.uninstallWhisperModel preserves shared CoreML encoder until the last sibling .bin is removed")
    func storageManagerWhisperKeepsSharedEncoder() throws {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("localocr_whisper_rm_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmpRoot) }

        let modelsDir = tmpRoot.appendingPathComponent("models", isDirectory: true)
        let encoderDir = modelsDir.appendingPathComponent("ggml-large-v3-turbo-encoder.mlmodelc", isDirectory: true)
        try fm.createDirectory(at: encoderDir, withIntermediateDirectories: true)
        try Data(repeating: 9, count: 1024).write(to: encoderDir.appendingPathComponent("weights.bin"))

        let binQ5 = modelsDir.appendingPathComponent("ggml-large-v3-turbo-q5_0.bin")
        let binQ8 = modelsDir.appendingPathComponent("ggml-large-v3-turbo-q8_0.bin")
        try Data(repeating: 5, count: 2048).write(to: binQ5)
        try Data(repeating: 8, count: 2048).write(to: binQ8)

        let mQ5 = DiscoveredModel(id: binQ5.lastPathComponent, displayName: binQ5.lastPathComponent, role: .transcribe, location: .speechFolder, path: binQ5.path, sizeMB: 1, hasAccelerator: true)
        let res1 = try ModelStorageManager.uninstallWhisperModel(mQ5, transcribeBasePath: tmpRoot.path, mode: .permanentDelete)
        #expect(!res1.removedEncoder)
        #expect(!fm.fileExists(atPath: binQ5.path))
        #expect(fm.fileExists(atPath: encoderDir.path))

        let mQ8 = DiscoveredModel(id: binQ8.lastPathComponent, displayName: binQ8.lastPathComponent, role: .transcribe, location: .speechFolder, path: binQ8.path, sizeMB: 1, hasAccelerator: true)
        let res2 = try ModelStorageManager.uninstallWhisperModel(mQ8, transcribeBasePath: tmpRoot.path, mode: .permanentDelete)
        #expect(res2.removedEncoder)
        #expect(!fm.fileExists(atPath: binQ8.path))
        #expect(!fm.fileExists(atPath: encoderDir.path))
    }
}
