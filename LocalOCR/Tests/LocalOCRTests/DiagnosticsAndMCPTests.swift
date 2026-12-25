import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Phase 4 · Diagnostics, Dual-Mode AI Prompts, Safe Patch, Local MCP & CLI")
struct DiagnosticsAndMCPTests {
    @MainActor
    private func makeIsolatedSettings() -> (AppSettings, UserDefaults, String) {
        let suite = "local.wenkaijie.picktype.diag.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (AppSettings(defaults: defaults), defaults, suite)
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("picktype-diag-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("SensitiveDataRedactor masks Bearer, sk-*, key-value secrets, and sensitive env keys")
    func redactionWorks() {
        let sample = """
        Authorization: Bearer abcDEF123456_token
        key=sk-1234567890abcdefghijklmnop
        api_key="super-secret-value"
        lanAccessCode=123456
        LOCALOCR_BACKEND_TOKEN=deadbeef
        normal=hello-world
        """
        let redacted = SensitiveDataRedactor.redact(sample)
        #expect(!redacted.contains("abcDEF123456_token"))
        #expect(!redacted.contains("sk-1234567890abcdefghijklmnop"))
        #expect(!redacted.contains("super-secret-value"))
        #expect(!redacted.contains("123456"))
        #expect(!redacted.contains("deadbeef"))
        #expect(redacted.contains("[REDACTED]"))
        #expect(redacted.contains("normal=hello-world"))

        let env = SensitiveDataRedactor.redactEnvironment([
            "OPENAI_API_KEY": "sk-secret",
            "LAN_ACCESS_CODE": "654321",
            "LOCALOCR_BACKEND_TOKEN": "deadbeef",
            "LOCALOCR_VLM_MAX_TOKENS": "4096",
            "LOCALOCR_SPECULATIVE_DRAFT_TOKENS": "3",
        ])
        #expect(env["OPENAI_API_KEY"] == "[REDACTED]")
        #expect(env["LAN_ACCESS_CODE"] == "[REDACTED]")
        #expect(env["LOCALOCR_BACKEND_TOKEN"] == "[REDACTED]")
        // Non-secret inference parameter keys ending in _MAX_TOKENS / _DRAFT_TOKENS are preserved.
        #expect(env["LOCALOCR_VLM_MAX_TOKENS"] == "4096")
        #expect(env["LOCALOCR_SPECULATIVE_DRAFT_TOKENS"] == "3")
    }

    @Test("DiagnosticSessionStore records redacted events, persists JSONL, stats, exports zip, and clears")
    @MainActor
    func storeAndZipExport() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }

        let store = DiagnosticSessionStore(rootURL: temp, maxRingBufferCount: 5)
        store.record(level: .info, domain: .ocrAndModels, source: "UnitTest", message: "Started ok")
        store.record(level: .error, domain: .translationAndComic, source: "Translator", message: "Failed Bearer secret999")
        let events = store.recentEvents()
        #expect(events.count == 2)
        #expect(events.last?.message.contains("secret999") == false)
        #expect(events.last?.message.contains("[REDACTED]") == true)

        let stats = store.storageStats()
        #expect(stats.eventCount == 2)
        #expect(stats.appLogBytes > 0)

        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let zipURL = temp.appendingPathComponent("bundle.zip")
        try store.exportDiagnosticBundle(
            to: zipURL,
            settingsSnapshot: settings.makeSnapshot(),
            runtimeEnv: ["LOCALOCR_BACKEND_TOKEN": "topsecret", "SAFE_VAR": "ok"],
            edition: "Picktype",
            appVersion: "2.0.0",
            installedModelsSummary: [["role": "fineOCR", "id": "test-vlm"]],
            runtimeDiagnostics: nil,
            includeServerLog: true
        )
        #expect(FileManager.default.fileExists(atPath: zipURL.path))

        try store.clearAllLogs()
        #expect(store.recentEvents().isEmpty)
        #expect(store.storageStats().appLogBytes == 0)
    }

