import Darwin
import Foundation
import Network
import Observation

@MainActor
@Observable
public final class LANProxyServer {
    public private(set) var isRunning = false
    public private(set) var listenURL: String?
    public private(set) var lastError: String?

    private let settings: AppSettings
    private let mlxManager: MLXServerManager
    private let lexiconStore: LexiconStore?
    private var listener: NWListener?
    /// Goes up with every start and stop; work of an older run is ignored.
    private var startRun = 0
    private let queue = DispatchQueue(label: "localocr.lan.proxy", qos: .userInitiated)

    public init(settings: AppSettings, mlxManager: MLXServerManager, lexiconStore: LexiconStore? = nil) {
        self.settings = settings
        self.mlxManager = mlxManager
        self.lexiconStore = lexiconStore
    }

    /// Makes the service match the settings: on (restarted with the current port and access code) or off.
    /// Used at launch and after a settings import.
    public func applySettings() async {
        if settings.lanWebEnabled {
            await start(port: settings.lanWebPort)
        } else {
            stop()
        }
    }

    public func start(port: Int) async {
        stop()
        let run = startRun
        lastError = nil

        do {
            let backendURL = try await mlxManager.ensureRunning()
            await syncArchiveDirectory(to: backendURL)
            // Stopped or started again while the backend was loading: the newer call decides.
            guard run == startRun else { return }

            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
                lastError = L10n.t("端口号无效：\(port)", "Invalid port: \(port)", settings.appLanguage)
                settings.lanWebEnabled = false
                return
            }

            let accessCode: String? = settings.lanRequireAccessCode ? settings.lanAccessCode : nil
            let newListener = try NWListener(using: .tcp, on: nwPort)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    // A replaced listener still reports "cancelled" later; it must not mark the new one as off.
                    guard let self, run == self.startRun else { return }
                    switch state {
                    case .ready:
                        let ip = Self.primaryLANIPv4() ?? "127.0.0.1"
                        self.isRunning = true
                        self.listenURL = "http://\(ip):\(port)"
                        self.lastError = nil
                    case .failed(let err):
                        self.isRunning = false
                        self.listenURL = nil
                        self.lastError = err.localizedDescription
                        self.settings.lanWebEnabled = false
                    case .cancelled:
                        self.isRunning = false
                        self.listenURL = nil
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] incoming in
                Task { @MainActor in
                    self?.mlxManager.touchActivity()
                }
                Self.bridgeConnection(incoming, accessCode: accessCode, queue: DispatchQueue(label: "localocr.lan.conn.\(UUID().uuidString)"))
            }

