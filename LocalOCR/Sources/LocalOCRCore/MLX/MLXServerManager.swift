import Foundation
import Observation

public enum MLXServerError: LocalizedError, Sendable {
    case pythonNotFound(String)
    case serverScriptNotFound(String)
    case startupTimeout
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .pythonNotFound(let path): L10n.now("未找到 MLX Python 环境: \(path)", "MLX Python environment not found: \(path)")
        case .serverScriptNotFound(let path): L10n.now("未找到 OCR 服务脚本: \(path)", "OCR service script not found: \(path)")
        case .startupTimeout: L10n.now("MLX OCR 服务启动超时", "The MLX OCR service took too long to start")
        case .invalidResponse: L10n.now("MLX OCR 服务响应无效", "The MLX OCR service gave an invalid response")
        }
    }
}

@MainActor
@Observable
public final class MLXServerManager {
    public private(set) var status: MLXServerStatus = .stopped
    public var onStatusChanged: ((MLXServerStatus) -> Void)?

    private let settings: AppSettings
    private let host = "127.0.0.1"
    private let port = 8765
    private var managedProcess: Process?
    private var idleTask: Task<Void, Never>?
    private var startupTask: Task<URL, Error>?

    public init(settings: AppSettings) {
        self.settings = settings
    }

    public var baseURL: URL {
        URL(string: "http://\(host):\(port)")!
    }

    public func ensureRunning() async throws -> URL {
        if let startupTask {
            return try await startupTask.value
        }

        if await checkHealth(timeout: 1.2) {
            updateStatus(.warm)
            scheduleIdleUnload()
            return baseURL
        }

        let task = Task<URL, Error> { @MainActor in
            defer { self.startupTask = nil }

            let basePath = self.settings.ocrBasePath
            let pythonURL = URL(fileURLWithPath: basePath).appendingPathComponent(".venv/bin/python")
            let scriptURL = URL(fileURLWithPath: basePath).appendingPathComponent("ocr_server.py")
            let fm = FileManager.default

            guard fm.isExecutableFile(atPath: pythonURL.path) else {
                let err = MLXServerError.pythonNotFound(pythonURL.path)
                self.updateStatus(.error(L10n.now("缺少 .venv", ".venv is missing")))
                throw err
            }
            guard fm.fileExists(atPath: scriptURL.path) else {
                let err = MLXServerError.serverScriptNotFound(scriptURL.path)
                self.updateStatus(.error(L10n.now("缺少 ocr_server.py", "ocr_server.py is missing")))
                throw err
            }

            self.updateStatus(.starting)

            let proc = self.makeServerProcess(basePath: basePath)
            try proc.run()
            self.managedProcess = proc

            for attempt in 0..<125 {
                try Task.checkCancellation()
                if !proc.isRunning {
                    self.updateStatus(.error(L10n.now("进程已退出", "the process exited")))
                    throw MLXServerError.startupTimeout
                }
                if await self.checkHealth(timeout: 0.8) {
                    self.updateStatus(.warm)
                    self.scheduleIdleUnload()
                    return self.baseURL
                }
                let delayMs = attempt < 12 ? 100 : 250
                try await Task.sleep(for: .milliseconds(delayMs))
            }

            self.updateStatus(.error(L10n.now("启动超时", "start timed out")))
            throw MLXServerError.startupTimeout
        }

        startupTask = task
        return try await task.value
    }

    public func refreshHealth() async -> Bool {
        let healthy = await checkHealth(timeout: 1.2)
        if healthy {
            updateStatus(.warm)
        } else if managedProcess == nil || managedProcess?.isRunning == false {
            updateStatus(.stopped)
        }
        return healthy
    }

    public func syncComputeDevice(_ mode: ComputeDeviceMode) async {
        guard status == .warm else { return }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/runtime/compute_device"))
        BackendAuth.authorize(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["compute_device": mode.rawValue])
        _ = try? await URLSession.shared.data(for: req)
    }