    @Test("AIDiagnosticPromptBuilder produces distinct Guide, Agent, and Issue templates without leaking secrets")
    @MainActor
    func dualModePromptBuilder() {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let ctx = AIDiagnosticContext(
            edition: "Picktype",
            isLite: false,
            appVersion: "2.0.0",
            gitCommit: "abcdef1",
            logsRootPath: "/tmp/picktype-logs",
            ocrBasePath: "/tmp/picktype-ocr",
            transcribeBasePath: "/tmp/picktype-transcribe",
            localSourceRepoPath: "/tmp/picktype-src",
            settingsSnapshot: settings.makeSnapshot(),
            installedModelCount: 3,
            mcpStatus: LocalMCPStatus(isRunning: true, port: 47832, endpointURL: "http://127.0.0.1:47832/mcp"),
            domain: .ocrAndModels,
            userDescription: "API key sk-abcdef1234567890 failed",
            rawLogText: "line A\nline A\nline A\nERROR: Bearer mytokensecret",
            recentErrors: ["ERROR: timeout"],
            language: .zhHans
        )

        let guide = AIDiagnosticPromptBuilder.build(template: .conversationalGuide, context: ctx)
        #expect(guide.prompt.contains("对话式引导"))
        #expect(guide.prompt.contains("picktype-fix.json"))
        #expect(guide.prompt.contains("\"settingsChanges\""))
        for key in PicktypeFixPatchCodec.allowedSettingKeys(isLite: false) {
            #expect(guide.prompt.contains(key))
        }
        #expect(!guide.prompt.contains("mytokensecret"))
        #expect(!guide.prompt.contains("sk-abcdef1234567890"))
        #expect(guide.prompt.contains("[repeated 3 times]"))

        let agent = AIDiagnosticPromptBuilder.build(template: .taskAgent, context: ctx)
        #expect(agent.prompt.contains("--cli diagnose --json"))
        #expect(agent.prompt.contains("/tmp/picktype-src"))
        #expect(agent.prompt.contains("http://127.0.0.1:47832/mcp"))
        #expect(agent.prompt.contains("blob/abcdef1/ocr_server.py"))

        let issue = AIDiagnosticPromptBuilder.build(template: .githubIssue, context: ctx)
        #expect(issue.prompt.contains("## [Bug Report] Picktype v2.0.0"))
        #expect(issue.prompt.contains("abcdef1"))
    }

    @Test("PicktypeFixPatchCodec allowlists safe keys, rejects forbidden keys, respects Lite, and is undoable")
    @MainActor
    func safePatchCodecAndUndo() throws {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let undoManager = AppConfigurationUndoManager()
        undoManager.attach(to: settings)

        let markdownReply = """
        Here is the suggested fix:
        ```json
        {
          "schemaVersion": 1,
          "summary": "Reduce VLM batch size",
          "rationale": "Avoid memory pressure",
          "settingsChanges": {
            "vlmBatchSize": 1,
            "computeDeviceMode": "cpu",
            "ocrBasePath": "/evil/path",
            "lanAccessCode": "000000",
            "apiKey": "sk-evil"
          }
        }
        ```
        """

        let preview = try PicktypeFixPatchCodec.parseAndPreview(
            rawInput: markdownReply,
            currentSnapshot: settings.makeSnapshot(),
            isLite: false,
            sourceLabel: "Test"
        )
        #expect(preview.diffs.count == 2)
        #expect(preview.rejectedFields.contains("settingsChanges.ocrBasePath"))
        #expect(preview.rejectedFields.contains("settingsChanges.lanAccessCode"))
        #expect(preview.rejectedFields.contains("settingsChanges.apiKey"))
        #expect(settings.vlmBatchSize == 2) // Not mutated on parse!

        let applied = PicktypeFixPatchCodec.apply(preview, to: settings, undoManager: undoManager)
        #expect(applied)
        #expect(settings.vlmBatchSize == 1)
        #expect(settings.computeDeviceMode == .cpuOnly)
        #expect(settings.ocrBasePath != "/evil/path")

        undoManager.undo()
        #expect(settings.vlmBatchSize == 2)
        #expect(settings.computeDeviceMode == .autoHardware)

        // On Lite, Full-only keys must be blocked
        let litePreview = try PicktypeFixPatchCodec.parseAndPreview(
            rawInput: markdownReply,
            currentSnapshot: settings.makeSnapshot(),
            isLite: true,
            sourceLabel: "Test Lite"
        )
        #expect(litePreview.rejectedFields.contains("settingsChanges.vlmBatchSize"))
        #expect(litePreview.diffs.count == 1)
    }

