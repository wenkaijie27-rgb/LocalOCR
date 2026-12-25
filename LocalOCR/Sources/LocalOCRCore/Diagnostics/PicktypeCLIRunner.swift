import Foundation

public struct PicktypeCLIResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Read-only / validation-only CLI invoked via `Picktype --cli <subcommand>`.
public enum PicktypeCLIRunner {
    public nonisolated static func shouldHandle(arguments: [String]) -> Bool {
        arguments.contains("--cli")
    }

    @MainActor
    public static func run(arguments: [String], isLite: Bool) -> Int32 {
        let result = execute(arguments: arguments, isLite: isLite)
        if !result.stdout.isEmpty {
            let out = result.stdout.hasSuffix("\n") ? result.stdout : result.stdout + "\n"
            FileHandle.standardOutput.write(Data(out.utf8))
        }
        if !result.stderr.isEmpty {
            let err = result.stderr.hasSuffix("\n") ? result.stderr : result.stderr + "\n"
            FileHandle.standardError.write(Data(err.utf8))
        }
        return result.exitCode
    }

    @MainActor
    public static func execute(
        arguments: [String],
        isLite: Bool,
        settings: AppSettings? = nil,
        diagnosticsStore: DiagnosticSessionStore = .shared,
        stdinData: Data? = nil
    ) -> PicktypeCLIResult {
        guard let cliIndex = arguments.firstIndex(of: "--cli") else {
            return PicktypeCLIResult(exitCode: 1, stdout: "", stderr: "Missing --cli flag.")
        }
        let subArgs = Array(arguments[(cliIndex + 1)...])
        let command = subArgs.first ?? "help"
        let rest = Array(subArgs.dropFirst())
        let wantsJSON = rest.contains("--json")
        let effectiveSettings = settings ?? AppSettings()
        let edition = isLite ? "Picktype Lite" : "Picktype"

        switch command {
        case "help", "--help", "-h":
            return PicktypeCLIResult(exitCode: 0, stdout: usageText(isLite: isLite))

        case "diagnose":
            let hardware = HardwareProfile.detect()
            let errors = diagnosticsStore.recentErrorLines(limit: 40)
            let logText = diagnosticsStore.readCombinedLogText(maxBytes: 65_536, includeServerLog: !isLite)
            let stats = diagnosticsStore.storageStats()
            if wantsJSON {
                let obj: [String: Any] = [
                    "edition": edition,
                    "gitCommit": PicktypeBrand.gitCommit,
                    "logsRootPath": diagnosticsStore.rootURL.path,
                    "eventCount": stats.eventCount,
                    "totalLogBytes": stats.totalBytes,
                    "chipFamily": hardware.chipFamily.rawValue,
                    "architecture": hardware.architecture,
                    "memoryGB": hardware.memoryGB,
                    "recentErrors": errors,
                    "logTail": logText
                ]
                return jsonResult(obj)
            }
            let text = """
            Edition: \(edition) (commit \(PicktypeBrand.gitCommit))
            Hardware: \(hardware.chipFamily.displayName(lang: .en)) · \(hardware.memoryGB) GB · \(hardware.architecture)
            Logs: \(diagnosticsStore.rootURL.path) (\(stats.eventCount) events, \(DiagnosticStorageStats.formatBytes(stats.totalBytes)))
            Errors (\(errors.count)):
            \(errors.joined(separator: "\n"))
            """
            return PicktypeCLIResult(exitCode: 0, stdout: text)

        case "inspect-settings":
            var snap = effectiveSettings.makeSnapshot()
            snap.customPersonaPrompt = SensitiveDataRedactor.redact(snap.customPersonaPrompt)
            snap.subtitleCustomHotwords = SensitiveDataRedactor.redact(snap.subtitleCustomHotwords)
            let encoder = JSONEncoder()
            encoder.outputFormatting = wantsJSON ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
            guard let data = try? encoder.encode(snap) else {
                return PicktypeCLIResult(exitCode: 1, stdout: "", stderr: "Failed to encode settings snapshot.")
            }
            return PicktypeCLIResult(exitCode: 0, stdout: String(decoding: data, as: UTF8.self))

        case "inspect-models":
            let models: [[String: String]]
            if isLite {
                models = [
                    ["role": "ocr", "id": "apple-vision", "runtime": "system"],
                    ["role": "translation", "id": effectiveSettings.translationEngine.rawValue, "runtime": "system/online"]
                ]
            } else {
                let installed = LocalModelScanner.scanAll(
                    ocrBasePath: effectiveSettings.ocrBasePath,
                    transcribeBasePath: effectiveSettings.transcribeBasePath
                )
                models = installed.all.map {
                    ["role": $0.role.rawValue, "id": $0.id, "runtime": $0.runtime.rawValue, "path": $0.path]
                }
            }
            if wantsJSON {
                return jsonResult(["edition": edition, "count": models.count, "models": models])
            }
            if models.isEmpty {
                return PicktypeCLIResult(exitCode: 0, stdout: "No models found.")
            }
            let lines = models.map { "\($0["role"] ?? "")\t\($0["runtime"] ?? "")\t\($0["id"] ?? "")" }
            return PicktypeCLIResult(exitCode: 0, stdout: lines.joined(separator: "\n"))

        case "schema":
            return PicktypeCLIResult(exitCode: 0, stdout: PicktypeFixPatchCodec.patchSchemaJSON(isLite: isLite))

        case "validate-patch":
            guard let pathArg = rest.first(where: { !$0.hasPrefix("--") }), !pathArg.isEmpty else {
                return PicktypeCLIResult(exitCode: 2, stdout: "", stderr: "Usage: --cli validate-patch <patch.json|->")
            }
            let rawData: Data
            if pathArg == "-" {
                rawData = stdinData ?? FileHandle.standardInput.readDataToEndOfFile()
            } else {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: pathArg)) else {
                    return jsonResult(["valid": false, "error": "Could not read patch file: \(pathArg)"], exitCode: 2)
                }
                rawData = data
            }
            do {
                let preview = try PicktypeFixPatchCodec.parseAndPreview(
                    rawInput: String(decoding: rawData, as: UTF8.self),
                    currentSnapshot: effectiveSettings.makeSnapshot(),
                    isLite: isLite,
                    sourceLabel: "CLI validate-patch"
                )
                let diffs = preview.diffs.map {
                    ["fieldKey": $0.fieldKey, "before": $0.beforeValue, "after": $0.afterValue]
                }
                return jsonResult([
                    "valid": true,
                    "diffCount": preview.diffs.count,
                    "diffs": diffs,
                    "rejectedFields": preview.rejectedFields,
                    "warnings": preview.warnings
                ], exitCode: 0)
            } catch {
                return jsonResult(["valid": false, "error": error.localizedDescription], exitCode: 2)
            }

        default:
            return PicktypeCLIResult(exitCode: 2, stdout: "", stderr: "Unknown subcommand '\(command)'.\n\n\(usageText(isLite: isLite))")
        }
    }

    private static func jsonResult(_ object: [String: Any], exitCode: Int32 = 0) -> PicktypeCLIResult {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return PicktypeCLIResult(exitCode: 1, stdout: "", stderr: "JSON serialization error.")
        }
        return PicktypeCLIResult(exitCode: exitCode, stdout: String(decoding: data, as: UTF8.self))
    }

    private static func usageText(isLite: Bool) -> String {
        let name = isLite ? "Picktype Lite" : "Picktype"
        return """
        \(name) Read-Only Diagnostics CLI
        Usage:
          --cli help
          --cli diagnose [--json]
          --cli inspect-settings [--json]
          --cli inspect-models [--json]
          --cli schema
          --cli validate-patch <patch.json|->
        """
    }
}