    public func fetchRuntimeDiagnostics() async throws -> RuntimeDiagnosticsReport {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/runtime/diagnostics"))
        BackendAuth.authorize(&req)
        req.httpMethod = "GET"
        req.timeoutInterval = 5.0
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MLXServerError.invalidResponse
        }
        return try JSONDecoder().decode(RuntimeDiagnosticsReport.self, from: data)
    }

    public func syncAdvancedRuntimeConfig() async {
        guard status == .warm else { return }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/runtime/config"))
        BackendAuth.authorize(&req)
        req.httpMethod = "POST"
        req.timeoutInterval = 5.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["env": settings.advancedRuntimeEnvironmentVariables()])
        _ = try? await URLSession.shared.data(for: req)
    }

    public func touchActivity() {
        scheduleIdleUnload()
    }

    public func unloadAndSleep() async {
        idleTask?.cancel()
        idleTask = nil

        guard status == .warm || managedProcess != nil else {
            updateStatus(.stopped)
            return
        }

        updateStatus(.unloading)

        var request = URLRequest(url: baseURL.appendingPathComponent("unload"))
        BackendAuth.authorize(&request)
        request.httpMethod = "POST"
        request.timeoutInterval = 3.0
        _ = try? await URLSession.shared.data(for: request)

        if let proc = managedProcess, proc.isRunning, !settings.lanWebEnabled {
            proc.terminate()
            for _ in 0..<15 {
                if !proc.isRunning { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
            managedProcess = nil
        } else if !settings.lanWebEnabled {
            managedProcess = nil
        }
        updateStatus(.stopped)
    }

    public func shutdownSynchronously() {
        idleTask?.cancel()
        idleTask = nil
        startupTask?.cancel()
        startupTask = nil
        if let proc = managedProcess, proc.isRunning {
            proc.terminate()
        }
        managedProcess = nil
        updateStatus(.stopped)
    }

    private func makeServerProcess(basePath: String) -> Process {
        let pythonURL = URL(fileURLWithPath: basePath).appendingPathComponent(".venv/bin/python")
        let proc = Process()
        proc.executableURL = pythonURL
        proc.arguments = [
            "-m", "uvicorn", "ocr_server:app",
            "--app-dir", basePath,
            "--host", host,
            "--port", String(port),
        ]
        var env = ProcessInfo.processInfo.environment
        env["HF_HOME"] = URL(fileURLWithPath: basePath).appendingPathComponent("models").path
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        for (k, v) in HardwareProfile.detect().environmentVariables {
            env[k] = v
        }
        env["LOCALOCR_COMPUTE_DEVICE"] = settings.computeDeviceMode.rawValue
        for (k, v) in settings.advancedRuntimeEnvironmentVariables() {
            if v.isEmpty {
                env.removeValue(forKey: k)
            } else {
                env[k] = v
            }
        }
        env[BackendAuth.environmentKey] = BackendAuth.token
        proc.environment = env

        let logHandle = Self.openServerLogHandle()
        proc.standardOutput = logHandle ?? FileHandle.nullDevice
        proc.standardError = logHandle ?? FileHandle.nullDevice
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.managedProcess = nil
                if self.status != .unloading {
                    self.updateStatus(.stopped)
                }
            }
        }
        return proc
    }

    private static func openServerLogHandle() -> FileHandle? {
        let fm = FileManager.default
        guard let libLogs = fm.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs/LocalOCR", isDirectory: true) else {
            return nil
        }
        try? fm.createDirectory(at: libLogs, withIntermediateDirectories: true)
        let logURL = libLogs.appendingPathComponent("server.log")
        if let attrs = try? fm.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 2 * 1024 * 1024 {
            try? Data().write(to: logURL)
        }
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: logURL)
        _ = try? handle?.seekToEnd()
        return handle
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        idleTask = nil
        let minutes = settings.mlxIdleTimeoutMinutes
        guard minutes > 0 else { return }

        idleTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled else { return }
                await self?.unloadAndSleep()
            } catch {
                // Cancelled on new activity
            }
        }
    }

    private func checkHealth(timeout: TimeInterval) async -> Bool {
        var req = URLRequest(url: baseURL.appendingPathComponent("health"))
        BackendAuth.authorize(&req)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
    }

    private func updateStatus(_ newStatus: MLXServerStatus) {
        if status != newStatus {
            status = newStatus
            switch newStatus {
            case .warm:
                DiagnosticSessionStore.shared.record(level: .info, domain: .ocrAndModels, source: "MLXServerManager", message: "Backend server ready")
            case .error(let msg):
                DiagnosticSessionStore.shared.record(level: .error, domain: .ocrAndModels, source: "MLXServerManager", message: msg)
            default:
                break
            }
            onStatusChanged?(newStatus)
        }
    }
}