    @Test("PicktypeLocalMCPServer enforces auth, Host check, read-only tools, and proposal-only patch queueing")
    @MainActor
    func mcpServerAuthAndTools() async throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = DiagnosticSessionStore(rootURL: temp)
        store.record(level: .warning, domain: .ocrAndModels, source: "MCPTest", message: "Warmup slow")

        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        final class ProposalBox: @unchecked Sendable {
            private let lock = NSLock()
            var value: PicktypeFixPatchPreview?
            func set(_ v: PicktypeFixPatchPreview) { lock.withLock { value = v } }
            func get() -> PicktypeFixPatchPreview? { lock.withLock { value } }
        }
        let proposalBox = ProposalBox()
        let snap = settings.makeSnapshot()
        let server = PicktypeLocalMCPServer(
            appVersion: "2.0.0",
            isLite: false,
            diagnosticsStore: store,
            settingsSnapshotProvider: { snap },
            modelsSummaryProvider: { [["role": "fineOCR", "id": "mock-vlm"]] },
            onProposalReceived: { preview in proposalBox.set(preview) }
        )

        // Bad Host header → 403
        let badHost = await server.routeHTTPRequest(
            headerText: "POST /mcp HTTP/1.1\r\nHost: evil.example.com\r\nAuthorization: Bearer \(server.authToken)",
            body: Data("{}".utf8)
        )
        #expect(badHost.0 == "403 Forbidden")

        // Missing Bearer token → 401
        let noAuth = await server.routeHTTPRequest(
            headerText: "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:47832",
            body: Data("{}".utf8)
        )
        #expect(noAuth.0 == "401 Unauthorized")

        // Valid tools/list
        let listReq = #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#
        let listResp = await server.routeHTTPRequest(
            headerText: "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:47832\r\nAuthorization: Bearer \(server.authToken)",
            body: Data(listReq.utf8)
        )
        #expect(listResp.0 == "200 OK")
        let listText = String(decoding: listResp.1, as: UTF8.self)
        #expect(listText.contains("propose_fix_patch"))
        #expect(listText.contains("get_diagnostics"))

