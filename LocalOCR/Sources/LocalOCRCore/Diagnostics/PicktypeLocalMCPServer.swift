import Foundation
import Network
import Security

public struct LocalMCPStatus: Sendable, Equatable {
    public var isRunning: Bool
    public var port: UInt16?
    public var endpointURL: String?
    public var lastError: String?

    public init(isRunning: Bool = false, port: UInt16? = nil, endpointURL: String? = nil, lastError: String? = nil) {
        self.isRunning = isRunning
        self.port = port
        self.endpointURL = endpointURL
        self.lastError = lastError
    }
}

/// Opt-in localhost-only (`127.0.0.1`), Bearer-authenticated read-only + proposal-only MCP server.
/// Never modifies user settings directly; `propose_fix_patch` only queues a UI Diff preview.
public final class PicktypeLocalMCPServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47832
    private static let maxRequestBytes = 512 * 1024

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "local.wenkaijie.picktype.mcp", qos: .userInitiated)
    private var listener: NWListener?
    private var currentStatus = LocalMCPStatus()
    private var token: String

    private let appVersion: String
    private let isLite: Bool
    private let diagnosticsStore: DiagnosticSessionStore
    private let settingsSnapshotProvider: @Sendable () -> AppSettingsSnapshot
    private let modelsSummaryProvider: @Sendable () -> [[String: String]]
    private let runtimeDiagnosticsProvider: @Sendable () -> RuntimeDiagnosticsReport?
    private var onProposalReceived: @Sendable (PicktypeFixPatchPreview) -> Void
    private var onStatusChanged: @Sendable (LocalMCPStatus) -> Void

    public init(
        appVersion: String,
        isLite: Bool,
        diagnosticsStore: DiagnosticSessionStore = .shared,
        settingsSnapshotProvider: @escaping @Sendable () -> AppSettingsSnapshot,
        modelsSummaryProvider: @escaping @Sendable () -> [[String: String]] = { [] },
        runtimeDiagnosticsProvider: @escaping @Sendable () -> RuntimeDiagnosticsReport? = { nil },
        onProposalReceived: @escaping @Sendable (PicktypeFixPatchPreview) -> Void = { _ in },
        onStatusChanged: @escaping @Sendable (LocalMCPStatus) -> Void = { _ in }
    ) {
        self.appVersion = appVersion
        self.isLite = isLite
        self.diagnosticsStore = diagnosticsStore
        self.settingsSnapshotProvider = settingsSnapshotProvider
        self.modelsSummaryProvider = modelsSummaryProvider
        self.runtimeDiagnosticsProvider = runtimeDiagnosticsProvider
        self.onProposalReceived = onProposalReceived
        self.onStatusChanged = onStatusChanged
        self.token = Self.generateToken()
    }

    public func setCallbacks(
        onProposalReceived: @escaping @Sendable (PicktypeFixPatchPreview) -> Void,
        onStatusChanged: @escaping @Sendable (LocalMCPStatus) -> Void
    ) {
        lock.withLock {
            self.onProposalReceived = onProposalReceived
            self.onStatusChanged = onStatusChanged
        }
    }

    public var status: LocalMCPStatus { lock.withLock { currentStatus } }
    public var authToken: String { lock.withLock { token } }

    @discardableResult
    public func rotateToken() -> String {
        let fresh = Self.generateToken()
        lock.withLock { token = fresh }
        return fresh
    }

    public func start(preferredPort: UInt16 = PicktypeLocalMCPServer.defaultPort) {
        let alreadyRunning = lock.withLock { listener != nil }
        guard !alreadyRunning else { return }
        startListener(on: preferredPort, allowEphemeralFallback: preferredPort != 0)
    }

    public func stop() {
        let (activeListener, cb, st): (NWListener?, @Sendable (LocalMCPStatus) -> Void, LocalMCPStatus) = lock.withLock {
            let l = listener
            listener = nil
            currentStatus = LocalMCPStatus(isRunning: false, port: nil, endpointURL: nil, lastError: nil)
            return (l, onStatusChanged, currentStatus)
        }
        activeListener?.cancel()
        cb(st)
    }

    public func clientConfigSnippet() -> String {
        let st = status
        let url = st.endpointURL ?? "http://127.0.0.1:\(Self.defaultPort)/mcp"
        let obj: [String: Any] = [
            "mcpServers": [
                "picktype-local": [
                    "url": url,
                    "headers": [
                        "Authorization": "Bearer \(authToken)"
                    ]
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Network Listener

    private func startListener(on port: UInt16, allowEphemeralFallback: Bool) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort = port == 0 ? NWEndpoint.Port.any : (NWEndpoint.Port(rawValue: port) ?? .any)
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

        let newListener: NWListener
        do {
            newListener = try NWListener(using: params)
        } catch {
            if allowEphemeralFallback {
                startListener(on: 0, allowEphemeralFallback: false)
                return
            }
            let st = LocalMCPStatus(isRunning: false, port: nil, endpointURL: nil, lastError: error.localizedDescription)
            let cb = lock.withLock {
                currentStatus = st
                return onStatusChanged
            }
            cb(st)
            return
        }

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self, let newListener else { return }
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue
                let endpoint = boundPort.map { "http://127.0.0.1:\($0)/mcp" }
                let st = LocalMCPStatus(isRunning: true, port: boundPort, endpointURL: endpoint, lastError: nil)
                let cb = self.lock.withLock {
                    self.currentStatus = st
                    return self.onStatusChanged
                }
                cb(st)
            case .failed(let error):
                let shouldRetry = allowEphemeralFallback && port != 0
                newListener.cancel()
                self.lock.withLock {
                    if self.listener === newListener { self.listener = nil }
                }
                if shouldRetry {
                    self.startListener(on: 0, allowEphemeralFallback: false)
                } else {
                    let st = LocalMCPStatus(isRunning: false, port: nil, endpointURL: nil, lastError: error.localizedDescription)
                    let cb = self.lock.withLock {
                        self.currentStatus = st
                        return self.onStatusChanged
                    }
                    cb(st)
                }
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        lock.withLock { listener = newListener }
        newListener.start(queue: queue)
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var acc = buffer
            if let data { acc.append(data) }
            if acc.count > Self.maxRequestBytes {
                self.sendHTTPResponse(on: connection, status: "413 Payload Too Large", body: Data(#"{"error":"Payload too large"}"#.utf8))
                return
            }

            if let headerRange = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerStr = String(decoding: acc[..<headerRange.lowerBound], as: UTF8.self)
                let contentLength = Self.parseContentLength(from: headerStr)
                let bodyStart = headerRange.upperBound
                if acc.count - bodyStart >= contentLength {
                    let bodyData = Data(acc[bodyStart..<(bodyStart + contentLength)])
                    Task {
                        let (statusLine, responseBody) = await self.routeHTTPRequest(headerText: headerStr, body: bodyData)
                        self.sendHTTPResponse(on: connection, status: statusLine, body: responseBody)
                    }
                    return
                }
            }

            if isComplete {
                self.sendHTTPResponse(on: connection, status: "400 Bad Request", body: Data(#"{"error":"Incomplete HTTP request"}"#.utf8))
            } else {
                self.receiveHTTPRequest(on: connection, buffer: acc)
            }
        }
    }

    public func routeHTTPRequest(headerText: String, body: Data) async -> (String, Data) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return ("400 Bad Request", Data(#"{"error":"Missing request line"}"#.utf8))
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return ("400 Bad Request", Data(#"{"error":"Malformed request line"}"#.utf8))
        }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        if let hostHeader = headers["host"] {
            let hostOnly = hostHeader.split(separator: ":", maxSplits: 1).first.map { $0.lowercased() } ?? ""
            if hostOnly != "127.0.0.1" && hostOnly != "localhost" {
                return ("403 Forbidden", Data(#"{"error":"Forbidden Host header"}"#.utf8))
            }
        }

        if method == "GET" && path == "/health" {
            return ("200 OK", Data(#"{"status":"ok","service":"picktype-local-mcp"}"#.utf8))
        }

        guard method == "POST" && path == "/mcp" else {
            return ("404 Not Found", Data(#"{"error":"Not found"}"#.utf8))
        }

        let expected = "Bearer \(authToken)"
        guard let authHeader = headers["authorization"],
              Self.constantTimeEquals(authHeader, expected) else {
            return ("401 Unauthorized", Data(#"{"error":"Unauthorized"}"#.utf8))
        }

        return ("200 OK", await handleJSONRPCData(body))
    }

    private func sendHTTPResponse(on connection: NWConnection, status: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - JSON-RPC 2.0 MCP Dispatch

    public func handleJSONRPCData(_ body: Data) async -> Data {
        guard let obj = try? JSONSerialization.jsonObject(with: body, options: []) as? [String: Any],
              let method = obj["method"] as? String else {
            return encodeJSONRPCError(id: NSNull(), code: -32700, message: "Invalid JSON-RPC request")
        }
        let rpcID = obj["id"] ?? NSNull()
        let params = obj["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            return encodeJSONRPCResult(id: rpcID, result: [
                "protocolVersion": "2024-11-05",
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": [
                    "name": isLite ? "picktype-lite-local-mcp" : "picktype-local-mcp",
                    "version": appVersion
                ]
            ])
        case "notifications/initialized":
            return encodeJSONRPCResult(id: rpcID, result: [:])
        case "tools/list":
            return encodeJSONRPCResult(id: rpcID, result: ["tools": Self.toolDefinitions()])
        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return encodeJSONRPCError(id: rpcID, code: -32602, message: "Missing tool name")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            return handleToolCall(id: rpcID, name: toolName, arguments: args)
        default:
            return encodeJSONRPCError(id: rpcID, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func handleToolCall(id: Any, name: String, arguments: [String: Any]) -> Data {
        switch name {
        case "get_diagnostics":
            let hardware = HardwareProfile.detect()
            let logText = diagnosticsStore.readCombinedLogText(maxBytes: 64_000, includeServerLog: !isLite)
            var payload: [String: Any] = [
                "edition": isLite ? "Picktype Lite" : "Picktype",
                "version": appVersion,
                "gitCommit": PicktypeBrand.gitCommit,
                "logsRootPath": diagnosticsStore.rootURL.path,
                "chipFamily": hardware.chipFamily.rawValue,
                "architecture": hardware.architecture,
                "memoryGB": hardware.memoryGB,
                "recentErrors": diagnosticsStore.recentErrorLines(limit: 40),
                "logTail": logText
            ]
            if let diag = runtimeDiagnosticsProvider(),
               let d = try? JSONEncoder().encode(diag),
               let obj = try? JSONSerialization.jsonObject(with: d) {
                payload["runtimeDiagnostics"] = obj
            }
            return toolJSONResult(id: id, object: payload)

        case "inspect_settings":
            var snap = settingsSnapshotProvider()
            snap.customPersonaPrompt = SensitiveDataRedactor.redact(snap.customPersonaPrompt)
            snap.subtitleCustomHotwords = SensitiveDataRedactor.redact(snap.subtitleCustomHotwords)
            guard let data = try? JSONEncoder().encode(snap),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return toolTextResult(id: id, text: "{}", isError: false)
            }
            return toolJSONResult(id: id, object: obj)

        case "inspect_models":
            let models = modelsSummaryProvider()
            return toolJSONResult(id: id, object: [
                "edition": isLite ? "Picktype Lite" : "Picktype",
                "count": models.count,
                "models": models
            ])

        case "get_patch_schema":
            return toolTextResult(id: id, text: PicktypeFixPatchCodec.patchSchemaJSON(isLite: isLite), isError: false)

        case "propose_fix_patch":
            guard let patchJSON = arguments["patch_json"] as? String, !patchJSON.isEmpty else {
                return toolTextResult(id: id, text: "Missing required string argument 'patch_json'.", isError: true)
            }
            do {
                let preview = try PicktypeFixPatchCodec.parseAndPreview(
                    rawInput: patchJSON,
                    currentSnapshot: settingsSnapshotProvider(),
                    isLite: isLite,
                    sourceLabel: "Local MCP Agent"
                )
                let cb = lock.withLock { onProposalReceived }
                cb(preview)
                let diffList: [[String: String]] = preview.diffs.map {
                    ["fieldKey": $0.fieldKey, "before": $0.beforeValue, "after": $0.afterValue]
                }
                return toolJSONResult(id: id, object: [
                    "queuedForUserApproval": true,
                    "diffCount": preview.diffs.count,
                    "diffs": diffList,
                    "rejectedFields": preview.rejectedFields,
                    "warnings": preview.warnings,
                    "note": "No settings were modified automatically. The user must review and approve this proposal in Picktype."
                ])
            } catch {
                return toolTextResult(id: id, text: error.localizedDescription, isError: true)
            }

        default:
            return encodeJSONRPCError(id: id, code: -32601, message: "Unknown tool: \(name)")
        }
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "get_diagnostics",
                "description": "Read redacted Picktype diagnostic logs, recent errors, hardware summary, and runtime stats (read-only).",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "inspect_settings",
                "description": "Inspect the current redacted Picktype settings snapshot (read-only, no API keys or access codes).",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "inspect_models",
                "description": "List installed/active Picktype models (read-only).",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "get_patch_schema",
                "description": "Get the JSON schema of allowlisted picktype-fix.json keys and forbidden keys.",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "propose_fix_patch",
                "description": "Validate and queue a safe picktype-fix.json proposal for user approval in Picktype UI. Never mutates settings silently.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "patch_json": ["type": "string", "description": "JSON string matching picktype-fix.json schemaVersion 1"]
                    ],
                    "required": ["patch_json"]
                ]
            ]
        ]
    }

    private func toolJSONResult(id: Any, object: [String: Any]) -> Data {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return toolTextResult(id: id, text: "{}", isError: false)
        }
        return toolTextResult(id: id, text: String(decoding: data, as: UTF8.self), isError: false)
    }

    private func toolTextResult(id: Any, text: String, isError: Bool) -> Data {
        encodeJSONRPCResult(id: id, result: [
            "content": [["type": "text", "text": text]],
            "isError": isError
        ])
    }

    private func encodeJSONRPCResult(id: Any, result: [String: Any]) -> Data {
        let obj: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    private func encodeJSONRPCError(id: Any, code: Int, message: String) -> Data {
        let obj: [String: Any] = ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    private static func parseContentLength(from headerText: String) -> Int {
        for line in headerText.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix("content-length:") {
                let raw = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return max(0, Int(raw) ?? 0)
            }
        }
        return 0
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhs.count { diff |= lhs[i] ^ rhs[i] }
        return diff == 0
    }

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