            newListener.start(queue: queue)
            listener = newListener
        } catch {
            guard run == startRun else { return }
            lastError = error.localizedDescription
            isRunning = false
            listenURL = nil
            settings.lanWebEnabled = false
        }
    }

    public func stop() {
        startRun += 1
        listener?.cancel()
        listener = nil
        isRunning = false
        listenURL = nil
    }

    public func syncArchiveDirectoryIfRunning() async {
        guard mlxManager.status.isWarm else { return }
        await syncArchiveDirectory(to: mlxManager.baseURL)
    }

    private func syncArchiveDirectory(to backendURL: URL) async {
        var req = URLRequest(url: backendURL.appendingPathComponent("config"))
        BackendAuth.authorize(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 3
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let activeGlossary = lexiconStore?.translationGlossaryPayload() ?? ""
        let termsPrompt = lexiconStore?.whisperPrompt(
            sessionHotwords: settings.subtitleCustomHotwords,
            language: settings.subtitleLanguage,
            modelID: settings.subtitleModel
        ) ?? ""
        let body: [String: Any] = [
            "web_save_dir": settings.lanWebOutputDir,
            "transcribe_base_dir": settings.transcribeBasePath,
            "subtitle_prompt": termsPrompt,
            "translation_persona": settings.translationPersona.rawValue,
            "custom_persona_prompt": settings.customPersonaPrompt,
            "translation_glossary": activeGlossary,
            "byok_base_url": settings.customAPIBaseURL,
            "byok_model": settings.customAPIModel,
            "byok_api_key": KeychainStore.loadAPIKey() ?? "",
            "comic_sfx_strategy": settings.comicSFXStrategy.rawValue,
            "comic_vertical_typesetting": settings.comicVerticalTypesetting,
            "comic_pdf_compression": settings.comicPDFCompressionEnabled,
            // "" turns the step off on the server (no detector / fill instead of inpainting).
            "text_regions_model": ModelResolver.loadablePath(.textRegions, settings: settings)?.path ?? "",
            "inpaint_model": ModelResolver.loadablePath(.inpaint, settings: settings)?.path ?? "",
            "crop_reader_model": ModelResolver.loadablePath(.cropText, settings: settings)?.path ?? "",
            "second_text_regions_model": ModelResolver.secondTextRegionsPath(settings: settings)?.path ?? "",
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }

    /// Shares the address with the code in it, so a scanned QR code opens the page without typing.
    public var shareURL: String? {
        guard let listenURL else { return nil }
        return settings.lanRequireAccessCode ? "\(listenURL)/?code=\(settings.lanAccessCode)" : listenURL
    }

    private nonisolated static func bridgeConnection(_ client: NWConnection, accessCode: String?, queue: DispatchQueue) {
        let upstream = NWConnection(host: .ipv4(.loopback), port: 8765, using: .tcp)

        final class RelayState: @unchecked Sendable {
            private let lock = NSLock()
            var clientInputDone = false
            var upstreamInputDone = false
            var closed = false

            func markDirectionDone(isClientToUpstream: Bool, client: NWConnection, upstream: NWConnection) {
                lock.lock()
                if isClientToUpstream {
                    clientInputDone = true
                } else {
                    upstreamInputDone = true
                }
                let bothDone = clientInputDone && upstreamInputDone
                lock.unlock()
                if bothDone {
                    closeBoth(client, upstream)
                }
            }

            func closeBoth(_ a: NWConnection, _ b: NWConnection) {
                lock.lock()
                if closed {
                    lock.unlock()
                    return
                }
                closed = true
                lock.unlock()
                a.cancel()
                b.cancel()
            }
        }
        let state = RelayState()

        @Sendable func pump(from src: NWConnection, to dst: NWConnection, isClientToUpstream: Bool) {
            src.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    dst.send(content: data, completion: .contentProcessed { sendErr in
                        if sendErr != nil {
                            state.closeBoth(client, upstream)
                            return
                        }
                        if isComplete {
                            dst.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                                state.markDirectionDone(isClientToUpstream: isClientToUpstream, client: client, upstream: upstream)
                            })
                        } else {
                            pump(from: src, to: dst, isClientToUpstream: isClientToUpstream)
                        }
                    })
                } else if isComplete {
                    dst.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                        state.markDirectionDone(isClientToUpstream: isClientToUpstream, client: client, upstream: upstream)
                    })
                } else if error != nil {
                    state.closeBoth(client, upstream)
                }
            }
        }

        /// Head of the first request, held back until the access code is checked.
        final class HeadBuffer: @unchecked Sendable { var data = Data() }
        let head = HeadBuffer()

        upstream.stateUpdateHandler = { upState in
            switch upState {
            case .ready:
                let startPumps = {
                    pump(from: client, to: upstream, isClientToUpstream: true)
                    pump(from: upstream, to: client, isClientToUpstream: false)
                }
                if head.data.isEmpty {
                    startPumps()
                } else {
                    upstream.send(content: head.data, completion: .contentProcessed { err in
                        if err != nil { state.closeBoth(client, upstream) } else { startPumps() }
                    })
                }
            case .failed:
                state.closeBoth(client, upstream)
            default:
                break
            }
        }

        client.stateUpdateHandler = { clState in
            if case .failed = clState {
                state.closeBoth(client, upstream)
            }
        }

        client.start(queue: queue)
        guard let accessCode else {
            upstream.start(queue: queue)
            return
        }

        @Sendable func readHead() {
            client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, error in
                if let data { head.data.append(data) }
                if LANAccessGate.isComplete(head.data) {
                    let text = String(decoding: head.data.prefix(16384), as: UTF8.self)
                    let decision = LANAccessGate.decide(head: text, code: accessCode)
                    if decision == .allow {
                        upstream.start(queue: queue)
                    } else {
                        client.send(content: LANAccessGate.response(for: decision, code: accessCode), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                            client.cancel()
                        })
                    }
                } else if error != nil || isComplete || head.data.count > 32768 {
                    client.cancel()
                } else {
                    readHead()
                }
            }
        }
        readHead()
    }

    public nonisolated static func primaryLANIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name != "lo0" else { continue }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ipBytes = hostname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
            let ip = String(decoding: ipBytes, as: UTF8.self)
            guard !ip.hasPrefix("169.254.") else { continue }
            if name == "en0" || name == "en1" {
                return ip
            }
            if fallback == nil {
                fallback = ip
            }
        }
        return fallback
    }
}