        // propose_fix_patch queues proposal without mutating live settings
        let patchStr = #"{"schemaVersion":1,"summary":"Flip compute","settingsChanges":{"computeDeviceMode":"cpu"}}"#
        let callObj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": ["name": "propose_fix_patch", "arguments": ["patch_json": patchStr]]
        ]
        let callData = try JSONSerialization.data(withJSONObject: callObj)
        let callResp = await server.handleJSONRPCData(callData)
        let callText = String(decoding: callResp, as: UTF8.self)
        #expect(callText.contains("queuedForUserApproval"))
        #expect(proposalBox.get() != nil)
        #expect(settings.computeDeviceMode == .autoHardware) // Never mutated silently!
    }

    @Test("PicktypeCLIRunner supports help, diagnose, inspect-settings, schema, and validate-patch")
    @MainActor
    func cliCommands() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = DiagnosticSessionStore(rootURL: temp)
        store.record(level: .error, domain: .captureAndPermissions, source: "CLITest", message: "Permission denied")

        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let help = PicktypeCLIRunner.execute(arguments: ["Picktype", "--cli", "help"], isLite: false, settings: settings, diagnosticsStore: store)
        #expect(help.exitCode == 0)
        #expect(help.stdout.contains("validate-patch"))

        let diag = PicktypeCLIRunner.execute(arguments: ["Picktype", "--cli", "diagnose", "--json"], isLite: false, settings: settings, diagnosticsStore: store)
        #expect(diag.exitCode == 0)
        #expect(diag.stdout.contains("Permission denied"))

        let inspect = PicktypeCLIRunner.execute(arguments: ["Picktype", "--cli", "inspect-settings", "--json"], isLite: false, settings: settings, diagnosticsStore: store)
        #expect(inspect.exitCode == 0)
        #expect(inspect.stdout.contains("routingMode"))

        let schema = PicktypeCLIRunner.execute(arguments: ["Picktype", "--cli", "schema"], isLite: true, settings: settings, diagnosticsStore: store)
        #expect(schema.exitCode == 0)
        #expect(schema.stdout.contains("Picktype Lite"))

        let validPatch = Data(#"{"schemaVersion":1,"settingsChanges":{"freezeScreenOnCapture":false}}"#.utf8)
        let valOK = PicktypeCLIRunner.execute(arguments: ["Picktype", "--cli", "validate-patch", "-"], isLite: false, settings: settings, diagnosticsStore: store, stdinData: validPatch)
        #expect(valOK.exitCode == 0)
        #expect(valOK.stdout.contains("\"valid\" : true"))

        let invalidPatch = Data(#"{"notSchema":true}"#.utf8)
        let valBad = PicktypeCLIRunner.execute(arguments: ["Picktype", "--cli", "validate-patch", "-"], isLite: false, settings: settings, diagnosticsStore: store, stdinData: invalidPatch)
        #expect(valBad.exitCode == 2)
    }

    @Test("PicktypeFixPatchCodec accepts settingsChanges, settings, changes, and flat allowlisted keys while rejecting forbidden keys")
    @MainActor
    func fixPatchAliasWrappersAndFlatKeys() throws {
        let (settings, defaults, suite) = makeIsolatedSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        let payloads = [
            #"{"schemaVersion": 1, "settingsChanges": {"vlmMaxTokens": 2048, "ocrBasePath": "/tmp/evil"}}"#,
            #"{"schemaVersion": 1, "settings": {"vlmMaxTokens": 2048, "ocrBasePath": "/tmp/evil"}}"#,
            #"{"schemaVersion": 1, "changes": {"vlmMaxTokens": 2048, "ocrBasePath": "/tmp/evil"}}"#,
            #"{"schemaVersion": 1, "vlmMaxTokens": 2048, "ocrBasePath": "/tmp/evil"}"#,
        ]
        for (idx, raw) in payloads.enumerated() {
            let preview = try PicktypeFixPatchCodec.parseAndPreview(
                rawInput: raw,
                currentSnapshot: settings.makeSnapshot(),
                isLite: false,
                sourceLabel: "AliasTest-\(idx)"
            )
            #expect(preview.diffs.count == 1)
            #expect(preview.diffs.first?.fieldKey == "vlmMaxTokens")
            #expect(preview.diffs.first?.afterValue == "2048")
            #expect(preview.rejectedFields.count == 1)
            #expect(preview.rejectedFields.first?.contains("ocrBasePath") == true)
        }
    }

    @Test("DiagnosticSessionStore isolates the latest server session and HotKeyRecorderState localizes hints dynamically")
    @MainActor
    func latestSessionAndBilingualHotKeyHint() throws {
        let temp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: temp) }

        let logContent = """
        INFO:     Started server process [1001]
        INFO:     127.0.0.1:50000 - "POST /api/translate HTTP/1.1" 500 Internal Server Error
        NameError: name 'BASE_DIR' is not defined
        INFO:     Started server process [2002]
        INFO:     Application startup complete.
        INFO:     127.0.0.1:50001 - "POST /api/translate HTTP/1.1" 200 OK
        """
        let extracted = DiagnosticSessionStore.extractLatestServerSession(from: logContent)
        #expect(extracted.contains("[2002]"))
        #expect(!extracted.contains("BASE_DIR"))

        let store = DiagnosticSessionStore(rootURL: temp)
        try Data(logContent.utf8).write(to: store.serverLogURL, options: .atomic)
        let errors = store.recentErrorLines()
        #expect(errors.isEmpty)

        let recorder = HotKeyRecorderState()
        recorder.showTaken(HotKeyBinding.from(preset: .cmdShift2), lang: .zhHans)
        #expect(recorder.localizedHint(.zhHans)?.contains("冲突") == true)
        #expect(recorder.localizedHint(.en)?.contains("conflicts") == true)
    }
}
